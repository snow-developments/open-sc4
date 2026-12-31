/// Decodes assets in the background, ahead of being asked for them.
///
/// Authors: Chance Snow
/// Copyright: Copyright © 2026 Chance Snow. All rights reserved.
/// License: AGPLv3 License
module sc4.loader;

import sc4.assets : ImageRecord;
import sc4.decode : Decoded, decodeImage, readRecord;

/// The pictures of a record, or why there are none.
struct Loaded {
  ///
  Decoded decoded;
  ///
  string error;
}

/// Decodes an asset and its neighbors on worker threads.
final class Loader {
  import std.parallelism : Task, task, TaskPool, totalCPUs;

  /// Assets decoded on each side of the wanted one.
  enum neighbors = 2;

  private alias Work = Task!(load, const ImageRecord)*;

  private const ImageRecord[] images;
  private TaskPool pool;
  private Work[size_t] work;

  ///
  this(const ImageRecord[] images) {
    import std.algorithm : max;

    this.images = images;
    // Daemon workers, so an image still being read does not keep the program alive.
    pool = new TaskPool(max(2, totalCPUs - 1));
    pool.isDaemon = true;
  }

  /// Ask for an asset. Returns: `null` until it has been decoded. Never waits.
  const(Loaded)* poll(size_t index) {
    bool[size_t] wanted;
    // The wanted image first, then outward on both sides, wrapping as the list does.
    foreach (distance; 0 .. neighbors + 1) foreach (at; [
      (index + distance) % images.length,
      (index + images.length - distance % images.length) % images.length,
    ]) {
      wanted[at] = true;
      if (at !in work) {
        work[at] = task!load(images[at]);
        pool.put(work[at]);
      }
    }
    foreach (at; work.keys) if (at !in wanted) work.remove(at);

    return work[index].done ? &work[index].yieldForce() : null;
  }

  /// Number of assets decoded or being decoded.
  size_t held() const {
    return work.length;
  }
}

private Loaded load(const ImageRecord image) {
  try return Loaded(decodeImage(image.type, readRecord(image)));
  catch (Exception error) return Loaded(Decoded(), error.msg);
}

version (unittest) {
  import core.thread : Thread;
  import core.time : msecs;
  import std.path : buildPath;
  import sc4.testing;
  import tgi : KnownType;

  private const(Loaded)* wait(Loader loader, size_t index) {
    foreach (attempt; 0 .. 1000) {
      if (auto loaded = loader.poll(index)) return loaded;
      Thread.sleep(2.msecs);
    }
    assert(0, "Never decoded");
  }
}

unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  // A FSH document of one 24-bit pixel: blue 3, green 2, red 1.
  ubyte[] fsh = cast(ubyte[]) "SHPI\x2B\0\0\0\x01\0\0\0G2640000\x18\0\0\0\x7F\0\0\0\x01\0\x01\0\0\0\0\0\0\0\0\0\x03\x02\x01".dup;
  const file = writeFile(buildPath(root, "a.dat"), fsh);

  ImageRecord[] images;
  foreach (i; 0 .. 10) images ~= ImageRecord(KnownType.fsh, 0, i, file, 0, cast(uint) fsh.length);
  images[1].size = 10; // Cut short

  auto loader = new Loader(images);
  auto first = loader.wait(0);
  assert(first.error is null);
  assert(first.decoded.pictures[0].rgba == [1, 2, 3, 255]);
  // The two images on each side, wrapping around.
  assert(loader.held == 5);

  auto broken = loader.wait(1);
  assert(broken.decoded.pictures.length == 0);
  assert(broken.error.length);

  loader.wait(5);
  assert(loader.held == 5, "Images left behind are let go");
}

// Lists shorter than the neighborhood are fine.
unittest {
  auto loader = new Loader([ImageRecord(KnownType.png, 0, 0, "/nonexistent", 0, 1)]);
  assert(loader.wait(0).error.length);
  assert(loader.held == 1);
}

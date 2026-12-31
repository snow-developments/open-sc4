/// The assets held in SimCity 4's data files.
///
/// Authors: Chance Snow
/// Copyright: Copyright © 2026 Chance Snow. All rights reserved.
/// License: AGPLv3 License
module sc4.assets;

import dbpf : Header, IndexTableV7;
import tgi : KnownType;

/// An image record in one of the game's data files.
struct ImageRecord {
  /// Type, Group and Instance ID.
  uint type;
  /// ditto
  uint group;
  /// ditto
  uint instance;
  /// Path of the data file holding this record.
  string file;
  /// Location of the record in `file`, in bytes.
  uint offset;
  /// Size of the record as stored, in bytes.
  uint size;

  /// ID, format, stored size and file.
  string toString() const {
    import std.format : format;

    const name = type == KnownType.fsh ? "FSH" : "PNG";
    return format!"%08X-%08X-%08X %s %d bytes %s"(this.type, group, instance, name, size, file);
  }
}

/// Data files read at once.
private enum concurrentReads = 32;

/// List every FSH and PNG record of the `.dat` files under `folder`, sorted by type, group and instance ID.
///
/// Records that share an ID are all listed. A file that cannot be read is reported to `warn` and skipped.
/// Remarks: The index tables are read with asynchronous I/O, then parsed and sorted in parallel.
ImageRecord[] listImages(string folder, scope void delegate(string) warn = null) {
  import std.algorithm : multiwayMerge;
  import std.array : array;
  import std.parallelism : taskPool;

  auto indexes = readIndexes(dataFiles(folder));
  if (warn !is null) foreach (index; indexes)
    if (index.error.length) warn("Skipped " ~ index.path ~ ": " ~ index.error);

  if (!indexes.length) return null;
  auto sorted = taskPool.amap!imagesOf(indexes, 1);
  return sorted.multiwayMerge!precedes.array;
}

/// Folders listed at once. Listing waits on the disk or network far more than on a processor.
private enum concurrentListings = 16;

/// The `.dat` files under `folder`, listing the folders of one depth in parallel.
private string[] dataFiles(string folder) {
  import std.algorithm : joiner, sort;
  import std.array : array;
  import std.parallelism : TaskPool;

  auto pool = new TaskPool(concurrentListings);
  scope (exit) pool.finish();

  string[] files;
  auto folders = [folder];
  while (folders.length) {
    auto listings = pool.amap!listFolder(folders, 1);
    folders = null;
    foreach (listing; listings) {
      files ~= listing.files;
      folders ~= listing.folders;
    }
  }
  files.sort();
  return files;
}

private struct Listing {
  string[] folders;
  /// The `.dat` files only.
  string[] files;
}

private Listing listFolder(string folder) {
  import std.file : dirEntries, SpanMode;
  import std.path : extension;
  import std.uni : toLower;

  Listing listing;
  foreach (entry; folder.dirEntries(SpanMode.shallow)) {
    if (entry.isDir) listing.folders ~= entry.name;
    else if (entry.isFile && entry.name.extension.toLower == ".dat") listing.files ~= entry.name;
  }
  return listing;
}

/// The index table of one data file, or why it could not be read.
private struct Index {
  string path;
  IndexTableV7[] entries;
  string error;
}

/// Read the index tables of many files, several at a time, with asynchronous I/O.
private Index[] readIndexes(string[] paths) {
  import std.algorithm : min;
  import vibe.core.core : runTask, Task;

  auto indexes = new Index[paths.length];
  size_t next = 0;
  // Tasks share this thread and only yield while waiting on a disk, so `next` needs no lock.
  void readNext() nothrow {
    while (next < paths.length) {
      const i = next++;
      indexes[i].path = paths[i];
      try indexes[i].entries = readIndex(paths[i]);
      catch (Exception error) indexes[i].error = error.msg;
    }
  }

  auto tasks = new Task[min(concurrentReads, paths.length)];
  foreach (ref task; tasks) task = runTask(&readNext);
  foreach (task; tasks) task.joinUninterruptible();
  return indexes;
}

private IndexTableV7[] readIndex(string path) {
  import std.exception : enforce;
  import vibe.core.file : FileMode, openFile;

  auto file = openFile(path, FileMode.read);
  scope (exit) file.close();

  Header!() header;
  enforce(file.size >= header.sizeof, "Too short to be a DBPF archive");
  file.read((cast(ubyte*) &header)[0 .. header.sizeof]);
  enforce(header.magic == Header!().identifier, "Input is not a DBPF archive.");

  const length = ulong(header.indexEntryCount) * IndexTableV7.sizeof;
  enforce(header.indexOffset + length <= file.size, "The index runs past the end of the file");
  auto entries = new IndexTableV7[header.indexEntryCount];
  if (entries.length) {
    file.seek(header.indexOffset);
    file.read(cast(ubyte[]) entries);
  }
  return entries;
}

/// The image records of one index, sorted.
private ImageRecord[] imagesOf(Index index) {
  import std.algorithm : sort;

  ImageRecord[] images;
  foreach (entry; index.entries) {
    if (entry.typeId != KnownType.fsh && entry.typeId != KnownType.png) continue;
    images ~= ImageRecord(entry.typeId, entry.groupId, entry.instanceId, index.path, entry.offset, entry.size);
  }
  images.sort!precedes;
  return images;
}

private bool precedes(const ImageRecord a, const ImageRecord b) {
  import std.typecons : tuple;

  return tuple(a.type, a.group, a.instance, a.file, a.offset) < tuple(b.type, b.group, b.instance, b.file, b.offset);
}

version (unittest) {
  import std.algorithm : canFind, map;
  import std.array : array;
  import std.path : buildPath;
  import sc4.testing;

  private uint[3][] ids(ImageRecord[] images) {
    return images.map!(image => cast(uint[3]) [image.type, image.group, image.instance]).array;
  }
}

unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const file = buildPath(root, "SimCity_1.dat");
  writeArchive(file, [
    TestRecord(KnownType.png, 2, 1, [1, 2, 3]),
    TestRecord(KnownType.exemplar, 1, 1, [4]),
    TestRecord(KnownType.fsh, 1, 2, [5, 6]),
  ]);

  auto images = listImages(root);
  assert(images.ids == [[KnownType.fsh, 1, 2], [KnownType.png, 2, 1]]);
  assert(images[0].file == file);
  assert(images[0].offset == 96 + 4);
  assert(images[0].size == 2);
  assert(images[0].toString == "7AB50E44-00000001-00000002 FSH 2 bytes " ~ file);
  assert(images[1].toString == "856DDBAC-00000002-00000001 PNG 3 bytes " ~ file);
}

// Records from every data file, however deep and however spelled, are sorted together.
unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  writeArchive(buildPath(root, "b.dat"), [TestRecord(KnownType.fsh, 2, 1, [0]), TestRecord(KnownType.fsh, 1, 2, [0])]);
  writeArchive(buildPath(root, "English", "SimCityLocale.DAT"), [TestRecord(KnownType.fsh, 1, 1, [0])]);
  writeArchive(buildPath(root, "notes.txt"), [TestRecord(KnownType.fsh, 9, 9, [0])]);

  assert(listImages(root).ids == [[KnownType.fsh, 1, 1], [KnownType.fsh, 1, 2], [KnownType.fsh, 2, 1]]);
}

// Files that are not DBPF archives are reported and skipped.
unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  writeFile(buildPath(root, "tiny.dat"), "DBPF");
  writeFile(buildPath(root, "other.dat"), new ubyte[200]);
  writeArchive(buildPath(root, "good.dat"), [TestRecord(KnownType.png, 1, 1, [0])]);

  string[] warnings;
  auto images = listImages(root, (string message) { warnings ~= message; });
  assert(images.ids == [[KnownType.png, 1, 1]]);
  assert(warnings.length == 2);
  assert(warnings.canFind!(warning => warning.canFind("tiny.dat")));
  assert(warnings.canFind!(warning => warning.canFind("other.dat")));
}

// An index that runs past the end of its file is reported, not half read.
unittest {
  import std.file : read;

  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const file = buildPath(root, "cut.dat");
  writeArchive(file, [TestRecord(KnownType.png, 1, 1, [0]), TestRecord(KnownType.png, 1, 2, [0])]);
  auto whole = cast(ubyte[]) file.read;
  writeFile(file, whole[0 .. $ - 5]);

  string[] warnings;
  assert(listImages(root, (string message) { warnings ~= message; }).length == 0);
  assert(warnings.length == 1 && warnings[0].canFind("cut.dat"));
}

// More files than are read at once are all listed, and an empty archive is not an error.
unittest {
  import std.conv : to;

  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  foreach (uint i; 0 .. 100)
    writeArchive(buildPath(root, i.to!string ~ ".dat"), [TestRecord(KnownType.fsh, 1, 99 - i, [0])]);
  writeArchive(buildPath(root, "empty.dat"), []);

  string[] warnings;
  auto images = listImages(root, (string message) { warnings ~= message; });
  assert(warnings == [], warnings.to!string);
  assert(images.length == 100);
  foreach (i, image; images) assert(image.instance == i);
}

// The real game, when this computer has it.
unittest {
  import sc4.game : GameSearch;

  auto search = GameSearch.system;
  // Never ask from a test.
  search.pickFolder = null;
  search.readFolder = null;
  const folder = search.find();
  if (folder is null) return;

  auto images = listImages(folder);
  assert(images.canFind!(image => image.type == KnownType.fsh), "No FSH textures in " ~ folder);
  assert(images.canFind!(image => image.type == KnownType.png), "No PNG images in " ~ folder);
}

/// What the window shows: the chosen image, its zoom and the pixels of a frame.
///
/// Authors: Chance Snow
/// Copyright: Copyright © 2026 Chance Snow. All rights reserved.
/// License: AGPLv3 License
module sc4.view;

import sc4.assets : ImageRecord;
import sc4.decode : Bitmap, Decoded;
import tgi : KnownType;

/// The largest scale, up to actual size, at which an image fits in a frame.
double fitScale(uint imageWidth, uint imageHeight, uint width, uint height) {
  import std.algorithm : min;

  if (!imageWidth || !imageHeight) return 1;
  return min(1.0, double(width) / imageWidth, double(height) / imageHeight);
}

/// Draw `image` in the middle of an RGBA8 frame, over a checkerboard where it is see-through.
void compose(const Bitmap image, double scale, uint width, uint height, ubyte[] frame) {
  import std.algorithm : max;
  import std.math : floor, round;
  import std.parallelism : parallel;
  import std.range : iota;

  assert(frame.length == size_t(width) * height * 4);
  const shownWidth = cast(long) max(1, round(image.width * scale));
  const shownHeight = cast(long) max(1, round(image.height * scale));
  const left = cast(long) floor((width - shownWidth) / 2.0);
  const top = cast(long) floor((height - shownHeight) / 2.0);

  // Rows are independent, so they are drawn in parallel.
  foreach (y; parallel(iota(height), 32)) {
    auto row = frame[size_t(y) * width * 4 .. size_t(y + 1) * width * 4];
    const insideRow = y >= top && y < top + shownHeight;
    const sourceY = insideRow ? (y - top) * image.height / shownHeight : 0;

    foreach (x; 0 .. width) {
      auto pixel = row[x * 4 .. x * 4 + 4];
      if (!insideRow || x < left || x >= left + shownWidth) {
        pixel[0 .. 3] = backgroundShade;
        pixel[3] = 255;
        continue;
      }
      const sourceX = (x - left) * image.width / shownWidth;
      const at = cast(size_t) (sourceY * image.width + sourceX) * 4;
      const color = image.rgba[at .. at + 4];
      const checker = (x / checkerSize + y / checkerSize) % 2 ? darkChecker : lightChecker;
      foreach (channel; 0 .. 3)
        pixel[channel] = cast(ubyte) ((color[channel] * color[3] + checker * (255 - color[3])) / 255);
      pixel[3] = 255;
    }
  }
}

private enum ubyte backgroundShade = 30, lightChecker = 153, darkChecker = 102;
private enum checkerSize = 8;

/// Turn RGBA8 pixels into BGRA8, or back.
void swapRedAndBlue(ubyte[] pixels) {
  import std.algorithm : swap;

  for (size_t i = 0; i + 3 < pixels.length; i += 4) swap(pixels[i], pixels[i + 2]);
}

/// Stands in for an image that could not be decoded: a magenta and black checkerboard.
Bitmap placeholder() {
  enum side = 128, square = 16;
  auto rgba = new ubyte[side * side * 4];
  foreach (i; 0 .. side * side) {
    const magenta = (i % side / square + i / side / square) % 2 == 0;
    rgba[i * 4 .. i * 4 + 4] = magenta ? [255, 0, 255, 255] : [0, 0, 0, 255];
  }
  return Bitmap(side, side, rgba);
}

/// The position in the list of images and the zoom of the one shown.
struct Gallery {
  /// Number of images.
  size_t count;
  /// The image shown.
  size_t index;
  /// Scale on top of the one that fits the image in the window.
  double zoom = 1;

  /// Show the following image, wrapping at the end.
  void next() {
    move(1);
  }

  /// Show the preceding image, wrapping at the start.
  void previous() {
    move(count - 1);
  }

  ///
  void zoomIn() {
    scaleBy(zoomStep);
  }

  ///
  void zoomOut() {
    scaleBy(1 / zoomStep);
  }

  private enum zoomStep = 1.25, leastZoom = 1.0 / 16, mostZoom = 64.0;

  private void move(size_t by) {
    if (!count) return;
    index = (index + by) % count;
    zoom = 1;
  }

  private void scaleBy(double factor) {
    import std.algorithm : clamp;

    zoom = clamp(zoom * factor, leastZoom, mostZoom);
  }
}

/// An image's ID, format and size, for the window title and the terminal.
/// Params:
/// image = The record shown.
/// decoded = Its contents, with no pictures if it could not be decoded.
string describe(const ImageRecord image, const Decoded decoded) {
  import std.format : format;

  const id = format!"%08X-%08X-%08X"(image.type, image.group, image.instance);
  if (!decoded.pictures.length)
    return id ~ (image.type == KnownType.fsh ? " FSH" : " PNG") ~ ", could not be decoded";

  const first = decoded.pictures[0];
  auto text = format!"%s %s %dx%d"(id, decoded.format, first.width, first.height);
  if (decoded.pictures.length > 1) text ~= format!", first of %d pictures"(decoded.pictures.length);
  return text;
}

version (unittest) {
  import sc4.testing;

  private ubyte[4] pixel(const ubyte[] frame, uint width, uint x, uint y) {
    return frame[(y * width + x) * 4 .. (y * width + x + 1) * 4][0 .. 4];
  }
}

unittest {
  assert(fitScale(100, 50, 640, 480) == 1, "Small images keep their size");
  assert(fitScale(1280, 480, 640, 480) == 0.5);
  assert(fitScale(640, 960, 640, 480) == 0.5);
}

// An image sits in the middle of the frame, over a dark background.
unittest {
  const image = Bitmap(1, 1, [200, 10, 20, 255]);
  auto frame = new ubyte[3 * 3 * 4];
  compose(image, 1, 3, 3, frame);
  assert(frame.pixel(3, 1, 1) == [200, 10, 20, 255]);
  assert(frame.pixel(3, 0, 0) == [30, 30, 30, 255]);
  assert(frame.pixel(3, 2, 1) == [30, 30, 30, 255]);
}

// See-through pixels show a checkerboard of 8 pixel squares.
unittest {
  auto image = Bitmap(16, 1, new ubyte[16 * 4]);
  auto frame = new ubyte[16 * 4];
  compose(image, 1, 16, 1, frame);
  assert(frame.pixel(16, 0, 0) == [153, 153, 153, 255]);
  assert(frame.pixel(16, 8, 0) == [102, 102, 102, 255]);

  image.rgba[0 .. 4] = [255, 0, 0, 128];
  compose(image, 1, 16, 1, frame);
  assert(frame.pixel(16, 0, 0) == [204, 76, 76, 255]);
}

// Zoomed images keep hard edges, and are cut off at the frame.
unittest {
  const image = Bitmap(2, 1, [1, 1, 1, 255, 2, 2, 2, 255]);
  auto frame = new ubyte[4 * 4 * 4];
  compose(image, 2, 4, 4, frame);
  assert(frame.pixel(4, 0, 1)[0] == 1 && frame.pixel(4, 1, 2)[0] == 1);
  assert(frame.pixel(4, 2, 1)[0] == 2 && frame.pixel(4, 3, 2)[0] == 2);
  assert(frame.pixel(4, 0, 0)[0] == 30 && frame.pixel(4, 0, 3)[0] == 30);

  compose(image, 100, 4, 4, frame);
  assert(frame.pixel(4, 0, 0)[0] == 1 && frame.pixel(4, 3, 3)[0] == 2);
}

unittest {
  const image = placeholder;
  assert(image.width == 128 && image.height == 128);
  assert(image.rgba[0 .. 4] == [255, 0, 255, 255]);
  assert(image.rgba[16 * 4 .. 17 * 4] == [0, 0, 0, 255]);
}

unittest {
  ubyte[] pixels = [1, 2, 3, 4, 5, 6, 7, 8];
  swapRedAndBlue(pixels);
  assert(pixels == [3, 2, 1, 4, 7, 6, 5, 8]);
}

// The list wraps at both ends, and each image starts unzoomed.
unittest {
  auto gallery = Gallery(3);
  gallery.previous();
  assert(gallery.index == 2);
  gallery.next();
  assert(gallery.index == 0);

  gallery.zoomIn();
  assert(gallery.zoom == 1.25);
  gallery.next();
  assert(gallery.zoom == 1);

  gallery.zoomOut();
  assert(gallery.zoom == 0.8);
  foreach (i; 0 .. 100) gallery.zoomOut();
  assert(gallery.zoom == 1.0 / 16);
  foreach (i; 0 .. 100) gallery.zoomIn();
  assert(gallery.zoom == 64);
}

unittest {
  const record = ImageRecord(KnownType.fsh, 0x0986135E, 0x1005, "a.dat", 0, 77);
  auto one = [Bitmap(64, 32, null)];
  assert(describe(record, Decoded("FSH", one)) == "7AB50E44-0986135E-00001005 FSH 64x32");
  assert(describe(record, Decoded("FSH", one ~ one ~ one))
    == "7AB50E44-0986135E-00001005 FSH 64x32, first of 3 pictures");
  assert(describe(record, Decoded()) == "7AB50E44-0986135E-00001005 FSH, could not be decoded");
  const misfiled = ImageRecord(KnownType.png, 1, 2, "a.dat", 0, 9);
  assert(describe(misfiled, Decoded("FSH", one)) == "856DDBAC-00000001-00000002 FSH 64x32");
}

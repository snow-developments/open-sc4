/// Turns an image record into plain RGBA8 pixels.
///
/// Authors: Chance Snow
/// Copyright: Copyright © 2026 Chance Snow. All rights reserved.
/// License: AGPLv3 License
module sc4.decode;

public import dbpf.files.fsh : Bitmap;
import sc4.assets : ImageRecord;
import tgi : KnownType;

/// The bytes of a record, as stored in its data file.
ubyte[] readRecord(const ImageRecord image) {
  import std.exception : enforce;
  import std.stdio : File;

  auto file = File(image.file, "rb");
  enforce(ulong(image.offset) + image.size <= file.size, "Record runs past the end of " ~ image.file);
  if (!image.size) return null;
  file.seek(image.offset);
  return file.rawRead(new ubyte[image.size]);
}

/// A decoded record. A FSH texture may hold several pictures; a PNG image holds one.
struct Decoded {
  /// `FSH` or `PNG`, going by the record's contents rather than its type ID.
  string format;
  ///
  Bitmap[] pictures;
}

/// Decode a record of an image type.
/// Throws: `Exception` when the record cannot be decoded.
Decoded decodeImage(uint type, const(ubyte)[] record) {
  import dbpf.compression : decompress, isCompressedRecord;
  import std.algorithm : startsWith;
  import fsh = dbpf.files.fsh;

  if (type != KnownType.fsh && type != KnownType.png) throw new Exception("Not an image record");
  if (isCompressedRecord(record)) record = decompress(record[4 .. $]);
  // The game files hold some textures under the PNG type ID.
  if (type == KnownType.fsh || record.startsWith(fsh.Header.identifier)) return Decoded("FSH", fsh.decode(record));
  return Decoded("PNG", [decodePng(record)]);
}

private Bitmap decodePng(const(ubyte)[] data) {
  import gamut : Image, LOAD_8BIT, LOAD_ALPHA, LOAD_NO_PREMUL, LOAD_RGB;

  Image image;
  image.loadFromMemory(data, LOAD_RGB | LOAD_ALPHA | LOAD_8BIT | LOAD_NO_PREMUL);
  if (image.isError) throw new Exception(image.errorMessage.idup);

  const rowLength = image.width * 4;
  auto rgba = new ubyte[rowLength * image.height];
  foreach (y; 0 .. image.height)
    rgba[y * rowLength .. (y + 1) * rowLength] = cast(const(ubyte)[]) image.scanline(y)[0 .. rowLength];
  return Bitmap(image.width, image.height, rgba);
}

version (unittest) {
  import std.exception : assertThrown;
  import std.path : buildPath;
  import sc4.testing;

  private ubyte[] bigEndian(uint value) {
    import std.bitmanip : nativeToBigEndian;

    return value.nativeToBigEndian.dup;
  }

  /// A PNG of one row, with 8 bits a channel.
  private ubyte[] png(ubyte colorType, uint width, ubyte[] row) {
    import std.digest.crc : crc32Of;
    import std.range : retro;
    import std.array : array;
    import std.zlib : compress;

    ubyte[] chunk(string type, ubyte[] data) {
      auto body_ = cast(ubyte[]) type.dup ~ data;
      // std.digest gives the CRC with its low byte first; PNG wants the high byte first.
      return bigEndian(cast(uint) data.length) ~ body_ ~ crc32Of(body_)[].retro.array;
    }

    return cast(ubyte[]) "\x89PNG\r\n\x1a\n".dup
      ~ chunk("IHDR", bigEndian(width) ~ bigEndian(1) ~ cast(ubyte[]) [8, colorType, 0, 0, 0])
      ~ chunk("IDAT", compress([cast(ubyte) 0] ~ row))
      ~ chunk("IEND", null);
  }

  /// `data` as a compressed DBPF record, using only literal runs.
  private ubyte[] compressed(ubyte[] data) {
    ubyte[] stream = cast(ubyte[]) [0x10, 0xFB] ~ bigEndian(cast(uint) data.length)[1 .. $];
    while (data.length >= 4) {
      const length = data.length > 112 ? 112 : data.length / 4 * 4;
      stream ~= cast(ubyte) (0xE0 + length / 4 - 1) ~ data[0 .. length];
      data = data[length .. $];
    }
    stream ~= cast(ubyte) (0xFC + data.length) ~ data;
    return cast(ubyte[]) [stream.length + 4, 0, 0, 0] ~ stream;
  }

  /// A FSH document holding one 24-bit pixel of blue 3, green 2, red 1.
  private ubyte[] tinyFsh() {
    ubyte[] header = cast(ubyte[]) "SHPI\x2B\0\0\0\x01\0\0\0".dup ~ cast(ubyte[]) "G264".dup;
    ubyte[] directory = cast(ubyte[]) "0000\x18\0\0\0".dup;
    ubyte[] entry = [0x7F, 0, 0, 0, 1, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 2, 1];
    return header ~ directory ~ entry;
  }
}

// PNG images become RGBA8, whatever their channels.
unittest {
  auto translucent = decodeImage(KnownType.png, png(6, 2, [1, 2, 3, 4, 5, 6, 7, 8])).pictures;
  assert(translucent.length == 1);
  assert(translucent[0].width == 2 && translucent[0].height == 1);
  assert(translucent[0].rgba == [1, 2, 3, 4, 5, 6, 7, 8]);

  assert(decodeImage(KnownType.png, png(2, 1, [9, 8, 7])).pictures[0].rgba == [9, 8, 7, 255]);
  assert(decodeImage(KnownType.png, png(0, 1, [6])).pictures[0].rgba == [6, 6, 6, 255]);
}

// FSH textures are decoded, compressed or not.
unittest {
  assert(decodeImage(KnownType.fsh, tinyFsh).pictures[0].rgba == [1, 2, 3, 255]);
  assert(decodeImage(KnownType.fsh, compressed(tinyFsh)).pictures[0].rgba == [1, 2, 3, 255]);
  assert(decodeImage(KnownType.fsh, tinyFsh).format == "FSH");
  assert(decodeImage(KnownType.png, png(0, 1, [6])).format == "PNG");

  // A texture filed under the PNG type ID is still a texture.
  auto misfiled = decodeImage(KnownType.png, compressed(tinyFsh));
  assert(misfiled.format == "FSH");
  assert(misfiled.pictures[0].rgba == [1, 2, 3, 255]);
}

unittest {
  assertThrown(decodeImage(KnownType.png, cast(ubyte[]) "not a picture"));
  assertThrown(decodeImage(KnownType.fsh, cast(ubyte[]) "not a texture"));
  assertThrown(decodeImage(KnownType.exemplar, tinyFsh));
}

// A record's bytes are read from its place in the data file.
unittest {
  auto root = makeTempFolder();
  scope (exit) removeFolder(root);
  const file = writeFile(buildPath(root, "a.dat"), cast(ubyte[]) [1, 2, 3, 4, 5]);

  assert(readRecord(ImageRecord(KnownType.png, 0, 0, file, 1, 3)) == [2, 3, 4]);
  assertThrown(readRecord(ImageRecord(KnownType.png, 0, 0, file, 3, 9)), "Runs past the end");
}

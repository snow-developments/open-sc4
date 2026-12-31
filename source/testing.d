/// Made-up files for unit tests.
///
/// Authors: Chance Snow
/// Copyright: Copyright © 2026 Chance Snow. All rights reserved.
/// License: AGPLv3 License
module sc4.testing;

version (unittest):

import std.file : mkdirRecurse, rmdirRecurse, tempDir, write;
import std.path : buildPath, dirName;

/// A fresh, empty folder. Remove it with `removeFolder`.
string makeTempFolder() {
  import std.uuid : randomUUID;

  auto path = buildPath(tempDir, "open-sc4-test-" ~ randomUUID.toString);
  mkdirRecurse(path);
  return path;
}

///
void removeFolder(string path) {
  rmdirRecurse(path);
}

/// Write `contents` to `path`, creating its parent folders.
string writeFile(string path, const(void)[] contents = "") {
  mkdirRecurse(path.dirName);
  write(path, contents);
  return path;
}

/// One record of a made-up DBPF archive.
struct TestRecord {
  uint type;
  uint group;
  uint instance;
  ubyte[] contents;
}

/// Write a DBPF 1.0 archive with a 7.0 index.
/// See_Also: <a href="https://www.wiki.sc4devotion.com/index.php?title=DBPF">DBPF</a> (SC4D Encyclopedia)
void writeArchive(string path, TestRecord[] records) {
  import std.array : appender;
  import std.bitmanip : nativeToLittleEndian;

  enum headerSize = 96;
  auto data = appender!(ubyte[]);
  auto index = appender!(ubyte[]);
  foreach (record; records) {
    foreach (value; [
      record.type, record.group, record.instance,
      cast(uint) (headerSize + data[].length), cast(uint) record.contents.length
    ]) index ~= value.nativeToLittleEndian[];
    data ~= record.contents;
  }

  auto header = new ubyte[headerSize];
  header[0 .. 4] = cast(const(ubyte)[]) "DBPF";
  void put(size_t offset, uint value) {
    header[offset .. offset + 4] = value.nativeToLittleEndian;
  }
  put(0x04, 1); // Major version
  put(0x20, 7); // Index major version
  put(0x24, cast(uint) records.length);
  put(0x28, cast(uint) (headerSize + data[].length));
  put(0x2C, cast(uint) index[].length);

  writeFile(path, header ~ data[] ~ index[]);
}

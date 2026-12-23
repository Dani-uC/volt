import 'dart:convert';
import 'dart:typed_data';

/// Makes a .zip archive without compression ("stored" entries), which every
/// unzip tool and PCB maker's website reads. Pure Dart, no packages.
class ZipWriter {
  ZipWriter._();

  static final List<int> _crcTable = () {
    final t = List<int>.filled(256, 0);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
      }
      t[n] = c;
    }
    return t;
  }();

  static int crc32(List<int> data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  /// [files] maps a file name to its bytes. [when] stamps every entry.
  static Uint8List build(Map<String, List<int>> files, {DateTime? when}) {
    final now = when ?? DateTime.now();
    final year = now.year < 1980 ? 1980 : now.year;
    final dosTime = (now.hour << 11) | (now.minute << 5) | (now.second ~/ 2);
    final dosDate = ((year - 1980) << 9) | (now.month << 5) | now.day;

    final out = BytesBuilder();
    final central = BytesBuilder();
    var count = 0;

    void u16(BytesBuilder b, int v) {
      b.addByte(v & 0xFF);
      b.addByte((v >> 8) & 0xFF);
    }

    void u32(BytesBuilder b, int v) {
      u16(b, v & 0xFFFF);
      u16(b, (v >> 16) & 0xFFFF);
    }

    for (final e in files.entries) {
      final name = utf8.encode(e.key);
      final data = e.value;
      final crc = crc32(data);
      final offset = out.length;

      // Local file header.
      u32(out, 0x04034B50);
      u16(out, 20); // version needed
      u16(out, 0x0800); // flags: file names are UTF-8
      u16(out, 0); // stored
      u16(out, dosTime);
      u16(out, dosDate);
      u32(out, crc);
      u32(out, data.length);
      u32(out, data.length);
      u16(out, name.length);
      u16(out, 0);
      out.add(name);
      out.add(data);

      // Central directory entry.
      u32(central, 0x02014B50);
      u16(central, 20); // made by
      u16(central, 20); // version needed
      u16(central, 0x0800);
      u16(central, 0);
      u16(central, dosTime);
      u16(central, dosDate);
      u32(central, crc);
      u32(central, data.length);
      u32(central, data.length);
      u16(central, name.length);
      u16(central, 0); // extra
      u16(central, 0); // comment
      u16(central, 0); // disk
      u16(central, 0); // internal attributes
      u32(central, 0); // external attributes
      u32(central, offset);
      central.add(name);
      count++;
    }

    final cdOffset = out.length;
    final cd = central.toBytes();
    out.add(cd);

    // End of central directory.
    u32(out, 0x06054B50);
    u16(out, 0);
    u16(out, 0);
    u16(out, count);
    u16(out, count);
    u32(out, cd.length);
    u32(out, cdOffset);
    u16(out, 0);
    return out.toBytes();
  }
}

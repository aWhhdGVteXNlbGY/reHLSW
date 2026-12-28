import 'dart:convert';
import 'dart:typed_data';

import 'debug_log.dart';
import 'legacy_text.dart';

/// The one error a packet parser may throw: the packet is short, cut or foreign.
/// Every parser catches it at its edge and gives no record.
class PacketError implements Exception {
  const PacketError([this.what = 'bad packet']);
  final String what;
  @override
  String toString() => 'PacketError: $what';
}

/// Latin-1 text of bytes (every byte one character).
String latin1Of(List<int> b, [int start = 0, int? end]) {
  final e = end ?? b.length;
  if (start < 0 || e > b.length || start > e) throw const PacketError('range');
  return String.fromCharCodes(b, start, e);
}

/// Text of bytes: UTF-8 when they are valid UTF-8, else an old code page by what they look like ([legacyText]: GBK,
/// Windows-1251, Windows-1252). Never throws on the bytes; a wrong range is a [PacketError].
String utf8Of(List<int> b, [int start = 0, int? end, String? field, String? game, String? target]) {
  final e = end ?? b.length;
  if (start < 0 || e > b.length || start > e) throw const PacketError('range');
  if (start == e) return '';
  var ascii = true;
  for (var i = start; i < e; i++) {
    if ((b[i] & ~0x7F) != 0) {
      ascii = false;
      break;
    }
  }
  if (ascii) return String.fromCharCodes(b, start, e);
  final part = b is Uint8List ? Uint8List.sublistView(b, start, e) : b.sublist(start, e);
  try {
    return utf8.decode(part);
  } on FormatException {
    final salvaged = _salvageTruncatedUtf8(part);
    if (salvaged != null) return salvaged;
    if (DebugLog.enabled) {
      final f = field ?? 'raw';
      final g = game ?? '';
      final t = target ?? '';
      final dedupe = 'text:$f:$g';
      final gPart = g.isNotEmpty ? ' game=$g' : '';
      final tPart = t.isNotEmpty ? ' $t' : '';
      DebugLog.logOnce(dedupe, 'text', 'decode_fallback field=$f$gPart$tPart len=${part.length}');
    }
    return legacyText(part);
  }
}

/// Salvages a UTF-8 string whose trailing 1..3 bytes were cut mid-codepoint (for example a fixed-length server name).
/// Guarded so single-byte Latin-1 words like `"Caf\xE9"` still fall through to [legacyText].
String? _salvageTruncatedUtf8(List<int> part) {
  final len = part.length;
  if (len < 2) return null;
  var cut = len - 1;
  var conts = 0;
  while (cut > 0 && conts < 2 && (part[cut] & 0xC0) == 0x80) {
    cut--;
    conts++;
  }
  final lead = part[cut];
  if (lead < 0xC2 || lead > 0xF4) return null;
  final expected = lead <= 0xDF ? 2 : (lead <= 0xEF ? 3 : 4);
  final tailLen = len - cut;
  if (tailLen >= expected) return null;
  if (tailLen >= 2) {
    final c1 = part[cut + 1];
    if ((c1 & 0xC0) != 0x80) return null;
    if (lead == 0xE0 && c1 < 0xA0) return null;
    if (lead == 0xED && c1 > 0x9F) return null;
    if (lead == 0xF0 && c1 < 0x90) return null;
    if (lead == 0xF4 && c1 > 0x8F) return null;
  }
  if (cut == 0) return null;
  var hasHigh = false;
  var multiByteCount = 0;
  var hasMultiByte34 = false;
  for (var i = 0; i < cut; i++) {
    final b = part[i];
    if (b >= 0x80) {
      hasHigh = true;
      if (b >= 0xC2 && b <= 0xF4) {
        multiByteCount++;
        if (b >= 0xE0) hasMultiByte34 = true;
      }
    }
  }
  final likelyMultiByteTail = tailLen >= 2 &&
      ((lead == 0xE2 && part[cut + 1] >= 0x80 && part[cut + 1] <= 0x9F) ||
          (lead == 0xE3 && part[cut + 1] >= 0x80 && part[cut + 1] <= 0x83) ||
          (lead == 0xF0 && part[cut + 1] == 0x9F));
  if (!hasHigh && !likelyMultiByteTail) return null;
  if (hasHigh && tailLen == 1 && !hasMultiByte34 && multiByteCount < 2) return null;
  final prefix = part is Uint8List ? Uint8List.sublistView(part, 0, cut) : part.sublist(0, cut);
  try {
    return utf8.decode(prefix);
  } on FormatException {
    return null;
  }
}

Uint8List latin1Bytes(String s) {
  final out = Uint8List(s.length);
  for (var i = 0; i < s.length; i++) {
    out[i] = s.codeUnitAt(i) & 0xFF;
  }
  return out;
}

Uint8List utf8Bytes(String s) => Uint8List.fromList(utf8.encode(s));

bool startsWithBytes(List<int> b, List<int> p, [int at = 0]) {
  if (b.length - at < p.length) return false;
  for (var i = 0; i < p.length; i++) {
    if (b[at + i] != p[i]) return false;
  }
  return true;
}

bool bytesEqual(List<int> a, List<int> b) =>
    a.length == b.length && startsWithBytes(a, b);

int indexOfByte(List<int> b, int v, int from) {
  for (var i = from; i < b.length; i++) {
    if (b[i] == v) return i;
  }
  return -1;
}

String hexOf(List<int> b) {
  final sb = StringBuffer();
  for (final x in b) {
    sb.write((x & 0xFF).toRadixString(16).padLeft(2, '0'));
  }
  return sb.toString();
}

Uint8List hexBytes(String h) {
  final out = Uint8List(h.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(h.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

Uint8List concatBytes(List<List<int>> parts) {
  final out = BytesBuilder(copy: false);
  for (final p in parts) {
    out.add(p);
  }
  return out.takeBytes();
}

Uint8List le16(int v) => Uint8List.fromList([v & 0xFF, (v >> 8) & 0xFF]);
Uint8List le32(int v) => Uint8List.fromList(
    [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);

/// Reads one packet. Every read checks the end and throws [PacketError] when it would pass it.
class ByteReader {
  ByteReader(this.b, [this.pos = 0]);
  final List<int> b;
  int pos;

  int get length => b.length;
  bool get more => pos < b.length;
  int get left => b.length - pos;

  int u8() {
    if (pos < 0 || pos >= b.length) throw const PacketError('end');
    return b[pos++];
  }

  int s8() {
    final v = u8();
    return v >= 128 ? v - 256 : v;
  }

  int u16le() {
    final lo = u8();
    return lo | (u8() << 8);
  }

  int u16be() {
    final hi = u8();
    return (hi << 8) | u8();
  }

  int i32le() {
    final v = u32le();
    return v >= 0x80000000 ? v - 0x100000000 : v;
  }

  int u32le() {
    need(4);
    final v = b[pos] | (b[pos + 1] << 8) | (b[pos + 2] << 16) | (b[pos + 3] << 24);
    pos += 4;
    return v & 0xFFFFFFFF;
  }

  /// Signed 64 bit little endian. On the web exact to 53 bits, past that the nearest JS number: an id is read with
  /// [i64leText].
  int i64le() {
    need(8);
    final lo = u32le(), hi = i32le();
    return lo + hi * 0x100000000;
  }

  /// [i64le] as decimal text, every digit exact on the web too.
  String i64leText() {
    need(8);
    final lo = u32le(), hi = i32le();
    return '${BigInt.from(hi) * BigInt.from(0x100000000) + BigInt.from(lo)}';
  }

  double f32le() {
    need(4);
    final bd = ByteData(4);
    for (var i = 0; i < 4; i++) {
      bd.setUint8(i, b[pos + i]);
    }
    pos += 4;
    return bd.getFloat32(0, Endian.little);
  }

  void skip(int n) {
    if (n < 0 || pos + n > b.length) throw const PacketError('skip');
    pos += n;
  }

  /// Moves past n bytes without checking the end (the old readers do this for optional fields; a later read checks).
  void advance(int n) => pos += n;

  void need(int n) {
    if (pos < 0 || n < 0 || pos + n > b.length) throw const PacketError('end');
  }

  /// A zero ended string. At the very end it gives "" and moves one past the end; past the end it throws.
  String cstr({bool latin1 = false, String? field, String? game, String? target}) {
    if (pos > b.length) throw const PacketError('cstr');
    final s = pos;
    var p = pos;
    while (p < b.length && b[p] != 0) {
      p++;
    }
    final r = latin1 ? latin1Of(b, s, p) : utf8Of(b, s, p, field, game, target);
    pos = p + 1;
    return r;
  }
}

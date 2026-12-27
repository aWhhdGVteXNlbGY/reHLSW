import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

Uint8List _buildVtf({
  required int minor,
  required int width,
  required int height,
  required int format,
  required Uint8List mip0Data,
  int mipmapCount = 1,
  Uint8List? smallerMips,
  Uint8List? lowResData,
  int lowResFormat = 0xFFFFFFFF,
  int lowResW = 0,
  int lowResH = 0,
  bool withResourceDir = false,
}) {
  final useRsrc = minor >= 3 && withResourceDir;
  final headerSize = useRsrc ? 88 : 80;
  final thumb = lowResData ?? Uint8List(0);
  final small = smallerMips ?? Uint8List(0);
  final highResOffset = headerSize + thumb.length;
  final total = highResOffset + small.length + mip0Data.length;
  final out = Uint8List(total);
  final bd = ByteData.sublistView(out);
  out[0] = 0x56; // V
  out[1] = 0x54; // T
  out[2] = 0x46; // F
  out[3] = 0x00;
  bd.setUint32(4, 7, Endian.little);
  bd.setUint32(8, minor, Endian.little);
  bd.setUint32(12, headerSize, Endian.little);
  bd.setUint16(16, width, Endian.little);
  bd.setUint16(18, height, Endian.little);
  bd.setUint32(20, 0, Endian.little); // flags
  bd.setUint16(24, 1, Endian.little); // frames
  bd.setUint16(26, 0, Endian.little); // firstFrame
  bd.setUint32(52, format, Endian.little);
  out[56] = mipmapCount;
  bd.setUint32(57, lowResFormat, Endian.little);
  out[61] = lowResW;
  out[62] = lowResH;
  bd.setUint16(63, 1, Endian.little); // depth
  if (useRsrc) {
    bd.setUint32(68, 1, Endian.little); // numResources
    out[80] = 0x30;
    out[81] = 0x00;
    out[82] = 0x00;
    out[83] = 0x00;
    bd.setUint32(84, highResOffset, Endian.little);
  }
  out.setRange(headerSize, headerSize + thumb.length, thumb);
  out.setRange(highResOffset, highResOffset + small.length, small);
  out.setRange(highResOffset + small.length, total, mip0Data);
  return out;
}

void main() {
  test('decodes VTF v7.2 RGBA8888 and BGRA8888 with proper channel order', () {
    final rgbaSrc = Uint8List.fromList([
      255, 10, 20, 255, //
      30, 200, 40, 128,
      50, 60, 240, 255,
      1, 2, 3, 4,
    ]);
    final vtfRgba = _buildVtf(minor: 2, width: 2, height: 2, format: 0, mip0Data: rgbaSrc);
    final dec0 = decodeVtf(vtfRgba);
    expect(dec0, isNotNull);
    expect(dec0!.width, 2);
    expect(dec0.height, 2);
    expect(dec0.rgba, rgbaSrc);

    final bgraSrc = Uint8List.fromList([
      20, 10, 255, 255, // B=20, G=10, R=255, A=255
      40, 200, 30, 128,
      240, 60, 50, 255,
      3, 2, 1, 4,
    ]);
    final vtfBgra = _buildVtf(minor: 2, width: 2, height: 2, format: 12, mip0Data: bgraSrc);
    final dec12 = decodeVtf(vtfBgra);
    expect(dec12, isNotNull);
    expect(dec12!.rgba, rgbaSrc);
  });

  test('decodes VTF v7.4 DXT1 with mipmap chain and resource dictionary', () {
    // 4x4 single DXT1 block: c0 = pure red (0xF800), c1 = pure blue (0x001F), c0 > c1 -> 4-color mode.
    // Indices: row 0 = [0, 1, 2, 3] => 0b11_10_01_00 = 0xE4
    final block = Uint8List.fromList([
      0x00, 0xF8, // c0 = 0xF800 -> RGB(255, 0, 0)
      0x1F, 0x00, // c1 = 0x001F -> RGB(0, 0, 255)
      0xE4, 0x00, 0x00, 0x00,
    ]);
    // 3 mipmaps: 1x1 (8 bytes), 2x2 (8 bytes), 4x4 (8 bytes)
    final smaller = Uint8List(16);
    final thumb = Uint8List(8); // 4x4 DXT1 thumbnail
    final vtf = _buildVtf(
      minor: 4,
      width: 4,
      height: 4,
      format: 13,
      mipmapCount: 3,
      smallerMips: smaller,
      mip0Data: block,
      lowResData: thumb,
      lowResFormat: 13,
      lowResW: 4,
      lowResH: 4,
      withResourceDir: true,
    );
    final dec = decodeVtf(vtf);
    expect(dec, isNotNull);
    expect(dec!.width, 4);
    expect(dec.height, 4);
    // Pixel (0,0) -> c0 (red)
    expect(dec.rgba.sublist(0, 4), [255, 0, 0, 255]);
    // Pixel (1,0) -> c1 (blue)
    expect(dec.rgba.sublist(4, 8), [0, 0, 255, 255]);
    // Pixel (2,0) -> (2*c0 + c1) / 3
    expect(dec.rgba.sublist(8, 12), [170, 0, 85, 255]);
    // Pixel (3,0) -> (c0 + 2*c1) / 3
    expect(dec.rgba.sublist(12, 16), [85, 0, 170, 255]);
  });

  test('decodes VTF v7.3 DXT5 with interpolated alpha and green color', () {
    // a0 = 200, a1 = 100 (a0 > a1 -> 6 interpolated steps).
    // Alpha indices: pixel 0 -> 0 (200), pixel 1 -> 1 (100), pixel 2 -> 2 (~186), rest -> 0
    // 3-bit packing: (0) | (1 << 3) | (2 << 6) = 8 + 128 = 136 = 0x88
    final block = Uint8List.fromList([
      200, 100, // a0, a1
      0x88, 0x00, 0x00, 0x00, 0x00, 0x00, // alpha bits
      0xE0, 0x07, // c0 = 0x07E0 -> RGB(0, 255, 0)
      0x00, 0x00, // c1 = 0x0000 -> RGB(0, 0, 0)
      0x00, 0x00, 0x00, 0x00, // all pixels use c0
    ]);
    final vtf = _buildVtf(
      minor: 3,
      width: 4,
      height: 4,
      format: 15,
      mip0Data: block,
      withResourceDir: true,
    );
    final dec = decodeVtf(vtf);
    expect(dec, isNotNull);
    expect(dec!.rgba.sublist(0, 4), [0, 255, 0, 200]);
    expect(dec.rgba.sublist(4, 8), [0, 255, 0, 100]);
    expect(dec.rgba.sublist(8, 12), [0, 255, 0, 186]);
  });

  test('rejects malformed, oversized, unsupported, and truncated VTF inputs', () {
    expect(decodeVtf(Uint8List(10)), isNull);
    final valid = _buildVtf(minor: 2, width: 4, height: 4, format: 13, mip0Data: Uint8List(8));

    // Bad magic
    final badMagic = Uint8List.fromList(valid)..[0] = 0x00;
    expect(decodeVtf(badMagic), isNull);

    // Unsupported version 7.1
    final badVer = Uint8List.fromList(valid);
    ByteData.sublistView(badVer).setUint32(8, 1, Endian.little);
    expect(decodeVtf(badVer), isNull);

    // Oversized (> 1024)
    final big = Uint8List.fromList(valid);
    ByteData.sublistView(big).setUint16(16, 2048, Endian.little);
    expect(decodeVtf(big), isNull);

    // Truncated payload
    expect(decodeVtf(Uint8List.sublistView(valid, 0, valid.length - 1)), isNull);

    // Unsupported image format (e.g. 99)
    final badFmt = Uint8List.fromList(valid);
    ByteData.sublistView(badFmt).setUint32(52, 99, Endian.little);
    expect(decodeVtf(badFmt), isNull);
  });

  test('decodes DXT1 1-bit alpha (c0 <= c1) and DXT1_ONEBITALPHA (format 20)', () {
    // c0 = 0x001F (blue), c1 = 0xF800 (red), c0 <= c1 -> 3-color + transparent black at index 3.
    // Row 0 indices: [0, 1, 2, 3] => 0xE4
    final block = Uint8List.fromList([
      0x1F, 0x00, // c0 = blue (0, 0, 255)
      0x00, 0xF8, // c1 = red (255, 0, 0)
      0xE4, 0x00, 0x00, 0x00,
    ]);
    for (final fmt in const [13, 20]) {
      final vtf = _buildVtf(minor: 2, width: 4, height: 4, format: fmt, mip0Data: block);
      final dec = decodeVtf(vtf);
      expect(dec, isNotNull, reason: 'format $fmt');
      expect(dec!.rgba.sublist(0, 4), [0, 0, 255, 255]);
      expect(dec.rgba.sublist(4, 8), [255, 0, 0, 255]);
      expect(dec.rgba.sublist(8, 12), [127, 0, 127, 255]);
      expect(dec.rgba.sublist(12, 16), [0, 0, 0, 0]);
    }
  });

  test('decodes DXT3 (format 14), RGB888 (2), BGR888 (3), and BGRX8888 (16)', () {
    // DXT3: pixel 0 alpha nibble 0x0 -> 0, pixel 1 alpha nibble 0xF -> 255, pixel 2 alpha nibble 0x8 -> 0x88 (136)
    final dxt3Block = Uint8List.fromList([
      0xF0, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, // 4-bit alphas
      0x00, 0xF8, // c0 = red
      0x1F, 0x00, // c1 = blue
      0xE4, 0x00, 0x00, 0x00, // row 0: [0, 1, 2, 3]
    ]);
    final decDxt3 = decodeVtf(_buildVtf(minor: 3, width: 4, height: 4, format: 14, mip0Data: dxt3Block, withResourceDir: true));
    expect(decDxt3, isNotNull);
    expect(decDxt3!.rgba.sublist(0, 4), [255, 0, 0, 0]);
    expect(decDxt3.rgba.sublist(4, 8), [0, 0, 255, 255]);
    expect(decDxt3.rgba.sublist(8, 12), [170, 0, 85, 136]);

    // RGB888 (2)
    final rgb = Uint8List.fromList([10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 110, 120]);
    final decRgb = decodeVtf(_buildVtf(minor: 2, width: 2, height: 2, format: 2, mip0Data: rgb));
    expect(decRgb, isNotNull);
    expect(decRgb!.rgba.sublist(0, 8), [10, 20, 30, 255, 40, 50, 60, 255]);

    // BGR888 (3)
    final bgr = Uint8List.fromList([30, 20, 10, 60, 50, 40, 90, 80, 70, 120, 110, 100]);
    final decBgr = decodeVtf(_buildVtf(minor: 2, width: 2, height: 2, format: 3, mip0Data: bgr));
    expect(decBgr, isNotNull);
    expect(decBgr!.rgba.sublist(0, 8), [10, 20, 30, 255, 40, 50, 60, 255]);

    // BGRX8888 (16) ignores X channel and outputs alpha 255
    final bgrx = Uint8List.fromList([30, 20, 10, 0, 60, 50, 40, 17, 90, 80, 70, 99, 120, 110, 100, 0]);
    final decBgrx = decodeVtf(_buildVtf(minor: 2, width: 2, height: 2, format: 16, mip0Data: bgrx));
    expect(decBgrx, isNotNull);
    expect(decBgrx!.rgba.sublist(0, 8), [10, 20, 30, 255, 40, 50, 60, 255]);
  });

  test('skips v7.2 low-res thumbnails in undecoded formats such as I8 (5) and RGB565 (4)', () {
    final rgba = Uint8List.fromList([11, 22, 33, 255, 44, 55, 66, 255, 77, 88, 99, 255, 1, 2, 3, 255]);
    // 4x4 I8 thumbnail = 16 bytes
    final vtfI8Thumb = _buildVtf(
      minor: 2,
      width: 2,
      height: 2,
      format: 0,
      mip0Data: rgba,
      lowResFormat: 5,
      lowResW: 4,
      lowResH: 4,
      lowResData: Uint8List(16),
    );
    final dec = decodeVtf(vtfI8Thumb);
    expect(dec, isNotNull);
    expect(dec!.rgba, rgba);
  });
}

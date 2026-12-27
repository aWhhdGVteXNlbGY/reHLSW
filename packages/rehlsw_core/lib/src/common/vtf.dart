/// Pure-Dart Valve Texture Format (VTF v7.2, v7.3, v7.4) decoder for largest mipmap
/// (DXT1, DXT1_ONEBITALPHA, DXT3, DXT5, BGRA8888, BGRX8888, RGBA8888, RGB888, BGR888).
library;

import 'dart:typed_data';

/// Decoded RGBA8888 image produced by [decodeVtf].
class DecodedVtf {
  const DecodedVtf({
    required this.width,
    required this.height,
    required this.rgba,
  });

  final int width;
  final int height;
  final Uint8List rgba;
}

/// Maximum texture dimension accepted by [decodeVtf] to bound memory usage.
const int vtfMaxDimension = 1024;

const int _vtfFmtRgba8888 = 0;
const int _vtfFmtRgb888 = 2;
const int _vtfFmtBgr888 = 3;
const int _vtfFmtBgra8888 = 12;
const int _vtfFmtDxt1 = 13;
const int _vtfFmtDxt3 = 14;
const int _vtfFmtDxt5 = 15;
const int _vtfFmtBgrx8888 = 16;
const int _vtfFmtDxt1OneBitAlpha = 20;
const int _vtfFmtNone = 0xFFFFFFFF;
const int _vtfFlagEnvMap = 0x00004000;

int _u16le(Uint8List b, int off) => b[off] | (b[off + 1] << 8);

int _u32le(Uint8List b, int off) =>
    b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);

int? _imageDataSize(int width, int height, int format) {
  if (width <= 0 || height <= 0) return 0;
  return switch (format) {
    _vtfFmtRgba8888 || _vtfFmtBgra8888 || _vtfFmtBgrx8888 => width * height * 4,
    _vtfFmtRgb888 || _vtfFmtBgr888 => width * height * 3,
    _vtfFmtDxt1 || _vtfFmtDxt1OneBitAlpha => ((width + 3) >> 2) * ((height + 3) >> 2) * 8,
    _vtfFmtDxt3 || _vtfFmtDxt5 => ((width + 3) >> 2) * ((height + 3) >> 2) * 16,
    _ => null,
  };
}

/// Byte size for any standard VTF format (used to skip v7.2 low-res thumbnails even in undecoded formats).
int? _lowResDataSize(int width, int height, int format) {
  final supported = _imageDataSize(width, height, format);
  if (supported != null) return supported;
  if (width <= 0 || height <= 0) return 0;
  return switch (format) {
    5 || 7 || 8 => width * height, // I8, P8, A8
    4 || 6 || 17 || 18 || 19 || 21 || 22 => width * height * 2, // RGB565, IA88, BGR565, BGRX5551, BGRA4444, BGRA5551, UV88
    9 || 10 => width * height * 3, // RGB888_BLUESCREEN, BGR888_BLUESCREEN
    1 || 11 || 23 || 26 || 27 => width * height * 4, // ABGR8888, ARGB8888, UVWQ8888, UVLX8888, R32F
    24 || 25 => width * height * 8, // RGBA16161616F, RGBA16161616
    28 => width * height * 12, // RGB323232F
    29 => width * height * 16, // RGBA32323232F
    _ => null,
  };
}

/// Decodes the largest mipmap (frame 0, face 0, slice 0) of a VTF v7.2, v7.3, or v7.4 image into RGBA8888.
/// Returns null if the data is malformed, truncated, exceeds 1024x1024, or uses an unsupported format.
DecodedVtf? decodeVtf(Uint8List bytes) {
  if (bytes.length < 64) return null;
  // Signature: "VTF\0"
  if (bytes[0] != 0x56 || bytes[1] != 0x54 || bytes[2] != 0x46 || bytes[3] != 0x00) {
    return null;
  }
  final major = _u32le(bytes, 4);
  final minor = _u32le(bytes, 8);
  if (major != 7 || (minor != 2 && minor != 3 && minor != 4)) return null;

  final headerSize = _u32le(bytes, 12);
  if (headerSize < 64 || headerSize > bytes.length) return null;

  final width = _u16le(bytes, 16);
  final height = _u16le(bytes, 18);
  if (width < 1 || width > vtfMaxDimension || height < 1 || height > vtfMaxDimension) {
    return null;
  }

  final flags = _u32le(bytes, 20);
  final frames = _u16le(bytes, 24);
  if (frames < 1 || frames > 4096) return null;

  final highResFormat = _u32le(bytes, 52);
  final mip0Bytes = _imageDataSize(width, height, highResFormat);
  if (mip0Bytes == null || mip0Bytes <= 0) return null;

  final mipmapCount = bytes[56];
  if (mipmapCount < 1 || mipmapCount > 16) return null;

  final lowResFormat = _u32le(bytes, 57);
  final lowResW = bytes[61];
  final lowResH = bytes[62];

  var depth = 1;
  if (headerSize >= 65 && bytes.length >= 65) {
    final rawDepth = _u16le(bytes, 63);
    if (rawDepth > 64) return null;
    if (rawDepth > 0) depth = rawDepth;
  }

  final faces = (flags & _vtfFlagEnvMap) != 0 ? 6 : 1;

  int? highResOffset;
  if (minor >= 3 && headerSize >= 80 && bytes.length >= 80) {
    final numResources = _u32le(bytes, 68);
    if (numResources > 64 || 80 + numResources * 8 > headerSize || 80 + numResources * 8 > bytes.length) {
      return null;
    }
    for (var i = 0; i < numResources; i++) {
      final p = 80 + i * 8;
      // High-res image resource tag: 0x30, 0x00, 0x00
      if (bytes[p] == 0x30 && bytes[p + 1] == 0x00 && bytes[p + 2] == 0x00) {
        final rsrcFlags = bytes[p + 3];
        if ((rsrcFlags & 0x02) != 0) return null; // inline-data flag not valid for high-res image
        highResOffset = _u32le(bytes, p + 4);
        break;
      }
    }
  }

  if (highResOffset == null) {
    var thumbBytes = 0;
    if (lowResFormat != _vtfFmtNone && lowResW > 0 && lowResH > 0) {
      final sz = _lowResDataSize(lowResW, lowResH, lowResFormat);
      if (sz == null) return null;
      thumbBytes = sz;
    }
    highResOffset = headerSize + thumbBytes;
  }

  if (highResOffset < headerSize || highResOffset > bytes.length) return null;

  // VTF stores mipmaps from smallest (mipmapCount - 1) to largest (0).
  var smallerBytes = 0;
  for (var m = mipmapCount - 1; m >= 1; m--) {
    final mw = width >> m;
    final mh = height >> m;
    final md = depth >> m;
    final w = mw > 0 ? mw : 1;
    final h = mh > 0 ? mh : 1;
    final d = md > 0 ? md : 1;
    final sliceSz = _imageDataSize(w, h, highResFormat);
    if (sliceSz == null) return null;
    final mipTotal = sliceSz * frames * faces * d;
    if (mipTotal < 0 || smallerBytes + mipTotal > bytes.length) return null;
    smallerBytes += mipTotal;
  }

  final mip0Offset = highResOffset + smallerBytes;
  if (mip0Offset < highResOffset || mip0Offset + mip0Bytes > bytes.length) {
    return null;
  }

  final rgba = Uint8List(width * height * 4);
  switch (highResFormat) {
    case _vtfFmtRgba8888:
      rgba.setRange(0, mip0Bytes, bytes, mip0Offset);
    case _vtfFmtRgb888:
      _decodeRgb888(bytes, mip0Offset, width * height, rgba);
    case _vtfFmtBgr888:
      _decodeBgr888(bytes, mip0Offset, width * height, rgba);
    case _vtfFmtBgra8888:
      _decodeBgra8888(bytes, mip0Offset, width * height, rgba);
    case _vtfFmtBgrx8888:
      _decodeBgrx8888(bytes, mip0Offset, width * height, rgba);
    case _vtfFmtDxt1 || _vtfFmtDxt1OneBitAlpha:
      _decodeDxt1(bytes, mip0Offset, width, height, rgba);
    case _vtfFmtDxt3:
      _decodeDxt3(bytes, mip0Offset, width, height, rgba);
    case _vtfFmtDxt5:
      _decodeDxt5(bytes, mip0Offset, width, height, rgba);
    default:
      return null;
  }
  return DecodedVtf(width: width, height: height, rgba: rgba);
}

void _decodeRgb888(Uint8List src, int offset, int pixelCount, Uint8List dst) {
  var si = offset;
  var di = 0;
  for (var i = 0; i < pixelCount; i++) {
    dst[di] = src[si];
    dst[di + 1] = src[si + 1];
    dst[di + 2] = src[si + 2];
    dst[di + 3] = 255;
    si += 3;
    di += 4;
  }
}

void _decodeBgr888(Uint8List src, int offset, int pixelCount, Uint8List dst) {
  var si = offset;
  var di = 0;
  for (var i = 0; i < pixelCount; i++) {
    dst[di] = src[si + 2];
    dst[di + 1] = src[si + 1];
    dst[di + 2] = src[si];
    dst[di + 3] = 255;
    si += 3;
    di += 4;
  }
}

void _decodeBgra8888(Uint8List src, int offset, int pixelCount, Uint8List dst) {
  var si = offset;
  var di = 0;
  for (var i = 0; i < pixelCount; i++) {
    dst[di] = src[si + 2];
    dst[di + 1] = src[si + 1];
    dst[di + 2] = src[si];
    dst[di + 3] = src[si + 3];
    si += 4;
    di += 4;
  }
}

void _decodeBgrx8888(Uint8List src, int offset, int pixelCount, Uint8List dst) {
  var si = offset;
  var di = 0;
  for (var i = 0; i < pixelCount; i++) {
    dst[di] = src[si + 2];
    dst[di + 1] = src[si + 1];
    dst[di + 2] = src[si];
    dst[di + 3] = 255;
    si += 4;
    di += 4;
  }
}

void _decodeDxt1(Uint8List src, int offset, int width, int height, Uint8List dst) {
  final blocksX = (width + 3) >> 2;
  final blocksY = (height + 3) >> 2;
  var p = offset;
  final cr = Uint8List(4);
  final cg = Uint8List(4);
  final cb = Uint8List(4);
  final ca = Uint8List(4)
    ..[0] = 255
    ..[1] = 255
    ..[2] = 255;

  for (var by = 0; by < blocksY; by++) {
    final yBase = by << 2;
    for (var bx = 0; bx < blocksX; bx++) {
      final xBase = bx << 2;
      final c0 = _u16le(src, p);
      final c1 = _u16le(src, p + 2);
      final bits = _u32le(src, p + 4);
      p += 8;

      final r0 = ((c0 >> 11) & 0x1F);
      final g0 = ((c0 >> 5) & 0x3F);
      final b0 = (c0 & 0x1F);
      cr[0] = (r0 << 3) | (r0 >> 2);
      cg[0] = (g0 << 2) | (g0 >> 4);
      cb[0] = (b0 << 3) | (b0 >> 2);

      final r1 = ((c1 >> 11) & 0x1F);
      final g1 = ((c1 >> 5) & 0x3F);
      final b1 = (c1 & 0x1F);
      cr[1] = (r1 << 3) | (r1 >> 2);
      cg[1] = (g1 << 2) | (g1 >> 4);
      cb[1] = (b1 << 3) | (b1 >> 2);

      if (c0 > c1) {
        cr[2] = (2 * cr[0] + cr[1] + 1) ~/ 3;
        cg[2] = (2 * cg[0] + cg[1] + 1) ~/ 3;
        cb[2] = (2 * cb[0] + cb[1] + 1) ~/ 3;
        cr[3] = (cr[0] + 2 * cr[1] + 1) ~/ 3;
        cg[3] = (cg[0] + 2 * cg[1] + 1) ~/ 3;
        cb[3] = (cb[0] + 2 * cb[1] + 1) ~/ 3;
        ca[3] = 255;
      } else {
        cr[2] = (cr[0] + cr[1]) >> 1;
        cg[2] = (cg[0] + cg[1]) >> 1;
        cb[2] = (cb[0] + cb[1]) >> 1;
        cr[3] = 0;
        cg[3] = 0;
        cb[3] = 0;
        ca[3] = 0;
      }

      for (var py = 0; py < 4; py++) {
        final y = yBase + py;
        if (y >= height) break;
        final rowOff = y * width;
        final rowBits = bits >> (py * 8);
        for (var px = 0; px < 4; px++) {
          final x = xBase + px;
          if (x >= width) break;
          final idx = (rowBits >> (px * 2)) & 0x03;
          final di = (rowOff + x) << 2;
          dst[di] = cr[idx];
          dst[di + 1] = cg[idx];
          dst[di + 2] = cb[idx];
          dst[di + 3] = ca[idx];
        }
      }
    }
  }
}

void _decodeDxt3(Uint8List src, int offset, int width, int height, Uint8List dst) {
  final blocksX = (width + 3) >> 2;
  final blocksY = (height + 3) >> 2;
  var p = offset;
  final cr = Uint8List(4);
  final cg = Uint8List(4);
  final cb = Uint8List(4);

  for (var by = 0; by < blocksY; by++) {
    final yBase = by << 2;
    for (var bx = 0; bx < blocksX; bx++) {
      final xBase = bx << 2;
      final aBase = p;
      final c0 = _u16le(src, p + 8);
      final c1 = _u16le(src, p + 10);
      final cBits = _u32le(src, p + 12);
      p += 16;

      final r0 = ((c0 >> 11) & 0x1F);
      final g0 = ((c0 >> 5) & 0x3F);
      final b0 = (c0 & 0x1F);
      cr[0] = (r0 << 3) | (r0 >> 2);
      cg[0] = (g0 << 2) | (g0 >> 4);
      cb[0] = (b0 << 3) | (b0 >> 2);

      final r1 = ((c1 >> 11) & 0x1F);
      final g1 = ((c1 >> 5) & 0x3F);
      final b1 = (c1 & 0x1F);
      cr[1] = (r1 << 3) | (r1 >> 2);
      cg[1] = (g1 << 2) | (g1 >> 4);
      cb[1] = (b1 << 3) | (b1 >> 2);

      cr[2] = (2 * cr[0] + cr[1] + 1) ~/ 3;
      cg[2] = (2 * cg[0] + cg[1] + 1) ~/ 3;
      cb[2] = (2 * cb[0] + cb[1] + 1) ~/ 3;
      cr[3] = (cr[0] + 2 * cr[1] + 1) ~/ 3;
      cg[3] = (cg[0] + 2 * cg[1] + 1) ~/ 3;
      cb[3] = (cb[0] + 2 * cb[1] + 1) ~/ 3;

      for (var py = 0; py < 4; py++) {
        final y = yBase + py;
        if (y >= height) break;
        final rowOff = y * width;
        final rowCBits = cBits >> (py * 8);
        for (var px = 0; px < 4; px++) {
          final x = xBase + px;
          if (x >= width) break;
          final k = py * 4 + px;
          final aByte = src[aBase + (k >> 1)];
          final aNibble = (k & 1) == 0 ? (aByte & 0x0F) : ((aByte >> 4) & 0x0F);
          final cIdx = (rowCBits >> (px * 2)) & 0x03;
          final di = (rowOff + x) << 2;
          dst[di] = cr[cIdx];
          dst[di + 1] = cg[cIdx];
          dst[di + 2] = cb[cIdx];
          dst[di + 3] = (aNibble << 4) | aNibble;
        }
      }
    }
  }
}

void _decodeDxt5(Uint8List src, int offset, int width, int height, Uint8List dst) {
  final blocksX = (width + 3) >> 2;
  final blocksY = (height + 3) >> 2;
  var p = offset;
  final alphas = Uint8List(8);
  final cr = Uint8List(4);
  final cg = Uint8List(4);
  final cb = Uint8List(4);

  for (var by = 0; by < blocksY; by++) {
    final yBase = by << 2;
    for (var bx = 0; bx < blocksX; bx++) {
      final xBase = bx << 2;
      final a0 = src[p];
      final a1 = src[p + 1];
      alphas[0] = a0;
      alphas[1] = a1;
      if (a0 > a1) {
        alphas[2] = (6 * a0 + 1 * a1 + 3) ~/ 7;
        alphas[3] = (5 * a0 + 2 * a1 + 3) ~/ 7;
        alphas[4] = (4 * a0 + 3 * a1 + 3) ~/ 7;
        alphas[5] = (3 * a0 + 4 * a1 + 3) ~/ 7;
        alphas[6] = (2 * a0 + 5 * a1 + 3) ~/ 7;
        alphas[7] = (1 * a0 + 6 * a1 + 3) ~/ 7;
      } else {
        alphas[2] = (4 * a0 + 1 * a1 + 2) ~/ 5;
        alphas[3] = (3 * a0 + 2 * a1 + 2) ~/ 5;
        alphas[4] = (2 * a0 + 3 * a1 + 2) ~/ 5;
        alphas[5] = (1 * a0 + 4 * a1 + 2) ~/ 5;
        alphas[6] = 0;
        alphas[7] = 255;
      }
      // 48-bit alpha index table split into two 24-bit ints (safe on both VM and JS).
      final aBitsLo = src[p + 2] | (src[p + 3] << 8) | (src[p + 4] << 16);
      final aBitsHi = src[p + 5] | (src[p + 6] << 8) | (src[p + 7] << 16);

      final c0 = _u16le(src, p + 8);
      final c1 = _u16le(src, p + 10);
      final cBits = _u32le(src, p + 12);
      p += 16;

      final r0 = ((c0 >> 11) & 0x1F);
      final g0 = ((c0 >> 5) & 0x3F);
      final b0 = (c0 & 0x1F);
      cr[0] = (r0 << 3) | (r0 >> 2);
      cg[0] = (g0 << 2) | (g0 >> 4);
      cb[0] = (b0 << 3) | (b0 >> 2);

      final r1 = ((c1 >> 11) & 0x1F);
      final g1 = ((c1 >> 5) & 0x3F);
      final b1 = (c1 & 0x1F);
      cr[1] = (r1 << 3) | (r1 >> 2);
      cg[1] = (g1 << 2) | (g1 >> 4);
      cb[1] = (b1 << 3) | (b1 >> 2);

      cr[2] = (2 * cr[0] + cr[1] + 1) ~/ 3;
      cg[2] = (2 * cg[0] + cg[1] + 1) ~/ 3;
      cb[2] = (2 * cb[0] + cb[1] + 1) ~/ 3;
      cr[3] = (cr[0] + 2 * cr[1] + 1) ~/ 3;
      cg[3] = (cg[0] + 2 * cg[1] + 1) ~/ 3;
      cb[3] = (cb[0] + 2 * cb[1] + 1) ~/ 3;

      for (var py = 0; py < 4; py++) {
        final y = yBase + py;
        if (y >= height) break;
        final rowOff = y * width;
        final rowCBits = cBits >> (py * 8);
        for (var px = 0; px < 4; px++) {
          final x = xBase + px;
          if (x >= width) break;
          final bitIdx = (py * 4 + px) * 3;
          final aIdx = bitIdx < 24
              ? (aBitsLo >> bitIdx) & 0x07
              : (aBitsHi >> (bitIdx - 24)) & 0x07;
          final cIdx = (rowCBits >> (px * 2)) & 0x03;
          final di = (rowOff + x) << 2;
          dst[di] = cr[cIdx];
          dst[di + 1] = cg[cIdx];
          dst[di + 2] = cb[cIdx];
          dst[di + 3] = alphas[aIdx];
        }
      }
    }
  }
}

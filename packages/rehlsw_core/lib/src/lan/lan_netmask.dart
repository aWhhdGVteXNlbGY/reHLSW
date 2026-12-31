/// The masks of the own IPv4 networks (09-lan N49, N50), read from what the system tells: the Windows table of GetIpAddrTable,
/// the Linux routing table /proc/net/route. Parsing only; the reading is in io.dart. Bounded: 256 rows.
library;

import 'dart:typed_data';

const int maxNetRows = 256;

bool _usable(int a) => a != 0 && (a >> 24) != 127 && (a >> 24) != 0;
bool _isLinkLocalU32(int a) => ((a >> 24) & 255) == 169 && ((a >> 16) & 255) == 254;
String _v4(int a) => '${(a >> 24) & 255}.${(a >> 16) & 255}.${(a >> 8) & 255}.${a & 255}';

/// A mask of contiguous ones from the top (255.255.252.0 yes, 255.0.255.0 no).
bool validMask(int m) {
  if (m == 0) return false;
  final inv = ~m & 0xffffffff;
  return inv & (inv + 1) == 0;
}

/// MIB_IPADDRTABLE: dwNumEntries, then rows of 24 bytes (dwAddr, dwIndex, dwMask, dwBCastAddr, dwReasmSize, two shorts); addresses
/// in network order. (address, mask) of every usable row.
List<(String, String)> parseIpAddrTable(Uint8List b) {
  if (b.length < 4) return const [];
  final bd = ByteData.sublistView(b);
  final n = bd.getUint32(0, Endian.little);
  final out = <(String, String)>[];
  for (var i = 0; i < n && i < maxNetRows && 4 + 24 * i + 24 <= b.length; i++) {
    final o = 4 + 24 * i;
    final addr = bd.getUint32(o, Endian.big), mask = bd.getUint32(o + 8, Endian.big);
    if (_usable(addr) && validMask(mask)) out.add((_v4(addr), _v4(mask)));
  }
  return out;
}

/// Usable non-loopback non-link-local IPv4 address for Windows interface [ifIndex] in a `GetIpAddrTable` buffer.
/// Prefers primary addresses (`MIB_IPADDR_PRIMARY = 0x0001`) and skips disconnected or deleted entries.
String? ipForWinIfIndex(Uint8List b, int ifIndex) {
  if (b.length < 4) return null;
  final bd = ByteData.sublistView(b);
  final n = bd.getUint32(0, Endian.little);
  String? fallback;
  for (var i = 0; i < n && i < maxNetRows && 4 + 24 * i + 24 <= b.length; i++) {
    final o = 4 + 24 * i;
    if (bd.getUint32(o + 4, Endian.little) != ifIndex) continue;
    final addr = bd.getUint32(o, Endian.big);
    final mask = bd.getUint32(o + 8, Endian.big);
    final wType = bd.getUint16(o + 22, Endian.little);
    if ((wType & 0x0048) != 0) continue; // MIB_IPADDR_DISCONNECTED | MIB_IPADDR_DELETED
    if (!_usable(addr) || _isLinkLocalU32(addr) || !validMask(mask)) continue;
    final ip = _v4(addr);
    if ((wType & 0x0001) != 0) return ip; // MIB_IPADDR_PRIMARY
    fallback ??= ip;
  }
  return fallback;
}

/// Interface name of the active IPv4 default route (`0.0.0.0/0`, lowest metric) from Linux `/proc/net/route`.
String? defaultRouteIfaceFromProcRoute(String route) {
  String? bestIface;
  int? bestMetric;
  for (final line in route.split('\n').skip(1).take(maxNetRows)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 8) continue;
    if (f[1] != '00000000' || f[7] != '00000000') continue;
    final flags = int.tryParse(f[3], radix: 16);
    if (flags == null || (flags & 1) == 0) continue; // RTF_UP
    final metric = int.tryParse(f[6]) ?? 999999;
    if (bestMetric == null || metric < bestMetric) {
      bestMetric = metric;
      bestIface = f[0];
    }
  }
  return bestIface;
}

/// Interface name of the best active (`RTF_UP`) IPv4 route matching [probeDest] in Linux `/proc/net/route`,
/// selecting longest mask prefix first and then lowest metric.
String? routeIfaceFromProcRoute(String route, String probeDest) {
  final parts = probeDest.trim().split('.');
  if (parts.length != 4) return null;
  final octets = <int>[];
  for (final p in parts) {
    final n = int.tryParse(p);
    if (n == null || n < 0 || n > 255) return null;
    octets.add(n);
  }
  final target = (octets[0] << 24) | (octets[1] << 16) | (octets[2] << 8) | octets[3];
  int swap(int x) => ((x & 0xff) << 24) | ((x >> 8 & 0xff) << 16) | ((x >> 16 & 0xff) << 8) | (x >> 24 & 0xff);

  String? bestIface;
  int bestMask = -1;
  int bestMetric = 1 << 30;
  for (final line in route.split('\n').skip(1).take(maxNetRows)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 8) continue;
    final flags = int.tryParse(f[3], radix: 16);
    if (flags == null || (flags & 1) == 0) continue; // RTF_UP
    if (f[1].length != 8 || f[7].length != 8) continue;
    final dRaw = int.tryParse(f[1], radix: 16);
    final mRaw = int.tryParse(f[7], radix: 16);
    if (dRaw == null || mRaw == null) continue;
    final dest = swap(dRaw);
    final mask = swap(mRaw);
    if (mask != 0 && !validMask(mask)) continue;
    if ((target & mask) != (dest & mask)) continue;
    final metric = int.tryParse(f[6]) ?? 999999;
    if (mask > bestMask || (mask == bestMask && metric < bestMetric)) {
      bestMask = mask;
      bestMetric = metric;
      bestIface = f[0];
    }
  }
  return bestIface;
}

/// The mask of each own address from /proc/net/route (Destination and Mask in hex, little endian): the narrowest route whose
/// network holds the address; an address without one gets none.
List<(String, String)> masksFromProcRoute(String route, List<String> own) {
  final routes = <(int, int)>[];
  for (final line in route.split('\n').skip(1).take(maxNetRows)) {
    final f = line.trim().split(RegExp(r'\s+'));
    if (f.length < 8) continue;
    final d = int.tryParse(f[1], radix: 16), m = int.tryParse(f[7], radix: 16);
    if (d == null || m == null || f[1].length != 8 || f[7].length != 8) continue;
    int swap(int x) => ((x & 0xff) << 24) | ((x >> 8 & 0xff) << 16) | ((x >> 16 & 0xff) << 8) | (x >> 24 & 0xff);
    final dd = swap(d), mm = swap(m);
    if (dd != 0 && validMask(mm)) routes.add((dd, mm));
  }
  final out = <(String, String)>[];
  for (final ip in own.take(maxNetRows)) {
    final p = ip.split('.');
    if (p.length != 4) continue;
    final b = p.map(int.tryParse).toList();
    if (b.any((x) => x == null || x < 0 || x > 255)) continue;
    final a = (b[0]! << 24) | (b[1]! << 16) | (b[2]! << 8) | b[3]!;
    if (!_usable(a)) continue;
    int? best;
    for (final (d, m) in routes) {
      if (a & m == d && (best == null || m > best)) best = m;
    }
    if (best != null) out.add((ip, _v4(best)));
  }
  return out;
}

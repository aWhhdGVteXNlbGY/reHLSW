/// Quake 2: "status" (02-queries q2).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'family.dart';
import 'goldsrc.dart' show ff4;
import 'record.dart';

final Uint8List q2Status = concatBytes([ff4, latin1Bytes('status\n')]);
final RegExp _playerLine = RegExp(r'^(-?\d+) (-?\d+) "(.*)"');
final RegExp _q2VersionLikeRx = RegExp(r'^v?\d+\.\d+', caseSensitive: false);

String _q2Text(String s) => decodeQuakeCharset(rawText(s, RawText.quake));
Map<String, String> _q2KeyVals(String s) => keyVals(s)..updateAll((_, v) => _q2Text(v));

String _q2Mode(GameDef d, Map<String, String> kq) {
  final gn = sOf(kq, 'gamename').trim();
  if (gn.isEmpty) return '';
  final gd = sOf(kq, 'gamedir').trim();
  if (gd.isNotEmpty && gn.toLowerCase() == gd.toLowerCase()) return '';
  if (_q2VersionLikeRx.hasMatch(gn)) return '';
  if (gn.toLowerCase() == 'baseq2') return '';
  return tableMode(d, gn);
}

class Quake2Family extends QueryFamily {
  @override
  String get name => 'q2';
  @override
  List<Uint8List> probes(GameDef d) => [q2Status];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (r.length < 12 || r[4] != 0x70) return null;
    final ls = latin1Of(r, 4).split('\n');
    if (ls.length < 2 || ls[0] != 'print') return null;
    final kq = _q2KeyVals(ls[1]);
    final np = ls.skip(2).where((l) => l.contains('"')).length;
    return ServerRecord(
      name: sOf(kq, 'hostname'),
      game: d.name,
      players: np,
      max: iOf(kq, 'maxclients'),
      map: sOf(kq, 'mapname'),
      pingMs: pingMs,
      host: from.host,
      port: from.port,
      password: iOf(kq, 'needpass') > 0,
      folder: sOf(kq, 'gamedir'),
      proto: iOf(kq, 'protocol'),
      mode: _q2Mode(d, kq),
      version: sOf(kq, 'version'),
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    final res = c.res;
    await c.udp.send(q2Status);
    final fa = [0];
    final pk = await collect(
      c.udp,
      500,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: (x) => x.length > 8 && x[4] == 0x70,
    );
    Uint8List? b;
    for (final x in pk) {
      if (x.length > 8 && x[4] == 0x70) {
        b = x;
        break;
      }
    }
    if (b == null) return;
    final ls = latin1Of(b, 4).split('\n');
    if (ls.length < 2) return;
    final parts = ls[1].split(r'\');
    for (var i = 1; i + 1 < parts.length; i += 2) {
      res.rules.add((parts[i], _q2Text(parts[i + 1])));
    }
    for (final ln in ls.skip(2).take(1024)) {
      final m = _playerLine.firstMatch(ln);
      if (m != null) res.players.add(PlayerInfo(_q2Text(m.group(3)!), TextSafe.toInt(m.group(1)), m.group(2)!));
    }
    final q2i = parseSafe(this, c.d, b, c.ep, fa[0]);
    res.info = q2i?.copyWith(players: res.players.length, queryPort: c.qport);
  }
}

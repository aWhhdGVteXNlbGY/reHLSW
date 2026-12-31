/// GameSpy 3 and 4 (Battlefield 2 and others): binary request, NUL separated answer, split packets (02-queries gs3, gs3-split).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/text.dart';
import 'family.dart';
import 'gs1.dart' show Gamespy1Family, gs1Mod, gs1Password, gs1Status;
import 'record.dart';

final Uint8List gs3Probe = Uint8List.fromList([0xFE, 0xFD, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00]);
final Uint8List gs3Detail = Uint8List.fromList([0xFE, 0xFD, 0x00, 0x00, 0x00, 0x00, 0x00, 0xFF, 0xFF, 0xFF, 0x01]);
final Uint8List gs3Challenge = Uint8List.fromList([0xFE, 0xFD, 0x09, 0x10, 0x20, 0x30, 0x40]);
const int gs3MaxPackets = 16, gs3MaxRules = 400, gs3MaxColumn = 256, gs3MaxColumns = 64, gs3MaxKeys = 400;

/// Builds a GameSpy 3 full-info request from a 0x09 challenge reply (`09 <4-byte id> <ascii int>\0`).
Uint8List? gs3ChallengeFollowup(Uint8List reply) {
  if (reply.length < 6 || reply[0] != 0x09) return null;
  final end = reply.indexOf(0, 5);
  final txt = latin1Of(reply, 5, end < 0 ? reply.length : end).trim();
  final ch = int.tryParse(txt);
  if (ch == null) return null;
  return Uint8List.fromList([
    0xFE,
    0xFD,
    0x00,
    reply[1],
    reply[2],
    reply[3],
    reply[4],
    (ch >> 24) & 0xFF,
    (ch >> 16) & 0xFF,
    (ch >> 8) & 0xFF,
    ch & 0xFF,
    0xFF,
    0xFF,
    0xFF,
    0x01,
  ]);
}

/// The key/value pairs after 00 + 4 id bytes (and "splitnum" + 2 bytes).
(Map<String, String>, List<(String, String)>, int) _pairs(Uint8List r) {
  var p = 5;
  final probe = ByteReader(r, 5);
  if (probe.cstr() == 'splitnum') p = probe.pos + 2;
  final rd = ByteReader(r, p);
  final kv = ciMap<String>();
  final list = <(String, String)>[];
  while (rd.pos < r.length && list.length < gs3MaxKeys) {
    final k = rd.cstr();
    if (k.isEmpty) break;
    final v = rd.cstr();
    kv[k] = v;
    list.add((k, v));
  }
  return (kv, list, rd.pos);
}

bool _isSplit(Uint8List b) {
  if (b.length <= 16 || b[0] != 0) return false;
  try {
    return ByteReader(b, 5).cstr() == 'splitnum';
  } on PacketError {
    return false;
  }
}

(List<(String, String)>, List<PlayerInfo>) _parseSplit(List<Uint8List> packets) {
  final rules = <(String, String)>[];
  final cols = <String, Map<int, String>>{};
  final split = <int, Uint8List>{};
  for (final b in packets) {
    if (!_isSplit(b)) continue;
    split.putIfAbsent(b[14] & 0x7F, () => b);
  }
  final idxs = split.keys.toList()..sort();
  for (final idx in idxs.take(gs3MaxPackets)) {
    final b = split[idx]!;
    final rd = ByteReader(b, 16);
    try {
      if (idx == 0) {
        while (rd.pos < b.length) {
          final k = rd.cstr();
          if (k.isEmpty) break;
          final v = rd.cstr();
          if (rules.length < gs3MaxRules) rules.add((k, v));
        }
      }
      while (rd.pos < b.length) {
        // 01 players, 02 teams (02 rule 52): a section mark before the columns; a column name starts with a letter
        if (b[rd.pos] == 1 || b[rd.pos] == 2) {
          rd.pos++;
          continue;
        }
        final name = rd.cstr();
        // an empty name ends a section; the teams section (02) may follow it
        if (name.isEmpty && rd.pos < b.length && (b[rd.pos] == 1 || b[rd.pos] == 2)) continue;
        if (name.isEmpty || rd.pos >= b.length) break;
        var at = b[rd.pos++];
        final colKey = name.toLowerCase();
        final col = cols[colKey] ?? (cols.length < gs3MaxColumns ? (cols[colKey] = <int, String>{}) : null);
        while (rd.pos < b.length) {
          final v = rd.cstr();
          if (v.isEmpty) break;
          if (col != null && col.length < gs3MaxColumn) col[at++] = v;
        }
      }
    } on PacketError {
      // columns up to the cut
    }
  }
  final players = <PlayerInfo>[];
  final names = cols['player_'] ?? cols['playername_'];
  if (names != null) {
    final ids = names.keys.toList()..sort();
    for (final i in ids.take(gs3MaxColumn)) {
      String col(String c) => cols[c]?[i] ?? '';
      final sc = col('score_').isNotEmpty ? col('score_') : col('frags_');
      players.add(PlayerInfo(TextSafe.clean(names[i]!.trim(), 64), tryInt(sc) ?? 0, col('ping_'),
          team: col('team_'), deaths: tryInt(col('deaths_'))));
    }
  }
  final teamNames = cols['team_t'];
  final names2 = teamNames == null ? const <String>[] : [for (final k in teamNames.keys.toList()..sort()) teamNames[k]!];
  return (rules, gs3NameTeams(players, names2));
}

/// Tracks GameSpy 3 split packets until every index `0..last` (marked by bit 0x80 on byte 14) has arrived,
/// or exits immediately on a non-split 0x00 reply or 0x09 challenge.
class _Gs3SplitTracker {
  final Set<int> _seen = <int>{};
  int? _lastIdx;

  bool isDone(Uint8List b) {
    if (b.length >= 6 && b[0] == 0x09) return true;
    if (b.length <= 12 || b[0] != 0) return false;
    if (!_isSplit(b)) return true;
    final numByte = b[14];
    final idx = numByte & 0x7F;
    _seen.add(idx);
    if ((numByte & 0x80) != 0) {
      _lastIdx = idx;
    }
    final last = _lastIdx;
    if (last == null) return false;
    for (var i = 0; i <= last; i++) {
      if (!_seen.contains(i)) return false;
    }
    return true;
  }
}

/// Team numbers of [players] named by [teams] (`team_t`): number N names team N, or N - 1 when no player has 0
/// (Battlefield counts from 1); a number without a name stays as sent (02 rule 52).
List<PlayerInfo> gs3NameTeams(List<PlayerInfo> players, List<String> teams) {
  if (teams.isEmpty) return players;
  final fromOne = !players.any((p) => tryInt(p.team) == 0);
  String named(String raw) {
    final n = tryInt(raw);
    if (n == null) return raw;
    final i = fromOne ? n - 1 : n;
    if (i < 0 || i >= teams.length) return raw;
    final t = TextSafe.clean(teams[i].trim(), 32);
    if (t.isEmpty) return raw;
    return t.toLowerCase() == 'pac' ? 'PAC' : t;
  }
  return [for (final p in players) PlayerInfo(p.name, p.score, p.ping, team: named(p.team), deaths: p.deaths)];
}

class Gamespy3Family extends QueryFamily {
  @override
  String get name => 'gs3';
  @override
  List<Uint8List> probes(GameDef d) => d.key == 'swat4' ? [gs3Probe, gs1Status] : [gs3Probe];
  @override
  List<Uint8List> lastProbes(GameDef d) => [gs3Challenge];

  static String _mapOf(GameDef d, Map<String, String> kv) {
    if (d.key == 'ut3') {
      final utMap = sOf(kv, 'p1073741825');
      if (utMap.isNotEmpty) return utMap;
    }
    return sOf(kv, 'mapname');
  }

  static String _modeOf(GameDef d, Map<String, String> kv) {
    if (d.key == 'ut3') {
      final utMode = sOf(kv, 's32779');
      if (utMode.isNotEmpty) return tableMode(d, utMode);
    }
    return tableMode(d, sOf(kv, 'gametype'));
  }

  @override
  int queryPort(GameDef d, int gamePort) => switch (d.key) {
        'swat4' || 'armedassault' || 'tribesvengeance' => gamePort + 1,
        'stalker' => gamePort + 2,
        'ut3' when gamePort == 7777 => 6500,
        'battlefield2' when gamePort == 16567 => 29900,
        'battlefield2142' when gamePort == 16567 || gamePort == 17567 => 29900,
        'bfvietnam' when gamePort == 15567 => 23000,
        'vietcong2' when gamePort == 5425 => 19967,
        _ => gamePort,
      };

  @override
  bool get mayChallenge => true;

  @override
  Uint8List? challengeFor(Uint8List reply) => gs3ChallengeFollowup(reply);

  static ServerRecord _cleanSwat4Record(ServerRecord r) => r.copyWith(
        name: stripSwat4Tags(r.name),
        map: stripSwat4Tags(r.map),
      );

  static void _cleanSwat4Result(LiveResult res) {
    if (res.info != null) res.info = _cleanSwat4Record(res.info!);
    if (res.players.isNotEmpty) {
      res.players = [
        for (final p in res.players)
          PlayerInfo(stripSwat4Tags(p.name), p.score, p.ping, team: p.team, deaths: p.deaths),
      ];
    }
  }

  Future<void> _swat4Gs1Live(LiveContext c) async {
    await Gamespy1Family().liveStatus(c);
    if (c.isCancelled) return;
    _cleanSwat4Result(c.res);
  }

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (d.key == 'swat4' && r.isNotEmpty && r[0] == 0x5C) {
      final gs1Rec = Gamespy1Family().parse(d, r, from, pingMs);
      return gs1Rec == null ? null : _cleanSwat4Record(gs1Rec);
    }
    if (r.length < 12 || r[0] != 0x00) return null;
    final (kv, _, _) = _pairs(r);
    if (!kv.containsKey('hostname')) return null;
    var port = iOf(kv, 'hostport');
    if (port < 1 || port > 65535) port = from.port;
    final rec = ServerRecord(
      name: sOf(kv, 'hostname'),
      game: d.name,
      players: iOf(kv, 'numplayers'),
      max: iOf(kv, 'maxplayers'),
      map: _mapOf(d, kv),
      pingMs: pingMs,
      host: from.host,
      port: port,
      password: gs1Password(sOf(kv, 'password')),
      folder: gs1Mod(kv, gameKey: d.key),
      mode: _modeOf(d, kv),
      queryPort: from.port,
      version: sOf(kv, 'gamever'),
      gameKey: sOf(kv, 'gamename'),
      raw: kv,
    );
    return d.key == 'swat4' ? _cleanSwat4Record(rec) : rec;
  }

  @override
  Future<void> live(LiveContext c) async {
    final res = c.res;
    final isSwat4 = c.d.key == 'swat4';
    if (isSwat4 && c.env.gate.isSwat4Gs1(c.ip, c.qport)) {
      await _swat4Gs1Live(c);
      if (c.isCancelled || res.info != null) return;
      c.env.gate.clearSwat4Gs1(c.ip, c.qport);
    }
    await c.udp.send(gs3Detail);
    c.sw.restart();
    final fa = [0];
    var pk = await collect(
      c.udp,
      600,
      firstMs: isSwat4 ? 900 : 1800,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: _Gs3SplitTracker().isDone,
    );
    if (c.isCancelled) return;
    Uint8List? r0;
    Uint8List? chReply;
    for (final b in pk) {
      if (b.length > 12 && b[0] == 0) {
        r0 = b;
        break;
      }
      if (b.length >= 6 && b[0] == 0x09) chReply ??= b;
    }
    if (r0 == null && chReply == null && isSwat4) {
      await _swat4Gs1Live(c);
      if (!c.isCancelled && res.info != null) {
        c.env.gate.markSwat4Gs1(c.ip, c.qport);
        return;
      }
    }
    // Modern GameSpy 3/4 servers require a 0x09 challenge before answering with full info.
    if (r0 == null) {
      if (chReply == null) {
        await c.udp.send(gs3Challenge);
        c.sw.restart();
        final cpk = await collect(
          c.udp,
          450,
          sw: c.sw,
          first: fa,
          cancel: c.cancel,
          isLast: (b) => b.length >= 6 && b[0] == 0x09,
        );
        if (c.isCancelled) return;
        for (final b in cpk) {
          if (b.length >= 6 && b[0] == 0x09) {
            chReply = b;
            break;
          }
        }
      }
      final req = chReply == null ? null : gs3ChallengeFollowup(chReply);
      if (req != null) {
        fa[0] = 0;
        await c.udp.send(req);
        c.sw.restart();
        pk = await collect(
          c.udp,
          600,
          sw: c.sw,
          first: fa,
          cancel: c.cancel,
          isLast: _Gs3SplitTracker().isDone,
        );
        if (c.isCancelled) return;
        for (final b in pk) {
          if (b.length > 12 && b[0] == 0) {
            r0 = b;
            break;
          }
        }
      }
    }
    final ping = fa[0];
    if (r0 == null) return;
    if (isSwat4) c.env.gate.clearSwat4Gs1(c.ip, c.qport);
    ServerRecord info(Map<String, String> kv) {
      final rec = ServerRecord(
        name: sOf(kv, 'hostname'),
        game: c.d.name,
        players: iOf(kv, 'numplayers'),
        max: iOf(kv, 'maxplayers'),
        map: _mapOf(c.d, kv),
        pingMs: ping,
        host: c.host,
        port: c.port,
        password: gs1Password(sOf(kv, 'password')),
        folder: gs1Mod(kv, gameKey: c.d.key),
        mode: _modeOf(c.d, kv),
        queryPort: c.qport,
        version: sOf(kv, 'gamever'),
      );
      return isSwat4 ? _cleanSwat4Record(rec) : rec;
    }

    if (_isSplit(r0)) {
      final (rules, players) = _parseSplit(pk);
      final kv2 = ciMap<String>();
      for (final r in rules) {
        kv2[r.$1] = r.$2;
        res.rules.add(r);
      }
      res.players.addAll(players);
      res.playersReceived = true;
      if (sOf(kv2, 'hostname').isNotEmpty) res.info = info(kv2);
      if (isSwat4) _cleanSwat4Result(res);
      return;
    }
    try {
      final (kv, list, pos) = _pairs(r0);
      res.rules.addAll(list);
      final rd = ByteReader(r0, pos);
      if (rd.pos < r0.length) {
        final np = rd.u8();
        final fields = <String>[];
        while (rd.pos < r0.length && fields.length < 64) {
          final f = rd.cstr();
          if (f.isEmpty) break;
          fields.add(f);
        }
        for (var i = 0; i < np && rd.pos < r0.length; i++) {
          final vals = <String, String>{};
          for (final f in fields) {
            if (rd.pos >= r0.length) break;
            vals[f.toLowerCase()] = rd.cstr();
          }
          final nm = vals['player_'] ?? vals['playername_'] ?? '';
          final sc = vals['score_'] ?? vals['frags_'] ?? '0';
          res.players.add(PlayerInfo(nm, tryInt(sc) ?? 0, vals['ping_'] ?? '', team: vals['team_'] ?? '', deaths: tryInt(vals['deaths_'])));
        }
        res.playersReceived = true;
        // the teams block after the players: count, field names, values (team_t names the teams)
        final teams = <String>[];
        if (rd.pos < r0.length) {
          final nt = rd.u8();
          final tf = <String>[];
          while (rd.pos < r0.length && tf.length < 64) {
            final f = rd.cstr();
            if (f.isEmpty) break;
            tf.add(f.toLowerCase());
          }
          for (var i = 0; i < nt && i < gs3MaxColumn && rd.pos < r0.length; i++) {
            for (final f in tf) {
              if (rd.pos >= r0.length) break;
              final v = rd.cstr();
              if (f == 'team_t') teams.add(v);
            }
          }
        }
        res.players = gs3NameTeams(res.players, teams);
      }
      if (sOf(kv, 'hostname').isNotEmpty) res.info = info(kv);
      if (isSwat4) _cleanSwat4Result(res);
    } on PacketError {
      // a cut answer: what was read
    }
  }
}

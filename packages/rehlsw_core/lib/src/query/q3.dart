/// The Quake 3 family: getstatus, getinfo, colour codes, version and mode texts (02-queries q3, q3-live, q3-colours).
library;

import 'dart:typed_data';

import '../catalog/game_def.dart';
import '../common/bytes.dart';
import '../common/int_math.dart';
import '../common/legacy_text.dart';
import '../common/text.dart';
import 'family.dart';
import 'goldsrc.dart' show ff4;
import 'nq.dart' show NetQuakeFamily;
import 'record.dart';

final Uint8List q3GetStatus = concatBytes([ff4, latin1Bytes('getstatus\n')]);
final Uint8List q3GetInfo = concatBytes([ff4, latin1Bytes('getinfo xxx')]);

final RegExp _urtVersionRx = RegExp(r'\burt\s+(\d+(?:\.\d+)+\w?)', caseSensitive: false);
// the DarkPlaces qcstatus fields (0.8.6autobuild is 0.8.6)
final RegExp _qcVersionRx = RegExp(r'^[A-Za-z0-9_]{1,20}:(\d{1,4}(?:\.\d{1,4}){1,3})[A-Za-z0-9_.-]{0,24}:');
final RegExp _qcModeRx = RegExp(r'^([A-Za-z]{1,12}):');
/// Rule 34a: not inside a word or number, a leading v allowed, one letter after it kept when no letter or digit follows.
final RegExp _dottedVersionRx = RegExp(r'(?<![\w.])[vV]?(\d+(?:\.\d+)+(?:[a-z](?![A-Za-z0-9]))?)');
final RegExp _revVersionRx = RegExp(r'^r\d{2,6}$', caseSensitive: false);
final RegExp _digitRx = RegExp(r'\d');

/// Version of the Quake 3 family: shortversion (else the number after "urt", else the first dotted number or rNNNN revision of version) and (Pprotocol).
String q3Version(Map<String, String> kv) {
  var pr = sOf(kv, 'protocol').isNotEmpty ? sOf(kv, 'protocol') : sOf(kv, 'com_protocol');
  if (pr.length > 9) pr = pr.substring(0, 9);
  var sv = sOf(kv, 'shortversion');
  // CoD4X sends shortversion -
  if (!_digitRx.hasMatch(sv)) sv = '';
  if (sv.isEmpty) {
    final ver = sOf(kv, 'version').trim();
    var m = _urtVersionRx.firstMatch(ver);
    m ??= _dottedVersionRx.firstMatch(ver);
    if (m != null) {
      sv = m.group(1)!;
    } else if (_revVersionRx.hasMatch(ver)) {
      sv = ver;
    }
  }
  // DarkPlaces games (Xonotic) name it only in qcstatus: MODE:VERSION:...
  if (sv.isEmpty) sv = _qcVersionRx.firstMatch(sOf(kv, 'qcstatus'))?.group(1) ?? '';
  return sv.isNotEmpty
      ? (pr.isNotEmpty ? '$sv (P$pr)' : sv)
      : (pr.isNotEmpty ? 'P$pr' : '');
}

String q3ModeName(int n, String raw) {
  if (raw.isNotEmpty && tryInt(raw) == null) return raw;
  return switch (n) {
    0 => 'Free For All',
    1 => 'Tournament',
    2 => 'Single Player',
    3 => 'Team Deathmatch',
    4 => 'Capture the Flag',
    5 => 'One Flag CTF',
    6 => 'Overload',
    7 => 'Harvester',
    _ => '',
  };
}

/// True when [d] uses Quake-style caret color codes (`^0`..`^9`, `^xRGB`, `^cRGB`).
bool usesCaretColorCodes(GameDef? d) {
  if (d == null) return false;
  final fam = d.family;
  if (fam == 'q3' || fam == 'd3' || fam == 'qw' || fam == 'q2') return true;
  return d.key == 'quakelive' || d.steamApp == 282440 || d.key == 'halflife_xash3d';
}

/// The mode through the game's modes table, else the Quake 3 names; a word stays.
String q3ModeFor(GameDef d, Map<String, String> kv) {
  var raw = sOf(kv, 'g_gametype').isNotEmpty ? sOf(kv, 'g_gametype') : sOf(kv, 'gametype');
  // DarkPlaces (Xonotic) sends no g_gametype, its game type leads qcstatus (without it every server would be Free For All)
  if (raw.isEmpty) raw = _qcModeRx.firstMatch(sOf(kv, 'qcstatus'))?.group(1)?.toLowerCase() ?? '';
  raw = Q3Text.plain(raw).trim();
  if (raw.isEmpty) return '';
  final n = tryInt(raw) ?? 0;
  // rule 35b: a word not in the table stays (a mod's own game type), a number not in it gives none
  if (d.modes != null) {
    final mapped = tableMode(d, raw);
    if (mapped != raw) return mapped;
    final low = raw.toLowerCase();
    for (final e in d.modes!.entries) {
      if (e.key.toLowerCase() == low) return e.value;
    }
    return tryInt(raw) == null ? raw : '';
  }
  return q3ModeName(n, raw);
}

/// "^" and a printable character other than "^" is a colour code.
abstract final class Q3Text {
  // code units, not one letter strings: names are stripped for every row of every filter pass (05 L0); a surrogate is
  // no code (02 rule 37b: half an emoji left the text not drawable)
  static bool isCode(String t, int i) {
    if (t.codeUnitAt(i) != 0x5E || i + 1 >= t.length) return false;
    final c = t.codeUnitAt(i + 1);
    return c != 0x5E && c > 0x20 && (c < 0xD800 || c > 0xDFFF);
  }

  static bool _digit(String t, int i) => t.codeUnitAt(i) >= 0x30 && t.codeUnitAt(i) <= 0x39;

  static bool _hex(String t, int i) {
    final c = t.codeUnitAt(i) | 0x20;
    return (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66);
  }

  /// Length of the code at [i] (02 rule 37a): `^x` with 6 or 3 hex digits (ezQuake, DarkPlaces, some Quake 3 mods)
  /// 8 or 5, `^c` with 3 digits (Quake 4, rule 37c) 5, another code 2, none 0.
  static int codeLength(String t, int i) {
    if (!isCode(t, i)) return 0;
    if (t.codeUnitAt(i + 1) | 0x20 == 0x78) {
      var n = 0;
      while (n < 6 && i + 2 + n < t.length && _hex(t, i + 2 + n)) {
        n++;
      }
      if (n == 6) return 8;
      if (n >= 3) return 5;
    }
    // Quake 4: ^c and 3 digits (02 rule 37c)
    if (t.codeUnitAt(i + 1) | 0x20 == 0x63 && i + 4 < t.length && _digit(t, i + 2) && _digit(t, i + 3) && _digit(t, i + 4)) return 5;
    return 2;
  }

  static bool has(String t) {
    for (var i = t.indexOf('^'); i >= 0; i = t.indexOf('^', i + 1)) {
      if (isCode(t, i)) return true;
    }
    return false;
  }

  static String strip(String t) {
    var i = t.indexOf('^');
    if (i < 0) return t;
    final sb = StringBuffer();
    var from = 0;
    for (; i >= 0 && i < t.length; i = t.indexOf('^', i + 1)) {
      final n = codeLength(t, i);
      if (n > 0) {
        sb.write(t.substring(from, i));
        i += n - 1;
        from = i + 1;
      } else if (i == t.length - 1 && t.length > 1 && t.codeUnitAt(i - 1) != 0x5E) {
        sb.write(t.substring(from, i));
        from = t.length;
      }
    }
    if (from == 0) return t;
    sb.write(t.substring(from));
    return sb.toString();
  }

  /// The name as the Quake 3 browser draws it (02 rule 37a): a doubled code (`^^77` and the like) is cleaned once first,
  /// what is left are the colours.
  static String shown(String t) => t.contains('^^') ? strip(t) : t;

  /// The shown name without codes or control bytes: rows, details, History, titles, sorting and typing.
  static String plain(String t) => strip(shown(TextSafe.stripControls(t)));
}

bool _locked(Map<String, String> kv) =>
    iOf(kv, 'g_needpass') == 1 ||
    iOf(kv, 'needpass') == 1 ||
    iOf(kv, 'pswrd') == 1 ||
    iOf(kv, 'isPrivate') == 1 ||
    sOf(kv, 'isPrivate').trim().toLowerCase() == 'true';

bool _hasQ3Header(String t, String kind) {
  final nl = t.indexOf('\n');
  var head = nl < 0 ? t : t.substring(0, nl);
  var i = 0;
  while (i < head.length && head.codeUnitAt(i) == 0xFF) {
    i++;
  }
  head = head.substring(i).trim();
  return head == kind || head.startsWith('$kind ');
}

/// Mod folder of a Quake 3 family server: fs_game, else gamename (skipping CoD and the game's own name), else game.
String _q3Folder(GameDef d, Map<String, String> kv) {
  final fs = Q3Text.plain(sOf(kv, 'fs_game')).trim();
  if (fs.isNotEmpty) return fs;
  if (!d.key.startsWith('callofduty')) {
    final gn = Q3Text.plain(sOf(kv, 'gamename')).trim();
    if (gn.isNotEmpty) {
      final gl = gn.toLowerCase();
      if (gl != d.name.toLowerCase() && gl != d.key.toLowerCase() && gl != 'darkplaces-quake') {
        return gn;
      }
    }
  }
  final g = Q3Text.plain(sOf(kv, 'game')).trim();
  if (g.isNotEmpty && g.toLowerCase() != d.name.toLowerCase()) return g;
  return '';
}

final RegExp _playerLine3 = RegExp(r'^(-?\d+)\s+(-?\d+)\s+"(.*)"');
final RegExp _playerLine4 = RegExp(r'^(-?\d+)\s+(-?\d+)\s+(-?\d+)\s+"(.*)"');
final RegExp _playerLine2 = RegExp(r'^(-?\d+)\s+"(.*)"');

/// Parses a Quake 3 statusResponse player line (3 tokens: score ping "name", 4 tokens: score ping team "name", 2 tokens: ping "name").
(String name, int score, String ping)? parseQ3PlayerLine(String ln) {
  final t = ln.trim();
  if (t.isEmpty) return null;
  var m = _playerLine3.firstMatch(t);
  if (m != null) return (m.group(3)!, TextSafe.toInt(m.group(1)), m.group(2)!);
  m = _playerLine4.firstMatch(t);
  if (m != null) return (m.group(4)!, TextSafe.toInt(m.group(1)), m.group(2)!);
  m = _playerLine2.firstMatch(t);
  if (m != null) return (m.group(2)!, 0, m.group(1)!);
  return null;
}

/// Deterministic 64-bit hex hash of sorted normalized player names when at least 2 players exist.
String q3RosterHash(List<(int, String)> players) {
  if (players.length < 2) return '';
  final names = <String>[];
  for (final (_, name) in players) {
    final norm = Q3Text.plain(name).trim().toLowerCase();
    if (norm.isNotEmpty) names.add(norm);
  }
  if (names.length < 2) return '';
  names.sort();
  var h1 = 0x811c9dc5;
  var h2 = 0x050c5d1f;
  for (final line in names) {
    for (var i = 0; i < line.length; i++) {
      final c = line.codeUnitAt(i);
      h1 = fnv32(h1, c);
      h2 = fnv32(h2, c + 0x9e);
    }
    h1 = fnv32(h1, 0x0A);
    h2 = fnv32(h2, 0xA5);
  }
  return '${h1.toRadixString(16).padLeft(8, '0')}${h2.toRadixString(16).padLeft(8, '0')}';
}

bool _isEmptyStatus(Map<String, String> kv, int players) =>
    sOf(kv, 'sv_hostname').trim().isEmpty &&
    sOf(kv, 'hostname').trim().isEmpty &&
    sOf(kv, 'mapname').trim().isEmpty &&
    iOf(kv, 'sv_maxclients') <= 0 &&
    players <= 0;

bool _isWarforkSpec(GameDef d, int score) => (d.key == 'warfork' || d.key == 'warsow') && score == -9999;

final RegExp _codBotNameRx = RegExp(r'^bot\d+$', caseSensitive: false);

bool _isQ3BotPlayer(GameDef d, {required String name, required int score, required String ping}) {
  if (_isWarforkSpec(d, score)) return false;
  if (ping == '0') return true;
  if (d.key.startsWith('callofduty') && ping == '999') {
    return _codBotNameRx.hasMatch(Q3Text.plain(name).trim());
  }
  return false;
}

({int bots, bool botsByServer}) _q3BotCount(
  Map<String, String> kv, {
  required int clients,
  required int ping0Bots,
  required bool isStatus,
  required int pingMs,
  required String host,
}) {
  final maxClients = clients < 0 ? 0 : clients;
  final hpRaw = sOf(kv, 'g_humanplayers').trim();
  if (hpRaw.isNotEmpty) {
    final hp = tryInt(hpRaw);
    if (hp != null && hp >= 0 && hp <= maxClients) {
      return (bots: maxClients - hp, botsByServer: true);
    }
  }
  final obRaw = sOf(kv, 'omnibot_playing').trim();
  if (obRaw.isNotEmpty) {
    final ob = tryInt(obRaw);
    if (ob != null && ob > 0) {
      return (bots: ob.clamp(0, maxClients), botsByServer: true);
    }
  }
  if (isStatus &&
      ping0Bots > 0 &&
      ping0Bots == clients &&
      (iOf(kv, 'bot_minplayers') > 0 ||
          iOf(kv, 'omnibot_enable') == 1 ||
          (pingMs > 0 && host != '127.0.0.1' && host != '::1'))) {
    return (bots: ping0Bots, botsByServer: true);
  }
  return (bots: isStatus ? ping0Bots : 0, botsByServer: false);
}

class Quake3Family extends QueryFamily {
  @override
  String get name => 'q3';
  @override
  List<Uint8List> probes(GameDef d) => [d.probe == 'getinfo' ? q3GetInfo : q3GetStatus];

  /// Rule 5a: getinfo for a server silent to getstatus (Call of Duty 4 X servers answer getinfo only).
  @override
  List<Uint8List> lastProbes(GameDef d) => d.probe == 'getinfo' ? const [] : [q3GetInfo];

  @override
  ServerRecord? parse(GameDef d, Uint8List r, Endpoint from, int pingMs) {
    if (d.key == 'netquake') {
      final nq = NetQuakeFamily.parsePacket(d, r, from, pingMs);
      if (nq != null) return nq;
    }
    final t = latin1Of(r);
    if (_hasQ3Header(t, 'statusResponse')) {
      final ls = t.split('\n');
      if (ls.length < 2) return null;
      final sk = rawKeyVals(ls[1], RawText.q3);
      var cl = 0, bo = 0;
      final roster = <(int, String)>[];
      for (final ln in ls.skip(2).take(1024)) {
        final pl = parseQ3PlayerLine(ln);
        if (pl != null) {
          cl++;
          final rawName = rawText(pl.$1, RawText.q3);
          if (_isQ3BotPlayer(d, name: rawName, score: pl.$2, ping: pl.$3)) bo++;
          roster.add((pl.$2, rawName));
        }
      }
      if (_isEmptyStatus(sk, cl)) return null;
      final bc = _q3BotCount(sk, clients: cl, ping0Bots: bo, isStatus: true, pingMs: pingMs, host: from.host);
      return ServerRecord(
        name: sOf(sk, 'sv_hostname').isNotEmpty ? sOf(sk, 'sv_hostname') : sOf(sk, 'hostname'),
        game: d.name,
        players: cl,
        max: iOf(sk, 'sv_maxclients'),
        map: Q3Text.plain(sOf(sk, 'mapname')).trim(),
        pingMs: pingMs,
        host: from.host,
        port: from.port,
        // rule 32: pswrd counts in statusResponse too
        password: _locked(sk),
        folder: _q3Folder(d, sk),
        mode: q3ModeFor(d, sk),
        bots: bc.bots,
        botsByServer: bc.botsByServer,
        version: q3Version(sk),
        raw: sk,
        desc: sOf(sk, 'gamename').isNotEmpty ? sOf(sk, 'gamename') : sOf(sk, 'version'),
        rosterHash: q3RosterHash(roster),
      );
    }
    if (!_hasQ3Header(t, 'infoResponse')) return null;
    final nl = t.indexOf('\n');
    if (nl < 0) return null;
    final kv = rawKeyVals(trimEndChars(t.substring(nl + 1), '\n\x00'), RawText.q3);
    final cl = iOf(kv, 'clients');
    if (_isEmptyStatus(kv, cl)) return null;
    final hp = iOf(kv, 'hostport');
    final hasVer = sOf(kv, 'version').isNotEmpty || sOf(kv, 'shortversion').isNotEmpty || sOf(kv, 'qcstatus').isNotEmpty;
    final isIw4x = d.key == 'callofduty_mw2' || sOf(kv, 'gamename').toUpperCase().startsWith('IW4');
    final iw4xBots = isIw4x ? tryInt(sOf(kv, 'bots').trim()) : null;
    final hasIw4xBots = iw4xBots != null && iw4xBots >= 0 && iw4xBots <= 1000;
    final bc = hasIw4xBots
        ? (bots: iw4xBots, botsByServer: true)
        : _q3BotCount(kv, clients: cl, ping0Bots: 0, isStatus: false, pingMs: pingMs, host: from.host);
    return ServerRecord(
      name: sOf(kv, 'hostname').isNotEmpty ? sOf(kv, 'hostname') : sOf(kv, 'sv_hostname'),
      game: d.name,
      players: cl,
      max: iOf(kv, 'sv_maxclients'),
      map: Q3Text.plain(sOf(kv, 'mapname')).trim(),
      pingMs: pingMs,
      host: from.host,
      port: hp > 0 && hp <= 65535 ? hp : from.port,
      password: _locked(kv),
      folder: _q3Folder(d, kv),
      mode: q3ModeFor(d, kv),
      bots: bc.bots,
      botsByServer: bc.botsByServer,
      playersExcludeBots: hasIw4xBots,
      version: q3Version(kv),
      raw: kv,
      desc: sOf(kv, 'gamename'),
      infoOnly: !hasVer,
    );
  }

  @override
  Future<void> live(LiveContext c) async {
    final d = c.d, res = c.res, udp = c.udp;
    final fa = [0];
    bool isInfo(Uint8List b) {
      final s = latin1Of(b);
      return _hasQ3Header(s, 'infoResponse') && s.contains('\n');
    }

    if (d.probe == 'getinfo') {
      await udp.send(q3GetInfo);
      c.sw.restart();
      final pk2 = await collect(udp, 600, sw: c.sw, first: fa, cancel: c.cancel, isLast: isInfo);
      for (final ib in pk2) {
        if (!_hasQ3Header(latin1Of(ib), 'infoResponse')) continue;
        final inf = parseSafe(this, d, ib, c.ep, fa[0]);
        if (inf != null) {
          res.info = inf.copyWith(host: c.host, port: c.port);
          inf.raw?.forEach((k, v) => res.rules.add((k, v)));
          return;
        }
      }
      return;
    }
    (List<String>, Map<String, String>, List<PlayerInfo>)? parseStatus(String s) {
      final lines = s.split('\n');
      if (lines.length < 2) return null;
      final kv = rawKeyVals(lines[1], RawText.q3);
      final pls = <PlayerInfo>[];
      for (final ln in lines.skip(2).take(1024)) {
        final pl = parseQ3PlayerLine(ln);
        if (pl != null) pls.add(PlayerInfo(rawText(pl.$1, RawText.q3), pl.$2, pl.$3));
      }
      if (_isEmptyStatus(kv, pls.length)) return null;
      return (lines, kv, pls);
    }

    await udp.send(q3GetStatus);
    c.sw.restart();
    final pk = await collect(
      udp,
      500,
      sw: c.sw,
      first: fa,
      cancel: c.cancel,
      isLast: (b) => _hasQ3Header(latin1Of(b), 'statusResponse'),
    );
    if (c.isCancelled) return;
    var ping = fa[0];
    var sawStatus = false;
    (List<String>, Map<String, String>, List<PlayerInfo>)? parsed;
    for (final b in pk) {
      final s = latin1Of(b);
      if (_hasQ3Header(s, 'statusResponse')) {
        sawStatus = true;
        parsed = parseStatus(s);
        if (parsed != null) break;
      }
    }
    if (parsed == null && sawStatus) {
      final fa2 = [0];
      await udp.send(q3GetStatus);
      c.sw.restart();
      final pk2 = await collect(
        udp,
        500,
        sw: c.sw,
        first: fa2,
        cancel: c.cancel,
        isLast: (b) => _hasQ3Header(latin1Of(b), 'statusResponse'),
      );
      if (c.isCancelled) return;
      if (fa2[0] > 0) ping = fa2[0];
      for (final b in pk2) {
        final s = latin1Of(b);
        if (_hasQ3Header(s, 'statusResponse')) {
          parsed = parseStatus(s);
          if (parsed != null) break;
        }
      }
      if (parsed == null) return;
    }
    if (parsed == null) {
      fa[0] = 0;
      await udp.send(q3GetInfo);
      c.sw.restart();
      final pk2 = await collect(udp, 600, sw: c.sw, first: fa, cancel: c.cancel, isLast: isInfo);
      for (final ib in pk2) {
        if (!_hasQ3Header(latin1Of(ib), 'infoResponse')) continue;
        final inf = parseSafe(this, d, ib, c.ep, fa[0]);
        if (inf != null) {
          res.playersReceived = false;
          res.infoOnlyFallback = true;
          res.info = inf.copyWith(host: c.host, port: c.port);
          inf.raw?.forEach((k, v) => res.rules.add((k, v)));
        }
        break;
      }
      return;
    }
    final (lines, kv, pls) = parsed;
    for (final (k, v) in keyValPairs(lines[1])) {
      res.rules.add((k, rawText(v, RawText.q3)));
    }
    res.players.addAll(pls);
    res.playersReceived = true;
    final ping0Bots = res.players
        .where((x) => _isQ3BotPlayer(d, name: x.name, score: x.score, ping: x.ping))
        .length;
    final bc = _q3BotCount(kv, clients: res.players.length, ping0Bots: ping0Bots, isStatus: true, pingMs: ping, host: c.ip);
    res.info = ServerRecord(
      name: sOf(kv, 'sv_hostname').isNotEmpty ? sOf(kv, 'sv_hostname') : sOf(kv, 'hostname'),
      game: d.name,
      players: res.players.length,
      max: iOf(kv, 'sv_maxclients'),
      map: Q3Text.plain(sOf(kv, 'mapname')).trim(),
      pingMs: ping,
      host: c.host,
      port: c.port,
      password: _locked(kv),
      folder: _q3Folder(d, kv),
      // rule 36: the game's modes table like the list
      mode: q3ModeFor(d, kv),
      bots: bc.bots,
      botsByServer: bc.botsByServer,
      version: q3Version(kv),
      rosterHash: q3RosterHash([for (final p in res.players) (p.score, p.name)]),
    );
  }
}

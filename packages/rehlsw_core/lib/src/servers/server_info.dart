/// The server info (06-server-info S1 to S13): detail lines, add-ons, players, cvars, latency, refresh and auto retry.
library;

import 'dart:math';

import '../catalog/catalog.dart';
import '../catalog/game_def.dart';
import '../common/text.dart' show compareNatural;
import '../join/join_templates.dart';
import '../query/family.dart' show tableMode;
import '../query/q3.dart' show Q3Text;
import '../query/record.dart';
import '../query/rehldswon.dart';

/// S7: a number above 0 with at most 2 decimals (invariant), else null.
String? detailNum(String? v) {
  if (v == null || !RegExp(r'^\s*[+-]?(\d+\.?\d*|\.\d+)([eE][+-]?\d+)?\s*$').hasMatch(v)) return null;
  final n = double.parse(v.trim());
  if (!(n > 0) || n > 1e12) return null;
  final r = (n * 100).round() / 100;
  var s = r.toStringAsFixed(2);
  s = s.replaceFirst(RegExp(r'0+$'), '');
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return s;
}

/// S7: yes, no, "Not set" when missing, else as sent.
String yesNo(String? v) {
  if (v == null) return 'Not set';
  if (const {'1', 'true', 'True', 'on'}.contains(v)) return 'Yes';
  if (const {'0', 'false', 'False', 'off'}.contains(v)) return 'No';
  return v;
}

/// The detail lines of a server (S1 to S7): Limits, the family lines, AddOns, Anticheat, Mutators; empty values left out.
/// [rconVersion]: a version read by rcon (wins for GoldSrc, its own line else).
List<(String, String)> detailLines(Catalog c, GameDef d, LiveResult r, {String rconVersion = ''}) {
  final l = <(String, String)>[];
  String? rr(String k) => r.rule(k);
  void add(String a, String? b) {
    if (b != null && b.trim().isNotEmpty) l.add((a, b));
  }

  final lim = <String>[];
  void limit(String k, String unit) {
    final n = detailNum(rr(k));
    if (n != null) lim.add('$n $unit');
  }

  var acFlag = false;
  if (d.key == 'wardogs') {
    add('Version', r.info?.version);
    add('Mode', r.info?.mode);
    return l;
  }
  if (d.family != 'goldsrc' && rconVersion.isNotEmpty) add('Server version', rconVersion);
  switch (d.family) {
    case 'goldsrc':
      final rawTl = detailNum(rr('mp_timelimit'));
      final tl = rawTl == null
          ? null
          : (d.key == 'blackmesa' ? detailNum('${double.parse(rawTl) / 60}') : rawTl);
      if (tl != null) {
        final left = rr('amx_timeleft');
        lim.add('$tl min${left != null && left.isNotEmpty && left != '0' ? ' ($left left)' : ''}');
      }
      limit('mp_fraglimit', 'frags');
      limit('mp_winlimit', 'wins');
      limit('mp_maxrounds', 'rounds');
      if (d.key == 'quakelive') {
        limit('timelimit', 'min');
        limit('fraglimit', 'frags');
        final qlGt = (rr('g_gametype') ?? '').trim();
        final qlMode = (r.info?.mode ?? '').trim().toLowerCase();
        final qlFfa = qlGt == '0' || qlMode == 'free for all' || qlMode == 'ffa';
        if (!qlFfa) limit('capturelimit', 'caps');
      } else if (d.key == 'arma2') {
        limit('timeleft', 'min left');
      }
      add('Friendly Fire', yesNo(rr('mp_friendlyfire')));
      final infoGv = (r.info?.version ?? '').replaceAll(RegExp(r'\s*\(P\d+\)$|^P\d+$'), '').trim();
      final gp = r.protocol > 0 ? r.protocol : (r.info?.proto ?? 0);
      var gv = rconVersion.isNotEmpty ? rconVersion : infoGv;
      if (gv.isEmpty && gp >= 35) gv = c.goldVersion(gp).replaceAll(RegExp(r'\s*\(P\d+\)$'), '');
      final rwInfo = r.rehldsWon ?? RehldsWonInfo.fromRuleLookup(rr);
      final rwon = rwInfo == null ? '' : cleanRehldsWonEngine(rwInfo.engineVersion);
      final isRwon = rwInfo != null || RegExp(r'\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false).hasMatch(infoGv);
      final cleanInfoGv = infoGv.replaceAll(RegExp(r'\s*\(reHLDSWON(?:\s+[^)]+)?\)', caseSensitive: false), '').trim();
      final svVer = rr('sv_version') ?? '';
      final svVerExe = _svVersionExe(svVer);
      final rehldsVer = _cleanRehldsVersion(rr('rehlds_version') ?? rr('sv_rehlds_version'));
      final rawA2sVer = (r.info?.raw?['version'] ?? '').trim();
      final realEngineVer = svVerExe.isNotEmpty
          ? svVerExe
          : (rawA2sVer.isNotEmpty
              ? rawA2sVer
              : (cleanInfoGv.isNotEmpty && !cleanInfoGv.toLowerCase().endsWith('.x') ? cleanInfoGv : ''));
      final hasWonProtos = rwInfo != null &&
          rwInfo.protocols.isNotEmpty &&
          ((rr('sv_won_protocols') ?? '').trim().isNotEmpty || r.rules.isEmpty);
      final crossSteam = !hasWonProtos && rwon.isNotEmpty && gp > 0 && gp <= 46 && svVer.contains(',48,');
      final crossWon = !hasWonProtos && r.wonProto >= 31 && r.wonProto <= 46 && gp == 48;
      if (isRwon) {
        final rwTag = rwon.isEmpty
            ? 'reHLDSWON'
            : (rwon.toLowerCase().startsWith('rehldswon') ? rwon : 'reHLDSWON $rwon');
        if (rconVersion.isNotEmpty) {
          gv = rconVersion.toLowerCase().contains('rehldswon') ? rconVersion : '$rwTag, $rconVersion';
        } else if (rehldsVer.isNotEmpty) {
          gv = '$rwTag / ReHLDS $rehldsVer';
        } else if (realEngineVer.isNotEmpty) {
          gv = '$rwTag, $realEngineVer';
        } else {
          gv = rwTag;
        }
      } else if (rehldsVer.isNotEmpty && rconVersion.isEmpty) {
        gv = realEngineVer.isNotEmpty ? 'ReHLDS $rehldsVer, $realEngineVer' : 'ReHLDS $rehldsVer';
      }
      final String protoMeta;
      if (hasWonProtos) {
        final mode = rwInfo.modeLabel;
        if (rwInfo.clients.isNotEmpty) {
          protoMeta = mode;
        } else {
          final range = formatWonProtocols(rwInfo.protocols);
          protoMeta = mode.isNotEmpty ? '$mode $range' : range;
        }
      } else if (crossWon) {
        protoMeta = 'WON/Steam P$gp + P${r.wonProto}';
      } else if (crossSteam) {
        protoMeta = 'WON/Steam P$gp + P48';
      } else {
        protoMeta = gp > 0 ? 'Protocol $gp' : '';
      }
      final displayType = (d.key == 'killingfloor2' || r.info?.appId == 232090) &&
              r.os == 'Linux' &&
              r.type == 'Listen'
          ? 'Dedicated'
          : r.type;
      final meta = [r.os, if (!hasWonProtos) displayType, if (protoMeta.isNotEmpty) protoMeta].where((x) => x.isNotEmpty).join(', ');
      add('Version', gv.isNotEmpty ? '$gv${meta.isNotEmpty ? ' ($meta)' : ''}' : meta);
      if (rwInfo != null && rwInfo.clients.isNotEmpty) {
        add('Clients', formatWonClients(rwInfo.clients));
      }
      final p = r.info?.proto ?? 0;
      if (p > 0 && p < 40) add('Server version', r.info!.version);
    case 'q3':
      final q3Tl = detailNum(rr('timelimit'));
      if (q3Tl != null) {
        lim.add('$q3Tl min');
      } else {
        final mt = (rr('g_match_time') ?? '').trim();
        if (mt.isNotEmpty) {
          final mtn = detailNum(mt);
          if (mtn != null) {
            lim.add('$mtn min');
          } else if (mt != '0' && mt != '0:00' && mt != '00:00') {
            lim.add(mt);
          }
        }
      }
      limit('fraglimit', 'frags');
      final q3Gt = (rr('g_gametype') ?? '').trim();
      final q3Mode = (r.info?.mode ?? '').trim().toLowerCase();
      final q3Ffa = q3Gt == '0' || q3Mode == 'free for all';
      if (!q3Ffa) limit('capturelimit', 'caps');
      limit('roundlimit', 'rounds');
      // S2: Call of Duty names it scr_friendlyfire
      add('Friendly Fire', yesNo(rr('g_friendlyFire') ?? rr('scr_friendlyfire')));
      final fg = Q3Text.plain(rr('fs_game') ?? '').trim();
      final gn = Q3Text.plain(rr('gamename') ?? '').trim();
      final cg = Q3Text.plain(rr('com_gamename') ?? '').trim();
      add('Mod', fg.isNotEmpty ? fg : (gn.isNotEmpty ? gn : cg));
      // a shortversion without a digit (CoD4X sends -) is none
      final svr = rr('shortversion') ?? '', sv = svr.contains(RegExp(r'\d')) ? svr : '', pr = rr('protocol') ?? '';
      add('Version', sv.isNotEmpty ? 'v$sv${pr.isNotEmpty ? ' (Protocol $pr)' : ''}' : rr('version'));
    case 'qw':
      limit('timelimit', 'min');
      limit('fraglimit', 'frags');
      add('Mod', rr('*gamedir'));
      add('Version', rr('*version'));
      final dm = rr('deathmatch');
      add('Mode', const {'1', '2', '3', '4', '5'}.contains(dm) ? 'Deathmatch $dm' : '');
    case 'mc' || 'mcpe':
      add('Version', r.info?.version);
      add('Mode', r.info?.mode);
    case 'q2':
      limit('timelimit', 'min');
      limit('fraglimit', 'frags');
      final g2 = rr('gamename') ?? '';
      add('Mod', g2.isNotEmpty ? g2 : rr('gamedir'));
      add('Version', rr('version'));
    case 'd3':
      limit('si_timeLimit', 'min');
      limit('si_fragLimit', 'frags');
      limit('si_captureLimit', 'caps');
      add('Mod', rr('fs_game'));
      add('Version', rr('si_version'));
      add('Mode', rr('si_gameType'));
    case 'gs3':
      // S4a: Battlefield 2 and 2142 send seconds and rounds per map, Battlefield Vietnam minutes and its own keys
      void roundsLimit(String k) {
        final n = detailNum(rr(k));
        if (n != null) lim.add('$n ${n == '1' ? 'round/map' : 'rounds/map'}');
      }

      final bf2 = const {'battlefield2', 'battlefield2142'}.contains(d.key);
      if (bf2) {
        final s = detailNum(rr('timelimit'));
        final m = s == null ? null : detailNum('${double.parse(s) / 60}');
        if (m != null) lim.add('$m min');
        roundsLimit('roundtime');
      } else {
        limit('timelimit', 'min');
        if (d.key == 'bfvietnam') {
          roundsLimit('number_of_rounds');
        } else {
          limit('roundtime', 'min/round');
        }
      }
      final ff = rr('friendlyfire') ?? (bf2 ? rr('bf2_friendlyfire') : null) ?? rr('soldier_friendly_fire');
      add('Friendly Fire', yesNo(ff));
      add('Mode', tableMode(d, rr('gametype') ?? ''));
      add('Version', rr('gamever'));
      final gs3Mod = rr('active_mods') ?? rr('gamevariant') ?? rr('game_id') ?? '';
      if (gs3Mod.isNotEmpty && !const {'bf2', 'bf2142', 'bf1942', 'bfvietnam'}.contains(gs3Mod.toLowerCase())) {
        add('Mod', gs3Mod);
      }
      acFlag = rr('anticheat') == '1';
    case 'gs1':
      limit('timelimit', 'min');
      if (d.key == 'opflashpoint') {
        limit('timeleft', 'min left');
      }
      final gs1Gt = (rr('gametype') ?? '').toLowerCase();
      final gs1ScoreUnit = gs1Gt.contains('ctf') || gs1Gt.contains('capture the flag') ? 'captures' : 'frags';
      if (detailNum(rr('fraglimit')) != null) {
        limit('fraglimit', 'frags');
      } else if (detailNum(rr('goalscore')) != null) {
        limit('goalscore', gs1ScoreUnit);
      } else {
        limit('scorelimit', gs1ScoreUnit);
      }
      limit('goalteamscore', 'team score');
      add('Friendly Fire', yesNo(rr('friendlyfire')));
      // S3a: Medal of Honor answered on its game port sends its status keys
      final mohStatus = rr('gametype') == null && rr('g_gametypestring') != null;
      add('Mode', mohStatus ? rr('g_gametypestring') : tableMode(d, rr('gametype') ?? ''));
      add('Style', rr('gamestyle'));
      final bs = rr('botskill') ?? '';
      add('Bots', bs.isNotEmpty ? 'skill $bs' : '');
      final gv = [rr('gamever') ?? rr('ServerVersion'), rr('gamerevision')].where((x) => x != null && x.isNotEmpty).join(' ');
      final sm = rr('ServerMode') ?? '';
      // prepend 'v' only when the version starts with a digit (fixes e.g. Project IGI2 STR-1.6)
      add('Version', gv.isEmpty ? '' : '${RegExp(r'^\d').hasMatch(gv) ? 'v' : ''}$gv${sm.isEmpty ? '' : ' (${sm[0].toUpperCase()}${sm.substring(1)})'}');
      if (gv.isEmpty && mohStatus) {
        final mv = rr('version') ?? '';
        final n = RegExp(r'\b\d+\.\d+[a-z]?\b').firstMatch(mv);
        add('Version', n != null ? 'v${n.group(0)}' : mv);
      }
      add('Admin', rr('AdminName'));
    default:
      // S6a: the other families: version and mode of the answer (plus AssaultCube minutes left)
      limit('minutes left', 'min left');
      add('Version', r.info?.version);
      add('Mode', r.info?.mode);
  }
  l.insert(0, ('Limits', lim.isNotEmpty ? lim.join(', ') : 'None'));
  final found = addOnsOf(c, d, r);
  add('AddOns', (found['Plugin'] ?? const []).isNotEmpty ? found['Plugin']!.join(', ') : 'None');
  final ac = found['AntiCheatTool'] ?? const <String>[];
  // the GameSpy 3 anticheat flag merges into the Anticheat line
  add('Anticheat', ac.isNotEmpty ? ac.join(', ') : (acFlag ? 'Yes' : 'None'));
  final mt = rr('mutators') ?? '';
  if (d.family == 'gs1' && !d.onlineSource.startsWith('ut2k4') && mt.isNotEmpty) add('Mutators', mt);
  return l;
}

String _svVersionExe(String svVersion) {
  final first = svVersion.split(',').first.trim();
  if (first.isEmpty || !RegExp(r'\d').hasMatch(first)) return '';
  return first;
}

String _cleanRehldsVersion(String? raw) {
  if (raw == null) return '';
  var s = raw.trim();
  if (s.isEmpty || s == '0') return '';
  s = s.replaceFirst(RegExp(r'^rehlds[\s/:-]+', caseSensitive: false), '').trim();
  return s;
}

const Set<int> _goldSrcAppIds = {10, 20, 30, 40, 50, 60, 70, 80, 90, 100, 130, 225840};
final RegExp _valveAppIdRx = RegExp(r'^valve:appid=(\d+)');

/// Steamworks games that use Easy Anti-Cheat (EAC) rather than Valve Anti-Cheat on the A2S secure byte.
const Set<String> eacGameKeys = {
  'hellletloose',
  'rust',
  '7daystodie',
  'risingstorm2',
  'squad',
  'postscriptum',
  'sandstorm',
};

const Set<int> _eacAppIds = {
  686810, // Hell Let Loose
  252490, // Rust
  251570, // 7 Days to Die
  418460, // Rising Storm 2: Vietnam
  393380, // Squad
  736220, // Squad 44 (Post Scriptum)
  581320, // Insurgency: Sandstorm
};

/// True when [gameKey] or Steam [appId] belongs to an Easy Anti-Cheat game.
bool isEacGame(String gameKey, {int appId = 0}) =>
    _eacAppIds.contains(appId) || eacGameKeys.contains(gameKey.trim().toLowerCase());

final RegExp _seModsKwRx = RegExp(r'(?:^|[\s,])mods:(\d+)(?:$|[\s,])', caseSensitive: false);

bool _ruleTruthy(String? v) => v != null && const {'1', 'true', 'on', 'yes'}.contains(v.trim().toLowerCase());

int _spaceEngineersModCount(LiveResult r) {
  final byRule = int.tryParse((r.rule('mods') ?? '').trim());
  if (byRule != null && byRule > 0) return byRule;
  final kw = r.info?.raw?['keywords'] ?? '';
  if (kw.isNotEmpty) {
    final m = _seModsKwRx.firstMatch(kw);
    final byKw = m == null ? null : int.tryParse(m.group(1)!);
    if (byKw != null && byKw > 0) return byKw;
  }
  return 0;
}

bool _arkHasActiveMods(LiveResult r) {
  if (_ruleTruthy(r.rule('HASACTIVEMODS_i')) || _ruleTruthy(r.rule('HASMODS_i'))) return true;
  final modId = (r.rule('ModId_l') ?? '').trim().toLowerCase();
  if (modId.isNotEmpty && !const {'0', 'false', 'off', 'no', 'none'}.contains(modId)) return true;
  return false;
}

bool _isGoldSrcEngine(GameDef d, LiveResult r) {
  if (_goldSrcAppIds.contains(d.steamApp)) return true;
  final liveAppId = r.info?.appId ?? 0;
  if (_goldSrcAppIds.contains(liveAppId)) return true;
  final proto = r.protocol > 0 ? r.protocol : (r.info?.proto ?? 0);
  if (proto >= 31 && proto <= 49) return true;
  if (d.minProto >= 31 && d.maxProto <= 49) return true;
  final m = _valveAppIdRx.firstMatch(d.onlineSource);
  if (m != null) return _goldSrcAppIds.contains(int.tryParse(m.group(1)!));
  if (d.onlineSource.startsWith('valve:mod')) return false;
  return true;
}

/// S1: the add-ons and anticheat tools by the rules of `_addons.yml` (type to names).
Map<String, List<String>> addOnsOf(Catalog c, GameDef d, LiveResult r) {
  final all = c.sections['addons'];
  final rules = all is Map ? all : const <dynamic, dynamic>{};
  final found = <String, List<String>>{};
  final groups = <String>['Default'];
  final gm = rules['_games'];
  final gmMap = gm is List && gm.isNotEmpty && gm[0] is Map ? gm[0] as Map : (gm is Map ? gm : null);
  final key = JoinTemplates(c).rawKey(d);
  final own = gmMap == null ? null : (gmMap[d.key] ?? (key.isNotEmpty ? gmMap[key] : null));
  if (own is String) {
    final liveAppId = r.info?.appId ?? 0;
    final liveProto = r.protocol > 0 ? r.protocol : (r.info?.proto ?? 0);
    final liveGoldSrc = d.family == 'goldsrc' &&
        own == 'HL2' &&
        (_goldSrcAppIds.contains(liveAppId) || (liveProto >= 31 && liveProto <= 49));
    groups.add(liveGoldSrc ? 'HL' : own);
  } else {
    groups.add(switch (d.family) {
      'goldsrc' => _isGoldSrcEngine(d, r) ? 'HL' : 'HL2',
      'q3' => 'ET',
      'ase' => 'ASE',
      _ => 'UT2',
    });
  }
  final matchedMuts = <String>{};
  final rawMutators = <String>[
    for (final kv in r.rules)
      if (kv.$1.toLowerCase() == 'mutator' && kv.$2.trim().isNotEmpty) kv.$2.trim(),
  ];
  final mutBlob = [
    ...rawMutators,
    if ((r.rule('mutators') ?? '').isNotEmpty) r.rule('mutators')!,
  ].join(', ').toLowerCase();

  for (final g in groups.toSet()) {
    final lst = rules[g];
    if (lst is! List) continue;
    for (final e in lst) {
      if (e is! Map) continue;
      String? s(String k) => e[k] is String ? e[k] as String : (e[k] == null ? null : '${e[k]}');
      String? v;
      var on = false;
      final pr = s('ParamRule'), ar = s('ActiveRule'), mu = s('Mutator'), av = s('ActiveValue');
      if (pr != null && r.rule(pr) != null) {
        on = true;
        v = r.rule(pr);
      } else if (ar != null && r.rule(ar) != null) {
        final rv = r.rule(ar)!.trim();
        on = av != null
            ? rv.toLowerCase() == av.trim().toLowerCase()
            : rv.isNotEmpty && !const {'0', 'false', 'off', 'no'}.contains(rv.toLowerCase());
      } else if (d.family == 'gs1' && mu != null && mutBlob.contains(mu.toLowerCase())) {
        on = true;
      }
      if (!on) continue;
      if (mu != null) matchedMuts.add(mu.toLowerCase());
      final pf = s('ParamFormat');
      final suffix = v != null && v.isNotEmpty && v != '1'
          ? (pf != null && pf.isNotEmpty ? ' ${pf.replaceAll('%', v)}' : ' v$v')
          : '';
      final nm = (s('LongName') ?? s('Name') ?? '') + suffix;
      final lt = found.putIfAbsent(s('Type') ?? 'Plugin', () => []);
      if (!lt.contains(nm)) lt.add(nm);
    }
  }
  // UT2004 servers report active mutators as individual Mutator rules: list unmatched ones in AddOns too.
  if (d.onlineSource.startsWith('ut2k4') && rawMutators.isNotEmpty) {
    final plugins = found.putIfAbsent('Plugin', () => []);
    for (final m in rawMutators) {
      if (!matchedMuts.contains(m.toLowerCase()) && !plugins.contains(m)) {
        plugins.add(m);
      }
    }
  }
  final isEac = isEacGame(d.key, appId: r.info?.appId ?? d.steamApp);
  if (isEac) {
    final acl = found['AntiCheatTool'];
    if (acl != null && acl.contains('Valve Anti-Cheat')) {
      acl.removeWhere((x) => x == 'Valve Anti-Cheat');
      if (!acl.contains('Easy Anti-Cheat')) acl.insert(0, 'Easy Anti-Cheat');
    }
  }
  if (_ruleTruthy(r.rule('eac')) || _ruleTruthy(r.rule('eacenabled')) || _ruleTruthy(r.rule('buseeac'))) {
    final acl = found.putIfAbsent('AntiCheatTool', () => []);
    if (!acl.contains('Easy Anti-Cheat')) acl.insert(0, 'Easy Anti-Cheat');
  }
  final rawInfo = r.info?.raw;
  if (rawInfo != null) {
    final rawEac = _ruleTruthy(rawInfo['eac']) || _ruleTruthy(rawInfo['easyanticheat']);
    final rawSecure = rawInfo['vac'] == '1' ||
        (d.hasValveMaster && (rawInfo['secure'] == '1' || rawInfo['secure'] == 'true'));
    if (rawEac || (isEac && rawSecure)) {
      final acl = found.putIfAbsent('AntiCheatTool', () => []);
      if (!acl.contains('Easy Anti-Cheat')) acl.insert(0, 'Easy Anti-Cheat');
    } else if (rawSecure) {
      final acl = found.putIfAbsent('AntiCheatTool', () => []);
      if (!acl.contains('Valve Anti-Cheat')) acl.insert(0, 'Valve Anti-Cheat');
    }
  }
  if (d.key == 'spaceengineers' || r.info?.appId == 244850) {
    final mods = _spaceEngineersModCount(r);
    if (mods > 0) {
      final label = mods == 1 ? '1 mod' : '$mods mods';
      final plugins = found.putIfAbsent('Plugin', () => []);
      if (!plugins.contains(label)) plugins.add(label);
    }
  }
  if ((d.key == 'ark_evolved' || r.info?.appId == 346110) && _arkHasActiveMods(r)) {
    final plugins = found.putIfAbsent('Plugin', () => []);
    if (!plugins.contains('Active mods')) plugins.add('Active mods');
  }
  return found;
}

/// Active ranking systems from `_addons.yml` (Type: Ranking), comma-separated, "" when none.
String rankingOf(Catalog c, GameDef d, LiveResult r) => (addOnsOf(c, d, r)['Ranking'] ?? const <String>[]).join(', ');

/// S8: "N more are connecting" when the list is shorter than the server's own count of humans.
String connectingText(int claimed, int bots, int listed) {
  final n = claimed - listed;
  if (n <= 0 || bots >= claimed) return '';
  return n == 1 ? '1 more is connecting' : '$n more are connecting';
}

/// S8: the hint of an empty player list.
String playerListHint({required bool answered, required int players}) =>
    !answered ? 'The server did not answer.' : (players == 0 ? 'Nobody is playing.' : 'The server does not list its players.');
String playerThirdColumn(String family) => family == 'goldsrc' ? 'Time' : 'Ping';

final RegExp _emptyDescCvarRx = RegExp(r'^description_\d{2}$');

/// S9: the cvar rows: numbered 01, 02 ...; GoldSrc and Source sorted naturally by key ignoring case;
/// empty keys, empty Q3 challenge, and empty Rust description_XX cvars dropped.
List<List<String>> cvarRows(String family, List<(String, String)> rules) {
  final l = <(String, String)>[];
  for (final r in rules) {
    final k = r.$1;
    if (k.isEmpty) continue;
    if (family == 'q3' && k.toLowerCase() == 'challenge' && r.$2.trim().isEmpty) continue;
    if (_emptyDescCvarRx.hasMatch(k) && r.$2.trim().isEmpty) continue;
    l.add(r);
  }
  if (family == 'goldsrc') {
    final idx = List.generate(l.length, (i) => i)
      ..sort((a, b) {
        final c = compareNatural(l[a].$1, l[b].$1);
        return c != 0 ? c : a.compareTo(b);
      });
    final s = [for (final i in idx) l[i]];
    l
      ..clear()
      ..addAll(s);
  }
  return [for (var i = 0; i < l.length; i++) [(i + 1).toString().padLeft(2, '0'), l[i].$1, l[i].$2]];
}

/// S9: the copied line of a cvar.
String cvarCopy(String key, String value) =>
    '${key.length > 200 ? key.substring(0, 200) : key} ${value.length > 1000 ? value.substring(0, 1000) : value}';

const String cvarHintNoAnswer = 'The server did not answer.';
const String cvarHintCs2 = 'CS2 servers give out no variables (rules query is off).';
const String cvarHintNone = 'The server gives out no variables (rules query unanswered).';

/// S10: the latency shown after each answer: the lowest of the last three answers above 0.
List<int> latencyShown(List<int> answers) {
  final n = answers.length;
  if (n == 0) return <int>[];
  final out = List<int>.filled(n, -1, growable: true);
  var prev = -1;
  var p0 = 0;
  var p1 = 0;
  var p2 = 0;
  for (var i = 0; i < n; i++) {
    p0 = p1;
    p1 = p2;
    p2 = answers[i];
    var best = 0;
    if (p0 > 0) best = p0;
    if (p1 > 0 && (best == 0 || p1 < best)) best = p1;
    if (p2 > 0 && (best == 0 || p2 < best)) best = p2;
    if (best > 0) prev = best;
    out[i] = prev;
  }
  return out;
}

/// S10: green below 60 ms, amber 60 to 120, red above; a lost answer is a gap.
String latencyColour(int ms) => ms <= 0 ? 'gap' : ms < 60 ? 'green' : (ms <= 120 ? 'amber' : 'red');

/// S10: the bars of the old graph that fit a width.
int latencyBars(int widthPx) => max(0, (widthPx - 4) ~/ 3);

/// S10 (design graph): 38 slots, height ping / 150 x 18 rounded, 2 to 18.
const int latencySlots = 38;
int latencyBarHeight(int ms) => (ms / 150 * 18).round().clamp(2, 18);

/// S11: "Last N queries: min A, avg B, max C ms" over the answers (lost ones not counted); null without any.
String? latencyTooltip(List<int> answers) {
  final a = [for (final x in answers) if (x > 0) x];
  if (a.isEmpty) return null;
  final avg = (a.reduce((x, y) => x + y) / a.length).round();
  return 'Last ${a.length} queries: min ${a.reduce(min)}, avg $avg, max ${a.reduce(max)} ms';
}

/// S13: a tick every 5 s (details band and Auto-retry alike, 02 rule 81); the full details every 4th, a status query else.
const int detailsTickSeconds = 5;
bool fullDetailsAt(int tick) => tick % 4 == 0;

/// S12: while Auto-retry is on, the first answer online and not full joins and ends it.
class AutoRetry {
  bool on = true;
  String toast = '';

  /// One tick with an answer (players text, null = no answer); true = join now.
  bool tick(String? players) {
    if (!on || players == null) return false;
    final m = RegExp(r'^\s*(-?\d+)(?:\s*\((\d+)\))?\s*/\s*(\d+)').firstMatch(players);
    if (m == null) return false;
    final mx = int.parse(m.group(3)!);
    if (mx <= 0) return false;
    final humans = int.parse(m.group(1)!);
    final total = m.group(2) != null ? int.parse(m.group(2)!) : humans;
    final full = m.group(2) != null && humans < mx && (total > mx || humans == 0) ? false : total >= mx;
    if (full) return false;
    on = false;
    toast = 'A slot is free - joining';
    return true;
  }
}

/// S12 (vector skins): Connect on a full server: with Auto-retry ticked it waits, else it asks "Server is full".
String connectOnFull({required bool autoRetryTicked}) => autoRetryTicked ? 'waits' : 'asks';

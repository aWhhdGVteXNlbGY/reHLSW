import 'dart:math' as math;

import 'package:rehlsw_core/rehlsw_core.dart';

/// Texts of the Preview band (06 S0, S8, S10, S13) without widgets.

/// h:mm:ss, or m:ss below an hour.
String playTime(int seconds) {
  final s = seconds < 0 ? 0 : seconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h >= 1 ? '$h:${'$m'.padLeft(2, '0')}:${'$sec'.padLeft(2, '0')}' : '$m:${'$sec'.padLeft(2, '0')}';
}

/// One row of the Players panel: Time dim with "~" when reHLSW only saw the player since then.
class PlayerCells {
  const PlayerCells(
    this.name,
    this.score,
    this.time,
    this.ping, {
    this.estimated = false,
    this.team = '',
    this.deaths = '',
    this.unnamed = false,
  });
  final String name;
  final String score;
  final String time;
  final String ping;
  final bool estimated;

  /// Team as shown (06 S8): UT numbers named, others as the server sent them; empty without one.
  final String team;

  /// Deaths, empty when the server sends none.
  final String deaths;

  /// True when the server sent an empty/whitespace-only player name and a fallback label is shown.
  final bool unnamed;
}

/// The name of a team the server sent (06 S8): UT and other GameSpy 1 games count 0 Red, 1 Blue, 2 Green, 3 Gold,
/// 255 no team; every other text as sent.
String teamName(String family, String raw) {
  final t = raw.trim();
  if (family == 'gs1') {
    if (t.toLowerCase() == 'none') return '';
    return switch (t) {
      '0' => 'Red',
      '1' => 'Blue',
      '2' => 'Green',
      '3' => 'Gold',
      '255' || '-1' => '',
      _ => t,
    };
  }
  return t;
}

/// Maps Battlefield 2 / 2142 team abbreviations to ISO-3166 / EU flag codes (`US`, `CN`, `EU`), or `''`.
String bf2TeamFlagCode(String gameKey, String team) {
  final g = gameKey.trim().toLowerCase();
  if (g != 'battlefield2' && g != 'battlefield2142') {
    return '';
  }
  return switch (team.trim().toUpperCase()) {
    'US' || 'USMC' => 'US',
    'CH' || 'PLA' || 'CHINA' => 'CN',
    'EU' => 'EU',
    _ => '',
  };
}

/// Team and Deaths columns only when a player has them (06 S8).
bool teamColumn(List<PlayerCells> rows) => rows.any((r) => r.team.isNotEmpty);
bool deathsColumn(List<PlayerCells> rows) => rows.any((r) => r.deaths.isNotEmpty);

/// "Red 6 : 4 Blue" over the Players table (06 S8): teams by size (then name), at most 4; empty without teams.
String teamLine(List<PlayerCells> rows, {String Function(String)? trTeam}) {
  final n = <String, int>{};
  for (final r in rows) {
    if (r.team.isNotEmpty) {
      n[r.team] = (n[r.team] ?? 0) + 1;
    }
  }
  if (n.isEmpty) {
    return '';
  }
  String label(String k) => trTeam == null ? k : trTeam(k);
  final t = n.entries.toList()..sort((a, b) => a.value != b.value ? b.value.compareTo(a.value) : a.key.compareTo(b.key));
  if (t.length == 2) {
    return '${label(t[0].key)} ${t[0].value} : ${t[1].value} ${label(t[1].key)}';
  }
  return [for (final e in t.take(4)) '${label(e.key)} ${e.value}'].join(', ');
}

/// Time header tooltip (S8).
const String timeTip = 'Time on the server';

final RegExp _unicodeWsEdgeRx = RegExp(
  r'^[\s\u00A0\u1680\u2000-\u200B\u202F\u205F\u3000\uFEFF]+|[\s\u00A0\u1680\u2000-\u200B\u202F\u205F\u3000\uFEFF]+$',
);

String _cleanPlayerName(String raw) => raw.replaceAll(_unicodeWsEdgeRx, '');

/// True when a GoldSrc/Source player entry is an empty connecting placeholder (blank name, 0 score, no play time).
bool isConnectingGhost(String family, PlayerInfo p) {
  if (family != 'goldsrc') return false;
  if (_cleanPlayerName(p.name).isNotEmpty || p.score != 0) return false;
  final pingTrim = p.ping.trim();
  return pingTrim.isEmpty || pingTrim == '0:00';
}

/// The protocol gives a play time of its own (A2S, GoldSrc: the third answer column).
bool ownPlayTime(String family) => family == 'goldsrc';

/// Ping column only when the protocol gives it (S8): not for A2S, nor when no player has a ping.
bool pingColumn(String family, List<PlayerInfo> players) => !ownPlayTime(family) && (players.isEmpty || players.any((p) => p.ping.trim().isNotEmpty));

/// The rows, sorted by score (highest first, then as sent).
List<PlayerCells> playerCells(String family, List<PlayerInfo> players, {PlayerTimes? times}) {
  final out = <(int, int, PlayerCells)>[];
  for (var i = 0; i < players.length; i++) {
    final p = players[i];
    if (isConnectingGhost(family, p)) {
      continue;
    }
    var time = '';
    const est = false;
    var ping = p.ping;
    if (ownPlayTime(family)) {
      time = p.ping;
      ping = '';
    }
    final isUnnamed = _cleanPlayerName(p.name).isEmpty;
    final displayName = isUnnamed ? (family == 'goldsrc' ? '(hidden)' : '(unnamed)') : p.name;
    final scoreText = (family == 'q3' && p.score == -9999) ? 'Spec' : '${p.score}';
    out.add((
      p.score,
      i,
      PlayerCells(
        displayName,
        scoreText,
        time,
        ping,
        estimated: est,
        team: teamName(family, p.team),
        deaths: p.deaths == null ? '' : '${p.deaths}',
        unnamed: isUnnamed,
      ),
    ));
  }
  out.sort((a, b) {
    final au = a.$3.unnamed;
    final bu = b.$3.unnamed;
    if (au != bu) {
      return au ? 1 : -1;
    }
    return a.$1 != b.$1 ? b.$1.compareTo(a.$1) : a.$2.compareTo(b.$2);
  });
  return [for (final o in out) o.$3];
}

/// "N, avg A" under the band graph (S0): the latency shown (S10) and the average of the answers in the graph, one decimal;
/// empty without an answer.
String pingLine(List<int> pings) {
  final ok = [for (final p in pings) if (p > 0) p];
  if (ok.isEmpty) {
    return '';
  }
  final shown = latencyShown(pings);
  final cur = shown.isEmpty || shown.last <= 0 ? ok.last : shown.last;
  final avg = ok.reduce((a, b) => a + b) / ok.length;
  return '$cur, \u00d8 ${avg.toStringAsFixed(1)}';
}

/// Band graph (S10): bars that fit a width at 3 px pitch.
int bandGraphSlots(double width) => math.max(0, (width - 6) ~/ 3);

/// Top of the band graph (S10): fixed 400 ms, never scaled to the bars.
const int bandGraphTop = 400;

/// Bar height of an answer in a graph area of [area] px: ping / 400 ms, full height above, at least 1 px.
double bandGraphBar(int ms, double area) => (ms * area / bandGraphTop).roundToDouble().clamp(1.0, area);

/// Width of the band graph (S10): the info column, at most 360 px; the bars keep their 3 px pitch.
double bandGraphWidth(double column) => math.min(column, 360);

/// The answers the graph shows: the newest that fit [width] (one bar a second).
List<int> visiblePings(List<int> pings, double width) {
  final n = bandGraphSlots(bandGraphWidth(width));
  return pings.length > n ? pings.sublist(pings.length - n) : pings;
}

/// Baseline detail lines (Version, Clients, Anticheat) rendered immediately from a list-answered row
/// before the first live query completes.
List<(String, String)> baselineDetailLines(Catalog c, GameDef? d, ServerRecord f) {
  final out = <(String, String)>[];
  String ver = '';
  if (d != null && d.family == 'goldsrc') {
    final base = LiveResult()
      ..info = f
      ..protocol = f.proto
      ..rehldsWon = f.rehldsWon;
    final lines = detailLines(c, d, base);
    ver = lines.where((x) => x.$1 == 'Version').map((x) => x.$2).firstOrNull ?? '';
  }
  if (ver.isEmpty) {
    ver = f.version.trim();
  }
  if (ver.isNotEmpty) {
    out.add(('Version', ver));
  }
  final rw = f.rehldsWon;
  if (rw != null && rw.clients.isNotEmpty) {
    final clients = formatWonClients(rw.clients);
    if (clients.isNotEmpty) {
      out.add(('Clients', clients));
    }
  }
  final raw = f.raw;
  if (raw != null) {
    final isSteamVac = raw['vac'] == '1' ||
        (d != null && d.hasValveMaster && (raw['secure'] == '1' || raw['secure'] == 'true'));
    if (isSteamVac) {
      out.add(('Anticheat', 'Valve Anti-Cheat'));
    } else if (raw['sv_punkbuster'] == '1' || raw['punkbuster'] == '1') {
      out.add(('Anticheat', 'PunkBuster'));
    } else if (raw['anticheat'] == '1') {
      out.add(('Anticheat', 'Yes'));
    } else if (raw.containsKey('vac') || raw.containsKey('anticheat') || raw.containsKey('sv_punkbuster') || raw.containsKey('punkbuster')) {
      out.add(('Anticheat', 'None'));
    }
  }
  return out;
}

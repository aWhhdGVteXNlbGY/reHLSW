/// The backend ban list (04-fake-filter F17, F18): proven fakes of the observer, hand entries, the allow list.
library;

import '../common/text.dart';
import '../masters/lists.dart' show targetOk;
import 'fake_rules.dart' show plainV4;
import 'observer.dart';

/// Where the lists live: banlist.tsv, banlist-manual.txt, banlist-allow.txt (null = memory only).
abstract class TextStore {
  /// The text of a file, null when missing or over [max] characters.
  String? read(String name, int max);

  /// Writes a file whole (temporary file, then move); false when it failed.
  bool write(String name, String text);
}

class MemoryTextStore implements TextStore {
  final Map<String, String> files = {};
  @override
  String? read(String name, int max) {
    final t = files[name];
    return t == null || t.length > max ? null : t;
  }

  @override
  bool write(String name, String text) {
    files[name] = text;
    return true;
  }
}

class Ban {
  const Ban(this.ip, this.port, this.reason, this.evidence, this.first, this.last, {this.game = '*'});
  final String ip;
  final int port;
  final String reason, evidence;
  final DateTime first, last;
  final String game;
  Ban renewed(String reason, String evidence, DateTime last) => Ban(ip, port, reason, evidence, first, last, game: game);
}

const String banListVersion = '# reHLSW ban list v2';
const String banListV3Version = '# reHLSW ban list v3';
const String observerStateVersion = '# reHLSW observer state v1';
const String observerStateFile = 'observer-state.tsv';
const int banIpAfter = 3, banMaxEntries = 200000, banMaxText = 1000000, banFileMax = 64000000;
const int remoteBanMaxEntries = 50000, remoteGlobalMaxEntries = 2000;
const Duration banKeep = Duration(days: 30), banAgain = Duration(hours: 6), banRenew = Duration(days: 7);
final RegExp _banGameRx = RegExp(r'^(\*|[a-z0-9][a-z0-9_.-]{0,62})$');

/// Maps a GoldSrc gamedir/folder to the catalog game key whose ban scope applies
/// when scanning omnibus GoldSrc lists such as `halflife_steam`.
const Map<String, String> goldSrcBanScopeByFolder = {
  'cstrike': 'counterstrike16',
  'czero': 'cs_cz',
  'dod': 'dod_13',
  'tfc': 'tfc',
  'svencoop': 'svencoop',
};

/// Maps a GoldSrc Steam AppID to its catalog game key for cross-game ban scoping.
const Map<int, String> goldSrcBanScopeByAppId = {
  10: 'counterstrike16',
  20: 'tfc',
  30: 'dod_13',
  80: 'cs_cz',
  225840: 'svencoop',
};

/// Returns the sub-game ban scope key for [game] given [gamedir] (and optional [appId]),
/// or null when no distinct sub-game scope applies.
String? banSubGameScope(String game, {String gamedir = '', int appId = 0}) {
  final g = game.trim().toLowerCase();
  if (g != 'halflife_steam') return null;
  final f = gamedir.trim().toLowerCase();
  if (f.isNotEmpty) {
    final byDir = goldSrcBanScopeByFolder[f];
    if (byDir != null && byDir != g) return byDir;
  }
  if (appId > 0) {
    final byApp = goldSrcBanScopeByAppId[appId];
    if (byApp != null && byApp != g) return byApp;
  }
  return null;
}

String _k(String ip, int port) => port > 0 ? '$ip:$port' : ip;

String _flat(String s) {
  final len = s.length;
  if (len <= 400) {
    var ok = true;
    for (var i = 0; i < len; i++) {
      final c = s.codeUnitAt(i);
      if (c < 0x20 || c >= 0x7F) {
        ok = false;
        break;
      }
    }
    if (ok) return s;
  }
  return TextSafe.clean(s, 400).replaceAll('\t', ' ').replaceAll('\n', ' ').replaceAll('\r', ' ');
}

int _parse2(String s, int i) {
  final a = s.codeUnitAt(i) - 0x30;
  final b = s.codeUnitAt(i + 1) - 0x30;
  return (a < 0 || a > 9 || b < 0 || b > 9) ? -1 : a * 10 + b;
}

int _parse4(String s, int i) {
  final hi = _parse2(s, i);
  final lo = _parse2(s, i + 2);
  return (hi < 0 || lo < 0) ? -1 : hi * 100 + lo;
}

const List<int> _monthDays = <int>[0, 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];

DateTime? _parseUtcFast(String s, Map<String, DateTime>? cache) {
  final cached = cache?[s];
  if (cached != null) return cached;
  DateTime? dt;
  final len = s.length;
  if (len >= 20 &&
      len <= 27 &&
      s.codeUnitAt(4) == 0x2D &&
      s.codeUnitAt(7) == 0x2D &&
      s.codeUnitAt(10) == 0x54 &&
      s.codeUnitAt(13) == 0x3A &&
      s.codeUnitAt(16) == 0x3A &&
      s.codeUnitAt(len - 1) == 0x5A) {
    final y = _parse4(s, 0);
    final mo = _parse2(s, 5);
    final d = _parse2(s, 8);
    final h = _parse2(s, 11);
    final mi = _parse2(s, 14);
    final se = _parse2(s, 17);
    if (y >= 0 && mo >= 1 && mo <= 12 && d >= 1 && h >= 0 && h <= 23 && mi >= 0 && mi <= 59 && se >= 0 && se <= 59) {
      final leap = mo == 2 && (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0));
      final maxDay = _monthDays[mo] + (leap ? 1 : 0);
      if (d <= maxDay) {
        if (len == 20) {
          dt = DateTime.utc(y, mo, d, h, mi, se);
        } else if (s.codeUnitAt(19) == 0x2E) {
          final fracLen = len - 21;
          if (fracLen >= 1 && fracLen <= 6) {
            var frac = 0;
            var ok = true;
            for (var i = 20; i < len - 1; i++) {
              final dig = s.codeUnitAt(i) - 0x30;
              if (dig < 0 || dig > 9) {
                ok = false;
                break;
              }
              frac = frac * 10 + dig;
            }
            if (ok) {
              for (var k = fracLen; k < 6; k++) {
                frac *= 10;
              }
              dt = DateTime.utc(y, mo, d, h, mi, se, frac ~/ 1000, frac % 1000);
            }
          }
        }
      }
    }
  }
  dt ??= DateTime.tryParse(s)?.toUtc();
  if (dt != null && cache != null && cache.length < 1024) {
    cache[s] = dt;
  }
  return dt;
}

String _intern(Map<String, String> pool, String v) {
  final hit = pool[v];
  if (hit != null) return hit;
  if (pool.length < 2048) {
    pool[v] = v;
  }
  return v;
}

/// Result of parsing a remote BanList v2/v3 TSV without mutating live [BanList] state.
class ParsedRemoteBans {
  ParsedRemoteBans._(this._byGame, this.count);
  final Map<String, Map<String, Ban>> _byGame;
  final int count;
}

/// A hand or allow line: true = an entry (key "ip" or "ip:port", reason), null = blank or comment, false = not usable.
(bool?, String, String) parseBanLine(String raw) {
  final line = raw.trim();
  if (line.isEmpty || line.startsWith('#')) return (null, '', '');
  final m = RegExp(r'[ \t]').firstMatch(line);
  final sp = m?.start ?? -1;
  final k = sp > 0 ? line.substring(0, sp) : line;
  final colon = k.indexOf(':');
  final ip = plainV4(colon > 0 ? k.substring(0, colon) : k);
  var port = 0;
  if (ip == null) return (false, '', '');
  if (colon > 0) {
    final p = tryInt(k.substring(colon + 1));
    if (p == null || p < 1 || p > 65535) return (false, '', '');
    port = p;
  }
  return (true, _k(ip, port), sp > 0 ? _flat(line.substring(sp + 1).trim()) : '');
}

class BanList {
  BanList(this.store, {DateTime Function()? now}) : now = now ?? (() => DateTime.now().toUtc()) {
    _load();
    _loadObserverState();
    _loadManual();
  }
  final TextStore? store;
  final DateTime Function() now;
  final Map<String, Map<String, Ban>> _autoByGame = {};
  int _autoCount = 0;
  final Map<String, Map<String, int>> _mirrorPortCounts = {};
  final Map<String, Map<String, Ban>> _remoteByGame = {};
  int _remoteCount = 0;
  Map<String, String> _manual = {}, _allow = {};
  final Map<String, DateTime> _looked = {}, _clean = {};
  final Map<String, int> _cleanHostCounts = {};
  int _renewed = 0, _lifted = 0;

  static String _cleanHostOf(String key) {
    final colon = key.indexOf(':');
    return colon > 0 ? key.substring(0, colon) : '';
  }

  void _mirrorDelta(String game, Ban b, int delta) {
    if (game == '*' || b.port <= 0 || b.reason != mirrorBan) return;
    final byIp = _mirrorPortCounts[game];
    if (delta > 0) {
      final map = byIp ?? (_mirrorPortCounts[game] = <String, int>{});
      map[b.ip] = (map[b.ip] ?? 0) + delta;
    } else if (byIp != null) {
      final next = (byIp[b.ip] ?? 0) + delta;
      if (next <= 0) {
        byIp.remove(b.ip);
        if (byIp.isEmpty) _mirrorPortCounts.remove(game);
      } else {
        byIp[b.ip] = next;
      }
    }
  }

  void _cleanHostDelta(String key, int delta) {
    final host = _cleanHostOf(key);
    if (host.isEmpty) return;
    if (delta > 0) {
      _cleanHostCounts[host] = (_cleanHostCounts[host] ?? 0) + delta;
    } else {
      final next = (_cleanHostCounts[host] ?? 0) + delta;
      if (next <= 0) {
        _cleanHostCounts.remove(host);
      } else {
        _cleanHostCounts[host] = next;
      }
    }
  }

  void _putClean(String key, DateTime atUtc) {
    final existed = _clean.containsKey(key);
    if (!existed && _clean.length >= banMaxEntries) {
      final oldest = _clean.keys.first;
      _clean.remove(oldest);
      _cleanHostDelta(oldest, -1);
    }
    _clean[key] = atUtc;
    if (!existed) {
      _cleanHostDelta(key, 1);
    }
  }

  /// A change of the lists (banned or not, ip, port 0 = whole IP, reason): webhooks.
  void Function(bool banned, String ip, int port, String reason)? changed;

  int get count => _autoCount + _manual.length;
  int get remoteCount => _remoteCount;
  Iterable<Ban> get auto => _autoByGame.values.expand((m) => m.values);
  Iterable<Ban> get remote => _remoteByGame.values.expand((m) => m.values);

  static String _normGame(String game) {
    final g = game.trim().toLowerCase();
    return g.isEmpty || !_banGameRx.hasMatch(g) ? '*' : g;
  }

  static int _findTab(String s, int start, int end) {
    for (var i = start; i < end; i++) {
      if (s.codeUnitAt(i) == 0x09) return i;
    }
    return -1;
  }

  static bool _isValidGame(Map<String, bool> cache, String rawGame) {
    final hit = cache[rawGame];
    if (hit != null) return hit;
    final ok = _banGameRx.hasMatch(rawGame);
    if (cache.length < 4096) cache[rawGame] = ok;
    return ok;
  }

  /// Parses a shared remote BanList v2 or v3 TSV without mutating the active remote layer.
  /// Returns null when empty, oversized, or the header is invalid.
  ParsedRemoteBans? parseRemoteText(String tsvText) {
    if (tsvText.isEmpty || tsvText.length > banFileMax) return null;
    final startOffset = tsvText.startsWith('\uFEFF') ? 1 : 0;
    final len = tsvText.length;
    var nl = tsvText.indexOf('\n', startOffset);
    final headerEnd = nl < 0 ? len : nl;
    final header = tsvText.substring(startOffset, headerEnd).trimRight();
    final bool isV3;
    if (header == banListV3Version) {
      isV3 = true;
    } else if (header == banListVersion) {
      isV3 = false;
    } else {
      return null;
    }
    final at = now().toUtc();
    final next = <String, Map<String, Ban>>{};
    var total = 0;
    var globalTotal = 0;
    if (nl < 0) return ParsedRemoteBans._(next, 0);

    final validGames = <String, bool>{};
    final internPool = <String, String>{};
    final dateCache = <String, DateTime>{};
    var pos = nl + 1;
    while (pos < len && total < remoteBanMaxEntries) {
      nl = tsvText.indexOf('\n', pos);
      final lineEnd = nl < 0 ? len : nl;
      final end = lineEnd > pos && tsvText.codeUnitAt(lineEnd - 1) == 0x0D ? lineEnd - 1 : lineEnd;
      final lineStart = pos;
      pos = nl < 0 ? len : nl + 1;
      if (end <= lineStart || tsvText.codeUnitAt(lineStart) == 0x23) continue;

      final t1 = _findTab(tsvText, lineStart, end);
      if (t1 < 0) continue;
      final t2 = _findTab(tsvText, t1 + 1, end);
      if (t2 < 0) continue;
      final t3 = _findTab(tsvText, t2 + 1, end);
      if (t3 < 0) continue;
      final t4 = _findTab(tsvText, t3 + 1, end);
      if (t4 < 0) continue;
      final t5 = _findTab(tsvText, t4 + 1, end);
      if (t5 < 0) continue;

      final String game;
      final String ip;
      final int? port;
      final String rawReason;
      final String firstStr;
      final String lastStr;
      final String rawEvidence;
      if (isV3) {
        final rawGame = tsvText.substring(lineStart, t1);
        if (!_isValidGame(validGames, rawGame)) continue;
        game = _intern(internPool, rawGame);
        ip = tsvText.substring(t1 + 1, t2);
        port = tryInt(tsvText.substring(t2 + 1, t3));
        if (game == '*' && port == 0) continue;
        if (port == null || port < 0 || port > 65535 || plainV4(ip) != ip) continue;
        if (!targetOk(ip, port > 0 ? port : 27015)) continue;
        rawReason = tsvText.substring(t3 + 1, t4);
        firstStr = tsvText.substring(t4 + 1, t5);
        final t6 = _findTab(tsvText, t5 + 1, end);
        if (t6 >= 0) {
          lastStr = tsvText.substring(t5 + 1, t6);
          final t7 = _findTab(tsvText, t6 + 1, end);
          rawEvidence = tsvText.substring(t6 + 1, t7 >= 0 ? t7 : end);
        } else {
          lastStr = tsvText.substring(t5 + 1, end);
          rawEvidence = '';
        }
      } else {
        game = '*';
        ip = tsvText.substring(lineStart, t1);
        port = tryInt(tsvText.substring(t1 + 1, t2));
        if (port == null || port < 0 || port > 65535 || plainV4(ip) != ip) continue;
        if (!targetOk(ip, port > 0 ? port : 27015)) continue;
        rawReason = tsvText.substring(t2 + 1, t3);
        firstStr = tsvText.substring(t3 + 1, t4);
        lastStr = tsvText.substring(t4 + 1, t5);
        final t6 = _findTab(tsvText, t5 + 1, end);
        rawEvidence = tsvText.substring(t5 + 1, t6 >= 0 ? t6 : end);
      }

      final reasonClean = _flat(rawReason).trim();
      if (reasonClean.isEmpty) continue;
      final first = _parseUtcFast(firstStr, dateCache);
      final last = _parseUtcFast(lastStr, dateCache);
      if (first == null || last == null) continue;
      var lastUtc = last;
      if (lastUtc.isAfter(at)) lastUtc = at;
      if (at.difference(lastUtc) > banKeep) continue;
      var firstUtc = first;
      if (firstUtc.isAfter(lastUtc)) firstUtc = lastUtc;
      final bucket = next[game] ??= <String, Ban>{};
      final key = _k(ip, port);
      if (!bucket.containsKey(key)) {
        if (game == '*' && globalTotal >= remoteGlobalMaxEntries) continue;
        total++;
        if (game == '*') globalTotal++;
      }
      final reason = _intern(internPool, reasonClean);
      final evidence = rawEvidence.isEmpty ? '' : _intern(internPool, _flat(rawEvidence));
      bucket[key] = Ban(ip, port, reason, evidence, firstUtc, lastUtc, game: game);
    }
    return ParsedRemoteBans._(next, total);
  }

  /// Replaces the active in-memory remote layer with a previously parsed [ParsedRemoteBans].
  /// Keeps the previous remote layer intact when [parsed] is null.
  int applyParsedRemote(ParsedRemoteBans? parsed) {
    if (parsed == null) return 0;
    _remoteByGame.clear();
    for (final entry in parsed._byGame.entries) {
      _remoteByGame[entry.key] = Map<String, Ban>.of(entry.value);
    }
    _remoteCount = parsed.count;
    return _remoteCount;
  }

  /// Loads a shared remote BanList v2 or v3 TSV into a separate in-memory layer (never mixed into local banlist.tsv).
  /// Returns the count of loaded remote entries. Keeps the previous remote layer intact when the header is invalid.
  int loadRemoteText(String tsvText) => applyParsedRemote(parseRemoteText(tsvText));

  /// Clears all loaded shared remote ban entries from memory.
  void clearRemote() {
    _remoteByGame.clear();
    _remoteCount = 0;
  }

  Ban? _scopedOfNormalized(
    Map<String, Map<String, Ban>> byGame,
    String ip,
    String pk,
    String g,
    String? sub,
  ) {
    if (byGame.isEmpty) return null;
    if (g.isNotEmpty && g != '*') {
      final scoped = byGame[g];
      if (scoped != null) {
        final hit = (pk.isNotEmpty ? scoped[pk] : null) ?? scoped[ip];
        if (hit != null) return hit;
      }
      if (sub != null) {
        final subScoped = byGame[sub];
        if (subScoped != null) {
          final hit = (pk.isNotEmpty ? subScoped[pk] : null) ?? subScoped[ip];
          if (hit != null) return hit;
        }
      }
    }
    final global = byGame['*'];
    if (global != null) {
      return (pk.isNotEmpty ? global[pk] : null) ?? global[ip];
    }
    return null;
  }

  Ban? _scopedOf(Map<String, Map<String, Ban>> byGame, String ip, int port, String game, {String gamedir = '', int appId = 0}) {
    if (byGame.isEmpty) return null;
    final pk = port > 0 ? _k(ip, port) : '';
    final g = game.trim().toLowerCase();
    final sub = (g == 'halflife_steam') ? banSubGameScope(g, gamedir: gamedir, appId: appId) : null;
    return _scopedOfNormalized(byGame, ip, pk, g, sub);
  }

  Ban? _remoteOf(String ip, int port, String game, {String gamedir = '', int appId = 0}) =>
      _scopedOf(_remoteByGame, ip, port, game, gamedir: gamedir, appId: appId);

  Ban? _autoOf(String ip, int port, String game, {String gamedir = '', int appId = 0}) =>
      _scopedOf(_autoByGame, ip, port, game, gamedir: gamedir, appId: appId);

  bool isAllowed(String ip, int port) {
    if (_allow.isEmpty) return false;
    return _allow.containsKey(ip) || (port > 0 && _allow.containsKey(_k(ip, port)));
  }

  /// Single-pass ban check returning both allow-list status and ban reason without duplicate key/game allocations.
  ({bool allowed, String? reason}) check(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) {
    final hasAny = _allow.isNotEmpty || _autoByGame.isNotEmpty || _manual.isNotEmpty || _remoteByGame.isNotEmpty;
    if (!hasAny) return const (allowed: false, reason: null);
    final pk = port > 0 ? _k(ip, port) : '';
    if (_allow.isNotEmpty && (_allow.containsKey(ip) || (pk.isNotEmpty && _allow.containsKey(pk)))) {
      return const (allowed: true, reason: null);
    }
    String? gNorm;
    String? sub;
    var subResolved = false;
    String normG() => gNorm ??= game.trim().toLowerCase();
    String? subG() {
      if (!subResolved) {
        subResolved = true;
        final g = normG();
        sub = g == 'halflife_steam' ? banSubGameScope(g, gamedir: gamedir, appId: appId) : null;
      }
      return sub;
    }

    if (_autoByGame.isNotEmpty) {
      final a = _scopedOfNormalized(_autoByGame, ip, pk, normG(), subG());
      if (a != null) return (allowed: false, reason: a.reason);
    }
    if (_manual.isNotEmpty) {
      final r = pk.isNotEmpty ? _manual[pk] : null;
      if (r != null) return (allowed: false, reason: 'by hand: $r');
      final r2 = _manual[ip];
      if (r2 != null) return (allowed: false, reason: 'by hand: $r2');
    }
    if (_remoteByGame.isNotEmpty) {
      final rem = _scopedOfNormalized(_remoteByGame, ip, pk, normG(), subG());
      if (rem != null) return (allowed: false, reason: 'shared: ${rem.reason}');
    }
    return const (allowed: false, reason: null);
  }

  bool isBanned(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) =>
      check(ip, port, game: game, gamedir: gamedir, appId: appId).reason != null;
  bool _byHand(String ip, int port) =>
      _manual.isNotEmpty && (_manual.containsKey(ip) || (port > 0 && _manual.containsKey(_k(ip, port))));

  void _putBounded(Map<String, DateTime> m, String key, DateTime at) {
    if (!m.containsKey(key) && m.length >= banMaxEntries) {
      m.remove(m.keys.first);
    }
    m[key] = at.toUtc();
  }

  void seen(String ip, int port, DateTime at) {
    if (plainV4(ip) != ip || port < 0 || port > 65535) return;
    _putBounded(_looked, _k(ip, port), at);
  }

  /// Not looked at in 6 hours, and not banned, or banned by the observer with the last proof 7 days old.
  bool due(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) {
    final n = now();
    final t = _looked[_k(ip, port)];
    // F18a: a time after now (the clock jumped) counts as due
    if (t != null && !t.isAfter(n) && n.difference(t) < banAgain) return false;
    if (!isBanned(ip, port, game: game, gamedir: gamedir, appId: appId)) return true;
    final b = _autoOf(ip, port, game, gamedir: gamedir, appId: appId);
    return !_byHand(ip, port) && b != null && (b.last.isAfter(n) || n.difference(b.last) >= banRenew);
  }

  bool isAuto(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) =>
      isBanned(ip, port, game: game, gamedir: gamedir, appId: appId) &&
      !_byHand(ip, port) &&
      _autoOf(ip, port, game, gamedir: gamedir, appId: appId) != null;

  /// Since the last call: bans proven again, bans lifted by a clean look.
  (int, int) takeCounts() {
    final r = (_renewed, _lifted);
    _renewed = 0;
    _lifted = 0;
    return r;
  }

  /// Takes one look, returning true when it added a ban. Local bans are scoped by [game].
  bool record(Look? l, DateTime at, {String game = ''}) {
    if (l == null || plainV4(l.host) != l.host) return false;
    final key = _k(l.host, l.port);
    final g = _normGame(game);
    _putBounded(_looked, key, at);
    if (l.clean) {
      _putClean(key, at.toUtc());
      var port = false;
      var whole = false;
      void liftBucket(String bucketKey) {
        final b = _autoByGame[bucketKey];
        if (b == null) return;
        final removedPort = b.remove(key);
        if (removedPort != null) {
          _autoCount--;
          _mirrorDelta(bucketKey, removedPort, -1);
          port = true;
        }
        final removedWhole = b.remove(l.host);
        if (removedWhole != null) {
          _autoCount--;
          _mirrorDelta(bucketKey, removedWhole, -1);
          whole = true;
        }
        if (b.isEmpty) _autoByGame.remove(bucketKey);
      }

      liftBucket(g);
      if (g != '*') liftBucket('*');
      if (_autoCount < 0) _autoCount = 0;
      if (port || whole) {
        _lifted++;
        if (port) changed?.call(false, l.host, l.port, 'clean look');
        if (whole) changed?.call(false, l.host, 0, 'clean look');
      }
    }
    final reason = l.ban;
    if (reason == null || _autoCount >= banMaxEntries || isAllowed(l.host, l.port)) return false;
    final bucket = _autoByGame[g] ??= <String, Ban>{};
    final old = bucket[key];
    var isNew = old == null;
    if (isNew) {
      _autoCount++;
    } else {
      _renewed++;
      _mirrorDelta(g, old, -1);
    }
    final nextBan = old == null ? Ban(l.host, l.port, reason, l.evidence, at, at, game: g) : old.renewed(reason, l.evidence, at);
    bucket[key] = nextBan;
    _mirrorDelta(g, nextBan, 1);
    if (isNew) changed?.call(true, l.host, l.port, reason);
    // Restrict local whole-IP escalation strictly to single-game proven P2 mirror farms with 0 clean ports.
    if (g == '*' || reason != mirrorBan) return isNew;
    final proven = _mirrorPortCounts[g]?[l.host] ?? 0;
    if (proven >= banIpAfter && (_cleanHostCounts[l.host] ?? 0) == 0) {
      final w = bucket[l.host];
      final wNew = w == null;
      isNew |= wNew;
      if (wNew) _autoCount++;
      final r = '$proven ports proven fake';
      bucket[l.host] = w == null ? Ban(l.host, 0, r, l.evidence, at, at, game: g) : w.renewed(r, w.evidence, at);
      if (wNew) changed?.call(true, l.host, 0, r);
    }
    return isNew;
  }

  /// Drops entries 30 days after their last proof, and older observations.
  void prune(DateTime at) {
    for (final g in _autoByGame.keys.toList()) {
      final bucket = _autoByGame[g]!;
      for (final k in bucket.keys.toList()) {
        var b = bucket[k]!;
        // F18b: a proof after now (the clock was set back, or ran ahead once) counts from now: the 30 days end from here
        if (b.last.isAfter(at)) {
          b = bucket[k] = Ban(b.ip, b.port, b.reason, b.evidence, b.first.isAfter(at) ? at : b.first, at, game: b.game);
        }
        if (at.difference(b.last) > banKeep) {
          bucket.remove(k);
          _mirrorDelta(g, b, -1);
          _autoCount--;
          changed?.call(false, b.ip, b.port, 'expired, no proof for 30 days');
        }
      }
      if (bucket.isEmpty) _autoByGame.remove(g);
    }
    if (_autoCount < 0) _autoCount = 0;
    _looked.removeWhere((_, t) => at.difference(t) > banKeep);
    _clean.removeWhere((k, t) {
      if (at.difference(t) > banKeep) {
        _cleanHostDelta(k, -1);
        return true;
      }
      return false;
    });
    while (_looked.length > banMaxEntries) {
      _looked.remove(_looked.keys.first);
    }
    while (_clean.length > banMaxEntries) {
      final oldest = _clean.keys.first;
      _clean.remove(oldest);
      _cleanHostDelta(oldest, -1);
    }
    final atUtc = at.toUtc();
    for (final g in _remoteByGame.keys.toList()) {
      final bucket = _remoteByGame[g]!;
      for (final k in bucket.keys.toList()) {
        var b = bucket[k]!;
        if (b.last.isAfter(atUtc)) {
          b = bucket[k] = Ban(b.ip, b.port, b.reason, b.evidence, b.first.isAfter(atUtc) ? atUtc : b.first, atUtc, game: b.game);
        }
        if (atUtc.difference(b.last) > banKeep) {
          bucket.remove(k);
          _remoteCount--;
        }
      }
      if (bucket.isEmpty) _remoteByGame.remove(g);
    }
    if (_remoteCount < 0) _remoteCount = 0;
  }

  static String _iso(DateTime t) => t.toUtc().toIso8601String();

  static String _isoCached(DateTime t, Map<int, String> cache) {
    final us = t.microsecondsSinceEpoch;
    final hit = cache[us];
    if (hit != null) return hit;
    final s = _iso(t);
    if (cache.length < 2048) cache[us] = s;
    return s;
  }

  List<Ban> _sortedAuto({bool excludeAllowed = false}) {
    final out = <Ban>[];
    final checkAllow = excludeAllowed && _allow.isNotEmpty;
    for (final m in _autoByGame.values) {
      if (!checkAllow) {
        out.addAll(m.values);
      } else {
        for (final b in m.values) {
          if (!isAllowed(b.ip, b.port)) out.add(b);
        }
      }
    }
    out.sort((a, b) {
      final g = a.game.compareTo(b.game);
      if (g != 0) return g;
      final c = a.ip.compareTo(b.ip);
      return c != 0 ? c : a.port.compareTo(b.port);
    });
    return out;
  }

  String _formatBansV2({bool excludeAllowed = false}) {
    final bans = _sortedAuto(excludeAllowed: excludeAllowed);
    final sb = StringBuffer('$banListVersion\n# ip\tport (0 = whole IP)\treason\tfirst\tlast\tevidence\n');
    final isoCache = <int, String>{};
    for (var i = 0; i < bans.length; i++) {
      final b = bans[i];
      sb
        ..write(b.ip)
        ..write('\t')
        ..write(b.port)
        ..write('\t')
        ..write(_flat(b.reason))
        ..write('\t')
        ..write(_isoCached(b.first, isoCache))
        ..write('\t')
        ..write(_isoCached(b.last, isoCache))
        ..write('\t')
        ..write(_flat(b.evidence))
        ..write('\n');
    }
    return sb.toString();
  }

  String _formatBansV3({bool excludeAllowed = false}) {
    final bans = _sortedAuto(excludeAllowed: excludeAllowed);
    final sb = StringBuffer('$banListV3Version\n# game\tip\tport (0 = whole IP)\treason\tfirst\tlast\tevidence\n');
    final isoCache = <int, String>{};
    for (var i = 0; i < bans.length; i++) {
      final b = bans[i];
      if (b.game == '*' && b.port == 0) continue;
      sb
        ..write(b.game)
        ..write('\t')
        ..write(b.ip)
        ..write('\t')
        ..write(b.port)
        ..write('\t')
        ..write(_flat(b.reason))
        ..write('\t')
        ..write(_isoCached(b.first, isoCache))
        ..write('\t')
        ..write(_isoCached(b.last, isoCache))
        ..write('\t')
        ..write(_flat(b.evidence))
        ..write('\n');
    }
    return sb.toString();
  }

  /// Formats the observer ban list as v2 TSV for public publishing, excluding any allow-listed entry.
  String toPublishTsv() => _formatBansV2(excludeAllowed: true);

  String _formatObserverState() {
    final sb = StringBuffer('$observerStateVersion\n# kind\tip\tport\tat\n');
    void writeMap(String kind, Map<String, DateTime> m) {
      final keys = m.keys.toList()..sort();
      for (final k in keys.take(banMaxEntries)) {
        final colon = k.indexOf(':');
        final ip = colon > 0 ? k.substring(0, colon) : k;
        final port = colon > 0 ? (tryInt(k.substring(colon + 1)) ?? 0) : 0;
        if (plainV4(ip) != ip || port < 0 || port > 65535) continue;
        sb.write('$kind\t$ip\t$port\t${_iso(m[k]!)}\n');
      }
    }

    writeMap('looked', _looked);
    writeMap('clean', _clean);
    return sb.toString();
  }

  void _loadObserverState() {
    final t = store?.read(observerStateFile, banFileMax);
    if (t == null || t.isEmpty) return;
    final len = t.length;
    var nl = t.indexOf('\n');
    final headerEnd = nl < 0 ? len : nl;
    if (t.substring(0, headerEnd).trimRight() != observerStateVersion) return;
    if (nl < 0) return;
    final dateCache = <String, DateTime>{};
    var pos = nl + 1;
    var seenLines = 1;
    final maxLines = banMaxEntries * 2 + 4;
    while (pos < len && seenLines < maxLines) {
      seenLines++;
      nl = t.indexOf('\n', pos);
      final lineEnd = nl < 0 ? len : nl;
      final end = lineEnd > pos && t.codeUnitAt(lineEnd - 1) == 0x0D ? lineEnd - 1 : lineEnd;
      final lineStart = pos;
      pos = nl < 0 ? len : nl + 1;
      if (end <= lineStart || t.codeUnitAt(lineStart) == 0x23) continue;
      final t1 = _findTab(t, lineStart, end);
      if (t1 < 0) continue;
      final t2 = _findTab(t, t1 + 1, end);
      if (t2 < 0) continue;
      final t3 = _findTab(t, t2 + 1, end);
      if (t3 < 0) continue;
      final kind = t.substring(lineStart, t1);
      if (kind != 'looked' && kind != 'clean') continue;
      final ip = t.substring(t1 + 1, t2);
      if (plainV4(ip) != ip) continue;
      final port = tryInt(t.substring(t2 + 1, t3));
      if (port == null || port < 0 || port > 65535) continue;
      final t4 = _findTab(t, t3 + 1, end);
      final at = _parseUtcFast(t.substring(t3 + 1, t4 >= 0 ? t4 : end), dateCache);
      if (at == null) continue;
      final key = _k(ip, port);
      if (kind == 'looked' && _looked.length < banMaxEntries) {
        _looked[key] = at;
      } else if (kind == 'clean' && _clean.length < banMaxEntries) {
        final existed = _clean.containsKey(key);
        _clean[key] = at;
        if (!existed) _cleanHostDelta(key, 1);
      }
    }
  }

  void save() {
    final s = store;
    if (s == null) return;
    s.write('banlist.tsv', _formatBansV3());
    s.write(observerStateFile, _formatObserverState());
    _loadManual();
  }

  void _load() {
    final t = store?.read('banlist.tsv', banFileMax);
    if (t == null || t.isEmpty) return;
    final len = t.length;
    var nl = t.indexOf('\n');
    final headerEnd = nl < 0 ? len : nl;
    final header = t.substring(0, headerEnd).trimRight();
    final bool isV3;
    if (header == banListV3Version) {
      isV3 = true;
    } else if (header == banListVersion) {
      isV3 = false;
    } else {
      return;
    }
    if (nl < 0) return;

    final validGames = <String, bool>{};
    final internPool = <String, String>{};
    final dateCache = <String, DateTime>{};
    var pos = nl + 1;
    var dataLines = 0;
    final maxDataLines = banMaxEntries + 2;
    while (pos < len && dataLines < maxDataLines && _autoCount < banMaxEntries) {
      dataLines++;
      nl = t.indexOf('\n', pos);
      final lineEnd = nl < 0 ? len : nl;
      final end = lineEnd > pos && t.codeUnitAt(lineEnd - 1) == 0x0D ? lineEnd - 1 : lineEnd;
      final lineStart = pos;
      pos = nl < 0 ? len : nl + 1;
      if (end <= lineStart || t.codeUnitAt(lineStart) == 0x23) continue;

      final t1 = _findTab(t, lineStart, end);
      if (t1 < 0) continue;
      final t2 = _findTab(t, t1 + 1, end);
      if (t2 < 0) continue;
      final t3 = _findTab(t, t2 + 1, end);
      if (t3 < 0) continue;
      final t4 = _findTab(t, t3 + 1, end);
      if (t4 < 0) continue;
      final t5 = _findTab(t, t4 + 1, end);
      if (t5 < 0) continue;

      final String game;
      final String ip;
      final int? port;
      final String rawReason;
      final String firstStr;
      final String lastStr;
      final String rawEvidence;
      if (isV3) {
        final rawGame = t.substring(lineStart, t1);
        if (!_isValidGame(validGames, rawGame)) continue;
        game = _intern(internPool, rawGame);
        ip = t.substring(t1 + 1, t2);
        port = tryInt(t.substring(t2 + 1, t3));
        if (port == null || port < 0 || port > 65535 || plainV4(ip) != ip) continue;
        if (game == '*' && port == 0) continue;
        rawReason = t.substring(t3 + 1, t4);
        firstStr = t.substring(t4 + 1, t5);
        final t6 = _findTab(t, t5 + 1, end);
        if (t6 >= 0) {
          lastStr = t.substring(t5 + 1, t6);
          final t7 = _findTab(t, t6 + 1, end);
          rawEvidence = t.substring(t6 + 1, t7 >= 0 ? t7 : end);
        } else {
          lastStr = t.substring(t5 + 1, end);
          rawEvidence = '';
        }
      } else {
        game = '*';
        ip = t.substring(lineStart, t1);
        port = tryInt(t.substring(t1 + 1, t2));
        if (port == null || port < 0 || port > 65535 || plainV4(ip) != ip) continue;
        if (port == 0) continue;
        rawReason = t.substring(t2 + 1, t3);
        firstStr = t.substring(t3 + 1, t4);
        lastStr = t.substring(t4 + 1, t5);
        final t6 = _findTab(t, t5 + 1, end);
        rawEvidence = t.substring(t5 + 1, t6 >= 0 ? t6 : end);
      }

      final first = _parseUtcFast(firstStr, dateCache);
      final last = _parseUtcFast(lastStr, dateCache);
      if (first == null || last == null) continue;
      final bucket = _autoByGame[game] ??= <String, Ban>{};
      final key = _k(ip, port);
      final prev = bucket[key];
      if (prev == null) {
        _autoCount++;
      } else {
        _mirrorDelta(game, prev, -1);
      }
      final reason = rawReason.isEmpty ? '' : _intern(internPool, rawReason);
      final evidence = rawEvidence.isEmpty ? '' : _intern(internPool, rawEvidence);
      final nextBan = Ban(ip, port, reason, evidence, first, last, game: game);
      bucket[key] = nextBan;
      _mirrorDelta(game, nextBan, 1);
    }
  }

  Map<String, String> _readAddrs(String file, String fallback) {
    final m = <String, String>{};
    final t = store?.read(file, banMaxText);
    if (t == null) return m;
    for (final raw in t.split('\n').take(banMaxEntries)) {
      final (ok, key, reason) = parseBanLine(raw);
      if (ok == true) m[key] = reason.isNotEmpty ? reason : fallback;
    }
    return m;
  }

  void _loadManual() {
    _manual = _readAddrs('banlist-manual.txt', 'listed by hand');
    _allow = _readAddrs('banlist-allow.txt', 'allowed by hand');
  }

  String get manualText => store?.read('banlist-manual.txt', banMaxText) ?? '';
  String get allowText => store?.read('banlist-allow.txt', banMaxText) ?? '';

  /// Writes the hand list (manual) or the allow list as typed; the count of lines that are no entry, -1 = refused.
  int saveText(bool manual, String text) {
    final s = store;
    text = text.replaceAll('\r\n', '\n');
    if (s == null || text.length > banMaxText) return -1;
    final bad = text.split('\n').where((l) => parseBanLine(l).$1 == false).length;
    if (!s.write(manual ? 'banlist-manual.txt' : 'banlist-allow.txt', text)) return -1;
    _loadManual();
    return bad;
  }

  /// Why an address is banned now, or null when it is not (or allowed).
  String? why(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) =>
      check(ip, port, game: game, gamedir: gamedir, appId: appId).reason;

  Ban? _removeAutoKey(String bucketKey, String key) {
    final bucket = _autoByGame[bucketKey];
    if (bucket == null) return null;
    final b = bucket.remove(key);
    if (b != null) {
      _mirrorDelta(bucketKey, b, -1);
      _autoCount--;
      if (_autoCount < 0) _autoCount = 0;
      if (bucket.isEmpty) _autoByGame.remove(bucketKey);
    }
    return b;
  }

  /// Takes an observer or shared entry out and puts the address on the allow list. Returns true when there was one.
  bool unban(String ip, int port, {String game = '', String gamedir = '', int appId = 0}) {
    final key = _k(ip, port);
    final g = game.trim().toLowerCase();
    Ban? b;
    if (g.isNotEmpty && g != '*') {
      b = _removeAutoKey(g, key);
      if (b == null) {
        final sub = banSubGameScope(g, gamedir: gamedir, appId: appId);
        if (sub != null) b = _removeAutoKey(sub, key);
      }
    }
    b ??= _removeAutoKey('*', key);
    if (b == null && g.isEmpty) {
      for (final gk in _autoByGame.keys.toList()) {
        b = _removeAutoKey(gk, key);
        if (b != null) break;
      }
    }
    Ban? rem;
    if (b == null) {
      rem = _remoteOf(ip, port, game, gamedir: gamedir, appId: appId);
      if (rem == null && game.isEmpty) {
        final pk = port > 0 ? key : '';
        for (final bucket in _remoteByGame.values) {
          rem = (pk.isNotEmpty ? bucket[pk] : null) ?? bucket[ip];
          if (rem != null) break;
        }
      }
    }
    if (b == null && rem == null) return false;
    final reason = b?.reason ?? rem!.reason;
    final d = now();
    final day = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    if (store != null) {
      final allow = allowText;
      final saved = saveText(false, '$allow${allow.isNotEmpty && !allow.endsWith('\n') ? '\n' : ''}$key unbanned $day (${_flat(reason)})\n');
      if (saved < 0) {
        // Restore removed auto ban if allow-list write failed so state stays consistent.
        if (b != null) {
          final bucket = _autoByGame[b.game] ??= <String, Ban>{};
          bucket[key] = b;
          _autoCount++;
          _mirrorDelta(b.game, b, 1);
        }
        return false;
      }
    } else {
      _allow[key] = 'unbanned $day (${_flat(reason)})';
    }
    if (rem != null && rem.port == port) {
      final bucket = _remoteByGame[rem.game];
      if (bucket != null && bucket.remove(key) != null) {
        _remoteCount--;
        if (bucket.isEmpty) _remoteByGame.remove(rem.game);
      }
    }
    if (b != null) save();
    changed?.call(false, ip, port, 'unbanned on the admin page');
    return true;
  }
}

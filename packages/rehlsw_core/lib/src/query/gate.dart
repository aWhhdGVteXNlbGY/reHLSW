/// Politeness towards game servers and masters, central for every query path (02-queries rules 81, 87 to 90; 03-masters rules 66 to 69).
library;

import 'dart:async';
import 'dart:typed_data';

import '../common/debug_log.dart';
import '../common/ip.dart';
import 'record.dart';
import 'transport.dart';

/// Spacing per server (rule 81): two operations on one address and port start at least 2.5 s apart;
/// one operation per address and kind runs at a time, a second caller joins it (rule 87).
class QueryGate {
  QueryGate(this.clock, {this.gapMs = 2500});
  final Clock clock;
  final int gapMs;
  final Map<String, int> _next = {};
  final Map<String, Future<Object?>> _running = {};
  int _nextAt = 4000;

  void _prune(int now) {
    if (_next.length > _nextAt) {
      _next.removeWhere((_, v) => v < now);
      _nextAt = _next.length * 2 < 4000 ? 4000 : _next.length * 2;
    }
  }

  Future<void> enter(String host, int port) async {
    final now = clock.nowMs();
    _prune(now);
    final key = '$host:$port';
    final n = _next[key];
    final at = n != null && n > now ? n : now;
    _next[key] = at + gapMs;
    final wait = at - now;
    if (wait > 0) await clock.delay(wait);
  }

  /// A list pass asked [host]:[port] at [atMs]: the next single operation keeps its gap from then.
  void note(String host, int port, int atMs) {
    _prune(atMs);
    final key = '$host:$port';
    final n = atMs + gapMs;
    if ((_next[key] ?? 0) < n) _next[key] = n;
  }

  /// The operation of [kind] on the address: the running one when there is one, else [run] now.
  Future<T> share<T>(String kind, String host, int port, Future<T> Function() run, {CancelToken? cancel}) {
    final key = '$kind|$host:$port';
    final r = _running[key];
    if (r != null) return r.then((v) => v as T);
    final f = run();
    _running[key] = f;
    void done() {
      if (identical(_running[key], f)) _running.remove(key);
    }

    final unreg = cancel?.onCancel(done);
    f.then(
      (_) {
        unreg?.call();
        done();
      },
      onError: (Object _) {
        unreg?.call();
        done();
      },
    );
    return f;
  }

  /// The running operation of [kind] on the address, if any.
  Future<Object?>? running(String kind, String host, int port) => _running['$kind|$host:$port'];

  final Map<String, (List<int>, bool)> _challenges = {};

  /// The A2S challenge a server gave (06 S13: reused between ticks) and whether its info asks for it.
  (List<int>, bool)? challengeOf(String host, int port) => _challenges['$host:$port'];
  void setChallenge(String host, int port, List<int> c, bool forInfo) {
    if (_challenges.length >= 400) _challenges.remove(_challenges.keys.first);
    _challenges['$host:$port'] = (List<int>.of(c), forInfo);
  }

  void forgetChallenge(String host, int port) => _challenges.remove('$host:$port');

  static const int _legacyGoldSrcCap = 2048;
  final Set<String> _legacyGoldSrc = <String>{};

  /// True when [host]:[port] answered legacy `details` while ignoring modern A2S queries.
  bool isLegacyGoldSrc(String host, int port) => _legacyGoldSrc.contains('$host:$port');

  void markLegacyGoldSrc(String host, int port) {
    final key = '$host:$port';
    if (_legacyGoldSrc.contains(key)) return;
    if (_legacyGoldSrc.length >= _legacyGoldSrcCap) _legacyGoldSrc.remove(_legacyGoldSrc.first);
    _legacyGoldSrc.add(key);
  }

  void clearLegacyGoldSrc(String host, int port) => _legacyGoldSrc.remove('$host:$port');

  static const int _swat4Gs1Cap = 512;
  final Set<String> _swat4Gs1 = <String>{};

  /// True when SWAT 4 server [host]:[port] answered GS1 `\status\` instead of GS3.
  bool isSwat4Gs1(String host, int port) => _swat4Gs1.contains('$host:$port');

  void markSwat4Gs1(String host, int port) {
    final key = '$host:$port';
    if (_swat4Gs1.contains(key)) return;
    if (_swat4Gs1.length >= _swat4Gs1Cap) _swat4Gs1.remove(_swat4Gs1.first);
    _swat4Gs1.add(key);
  }

  void clearSwat4Gs1(String host, int port) => _swat4Gs1.remove('$host:$port');

  static const int _gs1NoStatusCap = 512;
  final Set<String> _gs1NoStatus = <String>{};

  /// True when GS1 server [host]:[port] did not return server info on `\status\` and answered `\basic\\info\\rules\` + `\players\` instead.
  bool isGs1NoStatus(String host, int port) => _gs1NoStatus.contains('$host:$port');

  void markGs1NoStatus(String host, int port) {
    final key = '$host:$port';
    if (_gs1NoStatus.contains(key)) return;
    if (_gs1NoStatus.length >= _gs1NoStatusCap) _gs1NoStatus.remove(_gs1NoStatus.first);
    _gs1NoStatus.add(key);
  }

  void clearGs1NoStatus(String host, int port) => _gs1NoStatus.remove('$host:$port');

  final Map<String, (int, Object?)> _tracked = {};

  /// A server tracked by the details band (06 S13): its pace is the tracker's; the tracker's answers stand in for other queries.
  void track(String host, int port) {
    if (_tracked.length < 8) _tracked['$host:$port'] = (-1, null);
  }

  void untrack(String host, int port) => _tracked.remove('$host:$port');
  bool tracked(String host, int port) => _tracked.containsKey('$host:$port');

  /// The tracker's latest answer at [atMs].
  void tracking(String host, int port, int atMs, Object? answer) {
    final k = '$host:$port';
    if (_tracked.containsKey(k)) _tracked[k] = (atMs, answer);
    note(host, port, atMs);
  }

  /// The tracker's answer of the server when it is at most [maxAgeMs] old.
  Object? trackedAnswer(String host, int port, {int maxAgeMs = 3000}) {
    final t = _tracked['$host:$port'];
    if (t == null || t.$1 < 0 || clock.nowMs() - t.$1 > maxAgeMs) return null;
    return t.$2;
  }
}

/// A bucket of [burst] tokens, one more every [refillMs]; a take below zero waits its turn (first come, first served).
class _Buckets {
  _Buckets(this.burst, this.refillMs);
  final int burst;
  final double refillMs;
  final Map<String, (double, int)> _b = {};
  int _lookAt = 4000;

  /// Milliseconds the caller must wait for its token.
  int take(String key, int now) {
    // Prune old entries only when the table doubles since the last sweep (scanning the
    // whole table on every packet made 60000 addresses cost 17 s of CPU)
    if (_b.length > _lookAt) {
      _b.removeWhere((_, v) => now - v.$2 > burst * refillMs + 60000);
      _lookAt = _b.length * 2 < 4000 ? 4000 : _b.length * 2;
    }
    final (t0, at) = _b[key] ?? (burst.toDouble(), now);
    var t = t0 + (now - at) / refillMs;
    if (t > burst) t = burst.toDouble();
    t -= 1;
    _b[key] = (t, now);
    return t < 0 ? (-t * refillMs).ceil() : 0;
  }
}

/// Packets to servers (rule 88): per address and port 12 in a row, then one a second; per address (all ports) 24 in a row,
/// then 16 a second. Only addresses outside the own network; masters are let through (they have [MasterGate]).
class WireGate {
  WireGate(this.clock, {int burst = 12, int refillMs = 1000, int hostBurst = 24, int hostPerSecond = 16})
      : _port = _Buckets(burst, refillMs.toDouble()),
        _host = _Buckets(hostBurst, 1000 / hostPerSecond);
  final Clock clock;
  final _Buckets _port, _host;
  final Set<String> _masters = {};

  /// Sends that had to wait (checks).
  int waits = 0;

  static int _fastV4(String s) {
    final len = s.length;
    if (len < 7 || len > 15) return -1;
    var acc = 0;
    var dots = 0;
    var cur = 0;
    var digits = 0;
    for (var i = 0; i < len; i++) {
      final c = s.codeUnitAt(i);
      if (c == 0x2E) {
        if (digits == 0 || dots == 3 || cur > 255) return -1;
        acc = (acc << 8) | cur;
        dots++;
        cur = 0;
        digits = 0;
      } else if (c >= 0x30 && c <= 0x39) {
        if (digits == 3) return -1;
        cur = cur * 10 + (c - 0x30);
        digits++;
      } else {
        return -1;
      }
    }
    if (dots != 3 || digits == 0 || cur > 255) return -1;
    return (acc << 8) | cur;
  }

  /// Gated: every address but this computer, the own network, 0/8, multicast and broadcast.
  static bool gated(String host) {
    final v4 = _fastV4(host);
    if (v4 >= 0) {
      final b0 = (v4 >> 24) & 0xFF;
      final b1 = (v4 >> 16) & 0xFF;
      return !(b0 == 0 ||
          b0 == 10 ||
          b0 == 127 ||
          b0 >= 224 ||
          (b0 == 172 && b1 >= 16 && b1 <= 31) ||
          (b0 == 192 && b1 == 168) ||
          (b0 == 169 && b1 == 254));
    }
    final b = v4OfAny(host);
    if (b != null) {
      return !(privateV4(b) || b[0] == 127 || b[0] == 0 || b[0] >= 224);
    }
    final v6 = parseIPv6(host);
    if (v6 == null) return true;
    var z = true;
    for (var i = 0; i < 15; i++) {
      if (v6[i] != 0) {
        z = false;
        break;
      }
    }
    if (z && v6[15] == 1) return false;
    return !((v6[0] & 0xfe) == 0xfc || (v6[0] == 0xfe && (v6[1] & 0xc0) == 0x80));
  }

  final Set<String> _trackedKeys = {};
  final _Buckets _track = _Buckets(12, 1000 / 6);
  final Map<String, String> _gameByKey = <String, String>{};
  final Map<String, int> _lastWaitLogByHost = <String, int>{};
  static const int _waitLogIntervalMs = 5000;
  static const int _waitLogHostCap = 512;

  /// Records a diagnostic game key for [ip]:[port] (only when [DebugLog.enabled], bounded).
  void noteGame(String ip, int port, String gameKey) {
    if (!DebugLog.enabled || gameKey.isEmpty) return;
    final k = '$ip:$port';
    if (_gameByKey.length >= 512 && !_gameByKey.containsKey(k)) {
      _gameByKey.remove(_gameByKey.keys.first);
    }
    _gameByKey[k] = gameKey;
  }

  /// A tracked server (06 S13): one tick a second with the packets of its protocol, 6 a second at most.
  void track(String ip, int port, bool on, {String game = ''}) {
    final k = '$ip:$port';
    if (on) {
      if (_trackedKeys.length < 8) _trackedKeys.add(k);
      if (game.isNotEmpty) noteGame(ip, port, game);
    } else {
      _trackedKeys.remove(k);
    }
  }

  void master(String ip, int port) {
    if (_masters.length < 400) _masters.add('$ip:$port');
  }

  Future<void> take(String host, int port) async {
    await takeTimed(host, port);
  }

  Future<int> takeTimed(String host, int port) async {
    if (!gated(host)) return 0;
    final key = '$host:$port';
    if (_masters.contains(key)) return 0;
    final now = clock.nowMs();
    final a = (_trackedKeys.contains(key) ? _track : _port).take(key, now), b = _host.take(host, now);
    final w = a > b ? a : b;
    if (w > 0) {
      waits++;
      if (w >= 50 && DebugLog.enabled) {
        final lastAt = _lastWaitLogByHost[host];
        if (lastAt == null || now - lastAt >= _waitLogIntervalMs) {
          if (_lastWaitLogByHost.length >= _waitLogHostCap && !_lastWaitLogByHost.containsKey(host)) {
            _lastWaitLogByHost.remove(_lastWaitLogByHost.keys.first);
          }
          _lastWaitLogByHost[host] = now;
          final g = _gameByKey[key] ?? '';
          final gPart = g.isNotEmpty ? ' game=$g' : '';
          DebugLog.log('gate', 'wait $host:$port$gPart ms=$w');
        }
      }
      await clock.delay(w);
    }
    return w;
  }
}

/// Masters (03-masters rules 66 to 69): DNS answers kept an hour (a failure not kept), answers 0.0.0.0, loopback, multicast
/// or broadcast for a name are "blocked by your DNS"; requests to one master start [gapMs] apart.
class MasterGate {
  MasterGate(this.clock, this.wire, {this.gapMs = 5000});
  final Clock clock;
  final WireGate wire;
  final int gapMs;
  static const int dnsKeepMs = 3600000, dnsWaitMs = 4000;
  final Map<String, (String, int)> _dns = {};
  final Map<String, int> _next = {};
  int _nextAt = 400;

  /// Host names whose DNS answer was blocked, with that answer (lower case names, 100 at most).
  final Map<String, String> blocked = {};

  /// Master hosts the user entered (03 rule 61a; lower case, 400 at most): asked [gapMs] apart like every master, but
  /// never let through the [WireGate]: packets to an address somebody typed keep the budget of a server.
  final Set<String> _own = {};

  void own(String host) {
    if (_own.length < 400) _own.add(host.toLowerCase());
  }

  static bool _ipText(String h) => parseIPv4(h) != null || h.contains(':');

  /// A DNS answer no master has: 0/8, 127/8, multicast, broadcast, ::, ::1.
  static bool blockedAnswer(String ip) {
    final b = v4OfAny(ip);
    if (b != null) return b[0] == 0 || b[0] == 127 || b[0] >= 224;
    final v6 = parseIPv6(ip);
    return v6 != null && v6.sublist(0, 15).every((x) => x == 0) && v6[15] <= 1;
  }

  /// The address of a master host: cached an hour, time limited, a blocked answer refused (null).
  Future<String?> resolve(Network net, String host) async {
    if (_ipText(host)) return host;
    final k = host.toLowerCase();
    final now = clock.nowMs();
    final c = _dns[k];
    if (c != null && now - c.$2 < dnsKeepMs) return c.$1;
    final ip = await net.resolve(host, dnsWaitMs);
    if (ip == null) {
      _dns.remove(k);
      return null;
    }
    if (blockedAnswer(ip)) {
      _dns.remove(k);
      if (blocked.length < 100 || blocked.containsKey(k)) blocked[k] = ip;
      return null;
    }
    blocked.remove(k);
    if (_dns.length >= 200) _dns.remove(_dns.keys.first);
    _dns[k] = (ip, now);
    return ip;
  }

  /// A request to a master: its address, then its slot (requests to one master address start [gapMs] apart).
  Future<String?> open(Network net, String host, int port, {bool Function()? cancelled}) async {
    if (cancelled?.call() ?? false) return null;
    final ip = await resolve(net, host);
    if (ip == null || (cancelled?.call() ?? false)) return null;
    if (!_own.contains(host.toLowerCase())) wire.master(ip, port);
    final key = '$ip:$port';
    while (true) {
      if (cancelled?.call() ?? false) return null;
      final now = clock.nowMs();
      final nextAt = _next[key] ?? 0;
      if (now >= nextAt) {
        if (_next.length > _nextAt) {
          _next.removeWhere((_, v) => v < now);
          _nextAt = _next.length * 2 < 400 ? 400 : _next.length * 2;
        }
        _next[key] = now + gapMs;
        return ip;
      }
      final left = nextAt - now;
      final step = left < 50 ? left : 50;
      await delayCancellable(clock, step);
    }
  }

  static const int _json333MaxStaleMs = 60 * 60 * 1000;

  final Map<String, ({int atMs, int savedAtMs, List<Endpoint> eps, bool answered})> _json333Cache = {};

  /// Checks the per-gamename 333networks JSON cooldown ([cooldownMs], 0 = always allowed).
  /// Returns null when a fresh HTTP query is permitted (stamping the reservation atomically while
  /// preserving the last good endpoints up to 1 hour in case the refresh fails),
  /// or returns the cached endpoints to reuse while the cooldown is active.
  ({List<Endpoint> eps, bool answered})? takeJson333Slot(String gamename, int cooldownMs) {
    if (cooldownMs <= 0) return null;
    final key = gamename.trim().toLowerCase();
    final now = clock.nowMs();
    final prev = _json333Cache[key];
    final prevFresh = prev != null &&
        prev.answered &&
        prev.savedAtMs > 0 &&
        now >= prev.savedAtMs &&
        now - prev.savedAtMs < _json333MaxStaleMs;
    if (prev != null && now >= prev.atMs && now - prev.atMs < cooldownMs) {
      return (eps: prevFresh ? prev.eps : const <Endpoint>[], answered: prevFresh);
    }
    if (_json333Cache.length >= 200 && !_json333Cache.containsKey(key)) {
      _json333Cache.removeWhere((_, v) => now < v.atMs || now - v.atMs >= cooldownMs);
      if (_json333Cache.length >= 200) return const (eps: <Endpoint>[], answered: false);
    }
    _json333Cache[key] = (
      atMs: now,
      savedAtMs: prevFresh ? prev.savedAtMs : 0,
      eps: prevFresh ? prev.eps : const <Endpoint>[],
      answered: prevFresh,
    );
    return null;
  }

  /// Stores the endpoints returned by a successful 333networks JSON query so sweeps inside the cooldown reuse them.
  /// Failed refreshes (`answered == false`) leave any previously cached good endpoints intact.
  void saveJson333Result(String gamename, List<Endpoint> eps, {required bool answered}) {
    final key = gamename.trim().toLowerCase();
    final prev = _json333Cache[key];
    if (prev == null || !answered) return;
    _json333Cache[key] = (
      atMs: prev.atMs,
      savedAtMs: clock.nowMs(),
      eps: List<Endpoint>.unmodifiable(eps),
      answered: true,
    );
  }

  /// Returns the last good cached 333networks endpoints for [gamename] if still within [_json333MaxStaleMs], else null.
  List<Endpoint>? cachedJson333Endpoints(String gamename) {
    final key = gamename.trim().toLowerCase();
    final now = clock.nowMs();
    final prev = _json333Cache[key];
    if (prev == null || !prev.answered || prev.savedAtMs <= 0) return null;
    if (now < prev.savedAtMs || now - prev.savedAtMs >= _json333MaxStaleMs) return null;
    return prev.eps;
  }

  /// Pre-stamps a cooldown reservation for [gamename] so worker restarts or `--once` runs cannot re-poll immediately.
  void seedJson333Cooldown(String gamename) {
    final key = gamename.trim().toLowerCase();
    if (key.isEmpty || (_json333Cache.length >= 200 && !_json333Cache.containsKey(key))) return;
    _json333Cache[key] = (atMs: clock.nowMs(), savedAtMs: 0, eps: const <Endpoint>[], answered: false);
  }

  /// The blocked DNS answer of a master name, if any.
  String? blockedOf(String host) => blocked[host.toLowerCase()];
}

/// Bytes and packets in and out of every query, master, HTTP list and rcon call (03 rule 70): totals and a rate over the last seconds.
/// UDP payloads, TCP bytes as written and read, HTTP bodies (out: the address). Read only for the app.
class Traffic {
  Traffic(this.clock);
  final Clock clock;
  int packetsIn = 0, packetsOut = 0, bytesIn = 0, bytesOut = 0;
  final Map<int, (int, int)> _secs = {};

  void _sec(int inB, int outB) {
    final s = clock.nowMs() ~/ 1000;
    final o = _secs[s] ?? (0, 0);
    _secs[s] = (o.$1 + inB, o.$2 + outB);
    if (_secs.length > 16) _secs.removeWhere((k, _) => k < s - 12);
  }

  void sent(int bytes, {int packets = 1}) {
    packetsOut += packets;
    bytesOut += bytes;
    _sec(0, bytes);
  }

  void received(int bytes, {int packets = 1}) {
    packetsIn += packets;
    bytesIn += bytes;
    _sec(bytes, 0);
  }

  /// Bytes a second in and out over the last [seconds] whole seconds (the running second left out).
  (double, double) rate({int seconds = 5}) {
    final now = clock.nowMs() ~/ 1000;
    var i = 0, o = 0;
    for (var s = now - seconds; s < now; s++) {
      final v = _secs[s];
      if (v != null) {
        i += v.$1;
        o += v.$2;
      }
    }
    return (i / seconds, o / seconds);
  }
}

/// The network every query sees: UDP packets and TCP connects to servers wait for the [WireGate].
class GatedNetwork implements Network, PinnedHttp, CancellableHttp {
  GatedNetwork(this.inner, this.wire, [Traffic? traffic]) : traffic = traffic ?? Traffic(wire.clock);
  final Network inner;
  final WireGate wire;
  final Traffic traffic;

  HttpAnswer? _in(HttpAnswer? a) {
    if (a != null) traffic.received(a.body.length);
    return a;
  }

  @override
  Future<String?> resolve(String host, int timeoutMs) => inner.resolve(host, timeoutMs);

  @override
  Future<UdpLink?> udp(String host, int port) async {
    final l = await inner.udp(host, port);
    return l == null ? null : _GatedUdp(l, wire, traffic, host, port);
  }

  @override
  Future<BulkUdp?> bulkUdp() async {
    final b = await inner.bulkUdp();
    return b == null ? null : _GatedBulk(b, wire, traffic);
  }

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async {
    await wire.take(host, port);
    final t = await inner.tcp(host, port, timeoutMs);
    return t == null ? null : _CountedTcp(t, traffic);
  }

  @override
  Future<HttpAnswer?> getUrl(String url, {required int maxBytes, required int timeoutMs, Map<String, String>? headers}) async {
    traffic.sent(url.length);
    return _in(await inner.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers));
  }

  @override
  Future<HttpAnswer?> getUrlCancellable(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
    CancelToken? cancel,
  }) async {
    final n = inner;
    traffic.sent(url.length);
    return _in(await (n is CancellableHttp
        ? (n as CancellableHttp).getUrlCancellable(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers, cancel: cancel)
        : n.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs, headers: headers)));
  }

  @override
  Future<HttpAnswer?> httpGet(String host, int port, String path, {required int maxBytes, required int timeoutMs}) async {
    await wire.take(host, port);
    traffic.sent(path.length);
    return _in(await inner.httpGet(host, port, path, maxBytes: maxBytes, timeoutMs: timeoutMs));
  }

  @override
  Future<HttpAnswer?> getPinned(String url, String pinSha256, {required int maxBytes, required int timeoutMs}) async {
    final n = inner;
    traffic.sent(url.length);
    return _in(await (n is PinnedHttp
        ? (n as PinnedHttp).getPinned(url, pinSha256, maxBytes: maxBytes, timeoutMs: timeoutMs)
        : n.getUrl(url, maxBytes: maxBytes, timeoutMs: timeoutMs)));
  }

  @override
  Future<String?> badCertPin(String url, {required int timeoutMs}) async {
    final n = inner;
    return n is PinnedHttp ? (n as PinnedHttp).badCertPin(url, timeoutMs: timeoutMs) : null;
  }
}

class _GatedUdp implements UdpLink, LocalPortUdp, GatedUdpMetrics, TimedUdpLink, ReusableUdpLink {
  _GatedUdp(this.l, this.wire, this.traffic, this.host, this.port);
  final UdpLink l;
  final WireGate wire;
  final Traffic traffic;
  final String host;
  final int port;
  int _gateWaitMs = 0;

  @override
  int get localPort => l is LocalPortUdp ? (l as LocalPortUdp).localPort : 0;

  @override
  int get gateWaitMs => _gateWaitMs;

  @override
  bool get isAlive => l is ReusableUdpLink ? (l as ReusableUdpLink).isAlive : true;

  @override
  void drain() {
    if (l is ReusableUdpLink) (l as ReusableUdpLink).drain();
  }

  @override
  Future<void> send(List<int> b) async {
    _gateWaitMs += await wire.takeTimed(host, port);
    traffic.sent(b.length);
    return l.send(b);
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    final b = await l.receive(timeoutMs);
    if (b != null) traffic.received(b.length);
    return b;
  }

  @override
  Future<(Uint8List, int)?> receiveTimed(int timeoutMs) async {
    final inner = l;
    if (inner is TimedUdpLink) {
      final m = await (inner as TimedUdpLink).receiveTimed(timeoutMs);
      if (m != null) traffic.received(m.$1.length);
      return m;
    }
    final b = await l.receive(timeoutMs);
    if (b == null) return null;
    traffic.received(b.length);
    return (b, wire.clock.nowMs());
  }

  @override
  void close() => l.close();
}

class _GatedBulk implements BulkUdp, TimedBulkUdp, ClosableBulkUdp {
  _GatedBulk(this.l, this.wire, this.traffic);
  final BulkUdp l;
  final WireGate wire;
  final Traffic traffic;
  bool _closed = false;

  @override
  bool get isClosed => _closed || isBulkClosed(l);

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    await wire.take(to.host, to.port);
    traffic.sent(b.length);
    return l.send(b, to);
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    final m = await l.receive(timeoutMs);
    if (m != null) traffic.received(m.$1.length);
    return m;
  }

  @override
  Future<(Uint8List, Endpoint, int)?> receiveTimed(int timeoutMs) async {
    final inner = l;
    if (inner is TimedBulkUdp) {
      final m = await (inner as TimedBulkUdp).receiveTimed(timeoutMs);
      if (m != null) traffic.received(m.$1.length);
      return m;
    }
    final m = await l.receive(timeoutMs);
    if (m == null) return null;
    traffic.received(m.$1.length);
    return (m.$1, m.$2, wire.clock.nowMs());
  }

  @override
  void close() {
    _closed = true;
    l.close();
  }
}

class _CountedTcp implements TcpLink {
  _CountedTcp(this.l, this.traffic);
  final TcpLink l;
  final Traffic traffic;
  @override
  Future<void> write(List<int> b) {
    traffic.sent(b.length);
    return l.write(b);
  }

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    final b = await l.read(max, timeoutMs);
    if (b != null && b.isNotEmpty) traffic.received(b.length);
    return b;
  }

  @override
  void close() => l.close();
}

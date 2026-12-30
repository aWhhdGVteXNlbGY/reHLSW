import 'dart:async';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart' show a2sDetailsRequest, a2sInfoRequest;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

Uint8List _q3Reply(String name, {int players = 3, String map = 'q3dm6'}) => Uint8List.fromList(
  '\xff\xff\xff\xffstatusResponse\n\\sv_hostname\\$name\\mapname\\$map\\sv_maxclients\\16\\g_gametype\\0\n${'10 30 "Player"\n' * players}'.codeUnits,
);

Uint8List _a2sInfoReply({
  required String name,
  required String map,
  required String folder,
  required int appId,
  int players = 4,
  int maxPlayers = 8,
  String keywords = '',
}) {
  final out = BytesBuilder()
    ..add(const [0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17])
    ..add(name.codeUnits)
    ..addByte(0)
    ..add(map.codeUnits)
    ..addByte(0)
    ..add(folder.codeUnits)
    ..addByte(0)
    ..add('Left 4 Dead 2'.codeUnits)
    ..addByte(0)
    ..addByte(appId & 0xFF)
    ..addByte((appId >> 8) & 0xFF)
    ..addByte(players)
    ..addByte(maxPlayers)
    ..addByte(0)
    ..addByte(0x64)
    ..addByte(0x6C)
    ..addByte(0)
    ..addByte(1)
    ..add('2.2.4.3'.codeUnits)
    ..addByte(0);
  if (keywords.isNotEmpty) {
    out
      ..addByte(0x20)
      ..add(keywords.codeUnits)
      ..addByte(0);
  }
  return out.takeBytes();
}

Uint8List _a2sChallengeReply(List<int> token) =>
    Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0x41, ...token]);

Uint8List _goldSrcInfoReply({
  required String name,
  required String map,
  required String folder,
  required String desc,
  required int proto,
  required int appId,
  int players = 2,
  int maxPlayers = 20,
  String version = '1.1.2.7/Stdio',
}) {
  final out = BytesBuilder()
    ..add([0xFF, 0xFF, 0xFF, 0xFF, 0x49, proto])
    ..add(name.codeUnits)
    ..addByte(0)
    ..add(map.codeUnits)
    ..addByte(0)
    ..add(folder.codeUnits)
    ..addByte(0)
    ..add(desc.codeUnits)
    ..addByte(0)
    ..addByte(appId & 0xFF)
    ..addByte((appId >> 8) & 0xFF)
    ..addByte(players)
    ..addByte(maxPlayers)
    ..addByte(0)
    ..addByte(0x64)
    ..addByte(0x6C)
    ..addByte(0)
    ..addByte(0)
    ..add(version.codeUnits)
    ..addByte(0);
  return out.takeBytes();
}

Uint8List _detailsReply({
  required String address,
  required String name,
  required String map,
  required String folder,
  required String desc,
  required int proto,
  int players = 2,
  int maxPlayers = 20,
}) {
  final out = BytesBuilder()
    ..add(const [0xFF, 0xFF, 0xFF, 0xFF, 0x6D])
    ..add(address.codeUnits)
    ..addByte(0)
    ..add(name.codeUnits)
    ..addByte(0)
    ..add(map.codeUnits)
    ..addByte(0)
    ..add(folder.codeUnits)
    ..addByte(0)
    ..add(desc.codeUnits)
    ..addByte(0)
    ..addByte(players)
    ..addByte(maxPlayers)
    ..addByte(proto)
    ..addByte(0x64)
    ..addByte(0x6C)
    ..addByte(0)
    ..addByte(0);
  return out.takeBytes();
}

bool _bytesEqual(Uint8List a, Uint8List b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _TimedSend {
  _TimedSend(this.atMs, this.ep, this.bytes);
  final int atMs;
  final Endpoint ep;
  final Uint8List bytes;
}

class _SimBulkUdp implements BulkUdp, ClosableBulkUdp {
  _SimBulkUdp(this.clock, this.onSend);
  final FakeClock clock;
  final List<Uint8List> Function(Endpoint ep, Uint8List payload, int atMs) onSend;
  final List<_TimedSend> sends = <_TimedSend>[];
  final List<(Uint8List, Endpoint)> _rx = <(Uint8List, Endpoint)>[];
  bool _closed = false;

  @override
  bool get isClosed => _closed;

  @override
  Future<void> send(List<int> b, Endpoint to) async {
    if (_closed) return;
    final payload = Uint8List.fromList(b);
    final now = clock.nowMs();
    sends.add(_TimedSend(now, to, payload));
    final replies = onSend(to, payload, now);
    for (final r in replies) {
      _rx.add((r, to));
    }
  }

  @override
  Future<(Uint8List, Endpoint)?> receive(int timeoutMs) async {
    if (_closed) return null;
    if (_rx.isNotEmpty) {
      return _rx.removeAt(0);
    }
    await clock.delay(timeoutMs);
    if (_closed || _rx.isEmpty) return null;
    return _rx.removeAt(0);
  }

  @override
  void close() {
    _closed = true;
    _rx.clear();
  }
}

class _SimUdpLink implements UdpLink {
  _SimUdpLink(this.clock, this.ep, this.onSend);
  final FakeClock clock;
  final Endpoint ep;
  final List<Uint8List> Function(Endpoint ep, Uint8List payload, int atMs) onSend;
  final List<Uint8List> _rx = <Uint8List>[];

  @override
  Future<void> send(List<int> b) async {
    _rx.addAll(onSend(ep, Uint8List.fromList(b), clock.nowMs()));
  }

  @override
  Future<Uint8List?> receive(int timeoutMs) async {
    if (_rx.isNotEmpty) return _rx.removeAt(0);
    await clock.delay(timeoutMs);
    if (_rx.isEmpty) return null;
    return _rx.removeAt(0);
  }

  @override
  void close() => _rx.clear();
}

class _SimNet implements Network {
  _SimNet(this.clock, this.onSend, {this.httpReply});
  final FakeClock clock;
  final List<Uint8List> Function(Endpoint ep, Uint8List payload, int atMs) onSend;
  final HttpAnswer? Function(String url)? httpReply;
  final List<_SimBulkUdp> openedBulk = <_SimBulkUdp>[];
  int singleUdpCalls = 0;

  @override
  Future<BulkUdp?> bulkUdp() async {
    final u = _SimBulkUdp(clock, onSend);
    openedBulk.add(u);
    return u;
  }

  @override
  Future<UdpLink?> udp(String host, int port) async {
    singleUdpCalls++;
    return _SimUdpLink(clock, Endpoint(host, port), onSend);
  }

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => null;

  @override
  Future<String?> resolve(String host, int timeoutMs) async => host;

  @override
  Future<HttpAnswer?> getUrl(
    String url, {
    required int maxBytes,
    required int timeoutMs,
    Map<String, String>? headers,
  }) async => httpReply?.call(url);

  @override
  Future<HttpAnswer?> httpGet(
    String host,
    int port,
    String path, {
    required int maxBytes,
    required int timeoutMs,
  }) async => null;
}

void main() {
  group('viewportProbe single-socket pacing and interleaving', () {
    test('uses one shared bulk socket under 64 rows, paces per IP, skips tracked, and sends 1 round with 0 retries', () async {
      final clock = FakeClock();
      final silentEp = const Endpoint('198.51.100.99', 27960);
      final trackedEp = const Endpoint('198.51.100.50', 27960);
      final multiIp = '198.51.100.10';
      final otherIp = '198.51.100.20';

      final net = _SimNet(clock, (ep, payload, atMs) {
        if (ep == silentEp) return const [];
        return [_q3Reply('Srv ${ep.host}:${ep.port}')];
      });
      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      env.gate.track(trackedEp.host, trackedEp.port);
      final q3 = Rig.catalog.byName('Quake 3 Arena')!;

      final eps = <Endpoint>[
        Endpoint(multiIp, 27960),
        Endpoint(multiIp, 27961),
        Endpoint(multiIp, 27962),
        Endpoint(otherIp, 27960),
        trackedEp,
        silentEp,
      ];

      final streamed = <ServerRecord>[];
      final rows = await clock.run(
        () => viewportProbe(
          Queries(env),
          q3,
          eps,
          found: streamed.add,
        ),
      );

      expect(net.openedBulk.length, 1, reason: 'must use one shared bulk UDP socket even for 6 rows');
      expect(net.singleUdpCalls, 0, reason: 'must never fall back to per-server _single() sockets');
      expect(rows.length, 4);
      expect(streamed.length, 4);

      final sends = net.openedBulk.single.sends;
      expect(sends.where((s) => s.ep == trackedEp), isEmpty, reason: 'Preview tracked row must be skipped');
      expect(sends.where((s) => s.ep == silentEp).length, 1, reason: '1 round / 0 retries for silent endpoints');

      // Non-blocking per-IP interleaving: otherIp fires immediately without waiting 250 ms behind multiIp.
      final multiSends = sends.where((s) => s.ep.host == multiIp).toList();
      final otherSend = sends.firstWhere((s) => s.ep.host == otherIp);
      expect(multiSends.length, 3);
      expect(otherSend.atMs, lessThan(multiSends[1].atMs), reason: 'other IP must interleave before multiIp 250 ms spacing');
      expect(multiSends[1].atMs - multiSends[0].atMs, greaterThanOrEqualTo(250));
      expect(multiSends[2].atMs - multiSends[1].atMs, greaterThanOrEqualTo(250));
    });

    test('reuses A2sChallengeCache across viewportProbe passes and invalidates stale tokens on silence', () async {
      final clock = FakeClock();
      final ep = const Endpoint('198.51.100.77', 27015);
      final token = const [0x11, 0x22, 0x33, 0x44];
      var dropAll = false;
      var challengeReplies = 0;

      final net = _SimNet(clock, (target, payload, atMs) {
        if (dropAll) return const [];
        final hasToken = payload.length == a2sInfoRequest.length + 4 &&
            payload[payload.length - 4] == token[0] &&
            payload[payload.length - 3] == token[1] &&
            payload[payload.length - 2] == token[2] &&
            payload[payload.length - 1] == token[3];
        if (!hasToken) {
          challengeReplies++;
          return [_a2sChallengeReply(token)];
        }
        return [
          _a2sInfoReply(
            name: 'Valve EU #1',
            map: 'c2m1_highway',
            folder: 'left4dead2',
            appId: 550,
            players: 3,
            maxPlayers: 4,
            keywords: 'coop',
          ),
        ];
      });

      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final cache = A2sChallengeCache();
      final l4d2 = Rig.catalog.byKey('left4dead2')!;

      // First pass: server challenges, token is cached.
      final first = await clock.run(() => viewportProbe(Queries(env, challengeCache: cache), l4d2, [ep]));
      expect(first.length, 1);
      expect(challengeReplies, 1);
      expect(cache.get(ep.host, ep.port, clock.nowMs()), isNotNull);

      // Second pass: cached token is sent immediately in 1 RTT with 0 new challenges.
      final second = await clock.run(() => viewportProbe(Queries(env, challengeCache: cache), l4d2, [ep]));
      expect(second.length, 1);
      expect(challengeReplies, 1, reason: 'cached A2S challenge token must avoid second 0x41 roundtrip');

      // Third pass with server silent: stale challenge token must be invalidated.
      dropAll = true;
      final third = await clock.run(() => viewportProbe(Queries(env, challengeCache: cache), l4d2, [ep]));
      expect(third, isEmpty);
      expect(cache.get(ep.host, ep.port, clock.nowMs()), isNull);
    });

    test('accepts halflife_won proto=0 details immediately without extra A2S probes or tail stalls', () async {
      final clock = FakeClock();
      final ip = '198.51.100.30';
      final eps = <Endpoint>[for (var i = 0; i < 10; i++) Endpoint(ip, 27015 + i)];

      final net = _SimNet(clock, (ep, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${ep.host}:${ep.port}',
              name: 'Berlin Crossplay ${ep.port}',
              map: 'de_dust2',
              folder: 'cstrike',
              desc: 'Counter-Strike 1.5',
              proto: 0,
              players: 4,
              maxPlayers: 20,
            ),
          ];
        }
        return const [];
      });
      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final won = Rig.catalog.byKey('halflife_won')!;
      final streamed = <ServerRecord>[];
      final startMs = clock.nowMs();

      final rows = await clock.run(
        () => viewportProbe(Queries(env), won, eps, found: streamed.add),
      );
      final elapsedMs = clock.nowMs() - startMs;

      expect(rows.length, 10);
      expect(streamed.length, 10);
      expect(rows.every((r) => r.proto == 0 && r.players == 4), isTrue);
      final sends = net.openedBulk.single.sends;
      expect(sends.length, 10, reason: 'must send exactly one details packet per endpoint');
      expect(sends.every((s) => _bytesEqual(s.bytes, a2sDetailsRequest)), isTrue);
      for (var i = 1; i < sends.length; i++) {
        final gap = sends[i].atMs - sends[i - 1].atMs;
        expect(gap, greaterThanOrEqualTo(250));
        expect(gap, lessThan(400), reason: 'fallback answers must release in-flight slots without 900 ms stalls');
      }
      expect(elapsedMs, lessThan(3000), reason: 'all single-probe fallbacks finish early without 900 ms tail wait');
    });

    test('halflife_won crossplay server completes two consecutive proto=0 viewport passes with updated map and players', () async {
      final clock = FakeClock();
      final ep = const Endpoint('198.51.100.31', 27020);
      var pass = 0;

      final net = _SimNet(clock, (target, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${target.host}:${target.port}',
              name: 'Berlin CS 1.5 | WON/Steam Crossplay',
              map: pass == 0 ? 'de_inferno' : 'de_nuke',
              folder: 'cstrike',
              desc: 'Counter-Strike 1.5',
              proto: 0,
              players: pass == 0 ? 6 : 9,
              maxPlayers: 20,
            ),
          ];
        }
        return const [];
      });
      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final won = Rig.catalog.byKey('halflife_won')!;

      pass = 0;
      final first = await clock.run(() => viewportProbe(Queries(env), won, [ep]));
      expect(first.length, 1);
      expect(first.single.proto, 0);
      expect(first.single.map, 'de_inferno');
      expect(first.single.players, 6);

      pass = 1;
      final second = await clock.run(() => viewportProbe(Queries(env), won, [ep]));
      expect(second.length, 1);
      expect(second.single.proto, 0);
      expect(second.single.map, 'de_nuke');
      expect(second.single.players, 9);

      expect(net.openedBulk.length, 2);
      expect(net.openedBulk[0].sends.length, 1);
      expect(net.openedBulk[1].sends.length, 1);
    });

    test('dual-probe viewport holds proto=0 fallback, upgrades on A2S_INFO, and promotes fallback when A2S is silent', () async {
      final clock = FakeClock();
      final epUpgrade = const Endpoint('198.51.100.41', 27015);
      final epFallbackOnly = const Endpoint('198.51.100.42', 27015);
      final token = const [0xAA, 0xBB, 0xCC, 0xDD];

      final net = _SimNet(clock, (ep, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${ep.host}:${ep.port}',
              name: ep == epUpgrade ? 'Upgrade Server' : 'Fallback Server',
              map: 'de_nuke',
              folder: 'cstrike',
              desc: 'Counter-Strike 1.5',
              proto: 0,
              players: 3,
              maxPlayers: 20,
            ),
          ];
        }
        if (ep == epUpgrade) {
          final hasTok = payload.length == a2sInfoRequest.length + 4 &&
              payload[payload.length - 4] == token[0] &&
              payload[payload.length - 3] == token[1] &&
              payload[payload.length - 2] == token[2] &&
              payload[payload.length - 1] == token[3];
          if (!hasTok) {
            return [_a2sChallengeReply(token)];
          }
          return [
            _goldSrcInfoReply(
              name: 'Upgrade Server',
              map: 'de_nuke',
              folder: 'cstrike',
              desc: 'Counter-Strike',
              proto: 48,
              appId: 10,
              players: 3,
              maxPlayers: 20,
            ),
          ];
        }
        return const [];
      });
      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final cache = A2sChallengeCache();
      cache.put(epFallbackOnly.host, epFallbackOnly.port, token, clock.nowMs(), forInfo: true);
      final hlSteam = Rig.catalog.byKey('halflife_steam')!;
      final streamed = <ServerRecord>[];

      final rows = await clock.run(
        () => viewportProbe(
          Queries(env, challengeCache: cache),
          hlSteam,
          [epUpgrade, epFallbackOnly],
          found: streamed.add,
        ),
      );

      expect(rows.length, 2);
      expect(streamed.length, 2, reason: 'each endpoint must emit exactly once');
      expect(streamed.map((r) => r.host).toSet(), <String>{epUpgrade.host, epFallbackOnly.host});
      final streamedByHost = {for (final r in streamed) r.host: r};
      expect(streamedByHost[epUpgrade.host]!.proto, 48, reason: 'upgraded reply must be the one streamed');
      expect(streamedByHost[epFallbackOnly.host]!.proto, 0, reason: 'promoted fallback must be streamed once');
      final byHost = {for (final r in rows) r.host: r};
      expect(byHost[epUpgrade.host]!.proto, 48, reason: 'A2S_INFO reply must replace held proto=0 fallback');
      expect(byHost[epUpgrade.host]!.appId, 10);
      expect(byHost[epFallbackOnly.host]!.proto, 0, reason: 'held proto=0 fallback must be promoted at end');
      expect(
        cache.get(epFallbackOnly.host, epFallbackOnly.port, clock.nowMs()),
        isNotNull,
        reason: 'promoted fallback endpoint must not be treated as silent',
      );
    });

    test('dual-probe held proto=0 fallbacks keep per-IP in-flight slots until A2S_INFO or timeout', () async {
      final clock = FakeClock();
      final ip = '198.51.100.44';
      final eps = <Endpoint>[
        Endpoint(ip, 27015),
        Endpoint(ip, 27016),
        Endpoint(ip, 27017),
        Endpoint(ip, 27018),
      ];
      final net = _SimNet(clock, (ep, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${ep.host}:${ep.port}',
              name: 'Steam Fallback ${ep.port}',
              map: 'de_dust2',
              folder: 'cstrike',
              desc: 'Counter-Strike 1.5',
              proto: 0,
            ),
          ];
        }
        return const [];
      });
      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final hlSteam = Rig.catalog.byKey('halflife_steam')!;
      final streamed = <ServerRecord>[];

      final rows = await clock.run(
        () => viewportProbe(Queries(env), hlSteam, eps, found: streamed.add),
      );

      expect(rows.length, 4);
      expect(streamed.length, 4);
      expect(rows.every((r) => r.proto == 0), isTrue);
      final detailSends = net.openedBulk.single.sends.where((s) => _bytesEqual(s.bytes, a2sDetailsRequest)).toList();
      expect(detailSends.length, 4);
      expect(detailSends[1].atMs - detailSends[0].atMs, greaterThanOrEqualTo(250));
      expect(detailSends[1].atMs - detailSends[0].atMs, lessThan(450));
      // With maxInFlightPerIp=2 and silent A2S_INFO, endpoints 3 and 4 wait for tailWaitMs (900 ms) timeout pruning.
      expect(detailSends[2].atMs - detailSends[0].atMs, greaterThanOrEqualTo(900));
      expect(detailSends[3].atMs - detailSends[1].atMs, greaterThanOrEqualTo(900));

      // When A2S_INFO upgrades a held fallback, the slot releases immediately without waiting 900 ms.
      final upClock = FakeClock();
      final upNet = _SimNet(upClock, (ep, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${ep.host}:${ep.port}',
              name: 'Steam Upgraded ${ep.port}',
              map: 'de_dust2',
              folder: 'cstrike',
              desc: 'Counter-Strike 1.5',
              proto: 0,
            ),
          ];
        }
        return [
          _goldSrcInfoReply(
            name: 'Steam Upgraded ${ep.port}',
            map: 'de_dust2',
            folder: 'cstrike',
            desc: 'Counter-Strike',
            proto: 48,
            appId: 10,
          ),
        ];
      });
      final upEnv = QueryEnv(catalog: Rig.catalog, net: upNet, clock: upClock);
      final upRows = await upClock.run(() => viewportProbe(Queries(upEnv), hlSteam, eps));
      expect(upRows.length, 4);
      expect(upRows.every((r) => r.proto == 48), isTrue);
      final upSends = upNet.openedBulk.single.sends.where((s) => _bytesEqual(s.bytes, a2sDetailsRequest)).toList();
      expect(upSends.length, 4);
      for (var i = 1; i < upSends.length; i++) {
        final gap = upSends[i].atMs - upSends[i - 1].atMs;
        expect(gap, greaterThanOrEqualTo(250));
        expect(gap, lessThan(450), reason: 'A2S_INFO upgrade must release per-IP in-flight slot immediately');
      }
    });

    test('dual-probe viewport skips fallback promotion on cancel but promotes on external socket close', () async {
      final hlSteam = Rig.catalog.byKey('halflife_steam')!;
      final ep = const Endpoint('198.51.100.43', 27015);
      final token = const [0x01, 0x02, 0x03, 0x04];

      // 1) Cancelled after fallback received: must not promote and must not mark silent.
      final cancelClock = FakeClock();
      var cancelNow = false;
      final cancelNet = _SimNet(cancelClock, (target, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${target.host}:${target.port}',
              name: 'Cancel Fallback',
              map: 'crossfire',
              folder: 'valve',
              desc: 'Half-Life',
              proto: 0,
            ),
          ];
        }
        return const [];
      });
      final cancelEnv = QueryEnv(catalog: Rig.catalog, net: cancelNet, clock: cancelClock);
      final cancelCache = A2sChallengeCache()..put(ep.host, ep.port, token, cancelClock.nowMs(), forInfo: true);
      final cancelStreamed = <ServerRecord>[];
      final cancelRows = await cancelClock.run(() {
        unawaited(cancelClock.delay(100).then((_) => cancelNow = true));
        return viewportProbe(
          Queries(cancelEnv, challengeCache: cancelCache),
          hlSteam,
          [ep],
          found: cancelStreamed.add,
          cancelled: () => cancelNow,
        );
      });
      expect(cancelRows, isEmpty);
      expect(cancelStreamed, isEmpty);
      expect(cancelCache.get(ep.host, ep.port, cancelClock.nowMs()), isNotNull);

      // 2) External socket close without cancel: already-received fallback must still be promoted.
      final closeClock = FakeClock();
      late _SimNet closeNet;
      closeNet = _SimNet(closeClock, (target, payload, atMs) {
        if (_bytesEqual(payload, a2sDetailsRequest)) {
          return [
            _detailsReply(
              address: '${target.host}:${target.port}',
              name: 'Close Fallback',
              map: 'crossfire',
              folder: 'valve',
              desc: 'Half-Life',
              proto: 0,
            ),
          ];
        }
        return const [];
      });
      final closeEnv = QueryEnv(catalog: Rig.catalog, net: closeNet, clock: closeClock);
      final closeStreamed = <ServerRecord>[];
      final closeRows = await closeClock.run(() {
        unawaited(closeClock.delay(100).then((_) => closeNet.openedBulk.single.close()));
        return viewportProbe(Queries(closeEnv), hlSteam, [ep], found: closeStreamed.add);
      });
      expect(closeRows.length, 1);
      expect(closeStreamed.length, 1);
      expect(closeRows.single.proto, 0);
    });
  });

  group('InternetLists.requery streaming and valve_master mode preservation', () {
    test('InternetLists.requery streams found callback as rows answer', () async {
      final clock = FakeClock();
      final net = _SimNet(clock, (ep, payload, atMs) => [_q3Reply('Live ${ep.port}')]);
      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final q3 = Rig.catalog.byName('Quake 3 Arena')!;
      // Use >= 64 endpoints so bulkProbe runs over the shared bulk socket.
      final eps = [for (var i = 0; i < 65; i++) Endpoint('198.51.100.${i + 1}', 27960)];
      final streamed = <ServerRecord>[];

      final rows = await clock.run(
        () => InternetLists(env).requery(q3, eps, found: streamed.add),
      );
      expect(rows.length, 65);
      expect(streamed.length, 65);
    });

    test('valve_master preserves feed mode when live A2S probe returns empty mode', () async {
      final clock = FakeClock();
      final ep1 = const Endpoint('1.2.3.4', 27015);
      final ep2 = const Endpoint('1.2.3.5', 27015);

      final l4d2 = Rig.catalog.byKey('left4dead2')!;
      final feedJson = encodeStaticFeedJson(
        gameKey: l4d2.key,
        updated: DateTime.utc(2026, 12, 27, 17, 0, 0),
        rows: [
          ServerRecord(
            name: 'Valve EU Coop',
            game: l4d2.name,
            players: 2,
            max: 4,
            map: 'c2m1_highway',
            pingMs: 0,
            host: ep1.host,
            port: ep1.port,
            mode: 'Coop',
            folder: 'left4dead2',
            appId: 550,
          ),
          ServerRecord(
            name: 'Valve EU Versus',
            game: l4d2.name,
            players: 6,
            max: 8,
            map: 'c8m1_apartment',
            pingMs: 0,
            host: ep2.host,
            port: ep2.port,
            mode: 'Coop',
            folder: 'left4dead2',
            appId: 550,
          ),
        ],
      );
      final gzBytes = gzipJsonBytes(feedJson);

      final net = _SimNet(
        clock,
        (ep, payload, atMs) {
          if (ep == ep1) {
            // Live probe omits keywords -> p.mode is empty; must preserve feed mode 'Coop'.
            return [
              _a2sInfoReply(
                name: 'Valve EU Coop',
                map: 'c2m1_highway',
                folder: 'left4dead2',
                appId: 550,
                players: 3,
                maxPlayers: 4,
                keywords: '',
              ),
            ];
          }
          // Live probe returns keywords 'versus' -> p.mode ('Versus') overrides feed mode.
          return [
            _a2sInfoReply(
              name: 'Valve EU Versus',
              map: 'c8m1_apartment',
              folder: 'left4dead2',
              appId: 550,
              players: 7,
              maxPlayers: 8,
              keywords: 'versus',
            ),
          ];
        },
        httpReply: (url) => HttpAnswer(200, gzBytes),
      );

      final env = QueryEnv(catalog: Rig.catalog, net: net, clock: clock);
      final res = await clock.run(
        () => InternetLists(
          env,
          feedUrl: 'https://feed.example.test',
          wallNow: () => DateTime.utc(2026, 12, 27, 17, 5, 0),
        ).list(l4d2, runFollowUps: false),
      );
      expect(res.rows.length, 2);
      final byHost = {for (final r in res.rows) r.host: r};
      expect(byHost[ep1.host]!.mode, 'Coop', reason: 'must preserve feed mode when probe mode is empty');
      expect(byHost[ep2.host]!.mode, 'Versus', reason: 'non-empty probe mode must win over feed mode');
    });
  });
}

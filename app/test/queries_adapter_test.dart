import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/net.dart';
import 'package:rehlsw/core/queries_adapter.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';

import 'support.dart';

class _NullTrackerNet extends FakeNet {
  _NullTrackerNet(this._queries);
  final Queries _queries;

  @override
  Queries? get queries => _queries;

  @override
  ServerTracker? tracker(
    GameDef d,
    String host,
    int port,
    int qport, {
    void Function(LiveResult partial)? onPartial,
    String carrierHint = '',
  }) => null;
}

class _CountingUdpLink implements UdpLink, ReusableUdpLink {
  _CountingUdpLink(this.inner);
  final UdpLink inner;
  bool alive = true;
  int drains = 0;
  int closes = 0;

  @override
  bool get isAlive => alive;

  @override
  void drain() {
    drains++;
    if (inner is ReusableUdpLink) {
      (inner as ReusableUdpLink).drain();
    }
  }

  @override
  Future<void> send(List<int> b) => inner.send(b);

  @override
  Future<Uint8List?> receive(int timeoutMs) => inner.receive(timeoutMs);

  @override
  void close() {
    alive = false;
    closes++;
    inner.close();
  }
}

class _CountingUdpNetwork extends FakeNetwork {
  _CountingUdpNetwork(super.clock);
  int udpBinds = 0;
  final List<_CountingUdpLink> links = <_CountingUdpLink>[];

  @override
  Future<UdpLink?> udp(String host, int port) async {
    udpBinds++;
    final raw = await super.udp(host, port);
    if (raw == null) return null;
    final wrapped = _CountingUdpLink(raw);
    links.add(wrapped);
    return wrapped;
  }
}

Uint8List _q3Pkt(String body) => Uint8List.fromList(<int>[0xFF, 0xFF, 0xFF, 0xFF, ...latin1.encode(body)]);

Uint8List _a2sInfoPkt({required String name, required String map, required int players, required int max, int bots = 0}) {
  final b = BytesBuilder()
    ..add(const <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48])
    ..add(utf8.encode(name))
    ..addByte(0)
    ..add(utf8.encode(map))
    ..addByte(0)
    ..add(utf8.encode('cstrike'))
    ..addByte(0)
    ..add(utf8.encode('Counter-Strike'))
    ..addByte(0)
    ..add(const <int>[10, 0])
    ..addByte(players)
    ..addByte(max)
    ..addByte(bots)
    ..addByte(0x64)
    ..addByte(0x6C)
    ..addByte(0)
    ..addByte(1)
    ..add(utf8.encode('1.1.2.7/Stdio'))
    ..addByte(0);
  return b.takeBytes();
}

Uint8List _a2sPlayersPkt(List<(String, int, double)> players) {
  final b = BytesBuilder()
    ..add(const <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x44])
    ..addByte(players.length);
  final bd = ByteData(8);
  for (var i = 0; i < players.length; i++) {
    final (name, score, secs) = players[i];
    b
      ..addByte(i)
      ..add(utf8.encode(name))
      ..addByte(0);
    bd.setInt32(0, score, Endian.little);
    bd.setFloat32(4, secs, Endian.little);
    b.add(bd.buffer.asUint8List());
  }
  return b.takeBytes();
}

void main() {
  test('CoreNet.tracker and ChallengeReusingServerNet.tracker route Doom carriers via carrierHint and scan records', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final coreNet = CoreNet(env);
    final wrapped = ChallengeReusingServerNet(coreNet);

    final doom = catalog.byKey('doom')!;
    final tracker = wrapped.tracker(doom, '198.51.100.40', 10666, 10666);
    expect(tracker, isNotNull);
    expect(doomCarriers, contains(tracker!.d.key), reason: 'must track using resolved carrier, not meta doom entry');

    final zanTracker = wrapped.tracker(doom, '148.72.141.8', 10671, 10671, carrierHint: 'zandronum');
    expect(zanTracker, isNotNull);
    expect(zanTracker!.d.key, 'zandronum');
    expect(coreNet.carrierOf('148.72.141.8', 10671), 'zandronum');
    // Subsequent call without carrierHint remembers the recorded carrier.
    expect(wrapped.tracker(doom, '148.72.141.8', 10671, 10671)!.d.key, 'zandronum');

    final odaTracker = wrapped.tracker(doom, '198.51.100.45', 10666, 10666, carrierHint: 'odamex');
    expect(odaTracker, isNotNull);
    expect(odaTracker!.d.key, 'odamex');
    expect(coreNet.carrierOf('198.51.100.45', 10666), 'odamex');
  });

  test('ChallengeReusingServerNet.tracker returns null when inner.tracker returns null', () {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final wrapped = ChallengeReusingServerNet(_NullTrackerNet(Queries(env)));

    final q3 = catalog.byKey('quake3')!;
    expect(wrapped.tracker(q3, '198.51.100.41', 27960, 27960), isNull);
  });

  test('AdaptiveGoldsrcTracker reuses one persistent UDP socket, preserves players on player drop, and closes on stop', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final adapter = GoldsrcQueryAdapter();
    final queries = Queries(env, challengeCache: adapter.challengeCache);
    final cs = catalog.byKey('halflife_steam')!;
    const infoReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x54, ...[83, 111, 117, 114, 99, 101, 32, 69, 110, 103, 105, 110, 101, 32, 81, 117, 101, 114, 121, 0]];
    const playerReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 0xFF, 0xFF, 0xFF, 0xFF];
    const rulesReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x56, 0xFF, 0xFF, 0xFF, 0xFF];
    const chalPkt = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x41, 1, 2, 3, 4];
    const playerChalReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x55, 1, 2, 3, 4];
    const rulesChalReq = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x56, 1, 2, 3, 4];
    final rulesPkt = Uint8List.fromList(<int>[0xFF, 0xFF, 0xFF, 0xFF, 0x45, 1, 0, ...utf8.encode('mp_timelimit'), 0, ...utf8.encode('20'), 0]);

    final srv = net.udpServer('198.51.100.50', 27015)
      ..on(infoReq, [_a2sInfoPkt(name: 'CS Pub', map: 'de_dust2', players: 2, max: 16)])
      ..on(playerReq, [chalPkt])
      ..on(playerChalReq, [_a2sPlayersPkt(<(String, int, double)>[('Alice', 10, 120.0), ('Bob', 5, 60.0)])])
      ..on(rulesReq, [chalPkt])
      ..on(rulesChalReq, [rulesPkt]);

    final seen = <LiveResult>[];
    final tracker = AdaptiveGoldsrcTracker(
      queries,
      cs,
      '198.51.100.50',
      27015,
      adapter: adapter,
      onAnswer: (res, ok) {
        if (ok) seen.add(res);
      },
    );

    await clock.run(() async {
      await tracker.start();
      await clock.delay(2200);
      expect(seen.length, greaterThanOrEqualTo(2));
      expect(seen.first.players.map((p) => p.name).toList(), <String>['Alice', 'Bob']);
      // One persistent UDP socket reused across ticks and drained before tick 2.
      expect(net.udpBinds, 1);
      expect(net.links.single.drains, greaterThanOrEqualTo(1));

      // Drop A2S_PLAYER answers while A2S_INFO still reports 2 players: previous roster must be preserved.
      srv
        ..silence()
        ..on(infoReq, [_a2sInfoPkt(name: 'CS Pub', map: 'de_dust2', players: 2, max: 16)]);
      final beforeDrop = seen.length;
      await clock.delay(2500);
      expect(seen.length, greaterThan(beforeDrop));
      expect(seen.last.players.map((p) => p.name).toList(), <String>['Alice', 'Bob']);

      // Simulating a dead socket forces a clean rebind on the next tick.
      net.links.single.alive = false;
      await clock.delay(2500);
      expect(net.udpBinds, 2);

      tracker.stop();
      expect(net.links.last.closes, greaterThanOrEqualTo(1));
    });
  });

  test('PausableServerTracker Q3 getinfo fallback preserves players/rules/version/bots, backs off, and recovers after 3 clean ticks', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final queries = Queries(env);
    final oa = catalog.byKey('openarena')!;
    final getstatus = _q3Pkt('getstatus\n');
    final getinfo = _q3Pkt('getinfo xxx');
    final statusReply = _q3Pkt(
      'statusResponse\n'
      '\\sv_hostname\\OA Arena\\mapname\\oa_dm1\\sv_maxclients\\16\\version\\ioq3 1.36 linux\\protocol\\71\\g_gametype\\0\\timelimit\\20\n'
      '12 40 "Alice"\n'
      '4 0 "BotSarge"\n',
    );
    final infoReply = _q3Pkt(
      'infoResponse\n'
      '\\hostname\\OA Arena\\mapname\\oa_dm2\\clients\\2\\sv_maxclients\\16\\protocol\\71\\gametype\\0\n',
    );

    final srv = net.udpServer('198.51.100.60', 27960)
      ..on(getstatus, [statusReply]);

    final tickTimes = <int>[];
    final results = <LiveResult>[];
    final tracker = PausableServerTracker(
      queries,
      oa,
      '198.51.100.60',
      27960,
      onAnswer: (res, ok) {
        if (ok) {
          tickTimes.add(clock.nowMs());
          results.add(res);
        }
      },
    );

    await clock.run(() async {
      await tracker.start();
      // Tick 1: clean getstatus reply.
      await clock.delay(500);
      expect(results.length, 1);
      expect(results.first.players.map((p) => p.name).toList(), <String>['Alice', 'BotSarge']);
      expect(results.first.info!.version, contains('1.36'));
      expect(results.first.info!.bots, 1);

      // Tick 2: getstatus rate-limited -> getinfo fallback.
      srv
        ..silence()
        ..on(getinfo, [infoReply]);
      await clock.delay(4500);
      expect(results.length, 2);
      final fb = results[1];
      expect(fb.infoOnlyFallback, isTrue);
      expect(fb.players.map((p) => p.name).toList(), <String>['Alice', 'BotSarge']);
      expect(fb.info!.map, 'oa_dm2', reason: 'updated getinfo mapname must apply');
      expect(fb.info!.version, contains('1.36'), reason: 'real version must not degrade to bare P71');
      expect(fb.info!.bots, 1, reason: 'bot count preserved when getinfo omits g_humanplayers');
      expect(fb.rule('timelimit'), '20', reason: 'prior cvars preserved across getinfo fallback');
      expect(fb.rule('mapname'), 'oa_dm2', reason: 'getinfo keys merged over prior cvars');
      expect(net.udpBinds, 1, reason: 'persistent UDP socket reused across Q3 ticks');

      // Restore getstatus: backed off at ~4500 ms until 3 clean replies, then recovers to ~1000 ms.
      srv
        ..silence()
        ..on(getstatus, [statusReply]);
      await clock.delay(20000);
      tracker.stop();
      expect(net.links.single.closes, 1);

      // Verify backoff gap right after fallback (>= 4000 ms) and recovery gap after 3 clean replies (< 2000 ms).
      expect(results.length, greaterThanOrEqualTo(6));
      final gapAfterFallback = tickTimes[2] - tickTimes[1];
      final gapAfterRecovery = tickTimes[5] - tickTimes[4];
      expect(gapAfterFallback, greaterThanOrEqualTo(4000));
      expect(gapAfterRecovery, lessThan(2000));
    });
  });

  test('PausableServerTracker enforces >= 10 s poll floor for HTTPS-only live games and keeps 1 s tick-1 miss retry', () async {
    final clock = FakeClock();
    final net = _CountingUdpNetwork(clock);
    net.names['play.example.org'] = '198.51.100.77';
    net.web['https://servers.luanti.org/list'] = (_, _) => HttpAnswer(
      200,
      Uint8List.fromList(
        utf8.encode(
          '{"list":[{"address":"play.example.org","port":30000,"name":"Domain Luanti","clients":3,"clients_max":20,"version":"5.9.0","gameid":"minetest"}]}',
        ),
      ),
    );
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final queries = Queries(env);
    final luanti = catalog.byKey('luanti')!;
    final got = <LiveResult>[];
    final tickTimes = <int>[];
    final tracker = PausableServerTracker(
      queries,
      luanti,
      'play.example.org',
      30000,
      onAnswer: (res, ok) {
        if (ok) {
          got.add(res);
          tickTimes.add(clock.nowMs());
        }
      },
    );

    await clock.run(() async {
      await tracker.start();
      await clock.delay(25000);
      tracker.stop();
    });
    expect(got.length, greaterThanOrEqualTo(2));
    expect(got.first.info!.name, 'Domain Luanti');
    expect(net.udpBinds, 0, reason: 'non-UDP HTTPS tracker must not bind UDP sockets');
    expect(tickTimes[1] - tickTimes[0], greaterThanOrEqualTo(10000), reason: 'HTTPS-only live tracker must poll at >= 10 s');

    // OpenRA and Soldat also enforce the 10 s HTTPS poll floor.
    for (final (key, url, body, host, port) in const <(String, String, String, String, int)>[
      (
        'openra_ra',
        'https://master.openra.net/games?type=json',
        '[{"name":"OpenRA RA","address":"71.187.161.39:1234","mods":"ra@release-20250330","map":"abc12345","state":1,"players":2,"maxplayers":8,"bots":0,"spectators":0,"protected":false}]',
        '71.187.161.39',
        1234,
      ),
      (
        'soldat',
        'https://api.soldat.pl/v0/servers',
        '{"Servers":[{"IP":"45.76.84.88","Port":23077,"Name":"Soldat CTF","NumPlayers":4,"MaxPlayers":12,"NumBots":0,"CurrentMap":"ctf_Ash","GameStyle":"CTF","Version":"1.7.1","Private":false}]}',
        '45.76.84.88',
        23077,
      ),
    ]) {
      final c = FakeClock();
      final fn = _CountingUdpNetwork(c);
      fn.web[url] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(body)));
      final e = QueryEnv(net: fn, clock: c, catalog: catalog);
      final times = <int>[];
      final tr = PausableServerTracker(
        Queries(e),
        catalog.byKey(key)!,
        host,
        port,
        onAnswer: (_, ok) {
          if (ok) times.add(c.nowMs());
        },
      );
      await c.run(() async {
        await tr.start();
        await c.delay(25000);
        tr.stop();
      });
      expect(times.length, greaterThanOrEqualTo(2), reason: key);
      expect(times[1] - times[0], greaterThanOrEqualTo(10000), reason: '$key poll floor >= 10 s');
    }

    // Separate check: 1st silent miss waits 1000 ms (matching trackWaitMs(1)) for faster tick-1 recovery.
    final clock2 = FakeClock();
    final net2 = _CountingUdpNetwork(clock2);
    final env2 = QueryEnv(net: net2, clock: clock2, catalog: catalog);
    final q2 = catalog.byKey('quake2')!;
    final missTimes = <int>[];
    final silentTracker = PausableServerTracker(
      Queries(env2),
      q2,
      '198.51.100.88',
      27910,
      onAnswer: (_, ok) {
        if (!ok) missTimes.add(clock2.nowMs());
      },
    );
    await clock2.run(() async {
      await silentTracker.start();
      await clock2.delay(8000);
      silentTracker.stop();
    });
    expect(missTimes.length, greaterThanOrEqualTo(2));
    // Gap between 1st miss and 2nd miss is 1000 ms retry wait + 1800 ms q2 timeout (~2800 ms, < 3500 ms).
    final firstMissGap = missTimes[1] - missTimes[0];
    expect(firstMissGap, greaterThanOrEqualTo(2500));
    expect(firstMissGap, lessThan(3500));
  });

  test('CoreNet.scan does not contact defaultSteamFeedUrl when static feed is disabled', () async {
    final clock = FakeClock();
    final requestedUrls = <String>[];
    final net = FakeNetwork(clock)
      ..webAll = (url, _) {
        requestedUrls.add(url);
        return HttpAnswer(503, Uint8List(0));
      };
    final env = QueryEnv(net: net, clock: clock, catalog: catalog);
    final coreNet = CoreNet(
      env,
      steamKey: () => '',
      feedUrl: () => feedUrlFrom('', 'off'),
      wallNow: () => DateTime.utc(2026, 12, 30, 10, 0, 0),
    );
    final cs16 = catalog.byKey('counterstrike16')!;

    await clock.run(() => coreNet.scan(cs16, dropFakes: true));
    expect(requestedUrls, isEmpty, reason: 'disabling static feed must not fall back to defaultSteamFeedUrl');
    expect(coreNet.internet.feedUrl, isEmpty);
  });
}

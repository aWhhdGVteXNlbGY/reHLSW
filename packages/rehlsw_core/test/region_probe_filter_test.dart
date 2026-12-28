import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, dpm, q3;

const String _feedBase = 'https://lists.example.org/v1';

List<int> _a2sInfo(String name, String map, String folder, int appId) => [
      0xFF, 0xFF, 0xFF, 0xFF, 0x49, 48,
      ...utf8.encode('$name\x00$map\x00$folder\x00Counter-Strike\x00'),
      appId & 0xFF, (appId >> 8) & 0xFF,
      5, 32, 0,
      0x64, 0x6C, 0, 1,
      ...utf8.encode('1.1.2.7\x00'),
    ];

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final cs16 = cat.byKey('counterstrike16')!;
  final now = DateTime.utc(2026, 12, 22, 15, 0, 0);

  test('valve static feed skips UDP probes for out-of-region hosts and records them in unprobedKeys', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final rows = <ServerRecord>[
      const ServerRecord(
        name: 'EU Dust2 #1',
        game: 'Counter-Strike 1.6',
        players: 14,
        max: 32,
        map: 'de_dust2',
        pingMs: 0,
        host: '8.8.1.1',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        appId: 10,
      ),
      const ServerRecord(
        name: 'EU Dust2 #2',
        game: 'Counter-Strike 1.6',
        players: 8,
        max: 32,
        map: 'de_inferno',
        pingMs: 0,
        host: '8.8.1.2',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        appId: 10,
      ),
      const ServerRecord(
        name: 'NA Pub #1',
        game: 'Counter-Strike 1.6',
        players: 20,
        max: 32,
        map: 'de_nuke',
        pingMs: 0,
        host: '9.9.1.1',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        appId: 10,
      ),
      const ServerRecord(
        name: 'NA Pub #2',
        game: 'Counter-Strike 1.6',
        players: 6,
        max: 32,
        map: 'de_train',
        pingMs: 0,
        host: '9.9.1.2',
        port: 27015,
        folder: 'cstrike',
        proto: 48,
        appId: 10,
      ),
    ];
    final feedGz = encodeStaticFeedGzipBytes(gameKey: cs16.key, rows: rows, updated: now);
    final feedUrl = feedGameUrl(_feedBase, cs16.key)!;
    net.webAll = (url, _) => url == feedUrl
        ? HttpAnswer(200, feedGz, headers: const {'content-encoding': 'gzip'})
        : HttpAnswer(404, Uint8List(0));
    const a2sPrefix = <int>[0xFF, 0xFF, 0xFF, 0xFF, 0x54];
    net.udpServer('8.8.1.1', 27015).onPrefix(a2sPrefix, [_a2sInfo('EU Dust2 #1 Live', 'de_dust2', 'cstrike', 10)]);
    net.udpServer('8.8.1.2', 27015).onPrefix(a2sPrefix, [_a2sInfo('EU Dust2 #2 Live', 'de_inferno', 'cstrike', 10)]);
    net.udpServer('9.9.1.1', 27015).onPrefix(a2sPrefix, [_a2sInfo('NA Pub #1 Live', 'de_nuke', 'cstrike', 10)]);
    net.udpServer('9.9.1.2', 27015).onPrefix(a2sPrefix, [_a2sInfo('NA Pub #2 Live', 'de_train', 'cstrike', 10)]);

    final lists = InternetLists(
      env,
      feedUrl: _feedBase,
      feed: StaticFeed(env, wallNow: () => now),
      dropFakes: false,
    );
    final res = await clock.run(
      () => lists.list(
        cs16,
        probeHost: (host) => host.startsWith('8.8.'),
        runFollowUps: false,
      ),
    );

    expect(net.udpServer('8.8.1.1', 27015).got, isNotEmpty);
    expect(net.udpServer('8.8.1.2', 27015).got, isNotEmpty);
    expect(net.udpServer('9.9.1.1', 27015).got, isEmpty);
    expect(net.udpServer('9.9.1.2', 27015).got, isEmpty);
    expect(res.rows.length, 4);
    expect(res.unprobedKeys, containsAll(<String>['9.9.1.1:27015', '9.9.1.2:27015']));
    expect(res.unprobedKeys, isNot(contains('8.8.1.1:27015')));
    expect(res.unprobedKeys, isNot(contains('8.8.1.2:27015')));
  });

  test('dpmaster UDP scan skips probing out-of-region endpoints and keeps them in unprobedKeys', () async {
    final r = Rig();
    final eu = [const Endpoint('8.8.2.1', 27960), const Endpoint('8.8.2.2', 27960)];
    final na = [const Endpoint('9.9.2.1', 27960), const Endpoint('9.9.2.2', 27960)];
    r.fake.names['master.example.org'] = '198.51.100.1';
    dpm(r.fake, '198.51.100.1', [...eu, ...na]);
    for (final e in [...eu, ...na]) {
      q3(r.fake, e.host, e.port);
    }
    final d = r.game('Quake 3 Arena').copyWith(onlineSource: 'dp:master.example.org/27950/68');

    final res = await r.clock.run(
      () => InternetLists(r.env).list(
        d,
        probeHost: (host) => host.startsWith('8.8.'),
        runFollowUps: false,
      ),
    );

    expect(r.fake.udpServer('8.8.2.1', 27960).got, isNotEmpty);
    expect(r.fake.udpServer('8.8.2.2', 27960).got, isNotEmpty);
    expect(r.fake.udpServer('9.9.2.1', 27960).got, isEmpty);
    expect(r.fake.udpServer('9.9.2.2', 27960).got, isEmpty);
    expect(res.rows.length, 4);
    expect(res.unprobedKeys, containsAll(<String>['9.9.2.1:27960', '9.9.2.2:27960']));
    expect(res.unprobedKeys, isNot(contains('8.8.2.1:27960')));
    expect(res.unprobedKeys, isNot(contains('8.8.2.2:27960')));
  });

  test('non-Steam static feed skips UDP probes for out-of-region hosts and forwards unprobedKeys', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final q3Def = cat.byKey('quake3')!;
    final rows = <ServerRecord>[
      ServerRecord(
        name: 'Q3 EU',
        game: q3Def.name,
        players: 4,
        max: 16,
        map: 'q3dm17',
        pingMs: 0,
        host: '8.8.3.1',
        port: 27960,
      ),
      ServerRecord(
        name: 'Q3 NA',
        game: q3Def.name,
        players: 6,
        max: 16,
        map: 'q3dm6',
        pingMs: 0,
        host: '9.9.3.1',
        port: 27960,
      ),
    ];
    final feedGz = encodeStaticFeedGzipBytes(gameKey: q3Def.key, rows: rows, updated: now);
    final feedUrl = feedGameUrl(_feedBase, q3Def.key)!;
    net.webAll = (url, _) => url == feedUrl
        ? HttpAnswer(200, feedGz, headers: const {'content-encoding': 'gzip'})
        : HttpAnswer(404, Uint8List(0));
    q3(net, '8.8.3.1', 27960);
    q3(net, '9.9.3.1', 27960);

    final lists = InternetLists(
      env,
      feedUrl: _feedBase,
      feed: StaticFeed(env, wallNow: () => now),
      feedGames: <String>{q3Def.key},
      dropFakes: false,
    );
    final res = await clock.run(
      () => lists.list(
        q3Def,
        probeHost: (host) => host.startsWith('8.8.'),
        runFollowUps: false,
      ),
    );

    expect(net.udpServer('8.8.3.1', 27960).got, isNotEmpty);
    expect(net.udpServer('9.9.3.1', 27960).got, isEmpty);
    expect(res.rows.length, 2);
    expect(res.unprobedKeys, <String>{'9.9.3.1:27960'});
  });
}

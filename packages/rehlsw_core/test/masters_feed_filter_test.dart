/// Regression tests for master/feed notes, Steam feed community-master skip, steamSample isolation,
/// Doom/Doom II shared-carrier filter, SourceBook dedupe, and scan-local dead-master short-circuit.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/odamex.dart';
import 'package:rehlsw_core/src/query/zandronum.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig, ff4;
import 'uncovered_paths_test.dart' show infoReq;

List<int> _valvePage(List<Endpoint> eps) => [
      ...ff4,
      0x66,
      0x0A,
      for (final e in eps) ...[...e.host.split('.').map(int.parse), e.port >> 8, e.port & 0xFF],
      0, 0, 0, 0, 0, 0,
    ];

void main() {
  test('noServersListedNote avoids double period on names ending with a dot', () {
    expect(noServersListedNote('F.E.A.R.'), 'No servers listed for F.E.A.R.');
    expect(noServersListedNote('Quake 3 Arena'), 'No servers listed for Quake 3 Arena.');
  });

  test('SourceBook deduplicates per-source endpoints and reports true deduplicated listedCount', () {
    final book = SourceBook(const []);
    book.recordTargets('master.333networks.com', [
      const Endpoint('198.51.100.1', 7777),
      const Endpoint('198.51.100.2', 7777),
    ]);
    // Second query pair / protocol reporting overlapping servers for the same source.
    book.recordTargets('master.333networks.com', [
      const Endpoint('198.51.100.2', 7777),
      const Endpoint('198.51.100.3', 7777),
    ]);
    book.note('master.333networks.com', 2, 'direct', answered: true);
    book.note('master.333networks.com', 2, 'direct', answered: true);

    expect(book.seen['master.333networks.com']?.count, 3, reason: 'deduplicated across pairs');
    expect(book.listedCount, 3);

    // Another source overlapping 1 endpoint gives global listedCount = 4.
    book.recordTargets('master.oldunreal.com', [
      const Endpoint('198.51.100.3', 7777),
      const Endpoint('198.51.100.4', 7777),
    ]);
    book.note('master.oldunreal.com', 2, 'direct', answered: true);
    expect(book.listedCount, 4);
  });

  test('feed-backed non-GoldSrc Steam game skips community UDP masters like ms.gs4u.net', () async {
    final r = Rig();
    final kf2 = Rig.catalog.byKey('killingfloor2')!;
    r.fake.names['lists.example.org'] = '93.184.216.34';
    r.fake.names['ms.gs4u.net'] = '198.51.100.200';
    final commSrv = r.fake.udpServer('198.51.100.200', 27010);
    final feedUrl = 'https://lists.example.org/v1/killingfloor2.json.gz';
    final now = DateTime.utc(2026, 12, 22, 15, 0, 0);
    final feedBody = encodeStaticFeedGzipBytes(
      gameKey: kf2.key,
      updated: now,
      rows: const [
        ServerRecord(
          name: 'KF2 Feed Server',
          game: 'Killing Floor 2',
          players: 2,
          bots: 4,
          max: 6,
          map: 'KF-BioticsLab',
          pingMs: 0,
          host: '93.184.216.10',
          port: 7777,
          queryPort: 27015,
          folder: 'kf2',
          appId: 232090,
          raw: {'keywords': 'm:0'},
        ),
      ],
    );
    r.fake.web[feedUrl] = (_, _) => HttpAnswer(200, feedBody);
    // Live server answers A2S_INFO on 27015.
    r.fake.udpServer('93.184.216.10', 27015).on(infoReq, [
      [
        ...ff4,
        0x49,
        17,
        ...utf8.encode('KF2 Feed Server\x00KF-BioticsLab\x00kf2\x00Killing Floor 2\x00'),
        0, 0,
        2, 6, 4,
        0x64, 0x6C, 0, 1,
        ...utf8.encode('1140\x00'),
        0x21,
        ...utf8.encode('m:0\x00'),
        232090 & 0xFF, (232090 >> 8) & 0xFF, (232090 >> 16) & 0xFF, 0, 0, 0, 0, 0,
      ],
    ]);

    final lists = InternetLists(
      r.env,
      feedUrl: 'https://lists.example.org/v1',
      feed: StaticFeed(r.env, wallNow: () => now, useIsolate: false),
      wallNow: () => now,
    );
    final res = await r.clock.run(() => lists.list(kf2));
    expect(res.rows.length, 1);
    expect(res.rows.single.players, 4);
    expect(res.rows.single.mode, 'Survival');
    expect(commSrv.got, isEmpty, reason: 'non-GoldSrc feed-backed Steam app must skip ms.gs4u.net');
  });

  test('feed-backed valve:mod Source SDK game (ageofchivalry) skips community UDP masters', () async {
    final r = Rig();
    final aoc = Rig.catalog.byKey('ageofchivalry')!;
    r.fake.names['lists.example.org'] = '93.184.216.34';
    r.fake.names['ms.gs4u.net'] = '198.51.100.205';
    final commSrv = r.fake.udpServer('198.51.100.205', 27011);
    final feedUrl = 'https://lists.example.org/v1/ageofchivalry.json.gz';
    final now = DateTime.utc(2026, 12, 22, 15, 0, 0);
    final feedBody = encodeStaticFeedGzipBytes(
      gameKey: aoc.key,
      updated: now,
      rows: const [
        ServerRecord(
          name: 'AoC Classic',
          game: 'Age of Chivalry',
          players: 4,
          max: 32,
          map: 'aoc_darkforest',
          pingMs: 0,
          host: '93.184.216.15',
          port: 27015,
          folder: 'ageofchivalry',
          appId: 17510,
        ),
      ],
    );
    r.fake.web[feedUrl] = (_, _) => HttpAnswer(200, feedBody);
    r.fake.udpServer('93.184.216.15', 27015).on(infoReq, [
      [
        ...ff4,
        0x49,
        17,
        ...utf8.encode('AoC Classic\x00aoc_darkforest\x00ageofchivalry\x00Age of Chivalry\x00'),
        17510 & 0xFF,
        (17510 >> 8) & 0xFF,
        4,
        32,
        0,
        0x64,
        0x6C,
        0,
        1,
        ...utf8.encode('1.0.0.0\x00'),
      ],
    ]);

    final lists = InternetLists(
      r.env,
      feedUrl: 'https://lists.example.org/v1',
      feed: StaticFeed(r.env, wallNow: () => now, useIsolate: false),
      wallNow: () => now,
    );
    final res = await r.clock.run(() => lists.list(aoc));
    expect(res.rows.length, 1);
    expect(res.rows.single.name, 'AoC Classic');
    expect(commSrv.got, isEmpty, reason: 'feed-backed valve:mod game must not send late ms.gs4u.net queries');
  });

  test('steamSample isolates run.found/run.listed and exits early when sample has 0 matching rows', () async {
    final r = Rig();
    final kf2 = Rig.catalog.byKey('killingfloor2')!;
    r.fake.names['ms.gs4u.net'] = '198.51.100.201';
    final eps = [for (var i = 1; i <= 60; i++) Endpoint('93.184.216.$i', 27015)];
    final m = r.fake.udpServer('198.51.100.201', 27010);
    for (final fl in valveFilters(kf2.onlineSource)) {
      m.on([0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00$fl\x00')], [_valvePage(eps)]);
    }
    // Sample servers answer as Team Fortress 2 (AppID 440, not KF2 232090).
    final tfInfo = <int>[
      ...ff4,
      0x49,
      17,
      ...utf8.encode('TF2 Server\x00cp_dustbowl\x00tf\x00Team Fortress\x00'),
      440 & 0xFF, (440 >> 8) & 0xFF,
      5, 24, 0,
      0x64, 0x6C, 0, 1,
      ...utf8.encode('1.0\x00'),
    ];
    for (final e in eps) {
      r.fake.udpServer(e.host, e.port).on(infoReq, [tfInfo]);
    }

    final foundDuringScan = <ServerRecord>[];
    final listedDuringScan = <ServerRecord>[];
    final res = await r.clock.run(() => InternetLists(r.env, feedUrl: '').list(
          kf2,
          found: foundDuringScan.add,
          listed: listedDuringScan.addAll,
        ));
    expect(res.rows, isEmpty);
    expect(foundDuringScan, isEmpty, reason: 'steamSample must not leak wrong-game rows into run.found');
    expect(listedDuringScan, isEmpty, reason: 'steamSample must not leak wrong-game rows into run.listed');
    // Sample checked at most steamSampleSize (40) endpoints and aborted before probing all 60.
    final probedHosts = r.wire.sent.where((p) => p.to.host.startsWith('93.184.216.')).map((p) => p.to.host).toSet();
    expect(probedHosts.length, lessThanOrEqualTo(steamSampleSize));
  });

  test('Doom shared-carrier master filters non-matching IWAD rows via doomShape', () {
    final doom = Rig.catalog.byKey('doom')!;
    const doom2Rec = ServerRecord(
      name: 'D2 Server',
      game: 'Zandronum',
      players: 2,
      max: 16,
      map: 'MAP01',
      pingMs: 20,
      host: '93.184.216.50',
      port: 10666,
      folder: 'doom2.wad',
    );
    const doom1Rec = ServerRecord(
      name: 'D1 Server',
      game: 'Zandronum',
      players: 2,
      max: 16,
      map: 'E1M1',
      pingMs: 20,
      host: '93.184.216.51',
      port: 10666,
      folder: 'doom.wad',
    );
    final shaped = doomShape(doom, 'zandronum', [doom2Rec, doom1Rec]);
    expect(shaped.length, 1);
    expect(shaped.single.name, 'D1 Server');
    expect(shaped.single.game, doom.name);
  });

  test('scan-local deadMasters skips remaining DP protocols on an unreachable master', () async {
    final r = Rig();
    final base = Rig.catalog.byKey('quake3')!;
    final multiProto = GameDef(
      key: base.key,
      name: base.name,
      family: base.family,
      onlineSource: 'dp:dead.master.test/27950/68,dead.master.test/27950/67,dead.master.test/27950/66',
      modes: base.modes,
    );
    r.fake.names['dead.master.test'] = '198.51.100.210';
    final deadSrv = r.fake.udpServer('198.51.100.210', 27950); // Never replies.

    final res = await r.clock.run(() => InternetLists(r.env).list(multiProto));
    expect(res.rows, isEmpty);
    // Only the first protocol (68) was attempted; 67 and 66 were skipped via scan-local deadMasters.
    final payloads = [for (final p in deadSrv.got) utf8.decode(p.sublist(4), allowMalformed: true)];
    expect(payloads.any((s) => s.contains('68')), isTrue);
    expect(payloads.any((s) => s.contains('67')), isFalse, reason: 'dead master skipped protocol 67');
    expect(payloads.any((s) => s.contains('66')), isFalse, reason: 'dead master skipped protocol 66');
  });

  test('halflife_steam rejects standalone Valve apps and keeps AppID 70 mods across feed and community masters', () async {
    final r = Rig();
    final hl = Rig.catalog.byKey('halflife_steam')!;
    r.fake.names['lists.example.org'] = '93.184.216.34';
    r.fake.names['ms.gs4u.net'] = '198.51.100.220';
    r.fake.names['ms.cs16.net'] = '198.51.100.221';
    final now = DateTime.utc(2026, 12, 22, 15, 0, 0);
    final feedBody = encodeStaticFeedGzipBytes(
      gameKey: hl.key,
      updated: now,
      rows: const [
        ServerRecord(
          name: 'HL Valve',
          game: 'Half-Life (Steam)',
          players: 4,
          max: 16,
          map: 'crossfire',
          pingMs: 0,
          host: '93.184.216.20',
          port: 27015,
          folder: 'valve',
          proto: 48,
          appId: 70,
          version: '1.1.2.2',
        ),
        ServerRecord(
          name: 'HL AG Mod',
          game: 'Half-Life (Steam)',
          players: 2,
          max: 16,
          map: 'boot_camp',
          pingMs: 0,
          host: '93.184.216.21',
          port: 27015,
          folder: 'ag',
          proto: 48,
          appId: 70,
          version: '1.1.2.2',
        ),
        ServerRecord(
          name: 'Stray CS 1.6',
          game: 'Half-Life (Steam)',
          players: 20,
          max: 32,
          map: 'de_dust2',
          pingMs: 0,
          host: '93.184.216.22',
          port: 27015,
          folder: 'cstrike',
          proto: 48,
          appId: 10,
          version: '1.1.2.7',
        ),
      ],
    );
    r.fake.web['https://lists.example.org/v1/halflife_steam.json.gz'] = (_, _) => HttpAnswer(200, feedBody);

    List<int> hlInfo(String name, String map, String folder, int app) => <int>[
          ...ff4,
          0x49,
          48,
          ...utf8.encode('$name\x00$map\x00$folder\x00Half-Life\x00'),
          app & 0xFF,
          (app >> 8) & 0xFF,
          4,
          16,
          0,
          0x64,
          0x6C,
          0,
          1,
          ...utf8.encode('1.1.2.2\x00'),
        ];

    r.fake.udpServer('93.184.216.20', 27015).on(infoReq, [hlInfo('HL Valve', 'crossfire', 'valve', 70)]);
    r.fake.udpServer('93.184.216.21', 27015).on(infoReq, [hlInfo('HL AG Mod', 'boot_camp', 'ag', 70)]);
    r.fake.udpServer('93.184.216.22', 27015).on(infoReq, [hlInfo('Stray CS 1.6', 'de_dust2', 'cstrike', 10)]);
    // Community master lists one CS 1.6 server and one HL NS mod server.
    r.fake.udpServer('198.51.100.221', 27010).onPrefix([0x31, 0xFF], [
      _valvePage(const [Endpoint('93.184.216.23', 27015), Endpoint('93.184.216.24', 27015)]),
    ]);
    r.fake.udpServer('93.184.216.23', 27015).on(infoReq, [hlInfo('Comm CS 1.6', 'de_dust2', 'cstrike', 10)]);
    r.fake.udpServer('93.184.216.24', 27015).on(infoReq, [hlInfo('Comm NS', 'ns_eclipse', 'ns', 70)]);

    final listedHosts = <String>[];
    final foundHosts = <String>[];
    final lists = InternetLists(
      r.env,
      feedUrl: 'https://lists.example.org/v1',
      feed: StaticFeed(r.env, wallNow: () => now, useIsolate: false),
      wallNow: () => now,
    );
    final res = await r.clock.run(() => lists.list(
          hl,
          listed: (rows) => listedHosts.addAll(rows.map((x) => x.host)),
          found: (row) => foundHosts.add(row.host),
        ));
    expect(listedHosts, isNot(contains('93.184.216.22')));
    expect(foundHosts, isNot(contains('93.184.216.22')));
    expect(foundHosts, isNot(contains('93.184.216.23')));
    expect(res.rows.map((x) => x.host), unorderedEquals(['93.184.216.20', '93.184.216.21', '93.184.216.24']));
  });

  test('Valheim static feed and Web API drop spoofed zomboid rows via listKeeps before run.listed', () async {
    final r = Rig();
    final valheim = Rig.catalog.byKey('valheim')!;
    r.fake.names['lists.example.org'] = '93.184.216.34';
    final now = DateTime.utc(2026, 12, 22, 15, 0, 0);
    final feedBody = encodeStaticFeedGzipBytes(
      gameKey: valheim.key,
      updated: now,
      rows: const [
        ServerRecord(
          name: 'Real Valheim',
          game: 'Valheim',
          players: 3,
          max: 10,
          map: 'Dedicated',
          pingMs: 0,
          host: '93.184.216.30',
          port: 2456,
          queryPort: 2457,
          folder: 'valheim',
          appId: 892970,
        ),
        ServerRecord(
          name: 'Chez Reg',
          game: 'Valheim',
          players: 0,
          max: 32,
          map: 'Muldraugh, KY',
          pingMs: 0,
          host: '93.184.216.31',
          port: 16261,
          folder: 'zomboid',
          appId: 892970,
        ),
      ],
    );
    r.fake.web['https://lists.example.org/v1/valheim.json.gz'] = (_, _) => HttpAnswer(200, feedBody);

    final feedListed = <ServerRecord>[];
    final feedLists = InternetLists(
      r.env,
      feedUrl: 'https://lists.example.org/v1',
      feed: StaticFeed(r.env, wallNow: () => now, useIsolate: false),
      wallNow: () => now,
    );
    final feedRes = await r.clock.run(() => feedLists.list(valheim, listed: feedListed.addAll));
    expect(feedListed.map((x) => x.folder), ['valheim']);
    expect(feedRes.rows.map((x) => x.host), ['93.184.216.30']);

    // Same filtering on Web API rows.
    final r2 = Rig();
    r2.fake.webAll = (url, _) {
      if (!url.startsWith(steamApiUrl)) return null;
      return HttpAnswer(
        200,
        Uint8List.fromList(utf8.encode(jsonEncode({
          'response': {
            'servers': [
              {'addr': '93.184.216.30:2457', 'gameport': 2456, 'name': 'Real Valheim', 'map': 'Dedicated', 'gamedir': 'valheim', 'appid': 892970, 'players': 2, 'max_players': 10},
              {'addr': '93.184.216.31:16261', 'gameport': 16261, 'name': 'Chez Reg', 'map': 'Muldraugh, KY', 'gamedir': 'zomboid', 'appid': 892970, 'players': 0, 'max_players': 32},
            ],
          },
        }))),
      );
    };
    final apiListed = <ServerRecord>[];
    final apiLists = InternetLists(r2.env, steamKey: '0123456789abcdef0123456789abcdef', steam: SteamApi(r2.env), feedUrl: '');
    final apiRes = await r2.clock.run(() => apiLists.list(valheim, listed: apiListed.addAll));
    expect(apiListed.map((x) => x.folder), ['valheim']);
    expect(apiRes.rows.map((x) => x.host), ['93.184.216.30']);
  });

  test('cancelled queued community masters suppress rows=0 log spam and multi-query masters log filter/proto tags', () async {
    final logs = <String>[];
    final prevSink = DebugLog.sink;
    DebugLog.sink = (tag, msg) {
      if (tag == 'master') logs.add(msg);
    };
    try {
      final r = Rig();
      final hl = Rig.catalog.byKey('halflife_steam')!.copyWith(onlineSource: 'valve:goldsrc');
      r.fake.names['lists.example.org'] = '93.184.216.34';
      r.fake.names['ms.gs4u.net'] = '198.51.100.230';
      final now = DateTime.utc(2026, 12, 22, 15, 0, 0);
      final feedBody = encodeStaticFeedGzipBytes(
        gameKey: hl.key,
        updated: now,
        rows: const [
          ServerRecord(
            name: 'HL One',
            game: 'Half-Life (Steam)',
            players: 2,
            max: 16,
            map: 'crossfire',
            pingMs: 0,
            host: '93.184.216.40',
            port: 27015,
            folder: 'valve',
            proto: 48,
            appId: 70,
          ),
        ],
      );
      r.fake.web['https://lists.example.org/v1/halflife_steam.json.gz'] = (_, _) => HttpAnswer(200, feedBody);
      r.fake.udpServer('93.184.216.40', 27015).on(infoReq, [
        [...ff4, 0x49, 48, ...utf8.encode('HL One\x00crossfire\x00valve\x00Half-Life\x00'), 70, 0, 2, 16, 0, 0x64, 0x6C, 0, 1],
      ]);
      // First filter answers quickly; remaining queued filters sit behind MasterGate until commBg stops.
      r.fake.udpServer('198.51.100.230', 27010).on(
        [0x31, 0xFF, ...latin1.encode('0.0.0.0:0\x00\\gamedir\\valve\x00')],
        [_valvePage(const [Endpoint('93.184.216.40', 27015)])],
      );

      final lists = InternetLists(
        r.env,
        feedUrl: 'https://lists.example.org/v1',
        feed: StaticFeed(r.env, wallNow: () => now, useIsolate: false),
        wallNow: () => now,
      );
      await r.clock.run(() => lists.list(hl), limitMs: 60000);
      final commQueries = logs.where((m) => m.contains('source=ms.gs4u.net')).toList();
      expect(commQueries.any((m) => m.contains(r'filter=\gamedir\valve') && m.contains('rows=1')), isTrue);
      expect(commQueries.where((m) => m.contains('rows=0')), isEmpty, reason: 'cancelled queued filters must not log rows=0 spam');

      // Multi-protocol dpmaster logs proto= tags.
      logs.clear();
      final rDp = Rig();
      final cod4 = Rig.catalog.byKey('callofduty4')!;
      rDp.fake.names['cod4master.activision.com'] = '198.51.100.231';
      rDp.fake.udpServer('198.51.100.231', 20810).onPrefix(
        [...ff4, ...latin1.encode('getservers 6 ')],
        [
          [...ff4, ...latin1.encode('getserversResponse'), 0x5C, 93, 184, 216, 70, 0x71, 0x20, 0x5C, 0x45, 0x4F, 0x54, 0, 0, 0],
        ],
      );
      await rDp.clock.run(() => InternetLists(rDp.env).list(cod4));
      expect(logs.any((m) => m.contains('source=cod4master.activision.com') && m.contains('proto=6')), isTrue);
    } finally {
      DebugLog.sink = prevSink;
    }
  });

  test('udpMasterRead retries once after 1200ms on single dropped packet (CoD4 dpmaster recovery)', () async {
    final r = Rig();
    r.fake.names['cod4master.activision.com'] = '198.51.100.232';
    final srv = r.fake.udpServer('198.51.100.232', 20810);
    // Drop first request, reply to the 1200ms retry.
    srv.onFrom(
      2,
      [...ff4, ...latin1.encode('getservers 6 empty full\n')],
      [
        [...ff4, ...latin1.encode('getserversResponse'), 0x5C, 93, 184, 216, 71, 0x71, 0x20, 0x5C, 0x45, 0x4F, 0x54, 0, 0, 0],
      ],
    );
    final eps = await r.clock.run(() => dpmasterList(r.env, 'cod4master.activision.com:20810', '6'));
    expect(eps, const [Endpoint('93.184.216.71', 28960)]);
    expect(srv.got.length, 2);
    expect(srv.times[1] - srv.times[0], 1200);
  });

  test('gs1 skips json333 when TCP master.333networks.com returns rows and falls back when TCP is silent', () async {
    final gsCat = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - _masters.yml\n  - postal2.yml\n',
      'games/_masters.yml': 'master-lists:\n  gamespy:\n    - master.333networks.com\n',
      'games/postal2.yml': 'games:\n  postal2:\n    title: Postal 2\n    query:\n      family: gs1\n    masters: gs1:postal2:bNNs3A\n',
    }));
    final p2 = gsCat.byKey('postal2')!;

    // Case 1: TCP master.333networks.com answers with 1 server -> JSON endpoint is never requested.
    final clock1 = FakeClock();
    final net1 = FakeNetwork(clock1)..names['master.333networks.com'] = '198.51.100.240';
    net1.tcpServer(
      '198.51.100.240',
      28900,
      FakeTcpServer(
        greeting: latin1Bytes(r'\basic\\secure\ABCDEF'),
        answer: (_) => latin1Bytes(r'\ip\93.184.216.80:7778\final\'),
        closeAfterAnswer: true,
      ),
    );
    var jsonCalls1 = 0;
    net1.web['https://master.333networks.com/json/postal2?r=1000'] = (_, _) {
      jsonCalls1++;
      return HttpAnswer(200, Uint8List.fromList(utf8.encode('[]')));
    };
    await clock1.run(() => internetList(QueryEnv(catalog: gsCat, net: net1, clock: clock1), p2));
    expect(jsonCalls1, 0, reason: 'TCP master.333networks.com succeeded, so JSON fallback must not fire');

    // Case 2: TCP master.333networks.com is silent -> JSON fallback fires and logs source=master.333networks.com(json) provider=direct.
    final logs = <String>[];
    final prevSink = DebugLog.sink;
    DebugLog.sink = (tag, msg) {
      if (tag == 'master') logs.add(msg);
    };
    try {
      final clock2 = FakeClock();
      final net2 = FakeNetwork(clock2)..names['master.333networks.com'] = '198.51.100.240';
      var jsonCalls2 = 0;
      net2.web['https://master.333networks.com/json/postal2?r=1000'] = (_, _) {
        jsonCalls2++;
        return HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([
            [
              {'ip': '93.184.216.81', 'hostport': 7777, 'queryport': 7778, 'hostname': 'P2 JSON', 'mapname': 'DM-Arena'},
            ],
            {'total': 1},
          ]))),
        );
      };
      await clock2.run(() => internetList(QueryEnv(catalog: gsCat, net: net2, clock: clock2), p2));
      expect(jsonCalls2, 1);
      expect(
        logs.any((m) => m.contains('source=master.333networks.com(json)') && m.contains('provider=direct')),
        isTrue,
      );
    } finally {
      DebugLog.sink = prevSink;
    }
  });

  test('Doom carriers set and persist gameKey and report combined scan probeTarget across odamexm and zanm', () async {
    final odaDef = Rig.catalog.byKey('odamex')!;
    final zanDef = Rig.catalog.byKey('zandronum')!;
    final doomDef = Rig.catalog.byKey('doom')!;

    // Build minimal Odamex answer (doom.wad -> Doom I).
    final odaPkt = Uint8List.fromList([
      ...le32(5560020),
      ...le32(0),
      ...latin1Bytes('Oda D1\x00'),
      1, 8,
      ...latin1Bytes('E1M1\x00'),
      2,
      ...latin1Bytes('odamex.wad\x00'),
      ...latin1Bytes('doom.wad\x00'),
    ]);
    final odaRec = buildOdamex(odaDef, [odaPkt], const Endpoint('93.184.216.90', 10666), 25)!.info!;
    expect(odaRec.gameKey, 'odamex');
    expect(odaRec.toCacheJson()['gameKey'], 'odamex');

    // Build minimal uncoded Zandronum answer (doom2.wad -> Doom II).
    final zanPkt = Uint8List.fromList([
      0xFF,
      ...le32(5660023),
      ...le32(0),
      ...latin1Bytes('3.1\x00'),
      ...le32(0x1 | 0x8 | 0x10 | 0x200 | 0x80000),
      ...latin1Bytes('Zan D2\x00'),
      ...latin1Bytes('MAP01\x00'),
      16,
      ...latin1Bytes('doom2.wad\x00'),
      3,
    ]);
    final zanRec = parseZanFull(zanDef, zanPkt, const Endpoint('93.184.216.91', 10666), 30)!.$1;
    expect(zanRec.gameKey, 'zandronum');
    expect(zanRec.toCacheJson()['gameKey'], 'zandronum');

    // Empty gameKey is omitted from toCacheJson.
    const plain = ServerRecord(name: 'Plain', game: 'G', players: 0, max: 8, map: 'm', pingMs: 10, host: '93.184.216.92', port: 27015);
    expect(plain.toCacheJson().containsKey('gameKey'), isFalse);

    // Combined carrier target count across odamexm (1 server) + zanm (2 servers) = 3, while listed stays empty and Doom II is filtered out.
    final r = Rig();
    r.fake.names['master1.odamex.net'] = '198.51.100.241';
    r.fake.names['master.zandronum.com'] = '198.51.100.242';
    r.fake.udpServer('198.51.100.241', 15000).on(le32(777123), [
      [...le32(777123), 1, 0, 93, 184, 216, 90, ...le16(10666)],
    ]);
    r.fake.udpServer('198.51.100.242', 15300).onPrefix([0xFF], [
      [
        0xFF,
        ...le32(6),
        0,
        8,
        1, 93, 184, 216, 91, ...le16(10666),
        1, 93, 184, 216, 92, ...le16(10666),
        0,
      ],
      [0xFF, ...le32(4)],
    ]);
    r.fake.udpServer('93.184.216.90', 10666).on(odamexRequest, [odaPkt]);
    r.fake.udpServer('93.184.216.91', 10666).onPrefix([0xFF], [zanPkt]);
    final zanD1Pkt = Uint8List.fromList([
      0xFF,
      ...le32(5660023),
      ...le32(0),
      ...latin1Bytes('3.1\x00'),
      ...le32(0x1 | 0x8 | 0x10 | 0x200 | 0x80000),
      ...latin1Bytes('Zan D1\x00'),
      ...latin1Bytes('E1M2\x00'),
      16,
      ...latin1Bytes('doom.wad\x00'),
      2,
    ]);
    r.fake.udpServer('93.184.216.92', 10666).onPrefix([0xFF], [zanD1Pkt]);

    final seenTargets = <int>[];
    final seenListed = <ServerRecord>[];
    final res = await r.clock.run(() => InternetLists(r.env).list(
          doomDef,
          probeTarget: seenTargets.add,
          listed: seenListed.addAll,
        ));
    expect(seenTargets, isNotEmpty);
    expect(seenTargets.last, 3, reason: 'combined odamex (1) + zandronum (2) carrier target count');
    expect(seenListed, isEmpty, reason: 'listed remains suppressed so Doom II rows do not appear as pending Doom I rows');
    expect(res.rows.length, 2, reason: 'Doom I keeps Oda D1 and Zan D1, filters Zan D2');
    expect({for (final f in res.rows) f.name: f.gameKey}, {'Oda D1': 'odamex', 'Zan D1': 'zandronum'});
  });

  test('valve_master: silentMegaIps stay unprobedKeys, proven farms skip probing with dropFakes false, and sampleFarms prefers unbanned ports', () async {
    final r = Rig();
    final cs2 = Rig.catalog.byKey('counterstrike2')!;
    final now = DateTime.utc(2026, 12, 28, 3, 0, 0);
    r.fake.names['lists.example.org'] = '93.184.216.34';
    List<int> cs2Info(String name, int players) => [
          ...ff4,
          0x49,
          17,
          ...utf8.encode('$name\x00de_mirage\x00csgo\x00Counter-Strike 2\x00'),
          730 & 0xFF,
          (730 >> 8) & 0xFF,
          players,
          64,
          0,
          0x64,
          0x6C,
          0,
          1,
          ...utf8.encode('1.42.0.2\x00'),
        ];

    final feedRows = <ServerRecord>[
      // 60 ports on silent mega IP (0/8 UDP answers): remaining 52 unprobed ports must be in unprobedKeys.
      for (var i = 0; i < 60; i++)
        ServerRecord(
          name: 'Silent Mega $i',
          game: cs2.name,
          players: 5,
          max: 64,
          map: 'de_mirage',
          pingMs: 0,
          host: '9.9.20.1',
          port: 27015 + i,
          folder: 'csgo',
          appId: 730,
        ),
      // 60 ports on proven farm IP (first 50 port-banned in remote banlist, port 27065 allowlisted, ports 27066..27074 unbanned).
      for (var i = 0; i < 60; i++)
        ServerRecord(
          name: 'Listed $i',
          game: cs2.name,
          players: 0,
          max: 64,
          map: 'de_mirage',
          pingMs: 0,
          host: '9.9.20.2',
          port: 27015 + i,
          folder: 'csgo',
          appId: 730,
        ),
    ];
    for (var i = 0; i < 60; i++) {
      // Unbanned ports answer with rotated empty name -> sampleFarms proves farm.
      r.fake.udpServer('9.9.20.2', 27015 + i).onPrefix([...ff4, 0x54], [cs2Info('Other ${i * 11}', 0)]);
    }

    final store = MemoryTextStore()..files['banlist-allow.txt'] = '9.9.20.2:27065 user allowed\n';
    final banLines = StringBuffer('$banListV3Version\n');
    for (var i = 0; i < 50; i++) {
      banLines.write('counterstrike2\t9.9.20.2\t${27015 + i}\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-28T00:00:00Z\n');
    }
    final bans = BanList(store, now: () => now)..loadRemoteText(banLines.toString());

    final feedBody = encodeStaticFeedGzipBytes(gameKey: cs2.key, updated: now, rows: feedRows);
    r.fake.web['https://lists.example.org/v1/counterstrike2.json.gz'] = (_, _) => HttpAnswer(200, feedBody);

    var farmsUpdated = 0;
    final ctx = MasterContext(
      r.env,
      bans: bans,
      dropFakes: false,
      feed: StaticFeed(r.env, wallNow: () => now, useIsolate: false),
      feedUrl: 'https://lists.example.org/v1',
      slotEntries: (_, _) => const [],
      onFarmsUpdated: () => farmsUpdated++,
    );
    final res = await r.clock.run(() => valveMaster(ctx, cs2, cs2.onlineSource));

    // 1. onFarmsUpdated fired when sampleFarms proved 9.9.20.2.
    expect(farmsUpdated, 1);
    expect(ctx.farms.of('9.9.20.2', gameKey: cs2.key), 'sample: empty servers answering under other names');

    // 2. silentMegaIps (9.9.20.1): only 8 ports sampled; the remaining 52 ports stay in unprobedKeys (not marked dead).
    final silentProbed = r.wire.sent.where((p) => p.to.host == '9.9.20.1').map((p) => p.to.port).toSet();
    expect(silentProbed.length, farmSamplePorts);
    final silentUnprobed = res.unprobedKeys.where((k) => k.startsWith('9.9.20.1:')).length;
    expect(silentUnprobed, 60 - farmSamplePorts);

    // 3. sampleFarms preferred the 9 unbanned, non-allowlisted ports (27066..27074) on 9.9.20.2 over the 50 banned ports and allowlisted 27065.
    final farmProbed = r.wire.sent.where((p) => p.to.host == '9.9.20.2').map((p) => p.to.port).toSet();
    expect(farmProbed.where((p) => p < 27065), isEmpty, reason: 'banned ports skipped when enough unbanned ports exist');
    // Allowlisted port 27065 was NOT picked by sampleFarms, but IS probed in remainingSuspectRows because it is allowlisted.
    // Remaining unbanned port not sampled (1 of 9) was skipped from Wave 2 probing and placed in unprobedKeys.
    expect(farmProbed.contains(27065), isTrue, reason: 'allowlisted port still probed');
    expect(farmProbed.length, farmSamplePorts + 1, reason: '8 sampled unbanned ports + 1 allowlisted port only');
    expect(res.rows.where((x) => x.host == '9.9.20.2').length, 60,
        reason: 'dropFakes false keeps all rows in memory so unticking Hide fake servers displays them');
    expect(res.unprobedKeys.where((k) => k.startsWith('9.9.20.2:')).length, 1,
        reason: 'skipped non-allowlisted proven-farm port stays in unprobedKeys');
  });

  test('json333Query requests r=1000, unescapes angle-bracket entities, and adapts pagination to server page size', () async {
    final ut = Rig.catalog.byKey('ut99')!;

    // 1) Single-page fetch when total <= 1000 plus HTML entity unescaping before truncation.
    final clock1 = FakeClock();
    final net1 = FakeNetwork(clock1);
    final longEntityName = '&lt;Clan&gt; ${'A' * 107}&lt;X&gt;';
    net1.web['https://master.333networks.com/json/ut?r=1000'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([
            [
              {
                'ip': '93.184.216.10',
                'hostport': 7777,
                'queryport': 7778,
                'hostname': longEntityName,
                'mapname': 'DM-&lt;Face&gt;&amp;2',
                'gametype': '&lt;DM&gt;Plus',
                'numplayers': 5,
                'maxplayers': 16,
              },
            ],
            {'total': 1},
          ]))),
        );
    final r1 = await clock1.run(() => json333Query(QueryEnv(catalog: Rig.catalog, net: net1, clock: clock1), ut, 'ut', const MasterRun(collect: true)));
    expect(r1.answered, isTrue);
    expect(net1.asked, ['https://master.333networks.com/json/ut?r=1000']);
    expect(r1.rows.single.name, '<Clan> ${'A' * 107}<X>');
    expect(r1.rows.single.map, 'DM-<Face>&amp;2');
    expect(r1.rows.single.mode, '<DM>Plus');

    // 2) Server honors r=1000 with total > 1000: fetches page 1 and ?r=1000&p=2 only.
    final clock2 = FakeClock();
    final net2 = FakeNetwork(clock2);
    List<Map<String, Object>> pageEntries(int start, int count) => [
          for (var i = 0; i < count; i++)
            {
              'ip': '93.184.${(start + i) ~/ 250}.${(start + i) % 250 + 1}',
              'hostport': 7777,
              'queryport': 7778,
              'hostname': 'Srv ${start + i}',
              'mapname': 'DM-Deck16',
              'numplayers': 1,
              'maxplayers': 16,
            },
        ];
    net2.web['https://master.333networks.com/json/ut?r=1000'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([pageEntries(0, 1000), {'total': 1005}]))),
        );
    net2.web['https://master.333networks.com/json/ut?r=1000&p=2'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([pageEntries(1000, 5), {'total': 1005}]))),
        );
    final r2 = await clock2.run(() => json333Query(QueryEnv(catalog: Rig.catalog, net: net2, clock: clock2), ut, 'ut', const MasterRun(collect: true)));
    expect(net2.asked, [
      'https://master.333networks.com/json/ut?r=1000',
      'https://master.333networks.com/json/ut?r=1000&p=2',
    ]);
    expect(r2.rows.length, 1005);

    // 3) Server caps r at 50 even though r=1000 was requested: paginates across 3 pages for total=120.
    final clock3 = FakeClock();
    final net3 = FakeNetwork(clock3);
    net3.web['https://master.333networks.com/json/ut?r=1000'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([pageEntries(0, 50), {'total': 120}]))),
        );
    net3.web['https://master.333networks.com/json/ut?r=1000&p=2'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([pageEntries(50, 50), {'total': 120}]))),
        );
    net3.web['https://master.333networks.com/json/ut?r=1000&p=3'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([pageEntries(100, 20), {'total': 120}]))),
        );
    final r3 = await clock3.run(() => json333Query(QueryEnv(catalog: Rig.catalog, net: net3, clock: clock3), ut, 'ut', const MasterRun(collect: true)));
    expect(net3.asked, unorderedEquals([
      'https://master.333networks.com/json/ut?r=1000',
      'https://master.333networks.com/json/ut?r=1000&p=2',
      'https://master.333networks.com/json/ut?r=1000&p=3',
    ]));
    expect(r3.rows.length, 120);

    // 4) Invalid rows filtered out on page 1 still use raw page count (50) for pagination, not valid count.
    final clock4 = FakeClock();
    final net4 = FakeNetwork(clock4);
    final mixedPage1 = <Map<String, Object>>[
      ...pageEntries(0, 45),
      for (var i = 0; i < 5; i++) {'ip': 'not-an-ip', 'hostport': 0, 'queryport': 0, 'hostname': 'Bad $i'},
    ];
    net4.web['https://master.333networks.com/json/ut?r=1000'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([mixedPage1, {'total': 60}]))),
        );
    net4.web['https://master.333networks.com/json/ut?r=1000&p=2'] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([pageEntries(50, 10), {'total': 60}]))),
        );
    final r4 = await clock4.run(() => json333Query(QueryEnv(catalog: Rig.catalog, net: net4, clock: clock4), ut, 'ut', const MasterRun(collect: true)));
    expect(net4.asked, [
      'https://master.333networks.com/json/ut?r=1000',
      'https://master.333networks.com/json/ut?r=1000&p=2',
    ]);
    expect(r4.rows.length, 55);
  });

  test('InternetLists enforces json333FallbackCooldownMs per gamename and honors allowJson333Fallback false', () async {
    final gsCat = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - _masters.yml\n  - ut99.yml\n  - postal2.yml\n',
      'games/_masters.yml': 'master-lists:\n  gamespy:\n    - master.333networks.com\n',
      'games/ut99.yml': 'games:\n  ut99:\n    title: UT\n    query:\n      family: gs1\n    masters: gs1:ut:Z5Nfb0\n',
      'games/postal2.yml': 'games:\n  postal2:\n    title: Postal 2\n    query:\n      family: gs1\n    masters: gs1:postal2:bNNs3A\n',
    }));
    final ut = gsCat.byKey('ut99')!;
    final p2 = gsCat.byKey('postal2')!;

    final clock = FakeClock();
    final net = FakeNetwork(clock)..names['master.333networks.com'] = '198.51.100.245';
    var utJsonCalls = 0;
    var p2JsonCalls = 0;
    net.web['https://master.333networks.com/json/ut?r=1000'] = (_, _) {
      utJsonCalls++;
      return HttpAnswer(200, Uint8List.fromList(utf8.encode('[[],{"total":0}]')));
    };
    net.web['https://master.333networks.com/json/postal2?r=1000'] = (_, _) {
      p2JsonCalls++;
      return HttpAnswer(200, Uint8List.fromList(utf8.encode('[[],{"total":0}]')));
    };
    final env = QueryEnv(catalog: gsCat, net: net, clock: clock);

    // Opt-out disables JSON fallback completely when TCP 28900 is down.
    await clock.run(() => internetList(env, ut, allowJson333Fallback: false));
    expect(utJsonCalls, 0);

    // With 10-minute cooldown: first scan fires, 5-minute scan skips, other gamename still fires, 10-minute scan fires.
    const cooldownMs = 10 * 60 * 1000;
    final res1 = await clock.run(() => internetList(env, ut, json333FallbackCooldownMs: cooldownMs), limitMs: 3600000);
    expect(utJsonCalls, 1);
    expect(res1.sources.firstWhere((s) => s.name == 'master.333networks.com').provider, 'direct');

    await clock.run(() => clock.delay(5 * 60 * 1000), limitMs: 3600000);
    await clock.run(() => internetList(env, ut, json333FallbackCooldownMs: cooldownMs), limitMs: 3600000);
    expect(utJsonCalls, 1, reason: 'within 10m cooldown, second ut scan must not hit JSON');

    // Different gamename has its own independent cooldown slot.
    await clock.run(() => internetList(env, p2, json333FallbackCooldownMs: cooldownMs), limitMs: 3600000);
    expect(p2JsonCalls, 1);

    await clock.run(() => clock.delay(5 * 60 * 1000 + 1000), limitMs: 3600000);
    await clock.run(() => internetList(env, ut, json333FallbackCooldownMs: cooldownMs), limitMs: 3600000);
    expect(utJsonCalls, 2, reason: 'after 10m cooldown expires, ut JSON fallback is allowed again');
  });
}

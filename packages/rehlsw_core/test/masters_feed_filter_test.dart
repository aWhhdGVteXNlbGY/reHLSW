/// Regression tests for master/feed notes, Steam feed community-master skip, steamSample isolation,
/// Doom/Doom II shared-carrier filter, SourceBook dedupe, and scan-local dead-master short-circuit.
library;

import 'dart:convert';

import 'package:rehlsw_core/rehlsw_core.dart';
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
}

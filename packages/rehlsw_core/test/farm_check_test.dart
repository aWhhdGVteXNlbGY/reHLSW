// 04 F1a: a farm-size address is hidden only by the evidence of a sample; recorded real samples (addresses renamed).
import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart' show FakeClock;
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

final List<int> _ff4 = [0xFF, 0xFF, 0xFF, 0xFF];

/// The verdict per host of the recorded samples: game -> host -> verdict ('' real).
Map<String, Map<String, String?>> _recorded() {
  final rows = [for (final l in File('test/fixtures/valve/farm-samples.tsv').readAsLinesSync().skip(1)) l.split('\t')];
  final out = <String, Map<String, String?>>{};
  final by = <String, List<List<String>>>{};
  for (final r in rows) {
    if (r[2] == 'farmsize') (by['${r[0]}\t${r[1]}'] ??= []).add(r);
  }
  by.forEach((k, rs) {
    final g = rs.first[0];
    // column elsewhere: how many addresses under the farm size hold the name
    final elsewhere = {for (final r in rows) if (r[0] == g && r[8] != '0') r[5].trim(): int.parse(r[8])};
    final looks = [
      for (final r in rs)
        FarmLook(
            listName: r[3], answered: r[4] == '1', name: r[5], players: int.parse(r[6]), max: int.parse(r[7]), bots: int.parse(r[10]),
            again: r[4] == '1' && !alikeNames(r[3], r[5]) ? r[9] : '')
    ];
    (out[g] ??= {})[rs.first[1]] = farmVerdict(looks, elsewhere);
  });
  return out;
}

List<FakeItem> _host(String host, int n, {bool answered = false, String Function(int i)? name, int players = 3, int max = 32}) => [
      for (var i = 0; i < n; i++)
        FakeItem(host, 27015 + i, name?.call(i) ?? 'Server $i', players, max, 0, false, false, answered: answered)
    ];

void main() {
  group('recorded samples (Web API rows of 2026-12-02, 8 ports of 10 farm-size addresses per game, asked once)', () {
    late Map<String, Map<String, String?>> v;
    setUpAll(() => v = _recorded());

    test('DayZ: relay addresses (copies of servers listed elsewhere, all players bots) go; full servers are no sign', () {
      for (var i = 1; i <= 8; i++) {
        expect(v['dayz']!['h0-$i'], 'sample: copies of servers on other addresses', reason: 'h0-$i');
      }
      expect(v['dayz']!['h0-9'], '', reason: 'full, names nowhere else: no proof (review 2026-12-02, I2)');
      expect(v['dayz']!['h0-10'], '', reason: '64 rows, 8 of 8 answer as their own servers: kept (I2)');
    });

    test('ARK: every Chinese hosting address stays, also the ones whose servers put the date in their names', () {
      expect(v['ark_evolved']!.values.toSet(), {''});
      expect(v['ark_evolved']!.length, 10);
    });

    test('CS2: empty servers under rotating names (and their copies) go; two hosting addresses and one of shared names stay', () {
      final cs2 = v['counterstrike2']!;
      expect(cs2['h2-6'], '');
      expect(cs2['h2-10'], '');
      expect(cs2['h2-9'], '', reason: 'empty, names that 23 to 27 other addresses hold: no copy');
      expect({for (final e in cs2.entries) if (e.value != '') e.value},
          {'sample: empty servers answering under other names', 'sample: copies of servers on other addresses'});
      expect([for (final e in cs2.entries) if (e.value != '') e.key].length, 7);
    });

    test('CS:Source: all ten farm-size addresses go (copies of servers elsewhere)', () {
      expect(v['cs_source']!.values.toSet(), {'sample: copies of servers on other addresses'});
    });

    test('CS 1.6: 8 of 10 farm-size addresses go (names that change at every query); a silent one and one stable slip', () {
      final hl = v['halflife_steam']!;
      expect(hl['h4-1'], null, reason: '8 of 8 silent: no proof, kept (review 2026-12-02, I2)');
      expect([for (final e in hl.entries) if (e.value == 'sample: names change at every query') e.key].length, 8);
      // 201 rows with stable names of servers that sit on other farm addresses, 20 to 27 players each: no sign the sample can prove
      expect(hl['h4-8'], '');
    });
  });

  group('farmVerdict signs (review 2026-12-02, I2)', () {
    List<FarmLook> same(int n, {int players = 0, int max = 32, int bots = 0, String Function(int i)? name}) => [
          for (var i = 0; i < n; i++)
            FarmLook(listName: name?.call(i) ?? 'Real $i', answered: true, name: name?.call(i) ?? 'Real $i', players: players, max: max, bots: bots)
        ];

    test('silence proves nothing: 8 of 8 or 6 of 8 silent stays (a Chinese ARK cluster is silent from Europe)', () {
      expect(farmVerdict([for (var i = 0; i < 8; i++) const FarmLook(listName: 'x')], const {}), null);
      expect(farmVerdict([...same(2), for (var i = 0; i < 6; i++) const FarmLook(listName: 'x')], const {}), null);
    });

    test('full servers with human players stay (a busy host at prime time)', () {
      expect(farmVerdict(same(8, players: 120, max: 127), const {}), '');
      expect(farmVerdict(same(8, players: 64, max: 64), const {}), '');
    });

    test('default or shared names held by many small addresses are no copies (ATLAS grid, "Left 4 Dead 2")', () {
      expect(farmVerdict(same(8, name: (i) => 'Left 4 Dead 2', max: 4), const {'Left 4 Dead 2': 133}), '');
      expect(farmVerdict(same(8, name: (i) => 'Golden Age Ruins - (v560.3)', max: 38), const {'Golden Age Ruins - (v560.3)': 4}), '');
      expect(farmVerdict(same(8, name: (i) => 'Left 4 Dead 2', players: 4, max: 4), const {'Left 4 Dead 2': 133}), '',
          reason: 'real players on a default name');
    });

    test('copies: names of 1 to 3 small addresses, or widely held names whose players are all bots (relays)', () {
      expect(farmVerdict(same(8), <String, int>{for (var i = 0; i < 8; i++) 'Real $i': 1}), 'sample: copies of servers on other addresses');
      expect(farmVerdict(same(8), <String, int>{for (var i = 0; i < 8; i++) 'Real $i': 3}), 'sample: copies of servers on other addresses');
      expect(farmVerdict(same(8), <String, int>{for (var i = 0; i < 8; i++) 'Real $i': 4}), '');
      expect(farmVerdict(same(8, players: 110, max: 127, bots: 110), <String, int>{for (var i = 0; i < 8; i++) 'Real $i': 70}),
          'sample: copies of servers on other addresses');
      expect(farmVerdict(same(8, players: 1, max: 64, bots: 1), <String, int>{for (var i = 0; i < 8; i++) 'Real $i': 70}), '',
          reason: 'one bot is the GOTV/SourceTV slot');
    });

    test('numbered community names are no generated names', () {
      expect(farmVerdict(same(8, name: (i) => 'Server #${i + 10}'), const {}), '');
      expect(farmVerdict(same(8, name: (i) => 'GameHost$i Server'), const {}), '');
    });

    test('1/1 or 2/2 again rename replies do not condemn a host (requires >= farmSampleAnswers)', () {
      final twoAsked = [
        const FarmLook(listName: 'Old 0', answered: true, name: 'New A', players: 12, max: 32, again: 'Third A'),
        const FarmLook(listName: 'Old 1', answered: true, name: 'New B', players: 12, max: 32, again: 'Third B'),
        const FarmLook(listName: 'Old 2', answered: true, name: 'New C', players: 12, max: 32),
        const FarmLook(listName: 'Old 3', answered: true, name: 'New D', players: 12, max: 32),
      ];
      expect(farmVerdict(twoAsked, const {}), '');

      final threeAsked = [
        const FarmLook(listName: 'Old 0', answered: true, name: 'New A', players: 12, max: 32, again: 'Third A'),
        const FarmLook(listName: 'Old 1', answered: true, name: 'New B', players: 12, max: 32, again: 'Third B'),
        const FarmLook(listName: 'Old 2', answered: true, name: 'New C', players: 12, max: 32, again: 'Third C'),
        const FarmLook(listName: 'Old 3', answered: true, name: 'New D', players: 12, max: 32),
      ];
      expect(farmVerdict(threeAsked, const {}), 'sample: names change at every query');
    });

    test('randomToken on listName catches F6 farms even when live UDP reply uses a non-random name', () {
      final tokens = [
        'aB3dE6gH9jK2mN5p',
        'xY9zA1bC2dE3fG4h',
        'qW2eR4tY6uI8oP0a',
        'mN1bV3cX5zL7kJ9h',
        'pO8iU6yT4rE2wQ0z',
        'kL5jH3gF1dS9aP7o',
        'zX4cV6bN8mQ2wE0r',
        'tR7yU5iO3pA1sD9f',
      ];
      final looks = [
        for (var i = 0; i < 8; i++)
          FarmLook(
            listName: tokens[i],
            answered: true,
            name: '\u0420\u0443\u0441\u0441\u043a\u0438\u0439 \u041f\u0430\u0431\u043b\u0438\u043a #$i',
            players: 18,
            max: 32,
          ),
      ];
      expect(farmVerdict(looks, const {}), 'sample: generated names');
    });
  });

  group('judgeFakes with F1a', () {
    test('an address of 61 rows nobody sampled stays (I2)', () {
      expect(judgeFakes(_host('203.0.113.50', 61)).whereType<String>(), isEmpty);
    });

    test('sampled real: stays; sampled farm: every row goes with the farm reason', () {
      final items = _host('203.0.113.51', 61);
      expect(judgeFakes(items, farms: FarmNotes()..set('203.0.113.51', '')).whereType<String>(), isEmpty);
      expect(judgeFakes(items, farms: FarmNotes()..set('203.0.113.51', 'sample: copies of servers on other addresses')).toSet(),
          {'farm (sample: copies of servers on other addresses): 61 servers on one address'});
    });

    test('answered rows judge their own address without a packet: own names stay, copies of servers elsewhere go', () {
      final own = _host('203.0.113.52', 61, answered: true);
      expect(judgeFakes(own).whereType<String>(), isEmpty);
      final copies = [
        ..._host('203.0.113.53', 61, answered: true, name: (i) => 'Real ${i % 10}'),
        for (var i = 0; i < 10; i++) FakeItem('198.51.100.${i + 1}', 27015, 'Real $i', 3, 32, 0, false, false, answered: true),
      ];
      final why = judgeFakes(copies);
      expect(why.take(61).toSet(), {'farm (sample: copies of servers on other addresses): 61 servers on one address'});
      expect(why.skip(61).whereType<String>(), isEmpty, reason: 'the originals stay');
    });

    test('farmSizeLast puts the rows of a farm-size address behind the others', () {
      ServerRecord r(String h, int p) => ServerRecord(name: 's', game: '', players: 0, max: 8, map: 'm', pingMs: 0, host: h, port: p);
      final rows = [for (var i = 0; i < 61; i++) r('203.0.113.54', 27015 + i), r('198.51.100.9', 27015)];
      expect(farmSizeLast(rows).first.host, '198.51.100.9');
    });
  });

  test('sampleFarms: 8 ports of a farm-size address asked once; a real host stays, an empty renaming host goes (04 F1a)', () async {
    final r = Rig();
    List<int> info(String name, int players) =>
        [..._ff4, 0x49, 17, ...utf8.encode('$name\x00de_dust2\x00csgo\x00CS\x00'), 0xDA, 0x02, players, 24, 0, 0x64, 0x6C, 0, 0];
    final rows = <ServerRecord>[];
    for (var i = 0; i < 80; i++) {
      rows.add(ServerRecord(name: 'Hosted $i', game: '', players: 5, max: 24, map: 'm', pingMs: 0, host: '9.9.8.1', port: 27015 + i, appId: 730));
      r.fake.udpServer('9.9.8.1', 27015 + i).onPrefix([..._ff4, 0x54], [info('Hosted $i', 5)]);
      rows.add(ServerRecord(name: 'Listed $i', game: '', players: 0, max: 24, map: 'm', pingMs: 0, host: '9.9.8.2', port: 27015 + i, appId: 730));
      r.fake.udpServer('9.9.8.2', 27015 + i).onPrefix([..._ff4, 0x54], [info('Other ${i * 7}', 0)]);
    }
    final ctx = MasterContext(r.env);
    final d = r.game('Counter-Strike 2');
    final asked = await r.clock.run(() => sampleFarms(ctx, d, rows, const MasterRun()));
    expect(asked, 24, reason: '8 ports each, the 8 renamed ones once more');
    expect(ctx.farms.of('9.9.8.1', gameKey: d.key), '');
    expect(ctx.farms.of('9.9.8.2', gameKey: d.key), 'sample: empty servers answering under other names');
    expect(ctx.farms.of('9.9.8.2', gameKey: 'counterstrike16'), isNull, reason: 'verdicts are isolated by gameKey');
    var ports = 0;
    for (var i = 0; i < 80; i++) {
      if (r.wire.to(Endpoint('9.9.8.2', 27015 + i)).isNotEmpty) ports++;
    }
    expect(ports, 8, reason: '8 ports of the address');
    final fakes = fakesOf(rows, farms: ctx.farms, gameKey: d.key);
    expect(fakes.keys.where((k) => k.startsWith('9.9.8.1:')), isEmpty);
    expect(fakes.keys.where((k) => k.startsWith('9.9.8.2:')).length, 80);
    // collect mode (the backend) asks nothing and judges nothing
    final ctx2 = MasterContext(r.env);
    expect(await r.clock.run(() => sampleFarms(ctx2, d, rows, const MasterRun(collect: true))), 0);
    expect(ctx2.farms.length, 0);
  });

  test('FarmNotes scopes by (gameKey, host), expires after 30 minutes, and never caches null as clean', () async {
    final clock = FakeClock();
    final notes = FarmNotes(clock: clock);

    // Passing null (insufficient sample) does NOT record '' (clean).
    notes.set('203.0.113.10', null, gameKey: 'counterstrike16');
    expect(notes.of('203.0.113.10', gameKey: 'counterstrike16'), isNull);
    expect(notes.length, 0);

    // Clean verdict on CS 1.6 stays isolated from CS2 and unscoped entries never leak into scoped lookups.
    notes.set('203.0.113.10', '', gameKey: 'counterstrike16');
    notes.set('203.0.113.10', 'sample: copies of servers on other addresses', gameKey: 'counterstrike2');
    notes.set('203.0.113.11', 'sample: copies of servers on other addresses');
    expect(notes.of('203.0.113.10', gameKey: 'counterstrike16'), '');
    expect(notes.of('203.0.113.10', gameKey: 'counterstrike2'), 'sample: copies of servers on other addresses');
    expect(notes.of('203.0.113.10', gameKey: 'dayz'), isNull);
    expect(notes.of('203.0.113.11'), 'sample: copies of servers on other addresses');
    expect(notes.of('203.0.113.11', gameKey: 'killingfloor2'), isNull, reason: 'unscoped entry must not leak into game-scoped lookup');

    // 30-minute TTL expires cleanly.
    await clock.run(() => clock.delay(farmNotesTtlMs - 1), limitMs: farmNotesTtlMs + 1000);
    expect(notes.of('203.0.113.10', gameKey: 'counterstrike16'), '');
    await clock.run(() => clock.delay(1), limitMs: farmNotesTtlMs + 1000);
    expect(notes.of('203.0.113.10', gameKey: 'counterstrike16'), isNull);
    expect(notes.of('203.0.113.10', gameKey: 'counterstrike2'), isNull);
  });

  group('I2-safe ARK farm and synthetic roster signals', () {
    test('flags Steam-vs-UDP player inflation without flagging real low-pop multi-map clusters', () {
      // Fake farm: 8 ports with 0..2 players in Steam feed but 15..20 humans on UDP.
      final fakeFarm = [
        for (var i = 0; i < 8; i++)
          FarmLook(
            listName: 'ARK Cluster #$i',
            answered: true,
            name: 'ARK Cluster #$i',
            players: 18,
            max: 70,
            bots: 0,
            listPlayers: i % 2,
          ),
      ];
      expect(farmVerdict(fakeFarm, const {}), 'sample: UDP player count inflated over Steam list');

      // Fake farm: 5 of 6 answered ports inflated with >= 15 humans while feed shows <= 2.
      final fiveOfSix = [
        for (var i = 0; i < 5; i++)
          FarmLook(
            listName: 'ARK #$i',
            answered: true,
            name: 'ARK #$i',
            players: 15,
            max: 70,
            listPlayers: 0,
          ),
        const FarmLook(listName: 'ARK #5', answered: true, name: 'ARK #5', players: 0, max: 70, listPlayers: 0),
        const FarmLook(listName: 'ARK #6'),
        const FarmLook(listName: 'ARK #7'),
      ];
      expect(farmVerdict(fiveOfSix, const {}), 'sample: UDP player count inflated over Steam list');

      // Real multi-map cluster: 0..3 players per port on UDP, 0 in feed -> kept.
      final realCluster = [
        for (var i = 0; i < 8; i++)
          FarmLook(
            listName: 'Real Map #$i',
            answered: true,
            name: 'Real Map #$i',
            players: i % 4,
            max: 70,
            listPlayers: 0,
          ),
      ];
      expect(farmVerdict(realCluster, const {}), '');

      // Real populated cluster where Steam feed already shows players -> kept.
      final realBusy = [
        for (var i = 0; i < 8; i++)
          FarmLook(
            listName: 'Busy Map #$i',
            answered: true,
            name: 'Busy Map #$i',
            players: 25,
            max: 70,
            listPlayers: 20,
          ),
      ];
      expect(farmVerdict(realBusy, const {}), '');
    });

    test('spares non-ARK patch-day version drift while still flagging spoofed ARK versions', () {
      // Non-ARK host updating to a new build before the static feed refreshes stays clean (I2).
      final patchDayKf2 = [
        for (var i = 0; i < 6; i++)
          FarmLook(
            listName: 'Bloodhounds-#$i',
            answered: true,
            name: 'Bloodhounds-#$i',
            players: 4,
            max: 6,
            listVersion: '1150',
            version: '1151 (P17)',
          ),
      ];
      expect(farmVerdict(patchDayKf2, const {}, gameId: 'killingfloor2'), '');
      expect(farmVerdict(patchDayKf2, const {}), '');

      final matchingVer = [
        for (var i = 0; i < 6; i++)
          FarmLook(
            listName: 'ARK #$i',
            answered: true,
            name: 'ARK #$i',
            players: 10,
            max: 70,
            listVersion: '1.0.0.0',
            version: '1.0.0.0 (P17)',
          ),
      ];
      expect(farmVerdict(matchingVer, const {}, gameId: 'ark_evolved'), '');

      final arkSpoofed = [
        for (var i = 0; i < 6; i++)
          FarmLook(
            listName: 'ARK #$i',
            answered: true,
            name: 'ARK #$i',
            players: 10,
            max: 70,
            listVersion: '1.0.0.0',
            version: '361.7 (P17)',
          ),
      ];
      expect(farmVerdict(arkSpoofed, const {}, gameId: 'ark_evolved'), 'sample: spoofed ARK server version');
      expect(farmVerdict(arkSpoofed, const {}, gameId: 'rust'), '');
    });

    test('sampleFarms passes feed player counts and versions to catch spoofed ARK farms', () async {
      final r = Rig();
      final ark = r.game('ARK: Survival Evolved');
      List<int> arkInfo(String name, int players, String ver) => [
            ..._ff4,
            0x49,
            17,
            ...utf8.encode('$name\x00TheIsland\x00ark_survival_evolved\x00ARK\x00'),
            346110 & 0xFF,
            (346110 >> 8) & 0xFF,
            players,
            70,
            0,
            0x64,
            0x6C,
            0,
            1,
            ...utf8.encode('$ver\x00'),
          ];
      final rows = <ServerRecord>[];
      for (var i = 0; i < 60; i++) {
        // Real ARK cluster: 1..2 players, version 1.0.0.0 in both feed and UDP.
        rows.add(ServerRecord(
          name: 'Real Cluster #$i',
          game: ark.name,
          players: 1,
          max: 70,
          map: 'TheIsland',
          pingMs: 0,
          host: '9.9.7.1',
          port: 27015 + i,
          appId: 346110,
          version: '1.0.0.0',
        ));
        r.fake.udpServer('9.9.7.1', 27015 + i).onPrefix([..._ff4, 0x54], [arkInfo('Real Cluster #$i', 2, '1.0.0.0')]);

        // Fake ARK farm: 0 players and 1.0.0.0 in feed, 22 players and 361.7 on UDP.
        rows.add(ServerRecord(
          name: 'Spoofed ARK #$i',
          game: ark.name,
          players: 0,
          max: 70,
          map: 'TheIsland',
          pingMs: 0,
          host: '9.9.7.2',
          port: 27015 + i,
          appId: 346110,
          version: '1.0.0.0',
        ));
        r.fake.udpServer('9.9.7.2', 27015 + i).onPrefix([..._ff4, 0x54], [arkInfo('Spoofed ARK #$i', 22, '361.7')]);
      }
      final ctx = MasterContext(r.env);
      await r.clock.run(() => sampleFarms(ctx, ark, rows, const MasterRun()));
      expect(ctx.farms.of('9.9.7.1', gameKey: ark.key), '');
      expect(ctx.farms.of('9.9.7.2', gameKey: ark.key), isNotEmpty);
    });

    test('hasSyntheticPlayerRoster catches synthetic numbered/sequential rosters without flagging real players', () {
      // Synthetic Player1..Player12 with identical 1:05:00 duration.
      final synthNames = [
        for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 0, '1:05:0${i % 2}'),
      ];
      expect(hasSyntheticPlayerRoster(synthNames), isTrue);

      // Synthetic realistic-looking names with identical duration and monotonic scores 99..88.
      final synthScores = [
        for (var i = 0; i < 12; i++) PlayerInfo('Survivor_$i', 99 - i, '42:10'),
      ];
      expect(hasSyntheticPlayerRoster(synthScores), isTrue);

      // Real players after a map change: identical 5:00 duration, all scores 0 -> NOT flagged.
      final realMapChange = [
        for (var i = 0; i < 12; i++) PlayerInfo('RealUser_$i', 0, '5:00'),
      ];
      expect(hasSyntheticPlayerRoster(realMapChange), isFalse);

      // Real players with spread durations even if named Player1..Player12 -> NOT flagged.
      final spreadTimes = [
        for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 0, '${i * 3}:10'),
      ];
      expect(hasSyntheticPlayerRoster(spreadTimes), isFalse);

      // Short duration (< 60s) -> NOT flagged.
      final freshJoin = [
        for (var i = 1; i <= 12; i++) PlayerInfo('Player$i', 99 - i, '0:35'),
      ];
      expect(hasSyntheticPlayerRoster(freshJoin), isFalse);

      // Fewer than 10 non-blank players -> NOT flagged.
      final tooFew = [
        for (var i = 1; i <= 9; i++) PlayerInfo('Player$i', 99 - i, '12:00'),
        const PlayerInfo('', 0, '12:00'),
        const PlayerInfo('   ', 0, '12:00'),
      ];
      expect(hasSyntheticPlayerRoster(tooFew), isFalse);
    });
  });
}

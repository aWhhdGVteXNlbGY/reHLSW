// 05 L0a compareRows orders rows as sortRows does when arrival numbers differ, every column both
// ways (the app merges streamed rows into the sorted view with it).
import 'dart:math';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

void main() {
  final r = Random(15);
  const names = ['^1Red Rail', 'alpha', 'Beta', 'gamma', '[EU] Duel', '\u00C4rger', 'zeta', ''];
  final rows = [
    for (var i = 0; i < 600; i++)
      ServerRow(
        name: '${names[r.nextInt(names.length)]}${r.nextInt(4)}',
        game: ['Quake 3 Arena', 'Half-Life (Steam)', 'Unreal Tournament'][r.nextInt(3)],
        players: ['${r.nextInt(17)} / 16', '?', '3 (2)/16', '0 (39) / 30', '10 (12) / 20', ''][r.nextInt(6)],
        botsByServer: r.nextBool(),
        map: 'q3dm${r.nextInt(5)}',
        latency: ['', '${r.nextInt(300)}', '${r.nextInt(30)}'][r.nextInt(3)],
        online: r.nextBool(),
        host: '10.0.${r.nextInt(4)}.${r.nextInt(250)}',
        port: 27960 + r.nextInt(3),
        mode: ['FFA', 'ctf', 'CTF', ''][r.nextInt(4)],
        version: ['1.32c', '1.32C', '', 'ioq3'][r.nextInt(4)],
        folder: ['', 'cstrike', 'valve'][r.nextInt(3)],
        no: i * 7 % 600,
      ),
  ];
  for (final column in ['name', 'latency', 'players', 'map', 'mode', 'version', 'ip', 'game']) {
      for (final asc in [true, false]) {
        test('$column ${asc ? 'up' : 'down'}', () {
          final want = sortRows(rows, column, asc, Rig.catalog);
          final got = List.of(rows)..sort((a, b) => compareRows(a, b, column, asc, Rig.catalog));
          final byCmp = List.of(rows)..sort(rowComparator(column, asc, Rig.catalog));
          expect([for (final x in got) x.no], [for (final x in want) x.no]);
          expect([for (final x in byCmp) x.no], [for (final x in want) x.no]);
          final flipped = reverseSortedByRows(want, (x) => x, column, Rig.catalog);
          final wantOther = sortRows(rows, column, !asc, Rig.catalog);
          expect([for (final x in flipped) x.no], [for (final x in wantOther) x.no]);
        });
      }
  }

  group('compareNatural and natural name sorting', () {
    test('orders Official #1..#20 naturally ascending and descending', () {
      final names = [
        'Official #10',
        'Official #2',
        'Official #20',
        'Official #1',
        'Official #11',
        'Official #3',
      ];
      final sample = [
        for (var i = 0; i < names.length; i++)
          ServerRow(name: names[i], game: 'WARDOGS', mode: 'EU Central', no: i),
      ];
      final asc = sortRows(sample, 'name', true, Rig.catalog);
      expect(
        asc.map((r) => r.name).toList(),
        ['Official #1', 'Official #2', 'Official #3', 'Official #10', 'Official #11', 'Official #20'],
      );
      final cmpAsc = List.of(sample)..sort((a, b) => compareRows(a, b, 'name', true, Rig.catalog));
      expect(cmpAsc.map((r) => r.no).toList(), asc.map((r) => r.no).toList());

      final rev = reverseSortedByRows(asc, (r) => r, 'name', Rig.catalog);
      final desc = sortRows(sample, 'name', false, Rig.catalog);
      expect(
        desc.map((r) => r.name).toList(),
        ['Official #20', 'Official #11', 'Official #10', 'Official #3', 'Official #2', 'Official #1'],
      );
      expect(rev.map((r) => r.no).toList(), desc.map((r) => r.no).toList());
    });

    test('handles leading zeros deterministically without breaking value order', () {
      final items = ['Server #001', 'Server #2', 'Server #01', 'Server #1', 'Server #10', 'Server #00', 'Server #0'];
      final sorted = List.of(items)..sort(compareNatural);
      expect(
        sorted,
        ['Server #0', 'Server #00', 'Server #1', 'Server #01', 'Server #001', 'Server #2', 'Server #10'],
      );
      // Suffixes after numerically equal runs still decide before leading-zero length
      expect(compareNatural('a001a', 'a1b'), lessThan(0));
      expect(compareNatural('a1b', 'a001a'), greaterThan(0));
      // Case-insensitive primary comparison with deterministic tie-break
      expect(compareNatural('alpha 2', 'ALPHA 10'), lessThan(0));
      expect(compareNatural('Alpha 1', 'alpha 1'), isNot(0));
      expect(compareNatural('Alpha 1', 'alpha 1'), -compareNatural('alpha 1', 'Alpha 1'));
    });

    test('compares oversized digit blocks without int overflow', () {
      const a = 'Server #999999999999999999999999999998';
      const b = 'Server #999999999999999999999999999999';
      const c = 'Server #1000000000000000000000000000000';
      const d = 'Server #000000000000000000000000000000000000000999999999999999999999999999999';
      expect(compareNatural(a, b), lessThan(0));
      expect(compareNatural(b, c), lessThan(0));
      expect(compareNatural(a, c), lessThan(0));
      expect(compareNatural(b, d), lessThan(0));
      expect(compareNatural(d, c), lessThan(0));
    });

    test('maintains strict total order across mixed inputs', () {
      const values = [
        '',
        '0',
        '00',
        '1',
        '01',
        '2',
        '10',
        'a',
        'A',
        'a!',
        'a0',
        'a00',
        'a0a',
        'a00a',
        'a0b',
        'a1',
        'a01',
        'a2',
        'a10',
        'a100',
        'b',
      ];
      for (var i = 0; i < values.length; i++) {
        expect(compareNatural(values[i], values[i]), 0);
        for (var j = i + 1; j < values.length; j++) {
          final c1 = compareNatural(values[i], values[j]);
          final c2 = compareNatural(values[j], values[i]);
          expect(c1.sign, -c2.sign, reason: '${values[i]} vs ${values[j]}');
          for (var k = j + 1; k < values.length; k++) {
            final ab = compareNatural(values[i], values[j]);
            final bc = compareNatural(values[j], values[k]);
            final ac = compareNatural(values[i], values[k]);
            if (ab < 0 && bc < 0) expect(ac, lessThan(0), reason: '${values[i]} < ${values[j]} < ${values[k]}');
            if (ab > 0 && bc > 0) expect(ac, greaterThan(0), reason: '${values[i]} > ${values[j]} > ${values[k]}');
          }
        }
      }
    });
  });

  group('Bot/human occupancy matrix and human-first players sorting', () {
    test('botsCertain and playersText handle Space Engineers bots > players cleanly', () {
      const se = ServerRecord(
        name: 'SE Server',
        game: 'Space Engineers',
        players: 0,
        max: 30,
        bots: 39,
        map: 'Star System',
        pingMs: 32,
        host: '198.51.100.5',
        port: 27016,
        appId: 244850,
      );
      expect(botsCertain(se), isTrue);
      expect(playersText(se), '0 (39) / 30');

      const seMixed = ServerRecord(
        name: 'SE Mixed',
        game: 'Space Engineers',
        players: 12,
        max: 30,
        bots: 39,
        map: 'Star System',
        pingMs: 32,
        host: '198.51.100.6',
        port: 27016,
        appId: 244850,
      );
      expect(botsCertain(seMixed), isTrue);
      expect(playersText(seMixed), '12 (51) / 30');
    });

    test('canonical occupancy matrix for humans and full flags', () {
      // (humans, bots, max) -> expected (humans, total, full)
      final cases = <(String, ServerRow, int, int, bool)>[
        (
          '(0,8,16) botsByServer',
          ServerRow(name: 'a', game: 'g', players: '0 (8) / 16', bots: 8, botsByServer: true),
          0,
          8,
          false,
        ),
        (
          '(8,8,16) mixed full',
          ServerRow(name: 'b', game: 'g', players: '8 (16) / 16', bots: 8, botsByServer: true),
          8,
          16,
          true,
        ),
        (
          '(8,8,16) guessed bots mixed',
          ServerRow(name: 'b2', game: 'g', players: '8 (16) / 16', bots: 8, botsByServer: false),
          8,
          16,
          true,
        ),
        (
          '(12,4,16) mixed full',
          ServerRow(name: 'c', game: 'g', players: '12 (16) / 16', bots: 4, botsByServer: true),
          12,
          16,
          true,
        ),
        (
          '(16,0,16) full humans',
          ServerRow(name: 'd', game: 'g', players: '16 / 16'),
          16,
          16,
          true,
        ),
        (
          '(0,0,0) unknown capacity',
          ServerRow(name: 'e', game: 'g', players: '0 / 0'),
          0,
          0,
          false,
        ),
        (
          'Space Engineers 0 (39) / 30',
          ServerRow(name: 'se0', game: 'Space Engineers', players: '0 (39) / 30', bots: 39, botsByServer: true),
          0,
          39,
          false,
        ),
        (
          'Space Engineers 12 (51) / 30',
          ServerRow(name: 'se12', game: 'Space Engineers', players: '12 (51) / 30', bots: 39, botsByServer: true),
          12,
          51,
          false,
        ),
        (
          'Space Engineers 30 (69) / 30 full',
          ServerRow(name: 'se30', game: 'Space Engineers', players: '30 (69) / 30', bots: 39, botsByServer: true),
          30,
          69,
          true,
        ),
        (
          'All-bot 0 (16) / 16 botsByServer not full',
          ServerRow(name: 'bots16', game: 'g', players: '0 (16) / 16', bots: 16, botsByServer: true),
          0,
          16,
          false,
        ),
        (
          'Guessed bots 0 (2) / 16 keeps slots total for filter-has-players',
          ServerRow(name: 'q3bots', game: 'Quake 3 Arena', players: '0 (2) / 16', bots: 2, botsByServer: false),
          2,
          2,
          false,
        ),
      ];

      for (final (label, row, wantHumans, wantTotal, wantFull) in cases) {
        expect(row.humans, wantHumans, reason: '$label humans');
        expect(row.slots.$1, wantTotal, reason: '$label total');
        expect(row.full, wantFull, reason: '$label full');
      }
    });

    test('all 4 players sort paths sort human-first, then total, then ping asc, then no asc', () {
      final cat = Rig.catalog;
      final sample = <ServerRow>[
        ServerRow(name: 'SE_BotsOnly', game: 'Space Engineers', players: '0 (39) / 30', latency: '15', bots: 39, botsByServer: true, no: 1),
        ServerRow(name: 'Human1', game: 'Quake 3 Arena', players: '1 / 16', latency: '90', no: 2),
        ServerRow(name: 'Mixed10_15_Hi', game: 'Quake 3 Arena', players: '10 (15) / 20', latency: '80', bots: 5, botsByServer: true, no: 3),
        ServerRow(name: 'Mixed10_15_Lo', game: 'Quake 3 Arena', players: '10 (15) / 20', latency: '20', bots: 5, botsByServer: true, no: 4),
        ServerRow(name: 'Mixed10_12', game: 'Quake 3 Arena', players: '10 (12) / 20', latency: '10', bots: 2, botsByServer: false, no: 5),
        ServerRow(name: 'Pure10', game: 'Quake 3 Arena', players: '10 / 20', latency: '5', no: 6),
        ServerRow(name: 'Empty', game: 'Quake 3 Arena', players: '0 / 16', latency: '5', no: 7),
      ];

      final desc = sortRows(sample, 'players', false, cat);
      expect(desc.map((r) => r.name).toList(), <String>[
        'Mixed10_15_Lo',
        'Mixed10_15_Hi',
        'Mixed10_12',
        'Pure10',
        'Human1',
        'SE_BotsOnly',
        'Empty',
      ]);

      final asc = sortRows(sample, 'players', true, cat);
      expect(asc.map((r) => r.name).toList(), <String>[
        'Empty',
        'SE_BotsOnly',
        'Human1',
        'Pure10',
        'Mixed10_12',
        'Mixed10_15_Lo',
        'Mixed10_15_Hi',
      ]);

      final flippedAsc = reverseSortedByRows(desc, (r) => r, 'players', cat);
      expect(flippedAsc.map((r) => r.no).toList(), asc.map((r) => r.no).toList());

      final flippedDesc = reverseSortedByRows(asc, (r) => r, 'players', cat);
      expect(flippedDesc.map((r) => r.no).toList(), desc.map((r) => r.no).toList());

      final cmpDesc = List.of(sample)..sort(rowComparator('players', false, cat));
      expect(cmpDesc.map((r) => r.no).toList(), desc.map((r) => r.no).toList());

      final cmpAsc = List.of(sample)..sort(rowComparator('players', true, cat));
      expect(cmpAsc.map((r) => r.no).toList(), asc.map((r) => r.no).toList());

      final crDesc = List.of(sample)..sort((a, b) => compareRows(a, b, 'players', false, cat));
      expect(crDesc.map((r) => r.no).toList(), desc.map((r) => r.no).toList());

      final crAsc = List.of(sample)..sort((a, b) => compareRows(a, b, 'players', true, cat));
      expect(crAsc.map((r) => r.no).toList(), asc.map((r) => r.no).toList());
    });
  });
}

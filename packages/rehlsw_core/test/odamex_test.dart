/// Unit tests for Odamex extended packet parsing (mode, version, password, truncation safety),
/// Cube 2 version formatting, and GS1 duplicate Mutator rule preservation.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/query/cube.dart' show cubeVersionFor, parseCube;
import 'package:rehlsw_core/src/query/odamex.dart' show buildOdamex;
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final odamex = cat.byKey('odamex')!;
  const ep = Endpoint('203.0.113.10', 10666);

  test('buildOdamex parses gametype, version, and password from live fixture packets', () {
    final lines = File('${Directory.current.path}/test/fixtures/assign/doom-2026-12-02.jsonl').readAsLinesSync();
    var count = 0;
    var withVer = 0;
    var withPw = 0;
    final modes = <String>{};
    for (final line in lines) {
      final j = jsonDecode(line) as Map<String, Object?>;
      if (j['kind'] != 'odamex') continue;
      count++;
      final pkt = base64Decode(j['packet']! as String);
      final ans = buildOdamex(odamex, [pkt], ep, 20);
      expect(ans?.info, isNotNull);
      final info = ans!.info!;
      if (info.version.isNotEmpty) {
        withVer++;
        expect(info.version, matches(RegExp(r'^\d+\.\d+\.\d+$')));
      }
      if (info.password) withPw++;
      if (info.mode.isNotEmpty) modes.add(info.mode);
    }
    expect(count, greaterThan(100));
    expect(withVer, count);
    expect(withPw, greaterThan(0));
    expect(modes, containsAll(<String>['Co-op', 'Deathmatch', 'Team Deathmatch', 'Capture the Flag']));
  });

  test('buildOdamex keeps hostname and WADs on truncated short packet', () {
    final b = BytesBuilder()
      ..add(const [0xD4, 0xD6, 0x54, 0x00, 1, 2, 3, 4])
      ..add(latin1.encode('Short Odamex\x00'))
      ..addByte(2)
      ..addByte(16)
      ..add(latin1.encode('MAP01\x00'))
      ..addByte(1)
      ..add(latin1.encode('doom2.wad\x00'));
    final info = buildOdamex(odamex, [b.takeBytes()], ep, 15)!.info!;
    expect(info.name, 'Short Odamex');
    expect(info.map, 'MAP01');
    expect(info.players, 2);
    expect(info.max, 16);
    expect(info.version, isEmpty);
    expect(info.mode, isEmpty);
    expect(info.password, isFalse);
    expect(info.raw?['iwad'], 'doom2.wad');
  });

  test('Cube 2 version formatting sets display version for known and unknown protocols', () {
    expect(cubeVersionFor(259), '2013 (P259)');
    expect(cubeVersionFor(260), '2020 (P260)');
    expect(cubeVersionFor(261), 'P261');

    final sauer = cat.byKey('sauerbraten')!;
    Uint8List hex(String h) =>
        Uint8List.fromList([for (var i = 0; i < h.length; i += 2) int.parse(h.substring(i, i + 2), radix: 16)]);
    final rec = parseCube(
      sauer,
      hex('80424c00058004010a804d020e0072756279000c3721206d656c6f6e0c3050524f500c3148554e54200c372100'),
      const Endpoint('172.104.59.182', 28786),
      30,
    )!;
    expect(rec.version, '2020 (P260)');
  });

  test('GS1 live query preserves multiple distinct Mutator rules and deduplicates repeats', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final unreal = cat.byKey('unreal')!;
    net.udpServer('198.51.100.80', 7778).on(
      latin1.encode(r'\status\'),
      [
        latin1.encode(
          r'\hostname\Unreal Coop\hostport\7777\mapname\Vortex2\numplayers\2\maxplayers\16'
          r'\gametype\CoopGame\mutator\LowGrav\mutator\InstaGib\mutator\lowgrav\final\',
        ),
      ],
    );
    final live = await clock.run(() => Queries(env).live(unreal, '198.51.100.80', 7777));
    final muts = [for (final kv in live.rules) if (kv.$1.toLowerCase() == 'mutator') kv.$2];
    expect(muts, ['LowGrav', 'InstaGib']);
    final lines = detailLines(cat, unreal, live);
    expect(lines.firstWhere((x) => x.$1 == 'AddOns').$2, 'LowGrav, InstaGib');
  });
}

/// Deterministic protocol fuzzing, bounds, path-safety, network, and fake-filter regression tests.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/src/common/bzip2.dart';
import 'package:rehlsw_core/src/query/ase.dart';
import 'package:rehlsw_core/src/query/goldsrc.dart'
    show a2sPlayerPacket, a2sRehldsWonInfo, splitUnpacks;
import 'package:rehlsw_core/src/query/gs3.dart';
import 'package:rehlsw_core/src/query/mc.dart';
import 'package:rehlsw_core/src/query/zandronum.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

class _FakeTcp implements TcpLink {
  _FakeTcp(this.chunks);
  final List<Uint8List> chunks;
  int _idx = 0;
  int reads = 0;
  bool closed = false;

  @override
  Future<void> write(List<int> b) async {}

  @override
  Future<Uint8List?> read(int max, int timeoutMs) async {
    reads++;
    if (_idx >= chunks.length) return Uint8List(0);
    return chunks[_idx++];
  }

  @override
  void close() {
    closed = true;
  }
}

class _TcpNet extends FakeNetwork {
  _TcpNet(super.clock, this.link);
  final TcpLink link;

  @override
  Future<TcpLink?> tcp(String host, int port, int timeoutMs) async => link;
}

class _FailingWriteStore implements TextStore {
  _FailingWriteStore(this.files);
  final Map<String, String> files;

  @override
  String? read(String name, int maxBytes) => files[name];

  @override
  bool write(String name, String text) => false;
}

void main() {
  final catalog = shippedCatalog();

  group('Protocol parser bounds and crash regressions', () {
    test('Q3 negative clients with omnibot_playing does not throw ArgumentError', () {
      final env = QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock());
      final q = Queries(env);
      final q3 = catalog.byKey('quake3')!;
      final pkt = Uint8List.fromList([
        0xFF, 0xFF, 0xFF, 0xFF,
        ...latin1.encode('infoResponse\n\\hostname\\Hostile\\mapname\\q3dm17\\clients\\-1\\sv_maxclients\\16\\omnibot_playing\\3\\protocol\\68'),
      ]);
      final rec = q.parse(q3, pkt, const Endpoint('198.51.100.10', 27960), 25);
      expect(rec, isNotNull);
      expect(rec!.players, 0);
      expect(rec.bots, 0);
    });

    test('effectivePollIntervalMs handles subnormal positive sv_max_queries_sec without throwing', () {
      final ms = effectivePollIntervalMs(
        const {'sv_max_queries_sec': '1e-320'},
        1000,
        maxIntervalMs: 10000,
      );
      expect(ms, 10000);

      final msGlobal = effectivePollIntervalMs(
        const {'sv_max_queries_sec_global': '1e-320'},
        1000,
        maxIntervalMs: 15000,
      );
      expect(msGlobal, 15000);
    });

    test('GoldSrc uncompressed split reassembly enforces 262144-byte cap and compressed unpack budget', () {
      // noSize Source split form: 20 parts x 20000 bytes = 400000 bytes > 262144 -> dropped.
      final bigUncomp = <Uint8List>[];
      for (var i = 0; i < 20; i++) {
        final payload = Uint8List(20000);
        if (i == 0) {
          payload.setRange(0, 4, const [0xFF, 0xFF, 0xFF, 0xFF]);
        }
        bigUncomp.add(Uint8List.fromList([
          0xFE, 0xFF, 0xFF, 0xFF,
          0x01, 0x00, 0x00, 0x00,
          20, i,
          ...payload,
        ]));
      }
      expect(reassemble(bigUncomp), isEmpty);

      // Multi-ID compressed splits: 24 distinct negative split IDs only trigger at most 8 unpack attempts.
      final fx = jsonDecode(File('test/fixtures/bzip2_hostile.json').readAsStringSync()) as Map<String, dynamic>;
      final hex = fx['bomb900k'] as String;
      final bomb = Uint8List.fromList([for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)]);
      final multiIds = <Uint8List>[];
      for (var i = 0; i < 24; i++) {
        final id = -5000 - i;
        final idb = Uint8List(4)..buffer.asByteData().setInt32(0, id, Endian.little);
        final sz = Uint8List(4)..buffer.asByteData().setInt32(0, 262144, Endian.little);
        multiIds.add(Uint8List.fromList([
          0xFE, 0xFF, 0xFF, 0xFF,
          ...idb,
          1, 0, 0xE0, 0x04,
          ...sz, 0, 0, 0, 0,
          ...bomb,
        ]));
      }
      final before = splitUnpacks;
      expect(reassemble(multiIds), isEmpty);
      expect(splitUnpacks - before, lessThanOrEqualTo(8));
    });

    test('bunzip2 rejects negative maxOut and non-positive maxBlocks with PacketError', () {
      final header = Uint8List.fromList([0x42, 0x5A, 0x68, 0x39, 0x31, 0x41, 0x59, 0x26, 0x53, 0x59, 0, 0, 0, 0]);
      expect(() => bunzip2(header, maxOut: -100), throwsA(isA<PacketError>()));
      expect(() => bunzip2(header, maxBlocks: 0), throwsA(isA<PacketError>()));
    });

    test('keyValPairs and keyVals cap pair counts cleanly on 64 KB packets', () {
      final huge = List.generate(4000, (i) => '\\k$i\\v$i').join();
      final pairs = keyValPairs(huge);
      final map = keyVals(huge);
      expect(pairs.length, maxKeyValPairs);
      expect(map.length, maxKeyValPairs);
      // Preserves stray "\\" empty-key skipping and empty values.
      expect(keyValPairs(r'\\a\1\\\b\\c\3'), [('a', '1'), ('b', ''), ('c', '3')]);
    });

    test('GS3 split parser caps distinct columns at gs3MaxColumns and rejects invalid hostport', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      // Place 70 dummy columns BEFORE player_ so exceeding gs3MaxColumns (64) drops trailing player_ column cleanly.
      final splitCols = Uint8List.fromList([
        0x00, 0, 0, 0, 0,
        ...latin1.encode('splitnum\x00'), 0x80, 0x00,
        ...latin1.encode('hostname\x00TestGS3\x00\x00'),
        0x01,
        ...latin1.encode(List.generate(70, (i) => 'col${i}_\x00\x00v\x00\x00').join()),
        ...latin1.encode('player_\x00\x00ShouldBeDropped\x00\x00'),
      ]);
      net.udpServer('198.51.100.20', 29900).onPrefix(const [0xFE, 0xFD], [splitCols]);
      final env = QueryEnv(catalog: catalog, net: net, clock: clock);
      final bf2 = catalog.byKey('battlefield2')!;
      final res = await clock.run(() => Queries(env).live(bf2, '198.51.100.20', 16567));
      expect(res.info?.name, 'TestGS3');
      expect(res.players, isEmpty);

      final badPortPkt = Uint8List.fromList([
        0x00, 0, 0, 0, 0,
        ...latin1.encode('hostname\x00BadPort\x00hostport\x0099999\x00\x00'),
      ]);
      final rec = Gamespy3Family().parse(bf2, badPortPkt, const Endpoint('198.51.100.20', 29900), 10);
      expect(rec, isNotNull);
      expect(rec!.port, 29900);
    });

    test('zanDecode rejects uncompressed packets larger than zanMaxOut', () {
      final ok = Uint8List.fromList([0xFF, ...Uint8List(zanMaxOut)]);
      final tooBig = Uint8List.fromList([0xFF, ...Uint8List(zanMaxOut + 1)]);
      expect(zanDecode(ok), isNotNull);
      expect(zanDecode(tooBig), isNull);
    });

    test('Minecraft Java TCP stream aborts cleanly on truncated 1 MB length claim without pre-allocating', () async {
      final clock = FakeClock();
      // Frame len = 1048580 (0x84 0x80 0x40), packet id = 0, json len = 1048576 (0x80 0x80 0x40), followed by 2 bytes & EOF.
      final link = _FakeTcp([
        Uint8List.fromList([0x84, 0x80, 0x40, 0x00, 0x80, 0x80, 0x40, 0x7B, 0x22]),
      ]);
      final env = QueryEnv(catalog: catalog, net: _TcpNet(clock, link), clock: clock);
      final mc = catalog.byKey('minecraft')!;
      final res = await mcJava(env, mc, '198.51.100.30', 25565, 'play.example.test');
      expect(res, isNull);
      expect(link.closed, isTrue);
    });

    test('SA-MP rejects truncated lengths instead of reading shifted fields and ASE validates port range', () {
      final sampDef = catalog.byKey('samp') ?? const GameDef(key: 'samp', name: 'SA-MP', family: 'samp');
      // Declared hostname length 999 exceeds remaining bytes.
      final badInfo = Uint8List.fromList([
        ...latin1.encode('SAMP'), 1, 2, 3, 4, 0x61, 0x1E, 0x69,
        0, 5, 0, 50, 0,
        0xE7, 0x03, 0x00, 0x00,
        ...latin1.encode('Short'),
      ]);
      expect(parseSampInfo(sampDef, badInfo, const Endpoint('198.51.100.31', 7777), 20), isNull);

      // Rules: first pair valid, second pair length exceeds buffer -> keeps first valid pair only.
      final partialRules = Uint8List.fromList([
        ...latin1.encode('SAMP'), 1, 2, 3, 4, 0x61, 0x1E, 0x72,
        2, 0,
        3, ...latin1.encode('map'), 2, ...latin1.encode('sa'),
        50, ...latin1.encode('cut'),
      ]);
      expect(parseSampRules(partialRules), [('map', 'sa')]);

      // ASE: oversized port 99999 falls back cleanly; low query port <= 123 avoids non-positive port.
      final aseDef = const GameDef(key: 'soldat', name: 'Soldat', family: 'ase');
      Uint8List aseStr(String s) => Uint8List.fromList([s.length + 1, ...utf8.encode(s)]);
      final asePkt = Uint8List.fromList([
        ...latin1.encode('EYE1'),
        ...aseStr('soldat'),
        ...aseStr('99999'),
        ...aseStr('Srv'),
        ...aseStr('DM'),
        ...aseStr('Arena'),
        ...aseStr('1.7'),
        ...aseStr('0'),
        ...aseStr('0'),
        ...aseStr('16'),
        1, // end rules
      ]);
      final recHigh = parseAse(aseDef, asePkt, const Endpoint('198.51.100.32', 23196), 15);
      expect(recHigh?.port, 23073);
      final recLow = parseAse(aseDef, asePkt, const Endpoint('198.51.100.32', 80), 15);
      expect(recLow?.port, 80);
    });

    test('a2sPlayerPacket and a2sRehldsWonInfo handle incomplete and cached-challenge split packets safely', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      final env = QueryEnv(catalog: catalog, net: net, clock: clock);

      // Incomplete split A2S_PLAYER (fragment 0 of 2 only): must return null, never partial fragment.
      final partialSplit = Uint8List.fromList([
        0xFE, 0xFF, 0xFF, 0xFF, 1, 0, 0, 0, 2, 0, 0xE0, 0x04,
        0xFF, 0xFF, 0xFF, 0xFF, 0x44, 1, 0, ...latin1.encode('Alice'), 0, 0, 0, 0, 0, 0, 0, 0, 0,
      ]);
      net.udpServer('198.51.100.40', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x55], [partialSplit]);
      final pl = await clock.run(() => a2sPlayerPacket(env, '198.51.100.40', 27015));
      expect(pl, isNull);

      // Cached-challenge A2S_RULES replying directly with a 2-part split packet is reassembled properly.
      final cache = A2sChallengeCache();
      cache.onPacket('198.51.100.41', 27015, Uint8List.fromList([0xFF, 0xFF, 0xFF, 0xFF, 0x41, 1, 2, 3, 4]), clock.nowMs());
      final fullRules = Uint8List.fromList([
        0xFF, 0xFF, 0xFF, 0xFF, 0x45, 2, 0,
        ...latin1.encode('sv_rehldswon\x001\x00sv_won_protocols\x0048,46\x00'),
      ]);
      final mid = fullRules.length ~/ 2;
      final split0 = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 7, 0, 0, 0, 2, 0, 0xE0, 0x04, ...fullRules.sublist(0, mid)]);
      final split1 = Uint8List.fromList([0xFE, 0xFF, 0xFF, 0xFF, 7, 0, 0, 0, 2, 1, 0xE0, 0x04, ...fullRules.sublist(mid)]);
      net.udpServer('198.51.100.41', 27015).onPrefix(const [0xFF, 0xFF, 0xFF, 0xFF, 0x56, 1, 2, 3, 4], [split0, split1]);
      final rw = await clock.run(() => a2sRehldsWonInfo(env, '198.51.100.41', 27015, tryA2s: true, serverProto: 48, challengeCache: cache));
      expect(rw, isNotNull);
      expect(rw!.protocols, containsAll([48, 46]));
    });

    test('deterministic fuzzing over every registered family never throws via Queries.parse', () {
      final rnd = Random(404);
      final env = QueryEnv(catalog: catalog, net: FakeNetwork(FakeClock()), clock: FakeClock());
      final q = Queries(env);
      const ep = Endpoint('198.51.100.45', 27015);
      for (final fam in q.families.every) {
        final d = GameDef(key: fam.name, name: fam.name, family: fam.name);
        for (var i = 0; i < 60; i++) {
          final len = i < 20 ? i : rnd.nextInt(512);
          final buf = Uint8List(len);
          for (var k = 0; k < len; k++) {
            buf[k] = rnd.nextInt(256);
          }
          expect(() => q.parse(d, buf, ep, 10), returnsNormally, reason: 'fam=${fam.name} i=$i len=$len');
        }
      }
    });
  });

  group('Path safety, master URL guards, TargetSet bounds, and filter accuracy', () {
    test('resolveLocalGoldSrcMod blocks path traversal and UNC/drive serverFolder probes', () {
      const entry = JoinEntry(id: 'hl', title: 'Half-Life', gameKey: 'halflife_won', exe: r'C:\Games\Half-Life\hl.exe');
      for (final bad in const [r'..\..\Windows', '../etc', r'\\attacker\share', r'C:\Windows', 'a/b', 'mod\x00x', '..', '.']) {
        final probed = <String>[];
        final modDisk = resolveLocalGoldSrcMod(
          entry,
          serverFolder: bad,
          dirExists: (p) {
            probed.add(p);
            return true;
          },
        );
        expect(probed.where((p) => p.contains('..') || p.contains('attacker') || p.contains('Windows')), isEmpty, reason: bad);
        expect(modDisk.contains('..'), isFalse, reason: bad);
        expect(resolveLocalGoldSrcMod(entry, serverFolder: bad), 'valve', reason: 'dirExists=null for $bad');
      }
    });

    test('TargetSet ignores rejected endpoints without unbounded _seen growth', () {
      final set = TargetSet();
      final bad = [for (var i = 1; i <= 5000; i++) Endpoint('127.0.0.1', i)];
      expect(set.add(bad), isEmpty);
      expect(set.length, 0);
      final ok = set.add(const [Endpoint('8.8.4.1', 27015), Endpoint('8.8.4.1', 27015)]);
      expect(ok, const [Endpoint('8.8.4.1', 27015)]);
      expect(set.length, 1);
    });

    test('templateMaster, w3dMaster, and crympMaster reject own-network/userinfo URLs and non-public IPs', () async {
      final clock = FakeClock();
      final net = FakeNetwork(clock);
      net.web['http://127.0.0.1:8080/list.json'] = (_, _) =>
          HttpAnswer(200, Uint8List.fromList(utf8.encode('{"servers":["8.8.4.1:27015"]}')));
      net.web['https://list.example/servers.json'] = (_, _) => HttpAnswer(
            200,
            Uint8List.fromList(utf8.encode('{"servers":["127.0.0.1:27015","10.0.0.5:27015","169.254.1.1:27015","224.0.0.1:27015","198.51.100.1:27015"]}')),
          );
      final env = QueryEnv(catalog: catalog, net: net, clock: clock);

      expect(
        await templateMaster(env, const QueryTemplateDef(masterUrl: 'http://127.0.0.1:8080/list.json', masterPath: 'servers')),
        isEmpty,
      );
      expect(
        await templateMaster(env, const QueryTemplateDef(masterUrl: 'https://user:pass@list.example/servers.json', masterPath: 'servers')),
        isEmpty,
      );
      expect(
        await templateMaster(env, const QueryTemplateDef(masterUrl: 'https://list.example/servers.json', masterPath: 'servers')),
        const [Endpoint('198.51.100.1', 27015)],
      );

      final customCat = Catalog.build(MapCatalogFiles(const {
        'games/index.yml': 'files:\n  - test.yml\n',
        'games/test.yml':
            'master-lists:\n  w3dhub:\n    - "https://127.0.0.1/api"\n  crymp:\n    - "https://user:pw@crymp.example/api"\n',
      }, const {}));
      expect(customCat.masterLists['w3dhub'], isNotEmpty);
      expect(customCat.masterLists['crymp'], isNotEmpty);
      final net2 = FakeNetwork(clock);
      final env2 = QueryEnv(catalog: customCat, net: net2, clock: clock);
      final w3dRes = await w3dMaster(env2, const GameDef(key: 'ren', name: 'Renegade', family: 'gs1'), 'w3d:ren');
      final cryRes = await crympMaster(env2, const GameDef(key: 'crysis', name: 'Crysis', family: 'gs3'), 'crymp:');
      expect(w3dRes.rows, isEmpty);
      expect(cryRes.rows, isEmpty);
      expect(net2.asked, isEmpty);
    });

    test('BanList rolls back unban when allow-list write fails', () {
      final now = DateTime.utc(2026, 12, 22, 12, 0);
      final failingStore = _FailingWriteStore({
        'banlist.tsv': '$banListV3Version\ncounterstrike16\t8.8.4.60\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tev\n',
      });
      final failBans = BanList(failingStore, now: () => now);
      expect(failBans.isBanned('8.8.4.60', 27015, game: 'counterstrike16'), isTrue);
      expect(failBans.unban('8.8.4.60', 27015, game: 'counterstrike16'), isFalse);
      expect(failBans.isBanned('8.8.4.60', 27015, game: 'counterstrike16'), isTrue);
    });

    test('Layer 2 does not hide a legitimate infoOnly server on a non-clone multi-server host', () {
      final hostServers = <FakeItem>[
        for (var i = 0; i < 5; i++)
          FakeItem('198.51.100.80', 28960 + i, 'Community Box #${i + 1}', 12 + i, 32, 0, false, false,
              answered: true, map: 'mp_crash', infoOnly: false),
        const FakeItem('198.51.100.80', 28965, 'Community Box #6 Hardcore', 7, 32, 0, false, false,
            answered: true, map: 'mp_crash', infoOnly: true),
      ];
      expect(judgeFakes(hostServers, gameKey: 'cod4'), everyElement(isNull));
    });
  });
}

// Master reader edges the goldens left open (mutation checks: these mutations survived).
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

List<int> _ep(String ip, int port) => [...ip.split('.').map(int.parse), port >> 8, port & 255];

void main() {
  test('03 rule 7: only 0.0.0.0:0 ends a Valve page; 0.0.0.0 with a port is an entry and the page goes on', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('127.0.0.1', 27010).onPrefix(const [0x31, 0xFF], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, ..._ep('1.1.1.1', 27015), ..._ep('0.0.0.0', 27015), ..._ep('2.2.2.2', 27015)]
    ]);
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    late List<Endpoint> got;
    await clock.run(() async => got = await valveList(env, '127.0.0.1', 27010, r'\gamedir\cstrike'), limitMs: 60000);
    expect(got.map((e) => '$e'), containsAll(['1.1.1.1:27015', '2.2.2.2:27015']));
  });

  test('03 rule 13a: a hex entry with port 0 is no server', () {
    final res = <Endpoint>[];
    final p = [0xFF, 0xFF, 0xFF, 0xFF, ...'getserversResponse '.codeUnits, ...r'\010203040000\6de43d836d38\EOT'.codeUnits];
    dpmasterTake(p, res);
    expect(res.map((e) => '$e'), ['109.228.61.131:27960']);
  });

  test('03 rule 7: a community entry on 27010 only is not asked with an appid filter; its gamedir port otherwise', () {
    expect(valvePortFor('hl1master.example/27010', r'\appid\10'), isNull);
    expect(valvePortFor('hl1master.example/27010', r'\gamedir\cstrike'), 27010);
    expect(valvePortFor('hl1master.example/27011+27012', r'\appid\10'), 27012);
    expect(valvePortFor('hl1master.example', r'\gamedir\cstrike'), 27011);
  });

  test('03 rule 7: the HTTPS list of a big gamedir page keeps only real ports', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.udpServer('127.0.0.1', 27010).onPrefix(const [0x31, 0xFF], [
      [0xFF, 0xFF, 0xFF, 0xFF, 0x66, 0x0A, for (var i = 0; i < 200; i++) ..._ep('10.1.${i ~/ 250}.${i % 250 + 1}', 27015)]
    ]);
    net.webAll = (url, h) => HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode([
          {'address': '3.3.3.3:0'},
          {'address': '4.4.4.4:27015'},
          {'address': '5.5.5.5:70000'},
        ]))));
    final env = QueryEnv(catalog: shippedCatalog(), net: net, clock: clock);
    late List<Endpoint> got;
    await clock.run(() async => got = await valveList(env, '127.0.0.1', 27010, r'\gamedir\cstrike'), limitMs: 60000);
    final s = got.map((e) => '$e').toSet();
    expect(s, contains('4.4.4.4:27015'));
    expect(s.where((x) => x.startsWith('3.3.3.3') || x.startsWith('5.5.5.5')), isEmpty);
  });

  test('plutoniumMaster enriches bare UDP protocol version from JSON and deduplicates by queryPort', () async {
    final cat = shippedCatalog();
    final mw3 = cat.byKey('callofduty_mw3')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock, replyDelayMs: 10);
    net.web[plutoniumUrl] = (_, _) => HttpAnswer(
          200,
          Uint8List.fromList(utf8.encode(jsonEncode([
            {
              'game': 'iw5mp',
              'ip': '38.54.104.30',
              'port': 27016,
              'hostname': 'MW3 Server',
              'map': 'mp_alpha',
              'gametype': 'dom',
              'players': const <Object?>[],
              'maxplayers': 18,
              'bots': 0,
              'revision': 5417,
            },
          ]))),
        );
    final q3InfoReq = concatBytes([const [0xFF, 0xFF, 0xFF, 0xFF], latin1Bytes('getinfo xxx')]);
    net.udpServer('38.54.104.30', 27016).on(q3InfoReq, [
      concatBytes([
        const [0xFF, 0xFF, 0xFF, 0xFF],
        latin1Bytes('infoResponse\n\\hostname\\MW3 Server\\mapname\\mp_alpha\\clients\\4\\sv_maxclients\\18\\gametype\\dom\\protocol\\20604\\hostport\\27017'),
      ]),
    ]);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final streamed = <ServerRecord>[];
    final res = await clock.run(
      () => plutoniumMaster(env, mw3, 'plutonium:iw5mp', MasterRun(found: streamed.add)),
    );
    expect(res.rows.length, 1);
    expect(res.rows.single.version, 'r5417 (P20604)');
    expect(res.rows.single.mode, 'Domination');
    expect(streamed.single.version, 'r5417 (P20604)');
  });

  test('mta05Master skips overflowing port + 123, deduplicates silent entries, and respects run.limit', () async {
    final cat = shippedCatalog();
    final mta = cat.byKey('multitheftauto')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    const html = '<table>'
        '<tr><td></td><td>Valid</td><td>8.8.4.4:2003</td><td>DM</td><td>1 / 16</td></tr>'
        '<tr><td></td><td>Valid Dup</td><td>8.8.4.4:2003</td><td>DM</td><td>1 / 16</td></tr>'
        '<tr><td></td><td>Overflow</td><td>8.8.4.5:65500</td><td>DM</td><td>1 / 16</td></tr>'
        '<tr><td></td><td>Second</td><td>8.8.4.6:2003</td><td>DM</td><td>2 / 16</td></tr>'
        '</table>';
    net.web['https://master.retro-core.de/'] = (_, _) => HttpAnswer(200, Uint8List.fromList(utf8.encode(html)));
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final res = await clock.run(() => mta05Master(env, mta, 'mta05:master.retro-core.de'));
    expect(res.rows.length, 2);
    expect((res.rows.first.host, res.rows.first.port, res.rows.first.queryPort), ('8.8.4.4', 2003, 2126));
    final limited = await clock.run(() => mta05Master(env, mta, 'mta05:master.retro-core.de', const MasterRun(limit: 1)));
    expect(limited.rows.length, 1);
  });

  test('parseMtaList rejects private IPv4 and mtaMaster streams game port with +123 queryPort', () async {
    List<int> mtaRec(List<int> ip, int port, String name) {
      final nb = utf8.encode(name);
      final vb = utf8.encode('1.6');
      final body = [
        ip[3], ip[2], ip[1], ip[0],
        (port >> 8) & 0xFF, port & 0xFF,
        0, 5, 0, 32,
        nb.length, ...nb,
        vb.length, ...vb,
        0,
      ];
      final len = 6 + body.length;
      return [0, 0, 0, 0, (len >> 8) & 0xFF, len & 0xFF, ...body];
    }

    final bin = Uint8List.fromList([
      0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0,
      ...mtaRec([192, 168, 1, 5], 22003, 'LAN Server'),
      ...mtaRec([8, 8, 4, 9], 22003, 'Public MTA'),
    ]);
    final parsed = parseMtaList(bin);
    expect(parsed.length, 1);
    expect(parsed.single.host, '8.8.4.9');

    final cat = shippedCatalog();
    final mta = cat.byKey('multitheftauto')!;
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.web['https://master.mtasa.com/ase/mta/?v=1.6'] = (_, _) => HttpAnswer(200, bin);
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final listed = <ServerRecord>[];
    await clock.run(() => mtaMaster(env, mta, 'mta:master.mtasa.com/ase/mta/?v=1.6', MasterRun(listed: listed.addAll)));
    expect(listed.length, 1);
    expect((listed.single.host, listed.single.port, listed.single.queryPort), ('8.8.4.9', 22003, 22126));
  });
}

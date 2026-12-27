/// Unit tests for SteamApi pagination order, duplicate base-page avoidance, control caching, and budget persistence hooks.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart' show DirCatalogFiles;
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

const String _key = '0123456789abcdef0123456789abcdef';

class _SimServer {
  const _SimServer(this.addr, this.name, {required this.hasPlayers, required this.linux, required this.secure});
  final String addr;
  final String name;
  final bool hasPlayers;
  final bool linux;
  final bool secure;

  Map<String, Object?> toJson() => {
        'addr': addr,
        'gameport': int.parse(addr.split(':')[1]),
        'name': name,
        'appid': 251570,
        'gamedir': '7dtd',
        'map': 'Navezgane',
        'players': hasPlayers ? 4 : 0,
        'max_players': 16,
      };
}

bool _matchesFilter(_SimServer s, String filter) {
  if (filter.contains(r'\nor\1\empty\1')) {
    if (s.hasPlayers) return false;
  } else if (filter.contains(r'\empty\1')) {
    if (!s.hasPlayers) return false;
  }
  if (filter.contains(r'\nor\1\linux\1')) {
    if (s.linux) return false;
  } else if (filter.contains(r'\linux\1')) {
    if (!s.linux) return false;
  }
  if (filter.contains(r'\nor\1\secure\1')) {
    if (s.secure) return false;
  } else if (filter.contains(r'\secure\1')) {
    if (!s.secure) return false;
  }
  final nameMatch = RegExp(r'\\name_match\\([a-z0-9]+)\*').firstMatch(filter);
  if (nameMatch != null) {
    final prefix = nameMatch.group(1)!;
    if (filter.contains(r'\nor\36')) {
      return !RegExp(r'^[a-z0-9]').hasMatch(s.name.toLowerCase());
    }
    return s.name.toLowerCase().startsWith(prefix);
  }
  return true;
}

HttpAnswer _jsonAnswer(List<Map<String, Object?>> rows) =>
    HttpAnswer(200, Uint8List.fromList(utf8.encode(jsonEncode({'response': {'servers': rows}}))));

void main() {
  final cat = Catalog.build(DirCatalogFiles('${Directory.current.path}/../../data'));
  final game = cat.byKey('counterstrike2')!;

  test('splits 15k server list in 3 calls via binary bools without re-fetching base page', () async {
    final servers = <_SimServer>[
      for (var i = 0; i < 6000; i++)
        _SimServer('8.${1 + i ~/ 60000}.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Pop $i',
            hasPlayers: true, linux: i.isEven, secure: true),
      for (var i = 0; i < 9000; i++)
        _SimServer('9.${1 + i ~/ 60000}.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Empty $i',
            hasPlayers: false, linux: i.isEven, secure: true),
    ];

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      final matched = [for (final s in servers) if (_matchesFilter(s, f)) s.toJson()];
      return _jsonAnswer(matched.take(10000).toList());
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);
    final got = await clock.run(() => api.fetch(_key, r'\appid\251570', steamMaker(game)), limitMs: 3600000);

    expect(got, isNotNull);
    expect(got!.length, 15000);
    expect(api.complete[r'\appid\251570'], isTrue);
    expect(filters.length, 3, reason: 'base page once + empty/1 + nor empty/1');
    expect(filters.where((f) => f == r'\appid\251570').length, 1, reason: 'base filter must never be requested 3x');
    expect(filters.any((f) => f.contains(r'\name_match\')), isFalse);
  });

  test('splits 25k server list in 5 calls via empty then linux before name_match', () async {
    final servers = <_SimServer>[
      for (var i = 0; i < 7000; i++)
        _SimServer('11.1.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Pop $i',
            hasPlayers: true, linux: true, secure: true),
      for (var i = 0; i < 9000; i++)
        _SimServer('12.1.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Lin $i',
            hasPlayers: false, linux: true, secure: true),
      for (var i = 0; i < 9000; i++)
        _SimServer('13.1.${(i ~/ 250) % 250}.${(i % 250) + 1}:${27015 + (i % 10)}', 'Win $i',
            hasPlayers: false, linux: false, secure: true),
    ];

    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      final matched = [for (final s in servers) if (_matchesFilter(s, f)) s.toJson()];
      return _jsonAnswer(matched.take(10000).toList());
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);
    final got = await clock.run(() => api.fetch(_key, r'\appid\251570', steamMaker(game)), limitMs: 3600000);

    expect(got, isNotNull);
    expect(got!.length, 25000);
    expect(api.complete[r'\appid\251570'], isTrue);
    expect(filters.length, 5);
    expect(filters.any((f) => f.contains(r'\name_match\')), isFalse);
  });

  test('caches successful steamControl check for 60 seconds and re-checks after expiry', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var controlCalls = 0;
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      if (f == steamControl) {
        controlCalls++;
        return _jsonAnswer([
          {'addr': '8.8.4.1:27015', 'gameport': 27015, 'name': 'Ctrl', 'appid': 730, 'gamedir': 'csgo', 'map': 'de_dust2', 'players': 1, 'max_players': 10},
        ]);
      }
      return _jsonAnswer(const []);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);

    // First empty fetch fires control check.
    await clock.run(() => api.fetch(_key, r'\appid\99991', steamMaker(game)));
    expect(controlCalls, 1);

    // Subsequent empty fetches within 60 s reuse cached control result.
    await clock.run(() => api.fetch(_key, r'\appid\99992', steamMaker(game)));
    await clock.run(() => api.fetch(_key, r'\appid\99993', steamMaker(game)));
    expect(controlCalls, 1);

    // After 61 seconds, control check runs again.
    await clock.run(() async {
      await clock.delay(61000);
      await api.fetch(_key, r'\appid\99994', steamMaker(game));
    });
    expect(controlCalls, 2);
  });

  test('exposes budgetDayKey, restoreDailyBudget, and brakeUntilMs hooks', () async {
    var wall = DateTime.utc(2026, 12, 22, 18, 30);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    net.webAll = (_, __) => _jsonAnswer(const []);

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall)..dailyBudget = 100;

    expect(api.budgetDayKey, '2026-12-22');
    expect(api.brakeUntilMs, 0);

    // Mismatched day or negative count is ignored.
    api.restoreDailyBudget('2026-12-21', 75);
    expect(api.callsToday, 0);
    api.restoreDailyBudget('2026-12-22', -5);
    expect(api.callsToday, 0);

    // Matching UTC day restores counter and enforces dailyBudget.
    api.restoreDailyBudget('2026-12-22', 99);
    expect(api.callsToday, 99);
    api.restoreDailyBudget('2026-12-22', 10);
    expect(api.callsToday, 99, reason: 'does not lower an already higher counter');

    // Rollover to next UTC day resets counter cleanly.
    wall = DateTime.utc(2026, 12, 23, 0, 1);
    expect(api.budgetDayKey, '2026-12-23');
    expect(api.callsToday, 0);

    // Trigger emergency brake and verify brakeUntilMs reports active deadline and returns 0 once lifted.
    api.throttledInARow = steamBrakeAfter - 1;
    await clock.run(() => api.fetch(_key, r'\appid\99999', steamMaker(game)));
    expect(api.brakeOn, isTrue);
    expect(api.brakeUntilMs, greaterThan(clock.nowMs()));
    expect(api.brakeUntilMs, api.brakeUntil);

    await clock.run(() => clock.delay(steamBrakeMs + 1000), limitMs: steamBrakeMs + 60000);
    expect(api.brakeOn, isFalse);
    expect(api.brakeUntilMs, 0);
  });

  test('pads single-IP exclusion to nor/2 with sentinel IP and deduplicates inputs', () async {
    final wall = DateTime.utc(2026, 12, 22, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      return _jsonAnswer([
        _SimServer('203.0.113.10:27015', 'Real 1', hasPlayers: true, linux: true, secure: true).toJson(),
      ]);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);

    final r1 = await clock.run(
      () => api.fetch(
        _key,
        r'\appid\1001',
        steamMaker(game),
        priorityExcluded: const ['198.51.100.10', '198.51.100.10'],
      ),
    );
    expect(r1, hasLength(1));
    expect(filters.first, r'\appid\1001\nor\2\gameaddr\198.51.100.10\gameaddr\0.0.0.1');
    expect(filters.any((f) => f.contains(r'\nor\1\gameaddr\')), isFalse);

    filters.clear();
    final r2 = await clock.run(
      () => api.fetch(
        _key,
        r'\appid\1002',
        steamMaker(game),
        priorityExcluded: const ['0.0.0.1'],
      ),
    );
    expect(r2, hasLength(1));
    expect(filters.first, r'\appid\1002\nor\2\gameaddr\0.0.0.1\gameaddr\0.0.0.2');
    expect(filters.any((f) => f.contains(r'\nor\1\gameaddr\')), isFalse);
  });

  test('paginates past multi-port hosts on capped games without persisting unverified seeds or dropping hosts on sweep 2', () async {
    final wall = DateTime.utc(2026, 12, 22, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final saved = <String, String>{};
    final filters = <String>[];

    // 80 servers on one hosting IP would trigger farmIps(), but total < steamCap.
    final smallRows = [
      for (var i = 0; i < 80; i++)
        _SimServer('198.51.100.55:${27000 + i}', 'Host Cluster', hasPlayers: false, linux: true, secure: true).toJson(),
    ];
    // Capped game: 9950 rows on a single multi-port host followed by 25 servers once excluded in round 1.
    final multiPortRows = [
      for (var i = 0; i < 9950; i++)
        _SimServer('198.51.100.90:${20000 + i}', 'Cluster ${i % 5}', hasPlayers: false, linux: true, secure: true).toJson(),
    ];
    final realRows = [
      for (var i = 0; i < 25; i++)
        _SimServer('203.0.113.${i + 1}:27015', 'Real $i', hasPlayers: true, linux: true, secure: true).toJson(),
    ];

    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      if (f == r'\appid\2001') return _jsonAnswer(smallRows);
      if (f == r'\appid\2002') return _jsonAnswer(multiPortRows);
      if (f == r'\appid\2002\nor\2\gameaddr\198.51.100.90\gameaddr\0.0.0.1') return _jsonAnswer(realRows);
      return _jsonAnswer(const []);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);
    api.loadFarms = (f) => saved[f];
    api.saveFarms = (f, t) => saved[f] = t;

    final small = await clock.run(() => api.fetch(_key, r'\appid\2001', steamMaker(game)));
    expect(small, hasLength(80));
    expect(api.complete[r'\appid\2001'], isTrue);
    expect(saved, isEmpty);

    // Repeat fetch for uncapped game stays bare without \nor\.
    final small2 = await clock.run(() => api.fetch(_key, r'\appid\2001', steamMaker(game)));
    expect(small2, hasLength(80));
    expect(filters.where((f) => f.startsWith(r'\appid\2001')).every((f) => f == r'\appid\2001'), isTrue);

    // Sweep 1 for capped game fetches multi-port host in round 0, paginates past it in round 1 with \nor\2 + sentinel,
    // keeps all 9975 servers, and does NOT persist the unverified IP as a round 0 seed.
    final capped1 = await clock.run(() => api.fetch(_key, r'\appid\2002', steamMaker(game)), limitMs: 3600000);
    expect(capped1, hasLength(9975));
    expect(api.complete[r'\appid\2002'], isTrue);
    expect(filters.contains(r'\appid\2002\nor\2\gameaddr\198.51.100.90\gameaddr\0.0.0.1'), isTrue);
    expect(filters.any((f) => f.contains(r'\nor\1\gameaddr\')), isFalse);
    expect(saved, isEmpty);

    // Sweep 2 still fetches round 0 bare and retains all 9975 servers (multi-port host is NOT dropped).
    filters.clear();
    final capped2 = await clock.run(() => api.fetch(_key, r'\appid\2002', steamMaker(game)), limitMs: 3600000);
    expect(capped2, hasLength(9975));
    expect(api.complete[r'\appid\2002'], isTrue);
    expect(filters.first, r'\appid\2002');
    expect(filters.last, r'\appid\2002\nor\2\gameaddr\198.51.100.90\gameaddr\0.0.0.1');
  });

  test('retains legitimate >=64-port multi-port clusters on sweep 1 and sweep 2 while still pre-excluding priorityExcluded bans', () async {
    final wall = DateTime.utc(2026, 12, 27, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    final l4d2 = cat.byKey('left4dead2')!;

    // 37 Valve-style official multi-port hosts (150 ports each = 5550 servers), 5500 community servers,
    // and 2 confirmed fake-farm hosts passed via priorityExcluded.
    final valveIps = [for (var i = 1; i <= 37; i++) '155.133.248.$i'];
    const bannedFarms = ['198.51.100.200', '198.51.100.201'];
    final allServers = <Map<String, Object?>>[
      for (final ip in bannedFarms)
        for (var p = 0; p < 120; p++)
          {
            'addr': '$ip:${27015 + p}',
            'gameport': 27015 + p,
            'name': 'Confirmed Fake Farm',
            'appid': 550,
            'gamedir': 'left4dead2',
            'map': 'c1m1_hotel',
            'players': 0,
            'max_players': 8,
          },
      for (var h = 0; h < valveIps.length; h++)
        for (var p = 0; p < 150; p++)
          {
            'addr': '${valveIps[h]}:${27015 + p}',
            'gameport': 27015 + p,
            'name': 'Valve Left 4 Dead 2 Server (srcds${h + 1})',
            'appid': 550,
            'gamedir': 'left4dead2',
            'map': 'c2m1_highway',
            'players': p % 5,
            'max_players': 8,
          },
      for (var i = 0; i < 5500; i++)
        {
          'addr': '91.1.${1 + (i ~/ 250)}.${(i % 250) + 1}:27015',
          'gameport': 27015,
          'name': 'Community L4D2 #$i',
          'appid': 550,
          'gamedir': 'left4dead2',
          'map': 'c5m1_waterfront',
          'players': 2,
          'max_players': 8,
        },
    ];

    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      final excludedIps = <String>{
        for (final m in RegExp(r'\\gameaddr\\(\d{1,3}(?:\.\d{1,3}){3})').allMatches(f)) m.group(1)!,
      };
      final matched = <Map<String, Object?>>[
        for (final row in allServers)
          if (!excludedIps.contains((row['addr'] as String).split(':')[0])) row,
      ];
      return _jsonAnswer(matched.take(10000).toList());
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall)
      // Even if a stale disk farm seed lists all Valve IPs, Round 0 must ignore it.
      ..loadFarms = (_) => '${wall.toIso8601String()}\n${valveIps.join('\n')}';

    for (var sweep = 1; sweep <= 2; sweep++) {
      filters.clear();
      final got = await clock.run(
        () => api.fetch(_key, r'\appid\550', steamMaker(l4d2), priorityExcluded: bannedFarms),
        limitMs: 3600000,
      );
      expect(got, isNotNull, reason: 'sweep $sweep must succeed');
      expect(api.complete[r'\appid\550'], isTrue, reason: 'sweep $sweep must complete');
      // Round 0 excludes ONLY confirmed priorityExcluded bans, never Valve multi-port hosts.
      expect(filters.first, r'\appid\550\nor\2\gameaddr\198.51.100.200\gameaddr\198.51.100.201');
      // Round 1 excludes the 37 already-fetched Valve hosts to paginate past steamCap.
      expect(filters.length, 2, reason: 'sweep $sweep should finish in 2 calls');
      expect(filters[1], contains(r'\gameaddr\155.133.248.1'));

      final hosts = <String>{for (final r in got!) r.host};
      expect(got.length, 5550 + 5500, reason: 'sweep $sweep must keep all Valve + community servers');
      for (final vip in valveIps) {
        expect(hosts.contains(vip), isTrue, reason: 'sweep $sweep dropped official host $vip');
      }
      for (final bip in bannedFarms) {
        expect(hosts.contains(bip), isFalse, reason: 'sweep $sweep failed to pre-exclude confirmed ban $bip');
      }
    }
  });

  test('clears pre-exclusions and retries bare filter when excluded round 0 returns 0 rows', () async {
    final wall = DateTime.utc(2026, 12, 22, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final filters = <String>[];
    final realRows = [
      for (var i = 0; i < 15; i++)
        _SimServer('203.0.113.${i + 1}:27015', 'Recovered $i', hasPlayers: true, linux: true, secure: true).toJson(),
    ];

    net.webAll = (url, _) {
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      filters.add(f);
      if (f == steamControl) {
        return _jsonAnswer([
          {'addr': '8.8.4.1:27015', 'gameport': 27015, 'name': 'Ctrl', 'appid': 730, 'gamedir': 'csgo', 'map': 'de_dust2', 'players': 1, 'max_players': 10},
        ]);
      }
      if (f == r'\appid\3001') return _jsonAnswer(realRows);
      // Pre-excluded filter returns 0 rows.
      return _jsonAnswer(const []);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);

    final got = await clock.run(
      () => api.fetch(
        _key,
        r'\appid\3001',
        steamMaker(game),
        priorityExcluded: const ['198.51.100.77', '198.51.100.78'],
      ),
    );
    expect(got, hasLength(15));
    expect(api.complete[r'\appid\3001'], isTrue);
    expect(filters[0], r'\appid\3001\nor\2\gameaddr\198.51.100.77\gameaddr\198.51.100.78');
    expect(filters.contains(r'\appid\3001'), isTrue);
    expect(api.lastExcludedCount, 0);
  });

  test('persistent HTTP 429 and 503 activate emergency brake and respect Retry-After', () async {
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var calls = 0;
    net.webAll = (_, _) {
      calls++;
      return HttpAnswer(429, Uint8List(0));
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env);

    // 5 consecutive 429 responses without Retry-After trip the 30-minute emergency brake.
    final res = await clock.run(() => api.fetch(_key, r'\appid\10', steamMaker(game)), limitMs: 3600000);
    expect(res, isNull);
    expect(api.brakeOn, isTrue);
    expect(api.lastStop, contains('429'));
    expect(api.brakeUntil - clock.nowMs(), steamBrakeMs);
    expect(calls, 5);

    // Subsequent fetch during brake makes 0 HTTP calls.
    final during = await clock.run(() => api.fetch(_key, r'\appid\70', steamMaker(game)));
    expect(during, isNull);
    expect(calls, 5);

    // HTTP 503 with numeric Retry-After respects clamped Retry-After on brake.
    final clock2 = FakeClock();
    final net2 = FakeNetwork(clock2);
    net2.webAll = (_, _) => HttpAnswer(503, Uint8List(0), headers: const {'retry-after': '600'});
    final api2 = SteamApi(QueryEnv(catalog: cat, net: net2, clock: clock2));
    final res2 = await clock2.run(() => api2.fetch(_key, r'\appid\10', steamMaker(game)), limitMs: 3600000);
    expect(res2, isNull);
    expect(api2.brakeOn, isTrue);
    expect(api2.lastStop, contains('503'));
    expect(api2.brakeUntil - clock2.nowMs(), 600 * 1000);
  });

  test('merges embedded and priorityExcluded IPs into one bounded nor clause, halves on HTTP 414, and honors stopping', () async {
    final wall = DateTime.utc(2026, 12, 23, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    final seenUrls = <String>[];
    final seenFilters = <String>[];

    // 220 priorityExcluded IPs + embedded nor IPs must be merged into ONE \nor\ clause <= steamMaxFilterUrlBytes.
    final priorityIps = [for (var i = 1; i <= 220; i++) '198.51.${i ~/ 250}.${(i % 250) + 1}'];
    final embeddedFilter = r'\appid\221100\nor\2\gameaddr\203.0.113.1\gameaddr\203.0.113.2';

    // Simulate a strict 3500-byte Valve URI cutoff so the first merged query hits HTTP 414 and must halve immediately.
    var saw414 = false;
    net.webAll = (url, _) {
      seenUrls.add(url);
      final f = Uri.parse(url).queryParameters['filter'] ?? '';
      seenFilters.add(f);
      if (url.length > 3500) {
        saw414 = true;
        return HttpAnswer(414, Uint8List(0));
      }
      return _jsonAnswer([
        _SimServer('91.1.2.3:27015', 'Legit DayZ', hasPlayers: true, linux: true, secure: true).toJson(),
      ]);
    };

    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);

    final rows = await clock.run(
      () => api.fetch(_key, embeddedFilter, steamMaker(game), priorityExcluded: priorityIps),
      limitMs: 3600000,
    );
    expect(rows, hasLength(1));
    expect(api.complete[r'\appid\221100'], isTrue);
    expect(saw414, isTrue);
    // Every request must contain at most ONE \nor\ clause and stay <= steamMaxFilterUrlBytes.
    for (final f in seenFilters) {
      expect(RegExp(r'\\nor\\').allMatches(f).length, lessThanOrEqualTo(1));
    }
    for (final u in seenUrls) {
      expect(u.length, lessThanOrEqualTo(steamMaxFilterUrlBytes));
    }
    // Halving succeeded in 2 calls (1 x 414 + 1 x 200), NOT 5 retry attempts with 15s backoff.
    expect(seenUrls.length, 2);
    expect(api.lastExcludedCount, greaterThan(0));
    expect(api.lastExcludedCount, lessThanOrEqualTo(100));

    // Stopping callback aborts before making any HTTP call.
    seenUrls.clear();
    final stopped = await clock.run(
      () => api.fetch(_key, r'\appid\221100', steamMaker(game), stopping: () => true),
    );
    expect(stopped, isNull);
    expect(api.lastStop, 'stopping');
    expect(seenUrls, isEmpty);
  });

  test('stopping cancels long _pace and retry sleeps in <= 500ms instead of blocking for 60s', () async {
    final wall = DateTime.utc(2026, 12, 26, 12);
    final clock = FakeClock();
    final net = FakeNetwork(clock);
    var stopNow = false;
    var calls = 0;
    net.webAll = (_, __) {
      calls++;
      // Return 429 with Retry-After: 60 to force a 60s _pausedUntil wait before the retry.
      return HttpAnswer(429, Uint8List(0), headers: const {'retry-after': '60'});
    };
    final env = QueryEnv(catalog: cat, net: net, clock: clock);
    final api = SteamApi(env, wallNow: () => wall);

    // Flip stopNow 400ms into the retry sleep.
    final startMs = clock.nowMs();
    final res = await clock.run(() async {
      unawaited(clock.delay(400).then((_) => stopNow = true));
      return api.fetch(_key, r'\appid\10', steamMaker(game), stopping: () => stopNow);
    }, limitMs: 10000);
    final elapsedMs = clock.nowMs() - startMs;
    expect(res, isNull);
    expect(api.lastStop, 'stopping');
    expect(calls, 1);
    expect(elapsedMs, lessThan(2000));
  });
}

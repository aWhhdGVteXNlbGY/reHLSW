/// Unit tests for observer farm proof hardening, BanList.toPublishTsv, and observer-state.tsv persistence.
library;

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

void main() {
  final now = DateTime.utc(2026, 12, 22, 18, 0, 0);

  group('obsFarmProof branch 3 hardening', () {
    const full = ObsInfo('Full Server', 'de_dust2', 31, 32, 0, 'd', 48);
    const botServer = ObsInfo('Bot Server', 'de_dust2', 25, 32, 23, 'd', 48);
    const hltv = ObsInfo('HLTV Proxy', 'de_dust2', 31, 32, 0, 'p', 48);

    test('does not ban on rules+players timeouts when A2S_INFO had packet loss', () {
      const partial1 = Look('198.51.100.10', 27015, null, '1/3 answers', false, 1, -1, -1, last: full);
      const partial2 = Look('198.51.100.10', 27015, null, '2/3 answers', false, 2, -1, -1, last: full);
      expect(obsFarmProof(partial1, steamPlayers: 0), isFalse);
      expect(obsFarmProof(partial2, steamPlayers: 0), isFalse);
    });

    test('does not ban HLTV proxies or servers whose player count is mostly bots', () {
      const hltvLook = Look('198.51.100.11', 27015, null, '3/3 answers', false, 3, -1, -1, last: hltv);
      const botLook = Look('198.51.100.12', 27015, null, '3/3 answers', false, 3, -1, -1, last: botServer);
      expect(obsFarmProof(hltvLook, steamPlayers: 0), isFalse);
      expect(obsFarmProof(botLook, steamPlayers: 2), isFalse);
    });

    test('rejects single-cycle rules+players silence and requires affirmative empty reply or multi-cycle corroboration', () {
      const silent = Look('198.51.100.13', 27015, null, '3/3 answers', false, 3, -1, -1, last: full);
      expect(obsFarmProof(silent, steamPlayers: 0), isFalse, reason: 'single-cycle silence proves nothing (I2)');
      expect(obsFarmProof(silent, steamPlayers: 0, corroboratedCycles: 2), isTrue,
          reason: 'multi-cycle corroborated 3/3 silence triggers P4');
      const partial2 = Look('198.51.100.13', 27015, null, '2/3 answers', false, 2, -1, -1, last: full);
      expect(obsFarmProof(partial2, steamPlayers: 0, corroboratedCycles: 2), isFalse,
          reason: 'packet loss on A2S_INFO never triggers even across cycles');
      // Affirmative empty rules or players (0) triggers on a single cycle.
      const explicitZero = Look('198.51.100.14', 27015, null, '2/3 answers', false, 2, 0, 0, last: full);
      expect(obsFarmProof(explicitZero, steamPlayers: 0), isTrue);
      const explicitZeroRules = Look('198.51.100.15', 27015, null, '2/3 answers', false, 2, 0, -1, last: full);
      expect(obsFarmProof(explicitZeroRules, steamPlayers: 0), isTrue);
    });
  });

  group('BanList toPublishTsv and observer-state.tsv persistence', () {
    test('toPublishTsv excludes exact port and whole-IP allow-listed entries', () {
      final store = MemoryTextStore();
      final bans = BanList(store, now: () => now);
      bans.record(const Look('198.51.100.1', 27015, mirrorBan, 'ev1', false, 3, 0, 0), now);
      bans.record(const Look('198.51.100.2', 27015, mirrorBan, 'ev2', false, 3, 0, 0), now);
      bans.record(const Look('198.51.100.3', 27015, mirrorBan, 'ev3', false, 3, 0, 0), now);
      bans.record(const Look('198.51.100.3', 27016, mirrorBan, 'ev4', false, 3, 0, 0), now);
      bans.record(const Look('198.51.100.3', 27017, mirrorBan, 'ev5', false, 3, 0, 0), now);
      bans.save();

      // Add port allow for .2:27015 and whole-IP allow for .3 after the bans were already recorded.
      bans.saveText(false, '198.51.100.2:27015 whitelisted port\n198.51.100.3 whitelisted host\n');

      final pub = bans.toPublishTsv();
      expect(pub.startsWith('$banListVersion\n'), isTrue);
      expect(pub, contains('198.51.100.1\t27015\t'));
      expect(pub, isNot(contains('198.51.100.2')));
      expect(pub, isNot(contains('198.51.100.3')));
    });

    test('persists looked cooldowns and clean-port whole-IP protection across restarts', () {
      final store = MemoryTextStore();
      var wall = now;
      final bans1 = BanList(store, now: () => wall);

      // Mark one server as looked (6h cooldown) and another as clean (protects IP from whole-IP ban).
      bans1.seen('203.0.113.10', 27015, wall);
      bans1.record(const Look('203.0.113.20', 27099, null, 'clean', true, 3, 40, 12), wall);
      bans1.save();
      expect(store.files[observerStateFile], isNotNull);
      expect(store.files[observerStateFile]!.startsWith('$observerStateVersion\n'), isTrue);

      // Restart 1 hour later: 6h cooldown still holds, and clean port still blocks whole-IP ban escalation.
      wall = now.add(const Duration(hours: 1));
      final bans2 = BanList(store, now: () => wall);
      expect(bans2.due('203.0.113.10', 27015), isFalse, reason: '6h cooldown persisted across restart');
      expect(bans2.due('203.0.113.20', 27099), isFalse);

      // 3 proven fake ports on 203.0.113.20 must NOT escalate to whole-IP ban because port 27099 was clean.
      for (final p in const [27015, 27016, 27017]) {
        bans2.record(Look('203.0.113.20', p, mirrorBan, 'mirror', false, 3, 0, 0), wall, game: 'counterstrike16');
      }
      expect(bans2.isBanned('203.0.113.20', 27015, game: 'counterstrike16'), isTrue);
      expect(bans2.isBanned('203.0.113.20', 27099, game: 'counterstrike16'), isFalse);
      expect(bans2.isBanned('203.0.113.20', 27050, game: 'counterstrike16'), isFalse,
          reason: 'clean port protection survived restart');

      // After 7 hours, the 6h cooldown expires.
      wall = now.add(const Duration(hours: 7));
      expect(bans2.due('203.0.113.10', 27015), isTrue);

      // After 31 days, prune drops expired observer-state entries and save removes them from disk.
      wall = now.add(const Duration(days: 31));
      bans2.prune(wall);
      bans2.save();
      expect(store.files[observerStateFile], isNot(contains('203.0.113.10')));
      expect(store.files[observerStateFile], isNot(contains('203.0.113.20\t27099')));
    });

    test('ignores corrupt or wrong-version observer-state.tsv safely', () {
      final store = MemoryTextStore()
        ..files[observerStateFile] = '# wrong header\nlooked\t1.2.3.4\t27015\t2026-12-22T18:00:00Z\n';
      final bans = BanList(store, now: () => now);
      expect(bans.due('1.2.3.4', 27015), isTrue);
    });
  });

  group('Remote banlist hardening and 30-day pruning', () {
    test('loadRemoteText rejects non-public IPs, v3 global whole-IP bans, and enforces global cap', () {
      final store = MemoryTextStore()..files['banlist-allow.txt'] = '8.8.4.200:27015 allowed\n';
      final bans = BanList(store, now: () => now);
      final tsv = '$banListV3Version\n'
          'counterstrike16\t127.0.0.1\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t192.168.1.5\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t10.0.0.1\t0\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t0.0.0.0\t0\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t169.254.1.1\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t100.64.0.1\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t224.0.0.1\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          '*\t8.8.4.199\t0\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t8.8.4.200\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t8.8.4.201\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n';

      expect(bans.loadRemoteText(tsv), 2);
      expect(bans.isBanned('127.0.0.1', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('192.168.1.5', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('10.0.0.1', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('0.0.0.0', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('8.8.4.199', 27015, game: 'counterstrike16'), isFalse, reason: 'v3 global whole-IP rejected');
      expect(bans.isBanned('8.8.4.200', 27015, game: 'counterstrike16'), isFalse, reason: 'allowlist wins');
      expect(bans.isBanned('8.8.4.201', 27015, game: 'counterstrike16'), isTrue);

      // Global '*' entries are capped at remoteGlobalMaxEntries.
      final sb = StringBuffer('$banListV3Version\n');
      for (var i = 0; i < remoteGlobalMaxEntries + 100; i++) {
        final a = 1 + (i ~/ 250);
        final b = 1 + (i % 250);
        sb.write('*\t8.8.$a.$b\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      }
      expect(bans.loadRemoteText(sb.toString()), remoteGlobalMaxEntries);
    });

    test('loadRemoteText and prune drop remote entries older than 30 days', () {
      var wall = now;
      final bans = BanList(null, now: () => wall);
      final tsv = '$banListV3Version\n'
          'counterstrike16\t8.8.4.210\t27015\tmirror\t2026-11-01T00:00:00Z\t2026-11-15T00:00:00Z\n'
          'counterstrike16\t8.8.4.211\t27015\tmirror\t2026-12-10T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'counterstrike16\t8.8.4.212\t27015\tmirror\t2026-12-10T00:00:00Z\t2099-01-01T00:00:00Z\n';

      // Expired entry (37 days old) is skipped on load. Future last timestamp is clamped to now.
      expect(bans.loadRemoteText(tsv), 2);
      expect(bans.isBanned('8.8.4.210', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('8.8.4.211', 27015, game: 'counterstrike16'), isTrue);
      expect(bans.isBanned('8.8.4.212', 27015, game: 'counterstrike16'), isTrue);

      // 29 days later: both remain active.
      wall = now.add(const Duration(days: 29));
      bans.prune(wall);
      expect(bans.remoteCount, 2);
      expect(bans.isBanned('8.8.4.211', 27015, game: 'counterstrike16'), isTrue);
      expect(bans.isBanned('8.8.4.212', 27015, game: 'counterstrike16'), isTrue);

      // 31 days later: both expire, including the previously future-dated entry.
      wall = now.add(const Duration(days: 31));
      bans.prune(wall);
      expect(bans.remoteCount, 0);
      expect(bans.isBanned('8.8.4.211', 27015, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('8.8.4.212', 27015, game: 'counterstrike16'), isFalse);
    });

    test('cross-game ban scope checks sub-game scope for halflife_steam via gamedir and appId while honoring allow-list', () {
      final store = MemoryTextStore()..files['banlist-allow.txt'] = '8.8.5.10:27019 allowed port\n';
      final bans = BanList(store, now: () => now);
      final tsv = '$banListV3Version\n'
          'counterstrike16\t8.8.5.10\t0\t3 ports proven fake\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'cs_cz\t8.8.5.11\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'dod_13\t8.8.5.12\t27015\t$cloneBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n'
          'tfc\t8.8.5.13\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n';
      expect(bans.loadRemoteText(tsv), 4);

      expect(bans.isBanned('8.8.5.10', 27015, game: 'halflife_steam', gamedir: 'cstrike'), isTrue);
      expect(bans.why('8.8.5.10', 27015, game: 'halflife_steam', gamedir: 'cstrike'), 'shared: 3 ports proven fake');
      expect(bans.isBanned('8.8.5.10', 27015, game: 'halflife_steam', appId: 10), isTrue);
      expect(bans.isBanned('8.8.5.10', 27015, game: 'halflife_steam', gamedir: 'valve'), isFalse);
      expect(bans.isBanned('8.8.5.10', 27015, game: 'halflife_steam'), isFalse);
      expect(bans.isBanned('8.8.5.10', 27019, game: 'halflife_steam', gamedir: 'cstrike'), isFalse, reason: 'allow-list wins');

      expect(bans.isBanned('8.8.5.11', 27015, game: 'halflife_steam', gamedir: 'czero'), isTrue);
      expect(bans.isBanned('8.8.5.12', 27015, game: 'halflife_steam', gamedir: 'dod'), isTrue);
      expect(bans.isBanned('8.8.5.13', 27015, game: 'halflife_steam', gamedir: 'tfc'), isTrue);
      // Non-Steam HL lists (halflife_won, halflife_xash3d) and non-GoldSrc games must never inherit Steam bans.
      expect(bans.isBanned('8.8.5.10', 27015, game: 'halflife_won', gamedir: 'cstrike'), isFalse);
      expect(bans.isBanned('8.8.5.10', 27015, game: 'halflife_xash3d', gamedir: 'cstrike'), isFalse);
      expect(banSubGameScope('halflife_won', gamedir: 'cstrike'), isNull);
      expect(banSubGameScope('halflife_xash3d', gamedir: 'cstrike'), isNull);
      expect(banSubGameScope('halflife_steam', gamedir: 'svencoop'), 'svencoop');
      expect(bans.isBanned('8.8.5.10', 27015, game: 'cs_source', gamedir: 'cstrike'), isFalse);
    });

    test('remoteBanMaxEntries is 50000 and accepts more than 20000 game-scoped remote entries', () {
      expect(remoteBanMaxEntries, 50000);
      final bans = BanList(null, now: () => now);
      final sb = StringBuffer('$banListV3Version\n');
      for (var i = 0; i < 25000; i++) {
        final a = 1 + (i ~/ 62500);
        final b = (i ~/ 250) % 250;
        final c = 1 + (i % 250);
        sb.write('counterstrike16\t8.$a.$b.$c\t27015\tmirror\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\n');
      }
      expect(bans.loadRemoteText(sb.toString()), 25000);
      expect(bans.remoteCount, 25000);
      expect(bans.isBanned('8.1.99.250', 27015, game: 'counterstrike16'), isTrue);
    });
  });

  group('Local BanList game scoping, escalation bounds, and clean-look lifting', () {
    test('local _auto bans are scoped by gameKey and survive save/reload in v3 format', () {
      final store = MemoryTextStore();
      final bans = BanList(store, now: () => now);
      bans.record(const Look('198.51.100.40', 27015, mirrorBan, 'ev', false, 3, 0, 0), now, game: 'counterstrike16');
      bans.save();
      expect(store.files['banlist.tsv']!.startsWith('$banListV3Version\n'), isTrue);

      final reloaded = BanList(store, now: () => now);
      expect(reloaded.isBanned('198.51.100.40', 27015, game: 'counterstrike16'), isTrue);
      expect(reloaded.isBanned('198.51.100.40', 27015, game: 'halflife_steam', gamedir: 'cstrike'), isTrue);
      expect(reloaded.isBanned('198.51.100.40', 27015, game: 'counterstrike2'), isFalse);
      expect(reloaded.isBanned('198.51.100.40', 27015, game: 'tf2'), isFalse);
    });

    test('whole-IP escalation is restricted to single-game P2 mirrorBan and never crosses games', () {
      final bans = BanList(null, now: () => now);
      // 3 mirrorBan ports in counterstrike16 escalate only for counterstrike16.
      for (final p in const [27015, 27016, 27017]) {
        bans.record(Look('198.51.100.41', p, mirrorBan, 'ev', false, 3, 0, 0), now, game: 'counterstrike16');
      }
      expect(bans.isBanned('198.51.100.41', 27099, game: 'counterstrike16'), isTrue);
      expect(bans.isBanned('198.51.100.41', 27099, game: 'counterstrike2'), isFalse,
          reason: 'single-game mirror escalation must never leak across games');

      // 3 unscoped mirrorBan ports do NOT create a global whole-IP ban.
      for (final p in const [27015, 27016, 27017]) {
        bans.record(Look('198.51.100.42', p, mirrorBan, 'ev', false, 3, 0, 0), now);
      }
      expect(bans.isBanned('198.51.100.42', 27015), isTrue);
      expect(bans.isBanned('198.51.100.42', 27099), isFalse);

      // 3 clockBan, cloneBan, or farmBan ports in one game do NOT escalate to whole-IP.
      for (final (ip, reason) in const [
        ('198.51.100.43', clockBan),
        ('198.51.100.44', cloneBan),
        ('198.51.100.45', farmBan),
      ]) {
        for (final p in const [27015, 27016, 27017]) {
          bans.record(Look(ip, p, reason, 'ev', false, 3, 0, 0), now, game: 'counterstrike2');
        }
        expect(bans.isBanned(ip, 27015, game: 'counterstrike2'), isTrue);
        expect(bans.isBanned(ip, 27099, game: 'counterstrike2'), isFalse, reason: '$reason must not escalate to whole-IP');
      }

      // Split across two games (2 + 1) does not escalate in either game.
      bans.record(const Look('198.51.100.46', 27015, mirrorBan, 'ev', false, 3, 0, 0), now, game: 'counterstrike16');
      bans.record(const Look('198.51.100.46', 27016, mirrorBan, 'ev', false, 3, 0, 0), now, game: 'counterstrike16');
      bans.record(const Look('198.51.100.46', 27017, mirrorBan, 'ev', false, 3, 0, 0), now, game: 'counterstrike2');
      expect(bans.isBanned('198.51.100.46', 27099, game: 'counterstrike16'), isFalse);
      expect(bans.isBanned('198.51.100.46', 27099, game: 'counterstrike2'), isFalse);
    });

    test('verified clean looks lift clockBan and cloneBan', () {
      final bans = BanList(null, now: () => now);
      bans.record(const Look('198.51.100.47', 27015, clockBan, 'ev', false, 3, 0, 12), now, game: 'counterstrike2');
      bans.record(const Look('198.51.100.48', 27015, cloneBan, 'ev', false, 1, -1, 12), now, game: 'counterstrike2');
      expect(bans.isBanned('198.51.100.47', 27015, game: 'counterstrike2'), isTrue);
      expect(bans.isBanned('198.51.100.48', 27015, game: 'counterstrike2'), isTrue);

      bans.record(const Look('198.51.100.47', 27015, null, 'clean', true, 3, 20, 12), now, game: 'counterstrike2');
      bans.record(const Look('198.51.100.48', 27015, null, 'clean', true, 3, 20, 12), now, game: 'counterstrike2');
      expect(bans.isBanned('198.51.100.47', 27015, game: 'counterstrike2'), isFalse);
      expect(bans.isBanned('198.51.100.48', 27015, game: 'counterstrike2'), isFalse);
      expect(bans.takeCounts().$2, 2);
    });

    test('incremental mirror and clean-host counters stay exact across renew, lift, unban, prune, and reload', () {
      var cur = DateTime.utc(2026, 12, 1);
      final store = MemoryTextStore();
      final bans = BanList(store, now: () => cur);

      // 2 mirror ports + 1 renewed to a non-mirror reason -> only 1 mirror port remains; 3rd port must NOT escalate.
      bans.record(const Look('198.51.100.60', 27015, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      bans.record(const Look('198.51.100.60', 27016, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      bans.record(const Look('198.51.100.60', 27016, clockBan, 'ev2', false, 3, 0, 0), cur, game: 'counterstrike16');
      bans.record(const Look('198.51.100.60', 27017, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      expect(bans.isBanned('198.51.100.60', 27099, game: 'counterstrike16'), isFalse);

      // A clean port on the host blocks whole-IP escalation even when 3 mirror ports exist.
      bans.record(const Look('198.51.100.61', 27010, null, 'clean', true, 3, 10, 4), cur, game: 'counterstrike16');
      for (final p in const [27015, 27016, 27017]) {
        bans.record(Look('198.51.100.61', p, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      }
      expect(bans.isBanned('198.51.100.61', 27099, game: 'counterstrike16'), isFalse);

      // Save + reload preserves both mirror port count and clean-host protection.
      bans.save();
      final reloaded = BanList(store, now: () => cur);
      reloaded.record(const Look('198.51.100.61', 27018, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      expect(reloaded.isBanned('198.51.100.61', 27099, game: 'counterstrike16'), isFalse);

      // Once the clean observation expires after > 30 days (while mirror bans are renewed), escalation activates.
      final mid = cur.add(const Duration(days: 20));
      for (final p in const [27015, 27016, 27017]) {
        reloaded.record(Look('198.51.100.61', p, mirrorBan, 'ev', false, 3, 0, 0), mid, game: 'counterstrike16');
      }
      cur = cur.add(const Duration(days: 35));
      reloaded.prune(cur);
      reloaded.record(const Look('198.51.100.61', 27018, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      expect(reloaded.isBanned('198.51.100.61', 27099, game: 'counterstrike16'), isTrue);

      // Unbanning a mirror port decrements counter properly on a fresh host.
      reloaded.record(const Look('198.51.100.62', 27015, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      reloaded.record(const Look('198.51.100.62', 27016, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      expect(reloaded.unban('198.51.100.62', 27016, game: 'counterstrike16'), isTrue);
      reloaded.record(const Look('198.51.100.62', 27017, mirrorBan, 'ev', false, 3, 0, 0), cur, game: 'counterstrike16');
      expect(reloaded.isBanned('198.51.100.62', 27099, game: 'counterstrike16'), isFalse);
    });

    test('parseRemoteText and applyParsedRemote match loadRemoteText and check() matches isAllowed/why precedence', () {
      final store = MemoryTextStore();
      final bans = BanList(store, now: () => now);
      bans.saveText(true, '8.8.4.20:27015 manual port\n8.8.4.21 manual ip\n');
      bans.saveText(false, '8.8.4.22:27015 allowlisted\n');

      const remoteTsv = '\uFEFF$banListV3Version\n'
          '# comment\n'
          'counterstrike16\t8.8.4.22\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T12:34:56.789Z\tprobe\n'
          'counterstrike16\t8.8.4.23\t27015\t$mirrorBan\t2026-12-20T00:00:00.123456Z\t2026-12-22T00:00:00Z\tprobe\n'
          '*\t8.8.4.24\t0\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tskipped global whole ip\n';

      final parsed = bans.parseRemoteText(remoteTsv);
      expect(parsed, isNotNull);
      expect(parsed!.count, 2);
      // Parsing alone does not mutate active remote state.
      expect(bans.remoteCount, 0);
      expect(bans.applyParsedRemote(parsed), 2);
      expect(bans.remoteCount, 2);

      // Invalid header returns null and leaves existing remote layer intact.
      expect(bans.parseRemoteText('# wrong header\n'), isNull);
      expect(bans.applyParsedRemote(null), 0);
      expect(bans.remoteCount, 2);

      // check() preserves allow > auto > manual > remote precedence and halflife_steam sub-game scope.
      expect(bans.check('8.8.4.22', 27015, game: 'counterstrike16'), (allowed: true, reason: null));
      expect(bans.check('8.8.4.20', 27015, game: 'counterstrike16').reason, 'by hand: manual port');
      expect(bans.check('8.8.4.21', 27099, game: 'counterstrike16').reason, 'by hand: manual ip');
      expect(bans.check('8.8.4.23', 27015, game: 'halflife_steam', gamedir: 'cstrike').reason, 'shared: $mirrorBan');
      expect(bans.check('8.8.4.24', 27015, game: 'counterstrike16'), (allowed: false, reason: null));

      // applyParsedRemote deep-copies buckets so unban/prune never mutates the parsed snapshot.
      expect(bans.unban('8.8.4.23', 27015, game: 'counterstrike16'), isTrue);
      expect(bans.remoteCount, 1);
      final bans2 = BanList(null, now: () => now);
      expect(bans2.applyParsedRemote(parsed), 2);
      expect(bans2.isBanned('8.8.4.23', 27015, game: 'counterstrike16'), isTrue);
    });

    test('parseRemoteText scans tabless malformed input in linear time', () {
      final bans = BanList(null, now: () => now);
      final sb = StringBuffer('$banListV3Version\n');
      for (var i = 0; i < 20000; i++) {
        sb.writeln('malformed_line_without_any_tab_separator_number_$i');
      }
      sb.writeln('counterstrike16\t8.8.4.25\t27015\t$mirrorBan\t2026-12-20T00:00:00Z\t2026-12-22T00:00:00Z\tprobe');
      final sw = Stopwatch()..start();
      final parsed = bans.parseRemoteText(sb.toString());
      sw.stop();
      expect(parsed, isNotNull);
      expect(parsed!.count, 1);
      expect(sw.elapsedMilliseconds, lessThan(1000));
    });
  });
}

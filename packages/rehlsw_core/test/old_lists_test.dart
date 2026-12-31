// 05 L21a: old list files import: the reference tool's .slNN (real files of its install, see
// docs/reference/DATA-ORIGINS.md), Half-Life favsvrs.dat and Steam serverbrowser_hist.vdf.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;

Uint8List fixture(String n) => File('test/fixtures/old_lists/$n').readAsBytesSync();

void main() {
  final cat = shippedCatalog();

  test('sl33 and sl32: every server with its host as written, port and name', () {
    for (final f in ['official.sl33', 'official.sl32']) {
      final r = importList(f, fixture(f), cat);
      expect(r.error, isNull, reason: f);
      expect(r.items.length, 11, reason: f);
      expect('${r.items[0].host}:${r.items[0].port}', 'hlsw.hl.gsrv.de:27015', reason: 'a host name stays a name');
      expect(r.items[0].title, '#hlsw - dust2 only [1.6] - no plugins');
      expect('${r.items[2].host}:${r.items[2].port}', '79.133.39.109:27100');
      expect(r.items[9].host, 's5.hlsw.org');
    }
    final one = importList('serverlist.sl33', fixture('serverlist.sl33'), cat);
    expect([for (final e in one.items) '${e.host}:${e.port} ${e.title}'], ['10.0.2.2:27023 Berlin HLDM']);
    expect(importList('lan.sl33', fixture('lan.sl33'), cat).items, isEmpty);
  });

  test('a broken or cut sl33 is refused with a reason, never read past its end', () {
    final good = fixture('official.sl33');
    for (final bad in [Uint8List.fromList([0x21, 0, 0, 0, 1, 2, 3, 4]), Uint8List.sublistView(good, 0, good.length - 7)]) {
      final r = importList('list.sl33', bad, cat);
      expect(r.error, 'Could not read the list file of the reference tool.');
      expect(r.items, isEmpty);
    }
  });

  test('Half-Life favsvrs.dat: every server block, the favorite flag means nothing', () {
    const dat = '{\n\tserver\n\t{\n\t\t"address" "203.0.113.5"\n\t\t"port" "27015"\n\t\t"name" "Berlin CS 1.5"\n\t\t"protocol" "46"\n\t\t"favorite" "0"\n\t}\n'
        '\tserver\n\t{\n\t\t"address" "203.0.113.6"\n\t\t"port" "27016"\n\t\t"name" "Sven Co-op"\n\t}\n'
        '\tserver\n\t{\n\t\t"address" "not an address"\n\t\t"port" "x"\n\t}\n}\n';
    final r = importList('favsvrs.dat', Uint8List.fromList(latin1.encode(dat)), cat);
    expect(r.error, isNull);
    expect([for (final e in r.items) '${e.host}:${e.port} ${e.title}'], ['203.0.113.5:27015 Berlin CS 1.5', '203.0.113.6:27016 Sven Co-op']);
    expect(r.items[0].game, 'Half-Life (WON)', reason: 'protocol 46 is WON');
    expect(r.items[1].game, '', reason: 'no protocol, no guess');
    expect(r.skipped, 1, reason: 'the block without an address is counted');
    expect(importList('other.dat', Uint8List.fromList(utf8.encode('hello')), cat).error, 'Not a Half-Life favorites file.');
  });

  test('Steam serverbrowser_hist.vdf: the favorites (not the history); a name that is the address is no title', () {
    const vdf = '"Filters"\n{\n\t"favorites"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"name"\t\t"203.0.113.7:27015"\n\t\t\t"address"\t\t"203.0.113.7:27015"\n'
        '\t\t\t"appid"\t\t"0"\n\t\t}\n\t\t"2"\n\t\t{\n\t\t\t"name"\t\t"My server"\n\t\t\t"address"\t\t"203.0.113.8:27016"\n\t\t\t"appid"\t\t"0"\n\t\t}\n\t}\n'
        '\t"history"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"address"\t\t"198.51.100.9:27015"\n\t\t}\n\t}\n}\n';
    final r = importList('serverbrowser_hist.vdf', Uint8List.fromList(utf8.encode(vdf)), cat);
    expect(r.error, isNull);
    expect([for (final e in r.items) '${e.host}:${e.port}|${e.title}'], ['203.0.113.7:27015|', '203.0.113.8:27016|My server']);
  });

  test('key values deeper than 8 or unbalanced are refused', () {
    final deep = '"a" ${'{ "b" ' * 12}${'}' * 12} }';
    expect(importList('x.vdf', Uint8List.fromList(utf8.encode(deep)), cat).error, 'Not a Steam favorites file.');
    expect(importList('x.dat', Uint8List.fromList(utf8.encode('{ server { "address" ')), cat).error, 'Not a Half-Life favorites file.');
  });

  test('Steam favorites import ignores overflowing appid in catalog onlineSource without throwing', () {
    final custom = Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - big.yml\n',
      'games/big.yml': '''
games:
  bigapp:
    title: Big App
    query:
      family: goldsrc
    masters: valve:appid=999999999999999999999999999
''',
    }));
    const vdf = '"Filters"\n{\n\t"favorites"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"name"\t\t"Test"\n\t\t\t"address"\t\t"203.0.113.9:27015"\n\t\t\t"appid"\t\t"10"\n\t\t}\n\t}\n}\n';
    final rows = readSteamFavorites(vdf, custom);
    expect(rows, isNotNull);
    expect(rows, hasLength(1));
    expect(rows!.single.host, '203.0.113.9');
  });

  test('Steam serverbrowser_hist.vdf: read-only history parsing, LastPlayed sorting, and History merge', () {
    const vdf = '"Filters"\n{\n'
        '\t"favorites"\n\t{\n'
        '\t\t"1"\n\t\t{\n'
        '\t\t\t"name"\t\t"Fav Server"\n'
        '\t\t\t"address"\t\t"203.0.113.7:27015"\n'
        '\t\t\t"appid"\t\t"550"\n'
        '\t\t}\n'
        '\t}\n'
        '\t"history"\n\t{\n'
        '\t\t"1"\n\t\t{\n'
        '\t\t\t"name"\t\t"Older L4D2"\n'
        '\t\t\t"address"\t\t"198.51.100.10:27015"\n'
        '\t\t\t"LastPlayed"\t\t"1700000100"\n'
        '\t\t\t"appid"\t\t"550"\n'
        '\t\t}\n'
        '\t\t"2"\n\t\t{\n'
        '\t\t\t"name"\t\t"198.51.100.11:27016"\n'
        '\t\t\t"address"\t\t"198.51.100.11:27016"\n'
        '\t\t\t"LastPlayed"\t\t"1700000500"\n'
        '\t\t\t"appid"\t\t"0"\n'
        '\t\t}\n'
        '\t\t"3"\n\t\t{\n'
        '\t\t\t"name"\t\t"No Timestamp"\n'
        '\t\t\t"address"\t\t"198.51.100.12:27017"\n'
        '\t\t}\n'
        '\t}\n'
        '}\n';

    final both = readSteamBrowserLists(vdf, cat);
    expect(both, isNotNull);
    expect(both!.favorites, hasLength(1));
    expect(both.history, hasLength(3));
    expect(both.history![0].lastPlayed, DateTime.fromMillisecondsSinceEpoch(1700000100 * 1000, isUtc: true));
    expect(both.history![1].lastPlayed, DateTime.fromMillisecondsSinceEpoch(1700000500 * 1000, isUtc: true));
    expect(both.history![2].lastPlayed, isNull);

    // readSteamHistory sorts newest LastPlayed first, then entries without timestamps in VDF order.
    final hist = readSteamHistory(vdf, cat);
    expect(hist, isNotNull);
    expect(
      [for (final e in hist!) '${e.host}:${e.port}|${e.title}|${e.game}'],
      [
        '198.51.100.11:27016||',
        '198.51.100.10:27015|Older L4D2|Left 4 Dead 2',
        '198.51.100.12:27017|No Timestamp|',
      ],
    );

    final imp = importSteamHistory(Uint8List.fromList(utf8.encode(vdf)), cat);
    expect(imp.error, isNull);
    expect(imp.items, hasLength(3));
    expect(imp.items.first.host, '198.51.100.11');

    // Favorites-only VDF has no history block -> readSteamHistory returns null, importSteamHistory reports error.
    const favOnly = '"Filters"\n{\n\t"favorites"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"address"\t\t"203.0.113.7:27015"\n\t\t}\n\t}\n}\n';
    expect(readSteamFavorites(favOnly, cat), hasLength(1));
    expect(readSteamHistory(favOnly, cat), isNull);
    expect(importSteamHistory(Uint8List.fromList(utf8.encode(favOnly)), cat).error, 'Not a Steam history file.');

    // History-only VDF works for readSteamHistory while readSteamFavorites returns null.
    const histOnly = '"Filters"\n{\n\t"history"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"address"\t\t"198.51.100.99:27015"\n\t\t\t"name"\t\t"Only Hist"\n\t\t}\n\t}\n}\n';
    expect(readSteamFavorites(histOnly, cat), isNull);
    expect(readSteamHistory(histOnly, cat)?.single.title, 'Only Hist');

    // History.importEntries merges without overwriting newer local timestamps.
    final now = DateTime.utc(2026, 1, 1);
    final h = History(now: () => now);
    h.all.add(HistoryItem('', '198.51.100.10', 27015, 0, '', DateTime.utc(2025, 1, 1), 3));
    final added = h.importEntries(both.history!);
    expect(added, 2);
    expect(h.all, hasLength(3));
    final kept = h.all.firstWhere((x) => x.host == '198.51.100.10');
    expect(kept.count, 3, reason: 'existing join count is preserved');
    expect(kept.last, DateTime.utc(2025, 1, 1), reason: 'newer local timestamp is not overwritten by older Steam timestamp');
    expect(kept.title, 'Older L4D2', reason: 'missing title is enriched');
    expect(kept.game, 'Left 4 Dead 2', reason: 'missing game is enriched');
    final undated = h.all.firstWhere((x) => x.host == '198.51.100.12');
    expect(undated.last, DateTime.fromMillisecondsSinceEpoch(0, isUtc: true), reason: 'undated entries rank strictly older than dated entries');
  });

  test('undated Steam history imports never evict local History, clamp future timestamps, and report exact surviving count', () {
    final now = DateTime.utc(2026, 6, 1, 12);
    final h = History(now: () => now);
    // Fill History to historyMax (200) with real local entries from 2025-2026.
    for (var i = 0; i < historyMax; i++) {
      h.all.add(HistoryItem(
        'Counter-Strike 1.6',
        '10.0.${i ~/ 200}.${(i % 200) + 1}',
        27015 + i,
        0,
        'Local #$i',
        DateTime.utc(2025, 1, 1).add(Duration(hours: i)),
        2,
      ));
    }
    // Import 5 undated entries: none may evict existing local entries, surviving added count must be 0.
    final undatedImports = [
      for (var i = 0; i < 5; i++)
        SteamBrowserEntry(entry: ListEntry(host: '198.51.100.${10 + i}', port: 27015, title: 'Undated $i')),
    ];
    expect(h.importEntries(undatedImports), 0);
    expect(h.all, hasLength(historyMax));
    expect(h.all.every((x) => x.host.startsWith('10.0.')), isTrue, reason: 'all 200 local entries must remain intact');

    // Future LastPlayed timestamp is clamped to now and cannot sort ahead of now.
    const futureVdf = '"Filters"\n{\n\t"history"\n\t{\n\t\t"1"\n\t\t{\n'
        '\t\t\t"name"\t\t"Future Clock"\n\t\t\t"address"\t\t"203.0.113.55:27015"\n\t\t\t"LastPlayed"\t\t"4000000000"\n'
        '\t\t}\n\t}\n}\n';
    final parsed = readSteamBrowserLists(futureVdf, cat, now: now);
    expect(parsed?.history?.single.lastPlayed, now);
    final addedFuture = h.importEntries(parsed!.history!);
    expect(addedFuture, 1);
    expect(h.all.first.host, '203.0.113.55');
    expect(h.all.first.last, now);
  });

  test('_keyValues parses escaped quotes and backslashes and rejects truncated VDF blocks', () {
    const escapedVdf = '"Filters"\n{\n\t"history"\n\t{\n\t\t"1"\n\t\t{\n'
        '\t\t\t"name"\t\t"Berlin \\"Pro\\" \\\\ Server"\n'
        '\t\t\t"address"\t\t"203.0.113.40:27015"\n'
        '\t\t}\n\t}\n}\n';
    final hist = readSteamHistory(escapedVdf, cat);
    expect(hist, isNotNull);
    expect(hist!.single.title, r'Berlin "Pro" \ Server');

    const escapedFav = '{\n\tserver\n\t{\n\t\t"address" "203.0.113.41"\n\t\t"port" "27015"\n\t\t"name" "HL \\"Classic\\" \\o/"\n\t}\n}\n';
    final hl = readHlFavorites(escapedFav, cat);
    expect(hl, isNotNull);
    expect(hl!.$1.single.title, r'HL "Classic" \o/');

    // Missing closing brace on outer block must be rejected cleanly.
    const truncatedVdf = '"Filters"\n{\n\t"history"\n\t{\n\t\t"1"\n\t\t{\n\t\t\t"address"\t\t"203.0.113.42:27015"\n\t\t}\n\t}\n';
    expect(readSteamBrowserLists(truncatedVdf, cat), isNull);
    expect(importSteamHistory(Uint8List.fromList(utf8.encode(truncatedVdf)), cat).error, 'Not a Steam history file.');
  });
}

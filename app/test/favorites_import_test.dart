// 05 L21a: favorites of Half-Life and Steam are found on this computer and imported as lists.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/ui/servers/lists_parts.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_platform/pure.dart' as plat;

import 'model_test.dart' show q3Net;
import 'support.dart';

class _CountingFs extends plat.MemFs {
  int historyWrites = 0;

  @override
  void writeAtomic(String path, List<int> bytes, {int? mode}) {
    if (path.endsWith('history.json')) historyWrites++;
    super.writeAtomic(path, bytes, mode: mode);
  }
}

void main() {
  test('Half-Life favsvrs.dat in the library folders and Steam favorites per account are found and imported', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw-fav');
    addTearDown(() => tmp.deleteSync(recursive: true));
    String p(List<String> parts) => [tmp.path, ...parts].join(Platform.pathSeparator);
    Directory(p(['hl'])).createSync();
    File(p(['hl', 'favsvrs.dat'])).writeAsStringSync('{\n server\n {\n  "address" "203.0.113.5"\n  "port" "27015"\n  "name" "Berlin CS"\n  "protocol" "46"\n }\n}\n');
    Directory(p(['other'])).createSync();
    Directory(p(['steam', 'userdata', '123', '7', 'remote'])).createSync(recursive: true);
    Directory(p(['steam', 'userdata', '456'])).createSync(recursive: true);
    const vdfText =
        '"Filters"\n{\n'
        ' "favorites"\n {\n  "1"\n  {\n   "name" "My server"\n   "address" "203.0.113.8:27016"\n  }\n }\n'
        ' "history"\n {\n  "1"\n  {\n   "name" "Recent L4D2"\n   "address" "198.51.100.50:27015"\n   "LastPlayed" "1700000200"\n   "appid" "550"\n  }\n }\n'
        '}\n';
    final vdfFile = File(p(['steam', 'userdata', '123', '7', 'remote', 'serverbrowser_hist.vdf']))
      ..writeAsStringSync(vdfText);

    final files = ListFiles(tmp.path, steamRoot: () => p(['steam']), gameFolders: () => [p(['hl']), p(['other']), p(['HL'])]);
    expect(files.halfLifeFavorites(), [p(['hl', 'favsvrs.dat'])], reason: 'one file per folder, other folders have none');
    expect(files.steamFavorites(), [vdfFile.path]);
    expect(files.steamHistory(), [vdfFile.path]);

    final memFs = _CountingFs();
    final m = model(net: q3Net(), fs: memFs);
    m.importBytes('Half-Life favorites.dat', files.read(files.halfLifeFavorites().single));
    expect(m.lists.current, 'Half-Life favorites');
    final hl = m.lists.entries('Half-Life favorites').single;
    expect('${hl.host}:${hl.port} ${hl.title} ${hl.game}', '203.0.113.5:27015 Berlin CS Half-Life (WON)');
    m.importBytes('Steam favorites.vdf', files.read(files.steamFavorites().single));
    expect(m.lists.entries('Steam favorites').single.title, 'My server');

    // Read-only Steam history import into Lists and into History tab
    final listNote = m.importSteamHistoryBytes(files.read(files.steamHistory().single));
    expect(listNote, '1 server imported');
    final sh = m.lists.entries('Steam history').single;
    expect('${sh.host}:${sh.port} ${sh.title} ${sh.game}', '198.51.100.50:27015 Recent L4D2 Left 4 Dead 2');

    final histNote = m.importSteamHistoryToHistory(files.read(files.steamHistory().single));
    expect(histNote, '1 server imported');
    expect(memFs.historyWrites, 1);
    expect(m.history.all.single.host, '198.51.100.50');
    expect(m.history.all.single.title, 'Recent L4D2');
    expect(m.history.all.single.game, 'Left 4 Dead 2');
    expect(m.history.all.single.last, DateTime.fromMillisecondsSinceEpoch(1700000200 * 1000, isUtc: true));
    expect(vdfFile.readAsStringSync(), vdfText, reason: 'Steam VDF file is strictly read-only');

    // Re-importing identical Steam history changes nothing and does not call saveHistory again.
    final repeatNote = m.importSteamHistoryToHistory(files.read(files.steamHistory().single));
    expect(repeatNote, '0 servers imported');
    expect(memFs.historyWrites, 1, reason: 'unchanged history import must not save');

    // Undated Steam history entries do not evict full local History and report 0 imported.
    for (var i = 0; i < historyMax; i++) {
      m.history.all.add(HistoryItem(
        'Counter-Strike 1.6',
        '10.1.0.${(i % 200) + 1}',
        27015 + i,
        0,
        'Local $i',
        DateTime.utc(2025, 1, 1).add(Duration(hours: i)),
        1,
      ));
    }
    m.history.all
      ..sort((a, b) => b.last.compareTo(a.last))
      ..removeRange(historyMax, m.history.all.length);
    const undatedVdf = '"Filters"\n{\n "history"\n {\n  "1"\n  {\n   "name" "Old Undated"\n   "address" "198.51.100.99:27015"\n  }\n }\n}\n';
    final undatedNote = m.importSteamHistoryToHistory(Uint8List.fromList(undatedVdf.codeUnits));
    expect(undatedNote, '0 servers imported');
    expect(memFs.historyWrites, 1);
    expect(m.history.all.any((h) => h.host == '198.51.100.99'), isFalse);
  });

  test('no Steam folder, no library: nothing found', () {
    const files = ListFiles('.');
    expect(files.halfLifeFavorites(), isEmpty);
    expect(files.steamFavorites(), isEmpty);
    expect(files.steamHistory(), isEmpty);
  });
}

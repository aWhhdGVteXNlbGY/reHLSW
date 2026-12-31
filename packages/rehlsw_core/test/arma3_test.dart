// 02 rule 26 (old app GamesArma3.cs): Arma 3 and DayZ binary mod blocks of A2S_RULES, decoded into readable lines.
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

/// A version 3 Arma 3 block: Laws of War + Art of War DLC flags (two hashes), difficulty 2, AI 1, 3rd person on,
/// crosshair on; two mods: CBA_A3 (Workshop 450814997) and a creator DLC (app 1042220, no name).
List<int> block({int flags = 0}) => [
  3, flags, 0x40, 0x10, 0x80 | (1 << 3) | 2, 1, //
  0xAA, 0xBB, 0xCC, 0xDD, // Laws of War DLC hash
  0x11, 0x22, 0x33, 0x44, // Art of War DLC hash
  2, //
  1, 0, 0xFF, 2, 4, 0x15, 0xE4, 0xDE, 0x1A, 6, ...'CBA_A3'.codeUnits, //
  9, 9, 9, 9, 0x13, 0x2C, 0xE7, 0x0F, 0x00, //
];

List<int> _u32(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];
List<int> _u24(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF];

/// A version 2 DayZ block: Frostline DLC flag (0x0002, one hash), optional cut flag, optional private mod (idLen 0).
List<int> dayzBlock({int dlcFlags = 0x0002, bool cut = false, bool includePrivate = false}) => [
  2, cut ? 1 : 0, dlcFlags & 0xFF, (dlcFlags >> 8) & 0xFF, //
  if ((dlcFlags & 0x0002) != 0) ...[0xB8, 0xD2, 0xD7, 0x8F], // Frostline hash
  includePrivate ? 3 : 2, //
  0x21, 0x9D, 0x25, 0xF4, 4, ..._u32(1559212036), 19, ...'Community Framework'.codeUnits, //
  0x43, 0xDC, 0x1B, 0x86, 4, ..._u32(2981609048), 19, ...'Winter Chernarus V2'.codeUnits, //
  if (includePrivate) ...[0xDE, 0xAD, 0xBE, 0xEF, 0, 16, ...'PrivateServerMod'.codeUnits], //
];

/// Real Bohemia A3SB wire escaping: 0x01 -> 01 01, 0x00 -> 01 02, 0xFF -> 01 03.
List<int> escape(List<int> b) => [
  for (final x in b) ...switch (x) { 0 => [1, 2], 1 => [1, 1], 0xFF => [1, 3], _ => [x] },
];

/// The rules answer: the escaped block in two chunks named (1, 2) and (2, 2), with optional extra text rules.
Uint8List rulesPacket({List<int>? payload, List<(String, String)> textRules = const []}) {
  final e = escape(payload ?? block());
  final half = e.length ~/ 2;
  // a chunk must not end inside an escape pair
  final cut = e[half - 1] == 1 ? half + 1 : half;
  final count = 2 + textRules.length;
  return Uint8List.fromList([
    0xFF, 0xFF, 0xFF, 0xFF, 0x45, count & 0xFF, (count >> 8) & 0xFF, //
    for (final r in textRules) ...[...r.$1.codeUnits, 0, ...r.$2.codeUnits, 0],
    1, 2, 0, ...e.sublist(0, cut), 0, //
    2, 2, 0, ...e.sublist(cut), 0,
  ]);
}

Uint8List dayzInfoPacket({String keywords = 'battleye,external,no3rd,mod,lqs7,etm4,entm2,12:30'}) => Uint8List.fromList([
  0xFF, 0xFF, 0xFF, 0xFF, 0x49, 17, //
  ...'DayZ EU1'.codeUnits, 0, //
  ...'chernarusplus'.codeUnits, 0, //
  ...'dayz'.codeUnits, 0, //
  ...'DayZ'.codeUnits, 0, //
  0x64, 0x5F, // AppID 24420 placeholder in 16-bit field (real 221100 in EDF 0x01)
  60, 60, 0, // players, max, bots
  0x64, 0x77, 0, 1, // dedicated, windows, no pw, vac
  ...'1.30.164484'.codeUnits, 0, //
  0x21, // EDF: keywords (0x20) + gameId (0x01)
  ...keywords.codeUnits, 0, //
  0xB4, 0x5F, 0x03, 0x00, 0x00, 0x00, 0x00, 0x00, // gameId = 221100
]);

void main() {
  joinTests();
  dayzTests();
  workshopInventoryTests();

  test('the chunks give the block, unescaped (01 02 -> 0x00, 01 03 -> 0xFF)', () {
    expect(arma3Block(rulesPacket()), block());
  });

  test('version 3: DLCs, settings, strictParsed and Creator DLC names', () {
    final i = arma3Read(arma3Block(rulesPacket())!);
    expect(i.version, 3);
    expect(i.strictParsed, isTrue);
    expect(i.cut, isFalse);
    expect(i.modsOverflow, isFalse);
    expect(i.sigsOverflow, isFalse);
    expect(i.apexRequired, isFalse);
    expect(i.contactRequired, isFalse);
    expect(i.dlcFlags, 0x1040);
    expect((i.difficulty, i.aiLevel, i.thirdPerson, i.crosshair), (2, 1, true, true));
    expect([for (final m in i.mods) (m.id, m.name, m.dlc)], [(450814997, 'CBA_A3', false), (1042220, 'Global Mobilization', true)]);
  });

  test('version 3 b[1] bitmask: sigs-only, Apex/Tanoa, and Contact/Enoch are NOT mod overflow', () {
    final cases = <(int, bool, bool, bool, bool)>[
      // (flags, modsOverflow/cut, sigsOverflow, apexRequired, contactRequired)
      (0x00, false, false, false, false),
      (0x02, false, true, false, false),
      (0x03, true, true, false, false),
      (0x04, false, false, true, false),
      (0x07, true, true, true, false),
      (0x08, false, false, false, true),
      (0x0B, true, true, false, true),
    ];
    for (final (flags, modsOv, sigsOv, apex, contact) in cases) {
      final info = arma3Read(Uint8List.fromList(block(flags: flags)));
      expect(info.strictParsed, isTrue, reason: 'flags=0x${flags.toRadixString(16)}');
      expect(info.overflowFlags, flags);
      expect(info.modsOverflow, modsOv, reason: 'modsOverflow for 0x${flags.toRadixString(16)}');
      expect(info.cut, modsOv, reason: 'cut must match modsOverflow for 0x${flags.toRadixString(16)}');
      expect(info.sigsOverflow, sigsOv, reason: 'sigsOverflow for 0x${flags.toRadixString(16)}');
      expect(info.apexRequired, apex, reason: 'apexRequired for 0x${flags.toRadixString(16)}');
      expect(info.contactRequired, contact, reason: 'contactRequired for 0x${flags.toRadixString(16)}');
      final lines = arma3Lines(info);
      expect(lines.any((l) => l.$1 == 'note'), modsOv, reason: 'cut note only when modsOverflow');
    }
  });

  test('Creator DLC 0x13 decodes both unnamed (nl=0) and named CDLCs, and all 7 folder and name mappings match Steam AppIDs', () {
    expect(arma3CreatorDlcFolders, const <int, String>{
      1042220: 'GM',
      1175380: 'SPE',
      1227700: 'VN',
      1294440: 'CSLA',
      1681170: 'WS',
      2647760: 'RF',
      2647830: 'EF',
    });
    expect(arma3CreatorDlcNames, const <int, String>{
      1042220: 'Global Mobilization',
      1175380: 'Spearhead 1944',
      1227700: 'S.O.G. Prairie Fire',
      1294440: 'CSLA Iron Curtain',
      1681170: 'Western Sahara',
      2647760: 'Reaction Forces',
      2647830: 'Expeditionary Forces',
    });
    final raw = Uint8List.fromList([
      3, 0, 0, 0, 0, 0, // v3 header, no official DLCs
      4, // 4 mods
      1, 2, 3, 4, 0x13, ..._u24(1175380), 0, // unnamed SPE
      5, 6, 7, 8, 0x13, ..._u24(1294440), 0, // unnamed CSLA
      9, 10, 11, 12, 0x13, ..._u24(1681170), 14, ...'Western Sahara'.codeUnits, // named WS
      13, 14, 15, 16, 0x13, ..._u24(9999999), 0, // unknown future CDLC
    ]);
    final info = arma3Read(raw);
    expect(info.strictParsed, isTrue);
    expect([for (final m in info.mods) (m.id, m.name, m.dlc)], [
      (1175380, 'Spearhead 1944', true),
      (1294440, 'CSLA Iron Curtain', true),
      (1681170, 'Western Sahara', true),
      (9999999, 'DLC 9999999', true),
    ]);
  });

  test('213-mod server and long mod names (>80 bytes) parse strictly; idByte=0x01 id=0 classifies as local', () {
    final longName = 'A' * 120;
    final bytes = <int>[3, 0, 0, 0, 0, 0, 213];
    // Mod 0: local/private mod with idByte 0x01, 1-byte id 0x00, zero hash
    bytes.addAll([0, 0, 0, 0, 0x01, 0x00, 11, ...'@PrivateMod'.codeUnits]);
    // Mod 1: Workshop mod with 120-byte name
    bytes.addAll([1, 2, 3, 4, 0x04, ..._u32(450814997), longName.length, ...longName.codeUnits]);
    // Mods 2..212: standard Workshop mods
    for (var i = 2; i < 213; i++) {
      final n = 'Mod_$i';
      bytes.addAll([i & 0xFF, 0, 0, 0, 0x04, ..._u32(1000000 + i), n.length, ...n.codeUnits]);
    }
    final info = arma3Read(Uint8List.fromList(bytes));
    expect(info.strictParsed, isTrue);
    expect(info.modsOverflow, isFalse);
    expect(info.mods.length, 213);
    expect(info.mods[0].id, 0);
    expect(info.mods[0].isLocal, isTrue);
    expect(info.mods[0].name, '@PrivateMod');
    expect(info.mods[1].name, longName);
    expect(info.mods[1].isLocal, isFalse);
    expect(info.mods[212].id, 1000212);
  });

  test('lines as the old app wrote them; with the install state when known', () {
    final i = arma3Read(arma3Block(rulesPacket())!);
    final l = arma3Lines(i, have: (m) => !m.dlc);
    expect(l.first, ('mod 0', '2 required, 1 missing'));
    expect(l, contains(('mod 1 (installed)', 'CBA_A3')));
    expect(l, contains(('dlc 2 (missing)', 'Global Mobilization')));
    expect(l, contains(('workshop ids', '450814997')));
    expect(l, contains(('dlc on server', 'Laws of War, Art of War')));
    expect(arma3Lines(i).first, ('mod 0', '2 required'));
  });

  test('hostile blocks: missing chunk, cut table, garbage give null or non-strict parse', () {
    final p = rulesPacket();
    expect(arma3Block(Uint8List.fromList(p.sublist(0, 12))), isNull);
    final cut = Uint8List.fromList(block().sublist(0, 20));
    final cutInfo = arma3Read(cut);
    expect(cutInfo.mods, isEmpty);
    expect(cutInfo.strictParsed, isFalse);
    final garbage = arma3Read(Uint8List.fromList(List<int>.filled(5000, 200)));
    expect(garbage.mods, isEmpty);
    expect(garbage.strictParsed, isFalse);
    final dzGarbage = arma3Read(Uint8List.fromList(List<int>.filled(5000, 200)), dayz: true);
    expect(dzGarbage.mods, isEmpty);
    expect(dzGarbage.strictParsed, isFalse);
  });
}

void workshopInventoryTests() {
  test('batch workshopInventory parses appworkshop_107410.acf across multiple Steam roots and normalizes paths', () {
    final fs = MemLibFs();
    // Root 1 (HKCU SteamPath with forward slashes as Steam writes in Windows registry)
    fs.mkdirs(r'C:\Program Files (x86)\Steam\steamapps\workshop\content\107410\450814997');
    fs.mkdirs(r'C:\Program Files (x86)\Steam\steamapps\workshop\content\107410\463939057');
    fs.mkdirs(r'C:\Program Files (x86)\Steam\steamapps\workshop\content\107410\583496184');
    fs.put(
      r'C:\Program Files (x86)\Steam\steamapps\libraryfolders.vdf',
      utf8.encode('''
"libraryfolders"
{
  "0" { "path" "C:\\\\Program Files (x86)\\\\Steam" }
  "1" { "path" "D:\\\\SteamLibrary" }
}
'''),
    );
    fs.put(
      r'C:\Program Files (x86)\Steam\steamapps\workshop\appworkshop_107410.acf',
      utf8.encode('''
"AppWorkshop"
{
  "appid" "107410"
  "NeedsUpdate" "1"
  "NeedsDownload" "1"
  "WorkshopItemsInstalled"
  {
    "450814997" { "size" "1000" "manifest" "111" }
    "463939057" { "size" "2000" "manifest" "222" }
    "583496184" { "size" "3000" "manifest" "333" "NeedsUpdate" "1" }
  }
  "WorkshopItemDetails"
  {
    "450814997" { "manifest" "111" "latest_manifest" "111" }
    "463939057" { "manifest" "222" "latest_manifest" "999" }
    "777777777" { "NeedsDownload" "1" }
  }
}
'''),
    );

    // Secondary Steam library on D:\ without ACF: folder exists -> unknown (unverified)
    fs.mkdirs(r'D:\SteamLibrary\steamapps\workshop\content\107410\888888888');

    // Second Steam root (HKLM InstallPath) with a corrupt/unreadable ACF -> unknown
    fs.mkdirs(r'E:\AltSteam\steamapps\workshop\content\107410\999999999');
    fs.put(r'E:\AltSteam\steamapps\workshop\appworkshop_107410.acf', utf8.encode('not valid vdf {{{'));

    final steam = SteamLibrary(
      fs,
      registry: MapRegistry(<String, String>{
        r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': 'C:/Program Files (x86)/Steam',
        r'HKEY_LOCAL_MACHINE\SOFTWARE\Valve\Steam|InstallPath': r'E:\AltSteam',
      }),
      windows: true,
    );

    final inv = steam.workshopInventory(107410);
    // Top-level aggregate flags are tracked distinctly from per-item state
    expect(inv.needsUpdate, isTrue);
    expect(inv.needsDownload, isTrue);

    // Ready item from ACF with normalized Windows separators (no forward slashes)
    final cba = inv.lookup(450814997);
    expect(cba.state, WorkshopItemState.ready);
    expect(cba.path, r'C:\Program Files (x86)\Steam\steamapps\workshop\content\107410\450814997');
    expect(cba.path, isNot(contains('/')));

    // Outdated via manifest != latest_manifest
    final ace = inv.lookup(463939057);
    expect(ace.state, WorkshopItemState.outdated);
    expect(ace.path, r'C:\Program Files (x86)\Steam\steamapps\workshop\content\107410\463939057');

    // Outdated via per-item NeedsUpdate
    final cup = inv.lookup(583496184);
    expect(cup.state, WorkshopItemState.outdated);

    // Downloading via NeedsDownload
    final dl = inv.lookup(777777777);
    expect(dl.state, WorkshopItemState.downloading);
    expect(dl.path, isNull);

    // Missing ACF in secondary library D:\ -> unknown with folder path preserved
    final sec = inv.lookup(888888888);
    expect(sec.state, WorkshopItemState.unknown);
    expect(sec.isReady, isFalse);
    expect(sec.path, r'D:\SteamLibrary\steamapps\workshop\content\107410\888888888');

    // Corrupt ACF in second Steam root E:\AltSteam -> unknown with folder path preserved
    final alt = inv.lookup(999999999);
    expect(alt.state, WorkshopItemState.unknown);
    expect(alt.isReady, isFalse);
    expect(alt.path, r'E:\AltSteam\steamapps\workshop\content\107410\999999999');

    // Missing item
    expect(inv.lookup(12345).state, WorkshopItemState.missing);

    // workshopItem also searches all roots and normalizes slashes
    expect(steam.workshopItem(107410, 450814997), r'C:\Program Files (x86)\Steam\steamapps\workshop\content\107410\450814997');
    expect(steam.workshopItem(107410, 999999999), r'E:\AltSteam\steamapps\workshop\content\107410\999999999');
  });

  test('multi-library tie-breaking prefers the Steam library holding appmanifest_<appId>.acf', () {
    final fs = MemLibFs();
    fs.put(
      r'C:\Steam\steamapps\libraryfolders.vdf',
      utf8.encode('''
"libraryfolders"
{
  "0" { "path" "C:\\\\Steam" }
  "1" { "path" "D:\\\\GamesSteam" }
}
'''),
    );
    // C:\Steam has stale orphaned "ready" copies (no appmanifest_107410.acf)
    fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\450814997');
    fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\463939057');
    fs.put(
      r'C:\Steam\steamapps\workshop\appworkshop_107410.acf',
      utf8.encode('''
"AppWorkshop"
{
  "appid" "107410"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "111" }
    "463939057" { "manifest" "222" }
  }
}
'''),
    );

    // D:\GamesSteam holds the active Arma 3 install (appmanifest_107410.acf), where 450814997 is outdated and 463939057 is downloading
    fs.mkdirs(r'D:\GamesSteam\steamapps\common\Arma 3');
    fs.put(
      r'D:\GamesSteam\steamapps\appmanifest_107410.acf',
      utf8.encode('"AppState" { "appid" "107410" "name" "Arma 3" "StateFlags" "4" "installdir" "Arma 3" }'),
    );
    fs.mkdirs(r'D:\GamesSteam\steamapps\workshop\content\107410\450814997');
    fs.put(
      r'D:\GamesSteam\steamapps\workshop\appworkshop_107410.acf',
      utf8.encode('''
"AppWorkshop"
{
  "appid" "107410"
  "NeedsUpdate" "1"
  "NeedsDownload" "1"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "111" "NeedsUpdate" "1" }
  }
  "WorkshopItemDetails"
  {
    "463939057" { "NeedsDownload" "1" }
  }
}
'''),
    );

    final steam = SteamLibrary(
      fs,
      registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'}),
      windows: true,
    );
    final inv = steam.workshopInventory(107410);
    expect(inv.lookup(450814997).state, WorkshopItemState.outdated);
    expect(inv.lookup(450814997).path, r'D:\GamesSteam\steamapps\workshop\content\107410\450814997');
    expect(inv.lookup(463939057).state, WorkshopItemState.downloading);
    expect(steam.workshopItem(107410, 450814997), r'D:\GamesSteam\steamapps\workshop\content\107410\450814997');
  });

  test('workshopInventory handles truncated ACF, inst vs det manifest diff, unlisted on-disk folders, and aggregate NeedsDownload', () {
    // 1. Truncated / unterminated ACF must never trust partial WorkshopItemsInstalled as ready.
    final fsTrunc = MemLibFs();
    fsTrunc.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\450814997');
    fsTrunc.put(
      r'C:\Steam\steamapps\workshop\appworkshop_107410.acf',
      utf8.encode('''
"AppWorkshop"
{
  "appid" "107410"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "111" }
  }
  "WorkshopItemDetails"
  {
    "450814997" { "NeedsUpdate" "1
'''),
    );
    final steamTrunc = SteamLibrary(
      fsTrunc,
      registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'}),
      windows: true,
    );
    final invTrunc = steamTrunc.workshopInventory(107410);
    expect(invTrunc.lookup(450814997).state, WorkshopItemState.unknown);
    expect(invTrunc.lookup(450814997).path, r'C:\Steam\steamapps\workshop\content\107410\450814997');

    // 2. instManifest vs detManifest mismatch (without latest_manifest), unlisted on-disk folder, and deleted folder with top-level NeedsDownload.
    final fs = MemLibFs();
    fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\450814997'); // instManifest != detManifest
    fs.mkdirs(r'C:\Steam\steamapps\workshop\content\107410\555555555'); // on disk, absent from ACF
    // 666666666 is in WorkshopItemsInstalled, folder deleted on disk, no per-item NeedsDownload despite top-level NeedsDownload=1
    fs.put(
      r'C:\Steam\steamapps\workshop\appworkshop_107410.acf',
      utf8.encode('''
"AppWorkshop"
{
  "appid" "107410"
  "NeedsDownload" "1"
  "WorkshopItemsInstalled"
  {
    "450814997" { "manifest" "111" }
    "666666666" { "manifest" "222" }
    "777777777" { "manifest" "333" "downloading" "1" }
  }
  "WorkshopItemDetails"
  {
    "450814997" { "manifest" "999" }
    "666666666" { "manifest" "222" }
  }
}
'''),
    );
    final steam = SteamLibrary(
      fs,
      registry: MapRegistry(<String, String>{r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'}),
      windows: true,
    );
    final inv = steam.workshopInventory(107410);
    expect(inv.lookup(450814997).state, WorkshopItemState.outdated, reason: 'instManifest != detManifest marks outdated');
    expect(inv.lookup(555555555).state, WorkshopItemState.unknown, reason: 'unlisted on-disk folder reconciled as unknown');
    expect(inv.lookup(555555555).path, r'C:\Steam\steamapps\workshop\content\107410\555555555');
    expect(inv.lookup(666666666).state, WorkshopItemState.missing, reason: 'top-level NeedsDownload must not turn deleted folder into downloading');
    expect(inv.lookup(777777777).state, WorkshopItemState.downloading, reason: 'per-item downloading flag marks downloading');

    // Verify deleted folder 666666666 stays in workshopIdsToOpen.
    final plan = evaluateArma3Mods(
      Arma3Info(3, false, 0, false, false, false, 0, 0, const [Arma3Mod(1, 666666666, 'DeletedMod')]),
      workshopLookup: inv.lookup,
    );
    expect(plan.missingWorkshop.map((m) => m.id), [666666666]);
    expect(plan.workshopIdsToOpen, [666666666]);
  });

  test('Linux SteamLibrary deduplication preserves case-distinct libraries and formats Proton Z: -mod= paths', () {
    final fs = MemLibFs();
    fs.mkdirs('/home/peer/.steam/steam/steamapps');
    fs.mkdirs('/mnt/Steam/steamapps/workshop/content/107410/450814997');
    fs.mkdirs('/mnt/steam/steamapps/workshop/content/107410/463939057');
    fs.put(
      '/home/peer/.steam/steam/steamapps/libraryfolders.vdf',
      utf8.encode('''
"libraryfolders"
{
  "0" { "path" "/home/peer/.steam/steam" }
  "1" { "path" "/mnt/Steam" }
  "2" { "path" "/mnt/steam" }
}
'''),
    );
    fs.put(
      '/mnt/Steam/steamapps/workshop/appworkshop_107410.acf',
      utf8.encode('"AppWorkshop" { "appid" "107410" "WorkshopItemsInstalled" { "450814997" { "manifest" "1" } } }'),
    );
    fs.put(
      '/mnt/steam/steamapps/workshop/appworkshop_107410.acf',
      utf8.encode('"AppWorkshop" { "appid" "107410" "WorkshopItemsInstalled" { "463939057" { "manifest" "2" } } }'),
    );
    final steam = SteamLibrary(fs, home: '/home/peer', windows: false);
    final libs = steam.libraries('/home/peer/.steam/steam');
    expect(libs, containsAll(['/mnt/Steam/steamapps', '/mnt/steam/steamapps']));

    final inv = steam.workshopInventory(107410);
    // Native POSIX paths preserved on WorkshopItemInfo for filesystem checks
    expect(inv.lookup(450814997).path, '/mnt/Steam/steamapps/workshop/content/107410/450814997');
    expect(inv.lookup(463939057).path, '/mnt/steam/steamapps/workshop/content/107410/463939057');

    // Proton Z:\ serialization when windows == false
    final plan = evaluateArma3Mods(
      Arma3Info(3, false, 0, false, false, false, 0, 0, const [
        Arma3Mod(1, 450814997, 'CBA_A3'),
        Arma3Mod(2, 463939057, 'ace'),
        Arma3Mod(3, 1042220, 'Global Mobilization', dlc: true),
      ]),
      workshopLookup: inv.lookup,
      dlcFolder: (app) => arma3CreatorDlcFolders[app],
      windows: false,
    );
    expect(plan.canAutoDirect, isTrue);
    expect(
      plan.directModArg,
      r'-mod=Z:\mnt\Steam\steamapps\workshop\content\107410\450814997;Z:\mnt\steam\steamapps\workshop\content\107410\463939057;GM',
    );
    expect(formatArmaModPath('/home/peer/mod', windows: false), r'Z:\home\peer\mod');
    expect(formatArmaModPath('GM', windows: false), 'GM');
  });
}

void dayzTests() {
  test('DayZ version 2: Frostline DLC, mods, private mod (idLen 0), and cut flag', () {
    final raw = dayzBlock(dlcFlags: 0x0002, cut: true, includePrivate: true);
    final pkt = rulesPacket(
      payload: raw,
      textRules: const [('island', 'sakhal'), ('requiredVersion', '130'), ('timeLeft', '0')],
    );
    final blk = arma3Block(pkt);
    expect(blk, raw);
    final info = arma3Read(blk!, dayz: true);
    expect(info.version, 2);
    expect(info.strictParsed, isTrue);
    expect(info.cut, isTrue);
    expect(info.modsOverflow, isTrue);
    expect(info.dlcFlags, 0x0002);
    expect([for (final m in info.mods) (m.id, m.name, m.dlc, m.isLocal)], [
      (1559212036, 'Community Framework', false, false),
      (2981609048, 'Winter Chernarus V2', false, false),
      (0, 'PrivateServerMod', false, true),
    ]);
    final lines = arma3Lines(info, have: (m) => m.id == 1559212036, dayz: true);
    expect(lines.first, ('mod 0', '3 required, 2 missing'));
    expect(lines, contains(('mod 1 (installed)', 'Community Framework')));
    expect(lines, contains(('mod 2 (missing)', 'Winter Chernarus V2')));
    expect(lines, contains(('mod 3 (missing)', 'PrivateServerMod')));
    expect(lines, contains(('workshop ids', '1559212036 2981609048')));
    expect(lines, contains(('dlc on server', 'Frostline')));
    expect(lines, contains(('note', 'the server cut its list (too long for one packet)')));
    expect(lines.where((e) => e.$1 == 'settings'), isEmpty);
  });

  test('DayZ live query preserves text rules, decodes mods, and parses lqsN queue', () async {
    final r = Rig();
    const host = '198.51.100.20';
    final infoPkt = dayzInfoPacket(keywords: 'battleye,no3rd,mod,lqs12,etm4');
    final rulesPkt = rulesPacket(
      payload: dayzBlock(dlcFlags: 0),
      textRules: const [('island', 'chernarusplus'), ('requiredVersion', '130'), ('timeLeft', '0')],
    );
    const ff = [0xFF, 0xFF, 0xFF, 0xFF];
    const chal = [0x11, 0x22, 0x33, 0x44];
    r.fake.udpServer(host, 27016)
      ..onPrefix([...ff, 0x54], [infoPkt])
      ..onPrefix([...ff, 0x55, ...ff], [
        [...ff, 0x41, ...chal],
      ])
      ..onPrefix([...ff, 0x55, ...chal], [
        [...ff, 0x44, 0],
      ])
      ..onPrefix([...ff, 0x56, ...chal], [rulesPkt]);
    final prevHave = dayzHave;
    dayzHave = (m) => m.id == 1559212036;
    try {
      final res = await r.clock.run(() => r.q.live(Rig.catalog.byKey('dayz')!, host, 2302, queryPort: 27016));
      expect(res.info, isNotNull);
      expect(res.info!.queue, 12);
      expect(res.arma3, isNotNull);
      expect(res.arma3!.version, 2);
      expect(res.arma3!.mods.length, 2);
      expect(res.rule('island'), 'chernarusplus');
      expect(res.rule('requiredVersion'), '130');
      expect(res.rule('timeLeft'), '0');
      expect(res.rule('mod 0'), '2 required, 1 missing');
      expect(res.rule('mod 1 (installed)'), 'Community Framework');
      expect(res.rule('mod 2 (missing)'), 'Winter Chernarus V2');
      expect(res.rule('dlc on server'), 'none');
      // Raw 2-byte binary chunk keys must be removed.
      expect(res.rules.where((r) => r.$1.length < 3), isEmpty);
    } finally {
      dayzHave = prevHave;
    }
  });

  test('dayzQueueFromKeywords parses lqsN and ignores missing/invalid tags', () {
    expect(dayzQueueFromKeywords('battleye,no3rd,lqs14,mod'), 14);
    expect(dayzQueueFromKeywords('lqs0,mod'), 0);
    expect(dayzQueueFromKeywords('lqsabc,mod'), 0);
    expect(dayzQueueFromKeywords(''), 0);
    expect(dayzQueueFromKeywords('lqs5000'), 999);
  });

  test('DayZ is a launcher game and appends -mod= in withPassword / joinArgsFor, including custom connectArgs with <PASSWORD>', () {
    final dayz = Rig.catalog.byKey('dayz')!;
    expect(isLauncherGame(dayz), isTrue);
    expect(isLauncherOnlyGame(dayz), isFalse);
    final tpl = JoinTemplates(Rig.catalog);
    expect(
      joinArgsFor(tpl, dayz, '198.51.100.20', 2302, password: 'pw1', armaMods: r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036'),
      ['-nolauncher', '-connect=198.51.100.20', '-port=2302', r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036', '-password=pw1'],
    );
    expect(
      joinArgsFor(
        tpl,
        dayz,
        '198.51.100.20',
        2302,
        password: 'pw1',
        connectArgs: '-nolauncher -connect=<ADDRPORT> -password=<PASSWORD>',
        armaMods: r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036',
      ),
      ['-nolauncher', '-connect=198.51.100.20:2302', '-password=pw1', r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036'],
    );
  });
}

void joinTests() {
  const cba = Arma3Mod(1, 450814997, 'CBA_A3');
  const ace = Arma3Mod(2, 463939057, 'ace');
  const cup = Arma3Mod(5, 583496184, 'CUP');
  const unverified = Arma3Mod(6, 620019431, 'UnverifiedMod');
  const missingMod = Arma3Mod(7, 701250688, 'MissingMod');
  const local = Arma3Mod(0, 0, '@Private');
  const dlc = Arma3Mod(3, 1042220, 'Global Mobilization', dlc: true);
  const unknownDlc = Arma3Mod(4, 9999999, 'DLC 9999999', dlc: true);

  String? folder(int id) => id == 450814997 ? r'C:\Steam\steamapps\workshop\content\107410\450814997' : null;

  test('evaluateArma3Mods preserves queryFailed, parseUncertain, modsCut, outdated, downloading, unknown, local, and CDLCs', () {
    final failed = evaluateArma3Mods(null, workshopLookup: (id) => WorkshopItemInfo(id, WorkshopItemState.missing));
    expect(failed.queryFailed, isTrue);
    expect(failed.canAutoDirect, isFalse);

    final heuristic = Arma3Info(3, false, 0, false, false, false, 0, 0, const [cba], strictParsed: false);
    final uncertain = evaluateArma3Mods(
      heuristic,
      workshopLookup: (id) => WorkshopItemInfo(id, WorkshopItemState.ready, path: folder(id)),
    );
    expect(uncertain.parseUncertain, isTrue);
    expect(uncertain.canAutoDirect, isFalse);

    final fullInfo = Arma3Info(3, true, 0, false, false, false, 0, 0, const [cba, ace, cup, unverified, missingMod, local, dlc, unknownDlc]);
    final plan = evaluateArma3Mods(
      fullInfo,
      workshopLookup: (id) => switch (id) {
        450814997 => const WorkshopItemInfo(450814997, WorkshopItemState.ready, path: r'C:\Steam\steamapps\workshop\content\107410\450814997'),
        463939057 => const WorkshopItemInfo(463939057, WorkshopItemState.outdated, path: r'C:\Steam\steamapps\workshop\content\107410\463939057'),
        583496184 => const WorkshopItemInfo(583496184, WorkshopItemState.downloading),
        620019431 => const WorkshopItemInfo(620019431, WorkshopItemState.unknown, path: r'C:\Steam\steamapps\workshop\content\107410\620019431'),
        _ => WorkshopItemInfo(id, WorkshopItemState.missing),
      },
      dlcFolder: (app) => app == 1042220 ? 'GM' : null,
    );
    expect(plan.canAutoDirect, isFalse);
    expect(plan.modsCut, isTrue);
    expect(plan.readyPaths, [r'C:\Steam\steamapps\workshop\content\107410\450814997', 'GM']);
    expect(plan.availablePaths, [
      r'C:\Steam\steamapps\workshop\content\107410\450814997',
      r'C:\Steam\steamapps\workshop\content\107410\463939057',
      r'C:\Steam\steamapps\workshop\content\107410\620019431',
      'GM',
    ]);
    expect(plan.outdatedWorkshop, [ace]);
    expect(plan.downloadingWorkshop, [cup]);
    expect(plan.unknownWorkshop, [unverified]);
    expect(plan.missingWorkshop, [missingMod]);
    expect(plan.localMods, [local]);
    expect(plan.missingDlcs, [unknownDlc]);
    // workshopIdsToOpen only includes missing Workshop items (skips downloading, outdated, and unknown)
    expect(plan.workshopIdsToOpen, [701250688]);
  });

  test('evaluateArma3Mods preserves exact wire load order in -mod= and surfaces non-blocking DayZ DLC advisories', () {
    const zMod = Arma3Mod(1, 900000001, 'Zeta');
    const aMod = Arma3Mod(2, 100000002, 'Alpha');
    const mMod = Arma3Mod(3, 500000003, 'Mid');
    const vnDlc = Arma3Mod(4, 1227700, 'S.O.G. Prairie Fire', dlc: true);
    final wireOrder = Arma3Info(3, false, 0, false, false, false, 0, 0, const [zMod, vnDlc, aMod, dlc, mMod]);
    final ordered = evaluateArma3Mods(
      wireOrder,
      workshopLookup: (id) => WorkshopItemInfo(id, WorkshopItemState.ready, path: r'C:\WS\' '$id'),
      dlcFolder: (app) => arma3CreatorDlcFolders[app],
    );
    expect(ordered.canAutoDirect, isTrue);
    expect(ordered.readyPaths, [r'C:\WS\900000001', 'VN', r'C:\WS\100000002', 'GM', r'C:\WS\500000003']);
    expect(ordered.directModArg, r'-mod=C:\WS\900000001;VN;C:\WS\100000002;GM;C:\WS\500000003');
    expect(ordered.joinAnywayModArg, ordered.directModArg);

    // DayZ DLC flags (Frostline 0x02 + Badlands 0x04) are non-blocking advisories
    const cf = Arma3Mod(1, 1559212036, 'Community Framework');
    final dzFrostBad = Arma3Info(2, false, 0x0006, false, false, false, 0, 0, const [cf]);
    final dzPlan = evaluateArma3Mods(
      dzFrostBad,
      workshopLookup: (id) => WorkshopItemInfo(id, WorkshopItemState.ready, path: r'C:\DayZWS\' '$id'),
      isDayz: true,
    );
    expect(dzPlan.canAutoDirect, isTrue, reason: 'DayZ dlcFlags must not block direct join');
    expect(dzPlan.hasIssues, isFalse);
    expect(dzPlan.advisories, ['Server DLC flag: Frostline, Badlands']);
  });

  test('evaluateArma3Mods rejects Workshop paths containing ";" for -mod= and blocks auto-direct', () {
    final info = Arma3Info(3, false, 0, false, false, false, 0, 0, const [cba, ace]);
    final plan = evaluateArma3Mods(
      info,
      workshopLookup: (id) => id == 450814997
          ? const WorkshopItemInfo(450814997, WorkshopItemState.ready, path: r'C:\Steam;Lib\workshop\content\107410\450814997')
          : const WorkshopItemInfo(463939057, WorkshopItemState.ready, path: r'C:\Steam\workshop\content\107410\463939057'),
    );
    expect(plan.hasInvalidModPath, isTrue);
    expect(plan.invalidPathMods, [cba]);
    expect(plan.canAutoDirect, isFalse);
    expect(plan.advisories, contains(arma3InvalidModPathText));
    expect(plan.directModArg, r'-mod=C:\Steam\workshop\content\107410\463939057');
    expect(plan.joinAnywayModArg, r'-mod=C:\Steam\workshop\content\107410\463939057');
  });

  test('arma3JoinArg never falls back to workshop folder lookup on unknown DLC AppID', () async {
    final folderCalledWith = <int>[];
    final a = await arma3JoinArg(
      const [unknownDlc],
      folder: (id) {
        folderCalledWith.add(id);
        return r'C:\Steam\steamapps\workshop\content\107410\9999999';
      },
      owned: (_) => true,
      ask: (t, x, b) async => 'Cancel',
    );
    expect(folderCalledWith, isEmpty);
    expect(a, isNull);
  });

  test('join: installed mods as -mod=, nothing missing asks nothing (J7b)', () async {
    var asked = 0;
    final a = await arma3JoinArg([cba], folder: folder, owned: (_) => true, ask: (t, x, b) async {
      asked++;
      return 'Cancel';
    });
    expect(a, r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997');
    expect(asked, 0);
    expect(await arma3JoinArg(null, folder: folder, owned: (_) => true, ask: (t, x, b) async => ''), '');
  });

  test('join: missing mods ask "Mods missing"; Join anyway keeps the installed ones, Cancel stops (J7b)', () async {
    String? text;
    final a = await arma3JoinArg([cba, ace, dlc], folder: folder, owned: (_) => false, ask: (t, x, b) async {
      expect(t, 'Mods missing');
      expect(b, ['Join anyway', 'Cancel']);
      text = x;
      return 'Join anyway';
    });
    expect(text, '2 of 3 mods of this server are not installed: ace, Global Mobilization. Without them the mission will not load.');
    expect(a, startsWith('-mod='));
    expect(await arma3JoinArg([ace], folder: folder, owned: (_) => true, ask: (t, x, b) async => 'Cancel'), isNull);
  });

  test('join: owned Creator DLCs are included in -mod= and cut mod list emits a notice', () async {
    const vn = Arma3Mod(4, 1227700, 'S.O.G. Prairie Fire', dlc: true);
    final notices = <String>[];
    final a = await arma3JoinArg(
      [cba, dlc, vn],
      folder: folder,
      owned: (app) => app == 1042220 || app == 1227700,
      ask: (t, x, b) async => fail('should not ask when all mods and CDLCs are installed'),
      cut: true,
      onNotice: notices.add,
    );
    expect(a, r'-mod=C:\Steam\steamapps\workshop\content\107410\450814997;GM;VN');
    expect(notices, [arma3CutModsNotice]);

    final withCustomDir = await arma3JoinArg(
      [dlc],
      folder: folder,
      owned: (_) => true,
      dlcFolder: (app) => app == 1042220 ? r'C:\Steam\steamapps\common\Arma 3\GM' : null,
      ask: (t, x, b) async => 'Cancel',
    );
    expect(withCustomDir, r'-mod=C:\Steam\steamapps\common\Arma 3\GM');
  });

  test('launcher mode arguments pass -connect and -port without -noLauncher or -password, and non-standard qport check works', () {
    expect(arma3LauncherArgs('198.51.100.7', 2302), ['-connect=198.51.100.7', '-port=2302']);
    expect(isNonStandardArma3QueryPort(2302, 0), isFalse);
    expect(isNonStandardArma3QueryPort(2302, 2302), isFalse);
    expect(isNonStandardArma3QueryPort(2302, 2303), isFalse);
    expect(isNonStandardArma3QueryPort(2302, 2317), isTrue);
    expect(isNonStandardArma3QueryPort(2302, 27016), isTrue);
  });
}

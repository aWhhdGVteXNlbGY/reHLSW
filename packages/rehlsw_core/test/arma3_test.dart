// 02 rule 26 (old app GamesArma3.cs): Arma 3 and DayZ binary mod blocks of A2S_RULES, decoded into readable lines.
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'budget_test.dart' show Rig;

/// A version 3 Arma 3 block: Laws of War + Art of War DLC flags (two hashes), difficulty 2, AI 1, 3rd person on,
/// crosshair on; two mods: CBA_A3 (Workshop 450814997) and a creator DLC (app 1042220, no name).
List<int> block() => [
  3, 0, 0x40, 0x10, 0x80 | (1 << 3) | 2, 1, //
  0xAA, 0xBB, 0xCC, 0xDD, // Laws of War DLC hash
  0x11, 0x22, 0x33, 0x44, // Art of War DLC hash
  2, //
  1, 0, 0xFF, 2, 4, 0x15, 0xE4, 0xDE, 0x1A, 6, ...'CBA_A3'.codeUnits, //
  9, 9, 9, 9, 0x13, 0x2C, 0xE7, 0x0F, 0x00, //
];

List<int> _u32(int v) => [v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF];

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
  test('the chunks give the block, unescaped (01 02 -> 0x00, 01 03 -> 0xFF)', () {
    expect(arma3Block(rulesPacket()), block());
  });

  test('version 3: DLCs, settings and the mods', () {
    final i = arma3Read(arma3Block(rulesPacket())!);
    expect(i.version, 3);
    expect(i.dlcFlags, 0x1040);
    expect((i.difficulty, i.aiLevel, i.thirdPerson, i.crosshair), (2, 1, true, true));
    expect([for (final m in i.mods) (m.id, m.name, m.dlc)], [(450814997, 'CBA_A3', false), (1042220, 'DLC 1042220', true)]);
  });

  test('lines as the old app wrote them; with the install state when known', () {
    final i = arma3Read(arma3Block(rulesPacket())!);
    final l = arma3Lines(i, have: (m) => !m.dlc);
    expect(l.first, ('mod 0', '2 required, 1 missing'));
    expect(l, contains(('mod 1 (installed)', 'CBA_A3')));
    expect(l, contains(('dlc 2 (missing)', 'DLC 1042220')));
    expect(l, contains(('workshop ids', '450814997')));
    expect(l, contains(('dlc on server', 'Laws of War, Art of War')));
    expect(arma3Lines(i).first, ('mod 0', '2 required'));
  });

  test('hostile blocks: missing chunk, cut table, garbage give null or no mods', () {
    final p = rulesPacket();
    expect(arma3Block(Uint8List.fromList(p.sublist(0, 12))), isNull);
    final cut = Uint8List.fromList(block().sublist(0, 20));
    expect(arma3Read(cut).mods, isEmpty);
    expect(arma3Read(Uint8List.fromList(List<int>.filled(5000, 200))).mods, isEmpty);
    expect(arma3Read(Uint8List.fromList(List<int>.filled(5000, 200)), dayz: true).mods, isEmpty);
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
    expect(info.cut, isTrue);
    expect(info.dlcFlags, 0x0002);
    expect([for (final m in info.mods) (m.id, m.name, m.dlc)], [
      (1559212036, 'Community Framework', false),
      (2981609048, 'Winter Chernarus V2', false),
      (0, 'PrivateServerMod', false),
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

  test('DayZ is a launcher game and appends -mod= in withPassword / joinArgsFor', () {
    final dayz = Rig.catalog.byKey('dayz')!;
    expect(isLauncherGame(dayz), isTrue);
    expect(isLauncherOnlyGame(dayz), isFalse);
    final tpl = JoinTemplates(Rig.catalog);
    expect(
      joinArgsFor(tpl, dayz, '198.51.100.20', 2302, password: 'pw1', armaMods: r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036'),
      ['-nolauncher', '-connect=198.51.100.20', '-port=2302', r'-mod=C:\Steam\steamapps\workshop\content\221100\1559212036', '-password=pw1'],
    );
  });
}

void joinTests() {
  const cba = Arma3Mod(1, 450814997, 'CBA_A3');
  const ace = Arma3Mod(2, 463939057, 'ace');
  const dlc = Arma3Mod(3, 1042220, 'DLC 1042220', dlc: true);
  String? folder(int id) => id == 450814997 ? r'C:\Steam\steamapps\workshop\content\107410\450814997' : null;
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
    expect(text, '2 of 3 mods of this server are not installed: ace, DLC 1042220. Without them the mission will not load.');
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

  test('launcher mode arguments pass -connect and -port without -noLauncher', () {
    expect(arma3LauncherArgs('198.51.100.7', 2302), ['-connect=198.51.100.7', '-port=2302']);
    expect(arma3LauncherArgs('198.51.100.7', 2302, password: 'secret'), ['-connect=198.51.100.7', '-port=2302', '-password=secret']);
    expect(arma3LauncherArgs('198.51.100.7', 2302, password: 'a+quit'), ['-connect=198.51.100.7', '-port=2302']);
  });
}

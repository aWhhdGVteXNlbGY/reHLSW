// Join argument edges the goldens left open (mutation checks: these mutations survived).
import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:rehlsw_core/testing.dart';
import 'package:test/test.dart';

final Catalog _cat = Catalog.build(DirCatalogFiles('../../data'));

Catalog _withDefault(String def) => Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - t.yml\n',
      'games/t.yml': 'games:\n  tgame:\n    title: T Game\n    query:\n      family: q3\n    join:\n      template: TT\n'
          'join-templates:\n  games:\n    TT:\n      name: TT\n      type: Parameter\n      file: t.exe\n      connect: [+connect, <CONNECTADDRPORT>]\n'
          '      default: "$def"\n',
    }));

void main() {
  test('08 G18: the template default parameters a new entry starts with: none when over 200 characters', () {
    final ok = _withDefault('+set r_mode 4');
    expect(JoinTemplates(ok).defaultOptions(ok.byKey('tgame')), '+set r_mode 4');
    final long = _withDefault('+set x ${'y' * 200}');
    expect(JoinTemplates(long).defaultOptions(long.byKey('tgame')), '');
  });

  test('07 J1: a switch and its value are two arguments in every template (Cube -x scripts are one by design)', () {
    final t = JoinTemplates(_cat);
    final glued = <String>[];
    for (final d in _cat.games) {
      for (final a in t.build(d, '1.2.3.4', 27015) ?? const <String>[]) {
        if (RegExp(r'^[-+][A-Za-z_]+ \S').hasMatch(a) && !a.startsWith('-x')) glued.add('${d.key}: "$a"');
      }
    }
    expect(glued, isEmpty);
  });

  test('07 J1, J2: OpenTTD joins an address and an invite code with -n and the value as two arguments', () {
    final t = JoinTemplates(_cat);
    final d = _cat.byKey('openttd');
    expect(t.build(d, '1.2.3.4', 3979), ['-n', '1.2.3.4:3979']);
    expect(t.buildInvite(d, '+abc123'), ['-n', '+abc123']);
  });

  test('07 J3: every Quake engine family (q3, q2, qw, d3) gets +set password before the arguments', () {
    for (final key in const ['quake3', 'quake2', 'quakeworld', 'doom3']) {
      final d = _cat.byKey(key)!;
      expect(withPassword(d, ['+connect', '1.2.3.4:27500'], 'pw'), ['+set', 'password', 'pw', '+connect', '1.2.3.4:27500'], reason: '$key (${d.family})');
    }
    final hl = _cat.byKey('halflife_won')!;
    expect(withPassword(hl, ['+connect', '1.2.3.4:27015'], 'pw'), ['+password', 'pw', '+connect', '1.2.3.4:27015']);
  });

  test('07 J3: a ; never makes a second console command, a password of only ; is none', () {
    final d = _cat.byKey('quake3')!;
    expect(withPassword(d, ['+connect', 'a:1'], 'p;quit'), ['+set', 'password', 'pquit', '+connect', 'a:1']);
    expect(withPassword(d, ['+connect', 'a:1'], ';;'), ['+connect', 'a:1']);
  });

  test('07 J1: a password outside letters, digits, _ and - never reaches the game file arguments or a steam link', () {
    final hl = _cat.byKey('halflife_won')!;
    final q3 = _cat.byKey('quake3')!;
    for (final pw in const ['a;quit', 'a b', 'a"b', r'a\b', '']) {
      expect(gameJoinArgs(hl, '1.2.3.4', 27015, pw: pw).join(' '), isNot(contains('password')), reason: pw);
      expect(gameJoinArgs(q3, '1.2.3.4', 27960, pw: pw).join(' '), isNot(contains('password')), reason: pw);
      expect(steamUrlByTitle('Counter-Strike 2', '1.2.3.4', 27015, password: pw), 'steam://connect/1.2.3.4:27015', reason: pw);
    }
    // GoldSrc takes +password (J1: a live HLDS refuses _pw)
    expect(gameJoinArgs(hl, '1.2.3.4', 27015, pw: 'ok_pw-1').join(' '), '+password ok_pw-1 +connect 1.2.3.4:27015');
    expect(steamUrlByTitle('Counter-Strike 2', '1.2.3.4', 27015, password: 'ok_pw-1'), 'steam://connect/1.2.3.4:27015/ok_pw-1');
  });

  test('07 J15: a host name goes into a command line only up to 253 characters', () {
    final label = 'a' * 63;
    final ok = [label, label, label, 'a' * 61].join('.'); // 253
    final long = [label, label, label, 'a' * 62].join('.'); // 254
    expect(ok.length, 253);
    expect(safeJoinHost(ok), isTrue);
    expect(safeJoinHost(long), isFalse);
    expect(safeJoinAddress(ok, 27015), isTrue);
    expect(safeJoinAddress(ok, 0), isFalse);
    expect(safeJoinAddress(ok, 65536), isFalse);
  });

  test('JoinTemplates.keyFor and isBaseFolder cache per catalog generation and stay fast on 50k rows', () {
    final t = JoinTemplates(_cat);
    final ark = _cat.byKey('ark_evolved') ?? _cat.byKey('rust')!;
    final q3 = _cat.byKey('quake3')!;
    expect(t.keyFor(q3).$1, isNotEmpty);
    expect(t.isBaseFolder(q3, 'baseq3'), isTrue);
    expect(t.isBaseFolder(q3, 'cpma'), isFalse);
    if (ark.folders != null && ark.folders!.isNotEmpty) {
      expect(t.isBaseFolder(ark, ark.folders!.first), isTrue);
    }

    final sw = Stopwatch()..start();
    for (var i = 0; i < 50000; i++) {
      t.keyFor(ark);
      t.isBaseFolder(ark, 'ark_survival_evolved');
    }
    sw.stop();
    expect(sw.elapsedMilliseconds, lessThan(500), reason: '50k cached keyFor/isBaseFolder calls must not freeze');

    // Reloading the catalog invalidates the template lookup cache.
    final cat = _withDefault('+set r_mode 4');
    final jt = JoinTemplates(cat);
    expect(jt.keyFor(cat.byKey('tgame')).$1, 'TT');
    cat.reload(Catalog.build(MapCatalogFiles({
      'games/index.yml': 'files:\n  - t.yml\n',
      'games/t.yml': 'games:\n  tgame:\n    title: T Game\n    query:\n      family: q3\n    join:\n      template: TT2\n'
          'join-templates:\n  games:\n    TT2:\n      name: TT2\n      type: Parameter\n      file: t2.exe\n      connect: [+connect, <CONNECTADDRPORT>]\n',
    })));
    expect(jt.keyFor(cat.byKey('tgame')).$1, 'TT2');
  });

  test('joinArgsFor honors custom connectArgs for IPv6 hosts', () {
    final t = JoinTemplates(_cat);
    final q3 = _cat.byKey('quake3')!;
    expect(
      joinArgsFor(t, q3, '2001:db8::1', 27960, connectArgs: '-connect <ADDRPORT> +set password <PASSWORD>', password: 'secret'),
      ['-connect', '[2001:db8::1]:27960', '+set', 'password', 'secret'],
    );
    expect(
      joinArgsFor(t, q3, '::1', 27960, connectArgs: '+connect <ADDRPORT>'),
      ['+connect', '[::1]:27960'],
    );
  });

  test('JoinFlow returns clear DNS error instead of spawning duplicate hl.exe on GoldSrc warm-join DNS failure', () async {
    final started = <LaunchSpec>[];
    final opened = <String>[];
    final launcher = _RecLauncher(started, opened);
    final store = _MemProtectedStore();
    final flow = JoinFlow(
      catalog: _cat,
      clock: FakeClock(),
      ui: _CancelJoinUi(),
      launcher: launcher,
      passwords: SavedPasswords(store),
      settings: {},
      history: History(),
      log: JoinLog(),
      entries: const [
        JoinEntry(
          id: 'hl-steam',
          title: 'Counter-Strike 1.6',
          exe: r'C:\Program Files (x86)\Steam\steamapps\common\Half-Life\hl.exe',
          launchOptions: '-game cstrike',
          gameKey: 'counterstrike16',
          steamAppId: 10,
        ),
      ],
      runningProcesses: () => {'hl.exe'},
      resolve: (host, timeoutMs) async => null,
    );
    final out = await flow.connect(
      const JoinRow(host: 'unresolvable.example.invalid', port: 27015, game: 'Counter-Strike 1.6', folder: 'cstrike', proto: 48),
      asked: true,
    );
    expect(out.kind, 'failed');
    expect(out.detail, 'Could not resolve server address for Steam connect.');
    expect(started, isEmpty, reason: 'must not spawn a second hl.exe when already running');
    expect(opened, isEmpty);
  });
}

class _RecLauncher implements ProcessLauncher {
  _RecLauncher(this.started, this.opened);
  final List<LaunchSpec> started;
  final List<String> opened;
  @override
  Future<String?> start(LaunchSpec spec) async {
    started.add(spec);
    return null;
  }

  @override
  Future<String?> open(String url) async {
    opened.add(url);
    return null;
  }
}

class _MemProtectedStore implements ProtectedStore {
  final Map<String, String> _m = {};
  @override
  String? read(String name) => _m[name];
  @override
  bool write(String name, String value) {
    _m[name] = value;
    return true;
  }

  @override
  void remove(String name) => _m.remove(name);
}

class _CancelJoinUi implements JoinUi {
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;
  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);
  @override
  void clipboard(String text) {}
}

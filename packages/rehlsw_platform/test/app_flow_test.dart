/// App level platform steps on the fake clock: settings batching, --restart start, update looks and install, backend schedules.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

import 'golden/updates_adapter.dart' show signedList, testPub;

const exe = 'C:/Games/reHLSW/reHLSW.exe', data = 'C:/Games/reHLSW/data/user';

class FakeLock implements InstanceLock {
  FakeLock({this.free = true});
  bool free, held = false;
  Duration? waited;
  final List<String> handed = [];
  @override
  Future<bool> acquire({Duration waitFor = Duration.zero}) async {
    waited = waitFor;
    held = free;
    return free;
  }

  @override
  void hand(String request) => handed.add(request);
  @override
  void release() => held = false;
}

void main() {
  test('settings writes are batched 700 ms after the last change; saveNow writes at once', () async {
    final clock = FakeClock();
    final timers = FakeTimers(clock);
    final fs = MemFs();
    final st = SettingsStore(fs: fs, dir: '/d', timers: timers);
    st.current.set('a', '1');
    st.saveSoon();
    await timers.advance(const Duration(milliseconds: 300));
    st.saveSoon();
    await timers.advance(const Duration(milliseconds: 300));
    st.saveSoon();
    await timers.advance(const Duration(milliseconds: 699));
    expect(fs.exists(st.path), isFalse);
    expect(st.pending, isTrue);
    await timers.advance(const Duration(milliseconds: 1));
    expect(fs.exists(st.path), isTrue);
    expect(st.pending, isFalse);
    st.current.set('b', '2');
    st.saveSoon();
    st.saveNow();
    expect(st.pending, isFalse);
    expect(((jsonDecode(utf8.decode(fs.read(st.path)!)) as Map)['Ini'] as Map)['b'], '2');
  });

  test('start arguments and the request a second start hands over', () {
    expect(StartArgs.parse(['--restart']).restart, isTrue);
    expect(StartArgs.parse(['--open', 'Servers']).request, 'open Servers');
    expect(StartArgs.parse(['--open', 'Join:#x']).request, 'show');
    expect(StartArgs.parse(['REHLSW://JOIN/203.0.113.5:27960']).request, 'link rehlsw://join/203.0.113.5:27960');
    expect(StartArgs.parse(['rehlsw://join/0.0.0.0:1']).request, 'show');
    expect(StartArgs.parse(['--quit']).request, 'quit');
  });

  group('start after an update', () {
    late MemFs fs;
    late FakeClock clock;
    late FakeTimers timers;
    late UpdateGuard guard;
    late FakeLock lock;
    late List<(String, List<String>)> launched;
    late List<(String, List<UpdateNote>)> whatsNew;
    late List<String> rolledBack;
    late List<bool> cleaned;

    StartUp make(String current) => StartUp(
          guard: guard, lock: lock, timers: timers, current: current, exe: exe, publicKey: testPub,
          launch: (e, a) async => launched.add((e, a)), cleanUp: ({bool keepOld = false}) async => cleaned.add(keepOld),
          onRolledBack: rolledBack.add, onWhatsNew: (v, n) => whatsNew.add((v, n)));

    setUp(() {
      fs = MemFs()
        ..write(exe, utf8.encode('new'))
        ..write('$exe.old', utf8.encode('old'));
      clock = FakeClock();
      timers = FakeTimers(clock);
      guard = UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true);
      lock = FakeLock();
      launched = [];
      whatsNew = [];
      rolledBack = [];
      cleaned = [];
      guard.begin('0.2.33', '0.3.0', signedList(notes: [
        {'version': '0.3.0', 'text': 'New Sources window.'},
      ]));
    });

    test('a second start hands its request over; --restart waits 10 s for the lock', () async {
      lock.free = false;
      expect(await make('0.3.0').begin(StartArgs.parse(['--restart', '--open', 'Games'])), StartResult.handedOver);
      expect(lock.waited, const Duration(seconds: 10));
      expect(lock.handed, ['open Games']);
    });

    test('What\'s New shows 1 s after windowsUp while the try confirms at 10 s', () async {
      final s = make('0.3.0');
      expect(await s.begin(StartArgs.parse(['--restart'])), StartResult.run);
      expect(s.kind, GuardKind.trying);
      expect(cleaned, [true]);
      s.windowsUp();
      await timers.advance(const Duration(milliseconds: 999));
      expect(whatsNew, isEmpty);
      expect(fs.exists('$exe.old'), isTrue);
      await timers.advance(const Duration(milliseconds: 1));
      expect(whatsNew.single.$1, '0.3.0');
      expect(whatsNew.single.$2.single.text, 'New Sources window.');
      expect(fs.exists('$exe.old'), isTrue);
      expect(guard.holds, isTrue);
      await timers.advance(const Duration(milliseconds: 8999));
      expect(fs.exists('$exe.old'), isTrue);
      expect(guard.holds, isTrue);
      await timers.advance(const Duration(milliseconds: 1));
      expect(fs.exists('$exe.old'), isFalse);
      expect(guard.holds, isFalse);
      expect(fs.exists('$data/update-state.txt'), isFalse);
      expect(whatsNew.length, 1);
      s.cleanEnd();
      final next = make('0.3.0');
      expect(await next.begin(const StartArgs()), StartResult.run); // state gone: a normal start
      expect(next.kind, GuardKind.normal);
      await timers.advance(const Duration(seconds: 15));
      expect(whatsNew.length, 1);
    });

    test('a start that finds the try again puts the old program back and starts it', () async {
      await make('0.3.0').begin(const StartArgs());
      final s = make('0.3.0');
      expect(await s.begin(const StartArgs()), StartResult.restartedOld);
      expect(launched.single.$1, exe);
      expect(launched.single.$2, ['--restart']);
      expect(lock.held, isFalse);
      expect(utf8.decode(fs.read(exe)!), 'old');
      final old = make('0.2.33');
      expect(await old.begin(StartArgs.parse(['--restart'])), StartResult.run);
      expect(rolledBack, ['0.2.33']);
      expect(guard.isBad('0.3.0'), isTrue);
    });

    test('a clean end between 1 s and 10 s counts as a try and does not duplicate What\'s New on retry', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      s.windowsUp();
      await timers.advance(const Duration(seconds: 3));
      expect(whatsNew.length, 1);
      expect(fs.exists('$exe.old'), isTrue);
      s.cleanEnd();
      await timers.advance(const Duration(seconds: 30));
      expect(utf8.decode(fs.read('$data/update-state.txt')!), contains('phase=pending'));
      expect(fs.exists('$exe.old'), isTrue);

      final retry = make('0.3.0');
      expect(await retry.begin(const StartArgs()), StartResult.run);
      expect(retry.kind, GuardKind.trying);
      retry.windowsUp();
      await timers.advance(const Duration(seconds: 1));
      expect(whatsNew.length, 1);
      expect(fs.exists('$exe.old'), isTrue);
      await timers.advance(const Duration(seconds: 9));
      expect(fs.exists('$exe.old'), isFalse);
      expect(fs.exists('$data/update-state.txt'), isFalse);
      expect(whatsNew.length, 1);
    });

    test('a clean end before 1 s cancels What\'s New and shows it once on retry', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      s.windowsUp();
      await timers.advance(const Duration(milliseconds: 500));
      s.cleanEnd();
      await timers.advance(const Duration(seconds: 30));
      expect(whatsNew, isEmpty);

      final retry = make('0.3.0');
      expect(await retry.begin(const StartArgs()), StartResult.run);
      retry.windowsUp();
      await timers.advance(const Duration(seconds: 1));
      expect(whatsNew.single.$2.single.text, 'New Sources window.');
      await timers.advance(const Duration(seconds: 9));
      expect(fs.exists('$exe.old'), isFalse);
      expect(whatsNew.length, 1);
    });

    test('a crash while trying rolls back at once', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      expect(await s.crashed(), isTrue);
      expect(launched.single.$2, ['--restart']);
      expect(utf8.decode(fs.read(exe)!), 'old');
    });

    test('a crash between 1 s and 10 s after What\'s New still rolls back', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      s.windowsUp();
      await timers.advance(const Duration(seconds: 3));
      expect(whatsNew.length, 1);
      expect(fs.exists('$exe.old'), isTrue);
      expect(await s.crashed(), isTrue);
      expect(launched.single.$2, ['--restart']);
      expect(utf8.decode(fs.read(exe)!), 'old');
      await timers.advance(const Duration(seconds: 20));
      final old = make('0.2.33');
      expect(await old.begin(StartArgs.parse(['--restart'])), StartResult.run);
      expect(rolledBack, ['0.2.33']);
      expect(guard.isBad('0.3.0'), isTrue);
    });

    test('a hard crash between 1 s and 10 s rolls back on the next start', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      s.windowsUp();
      await timers.advance(const Duration(seconds: 3));
      expect(whatsNew.length, 1);
      expect(fs.exists('$exe.old'), isTrue);
      final next = make('0.3.0');
      expect(await next.begin(const StartArgs()), StartResult.restartedOld);
      expect(utf8.decode(fs.read(exe)!), 'old');
    });

    test('What\'s New 1 s after a start in phase notes and cancelled on early cleanEnd', () async {
      final s = make('0.3.0');
      await s.begin(const StartArgs());
      expect(guard.confirm('0.3.0'), isTrue);
      final early = make('0.3.0');
      await early.begin(const StartArgs());
      expect(early.kind, GuardKind.notes);
      await timers.advance(const Duration(milliseconds: 500));
      early.cleanEnd();
      await timers.advance(const Duration(seconds: 5));
      expect(whatsNew, isEmpty);

      final n = make('0.3.0');
      await n.begin(const StartArgs());
      expect(n.kind, GuardKind.notes);
      await timers.advance(const Duration(milliseconds: 999));
      expect(whatsNew, isEmpty);
      await timers.advance(const Duration(milliseconds: 1));
      expect(whatsNew.single.$2.single.version, '0.3.0');
    });
  });

  group('update service', () {
    late FakeClock clock;
    late FakeTimers timers;
    late MemFs fs;
    late Map<String, String> settings;
    late List<UpdateInfo> offered;
    late List<(String, List<String>)> launched;
    late int exits;
    late FakeTransport net;
    late Uint8List file;
    late List<String> listText;

    HeldSetup _noopHold(String f, String sha) => HeldSetup(f, () {});

    UpdateService make({
      bool game = false,
      bool Function()? gameRunningFn,
      String current = '0.2.33',
      String updateUrl = 'https://github.com/o/r/update.json',
      String releaseUrl = '',
      SetupHold? holdSetup,
      bool omitHold = false,
      String expectedPublisher = '',
      SetupPublisherCheck? verifyPublisher,
    }) {
      final up = Updater(
          source: UpdateSource(updateUrl: updateUrl, releaseUrl: releaseUrl), plain: net,
          fs: fs, clock: clock, program: exe, pid: 7, userAgent: 'reHLSW/$current', publicKey: testPub, tempDir: 'C:/Temp');
      return UpdateService(
          updater: up, guard: UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true), clock: clock, timers: timers,
          current: current, rid: 'win-x64', getSetting: (k) => settings[k] ?? '', setSetting: (k, v) => settings[k] = v,
          gameRunning: gameRunningFn ?? () => game, launch: (e, a) async => launched.add((e, a)), exit: () => exits++, onOffer: offered.add,
          holdSetup: omitHold ? null : (holdSetup ?? _noopHold), expectedPublisher: expectedPublisher, verifyPublisher: verifyPublisher);
    }

    setUp(() {
      clock = FakeClock();
      timers = FakeTimers(clock);
      fs = MemFs()
        ..write(exe, utf8.encode('old program'))
        ..write('C:/Games/reHLSW/data/app.so', utf8.encode('code'))
        ..write('C:/Games/reHLSW/unins000.exe', utf8.encode('uninstaller'));
      settings = {};
      offered = [];
      launched = [];
      exits = 0;
      file = Uint8List.fromList(List<int>.generate(1000, (i) => i & 255));
      listText = [
        signedList(files: {
          'win-x64': {'url': 'https://github.com/o/r/rehlsw-0.3.0-setup.exe', 'size': file.length, 'sha256': sha256Hex(file)},
        }),
      ];
      net = FakeTransport((q) => q.url.path.endsWith('update.json') ? HttpAns.bytes(200, {}, utf8.encode(listText.first)) : HttpAns.bytes(200, {}, file));
    });

    test('the automatic look runs 20 s after the start, then not before 24 h while open', () async {
      make().start();
      await timers.advance(const Duration(seconds: 19));
      expect(net.sent, isEmpty);
      await timers.advance(const Duration(seconds: 1));
      expect(offered.single.version, '0.3.0');
      expect(settings['update.lastCheck'], clock.now().toIso8601String());
      expect(settings['update.published'], '2026-11-20');
      await timers.advance(const Duration(hours: 23, minutes: 59));
      expect(net.sent.length, 1);
      await timers.advance(const Duration(minutes: 1, seconds: 1));
      expect(net.sent.length, 2);
    });

    test('no automatic look when switched off or while a game runs', () async {
      settings['update.auto'] = '0';
      make().start();
      await timers.advance(const Duration(minutes: 1));
      settings.remove('update.auto');
      make(game: true).start();
      await timers.advance(const Duration(minutes: 1));
      expect(net.sent, isEmpty);
    });

    test('startup auto-check runs even when lastCheck was 1 h ago and handles 304 Not Modified with 0 bytes', () async {
      const etag = '"0x8DF62786B9D9873"';
      const srcUrl = 'https://github.com/o/r/update.json';
      final stored = UpdateFlow.encodeEtag(
        currentVersion: '0.2.33',
        rid: 'win-x64',
        sourceUrl: srcUrl,
        verifiedAt: clock.now().subtract(const Duration(hours: 1)),
        until: DateTime.utc(2027, 5, 19),
        rawEtag: etag,
      );
      settings['update.lastCheck'] = clock.now().subtract(const Duration(hours: 1)).toIso8601String();
      settings['update.etag'] = stored;
      net = FakeTransport((q) {
        if (q.headers['If-None-Match'] == etag) {
          return HttpAns.bytes(304, {'ETag': etag}, const []);
        }
        return HttpAns.bytes(200, {'ETag': etag}, utf8.encode(signedList(version: '0.2.33')));
      });

      final svc = make();
      svc.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.length, 1);
      expect(net.sent.single.headers['If-None-Match'], etag);
      expect(offered, isEmpty);
      expect(settings['update.lastCheck'], clock.now().toIso8601String());
      expect(settings['update.etag'], stored);

      // Does not re-poll while app stays open for < 24 h.
      await timers.advance(const Duration(hours: 23, minutes: 59));
      expect(net.sent.length, 1);
      await timers.advance(const Duration(minutes: 1));
      expect(net.sent.length, 2);
      expect(net.sent.last.headers['If-None-Match'], etag);
      svc.stop();
    });

    test('update.etag saved only when up to date, cleared on update offer, and invalidated on version upgrade', () async {
      const srcUrl = 'https://github.com/o/r/update.json';
      var currentList = signedList(version: '0.2.33');
      var currentEtag = '"etag-0233"';
      net = FakeTransport((q) {
        if (q.headers['If-None-Match'] == currentEtag) {
          return HttpAns.bytes(304, {'ETag': currentEtag}, const []);
        }
        return HttpAns.bytes(200, {'ETag': currentEtag}, utf8.encode(currentList));
      });

      // Launch 1: up-to-date -> saves scoped ETag.
      final s1 = make();
      s1.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.last.headers.containsKey('If-None-Match'), isFalse);
      expect(
        UpdateFlow.decodeEtag(settings['update.etag'], currentVersion: '0.2.33', rid: 'win-x64', sourceUrl: srcUrl, now: clock.now()),
        currentEtag,
      );
      expect(offered, isEmpty);
      s1.stop();

      // Launch 2 (10 min later): still up-to-date -> sends If-None-Match -> 304.
      await timers.advance(const Duration(minutes: 10));
      final s2 = make();
      s2.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.last.headers['If-None-Match'], currentEtag);
      expect(offered, isEmpty);
      s2.stop();

      // New release 0.3.0 published with a new ETag -> Launch 3 gets 200, offers 0.3.0, and clears update.etag.
      currentList = signedList(version: '0.3.0');
      currentEtag = '"etag-0300"';
      await timers.advance(const Duration(minutes: 10));
      final s3 = make();
      s3.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.last.headers['If-None-Match'], '"etag-0233"');
      expect(offered.length, 1);
      expect(offered.single.version, '0.3.0');
      expect(settings['update.etag'], '');
      s3.stop();

      // User clicked "Later" -> Launch 4 has empty ETag, so it does NOT get a silent 304 and offers 0.3.0 again.
      await timers.advance(const Duration(minutes: 10));
      final s4 = make();
      s4.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.last.headers.containsKey('If-None-Match'), isFalse);
      expect(offered.length, 2);
      expect(settings['update.etag'], '');
      s4.stop();

      // User upgrades to 0.3.0 while an old 0.2.33 ETag was stored -> old ETag is ignored and replaced with 0.3.0 ETag.
      settings['update.etag'] = UpdateFlow.encodeEtag(
        currentVersion: '0.2.33',
        rid: 'win-x64',
        sourceUrl: srcUrl,
        verifiedAt: clock.now(),
        until: DateTime.utc(2027, 5, 19),
        rawEtag: '"stale-etag"',
      );
      final s5 = make(current: '0.3.0');
      s5.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.last.headers.containsKey('If-None-Match'), isFalse);
      expect(
        UpdateFlow.decodeEtag(settings['update.etag'], currentVersion: '0.3.0', rid: 'win-x64', sourceUrl: srcUrl, now: clock.now()),
        currentEtag,
      );
      expect(offered.length, 2);
      s5.stop();
    });

    test('manual check bypasses If-None-Match, refreshes ETag when up to date, and clears ETag when update available', () async {
      const srcUrl = 'https://github.com/o/r/update.json';
      const etag1 = '"etag-1"';
      const etag2 = '"etag-2"';
      settings['update.etag'] = UpdateFlow.encodeEtag(
        currentVersion: '0.2.33',
        rid: 'win-x64',
        sourceUrl: srcUrl,
        verifiedAt: clock.now(),
        until: DateTime.utc(2027, 5, 19),
        rawEtag: etag1,
      );
      var respList = signedList(version: '0.2.33');
      var respEtag = etag2;
      net = FakeTransport((q) => HttpAns.bytes(200, {'ETag': respEtag}, utf8.encode(respList)));

      final svc = make();
      final upToDate = await svc.look(manual: true);
      expect(upToDate.info, isNull);
      expect(upToDate.message, 'reHLSW 0.2.33 is up to date.');
      expect(net.sent.last.headers.containsKey('If-None-Match'), isFalse);
      expect(
        UpdateFlow.decodeEtag(settings['update.etag'], currentVersion: '0.2.33', rid: 'win-x64', sourceUrl: srcUrl, now: clock.now()),
        etag2,
      );

      respList = signedList(version: '0.3.0');
      respEtag = '"etag-3"';
      final avail = await svc.look(manual: true);
      expect(avail.info?.version, '0.3.0');
      expect(net.sent.last.headers.containsKey('If-None-Match'), isFalse);
      expect(settings['update.etag'], '');
    });

    test('game running at startup keeps startup check armed and runs 5 minutes later once game exits', () async {
      settings['update.lastCheck'] = clock.now().subtract(const Duration(hours: 1)).toIso8601String();
      var running = true;
      final svc = make(gameRunningFn: () => running);
      svc.start();

      // At t = 20s: game is running, no network call.
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent, isEmpty);

      // At t = 5m20s: still running, still no network call.
      await timers.advance(const Duration(minutes: 5));
      expect(net.sent, isEmpty);

      // Game exits before the next 5-minute tick -> startup check runs even though lastCheck was < 24 h ago.
      running = false;
      await timers.advance(const Duration(minutes: 5));
      expect(net.sent.length, 1);
      expect(offered.single.version, '0.3.0');
      svc.stop();
    });

    test('startup network error retries with bounded backoff (5m, 30m, 2h) before falling back to 24h', () async {
      settings['update.lastCheck'] = clock.now().subtract(const Duration(hours: 1)).toIso8601String();
      var fail = true;
      net = FakeTransport((q) {
        if (fail) throw StateError('offline');
        return HttpAns.bytes(200, const {}, utf8.encode(listText.first));
      });

      final svc = make();
      svc.start();

      // Attempt 1 at t = 20s fails -> retry 1 at +5m.
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.length, 1);
      await timers.advance(const Duration(minutes: 4, seconds: 59));
      expect(net.sent.length, 1);
      await timers.advance(const Duration(seconds: 1));
      expect(net.sent.length, 2);

      // Retry 1 fails -> retry 2 at +30m.
      await timers.advance(const Duration(minutes: 29, seconds: 59));
      expect(net.sent.length, 2);
      await timers.advance(const Duration(seconds: 1));
      expect(net.sent.length, 3);

      // Retry 2 fails -> retry 3 at +2h.
      await timers.advance(const Duration(hours: 1, minutes: 59, seconds: 59));
      expect(net.sent.length, 3);
      await timers.advance(const Duration(seconds: 1));
      expect(net.sent.length, 4);

      // Retry 3 fails -> startup retries exhausted, falls back to 24h.
      fail = false;
      await timers.advance(const Duration(hours: 23, minutes: 59));
      expect(net.sent.length, 4);
      await timers.advance(const Duration(minutes: 1));
      expect(net.sent.length, 5);
      expect(offered.single.version, '0.3.0');
      svc.stop();
    });

    test('manual look while auto check is in flight awaits auto check and runs a fresh unconditional manual check', () async {
      const srcUrl = 'https://github.com/o/r/update.json';
      const etag = '"etag-old"';
      settings['update.etag'] = UpdateFlow.encodeEtag(
        currentVersion: '0.2.33',
        rid: 'win-x64',
        sourceUrl: srcUrl,
        verifiedAt: clock.now(),
        until: DateTime.utc(2027, 5, 19),
        rawEtag: etag,
      );
      final firstAuto = Completer<HttpAns>();
      net = FakeTransport((q) {
        if (q.headers['If-None-Match'] == etag) return firstAuto.future;
        return HttpAns.bytes(200, const {'ETag': '"etag-new"'}, utf8.encode(listText.first));
      });

      final svc = make();
      svc.start();
      await timers.advance(const Duration(seconds: 20));
      expect(svc.looking, isTrue);
      expect(net.sent.length, 1);
      expect(net.sent.single.headers['If-None-Match'], etag);

      // Another auto call while in-flight returns immediately without queueing.
      final skippedAuto = await svc.look(manual: false);
      expect(skippedAuto.info, isNull);
      expect(skippedAuto.message, isEmpty);

      // Manual check waits for in-flight auto check, then runs fresh unconditional GET.
      var manualDone = false;
      final manualFuture = svc.look(manual: true).then((r) {
        manualDone = true;
        return r;
      });
      await Future<void>.delayed(Duration.zero);
      expect(manualDone, isFalse);

      firstAuto.complete(HttpAns.bytes(304, const {'ETag': etag}, const []));
      final manualRes = await manualFuture;
      expect(manualDone, isTrue);
      expect(manualRes.info?.version, '0.3.0');
      expect(net.sent.length, 2);
      expect(net.sent.last.headers.containsKey('If-None-Match'), isFalse);
      svc.stop();
    });

    test('stop and start during in-flight auto-check does not duplicate timers or clear restarted startup check', () async {
      settings['update.lastCheck'] = clock.now().subtract(const Duration(hours: 1)).toIso8601String();
      final firstCall = Completer<HttpAns>();
      var callNum = 0;
      net = FakeTransport((q) {
        callNum++;
        if (callNum == 1) return firstCall.future;
        return HttpAns.bytes(200, const {}, utf8.encode(listText.first));
      });

      final svc = make();
      svc.start();
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.length, 1);

      // Restart while the first auto-check is still in flight.
      svc.stop();
      svc.start();

      // Complete the stale first auto-check: must not call onOffer, clear _startupCheck, or schedule a duplicate timer.
      firstCall.complete(HttpAns.bytes(200, const {}, utf8.encode(listText.first)));
      await Future<void>.delayed(Duration.zero);
      expect(offered, isEmpty);

      // At +20s after restart, the new startup check runs even though lastCheck was just updated.
      await timers.advance(const Duration(seconds: 20));
      expect(net.sent.length, 2);
      expect(offered.single.version, '0.3.0');

      // Only one 24h timer is scheduled (no duplicate from the stale check).
      await timers.advance(const Duration(hours: 23, minutes: 59));
      expect(net.sent.length, 2);
      await timers.advance(const Duration(minutes: 1));
      expect(net.sent.length, 3);
      svc.stop();
    });

    test('onError throwing during look leaves no unhandled async error and does not wedge inFlight', () async {
      final uncaught = <Object>[];
      await runZonedGuarded(() async {
        var fail = true;
        final gate = Completer<HttpAns>();
        var callNum = 0;
        net = FakeTransport((q) {
          callNum++;
          if (callNum == 1) return gate.future;
          if (fail) throw StateError('network down');
          return HttpAns.bytes(200, const {}, utf8.encode(listText.first));
        });
        final up = Updater(
          source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json', releaseUrl: ''),
          plain: net,
          fs: fs,
          clock: clock,
          program: exe,
          pid: 7,
          userAgent: 'reHLSW/0.2.33',
          publicKey: testPub,
        );
        final svc = UpdateService(
          updater: up,
          guard: UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true),
          clock: clock,
          timers: timers,
          current: '0.2.33',
          rid: 'win-x64',
          getSetting: (k) => settings[k] ?? '',
          setSetting: (k, v) => settings[k] = v,
          gameRunning: () => false,
          launch: (_, _) async {},
          exit: () {},
          onError: (_) => throw StateError('log sink failed'),
        );

        final first = svc.look(manual: true);
        final second = svc.look(manual: true);
        await Future<void>.delayed(Duration.zero);
        fail = false;
        gate.completeError(StateError('network down'));

        await expectLater(first, throwsA(isA<StateError>()));
        final secondRes = await second;
        expect(secondRes.info?.version, '0.3.0');
        expect(svc.looking, isFalse);

        // Subsequent look also works cleanly (not wedged).
        final thirdRes = await svc.look(manual: true);
        expect(thirdRes.info?.version, '0.3.0');
        await Future<void>.delayed(Duration.zero);
      }, (err, _) => uncaught.add(err));
      expect(uncaught, isEmpty);
    });

    test('a bad version: not offered automatically, offered with its line when the user looks', () async {
      fs.write('$data/update-bad.txt', utf8.encode('0.3.0\n'));
      final s = make();
      expect((await s.look(manual: false)).info, isNull);
      final m = await s.look(manual: true);
      expect(m.info?.version, '0.3.0');
      expect(m.badBefore, isTrue);
    });

    test('manual look texts: up to date, could not look', () async {
      listText[0] = signedList(version: '0.2.33');
      expect((await make().look(manual: true)).message, 'reHLSW 0.2.33 is up to date.');
      listText[0] = 'garbage';
      final r = await make().look(manual: true);
      expect(r.message, 'Could not look for updates: ${UpdateList.notSigned}');
    });

    test('14 U38a a look that fails by a network error says a plain sentence, the error goes to the log', () async {
      final seen = <Object>[];
      net = FakeTransport((q) async => throw const FormatException('SocketException: Connection refused (OS Error: 10061)'));
      final up = Updater(
          source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json', releaseUrl: ''), plain: net,
          fs: fs, clock: clock, program: exe, pid: 7, userAgent: 'reHLSW/0.2.33', publicKey: testPub);
      final s = UpdateService(
          updater: up, guard: UpdateGuard(fs: fs, dataDir: data, exe: exe, clock: clock, windows: true), clock: clock, timers: timers,
          current: '0.2.33', rid: 'win-x64', getSetting: (k) => settings[k] ?? '', setSetting: (k, v) => settings[k] = v,
          gameRunning: () => false, launch: (e, a) async {}, exit: () {}, onError: seen.add);
      expect((await s.look(manual: true)).message, 'Could not look for updates: The update server could not be reached.');
      expect(seen.single.toString(), contains('Connection refused'));
    });

    test('empty release URL: manual look says no source with no network call (14 U38b)', () async {
      final s = make(updateUrl: '', releaseUrl: '');
      final m = await s.look(manual: true);
      expect(m.info, isNull);
      expect(m.message, 'No update source is set.');
      final a = await s.look(manual: false);
      expect(a.info, isNull);
      expect(a.message, isEmpty);
      expect(net.sent, isEmpty);
      expect(settings, isEmpty);
    });

    test('install: download setup to temp dir, guard Begin, launch installer, end', () async {
      final s = make();
      final info = (await s.look(manual: true)).info!;
      final lines = <String>[];
      expect(await s.install(info, progress: lines.add), isNull);
      expect(lines.last, 'Installing ...');
      expect(lines.first, startsWith('Downloading '));
      expect(s.updater.setupFile, matches(RegExp(r'^C:/Temp/rehlsw-updates/stage-7-[0-9a-f]{16}/rehlsw-update-setup\.exe$')));
      expect(fs.read(s.updater.setupFile), file);
      expect(fs.exists('$exe.setup.exe'), isFalse);
      expect(utf8.decode(fs.read('$data/update-state.txt')!), startsWith('phase=pending\nfrom=0.2.33\nto=0.3.0'));
      expect(fs.exists('$data/update-list.json'), isTrue);
      expect(launched.single.$1, s.updater.setupFile);
      expect(launched.single.$2, Updater.setupArgs);
      expect(exits, 1);
    });

    test('install enforces optional Authenticode publisher verification when configured', () async {
      final info = (await make().look(manual: true)).info!;
      // Missing verifier fails closed when expectedPublisher is configured.
      final noCheck = make(expectedPublisher: 'Example Publisher');
      expect(await noCheck.install(info), contains('Publisher signature check is not available'));
      expect(exits, 0);

      // Wrong signer is rejected before guard.begin or launch.
      final wrong = make(
        expectedPublisher: 'Example Publisher',
        verifyPublisher: (f, pub) => 'Signed by Untrusted, not by $pub.',
      );
      expect(await wrong.install(info), 'Update failed: Signed by Untrusted, not by Example Publisher.');
      expect(launched, isEmpty);
      expect(exits, 0);

      // Matching signer passes and launches while held with the canonical path returned by holdSetup.
      var heldDuringCheck = false;
      var held = false;
      String? verifiedPath;
      final ok = make(
        expectedPublisher: 'Example Publisher',
        holdSetup: (f, _) {
          held = true;
          return HeldSetup('$f.canonical', () => held = false);
        },
        verifyPublisher: (f, pub) {
          heldDuringCheck = held;
          verifiedPath = f;
          return pub == 'Example Publisher' ? null : 'wrong';
        },
      );
      expect(await ok.install(info), isNull);
      expect(heldDuringCheck, isTrue);
      expect(held, isFalse);
      expect(verifiedPath, endsWith('.canonical'));
      expect(launched.single.$1, verifiedPath);
      expect(exits, 1);

      // Missing holdSetup on Windows fails closed before launching.
      final noHold = make(omitHold: true);
      expect(await noHold.install(info), contains('Installer verification hold is not available'));
      expect(exits, 1);
    });

    test('install failures: checksum, size, setup changed', () async {
      final s = make();
      final info = (await s.look(manual: true)).info!;
      final bad = UpdateInfo(info.version, info.url, info.size, 'b' * 64, list: info.list);
      expect(await s.install(bad), 'Update failed: The checksum does not match. Nothing was changed.');
      final short = UpdateInfo(info.version, info.url, info.size + 5, info.sha256, list: info.list);
      expect(await s.install(short), 'Update failed: The download is incomplete.');
      final guarded = make(holdSetup: (_, _) => null);
      expect(await guarded.install(info), 'Update failed: ${Updater.setupChanged}');
      expect(exits, 0);
    });
    test('portable ZIP and Linux folder builds run read-only automatic checks even when canReplace is false', () async {
      for (final marker in ['C:/Games/reHLSW/data/app.so', 'C:/Games/reHLSW/lib/libapp.so']) {
        final localFs = MemFs()
          ..write(exe, utf8.encode('runner'))
          ..write(marker, utf8.encode('code'));
        final localClock = FakeClock();
        final localTimers = FakeTimers(localClock);
        final localSettings = <String, String>{};
        final localOffered = <UpdateInfo>[];
        final localNet = FakeTransport((_) => HttpAns.bytes(200, {}, utf8.encode(listText.first)));
        final up = Updater(
            source: UpdateSource(updateUrl: 'https://github.com/o/r/update.json', releaseUrl: ''), plain: localNet,
            fs: localFs, clock: localClock, program: exe, pid: 7, userAgent: 'reHLSW/0.2.33', publicKey: testPub);
        expect(up.isFolderProgram, isTrue, reason: marker);
        expect(up.canReplace, isFalse, reason: marker);
        expect(up.canCheck, isTrue, reason: marker);
        final svc = UpdateService(
            updater: up, guard: UpdateGuard(fs: localFs, dataDir: data, exe: exe, clock: localClock, windows: true), clock: localClock, timers: localTimers,
            current: '0.2.33', rid: 'win-x64', getSetting: (k) => localSettings[k] ?? '', setSetting: (k, v) => localSettings[k] = v,
            gameRunning: () => false, launch: (_, _) async {}, exit: () {}, onOffer: localOffered.add);
        svc.start();
        await localTimers.advance(const Duration(seconds: 20));
        expect(localOffered.single.version, '0.3.0', reason: marker);
        expect(await svc.install(localOffered.single), UpdateFlow.failed(Updater.folderProgram), reason: marker);
      }
    });
  });
}

// Platform services wired into the app (14 GitHub updates): nothing sent without URLs,
// no backend server, no news feed, no telemetry, no crash report uploads. All with fakes, nothing on the wire.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/env.dart' show appVersion;
import 'package:rehlsw/core/services.dart';
import 'package:rehlsw_platform/rehlsw_platform.dart' as plat;

import 'support.dart' show catalog;

class _FakeLock implements plat.InstanceLock {
  bool locked = true;
  final List<String> handed = [];
  bool released = false;

  @override
  Future<bool> acquire({Duration waitFor = Duration.zero}) async => locked;

  @override
  void hand(String request) => handed.add(request);

  @override
  void release() => released = true;
}

({AppServices svc, plat.Settings settings, plat.FakeClock clock, plat.FakeTimers timers, List<plat.HttpReq> seen, plat.MemFs fs, _FakeLock lock})
makeServices({
  Map<String, String> ini = const {},
  String releaseUrl = '',
  FutureOr<plat.HttpAns> Function(plat.HttpReq req)? respond,
  String publicKey = plat.releasePublicKey,
  plat.SystemInfo system = const plat.SystemInfo('windows', '10.0.22631.1', 'x64'),
  String exe = '/app/rehlsw.exe',
  Map<String, String> environment = const {'USERNAME': 'user', 'COMPUTERNAME': 'TEST-HOST', 'PATH': 'x'},
}) {
  final settings = plat.Settings();
  for (final e in ini.entries) {
    settings.set(e.key, e.value);
  }
  final clock = plat.FakeClock(DateTime.utc(2026, 11, 29, 12));
  final timers = plat.FakeTimers(clock);
  final fs = plat.MemFs();
  final lock = _FakeLock();
  final seen = <plat.HttpReq>[];
  final http = plat.FakeTransport((req) async {
    seen.add(req);
    return await respond?.call(req) ?? plat.HttpAns(200, const {}, const Stream<Uint8List>.empty());
  });
  final svc = AppServices(
    settings: settings,
    catalog: catalog,
    fs: fs,
    dataDir: '/user',
    exe: exe,
    pid: 42,
    lock: lock,
    saveSoon: () {},
    gameRunning: () => false,
    launch: (_, _) async {},
    exitApp: () {},
    system: system,
    environment: environment,
    clock: clock,
    timers: timers,
    plainTransport: http,
    releaseUrl: releaseUrl,
    publicKey: publicKey,
  );
  return (svc: svc, settings: settings, clock: clock, timers: timers, seen: seen, fs: fs, lock: lock);
}

void main() {
  test('without update.url nothing is ever sent over the network', () async {
    final s = makeServices();
    expect(await s.svc.startUp.begin(plat.StartArgs.parse(const [])), plat.StartResult.run);
    s.svc.startUp.windowsUp();
    s.svc.start();
    await s.timers.advance(const Duration(hours: 24));
    expect(s.seen, isEmpty);
    s.svc.stop();
    expect(s.lock.released, isTrue);
  });

  test('second start hands over its request when lock is held', () async {
    final s = makeServices();
    s.lock.locked = false;
    final res = await s.svc.startUp.begin(plat.StartArgs.parse(const ['rehlsw://join/198.51.100.7:27960?game=quake3']));
    expect(res, plat.StartResult.handedOver);
    expect(s.lock.handed, ['link rehlsw://join/198.51.100.7:27960?game=quake3']);
  });

  test('14 U38, U19a: Check for updates offers Update now only to a program that can replace itself; a folder program gets the release page', () async {
    final key = plat.newP256Key();
    final next = '${int.parse(appVersion.split('.').first) + 1}.0.0';
    final exe = utf8.encode('new runner');
    final list = plat.signedEnvelope(utf8.encode(jsonEncode({
      'schema': 1, 'version': next, 'published': '2026-11-30', 'until': '2027-05-29T00:00:00Z',
      'files': {'win-x64': {'url': 'https://updates.example.org/rehlsw.exe', 'size': exe.length, 'sha256': plat.sha256Hex(exe)}},
    })), key);
    for (final folder in [false, true]) {
      final s = makeServices(
        ini: {'update.url': 'https://updates.example.org/update.json'},
        publicKey: plat.p256PublicKeyBase64(key),
        respond: (r) => plat.HttpAns.bytes(200, const {}, utf8.encode(list)),
      );
      s.fs.write('/app/rehlsw.exe', utf8.encode('runner'));
      if (folder) {
        s.fs.write('/app/data/app.so', utf8.encode('code'));
      }
      final offers = <String>[];
      final line = await s.svc.checkNow((info, bad) => offers.add(info.version));
      if (folder) {
        expect(offers, isEmpty, reason: 'no Update now for a folder program');
        expect(line, 'reHLSW $next is available. ${plat.Updater.folderProgram}');
        expect(await s.svc.updates.install(plat.UpdateInfo(next, 'https://updates.example.org/rehlsw.exe', 10, 'ab')),
            plat.UpdateFlow.failed(plat.Updater.folderProgram));
        expect(s.fs.read('/app/rehlsw.exe'), utf8.encode('runner'));
      } else {
        expect(offers, [next]);
        expect(line, 'reHLSW $next is available.');
      }
    }
  });

  test('ridFor resolves win-x64, linux-x64, and linux-arm64', () {
    expect(AppServices.ridFor(const plat.SystemInfo('windows', '10.0', 'x64')), 'win-x64');
    expect(AppServices.ridFor(const plat.SystemInfo('linux', '6.8', 'x64')), 'linux-x64');
    expect(AppServices.ridFor(const plat.SystemInfo('linux', '6.8', 'arm64')), 'linux-arm64');
  });

  test('checkNow prioritizes packageManagedMessage over folderProgram on packaged Linux installs', () async {
    final key = plat.newP256Key();
    final next = '${int.parse(appVersion.split('.').first) + 1}.0.0';
    final bin = utf8.encode('linux runner');
    final list = plat.signedEnvelope(utf8.encode(jsonEncode({
      'schema': 1, 'version': next, 'published': '2026-11-30', 'until': '2027-05-29T00:00:00Z',
      'files': {'linux-x64': {'url': 'https://updates.example.org/rehlsw.tar.gz', 'size': bin.length, 'sha256': plat.sha256Hex(bin)}},
    })), key);

    final s = makeServices(
      ini: {'update.url': 'https://updates.example.org/update.json'},
      publicKey: plat.p256PublicKeyBase64(key),
      respond: (_) => plat.HttpAns.bytes(200, const {}, utf8.encode(list)),
      system: const plat.SystemInfo('linux', '6.8', 'x64'),
      exe: '/usr/lib/rehlsw/rehlsw',
    );
    s.fs.write('/usr/lib/rehlsw/rehlsw', bin);
    s.fs.write('/usr/lib/rehlsw/lib/libapp.so', utf8.encode('app'));
    s.fs.write('/usr/lib/rehlsw/.packaged', utf8.encode('package=deb\n'));

    final offers = <String>[];
    final line = await s.svc.checkNow((info, bad) => offers.add(info.version));
    expect(offers, isEmpty);
    expect(line, 'reHLSW $next is available. ${s.svc.updater.packageManagedMessage}');
    expect(line, contains('apt'));
  });

  test('Windows MSIX .packaged (package=msstore) disables auto and manual GitHub self-updates', () async {
    const exe = r'C:\Program Files\WindowsApps\triple030.reHLSW_1.1.0.0_x64__abc\rehlsw.exe';
    final s = makeServices(
      ini: {'update.url': 'https://updates.example.org/update.json'},
      system: const plat.SystemInfo('windows', '10.0.26100.0', 'x64'),
      exe: exe,
    );
    s.fs
      ..write(exe, utf8.encode('runner'))
      ..write(r'C:\Program Files\WindowsApps\triple030.reHLSW_1.1.0.0_x64__abc\data\app.so', utf8.encode('app'))
      ..write(r'C:\Program Files\WindowsApps\triple030.reHLSW_1.1.0.0_x64__abc\.packaged', utf8.encode('package=msstore\n'));

    expect(s.svc.updater.isPackageManaged, isTrue);
    expect(s.svc.updater.isMsStoreManaged, isTrue);
    expect(s.svc.updater.canCheck, isFalse);
    expect(s.svc.updater.canReplace, isFalse);

    s.svc.start();
    await s.timers.advance(const Duration(hours: 25));
    expect(s.seen, isEmpty);

    final offers = <String>[];
    final line = await s.svc.checkNow((info, bad) => offers.add(info.version));
    expect(offers, isEmpty);
    expect(s.seen, isEmpty);
    expect(line, contains('Microsoft Store'));
    s.svc.stop();
  });

  test('AppServices startup auto-check uses conditional GET with persisted update.etag and checkNow bypasses If-None-Match', () async {
    const updateUrl = 'https://updates.example.org/update.json';
    final key = plat.newP256Key();
    final exe = utf8.encode('runner');
    final upToDateList = plat.signedEnvelope(utf8.encode(jsonEncode({
      'schema': 1, 'version': appVersion, 'published': '2026-11-30', 'until': '2027-05-29T00:00:00Z',
      'files': {'win-x64': {'url': 'https://updates.example.org/rehlsw.exe', 'size': exe.length, 'sha256': plat.sha256Hex(exe)}},
    })), key);
    const etag = '"0x8DF62786B9D9873"';
    final storedEtag = plat.UpdateFlow.encodeEtag(
      currentVersion: appVersion,
      rid: 'win-x64',
      sourceUrl: updateUrl,
      verifiedAt: DateTime.utc(2026, 11, 29, 11),
      until: DateTime.utc(2027, 5, 29),
      rawEtag: etag,
    );
    final s = makeServices(
      ini: {
        'update.url': updateUrl,
        'update.lastCheck': DateTime.utc(2026, 11, 29, 11).toIso8601String(),
        'update.etag': storedEtag,
      },
      publicKey: plat.p256PublicKeyBase64(key),
      respond: (req) {
        if (req.headers['If-None-Match'] == etag) {
          return plat.HttpAns.bytes(304, const {'ETag': etag}, const []);
        }
        return plat.HttpAns.bytes(200, const {'ETag': etag}, utf8.encode(upToDateList));
      },
    );
    s.fs.write('/app/rehlsw.exe', exe);

    s.svc.start();
    await s.timers.advance(const Duration(seconds: 20));
    expect(s.seen.length, 1);
    expect(s.seen.single.headers['If-None-Match'], etag);
    expect(s.settings.get('update.etag'), storedEtag);

    final line = await s.svc.checkNow((_, _) {});
    expect(line, plat.UpdateFlow.upToDate(appVersion));
    expect(s.seen.length, 2);
    expect(s.seen.last.headers.containsKey('If-None-Match'), isFalse);
    expect(
      plat.UpdateFlow.decodeEtag(
        s.settings.get('update.etag'),
        currentVersion: appVersion,
        rid: 'win-x64',
        sourceUrl: updateUrl,
        now: s.clock.now(),
      ),
      etag,
    );
    s.svc.stop();
  });

  test('AppServices.checkNow while startup auto-check is in flight awaits it and runs fresh manual check', () async {
    const updateUrl = 'https://updates.example.org/update.json';
    final key = plat.newP256Key();
    final next = '${int.parse(appVersion.split('.').first) + 1}.0.0';
    final exe = utf8.encode('runner');
    final newerList = plat.signedEnvelope(utf8.encode(jsonEncode({
      'schema': 1, 'version': next, 'published': '2026-11-30', 'until': '2027-05-29T00:00:00Z',
      'files': {'win-x64': {'url': 'https://updates.example.org/rehlsw.exe', 'size': exe.length, 'sha256': plat.sha256Hex(exe)}},
    })), key);
    const etag = '"etag-prev"';
    final storedEtag = plat.UpdateFlow.encodeEtag(
      currentVersion: appVersion,
      rid: 'win-x64',
      sourceUrl: updateUrl,
      verifiedAt: DateTime.utc(2026, 11, 29, 11),
      until: DateTime.utc(2027, 5, 29),
      rawEtag: etag,
    );
    final autoGate = Completer<plat.HttpAns>();
    final s = makeServices(
      ini: {
        'update.url': updateUrl,
        'update.etag': storedEtag,
      },
      publicKey: plat.p256PublicKeyBase64(key),
      respond: (req) {
        if (req.headers['If-None-Match'] == etag) return autoGate.future;
        return plat.HttpAns.bytes(200, const {'ETag': '"etag-next"'}, utf8.encode(newerList));
      },
    );
    s.fs.write('/app/rehlsw.exe', exe);

    s.svc.start();
    await s.timers.advance(const Duration(seconds: 20));
    expect(s.seen.length, 1);

    final offers = <String>[];
    final checkFuture = s.svc.checkNow((info, _) => offers.add(info.version));
    autoGate.complete(plat.HttpAns.bytes(304, const {'ETag': etag}, const []));
    final line = await checkFuture;
    expect(line, plat.UpdateFlow.available(next));
    expect(offers, [next]);
    expect(s.seen.length, 2);
    expect(s.seen.last.headers.containsKey('If-None-Match'), isFalse);
    s.svc.stop();
  });
}

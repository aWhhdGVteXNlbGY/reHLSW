import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/debug_log_file.dart';
import 'package:rehlsw/core/error_log.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

void main() {
  tearDown(() {
    DebugLog.sink = null;
    DebugLog.resetOnce();
  });

  test('DebugLog is off by default and no-ops safely when disabled', () {
    expect(DebugLog.sink, isNull);
    expect(DebugLog.enabled, isFalse);
    expect(() => DebugLog.log('scan', 'refreshAll start game=counterstrike16 purge=true'), returnsNormally);
    expect(DebugLog.logOnce('k1', 'asset', 'miss kind=icon key=test'), isFalse);
  });

  test('DebugLogFile.resolvePath activates only on explicit flag or env var and normalizes separators', () {
    const userDir = '/tmp/rehlsw_user';
    final expectedDefault = DebugLogFile.normalizePath('$userDir${Platform.pathSeparator}debug.log');

    expect(DebugLogFile.resolvePath(const <String>[], const <String, String>{}, userDir: userDir), isNull);
    expect(
      DebugLogFile.resolvePath(const <String>['--dark'], const <String, String>{'REHLSW_DEBUG_LOG': '0'}, userDir: userDir),
      isNull,
    );
    expect(
      DebugLogFile.resolvePath(const <String>['--debug-log'], const <String, String>{}, userDir: userDir),
      expectedDefault,
    );
    expect(
      DebugLogFile.resolvePath(const <String>['--debug-log=/var/tmp/custom.log'], const <String, String>{}, userDir: userDir),
      DebugLogFile.normalizePath('/var/tmp/custom.log'),
    );
    expect(
      DebugLogFile.resolvePath(const <String>[], const <String, String>{'REHLSW_DEBUG_LOG': '1'}, userDir: userDir),
      expectedDefault,
    );
    expect(
      DebugLogFile.resolvePath(
        const <String>['--debug-log=/var/tmp/override.log'],
        const <String, String>{'REHLSW_DEBUG_LOG': '1'},
        userDir: userDir,
      ),
      DebugLogFile.normalizePath('/var/tmp/override.log'),
    );

    if (Platform.isWindows) {
      final mixed = DebugLogFile.resolvePath(
        const <String>['--debug-log'],
        const <String, String>{},
        userDir: r'C:/Users/Peer/Release/data/user',
      );
      expect(mixed, r'C:\Users\Peer\Release\data\user\debug.log');
      expect(mixed, isNot(contains('/')));
      expect(DebugLogFile.normalizePath(r'\\server/share/logs//debug.log'), r'\\server\share\logs\debug.log');
    }
  });

  test('DebugLogFile writes local timestamps and rotates to debug.prev.log at cap', () {
    final tmp = Directory.systemTemp.createTempSync('rehlsw_debug_log_test_');
    addTearDown(() {
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
    });
    final logPath = '${tmp.path}${Platform.pathSeparator}debug.log';
    final prevPath = DebugLogFile.prevPathOf(logPath);
    expect(prevPath, '${tmp.path}${Platform.pathSeparator}debug.prev.log');

    final fixedNow = DateTime(2026, 12, 27, 19, 5, 9, 42);
    final writer = DebugLogFile(logPath, maxBytes: 220, now: () => fixedNow)..attach();
    addTearDown(writer.close);

    expect(DebugLog.enabled, isTrue);
    DebugLog.log('live', '1.2.3.4:27015 ok ping=14ms info=yes players=8 rules=32 chal=cached burstPkts=2 rtt=16ms');

    final firstContent = File(logPath).readAsStringSync();
    expect(
      firstContent,
      '2026-12-27 19:05:09.042 [live] 1.2.3.4:27015 ok ping=14ms info=yes players=8 rules=32 chal=cached burstPkts=2 rtt=16ms\n',
    );

    // Write additional lines to exceed maxBytes (220) and trigger rotation.
    DebugLog.log('scan', 'refreshAll start game=counterstrike16 purge=true');
    DebugLog.log('scan', 'refreshAll done game=counterstrike16 listed=50 answered=48 silent=2 elapsed=1200ms');

    expect(File(prevPath).existsSync(), isTrue);
    expect(File(logPath).existsSync(), isTrue);
    expect(File(prevPath).readAsStringSync(), contains('1.2.3.4:27015 ok'));
    expect(File(logPath).readAsStringSync(), contains('refreshAll done'));
    expect(File(logPath).lengthSync(), lessThanOrEqualTo(220));

    writer.close();
    expect(DebugLog.enabled, isFalse);
  });

  test('DebugLog.scrub, safeVal, logOnce, and ErrorLog mirror work cleanly', () {
    const raw =
        'connect 1.2.3.4:27015 +password hunter2 -password "my secret" '
        'rcon_password superrcon sv_password=clanpass '
        'url=https://api.steampowered.com/test?key=0123456789ABCDEF0123456789ABCDEF&limit=10 '
        'REHLSW_STEAM_KEY=FEDCBA9876543210 Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.payload.sig '
        'token=tok_live_987654321 api_key=key_abc123\nnextline';

    final clean = DebugLog.scrub(raw);
    expect(clean, isNot(contains('hunter2')));
    expect(clean, isNot(contains('my secret')));
    expect(clean, isNot(contains('superrcon')));
    expect(clean, isNot(contains('clanpass')));
    expect(clean, isNot(contains('0123456789ABCDEF0123456789ABCDEF')));
    expect(clean, isNot(contains('FEDCBA9876543210')));
    expect(clean, isNot(contains('eyJhbGciOiJIUzI1NiJ9')));
    expect(clean, isNot(contains('tok_live_987654321')));
    expect(clean, isNot(contains('key_abc123')));
    expect(clean, isNot(contains('\n')));

    // Safe diagnostic metadata remains intact.
    expect(clean, contains('connect 1.2.3.4:27015'));
    expect(clean, contains('&limit=10'));
    expect(clean, contains('nextline'));

    expect(DebugLog.safeVal('steam.key', 'SECRET123'), '***');
    expect(DebugLog.safeVal('rcon.pass', 'hunter2'), '***');
    expect(DebugLog.safeVal('ui.skin', 'reHLSW'), 'reHLSW');

    final seen = <(String, String)>[];
    DebugLog.sink = (tag, msg) => seen.add((tag, msg));
    expect(DebugLog.logOnce('asset:icon:foo', 'asset', 'miss kind=icon key=foo'), isTrue);
    expect(DebugLog.logOnce('asset:icon:foo', 'asset', 'miss kind=icon key=foo'), isFalse);
    expect(seen.length, 1);

    final errLog = ErrorLog()
      ..onAdd = (line) {
        if (DebugLog.enabled) DebugLog.log('err', line);
      };
    errLog.add('sample error with rcon_password mysecret');
    expect(seen.last.$1, 'err');
    expect(seen.last.$2, isNot(contains('mysecret')));
  });
}

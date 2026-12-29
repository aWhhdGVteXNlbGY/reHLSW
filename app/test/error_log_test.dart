// errors.log hides the join passwords of the session (16 X40).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/error_log.dart';
import 'package:rehlsw/core/join.dart';
import 'package:rehlsw/core/rcon.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'support.dart';

class _Ui implements JoinUi {
  @override
  Future<String> ask(String title, String text, List<String> buttons) async => 'Cancel';
  @override
  Future<(JoinEntry, bool)?> choose(String game, List<JoinEntry?> rows) async => null;
  @override
  void clipboard(String text) {}

  @override
  Future<(String, bool)> askRemember(String title, String text, List<String> buttons) async => ('Cancel', false);
  @override
  Future<String?> note(String title, List<String> lines, {String? button}) async => null;
  @override
  Future<PasswordReply?> password(JoinRow row, {required bool saveTicked}) async => null;
}

void main() {
  test('errors.log never shows a join password; a disposed join stops redacting', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-errlog');
    addTearDown(() => dir.deleteSync(recursive: true));
    final jc = JoinController(model: model(), ui: _Ui(), launcher: FakeLauncher(), store: MemStore(), system: FakeSystem());
    jc.log.hide('hunter2 x');
    final log = ErrorLog()..path = '${dir.path}${Platform.pathSeparator}errors.log';
    log.add('connect +password hunter2 x failed; url pw=hunter2%20x');
    final text = File(log.path!).readAsStringSync();
    expect(text, isNot(contains('hunter2')));
    expect(text, contains('****'));
    jc.dispose();
    expect(logRedactors, isEmpty);
  });

  test('errors.log redacts Steam API key query strings and RCON passwords (audit 2026-12-01)', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-errlog2');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = ErrorLog()..path = '${dir.path}${Platform.pathSeparator}errors.log';
    log.add('HttpException: https://api.steampowered.com/IGameServersService/GetServerList/v1/?key=0123456789ABCDEF&limit=100');
    final rc = RconController(
      catalog: model().catalog,
      store: MemStore(),
      open: (_, _, _, _, {String user = ''}) => throw const RconError('test'),
    )..prefill(password: 'rconSecret99', draft: '', tab: 0);
    log.add('uncaught rcon error with rconSecret99 inside');
    final text = File(log.path!).readAsStringSync();
    expect(text, isNot(contains('0123456789ABCDEF')));
    expect(text, contains('key=****'));
    expect(text, isNot(contains('rconSecret99')));
    rc.dispose();
    expect(logRedactors, isEmpty);
  });

  test('M12: redactAll and JoinLog hide urlQuery password= and ServerPassword= values including stripped forms', () {
    expect(
      redactAll('join 198.51.100.8:7777?password=abc123 and unreal://1.2.3.4:7777?a=1&ServerPassword=topSecret'),
      'join 198.51.100.8:7777?password=**** and unreal://1.2.3.4:7777?a=1&ServerPassword=****',
    );
    final jc = JoinController(model: model(), ui: _Ui(), launcher: FakeLauncher(), store: MemStore(), system: FakeSystem());
    jc.log.hide('abc&123');
    expect(redactAll('log line with stripped abc123 token'), 'log line with stripped **** token');
    jc.dispose();
    expect(logRedactors, isEmpty);
  });

  test('errors.log refuses writing or deleting when target file or parent dir is a symlink', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-errlog-link');
    addTearDown(() => dir.deleteSync(recursive: true));
    final victim = File('${dir.path}${Platform.pathSeparator}victim.txt')..writeAsStringSync('keep');
    final linkPath = '${dir.path}${Platform.pathSeparator}errors.log';
    var createdFileLink = false;
    try {
      Link(linkPath).createSync(victim.path);
      createdFileLink = true;
    } on FileSystemException {
      // Unprivileged Windows without Developer Mode may refuse file symlinks.
    }
    if (createdFileLink) {
      final log = ErrorLog()..path = linkPath;
      log.add('should not be written through symlink');
      expect(victim.readAsStringSync(), 'keep');
    }

    final realSub = Directory('${dir.path}${Platform.pathSeparator}real_sub')..createSync();
    final dirLinkPath = '${dir.path}${Platform.pathSeparator}dir_link';
    var createdDirLink = false;
    try {
      Link(dirLinkPath).createSync(realSub.path);
      createdDirLink = true;
    } on FileSystemException {
      // Skip if OS refuses directory link creation.
    }
    if (createdDirLink) {
      final target = '$dirLinkPath${Platform.pathSeparator}errors.log';
      final log = ErrorLog()..path = target;
      log.add('should not be written through parent symlink');
      expect(File('${realSub.path}${Platform.pathSeparator}errors.log').existsSync(), isFalse);
    }
  });

  test('errors.log rotates to errors.prev.log at maxBytes instead of deleting all history', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-errlog-rotate');
    addTearDown(() => dir.deleteSync(recursive: true));
    final logPath = '${dir.path}${Platform.pathSeparator}errors.log';
    final prevPath = '${dir.path}${Platform.pathSeparator}errors.prev.log';
    final log = ErrorLog(maxBytes: 120)..path = logPath;

    log.add('first entry ${'a' * 130}');
    expect(File(logPath).existsSync(), isTrue);
    expect(File(prevPath).existsSync(), isFalse);

    log.add('second entry after rotation');
    expect(File(prevPath).existsSync(), isTrue);
    expect(File(prevPath).readAsStringSync(), contains('first entry'));
    expect(File(logPath).readAsStringSync(), contains('second entry after rotation'));
    expect(File(logPath).readAsStringSync(), isNot(contains('first entry')));
  });
}

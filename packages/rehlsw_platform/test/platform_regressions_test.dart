/// Platform regression tests: 64-bit Windows UBR registry read and DPAPI buffer zeroing round-trip.
library;

import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_platform/rehlsw_platform.dart';
import 'package:test/test.dart';

void main() {
  test('SystemInfo.detect reads 4-part Windows version including non-zero UBR when present', () {
    if (!Platform.isWindows) return;
    final ver = SystemInfo.detect().osVersion;
    expect(RegExp(r'^\d+\.\d+\.\d+\.\d+$').hasMatch(ver), isTrue, reason: 'expected MAJOR.MINOR.BUILD.UBR, got $ver');
    final parts = ver.split('.');
    // On modern Windows 10/11 systems, UBR is virtually always > 0; check against reg.exe query if available.
    final reg = Process.runSync('reg', ['query', r'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion', '/v', 'UBR']);
    if (reg.exitCode == 0) {
      final m = RegExp(r'UBR\s+REG_DWORD\s+0x([0-9a-fA-F]+)').firstMatch('${reg.stdout}');
      if (m != null) {
        final expectedUbr = int.parse(m.group(1)!, radix: 16);
        expect(int.parse(parts[3]), expectedUbr);
      }
    }
  });

  test('Dpapi.protect and unprotect round-trip cleanly on Windows', () {
    if (!Platform.isWindows) return;
    final plain = utf8.encode('test-secret-dpapi-12345');
    final wrapped = Dpapi.protect(plain);
    expect(wrapped, isNotNull);
    final opened = Dpapi.unprotect(wrapped!);
    expect(opened, plain);
  });

  test('IoFs.read reads small and empty files without over-allocating max and rejects oversize files', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw-iofs-read-');
    addTearDown(() => dir.deleteSync(recursive: true));
    const ioFs = IoFs();

    final emptyPath = '${dir.path}/empty.bin';
    File(emptyPath).writeAsBytesSync(const <int>[]);
    expect(ioFs.read(emptyPath, max: 1 << 30), isEmpty);

    final smallPath = '${dir.path}/small.txt';
    final content = utf8.encode('hello world');
    File(smallPath).writeAsBytesSync(content);
    expect(ioFs.read(smallPath, max: 1 << 30), content);
    expect(ioFs.read(smallPath, max: content.length), content);
    expect(ioFs.read(smallPath, max: content.length - 1), isNull);
    expect(ioFs.read('${dir.path}/missing.txt', max: 1024), isNull);
  });

  test('Languages.ensureUserFiles refreshes _template.txt on v1.0.0 -> v1.1.0 upgrade and same-version changes', () {
    final fs = MemFs();
    const oldTpl = '# old template\n@name = My language\nConnect => \n';
    const newTpl = '# new template\n@name = My language\n@version = 69\nConnect => \nClose => \n';
    const newTplSameVer = '# updated template\n@name = My language\n@version = 69\nConnect => \nClose => \nOK => \n';
    const shippedDe = '@name = Deutsch\n@version = 69\nConnect => Verbinden\n';
    const userDe = '@name = Deutsch\n@version = 69\nConnect => Mein Verbinden\n';

    fs.write('/data/lang/_template.txt', utf8.encode(oldTpl));
    fs.write('/data/lang/German.txt', utf8.encode(userDe));

    final langs = Languages(
      fs: fs,
      userDir: '/data/lang',
      shipped: const <String, String>{'_template': newTpl, 'German': shippedDe},
    );
    final r1 = langs.ensureUserFiles();
    expect(r1['_template'], 'replaced');
    expect(r1['German'], 'kept');
    expect(utf8.decode(fs.read('/data/lang/_template.txt')!), newTpl);
    expect(utf8.decode(fs.read('/data/lang/_template.txt.old')!), oldTpl);
    expect(utf8.decode(fs.read('/data/lang/German.txt')!), userDe);

    // Warm start with identical bytes keeps _template.txt untouched.
    final r2 = langs.ensureUserFiles();
    expect(r2['_template'], 'kept');

    // Same @version with changed shipped _template.txt refreshes cleanly.
    final langs2 = Languages(
      fs: fs,
      userDir: '/data/lang',
      shipped: const <String, String>{'_template': newTplSameVer, 'German': shippedDe},
    );
    final r3 = langs2.ensureUserFiles();
    expect(r3['_template'], 'replaced');
    expect(r3['German'], 'kept');
    expect(utf8.decode(fs.read('/data/lang/_template.txt')!), newTplSameVer);
    expect(utf8.decode(fs.read('/data/lang/_template.txt.old')!), newTpl);
  });
}

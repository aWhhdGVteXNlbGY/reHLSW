/// Hand cases of 08-library paths the golden data does not reach: a client install from download to start settings, the release
/// facts of GitHub with their cache, the runtime installer flow, the registry scan, own icons.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/io.dart';
import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/catalog_adapter.dart' show shippedCatalog;
import 'golden/library_adapter.dart' show MemTransport, answer, decodePng, versionExe;
import 'golden/runner.dart' show repoRoot;

/// A zip of (name, bytes, deflate) entries.
Uint8List makeZip(List<(String, List<int>, bool)> files) {
  final out = BytesBuilder(), cd = BytesBuilder();
  ByteData le(int n) => ByteData(n);
  for (final (name, data, deflate) in files) {
    final packed = deflate ? ZLibCodec(raw: true).encode(data) : data;
    final nb = utf8.encode(name);
    final off = out.length;
    final h = le(30)
      ..setUint32(0, 0x04034b50, Endian.little)
      ..setUint16(8, deflate ? 8 : 0, Endian.little)
      ..setUint32(18, packed.length, Endian.little)
      ..setUint32(22, data.length, Endian.little)
      ..setUint16(26, nb.length, Endian.little);
    out
      ..add(h.buffer.asUint8List())
      ..add(nb)
      ..add(packed);
    final c = le(46)
      ..setUint32(0, 0x02014b50, Endian.little)
      ..setUint16(10, deflate ? 8 : 0, Endian.little)
      ..setUint32(20, packed.length, Endian.little)
      ..setUint32(24, data.length, Endian.little)
      ..setUint16(28, nb.length, Endian.little)
      ..setUint32(42, off, Endian.little);
    cd
      ..add(c.buffer.asUint8List())
      ..add(nb);
  }
  final cdBytes = cd.takeBytes();
  final e = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint16(8, files.length, Endian.little)
    ..setUint16(10, files.length, Endian.little)
    ..setUint32(12, cdBytes.length, Endian.little)
    ..setUint32(16, out.length, Endian.little);
  out
    ..add(cdBytes)
    ..add(e.buffer.asUint8List());
  return out.takeBytes();
}

void main() {
  test('08 G12: a Sven Co-op entry of the old form (Half-Life, Steam app 225840) becomes the game Sven Co-op with its options', () {
    final fs = MemLibFs();
    final lib = Library(fs, 'C:/d');
    fs.put(lib.file, utf8.encode(jsonEncode([
        {'Id': '11111111-1111-4111-8111-111111111111', 'Title': 'Sven Co-op (Steam)', 'GameKey': 'halflife_steam', 'SteamAppId': 225840, 'LaunchOptions': '-game svencoop -console -novid'},
        {'Id': '22222222-2222-4222-8222-222222222222', 'Title': 'My Sven', 'GameKey': 'halflife_steam', 'SteamAppId': 225840, 'LaunchOptions': '-novid'},
        {'Id': '33333333-3333-4333-8333-333333333333', 'Title': 'Half-Life', 'GameKey': 'halflife_steam', 'SteamAppId': 70, 'LaunchOptions': '-game svencoop'},
        {'Id': '44444444-4444-4444-8444-444444444444', 'Title': 'Sven', 'GameKey': 'halflife_steam', 'SteamAppId': 225840,
          'LaunchOptions': '-console  +name "A  B" -game SvenCoop -dev'},
        {'Id': '55555555-5555-4555-8555-555555555555', 'Title': 'Sven Co-op (WON 1.1.1.0)', 'GameKey': 'halflife_won', 'SteamAppId': 0,
          'LaunchOptions': '-game SvenCoop -console'},
      ])));
    lib.load();
    final a = lib.byId('11111111-1111-4111-8111-111111111111')!, b = lib.byId('22222222-2222-4222-8222-222222222222')!, c = lib.byId('33333333-3333-4333-8333-333333333333')!;
    expect([a.gameKey, a.title, a.launchOptions], ['svencoop', 'Sven Co-op', '-console -novid']);
    expect([b.gameKey, b.title, b.launchOptions], ['svencoop', 'My Sven', '-novid']);
    expect([c.gameKey, c.launchOptions], ['halflife_steam', '-game svencoop'], reason: 'the old mod on Half-Life stays');
    final d = lib.byId('44444444-4444-4444-8444-444444444444')!, e = lib.byId('55555555-5555-4555-8555-555555555555')!;
    expect([d.gameKey, d.launchOptions], ['svencoop', '-console  +name "A  B" -dev'], reason: 'only the pair goes, the rest unchanged');
    expect([e.gameKey, e.title, e.launchOptions], ['halflife_won', 'Sven Co-op (WON 1.1.1.0)', '-game SvenCoop -console']);
    // idempotent: saved and read again, nothing changes and nothing is lost
    lib.save();
    final again = Library(fs, 'C:/d')..load();
    expect(again.entries.length, 5);
    expect([for (final x in again.entries) [x.gameKey, x.title, x.launchOptions]],
        [for (final x in lib.entries) [x.gameKey, x.title, x.launchOptions]]);
  });

  test('_svenCoop skips manual entries, renamed entries, and local hl.exe / hl_linux paths', () {
    final fs = MemLibFs();
    final lib = Library(fs, 'C:/d2');
    fs.put(
      lib.file,
      utf8.encode(
        jsonEncode([
          {
            'Id': '11111111-1111-4111-8111-000000000001',
            'Title': 'Sven Co-op (Steam)',
            'GameKey': 'halflife_steam',
            'SteamAppId': 225840,
            'LaunchOptions': '-game svencoop',
            'Manual': true,
          },
          {
            'Id': '11111111-1111-4111-8111-000000000002',
            'Title': 'Sven Co-op (Steam)',
            'GameKey': 'halflife_steam',
            'SteamAppId': 225840,
            'LaunchOptions': '-game svencoop',
          },
          {
            'Id': '11111111-1111-4111-8111-000000000003',
            'Title': 'Sven Co-op (Steam)',
            'GameKey': 'halflife_steam',
            'SteamAppId': 225840,
            'ExePath': r'C:\Steam\steamapps\common\Half-Life\hl.exe',
            'LaunchOptions': '-game svencoop -console',
          },
          {
            'Id': '11111111-1111-4111-8111-000000000004',
            'Title': 'Sven Co-op (Steam)',
            'GameKey': 'halflife_steam',
            'SteamAppId': 225840,
            'ExePath': '/home/u/.steam/steam/steamapps/common/Half-Life/hl_linux',
            'LaunchOptions': '-game svencoop',
          },
        ]),
      ),
    );
    fs.put(lib.aliasFile, utf8.encode(jsonEncode({'11111111-1111-4111-8111-000000000002': 'Renamed Sven'})));
    lib.load();
    for (final e in lib.entries) {
      expect(e.gameKey, 'halflife_steam', reason: e.id);
      expect(e.launchOptions, contains('-game svencoop'), reason: e.id);
    }
  });

  dedupeTests();
  streamTests();
  group('client install', () {
    test('download checked, zip staged, programs kept out of extras, start settings written once', () async {
      final client = makeZip([
        ('ioq3/ioquake3.exe', [0x4D, 0x5A, 1, 2], false),
        ('ioq3/baseq3/readme.txt', utf8.encode('read me' * 20), true),
      ]);
      final extra = makeZip([
        ('pk3s/baseq3/pak9.pk3', utf8.encode('PK pak'), false),
        ('pk3s/baseq3/evil.dll', [0x4D, 0x5A], false),
        ('pk3s/baseq3/disguised.pk3', [0x4D, 0x5A, 0, 0], false),
        ('pk3s/x.exe.', [1], false),
      ]);
      final tr = MemTransport({
        'https://github.com/dl/client.zip': (h) => answer(200, client),
        'https://github.com/dl/extra.zip': (h) => answer(200, extra),
        'https://github.com/dl/wrong.zip': (h) => answer(200, extra),
      });
      final d = Downloader(tr);
      final a = ReleaseAsset(url: 'https://github.com/dl/client.zip', size: client.length, sha256: sha256Hex(client), name: 'client.zip');
      final (bytes, check) = await fetchChecked(d, a);
      expect(check, 'SHA-256');
      final wrong = ReleaseAsset(url: 'https://github.com/dl/wrong.zip', size: extra.length, sha256: '0' * 64, name: 'wrong.zip');
      expect(() => fetchChecked(d, wrong), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('differs from the announced one'))));
      expect(() => fetchChecked(d, const ReleaseAsset(url: 'https://github.com/dl/client.zip', size: 1, name: 'n')),
          throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('lists no checksum'))));
      expect(() => fetchChecked(d, ReleaseAsset(url: a.url, size: client.length - 5, sha256: a.sha256, name: 'c')), throwsA(isA<DownloadRefused>()));

      final fs = MemLibFs()..put(r'C:\G\Quake3\baseq3\mine.cfg', utf8.encode('own'));
      const target = r'C:\G\Quake3';
      final st = StagedFiles(fs, target);
      expect(st.addZip(bytes, ClientItem(name: 'Client', strip: 1, required: true), lanInflate, allowPrograms: true), 2);
      expect(st.addZip(extra, ClientItem(name: 'Extras', strip: 1), lanInflate), 1);
      expect(fs.exists(r'C:\G\Quake3\ioquake3.exe'), isFalse, reason: 'nothing in before the commit');
      st.commit();
      expect(fs.files(target), ['ioquake3.exe']);
      expect(fs.files(r'C:\G\Quake3\baseq3'), ['mine.cfg', 'pak9.pk3', 'readme.txt']);
      expect(utf8.decode(fs.read(r'C:\G\Quake3\baseq3\mine.cfg', max: 10)!), 'own', reason: 'the user\'s own files stay');
      expect(fs.dirExists(r'C:\G\Quake3.part'), isFalse);
      // an extra never replaces a program
      final evil = makeZip([('ioquake3.exe', utf8.encode('text now'), false)]);
      final st2 = StagedFiles(fs, target);
      expect(st2.addZip(evil, ClientItem(name: 'E'), lanInflate), 0, reason: 'a program name is not taken from an extra');
      expect(() => StagedFiles(fs, target).addFile('ioquake3.exe', utf8.encode('x')), throwsA(isA<DownloadRefused>()));
      // a broken zip changes nothing
      final st3 = StagedFiles(fs, target);
      expect(() => st3.addZip(Uint8List.fromList([1, 2, 3]), ClientItem(name: 'B'), lanInflate), throwsA(isA<DownloadRefused>()));
      st3.abort();
      expect(fs.files(target), ['ioquake3.exe']);

      final m = parseManifests(
          'game: quake3\nname: T\nexe: ioquake3.exe\noptions: -nointro\nconnect: +connect <ADDRPORT>\npreset-file: baseq3/autoexec.cfg\npreset-prefix: seta\npreset:\n  com_hunkmegs: 256\n  bad key: x\nitems:\n  - name: C\n    url: https://github.com/o/r/releases/download/v1.0/c.zip\n    sha256: ${'a' * 64}\n    required: yes\n',
          'q.yml',
          'windows').single;
      final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000001')..path = target;
      final log = afterInstall(fs, g, m);
      expect(g.launchOptions, '-nointro');
      expect(g.connectArgs, '+connect <ADDRPORT>');
      expect(utf8.decode(fs.read(r'C:\G\Quake3\baseq3\autoexec.cfg', max: 1000)!), contains('seta com_hunkmegs "256"'));
      expect(log.any((l) => l.startsWith('Start settings')), isTrue);
      afterInstall(fs, g, m);
      expect(g.launchOptions, '-nointro', reason: 'options added once');
    });

    test('Doom: the first iwad found becomes -iwad', () {
      final fs = MemLibFs()
        ..put('C:/D/freedoom2.wad', [1])
        ..put('C:/D/DOOM2.WAD', [1]);
      final m = parseManifests(
              'game: doom\nname: X\nexe: x.exe\niwads: doom2.wad freedoom2.wad\nitems:\n  - name: C\n    url: https://github.com/o/r/releases/download/v1.0/c.zip\n    sha256: ${'a' * 64}\n    required: yes\n',
              'd.yml',
              'windows')
          .single;
      final g = LibraryEntry(id: '00000000-0000-0000-0000-000000000001')..path = 'C:/D';
      afterInstall(fs, g, m);
      expect(g.launchOptions, '-iwad doom2.wad');
      expect(g.joinParams, ['-iwad doom2.wad']);
    });

    test('the disk size of an item from two exact range parts and skips non-ZIP archives', () async {
      final zip = makeZip([('a/x.pk3', List.filled(100, 1), false), ('a/y.exe', List.filled(50, 1), false)]);
      final d = Downloader(_RangeTransport(zip));
      final a = ReleaseAsset(url: 'https://github.com/z.zip', size: zip.length, sha256: 'x', name: 'z.zip');
      expect(await diskSizeOf(d, ClientItem(name: 'i'), a), 100);
      expect(await diskSizeOf(d, ClientItem(name: 'i'), a, allowPrograms: true), 150);

      var hits = 0;
      final countDl = Downloader(MemTransport({'https://github.com/x': (_) {
        hits++;
        return answer(206, Uint8List(0));
      }}));
      for (final nonZip in const ['xash3d.7z', 'client.tar.gz', 'client.tar.xz', 'game.AppImage']) {
        final asset = ReleaseAsset(url: 'https://github.com/x', size: 100000, sha256: 'x', name: nonZip);
        expect(await diskSizeOf(countDl, ClientItem(name: 'i'), asset), isNull, reason: nonZip);
      }
      expect(hits, 0, reason: 'non-ZIP assets must not issue Range GET requests');
    });

    test('Library.listRows disambiguates identical (title, note) installs by shortest distinguishing folder', () {
      final fs = MemLibFs();
      final lib = Library(fs, 'C:/user')
        ..entries.addAll([
          LibraryEntry(id: '11111111-0000-4000-8000-000000000001')
            ..title = 'Quake 3 Arena'
            ..gameKey = 'quake3'
            ..path = r'C:\Games\Quake3Arena'
            ..exePath = r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe'
            ..clientName = 'ioquake3',
          LibraryEntry(id: '11111111-0000-4000-8000-000000000002')
            ..title = 'Quake 3 Arena'
            ..gameKey = 'quake3'
            ..path = r'C:\Games\Quake-3'
            ..exePath = r'C:\Games\Quake-3\ioquake3.x86_64.exe'
            ..clientName = 'ioquake3',
        ]);
      final rows = lib.listRows();
      expect(rows.length, 2);
      expect(rows.map((r) => '${r.title} | ${r.note}').toList(), [
        'Quake 3 Arena | ioquake3 (Quake-3)',
        'Quake 3 Arena | ioquake3 (Quake3Arena)',
      ]);
    });

    test('Library.listRows never appends identical folder tags when colliding entries share the same path', () {
      final fs = MemLibFs();
      final lib = Library(fs, 'C:/user')
        ..entries.addAll([
          LibraryEntry(id: '11111111-0000-4000-8000-000000000011')
            ..title = 'Counter-Strike 1.6'
            ..gameKey = 'counterstrike16'
            ..path = r'C:\Games\CounterStrike16'
            ..exePath = r'C:\Games\CounterStrike16\xash3d.exe'
            ..launchOptions = '-game cstrike'
            ..clientName = 'Xash3D FWGS',
          LibraryEntry(id: '11111111-0000-4000-8000-000000000012')
            ..title = 'Counter-Strike 1.6'
            ..gameKey = 'halflife_xash3d'
            ..path = r'C:\Games\CounterStrike16'
            ..exePath = r'C:\Games\CounterStrike16\xash3d.exe'
            ..launchOptions = '-game cstrike'
            ..clientName = 'Xash3D FWGS',
        ]);
      final identicalRows = lib.listRows();
      expect(identicalRows.length, 2);
      expect(identicalRows.map((r) => r.note).toList(), ['Xash3D FWGS', 'Xash3D FWGS']);

      // When one entry has an empty mod and the other has -game cstrike in the same folder,
      // only the mod entry receives its mod tag instead of repeating the folder name on both.
      lib.entries.first.launchOptions = '';
      final diffModRows = lib.listRows();
      expect(diffModRows.map((r) => r.note).toList(), ['Xash3D FWGS', 'Xash3D FWGS (cstrike)']);

      // 3-way mixed collision: (dirA, ''), (dirA, 'cstrike'), (dirB, 'cstrike') disambiguates cleanly
      // via folder + mod instead of collapsing all tags to empty.
      lib.entries.add(
        LibraryEntry(id: '11111111-0000-4000-8000-000000000014')
          ..title = 'Counter-Strike 1.6'
          ..gameKey = 'counterstrike16'
          ..path = r'C:\Games\CounterStrike16Alt'
          ..exePath = r'C:\Games\CounterStrike16Alt\xash3d.exe'
          ..launchOptions = '-game cstrike'
          ..clientName = 'Xash3D FWGS',
      );
      final mixedRows = lib.listRows();
      expect(mixedRows.map((r) => r.note).toList(), [
        'Xash3D FWGS (CounterStrike16)',
        'Xash3D FWGS (CounterStrike16, cstrike)',
        'Xash3D FWGS (CounterStrike16Alt, cstrike)',
      ]);
    });

    test('afterInstall merges new manifest flags without duplicating already present flags', () {
      final fs = MemLibFs();
      final m = parseManifests(
              'game: counterstrike16\nname: Xash3D FWGS\nexe: xash3d.exe\noptions: -game cstrike -nointro -console +http_useragent Half-Life\nitems:\n  - name: C\n    url: https://github.com/o/r/releases/download/v1.0/c.zip\n    sha256: ${'a' * 64}\n    required: yes\n',
              'cs.yml',
              'windows')
          .single;
      final g = LibraryEntry(id: '11111111-0000-4000-8000-000000000013')
        ..path = r'C:\Games\CounterStrike16'
        ..launchOptions = '-game cstrike -nointro -console';
      afterInstall(fs, g, m);
      expect(g.launchOptions, '-game cstrike -nointro -console +http_useragent Half-Life');
      afterInstall(fs, g, m);
      expect(g.launchOptions, '-game cstrike -nointro -console +http_useragent Half-Life');

      // Token-aware matching does not false-match substrings (-nointro2) and merges multiple +set cvars cleanly.
      final mSet = parseManifests(
              'game: quakeworld\nname: ezQuake\nexe: ezquake.exe\noptions: -nointro +set cl_onload console +set com_maxfps 125\nitems:\n  - name: C\n    url: https://github.com/o/r/releases/download/v1.0/c.zip\n    sha256: ${'a' * 64}\n    required: yes\n',
              'qw.yml',
              'windows')
          .single;
      final g2 = LibraryEntry(id: '11111111-0000-4000-8000-000000000015')
        ..path = r'C:\Games\QW'
        ..launchOptions = '-nointro2 +set r_mode 6';
      afterInstall(fs, g2, mSet);
      expect(g2.launchOptions, '-nointro2 +set r_mode 6 -nointro +set cl_onload console +set com_maxfps 125');
      afterInstall(fs, g2, mSet);
      expect(g2.launchOptions, '-nointro2 +set r_mode 6 -nointro +set cl_onload console +set com_maxfps 125');
    });
  });

  group('release facts', () {
    String rel(String tag, List<Map<String, Object?>> assets) => jsonEncode({'tag_name': tag, 'published_at': '2026-11-01T00:00:00Z', 'assets': assets});
    Map<String, Object?> asset(String name, {String digest = '', String url = ''}) =>
        {'name': name, 'size': 10, 'browser_download_url': url.isEmpty ? 'https://github.com/o/r/releases/download/v2/$name' : url, if (digest.isNotEmpty) 'digest': digest};

    test('newest release: asked once in 5 minutes, kept an hour, asked again with ETag, the old copy when GitHub fails (08 G30)', () async {
      var now = 0;
      var answers = 0;
      String? etagSeen;
      var down = false;
      final tr = MemTransport({
        'https://api.github.com/repos/o/r/releases/latest': (h) {
          answers++;
          etagSeen = h['if-none-match'];
          if (down) return answer(500, const []);
          if (etagSeen == '"e1"') return answer(304, const []);
          return answer(200, utf8.encode(rel('v2', [asset('c-1.2.zip', digest: 'sha256:${'A' * 64}'), asset('other.zip')])), headers: {'etag': '"e1"'});
        },
      });
      final fs = MemLibFs();
      final r = ReleaseResolver(tr, fs, 'C:/cache/releases', nowMs: () => now);
      final a = await r.resolve('github:o/r/c-*.zip');
      expect([a.name, a.release, a.sha256, a.published, a.size], ['c-1.2.zip', 'v2', 'a' * 64, '2026-11-01', 10]);
      await r.resolve('github:o/r/c-*.zip');
      expect(answers, 1, reason: 'one question per 5 minutes');
      now += 30 * 60000;
      await ReleaseResolver(tr, fs, 'C:/cache/releases', nowMs: () => now).resolve('github:o/r/c-*.zip');
      expect(answers, 1, reason: 'the disk copy is fresh for an hour');
      now += 31 * 60000;
      await ReleaseResolver(tr, fs, 'C:/cache/releases', nowMs: () => now).resolve('github:o/r/c-*.zip');
      expect([answers, etagSeen], [2, '"e1"']);
      down = true;
      now += 2 * 3600000;
      final old = await ReleaseResolver(tr, fs, 'C:/cache/releases', nowMs: () => now).resolve('github:o/r/c-*.zip');
      expect(old.release, 'v2', reason: 'GitHub fails: the copy of before');
      now += 31 * 24 * 3600000;
      expect(() => ReleaseResolver(tr, fs, 'C:/cache/releases', nowMs: () => now).resolve('github:o/r/c-*.zip'), throwsA(isA<DownloadRefused>()),
          reason: 'older than 30 days is not used');
    });

    test('pins, foreign addresses, two matches, rate limit', () async {
      final tr = MemTransport({
        'https://api.github.com/repos/o/r/releases/tags/v1': (h) => answer(200, utf8.encode(rel('v1', [asset('c.zip', digest: 'sha256:${'b' * 64}')]))),
        'https://api.github.com/repos/o/two/releases/latest': (h) => answer(200, utf8.encode(rel('v1', [asset('c-1.zip'), asset('c-2.zip')]))),
        'https://api.github.com/repos/o/evil/releases/latest': (h) => answer(200, utf8.encode(rel('v1', [asset('c.zip', url: 'https://evil.example/c.zip')]))),
        'https://api.github.com/repos/o/lim/releases/latest': (h) => answer(403, const [], headers: {'x-ratelimit-reset': '600'}),
        'https://api.github.com/repos/o/nosha/releases/tags/v3': (h) => answer(200, utf8.encode(rel('v3', [asset('c.zip')]))),
        'https://github.com/o/nosha/releases/download/v3/c.zip': (h) => answer(200, Uint8List(10)),
      });
      final r = ReleaseResolver(tr, MemLibFs(), 'C:/c', nowMs: () => 0);
      expect((await r.resolve('github:o/r/c.zip@v1')).sha256, 'b' * 64);
      expect(() => r.resolve('github:o/r/c*.zip@v1#${'c' * 64}'), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('differs'))));
      expect(() => r.resolve('github:o/two/c-*.zip'), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('matches 2 files'))));
      expect(() => r.resolve('github:o/evil/c.zip'), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('outside GitHub'))));
      expect(() => r.resolve('github:o/lim/c.zip'), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('resets in about 10 min'))));
      expect(() => r.resolve('github:o/nosha/c.zip@v3#${'d' * 32}'), throwsA(isA<DownloadRefused>()), reason: 'MD5-only pins are rejected');
      final pinnedSha = await r.resolve('github:o/nosha/c.zip@v3#${'d' * 64}');
      expect([pinnedSha.sha256, pinnedSha.md5], ['d' * 64, '']);
      expect(() => r.resolve('nonsense'), throwsA(isA<DownloadRefused>()));
    });

    test('a direct host: size by HEAD, the checksum of the manifest, a safe file name', () async {
      final tr = MemTransport({
        'https://www.etlegacy.com/download/file/792': (h) =>
            answer(200, Uint8List(7), headers: {'content-disposition': 'attachment; filename="etlegacy-v2.83.1-x86_64.exe"'}),
        'https://dl.xonotic.org/x.zip': (h) => answer(200, Uint8List(3), headers: {'content-disposition': 'attachment; filename="../../evil.exe"'}),
      });
      final r = ReleaseResolver(tr, MemLibFs(), 'C:/c', nowMs: () => 0);
      final a = await r.resolve('url:https://www.etlegacy.com/download/file/792#${'e' * 64}');
      expect([a.name, a.size, a.release, a.sha256], ['etlegacy-v2.83.1-x86_64.exe', 7, 'v2.83.1', 'e' * 64]);
      expect((await r.resolve('url:https://dl.xonotic.org/x.zip#${'f' * 64}')).name, 'download.zip');
      expect(() => r.resolve('url:https://dl.xonotic.org/x.zip#${'f' * 32}'), throwsA(isA<DownloadRefused>()));
    });
  });

  group('runtimes', () {
    RedistEntry entry(Uint8List file, {String zip = '', Uint8List? inner, String unpack = ''}) => RedistEntry(
          key: 'openal',
          name: 'OpenAL',
          url: 'https://www.openal.org/downloads/oalinst.zip',
          sha256: sha256Hex(file),
          size: file.length,
          signer: 'Creative Labs Inc',
          check: const ['OpenAL32.dll'],
          zipFile: zip,
          zipSha256: inner == null ? '' : sha256Hex(inner),
          zipSize: inner?.length ?? 0,
          unpack: unpack,
        );

    test('download, zip member, signer, held while it starts', () async {
      final setup = Uint8List.fromList(utf8.encode('the installer'));
      final zip = makeZip([('oalinst.exe', setup, true)]);
      final fs = MemLibFs();
      final trust = MemTrust(fs, signers: {r'C:\cfg\redist\openal-oalinst.exe': 'Creative Labs Inc'});
      final started = <String>[];
      var heldAtStart = false;
      final inst = RedistInstaller(
          fs: fs,
          downloader: Downloader(MemTransport({'https://www.openal.org/downloads/oalinst.zip': (h) => answer(200, zip)})),
          trust: trust,
          start: (exe, args, ms) async {
            started.add(exe);
            heldAtStart = trust.held.contains(exe);
            return null;
          },
          dir: r'C:\cfg\redist',
          inflate: lanInflate);
      expect(await inst.run(entry(zip, zip: 'oalinst.exe', inner: setup)), isNull);
      expect(started, [r'C:\cfg\redist\openal-oalinst.exe']);
      expect(heldAtStart, isTrue);
      expect(trust.held, isEmpty);
      expect(fs.exists(r'C:\cfg\redist\openal-oalinst.exe'), isFalse, reason: 'the unpacked program is removed');
      // another signer, a changed zip member, a wrong download
      final other = MemTrust(fs, signers: {r'C:\cfg\redist\openal-oalinst.exe': 'Someone'});
      final inst2 = RedistInstaller(fs: fs, downloader: inst.downloader, trust: other, start: inst.start, dir: inst.dir, inflate: lanInflate);
      expect(await inst2.run(entry(zip, zip: 'oalinst.exe', inner: setup)), 'Signed by Someone, not by Creative Labs Inc.');
      expect(await inst.run(entry(zip, zip: 'oalinst.exe', inner: Uint8List.fromList(utf8.encode('the inst4ller')))), contains('does not match'));
      fs.deleteTree(r'C:\cfg\redist');
      expect(await inst.run(RedistEntry(
              key: 'openal', name: 'x', url: 'https://www.openal.org/downloads/oalinst.zip', sha256: '0' * 64, size: zip.length, signer: 's', check: const ['a.dll'])),
          'The checksum of the download does not match. Nothing was started.');
      expect(await inst.run(RedistEntry(
              key: 'openal', name: 'x', url: 'https://www.openal.org/downloads/oalinst.zip', sha256: '0' * 64, size: zip.length + 1, signer: 's', check: const ['a.dll'])),
          'The download has another size than expected.');
      expect(await RedistInstaller(fs: fs, downloader: inst.downloader, trust: trust, start: inst.start, dir: 'x', inflate: lanInflate, windows: false)
          .run(entry(zip)), 'Only on Windows.');
      expect(started.length, 1, reason: 'nothing else was started');
    });

    test('a file changed after the check is never started', () async {
      final setup = Uint8List.fromList(utf8.encode('exe'));
      final fs = MemLibFs();
      final trust = _SwapTrust(fs);
      final inst = RedistInstaller(
          fs: fs,
          downloader: Downloader(MemTransport({'https://www.openal.org/downloads/oalinst.zip': (h) => answer(200, setup)})),
          trust: trust,
          start: (e, a, m) async => 'started',
          dir: 'C:/r',
          inflate: lanInflate);
      expect(await inst.run(entry(setup)), 'The installer changed after the download. Nothing was started.');
    });
  });

  test('registry install hints: a hit only when the file exists, quoted command lines, 32 bit view', () {
    final cat = shippedCatalog();
    final fs = MemLibFs()..put(r'C:\Games\AvP2\AVP2.exe', [1]);
    final reg = MapRegistry({r'HKEY_LOCAL_MACHINE\Software\Monolith Productions\Aliens vs. Predator 2\1.0|InstallDir': r'C:\Games\AvP2'});
    final f = GameFinder(cat, fs, registry: reg);
    final all = f.findAll();
    expect(all.map((x) => x.exe).toSet(), {r'C:\Games\AvP2\AVP2.exe'});
    expect(all.any((x) => x.def.key == 'avp2'), isTrue);
    expect(f.findNew([r'c:/games/avp2/AVP2.exe']), isEmpty, reason: 'same file is there already');
    final none = GameFinder(cat, MemLibFs(), registry: reg);
    expect(none.findAll(), isEmpty, reason: 'the file must exist');
    expect(readRegistryPath(MapRegistry({r'HKEY_CURRENT_USER\Software\X|': '"C:\\a b\\x.exe" -arg'}), r'HKCU\Software\X\'), '"C:\\a b\\x.exe" -arg');
    expect(readRegistryPath(reg, r'NOHIVE\a\b'), isNull);
    expect(GameFinder.noProgramNote(cat.byKey('quake3')!), anyOf('Choose the game executable or a game that Steam has.', 'This game is not on Steam. Choose the game executable.'));
  });

  test('Half-Life entries: the base game and every mod folder with liblist.gam, mods named in the question (08 G17, 08 G18)', () {
    final cat = shippedCatalog();
    final fs = MemLibFs()
      ..put(r'C:\HL\hl.exe', [1])
      ..put(r'C:\HL\valve\liblist.gam', [1])
      ..put(r'C:\HL\cstrike\liblist.gam', [1])
      ..put(r'C:\HL\dod\liblist.gam', [1])
      ..put(r'C:\HL\maps\x.bsp', [1]);
    final f = GameFinder(cat, fs);
    final won = cat.byKey('halflife_won')!;
    final e = f.goldSrcEntries(r'C:\HL\hl.exe', won);
    expect(e.map((x) => x.$2).toList(), ['', '-game cstrike', '-game dod']);
    expect(e.first.$1, won.name);
    expect(e[1].$1, endsWith('(WON)'));
    expect(f.addQuestion(won, r'C:\HL\hl.exe').last, 'Mods too: cstrike, dod');
  });

  test('own icons: checked before decoding, scaled to 32 x 32, PNG written', () {
    final png = encodePng(RgbaImage(2, 1, Uint8List.fromList([255, 0, 0, 255, 0, 0, 255, 255])));
    final (w, h, px) = decodePng(png);
    expect([w, h, px[0], px[6]], [2, 1, 255, 255]);
    expect(crc32(utf8.encode('123456789')), 0xCBF43926);
    expect(ownIconCheck('a.png', png.length, png), isNull);
    expect(ownIconCheck('a.exe', 10, png), contains('Choose'));
    expect(ownIconCheck('a.png', maxOwnIconFile + 1, png), contains('64 MB'));
    final huge = Uint8List.fromList(png)..buffer.asByteData().setUint32(16, 100000)..buffer.asByteData().setUint32(20, 100000);
    expect(ownIconCheck('a.png', 100, huge), 'The picture has too many pixels.');
    expect(ownIconCheck('a.jpg', 4, Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9])), 'The picture cannot be read.');
    final big = RgbaImage(64, 32, Uint8List.fromList([for (var i = 0; i < 64 * 32; i++) ...[0, 0, 255, 255]]));
    final s = scaleIcon(big);
    expect([s.width, s.height], [32, 32]);
    expect(s.pixel(16, 16), 0x0000FFFF);
    expect(s.pixel(16, 0) & 0xFF, 0, reason: 'aspect kept: the top rows are transparent');
  });

  test('launcher ids: Epic manifests by a strict id, EA installer data', () {
    final fs = MemLibFs()
      ..put('C:/E/a.item', utf8.encode('{"AppName": "Fortnite", "InstallLocation": "C:\\\\Games\\\\FN"}'))
      ..put('C:/E/b.item', utf8.encode('{"AppName": "bad id!", "InstallLocation": "C:\\\\x"}'))
      ..put('C:/G/EAGame/__Installer/installerdata.xml', utf8.encode('<x><contentID>Origin.OFR.50.0001</contentID></x>'));
    final l = LauncherIds(fs);
    expect(l.epic('C:/E'), [('Fortnite', r'C:\Games\FN')]);
    expect(l.ea('C:/G/EAGame'), 'Origin.OFR.50.0001');
  });

  test('the real file system: atomic writes and bounded reads', () {
    final dir = Directory.systemTemp.createTempSync('rehlsw_lib_');
    try {
      const fs = IoLibFs();
      final p = '${dir.path}${Platform.pathSeparator}library.json';
      fs.writeAtomic(p, utf8.encode('[1]'));
      fs.writeAtomic(p, utf8.encode('[2]'));
      expect(utf8.decode(fs.read(p, max: 10)!), '[2]');
      expect(fs.read(p, max: 2), isNull);
      expect(fs.head(p, 1), utf8.encode('['));
      expect(fs.files(dir.path), ['library.json']);
    } finally {
      dir.deleteSync(recursive: true);
    }
  });

  test('a broken library.json reads as empty and is kept as .bad before the first save (G1a)', () {
    final broken = utf8.encode('[{"Id": "00000000-0000-0000-0000-000000000001", "Title": "Quake 3", "ExePa');
    final fs = MemLibFs()..put('C:/d/library.json', broken);
    final lib = Library(fs, 'C:/d')..load();
    expect(lib.entries, isEmpty);
    lib
      ..entries.add(LibraryEntry(id: '00000000-0000-0000-0000-000000000002')..title = 'New')
      ..save();
    expect(fs.read('C:/d/library.json.bad', max: 1000), broken);
    expect(utf8.decode(fs.read('C:/d/library.json', max: 100000)!), contains('New'));
    // a readable file is never moved aside; the .bad is made once
    fs.delete('C:/d/library.json.bad');
    Library(fs, 'C:/d')
      ..load()
      ..save();
    expect(fs.exists('C:/d/library.json.bad'), isFalse);
    // another shape and over its size count as unreadable too
    for (final b in [utf8.encode('{"Id": 1}'), Uint8List(maxLibraryFile + 1)]) {
      fs.put('C:/d/library.json', b);
      Library(fs, 'C:/d')
        ..load()
        ..save();
      expect(fs.read('C:/d/library.json.bad', max: maxLibraryFile + 1)!.length, b.length);
    }
    // an empty array is a library, not a broken file
    fs
      ..delete('C:/d/library.json.bad')
      ..put('C:/d/library.json', utf8.encode('[]'));
    Library(fs, 'C:/d')
      ..load()
      ..save();
    expect(fs.exists('C:/d/library.json.bad'), isFalse);
  });

  test('the join flow reads the library: entries, Steam apps, versions, Game required', () {
    final cat = shippedCatalog();
    final fs = MemLibFs()
      ..mkdirs('C:/S/steamapps')
      ..put('C:/S/steamapps/appmanifest_70.acf', utf8.encode('"AppState"{"appid" "70" "StateFlags" "4" "installdir" "Half-Life"}'));
    final lib = Library(fs, 'C:/d')
      ..entries.addAll([
        LibraryEntry(id: '00000000-0000-0000-0000-000000000001')
          ..title = 'Quake 3'
          ..exePath = 'C:/q/quake3.exe'
          ..gameKey = 'quake3',
        LibraryEntry(id: '00000000-0000-0000-0000-000000000002')
          ..title = 'half done'
          ..exePath = 'C:/x.exe'
          ..incomplete = true,
        LibraryEntry(id: '00000000-0000-0000-0000-000000000003')
          ..title = 'Half-Life (Steam)'
          ..steamAppId = 70,
      ]);
    final j = libraryJoinEntries(lib);
    // named as the Games list names them (G6: no engine tail)
    expect(j.map((e) => e.title).toList(), ['Quake 3', 'Half-Life']);
    expect([j.first.exe, j.first.gameKey], ['C:/q/quake3.exe', 'quake3']);
    var now = 0;
    final s = SteamInstalled(SteamLibrary(fs, registry: MapRegistry({r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': 'C:/S'})), nowMs: () => now);
    expect([s(70), s(10)], [true, false]);
    fs.put('C:/S/steamapps/appmanifest_10.acf', utf8.encode('"AppState"{"appid" "10" "StateFlags" "4" "installdir" "CS"}'));
    expect(s(10), isFalse, reason: 'read once a minute');
    now = 60000;
    expect(s(10), isTrue);
    fs.put('C:/w/hl.exe', utf8.encode('x'));
    expect(exeVersionOf(GameVersions(fs, catalog: cat))('C:/w/hl.exe'), '');
    final q3 = cat.byKey('quake3')!;
    final manifests = loadManifests(_DirSource(), 'windows');
    final g = gameRequired(q3.name, q3, clients: manifests);
    expect([GameRequired.title, g.lines.first, g.addGame, g.second], ['Game required', '${q3.name} is not in your games yet.', 'Choose executable...', 'Install client...']);
    final none = gameRequired('Some Game', null);
    expect([none.addGame, none.second], [null, null]);
    final cs2 = cat.byKey('counterstrike2')!;
    final st = gameRequired(cs2.name, cs2);
    expect([st.second, st.secondUrl], ['Steam Store', 'https://store.steampowered.com/app/${cs2.steamApp}/']);
  });

  test('SteamLibrary resolves steam.exe / steam, relative MP steam-exe paths, and GameFinder recognizes bin/win64/gmod.exe', () {
    final cat = shippedCatalog();
    final fs = MemLibFs()
      ..mkdirs(r'C:\Steam\steamapps')
      ..put(r'C:\Steam\steam.exe', [1])
      ..put(r'C:\Steam\steamapps\common\Call of Duty\CoDMP.exe', [1])
      ..put(r'C:\Steam\steamapps\common\POSTAL2Complete\ShareThePain\System\Postal2MP.exe', [1])
      ..put(r'C:\Steam\steamapps\common\Jedi Academy\GameData\jamp.exe', [1]);
    final steam = SteamLibrary(fs, registry: MapRegistry({r'HKEY_CURRENT_USER\Software\Valve\Steam|SteamPath': r'C:\Steam'}));
    expect(steam.steamExecutable(), r'C:\Steam\steam.exe');
    expect(steam.appExecutable(const SteamApp(2620, 'CoD', r'C:\Steam\steamapps\common\Call of Duty'), 'CoDMP.exe'),
        r'C:\Steam\steamapps\common\Call of Duty\CoDMP.exe');
    expect(steam.appExecutable(const SteamApp(223470, 'Postal 2', r'C:\Steam\steamapps\common\POSTAL2Complete'), 'ShareThePain/System/Postal2MP.exe'),
        r'C:\Steam\steamapps\common\POSTAL2Complete\ShareThePain\System\Postal2MP.exe');
    expect(steam.appExecutable(const SteamApp(6020, 'Jedi Academy', r'C:\Steam\steamapps\common\Jedi Academy'), 'jamp.exe'),
        r'C:\Steam\steamapps\common\Jedi Academy\GameData\jamp.exe');

    final linuxFs = MemLibFs()
      ..mkdirs('/home/u/.steam/steam/steamapps')
      ..put('/home/u/.steam/steam/steam.sh', [1])
      ..put('/usr/bin/steam', [1]);
    final linuxSteam = SteamLibrary(linuxFs, home: '/home/u', windows: false);
    expect(linuxSteam.steamExecutable(), '/usr/bin/steam');

    // Flatpak sandboxed steam.sh must be skipped so steam://run fallback via xdg-open is used.
    final flatpakFs = MemLibFs()
      ..mkdirs('/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam/steamapps')
      ..put('/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam/steam.sh', [1]);
    final flatpakSteam = SteamLibrary(flatpakFs, home: '/home/u', windows: false);
    expect(flatpakSteam.root(), '/home/u/.var/app/com.valvesoftware.Steam/.local/share/Steam');
    expect(flatpakSteam.steamExecutable(), isNull);

    // Snap sandboxed steam.sh must be skipped; /snap/bin/steam is used when present, else null.
    final snapFs = MemLibFs()
      ..mkdirs('/home/u/snap/steam/common/.local/share/Steam/steamapps')
      ..put('/home/u/snap/steam/common/.local/share/Steam/steam.sh', [1]);
    final snapSteam = SteamLibrary(snapFs, home: '/home/u', windows: false);
    expect(snapSteam.root(), '/home/u/snap/steam/common/.local/share/Steam');
    expect(snapSteam.steamExecutable(), isNull);
    snapFs.put('/snap/bin/steam', [1]);
    expect(snapSteam.steamExecutable(), '/snap/bin/steam');

    final finder = GameFinder(cat, fs);
    expect(finder.defForExe(r'C:\Steam\steamapps\common\GarrysMod\bin\win64\gmod.exe')?.key, 'garrysmod');
  });
}

/// A file system that only counts what is written (a big download is never held anywhere).
class _CountFs extends MemLibFs {
  int written = 0, peakChunk = 0;
  @override
  LibFsWriter openWrite(String path) {
    put(path, const []);
    return _CountWriter(this);
  }
}

class _CountWriter implements LibFsWriter {
  _CountWriter(this.fs);
  final _CountFs fs;
  @override
  void add(List<int> bytes) {
    fs.written += bytes.length;
    if (bytes.length > fs.peakChunk) fs.peakChunk = bytes.length;
  }

  @override
  void close() {}
}

/// A body of [total] zero bytes made while it is read, 1 MB at a time; [pulled] counts what was asked.
class _Lazy {
  int pulled = 0;
  Stream<List<int>> body(int total) async* {
    final chunk = Uint8List(1 << 20);
    for (var at = 0; at < total; at += chunk.length) {
      final n = total - at < chunk.length ? total - at : chunk.length;
      pulled += n;
      yield n == chunk.length ? chunk : Uint8List(n);
    }
  }
}

void streamTests() {
  test('a client download streams to a part file: size checked while it comes, checksum in parts, moved only when right', () async {
    const size = 48 * 1024 * 1024;
    final h = Sha256Hasher();
    final z = Uint8List(1 << 20);
    for (var i = 0; i < size >> 20; i++) {
      h.add(z);
    }
    final sha = hexOf(h.close());
    final lazy = _Lazy();
    final d = Downloader(MemTransport({'https://github.com/big': (hd) => DownloadResponse(200, {'content-length': '$size'}, lazy.body(size))}));
    final fs = _CountFs();
    final a = ReleaseAsset(url: 'https://github.com/big', size: size, sha256: sha, name: 'big.zip');
    expect(await fetchToFile(d, a, fs, r'C:\G\Q.part\big.zip'), 'SHA-256');
    expect([fs.written, fs.peakChunk], [size, 1 << 20]);
    expect(fs.exists(r'C:\G\Q.part\big.zip'), isTrue);
    expect(fs.exists(r'C:\G\Q.part\big.zip.part'), isFalse);
    expect(() => fetchChecked(d, ReleaseAsset(url: a.url, size: maxMemoryDownload + 1, sha256: sha, name: 'big.zip')), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('too big for memory'))));
  });

  test('a body longer than announced or than the cap (2000 MB) is cut off while streaming, the part removed', () async {
    final lazy = _Lazy();
    final d = Downloader(MemTransport({'https://github.com/liar': (hd) => DownloadResponse(200, const {}, lazy.body(700 * 1024 * 1024))}));
    final fs = _CountFs();
    final a = ReleaseAsset(url: 'https://github.com/liar', size: 20 * 1024 * 1024, sha256: '0' * 64, name: 'liar.zip');
    await expectLater(fetchToFile(d, a, fs, 'C:/G/liar.zip'), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('bigger than the release says'))));
    expect(lazy.pulled, lessThanOrEqualTo(22 * 1024 * 1024), reason: 'reading stops at the bound');
    expect(fs.exists('C:/G/liar.zip.part'), isFalse);
    expect(fs.exists('C:/G/liar.zip'), isFalse);
    final huge = ReleaseAsset(url: 'https://github.com/liar', size: maxDownloadBytes + 1, sha256: '0' * 64, name: 'huge.zip');
    await expectLater(fetchToFile(d, huge, fs, 'C:/G/huge.zip'), throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', 'The file is bigger than allowed.')));
    // a wrong checksum: the part goes, nothing lands
    final small = Uint8List.fromList(utf8.encode('zip bytes'));
    final d2 = Downloader(MemTransport({'https://github.com/s': (hd) => answer(200, small)}));
    final fs2 = MemLibFs();
    await expectLater(fetchToFile(d2, ReleaseAsset(url: 'https://github.com/s', size: small.length, sha256: '1' * 64, name: 's'), fs2, 'C:/G/s.zip'),
        throwsA(isA<DownloadRefused>()));
    expect(fs2.fileData.keys.where((k) => k.startsWith('C:/G/')), isEmpty);
  });

  test('a zip on disk: only its directory and entries are read, big stored entries copied in parts', () {
    final big = Uint8List(3 * 1024 * 1024)..[0] = 0x50;
    final zip = makeZip([('baseq3/pak0.pk3', big, false), ('baseq3/x.cfg', utf8.encode('seta a 1'), true), ('baseq3/fake.pk3', [0x4D, 0x5A, 0, 0, ...List.filled(2 << 20, 0)], false)]);
    final fs = MemLibFs()..put('C:/tmp/c.zip', zip);
    final src = fs.openRead('C:/tmp/c.zip')!;
    final reads = _CountSource(src);
    final st = StagedFiles(fs, 'C:/G/Q');
    expect(st.addZipSource(reads, ClientItem(name: 'E'), lanInflate), 2);
    st.commit();
    expect(fs.size('C:/G/Q/baseq3/pak0.pk3'), big.length);
    expect(fs.exists('C:/G/Q/baseq3/fake.pk3'), isFalse, reason: 'a program header under a data name is skipped');
    expect(reads.biggest, lessThanOrEqualTo(1 << 20), reason: 'never the whole zip in one read');
    expect(zipDirectoryOf(BytesSource(Uint8List(10))), isNull);
  });

  test('deflated entries over 1 MB are unpacked in parts into their file, the size bound kept while unpacking', () {
    final text = utf8.encode(List.generate(200000, (i) => 'line $i of a config\n').join());
    final zip = makeZip([('baseq3/big.cfg', text, true), ('baseq3/prog.pk3', [0x4D, 0x5A, ...List.filled(3 << 20, 7)], true)]);
    final fs = MemLibFs()..put('C:/tmp/c.zip', zip);
    final reads = _CountSource(fs.openRead('C:/tmp/c.zip')!);
    final st = StagedFiles(fs, 'C:/G/Q');
    final parts = <int>[];
    ChunkInflater watched() => _WatchInflater(ioChunkInflater(), parts);
    expect(st.addZipSource(reads, ClientItem(name: 'E'), (b, m) => throw StateError('no whole buffer'), stream: watched), 1);
    st.commit();
    expect(fs.read('C:/G/Q/baseq3/big.cfg', max: 1 << 30), text);
    expect(fs.exists('C:/G/Q/baseq3/prog.pk3'), isFalse, reason: 'a program header under a data name is skipped');
    expect(reads.biggest, lessThanOrEqualTo(1 << 20));
    expect(parts.reduce((a, b) => a > b ? a : b), lessThanOrEqualTo(1 << 20), reason: 'unpacked in parts');
    // a bomb: the header says 2 MB, the data unpacks to 60 MB; unpacking stops just after the bound
    final bomb = makeZip([('baseq3/bomb.pk3', Uint8List(60 << 20), true)]);
    final bd = ByteData.sublistView(bomb);
    final cd = bd.getUint32(bomb.length - 6, Endian.little);
    bd.setUint32(cd + 24, 2 << 20, Endian.little);
    final fs2 = MemLibFs()..put('C:/tmp/b.zip', bomb);
    parts.clear();
    expect(() => StagedFiles(fs2, 'C:/G/B').addZipSource(fs2.openRead('C:/tmp/b.zip')!, ClientItem(name: 'B'), (b, m) => null, stream: watched),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('unpacks to more'))));
    expect(parts.fold(0, (a, b) => a + b), lessThan(3 << 20), reason: 'not unpacked further than the bound');
    expect(fs2.fileData.keys.where((k) => k.startsWith('C:/G/B.part/') && k != 'C:/G/B.part/$stageOwnerMarker'), isEmpty);
  });
}

class _WatchInflater implements ChunkInflater {
  _WatchInflater(this.inner, this.parts);
  final ChunkInflater inner;
  final List<int> parts;
  bool _w(bool Function(Uint8List) out, Uint8List p) {
    parts.add(p.length);
    return out(p);
  }

  @override
  bool add(Uint8List packed, bool Function(Uint8List part) out) => inner.add(packed, (p) => _w(out, p));
  @override
  bool finish(bool Function(Uint8List part) out) => inner.finish((p) => _w(out, p));
}

class _CountSource implements ByteSource {
  _CountSource(this.inner);
  final ByteSource inner;
  int biggest = 0;
  @override
  int get length => inner.length;
  @override
  Uint8List read(int offset, int n) {
    if (n > biggest) biggest = n;
    return inner.read(offset, n);
  }
}

void dedupeTests() {
  test('a retail launcher named by a long and a short (8.3) folder name is found once (08 G10)', () {
    final cat = shippedCatalog();
    final fs = MemLibFs()
      ..put(r'C:\Games\Counter-Strike\cstrike.exe', versionExe('1, 0, 0, 5'))
      ..aliases[r'C:\Games\COUNTE~2'] = r'C:\Games\Counter-Strike';
    final reg = MapRegistry({
      r'HKEY_CURRENT_USER\Software\Valve\CounterStrike|InstallPath': r'C:\Games\Counter-Strike',
      r'HKEY_LOCAL_MACHINE\Software\Sierra OnLine\Setup\CSTRIKE|Directory': r'C:\Games\COUNTE~2',
    });
    final f = GameFinder(cat, fs, registry: reg);
    final all = f.findAll();
    expect(all.map((x) => x.exe).toList(), [r'C:\Games\Counter-Strike\cstrike.exe']);
    expect(f.foundTitle(all.single), 'Counter-Strike 1.5 retail (WON 1.1.1.0)');
    expect(f.findNew([r'c:\games\COUNTE~2\cstrike.exe']), isEmpty, reason: 'the library entry by its short name is the same file');
    // the rule is the real path: two different files stay two
    final two = GameFinder(cat, MemLibFs()..put(r'C:\Games\Counter-Strike\cstrike.exe', versionExe('1, 0, 0, 5'))..put(r'C:\Games\COUNTE~2\cstrike.exe', [1]), registry: reg);
    expect(two.findAll().length, 2);
  });

  group('source-port client name detection and nested findProgram', () {
    test('sourcePortClientName maps unambiguous source ports and leaves stock and standalone binaries empty', () {
      final expected = <(String, String, String)>[
        ('quake3', r'C:\Games\Quake-3\ioquake3.x86_64.exe', 'ioquake3'),
        ('quake3', '/opt/q3/ioquake3.x86_64', 'ioquake3'),
        ('quake3', r'C:\Games\Q3\ioquake3.x86.exe', 'ioquake3'),
        ('quake3', r'C:\Games\Q3\ioquake3.exe', 'ioquake3'),
        ('quake3', r'C:\Games\Q3\quake3e.x64.exe', 'Quake3e'),
        ('quake3', r'C:\Games\Q3\quake3e-vulkan.x64.exe', 'Quake3e'),
        ('quake3', r'C:\Games\Q3\cnq3-x64.exe', 'CNQ3'),
        ('quake3', r'C:\Games\Q3\oDFe.x64.exe', 'oDFe'),
        ('q3', r'C:\Games\Q3\ioquake3.x86_64.exe', 'ioquake3'),
        ('quakeworld', r'C:\Games\QW\ezquake-gl.exe', 'ezQuake'),
        ('quakeworld', '/opt/qw/ezquake-linux-x86_64', 'ezQuake'),
        ('doom', r'C:\Games\Doom\odamex.exe', 'Odamex'),
        ('doom2', r'C:\Games\Doom\zandronum.exe', 'Zandronum'),
        ('wolfenstein_et', r'C:\Games\ET\etl.exe', 'ET: Legacy'),
        ('quake2', r'C:\Games\Q2\yquake2.exe', 'Yamagi Quake II'),
        ('quake2', r'C:\Games\Q2\q2pro64.exe', 'Q2PRO'),
        ('netquake', r'C:\Games\Quake\vkQuake.exe', 'vkQuake'),
        ('netquake', r'C:\Games\Quake\ironwail.exe', 'Ironwail'),
        ('netquake', r'C:\Games\Quake\fteqw64.exe', 'FTEQW'),
        ('moh_allied', r'C:\Games\MoHAA\openmohaa.exe', 'OpenMoHAA'),
        ('doom3', r'C:\Games\Doom3\dhewm3.exe', 'dhewm3'),
        ('jediacademy', r'C:\Games\JA\openjk.x86_64.exe', 'OpenJK'),
        ('jediacademy', r'C:\Games\JA\openjk_sp.x86_64.exe', 'OpenJK'),
        ('jediknight2', r'C:\Games\JK2\jk2mvmp.exe', 'JK2MV'),
        ('rtcw', r'C:\Games\RTCW\iowolfmp.x86_64.exe', 'ioRTCW'),
        ('rtcw', r'C:\Games\RTCW\iortcw.x86_64.exe', 'ioRTCW'),
        ('counterstrike16', r'C:\Games\CS16\xash3d.exe', 'Xash3D FWGS'),
        ('counterstrike16', '/opt/cs16/xash3d', 'Xash3D FWGS'),
        ('counterstrike16', '/opt/cs16/xash3d.sh', 'Xash3D FWGS'),
        ('halflife_xash3d', r'C:\Games\Xash3D\xash3d.exe', 'Xash3D FWGS'),
        ('halflife_xash3d', '/opt/xash3d/xash3d', 'Xash3D FWGS'),
        ('halflife_xash3d', '/opt/xash3d/xash3d.sh', 'Xash3D FWGS'),
      ];
      for (final (key, exe, want) in expected) {
        expect(sourcePortClientName(key, exe), want, reason: '$key + $exe');
      }
      // Stock binaries and versioned standalone games must stay empty.
      final stock = <(String, String)>[
        ('quake3', r'C:\Games\Quake3\quake3.exe'),
        ('ut99', r'C:\Games\UT\System\UnrealTournament.exe'),
        ('ut2004', r'C:\Games\UT2004\System\UT2004.exe'),
        ('wolfenstein_et', r'C:\Games\ET\ET.exe'),
        ('quake2', r'C:\Games\Q2\quake2.exe'),
        ('openarena', r'C:\Games\OpenArena\openarena.exe'),
        ('urbanterror', r'C:\Games\UrT\Quake3-UrT.exe'),
        ('teeworlds', r'C:\Games\DDNet\DDNet.exe'),
        ('halflife_won', r'C:\Games\HL\hl.exe'),
      ];
      for (final (key, exe) in stock) {
        expect(sourcePortClientName(key, exe), '', reason: 'stock/standalone: $key + $exe');
      }
    });

    test('findProgram locates nested executables case-insensitively and ignores .part folders', () {
      final fs = MemLibFs()
        ..put(r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe', [0x4D, 0x5A])
        ..put(r'C:\Games\Quake3Arena\staging.part\ioquake3.x86_64.exe', [0x4D, 0x5A]);
      expect(findProgram(fs, r'C:\Games\Quake3Arena', 'IOQUAKE3.X86_64.EXE'), r'C:\Games\Quake3Arena\ioquake3\ioquake3.x86_64.exe');
      expect(findProgram(fs, r'C:\Games\Quake3Arena', 'missing.exe'), isNull);
    });
  });

  group('Library dismissed entries and backward-compatible library.json', () {
    test('old array library.json loads cleanly, removals persist Dismissed, and add/clearDismissed clear it', () {
      final fs = MemLibFs();
      const id1 = '11111111-1111-4111-8111-111111111111';
      const id2 = '22222222-2222-4222-8222-222222222222';
      const id3 = '33333333-3333-4333-8333-333333333333';
      // Existing array format without Dismissed loads with zero errors.
      fs.put('C:/d/library.json', utf8.encode(jsonEncode([
        {'Id': id1, 'Title': 'Left 4 Dead 2', 'GameKey': 'left4dead2', 'SteamAppId': 550},
        {'Id': id2, 'Title': 'Quake 3 Arena', 'GameKey': 'quake3', 'ExePath': r'C:\Games\Q3\quake3.exe'},
        {'Id': id3, 'Title': 'Quake 3 Arena (copy)', 'GameKey': 'quake3', 'ExePath': r'C:\Games\Q3\quake3.exe'},
      ])));
      final lib = Library(fs, 'C:/d')..load();
      expect(lib.entries.length, 3);
      expect(lib.dismissed, isEmpty);
      expect(fs.exists('C:/d/library.json.bad'), isFalse);

      // Removing a duplicate exe entry does not dismiss the executable while the original remains.
      expect(lib.remove(id3), isTrue);
      expect(lib.dismissed, isEmpty);
      expect(jsonDecode(utf8.decode(fs.read('C:/d/library.json', max: 1 << 20)!)), isA<List<Object?>>());

      // Removing the Steam entry and the last exe entry records both identities and persists across reload.
      expect(lib.remove(id1), isTrue);
      expect(lib.remove(id2), isTrue);
      expect(lib.isDismissedSteam(550), isTrue);
      expect(lib.isDismissedExe(r'C:\Games\Q3\quake3.exe'), isTrue);

      final reloaded = Library(fs, 'C:/d')..load();
      expect(reloaded.entries, isEmpty);
      expect(reloaded.isDismissedSteam(550), isTrue);
      expect(reloaded.isDismissedExe(r'C:\Games\Q3\quake3.exe'), isTrue);
      expect(fs.exists('C:/d/library.json.bad'), isFalse);

      // Re-adding clears the matching dismissal.
      reloaded.add(LibraryEntry(id: id1)
        ..title = 'Left 4 Dead 2'
        ..gameKey = 'left4dead2'
        ..steamAppId = 550);
      expect(reloaded.isDismissedSteam(550), isFalse);
      expect(reloaded.isDismissedExe(r'C:\Games\Q3\quake3.exe'), isTrue);

      // Clearing all dismissals returns library.json to the plain array format on save.
      reloaded
        ..clearDismissed()
        ..save();
      expect(jsonDecode(utf8.decode(fs.read('C:/d/library.json', max: 1 << 20)!)), isA<List<Object?>>());
    });
  });
}

class _RangeTransport implements DownloadTransport {
  _RangeTransport(this.data);
  final Uint8List data;
  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    final m = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(headers['range'] ?? '');
    if (m == null) return answer(200, data);
    return answer(206, data.sublist(int.parse(m.group(1)!), int.parse(m.group(2)!) + 1));
  }
}

/// A trust whose file changes between the download and the hold.
class _SwapTrust extends MemTrust {
  _SwapTrust(this.mem) : super(mem);
  final MemLibFs mem;
  @override
  HeldFile? hold(String file, String? sha256, {int maxBytes = maxRedistBytes}) {
    mem.put(file, utf8.encode('swapped'));
    return super.hold(file, sha256, maxBytes: maxBytes);
  }
}

class _DirSource implements ManifestSource {
  final Directory dir = Directory('${repoRoot().path}/data/gamedownloader');
  @override
  List<String> shippedNames() => [for (final f in dir.listSync().whereType<File>()) f.uri.pathSegments.last];
  @override
  String? shipped(String name) => File('${dir.path}/$name').readAsStringSync();
  @override
  String? own(String name) => null;
}

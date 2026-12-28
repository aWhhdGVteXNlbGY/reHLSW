import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:rehlsw_core/rehlsw_core.dart';
import 'package:test/test.dart';

import 'golden/runner.dart' show repoRoot;

class _MockTransport implements DownloadTransport {
  _MockTransport(this.routes);
  final Map<String, DownloadResponse Function(Map<String, String> headers)> routes;
  final List<(String, Map<String, String>)> requests = [];

  @override
  Future<DownloadResponse?> get(String url, {Map<String, String> headers = const {}, bool head = false}) async {
    requests.add((url, Map<String, String>.from(headers)));
    final handler = routes[url];
    if (handler == null) return DownloadResponse(404, const {}, const Stream.empty());
    return handler(headers);
  }
}

void main() {
  group('Rolling GitHub manifest parsing', () {
    test('accepts explicit rolling: yes on allowed rolling tags without static sha256', () {
      for (final tag in const ['latest', 'latest-build', 'nightly', 'continuous']) {
        final yml = '''
game: quake3
name: RollingClient
exe: client.exe
exe-linux: client
items:
  - name: RollingClient
    url: https://github.com/owner/repo/releases/download/$tag/client-win64.7z
    url-linux: https://github.com/owner/repo/releases/download/$tag/client-linux.tar.gz
    rolling: yes
    page: https://github.com/owner/repo/releases/tag/$tag
    required: yes
''';
        expect(checkManifest(yml, 'rolling.yml'), isNull, reason: tag);
        final win = parseManifests(yml, 'rolling.yml', 'windows').single;
        final lin = parseManifests(yml, 'rolling.yml', 'linux').single;
        expect(win.client!.rolling, isTrue);
        expect(win.client!.ghSha, isTrue);
        expect(win.source, 'github:owner/repo/client-win64.7z@$tag');
        expect(isRollingGithubSpec(win.source), isTrue);
        expect(isDirectPinnedSpec(win.source), isFalse);
        expect(lin.client!.rolling, isTrue);
        expect(lin.source, 'github:owner/repo/client-linux.tar.gz@$tag');
        expect(isRollingGithubSpec(lin.source), isTrue);
      }
    });

    test('rejects invalid rolling declarations and forbids rolling in own-*.yml', () {
      final sha = 'a' * 64;
      final badCases = <String, String>{
        'rolling with static sha256': '''
game: quake3
name: X
exe: x.exe
items:
  - name: X
    url: https://github.com/o/r/releases/download/latest/x.zip
    sha256: $sha
    rolling: yes
    required: yes
''',
        'rolling on non-rolling tag': '''
game: quake3
name: X
exe: x.exe
items:
  - name: X
    url: https://github.com/o/r/releases/download/v1.2.3/x.zip
    rolling: yes
    required: yes
''',
        'rolling with wildcard filename': '''
game: quake3
name: X
exe: x.exe
items:
  - name: X
    url: https://github.com/o/r/releases/download/latest/x-*.zip
    rolling: yes
    required: yes
''',
        'rolling on /releases/latest/download/': '''
game: quake3
name: X
exe: x.exe
items:
  - name: X
    url: https://github.com/o/r/releases/latest/download/x.zip
    rolling: yes
    required: yes
''',
        'rolling on direct host': '''
game: quake3
name: X
exe: x.exe
items:
  - name: X
    url: https://archive.org/download/x/x.zip
    rolling: yes
    required: yes
''',
        'rolling tag without rolling: yes': '''
game: quake3
name: X
exe: x.exe
items:
  - name: X
    url: https://github.com/o/r/releases/download/nightly/x.zip
    sha256: $sha
    required: yes
''',
      };

      for (final e in badCases.entries) {
        expect(() => parseManifests(e.value, 'bad.yml', 'windows'), throwsA(isA<ManifestError>()), reason: e.key);
      }

      const ownRolling = '''
game: mygame
name: OwnRoll
exe: own.exe
items:
  - name: OwnRoll
    url: https://github.com/o/r/releases/download/latest/own.zip
    rolling: yes
    required: yes
''';
      expect(() => parseManifests(ownRolling, 'own-mygame.yml', 'windows', own: true), throwsA(isA<ManifestError>()));
    });
  });

  group('ReleaseResolver rolling GitHub API resolution and SHA-256 verification', () {
    test('queries /releases/tags/{tag}, validates GitHub host, requires digest, and verifies bytes', () async {
      final archiveBytes = Uint8List.fromList(utf8.encode('rolling-release-archive-bytes'));
      final goodSha = sha256Hex(archiveBytes);
      const apiUrl = 'https://api.github.com/repos/ec-/Quake3e/releases/tags/latest';
      const dlUrl = 'https://github.com/ec-/Quake3e/releases/download/latest/quake3e-windows-mingw-x86_64.zip';

      final tr = _MockTransport({
        apiUrl: (_) => DownloadResponse(
              200,
              const {'etag': '"e1"'},
              Stream.value(utf8.encode(jsonEncode({
                'tag_name': 'latest',
                'published_at': '2026-12-27T21:16:31Z',
                'assets': [
                  {
                    'name': 'quake3e-windows-mingw-x86_64.zip',
                    'size': archiveBytes.length,
                    'browser_download_url': dlUrl,
                    'digest': 'sha256:$goodSha',
                  },
                ],
              }))),
            ),
        dlUrl: (_) => DownloadResponse(
              200,
              {'content-length': '${archiveBytes.length}'},
              Stream.value(archiveBytes),
            ),
      });

      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => 1000);
      final asset = await resolver.resolve('github:ec-/Quake3e/quake3e-windows-mingw-x86_64.zip@latest');

      expect(asset.url, dlUrl);
      expect(asset.size, archiveBytes.length);
      expect(asset.sha256, goodSha);
      expect(asset.release, 'latest');
      expect(tr.requests.first.$1, apiUrl);
      expect(tr.requests.first.$2['accept'], 'application/vnd.github+json');

      final check = await fetchToFile(Downloader(tr), asset, fs, '/dl/quake3e.zip');
      expect(check, 'SHA-256');
      expect(fs.read('/dl/quake3e.zip', max: 1024), archiveBytes);
    });

    test('rejects rolling release when API digest is missing, malformed, or mismatched with downloaded bytes', () async {
      final goodBytes = Uint8List.fromList(utf8.encode('expected-payload'));
      final tamperedBytes = Uint8List.fromList(utf8.encode('tampered-payload'));
      final expectedSha = sha256Hex(goodBytes);
      const apiUrl = 'https://api.github.com/repos/o/r/releases/tags/nightly';
      const dlUrl = 'https://objects.githubusercontent.com/o/r/app.zip';

      Future<ReleaseAsset> resolveWith(Map<String, Object?> assetJson) {
        final tr = _MockTransport({
          apiUrl: (_) => DownloadResponse(
                200,
                const {},
                Stream.value(utf8.encode(jsonEncode({
                  'tag_name': 'nightly',
                  'assets': [assetJson],
                }))),
              ),
        });
        return ReleaseResolver(tr, MemLibFs(), '/cache', nowMs: () => 1000).resolve('github:o/r/app.zip@nightly');
      }

      // Missing digest
      await expectLater(
        resolveWith({'name': 'app.zip', 'size': 16, 'browser_download_url': dlUrl}),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('SHA-256 digest'))),
      );

      // Malformed digest (wrong algorithm / short hex)
      await expectLater(
        resolveWith({'name': 'app.zip', 'size': 16, 'browser_download_url': dlUrl, 'digest': 'md5:0123456789abcdef0123456789abcdef'}),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('SHA-256 digest'))),
      );

      // Disallowed host in browser_download_url
      await expectLater(
        resolveWith({
          'name': 'app.zip',
          'size': 16,
          'browser_download_url': 'https://raw.githubusercontent.com/o/r/main/app.zip',
          'digest': 'sha256:$expectedSha',
        }),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('outside GitHub'))),
      );

      // Non-HTTPS browser_download_url
      await expectLater(
        resolveWith({
          'name': 'app.zip',
          'size': 16,
          'browser_download_url': 'http://github.com/o/r/releases/download/nightly/app.zip',
          'digest': 'sha256:$expectedSha',
        }),
        throwsA(isA<DownloadRefused>().having((e) => e.message, 'm', contains('outside GitHub'))),
      );

      // Allowed host release-assets.githubusercontent.com + tampered payload fails fetchToFile
      const releaseAssetsUrl = 'https://release-assets.githubusercontent.com/github-production-release-asset/1/app.zip';
      final trTampered = _MockTransport({
        apiUrl: (_) => DownloadResponse(
              200,
              const {},
              Stream.value(utf8.encode(jsonEncode({
                'tag_name': 'nightly',
                'assets': [
                  {
                    'name': 'app.zip',
                    'size': tamperedBytes.length,
                    'browser_download_url': releaseAssetsUrl,
                    'digest': 'sha256:$expectedSha',
                  },
                ],
              }))),
            ),
        releaseAssetsUrl: (_) => DownloadResponse(
              200,
              {'content-length': '${tamperedBytes.length}'},
              Stream.value(tamperedBytes),
            ),
      });
      final fs = MemLibFs();
      final asset = await ReleaseResolver(trTampered, fs, '/cache', nowMs: () => 1000).resolve('github:o/r/app.zip@nightly');
      expect(asset.sha256, expectedSha);
      await expectLater(
        fetchToFile(Downloader(trTampered), asset, fs, '/dl/app.zip'),
        throwsA(isA<DownloadRefused>().having((e) => e.kind, 'kind', DownloadFailureKind.checksumMismatch)),
      );
      expect(fs.exists('/dl/app.zip'), isFalse);
    });

    test('clientOfferFor detects newer rolling build when GitHub API SHA-256 changes', () async {
      const spec = 'github:ec-/Quake3e/quake3e-windows-mingw-x86_64.zip@latest';
      final oldSha = '1' * 64;
      final newSha = '2' * 64;
      Future<ReleaseAsset> resolve(String s) async => ReleaseAsset(
            url: 'https://github.com/ec-/Quake3e/releases/download/latest/quake3e-windows-mingw-x86_64.zip',
            size: 1024,
            sha256: newSha,
            release: 'latest',
            name: 'quake3e-windows-mingw-x86_64.zip',
          );

      final same = await clientOfferFor(spec, 'latest', newSha, [spec], resolve);
      expect(same, isNull);

      final offer = await clientOfferFor(spec, 'latest', oldSha, [spec], resolve);
      expect(offer, isNotNull);
      expect(offer!.spec, spec);
      expect(offer.asset.sha256, newSha);
    });

    test('rolling specs revalidate via If-None-Match ETag and pick up upstream rebuilds immediately', () async {
      const apiUrl = 'https://api.github.com/repos/FWGS/xash3d-fwgs/releases/tags/continuous';
      const dlUrl = 'https://github.com/FWGS/xash3d-fwgs/releases/download/continuous/xash3d-fwgs-win32-amd64.7z';
      final sha1 = '1' * 64;
      final sha2 = '2' * 64;
      var phase = 1;
      final seenEtags = <String?>[];

      final tr = _MockTransport({
        apiUrl: (headers) {
          seenEtags.add(headers['if-none-match']);
          if (phase == 1) {
            return DownloadResponse(
              200,
              const {'etag': '"v1"'},
              Stream.value(utf8.encode(jsonEncode({
                'tag_name': 'continuous',
                'assets': [
                  {'name': 'xash3d-fwgs-win32-amd64.7z', 'size': 100, 'browser_download_url': dlUrl, 'digest': 'sha256:$sha1'},
                ],
              }))),
            );
          }
          if (phase == 2) {
            return DownloadResponse(304, const {'etag': '"v1"'}, const Stream.empty());
          }
          return DownloadResponse(
            200,
            const {'etag': '"v2"'},
            Stream.value(utf8.encode(jsonEncode({
              'tag_name': 'continuous',
              'assets': [
                {'name': 'xash3d-fwgs-win32-amd64.7z', 'size': 120, 'browser_download_url': dlUrl, 'digest': 'sha256:$sha2'},
              ],
            }))),
          );
        },
      });

      final fs = MemLibFs();
      final resolver = ReleaseResolver(tr, fs, '/cache', nowMs: () => 5000);
      const spec = 'github:FWGS/xash3d-fwgs/xash3d-fwgs-win32-amd64.7z@continuous';

      final first = await resolver.resolve(spec);
      expect(first.sha256, sha1);

      phase = 2;
      final unchanged = await resolver.resolve(spec);
      expect(unchanged.sha256, sha1);

      phase = 3;
      final rebuilt = await resolver.resolve(spec);
      expect(rebuilt.sha256, sha2);
      expect(rebuilt.size, 120);
      expect(seenEtags, [null, '"v1"', '"v1"']);

      resolver.invalidate(spec);
      expect(fs.exists('/cache/FWGS_xash3d-fwgs_continuous.json'), isFalse);
    });
  });

  group('Updated shipped manifests and Smokin Guns links', () {
    test('all updated rolling manifests parse cleanly on Windows and Linux', () {
      final root = repoRoot().path;
      final expectations = <String, List<(String, String, String)>>{
        'quake3.yml': [
          ('Quake3e', 'github:ec-/Quake3e/quake3e-windows-mingw-x86_64.zip@latest', 'github:ec-/Quake3e/quake3e-linux-x86_64.zip@latest'),
          ('oDFe', 'github:Defrag-racing/oDFe/oDFe-windows-x86_64.zip@latest', 'github:Defrag-racing/oDFe/oDFe-linux-x86_64.zip@latest'),
        ],
        'jediacademy.yml': [
          ('OpenJK', 'github:JACoders/OpenJK/OpenJK-windows-x86_64.zip@latest', 'github:JACoders/OpenJK/OpenJK-linux-x86_64.tar.gz@latest'),
          ('TaystJK', 'github:taysta/TaystJK/TaystJK-windows-x86_64.zip@latest-build', 'github:taysta/TaystJK/TaystJK-linux-x86_64.tar.gz@latest-build'),
        ],
        'quake2.yml': [
          ('Q2PRO', 'github:q2pro/q2pro/q2pro-client_win64_x64.zip@nightly', 'github:q2pro/q2pro/q2pro-client_win64_x64.zip@nightly'),
          ('Q2REPRO', 'github:res2k/q2repro/q2repro-rerelease-client_win64_x64.zip@nightly', 'github:res2k/q2repro/q2repro-rerelease-client_win64_x64.zip@nightly'),
        ],
        'counterstrike16.yml': [
          ('Xash3D FWGS', 'github:FWGS/xash3d-fwgs/xash3d-fwgs-win32-amd64.7z@continuous', 'github:FWGS/xash3d-fwgs/xash3d-fwgs-linux-amd64.tar.gz@continuous'),
        ],
        'valve_hl.yml': [
          ('Xash3D FWGS', 'github:FWGS/xash3d-fwgs/xash3d-fwgs-win32-amd64.7z@continuous', 'github:FWGS/xash3d-fwgs/xash3d-fwgs-linux-amd64.tar.gz@continuous'),
        ],
      };

      for (final entry in expectations.entries) {
        final txt = File('$root/data/gamedownloader/${entry.key}').readAsStringSync();
        expect(checkManifest(txt, entry.key), isNull, reason: entry.key);
        final winList = parseManifests(txt, entry.key, 'windows');
        final linList = parseManifests(txt, entry.key, 'linux');
        for (final (name, winSpec, linSpec) in entry.value) {
          final w = winList.firstWhere((c) => c.name == name);
          final l = linList.firstWhere((c) => c.name == name);
          expect(w.source, winSpec, reason: '${entry.key} win $name');
          expect(l.source, linSpec, reason: '${entry.key} lin $name');
          expect(w.client!.rolling, isTrue);
          expect(l.client!.rolling, isTrue);
        }
      }

      final sgManifest = parseManifests(
        File('$root/data/gamedownloader/smokinguns.yml').readAsStringSync(),
        'smokinguns.yml',
        'windows',
      ).single;
      expect(sgManifest.client!.page, 'https://github.com/smokin-guns/SmokinGuns');
      expect(
        File('$root/data/games/smokinguns.yml').readAsStringSync(),
        contains('download: https://github.com/smokin-guns/SmokinGuns'),
      );
    });
  });
}

/// Version shown in the title bar.
const String appVersion = '1.1.0';

/// UTC build date injected at build time via `--dart-define=REHLSW_BUILD_DATE=YYYY-MM-DD`.
const String appBuildDate = String.fromEnvironment('REHLSW_BUILD_DATE');

/// Short git commit SHA injected at build time via `--dart-define=REHLSW_BUILD_COMMIT=...`.
const String appBuildCommit = String.fromEnvironment('REHLSW_BUILD_COMMIT');

/// Target architecture injected at build time via `--dart-define=REHLSW_BUILD_ARCH=...`.
const String appBuildArch = String.fromEnvironment('REHLSW_BUILD_ARCH');

/// Build metadata shown in the About / Credits dialog, with clean fallbacks for local dev builds.
class AppBuildInfo {
  const AppBuildInfo({
    this.version = appVersion,
    this.date = appBuildDate,
    this.commit = appBuildCommit,
    required this.platform,
    this.arch = appBuildArch,
    required this.mode,
  });

  final String version;
  final String date;
  final String commit;
  final String platform;
  final String arch;
  final String mode;

  /// Formatted UTC build date line, or a clear local dev fallback when `--dart-define` was omitted.
  String get buildDateLine {
    final d = date.trim();
    if (d.isEmpty) {
      return 'Build date: local dev build';
    }
    return d.toUpperCase().endsWith('UTC') ? 'Build date: $d' : 'Build date: $d UTC';
  }

  /// Formatted build info line (platform, arch, mode, and short commit SHA).
  String get buildInfoLine {
    final cleanCommit = commit.trim();
    final cleanArch = arch.trim();
    final cleanPlatform = platform.trim();
    final host = cleanPlatform.isEmpty
        ? cleanArch
        : (cleanArch.isEmpty || cleanArch.toLowerCase() == cleanPlatform.toLowerCase()
            ? cleanPlatform
            : '$cleanPlatform $cleanArch');
    final parts = <String>[
      if (host.isNotEmpty) host,
      if (mode.trim().isNotEmpty) mode.trim(),
      cleanCommit.isNotEmpty ? cleanCommit : 'local',
    ];
    return 'Build info: ${parts.join(', ')}';
  }
}

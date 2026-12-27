import 'dart:convert';
import 'dart:io';

import 'package:rehlsw_core/rehlsw_core.dart' show DebugLog;

import 'log_redact.dart';

/// Opt-in local file writer for [DebugLog] (IO-only, desktop builds).
/// Activated only via `--debug-log`, `--debug-log=PATH`, or `REHLSW_DEBUG_LOG=1`.
class DebugLogFile {
  DebugLogFile(
    this.path, {
    this.maxBytes = defaultMaxBytes,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static const int defaultMaxBytes = 5 * 1024 * 1024;
  static const String envVarName = 'REHLSW_DEBUG_LOG';

  final String path;
  final int maxBytes;
  final DateTime Function() _now;

  RandomAccessFile? _raf;
  int _writtenBytes = 0;
  bool _closed = false;
  late final void Function(String tag, String message) _sinkFn = write;

  /// Normalizes mixed `/` and `\` separators for the host OS (preserving Windows UNC prefixes).
  static String normalizePath(String raw) {
    if (Platform.isWindows) {
      final unc = raw.startsWith(r'\\') || raw.startsWith('//');
      final body = (unc ? raw.substring(2) : raw).replaceAll('/', r'\').replaceAll(RegExp(r'\\{2,}'), r'\');
      return unc ? '\\\\$body' : body;
    }
    return raw.replaceAll(r'\', '/').replaceAll(RegExp(r'/{2,}'), '/');
  }

  /// Resolves the target log path when debug logging is requested, or null when off.
  static String? resolvePath(
    List<String> args,
    Map<String, String> env, {
    required String userDir,
  }) {
    final defaultPath = normalizePath('$userDir${Platform.pathSeparator}debug.log');
    String? flagPath;
    var enabled = false;
    for (final a in args) {
      if (a == '--debug-log') {
        enabled = true;
      } else if (a.startsWith('--debug-log=')) {
        enabled = true;
        final raw = a.substring('--debug-log='.length).trim();
        if (raw.isNotEmpty) {
          flagPath = normalizePath(raw);
        }
      }
    }
    if (!enabled && (env[envVarName]?.trim() == '1')) {
      enabled = true;
    }
    if (!enabled) {
      return null;
    }
    return flagPath ?? defaultPath;
  }

  /// Rotation sibling path (for `debug.log` -> `debug.prev.log`).
  static String prevPathOf(String logPath) {
    if (logPath.toLowerCase().endsWith('.log')) {
      return '${logPath.substring(0, logPath.length - 4)}.prev.log';
    }
    return '$logPath.prev';
  }

  /// Formats local wall-clock timestamp matching screenshot filenames: `YYYY-MM-DD HH:MM:SS.mmm`.
  static String formatTimestamp(DateTime dt) {
    final local = dt.isUtc ? dt.toLocal() : dt;
    final y = local.year.toString().padLeft(4, '0');
    final mo = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final mi = local.minute.toString().padLeft(2, '0');
    final s = local.second.toString().padLeft(2, '0');
    final ms = local.millisecond.toString().padLeft(3, '0');
    return '$y-$mo-$d $h:$mi:$s.$ms';
  }

  bool _isSafeTarget(File f) {
    try {
      if (FileSystemEntity.isLinkSync(f.path)) return false;
      if (FileSystemEntity.isLinkSync(f.parent.path)) return false;
      return true;
    } on FileSystemException {
      return false;
    }
  }

  bool _ensureOpen() {
    if (_closed) return false;
    if (_raf != null) return true;
    try {
      final f = File(path);
      if (!_isSafeTarget(f)) return false;
      if (!f.parent.existsSync()) {
        f.parent.createSync(recursive: true);
      }
      if (!_isSafeTarget(f)) return false;
      _writtenBytes = f.existsSync() ? f.lengthSync() : 0;
      _raf = f.openSync(mode: FileMode.append);
      return true;
    } on FileSystemException {
      _raf = null;
      return false;
    }
  }

  void _rotate() {
    try {
      _raf?.closeSync();
    } on FileSystemException {
      // ignore close errors during rotation
    }
    _raf = null;
    try {
      final f = File(path);
      if (!_isSafeTarget(f)) return;
      final prev = File(prevPathOf(path));
      if (FileSystemEntity.isLinkSync(prev.path)) return;
      if (prev.existsSync()) {
        prev.deleteSync();
      }
      if (f.existsSync()) {
        f.renameSync(prev.path);
      }
      _writtenBytes = 0;
      _raf = f.openSync(mode: FileMode.write);
    } on FileSystemException {
      // Fallback: truncate in place if rename fails (for example another viewer locked prev).
      try {
        final f = File(path);
        if (!_isSafeTarget(f)) return;
        _writtenBytes = 0;
        _raf = f.openSync(mode: FileMode.write);
      } on FileSystemException {
        _raf = null;
      }
    }
  }

  /// Appends one formatted, scrubbed log line and rotates when exceeding [maxBytes].
  void write(String tag, String message) {
    if (_closed) return;
    final clean = redactAll(DebugLog.scrub(message));
    final line = '${formatTimestamp(_now())} [$tag] $clean\n';
    final bytes = utf8.encode(line);
    if (!_ensureOpen()) return;
    if (_writtenBytes > 0 && _writtenBytes + bytes.length > maxBytes) {
      _rotate();
    }
    final raf = _raf;
    if (raf == null) return;
    try {
      raf.writeFromSync(bytes);
      _writtenBytes += bytes.length;
    } on FileSystemException {
      // Never throw out of logging.
    }
  }

  /// Installs this writer as [DebugLog.sink].
  void attach() {
    _closed = false;
    DebugLog.sink = _sinkFn;
  }

  /// Detaches from [DebugLog.sink] if active and closes the open file handle.
  void close() {
    if (identical(DebugLog.sink, _sinkFn)) {
      DebugLog.sink = null;
    }
    _closed = true;
    final raf = _raf;
    _raf = null;
    if (raf != null) {
      try {
        raf.closeSync();
      } on FileSystemException {
        // ignore close errors on shutdown
      }
    }
  }
}

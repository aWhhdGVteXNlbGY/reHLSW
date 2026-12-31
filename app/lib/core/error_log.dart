import 'dart:io';

import 'debug_log_file.dart';
import 'log_redact.dart';

export 'log_redact.dart';

/// Errors of this run into `errors.log` of the user folder (rotated to `errors.prev.log` at 1 MB), secrets hidden.
class ErrorLog {
  ErrorLog({this.maxBytes = 1 << 20});

  final int maxBytes;
  String? path;

  /// Optional mirror hook invoked with each scrubbed error line (used when `--debug-log` is enabled).
  void Function(String text)? onAdd;

  static bool _hasSymlinkAncestor(String targetPath) {
    var cur = File(targetPath).absolute.path;
    while (true) {
      final type = FileSystemEntity.typeSync(cur, followLinks: false);
      if (type == FileSystemEntityType.link) return true;
      final parent = Directory(cur).parent.path;
      if (parent == cur) break;
      cur = parent;
    }
    return false;
  }

  static bool _isRegularOrMissing(String filePath) {
    final type = FileSystemEntity.typeSync(filePath, followLinks: false);
    return type == FileSystemEntityType.notFound || type == FileSystemEntityType.file;
  }

  void add(String text) {
    final clean = redactAll(text);
    final mirror = onAdd;
    if (mirror != null) {
      try {
        mirror(clean);
      } on Object {
        // never throw out of error mirroring
      }
    }
    final p = path;
    if (p == null) {
      return;
    }
    try {
      final f = File(p);
      final prevPath = DebugLogFile.prevPathOf(p);
      if (_hasSymlinkAncestor(f.path) || _hasSymlinkAncestor(prevPath)) {
        return;
      }
      if (!_isRegularOrMissing(f.path) || !_isRegularOrMissing(prevPath)) {
        return;
      }
      if (f.existsSync() && f.lengthSync() > maxBytes) {
        final prev = File(prevPath);
        try {
          if (prev.existsSync()) {
            prev.deleteSync();
          }
          f.renameSync(prev.path);
        } on FileSystemException {
          // Fallback if rename fails (e.g. locked by another viewer).
          f.deleteSync();
        }
      }
      f.writeAsStringSync('${DateTime.now().toIso8601String()} $clean\n', mode: FileMode.append);
    } on FileSystemException {
      // nowhere to write
    }
  }
}

/// Platform-split local map preview loader (desktop VPK/VTF loader; no-op stub on Web Lite).
library;

import 'dart:ui' as ui;

import 'map_preview_io.dart' if (dart.library.js_interop) 'map_preview_web.dart' as impl;

/// Loads local map preview images on desktop platforms; returns null on web or when assets are unavailable.
/// Every non-null [ui.Image] returned by [load] or [cached] is a fresh clone owned by the caller and must be
/// disposed when no longer painted.
abstract final class MapPreviewLoader {
  static bool supportsGame(String game) => impl.supportsMapPreviewGame(game);

  /// True once the local asset index for [game] is ready and non-empty.
  static bool hasLocalAssets(String game) => impl.hasLocalMapPreviewAssets(game);

  static ui.Image? cached(String game, String map) => impl.cachedMapPreview(game, map);

  static Future<ui.Image?> load(String game, String map) => impl.loadMapPreview(game, map);

  static void setTestLoader(Future<ui.Image?> Function(String game, String map)? loader) =>
      impl.setTestMapPreviewLoader(loader);

  static void clearCache() => impl.clearMapPreviewCache();
}

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart' show L4d2MapInfo;

import '../../theme/theme.dart';
import '../widgets/controls.dart' show Label;
import '../widgets/menus.dart' show HoverTip;

/// Desktop-only right-hand map preview content inside a Preview band [BandWell].
/// Shows a clean 2:1 thumbnail, campaign + chapter subtitle, and a subtle segmented chapter bar.
class MapPreviewPanel extends StatelessWidget {
  const MapPreviewPanel({
    super.key,
    required this.image,
    required this.rawMap,
    this.info,
  });

  final ui.Image image;
  final String rawMap;
  final L4d2MapInfo? info;

  @override
  Widget build(BuildContext context) {
    final c = RehlswTheme.of(context);
    final m = RehlswTheme.metricsOf(context);
    final t = RehlswTheme.textOf(context);
    final mapInfo = info;
    final img = RawImage(
      key: const ValueKey<String>('details:map-preview-image'),
      image: image,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
    );
    final framed = ClipRect(child: img);

    return ColoredBox(
      key: const ValueKey<String>('details:map-preview'),
      color: c.list,
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth;
          final h = box.maxHeight;
          if (w <= 0 || h <= 0) return const SizedBox.shrink();
          final padX = m.px(8);
          final padY = m.px(6);
          final idealImgH = (w / 2.0).roundToDouble();
          final labelH = m.px(16);
          final subH = m.px(14);
          const barH = RehlswSize.heightCapacityBar;
          final fullFooterH = padY * 2 + labelH + (mapInfo != null ? subH + m.px(8) + barH : 0);
          final compactFooterH = padY + labelH + (mapInfo != null ? m.px(6) + barH : 0);

          if (h < compactFooterH + 32) {
            return HoverTip(
              message: () => rawMap,
              child: SizedBox(width: w, height: h, child: framed),
            );
          }

          final showChapterTitle = mapInfo != null && h >= idealImgH + fullFooterH;
          final useExactTwoToOne = h >= idealImgH + (showChapterTitle ? fullFooterH : compactFooterH);

          Widget footer() => Padding(
            padding: EdgeInsets.fromLTRB(padX, padY, padX, padY),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Label(
                  mapInfo != null ? mapInfo.label : rawMap,
                  key: const ValueKey<String>('details:map-preview-title'),
                  style: mapInfo != null ? t.bodyBold : t.secondary,
                  color: mapInfo != null ? c.text : c.textSecondary,
                  ellipsis: true,
                  raw: true,
                ),
                if (showChapterTitle) ...<Widget>[
                  SizedBox(height: m.px(1)),
                  Label(
                    mapInfo.chapterTitle,
                    style: t.secondary,
                    color: c.textSecondary,
                    ellipsis: true,
                    raw: true,
                  ),
                ],
                if (mapInfo != null && mapInfo.total > 0) ...<Widget>[
                  SizedBox(height: m.px(6)),
                  _ChapterBar(
                    chapter: mapInfo.chapter,
                    total: mapInfo.total,
                    filledColor: c.bar,
                    trackColor: c.track,
                  ),
                ],
              ],
            ),
          );

          return HoverTip(
            message: () => rawMap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                if (useExactTwoToOne)
                  SizedBox(width: w, height: idealImgH, child: framed)
                else
                  Expanded(child: framed),
                Container(height: 1, color: c.separator),
                footer(),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Subtle N-segment campaign chapter bar matching the Players column [CapacityBar] palette and height.
class _ChapterBar extends StatelessWidget {
  const _ChapterBar({
    required this.chapter,
    required this.total,
    required this.filledColor,
    required this.trackColor,
  });

  final int chapter;
  final int total;
  final Color filledColor;
  final Color trackColor;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: RehlswSize.heightCapacityBar,
      child: CustomPaint(
        painter: _ChapterBarPainter(
          chapter: chapter,
          total: total,
          filledColor: filledColor,
          trackColor: trackColor,
        ),
      ),
    );
  }
}

class _ChapterBarPainter extends CustomPainter {
  const _ChapterBarPainter({
    required this.chapter,
    required this.total,
    required this.filledColor,
    required this.trackColor,
  });

  final int chapter;
  final int total;
  final Color filledColor;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (total <= 0 || size.width <= 0 || size.height <= 0) return;
    const gap = 2.0;
    final totalGaps = gap * (total - 1);
    final segW = (size.width - totalGaps) / total;
    if (segW <= 0) return;
    final filledPaint = Paint()..color = filledColor;
    final trackPaint = Paint()..color = trackColor;
    for (var i = 0; i < total; i++) {
      final left = i * (segW + gap);
      final rect = Rect.fromLTWH(left, 0, segW, size.height);
      canvas.drawRect(rect, i < chapter ? filledPaint : trackPaint);
    }
  }

  @override
  bool shouldRepaint(_ChapterBarPainter old) =>
      old.chapter != chapter ||
      old.total != total ||
      old.filledColor != filledColor ||
      old.trackColor != trackColor;
}

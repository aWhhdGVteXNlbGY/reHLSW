import 'package:flutter/widgets.dart';
import 'package:rehlsw_core/rehlsw_core.dart'
    show GeoRegion, geoRegionKeyOf, isRegionBadgeCode, isoCountryTable;

import '../../theme/theme.dart';
import 'country_flag.dart';

/// Maps a region choice label or slug (`EU`, `EU West`, `Russia / East`, `NA East`, ...)
/// to its canonical [GeoRegion], or null for `All` / unknown labels.
GeoRegion? geoRegionOf(String? raw) {
  if (raw == null) {
    return null;
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'all') {
    return null;
  }
  final key = geoRegionKeyOf(trimmed);
  if (key.isEmpty) {
    return null;
  }
  for (final r in GeoRegion.values) {
    if (r.key == key) {
      return r;
    }
  }
  return null;
}

Map<String, String>? _countryCodeByName;

/// Maps an ISO country name (e.g. `Germany`) or alpha-2 code (e.g. `DE`) to its uppercase
/// code for [CountryFlag], or `''` for `All` / unknown values.
String isoCountryCodeOf(String? raw) {
  if (raw == null) {
    return '';
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.toLowerCase() == 'all') {
    return '';
  }
  final upper = trimmed.toUpperCase();
  if (upper.length == 2 && isoCountryTable.containsKey(upper)) {
    return upper;
  }
  if (isRegionBadgeCode(upper)) {
    return upper;
  }
  final lookup = _countryCodeByName ??= <String, String>{
    for (final entry in isoCountryTable.entries) entry.value.$1.toLowerCase(): entry.key,
  };
  return lookup[trimmed.toLowerCase()] ?? '';
}

/// Builds the leading icon for a Region/Country filter choice in closed boxes and dropdown menus.
Widget geoFilterLeading(String choice, {required bool byCountry, double size = 14}) {
  if (!byCountry) {
    return RegionIcon(region: geoRegionOf(choice), size: size);
  }
  final code = isoCountryCodeOf(choice);
  final slotWidth = size < 15 ? 15.0 : size;
  if (code.isEmpty) {
    return SizedBox(
      width: slotWidth,
      height: size,
      child: Center(child: RegionIcon(region: null, size: size)),
    );
  }
  return SizedBox(
    width: slotWidth,
    height: size,
    child: Center(child: CountryFlag(code: code, width: 15, height: 10)),
  );
}

/// Neutral monochrome 14x14 geographic region silhouette icon (null renders the `All` globe).
class RegionIcon extends StatelessWidget {
  const RegionIcon({
    super.key,
    required this.region,
    this.size = 14,
    this.color,
  });

  /// Geographic region silhouette to paint, or null for the `All` globe.
  final GeoRegion? region;

  /// Logical width and height in px (default 14).
  final double size;

  /// Optional explicit foreground color; defaults to inherited icon color or theme secondary text.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final inherited = context.dependOnInheritedWidgetOfExactType<IconTheme>()?.data.color;
    final resolved = color ??
        inherited ??
        RehlswTheme.maybeOf(context)?.colors.textSecondary ??
        const Color(0xFF9E9E9E);
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size.square(size),
        painter: _RegionIconPainter(region: region, color: resolved),
      ),
    );
  }
}

class _RegionIconPainter extends CustomPainter {
  const _RegionIconPainter({required this.region, required this.color});

  final GeoRegion? region;
  final Color color;

  static final Map<GeoRegion, Path> _paths = <GeoRegion, Path>{};

  static Path _pathFor(GeoRegion r) => _paths[r] ??= _buildPath(_polygons[r]!);

  static Path _buildPath(List<List<double>> polys) {
    final path = Path();
    for (final pts in polys) {
      if (pts.length < 4) {
        continue;
      }
      path.moveTo(pts[0], pts[1]);
      for (var i = 2; i + 1 < pts.length; i += 2) {
        path.lineTo(pts[i], pts[i + 1]);
      }
      path.close();
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / 14.0, size.height / 14.0);
    final r = region;
    if (r == null) {
      const cx = 7.0;
      const cy = 7.0;
      const radius = 5.35;
      const meridianRx = 2.6;
      final inner = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.95
        ..isAntiAlias = true;
      final outer = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05
        ..isAntiAlias = true;
      canvas
        ..drawOval(
          Rect.fromCenter(center: const Offset(cx, cy), width: meridianRx * 2, height: radius * 2),
          inner,
        )
        ..drawLine(const Offset(cx - radius, cy), const Offset(cx + radius, cy), inner)
        ..drawCircle(const Offset(cx, cy), radius, outer);
    } else {
      final fill = Paint()
        ..color = color
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      canvas.drawPath(_pathFor(r), fill);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_RegionIconPainter old) => old.region != region || old.color != color;
}

/// Verified 0..14 normalized silhouette polygons per [GeoRegion] (paired x, y coordinates).
const Map<GeoRegion, List<List<double>>> _polygons = <GeoRegion, List<List<double>>>{
  GeoRegion.eu: <List<double>>[
    <double>[
      5.1, 4.7, 5.7, 2.8, 7.2, 1.3, 8.8, 0.9, 9.8, 1.5, 10.0, 3.6,
      9.1, 4.6, 8.3, 4.4, 8.2, 2.8, 7.4, 3.5, 6.8, 5.1, 5.8, 5.0,
    ],
    <double>[
      2.6, 4.9, 3.5, 4.8, 3.8, 6.0, 4.4, 7.2, 3.7, 7.7, 2.4, 7.6, 2.7, 6.4,
    ],
    <double>[
      1.1, 5.9, 2.0, 5.8, 2.0, 7.1, 1.1, 7.1,
    ],
    <double>[
      3.6, 9.6, 2.6, 8.6, 3.0, 7.9, 4.5, 7.7, 5.5, 6.7, 5.9, 5.6,
      6.7, 5.7, 6.9, 6.6, 8.4, 6.0, 10.0, 5.3, 11.6, 5.5, 12.5, 6.7,
      12.4, 8.4, 11.2, 9.7, 11.0, 11.1, 10.3, 12.1, 9.7, 11.2, 9.3, 9.8,
      8.1, 9.1, 8.5, 10.7, 9.3, 12.0, 8.6, 12.6, 7.7, 11.4, 6.9, 9.8,
      6.1, 9.4, 4.6, 9.9, 4.4, 11.3, 3.6, 12.6, 1.4, 12.6, 1.0, 11.3,
      1.3, 9.8, 2.5, 9.5,
    ],
  ],
  GeoRegion.russiaEast: <List<double>>[
    <double>[
      0.8, 8.2, 1.2, 6.3, 2.1, 4.9, 3.0, 4.4, 3.5, 5.4, 4.8, 5.1,
      5.8, 4.4, 6.9, 3.2, 7.9, 3.6, 8.2, 4.5, 9.8, 4.1, 11.4, 3.0,
      13.2, 2.7, 13.1, 3.8, 12.1, 4.5, 12.5, 6.4, 11.7, 8.3, 11.1, 7.9,
      11.3, 5.9, 10.1, 5.9, 9.7, 7.3, 10.4, 8.5, 9.8, 9.4, 9.0, 8.7,
      7.6, 9.4, 6.0, 9.4, 4.3, 9.2, 2.8, 10.3, 1.9, 10.2, 1.4, 9.2,
    ],
  ],
  GeoRegion.northAmerica: <List<double>>[
    <double>[
      0.8, 2.9, 1.5, 1.8, 3.2, 1.5, 4.6, 1.9, 6.0, 1.4, 7.4, 1.6,
      7.1, 2.9, 6.8, 4.0, 7.7, 4.5, 8.6, 3.6, 8.7, 2.4, 10.1, 2.8,
      11.4, 4.2, 10.8, 5.3, 9.6, 6.1, 9.1, 7.5, 8.8, 8.6, 9.2, 10.2,
      8.4, 10.3, 7.9, 8.8, 6.5, 8.7, 5.9, 9.6, 6.6, 10.5, 7.6, 10.3,
      8.3, 10.5, 8.1, 11.4, 9.3, 12.1, 10.3, 12.5, 9.9, 13.2, 8.3, 12.7,
      6.8, 11.7, 5.2, 10.3, 4.4, 8.8, 3.8, 7.2, 3.3, 5.5, 3.1, 4.0,
      1.9, 3.9,
    ],
  ],
  GeoRegion.southAmerica: <List<double>>[
    <double>[
      4.0, 1.4, 5.1, 1.0, 6.8, 1.4, 8.3, 2.5, 10.2, 3.6, 11.6, 4.7,
      11.2, 6.1, 10.0, 7.6, 9.2, 8.6, 8.0, 9.6, 8.2, 10.0, 7.3, 11.2,
      6.7, 12.5, 5.9, 13.1, 5.1, 12.1, 4.9, 9.8, 4.7, 7.4, 3.2, 5.9,
      2.6, 4.2, 3.4, 2.6,
    ],
  ],
  GeoRegion.asia: <List<double>>[
    <double>[
      1.1, 5.4, 2.3, 3.8, 4.5, 3.0, 6.9, 2.5, 9.1, 1.9, 10.4, 2.9,
      9.8, 4.4, 10.4, 5.2, 10.1, 6.3, 9.4, 5.9, 9.2, 5.1, 9.9, 6.9,
      9.2, 8.2, 8.0, 8.7, 8.6, 10.1, 7.9, 11.0, 7.1, 10.5, 7.0, 11.5,
      7.6, 12.3, 6.9, 12.6, 6.2, 11.2, 6.0, 8.8, 5.1, 7.8, 4.1, 9.5,
      3.1, 11.1, 2.2, 9.3, 1.7, 7.5, 0.8, 6.4,
    ],
    <double>[
      12.3, 2.8, 13.2, 3.6, 12.9, 5.6, 11.9, 7.2, 10.9, 7.5, 10.7, 6.5,
      11.7, 5.3, 12.0, 3.9,
    ],
  ],
  GeoRegion.oceania: <List<double>>[
    <double>[
      7.5, 2.5, 8.4, 4.1, 9.6, 6.0, 9.7, 7.8, 8.8, 9.6, 7.6, 10.3,
      6.5, 9.7, 5.4, 8.7, 3.7, 8.7, 2.3, 9.3, 1.3, 9.0, 0.9, 7.1,
      1.3, 5.5, 3.0, 4.7, 4.3, 3.3, 5.8, 3.3, 6.0, 4.6, 6.9, 4.6,
    ],
    <double>[
      7.0, 11.0, 8.5, 11.0, 7.8, 12.4,
    ],
    <double>[
      12.1, 7.9, 13.2, 8.8, 12.5, 10.3, 11.5, 9.6,
    ],
    <double>[
      11.3, 10.4, 12.3, 11.1, 11.1, 12.8, 10.1, 12.1,
    ],
  ],
  GeoRegion.middleEast: <List<double>>[
    <double>[
      1.1, 2.4, 3.9, 2.0, 6.3, 2.2, 7.6, 3.2, 9.0, 3.6, 10.1, 3.0,
      11.6, 3.4, 12.8, 5.2, 12.5, 7.1, 11.3, 7.0, 9.8, 5.8, 8.3, 5.1,
      7.9, 5.8, 9.3, 7.1, 11.1, 7.8, 12.5, 8.6, 11.6, 10.2, 9.2, 11.4,
      6.8, 12.5, 5.8, 12.0, 5.1, 9.8, 4.3, 7.4, 3.7, 5.6, 4.4, 4.4,
      3.1, 4.4, 1.1, 4.1,
    ],
  ],
  GeoRegion.africa: <List<double>>[
    <double>[
      3.0, 1.5, 5.4, 1.1, 6.4, 2.0, 8.6, 2.0, 9.5, 3.9, 10.3, 5.2,
      12.1, 5.2, 11.5, 6.8, 10.1, 8.3, 9.6, 10.1, 8.7, 11.9, 7.4, 12.9,
      6.4, 12.2, 5.9, 10.2, 5.6, 8.2, 5.3, 6.9, 3.2, 7.0, 1.9, 6.1,
      1.3, 4.5, 1.9, 2.7,
    ],
    <double>[
      11.3, 8.9, 12.4, 9.2, 11.8, 11.8, 10.7, 11.5,
    ],
  ],
};

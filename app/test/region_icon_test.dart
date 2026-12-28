import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rehlsw/core/servers_model.dart';
import 'package:rehlsw/theme/classic_skins.g.dart';
import 'package:rehlsw/theme/theme.dart';
import 'package:rehlsw/ui/servers/bottom_parts.dart';
import 'package:rehlsw/ui/servers/country_flag.dart';
import 'package:rehlsw/ui/servers/mobile_filter_sheet.dart';
import 'package:rehlsw/ui/servers/region_icon.dart';
import 'package:rehlsw_core/rehlsw_core.dart';

import 'skins_support.dart' show pumpSkin, settle;
import 'support.dart';

void main() {
  test('geoRegionOf and isoCountryCodeOf map regions, subregions, and countries', () {
    expect(geoRegionOf(null), isNull);
    expect(geoRegionOf(''), isNull);
    expect(geoRegionOf('All'), isNull);
    for (final r in GeoRegion.values) {
      expect(geoRegionOf(r.label), r, reason: r.label);
      expect(geoRegionOf(r.key), r, reason: r.key);
    }
    for (final sub in EuSubRegion.values) {
      expect(geoRegionOf(sub.label), GeoRegion.eu, reason: sub.label);
    }
    expect(geoRegionOf('NA East'), GeoRegion.northAmerica);
    expect(geoRegionOf('South Africa'), GeoRegion.africa);

    expect(isoCountryCodeOf('All'), isEmpty);
    expect(isoCountryCodeOf(''), isEmpty);
    expect(isoCountryCodeOf('Germany'), 'DE');
    expect(isoCountryCodeOf('United States'), 'US');
    expect(isoCountryCodeOf('United Kingdom'), 'GB');
    expect(isoCountryCodeOf('de'), 'DE');
    expect(isoCountryCodeOf('REG:EU'), 'REG:EU');
  });

  testWidgets('RegionIcon renders every GeoRegion and null across Dark, Light, and 2003 skins', (t) async {
    final themes = <String, RehlswColors>{
      'Dark': RehlswColors.dark,
      'Light': RehlswColors.bright,
      '2003': classicSkinThemes['2003 Original']!,
    };
    final regions = <GeoRegion?>[null, ...GeoRegion.values];
    for (final entry in themes.entries) {
      await t.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: RehlswTheme(
            colors: entry.value,
            child: Wrap(
              children: <Widget>[
                for (final r in regions) RegionIcon(region: r),
              ],
            ),
          ),
        ),
      );
      await t.pump();
      expect(t.takeException(), isNull, reason: entry.key);
      expect(find.byType(RegionIcon), findsNWidgets(regions.length), reason: entry.key);
    }
  });

  testWidgets('FilterBand Region dropdown shows RegionIcon in closed box and open menu across Dark and Light', (t) async {
    final dbBytes = OfflineGeoIp.encodeCsv(
      '198.51.100.0,198.51.100.255,DE\n'
      '203.0.113.0,203.0.113.255,US\n',
    );
    final db = OfflineGeoIp.fromBytes(dbBytes);
    ServerRow.setGeoLookup(db.lookup);
    addTearDown(() => ServerRow.setGeoLookup(null));

    final m = model(
      net: FakeNet(
        internet: <String, List<ServerRecord>>{
          'Half-Life (Steam)': <ServerRecord>[
            rec('Berlin', '198.51.100.10', 27015, game: 'Half-Life (Steam)'),
            rec('Boston', '203.0.113.20', 27015, game: 'Half-Life (Steam)'),
          ],
        },
      ),
    );
    addTearDown(m.dispose);
    m
      ..setTab(ServersTab.internet)
      ..chooseGame('Half-Life (Steam)');
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));

    await t.binding.setSurfaceSize(const Size(1200, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));

    for (final colors in const <RehlswColors>[RehlswColors.dark, RehlswColors.bright]) {
      m.setFilters(geoRegion: '');
      await t.pumpWidget(
        RehlswHost(
          key: UniqueKey(),
          colors: colors,
          child: ListenableBuilder(
            listenable: m,
            builder: (context, _) => Align(
              alignment: Alignment.bottomLeft,
              child: FilterBand(model: m, height: 140),
            ),
          ),
        ),
      );
      await t.pump();

      final regionBox = find.byKey(const ValueKey<String>('filter:region'));
      expect(regionBox, findsOneWidget);
      final closedIcons = t.widgetList<RegionIcon>(
        find.descendant(of: regionBox, matching: find.byType(RegionIcon)),
      );
      expect(closedIcons.length, 1);
      expect(closedIcons.first.region, isNull);

      await t.tap(regionBox);
      await t.pumpAndSettle();

      final menuIcons = t.widgetList<RegionIcon>(
        find.descendant(of: find.byKey(const ValueKey<String>('menu-panel')), matching: find.byType(RegionIcon)),
      ).toList();
      expect(menuIcons.length, GeoRegion.values.length + 1);
      expect(menuIcons.first.region, isNull);
      expect(menuIcons.skip(1).map((w) => w.region).toList(), GeoRegion.values);

      await t.tap(find.text('North America'));
      await t.pumpAndSettle();

      final updated = t.widget<RegionIcon>(
        find.descendant(of: regionBox, matching: find.byType(RegionIcon)),
      );
      expect(updated.region, GeoRegion.northAmerica);
      expect(t.takeException(), isNull);
    }
  });

  testWidgets('Country filter mode shows RegionIcon globe for All and CountryFlag for countries in FilterBand and MobileFilterSheet', (t) async {
    final dbBytes = OfflineGeoIp.encodeCsv(
      '198.51.100.0,198.51.100.255,DE\n'
      '203.0.113.0,203.0.113.255,US\n',
    );
    final db = OfflineGeoIp.fromBytes(dbBytes);
    ServerRow.setGeoLookup(db.lookup);
    addTearDown(() => ServerRow.setGeoLookup(null));

    final m = model(
      net: FakeNet(
        internet: <String, List<ServerRecord>>{
          'Half-Life (Steam)': <ServerRecord>[
            rec('Berlin', '198.51.100.10', 27015, game: 'Half-Life (Steam)'),
            rec('Boston', '203.0.113.20', 27015, game: 'Half-Life (Steam)'),
          ],
        },
      ),
    );
    addTearDown(m.dispose);
    m
      ..setTab(ServersTab.internet)
      ..chooseGame('Half-Life (Steam)')
      ..setFilterByCountry(true);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.runAsync(() => Future<void>.delayed(Duration.zero));

    await t.binding.setSurfaceSize(const Size(1200, 600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      RehlswHost(
        child: ListenableBuilder(
          listenable: m,
          builder: (context, _) => Align(
            alignment: Alignment.bottomLeft,
            child: FilterBand(model: m, height: 140),
          ),
        ),
      ),
    );
    await t.pump();

    final regionBox = find.byKey(const ValueKey<String>('filter:region'));
    // Closed state for All: RegionIcon(region: null) globe, no CountryFlag.
    expect(find.descendant(of: regionBox, matching: find.byType(RegionIcon)), findsOneWidget);
    expect(t.widget<RegionIcon>(find.descendant(of: regionBox, matching: find.byType(RegionIcon))).region, isNull);
    expect(find.descendant(of: regionBox, matching: find.byType(CountryFlag)), findsNothing);

    // Open menu: globe for All + CountryFlag for Germany (DE) and United States (US).
    await t.tap(regionBox);
    await t.pumpAndSettle();
    final menuPanel = find.byKey(const ValueKey<String>('menu-panel'));
    expect(find.descendant(of: menuPanel, matching: find.byType(RegionIcon)), findsOneWidget);
    final menuFlags = t.widgetList<CountryFlag>(
      find.descendant(of: menuPanel, matching: find.byType(CountryFlag)),
    ).toList();
    expect(menuFlags.map((f) => f.code).toList(), <String>['DE', 'US']);

    // Selecting Germany puts CountryFlag(code: 'DE') into the closed box.
    await t.tap(find.text('Germany'));
    await t.pumpAndSettle();
    expect(find.descendant(of: regionBox, matching: find.byType(RegionIcon)), findsNothing);
    final closedFlag = t.widget<CountryFlag>(find.descendant(of: regionBox, matching: find.byType(CountryFlag)));
    expect(closedFlag.code, 'DE');

    // MobileFilterSheet shows the CountryFlag in its Country picker and opens menu with globe + flags.
    await t.pumpWidget(
      RehlswHost(
        key: UniqueKey(),
        child: SizedBox(
          width: 400,
          height: 600,
          child: MobileFilterSheet(model: m, onClose: () {}),
        ),
      ),
    );
    await t.pump();

    final mobileRegion = find.byKey(const ValueKey<String>('mobile-filter:region'));
    expect(mobileRegion, findsOneWidget);
    expect(find.descendant(of: mobileRegion, matching: find.byType(CountryFlag)), findsOneWidget);
    expect(
      t.widget<CountryFlag>(find.descendant(of: mobileRegion, matching: find.byType(CountryFlag))).code,
      'DE',
    );
    await t.tap(find.descendant(of: mobileRegion, matching: find.text('Germany')));
    await t.pumpAndSettle();
    final mobileMenu = find.byKey(const ValueKey<String>('menu-panel'));
    expect(find.descendant(of: mobileMenu, matching: find.byType(RegionIcon)), findsOneWidget);
    expect(
      t.widgetList<CountryFlag>(find.descendant(of: mobileMenu, matching: find.byType(CountryFlag))).map((f) => f.code).toList(),
      <String>['DE', 'US'],
    );
  });

  testWidgets('2003 Classic skin shows RegionIcon in Region mode and CountryFlag in Country mode', (t) async {
    final dbBytes = OfflineGeoIp.encodeCsv(
      '198.51.100.0,198.51.100.255,DE\n'
      '203.0.113.0,203.0.113.255,US\n',
    );
    final db = OfflineGeoIp.fromBytes(dbBytes);
    ServerRow.setGeoLookup(db.lookup);
    addTearDown(() => ServerRow.setGeoLookup(null));

    final net = FakeNet(
      internet: <String, List<ServerRecord>>{
        'Quake 3 Arena': <ServerRecord>[
          rec('Berlin', '198.51.100.10', 27960, game: 'Quake 3 Arena'),
          rec('Boston', '203.0.113.20', 27960, game: 'Quake 3 Arena'),
        ],
      },
    );
    final (m, ui, _) = await pumpSkin(t, '2003', size: const Size(1020, 744), net: net);
    ServerRow.setGeoLookup(db.lookup);
    ui.setFilters(true);
    await t.runAsync(() => Future<void>.delayed(Duration.zero));
    await t.pump();
    await t.pump();
    expect(m.geoCountries, <String>['All', 'Germany', 'United States']);

    final regionBox = find.byKey(const ValueKey<String>('filter:region'));
    expect(regionBox, findsOneWidget);
    expect(find.descendant(of: regionBox, matching: find.byType(RegionIcon)), findsOneWidget);

    await t.tap(regionBox);
    await t.pumpAndSettle();
    final menuPanel = find.byKey(const ValueKey<String>('menu-panel'));
    expect(find.descendant(of: menuPanel, matching: find.byType(RegionIcon)), findsNWidgets(GeoRegion.values.length + 1));

    // Close the 2003 menu by tapping a menu item (EU) and verify closed RegionIcon updates.
    final euRow = find.descendant(
      of: menuPanel,
      matching: find.byWidgetPredicate((w) => w is RegionIcon && w.region == GeoRegion.eu),
    );
    await t.tap(euRow);
    await t.pumpAndSettle();
    expect(
      t.widget<RegionIcon>(find.descendant(of: regionBox, matching: find.byType(RegionIcon))).region,
      GeoRegion.eu,
    );

    // Switch to Country mode in 2003 Classic.
    m.setFilterByCountry(true);
    await t.pump();
    await t.tap(regionBox);
    await t.pumpAndSettle();
    expect(find.descendant(of: menuPanel, matching: find.byType(RegionIcon)), findsOneWidget);
    expect(
      t.widgetList<CountryFlag>(find.descendant(of: menuPanel, matching: find.byType(CountryFlag))).map((f) => f.code).toList(),
      <String>['DE', 'US'],
    );
    await settle(t);
  });
}

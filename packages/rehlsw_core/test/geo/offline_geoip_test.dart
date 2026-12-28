import 'dart:typed_data';

import 'package:rehlsw_core/src/geo/offline_geoip.dart';
import 'package:test/test.dart';

void main() {
  group('OfflineGeoIp RGEO v1 and v2 binary formats', () {
    const sampleCsv = '''
# DB-IP Country Lite sample
0.0.0.0,0.255.255.255,ZZ
"1.0.0.0","1.0.0.255","AU"
1.0.1.0,1.0.3.255,CN
"8.8.8.0","8.8.8.255","US"
"8.8.9.0","8.8.9.255","US"
185.0.0.0,185.0.0.255,DE
185.0.1.0,185.0.1.255,DE
194.0.0.0,194.0.0.255,GB
2001:db8::,2001:db8:ffff:ffff:ffff:ffff:ffff:ffff,US
''';

    test('RGEO v1 remains readable and matches fixed-size layout', () {
      final bytes = OfflineGeoIp.encodeCsv(sampleCsv, version: OfflineGeoIp.formatVersionV1);
      expect(bytes.sublist(0, 4), OfflineGeoIp.magic);
      expect(bytes[4], OfflineGeoIp.formatVersionV1);
      expect(bytes.length, OfflineGeoIp.headerSize + 5 * OfflineGeoIp.recordSize);

      final db = OfflineGeoIp.fromBytes(bytes);
      expect(db.version, OfflineGeoIp.formatVersionV1);
      expect(db.recordCount, 5);
      expect(db.lookup('1.0.0.1')?.countryCode, 'AU');
      expect(db.lookup('8.8.8.0')?.countryCode, 'US');
      expect(db.lookup('8.8.9.255')?.countryCode, 'US');
      expect(db.lookup('185.0.1.42')?.countryCode, 'DE');
      expect(db.lookup('::ffff:194.0.0.10')?.countryCode, 'GB');
      expect(db.lookup('0.0.0.1'), isNull);
    });

    test('RGEO v2 (default) compiles DB-IP CSV, merges adjacent ranges, and resolves lookups', () {
      final bytes = OfflineGeoIp.encodeCsv(sampleCsv);
      expect(bytes.sublist(0, 4), OfflineGeoIp.magic);
      expect(bytes[4], OfflineGeoIp.formatVersionV2);

      final db = OfflineGeoIp.fromBytes(bytes);
      expect(db.version, OfflineGeoIp.formatVersionV2);
      // 8.8.8.0-8.8.8.255 + 8.8.9.0-8.8.9.255 merged into 1; 185.0.0.0 + 185.0.1.0 merged into 1.
      // Total unique ranges: AU, CN, US, DE, GB = 5.
      expect(db.recordCount, 5);

      final au = db.lookup('1.0.0.1');
      expect(au, isNotNull);
      expect(au!.countryCode, 'AU');
      expect(au.countryName, 'Australia');
      expect(au.regionKey, 'oceania');
      expect(au.regionLabel, 'Oceania');

      final usStart = db.lookup('8.8.8.0');
      final usEnd = db.lookup('8.8.9.255');
      expect(usStart?.countryCode, 'US');
      expect(usEnd?.countryCode, 'US');
      expect(usEnd?.regionLabel, 'North America');

      final de = db.lookup('185.0.1.42');
      expect(de?.countryCode, 'DE');
      expect(de?.countryName, 'Germany');
      expect(de?.regionKey, 'eu');
      expect(de?.regionLabel, 'EU');
      expect(de?.subRegionKey, 'eu_central');
      expect(de?.subRegionLabel, 'EU Central');

      // IPv4-mapped IPv6 works too.
      final gb = db.lookup('::ffff:194.0.0.10');
      expect(gb?.countryCode, 'GB');
      expect(gb?.regionLabel, 'EU');
      expect(gb?.subRegionKey, 'eu_west');
      expect(gb?.subRegionLabel, 'EU West');

      expect(au.subRegionKey, isEmpty);
      expect(usEnd?.subRegionLabel, isEmpty);

      // Gaps and private/unmapped ranges return null.
      expect(db.lookup('0.0.0.1'), isNull);
      expect(db.lookup('10.0.0.1'), isNull);
      expect(db.lookup('8.8.10.0'), isNull);
      expect(db.lookup('not-an-ip'), isNull);
    });

    test('RGEO v2 handles empty tables, zero start, and 255.255.255.255 boundary', () {
      final emptyV2 = OfflineGeoIp.encodeRanges(const []);
      final emptyDb = OfflineGeoIp.fromBytes(emptyV2);
      expect(emptyDb.version, OfflineGeoIp.formatVersionV2);
      expect(emptyDb.recordCount, 0);
      expect(emptyDb.lookup('8.8.8.8'), isNull);

      final edgeRanges = const [
        GeoIpRange(0, 0, 'US'),
        GeoIpRange(1, 0x0000FFFF, 'DE'),
        GeoIpRange(0xFFFFFFFE, 0xFFFFFFFF, 'JP'),
      ];
      final v1Db = OfflineGeoIp.fromBytes(
        OfflineGeoIp.encodeRanges(edgeRanges, version: OfflineGeoIp.formatVersionV1),
      );
      final v2Db = OfflineGeoIp.fromBytes(
        OfflineGeoIp.encodeRanges(edgeRanges, version: OfflineGeoIp.formatVersionV2),
      );
      expect(v2Db.toRanges(), equals(v1Db.toRanges()));
      expect(v2Db.lookupUint32(0)?.countryCode, 'US');
      expect(v2Db.lookupUint32(1)?.countryCode, 'DE');
      expect(v2Db.lookupUint32(0x0000FFFF)?.countryCode, 'DE');
      expect(v2Db.lookupUint32(0x00010000), isNull);
      expect(v2Db.lookupUint32(0xFFFFFFFE)?.countryCode, 'JP');
      expect(v2Db.lookupUint32(0xFFFFFFFF)?.countryCode, 'JP');
    });

    test('sorts out-of-order CSV entries and handles overlapping ranges deterministically', () {
      const csv = '''
91.0.0.0,91.0.0.255,PL
5.0.0.0,5.0.0.255,SE
5.0.0.128,5.0.1.255,NO
''';
      final db = OfflineGeoIp.fromBytes(OfflineGeoIp.encodeCsv(csv));
      expect(db.lookup('5.0.0.10')?.countryCode, 'SE');
      expect(db.lookup('5.0.0.10')?.regionLabel, 'EU');
      expect(db.lookup('5.0.1.10')?.countryCode, 'NO');
      expect(db.lookup('91.0.0.5')?.countryCode, 'PL');
      expect(db.lookup('91.0.0.5')?.regionLabel, 'EU');
    });

    test('rejects invalid magic, unsupported version, and truncated v1/v2 buffers', () {
      expect(() => OfflineGeoIp.fromBytes(Uint8List(4)), throwsFormatException);
      expect(
        () => OfflineGeoIp.fromBytes(Uint8List.fromList([0x00, 0x00, 0x00, 0x00, 1, 0, 0, 0, 0, 0, 0, 0])),
        throwsFormatException,
      );
      // Unsupported version 3.
      expect(
        () => OfflineGeoIp.fromBytes(Uint8List.fromList([0x52, 0x47, 0x45, 0x4F, 3, 0, 0, 0, 0, 0, 0, 0])),
        throwsFormatException,
      );
      // v1 claims 1 record (needs 22 bytes) but only provides 12 bytes.
      expect(
        () => OfflineGeoIp.fromBytes(Uint8List.fromList([0x52, 0x47, 0x45, 0x4F, 1, 0, 0, 0, 0, 0, 0, 1])),
        throwsFormatException,
      );
      // v2 truncated header.
      expect(
        () => OfflineGeoIp.fromBytes(Uint8List.fromList([0x52, 0x47, 0x45, 0x4F, 2, 0, 1, 0x44])),
        throwsFormatException,
      );
      // v2 claims 1 record with ccTableLen=1 ("DE"), but has no record payload bytes.
      expect(
        () => OfflineGeoIp.fromBytes(
          Uint8List.fromList([0x52, 0x47, 0x45, 0x4F, 2, 0, 1, 0x44, 0x45, 0, 0, 0, 1]),
        ),
        throwsFormatException,
      );
      // v2 out-of-range ccIdx (ccIdx = 1 when ccTableLen = 1).
      expect(
        () => OfflineGeoIp.fromBytes(
          Uint8List.fromList([0x52, 0x47, 0x45, 0x4F, 2, 0, 1, 0x44, 0x45, 0, 0, 0, 1, 1, 1, 1]),
        ),
        throwsFormatException,
      );
    });

    test('RGEO v2 is significantly smaller than v1 and matches all 20,000 ranges identically', () {
      final codes = ['DE', 'US', 'FR', 'GB', 'JP', 'BR', 'AU', 'SE', 'ES', 'RO', 'AE', 'ZA'];
      final ranges = <GeoIpRange>[];
      var cursor = 0x0B000000; // 11.0.0.0
      for (var i = 0; i < 20000; i++) {
        ranges.add(GeoIpRange(cursor, cursor + 255, codes[i % codes.length]));
        // Mix contiguous ranges (startDelta=1) and small gaps (startDelta=257) like DB-IP.
        cursor += (i % 4 == 0) ? 512 : 256;
      }
      final v1Bytes = OfflineGeoIp.encodeRanges(ranges, version: OfflineGeoIp.formatVersionV1);
      final v2Bytes = OfflineGeoIp.encodeRanges(ranges, version: OfflineGeoIp.formatVersionV2);
      expect(v1Bytes.length, OfflineGeoIp.headerSize + 20000 * OfflineGeoIp.recordSize);
      expect(v2Bytes.length, lessThan(v1Bytes.length ~/ 2));

      final v1Db = OfflineGeoIp.fromBytes(v1Bytes);
      final v2Db = OfflineGeoIp.fromBytes(v2Bytes);
      expect(v2Db.recordCount, v1Db.recordCount);
      expect(v2Db.toRanges(), equals(v1Db.toRanges()));

      for (var i = 0; i < 1000; i++) {
        final idx = (i * 19) % 20000;
        final ipInt = ranges[idx].start + 42;
        expect(v2Db.lookupUint32(ipInt), equals(v1Db.lookupUint32(ipInt)));
        expect(v2Db.lookupUint32(ipInt)?.countryCode, codes[idx % codes.length]);
      }
    });
  });

  group('ISO-3166-1 alpha-2 country and region table', () {
    test('covers all 249 ISO-3166-1 alpha-2 codes and all target regions', () {
      expect(isoCountryTable.length, greaterThanOrEqualTo(249));
      final seenRegions = <String>{};
      final seenEuSubRegions = <String>{};
      isoCountryTable.forEach((code, entry) {
        expect(code.length, 2);
        expect(code, code.toUpperCase());
        expect(entry.$1.isNotEmpty, isTrue);
        seenRegions.add(entry.$2.label);
        if (entry.$2 == GeoRegion.eu) {
          expect(entry.$3, isNotNull, reason: '$code must have an EU sub-region');
          seenEuSubRegions.add(entry.$3!.label);
        } else {
          expect(entry.$3, isNull, reason: '$code must not have an EU sub-region');
        }
      });
      expect(
        seenRegions,
        unorderedEquals([
          'EU',
          'Russia / East',
          'North America',
          'South America',
          'Asia',
          'Oceania',
          'Middle East',
          'Africa',
        ]),
      );
      expect(
        seenEuSubRegions,
        unorderedEquals([
          'EU West',
          'EU Central',
          'EU East',
          'EU North',
          'EU South',
        ]),
      );

      for (final cc in const <String>['RU', 'BY', 'UA', 'MD', 'GE', 'AM', 'AZ', 'KZ', 'KG', 'TJ', 'TM', 'UZ']) {
        final loc = OfflineGeoIp.byCountryCode(cc);
        expect(loc, isNotNull, reason: cc);
        expect(loc!.regionKey, GeoRegion.russiaEast.key, reason: cc);
        expect(loc.regionLabel, 'Russia / East', reason: cc);
        expect(loc.subRegionKey, isEmpty, reason: cc);
        expect(loc.subRegionLabel, isEmpty, reason: cc);
      }

      expect(OfflineGeoIp.byCountryCode('de')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('de')?.subRegionLabel, 'EU Central');
      expect(OfflineGeoIp.byCountryCode('pl')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('pl')?.subRegionLabel, 'EU Central');
      expect(OfflineGeoIp.byCountryCode('fr')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('fr')?.subRegionLabel, 'EU West');
      expect(OfflineGeoIp.byCountryCode('ro')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('ro')?.subRegionLabel, 'EU East');
      expect(OfflineGeoIp.byCountryCode('bg')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('bg')?.subRegionLabel, 'EU East');
      expect(OfflineGeoIp.byCountryCode('fi')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('fi')?.subRegionLabel, 'EU North');
      expect(OfflineGeoIp.byCountryCode('it')?.regionLabel, 'EU');
      expect(OfflineGeoIp.byCountryCode('it')?.subRegionLabel, 'EU South');
      expect(OfflineGeoIp.byCountryCode('ca')?.regionLabel, 'North America');
      expect(OfflineGeoIp.byCountryCode('ar')?.regionLabel, 'South America');
      expect(OfflineGeoIp.byCountryCode('kr')?.regionLabel, 'Asia');
      expect(OfflineGeoIp.byCountryCode('nz')?.regionLabel, 'Oceania');
      expect(OfflineGeoIp.byCountryCode('tr')?.regionLabel, 'Middle East');
      expect(OfflineGeoIp.byCountryCode('eg')?.regionLabel, 'Africa');
    });
  });

  group('Curated Valve datacenter GeoIP overrides', () {
    test('overrides mislabeled Valve AS32590 /24 blocks ahead of DB-IP Country Lite', () {
      // Simulate the mislabeled DB-IP Country Lite assignments for all 6 Valve /24 blocks and adjacent blocks.
      const mislabeledCsv = '''
103.10.124.0,103.10.126.255,US
103.28.53.0,103.28.55.255,SG
155.133.223.0,155.133.226.255,US
155.133.245.0,155.133.247.255,US
162.254.197.0,162.254.199.255,UA
''';
      final db = OfflineGeoIp.fromBytes(OfflineGeoIp.encodeCsv(mislabeledCsv));

      final syd = db.lookup('103.10.125.42');
      expect(syd?.countryCode, 'AU');
      expect(syd?.countryName, 'Australia');
      expect(syd?.regionLabel, 'Oceania');
      expect(syd?.subRegionLabel, isEmpty);

      final hkg = db.lookup('103.28.54.17');
      expect(hkg?.countryCode, 'HK');
      expect(hkg?.countryName, 'Hong Kong');
      expect(hkg?.regionLabel, 'Asia');
      expect(hkg?.subRegionLabel, isEmpty);

      final mad = db.lookup('155.133.246.200');
      expect(mad?.countryCode, 'ES');
      expect(mad?.countryName, 'Spain');
      expect(mad?.regionLabel, 'EU');
      expect(mad?.subRegionLabel, 'EU South');

      final sto = db.lookup('162.254.198.133');
      expect(sto?.countryCode, 'SE');
      expect(sto?.countryName, 'Sweden');
      expect(sto?.regionLabel, 'EU');
      expect(sto?.subRegionLabel, 'EU North');

      final bom = db.lookup('155.133.224.0');
      expect(bom?.countryCode, 'IN');
      expect(bom?.countryName, 'India');
      expect(bom?.regionLabel, 'Asia');

      final maa = db.lookup('::ffff:155.133.225.255');
      expect(maa?.countryCode, 'IN');
      expect(maa?.countryName, 'India');
      expect(maa?.regionLabel, 'Asia');

      // Adjacent /24 blocks remain untouched and resolve from the underlying DB.
      expect(db.lookup('103.10.124.1')?.countryCode, 'US');
      expect(db.lookup('103.10.126.1')?.countryCode, 'US');
      expect(db.lookup('103.28.53.1')?.countryCode, 'SG');
      expect(db.lookup('155.133.226.1')?.countryCode, 'US');
      expect(db.lookup('155.133.245.1')?.countryCode, 'US');
      expect(db.lookup('162.254.197.1')?.countryCode, 'UA');
      expect(db.lookup('162.254.199.1')?.countryCode, 'UA');
    });
  });
}

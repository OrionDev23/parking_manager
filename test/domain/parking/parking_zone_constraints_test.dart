import 'package:flutter_test/flutter_test.dart';

import 'package:parc_oto/domain/parking/parking_geometry.dart';
import 'package:parc_oto/domain/parking/parking_models.dart';
import 'package:parc_oto/domain/parking/parking_zone_constraints.dart';

void main() {
  final createdAt = DateTime.utc(2026, 11, 29);

  ParkingZone zone(ParkingPolygon boundary) => ParkingZone(
        id: 'zone-test',
        companyId: 'company-test',
        parkingLotId: 'lot-test',
        code: 'A',
        name: 'Zone A',
        boundary: boundary,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

  ParkingSpace rectangle({
    String id = 'space-test',
    double centerX = 5,
    double centerY = 5,
    double width = 2,
    double length = 2,
  }) =>
      ParkingSpace(
        id: id,
        companyId: 'company-test',
        parkingZoneId: 'zone-test',
        code: id.toUpperCase(),
        rectangle: ParkingSpaceGeometry(
          centerX: centerX,
          centerY: centerY,
          width: width,
          length: length,
        ),
        createdAt: createdAt,
        updatedAt: createdAt,
      );

  group('Parking zone boundary constraints', () {
    test('accepts a space fully contained in a rectangular zone', () {
      final boundary = zone(ParkingPolygon(points: const [
        ParkingPoint(x: 0, y: 0),
        ParkingPoint(x: 10, y: 0),
        ParkingPoint(x: 10, y: 10),
        ParkingPoint(x: 0, y: 10),
      ]));

      expect(parkingSpaceFitsZone(rectangle(), boundary), isTrue);
    });

    test('rejects a footprint crossing a concave zone notch', () {
      final concave = zone(ParkingPolygon(points: const [
        ParkingPoint(x: 0, y: 0),
        ParkingPoint(x: 10, y: 0),
        ParkingPoint(x: 10, y: 10),
        ParkingPoint(x: 6, y: 10),
        ParkingPoint(x: 6, y: 4),
        ParkingPoint(x: 4, y: 4),
        ParkingPoint(x: 4, y: 10),
        ParkingPoint(x: 0, y: 10),
      ]));

      expect(
        parkingSpaceFitsZone(
          rectangle(centerX: 5, centerY: 7, width: 4, length: 2),
          concave,
        ),
        isFalse,
      );
    });

    test('validates plan bounds and rejects spaces excluded by an edit', () {
      final editedZone = zone(ParkingPolygon(points: const [
        ParkingPoint(x: 0, y: 0),
        ParkingPoint(x: 4, y: 0),
        ParkingPoint(x: 4, y: 10),
        ParkingPoint(x: 0, y: 10),
      ]));
      final layout = ParkingLayout(
        id: 'layout-test',
        companyId: 'company-test',
        parkingLotId: 'lot-test',
        name: 'Plan',
        version: 1,
        widthM: 10,
        heightM: 10,
        createdAt: createdAt,
        updatedAt: createdAt,
      );

      expect(
        () => validateParkingZoneBoundary(
          zone: editedZone,
          layout: layout,
          spaces: [rectangle()],
        ),
        throwsArgumentError,
      );

      final outsidePlan = zone(ParkingPolygon(points: const [
        ParkingPoint(x: 0, y: 0),
        ParkingPoint(x: 12, y: 0),
        ParkingPoint(x: 12, y: 5),
        ParkingPoint(x: 0, y: 5),
      ]));
      expect(
        () => validateParkingZoneBoundary(zone: outsidePlan, layout: layout),
        throwsArgumentError,
      );
    });
  });
}

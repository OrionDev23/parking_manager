import 'package:flutter_test/flutter_test.dart';

import 'package:parc_oto/domain/parking/parking_geometry.dart';
import 'package:parc_oto/domain/parking/parking_models.dart';
import 'package:parc_oto/domain/parking/parking_zone_geometry_operations.dart';

void main() {
  ParkingPolygon rectangle(
    double left,
    double bottom,
    double right,
    double top, {
    bool clockwise = false,
  }) =>
      ParkingPolygon(
        points: clockwise
            ? [
                ParkingPoint(x: left, y: bottom),
                ParkingPoint(x: left, y: top),
                ParkingPoint(x: right, y: top),
                ParkingPoint(x: right, y: bottom),
              ]
            : [
                ParkingPoint(x: left, y: bottom),
                ParkingPoint(x: right, y: bottom),
                ParkingPoint(x: right, y: top),
                ParkingPoint(x: left, y: top),
              ],
      );

  group('Parking zone polygon operations', () {
    test('offset expands and contracts a counter-clockwise rectangle', () {
      final source = rectangle(0, 0, 10, 10);
      final expanded = offsetParkingPolygon(source, 1);
      final contracted = offsetParkingPolygon(source, -1);

      expect(expanded.signedArea, 144);
      expect(contracted.signedArea, 64);
      expect(expanded.points.map((point) => point.x).reduce((a, b) => a < b ? a : b), -1);
      expect(expanded.points.map((point) => point.y).reduce((a, b) => a < b ? a : b), -1);
      expect(contracted.points.map((point) => point.x).reduce((a, b) => a < b ? a : b), 1);
      expect(contracted.points.map((point) => point.y).reduce((a, b) => a < b ? a : b), 1);
    });

    test('offset preserves clockwise winding and rejects a collapsed polygon', () {
      final source = rectangle(0, 0, 10, 10, clockwise: true);
      final expanded = offsetParkingPolygon(source, 1);

      expect(expanded.signedArea, -144);
      expect(
        () => offsetParkingPolygon(source, -6),
        throwsArgumentError,
      );
    });

    test('rejects zero, non-finite and excessive-miter offsets', () {
      final source = rectangle(0, 0, 10, 10);
      expect(() => offsetParkingPolygon(source, 0), throwsArgumentError);
      expect(
        () => offsetParkingPolygon(source, double.infinity),
        throwsArgumentError,
      );
      expect(
        () => offsetParkingPolygon(source, 1, miterLimit: .5),
        throwsArgumentError,
      );
    });

    test('splits a convex rectangle into two area-preserving polygons', () {
      final source = rectangle(0, 0, 10, 10);
      final parts = splitConvexParkingPolygon(
        source,
        lineStart: const ParkingPoint(x: 5, y: -2),
        lineEnd: const ParkingPoint(x: 5, y: 12),
      );

      expect(parts, hasLength(2));
      expect(parts[0].signedArea.abs(), 50);
      expect(parts[1].signedArea.abs(), 50);
      expect(
        parts[0].signedArea.abs() + parts[1].signedArea.abs(),
        source.signedArea.abs(),
      );
      expect(parts.every((part) => part.points.length == 4), isTrue);
    });

    test('split rejects a line that does not cut the polygon twice', () {
      expect(
        () => splitConvexParkingPolygon(
          rectangle(0, 0, 10, 10),
          lineStart: const ParkingPoint(x: 12, y: 0),
          lineEnd: const ParkingPoint(x: 12, y: 10),
        ),
        throwsArgumentError,
      );
    });

    test('split refuses concave polygons rather than returning one incomplete part', () {
      final concave = ParkingPolygon(points: const [
        ParkingPoint(x: 0, y: 0),
        ParkingPoint(x: 10, y: 0),
        ParkingPoint(x: 10, y: 10),
        ParkingPoint(x: 6, y: 10),
        ParkingPoint(x: 6, y: 4),
        ParkingPoint(x: 4, y: 4),
        ParkingPoint(x: 4, y: 10),
        ParkingPoint(x: 0, y: 10),
      ]);

      expect(
        () => splitConvexParkingPolygon(
          concave,
          lineStart: const ParkingPoint(x: 5, y: 0),
          lineEnd: const ParkingPoint(x: 5, y: 10),
        ),
        throwsArgumentError,
      );
    });

    test('merges adjacent polygons sharing one complete reversed edge', () {
      final left = rectangle(0, 0, 5, 10);
      final right = rectangle(5, 0, 10, 10);
      final merged = mergeAdjacentParkingPolygons(left, right);

      expect(merged.signedArea, 100);
      expect(merged.points, hasLength(6));
      expect(parkingPolygonsOverlap(left, right), isFalse);
      expect(parkingPolygonsOverlap(merged, left), isTrue);
    });

    test('merge rejects gaps and partial shared edges', () {
      expect(
        () => mergeAdjacentParkingPolygons(
          rectangle(0, 0, 5, 10),
          rectangle(5.1, 0, 10, 10),
        ),
        throwsArgumentError,
      );
      expect(
        () => mergeAdjacentParkingPolygons(
          rectangle(0, 0, 5, 10),
          rectangle(5, 2, 10, 8),
        ),
        throwsArgumentError,
      );
    });

    test('polygon overlap detects containment and proper crossings but not adjacency', () {
      expect(
        parkingPolygonsOverlap(
          rectangle(0, 0, 10, 10),
          rectangle(10, 0, 20, 10),
        ),
        isFalse,
      );
      expect(
        parkingPolygonsOverlap(
          rectangle(0, 0, 10, 10),
          rectangle(2, 2, 4, 4),
        ),
        isTrue,
      );
      expect(
        parkingPolygonsOverlap(
          rectangle(0, 0, 10, 10),
          rectangle(8, 2, 12, 8),
        ),
        isTrue,
      );
      expect(
        parkingPolygonsOverlap(
          rectangle(0, 0, 10, 10),
          rectangle(0, 0, 10, 10, clockwise: true),
        ),
        isTrue,
      );
    });

    test('translation preserves polygon area and shape', () {
      final source = rectangle(0, 0, 10, 10);
      final translated = translateParkingPolygon(
        source,
        dx: 2.5,
        dy: -3,
      );

      expect(translated.signedArea, source.signedArea);
      expect(translated.points.first.x, 2.5);
      expect(translated.points.first.y, -3);
    });
  });
}

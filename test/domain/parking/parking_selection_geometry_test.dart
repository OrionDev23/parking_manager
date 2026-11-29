import 'package:flutter_test/flutter_test.dart';
import 'package:parc_oto/domain/parking/parking_geometry.dart';
import 'package:parc_oto/domain/parking/parking_selection_geometry.dart';

void main() {
  group('CAD parking space selection window', () {
    const spaceA = [
      ParkingPoint(x: 1, y: 1),
      ParkingPoint(x: 3, y: 1),
      ParkingPoint(x: 3, y: 3),
      ParkingPoint(x: 1, y: 3),
    ];
    const spaceB = [
      ParkingPoint(x: 8, y: 1),
      ParkingPoint(x: 10, y: 1),
      ParkingPoint(x: 10, y: 3),
      ParkingPoint(x: 8, y: 3),
    ];
    const largePolygon = [
      ParkingPoint(x: 1, y: 1),
      ParkingPoint(x: 10, y: 1),
      ParkingPoint(x: 10, y: 10),
      ParkingPoint(x: 1, y: 10),
    ];

    test('left-to-right selects only fully contained footprints', () {
      final selected = selectParkingSpacesByWindow(
        footprints: {'A': spaceA, 'B': spaceB},
        first: const ParkingPoint(x: 0, y: 0),
        second: const ParkingPoint(x: 5, y: 5),
        crossing: false,
      );
      expect(selected, {'A'});
    });

    test('right-to-left crossing selects polygons touching the window', () {
      final selected = selectParkingSpacesByWindow(
        footprints: {'A': spaceA, 'B': spaceB},
        first: const ParkingPoint(x: 5, y: 0),
        second: const ParkingPoint(x: 2, y: 5),
        crossing: true,
      );
      expect(selected, {'A'});
    });

    test('crossing detects a window fully contained by a large polygon', () {
      final selected = selectParkingSpacesByWindow(
        footprints: {'large': largePolygon},
        first: const ParkingPoint(x: 4, y: 4),
        second: const ParkingPoint(x: 6, y: 6),
        crossing: true,
      );
      expect(selected, {'large'});
    });

    test('crossing does not select a disjoint polygon inside its empty bbox', () {
      const concave = [
        ParkingPoint(x: 1, y: 1),
        ParkingPoint(x: 8, y: 1),
        ParkingPoint(x: 8, y: 2),
        ParkingPoint(x: 2, y: 2),
        ParkingPoint(x: 2, y: 8),
        ParkingPoint(x: 1, y: 8),
      ];
      final selected = selectParkingSpacesByWindow(
        footprints: {'concave': concave},
        first: const ParkingPoint(x: 4, y: 4),
        second: const ParkingPoint(x: 5, y: 5),
        crossing: true,
      );
      expect(selected, isEmpty);
    });

    test('rejects non-finite windows and ignores degenerate windows', () {
      expect(
        () => selectParkingSpacesByWindow(
          footprints: {'A': spaceA},
          first: const ParkingPoint(x: double.nan, y: 0),
          second: const ParkingPoint(x: 5, y: 5),
          crossing: true,
        ),
        throwsArgumentError,
      );
      expect(
        selectParkingSpacesByWindow(
          footprints: {'A': spaceA},
          first: const ParkingPoint(x: 1, y: 1),
          second: const ParkingPoint(x: 1, y: 5),
          crossing: true,
        ),
        isEmpty,
      );
    });
  });
}

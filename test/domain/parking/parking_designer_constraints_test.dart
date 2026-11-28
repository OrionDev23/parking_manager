import 'package:flutter_test/flutter_test.dart';
import 'package:parc_oto/domain/parking/parking_designer_constraints.dart';
import 'package:parc_oto/domain/parking/parking_geometry.dart';

void main() {
  group('Parking designer constraints', () {
    test('snaps absolute coordinates to the metric grid', () {
      final point = snapParkingCoordinate(
        const ParkingPoint(x: 2.24, y: 3.76),
        0.5,
      );

      expect(point.x, 2.0);
      expect(point.y, 4.0);
    });

    test('keeps the dominant axis in orthogonal mode', () {
      final delta = constrainParkingDisplacement(
        const ParkingPoint(x: 1.2, y: -4.4),
        orthogonal: true,
        snapToGrid: false,
        gridStepM: 0.25,
      );

      expect(delta.x, 0);
      expect(delta.y, -4.4);
    });

    test('snaps movement deltas without distorting geometry', () {
      final delta = constrainParkingDisplacement(
        const ParkingPoint(x: 2.24, y: 1.76),
        orthogonal: false,
        snapToGrid: true,
        gridStepM: 0.5,
      );

      expect(delta.x, 2.0);
      expect(delta.y, 2.0);
    });

    test('applies orthogonal constraint before grid snapping', () {
      final delta = constrainParkingDisplacement(
        const ParkingPoint(x: 3.2, y: 1.7),
        orthogonal: true,
        snapToGrid: true,
        gridStepM: 0.5,
      );

      expect(delta.x, 3.0);
      expect(delta.y, 0);
    });

    test('rejects invalid grid spacing and non-finite points', () {
      expect(
        () => snapParkingCoordinate(
          const ParkingPoint(x: 1, y: 2),
          0,
        ),
        throwsArgumentError,
      );
      expect(
        () => constrainParkingDisplacement(
          const ParkingPoint(x: double.nan, y: 1),
          orthogonal: false,
          snapToGrid: true,
          gridStepM: 0.25,
        ),
        throwsArgumentError,
      );
    });
  });
}

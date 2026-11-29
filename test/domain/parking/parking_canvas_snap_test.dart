import 'package:flutter_test/flutter_test.dart';
import 'package:parc_oto/domain/parking/parking_canvas_document.dart';
import 'package:parc_oto/domain/parking/parking_canvas_snap.dart';
import 'package:parc_oto/domain/parking/parking_geometry.dart';

void main() {
  const rectangle = ParkingCanvasObject(
    id: 'rect',
    type: ParkingCanvasObjectType.rectangle,
    points: [
      ParkingPoint(x: 2, y: 2),
      ParkingPoint(x: 4, y: 2),
      ParkingPoint(x: 4, y: 4),
      ParkingPoint(x: 2, y: 4),
    ],
  );

  group('ParkingCanvasSnapper', () {
    test('prefers the closest endpoint', () {
      final result = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 2.04, y: 2.03),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(result?.kind, ParkingCanvasSnapKind.endpoint);
      expect(result?.point, const ParkingPoint(x: 2, y: 2));
    });

    test('snaps to segment midpoints and object center', () {
      final midpoint = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 3, y: 2.08),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(midpoint?.kind, ParkingCanvasSnapKind.midpoint);
      expect(midpoint?.point, const ParkingPoint(x: 3, y: 2));

      final center = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 3.04, y: 3.03),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(center?.kind, ParkingCanvasSnapKind.center);
      expect(center?.point, const ParkingPoint(x: 3, y: 3));
    });

    test('returns null outside tolerance and ignores locked objects', () {
      expect(
        ParkingCanvasSnapper.findNearest(
          const ParkingPoint(x: 8, y: 8),
          [rectangle],
          toleranceM: 0.1,
        ),
        isNull,
      );
      expect(
        ParkingCanvasSnapper.findNearest(
          const ParkingPoint(x: 2, y: 2),
          [rectangle.copyWith(locked: true)],
          toleranceM: 0.1,
        ),
        isNull,
      );
    });

    test('rejects invalid snap tolerance', () {
      expect(
        () => ParkingCanvasSnapper.findNearest(
          const ParkingPoint(x: 1, y: 1),
          [rectangle],
          toleranceM: -1,
        ),
        throwsArgumentError,
      );
    });
  });
}

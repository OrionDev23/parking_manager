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
        const ParkingPoint(x: 1.9, y: 1.9),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(result?.kind, ParkingCanvasSnapKind.endpoint);
      expect(result?.point, const ParkingPoint(x: 2, y: 2));
    });

    test('prefers explicit geometric snaps over nearest-point fallback', () {
      final result = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 3.1, y: 2.08),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(result?.kind, ParkingCanvasSnapKind.midpoint);
    });

    test('snaps to segment midpoints and object center', () {
      final midpoint = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 3, y: 2.08),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(midpoint?.kind, ParkingCanvasSnapKind.midpoint);
      expect(midpoint?.point.x, closeTo(3, 1e-9));
      expect(midpoint?.point.y, closeTo(2, 1e-9));

      final center = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 3.04, y: 3.03),
        [rectangle],
        toleranceM: 0.2,
      );
      expect(center?.kind, ParkingCanvasSnapKind.center);
      expect(center?.point.x, closeTo(3, 1e-9));
      expect(center?.point.y, closeTo(3, 1e-9));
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

    test('snaps to the nearest point along a segment', () {
      const line = ParkingCanvasObject(
        id: 'line',
        type: ParkingCanvasObjectType.line,
        points: [ParkingPoint(x: 1, y: 1), ParkingPoint(x: 5, y: 1)],
      );
      final result = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 3.2, y: 1.1),
        [line],
        toleranceM: 0.15,
      );
      expect(result?.kind, ParkingCanvasSnapKind.nearest);
      expect(result?.point.x, closeTo(3.2, 1e-9));
      expect(result?.point.y, closeTo(1, 1e-9));
    });

    test('snaps to interior intersections of drawing segments', () {
      const first = ParkingCanvasObject(
        id: 'first',
        type: ParkingCanvasObjectType.line,
        points: [ParkingPoint(x: 1, y: 2), ParkingPoint(x: 5, y: 4)],
      );
      const second = ParkingCanvasObject(
        id: 'second',
        type: ParkingCanvasObjectType.line,
        points: [ParkingPoint(x: 2, y: 4), ParkingPoint(x: 4, y: 1)],
      );
      final result = ParkingCanvasSnapper.findNearest(
        const ParkingPoint(x: 2.75, y: 2.875),
        [first, second],
        toleranceM: 0.1,
      );
      expect(result?.kind, ParkingCanvasSnapKind.intersection);
      expect(result?.point.x, closeTo(2.75, 1e-9));
      expect(result?.point.y, closeTo(2.875, 1e-9));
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

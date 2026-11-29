import 'package:flutter_test/flutter_test.dart';
import 'package:parc_oto/domain/parking/parking_geometry.dart';
import 'package:parc_oto/domain/parking/parking_models.dart';
import 'package:parc_oto/domain/parking/parking_space_arrangement.dart';

final _createdAt = DateTime.utc(2026, 1, 1);
final _updatedAt = DateTime.utc(2026, 1, 2);
final _nextUpdatedAt = DateTime.utc(2026, 1, 3);

ParkingSpace _rect(
  String id,
  double x,
  double y, {
  double width = 2,
  double length = 4,
  double rotation = 0,
  String zone = 'zone-1',
}) =>
    ParkingSpace(
      id: id,
      companyId: 'company-1',
      parkingZoneId: zone,
      code: id.toUpperCase(),
      rectangle: ParkingSpaceGeometry(
        centerX: x,
        centerY: y,
        width: width,
        length: length,
        rotationDegrees: rotation,
      ),
      rowCode: 'R1',
      sortOrder: int.parse(id.replaceAll(RegExp(r'[^0-9]'), '')),
      createdAt: _createdAt,
      updatedAt: _updatedAt,
    );

void main() {
  group('Parking-space arrangement', () {
    test('aligns footprints to a common left edge without altering size', () {
      final result = alignParkingSpaces(
        [_rect('p1', 3, 3), _rect('p2', 9, 7, width: 3, length: 5)],
        ParkingSpaceAlignment.left,
        updatedAt: _nextUpdatedAt,
      );
      final first = parkingSpaceBounds(result[0]);
      final second = parkingSpaceBounds(result[1]);
      expect(first.minX, closeTo(second.minX, 1e-9));
      expect(result[0].rectangle!.width, 2);
      expect(result[1].rectangle!.width, 3);
      expect(result[1].rectangle!.centerY, 7);
      expect(result[0].updatedAt, _nextUpdatedAt);
    });

    test('aligns centres and upper edges using rotated footprints', () {
      final result = alignParkingSpaces(
        [
          _rect('p1', 4, 4, width: 2, length: 4),
          _rect('p2', 10, 8, width: 2, length: 4, rotation: 90),
        ],
        ParkingSpaceAlignment.centerX,
        updatedAt: _nextUpdatedAt,
      );
      expect(
        parkingSpaceBounds(result[0]).centerX,
        closeTo(parkingSpaceBounds(result[1]).centerX, 1e-9),
      );
      final top = alignParkingSpaces(
        [_rect('p1', 4, 4), _rect('p2', 10, 8, width: 3, length: 5)],
        ParkingSpaceAlignment.top,
      );
      expect(
        parkingSpaceBounds(top[0]).maxY,
        closeTo(parkingSpaceBounds(top[1]).maxY, 1e-9),
      );
    });

    test('distributes variable-width spaces with equal horizontal gaps', () {
      final result = distributeParkingSpaces(
        [
          _rect('p1', 2, 5, width: 2),
          _rect('p2', 8, 8, width: 4),
          _rect('p3', 17, 3, width: 2),
        ],
        ParkingSpaceDistributionAxis.horizontal,
        updatedAt: _nextUpdatedAt,
      );
      final ordered = [...result]
        ..sort((a, b) => parkingSpaceBounds(a).minX.compareTo(
              parkingSpaceBounds(b).minX,
            ));
      final first = parkingSpaceBounds(ordered[0]);
      final second = parkingSpaceBounds(ordered[1]);
      final third = parkingSpaceBounds(ordered[2]);
      final firstGap = second.minX - first.maxX;
      final secondGap = third.minX - second.maxX;
      expect(firstGap, closeTo(secondGap, 1e-9));
      expect(first.minX, closeTo(1, 1e-9));
      expect(third.maxX, closeTo(18, 1e-9));
    });

    test('distributes vertically and preserves order and metadata', () {
      final result = distributeParkingSpaces(
        [
          _rect('p1', 8, 2),
          _rect('p2', 3, 7),
          _rect('p3', 6, 15),
        ],
        ParkingSpaceDistributionAxis.vertical,
        updatedAt: _nextUpdatedAt,
      );
      final ordered = [...result]
        ..sort((a, b) => parkingSpaceBounds(a).minY.compareTo(
              parkingSpaceBounds(b).minY,
            ));
      final firstGap = parkingSpaceBounds(ordered[1]).minY -
          parkingSpaceBounds(ordered[0]).maxY;
      final secondGap = parkingSpaceBounds(ordered[2]).minY -
          parkingSpaceBounds(ordered[1]).maxY;
      expect(firstGap, closeTo(secondGap, 1e-9));
      expect(result.map((space) => space.id), ['p1', 'p2', 'p3']);
      expect(result.every((space) => space.rowCode == 'R1'), isTrue);
    });

    test('creates a metric linear array of real spaces with fresh IDs', () {
      final source = [_rect('p1', 2, 2), _rect('p2', 2, 7)];
      final result = buildParkingSpaceLinearArray(
        sourceSpaces: source,
        copies: 2,
        deltaX: 3,
        deltaY: 4,
        cloneFactory: (space, index) => _rect(
          '${space.id}-copy-$index',
          space.rectangle!.centerX,
          space.rectangle!.centerY,
          zone: space.parkingZoneId,
        ),
        updatedAt: _nextUpdatedAt,
      );
      expect(result, hasLength(4));
      expect(result.map((space) => space.rectangle!.centerX), [5, 5, 8, 8]);
      expect(result.map((space) => space.rectangle!.centerY), [6, 11, 10, 15]);
      expect(result.map((space) => space.id).toSet(), hasLength(4));
    });

    test('translates polygon spaces in the same metric coordinate system', () {
      final polygon = ParkingSpace(
        id: 'poly-1',
        companyId: 'company-1',
        parkingZoneId: 'zone-1',
        code: 'POLY-1',
        shape: ParkingSpaceShape.polygon,
        polygon: ParkingPolygon(points: const [
          ParkingPoint(x: 1, y: 1),
          ParkingPoint(x: 4, y: 1),
          ParkingPoint(x: 3, y: 4),
        ]),
        createdAt: _createdAt,
        updatedAt: _updatedAt,
      );
      final moved = translateParkingSpace(
        polygon,
        2.5,
        -1,
        updatedAt: _nextUpdatedAt,
      );
      expect(moved.polygon!.points.first.x, 3.5);
      expect(moved.polygon!.points.first.y, 0);
      expect(moved.id, polygon.id);
    });

    test('rejects a distribution span that cannot fit all selected spaces', () {
      expect(
        () => distributeParkingSpaces(
          [
            _rect('p1', 2, 1, width: 4),
            _rect('p2', 3, 1, width: 4),
            _rect('p3', 4, 1, width: 4),
          ],
          ParkingSpaceDistributionAxis.horizontal,
        ),
        throwsStateError,
      );
    });

    test('rejects duplicate identifiers returned by the clone factory', () {
      expect(
        () => buildParkingSpaceLinearArray(
          sourceSpaces: [_rect('p1', 2, 2)],
          copies: 2,
          deltaX: 3,
          deltaY: 0,
          cloneFactory: (space, index) => _rect(
            space.id,
            space.rectangle!.centerX,
            space.rectangle!.centerY,
          ),
        ),
        throwsStateError,
      );
    });

    test('rejects invalid distribution and excessive array requests', () {
      expect(
        () => distributeParkingSpaces(
          [_rect('p1', 1, 1), _rect('p2', 4, 1)],
          ParkingSpaceDistributionAxis.horizontal,
        ),
        throwsArgumentError,
      );
      expect(
        () => buildParkingSpaceLinearArray(
          sourceSpaces: [_rect('p1', 2, 2)],
          copies: 101,
          deltaX: 2,
          deltaY: 0,
          cloneFactory: (space, index) => _rect(
            '${space.id}-copy-$index',
            space.rectangle!.centerX,
            space.rectangle!.centerY,
          ),
        ),
        throwsRangeError,
      );
      expect(
        () => buildParkingSpaceLinearArray(
          sourceSpaces: [_rect('p1', 2, 2)],
          copies: 1,
          deltaX: 0,
          deltaY: 0,
          cloneFactory: (space, index) => _rect(
            '${space.id}-copy-$index',
            space.rectangle!.centerX,
            space.rectangle!.centerY,
          ),
        ),
        throwsArgumentError,
      );
    });

    test('rotates a mixed group around one pivot and preserves dimensions', () {
      final rectangle = _rect('p1', 2, 2, width: 2, length: 4);
      final polygon = ParkingSpace(
        id: 'poly-2',
        companyId: 'company-1',
        parkingZoneId: 'zone-1',
        code: 'POLY-2',
        shape: ParkingSpaceShape.polygon,
        polygon: ParkingPolygon(points: const [
          ParkingPoint(x: 4, y: 1),
          ParkingPoint(x: 6, y: 1),
          ParkingPoint(x: 5, y: 3),
        ]),
        createdAt: _createdAt,
        updatedAt: _updatedAt,
      );
      final result = rotateParkingSpaces(
        [rectangle, polygon],
        90,
        const ParkingPoint(x: 0, y: 0),
        updatedAt: _nextUpdatedAt,
      );

      expect(result[0].rectangle!.centerX, closeTo(-2, 1e-9));
      expect(result[0].rectangle!.centerY, closeTo(2, 1e-9));
      expect(result[0].rectangle!.width, 2);
      expect(result[0].rectangle!.length, 4);
      expect(result[0].rectangle!.rotationDegrees, 90);
      expect(result[1].polygon!.points.first.x, closeTo(-1, 1e-9));
      expect(result[1].polygon!.points.first.y, closeTo(4, 1e-9));
      expect(result.map((space) => space.id), ['p1', 'poly-2']);
      expect(result.every((space) => space.updatedAt == _nextUpdatedAt), isTrue);
    });

    test('mirrors a group across vertical and horizontal axes', () {
      final rectangle = _rect(
        'p1',
        3,
        4,
        width: 2,
        length: 5,
        rotation: 30,
      );
      final polygon = ParkingSpace(
        id: 'poly-3',
        companyId: 'company-1',
        parkingZoneId: 'zone-1',
        code: 'POLY-3',
        shape: ParkingSpaceShape.polygon,
        polygon: ParkingPolygon(points: const [
          ParkingPoint(x: 1, y: 2),
          ParkingPoint(x: 3, y: 2),
          ParkingPoint(x: 2, y: 4),
        ]),
        createdAt: _createdAt,
        updatedAt: _updatedAt,
      );
      final vertical = mirrorParkingSpaces(
        [rectangle, polygon],
        ParkingSpaceMirrorAxis.vertical,
        const ParkingPoint(x: 0, y: 0),
      );
      expect(vertical[0].rectangle!.centerX, -3);
      expect(vertical[0].rectangle!.centerY, 4);
      expect(vertical[0].rectangle!.rotationDegrees, -30);
      expect(vertical[1].polygon!.points.first.x, -1);
      expect(vertical[1].polygon!.points.first.y, 2);

      final horizontal = mirrorParkingSpaces(
        [rectangle, polygon],
        ParkingSpaceMirrorAxis.horizontal,
        const ParkingPoint(x: 0, y: 0),
      );
      expect(horizontal[0].rectangle!.centerX, 3);
      expect(horizontal[0].rectangle!.centerY, -4);
      expect(horizontal[0].rectangle!.rotationDegrees, -30);
      expect(horizontal[1].polygon!.points.first.x, 1);
      expect(horizontal[1].polygon!.points.first.y, -2);
    });

    test('rejects invalid group transforms', () {
      final source = [_rect('p1', 2, 2)];
      expect(
        () => rotateParkingSpaces(
          source,
          double.nan,
          const ParkingPoint(x: 0, y: 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => mirrorParkingSpaces(
          source,
          ParkingSpaceMirrorAxis.vertical,
          const ParkingPoint(x: double.infinity, y: 0),
        ),
        throwsArgumentError,
      );
      expect(
        () => rotateParkingSpaces(
          const [],
          90,
          const ParkingPoint(x: 0, y: 0),
        ),
        throwsArgumentError,
      );
    });
  });
}

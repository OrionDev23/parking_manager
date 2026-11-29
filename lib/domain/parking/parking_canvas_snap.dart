import 'dart:math' as math;

import 'parking_canvas_document.dart';
import 'parking_geometry.dart';

enum ParkingCanvasSnapKind { endpoint, midpoint, center }

class ParkingCanvasSnapResult {
  final ParkingPoint point;
  final ParkingCanvasSnapKind kind;
  final double distanceM;

  const ParkingCanvasSnapResult({
    required this.point,
    required this.kind,
    required this.distanceM,
  });
}

/// Finds the nearest endpoint, segment midpoint, or object center.
class ParkingCanvasSnapper {
  static ParkingCanvasSnapResult? findNearest(
    ParkingPoint point,
    Iterable<ParkingCanvasObject> objects, {
    required double toleranceM,
  }) {
    if (!point.isFinite ||
        !toleranceM.isFinite ||
        toleranceM < 0) {
      throw ArgumentError('Snap point and tolerance must be finite.');
    }
    final toleranceSquared = toleranceM * toleranceM;
    ParkingCanvasSnapResult? best;
    var bestSquared = toleranceSquared;

    void consider(ParkingPoint candidate, ParkingCanvasSnapKind kind) {
      final dx = candidate.x - point.x;
      final dy = candidate.y - point.y;
      final distanceSquared = dx * dx + dy * dy;
      if (distanceSquared <= bestSquared) {
        bestSquared = distanceSquared;
        best = ParkingCanvasSnapResult(
          point: candidate,
          kind: kind,
          distanceM: math.sqrt(distanceSquared),
        );
      }
    }

    for (final object in objects) {
      if (!object.visible || object.locked || object.points.isEmpty) {
        continue;
      }
      for (final vertex in object.points) {
        consider(vertex, ParkingCanvasSnapKind.endpoint);
      }
      final closed = object.type == ParkingCanvasObjectType.rectangle ||
          object.type == ParkingCanvasObjectType.polygon ||
          object.type == ParkingCanvasObjectType.obstacle;
      final segmentCount = closed
          ? object.points.length
          : object.points.length - 1;
      for (var index = 0; index < segmentCount; index++) {
        final start = object.points[index];
        final end = object.points[(index + 1) % object.points.length];
        consider(
          ParkingPoint(
            x: (start.x + end.x) / 2,
            y: (start.y + end.y) / 2,
          ),
          ParkingCanvasSnapKind.midpoint,
        );
      }
      final bounds = object.bounds;
      consider(
        ParkingPoint(
          x: (bounds.minX + bounds.maxX) / 2,
          y: (bounds.minY + bounds.maxY) / 2,
        ),
        ParkingCanvasSnapKind.center,
      );
    }
    return best;
  }
}

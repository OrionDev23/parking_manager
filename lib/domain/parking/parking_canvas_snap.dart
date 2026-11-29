import 'dart:math' as math;

import 'parking_canvas_document.dart';
import 'parking_geometry.dart';

enum ParkingCanvasSnapKind { endpoint, midpoint, center, nearest, intersection }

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
    ParkingCanvasSnapResult? bestExplicit;
    var bestExplicitSquared = toleranceSquared;
    ParkingCanvasSnapResult? bestNearest;
    var bestNearestSquared = toleranceSquared;
    final segments = <({ParkingPoint start, ParkingPoint end})>[];

    void consider(ParkingPoint candidate, ParkingCanvasSnapKind kind) {
      final dx = candidate.x - point.x;
      final dy = candidate.y - point.y;
      final distanceSquared = dx * dx + dy * dy;
      if (distanceSquared > toleranceSquared) return;
      final result = ParkingCanvasSnapResult(
        point: candidate,
        kind: kind,
        distanceM: math.sqrt(distanceSquared),
      );
      if (kind == ParkingCanvasSnapKind.nearest) {
        if (bestNearest == null || distanceSquared < bestNearestSquared) {
          bestNearestSquared = distanceSquared;
          bestNearest = result;
        }
      } else if (bestExplicit == null ||
          distanceSquared < bestExplicitSquared) {
        bestExplicitSquared = distanceSquared;
        bestExplicit = result;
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
        final segmentMinX = math.min(start.x, end.x);
        final segmentMaxX = math.max(start.x, end.x);
        final segmentMinY = math.min(start.y, end.y);
        final segmentMaxY = math.max(start.y, end.y);
        if (segmentMaxX >= point.x - toleranceM &&
            segmentMinX <= point.x + toleranceM &&
            segmentMaxY >= point.y - toleranceM &&
            segmentMinY <= point.y + toleranceM) {
          segments.add((start: start, end: end));
        }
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

    // True intersections only: endpoints are already handled by endpoint snap.
    for (var firstIndex = 0; firstIndex < segments.length; firstIndex++) {
      final first = segments[firstIndex];
      final rx = first.end.x - first.start.x;
      final ry = first.end.y - first.start.y;
      for (var secondIndex = firstIndex + 1;
          secondIndex < segments.length;
          secondIndex++) {
        final second = segments[secondIndex];
        final sx = second.end.x - second.start.x;
        final sy = second.end.y - second.start.y;
        final denominator = rx * sy - ry * sx;
        if (denominator.abs() <= 1e-10) continue;
        final qpx = second.start.x - first.start.x;
        final qpy = second.start.y - first.start.y;
        final t = (qpx * sy - qpy * sx) / denominator;
        final u = (qpx * ry - qpy * rx) / denominator;
        if (t <= 1e-8 || t >= 1 - 1e-8 ||
            u <= 1e-8 || u >= 1 - 1e-8) {
          continue;
        }
        consider(
          ParkingPoint(
            x: first.start.x + t * rx,
            y: first.start.y + t * ry,
          ),
          ParkingCanvasSnapKind.intersection,
        );
      }
    }

    // Nearest point on each segment, clamped to the finite segment.
    for (final segment in segments) {
      final dx = segment.end.x - segment.start.x;
      final dy = segment.end.y - segment.start.y;
      final lengthSquared = dx * dx + dy * dy;
      if (lengthSquared <= 1e-12) continue;
      final projection = (((point.x - segment.start.x) * dx +
              (point.y - segment.start.y) * dy) /
          lengthSquared).clamp(0.0, 1.0).toDouble();
      consider(
        ParkingPoint(
          x: segment.start.x + projection * dx,
          y: segment.start.y + projection * dy,
        ),
        ParkingCanvasSnapKind.nearest,
      );
    }

    return bestExplicit ?? bestNearest;
  }
}

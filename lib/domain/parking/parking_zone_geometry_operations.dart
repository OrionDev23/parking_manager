import 'dart:math' as math;

import 'parking_models.dart';

const double _epsilon = 1e-8;

/// Offsets every edge of [polygon] by [distanceM] and intersects adjacent
/// offset lines to create a mitered parallel contour.
///
/// Positive distances expand the polygon; negative distances contract it.
/// The result is rejected when it collapses, reverses winding, or
/// self-intersects. This operation deliberately does not silently bevel
/// invalid corners because that would change the requested CAD geometry.
ParkingPolygon offsetParkingPolygon(
  ParkingPolygon polygon,
  double distanceM, {
  double miterLimit = 20,
}) {
  polygon.validate();
  if (!distanceM.isFinite || distanceM.abs() <= _epsilon) {
    throw ArgumentError('Offset distance must be finite and non-zero.');
  }
  if (!miterLimit.isFinite || miterLimit < 1) {
    throw ArgumentError.value(miterLimit, 'miterLimit');
  }
  if (!isParkingPolygonConvex(polygon)) {
    throw ArgumentError(
      'Parallel offset currently supports convex contours only.',
    );
  }

  final points = polygon.points;
  final orientation = polygon.signedArea > 0 ? 1.0 : -1.0;
  final normals = <ParkingPoint>[];
  for (var i = 0; i < points.length; i++) {
    final start = points[i];
    final end = points[(i + 1) % points.length];
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final length = math.sqrt(dx * dx + dy * dy);
    if (length <= _epsilon) {
      throw ArgumentError('Polygon contains a degenerate edge.');
    }
    // For counter-clockwise contours, the exterior is to the right.
    // Clockwise contours use the opposite normal.
    normals.add(ParkingPoint(
      x: orientation * dy / length,
      y: -orientation * dx / length,
    ));
  }

  final offsetPoints = <ParkingPoint>[];
  for (var i = 0; i < points.length; i++) {
    final previousIndex = (i - 1 + points.length) % points.length;
    final previous = points[previousIndex];
    final current = points[i];
    final next = points[(i + 1) % points.length];
    final previousNormal = normals[previousIndex];
    final nextNormal = normals[i];

    final previousStart = ParkingPoint(
      x: previous.x + previousNormal.x * distanceM,
      y: previous.y + previousNormal.y * distanceM,
    );
    final nextStart = ParkingPoint(
      x: current.x + nextNormal.x * distanceM,
      y: current.y + nextNormal.y * distanceM,
    );
    final directionA = ParkingPoint(
      x: current.x - previous.x,
      y: current.y - previous.y,
    );
    final directionB = ParkingPoint(
      x: next.x - current.x,
      y: next.y - current.y,
    );
    final denominator = _cross(directionA, directionB);

    ParkingPoint intersection;
    if (denominator.abs() <= _epsilon) {
      final average = _normalize(ParkingPoint(
        x: previousNormal.x + nextNormal.x,
        y: previousNormal.y + nextNormal.y,
      ));
      if (average == null) {
        throw ArgumentError('Offset is undefined at a reversing vertex.');
      }
      intersection = ParkingPoint(
        x: current.x + average.x * distanceM,
        y: current.y + average.y * distanceM,
      );
    } else {
      final delta = ParkingPoint(
        x: nextStart.x - previousStart.x,
        y: nextStart.y - previousStart.y,
      );
      final t = _cross(delta, directionB) / denominator;
      intersection = ParkingPoint(
        x: previousStart.x + directionA.x * t,
        y: previousStart.y + directionA.y * t,
      );
    }

    final miterLength = _distance(current, intersection);
    if (!intersection.isFinite ||
        miterLength > distanceM.abs() * miterLimit + _epsilon) {
      throw ArgumentError(
        'Offset creates an excessive corner miter; reduce the distance.',
      );
    }
    offsetPoints.add(intersection);
  }

  final result = ParkingPolygon(points: _removeConsecutiveDuplicates(offsetPoints));
  result.validate();
  if (result.signedArea * polygon.signedArea <= 0) {
    throw ArgumentError('Offset collapses or reverses the polygon.');
  }

  // For an inward offset, every output vertex must satisfy every shifted
  // edge's interior half-plane. Checking winding/area alone is insufficient:
  // an over-contracted square can otherwise reappear as a smaller square.
  if (distanceM < 0) {
    for (var edgeIndex = 0; edgeIndex < points.length; edgeIndex++) {
      final start = points[edgeIndex];
      final end = points[(edgeIndex + 1) % points.length];
      final direction = ParkingPoint(
        x: end.x - start.x,
        y: end.y - start.y,
      );
      final normal = normals[edgeIndex];
      final shiftedStart = ParkingPoint(
        x: start.x + normal.x * distanceM,
        y: start.y + normal.y * distanceM,
      );
      for (final point in result.points) {
        final offset = ParkingPoint(
          x: point.x - shiftedStart.x,
          y: point.y - shiftedStart.y,
        );
        final signedSide = orientation * _cross(direction, offset);
        if (signedSide < -_epsilon) {
          throw ArgumentError(
            'Inward offset collapses the contour at the requested distance.',
          );
        }
      }
    }
  }
  return result;
}

/// Splits a convex polygon by the infinite line passing through [lineStart]
/// and [lineEnd]. Returns the positive-side polygon first and the
/// negative-side polygon second.
///
/// Concave polygons are rejected: a half-plane clip of a concave polygon can
/// produce multiple disconnected components, which a single ParkingPolygon
/// cannot represent safely.
List<ParkingPolygon> splitConvexParkingPolygon(
  ParkingPolygon polygon, {
  required ParkingPoint lineStart,
  required ParkingPoint lineEnd,
}) {
  polygon.validate();
  if (!lineStart.isFinite ||
      !lineEnd.isFinite ||
      _distance(lineStart, lineEnd) <= _epsilon) {
    throw ArgumentError('A split line requires two distinct finite points.');
  }
  if (!isParkingPolygonConvex(polygon)) {
    throw ArgumentError(
      'Automatic splitting currently supports convex zone contours only.',
    );
  }

  final positive = _clipPolygonHalfPlane(
    polygon.points,
    lineStart,
    lineEnd,
    keepPositive: true,
  );
  final negative = _clipPolygonHalfPlane(
    polygon.points,
    lineStart,
    lineEnd,
    keepPositive: false,
  );
  if (positive.length < 3 || negative.length < 3) {
    throw ArgumentError('The split line must cross the polygon in two places.');
  }

  final first = ParkingPolygon(points: _removeConsecutiveDuplicates(positive));
  final second = ParkingPolygon(points: _removeConsecutiveDuplicates(negative));
  first.validate();
  second.validate();

  final originalArea = polygon.signedArea.abs();
  final splitArea = first.signedArea.abs() + second.signedArea.abs();
  if ((splitArea - originalArea).abs() > math.max(1e-6, originalArea * 1e-7)) {
    throw ArgumentError('The split did not preserve the original polygon area.');
  }
  return [first, second];
}

/// Merges two simple polygons when they share exactly one complete edge in
/// opposite directions. Partial-edge and multi-component unions are rejected.
ParkingPolygon mergeAdjacentParkingPolygons(
  ParkingPolygon first,
  ParkingPolygon second, {
  double tolerance = 1e-7,
}) {
  first.validate();
  second.validate();
  if (!tolerance.isFinite || tolerance <= 0) {
    throw ArgumentError.value(tolerance, 'tolerance');
  }

  final a = List<ParkingPoint>.of(first.points);
  var b = List<ParkingPoint>.of(second.points);
  if (first.signedArea * second.signedArea < 0) {
    b = b.reversed.toList(growable: false);
  }

  final sharedEdges = <({int first, int second})>[];
  for (var i = 0; i < a.length; i++) {
    final aStart = a[i];
    final aEnd = a[(i + 1) % a.length];
    for (var j = 0; j < b.length; j++) {
      final bStart = b[j];
      final bEnd = b[(j + 1) % b.length];
      if (_nearPoint(aStart, bEnd, tolerance) &&
          _nearPoint(aEnd, bStart, tolerance)) {
        sharedEdges.add((first: i, second: j));
      }
    }
  }
  if (sharedEdges.length != 1) {
    throw ArgumentError(
      'Zones must share exactly one complete edge to be merged.',
    );
  }

  final shared = sharedEdges.single;
  final firstPath = <ParkingPoint>[];
  var index = (shared.first + 1) % a.length;
  firstPath.add(a[index]);
  while (index != shared.first) {
    index = (index + 1) % a.length;
    firstPath.add(a[index]);
  }

  final secondPath = <ParkingPoint>[];
  index = (shared.second + 2) % b.length;
  while (index != shared.second) {
    secondPath.add(b[index]);
    index = (index + 1) % b.length;
  }
  if (secondPath.isNotEmpty &&
      _nearPoint(secondPath.last, firstPath.first, tolerance)) {
    secondPath.removeLast();
  }

  final merged = ParkingPolygon(
    points: _removeConsecutiveDuplicates([...firstPath, ...secondPath]),
  );
  merged.validate();

  final expectedArea = first.signedArea.abs() + second.signedArea.abs();
  if ((merged.signedArea.abs() - expectedArea).abs() >
      math.max(1e-6, expectedArea * 1e-7)) {
    throw ArgumentError(
      'The polygons overlap or form an unsupported union.',
    );
  }
  return merged;
}

/// Moves a polygon without changing its shape.
ParkingPolygon translateParkingPolygon(
  ParkingPolygon polygon, {
  required double dx,
  required double dy,
}) {
  polygon.validate();
  if (!dx.isFinite || !dy.isFinite) {
    throw ArgumentError('Polygon translation must be finite.');
  }
  final translated = ParkingPolygon(
    points: [
      for (final point in polygon.points)
        ParkingPoint(x: point.x + dx, y: point.y + dy),
    ],
  );
  translated.validate();
  return translated;
}

/// True when a contour has no concave turns (collinear edges are permitted).
bool isParkingPolygonConvex(ParkingPolygon polygon) {
  polygon.validate();
  var sign = 0;
  for (var i = 0; i < polygon.points.length; i++) {
    final a = polygon.points[i];
    final b = polygon.points[(i + 1) % polygon.points.length];
    final c = polygon.points[(i + 2) % polygon.points.length];
    final turn = _cross(
      ParkingPoint(x: b.x - a.x, y: b.y - a.y),
      ParkingPoint(x: c.x - b.x, y: c.y - b.y),
    );
    if (turn.abs() <= _epsilon) continue;
    final currentSign = turn > 0 ? 1 : -1;
    if (sign != 0 && currentSign != sign) return false;
    sign = currentSign;
  }
  return sign != 0;
}

/// Detects positive-area overlap. Merely sharing a boundary edge is allowed.
bool parkingPolygonsOverlap(
  ParkingPolygon first,
  ParkingPolygon second, {
  double tolerance = 1e-7,
}) {
  first.validate();
  second.validate();

  bool strictlyInside(ParkingPoint point, ParkingPolygon polygon) {
    var inside = false;
    for (var i = 0, j = polygon.points.length - 1;
        i < polygon.points.length;
        j = i++) {
      final a = polygon.points[j];
      final b = polygon.points[i];
      if (_pointOnSegment(point, a, b, tolerance)) return false;
      if ((a.y > point.y) != (b.y > point.y)) {
        final crossingX =
            (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x;
        if (point.x < crossingX) inside = !inside;
      }
    }
    return inside;
  }

  for (final point in first.points) {
    if (strictlyInside(point, second)) return true;
  }
  for (final point in second.points) {
    if (strictlyInside(point, first)) return true;
  }
  // A smaller polygon may share all of its vertices with the larger
  // polygon's outside boundary (for example, two rectangles after a merge).
  // Edge midpoints reveal whether its interior lies inside the larger area.
  for (var i = 0; i < first.points.length; i++) {
    final a = first.points[i];
    final b = first.points[(i + 1) % first.points.length];
    final midpoint = ParkingPoint(
      x: (a.x + b.x) / 2,
      y: (a.y + b.y) / 2,
    );
    if (strictlyInside(midpoint, second)) return true;
  }
  for (var i = 0; i < second.points.length; i++) {
    final a = second.points[i];
    final b = second.points[(i + 1) % second.points.length];
    final midpoint = ParkingPoint(
      x: (a.x + b.x) / 2,
      y: (a.y + b.y) / 2,
    );
    if (strictlyInside(midpoint, first)) return true;
  }
  for (var i = 0; i < first.points.length; i++) {
    final a = first.points[i];
    final b = first.points[(i + 1) % first.points.length];
    for (var j = 0; j < second.points.length; j++) {
      final c = second.points[j];
      final d = second.points[(j + 1) % second.points.length];
      if (_segmentsProperlyIntersect(a, b, c, d, tolerance)) return true;
    }
  }

  // Identical contours (including reversed winding) have no strictly
  // contained vertices and only coincident edges; detect that special case.
  final allOnBoundary = first.points.every((point) =>
          second.points.any((other) => _nearPoint(point, other, tolerance))) &&
      second.points.every((point) =>
          first.points.any((other) => _nearPoint(point, other, tolerance)));
  return allOnBoundary;
}

List<ParkingPoint> _clipPolygonHalfPlane(
  List<ParkingPoint> input,
  ParkingPoint lineStart,
  ParkingPoint lineEnd, {
  required bool keepPositive,
}) {
  final output = <ParkingPoint>[];
  if (input.isEmpty) return output;
  double side(ParkingPoint point) => _cross(
        ParkingPoint(
          x: lineEnd.x - lineStart.x,
          y: lineEnd.y - lineStart.y,
        ),
        ParkingPoint(
          x: point.x - lineStart.x,
          y: point.y - lineStart.y,
        ),
      );
  bool inside(double value) =>
      keepPositive ? value >= -_epsilon : value <= _epsilon;

  var previous = input.last;
  var previousSide = side(previous);
  var previousInside = inside(previousSide);
  for (final current in input) {
    final currentSide = side(current);
    final currentInside = inside(currentSide);
    if (currentInside != previousInside) {
      final denominator = previousSide - currentSide;
      if (denominator.abs() > _epsilon) {
        final t = (previousSide / denominator).clamp(0.0, 1.0).toDouble();
        output.add(ParkingPoint(
          x: previous.x + (current.x - previous.x) * t,
          y: previous.y + (current.y - previous.y) * t,
        ));
      }
    }
    if (currentInside) output.add(current);
    previous = current;
    previousSide = currentSide;
    previousInside = currentInside;
  }
  return output;
}

List<ParkingPoint> _removeConsecutiveDuplicates(
  List<ParkingPoint> points,
) {
  final result = <ParkingPoint>[];
  for (final point in points) {
    if (result.isEmpty || !_nearPoint(result.last, point, _epsilon)) {
      result.add(point);
    }
  }
  if (result.length > 1 && _nearPoint(result.first, result.last, _epsilon)) {
    result.removeLast();
  }
  return result;
}

ParkingPoint? _normalize(ParkingPoint point) {
  final length = math.sqrt(point.x * point.x + point.y * point.y);
  if (!length.isFinite || length <= _epsilon) return null;
  return ParkingPoint(x: point.x / length, y: point.y / length);
}

double _cross(ParkingPoint a, ParkingPoint b) => a.x * b.y - a.y * b.x;

double _distance(ParkingPoint a, ParkingPoint b) {
  final dx = a.x - b.x;
  final dy = a.y - b.y;
  return math.sqrt(dx * dx + dy * dy);
}

bool _nearPoint(ParkingPoint a, ParkingPoint b, double tolerance) =>
    _distance(a, b) <= tolerance;

bool _pointOnSegment(
  ParkingPoint point,
  ParkingPoint start,
  ParkingPoint end,
  double tolerance,
) {
  final edge = ParkingPoint(x: end.x - start.x, y: end.y - start.y);
  final offset = ParkingPoint(x: point.x - start.x, y: point.y - start.y);
  final lengthSquared = edge.x * edge.x + edge.y * edge.y;
  if (lengthSquared <= tolerance * tolerance) {
    return _distance(point, start) <= tolerance;
  }
  if (_cross(edge, offset).abs() > tolerance * math.sqrt(lengthSquared)) {
    return false;
  }
  final projection = offset.x * edge.x + offset.y * edge.y;
  return projection >= -tolerance &&
      projection <= lengthSquared + tolerance;
}

bool _segmentsProperlyIntersect(
  ParkingPoint a,
  ParkingPoint b,
  ParkingPoint c,
  ParkingPoint d,
  double tolerance,
) {
  final abC = _cross(
    ParkingPoint(x: b.x - a.x, y: b.y - a.y),
    ParkingPoint(x: c.x - a.x, y: c.y - a.y),
  );
  final abD = _cross(
    ParkingPoint(x: b.x - a.x, y: b.y - a.y),
    ParkingPoint(x: d.x - a.x, y: d.y - a.y),
  );
  final cdA = _cross(
    ParkingPoint(x: d.x - c.x, y: d.y - c.y),
    ParkingPoint(x: a.x - c.x, y: a.y - c.y),
  );
  final cdB = _cross(
    ParkingPoint(x: d.x - c.x, y: d.y - c.y),
    ParkingPoint(x: b.x - c.x, y: b.y - c.y),
  );
  return ((abC > tolerance && abD < -tolerance) ||
          (abC < -tolerance && abD > tolerance)) &&
      ((cdA > tolerance && cdB < -tolerance) ||
          (cdA < -tolerance && cdB > tolerance));
}

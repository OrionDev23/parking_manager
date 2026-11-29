import 'parking_geometry.dart';
import 'parking_models.dart';
import 'parking_space_arrangement.dart';

/// Returns whether the complete footprint of [space] lies inside [zone].
///
/// Every footprint edge is split at intersections with the zone boundary and
/// tested between consecutive intersections. This catches a rectangle edge
/// crossing a concave notch even when both endpoints are inside the zone.
bool parkingSpaceFitsZone(ParkingSpace space, ParkingZone zone) {
  final boundary = zone.boundary;
  if (boundary == null) return true;
  boundary.validate();
  final footprint = parkingSpaceFootprint(space);
  for (var i = 0; i < footprint.length; i++) {
    if (!_segmentWithinPolygon(
      footprint[i],
      footprint[(i + 1) % footprint.length],
      boundary,
    )) {
      return false;
    }
  }
  return true;
}

/// Validates a zone polygon against the plan extent and all of its spaces.
///
/// A null boundary remains valid for legacy zones which have not yet been
/// drawn. Spaces from other zones are ignored.
void validateParkingZoneBoundary({
  required ParkingZone zone,
  ParkingLayout? layout,
  Iterable<ParkingSpace> spaces = const <ParkingSpace>[],
}) {
  zone.validate();
  final boundary = zone.boundary;
  if (boundary == null) return;

  if (layout != null &&
      (layout.companyId != zone.companyId ||
          layout.parkingLotId != zone.parkingLotId)) {
    throw ArgumentError('Zone and layout must belong to the same parking.');
  }

  boundary.validate();
  if (layout != null) {
    const epsilon = 1e-7;
    for (final point in boundary.points) {
      if (point.x < -epsilon ||
          point.y < -epsilon ||
          point.x > layout.widthM + epsilon ||
          point.y > layout.heightM + epsilon) {
        throw ArgumentError('Zone "${zone.code}" extends outside the plan.');
      }
    }
  }

  for (final space in spaces) {
    if (space.parkingZoneId == zone.id && !parkingSpaceFitsZone(space, zone)) {
      throw ArgumentError(
        'Space "${space.code}" extends outside zone "${zone.code}".',
      );
    }
  }
}

bool _insidePolygon(ParkingPoint point, ParkingPolygon polygon) {
  const epsilon = 1e-8;
  var inside = false;
  final points = polygon.points;
  for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
    final a = points[j];
    final b = points[i];
    final cross = (b.x - a.x) * (point.y - a.y) -
        (b.y - a.y) * (point.x - a.x);
    if (cross.abs() <= epsilon &&
        point.x >= _min(a.x, b.x) - epsilon &&
        point.x <= _max(a.x, b.x) + epsilon &&
        point.y >= _min(a.y, b.y) - epsilon &&
        point.y <= _max(a.y, b.y) + epsilon) {
      return true;
    }
    if ((a.y > point.y) != (b.y > point.y)) {
      final intersectionX =
          (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x;
      if (point.x < intersectionX) inside = !inside;
    }
  }
  return inside;
}

bool _segmentWithinPolygon(
  ParkingPoint start,
  ParkingPoint end,
  ParkingPolygon polygon,
) {
  const epsilon = 1e-8;
  if (!_insidePolygon(start, polygon) || !_insidePolygon(end, polygon)) {
    return false;
  }

  final dx = end.x - start.x;
  final dy = end.y - start.y;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared <= epsilon * epsilon) return true;

  final cuts = <double>[0, 1];
  final points = polygon.points;
  for (var i = 0; i < points.length; i++) {
    final edgeStart = points[i];
    final edgeEnd = points[(i + 1) % points.length];
    final edgeX = edgeEnd.x - edgeStart.x;
    final edgeY = edgeEnd.y - edgeStart.y;
    final offsetX = edgeStart.x - start.x;
    final offsetY = edgeStart.y - start.y;
    final denominator = dx * edgeY - dy * edgeX;

    if (denominator.abs() <= epsilon) {
      if ((offsetX * dy - offsetY * dx).abs() > epsilon) continue;
      final firstT = (offsetX * dx + offsetY * dy) / lengthSquared;
      final secondOffsetX = edgeEnd.x - start.x;
      final secondOffsetY = edgeEnd.y - start.y;
      final secondT =
          (secondOffsetX * dx + secondOffsetY * dy) / lengthSquared;
      if (firstT > epsilon && firstT < 1 - epsilon) cuts.add(firstT);
      if (secondT > epsilon && secondT < 1 - epsilon) cuts.add(secondT);
      continue;
    }

    final t = (offsetX * edgeY - offsetY * edgeX) / denominator;
    final u = (offsetX * dy - offsetY * dx) / denominator;
    if (t >= -epsilon &&
        t <= 1 + epsilon &&
        u >= -epsilon &&
        u <= 1 + epsilon) {
      cuts.add(t.clamp(0.0, 1.0).toDouble());
    }
  }

  cuts.sort();
  for (var i = 0; i < cuts.length - 1; i++) {
    final lower = cuts[i];
    final upper = cuts[i + 1];
    if (upper - lower <= epsilon) continue;
    final t = (lower + upper) / 2;
    if (!_insidePolygon(
      ParkingPoint(x: start.x + dx * t, y: start.y + dy * t),
      polygon,
    )) {
      return false;
    }
  }
  return true;
}

double _min(double first, double second) =>
    first < second ? first : second;

double _max(double first, double second) =>
    first > second ? first : second;

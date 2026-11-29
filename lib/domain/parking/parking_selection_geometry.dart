import 'parking_geometry.dart';

/// CAD-style rectangular selection for polygonal plan entities.
/// Left-to-right selects fully enclosed polygons; right-to-left selects
/// polygons that touch or cross the selection rectangle.
Set<String> selectParkingSpacesByWindow({
  required Map<String, List<ParkingPoint>> footprints,
  required ParkingPoint first,
  required ParkingPoint second,
  required bool crossing,
}) {
  if (!first.isFinite || !second.isFinite) {
    throw ArgumentError('Selection window coordinates must be finite.');
  }
  final left = first.x < second.x ? first.x : second.x;
  final right = first.x > second.x ? first.x : second.x;
  final bottom = first.y < second.y ? first.y : second.y;
  final top = first.y > second.y ? first.y : second.y;
  if ((right - left).abs() <= 1e-9 || (top - bottom).abs() <= 1e-9) {
    return <String>{};
  }
  final window = <ParkingPoint>[
    ParkingPoint(x: left, y: bottom),
    ParkingPoint(x: right, y: bottom),
    ParkingPoint(x: right, y: top),
    ParkingPoint(x: left, y: top),
  ];
  final selected = <String>{};
  for (final entry in footprints.entries) {
    final polygon = entry.value;
    if (polygon.length < 3) continue;
    final matches = crossing
        ? _polygonIntersectsWindow(polygon, window, left, bottom, right, top)
        : polygon.every(
            (point) => _insideBounds(point, left, bottom, right, top),
          );
    if (matches) selected.add(entry.key);
  }
  return selected;
}

bool _insideBounds(
  ParkingPoint point,
  double left,
  double bottom,
  double right,
  double top,
) =>
    point.x >= left - 1e-9 &&
    point.x <= right + 1e-9 &&
    point.y >= bottom - 1e-9 &&
    point.y <= top + 1e-9;

bool _polygonIntersectsWindow(
  List<ParkingPoint> polygon,
  List<ParkingPoint> window,
  double left,
  double bottom,
  double right,
  double top,
) {
  if (polygon.any((point) => _insideBounds(point, left, bottom, right, top))) {
    return true;
  }
  if (window.any((point) => _pointInPolygon(point, polygon))) return true;
  for (var i = 0; i < polygon.length; i++) {
    final start = polygon[i];
    final end = polygon[(i + 1) % polygon.length];
    for (var j = 0; j < window.length; j++) {
      if (_segmentsIntersect(
        start,
        end,
        window[j],
        window[(j + 1) % window.length],
      )) {
        return true;
      }
    }
  }
  return false;
}

bool _pointInPolygon(ParkingPoint point, List<ParkingPoint> polygon) {
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[j];
    final b = polygon[i];
    final cross =
        (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x);
    if (cross.abs() <= 1e-9 && _onSegment(point, a, b)) return true;
    if ((a.y > point.y) != (b.y > point.y)) {
      final crossingX =
          (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x;
      if (point.x < crossingX) inside = !inside;
    }
  }
  return inside;
}

bool _segmentsIntersect(
  ParkingPoint a,
  ParkingPoint b,
  ParkingPoint c,
  ParkingPoint d,
) {
  const epsilon = 1e-9;
  final abC = _orientation(a, b, c);
  final abD = _orientation(a, b, d);
  final cdA = _orientation(c, d, a);
  final cdB = _orientation(c, d, b);
  if (abC.abs() <= epsilon && _onSegment(c, a, b)) return true;
  if (abD.abs() <= epsilon && _onSegment(d, a, b)) return true;
  if (cdA.abs() <= epsilon && _onSegment(a, c, d)) return true;
  if (cdB.abs() <= epsilon && _onSegment(b, c, d)) return true;
  return ((abC > 0 && abD < 0) || (abC < 0 && abD > 0)) &&
      ((cdA > 0 && cdB < 0) || (cdA < 0 && cdB > 0));
}

double _orientation(ParkingPoint a, ParkingPoint b, ParkingPoint c) =>
    (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);

bool _onSegment(ParkingPoint point, ParkingPoint a, ParkingPoint b) =>
    point.x >= (a.x < b.x ? a.x : b.x) - 1e-9 &&
    point.x <= (a.x > b.x ? a.x : b.x) + 1e-9 &&
    point.y >= (a.y < b.y ? a.y : b.y) - 1e-9 &&
    point.y <= (a.y > b.y ? a.y : b.y) + 1e-9;

import 'parking_geometry.dart';

/// Applies drafting constraints to a displacement measured in metres.
///
/// Orthogonal mode keeps only the dominant axis. Grid snapping is then applied
/// to the resulting displacement, so translating an existing object preserves
/// its shape and relative position instead of snapping every vertex separately.
ParkingPoint constrainParkingDisplacement(
  ParkingPoint displacement, {
  required bool orthogonal,
  required bool snapToGrid,
  required double gridStepM,
}) {
  if (!displacement.isFinite) {
    throw ArgumentError('Displacement must contain finite coordinates.');
  }
  if (!gridStepM.isFinite || gridStepM <= 0) {
    throw ArgumentError.value(gridStepM, 'gridStepM', 'Must be positive.');
  }

  var dx = displacement.x;
  var dy = displacement.y;
  if (orthogonal) {
    if (dx.abs() >= dy.abs()) {
      dy = 0;
    } else {
      dx = 0;
    }
  }

  if (snapToGrid) {
    dx = (dx / gridStepM).round() * gridStepM;
    dy = (dy / gridStepM).round() * gridStepM;
  }

  return ParkingPoint(x: dx, y: dy);
}

/// Snaps an absolute plan coordinate to the configured metric grid.
ParkingPoint snapParkingCoordinate(ParkingPoint point, double gridStepM) {
  if (!point.isFinite) {
    throw ArgumentError('Point must contain finite coordinates.');
  }
  if (!gridStepM.isFinite || gridStepM <= 0) {
    throw ArgumentError.value(gridStepM, 'gridStepM', 'Must be positive.');
  }
  return ParkingPoint(
    x: (point.x / gridStepM).round() * gridStepM,
    y: (point.y / gridStepM).round() * gridStepM,
  );
}

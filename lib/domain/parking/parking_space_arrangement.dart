import 'dart:math' as math;

import 'parking_geometry.dart';
import 'parking_models.dart';

enum ParkingSpaceAlignment {
  left,
  right,
  bottom,
  top,
  centerX,
  centerY,
}

enum ParkingSpaceDistributionAxis { horizontal, vertical }

double _minimum(Iterable<double> values) {
  final iterator = values.iterator;
  if (!iterator.moveNext()) throw ArgumentError('At least one value is required.');
  var result = iterator.current;
  while (iterator.moveNext()) {
    if (iterator.current < result) result = iterator.current;
  }
  return result;
}

double _maximum(Iterable<double> values) {
  final iterator = values.iterator;
  if (!iterator.moveNext()) throw ArgumentError('At least one value is required.');
  var result = iterator.current;
  while (iterator.moveNext()) {
    if (iterator.current > result) result = iterator.current;
  }
  return result;
}

class ParkingSpaceBounds {
  final double minX;
  final double minY;
  final double maxX;
  final double maxY;

  const ParkingSpaceBounds({
    required this.minX,
    required this.minY,
    required this.maxX,
    required this.maxY,
  });

  double get width => maxX - minX;
  double get height => maxY - minY;
  double get centerX => (minX + maxX) / 2;
  double get centerY => (minY + maxY) / 2;
}

List<ParkingPoint> parkingSpaceFootprint(ParkingSpace space) {
  space.validate();
  if (space.shape == ParkingSpaceShape.polygon) {
    return List<ParkingPoint>.unmodifiable(space.polygon!.points);
  }
  final geometry = space.rectangle!;
  final radians = geometry.rotationDegrees * math.pi / 180;
  final cosine = math.cos(radians);
  final sine = math.sin(radians);
  return [
    for (final corner in const [
      ParkingPoint(x: -1, y: -1),
      ParkingPoint(x: 1, y: -1),
      ParkingPoint(x: 1, y: 1),
      ParkingPoint(x: -1, y: 1),
    ])
      ParkingPoint(
        x: geometry.centerX +
            corner.x * geometry.width / 2 * cosine -
            corner.y * geometry.length / 2 * sine,
        y: geometry.centerY +
            corner.x * geometry.width / 2 * sine +
            corner.y * geometry.length / 2 * cosine,
      ),
  ];
}

ParkingSpaceBounds parkingSpaceBounds(ParkingSpace space) {
  final points = parkingSpaceFootprint(space);
  if (points.isEmpty) {
    throw ArgumentError.value(space.id, 'space', 'Space footprint is empty.');
  }
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;
  for (final point in points) {
    minX = math.min(minX, point.x).toDouble();
    minY = math.min(minY, point.y).toDouble();
    maxX = math.max(maxX, point.x).toDouble();
    maxY = math.max(maxY, point.y).toDouble();
  }
  return ParkingSpaceBounds(
    minX: minX,
    minY: minY,
    maxX: maxX,
    maxY: maxY,
  );
}

ParkingSpace translateParkingSpace(
  ParkingSpace space,
  double deltaX,
  double deltaY, {
  DateTime? updatedAt,
}) {
  space.validate();
  if (!deltaX.isFinite || !deltaY.isFinite) {
    throw ArgumentError('Parking-space translation must be finite.');
  }
  late final ParkingSpace translated;
  if (space.shape == ParkingSpaceShape.rectangle) {
    translated = ParkingSpace(
      id: space.id,
      companyId: space.companyId,
      parkingZoneId: space.parkingZoneId,
      code: space.code,
      type: space.type,
      status: space.status,
      shape: space.shape,
      rectangle: space.rectangle!.translated(deltaX, deltaY),
      rowCode: space.rowCode,
      sortOrder: space.sortOrder,
      maxLengthMm: space.maxLengthMm,
      maxWidthMm: space.maxWidthMm,
      maxHeightMm: space.maxHeightMm,
      maxWeightKg: space.maxWeightKg,
      createdAt: space.createdAt,
      updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
    );
  } else {
    translated = ParkingSpace(
      id: space.id,
      companyId: space.companyId,
      parkingZoneId: space.parkingZoneId,
      code: space.code,
      type: space.type,
      status: space.status,
      shape: space.shape,
      polygon: ParkingPolygon(
        points: [
          for (final point in space.polygon!.points)
            ParkingPoint(x: point.x + deltaX, y: point.y + deltaY),
        ],
      ),
      rowCode: space.rowCode,
      sortOrder: space.sortOrder,
      maxLengthMm: space.maxLengthMm,
      maxWidthMm: space.maxWidthMm,
      maxHeightMm: space.maxHeightMm,
      maxWeightKg: space.maxWeightKg,
      createdAt: space.createdAt,
      updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
    );
  }
  translated.validate();
  return translated;
}

/// Aligns all selected spaces to a common edge or centre line.
/// Geometry, rotation, identifiers and business properties are preserved.
List<ParkingSpace> alignParkingSpaces(
  Iterable<ParkingSpace> input,
  ParkingSpaceAlignment alignment, {
  DateTime? updatedAt,
}) {
  final spaces = input.toList(growable: false);
  _ensureUniqueSpaces(spaces);
  if (spaces.length < 2) {
    throw ArgumentError('At least two parking spaces are required to align.');
  }
  final bounds = {
    for (final space in spaces) space.id: parkingSpaceBounds(space),
  };
  final target = switch (alignment) {
    ParkingSpaceAlignment.left =>
      _minimum(bounds.values.map((item) => item.minX)),
    ParkingSpaceAlignment.right =>
      _maximum(bounds.values.map((item) => item.maxX)),
    ParkingSpaceAlignment.bottom =>
      _minimum(bounds.values.map((item) => item.minY)),
    ParkingSpaceAlignment.top =>
      _maximum(bounds.values.map((item) => item.maxY)),
    ParkingSpaceAlignment.centerX =>
      (_minimum(bounds.values.map((item) => item.centerX)) +
            _maximum(bounds.values.map((item) => item.centerX))) /
        2,
    ParkingSpaceAlignment.centerY =>
      (_minimum(bounds.values.map((item) => item.centerY)) +
            _maximum(bounds.values.map((item) => item.centerY))) /
        2,
  };

  return [
    for (final space in spaces)
      translateParkingSpace(
        space,
        switch (alignment) {
          ParkingSpaceAlignment.left => target - bounds[space.id]!.minX,
          ParkingSpaceAlignment.right => target - bounds[space.id]!.maxX,
          ParkingSpaceAlignment.centerX => target - bounds[space.id]!.centerX,
          _ => 0,
        },
        switch (alignment) {
          ParkingSpaceAlignment.bottom => target - bounds[space.id]!.minY,
          ParkingSpaceAlignment.top => target - bounds[space.id]!.maxY,
          ParkingSpaceAlignment.centerY => target - bounds[space.id]!.centerY,
          _ => 0,
        },
        updatedAt: updatedAt,
      ),
  ];
}

/// Distributes three or more spaces with equal clear gaps between footprints.
/// The first and last footprint edges remain fixed; rotations are preserved.
List<ParkingSpace> distributeParkingSpaces(
  Iterable<ParkingSpace> input,
  ParkingSpaceDistributionAxis axis, {
  DateTime? updatedAt,
}) {
  final spaces = input.toList(growable: false);
  _ensureUniqueSpaces(spaces);
  if (spaces.length < 3) {
    throw ArgumentError(
      'At least three parking spaces are required for distribution.',
    );
  }
  final bounds = {
    for (final space in spaces) space.id: parkingSpaceBounds(space),
  };
  final ordered = [...spaces]..sort((a, b) {
      final first = bounds[a.id]!;
      final second = bounds[b.id]!;
      final primary = axis == ParkingSpaceDistributionAxis.horizontal
          ? first.centerX.compareTo(second.centerX)
          : first.centerY.compareTo(second.centerY);
      if (primary != 0) return primary;
      return a.id.compareTo(b.id);
    });

  final firstBounds = bounds[ordered.first.id]!;
  final lastBounds = bounds[ordered.last.id]!;
  final start = axis == ParkingSpaceDistributionAxis.horizontal
      ? firstBounds.minX
      : firstBounds.minY;
  final end = axis == ParkingSpaceDistributionAxis.horizontal
      ? lastBounds.maxX
      : lastBounds.maxY;
  final totalSize = ordered.fold<double>(
    0,
    (sum, space) => sum + (axis == ParkingSpaceDistributionAxis.horizontal
        ? bounds[space.id]!.width
        : bounds[space.id]!.height),
  );
  final gap = (end - start - totalSize) / (ordered.length - 1);
  if (!gap.isFinite || gap < -1e-8) {
    throw StateError(
      'Cannot distribute these spaces without overlap: the available span is too small.',
    );
  }
  final effectiveGap = math.max(0, gap).toDouble();
  final updates = <String, ParkingSpace>{};
  var cursor = start;
  for (final space in ordered) {
    final item = bounds[space.id]!;
    final delta = axis == ParkingSpaceDistributionAxis.horizontal
        ? cursor - item.minX
        : cursor - item.minY;
    updates[space.id] = translateParkingSpace(
      space,
      axis == ParkingSpaceDistributionAxis.horizontal ? delta : 0,
      axis == ParkingSpaceDistributionAxis.vertical ? delta : 0,
      updatedAt: updatedAt,
    );
    cursor += (axis == ParkingSpaceDistributionAxis.horizontal
            ? item.width
            : item.height) +
        effectiveGap;
  }
  return [for (final space in spaces) updates[space.id]!];
}

/// Replicates a selected group along a metric vector. The caller supplies
/// a factory that creates fresh IDs/codes and business metadata for each copy.
List<ParkingSpace> buildParkingSpaceLinearArray({
  required Iterable<ParkingSpace> sourceSpaces,
  required int copies,
  required double deltaX,
  required double deltaY,
  required ParkingSpace Function(ParkingSpace source, int copyIndex)
      cloneFactory,
  DateTime? updatedAt,
}) {
  if (copies < 1 || copies > 100) {
    throw RangeError.range(copies, 1, 100, 'copies');
  }
  if (!deltaX.isFinite ||
      !deltaY.isFinite ||
      (deltaX.abs() < 1e-9 && deltaY.abs() < 1e-9)) {
    throw ArgumentError('Array displacement must be finite and non-zero.');
  }
  final sources = sourceSpaces.toList(growable: false);
  _ensureUniqueSpaces(sources);
  if (sources.isEmpty) {
    throw ArgumentError('Select at least one parking space.');
  }
  if (sources.length * copies > 2000) {
    throw RangeError('A linear array cannot create more than 2,000 spaces.');
  }

  final ids = {for (final source in sources) source.id};
  final result = <ParkingSpace>[];
  final generatedIds = <String>{};
  final generatedCodes = <String>{};
  for (var copyIndex = 1; copyIndex <= copies; copyIndex++) {
    for (final source in sources) {
      final clone = cloneFactory(source, copyIndex);
      clone.validate();
      if (clone.id == source.id ||
          ids.contains(clone.id) ||
          !generatedIds.add(clone.id)) {
        throw StateError('Array clone IDs must be new and unique.');
      }
      if (clone.companyId != source.companyId ||
          clone.parkingZoneId != source.parkingZoneId) {
        throw StateError('Array clones must retain their tenant and zone.');
      }
      final codeKey = '${clone.parkingZoneId}:${clone.code.toLowerCase()}';
      if (!generatedCodes.add(codeKey)) {
        throw StateError('Array clone codes must be unique within each zone.');
      }
      result.add(
        translateParkingSpace(
          clone,
          deltaX * copyIndex,
          deltaY * copyIndex,
          updatedAt: updatedAt,
        ),
      );
    }
  }
  return result;
}

void _ensureUniqueSpaces(List<ParkingSpace> spaces) {
  final ids = <String>{};
  for (final space in spaces) {
    if (!ids.add(space.id)) {
      throw StateError('Parking-space IDs must be unique in an arrangement.');
    }
  }
}


enum ParkingSpaceMirrorAxis { vertical, horizontal }

/// Rotates a group of real parking spaces around a shared plan-coordinate pivot.
/// Rectangular dimensions and polygon topology are preserved.
List<ParkingSpace> rotateParkingSpaces(
  Iterable<ParkingSpace> input,
  double degrees,
  ParkingPoint pivot, {
  DateTime? updatedAt,
}) {
  final spaces = input.toList(growable: false);
  _ensureUniqueSpaces(spaces);
  if (spaces.isEmpty) {
    throw ArgumentError('Select at least one parking space to rotate.');
  }
  if (!degrees.isFinite || !pivot.isFinite) {
    throw ArgumentError('Rotation angle and pivot must be finite.');
  }
  if (degrees.abs() <= 1e-9) return spaces;

  final radians = degrees * math.pi / 180;
  final cosine = math.cos(radians);
  final sine = math.sin(radians);
  final timestamp = (updatedAt ?? DateTime.now()).toUtc();

  return [
    for (final space in spaces)
      _transformParkingSpace(
        space,
        updatedAt: timestamp,
        rectangle: space.shape == ParkingSpaceShape.rectangle
            ? () {
                final geometry = space.rectangle!;
                final dx = geometry.centerX - pivot.x;
                final dy = geometry.centerY - pivot.y;
                return ParkingSpaceGeometry(
                  centerX: pivot.x + dx * cosine - dy * sine,
                  centerY: pivot.y + dx * sine + dy * cosine,
                  width: geometry.width,
                  length: geometry.length,
                  rotationDegrees: geometry.rotationDegrees + degrees,
                );
              }()
            : null,
        polygon: space.shape == ParkingSpaceShape.polygon
            ? ParkingPolygon(
                points: [
                  for (final point in space.polygon!.points)
                    ParkingPoint(
                      x: pivot.x +
                          (point.x - pivot.x) * cosine -
                          (point.y - pivot.y) * sine,
                      y: pivot.y +
                          (point.x - pivot.x) * sine +
                          (point.y - pivot.y) * cosine,
                    ),
                ],
              )
            : null,
      ),
  ];
}

/// Mirrors a group around the vertical (left/right) or horizontal (top/bottom)
/// line passing through [pivot]. Rotation handedness is reversed for rectangles.
List<ParkingSpace> mirrorParkingSpaces(
  Iterable<ParkingSpace> input,
  ParkingSpaceMirrorAxis axis,
  ParkingPoint pivot, {
  DateTime? updatedAt,
}) {
  final spaces = input.toList(growable: false);
  _ensureUniqueSpaces(spaces);
  if (spaces.isEmpty) {
    throw ArgumentError('Select at least one parking space to mirror.');
  }
  if (!pivot.isFinite) {
    throw ArgumentError('Mirror pivot must be finite.');
  }
  final timestamp = (updatedAt ?? DateTime.now()).toUtc();

  return [
    for (final space in spaces)
      _transformParkingSpace(
        space,
        updatedAt: timestamp,
        rectangle: space.shape == ParkingSpaceShape.rectangle
            ? ParkingSpaceGeometry(
                centerX: axis == ParkingSpaceMirrorAxis.vertical
                    ? 2 * pivot.x - space.rectangle!.centerX
                    : space.rectangle!.centerX,
                centerY: axis == ParkingSpaceMirrorAxis.horizontal
                    ? 2 * pivot.y - space.rectangle!.centerY
                    : space.rectangle!.centerY,
                width: space.rectangle!.width,
                length: space.rectangle!.length,
                rotationDegrees: -space.rectangle!.rotationDegrees,
              )
            : null,
        polygon: space.shape == ParkingSpaceShape.polygon
            ? ParkingPolygon(
                points: [
                  for (final point in space.polygon!.points)
                    ParkingPoint(
                      x: axis == ParkingSpaceMirrorAxis.vertical
                          ? 2 * pivot.x - point.x
                          : point.x,
                      y: axis == ParkingSpaceMirrorAxis.horizontal
                          ? 2 * pivot.y - point.y
                          : point.y,
                    ),
                ],
              )
            : null,
      ),
  ];
}

ParkingSpace _transformParkingSpace(
  ParkingSpace source, {
  required DateTime updatedAt,
  ParkingSpaceGeometry? rectangle,
  ParkingPolygon? polygon,
}) {
  source.validate();
  return ParkingSpace(
    id: source.id,
    companyId: source.companyId,
    parkingZoneId: source.parkingZoneId,
    code: source.code,
    type: source.type,
    status: source.status,
    shape: source.shape,
    rectangle: rectangle ?? source.rectangle,
    polygon: polygon ?? source.polygon,
    rowCode: source.rowCode,
    sortOrder: source.sortOrder,
    maxLengthMm: source.maxLengthMm,
    maxWidthMm: source.maxWidthMm,
    maxHeightMm: source.maxHeightMm,
    maxWeightKg: source.maxWeightKg,
    createdAt: source.createdAt,
    updatedAt: updatedAt,
  )..validate();
}

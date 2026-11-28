import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:fluent_ui/fluent_ui.dart';

import '../../domain/parking/parking_geometry.dart';
import '../../domain/parking/parking_models.dart';

enum _DesignerMode { select, addRectangle, addPolygon, hand }
enum _DragKind { none, move, resize, vertex, create, pan }

class ParkingSpaceDesignerDialog extends StatefulWidget {
  final ParkingLayout layout;
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  final Uint8List? backgroundBytes;
  final int? backgroundPixelWidth;
  final int? backgroundPixelHeight;
  final Color primaryColor;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final Color mutedColor;

  const ParkingSpaceDesignerDialog({
    super.key,
    required this.layout,
    required this.zones,
    required this.spaces,
    required this.backgroundBytes,
    required this.backgroundPixelWidth,
    required this.backgroundPixelHeight,
    required this.primaryColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.mutedColor,
  });

  @override
  State<ParkingSpaceDesignerDialog> createState() =>
      _ParkingSpaceDesignerDialogState();
}

class _ParkingSpaceDesignerDialogState
    extends State<ParkingSpaceDesignerDialog> {
  late List<ParkingSpace> _spaces;
  String? _selectedSpaceId;
  String? _activeZoneId;
  _DesignerMode _mode = _DesignerMode.select;
  _DragKind _dragKind = _DragKind.none;
  ParkingPoint? _dragStartWorld;
  ParkingPoint? _draftStart;
  ParkingPoint? _draftEnd;
  List<ParkingPoint> _polygonDraft = [];
  ParkingSpace? _dragOriginal;
  int? _activeVertexIndex;
  int _resizeSignX = 1;
  int _resizeSignY = 1;
  ui.Size? _canvasSize;
  ui.Image? _backgroundImage;
  int _decodeGeneration = 0;
  double _zoom = 1;
  ui.Offset _panOffset = ui.Offset.zero;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _spaces = List<ParkingSpace>.of(widget.spaces);
    _selectedSpaceId = _spaces.isEmpty ? null : _spaces.first.id;
    _activeZoneId = widget.zones.isEmpty ? null : widget.zones.first.id;
    _decodeBackground();
  }

  @override
  void dispose() {
    _decodeGeneration++;
    _backgroundImage?.dispose();
    super.dispose();
  }

  ParkingSpace? get _selectedSpace {
    for (final space in _spaces) {
      if (space.id == _selectedSpaceId) return space;
    }
    return null;
  }

  ParkingZone? get _activeZone {
    for (final zone in widget.zones) {
      if (zone.id == _activeZoneId) return zone;
    }
    return null;
  }

  Future<void> _decodeBackground() async {
    final generation = ++_decodeGeneration;
    final bytes = widget.backgroundBytes;
    if (bytes == null || bytes.isEmpty) return;

    ui.Codec? codec;
    ui.Image? decoded;
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final width = widget.backgroundPixelWidth ?? descriptor.width;
      final height = widget.backgroundPixelHeight ?? descriptor.height;
      final scale = math.min(1.0, 2400 / math.max(width, height));
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: math.max(1, (width * scale).round()).toInt(),
        targetHeight: math.max(1, (height * scale).round()).toInt(),
      );
      decoded = (await codec.getNextFrame()).image;
    } catch (error) {
      decoded?.dispose();
      if (mounted) setState(() => _notice = 'Fond de plan indisponible : $error');
      return;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }

    if (!mounted || generation != _decodeGeneration) {
      decoded.dispose();
      return;
    }
    final previous = _backgroundImage;
    setState(() => _backgroundImage = decoded);
    previous?.dispose();
  }

  double _scaleFor(ui.Size size) {
    if (size.width <= 48 || size.height <= 48) return 0;
    return (math.min(
      (size.width - 48) / widget.layout.widthM,
      (size.height - 48) / widget.layout.heightM,
    ) * _zoom).toDouble();
  }

  ui.Offset _toScreen(ParkingPoint point, ui.Size size) {
    final scale = _scaleFor(size);
    final originX =
        (size.width - widget.layout.widthM * scale) / 2 + _panOffset.dx;
    final originY =
        (size.height - widget.layout.heightM * scale) / 2 + _panOffset.dy;
    return ui.Offset(
      originX + point.x * scale,
      originY + (widget.layout.heightM - point.y) * scale,
    );
  }

  ParkingPoint _toWorld(ui.Offset point, ui.Size size) {
    final scale = _scaleFor(size);
    final originX =
        (size.width - widget.layout.widthM * scale) / 2 + _panOffset.dx;
    final originY =
        (size.height - widget.layout.heightM * scale) / 2 + _panOffset.dy;
    return ParkingPoint(
      x: (point.dx - originX) / scale,
      y: widget.layout.heightM - (point.dy - originY) / scale,
    );
  }

  List<ParkingPoint> _spacePoints(ParkingSpace space) {
    if (space.shape == ParkingSpaceShape.polygon) {
      return space.polygon!.points;
    }
    final geometry = space.rectangle!;
    final angle = geometry.rotationDegrees * math.pi / 180;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    final halfWidth = geometry.width / 2;
    final halfLength = geometry.length / 2;
    return [
      for (final corner in const [
        ParkingPoint(x: -1, y: -1),
        ParkingPoint(x: 1, y: -1),
        ParkingPoint(x: 1, y: 1),
        ParkingPoint(x: -1, y: 1),
      ])
        ParkingPoint(
          x: geometry.centerX +
              corner.x * halfWidth * cosine -
              corner.y * halfLength * sine,
          y: geometry.centerY +
              corner.x * halfWidth * sine +
              corner.y * halfLength * cosine,
        ),
    ];
  }

  bool _pointInside(ParkingPoint point, List<ParkingPoint> polygon) {
    if (polygon.length < 3) return false;
    const epsilon = 1e-8;
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final a = polygon[j];
      final b = polygon[i];
      final cross = (b.x - a.x) * (point.y - a.y) -
          (b.y - a.y) * (point.x - a.x);
      if (cross.abs() <= epsilon &&
          point.x >= math.min(a.x, b.x) - epsilon &&
          point.x <= math.max(a.x, b.x) + epsilon &&
          point.y >= math.min(a.y, b.y) - epsilon &&
          point.y <= math.max(a.y, b.y) + epsilon) {
        return true;
      }
      if ((a.y > point.y) != (b.y > point.y)) {
        final crossX =
            (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x;
        if (point.x < crossX) inside = !inside;
      }
    }
    return inside;
  }

  bool _segmentInsideZone(
    ParkingPoint start,
    ParkingPoint end,
    ParkingPolygon zone,
  ) {
    const epsilon = 1e-8;
    if (!_pointInside(start, zone.points) ||
        !_pointInside(end, zone.points)) {
      return false;
    }
    final dx = end.x - start.x;
    final dy = end.y - start.y;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared <= epsilon * epsilon) return true;
    final cuts = <double>[0, 1];
    for (var i = 0; i < zone.points.length; i++) {
      final edgeStart = zone.points[i];
      final edgeEnd = zone.points[(i + 1) % zone.points.length];
      final ex = edgeEnd.x - edgeStart.x;
      final ey = edgeEnd.y - edgeStart.y;
      final ox = edgeStart.x - start.x;
      final oy = edgeStart.y - start.y;
      final denominator = dx * ey - dy * ex;
      if (denominator.abs() <= epsilon) {
        if ((ox * dy - oy * dx).abs() > epsilon) continue;
        final firstT = (ox * dx + oy * dy) / lengthSquared;
        final secondOx = edgeEnd.x - start.x;
        final secondOy = edgeEnd.y - start.y;
        final secondT = (secondOx * dx + secondOy * dy) / lengthSquared;
        if (firstT > epsilon && firstT < 1 - epsilon) cuts.add(firstT);
        if (secondT > epsilon && secondT < 1 - epsilon) cuts.add(secondT);
        continue;
      }
      final t = (ox * ey - oy * ex) / denominator;
      final u = (ox * dy - oy * dx) / denominator;
      if (t >= -epsilon &&
          t <= 1 + epsilon &&
          u >= -epsilon &&
          u <= 1 + epsilon) {
        cuts.add(t.clamp(0.0, 1.0).toDouble());
      }
    }
    cuts.sort();
    for (var i = 0; i < cuts.length - 1; i++) {
      final low = cuts[i];
      final high = cuts[i + 1];
      if (high - low <= epsilon) continue;
      final t = (low + high) / 2;
      if (!_pointInside(
        ParkingPoint(x: start.x + dx * t, y: start.y + dy * t),
        zone.points,
      )) {
        return false;
      }
    }
    return true;
  }

  bool _pointOnSegment(
    ParkingPoint point,
    ParkingPoint start,
    ParkingPoint end,
  ) {
    const epsilon = 1e-8;
    final cross = (end.x - start.x) * (point.y - start.y) -
        (end.y - start.y) * (point.x - start.x);
    if (cross.abs() > epsilon) return false;
    return point.x >= math.min(start.x, end.x) - epsilon &&
        point.x <= math.max(start.x, end.x) + epsilon &&
        point.y >= math.min(start.y, end.y) - epsilon &&
        point.y <= math.max(start.y, end.y) + epsilon;
  }

  bool _pointOnPolygonBoundary(
    ParkingPoint point,
    List<ParkingPoint> polygon,
  ) {
    for (var i = 0; i < polygon.length; i++) {
      if (_pointOnSegment(
        point,
        polygon[i],
        polygon[(i + 1) % polygon.length],
      )) {
        return true;
      }
    }
    return false;
  }

  bool _pointStrictlyInside(
    ParkingPoint point,
    List<ParkingPoint> polygon,
  ) =>
      !_pointOnPolygonBoundary(point, polygon) &&
      _pointInside(point, polygon);

  bool _properSegmentsCross(
    ParkingPoint a,
    ParkingPoint b,
    ParkingPoint c,
    ParkingPoint d,
  ) {
    const epsilon = 1e-8;
    double cross(ParkingPoint p, ParkingPoint q, ParkingPoint r) =>
        (q.x - p.x) * (r.y - p.y) - (q.y - p.y) * (r.x - p.x);
    final abC = cross(a, b, c);
    final abD = cross(a, b, d);
    final cdA = cross(c, d, a);
    final cdB = cross(c, d, b);
    return ((abC > epsilon && abD < -epsilon) ||
            (abC < -epsilon && abD > epsilon)) &&
        ((cdA > epsilon && cdB < -epsilon) ||
            (cdA < -epsilon && cdB > epsilon));
  }

  double _polygonArea(List<ParkingPoint> points) {
    var sum = 0.0;
    for (var i = 0; i < points.length; i++) {
      final current = points[i];
      final next = points[(i + 1) % points.length];
      sum += current.x * next.y - next.x * current.y;
    }
    return sum.abs() / 2;
  }

  bool _polygonsOverlap(List<ParkingPoint> a, List<ParkingPoint> b) {
    for (var i = 0; i < a.length; i++) {
      final a1 = a[i];
      final a2 = a[(i + 1) % a.length];
      for (var j = 0; j < b.length; j++) {
        if (_properSegmentsCross(
          a1,
          a2,
          b[j],
          b[(j + 1) % b.length],
        )) {
          return true;
        }
      }
    }

    if (a.any((point) => _pointStrictlyInside(point, b)) ||
        b.any((point) => _pointStrictlyInside(point, a))) {
      return true;
    }

    bool hasEdgeInteriorInside(
      List<ParkingPoint> source,
      List<ParkingPoint> target,
    ) {
      const samples = [0.25, 0.5, 0.75];
      for (var i = 0; i < source.length; i++) {
        final start = source[i];
        final end = source[(i + 1) % source.length];
        for (final t in samples) {
          final sample = ParkingPoint(
            x: start.x + (end.x - start.x) * t,
            y: start.y + (end.y - start.y) * t,
          );
          if (_pointStrictlyInside(sample, target)) return true;
        }
      }
      return false;
    }

    if (hasEdgeInteriorInside(a, b) || hasEdgeInteriorInside(b, a)) {
      return true;
    }

    // Identical outlines have no strictly interior vertices or proper
    // crossings; compare their area when every vertex lies on the other ring.
    const areaEpsilon = 1e-7;
    final sameBoundary = a.every((point) => _pointOnPolygonBoundary(point, b)) &&
        b.every((point) => _pointOnPolygonBoundary(point, a));
    return sameBoundary &&
        (_polygonArea(a) - _polygonArea(b)).abs() <= areaEpsilon;
  }

  bool _isSpaceValid(ParkingSpace candidate, {bool checkOverlap = true}) {
    try {
      candidate.validate();
      final footprint = _spacePoints(candidate);
      const epsilon = 1e-6;
      if (footprint.any((point) =>
          point.x < -epsilon ||
          point.y < -epsilon ||
          point.x > widget.layout.widthM + epsilon ||
          point.y > widget.layout.heightM + epsilon)) {
        _error = 'La place dépasse les limites du plan.';
        return false;
      }
      ParkingZone? zone;
      for (final item in widget.zones) {
        if (item.id == candidate.parkingZoneId) zone = item;
      }
      if (zone == null) {
        _error = 'La zone sélectionnée n’existe plus.';
        return false;
      }
      if (zone.boundary != null) {
        for (var i = 0; i < footprint.length; i++) {
          if (!_segmentInsideZone(
            footprint[i],
            footprint[(i + 1) % footprint.length],
            zone.boundary!,
          )) {
            _error = 'La place doit rester entièrement dans sa zone.';
            return false;
          }
        }
      }
      if (checkOverlap) {
        for (final other in _spaces) {
          if (other.id == candidate.id) continue;
          if (_polygonsOverlap(footprint, _spacePoints(other))) {
            _error = 'Cette place chevauche ' + other.code + '.';
            return false;
          }
        }
      }
      _error = null;
      return true;
    } catch (error) {
      _error = error.toString();
      return false;
    }
  }

  ParkingSpace? _hitSpace(ParkingPoint point) {
    for (final space in _spaces.reversed) {
      if (_pointInside(point, _spacePoints(space))) return space;
    }
    return null;
  }

  double _handleTolerance(ui.Size size) =>
      math.min(17.0, math.max(6.0, _scaleFor(size) * 0.45)).toDouble();

  int? _hitVertexHandle(ParkingSpace space, ui.Offset screen, ui.Size size) {
    final points = _spacePoints(space);
    var closestIndex = -1;
    var closestDistance = _handleTolerance(size);
    for (var i = 0; i < points.length; i++) {
      final distance = (_toScreen(points[i], size) - screen).distance;
      if (distance <= closestDistance) {
        closestDistance = distance;
        closestIndex = i;
      }
    }
    return closestIndex < 0 ? null : closestIndex;
  }

  int? _hitRectangleHandle(ParkingSpace space, ui.Offset screen, ui.Size size) {
    final points = _spacePoints(space);
    var closestIndex = -1;
    var closestDistance = _handleTolerance(size);
    for (var i = 0; i < points.length; i++) {
      final distance = (_toScreen(points[i], size) - screen).distance;
      if (distance <= closestDistance) {
        closestDistance = distance;
        closestIndex = i;
      }
    }
    return closestIndex < 0 ? null : closestIndex;
  }

  void _onTapUp(TapUpDetails details) {
    final size = _canvasSize;
    if (size == null || _mode == _DesignerMode.hand) return;
    if (_mode == _DesignerMode.addPolygon) {
      if (_activeZone == null) {
        setState(() => _error = 'Crée une zone avant de dessiner une place.');
        return;
      }
      final world = _toWorld(details.localPosition, size);
      final gridStep = widget.layout.gridStepM;
      final snapped = ParkingPoint(
        x: (world.x / gridStep).round() * gridStep,
        y: (world.y / gridStep).round() * gridStep,
      );
      if (_polygonDraft.isNotEmpty) {
        final last = _polygonDraft.last;
        final distance = math.sqrt(
          math.pow(snapped.x - last.x, 2) +
              math.pow(snapped.y - last.y, 2),
        );
        if (distance < gridStep * 0.5) return;
      }
      setState(() {
        _polygonDraft = [..._polygonDraft, snapped];
        _error = null;
        _notice = _polygonDraft.length.toString() +
            ' sommet(s). Termine le polygone après au moins trois points.';
      });
      return;
    }
    if (_mode == _DesignerMode.addRectangle) return;
    final hit = _hitSpace(_toWorld(details.localPosition, size));
    setState(() {
      _selectedSpaceId = hit?.id;
      _notice = hit == null
          ? 'Aucune place à cet endroit.'
          : 'Place ' + hit.code + ' sélectionnée.';
      _error = null;
    });
  }

  void _onPanStart(DragStartDetails details) {
    final size = _canvasSize;
    if (size == null) return;
    final world = _toWorld(details.localPosition, size);
    setState(() {
      _error = null;
      _notice = null;
      _dragStartWorld = world;
      _draftStart = null;
      _draftEnd = null;
      _dragOriginal = null;
      _activeVertexIndex = null;
      if (_mode == _DesignerMode.hand) {
        _dragKind = _DragKind.pan;
        return;
      }
      if (_mode == _DesignerMode.addPolygon) {
        _dragKind = _DragKind.none;
        return;
      }
      if (_mode == _DesignerMode.addRectangle) {
        if (_activeZone == null) {
          _error = 'Crée une zone avant d’ajouter des places.';
          return;
        }
        _dragKind = _DragKind.create;
        _draftStart = world;
        _draftEnd = world;
        return;
      }

      final hit = _hitSpace(world);
      _selectedSpaceId = hit?.id;
      if (hit == null) {
        _dragKind = _DragKind.none;
        return;
      }
      _dragOriginal = hit;
      if (hit.shape == ParkingSpaceShape.polygon) {
        final vertex = _hitVertexHandle(hit, details.localPosition, size);
        if (vertex != null) {
          _dragKind = _DragKind.vertex;
          _activeVertexIndex = vertex;
        } else {
          _dragKind = _DragKind.move;
        }
      } else {
        final corner = _hitRectangleHandle(hit, details.localPosition, size);
        if (corner != null) {
          _dragKind = _DragKind.resize;
          _resizeSignX = (corner == 1 || corner == 2) ? 1 : -1;
          _resizeSignY = (corner == 2 || corner == 3) ? 1 : -1;
        } else {
          _dragKind = _DragKind.move;
        }
      }
    });
  }

  ParkingSpace _moveSpace(ParkingSpace original, double dx, double dy) {
    if (original.shape == ParkingSpaceShape.rectangle) {
      return _copySpace(
        original,
        rectangle: original.rectangle!.translated(dx, dy),
      );
    }
    return _copySpace(
      original,
      polygon: ParkingPolygon(
        points: [
          for (final point in original.polygon!.points)
            ParkingPoint(x: point.x + dx, y: point.y + dy),
        ],
      ),
    );
  }

  ParkingSpace _copySpace(
    ParkingSpace original, {
    ParkingSpaceGeometry? rectangle,
    ParkingPolygon? polygon,
  }) =>
      ParkingSpace(
        id: original.id,
        companyId: original.companyId,
        parkingZoneId: original.parkingZoneId,
        code: original.code,
        type: original.type,
        status: original.status,
        shape: original.shape,
        rectangle: rectangle ?? original.rectangle,
        polygon: polygon ?? original.polygon,
        rowCode: original.rowCode,
        sortOrder: original.sortOrder,
        maxLengthMm: original.maxLengthMm,
        maxWidthMm: original.maxWidthMm,
        maxHeightMm: original.maxHeightMm,
        maxWeightKg: original.maxWeightKg,
        createdAt: original.createdAt,
        updatedAt: DateTime.now().toUtc(),
      );

  ParkingSpace _resizeRectangle(
    ParkingSpace original,
    ParkingPoint start,
    ParkingPoint current,
  ) {
    final geometry = original.rectangle!;
    final angle = geometry.rotationDegrees * math.pi / 180;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    final dx = current.x - start.x;
    final dy = current.y - start.y;
    final localDx = dx * cosine + dy * sine;
    final localDy = -dx * sine + dy * cosine;
    final width =
        math.max(0.5, geometry.width + _resizeSignX * localDx).toDouble();
    final length =
        math.max(0.8, geometry.length + _resizeSignY * localDy).toDouble();
    final widthChange = width - geometry.width;
    final lengthChange = length - geometry.length;
    final centerDeltaX = _resizeSignX * widthChange / 2 * cosine -
        _resizeSignY * lengthChange / 2 * sine;
    final centerDeltaY = _resizeSignX * widthChange / 2 * sine +
        _resizeSignY * lengthChange / 2 * cosine;
    return _copySpace(
      original,
      rectangle: ParkingSpaceGeometry(
        centerX: geometry.centerX + centerDeltaX,
        centerY: geometry.centerY + centerDeltaY,
        width: width,
        length: length,
        rotationDegrees: geometry.rotationDegrees,
      ),
    );
  }

  void _replaceSpace(ParkingSpace updated) {
    final index = _spaces.indexWhere((space) => space.id == updated.id);
    if (index < 0) return;
    _spaces = [..._spaces]..[index] = updated;
  }

  void _onPanUpdate(DragUpdateDetails details) {
    final size = _canvasSize;
    final start = _dragStartWorld;
    if (size == null || start == null) return;
    if (_dragKind == _DragKind.pan) {
      setState(() => _panOffset += details.delta);
      return;
    }
    final current = _toWorld(details.localPosition, size);
    setState(() {
      switch (_dragKind) {
        case _DragKind.create:
          _draftEnd = current;
          break;
        case _DragKind.move:
          final original = _dragOriginal;
          if (original != null) {
            _replaceSpace(_moveSpace(
              original,
              current.x - start.x,
              current.y - start.y,
            ));
          }
          break;
        case _DragKind.resize:
          final original = _dragOriginal;
          if (original != null) {
            _replaceSpace(_resizeRectangle(original, start, current));
          }
          break;
        case _DragKind.vertex:
          final original = _dragOriginal;
          final index = _activeVertexIndex;
          if (original != null && index != null) {
            final points = [...original.polygon!.points];
            points[index] = current;
            _replaceSpace(
              _copySpace(original, polygon: ParkingPolygon(points: points)),
            );
          }
          break;
        case _DragKind.none:
          break;
        case _DragKind.pan:
          break;
      }
    });
  }

  String _nextSpaceCode(ParkingZone zone) {
    final prefixValue = zone.code + '-';
    final prefix = prefixValue.length > 35
        ? prefixValue.substring(0, 35)
        : prefixValue;
    final existing = _spaces
        .where((space) => space.parkingZoneId == zone.id)
        .map((space) => space.code.toLowerCase())
        .toSet();
    for (var number = 1; number <= 99999; number++) {
      final candidate = prefix + number.toString().padLeft(3, '0');
      if (!existing.contains(candidate.toLowerCase())) return candidate;
    }
    throw StateError('Impossible de générer un code de place disponible.');
  }

  ParkingSpace _createRectangle(
    ParkingZone zone,
    ParkingPoint first,
    ParkingPoint second,
  ) {
    final left = math.min(first.x, second.x).toDouble();
    final right = math.max(first.x, second.x).toDouble();
    final bottom = math.min(first.y, second.y).toDouble();
    final top = math.max(first.y, second.y).toDouble();
    final now = DateTime.now().toUtc();
    final sortOrder = _spaces
            .where((space) => space.parkingZoneId == zone.id)
            .fold<int>(
              -1,
              (current, space) =>
                  current > space.sortOrder ? current : space.sortOrder,
            ) +
        1;
    return ParkingSpace(
      id: 'space_' + now.microsecondsSinceEpoch.toString(),
      companyId: widget.layout.companyId,
      parkingZoneId: zone.id,
      code: _nextSpaceCode(zone),
      type: ParkingSpaceType.standard,
      status: ParkingSpaceStatus.active,
      shape: ParkingSpaceShape.rectangle,
      rectangle: ParkingSpaceGeometry(
        centerX: (left + right) / 2,
        centerY: (bottom + top) / 2,
        width: right - left,
        length: top - bottom,
      ),
      sortOrder: sortOrder,
      createdAt: now,
      updatedAt: now,
    );
  }

  void _finishPolygon() {
    final zone = _activeZone;
    if (zone == null || _polygonDraft.length < 3) {
      setState(() {
        _error = 'Un polygone nécessite au moins trois sommets.';
      });
      return;
    }

    final now = DateTime.now().toUtc();
    final sortOrder = _spaces
            .where((space) => space.parkingZoneId == zone.id)
            .fold<int>(
              -1,
              (current, space) =>
                  current > space.sortOrder ? current : space.sortOrder,
            ) +
        1;
    late final ParkingSpace candidate;
    try {
      candidate = ParkingSpace(
        id: 'space_' + now.microsecondsSinceEpoch.toString(),
        companyId: widget.layout.companyId,
        parkingZoneId: zone.id,
        code: _nextSpaceCode(zone),
        type: ParkingSpaceType.standard,
        status: ParkingSpaceStatus.active,
        shape: ParkingSpaceShape.polygon,
        polygon: ParkingPolygon(points: List<ParkingPoint>.of(_polygonDraft)),
        sortOrder: sortOrder,
        createdAt: now,
        updatedAt: now,
      );
      candidate.validate();
    } catch (error) {
      setState(() => _error = error.toString());
      return;
    }

    setState(() {
      _spaces = [..._spaces, candidate];
      _selectedSpaceId = candidate.id;
    });
    if (!_isSpaceValid(candidate)) {
      setState(() {
        _spaces = _spaces.where((space) => space.id != candidate.id).toList();
        _selectedSpaceId = null;
      });
      return;
    }
    setState(() {
      _polygonDraft = [];
      _mode = _DesignerMode.select;
      _notice = 'Place polygonale ' + candidate.code + ' créée.';
      _error = null;
    });
  }

  void _cancelPolygon() {
    setState(() {
      _polygonDraft = [];
      _mode = _DesignerMode.select;
      _error = null;
      _notice = 'Dessin du polygone annulé.';
    });
  }

  void _resetDrag() {
    _dragKind = _DragKind.none;
    _dragStartWorld = null;
    _draftStart = null;
    _draftEnd = null;
    _dragOriginal = null;
    _activeVertexIndex = null;
  }

  void _onPanEnd(DragEndDetails details) {
    final original = _dragOriginal;
    final kind = _dragKind;
    if (kind == _DragKind.create) {
      final zone = _activeZone;
      final first = _draftStart;
      final second = _draftEnd;
      if (zone != null && first != null && second != null) {
        final width = (first.x - second.x).abs();
        final length = (first.y - second.y).abs();
        if (width < 0.5 || length < 0.8) {
          setState(() {
            _error = 'Trace une place d’au moins 0,50 × 0,80 m.';
            _resetDrag();
          });
          return;
        }
        final gridStep = widget.layout.gridStepM;
        final snappedFirst = ParkingPoint(
          x: (first.x / gridStep).round() * gridStep,
          y: (first.y / gridStep).round() * gridStep,
        );
        final snappedSecond = ParkingPoint(
          x: (second.x / gridStep).round() * gridStep,
          y: (second.y / gridStep).round() * gridStep,
        );
        final snappedWidth = (snappedFirst.x - snappedSecond.x).abs();
        final snappedLength = (snappedFirst.y - snappedSecond.y).abs();
        if (snappedWidth < 0.5 || snappedLength < 0.8) {
          setState(() {
            _error = 'La place est trop petite après alignement sur la grille.';
            _resetDrag();
          });
          return;
        }
        final candidate = _createRectangle(zone, snappedFirst, snappedSecond);
        setState(() {
          _spaces = [..._spaces, candidate];
          _selectedSpaceId = candidate.id;
        });
        if (!_isSpaceValid(candidate)) {
          setState(() {
            _spaces = _spaces.where((space) => space.id != candidate.id).toList();
            _resetDrag();
          });
          return;
        }
        setState(() {
          _notice = 'Place ' + candidate.code +
              ' créée. Tu peux la déplacer ou la redimensionner.';
          _mode = _DesignerMode.select;
          _resetDrag();
        });
        return;
      }
    } else if (original != null &&
        (kind == _DragKind.move ||
            kind == _DragKind.resize ||
            kind == _DragKind.vertex)) {
      final edited = _spaces.firstWhere((space) => space.id == original.id);
      if (!_isSpaceValid(edited)) {
        setState(() {
          _replaceSpace(original);
          _notice = 'Modification annulée : géométrie invalide.';
          _resetDrag();
        });
        return;
      }
      setState(() {
        _notice = 'Place ' + edited.code + ' modifiée.';
        _resetDrag();
      });
      return;
    }
    setState(_resetDrag);
  }

  void _onPanCancel() {
    final original = _dragOriginal;
    setState(() {
      if (original != null) _replaceSpace(original);
      _resetDrag();
    });
  }

  bool _hasChanges() {
    if (_spaces.length != widget.spaces.length) return true;
    final originals = {for (final space in widget.spaces) space.id: space};
    for (final space in _spaces) {
      final original = originals[space.id];
      if (original == null) return true;
      if (original.toJson().toString() != space.toJson().toString()) {
        return true;
      }
    }
    return false;
  }

  void _save() {
    final codes = <String>{};
    for (final space in _spaces) {
      final codeKey = space.parkingZoneId + ':' + space.code.toLowerCase();
      if (!codes.add(codeKey)) {
        setState(() => _error =
            'Le code ' + space.code + ' est utilisé deux fois dans cette zone.');
        return;
      }
    }
    final originals = {for (final space in widget.spaces) space.id: space};
    for (final space in _spaces) {
      final original = originals[space.id];
      final changed = original == null ||
          original.toJson().toString() != space.toJson().toString();
      if (changed && !_isSpaceValid(space)) {
        setState(() {});
        return;
      }
    }
    Navigator.of(context).pop(_spaces);
  }

  Widget _buildToolbar(bool compact) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Button(
          onPressed: _mode == _DesignerMode.select
              ? null
              : () => setState(() => _mode = _DesignerMode.select),
          child: const Text('Sélectionner'),
        ),
        Button(
          onPressed: _mode == _DesignerMode.hand
              ? null
              : () => setState(() => _mode = _DesignerMode.hand),
          child: const Text('Déplacer le plan'),
        ),
        Button(
          onPressed: _zoom <= 0.5
              ? null
              : () => setState(
                    () => _zoom = (_zoom / 1.25).clamp(0.5, 8).toDouble(),
                  ),
          child: const Text('−'),
        ),
        Text(
          (_zoom * 100).round().toString() + ' %',
          style: TextStyle(color: widget.mutedColor, fontSize: 11),
        ),
        Button(
          onPressed: _zoom >= 8
              ? null
              : () => setState(
                    () => _zoom = (_zoom * 1.25).clamp(0.5, 8).toDouble(),
                  ),
          child: const Text('+'),
        ),
        Button(
          onPressed: _zoom == 1 && _panOffset == ui.Offset.zero
              ? null
              : () => setState(() {
                    _zoom = 1;
                    _panOffset = ui.Offset.zero;
                  }),
          child: const Text('Recentrer'),
        ),
        FilledButton(
          onPressed: widget.zones.isEmpty
              ? null
              : () => setState(() {
                    _polygonDraft = [];
                    _mode = _mode == _DesignerMode.addRectangle
                        ? _DesignerMode.select
                        : _DesignerMode.addRectangle;
                    _notice = 'Glisse sur le plan pour tracer une place rectangulaire.';
                    _error = null;
                  }),
          child: const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(FluentIcons.add, size: 14),
              SizedBox(width: 6),
              Text('Ajouter rectangle'),
            ],
          ),
        ),
        Button(
          onPressed: widget.zones.isEmpty || _mode == _DesignerMode.addPolygon
              ? null
              : () => setState(() {
                    _mode = _DesignerMode.addPolygon;
                    _polygonDraft = [];
                    _notice = 'Clique successivement pour placer les sommets du polygone.';
                    _error = null;
                  }),
          child: const Text('Ajouter polygone'),
        ),
        if (_mode == _DesignerMode.addPolygon) ...[
          Button(
            onPressed: _polygonDraft.length >= 3 ? _finishPolygon : null,
            child: const Text('Terminer le polygone'),
          ),
          Button(
            onPressed: _cancelPolygon,
            child: const Text('Annuler'),
          ),
        ],
        if (widget.zones.isNotEmpty)
          SizedBox(
            width: compact ? 170 : 210,
            child: ComboBox<String>(
              value: _activeZoneId,
              isExpanded: true,
              placeholder: const Text('Zone cible'),
              items: [
                for (final zone in widget.zones)
                  ComboBoxItem(
                    value: zone.id,
                    child: Text(zone.name + ' (' + zone.code + ')'),
                  ),
              ],
              onChanged: (value) => setState(() {
                _activeZoneId = value;
                _error = null;
              }),
            ),
          ),
        Text(
          _spaces.length.toString() + ' places',
          style: TextStyle(
            color: widget.mutedColor,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }

  Widget _buildInspector() {
    final selected = _selectedSpace;
    if (selected == null) {
      return Text(
        _mode == _DesignerMode.addRectangle
            ? 'Glisse sur le plan pour dessiner une place. Les dimensions sont calculées en mètres.'
            : 'Sélectionne une place. Déplace-la en la faisant glisser ; attrape une poignée d’angle pour la redimensionner.',
        style: TextStyle(color: widget.mutedColor, fontSize: 12),
      );
    }
    final points = _spacePoints(selected);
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'PLACE ' + selected.code,
          style: TextStyle(
            color: widget.textColor,
            fontWeight: FontWeight.w800,
            letterSpacing: .4,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          selected.type.name + ' • ' + selected.status.name,
          style: TextStyle(color: widget.mutedColor, fontSize: 11),
        ),
        const SizedBox(height: 4),
        Text(
          'Emprise : ' +
              (maxX - minX).toStringAsFixed(2) +
              ' × ' +
              (maxY - minY).toStringAsFixed(2) +
              ' m',
          style: TextStyle(color: widget.textColor, fontSize: 12),
        ),
        const SizedBox(height: 5),
        Text(
          selected.shape == ParkingSpaceShape.polygon
              ? points.length.toString() +
                  ' sommets — glisse un sommet pour le déplacer.'
              : 'Glisse la place pour la déplacer. Glisse un angle pour changer sa largeur et sa longueur.',
          style: TextStyle(color: widget.mutedColor, fontSize: 11),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final dialogWidth = math.min(1320.0, screen.width - 24).toDouble();
    final dialogHeight = math.min(900.0, screen.height - 24).toDouble();
    final compact = dialogWidth < 760;

    return ContentDialog(
      constraints: BoxConstraints.tight(Size(dialogWidth, dialogHeight)),
      title: const Text('Concepteur des places de parking'),
      content: SizedBox(
        width: dialogWidth,
        height: dialogHeight - 118,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildToolbar(compact),
            const SizedBox(height: 8),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final inspector = Container(
                    width: compact ? constraints.maxWidth : 245,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: widget.backgroundColor,
                      border: Border.all(color: widget.borderColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: _buildInspector(),
                  );
                  final canvas = ClipRect(
                    child: LayoutBuilder(
                      builder: (context, canvasConstraints) {
                        final size = ui.Size(
                          canvasConstraints.maxWidth,
                          canvasConstraints.maxHeight,
                        );
                        _canvasSize = size;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapUp: _onTapUp,
                          onPanStart: _onPanStart,
                          onPanUpdate: _onPanUpdate,
                          onPanEnd: _onPanEnd,
                          onPanCancel: _onPanCancel,
                          child: CustomPaint(
                            size: size,
                            painter: _ParkingSpaceDesignerPainter(
                              layout: widget.layout,
                              zones: widget.zones,
                              spaces: _spaces,
                              selectedSpaceId: _selectedSpaceId,
                              draftStart: _draftStart,
                              draftEnd: _draftEnd,
                              polygonDraft: _polygonDraft,
                              zoom: _zoom,
                              panOffset: _panOffset,
                              backgroundImage: _backgroundImage,
                              backgroundPixelWidth: widget.backgroundPixelWidth,
                              backgroundPixelHeight: widget.backgroundPixelHeight,
                              primaryColor: widget.primaryColor,
                              backgroundColor: widget.backgroundColor,
                              borderColor: widget.borderColor,
                              textColor: widget.textColor,
                              mutedColor: widget.mutedColor,
                            ),
                          ),
                        );
                      },
                    ),
                  );
                  return Container(
                    decoration: BoxDecoration(
                      border: Border.all(color: widget.borderColor),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: compact
                        ? Column(
                            children: [
                              Expanded(child: canvas),
                              Container(
                                padding: const EdgeInsets.all(9),
                                child: inspector,
                              ),
                            ],
                          )
                        : Row(
                            children: [
                              Expanded(child: canvas),
                              const SizedBox(width: 8),
                              inspector,
                            ],
                          ),
                  );
                },
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: 7),
              InfoBar(
                title: const Text('Modification impossible'),
                content: Text(_error!),
                severity: InfoBarSeverity.error,
              ),
            ] else if (_notice != null) ...[
              const SizedBox(height: 7),
              Text(
                _notice!,
                style: TextStyle(color: widget.mutedColor, fontSize: 11),
              ),
            ],
          ],
        ),
      ),
      actions: [
        Button(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _hasChanges() ? _save : null,
          child: const Text('Enregistrer les places'),
        ),
      ],
    );
  }
}

class _ParkingSpaceDesignerPainter extends CustomPainter {
  final ParkingLayout layout;
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  final String? selectedSpaceId;
  final ParkingPoint? draftStart;
  final ParkingPoint? draftEnd;
  final List<ParkingPoint> polygonDraft;
  final double zoom;
  final ui.Offset panOffset;
  final ui.Image? backgroundImage;
  final int? backgroundPixelWidth;
  final int? backgroundPixelHeight;
  final Color primaryColor;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final Color mutedColor;

  _ParkingSpaceDesignerPainter({
    required this.layout,
    required this.zones,
    required this.spaces,
    required this.selectedSpaceId,
    required this.draftStart,
    required this.draftEnd,
    required this.polygonDraft,
    required this.zoom,
    required this.panOffset,
    required this.backgroundImage,
    required this.backgroundPixelWidth,
    required this.backgroundPixelHeight,
    required this.primaryColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.mutedColor,
  });

  List<ParkingPoint> _spacePoints(ParkingSpace space) {
    if (space.shape == ParkingSpaceShape.polygon) {
      return space.polygon!.points;
    }
    final geometry = space.rectangle!;
    final angle = geometry.rotationDegrees * math.pi / 180;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    return [
      for (final point in const [
        ParkingPoint(x: -1, y: -1),
        ParkingPoint(x: 1, y: -1),
        ParkingPoint(x: 1, y: 1),
        ParkingPoint(x: -1, y: 1),
      ])
        ParkingPoint(
          x: geometry.centerX +
              point.x * geometry.width / 2 * cosine -
              point.y * geometry.length / 2 * sine,
          y: geometry.centerY +
              point.x * geometry.width / 2 * sine +
              point.y * geometry.length / 2 * cosine,
        ),
    ];
  }

  ui.Offset _screen(ParkingPoint point, ui.Size size, double scale) {
    final originX =
        (size.width - layout.widthM * scale) / 2 + panOffset.dx;
    final originY =
        (size.height - layout.heightM * scale) / 2 + panOffset.dy;
    return ui.Offset(
      originX + point.x * scale,
      originY + (layout.heightM - point.y) * scale,
    );
  }

  ui.Path _path(
    List<ParkingPoint> points,
    ui.Size size,
    double scale,
  ) {
    final path = ui.Path();
    if (points.isEmpty) return path;
    final first = _screen(points.first, size, scale);
    path.moveTo(first.dx, first.dy);
    for (final point in points.skip(1)) {
      final next = _screen(point, size, scale);
      path.lineTo(next.dx, next.dy);
    }
    return path..close();
  }

  void _drawLabel(
    ui.Canvas canvas,
    String value,
    ui.Offset center, {
    required Color color,
    required double maxWidth,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: color,
          fontSize: 10,
          fontWeight: FontWeight.w800,
        ),
      ),
      maxLines: 1,
      ellipsis: '…',
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: math.max(24, maxWidth).toDouble());
    painter.paint(
      canvas,
      center.translate(-painter.width / 2, -painter.height / 2),
    );
  }

  @override
  void paint(ui.Canvas canvas, ui.Size size) {
    canvas.drawColor(backgroundColor, ui.BlendMode.src);
    final scale = (math.min(
      (size.width - 48) / layout.widthM,
      (size.height - 48) / layout.heightM,
    ) * zoom).toDouble();
    if (!scale.isFinite || scale <= 0) return;

    final planWidth = layout.widthM * scale;
    final planHeight = layout.heightM * scale;
    final originX = (size.width - planWidth) / 2 + panOffset.dx;
    final originY = (size.height - planHeight) / 2 + panOffset.dy;
    final planRect = ui.Rect.fromLTWH(originX, originY, planWidth, planHeight);
    canvas.drawRect(
      planRect,
      ui.Paint()
        ..color = backgroundColor.withValues(alpha: .35)
        ..style = ui.PaintingStyle.fill,
    );

    final image = backgroundImage;
    final transform = layout.backgroundTransform;
    if (image != null && transform != null) {
      final sourceWidth = (backgroundPixelWidth ?? image.width).toDouble();
      final sourceHeight = (backgroundPixelHeight ?? image.height).toDouble();
      final centerWorld = transform.imageToWorld(
        ParkingPoint(x: sourceWidth / 2, y: sourceHeight / 2),
      );
      final centerScreen = _screen(centerWorld, size, scale);
      final metersPerPixel =
          transform.calibration?.metersPerPixel ?? transform.metersPerPixel;
      canvas.save();
      canvas.clipRect(planRect);
      canvas.translate(centerScreen.dx, centerScreen.dy);
      canvas.rotate(-transform.rotationDegrees * math.pi / 180);
      canvas.drawImageRect(
        image,
        ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        ui.Rect.fromLTWH(
          -sourceWidth * metersPerPixel * scale / 2,
          -sourceHeight * metersPerPixel * scale / 2,
          sourceWidth * metersPerPixel * scale,
          sourceHeight * metersPerPixel * scale,
        ),
        ui.Paint()
          ..color = ui.Color.fromARGB(
            (transform.opacity * 255).round(),
            255,
            255,
            255,
          )
          ..filterQuality = ui.FilterQuality.medium,
      );
      canvas.restore();
    }

    canvas.drawRect(
      planRect,
      ui.Paint()
        ..color = borderColor
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    final gridStep = math.max(
      layout.gridStepM,
      math.max(layout.widthM, layout.heightM) / 80,
    ).toDouble();
    final gridPaint = ui.Paint()
      ..color = borderColor.withValues(alpha: .22)
      ..strokeWidth = .7;
    for (var x = gridStep; x < layout.widthM; x += gridStep) {
      final a = _screen(ParkingPoint(x: x, y: 0), size, scale);
      final b = _screen(ParkingPoint(x: x, y: layout.heightM), size, scale);
      canvas.drawLine(a, b, gridPaint);
    }
    for (var y = gridStep; y < layout.heightM; y += gridStep) {
      final a = _screen(ParkingPoint(x: 0, y: y), size, scale);
      final b = _screen(ParkingPoint(x: layout.widthM, y: y), size, scale);
      canvas.drawLine(a, b, gridPaint);
    }

    for (final zone in zones) {
      final boundary = zone.boundary;
      if (boundary == null) continue;
      final path = _path(boundary.points, size, scale);
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor.withValues(alpha: .045)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor.withValues(alpha: .5)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
      final center = _screen(
        ParkingPoint(
          x: boundary.points.map((p) => p.x).reduce((a, b) => a + b) /
              boundary.points.length,
          y: boundary.points.map((p) => p.y).reduce((a, b) => a + b) /
              boundary.points.length,
        ),
        size,
        scale,
      );
      _drawLabel(
        canvas,
        zone.code,
        center,
        color: primaryColor.withValues(alpha: .8),
        maxWidth: 100,
      );
    }

    for (final space in spaces) {
      final points = _spacePoints(space);
      final path = _path(points, size, scale);
      final selected = space.id == selectedSpaceId;
      final color = space.status == ParkingSpaceStatus.active
          ? const Color(0xFF22A879)
          : space.status == ParkingSpaceStatus.maintenance
              ? const Color(0xFF8B8FA3)
              : const Color(0xFFE05B67);
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = color.withValues(alpha: selected ? .32 : .17)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = selected ? primaryColor : color
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = selected ? 2.4 : 1.1,
      );
      var minX = double.infinity;
      var minY = double.infinity;
      var maxX = double.negativeInfinity;
      var maxY = double.negativeInfinity;
      var centerX = 0.0;
      var centerY = 0.0;
      for (final point in points) {
        final screen = _screen(point, size, scale);
        minX = math.min(minX, screen.dx).toDouble();
        minY = math.min(minY, screen.dy).toDouble();
        maxX = math.max(maxX, screen.dx).toDouble();
        maxY = math.max(maxY, screen.dy).toDouble();
        centerX += screen.dx;
        centerY += screen.dy;
      }
      _drawLabel(
        canvas,
        space.code,
        ui.Offset(centerX / points.length, centerY / points.length),
        color: textColor,
        maxWidth: maxX - minX - 4,
      );

      if (selected) {
        final handlePaint = ui.Paint()
          ..color = const Color(0xFFFFFFFF)
          ..style = ui.PaintingStyle.fill;
        final outlinePaint = ui.Paint()
          ..color = primaryColor
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.6;
        for (final point in points) {
          final position = _screen(point, size, scale);
          final handle = ui.Rect.fromCenter(
            center: position,
            width: 10,
            height: 10,
          );
          canvas.drawRect(handle, handlePaint);
          canvas.drawRect(handle, outlinePaint);
        }
      }
    }

    if (polygonDraft.isNotEmpty) {
      final points = [
        ...polygonDraft,
        if (polygonDraft.length >= 3) polygonDraft.first,
      ];
      final path = _path(points, size, scale);
      if (polygonDraft.length >= 3) {
        canvas.drawPath(
          path,
          ui.Paint()
            ..color = primaryColor.withValues(alpha: .16)
            ..style = ui.PaintingStyle.fill,
        );
      }
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      for (final point in polygonDraft) {
        final position = _screen(point, size, scale);
        canvas.drawCircle(
          position,
          4,
          ui.Paint()..color = primaryColor,
        );
      }
    }

    final first = draftStart;
    final second = draftEnd;
    if (first != null && second != null) {
      final rectangle = [
        ParkingPoint(
          x: math.min(first.x, second.x).toDouble(),
          y: math.min(first.y, second.y).toDouble(),
        ),
        ParkingPoint(
          x: math.max(first.x, second.x).toDouble(),
          y: math.min(first.y, second.y).toDouble(),
        ),
        ParkingPoint(
          x: math.max(first.x, second.x).toDouble(),
          y: math.max(first.y, second.y).toDouble(),
        ),
        ParkingPoint(
          x: math.min(first.x, second.x).toDouble(),
          y: math.max(first.y, second.y).toDouble(),
        ),
      ];
      final path = _path(rectangle, size, scale);
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor.withValues(alpha: .22)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ParkingSpaceDesignerPainter oldDelegate) =>
      oldDelegate.layout != layout ||
      oldDelegate.spaces != spaces ||
      oldDelegate.zones != zones ||
      oldDelegate.selectedSpaceId != selectedSpaceId ||
      oldDelegate.draftStart != draftStart ||
      oldDelegate.draftEnd != draftEnd ||
      oldDelegate.polygonDraft != polygonDraft ||
      oldDelegate.zoom != zoom ||
      oldDelegate.panOffset != panOffset ||
      oldDelegate.backgroundImage != backgroundImage ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.backgroundColor != backgroundColor;
}

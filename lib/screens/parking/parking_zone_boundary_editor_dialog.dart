import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:fluent_ui/fluent_ui.dart';

import '../../domain/parking/parking_models.dart';
import '../../domain/parking/parking_space_arrangement.dart';
import '../../domain/parking/parking_zone_constraints.dart';
import '../../domain/parking/parking_zone_geometry_operations.dart';

class ParkingZoneBoundaryEditorResult {
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  const ParkingZoneBoundaryEditorResult({required this.zones, required this.spaces});
}

/// Dedicated geometric editor opened from the parking-space designer.
class ParkingZoneBoundaryEditorDialog extends StatefulWidget {
  final ParkingLayout layout;
  final ParkingZone zone;
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  final ui.Image? backgroundImage;
  final int? backgroundPixelWidth;
  final int? backgroundPixelHeight;
  final Color primaryColor;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final Color mutedColor;

  const ParkingZoneBoundaryEditorDialog({
    super.key,
    required this.layout,
    required this.zone,
    required this.zones,
    required this.spaces,
    this.backgroundImage,
    this.backgroundPixelWidth,
    this.backgroundPixelHeight,
    required this.primaryColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.mutedColor,
  });

  @override
  State<ParkingZoneBoundaryEditorDialog> createState() =>
      _ParkingZoneBoundaryEditorDialogState();
}

class _ParkingZoneBoundaryEditorDialogState
    extends State<ParkingZoneBoundaryEditorDialog> {
  late List<ParkingPoint> _points;
  late List<ParkingZone> _zones;
  late List<ParkingSpace> _spaces;
  List<ParkingPoint> _draft = [];
  final List<_ParkingZoneBoundarySnapshot> _undo = [];
  final List<_ParkingZoneBoundarySnapshot> _redo = [];
  int? _selectedVertex;
  int? _dragVertex;
  bool _dragBoundary = false;
  bool _drawing = false;
  bool _snapToGrid = true;
  bool _orthoMode = false;
  bool _showGrid = true;
  bool _panMode = false;
  bool _spacePanHeld = false;
  bool _dragPan = false;
  bool _splitMode = false;
  ParkingPoint? _splitStart;
  _ParkingZoneBoundarySnapshot? _dragSnapshot;
  ParkingPoint? _dragStart;
  List<ParkingPoint>? _dragSource;
  ui.Size? _canvasSize;
  double _zoom = 1;
  ui.Offset _panOffset = ui.Offset.zero;
  String? _error;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _zones = List<ParkingZone>.of(widget.zones);
    _spaces = List<ParkingSpace>.of(widget.spaces);
    _points = List<ParkingPoint>.of(widget.zone.boundary?.points ?? const []);
    _notice = _points.isEmpty
        ? 'Aucun contour défini. Clique sur « Dessiner le contour » pour commencer.'
        : 'Glisse un sommet pour ajuster le contour. Glisse l’intérieur pour déplacer toute la zone.';
  }

  bool get _hasChanges {
    final original = widget.zone.boundary?.points ?? const <ParkingPoint>[];
    if (original.length != _points.length) return true;
    for (var i = 0; i < original.length; i++) {
      if ((original[i].x - _points[i].x).abs() > 1e-9 ||
          (original[i].y - _points[i].y).abs() > 1e-9) {
        return true;
      }
    }
    if (_zones.length != widget.zones.length ||
        _spaces.length != widget.spaces.length) {
      return true;
    }
    final originalZones = {for (final zone in widget.zones) zone.id: zone};
    for (final zone in _zones) {
      if (originalZones[zone.id]?.toJson().toString() != zone.toJson().toString()) {
        return true;
      }
    }
    final originalSpaces = {for (final space in widget.spaces) space.id: space};
    for (final space in _spaces) {
      if (originalSpaces[space.id]?.toJson().toString() != space.toJson().toString()) {
        return true;
      }
    }
    return false;
  }

  ParkingZone get _activeZone =>
      _zones.firstWhere((zone) => zone.id == widget.zone.id);

  ParkingZone _zoneWithPoints(List<ParkingPoint> points) {
    final zone = _activeZone;
    return ParkingZone(
      id: zone.id,
      companyId: zone.companyId,
      parkingLotId: zone.parkingLotId,
      code: zone.code,
      name: zone.name,
      type: zone.type,
      status: zone.status,
      boundary: points.isEmpty ? null : ParkingPolygon(points: points),
      sortOrder: zone.sortOrder,
      colorToken: zone.colorToken,
      createdAt: zone.createdAt,
      updatedAt: DateTime.now().toUtc(),
    );
  }

  String? _validatePoints(List<ParkingPoint> points) {
    if (points.isEmpty) return null;
    try {
      final candidate = _zoneWithPoints(points);
      validateParkingZoneBoundary(
        zone: candidate,
        layout: widget.layout,
        spaces: _spaces,
      );
      return null;
    } catch (error) {
      return error.toString();
    }
  }

  _ParkingZoneBoundarySnapshot _captureSnapshot() =>
      _ParkingZoneBoundarySnapshot(
        points: List<ParkingPoint>.of(_points),
        zones: List<ParkingZone>.of(_zones),
        spaces: List<ParkingSpace>.of(_spaces),
      );

  bool _sameSnapshot(
    _ParkingZoneBoundarySnapshot first,
    _ParkingZoneBoundarySnapshot second,
  ) {
    bool samePoints(List<ParkingPoint> a, List<ParkingPoint> b) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if ((a[i].x - b[i].x).abs() > 1e-9 ||
            (a[i].y - b[i].y).abs() > 1e-9) return false;
      }
      return true;
    }
    if (!samePoints(first.points, second.points) ||
        first.zones.length != second.zones.length ||
        first.spaces.length != second.spaces.length) return false;
    final zonesById = {for (final zone in first.zones) zone.id: zone};
    for (final zone in second.zones) {
      if (zonesById[zone.id]?.toJson().toString() != zone.toJson().toString()) return false;
    }
    final spacesById = {for (final space in first.spaces) space.id: space};
    for (final space in second.spaces) {
      if (spacesById[space.id]?.toJson().toString() != space.toJson().toString()) return false;
    }
    return true;
  }

  void _pushUndo(_ParkingZoneBoundarySnapshot previous) {
    if (_sameSnapshot(previous, _captureSnapshot())) return;
    _undo.add(previous);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
  }

  void _restoreSnapshot(_ParkingZoneBoundarySnapshot snapshot) {
    _points = List<ParkingPoint>.of(snapshot.points);
    _zones = List<ParkingZone>.of(snapshot.zones);
    _spaces = List<ParkingSpace>.of(snapshot.spaces);
  }

  void _applyPoints(List<ParkingPoint> next, {String? notice}) {
    final validationError = _validatePoints(next);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    final before = _captureSnapshot();
    setState(() {
      _points = List<ParkingPoint>.of(next);
      final index = _zones.indexWhere((zone) => zone.id == widget.zone.id);
      _zones = List<ParkingZone>.of(_zones)..[index] = _zoneWithPoints(next);
      _error = null;
      _notice = notice;
    });
    _pushUndo(before);
  }

  void _undoEdit() {
    if (_undo.isEmpty) return;
    final current = _captureSnapshot();
    final previous = _undo.removeLast();
    _redo.add(current);
    setState(() {
      _restoreSnapshot(previous);
      _selectedVertex = null;
      _splitMode = false;
      _splitStart = null;
      _error = null;
      _notice = 'Dernière opération annulée.';
    });
  }

  void _redoEdit() {
    if (_redo.isEmpty) return;
    final current = _captureSnapshot();
    final next = _redo.removeLast();
    _undo.add(current);
    setState(() {
      _restoreSnapshot(next);
      _selectedVertex = null;
      _splitMode = false;
      _splitStart = null;
      _error = null;
      _notice = 'Opération rétablie.';
    });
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
    if (scale <= 0) return const ParkingPoint(x: 0, y: 0);
    final originX =
        (size.width - widget.layout.widthM * scale) / 2 + _panOffset.dx;
    final originY =
        (size.height - widget.layout.heightM * scale) / 2 + _panOffset.dy;
    return ParkingPoint(
      x: (point.dx - originX) / scale,
      y: widget.layout.heightM - (point.dy - originY) / scale,
    );
  }

  ParkingPoint _snap(ParkingPoint point) {
    if (!_snapToGrid) return point;
    final step = widget.layout.gridStepM;
    return ParkingPoint(
      x: (point.x / step).round() * step,
      y: (point.y / step).round() * step,
    );
  }

  ParkingPoint _constrainPoint(ParkingPoint anchor, ParkingPoint target) {
    var dx = target.x - anchor.x;
    var dy = target.y - anchor.y;
    if (_orthoMode) {
      if (dx.abs() >= dy.abs()) {
        dy = 0;
      } else {
        dx = 0;
      }
    }
    return _snap(ParkingPoint(x: anchor.x + dx, y: anchor.y + dy));
  }

  bool _pointInside(ParkingPoint point, List<ParkingPoint> polygon) {
    if (polygon.length < 3) return false;
    var inside = false;
    for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
      final a = polygon[j];
      final b = polygon[i];
      final cross = (b.x - a.x) * (point.y - a.y) -
          (b.y - a.y) * (point.x - a.x);
      if (cross.abs() <= 1e-8 &&
          point.x >= math.min(a.x, b.x) - 1e-8 &&
          point.x <= math.max(a.x, b.x) + 1e-8 &&
          point.y >= math.min(a.y, b.y) - 1e-8 &&
          point.y <= math.max(a.y, b.y) + 1e-8) {
        return true;
      }
      if ((a.y > point.y) != (b.y > point.y)) {
        final crossingX =
            (b.x - a.x) * (point.y - a.y) / (b.y - a.y) + a.x;
        if (point.x < crossingX) inside = !inside;
      }
    }
    return inside;
  }

  int? _hitVertex(ui.Offset screen, ui.Size size) {
    var best = -1;
    var distance = 15.0;
    for (var i = 0; i < _points.length; i++) {
      final candidate = (_toScreen(_points[i], size) - screen).distance;
      if (candidate <= distance) {
        best = i;
        distance = candidate;
      }
    }
    return best < 0 ? null : best;
  }

  void _startDrawing() {
    setState(() {
      _drawing = true;
      _draft = [];
      _selectedVertex = null;
      _error = null;
      _notice = 'Clique sur le plan pour placer les sommets, puis Entrée pour terminer.';
    });
  }

  void _addDraftPoint(ui.Offset screen) {
    final size = _canvasSize;
    if (size == null) return;
    final world = _snap(_toWorld(screen, size));
    if (_draft.isNotEmpty) {
      final previous = _draft.last;
      if (math.sqrt(
            math.pow(world.x - previous.x, 2) +
                math.pow(world.y - previous.y, 2),
          ) <
          0.02) {
        return;
      }
    }
    setState(() {
      _draft = [..._draft, world];
      _error = null;
      _notice = '${_draft.length} sommet(s) saisi(s).';
    });
  }

  void _finishDrawing() {
    if (_draft.length < 3) {
      setState(() => _error = 'Un contour doit comporter au moins trois sommets.');
      return;
    }
    final validationError = _validatePoints(_draft);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    _applyPoints(
      _draft,
      notice: 'Nouveau contour appliqué : ${_draft.length} sommets.',
    );
    setState(() {
      _drawing = false;
      _draft = [];
      _selectedVertex = null;
    });
  }

  void _cancelDrawing() {
    setState(() {
      _drawing = false;
      _draft = [];
      _error = null;
      _notice = 'Dessin du contour annulé.';
    });
  }

  void _insertVertex(ui.Offset screen) {
    final size = _canvasSize;
    if (size == null || _points.length < 3 || _drawing) return;
    final world = _toWorld(screen, size);
    var closestEdge = -1;
    var closestPoint = const ParkingPoint(x: 0, y: 0);
    var closestDistance = 16.0;
    for (var i = 0; i < _points.length; i++) {
      final a = _points[i];
      final b = _points[(i + 1) % _points.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      final denominator = dx * dx + dy * dy;
      if (denominator <= 1e-12) continue;
      final rawT = ((world.x - a.x) * dx + (world.y - a.y) * dy) / denominator;
      final t = rawT.clamp(0.0, 1.0).toDouble();
      final projected = _snap(ParkingPoint(
        x: a.x + dx * t,
        y: a.y + dy * t,
      ));
      final distance = (_toScreen(projected, size) - screen).distance;
      if (distance < closestDistance) {
        closestDistance = distance;
        closestEdge = i;
        closestPoint = projected;
      }
    }
    if (closestEdge < 0) return;
    final next = List<ParkingPoint>.of(_points)
      ..insert(closestEdge + 1, closestPoint);
    _applyPoints(next, notice: 'Sommet ajouté au contour.');
    if (_error == null) {
      setState(() => _selectedVertex = closestEdge + 1);
    }
  }

  void _removeSelectedVertex() {
    final index = _selectedVertex;
    if (index == null) return;
    if (_points.length <= 3) {
      setState(() => _error = 'Un contour doit conserver au moins trois sommets.');
      return;
    }
    final next = List<ParkingPoint>.of(_points)..removeAt(index);
    _applyPoints(next, notice: 'Sommet supprimé du contour.');
    if (_error == null) setState(() => _selectedVertex = null);
  }

  void _onTapUp(TapUpDetails details) {
    if (_panMode || _spacePanHeld) return;
    if (_splitMode) {
      _addSplitPoint(details.localPosition);
      return;
    }
    if (_drawing) {
      _addDraftPoint(details.localPosition);
      return;
    }
    final size = _canvasSize;
    if (size == null) return;
    final vertex = _hitVertex(details.localPosition, size);
    setState(() {
      _selectedVertex = vertex;
      _notice = vertex == null
          ? 'Clique sur un sommet pour le sélectionner. Double-clique sur un bord pour ajouter un sommet.'
          : 'Sommet ${vertex + 1} sélectionné.';
      _error = null;
    });
  }

  void _onDoubleTapDown(TapDownDetails details) {
    if (!_drawing && !_panMode && !_spacePanHeld) {
      _insertVertex(details.localPosition);
    }
  }

  void _onPanStart(DragStartDetails details) {
    if (_panMode || _spacePanHeld) {
      setState(() {
        _dragPan = true;
        _dragSource = null;
        _dragStart = null;
        _dragVertex = null;
        _dragBoundary = false;
      });
      return;
    }
    if (_drawing) return;
    final size = _canvasSize;
    if (size == null) return;
    final world = _toWorld(details.localPosition, size);
    final vertex = _hitVertex(details.localPosition, size);
    setState(() {
      _dragSnapshot = _captureSnapshot();
      _dragSource = List<ParkingPoint>.of(_points);
      _dragStart = world;
      _dragVertex = vertex;
      _dragBoundary =
          vertex == null && _points.isNotEmpty && _pointInside(world, _points);
      _selectedVertex = vertex;
      _error = null;
    });
  }

  void _onPanUpdate(DragUpdateDetails details) {
    if (_dragPan) {
      setState(() => _panOffset += details.delta);
      return;
    }
    final size = _canvasSize;
    final start = _dragStart;
    final source = _dragSource;
    if (_drawing || size == null || start == null || source == null) return;
    final current = _toWorld(details.localPosition, size);

    if (_dragVertex != null) {
      final index = _dragVertex!;
      final previous = source[index > 0 ? index - 1 : (index + 1) % source.length];
      final moved = List<ParkingPoint>.of(source)
        ..[index] = _constrainPoint(previous, current);
      final validationError = _validatePoints(moved);
      if (validationError != null) {
        setState(() => _error = validationError);
      } else {
        setState(() {
          _points = moved;
          _error = null;
          _notice = 'Sommet ${index + 1} déplacé.';
        });
      }
      return;
    }

    if (_dragBoundary) {
      var dx = current.x - start.x;
      var dy = current.y - start.y;
      if (_orthoMode) {
        if (dx.abs() >= dy.abs()) {
          dy = 0;
        } else {
          dx = 0;
        }
      }
      if (_snapToGrid) {
        final step = widget.layout.gridStepM;
        dx = (dx / step).round() * step;
        dy = (dy / step).round() * step;
      }
      final moved = [
        for (final point in source)
          ParkingPoint(x: point.x + dx, y: point.y + dy),
      ];
      final validationError = _validatePoints(moved);
      if (validationError != null) {
        setState(() => _error = validationError);
      } else {
        setState(() {
          _points = moved;
          _error = null;
          _notice = 'Contour de zone déplacé.';
        });
      }
    }
  }

  void _onPanEnd(DragEndDetails details) {
    if (_dragPan) {
      setState(() => _dragPan = false);
      return;
    }
    final before = _dragSnapshot;
    if (before != null) _pushUndo(before);
    setState(() {
      _dragSnapshot = null;
      _dragSource = null;
      _dragStart = null;
      _dragVertex = null;
      _dragBoundary = false;
    });
  }

  void _onPanCancel() {
    if (_dragPan) {
      setState(() => _dragPan = false);
      return;
    }
    final before = _dragSnapshot;
    setState(() {
      if (before != null) _restoreSnapshot(before);
      _dragSnapshot = null;
      _dragSource = null;
      _dragStart = null;
      _dragVertex = null;
      _dragBoundary = false;
      _error = null;
    });
  }

  ui.Offset get _canvasCenter {
    final size = _canvasSize;
    return size == null
        ? ui.Offset.zero
        : ui.Offset(size.width / 2, size.height / 2);
  }

  void _zoomAt(ui.Offset focalPoint, double factor) {
    final size = _canvasSize;
    final nextZoom = (_zoom * factor).clamp(0.5, 8).toDouble();
    if (nextZoom == _zoom) return;
    setState(() {
      if (size != null) {
        final ratio = nextZoom / _zoom;
        final fromCenter = ui.Offset(
          focalPoint.dx - size.width / 2,
          focalPoint.dy - size.height / 2,
        );
        _panOffset = ui.Offset(
          fromCenter.dx * (1 - ratio) + _panOffset.dx * ratio,
          fromCenter.dy * (1 - ratio) + _panOffset.dy * ratio,
        );
      }
      _zoom = nextZoom;
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) {
      if (event.logicalKey == LogicalKeyboardKey.space) {
        if (_spacePanHeld) setState(() => _spacePanHeld = false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      if (!_spacePanHeld) setState(() => _spacePanHeld = true);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyH) {
      setState(() {
        _panMode = !_panMode;
        _notice = _panMode
            ? 'Navigation active : glisse le plan. H pour revenir à l’édition.'
            : 'Édition active : sélectionne ou déplace les sommets.';
      });
      return KeyEventResult.handled;
    }
    final control = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final shift = HardwareKeyboard.instance.isShiftPressed;

    if (control && key == LogicalKeyboardKey.keyZ) {
      if (shift) {
        _redoEdit();
      } else {
        _undoEdit();
      }
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyY) {
      _redoEdit();
      return KeyEventResult.handled;
    }
    switch (key) {
      case LogicalKeyboardKey.enter:
        if (_drawing) _finishDrawing();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape:
        if (_splitMode) {
          setState(() {
            _splitMode = false;
            _splitStart = null;
            _notice = 'Découpage annulé.';
          });
        } else if (_drawing) {
          _cancelDrawing();
        } else {
          Navigator.of(context).pop();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.delete:
      case LogicalKeyboardKey.backspace:
        _removeSelectedVertex();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f9:
        setState(() {
          _snapToGrid = !_snapToGrid;
          _notice = 'Accrochage grille ${_snapToGrid ? "activé" : "désactivé"}.';
        });
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f8:
        setState(() {
          _orthoMode = !_orthoMode;
          _notice = 'Mode orthogonal ${_orthoMode ? "activé" : "désactivé"}.';
        });
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f7:
        setState(() => _showGrid = !_showGrid);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        if (_panMode || _spacePanHeld) {
          setState(() => _panOffset += ui.Offset(shift ? 64 : 16, 0));
          return KeyEventResult.handled;
        }
        break;
      case LogicalKeyboardKey.arrowRight:
        if (_panMode || _spacePanHeld) {
          setState(() => _panOffset += ui.Offset(shift ? -64 : -16, 0));
          return KeyEventResult.handled;
        }
        break;
      case LogicalKeyboardKey.arrowUp:
        if (_panMode || _spacePanHeld) {
          setState(() => _panOffset += ui.Offset(0, shift ? 64 : 16));
          return KeyEventResult.handled;
        }
        break;
      case LogicalKeyboardKey.arrowDown:
        if (_panMode || _spacePanHeld) {
          setState(() => _panOffset += ui.Offset(0, shift ? -64 : -16));
          return KeyEventResult.handled;
        }
        break;
      case LogicalKeyboardKey.equal:
      case LogicalKeyboardKey.add:
        _zoomAt(_canvasCenter, 1.2);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.minus:
        _zoomAt(_canvasCenter, 1 / 1.2);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.digit0:
      case LogicalKeyboardKey.numpad0:
        setState(() {
          _zoom = 1;
          _panOffset = ui.Offset.zero;
        });
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  void _save() {
    final validationError = _validatePoints(_points);
    if (validationError != null) {
      setState(() => _error = validationError);
      return;
    }
    if (_points.isEmpty) {
      setState(() => _error = 'Dessine un contour avant de continuer.');
      return;
    }
    Navigator.of(context).pop(ParkingZoneBoundaryEditorResult(
      zones: List<ParkingZone>.unmodifiable(_zones),
      spaces: List<ParkingSpace>.unmodifiable(_spaces),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.sizeOf(context);
    final width = math.min(1040.0, screen.width - 24).toDouble();
    final height = math.min(760.0, screen.height - 24).toDouble();

    return Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: ContentDialog(
        constraints: BoxConstraints.tight(Size(width, height)),
        title: Text('Contour de zone — ${widget.zone.name} (${widget.zone.code})'),
        content: SizedBox(
          width: width,
          height: height - 118,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 7,
                runSpacing: 7,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FilledButton(
                    onPressed: _drawing ? null : _startDrawing,
                    child: Text(_points.isEmpty ? 'Dessiner le contour' : 'Redessiner'),
                  ),
                  if (_drawing) ...[
                    Button(
                      onPressed: _draft.length >= 3 ? _finishDrawing : null,
                      child: const Text('Terminer Entrée'),
                    ),
                    Button(
                      onPressed: _cancelDrawing,
                      child: const Text('Annuler dessin'),
                    ),
                  ],
                  Button(
                    onPressed: _selectedVertex == null ? null : _removeSelectedVertex,
                    child: const Text('Supprimer sommet'),
                  ),
                  Button(
                    onPressed: _undo.isEmpty ? null : _undoEdit,
                    child: const Text('Annuler Ctrl+Z'),
                  ),
                  Button(
                    onPressed: _redo.isEmpty ? null : _redoEdit,
                    child: const Text('Rétablir Ctrl+Y'),
                  ),
                  Button(
                    onPressed: () => setState(() => _snapToGrid = !_snapToGrid),
                    child: Text('Grille F9 ${_snapToGrid ? "ON" : "OFF"}'),
                  ),
                  Button(
                    onPressed: () => setState(() => _orthoMode = !_orthoMode),
                    child: Text('Ortho F8 ${_orthoMode ? "ON" : "OFF"}'),
                  ),
                  Button(
                    onPressed: () => setState(() {
                      _panMode = !_panMode;
                      _notice = _panMode
                          ? 'Navigation active : glisse le plan. H pour revenir à l’édition.'
                          : 'Édition active : sélectionne ou déplace les sommets.';
                    }),
                    child: Text(_panMode ? 'Édition (H)' : 'Déplacer plan (H)'),
                  ),
                  Button(
                    onPressed: _zoom <= 0.5
                        ? null
                        : () => _zoomAt(
                              _canvasCenter,
                              1 / 1.25,
                            ),
                    child: const Text('−'),
                  ),
                  Text('${(_zoom * 100).round()} %'),
                  Button(
                    onPressed: _zoom >= 8
                        ? null
                        : () => _zoomAt(
                              _canvasCenter,
                              1.25,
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
                    child: const Text('Recentrer (0)'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Expanded(
                child: Container(
                  decoration: BoxDecoration(
                    border: Border.all(color: widget.borderColor),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final size = ui.Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      );
                      _canvasSize = size;
                      return Listener(
                        onPointerSignal: (signal) {
                          if (signal is PointerScrollEvent &&
                              signal.scrollDelta.dy != 0) {
                            _zoomAt(
                              signal.localPosition,
                              signal.scrollDelta.dy < 0 ? 1.1 : 1 / 1.1,
                            );
                          }
                        },
                        child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: _onTapUp,
                        onDoubleTapDown: _onDoubleTapDown,
                        onPanStart: _onPanStart,
                        onPanUpdate: _onPanUpdate,
                        onPanEnd: _onPanEnd,
                        onPanCancel: _onPanCancel,
                        child: CustomPaint(
                          size: size,
                          painter: _ParkingZoneBoundaryPainter(
                            layout: widget.layout,
                            zones: widget.zones,
                            spaces: widget.spaces,
                            activeZone: widget.zone,
                            backgroundImage: widget.backgroundImage,
                            backgroundPixelWidth: widget.backgroundPixelWidth,
                            backgroundPixelHeight: widget.backgroundPixelHeight,
                            points: _points,
                            draft: _draft,
                            splitStart: _splitStart,
                            selectedVertex: _selectedVertex,
                            drawing: _drawing,
                            showGrid: _showGrid,
                            zoom: _zoom,
                            panOffset: _panOffset,
                            primaryColor: widget.primaryColor,
                            backgroundColor: widget.backgroundColor,
                            borderColor: widget.borderColor,
                            textColor: widget.textColor,
                            mutedColor: widget.mutedColor,
                          ),
                        ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _drawing
                    ? '${_draft.length} sommet(s) en cours — Entrée pour valider, Échap pour annuler.'
                    : '${_points.length} sommet(s) • Double-clic sur un bord : ajouter • Suppr : retirer • Glisser l’intérieur : déplacer',
                style: TextStyle(color: widget.mutedColor, fontSize: 11),
              ),
              if (_error != null) ...[
                const SizedBox(height: 6),
                InfoBar(
                  title: const Text('Contour invalide'),
                  content: Text(_error!),
                  severity: InfoBarSeverity.error,
                ),
              ] else if (_notice != null) ...[
                const SizedBox(height: 6),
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
            onPressed: !_hasChanges || _drawing || _points.isEmpty ? null : _save,
            child: const Text('Valider le contour'),
          ),
        ],
      ),
    );
  }
}

class _ParkingZoneBoundaryPainter extends CustomPainter {
  final ParkingLayout layout;
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  final ParkingZone activeZone;
  final ui.Image? backgroundImage;
  final int? backgroundPixelWidth;
  final int? backgroundPixelHeight;
  final List<ParkingPoint> points;
  final List<ParkingPoint> draft;
  final ParkingPoint? splitStart;
  final int? selectedVertex;
  final bool drawing;
  final bool showGrid;
  final double zoom;
  final ui.Offset panOffset;
  final Color primaryColor;
  final Color backgroundColor;
  final Color borderColor;
  final Color textColor;
  final Color mutedColor;

  const _ParkingZoneBoundaryPainter({
    required this.layout,
    required this.zones,
    required this.spaces,
    required this.activeZone,
    required this.backgroundImage,
    required this.backgroundPixelWidth,
    required this.backgroundPixelHeight,
    required this.points,
    required this.draft,
    required this.splitStart,
    required this.selectedVertex,
    required this.drawing,
    required this.showGrid,
    required this.zoom,
    required this.panOffset,
    required this.primaryColor,
    required this.backgroundColor,
    required this.borderColor,
    required this.textColor,
    required this.mutedColor,
  });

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
    List<ParkingPoint> vertices,
    ui.Size size,
    double scale, {
    bool close = true,
  }) {
    final path = ui.Path();
    if (vertices.isEmpty) return path;
    final first = _screen(vertices.first, size, scale);
    path.moveTo(first.dx, first.dy);
    for (final point in vertices.skip(1)) {
      final next = _screen(point, size, scale);
      path.lineTo(next.dx, next.dy);
    }
    if (close) path.close();
    return path;
  }

  void _drawLabel(ui.Canvas canvas, String text, ui.Offset center) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: textColor,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 180);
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
        ..color = backgroundColor.withValues(alpha: .3)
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

    if (showGrid) {
      final step = math.max(
        layout.gridStepM,
        math.max(layout.widthM, layout.heightM) / 80,
      ).toDouble();
      final gridPaint = ui.Paint()
        ..color = borderColor.withValues(alpha: .22)
        ..strokeWidth = .7;
      for (var x = step; x < layout.widthM; x += step) {
        canvas.drawLine(
          _screen(ParkingPoint(x: x, y: 0), size, scale),
          _screen(ParkingPoint(x: x, y: layout.heightM), size, scale),
          gridPaint,
        );
      }
      for (var y = step; y < layout.heightM; y += step) {
        canvas.drawLine(
          _screen(ParkingPoint(x: 0, y: y), size, scale),
          _screen(ParkingPoint(x: layout.widthM, y: y), size, scale),
          gridPaint,
        );
      }
    }

    for (final zone in zones) {
      if (zone.id == activeZone.id || zone.boundary == null) continue;
      final path = _path(zone.boundary!.points, size, scale);
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = mutedColor.withValues(alpha: .04)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = mutedColor.withValues(alpha: .35)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1,
      );
      final center = zone.boundary!.points.reduce(
        (a, b) => ParkingPoint(x: a.x + b.x, y: a.y + b.y),
      );
      _drawLabel(
        canvas,
        zone.code,
        _screen(
          ParkingPoint(
            x: center.x / zone.boundary!.points.length,
            y: center.y / zone.boundary!.points.length,
          ),
          size,
          scale,
        ),
      );
    }

    for (final space in spaces) {
      final footprint = parkingSpaceFootprint(space);
      final path = _path(footprint, size, scale);
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = mutedColor.withValues(alpha: .09)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = mutedColor.withValues(alpha: .45)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }

    if (points.isNotEmpty) {
      final path = _path(points, size, scale);
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor.withValues(alpha: .15)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2.6,
      );
      for (var i = 0; i < points.length; i++) {
        final position = _screen(points[i], size, scale);
        canvas.drawCircle(
          position,
          selectedVertex == i ? 7 : 5,
          ui.Paint()
            ..color = selectedVertex == i
                ? const Color(0xFFFFC857)
                : const Color(0xFFFFFFFF),
        );
        canvas.drawCircle(
          position,
          selectedVertex == i ? 7 : 5,
          ui.Paint()
            ..color = primaryColor
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }
    }

    final splitPoint = splitStart;
    if (splitPoint != null) {
      final position = _screen(splitPoint, size, scale);
      canvas.drawCircle(
        position,
        6,
        ui.Paint()..color = const Color(0xFFFFC857),
      );
      canvas.drawCircle(
        position,
        6,
        ui.Paint()
          ..color = primaryColor
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }

    if (draft.isNotEmpty) {
      final path = _path(
        [...draft, if (draft.length >= 3) draft.first],
        size,
        scale,
        close: false,
      );
      canvas.drawPath(
        path,
        ui.Paint()
          ..color = primaryColor
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 2,
      );
      for (final point in draft) {
        canvas.drawCircle(
          _screen(point, size, scale),
          4,
          ui.Paint()..color = primaryColor,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ParkingZoneBoundaryPainter oldDelegate) =>
      oldDelegate.layout != layout ||
      oldDelegate.zones != zones ||
      oldDelegate.spaces != spaces ||
      oldDelegate.activeZone != activeZone ||
      oldDelegate.points != points ||
      oldDelegate.draft != draft ||
      oldDelegate.splitStart != splitStart ||
      oldDelegate.selectedVertex != selectedVertex ||
      oldDelegate.drawing != drawing ||
      oldDelegate.showGrid != showGrid ||
      oldDelegate.zoom != zoom ||
      oldDelegate.panOffset != panOffset ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.backgroundColor != backgroundColor ||
      oldDelegate.backgroundImage != backgroundImage ||
      oldDelegate.backgroundPixelWidth != backgroundPixelWidth ||
      oldDelegate.backgroundPixelHeight != backgroundPixelHeight;
}

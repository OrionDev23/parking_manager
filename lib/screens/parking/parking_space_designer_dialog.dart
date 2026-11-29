import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/services.dart';
import 'package:fluent_ui/fluent_ui.dart';

import '../../domain/parking/parking_designer_constraints.dart';
import '../../domain/parking/parking_geometry.dart';
import '../../domain/parking/parking_models.dart';
import '../../domain/parking/parking_selection_geometry.dart';
import '../../domain/parking/parking_space_arrangement.dart';
import '../../domain/parking/parking_zone_constraints.dart';
import 'parking_zone_boundary_editor_dialog.dart';

class ParkingSpaceDesignerResult {
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  const ParkingSpaceDesignerResult({required this.zones, required this.spaces});
}

enum _DesignerMode { select, addRectangle, addPolygon, hand, copy }
enum _DragKind { none, move, resize, vertex, create, pan, copy, selectionWindow }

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
  late List<ParkingZone> _zones;
  String? _selectedSpaceId;
  Set<String> _selectedSpaceIds = {};
  ParkingPoint? _selectionWindowStartWorld;
  ParkingPoint? _selectionWindowEndWorld;
  bool _windowSelectionAdditive = false;
  bool? _dragHorizontalAxis;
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
  bool _snapToGrid = true;
  bool _orthoMode = false;
  bool _showGrid = true;
  bool _spacePanHeld = false;
  List<ParkingSpace>? _dragBeforeSpaces;
  String? _dragBeforeSelectedSpaceId;
  Set<String>? _dragBeforeSelectedSpaceIds;
  List<ParkingSpace>? _dragOriginals;
  ParkingSpace? _dragCopy;
  final List<_ParkingDesignerSnapshot> _undoStack = [];
  final List<_ParkingDesignerSnapshot> _redoStack = [];

  @override
  void initState() {
    super.initState();
    _spaces = List<ParkingSpace>.of(widget.spaces);
    _zones = List<ParkingZone>.of(widget.zones);
    _selectedSpaceId = _spaces.isEmpty ? null : _spaces.first.id;
    if (_selectedSpaceId != null) _selectedSpaceIds = {_selectedSpaceId!};
    _activeZoneId = _zones.isEmpty ? null : _zones.first.id;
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

  _ParkingDesignerSnapshot _captureSnapshot() => _ParkingDesignerSnapshot(
        zones: List<ParkingZone>.of(_zones),
        spaces: List<ParkingSpace>.of(_spaces),
        selectedSpaceId: _selectedSpaceId,
        selectedSpaceIds: Set<String>.of(_selectedSpaceIds),
      );

  bool _sameSpaces(List<ParkingSpace> first, List<ParkingSpace> second) {
    if (first.length != second.length) return false;
    final byId = {for (final space in first) space.id: space};
    for (final space in second) {
      final previous = byId[space.id];
      if (previous == null ||
          previous.toJson().toString() != space.toJson().toString()) {
        return false;
      }
    }
    return true;
  }

  bool _sameZones(List<ParkingZone> first, List<ParkingZone> second) {
    if (first.length != second.length) return false;
    final byId = {for (final zone in first) zone.id: zone};
    for (final zone in second) {
      final previous = byId[zone.id];
      if (previous == null ||
          previous.toJson().toString() != zone.toJson().toString()) {
        return false;
      }
    }
    return true;
  }

  void _pushHistory(_ParkingDesignerSnapshot before) {
    if (_sameSpaces(before.spaces, _spaces) && _sameZones(before.zones, _zones)) return;
    _undoStack.add(before);
    if (_undoStack.length > 100) _undoStack.removeAt(0);
    _redoStack.clear();
  }

  void _commitDragHistory() {
    final before = _dragBeforeSpaces;
    if (before != null) {
      _pushHistory(_ParkingDesignerSnapshot(
        zones: List<ParkingZone>.of(_zones),
        spaces: before,
        selectedSpaceId: _dragBeforeSelectedSpaceId,
        selectedSpaceIds: Set<String>.of(
          _dragBeforeSelectedSpaceIds ?? const {},
        ),
      ));
    }
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    final current = _captureSnapshot();
    final previous = _undoStack.removeLast();
    _redoStack.add(current);
    setState(() {
      _zones = List<ParkingZone>.of(previous.zones);
      _spaces = List<ParkingSpace>.of(previous.spaces);
      _selectedSpaceId = previous.selectedSpaceId;
      _selectedSpaceIds = Set<String>.of(previous.selectedSpaceIds);
      _polygonDraft = [];
      _mode = _DesignerMode.select;
      _resetDrag();
      _notice = 'Dernière opération annulée.';
      _error = null;
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    final current = _captureSnapshot();
    final next = _redoStack.removeLast();
    _undoStack.add(current);
    setState(() {
      _zones = List<ParkingZone>.of(next.zones);
      _spaces = List<ParkingSpace>.of(next.spaces);
      _selectedSpaceId = next.selectedSpaceId;
      _selectedSpaceIds = Set<String>.of(next.selectedSpaceIds);
      _polygonDraft = [];
      _mode = _DesignerMode.select;
      _resetDrag();
      _notice = 'Opération rétablie.';
      _error = null;
    });
  }

  ParkingPoint _snapPoint(ParkingPoint point) => _snapToGrid
      ? snapParkingCoordinate(point, widget.layout.gridStepM) : point;

  ParkingPoint _constrainDelta(ParkingPoint delta,{bool orthogonal=false}) =>
      constrainParkingDisplacement(delta,
        orthogonal: orthogonal && _orthoMode,
        snapToGrid: _snapToGrid,
        gridStepM: widget.layout.gridStepM);

  ParkingPoint _constrainDragDelta(ParkingPoint delta) {
    var dx = delta.x;
    var dy = delta.y;
    if (_orthoMode) {
      if (_dragHorizontalAxis == null &&
          (dx.abs() >= 0.05 || dy.abs() >= 0.05)) {
        _dragHorizontalAxis = dx.abs() >= dy.abs();
      }
      if (_dragHorizontalAxis == true) {
        dy = 0;
      } else if (_dragHorizontalAxis == false) {
        dx = 0;
      }
    }
    return _constrainDelta(ParkingPoint(x: dx, y: dy));
  }

  ParkingPoint _constrainPoint(ParkingPoint anchor, ParkingPoint target) {
    final delta = _constrainDelta(
      ParkingPoint(x: target.x-anchor.x,y: target.y-anchor.y),
      orthogonal: true,
    );
    return _snapPoint(ParkingPoint(x:anchor.x+delta.x,y:anchor.y+delta.y));
  }

  void _setMode(_DesignerMode mode,String notice) {
    setState(() {
      _mode=mode;
      if(mode!=_DesignerMode.addPolygon) _polygonDraft=[];
      _notice=notice;
      _error=null;
    });
  }

  void _zoomAt(ui.Offset focalPoint,double factor) {
    final size=_canvasSize;
    final nextZoom=(_zoom*factor).clamp(0.5,8).toDouble();
    if(nextZoom==_zoom) return;
    setState(() {
      if(size!=null && _zoom>0) {
        final ratio=nextZoom/_zoom;
        final fromCenter=ui.Offset(focalPoint.dx-size.width/2,focalPoint.dy-size.height/2);
        _panOffset=ui.Offset(
          fromCenter.dx*(1-ratio)+_panOffset.dx*ratio,
          fromCenter.dy*(1-ratio)+_panOffset.dy*ratio,
        );
      }
      _zoom=nextZoom;
    });
  }

  void _nudgeSelected(double dx, double dy, {required bool large}) {
    if (_selectedSpaceIds.isEmpty) return;
    final originals = _spaces
        .where((space) => _selectedSpaceIds.contains(space.id))
        .toList(growable: false);
    if (originals.isEmpty) return;
    final before = _captureSnapshot();
    final step = widget.layout.gridStepM * (large ? 10 : 1);
    final delta = _constrainDelta(ParkingPoint(x: dx * step, y: dy * step));
    if (delta.x.abs() < 1e-9 && delta.y.abs() < 1e-9) return;
    final ids = originals.map((space) => space.id).toSet();
    final moved = {
      for (final original in originals)
        original.id: _moveSpace(original, delta.x, delta.y),
    };
    setState(() {
      _spaces = [
        for (final space in _spaces) moved[space.id] ?? space,
      ];
    });
    final valid = moved.values.every(
      (candidate) => _isSpaceValid(candidate, ignoredSpaceIds: ids),
    );
    if (!valid) {
      setState(() {
        _spaces = List<ParkingSpace>.of(before.spaces);
        _error = 'Déplacement clavier refusé : le groupe dépasserait ses limites.';
      });
      return;
    }
    _pushHistory(before);
    setState(() {
      _error = null;
      _notice =
          '${originals.length} place(s) déplacée(s) par pas de ${step.toStringAsFixed(2)} m.';
    });
  }

  ParkingPoint _selectionCenter(List<ParkingSpace> selected) {
    final bounds = selected.map(parkingSpaceBounds).toList(growable: false);
    final minX = bounds
        .map((item) => item.minX)
        .reduce((first, second) => math.min(first, second).toDouble());
    final maxX = bounds
        .map((item) => item.maxX)
        .reduce((first, second) => math.max(first, second).toDouble());
    final minY = bounds
        .map((item) => item.minY)
        .reduce((first, second) => math.min(first, second).toDouble());
    final maxY = bounds
        .map((item) => item.maxY)
        .reduce((first, second) => math.max(first, second).toDouble());
    return ParkingPoint(x: (minX + maxX) / 2, y: (minY + maxY) / 2);
  }

  void _transformSelectedGroup({
    required String operation,
    double rotationDegrees = 0,
    ParkingSpaceMirrorAxis? mirrorAxis,
  }) {
    final selected = _selectedSpacesInOrder();
    if (selected.isEmpty) return;
    try {
      final pivot = _selectionCenter(selected);
      final now = DateTime.now().toUtc();
      final transformed = mirrorAxis == null
          ? rotateParkingSpaces(
              selected,
              rotationDegrees,
              pivot,
              updatedAt: now,
            )
          : mirrorParkingSpaces(
              selected,
              mirrorAxis,
              pivot,
              updatedAt: now,
            );
      final replacements = {
        for (final space in transformed) space.id: space,
      };
      final candidateSpaces = [
        for (final space in _spaces) replacements[space.id] ?? space,
      ];
      for (final candidate in transformed) {
        if (!_isSpaceValid(candidate, againstSpaces: candidateSpaces)) {
          final reason = _error ?? 'Géométrie invalide.';
          setState(() => _error =
              '$operation annulé en totalité : ${candidate.code} — $reason');
          return;
        }
      }
      final before = _captureSnapshot();
      setState(() {
        _spaces = candidateSpaces;
        _error = null;
        _notice = '$operation appliqué à ${transformed.length} place(s).';
      });
      _pushHistory(before);
    } catch (error) {
      if (mounted) setState(() => _error = '$operation impossible : $error');
    }
  }

  void _rotateSelected(double degrees) {
    final selected=_selectedSpace;
    if(selected==null) return;
    ParkingSpace candidate;
    if(selected.shape==ParkingSpaceShape.rectangle) {
      final geometry=selected.rectangle!;
      candidate=_copySpace(selected,rectangle:ParkingSpaceGeometry(
        centerX:geometry.centerX,centerY:geometry.centerY,
        width:geometry.width,length:geometry.length,
        rotationDegrees:geometry.rotationDegrees+degrees,
      ));
    } else {
      final points=selected.polygon!.points;
      final cx=points.map((p)=>p.x).reduce((a,b)=>a+b)/points.length;
      final cy=points.map((p)=>p.y).reduce((a,b)=>a+b)/points.length;
      final radians=degrees*math.pi/180, c=math.cos(radians), si=math.sin(radians);
      candidate=_copySpace(selected,polygon:ParkingPolygon(points:[
        for(final p in points) ParkingPoint(
          x:cx+(p.x-cx)*c-(p.y-cy)*si,
          y:cy+(p.x-cx)*si+(p.y-cy)*c,
        ),
      ]));
    }
    final before=_captureSnapshot();
    setState(()=>_replaceSpace(candidate));
    if(!_isSpaceValid(candidate)) {
      setState(() {
        _replaceSpace(selected);
        _notice='Rotation refusée : la place sortirait de sa zone ou chevaucherait une autre place.';
      });
      return;
    }
    _pushHistory(before);
    setState(()=>_notice='Rotation appliquée (${degrees.toStringAsFixed(0)}°).');
  }

  KeyEventResult _handleKeyEvent(FocusNode node,KeyEvent event) {
    if(event is KeyUpEvent) {
      if(event.logicalKey==LogicalKeyboardKey.space) {
        if(_spacePanHeld) setState(()=>_spacePanHeld=false);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if(event is! KeyDownEvent) return KeyEventResult.ignored;
    final key=event.logicalKey;
    final control=HardwareKeyboard.instance.isControlPressed||HardwareKeyboard.instance.isMetaPressed;
    final shift=HardwareKeyboard.instance.isShiftPressed;
    if(key==LogicalKeyboardKey.space) {
      if(!_spacePanHeld) setState(()=>_spacePanHeld=true);
      return KeyEventResult.handled;
    }
    if(control && key==LogicalKeyboardKey.keyZ) {
      if(shift) {_redo();} else {_undo();}
      return KeyEventResult.handled;
    }
    if(control && key==LogicalKeyboardKey.keyY) {_redo();return KeyEventResult.handled;}
    if (control && shift && key == LogicalKeyboardKey.keyD) {
      _showLinearArrayDialog();
      return KeyEventResult.handled;
    }
    if (control && shift && key == LogicalKeyboardKey.keyA) {
      _showSpaceArrangementDialog();
      return KeyEventResult.handled;
    }
    if (control && shift && key == LogicalKeyboardKey.keyR) {
      _transformSelectedGroup(
        operation: 'Rotation +90°',
        rotationDegrees: 90,
      );
      return KeyEventResult.handled;
    }
    if(control && key==LogicalKeyboardKey.keyD) {
      _setMode(_DesignerMode.copy,'Copie continue : fais glisser une place pour en créer une copie.');
      return KeyEventResult.handled;
    }
    if (control && key == LogicalKeyboardKey.keyA) {
      setState(() {
        _selectedSpaceIds = _spaces.map((space) => space.id).toSet();
        _selectedSpaceId =
            _selectedSpaceIds.isEmpty ? null : _selectedSpaceIds.first;
        _notice = '${_selectedSpaceIds.length} places sélectionnées.';
      });
      return KeyEventResult.handled;
    }
    switch(key) {
      case LogicalKeyboardKey.escape:
        _cancelActiveCommand(); return KeyEventResult.handled;
      case LogicalKeyboardKey.keyV:
        _setMode(_DesignerMode.select,'Sélection : clique ou déplace une place.');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyM:
        _setMode(_DesignerMode.select,'Déplacement : fais glisser une place.');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyH:
        _setMode(_DesignerMode.hand,'Navigation : fais glisser le plan. Espace maintenu = déplacement temporaire.');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyR:
        if(_zones.isNotEmpty) _setMode(_DesignerMode.addRectangle,'Rectangle : fais glisser pour tracer une place.');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyP:
        if(_zones.isNotEmpty) _setMode(_DesignerMode.addPolygon,'Polygone : clique pour placer les sommets, Entrée pour terminer.');
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f9:
        setState(()=>_snapToGrid=!_snapToGrid);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f7:
        setState(()=>_showGrid=!_showGrid);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.f8:
        setState(()=>_orthoMode=!_orthoMode);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.enter:
        if(_mode==_DesignerMode.addPolygon && _polygonDraft.length>=3) _finishPolygon();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
        _nudgeSelected(-1,0,large:shift);return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
        _nudgeSelected(1,0,large:shift);return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _nudgeSelected(0,1,large:shift);return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        _nudgeSelected(0,-1,large:shift);return KeyEventResult.handled;
      case LogicalKeyboardKey.keyQ:
        _rotateSelected(-15);return KeyEventResult.handled;
      case LogicalKeyboardKey.keyE:
        _rotateSelected(15);return KeyEventResult.handled;
      case LogicalKeyboardKey.add:
      case LogicalKeyboardKey.equal:
        _zoomAt(_canvasSize==null?ui.Offset.zero:ui.Offset(_canvasSize!.width/2,_canvasSize!.height/2),1.2);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.minus:
        _zoomAt(_canvasSize==null?ui.Offset.zero:ui.Offset(_canvasSize!.width/2,_canvasSize!.height/2),1/1.2);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.digit0:
      case LogicalKeyboardKey.numpad0:
        setState(() {_zoom=1;_panOffset=ui.Offset.zero;});
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  void _cancelActiveCommand() {
    setState(() {
      final before=_dragBeforeSpaces;
      if(before!=null) {
        _spaces=List<ParkingSpace>.of(before);
        _selectedSpaceId=_dragBeforeSelectedSpaceId;
        _selectedSpaceIds = Set<String>.of(_dragBeforeSelectedSpaceIds ?? const {});
      }
      _resetDrag();
      _polygonDraft=[];
      _mode=_DesignerMode.select;
      _spacePanHeld=false;
      _error=null;
      _notice='Commande annulée.';
    });
  }

  ParkingZone? get _activeZone {
    for (final zone in _zones) {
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

  bool _isSpaceValid(ParkingSpace candidate, {bool checkOverlap = true, Set<String> ignoredSpaceIds = const {}, Iterable<ParkingSpace>? againstSpaces}) {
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
      for (final item in _zones) {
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
        for (final other in againstSpaces ?? _spaces) {
          if (other.id == candidate.id || ignoredSpaceIds.contains(other.id)) continue;
          if (_polygonsOverlap(footprint, _spacePoints(other))) {
            _error = 'Cette place chevauche ${other.code}.';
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
      final world = _toWorld(details.localPosition,size);
      final snapped = _polygonDraft.isEmpty
          ? _snapPoint(world)
          : _constrainPoint(_polygonDraft.last,world);
      if (_polygonDraft.isNotEmpty) {
        final last = _polygonDraft.last;
        final distance = math.sqrt(
          math.pow(snapped.x - last.x, 2) +
              math.pow(snapped.y - last.y, 2),
        );
        final minimumSegmentM =
            _snapToGrid ? widget.layout.gridStepM * 0.5 : 0.02;
        if (distance < minimumSegmentM) return;
      }
      setState(() {
        _polygonDraft = [..._polygonDraft, snapped];
        _error = null;
        _notice = '${_polygonDraft.length} sommet(s). Termine le polygone après au moins trois points.';
      });
      return;
    }
    if (_mode == _DesignerMode.addRectangle) return;
    final hit = _hitSpace(_toWorld(details.localPosition, size));
    final additive = HardwareKeyboard.instance.isShiftPressed;
    setState(() {
      if (hit == null) {
        if (!additive) {
          _selectedSpaceIds = {};
          _selectedSpaceId = null;
        }
        _notice = 'Aucune place à cet endroit.';
      } else if (additive) {
        final next = Set<String>.of(_selectedSpaceIds);
        if (next.contains(hit.id)) {
          next.remove(hit.id);
        } else {
          next.add(hit.id);
        }
        _selectedSpaceIds = next;
        _selectedSpaceId = next.contains(hit.id)
            ? hit.id
            : (next.isEmpty ? null : next.first);
        _notice = next.isEmpty
            ? 'Sélection vide.'
            : '${next.length} place(s) sélectionnée(s).';
      } else {
        _selectedSpaceIds = {hit.id};
        _selectedSpaceId = hit.id;
        _notice = 'Place ${hit.code} sélectionnée.';
      }
      _error = null;
    });
  }

  void _onPanStart(DragStartDetails details) {
    final size = _canvasSize;
    if (size == null) return;
    final world = _toWorld(details.localPosition, size);
    final additive = HardwareKeyboard.instance.isShiftPressed;

    setState(() {
      _dragBeforeSpaces = List<ParkingSpace>.of(_spaces);
      _dragBeforeSelectedSpaceId = _selectedSpaceId;
      _dragBeforeSelectedSpaceIds = Set<String>.of(_selectedSpaceIds);
      _error = null;
      _notice = null;
      _dragStartWorld = world;
      _draftStart = null;
      _draftEnd = null;
      _dragOriginal = null;
      _dragOriginals = null;
      _dragCopy = null;
      _activeVertexIndex = null;
      _dragHorizontalAxis = null;
      _selectionWindowStartWorld = null;
      _selectionWindowEndWorld = null;
      _windowSelectionAdditive = false;

      if (_mode == _DesignerMode.hand || _spacePanHeld) {
        _dragKind = _DragKind.pan;
        return;
      }
      if (_mode == _DesignerMode.addPolygon) {
        _dragKind = _DragKind.none;
        return;
      }
      if (_mode == _DesignerMode.copy) {
        final hit = _hitSpace(world);
        if (hit == null) {
          _dragKind = _DragKind.none;
          return;
        }
        final duplicate = _duplicateSpace(hit);
        _selectedSpaceId = hit.id;
        _selectedSpaceIds = {hit.id};
        _dragOriginal = hit;
        _dragCopy = duplicate;
        _spaces = [..._spaces, duplicate];
        _dragKind = _DragKind.copy;
        return;
      }
      if (_mode == _DesignerMode.addRectangle) {
        if (_activeZone == null) {
          _error = 'Crée une zone avant d’ajouter des places.';
          return;
        }
        final start = _snapPoint(world);
        _dragStartWorld = start;
        _dragKind = _DragKind.create;
        _draftStart = start;
        _draftEnd = start;
        return;
      }

      final hit = _hitSpace(world);
      if (hit == null) {
        if (!additive) _selectedSpaceIds = {};
        _selectedSpaceId = null;
        _windowSelectionAdditive = additive;
        _selectionWindowStartWorld = world;
        _selectionWindowEndWorld = world;
        _dragKind = _DragKind.selectionWindow;
        return;
      }

      if (additive) {
        _selectedSpaceIds = {..._selectedSpaceIds, hit.id};
      } else if (!_selectedSpaceIds.contains(hit.id)) {
        _selectedSpaceIds = {hit.id};
      }
      _selectedSpaceId = hit.id;

      final selected = _spaces
          .where((space) => _selectedSpaceIds.contains(space.id))
          .toList(growable: false);
      if (selected.length > 1) {
        _dragOriginals = selected;
        _dragOriginal = hit;
        _dragKind = _DragKind.move;
        return;
      }

      _dragOriginal = hit;
      _dragOriginals = [hit];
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
    if (_dragKind == _DragKind.selectionWindow) {
      setState(() => _selectionWindowEndWorld = current);
      return;
    }
    setState(() {
      switch (_dragKind) {
        case _DragKind.create:
          _draftEnd = _snapPoint(current);
          break;
        case _DragKind.move:
          final originals = _dragOriginals ??
              (_dragOriginal == null ? const <ParkingSpace>[] : [_dragOriginal!]);
          if (originals.isNotEmpty) {
            final delta = _constrainDragDelta(
              ParkingPoint(x: current.x - start.x, y: current.y - start.y),
            );
            if (delta.x.abs() < 1e-9 && delta.y.abs() < 1e-9) break;
            final ids = originals.map((space) => space.id).toSet();
            final moved = {
              for (final original in originals)
                original.id: _moveSpace(original, delta.x, delta.y),
            };
            _spaces = [
              for (final space in _spaces) moved[space.id] ?? space,
            ];
            var valid = true;
            for (final candidate in moved.values) {
              if (!_isSpaceValid(candidate, ignoredSpaceIds: ids)) {
                valid = false;
              }
            }
            _error = valid
                ? null
                : 'Déplacement impossible : une place sortirait des limites ou de sa zone.';
          }
          break;
        case _DragKind.copy:
          final original = _dragCopy;
          if (original != null) {
            final delta = _constrainDragDelta(
              ParkingPoint(x: current.x - start.x, y: current.y - start.y),
            );
            _replaceSpace(_moveSpace(original, delta.x, delta.y));
          }
          break;
        case _DragKind.resize:
          final original = _dragOriginal;
          if (original != null) {
            final delta = _constrainDelta(
              ParkingPoint(x: current.x - start.x, y: current.y - start.y),
            );
            _replaceSpace(
              _resizeRectangle(
                original,
                start,
                ParkingPoint(x: start.x + delta.x, y: start.y + delta.y),
              ),
            );
          }
          break;
        case _DragKind.vertex:
          final original = _dragOriginal;
          final index = _activeVertexIndex;
          if (original != null && index != null) {
            final points = [...original.polygon!.points];
            final anchor = index > 0
                ? points[index - 1]
                : points[(index + 1) % points.length];
            points[index] = _orthoMode
                ? _constrainPoint(anchor, current)
                : _snapPoint(current);
            _replaceSpace(
              _copySpace(original, polygon: ParkingPolygon(points: points)),
            );
          }
          break;
        case _DragKind.none:
        case _DragKind.pan:
        case _DragKind.selectionWindow:
          break;
      }
    });
  }

  String _nextSpaceCode(ParkingZone zone, {Iterable<ParkingSpace>? existingSpaces}) {
    final prefixValue = '${zone.code}-';
    final prefix = prefixValue.length > 35
        ? prefixValue.substring(0, 35)
        : prefixValue;
    final existing = (existingSpaces ?? _spaces)
        .where((space) => space.parkingZoneId == zone.id)
        .map((space) => space.code.toLowerCase())
        .toSet();
    for (var number = 1; number <= 99999; number++) {
      final candidate = prefix + number.toString().padLeft(3, '0');
      if (!existing.contains(candidate.toLowerCase())) return candidate;
    }
    throw StateError('Impossible de générer un code de place disponible.');
  }

  String _nextSpaceId({Iterable<ParkingSpace>? existingSpaces}) {
    final timestamp=DateTime.now().microsecondsSinceEpoch;
    var candidate='space_$timestamp';
    var suffix=0;
    final occupied = existingSpaces ?? _spaces;
    while(occupied.any((space)=>space.id==candidate)) {
      suffix++;candidate='space_${timestamp}_$suffix';
    }
    return candidate;
  }

  ParkingSpace _duplicateSpace(ParkingSpace source, {List<ParkingSpace>? existingSpaces}) {
    final existing = existingSpaces ?? _spaces;
    final zone=_zones.firstWhere((item)=>item.id==source.parkingZoneId);
    final now=DateTime.now().toUtc();
    final order=existing.where((space)=>space.parkingZoneId==zone.id).fold<int>(
      -1,(current,space)=>current>space.sortOrder?current:space.sortOrder,
    )+1;
    return ParkingSpace(
      id:_nextSpaceId(existingSpaces: existing),companyId:source.companyId,parkingZoneId:source.parkingZoneId,
      code:_nextSpaceCode(zone, existingSpaces: existing),type:source.type,status:ParkingSpaceStatus.active,
      shape:source.shape,rectangle:source.rectangle,polygon:source.polygon,
      rowCode:source.rowCode,sortOrder:order,
      maxLengthMm:source.maxLengthMm,maxWidthMm:source.maxWidthMm,
      maxHeightMm:source.maxHeightMm,maxWeightKg:source.maxWeightKg,
      createdAt:now,updatedAt:now,
    );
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
      id: _nextSpaceId(),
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

  List<ParkingSpace> _selectedSpacesInOrder() {
    return _spaces
        .where((space) => _selectedSpaceIds.contains(space.id))
        .toList(growable: false);
  }

  Future<void> _showLinearArrayDialog() async {
    final sources = _selectedSpacesInOrder();
    if (sources.isEmpty) return;

    final countController = TextEditingController(text: '3');
    final spacingController = TextEditingController(
      text: (widget.layout.gridStepM * 4).toStringAsFixed(2),
    );
    final angleController = TextEditingController(text: '0');
    String? validationMessage;
    _LinearArraySettings? settings;
    try {
      settings = await showDialog<_LinearArraySettings>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, setDialogState) => ContentDialog(
            title: const Text('Réseau linéaire de places'),
            content: SizedBox(
              width: 390,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${sources.length} place(s) source — ${sources.length} × N nouvelles places'),
                  const SizedBox(height: 10),
                  const Text('Nombre de rangées de copies supplémentaires (1 à 100)'),
                  const SizedBox(height: 5),
                  TextBox(
                    controller: countController,
                    placeholder: '3',
                  ),
                  const SizedBox(height: 10),
                  const Text('Pas de translation entre deux copies du groupe (mètres)'),
                  const SizedBox(height: 5),
                  TextBox(
                    controller: spacingController,
                    placeholder: '2.50',
                  ),
                  const SizedBox(height: 10),
                  const Text('Angle du réseau (degrés, 0 = droite, 90 = haut)'),
                  const SizedBox(height: 5),
                  TextBox(
                    controller: angleController,
                    placeholder: '0',
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Le pas correspond au déplacement du groupe entre deux répétitions. ' 
                    'Les copies seront créées actives, avec de nouveaux codes. '
                    'Les affectations des véhicules ne sont jamais copiées.',
                    style: TextStyle(
                      color: widget.mutedColor,
                      fontSize: 11,
                    ),
                  ),
                  if (validationMessage != null) ...[
                    const SizedBox(height: 8),
                    InfoBar(
                      title: const Text('Paramètres invalides'),
                      content: Text(validationMessage!),
                      severity: InfoBarSeverity.warning,
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              Button(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('Annuler'),
              ),
              FilledButton(
                onPressed: () {
                  final count = int.tryParse(countController.text.trim());
                  final spacing = double.tryParse(
                    spacingController.text.trim().replaceAll(',', '.'),
                  );
                  final angle = double.tryParse(
                    angleController.text.trim().replaceAll(',', '.'),
                  );
                  if (count == null || count < 1 || count > 100 ||
                      spacing == null || !spacing.isFinite || spacing <= 0 ||
                      angle == null || !angle.isFinite ||
                      sources.length * count > 2000) {
                    setDialogState(() {
                      validationMessage =
                          'Utilise 1 à 100 copies, un espacement positif, un angle valide et 2 000 places générées au maximum.';
                    });
                    return;
                  }
                  Navigator.of(dialogContext).pop(
                    _LinearArraySettings(
                      copies: count,
                      spacingM: spacing,
                      angleDegrees: angle,
                    ),
                  );
                },
                child: const Text('Créer le réseau'),
              ),
            ],
          ),
        ),
      );
    } finally {
      countController.dispose();
      spacingController.dispose();
      angleController.dispose();
    }
    final arraySettings = settings;
    if (arraySettings == null || !mounted) return;

    final radians = arraySettings.angleDegrees * math.pi / 180;
    final deltaX = arraySettings.spacingM * math.cos(radians);
    final deltaY = arraySettings.spacingM * math.sin(radians);
    final stagedSpaces = List<ParkingSpace>.of(_spaces);
    final now = DateTime.now().toUtc();
    try {
      final candidates = buildParkingSpaceLinearArray(
        sourceSpaces: sources,
        copies: arraySettings.copies,
        deltaX: deltaX,
        deltaY: deltaY,
        updatedAt: now,
        cloneFactory: (source, copyIndex) {
          final clone = _duplicateSpace(
            source,
            existingSpaces: stagedSpaces,
          );
          stagedSpaces.add(clone);
          return clone;
        },
      );

      final validationPool = List<ParkingSpace>.of(_spaces);
      for (final candidate in candidates) {
        if (!_isSpaceValid(
          candidate,
          againstSpaces: validationPool,
        )) {
          final reason = _error ?? 'Géométrie invalide.';
          setState(() => _error =
              'Réseau annulé en totalité : ${candidate.code} — $reason');
          return;
        }
        validationPool.add(candidate);
      }

      final before = _captureSnapshot();
      final newIds = candidates.map((space) => space.id).toSet();
      setState(() {
        _spaces = [..._spaces, ...candidates];
        _selectedSpaceIds = newIds;
        _selectedSpaceId =
            candidates.isEmpty ? null : candidates.last.id;
        _mode = _DesignerMode.select;
        _error = null;
        _notice =
            'Réseau créé : ${candidates.length} nouvelles places, ${arraySettings.copies} copie(s) par source.';
      });
      _pushHistory(before);
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Réseau annulé : $error');
      }
    }
  }

  Future<void> _showSpaceArrangementDialog() async {
    final selected = _selectedSpacesInOrder();
    if (selected.length < 2) return;
    String operation = 'alignLeft';
    final distributeEnabled = selected.length >= 3;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => ContentDialog(
          title: const Text('Alignement et distribution'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('Choisis une opération géométrique :'),
                const SizedBox(height: 8),
                ComboBox<String>(
                  value: operation,
                  isExpanded: true,
                  items: const [
                    ComboBoxItem(
                      value: 'alignLeft',
                      child: Text('Aligner les bords gauches'),
                    ),
                    ComboBoxItem(
                      value: 'alignRight',
                      child: Text('Aligner les bords droits'),
                    ),
                    ComboBoxItem(
                      value: 'alignTop',
                      child: Text('Aligner les bords supérieurs'),
                    ),
                    ComboBoxItem(
                      value: 'alignBottom',
                      child: Text('Aligner les bords inférieurs'),
                    ),
                    ComboBoxItem(
                      value: 'centerX',
                      child: Text('Centrer sur le même axe X'),
                    ),
                    ComboBoxItem(
                      value: 'centerY',
                      child: Text('Centrer sur le même axe Y'),
                    ),
                    ComboBoxItem(
                      value: 'distributeH',
                      child: Text('Distribution horizontale — intervalles égaux'),
                    ),
                    ComboBoxItem(
                      value: 'distributeV',
                      child: Text('Distribution verticale — intervalles égaux'),
                    ),
                  ],
                  onChanged: (value) {
                    if (value != null) setDialogState(() => operation = value);
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  distributeEnabled
                      ? 'Les dimensions et rotations sont conservées.'
                      : 'La distribution nécessite au moins trois places.',
                  style: TextStyle(color: widget.mutedColor, fontSize: 11),
                ),
              ],
            ),
          ),
          actions: [
            Button(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: !distributeEnabled &&
                      (operation == 'distributeH' || operation == 'distributeV')
                  ? null
                  : () => Navigator.of(dialogContext).pop(operation),
              child: const Text('Appliquer'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    try {
      final now = DateTime.now().toUtc();
      final arranged = switch (chosen) {
        'alignLeft' => alignParkingSpaces(
            selected, ParkingSpaceAlignment.left, updatedAt: now),
        'alignRight' => alignParkingSpaces(
            selected, ParkingSpaceAlignment.right, updatedAt: now),
        'alignTop' => alignParkingSpaces(
            selected, ParkingSpaceAlignment.top, updatedAt: now),
        'alignBottom' => alignParkingSpaces(
            selected, ParkingSpaceAlignment.bottom, updatedAt: now),
        'centerX' => alignParkingSpaces(
            selected, ParkingSpaceAlignment.centerX, updatedAt: now),
        'centerY' => alignParkingSpaces(
            selected, ParkingSpaceAlignment.centerY, updatedAt: now),
        'distributeH' => distributeParkingSpaces(
            selected, ParkingSpaceDistributionAxis.horizontal, updatedAt: now),
        'distributeV' => distributeParkingSpaces(
            selected, ParkingSpaceDistributionAxis.vertical, updatedAt: now),
        _ => throw StateError('Unknown space arrangement operation.'),
      };

      final replacements = {
        for (final space in arranged) space.id: space,
      };
      final candidateSpaces = [
        for (final space in _spaces) replacements[space.id] ?? space,
      ];
      for (final candidate in arranged) {
        if (!_isSpaceValid(candidate, againstSpaces: candidateSpaces)) {
          final reason = _error ?? 'Géométrie invalide.';
          setState(() => _error =
              'Opération annulée en totalité : ${candidate.code} — $reason');
          return;
        }
      }
      final before = _captureSnapshot();
      setState(() {
        _spaces = candidateSpaces;
        _error = null;
        _notice = switch (chosen) {
          'distributeH' => '${arranged.length} places réparties horizontalement.',
          'distributeV' => '${arranged.length} places réparties verticalement.',
          _ => '${arranged.length} places alignées.',
        };
      });
      _pushHistory(before);
    } catch (error) {
      if (mounted) setState(() => _error = 'Alignement impossible : $error');
    }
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
        id: _nextSpaceId(),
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

    final historyBefore = _captureSnapshot();
    setState(() {
      _spaces = [..._spaces, candidate];
      _selectedSpaceId = candidate.id;
      _selectedSpaceIds = {candidate.id};
    });
    if (!_isSpaceValid(candidate)) {
      setState(() {
        _spaces = _spaces.where((space) => space.id != candidate.id).toList();
        _selectedSpaceId = null;
        _selectedSpaceIds = {};
      });
      return;
    }
    _pushHistory(historyBefore);
    setState(() {
      _polygonDraft = [];
      _mode = _DesignerMode.select;
      _notice = 'Place polygonale ${candidate.code} créée.';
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
    _dragOriginals = null;
    _dragCopy = null;
    _activeVertexIndex = null;
    _dragBeforeSpaces = null;
    _dragBeforeSelectedSpaceId = null;
    _dragBeforeSelectedSpaceIds = null;
    _selectionWindowStartWorld = null;
    _selectionWindowEndWorld = null;
    _windowSelectionAdditive = false;
    _dragHorizontalAxis = null;
  }

  void _onPanEnd(DragEndDetails details) {
    final original = _dragOriginal;
    final kind = _dragKind;
    if (kind == _DragKind.selectionWindow) {
      final first = _selectionWindowStartWorld;
      final second = _selectionWindowEndWorld;
      if (first != null && second != null &&
          (first.x - second.x).abs() > 0.02 &&
          (first.y - second.y).abs() > 0.02) {
        final footprints = <String, List<ParkingPoint>>{
          for (final space in _spaces) space.id: _spacePoints(space),
        };
        final matches = selectParkingSpacesByWindow(
          footprints: footprints,
          first: first,
          second: second,
          crossing: second.x < first.x,
        );
        setState(() {
          _selectedSpaceIds = _windowSelectionAdditive
              ? {..._selectedSpaceIds, ...matches}
              : matches;
          if (_selectedSpaceId == null ||
              !_selectedSpaceIds.contains(_selectedSpaceId)) {
            _selectedSpaceId =
                _selectedSpaceIds.isEmpty ? null : _selectedSpaceIds.first;
          }
          _notice = '${_selectedSpaceIds.length} place(s) sélectionnée(s).';
          _resetDrag();
        });
      } else {
        setState(_resetDrag);
      }
      return;
    }
    if (kind == _DragKind.pan || kind == _DragKind.none) {
      setState(_resetDrag);
      return;
    }
    if(kind==_DragKind.create) {
      final zone=_activeZone,first=_draftStart,second=_draftEnd;
      if(zone!=null&&first!=null&&second!=null) {
        final width=(first.x-second.x).abs(),length=(first.y-second.y).abs();
        if(width<0.5||length<0.8) {
          setState(() {_error='Trace une place d’au moins 0,50 × 0,80 m.';_resetDrag();});
          return;
        }
        final candidate=_createRectangle(zone,first,second);
        setState(() {
          _spaces = [..._spaces, candidate];
          _selectedSpaceId = candidate.id;
          _selectedSpaceIds = {candidate.id};
        });
        if (!_isSpaceValid(candidate)) {
          setState(() {
            _spaces = List<ParkingSpace>.of(_dragBeforeSpaces ?? widget.spaces);
            _selectedSpaceId = _dragBeforeSelectedSpaceId;
            _selectedSpaceIds = Set<String>.of(
              _dragBeforeSelectedSpaceIds ?? const {},
            );
            _resetDrag();
          });
          return;
        }
        _commitDragHistory();
        setState(() {
          _notice='Place ${candidate.code} créée. Tu peux la déplacer ou la redimensionner.';
          _mode=_DesignerMode.select;_resetDrag();
        });
        return;
      }
    }
    if(kind==_DragKind.copy) {
      final copy=_dragCopy;
      ParkingSpace? edited;
      if(copy!=null) {
        for(final space in _spaces) {if(space.id==copy.id) {edited=space;break;}}
      }
      if(edited==null||!_isSpaceValid(edited)) {
        setState(() {
          if(copy!=null) _spaces=_spaces.where((space)=>space.id!=copy.id).toList();
          _selectedSpaceId=original?.id;
          _selectedSpaceIds = original == null ? {} : {original.id};
          _error='Copie refusée : déplace-la sans chevaucher une autre place.';
          _resetDrag();
        });
        return;
      }
      _commitDragHistory();
      setState(() {
        _selectedSpaceId=edited!.id;
        _selectedSpaceIds = {edited.id};
        _notice='Copie ${edited.code} créée. Le mode copie reste actif.';
        _resetDrag();
      });
      return;
    }
    if (kind == _DragKind.move && _dragOriginals != null &&
        _dragOriginals!.length > 1) {
      final originals = _dragOriginals!;
      final ids = originals.map((space) => space.id).toSet();
      final edited = _spaces.where((space) => ids.contains(space.id)).toList();
      final valid = edited.length == originals.length &&
          edited.every(
            (space) => _isSpaceValid(space, ignoredSpaceIds: ids),
          );
      if (!valid) {
        setState(() {
          _spaces = List<ParkingSpace>.of(_dragBeforeSpaces ?? _spaces);
          _selectedSpaceIds = Set<String>.of(
            _dragBeforeSelectedSpaceIds ?? const {},
          );
          _selectedSpaceId = _dragBeforeSelectedSpaceId;
          _error = 'Déplacement du groupe refusé : au moins une place sortirait de ses limites ou de sa zone.';
          _resetDrag();
        });
        return;
      }
      _commitDragHistory();
      setState(() {
        _notice = '${edited.length} places déplacées ensemble.';
        _resetDrag();
      });
      return;
    }
    if(original!=null&&(kind==_DragKind.move||kind==_DragKind.resize||kind==_DragKind.vertex)) {
      final edited=_spaces.firstWhere((space)=>space.id==original.id);
      if(!_isSpaceValid(edited)) {
        setState(() {
          _replaceSpace(original);_selectedSpaceId=original.id;
          _selectedSpaceIds = {original.id};
          _notice='Modification annulée : géométrie invalide.';_resetDrag();
        });
        return;
      }
      _commitDragHistory();
      setState(() {_notice='Place ${edited.code} modifiée.';_resetDrag();});
      return;
    }
    setState(_resetDrag);
  }

  void _onPanCancel() {
    setState(() {
      final before=_dragBeforeSpaces;
      if(before!=null) {
        _spaces=List<ParkingSpace>.of(before);
        _selectedSpaceId=_dragBeforeSelectedSpaceId;
        _selectedSpaceIds = Set<String>.of(_dragBeforeSelectedSpaceIds ?? const {});
      } else if(_dragOriginal!=null) {
        _replaceSpace(_dragOriginal!);
      }
      _resetDrag();
    });
  }

  bool _hasChanges() {
    if (!_sameZones(_zones, widget.zones)) return true;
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
      final codeKey = '${space.parkingZoneId}:${space.code.toLowerCase()}';
      if (!codes.add(codeKey)) {
        setState(() => _error =
            'Le code ${space.code} est utilisé deux fois dans cette zone.');
        return;
      }
    }
    for (final zone in _zones) {
      try {
        validateParkingZoneBoundary(zone: zone, layout: widget.layout, spaces: _spaces);
      } catch (error) {
        setState(() => _error = 'Zone ${zone.code} invalide : $error');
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
    Navigator.of(context).pop(ParkingSpaceDesignerResult(
      zones: List<ParkingZone>.unmodifiable(_zones),
      spaces: List<ParkingSpace>.unmodifiable(_spaces),
    ));
  }

  Future<void> _editActiveZoneBoundary() async {
    final zone = _activeZone;
    if (zone == null) return;
    final edited = await showDialog<ParkingZone>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => ParkingZoneBoundaryEditorDialog(
        layout: widget.layout,
        zone: zone,
        zones: List<ParkingZone>.unmodifiable(_zones),
        spaces: List<ParkingSpace>.unmodifiable(_spaces),
        backgroundImage: _backgroundImage,
        backgroundPixelWidth: widget.backgroundPixelWidth,
        backgroundPixelHeight: widget.backgroundPixelHeight,
        primaryColor: widget.primaryColor,
        backgroundColor: widget.backgroundColor,
        borderColor: widget.borderColor,
        textColor: widget.textColor,
        mutedColor: widget.mutedColor,
      ),
    );
    if (edited == null || !mounted) return;
    final before = _captureSnapshot();
    final index = _zones.indexWhere((item) => item.id == edited.id);
    if (index < 0) return;
    setState(() {
      _zones = List<ParkingZone>.of(_zones)..[index] = edited;
      _error = null;
      _notice = 'Contour de la zone ${edited.code} modifié.';
    });
    _pushHistory(before);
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
          onPressed: _zoom <= 0.5 ? null : () => _zoomAt(
            _canvasSize==null?ui.Offset.zero:ui.Offset(_canvasSize!.width/2,_canvasSize!.height/2),1/1.25,
          ),
          child: const Text('−'),
        ),
        Text(
          '${(_zoom * 100).round()} %',
          style: TextStyle(color: widget.mutedColor, fontSize: 11),
        ),
        Button(
          onPressed: _zoom >= 8 ? null : () => _zoomAt(
            _canvasSize==null?ui.Offset.zero:ui.Offset(_canvasSize!.width/2,_canvasSize!.height/2),1.25,
          ),
          child: const Text('+'),
        ),
        Button(
          onPressed: _zoom==1&&_panOffset==ui.Offset.zero?null:()=>setState(() {_zoom=1;_panOffset=ui.Offset.zero;}),
          child: const Text('Recentrer (0)'),
        ),
        Button(onPressed:_undoStack.isEmpty?null:_undo,child:const Text('Annuler Ctrl+Z')),
        Button(onPressed:_redoStack.isEmpty?null:_redo,child:const Text('Rétablir Ctrl+Y')),
        Button(onPressed:()=>setState(()=>_snapToGrid=!_snapToGrid),
          child:Text('Snap F9 ${_snapToGrid?"ON":"OFF"}')),
        Button(onPressed:()=>setState(()=>_orthoMode=!_orthoMode),
          child:Text('Ortho F8 ${_orthoMode?"ON":"OFF"}')),
        Button(onPressed:()=>setState(()=>_showGrid=!_showGrid),
          child:Text('Grille F7 ${_showGrid?"ON":"OFF"}')),
        Button(onPressed:()=>_setMode(_DesignerMode.copy,'Copie continue : fais glisser une place pour créer une copie.'),
          child:const Text('Copie continue Ctrl+D')),
        Button(
          onPressed: _selectedSpaceIds.isEmpty ? null : _showLinearArrayDialog,
          child: const Text('Réseau places Ctrl+Maj+D'),
        ),
        Button(
          onPressed: _selectedSpaceIds.length < 2
              ? null
              : _showSpaceArrangementDialog,
          child: const Text('Aligner / distribuer Ctrl+Maj+A'),
        ),
        Button(
          onPressed: _selectedSpaceIds.isEmpty
              ? null
              : () => _transformSelectedGroup(
                    operation: 'Rotation +90°',
                    rotationDegrees: 90,
                  ),
          child: const Text('Rotation +90°'),
        ),
        Button(
          onPressed: _selectedSpaceIds.isEmpty
              ? null
              : () => _transformSelectedGroup(
                    operation: 'Rotation −90°',
                    rotationDegrees: -90,
                  ),
          child: const Text('Rotation −90°'),
        ),
        Button(
          onPressed: _selectedSpaceIds.isEmpty
              ? null
              : () => _transformSelectedGroup(
                    operation: 'Miroir gauche / droite',
                    mirrorAxis: ParkingSpaceMirrorAxis.vertical,
                  ),
          child: const Text('Miroir G/D'),
        ),
        Button(
          onPressed: _selectedSpaceIds.isEmpty
              ? null
              : () => _transformSelectedGroup(
                    operation: 'Miroir haut / bas',
                    mirrorAxis: ParkingSpaceMirrorAxis.horizontal,
                  ),
          child: const Text('Miroir H/B'),
        ),
        FilledButton(
          onPressed: _zones.isEmpty
              ? null
              : () => _setMode(
                    _mode==_DesignerMode.addRectangle?_DesignerMode.select:_DesignerMode.addRectangle,
                    'Rectangle : fais glisser pour tracer une place (R).',
                  ),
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
          onPressed: _zones.isEmpty || _mode == _DesignerMode.addPolygon
              ? null
              : () => _setMode(_DesignerMode.addPolygon,
                    'Polygone : clique pour placer les sommets (P), Entrée pour terminer.'),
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
        if (_zones.isNotEmpty)
          SizedBox(
            width: compact ? 170 : 210,
            child: ComboBox<String>(
              value: _activeZoneId,
              isExpanded: true,
              placeholder: const Text('Zone cible'),
              items: [
                for (final zone in _zones)
                  ComboBoxItem(
                    value: zone.id,
                    child: Text('${zone.name} (${zone.code})'),
                  ),
              ],
              onChanged: (value) => setState(() {
                _activeZoneId = value;
                _error = null;
              }),
            ),
          ),
        Button(
          onPressed: _activeZone == null ? null : _editActiveZoneBoundary,
          child: const Text('Modifier contour de zone'),
        ),
        Text(
          '${_spaces.length} places',
          style: TextStyle(
            color: widget.mutedColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        Text(
          'Maj+clic / fenêtre • Ctrl+A Tout sélectionner',
          style: TextStyle(color: widget.mutedColor, fontSize: 10),
        ),
        Text(
          '${_selectedSpaceIds.length} sélectionnée(s)',
          style: TextStyle(
            color: widget.primaryColor,
            fontWeight: FontWeight.w600,
          ),
        ),
        Button(
          onPressed: _selectedSpaceIds.isEmpty
              ? null
              : () => setState(() {
                    _selectedSpaceIds = {};
                    _selectedSpaceId = null;
                  }),
          child: const Text('Désélectionner'),
        ),
      ],
    );
  }

  Widget _buildInspector() {
    if (_selectedSpaceIds.length > 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${_selectedSpaceIds.length} PLACES SÉLECTIONNÉES',
            style: TextStyle(
              color: widget.textColor,
              fontWeight: FontWeight.w800,
              letterSpacing: .4,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Glisse une place sélectionnée pour déplacer tout le groupe. '
            'Les positions relatives sont conservées.',
            style: TextStyle(color: widget.mutedColor, fontSize: 12),
          ),
          const SizedBox(height: 6),
          Text(
            'Maj + clic : ajouter ou retirer une place. '
            'Fenêtre gauche → droite : sélection complète. '
            'Droite → gauche : sélection par croisement.',
            style: TextStyle(color: widget.mutedColor, fontSize: 11),
          ),
        ],
      );
    }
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
          'PLACE ${selected.code}',
          style: TextStyle(
            color: widget.textColor,
            fontWeight: FontWeight.w800,
            letterSpacing: .4,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          '${selected.type.name} • ${selected.status.name}',
          style: TextStyle(color: widget.mutedColor, fontSize: 11),
        ),
        const SizedBox(height: 4),
        Text(
          'Emprise : ${(maxX - minX).toStringAsFixed(2)} × ${(maxY - minY).toStringAsFixed(2)} m',
          style: TextStyle(color: widget.textColor, fontSize: 12),
        ),
        const SizedBox(height: 5),
        Text(
          selected.shape == ParkingSpaceShape.polygon
              ? '${points.length} sommets — glisse un sommet pour le déplacer.'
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

    return Focus(
      autofocus:true,
      onKeyEvent:_handleKeyEvent,
      child:ContentDialog(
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
                        return Listener(
                          onPointerSignal:(signal) {
                            if(signal is PointerScrollEvent) {
                              _zoomAt(signal.localPosition,signal.scrollDelta.dy<0?1.1:1/1.1);
                            }
                          },
                          child:GestureDetector(
                            behavior:HitTestBehavior.opaque,
                            onTapUp:_onTapUp,onPanStart:_onPanStart,
                            onPanUpdate:_onPanUpdate,onPanEnd:_onPanEnd,
                            onPanCancel:_onPanCancel,
                            child:CustomPaint(
                            size: size,
                            painter: _ParkingSpaceDesignerPainter(
                              layout: widget.layout,
                              zones: _zones,
                              spaces: _spaces,
                              selectedSpaceId: _selectedSpaceId,
                              selectedSpaceIds: _selectedSpaceIds,
                              selectionWindowStart: _selectionWindowStartWorld,
                              selectionWindowEnd: _selectionWindowEndWorld,
                              selectionWindowCrossing:
                                  (_selectionWindowEndWorld?.x ?? 0) <
                                      (_selectionWindowStartWorld?.x ?? 0),
                              draftStart: _draftStart,
                              draftEnd: _draftEnd,
                              polygonDraft: _polygonDraft,
                              showGrid:_showGrid,
                              zoom:_zoom,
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
          child: const Text('Enregistrer les modifications'),
        ),
      ],
      ),
    );
  }
}

class _LinearArraySettings {
  final int copies;
  final double spacingM;
  final double angleDegrees;

  const _LinearArraySettings({
    required this.copies,
    required this.spacingM,
    required this.angleDegrees,
  });
}

class _ParkingDesignerSnapshot {
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  final String? selectedSpaceId;
  final Set<String> selectedSpaceIds;

  const _ParkingDesignerSnapshot({
    required this.zones,
    required this.spaces,
    required this.selectedSpaceId,
    required this.selectedSpaceIds,
  });
}

class _ParkingSpaceDesignerPainter extends CustomPainter {
  final ParkingLayout layout;
  final List<ParkingZone> zones;
  final List<ParkingSpace> spaces;
  final String? selectedSpaceId;
  final Set<String> selectedSpaceIds;
  final ParkingPoint? selectionWindowStart;
  final ParkingPoint? selectionWindowEnd;
  final bool selectionWindowCrossing;
  final ParkingPoint? draftStart;
  final ParkingPoint? draftEnd;
  final List<ParkingPoint> polygonDraft;
  final bool showGrid;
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
    required this.selectedSpaceIds,
    required this.selectionWindowStart,
    required this.selectionWindowEnd,
    required this.selectionWindowCrossing,
    required this.draftStart,
    required this.draftEnd,
    required this.polygonDraft,
    required this.showGrid,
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

    if(showGrid) {
      final gridStep=math.max(layout.gridStepM,math.max(layout.widthM,layout.heightM)/80).toDouble();
      final gridPaint=ui.Paint()..color=borderColor.withValues(alpha:.22)..strokeWidth=.7;
      for(var x=gridStep;x<layout.widthM;x+=gridStep) {
        final a=_screen(ParkingPoint(x:x,y:0),size,scale);
        final b=_screen(ParkingPoint(x:x,y:layout.heightM),size,scale);
        canvas.drawLine(a,b,gridPaint);
      }
      for(var y=gridStep;y<layout.heightM;y+=gridStep) {
        final a=_screen(ParkingPoint(x:0,y:y),size,scale);
        final b=_screen(ParkingPoint(x:layout.widthM,y:y),size,scale);
        canvas.drawLine(a,b,gridPaint);
      }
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
      final selected = selectedSpaceIds.contains(space.id);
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

      if (space.id == selectedSpaceId) {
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

    final windowStart = selectionWindowStart;
    final windowEnd = selectionWindowEnd;
    if (windowStart != null && windowEnd != null) {
      final first = _screen(windowStart, size, scale);
      final second = _screen(windowEnd, size, scale);
      final marquee = ui.Rect.fromPoints(first, second);
      final color = selectionWindowCrossing
          ? const Color(0xFFE0A13A)
          : primaryColor;
      canvas.drawRect(
        marquee,
        ui.Paint()
          ..color = color.withValues(alpha: .12)
          ..style = ui.PaintingStyle.fill,
      );
      canvas.drawRect(
        marquee,
        ui.Paint()
          ..color = color
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.2,
      );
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
      oldDelegate.selectedSpaceIds != selectedSpaceIds ||
      oldDelegate.selectionWindowStart != selectionWindowStart ||
      oldDelegate.selectionWindowEnd != selectionWindowEnd ||
      oldDelegate.selectionWindowCrossing != selectionWindowCrossing ||
      oldDelegate.draftStart != draftStart ||
      oldDelegate.draftEnd != draftEnd ||
      oldDelegate.polygonDraft != polygonDraft ||
      oldDelegate.showGrid != showGrid ||
      oldDelegate.zoom != zoom ||
      oldDelegate.panOffset != panOffset ||
      oldDelegate.backgroundImage != backgroundImage ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.backgroundColor != backgroundColor;
}

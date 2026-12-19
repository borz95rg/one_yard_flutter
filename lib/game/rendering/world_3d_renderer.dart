import 'dart:math' as math;
import 'dart:ui';

import '../camera/camera3d_state.dart';
import '../isometric_grid.dart';

class World3DBuilding {
  const World3DBuilding({
    required this.column,
    required this.row,
    required this.kind,
    required this.name,
    this.active = true,
  });

  final int column;
  final int row;
  final int kind;
  final String? name;
  final bool active;
}

class World3DPerson {
  const World3DPerson(this.column, this.row, this.color);

  final double column;
  final double row;
  final Color color;
}

class World3DVehicle {
  const World3DVehicle({
    required this.column,
    required this.row,
    required this.heading,
    required this.color,
    this.isBus = false,
    this.stopped = false,
  });

  final double column;
  final double row;
  final double heading;
  final Color color;
  final bool isBus;
  final bool stopped;
}

class World3DRenderer {
  World3DRenderer(this.camera);

  final Camera3DState camera;
  late final Camera3DProjection _projection = Camera3DProjection(camera);
  double _nightFactor = 0;
  int _seasonIndex = 0;
  String _weather = 'Ясно';
  double _weatherTimer = 0;
  bool _holidayActive = false;
  double _holidayPhase = 0;

  static const _districtColors = [
    Color(0x1b47bfff),
    Color(0x1bf5be27),
    Color(0x1bf68423),
    Color(0x1b42be62),
  ];

  void render(
    Canvas canvas, {
    required double timeOfDay,
    required int seasonIndex,
    required String weather,
    required double weatherTimer,
    required bool holidayActive,
    required double holidayPhase,
    required int columns,
    required int rows,
    required List<World3DBuilding> buildings,
    required List<World3DPerson> people,
    required List<World3DVehicle> vehicles,
    required int Function(int column, int row) terrainAt,
    required int Function(int column, int row) elevationAt,
    required int Function(int column, int row) districtAt,
    required bool Function(int column, int row) riverAt,
    required int Function(int column, int row) roadAxesAt,
    GridCell? previewCell,
    GridCell? highlightedCell,
  }) {
    final solar = math.sin((timeOfDay - .25) * math.pi * 2).clamp(0, 1);
    _nightFactor = math.pow(1 - solar, 1.7).toDouble();
    _seasonIndex = seasonIndex.clamp(0, 3);
    _weather = weather;
    _weatherTimer = weatherTimer;
    _holidayActive = holidayActive;
    _holidayPhase = holidayPhase.clamp(0, 1).toDouble();
    final centerColumn = (columns ~/ 2).toDouble();
    final centerRow = (rows ~/ 2).toDouble();
    final tilePaint = Paint()..style = PaintingStyle.fill;

    final cells = <_Cell>[];
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final ground = elevationAt(column, row) * .16;
        final center = _project(
            column.toDouble(), row.toDouble(), ground, centerColumn, centerRow);
        cells.add(_Cell(column, row, ground, center.depth));
      }
    }
    cells.sort((a, b) => a.depth.compareTo(b.depth));

    for (final cell in cells) {
      final base = _terrainColor(
        terrainAt(cell.column, cell.row),
        riverAt(cell.column, cell.row),
        cell.column,
        cell.row,
      );
      final polygon = _tilePath(cell.column.toDouble(), cell.row.toDouble(),
          cell.height, centerColumn, centerRow);
      canvas.drawPath(polygon, tilePaint..color = base);

      final district = districtAt(cell.column, cell.row);
      if (district >= 0 && district < _districtColors.length) {
        canvas.drawPath(
            polygon,
            Paint()
              ..color = _shade(_districtColors[district])
              ..style = PaintingStyle.fill);
      }
      if (_weather == 'Туман') {
        canvas.drawPath(
          polygon,
          Paint()..color = const Color(0x1cdae1df),
        );
      }

      _drawRaisedEdges(
          canvas, cell, columns, rows, elevationAt, centerColumn, centerRow);
      canvas.drawPath(
        polygon,
        Paint()
          ..color = const Color(0x183c553f)
          ..style = PaintingStyle.stroke
          ..strokeWidth = .65,
      );
    }

    for (final cell in cells) {
      final axes = roadAxesAt(cell.column, cell.row);
      if (axes == 0) continue;
      final h = cell.height + .008;
      if (axes & 1 != 0) {
        _drawRoadStrip(canvas, cell.column, cell.row, h,
            alongX: true, centerColumn: centerColumn, centerRow: centerRow);
      }
      if (axes & 2 != 0) {
        _drawRoadStrip(canvas, cell.column, cell.row, h,
            alongX: false, centerColumn: centerColumn, centerRow: centerRow);
      }
    }

    final drawables = <_Drawable>[];
    for (final building in buildings) {
      final baseHeight = elevationAt(building.column, building.row) * .16;
      drawables.add(_Drawable(
        _project(building.column.toDouble(), building.row.toDouble(),
                baseHeight + .5, centerColumn, centerRow)
            .depth,
        (canvas) => _drawBuilding(
          canvas,
          building,
          baseHeight,
          centerColumn,
          centerRow,
        ),
      ));
    }

    for (final cell in cells) {
      if (!_hasTree(cell.column, cell.row, roadAxesAt, buildings)) continue;
      drawables.add(_Drawable(
        _project(cell.column.toDouble(), cell.row.toDouble(), cell.height,
                centerColumn, centerRow)
            .depth,
        (canvas) => _drawTree(canvas, cell.column.toDouble(),
            cell.row.toDouble(), cell.height, centerColumn, centerRow),
      ));
    }

    for (final person in people) {
      drawables.add(_Drawable(
        _project(person.column, person.row, 0, centerColumn, centerRow).depth,
        (canvas) => _drawPerson(
          canvas,
          person,
          centerColumn,
          centerRow,
        ),
      ));
    }
    for (final vehicle in vehicles) {
      final column = vehicle.column.round().clamp(0, columns - 1);
      final row = vehicle.row.round().clamp(0, rows - 1);
      final base = elevationAt(column, row) * .16;
      drawables.add(_Drawable(
        _project(vehicle.column, vehicle.row, base + .08, centerColumn,
                centerRow)
            .depth,
        (canvas) => _drawVehicle(
          canvas,
          vehicle,
          base,
          centerColumn,
          centerRow,
        ),
      ));
    }
    drawables.sort((a, b) => a.depth.compareTo(b.depth));
    for (final drawable in drawables) {
      drawable.draw(canvas);
    }

    _drawWeather(canvas, columns, rows, centerColumn, centerRow);
    if (_holidayActive) {
      _drawFestivalEffects(canvas, centerColumn, centerRow);
    }

    if (highlightedCell != null) {
      _drawCellOutline(canvas, highlightedCell, centerColumn, centerRow,
          const Color(0xff65dbff), 2.3);
    }
    if (previewCell != null) {
      _drawCellOutline(canvas, previewCell, centerColumn, centerRow,
          const Color(0xffffd259), 2.4);
    }
  }

  ProjectedWorldPoint _project(double column, double row, double height,
          double centerColumn, double centerRow) =>
      _projection.project(column, row, height,
          centerColumn: centerColumn, centerRow: centerRow);

  Path _tilePath(double column, double row, double height, double centerColumn,
          double centerRow) =>
      _polygon([
        (column - .5, row - .5, height),
        (column + .5, row - .5, height),
        (column + .5, row + .5, height),
        (column - .5, row + .5, height),
      ], centerColumn, centerRow);

  Path _polygon(List<(double, double, double)> points, double centerColumn,
      double centerRow) {
    final projected = points
        .map((point) =>
            _project(point.$1, point.$2, point.$3, centerColumn, centerRow))
        .toList(growable: false);
    final path = Path()..moveTo(projected.first.x, projected.first.y);
    for (final point in projected.skip(1)) {
      path.lineTo(point.x, point.y);
    }
    return path..close();
  }

  void _drawRaisedEdges(
    Canvas canvas,
    _Cell cell,
    int columns,
    int rows,
    int Function(int column, int row) elevationAt,
    double centerColumn,
    double centerRow,
  ) {
    final yaw = camera.yaw;
    final faces = <(bool, double, double, double, double, double)>[
      (
        math.cos(yaw) > 0,
        cell.column - .5,
        cell.row - .5,
        cell.column + .5,
        cell.row - .5,
        _neighborHeight(cell, 0, -1, elevationAt)
      ),
      (
        math.sin(yaw) < 0,
        cell.column + .5,
        cell.row - .5,
        cell.column + .5,
        cell.row + .5,
        _neighborHeight(cell, 1, 0, elevationAt)
      ),
      (
        math.cos(yaw) < 0,
        cell.column + .5,
        cell.row + .5,
        cell.column - .5,
        cell.row + .5,
        _neighborHeight(cell, 0, 1, elevationAt)
      ),
      (
        math.sin(yaw) > 0,
        cell.column - .5,
        cell.row + .5,
        cell.column - .5,
        cell.row - .5,
        _neighborHeight(cell, -1, 0, elevationAt)
      ),
    ];
    for (final face in faces) {
      if (!face.$1 || face.$6 >= cell.height) continue;
      final lower = face.$6;
      final path = _polygon([
        (face.$2, face.$3, cell.height),
        (face.$4, face.$5, cell.height),
        (face.$4, face.$5, lower),
        (face.$2, face.$3, lower),
      ], centerColumn, centerRow);
      canvas.drawPath(path, Paint()..color = _shade(const Color(0xff71634c)));
    }
  }

  double _neighborHeight(_Cell cell, int dc, int dr,
      int Function(int column, int row) elevationAt) {
    final column = cell.column + dc, row = cell.row + dr;
    if (column < 0 || row < 0) return 0;
    // The caller bounds these callbacks through the city's edge defaults.
    return elevationAt(column, row) * .16;
  }

  void _drawRoadStrip(Canvas canvas, int column, int row, double height,
      {required bool alongX,
      required double centerColumn,
      required double centerRow}) {
    const halfWidth = .15;
    final points = alongX
        ? [
            (column - .5, row - halfWidth, height),
            (column + .5, row - halfWidth, height),
            (column + .5, row + halfWidth, height),
            (column - .5, row + halfWidth, height),
          ]
        : [
            (column - halfWidth, row - .5, height),
            (column + halfWidth, row - .5, height),
            (column + halfWidth, row + .5, height),
            (column - halfWidth, row + .5, height),
          ];
    final path = _polygon(points, centerColumn, centerRow);
    canvas.drawPath(path, Paint()..color = _shade(const Color(0xff5a6062)));
    canvas.drawPath(
      path,
      Paint()
        ..color = _shade(const Color(0xffbfc0b8))
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3,
    );
    if ((column + row) % 2 == 0) {
      final center = _project(column.toDouble(), row.toDouble(), height + .002,
          centerColumn, centerRow);
      final end = _project(
          alongX ? column + .24 : column.toDouble(),
          alongX ? row.toDouble() : row + .24,
          height + .002,
          centerColumn,
          centerRow);
      final start = _project(
          alongX ? column - .24 : column.toDouble(),
          alongX ? row.toDouble() : row - .24,
          height + .002,
          centerColumn,
          centerRow);
      canvas.drawLine(
          Offset(start.x, start.y),
          Offset(end.x, end.y),
          Paint()
            ..color = _shade(const Color(0xffe5dcae), emissive: true)
            ..strokeWidth = .8);
      canvas.drawCircle(Offset(center.x, center.y), .9,
          Paint()..color = _shade(const Color(0xffe5dcae), emissive: true));
    }
  }

  void _drawBuilding(Canvas canvas, World3DBuilding building, double base,
      double centerColumn, double centerRow) {
    final width = building.kind == 7 ? .84 : .66;
    final depth = building.kind == 7 ? .84 : .66;
    final height = _buildingHeight(building);
    final x0 = building.column - width / 2;
    final x1 = building.column + width / 2;
    final y0 = building.row - depth / 2;
    final y1 = building.row + depth / 2;
    final top = base + height;
    final color = _buildingColor(building);
    final sunlit = _shade(Color.lerp(color, const Color(0xffffe5b0), .22)!);
    final shaded = _shade(Color.lerp(color, const Color(0xff182329), .42)!);
    final faces = <_Face>[];
    final yaw = camera.yaw;

    void addFace(List<(double, double, double)> vertices, Color paint) {
      final projected = vertices
          .map((v) => _project(v.$1, v.$2, v.$3, centerColumn, centerRow))
          .toList(growable: false);
      final path = Path()..moveTo(projected.first.x, projected.first.y);
      for (final point in projected.skip(1)) {
        path.lineTo(point.x, point.y);
      }
      path.close();
      faces.add(_Face(
        projected.map((point) => point.depth).reduce((a, b) => a + b) /
            projected.length,
        path,
        paint,
      ));
    }

    if (math.cos(yaw) > 0) {
      addFace([(x0, y0, base), (x1, y0, base), (x1, y0, top), (x0, y0, top)],
          sunlit);
    }
    if (math.sin(yaw) < 0) {
      addFace([(x1, y0, base), (x1, y1, base), (x1, y1, top), (x1, y0, top)],
          shaded);
    }
    if (math.cos(yaw) < 0) {
      addFace([(x1, y1, base), (x0, y1, base), (x0, y1, top), (x1, y1, top)],
          shaded);
    }
    if (math.sin(yaw) > 0) {
      addFace([(x0, y1, base), (x0, y0, base), (x0, y0, top), (x0, y1, top)],
          sunlit);
    }
    faces.sort((a, b) => a.depth.compareTo(b.depth));

    final shadow = _polygon([
      (x0 + .08, y0 + .02, base + .003),
      (x1 + .28, y0 + .02, base + .003),
      (x1 + .28, y1 + .25, base + .003),
      (x0 + .08, y1 + .25, base + .003),
    ], centerColumn, centerRow);
    canvas.drawPath(
        shadow,
        Paint()
          ..color = Color(0x30202020)
              .withValues(alpha: (0x30 / 255) * (1 - _nightFactor * .65)));
    for (final face in faces) {
      canvas.drawPath(face.path, Paint()..color = face.color);
      canvas.drawPath(
          face.path,
          Paint()
            ..color = _shade(const Color(0x88453932))
            ..style = PaintingStyle.stroke
            ..strokeWidth = .75);
    }

    if (building.kind != 1 && building.kind != 7) {
      _drawWindows(
          canvas, building, x0, x1, y0, y1, base, top, centerColumn, centerRow);
    }

    final roof = _polygon([
      (x0 - .035, y0 - .035, top),
      (x1 + .035, y0 - .035, top),
      (x1 + .035, y1 + .035, top),
      (x0 - .035, y1 + .035, top),
    ], centerColumn, centerRow);
    canvas.drawPath(
        roof,
        Paint()
          ..color = _shade(
            Color.lerp(
              color,
              _seasonIndex == 3
                  ? const Color(0xffe6f0f4)
                  : const Color(0xffffffff),
              _seasonIndex == 3 ? .82 : .5,
            )!,
          ));
    canvas.drawPath(
        roof,
        Paint()
          ..color = _shade(const Color(0xff574c3d))
          ..style = PaintingStyle.stroke
          ..strokeWidth = .9);
    if (building.kind == 8 || building.name == 'Завод') {
      _drawChimney(canvas, x1 - .12, y0 + .13, top, centerColumn, centerRow);
    }
  }

  void _drawWindows(
      Canvas canvas,
      World3DBuilding building,
      double x0,
      double x1,
      double y0,
      double y1,
      double base,
      double top,
      double centerColumn,
      double centerRow) {
    final glass = Paint()
      ..color = _shade(
        Color.lerp(
            const Color(0xffa8e5f0), const Color(0xffffc86a), _nightFactor)!,
        emissive: true,
      );
    final cosYaw = math.cos(camera.yaw);
    final sinYaw = math.sin(camera.yaw);
    final frontUsesYFace = cosYaw.abs() >= sinYaw.abs();

    void drawFacade({
      required bool variesAlongX,
      required double plane,
      required double start,
      required double end,
      required double outward,
      required bool hasDoor,
    }) {
      final windowCount = building.kind == 0 ? 2 : 1;
      final floorCount = math.min(3, (top - base).ceil());
      for (var index = 0; index < windowCount; index++) {
        final center = start + (index + 1) * (end - start) / (windowCount + 1);
        for (var floor = 0; floor < floorCount; floor++) {
          final z = base + .24 + floor * .31;
          if (z + .12 >= top) continue;
          final low = center - .065;
          final high = center + .065;
          final vertices = variesAlongX
              ? [
                  (low, plane, z),
                  (high, plane, z),
                  (high, plane, z + .12),
                  (low, plane, z + .12),
                ]
              : [
                  (plane, low, z),
                  (plane, high, z),
                  (plane, high, z + .12),
                  (plane, low, z + .12),
                ];
          canvas.drawPath(
            _polygon(vertices, centerColumn, centerRow),
            glass,
          );
        }
      }

      if (!hasDoor) return;
      final doorCenter = (start + end) / 2;
      final doorBottom = base + .02;
      final doorTop = math.min(base + .25, top - .04);
      if (doorTop <= doorBottom) return;
      final doorLow = doorCenter - .075;
      final doorHigh = doorCenter + .075;
      final doorVertices = variesAlongX
          ? [
              (doorLow, plane + outward, doorBottom),
              (doorHigh, plane + outward, doorBottom),
              (doorHigh, plane + outward, doorTop),
              (doorLow, plane + outward, doorTop),
            ]
          : [
              (plane + outward, doorLow, doorBottom),
              (plane + outward, doorHigh, doorBottom),
              (plane + outward, doorHigh, doorTop),
              (plane + outward, doorLow, doorTop),
            ];
      canvas.drawPath(
        _polygon(doorVertices, centerColumn, centerRow),
        Paint()..color = _shade(const Color(0xff79543b)),
      );
    }

    if (cosYaw > 0) {
      drawFacade(
        variesAlongX: true,
        plane: y0 - .006,
        start: x0,
        end: x1,
        outward: -.003,
        hasDoor: frontUsesYFace,
      );
    } else {
      drawFacade(
        variesAlongX: true,
        plane: y1 + .006,
        start: x0,
        end: x1,
        outward: .003,
        hasDoor: frontUsesYFace,
      );
    }

    if (sinYaw > 0) {
      drawFacade(
        variesAlongX: false,
        plane: x0 - .006,
        start: y0,
        end: y1,
        outward: -.003,
        hasDoor: !frontUsesYFace,
      );
    } else {
      drawFacade(
        variesAlongX: false,
        plane: x1 + .006,
        start: y0,
        end: y1,
        outward: .003,
        hasDoor: !frontUsesYFace,
      );
    }
  }

  void _drawChimney(Canvas canvas, double x, double y, double base,
      double centerColumn, double centerRow) {
    final top = base + .4;
    final front = _polygon([
      (x, y, base),
      (x + .12, y, base),
      (x + .12, y, top),
      (x, y, top),
    ], centerColumn, centerRow);
    final side = _polygon([
      (x + .12, y, base),
      (x + .12, y + .12, base),
      (x + .12, y + .12, top),
      (x + .12, y, top),
    ], centerColumn, centerRow);
    canvas.drawPath(front, Paint()..color = _shade(const Color(0xffa65b45)));
    canvas.drawPath(side, Paint()..color = _shade(const Color(0xff6e493c)));
  }

  void _drawTree(Canvas canvas, double column, double row, double base,
      double centerColumn, double centerRow) {
    final trunkBase = _project(column, row, base, centerColumn, centerRow);
    final trunkTop = _project(column, row, base + .36, centerColumn, centerRow);
    canvas.drawLine(
        Offset(trunkBase.x, trunkBase.y),
        Offset(trunkTop.x, trunkTop.y),
        Paint()
          ..color = _shade(const Color(0xff765238))
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round);
    final decoratedWinterTree = _seasonIndex == 3 &&
        _holidayActive &&
        (column.round() + row.round()).isEven;
    if (_seasonIndex == 3 && !decoratedWinterTree) {
      final branchPaint = Paint()
        ..color = _shade(const Color(0xff6b5845))
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round;
      for (var branch = 0; branch < 4; branch++) {
        final z = base + .27 + branch * .13;
        final side = branch.isEven ? -.18 : .18;
        final start = _project(column, row, z, centerColumn, centerRow);
        final end = _project(
            column + side, row + side * .55, z + .14, centerColumn, centerRow);
        canvas.drawLine(
            Offset(start.x, start.y), Offset(end.x, end.y), branchPaint);
      }
      return;
    }
    for (var layer = 0; layer < 3; layer++) {
      final z = base + .35 + layer * .19;
      final size = .29 - layer * .045;
      final path = _polygon([
        (column, row - size, z),
        (column + size, row, z + .12),
        (column, row + size, z),
        (column - size, row, z + .12),
      ], centerColumn, centerRow);
      canvas.drawPath(
          path,
          Paint()
            ..color = _shade(switch (_seasonIndex) {
              0 => [
                  const Color(0xff4e9b5b),
                  const Color(0xffe5b6b7),
                  const Color(0xfff0d5b1),
                ][layer],
              2 => [
                  const Color(0xffa96538),
                  const Color(0xffd38a3e),
                  const Color(0xffc7a14e),
                ][layer],
              _ => [
                  const Color(0xff397c49),
                  const Color(0xff4a9652),
                  const Color(0xff68ad5d),
                ][layer],
            }));
    }
    if (decoratedWinterTree) {
      const ornaments = [
        Color(0xffff544e),
        Color(0xffffd24f),
        Color(0xff5fd5ff),
        Color(0xffef72bc),
      ];
      for (var ornament = 0; ornament < 6; ornament++) {
        final z = base + .42 + (ornament % 3) * .16;
        final side = ornament.isEven ? -.12 : .12;
        final bulb = _project(
            column + side, row - side * .5, z, centerColumn, centerRow);
        canvas.drawCircle(
          Offset(bulb.x, bulb.y),
          1.65,
          Paint()..color = ornaments[ornament % ornaments.length],
        );
      }
    }
  }

  void _drawPerson(Canvas canvas, World3DPerson person, double centerColumn,
      double centerRow) {
    final foot =
        _project(person.column, person.row, 0, centerColumn, centerRow);
    final chest =
        _project(person.column, person.row, .25, centerColumn, centerRow);
    final head =
        _project(person.column, person.row, .38, centerColumn, centerRow);
    canvas.drawLine(
        Offset(foot.x, foot.y),
        Offset(chest.x, chest.y),
        Paint()
          ..color = _shade(person.color)
          ..strokeWidth = 2.3
          ..strokeCap = StrokeCap.round);
    canvas.drawCircle(Offset(head.x, head.y), 2.2,
        Paint()..color = _shade(const Color(0xffffd5a0)));
  }

  void _drawVehicle(
    Canvas canvas,
    World3DVehicle vehicle,
    double base,
    double centerColumn,
    double centerRow,
  ) {
    final length = vehicle.isBus ? .72 : .46;
    final width = vehicle.isBus ? .29 : .23;
    final bodyHeight = vehicle.isBus ? .25 : .17;
    final dx = math.cos(vehicle.heading);
    final dy = math.sin(vehicle.heading);
    final px = -dy;
    final py = dx;
    final halfLength = length / 2;
    final halfWidth = width / 2;

    (double, double) corner(double along, double across) => (
          vehicle.column + dx * along + px * across,
          vehicle.row + dy * along + py * across,
        );

    final corners = [
      corner(-halfLength, -halfWidth),
      corner(halfLength, -halfWidth),
      corner(halfLength, halfWidth),
      corner(-halfLength, halfWidth),
    ];
    final bottom = base + .018;
    final top = bottom + bodyHeight;
    final faces = <_Face>[];

    void addFace(List<(double, double, double)> vertices, Color color) {
      final points = vertices
          .map((point) =>
              _project(point.$1, point.$2, point.$3, centerColumn, centerRow))
          .toList(growable: false);
      final path = Path()..moveTo(points.first.x, points.first.y);
      for (final point in points.skip(1)) {
        path.lineTo(point.x, point.y);
      }
      path.close();
      faces.add(_Face(
        points.map((point) => point.depth).reduce((a, b) => a + b) /
            points.length,
        path,
        color,
      ));
    }

    final bottomVertices = corners
        .map((point) => (point.$1, point.$2, bottom))
        .toList(growable: false);
    final topVertices = corners
        .map((point) => (point.$1, point.$2, top))
        .toList(growable: false);
    addFace(bottomVertices, _shade(const Color(0xff202526)));
    for (var i = 0; i < corners.length; i++) {
      final next = (i + 1) % corners.length;
      final brightness = i.isEven ? .22 : -.18;
      final sideColor = Color.lerp(
          vehicle.color,
          brightness > 0 ? const Color(0xffffffff) : const Color(0xff152027),
          brightness.abs())!;
      addFace([
        (corners[i].$1, corners[i].$2, bottom),
        (corners[next].$1, corners[next].$2, bottom),
        (corners[next].$1, corners[next].$2, top),
        (corners[i].$1, corners[i].$2, top),
      ], _shade(sideColor));
    }
    addFace(topVertices,
        _shade(Color.lerp(vehicle.color, const Color(0xffffffff), .3)!));
    faces.sort((a, b) => a.depth.compareTo(b.depth));
    for (final face in faces) {
      canvas.drawPath(face.path, Paint()..color = face.color);
      canvas.drawPath(
        face.path,
        Paint()
          ..color = _shade(const Color(0x773c3530))
          ..style = PaintingStyle.stroke
          ..strokeWidth = .55,
      );
    }

    final windshieldCenter = corner(halfLength * .27, 0);
    final windshieldLength = vehicle.isBus ? .17 : .13;
    final windshieldWidth = width * .72;
    final windshield = [
      corner(halfLength * .27 - windshieldLength / 2, -windshieldWidth / 2),
      corner(halfLength * .27 + windshieldLength / 2, -windshieldWidth / 2),
      corner(halfLength * .27 + windshieldLength / 2, windshieldWidth / 2),
      corner(halfLength * .27 - windshieldLength / 2, windshieldWidth / 2),
    ].map((point) => (point.$1, point.$2, top + .002)).toList(growable: false);
    canvas.drawPath(
      _polygon(windshield, centerColumn, centerRow),
      Paint()..color = _shade(const Color(0xff9fd9e2)),
    );

    if (vehicle.stopped) {
      final rear = corner(-halfLength * .9, 0);
      final light = _project(rear.$1, rear.$2, top, centerColumn, centerRow);
      canvas.drawCircle(
        Offset(light.x, light.y),
        vehicle.isBus ? 2.2 : 1.5,
        Paint()..color = _shade(const Color(0xffff473d), emissive: true),
      );
    }
    // A small front lamp helps distinguish the direction at close zoom.
    final front = _project(windshieldCenter.$1 + dx * halfLength,
        windshieldCenter.$2 + dy * halfLength, top, centerColumn, centerRow);
    canvas.drawCircle(
      Offset(front.x, front.y),
      vehicle.isBus ? 1.5 : 1.1,
      Paint()..color = _shade(const Color(0xffffe7a8), emissive: true),
    );
  }

  void _drawCellOutline(Canvas canvas, GridCell cell, double centerColumn,
      double centerRow, Color color, double strokeWidth) {
    final path = _tilePath(cell.column.toDouble(), cell.row.toDouble(), .018,
        centerColumn, centerRow);
    canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth);
  }

  void _drawWeather(Canvas canvas, int columns, int rows, double centerColumn,
      double centerRow) {
    final raining =
        _weather == 'Дождь' || _weather == 'Гроза' || _weather == 'Шторм';
    final snowing = _weather == 'Снегопад' || _weather == 'Метель';
    final windy = _weather == 'Ветер';
    if (!raining && !snowing && !windy) return;

    final count = raining
        ? 95
        : snowing
            ? 72
            : 32;
    final phase = _weatherTimer * (raining ? 2.6 : .72);
    final paint = Paint()
      ..color = raining
          ? const Color(0x9caed8ed)
          : _seasonIndex == 2
              ? const Color(0xd8d59b50)
              : const Color(0xd8f4f4ec)
      ..strokeWidth = raining ? 1.15 : .7
      ..strokeCap = StrokeCap.round;
    for (var index = 0; index < count; index++) {
      final seedX = (index * .61803398875) % 1;
      final seedY = (index * .75487766625) % 1;
      final column =
          (seedX * columns + phase * (raining ? .23 : .11)) % columns;
      final row = (seedY * rows + phase * (raining ? .34 : .19)) % rows;
      final height = .28 + ((index * .413 + phase * .37) % 1) * .9;
      final point = _project(column, row, height, centerColumn, centerRow);
      if (raining) {
        final tail = _project(
            column - .055, row + .08, height + .14, centerColumn, centerRow);
        canvas.drawLine(
            Offset(point.x, point.y), Offset(tail.x, tail.y), paint);
      } else if (snowing) {
        final drift = math.sin(phase + index * .7) * 2.0;
        canvas.drawCircle(
            Offset(point.x + drift, point.y), 1.0 + (index % 3) * .35, paint);
      } else {
        final drift = math.sin(phase + index * .9) * 3.0;
        canvas.drawLine(Offset(point.x, point.y),
            Offset(point.x + drift, point.y + 1.3), paint);
      }
    }
  }

  void _drawFestivalEffects(
      Canvas canvas, double centerColumn, double centerRow) {
    const fireworks = [
      Color(0xffff6f81),
      Color(0xffffd45e),
      Color(0xff7de0ff),
      Color(0xffb89cff),
    ];
    for (var burst = 0; burst < 3; burst++) {
      final progress =
          ((_holidayPhase * 1.7 + burst * .31) % 1).clamp(.08, 1.0).toDouble();
      final column = centerColumn + (burst - 1) * 2.4;
      final row = centerRow + (burst.isEven ? -1.4 : 1.4);
      final height = 1.25 + burst * .12;
      final origin = _project(column, row, height, centerColumn, centerRow);
      final fade = (1 - progress * .78).clamp(.25, 1).toDouble();
      final color = fireworks[burst % fireworks.length].withValues(alpha: fade);
      for (var ray = 0; ray < 8; ray++) {
        final angle = ray * math.pi / 4 + burst * .17;
        final distance = .12 + progress * .36;
        final endpoint = _project(
          column + math.cos(angle) * distance,
          row + math.sin(angle) * distance,
          height + progress * .17,
          centerColumn,
          centerRow,
        );
        canvas.drawLine(
          Offset(origin.x, origin.y),
          Offset(endpoint.x, endpoint.y),
          Paint()
            ..color = color
            ..strokeWidth = 1.6
            ..strokeCap = StrokeCap.round,
        );
      }
      canvas.drawCircle(
        Offset(origin.x, origin.y),
        1.8,
        Paint()..color = fireworks[(burst + 1) % fireworks.length],
      );
    }
  }

  Color _terrainColor(int type, bool river, int column, int row) {
    if (river || type == 2) return _shade(const Color(0xff439ead));
    final base = type == 1
        ? const Color(0xff426d43)
        : type == 3
            ? const Color(0xff8f815f)
            : [
                const Color(0xff668e56),
                const Color(0xff6d965c),
                const Color(0xff729b60),
                const Color(0xff648953),
                const Color(0xff70945a),
              ][(column * 17 + row * 31) % 5];
    final seasonal = switch (_seasonIndex) {
      0 => Color.lerp(base, const Color(0xff8fc77a), type == 1 ? .12 : .24)!,
      1 => Color.lerp(base, const Color(0xff397944), type == 1 ? .22 : .12)!,
      2 => Color.lerp(base, const Color(0xffbd8e4b), type == 1 ? .40 : .32)!,
      _ => Color.lerp(base, const Color(0xffd6e0e3), type == 1 ? .48 : .82)!,
    };
    final weatherTint = switch (_weather) {
      'Засуха' => Color.lerp(seasonal, const Color(0xffc5a34e), .22)!,
      'Мороз' => Color.lerp(seasonal, const Color(0xffd7e6ee), .36)!,
      'Туман' => Color.lerp(seasonal, const Color(0xffc3d0ce), .24)!,
      _ => seasonal,
    };
    return _shade(weatherTint);
  }

  Color _shade(Color color, {bool emissive = false}) {
    if (emissive) {
      return Color.lerp(color, const Color(0xffffc86a), _nightFactor * .72)!;
    }
    return Color.lerp(color, const Color(0xff18243a), _nightFactor * .32)!;
  }

  bool _hasTree(int column, int row, int Function(int, int) roadAxesAt,
      List<World3DBuilding> buildings) {
    if (roadAxesAt(column, row) != 0 ||
        buildings.any((b) => b.column == column && b.row == row)) {
      return false;
    }
    return (column * 13 + row * 7 + column * row) % 17 == 0;
  }

  double _buildingHeight(World3DBuilding building) {
    if (building.name == 'Каменоломня') return .74;
    if (building.name == 'Завод') return 1.06;
    return switch (building.kind) {
      0 => 1.35,
      1 => .55,
      2 => .82,
      3 => .95,
      4 => .20,
      5 => .95,
      6 => 1.7,
      7 => .08,
      8 || 9 => .58,
      10 => .62,
      11 => .35,
      _ => .7,
    };
  }

  Color _buildingColor(World3DBuilding building) {
    if (!building.active) return _shade(const Color(0xff74716b));
    return _shade(switch (building.kind) {
      0 => const Color(0xffc7d4d1),
      1 => const Color(0xffc59a5c),
      2 => const Color(0xffdf9b4d),
      3 => const Color(0xffd4c47b),
      4 => const Color(0xff6f9e66),
      5 => const Color(0xffa9b6b6),
      6 => const Color(0xffdfc28a),
      7 => const Color(0xff595f60),
      8 || 9 => const Color(0xffa27d58),
      10 => const Color(0xff8f9c92),
      11 => const Color(0xffb3aa83),
      _ => const Color(0xffb4b8a7),
    });
  }
}

class _Cell {
  const _Cell(this.column, this.row, this.height, this.depth);

  final int column;
  final int row;
  final double height;
  final double depth;
}

class _Face {
  const _Face(this.depth, this.path, this.color);

  final double depth;
  final Path path;
  final Color color;
}

class _Drawable {
  const _Drawable(this.depth, this.draw);

  final double depth;
  final void Function(Canvas canvas) draw;
}

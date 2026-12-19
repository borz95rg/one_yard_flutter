import 'dart:math';

import 'isometric_grid.dart';
import 'pedestrian_pathfinder.dart';

/// Routes residents around occupied lots and water using the city grid.
class CityNavigation {
  CityNavigation({
    required this.grid,
    required Iterable<GridCell> blocked,
    required Iterable<GridCell> crossings,
    Iterable<GridCell> roads = const [],
  })  : _blocked = blocked.toSet(),
        _crossings = crossings.toSet(),
        _roads = roads.toSet() {
    _paths = PedestrianPathfinder([
      for (var row = 0; row < grid.rows; row++)
        for (var col = 0; col < grid.columns; col++)
          if (!_blocked.contains(GridCell(col, row)))
            PedestrianNode(
              cell: GridCell(col, row),
              type: _crossings.contains(GridCell(col, row))
                  ? PedestrianNodeType.crossing
                  : _roads.contains(GridCell(col, row))
                      ? PedestrianNodeType.road
                      : PedestrianNodeType.sidewalk,
            ),
    ]);
  }

  final IsometricGrid grid;
  final Set<GridCell> _blocked, _crossings, _roads;
  late final PedestrianPathfinder _paths;
  final Map<int, _Journey> _journeys = {};
  final Map<(GridCell, GridCell), List<GridCell>> _cache = {};

  GridCell? _nearest(IsometricPoint point) {
    final fractional = grid.worldToGrid(point);
    final guess = GridCell(fractional.x.round().clamp(0, grid.columns - 1),
        fractional.y.round().clamp(0, grid.rows - 1));
    if (!_blocked.contains(guess)) return guess;
    GridCell? best;
    var distance = double.infinity;
    for (final cell in _paths.nodes.keys) {
      final p = grid.cellCenter(cell);
      final d = pow(p.x - point.x, 2) + pow(p.y - point.y, 2);
      if (d < distance) {
        distance = d.toDouble();
        best = cell;
      }
    }
    return best;
  }

  /// Returns the next waypoint, or null while waiting or when disconnected.
  IsometricPoint? next(int id, IsometricPoint position, IsometricPoint target,
      {required bool pedestrianGreen}) {
    var journey = _journeys[id];
    if (journey == null ||
        journey.targetX != target.x ||
        journey.targetY != target.y) {
      final from = _nearest(position), to = _nearest(target);
      if (from == null || to == null) return null;
      if (_cache.length >= 256) _cache.clear();
      final cells =
          _cache.putIfAbsent((from, to), () => _paths.findRoute(from, to));
      if (cells.isEmpty) return null;
      journey = _Journey(target.x, target.y, cells);
      _journeys[id] = journey;
    }
    while (journey.index < journey.cells.length) {
      final cell = journey.cells[journey.index];
      final point = grid.cellCenter(cell);
      final distance =
          sqrt(pow(point.x - position.x, 2) + pow(point.y - position.y, 2));
      if (distance < 8) {
        journey.index++;
        journey.crossingGranted = false;
        continue;
      }
      if (_crossings.contains(cell) && !journey.crossingGranted) {
        if (!pedestrianGreen) return null;
        journey.crossingGranted = true;
      }
      return point;
    }
    return target;
  }

  void forget(int id) => _journeys.remove(id);

  List<IsometricPoint> preview(IsometricPoint start, IsometricPoint target) {
    final from = _nearest(start), to = _nearest(target);
    if (from == null || to == null) return const [];
    if (_cache.length >= 256) _cache.clear();
    final cells =
        _cache.putIfAbsent((from, to), () => _paths.findRoute(from, to));
    if (cells.isEmpty) return const [];
    return [start, ...cells.map(grid.cellCenter), target];
  }
}

class _Journey {
  _Journey(this.targetX, this.targetY, this.cells);
  final double targetX, targetY;
  final List<GridCell> cells;
  int index = 0;
  bool crossingGranted = false;
}

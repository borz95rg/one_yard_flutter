import 'dart:math' as math;

/// Camera orbit values for the experimental volumetric map renderer.
class Camera3DState {
  Camera3DState({
    this.yaw = math.pi / 4,
    this.pitch = math.pi * 0.31,
    this.tileSize = 48,
  });

  double yaw;
  double pitch;
  double tileSize;

  static const minPitch = 0.35;
  static const maxPitch = 1.4;

  void orbit(double delta) {
    if (!delta.isFinite) return;
    yaw = (yaw + delta) % (math.pi * 2);
  }

  void tilt(double delta) {
    if (!delta.isFinite) return;
    pitch = (pitch + delta).clamp(minPitch, maxPitch).toDouble();
  }

  void reset() {
    yaw = math.pi / 4;
    pitch = math.pi * 0.31;
  }
}

class ProjectedWorldPoint {
  const ProjectedWorldPoint(this.x, this.y, this.depth);

  final double x;
  final double y;
  final double depth;
}

class GridWorldPoint {
  const GridWorldPoint(this.column, this.row);

  final double column;
  final double row;
}

/// Orthographic 2.5D projection shared by rendering and map-cell picking.
class Camera3DProjection {
  const Camera3DProjection(this.camera);

  final Camera3DState camera;

  ProjectedWorldPoint project(double column, double row, double height,
      {required double centerColumn, required double centerRow}) {
    final x = column - centerColumn;
    final y = row - centerRow;
    final cosYaw = math.cos(camera.yaw);
    final sinYaw = math.sin(camera.yaw);
    final cosPitch = math.cos(camera.pitch);
    final sinPitch = math.sin(camera.pitch);
    final horizontal = (x * cosYaw - y * sinYaw) * camera.tileSize;
    final depth = (x * sinYaw + y * cosYaw) * camera.tileSize;
    return ProjectedWorldPoint(
      horizontal,
      depth * cosPitch - height * camera.tileSize * sinPitch,
      depth * sinPitch + height * camera.tileSize * cosPitch,
    );
  }

  GridWorldPoint unprojectGround(double x, double y,
      {required double centerColumn, required double centerRow}) {
    final horizontal = x / camera.tileSize;
    final depth = y / (camera.tileSize * math.cos(camera.pitch));
    final cosYaw = math.cos(camera.yaw);
    final sinYaw = math.sin(camera.yaw);
    return GridWorldPoint(
      centerColumn + cosYaw * horizontal + sinYaw * depth,
      centerRow - sinYaw * horizontal + cosYaw * depth,
    );
  }
}

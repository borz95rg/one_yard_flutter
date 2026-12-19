import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flame/components.dart';
import 'package:flame/game.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart'
    show PointerScrollEvent, kPrimaryButton, kSecondaryButton;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;

import 'game/city_economy.dart';
import 'game/camera/camera3d_state.dart';
import 'game/city_council.dart';
import 'game/beginner_course.dart';
import 'game/city_navigation.dart';
import 'game/city_scenario.dart';
import 'game/game_audio.dart';
import 'game/civilization_simulation.dart';
import 'game/district_life.dart';
import 'game/isometric_grid.dart';
import 'game/nature_simulation.dart';
import 'game/resident_simulation.dart';
import 'game/transport_schedule.dart';
import 'game/world_state.dart';
import 'game/rendering/world_3d_renderer.dart';
import 'persistence/game_save.dart';
import 'persistence/io_save_file_store.dart';
import 'persistence/save_storage.dart';
import 'persistence/web_save_file_store.dart';

const _buildingOptions = <int, List<String>>{
  3: ['Школа', 'Колледж', 'Транспортное депо'],
  5: ['Больница', 'Полицейский участок', 'Пожарная часть'],
  6: ['Памятник', 'Университет', 'Каменоломня', 'Завод'],
};

const _buildingDescriptions = <String, String>{
  'Школа': 'Образование жителей',
  'Колледж': 'Профессиональное образование',
  'Транспортное депо': 'Дополнительные автобусы',
  'Больница': 'Лечение жителей',
  'Полицейский участок': 'Борьба с преступностью',
  'Пожарная часть': 'Защита от пожаров',
  'Памятник': 'Культурное развитие',
  'Университет': 'Высшее образование и исследования',
  'Каменоломня': 'Добывает стройматериалы, если в ней работают строители',
  'Завод': 'Производит товары из стройматериалов; шумит и загрязняет воздух',
};

void main() => runApp(const OneYardApp());

class OneYardApp extends StatelessWidget {
  const OneYardApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Один двор — целая цивилизация',
        theme: ThemeData.dark(useMaterial3: true).copyWith(
          scaffoldBackgroundColor: const Color(0xff10201e),
          colorScheme: ColorScheme.fromSeed(
            seedColor: const Color(0xffe5ad39),
            brightness: Brightness.dark,
          ),
        ),
        home: const SettlementScreen(),
      );
}

class SettlementScreen extends StatefulWidget {
  const SettlementScreen({super.key});
  @override
  State<SettlementScreen> createState() => _SettlementScreenState();
}

class _SettlementScreenState extends State<SettlementScreen>
    with WidgetsBindingObserver {
  late final SettlementGame game;
  double _previousScale = 1;
  double _previousRotation = 0;
  int _previousPointerCount = 0;
  ui.PointerDeviceKind? _scaleGestureKind;
  bool _mouseDragActive = false;
  bool _mouseDragRotating = false;
  bool _mouseDragMoved = false;
  bool _suppressMouseTap = false;
  int _selectedTool = 0;
  bool _placing = false;
  GridCell? _previewCell;
  GridCell? _movingCell;
  final List<GridCell> _roadPreview = [];
  String? _selectedBuildingName;
  ({int tool, String? name})? _buildingAfterZoning;
  MapInspection? _inspection;
  bool _assistantCollapsed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    game = SettlementGame();
    game.requestedTool.addListener(_selectRequestedTool);
    game.alerts.addListener(_onCityAlerts);
    WidgetsBinding.instance.addPostFrameCallback((_) => _showWelcomeIfNeeded());
  }

  void _selectRequestedTool() {
    final tool = game.requestedTool.value;
    if (tool == null || !mounted) return;
    if (tool == -1) {
      setState(_cancelPlacement);
      game.requestedTool.value = null;
      return;
    }
    if (!game.course.canUse(tool)) {
      game.requestedTool.value = null;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Инструмент откроется по ходу обучения. Его можно пропустить через помощника.')),
      );
      return;
    }
    setState(() {
      _buildingAfterZoning = null;
      _selectedTool = tool;
      _selectedBuildingName = null;
      _placing = true;
      _movingCell = _previewCell = null;
      _roadPreview.clear();
      _inspection = null;
      _syncPreview();
    });
    game.courseToolSelected(tool);
    game.requestedTool.value = null;
  }

  void _onCityAlerts() {
    if (!mounted ||
        !game.hintsEnabled ||
        game.course.active ||
        game.alerts.value.isEmpty) {
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(game.alerts.value.first),
      action: SnackBarAction(
          label: 'Подробнее', onPressed: () => _showCityGoals(context, game)),
    ));
  }

  void _paintTerrainAt(Offset position) {
    final cell = game.cellAtScreen(position);
    if (cell == null) return;
    game.map.paintTerrain(cell, _selectedTool - 12);
    game.map.previewCell = cell;
    game.refreshFromMap();
  }

  Future<void> _showWelcomeIfNeeded() async {
    for (var attempt = 0;
        attempt < 100 && mounted && !game.isLoaded;
        attempt++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    if (!mounted || !game.isLoaded) return;
    await _openStartMenu(startup: true);
  }

  Future<void> _openStartMenu({bool startup = false}) async {
    final wasPaused = game.pauseState.value;
    game.pauseState.value = true;
    try {
      final choice = await _showStartMenu(context, game);
      if (!mounted || choice == null) return;
      if (choice.$1 == _StartAction.newGame) {
        await game.switchCity(null, scenario: choice.$2);
        if (mounted) setState(_cancelPlacement);
      } else if (choice.$1 == _StartAction.training) {
        game.startCourse();
        if (mounted) setState(_cancelPlacement);
      }
      if (mounted && !game.course.briefingRead) {
        final read = await _showGameGuide(context, game, firstLaunch: true);
        if (read == true) game.course.briefingRead = true;
      }
      await game.save();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Не удалось открыть город: $error')),
        );
      }
    } finally {
      game.pauseState.value = startup ? false : wasPaused;
    }
  }

  void _courseAction() {
    if (!game.isLoaded) return;
    switch (game.course.step) {
      case CourseStep.inspect:
        final resident = game.map.people.localResidents.firstOrNull;
        if (resident == null) return;
        game.focusPoint(resident.position);
        setState(() => _inspection = game.inspectResident(resident));
        game.advanceCourse(CourseStep.inspect, CourseStep.chooseFarm);
      case CourseStep.chooseFarm:
        game.requestedTool.value = 1;
        _focusCourseCell();
      case CourseStep.placeFarm:
        if (!_placing || _selectedTool != 1) game.requestedTool.value = 1;
        _focusCourseCell();
      case CourseStep.reviewFood:
        if (game.course.reviewSeconds < 10) return;
        game.advanceCourse(CourseStep.reviewFood, CourseStep.placeRoad);
        _showCivilizationPanel(context, game, 'Экономика');
      case CourseStep.placeRoad:
        if (!_placing || _selectedTool != 7) game.requestedTool.value = 7;
        _focusCourseCell();
      case CourseStep.claim:
        game.claimCourseReward();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Обучение завершено. Все инструменты открыты.')),
        );
      case CourseStep.complete:
        _showAdvisor(context, game, _performAdvice);
    }
  }

  void _focusCourseCell() {
    if (game.course.step == CourseStep.placeFarm &&
        game.map.findCourseCell(1) == null &&
        _startZoningFor(1)) {
      return;
    }
    final cell = game.map.tutorialCell;
    if (cell != null) {
      game.focusPoint(game.map.cellCenter(cell.column, cell.row));
    }
  }

  bool _startZoningFor(int tool, {String? name}) {
    if (_movingCell != null) return false;
    final plot = game.map.findDistrictPlot(tool, name: name);
    if (plot == null) return false;
    setState(() {
      _buildingAfterZoning = (tool: tool, name: name);
      _selectedTool = 21 + plot.district;
      _selectedBuildingName = null;
      _placing = true;
      _previewCell = plot.cell;
      game.map.suggestedCell = plot.cell;
      _syncPreview();
    });
    game.focusPoint(game.map.cellCenter(plot.cell.column, plot.cell.row));
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Подтвердите разметку. Затем откроется строительство.')));
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    game.audio.setForeground(state == AppLifecycleState.resumed);
    if (state != AppLifecycleState.resumed) unawaited(game.save());
  }

  @override
  void dispose() {
    game.requestedTool.removeListener(_selectRequestedTool);
    game.alerts.removeListener(_onCityAlerts);
    WidgetsBinding.instance.removeObserver(this);
    unawaited(game.save());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: LayoutBuilder(builder: (context, constraints) {
            final compact = constraints.maxWidth < 700;
            return Stack(children: [
              Positioned.fill(
                child: Listener(
                  onPointerDown: (event) {
                    if (event.kind != ui.PointerDeviceKind.mouse) return;
                    final primary = event.buttons & kPrimaryButton != 0;
                    final secondary = event.buttons & kSecondaryButton != 0;
                    _mouseDragActive = primary || secondary;
                    _mouseDragRotating = secondary;
                    _mouseDragMoved = false;
                    _suppressMouseTap = secondary;
                    if (primary && _placing && _selectedTool >= 12) {
                      _paintTerrainAt(event.localPosition);
                    }
                  },
                  onPointerMove: (event) {
                    if (event.kind != ui.PointerDeviceKind.mouse) return;
                    if (!_mouseDragActive || event.buttons == 0) {
                      _mouseDragActive = false;
                      return;
                    }
                    if (event.delta.distance > 3) _mouseDragMoved = true;
                    if (_placing &&
                        _selectedTool >= 12 &&
                        !_mouseDragRotating) {
                      _paintTerrainAt(event.localPosition);
                      return;
                    }
                    if (_mouseDragRotating) {
                      if (HardwareKeyboard.instance.isShiftPressed) {
                        game.tilt3DCamera(event.delta.dy * .006);
                      } else {
                        game.rotateView(event.delta.dx * .008,
                            screenX: event.localPosition.dx,
                            screenY: event.localPosition.dy);
                      }
                    } else {
                      game.pan(event.delta.dx, event.delta.dy);
                    }
                  },
                  onPointerUp: (_) {
                    if (_mouseDragActive &&
                        _placing &&
                        _selectedTool >= 12 &&
                        !_mouseDragRotating) {
                      unawaited(game.save());
                    }
                    _mouseDragActive = false;
                    _mouseDragRotating = false;
                  },
                  onPointerCancel: (_) {
                    _mouseDragActive = false;
                    _mouseDragRotating = false;
                  },
                  onPointerSignal: (event) {
                    if (event is PointerScrollEvent) {
                      game.zoomAt(event.scrollDelta.dy < 0 ? 1.12 : 1 / 1.12,
                          event.localPosition.dx, event.localPosition.dy);
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onScaleStart: (details) {
                      _previousScale = 1;
                      _previousRotation = 0;
                      _previousPointerCount = details.pointerCount;
                      _scaleGestureKind = details.kind;
                    },
                    onScaleUpdate: (details) {
                      if (_scaleGestureKind == ui.PointerDeviceKind.mouse) {
                        return;
                      }
                      if (details.pointerCount != _previousPointerCount) {
                        _previousScale = details.scale;
                        _previousRotation = details.rotation;
                        _previousPointerCount = details.pointerCount;
                        return;
                      }
                      final factor = details.scale / _previousScale;
                      _previousScale = details.scale;
                      if (_placing &&
                          _selectedTool >= 12 &&
                          details.pointerCount == 1) {
                        final cell = game.cellAtScreen(details.localFocalPoint);
                        if (cell != null) {
                          game.map.paintTerrain(cell, _selectedTool - 12);
                          game.map.previewCell = cell;
                          game.refreshFromMap();
                        }
                        return;
                      }
                      if (details.pointerCount > 1) {
                        final rotation = details.rotation;
                        final rotationDelta = rotation - _previousRotation;
                        final mostlyVertical =
                            details.focalPointDelta.dy.abs() >
                                details.focalPointDelta.dx.abs() * 1.25;
                        if (game.map.use3DPreview &&
                            mostlyVertical &&
                            (factor - 1).abs() < .015 &&
                            rotationDelta.abs() < .008) {
                          game.tilt3DCamera(details.focalPointDelta.dy * .006);
                          _previousScale = details.scale;
                          _previousRotation = rotation;
                          return;
                        }
                        game.pan(details.focalPointDelta.dx,
                            details.focalPointDelta.dy);
                        game.zoomAt(factor, details.localFocalPoint.dx,
                            details.localFocalPoint.dy);
                        game.rotateView(rotationDelta,
                            screenX: details.localFocalPoint.dx,
                            screenY: details.localFocalPoint.dy);
                        _previousRotation = rotation;
                      } else {
                        _previousRotation = 0;
                        game.pan(details.focalPointDelta.dx,
                            details.focalPointDelta.dy);
                      }
                    },
                    onScaleEnd: (_) {
                      _previousPointerCount = 0;
                      _scaleGestureKind = null;
                      if (_placing && _selectedTool >= 12) {
                        unawaited(game.save());
                      }
                    },
                    onTapUp: (details) {
                      if (_mouseDragMoved || _suppressMouseTap) {
                        _mouseDragMoved = false;
                        _suppressMouseTap = false;
                        return;
                      }
                      game.audio.play('select');
                      if (_placing) {
                        final cell = game.cellAtScreen(details.localPosition);
                        if (cell == null) return;
                        if (_selectedTool >= 12) {
                          _paintTerrainAt(details.localPosition);
                          unawaited(game.save());
                          return;
                        }
                        setState(() {
                          _previewCell = cell;
                          if (_selectedTool == 7 && _movingCell == null) {
                            if (_roadPreview.contains(cell)) {
                              _roadPreview.remove(cell);
                            } else {
                              _roadPreview.add(cell);
                            }
                          }
                          _syncPreview();
                        });
                        return;
                      }
                      final inspection =
                          game.inspectAtScreen(details.localPosition);
                      if (_inspection?.key != inspection?.key) {
                        setState(() => _inspection = inspection);
                      }
                      if (inspection != null) {
                        if (inspection.title == 'Остановка') {
                          game.audio.play('traffic');
                        }
                        setState(() => _inspection = inspection);
                        if (inspection.residentId != null) {
                          game.advanceCourse(
                              CourseStep.inspect, CourseStep.chooseFarm);
                        }
                        return;
                      }
                    },
                    child: MouseRegion(
                      onHover: (event) {
                        if (_placing) {
                          if (!game.isLoaded) return;
                          final cell = game.cellAtScreen(event.localPosition);
                          if (cell != game.map.previewHover) {
                            game.map.previewHover = cell;
                          }
                          return;
                        }
                        final inspection =
                            game.inspectAtScreen(event.localPosition);
                        if (inspection != null &&
                            _inspection?.key != inspection.key) {
                          setState(() => _inspection = inspection);
                        }
                      },
                      child: GameWidget(game: game),
                    ),
                  ),
                ),
              ),
              if (_inspection != null)
                Positioned(
                  left: 8,
                  right: 8,
                  bottom: compact ? 96 : 120,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          maxWidth: 390,
                          maxHeight: MediaQuery.sizeOf(context).height * .42),
                      child: SingleChildScrollView(
                          child: _InspectionCard(
                        inspection: _inspection!,
                        game: game,
                        onMove: () {
                          final selected = _inspection!;
                          setState(() {
                            _movingCell =
                                GridCell(selected.column!, selected.row!);
                            _selectedTool = game.map.kindAt(_movingCell!) ?? 0;
                            _placing = true;
                            _inspection = null;
                            _previewCell = null;
                            _syncPreview();
                          });
                        },
                        onRoute: _inspection!.residentId == null
                            ? null
                            : () {
                                final id = _inspection!.residentId!;
                                game.map.routeResidentId =
                                    game.map.routeResidentId == id ? null : id;
                                setState(() {});
                              },
                        onChanged: () {
                          game.refreshFromMap();
                          setState(() => _inspection = null);
                          unawaited(game.save());
                        },
                        onDismiss: () => setState(() => _inspection = null),
                        onShowIssue: _inspection!.issueTitle == null
                            ? null
                            : () {
                                final issue = _inspection!;
                                if (issue.issueColumn != null &&
                                    issue.issueRow != null) {
                                  game.focusIssueSource(issue);
                                } else if (issue.issuePanelTitle != null) {
                                  _showCivilizationPanel(
                                      context, game, issue.issuePanelTitle!);
                                }
                              },
                        onOpenPanel: _inspection!.panelTitle == null
                            ? null
                            : () => _showCivilizationPanel(
                                context, game, _inspection!.panelTitle!),
                      )),
                    ),
                  ),
                ),
              Positioned(
                  left: 10,
                  right: 10,
                  top: 8,
                  child: compact
                      ? _CompactTopBar(game: game, onMainMenu: _openStartMenu)
                      : _TopBar(
                          compact: false,
                          game: game,
                          onMainMenu: _openStartMenu)),
              if (!compact) ...[
                Positioned(
                    left: 10,
                    top: 125,
                    bottom: 125,
                    width: 226,
                    child: _LeftDashboard(game: game)),
                Positioned(
                    right: 10,
                    top: 125,
                    width: 218,
                    child: _DistrictPanel(game: game)),
                Positioned(
                    left: 10,
                    bottom: 116,
                    width: 390,
                    child: _EventsPanel(events: game.events)),
                Positioned(
                    right: 10,
                    bottom: 116,
                    child: _TechnologyPanel(civilization: game.civilization)),
              ] else ...[
                Positioned(
                    left: 10,
                    right: 10,
                    top: 112,
                    child: _CompactStats(game: game)),
              ],
              Positioned(
                right: compact ? 8 : 230,
                bottom: compact ? 112 : 126,
                child: _CameraControls(game: game),
              ),
              if (!compact || _inspection == null)
                Positioned(
                  top: compact ? 164 : 122,
                  left: compact ? 10 : 245,
                  right: compact ? 10 : 240,
                  child: ValueListenableBuilder<int>(
                    valueListenable: game.courseRevision,
                    builder: (context, _, child) => Align(
                      alignment: Alignment.topRight,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                            maxWidth: 360,
                            maxHeight: math.min(
                                260, MediaQuery.sizeOf(context).height * .38)),
                        child: SingleChildScrollView(
                            child: _CourseAssistant(
                          game: game,
                          collapsed: _assistantCollapsed,
                          onToggle: () => setState(
                              () => _assistantCollapsed = !_assistantCollapsed),
                          onAction: _courseAction,
                          onGuide: () => _showGameGuide(context, game),
                          onHints: () => _showHintSettings(context, game),
                          onAdvisor: () =>
                              _showAdvisor(context, game, _performAdvice),
                          onLessons: () async {
                            await _showLessons(context, game);
                            if (mounted) setState(_cancelPlacement);
                          },
                        )),
                      ),
                    ),
                  ),
                ),
              Positioned(
                  left: 10,
                  right: 10,
                  bottom: 8,
                  child: ValueListenableBuilder<int>(
                      valueListenable: game.courseRevision,
                      builder: (context, _, child) => _BuildBar(
                            compact: compact,
                            canUse: game.course.canUse,
                            inspecting: !_placing,
                            onInspect: () => setState(_cancelPlacement),
                            selected: _selectedTool,
                            buildingName: _selectedBuildingName,
                            onSelect: (value) async {
                              final options = _buildingOptions[value];
                              String? name;
                              if (options != null) {
                                name = await showDialog<String>(
                                    context: context,
                                    builder: (context) => AlertDialog(
                                          title: const Text('Выберите здание'),
                                          content: SingleChildScrollView(
                                              child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                for (final option in options)
                                                  ListTile(
                                                      title: Text(option),
                                                      subtitle: Text(
                                                          '${_buildingDescriptions[option]} · ${SettlementMap.buildingCosts[value]} мат.'),
                                                      onTap: () =>
                                                          Navigator.pop(
                                                              context, option)),
                                              ])),
                                        ));
                                if (name == null || !mounted) return;
                              }
                              setState(() {
                                _buildingAfterZoning = null;
                                _selectedTool = value;
                                _selectedBuildingName = name;
                                _placing = true;
                                _movingCell = null;
                                _previewCell = null;
                                _roadPreview.clear();
                                _inspection = null;
                                _syncPreview();
                              });
                              game.courseToolSelected(value);
                            },
                          ))),
              if (_placing)
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: compact ? 106 : 132,
                  child: Center(
                      child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: _PlacementPanel(
                      message: _placementMessage(),
                      hint: game.hintsEnabled && _selectedTool < 12
                          ? _BuildBar._hints[_selectedTool]
                          : null,
                      canConfirm: _canConfirm,
                      onSuggest: _selectedTool < 12
                          ? () {
                              final cell = game.map.findCourseCell(
                                  _selectedTool,
                                  name: _selectedBuildingName);
                              if (cell == null) {
                                if (_startZoningFor(_selectedTool,
                                    name: _selectedBuildingName)) {
                                  return;
                                }
                                ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                        content: Text(
                                            'Нет подходящего места или материалов.')));
                                return;
                              }
                              setState(() {
                                game.map.suggestedCell = cell;
                                _previewCell = cell;
                                if (_selectedTool == 7) {
                                  _roadPreview
                                    ..clear()
                                    ..add(cell);
                                }
                                _syncPreview();
                              });
                              game.focusPoint(
                                  game.map.cellCenter(cell.column, cell.row));
                            }
                          : null,
                      onConfirm: _confirmPlacement,
                      onCancel: () => setState(_cancelPlacement),
                    ),
                  )),
                ),
            ]);
          }),
        ),
      );

  void _syncPreview() {
    if (!game.isLoaded) return;
    game.map
      ..previewKind = _selectedTool
      ..previewBuildingName = _selectedBuildingName
      ..previewCell = _previewCell
      ..previewRoads = List.of(_roadPreview)
      ..previewMoving = _movingCell;
  }

  void _cancelPlacement() {
    _buildingAfterZoning = null;
    _placing = false;
    _previewCell = null;
    _movingCell = null;
    _roadPreview.clear();
    if (game.isLoaded) {
      game.map.suggestedCell = null;
      game.map.clearPreview();
    }
  }

  String _placementMessage() {
    if (_previewCell == null) {
      return _movingCell != null
          ? 'Выберите новое место для здания'
          : _selectedTool == 7
              ? 'Отметьте дорожные клетки'
              : 'Выберите клетку на карте';
    }
    if (_movingCell != null) {
      return game.map.canMove(_movingCell!, _previewCell!)
          ? 'Место подходит для переноса'
          : 'Перенос сюда невозможен';
    }
    if (_selectedTool >= 12) {
      return game.map.terrainPlacementError(_previewCell!) ??
          'Изменить выбранную клетку?';
    }
    if (_selectedTool == 7) {
      for (final cell in _roadPreview) {
        final error = game.map.placementError(cell, 7);
        if (error != null) return error;
      }
      final cost = _roadPreview.length * SettlementMap.buildingCosts[7];
      if (game.map.market.materials < cost) {
        return 'Недостаточно материалов для всей дороги';
      }
      return 'Дорожных клеток: ${_roadPreview.length} · стоимость $cost мат.';
    }
    final error = game.map.placementError(_previewCell!, _selectedTool,
        name: _selectedBuildingName);
    if (error != null) return error;
    if (_selectedBuildingName == 'Завод' ||
        _selectedBuildingName == 'Каменоломня') {
      final radius = _selectedBuildingName == 'Завод' ? '4,5' : '2,5';
      final nearby = game.map
          .industrialResidentsInRange(_previewCell!, _selectedBuildingName!);
      return 'Радиус воздействия $radius клетки · жителей под сильным воздействием: $nearby. Круг показывает зону, зелень смягчает эффект.';
    }
    return 'Место подходит для строительства';
  }

  bool get _canConfirm {
    if (_previewCell == null || !game.isLoaded) return false;
    if (_movingCell != null) {
      return game.map.canMove(_movingCell!, _previewCell!);
    }
    if (_selectedTool >= 12) {
      return game.map.terrainPlacementError(_previewCell!) == null;
    }
    if (_selectedTool == 7) {
      return _roadPreview.isNotEmpty &&
          _roadPreview
              .every((cell) => game.map.placementError(cell, 7) == null) &&
          game.map.market.materials >=
              _roadPreview.length * SettlementMap.buildingCosts[7];
    }
    return game.map.placementError(_previewCell!, _selectedTool,
            name: _selectedBuildingName) ==
        null;
  }

  void _confirmPlacement() {
    if (!_canConfirm) return;
    final cell = _previewCell!;
    final continuation = _buildingAfterZoning;
    if (_movingCell != null) {
      game.map.moveBuilding(_movingCell!, cell);
    } else if (_selectedTool >= 12) {
      game.map.paintTerrain(cell, _selectedTool - 12);
    } else if (_selectedTool == 7) {
      game.map.placeRoadBatch(_roadPreview);
    } else {
      game.map.placeBuilding(cell, _selectedTool, name: _selectedBuildingName);
    }
    game.audio.play('build');
    if (_movingCell == null) game.courseBuilt(_selectedTool);
    game.refreshFromMap();
    unawaited(game.save());
    setState(_cancelPlacement);
    if (continuation != null) {
      setState(() {
        _selectedTool = continuation.tool;
        _selectedBuildingName = continuation.name;
        _placing = true;
        _previewCell = cell;
        _syncPreview();
      });
      game.courseToolSelected(continuation.tool);
    }
  }

  void _performAdvice(_Advice advice) {
    if (advice.course) {
      _courseAction();
    } else if (advice.district != null) {
      _showDistrictDetails(
          context, game, game.map.districtLife.districts[advice.district!]);
    } else if (advice.tool != null && game.course.canUse(advice.tool!)) {
      game.requestedTool.value = advice.tool;
    } else if (advice.panel == 'Цели') {
      _showCityGoals(context, game);
    } else if (advice.panel != null) {
      _showCivilizationPanel(context, game, advice.panel!);
    }
  }
}

class SettlementGame extends FlameGame {
  late SettlementMap map;
  final Camera3DState camera3D = Camera3DState();
  final GameAudio audio = GameAudio();
  BeginnerCourse course = BeginnerCourse();
  final ValueNotifier<int> courseRevision = ValueNotifier(0);
  bool hasSavedCity = false;
  final ValueNotifier<List<String>> alerts = ValueNotifier(const []);
  final ValueNotifier<bool> threeDPreview = ValueNotifier(false);

  void toggle3DPreview() {
    if (!isLoaded) return;
    map.use3DPreview = !map.use3DPreview;
    threeDPreview.value = map.use3DPreview;
    camera.viewfinder.angle = 0;
    camera.viewfinder.position = Vector2.zero();
    if (map.use3DPreview) {
      camera3D.reset();
    }
    _overviewFitPending = true;
    uiRevision.value++;
  }

  void tilt3DCamera(double delta) {
    if (map.use3DPreview) camera3D.tilt(delta);
  }

  void _refreshAlerts() {
    final population = map.people.localResidents.length;
    final homes = map._buildings.where((b) => b.kind == 0).length;
    final next = <String>[
      if (map.market.availableFood < population)
        'Запас еды заканчивается. Проверьте фермы.',
      if ((map.market.lastCycle['householdsWithoutFood'] ?? 0) > 0)
        '${map.market.lastCycle['householdsWithoutFood']!.round()} жителей не смогли купить еду. Проверьте доступ и доходы.',
      if (map.market.materials < 12)
        'Мало стройматериалов. Проверьте экономику.',
      if (map.people.localResidents.any((r) =>
          r.age >= ResidentAge.adult &&
          r.age < ResidentAge.senior &&
          r.job == 'Безработный'))
        'Есть взрослые без работы. Нужны вакансии и подходящие здания.',
      if (population >= homes * 4) 'В городе заканчиваются места для жилья.',
      if (map.pendingDecisions.isNotEmpty) 'Город ждёт вашего решения.',
    ];
    if (!listEquals(next, alerts.value)) alerts.value = next;
  }

  void refreshCourse({bool saveProgress = true}) {
    map.tutorialCell =
        switch (course.active ? course.step : CourseStep.complete) {
      CourseStep.placeFarm => map.findCourseCell(1),
      CourseStep.placeRoad => map.findCourseCell(7),
      _ => null,
    };
    tutorialCompleted = !course.active;
    courseRevision.value++;
    if (saveProgress) unawaited(save());
  }

  void startCourse([CourseStep step = CourseStep.inspect]) {
    course.restart(step);
    refreshCourse();
    requestedTool.value = -1;
  }

  void advanceCourse(CourseStep expected, CourseStep next) {
    if (course.advance(expected, next)) refreshCourse();
  }

  void courseToolSelected(int tool) {
    if (tool == 1) advanceCourse(CourseStep.chooseFarm, CourseStep.placeFarm);
  }

  void courseBuilt(int tool) {
    if (tool == 1) advanceCourse(CourseStep.placeFarm, CourseStep.reviewFood);
    if (tool == 7) advanceCourse(CourseStep.placeRoad, CourseStep.claim);
  }

  void claimCourseReward() {
    if (!course.active || course.step != CourseStep.claim) return;
    if (!course.rewardClaimed) {
      map.market.materials = math.min(
          map.market.materialStorageCapacity, map.market.materials + 5);
      course.rewardClaimed = true;
    }
    advanceCourse(CourseStep.claim, CourseStep.complete);
    refreshFromMap();
  }

  void focusPoint(IsometricPoint point) {
    if (map.use3DPreview) {
      final grid = IsometricGrid(
        columns: SettlementMap.columns,
        rows: SettlementMap.rows,
        tileWidth: SettlementMap.tileW,
        tileHeight: SettlementMap.tileH,
      ).worldToGrid(point);
      final projected = Camera3DProjection(camera3D).project(
        grid.x,
        grid.y,
        0,
        centerColumn: (SettlementMap.columns ~/ 2).toDouble(),
        centerRow: (SettlementMap.rows ~/ 2).toDouble(),
      );
      const zoom = .95;
      camera.viewfinder.position =
          Vector2(projected.x, projected.y - size.y * .12 / zoom);
      camera.viewfinder.zoom = zoom;
      return;
    }
    final origin =
        map.cellCenter(SettlementMap.columns ~/ 2, SettlementMap.rows ~/ 2);
    const zoom = 1.05;
    // Leave the centre of the map below the guide available for tapping.
    final offset = _screenVectorToWorld(0, size.y * .12 / zoom);
    camera.viewfinder.position =
        Vector2(point.x - origin.x - offset.x, point.y - origin.y - offset.y);
    camera.viewfinder.zoom = zoom;
  }

  final ValueNotifier<ResidentMetrics> residents = ValueNotifier(
    const ResidentMetrics(
        population: 8,
        children: 0,
        adults: 8,
        elders: 0,
        couples: 0,
        familyLines: 8,
        generations: 1),
  );
  final ValueNotifier<EconomyMetrics> economy = ValueNotifier(
    const EconomyMetrics(
        food: 45,
        fish: 0,
        meat: 0,
        materials: 28,
        goods: 18,
        treasury: 0,
        taxRate: .08,
        tradeVolume: 0),
  );
  final ValueNotifier<WorldState> worldState =
      ValueNotifier(WorldState.initial());
  final ValueNotifier<CivilizationSimulation> civilization =
      ValueNotifier(CivilizationSimulation());
  final ValueNotifier<List<int>> districtShares =
      ValueNotifier(const [40, 20, 20, 20]);
  final ValueNotifier<List<String>> events = ValueNotifier(const []);
  final ValueNotifier<bool> pauseState = ValueNotifier(false);
  final ValueNotifier<int> speedIndex = ValueNotifier(0);
  final ValueNotifier<int> uiRevision = ValueNotifier(0);
  final ValueNotifier<int?> requestedTool = ValueNotifier(null);
  static const speeds = [1.0, 2.0, 4.0];
  double _refreshTimer = 0;
  double _saveTimer = 0;
  String _lastNotice = '';
  GameSaveRepository? _saveRepository;
  Map<String, dynamic>? _legacyHtmlSave;
  bool _saving = false;
  bool _saveAgain = false;
  bool _overviewFitPending = true;
  bool tutorialCompleted = false;
  bool hintsEnabled = true;

  @override
  Color backgroundColor() => const Color(0xff183b3b);

  @override
  Future<void> onLoad() async {
    camera.viewfinder.zoom = .82;
    try {
      _saveRepository = GameSaveRepository(
        kIsWeb ? WebSaveFileStore() : await IoSaveFileStore.create(),
      );
    } catch (_) {
      // The scene remains playable on platforms without app-private storage.
    }
    images.prefix = 'assets/';
    // Build the city from live isometric tiles and objects. The old screenshot
    // background made the world look like a flat picture with sprites on top.
    map = SettlementMap(camera3D: camera3D);
    final previous = await _saveRepository?.load();
    if (previous != null) {
      hasSavedCity = true;
      map.restore(previous);
      _legacyHtmlSave = previous.legacyHtmlSave;
      tutorialCompleted = previous.payload['tutorialCompleted'] == true;
      hintsEnabled = previous.payload['hintsEnabled'] != false;
      audio.restore(previous.payload['audio']);
      course = BeginnerCourse.fromJson(previous.payload['beginnerCourse'],
          legacyCompleted: tutorialCompleted);
    }
    refreshCourse(saveProgress: false);
    world.add(map);
    _overviewFitPending = true;
  }

  @override
  void update(double dt) {
    if (pauseState.value) {
      super.update(0);
      return;
    }
    super.update(dt * speeds[speedIndex.value]);
    if (!isLoaded) return;
    if (_overviewFitPending && size.x > 0 && size.y > 0) {
      _overviewFitPending = false;
      resetCamera();
    }
    if (course.tick(dt * speeds[speedIndex.value])) courseRevision.value++;
    final notice =
        '${map.pendingDecisions.join(',')}/${map.scenario.status.name}';
    if (notice != _lastNotice) {
      if (map.pendingDecisions.isNotEmpty ||
          map.scenario.status != ScenarioStatus.running) {
        audio.play('notice');
      }
      _lastNotice = notice;
    }
    _saveTimer += dt * speeds[speedIndex.value];
    if (_saveTimer >= 30) {
      _saveTimer = 0;
      unawaited(save());
    }
    _refreshTimer += dt;
    if (_refreshTimer >= .5) {
      _refreshTimer = 0;
      _refreshAlerts();
      residents.value = map.people.metrics;
      economy.value = map.market.metrics;
      worldState.value = map.climate;
      civilization.value = map.civilization;
      districtShares.value = map.districtShares;
      events.value = map.recentEvents.take(4).toList(growable: false);
    }
  }

  void pan(double dx, double dy) {
    final zoom = camera.viewfinder.zoom;
    final delta = _screenVectorToWorld(dx, dy);
    final current = camera.viewfinder.position;
    camera.viewfinder.position =
        Vector2(current.x - delta.x / zoom, current.y - delta.y / zoom);
  }

  Vector2 _screenVectorToWorld(double dx, double dy) {
    final angle = -camera.viewfinder.angle;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    return Vector2(cosine * dx - sine * dy, sine * dx + cosine * dy);
  }

  void rotateView(double radians, {double? screenX, double? screenY}) {
    if (!radians.isFinite) return;
    if (map.use3DPreview) {
      camera3D.orbit(radians);
      return;
    }
    final zoom = camera.viewfinder.zoom;
    final x = (screenX ?? size.x / 2) - size.x / 2;
    final y = (screenY ?? size.y / 2) - size.y / 2;
    final worldOffset = _screenVectorToWorld(x / zoom, y / zoom);
    final anchor = camera.viewfinder.position + worldOffset;
    camera.viewfinder.angle += radians;
    final rotatedOffset = _screenVectorToWorld(x / zoom, y / zoom);
    camera.viewfinder.position = anchor - rotatedOffset;
  }

  void zoom(double factor) {
    zoomAt(factor, size.x / 2, size.y / 2);
  }

  void zoomAt(double factor, double screenX, double screenY) {
    if (!factor.isFinite ||
        factor <= 0 ||
        !size.x.isFinite ||
        !size.y.isFinite) {
      return;
    }
    final oldZoom = camera.viewfinder.zoom;
    final nextZoom = (oldZoom * factor).clamp(.1, 2.2).toDouble();
    if (nextZoom == oldZoom) return;
    final offsetX = screenX - size.x / 2;
    final offsetY = screenY - size.y / 2;
    final center = camera.viewfinder.position;
    final offset = _screenVectorToWorld(offsetX, offsetY);
    final anchorX = center.x + offset.x / oldZoom;
    final anchorY = center.y + offset.y / oldZoom;
    camera.viewfinder.position =
        Vector2(anchorX - offset.x / nextZoom, anchorY - offset.y / nextZoom);
    camera.viewfinder.zoom = nextZoom;
  }

  void resetCamera() {
    camera.viewfinder.angle = 0;
    if (size.x <= 0 || size.y <= 0) {
      camera.viewfinder.position = Vector2.zero();
      camera.viewfinder.zoom = .82;
      return;
    }
    if (map.use3DPreview) {
      camera3D.reset();
      final projection = Camera3DProjection(camera3D);
      final centerColumn = (SettlementMap.columns ~/ 2).toDouble();
      final centerRow = (SettlementMap.rows ~/ 2).toDouble();
      final corners = [
        projection.project(-.5, -.5, 0,
            centerColumn: centerColumn, centerRow: centerRow),
        projection.project(SettlementMap.columns - .5, -.5, 0,
            centerColumn: centerColumn, centerRow: centerRow),
        projection.project(-.5, SettlementMap.rows - .5, 0,
            centerColumn: centerColumn, centerRow: centerRow),
        projection.project(
            SettlementMap.columns - .5, SettlementMap.rows - .5, 0,
            centerColumn: centerColumn, centerRow: centerRow),
      ];
      final minX = corners.map((p) => p.x).reduce(math.min);
      final maxX = corners.map((p) => p.x).reduce(math.max);
      final minY = corners.map((p) => p.y).reduce(math.min);
      final maxY = corners.map((p) => p.y).reduce(math.max);
      camera.viewfinder.position =
          Vector2((minX + maxX) / 2, (minY + maxY) / 2);
      camera.viewfinder.zoom = math
          .min((size.x - 48) / (maxX - minX), (size.y - 112) / (maxY - minY))
          .clamp(.1, 2.2)
          .toDouble();
      return;
    }
    camera.viewfinder.position = Vector2.zero();
    final bounds = map.overviewBounds;
    final fitWidth = math.max(1.0, size.x - 48);
    final fitHeight = math.max(1.0, size.y - 112);
    camera.viewfinder.zoom = math
        .min(
          fitWidth / bounds.width,
          fitHeight / bounds.height,
        )
        .clamp(.1, 2.2)
        .toDouble();
  }

  void focusMapOverview(Offset point, Size overviewSize) {
    if (overviewSize.width <= 0 || overviewSize.height <= 0) return;
    final bounds = map.overviewBounds;
    final x = (point.dx / overviewSize.width).clamp(0.0, 1.0);
    final y = (point.dy / overviewSize.height).clamp(0.0, 1.0);
    camera.viewfinder.position =
        Vector2(bounds.left + bounds.width * x, bounds.top + bounds.height * y);
  }

  void focusIssueSource(MapInspection inspection) {
    final column = inspection.issueColumn;
    final row = inspection.issueRow;
    if (column == null || row == null) return;
    map.highlightedIssueCell = GridCell(column, row);
    map.mapLayer = inspection.issueLayer ?? CityMapLayer.none;
    focusPoint(map.cellCenter(column, row));
    refreshFromMap();
  }

  void togglePause() => pauseState.value = !pauseState.value;

  void cycleSpeed() =>
      speedIndex.value = (speedIndex.value + 1) % speeds.length;

  void refreshFromMap() {
    if (!isLoaded) return;
    _refreshAlerts();
    uiRevision.value++;
    residents.value = map.people.metrics;
    economy.value = map.market.metrics;
    worldState.value = map.climate;
    civilization.value = map.civilization;
    districtShares.value = map.districtShares;
    events.value = map.recentEvents.take(4).toList(growable: false);
  }

  Future<void> save() async {
    final repository = _saveRepository;
    if (repository == null || !isLoaded) return;
    if (_saving) {
      _saveAgain = true;
      return;
    }
    _saving = true;
    try {
      do {
        _saveAgain = false;
        await repository.save(snapshot());
        hasSavedCity = true;
      } while (_saveAgain);
    } catch (error) {
      events.value = ['Не удалось сохранить игру: $error', ...events.value]
          .take(4)
          .toList();
    } finally {
      _saving = false;
    }
  }

  GameSave snapshot() => GameSave(
        schemaVersion: GameSave.currentSchemaVersion,
        savedAtUtc: DateTime.now().toUtc(),
        payload: <String, dynamic>{
          ...map.toJson(),
          'tutorialCompleted': tutorialCompleted,
          'hintsEnabled': hintsEnabled,
          'audio': audio.toJson(),
          'beginnerCourse': course.toJson(),
        },
        legacyHtmlSave: _legacyHtmlSave,
      );

  GameSaveRepository? slotRepository(int slot) {
    final repository = _saveRepository;
    return repository == null
        ? null
        : GameSaveRepository(repository.store, slot: slot);
  }

  Future<void> saveSlot(int slot) async {
    final repository = slotRepository(slot);
    if (repository == null || !isLoaded) {
      throw StateError('Хранилище недоступно');
    }
    await repository.save(snapshot());
  }

  Future<void> switchCity(GameSave? saveData,
      {ScenarioKind scenario = ScenarioKind.free}) async {
    if (!isLoaded) {
      throw StateError('Хранилище недоступно');
    }
    final wasPaused = pauseState.value;
    pauseState.value = true;
    try {
      while (_saving) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      await save();
      final next = SettlementMap(camera3D: camera3D);
      if (saveData != null) next.restore(saveData);
      if (saveData == null) next.scenario = CityScenario(kind: scenario);
      world.remove(map);
      map = next;
      threeDPreview.value = false;
      world.add(map);
      _legacyHtmlSave = saveData?.legacyHtmlSave;
      tutorialCompleted = saveData?.payload['tutorialCompleted'] == true;
      if (saveData != null) {
        hintsEnabled = saveData.payload['hintsEnabled'] != false;
      }
      course = saveData == null
          ? BeginnerCourse()
          : BeginnerCourse.fromJson(saveData.payload['beginnerCourse'],
              legacyCompleted: tutorialCompleted);
      if (saveData != null) audio.restore(saveData.payload['audio']);
      _saveTimer = 0;
      camera.viewfinder.position = Vector2.zero();
      camera.viewfinder.angle = 0;
      _overviewFitPending = true;
      camera.viewfinder.zoom = .82;
      refreshFromMap();
      refreshCourse(saveProgress: false);
      requestedTool.value = -1;
      await save();
    } finally {
      pauseState.value = wasPaused;
    }
  }

  IsometricPoint? _worldAtScreen(Offset point) {
    if (!isLoaded) return null;
    final zoom = camera.viewfinder.zoom;
    final screenDx = (point.dx - size.x / 2) / zoom;
    final screenDy = (point.dy - size.y / 2) / zoom;
    if (map.use3DPreview) {
      final projectedX = camera.viewfinder.position.x + screenDx;
      final projectedY = camera.viewfinder.position.y + screenDy;
      final grid = Camera3DProjection(camera3D).unprojectGround(
        projectedX,
        projectedY,
        centerColumn: (SettlementMap.columns ~/ 2).toDouble(),
        centerRow: (SettlementMap.rows ~/ 2).toDouble(),
      );
      final column = grid.column.round(), row = grid.row.round();
      if (column < 0 ||
          column >= SettlementMap.columns ||
          row < 0 ||
          row >= SettlementMap.rows) {
        return null;
      }
      return map.cellCenter(column, row);
    }
    final offset = _screenVectorToWorld(screenDx, screenDy);
    final worldX = camera.viewfinder.position.x + offset.x;
    final worldY = camera.viewfinder.position.y + offset.y;
    final origin =
        map.cellCenter(SettlementMap.columns ~/ 2, SettlementMap.rows ~/ 2);
    return IsometricPoint(worldX + origin.x, worldY + origin.y);
  }

  bool placeAtScreen(Offset point, int kind, {String? name}) {
    final cell = cellAtScreen(point);
    if (cell == null) return false;
    if (kind >= 12) return map.paintTerrain(cell, kind - 12);
    return map.placeBuilding(cell, kind, name: name);
  }

  GridCell? cellAtScreen(Offset point) {
    final world = _worldAtScreen(point);
    if (world == null) return null;
    return IsometricGrid(
      columns: SettlementMap.columns,
      rows: SettlementMap.rows,
      tileWidth: SettlementMap.tileW,
      tileHeight: SettlementMap.tileH,
    ).cellAt(world);
  }

  MapInspection inspectResident(ResidentAgent resident) {
    final activity = switch (resident.activity) {
      ResidentActivity.atHome => 'дома',
      ResidentActivity.working => 'на работе',
      ResidentActivity.waitingAtBusStop => 'ждёт автобус',
      ResidentActivity.ridingBus => 'едет в автобусе',
      ResidentActivity.walking => resident.travelingToWork
          ? 'идёт на работу'
          : resident.returningHome
              ? 'возвращается домой'
              : 'идёт по городу',
      ResidentActivity.wandering => 'гуляет по городу',
    };
    final job = resident.job ?? 'пока без профессии';
    final assignedWorkplace = resident.workplaceId == null
        ? null
        : map.people.sites
            .where((site) => site.mapId == resident.workplaceId)
            .firstOrNull;
    final destination = resident.target?.role ??
        (resident.onShift ? resident.workSite?.role : assignedWorkplace?.role);
    final needs = [
      if (resident.needs.hunger >= .65) 'еда',
      if (resident.needs.thirst >= .65) 'вода',
      if (resident.needs.shelter >= .65) 'отдых дома',
    ];
    _Building? nearest(bool Function(_Building) matches) {
      final home = resident.homePosition ?? resident.position;
      final options = map._buildings.where(matches).toList()
        ..sort((a, b) {
          final pa = map.cellCenter(a.column, a.row);
          final pb = map.cellCenter(b.column, b.row);
          final da = math.pow(pa.x - home.x, 2) + math.pow(pa.y - home.y, 2);
          final db = math.pow(pb.x - home.x, 2) + math.pow(pb.y - home.y, 2);
          return da.compareTo(db);
        });
      return options.firstOrNull;
    }

    String? issueTitle;
    String? issueText;
    int? issueColumn, issueRow;
    String? issuePanelTitle;
    CityMapLayer? issueLayer;
    void pointTo(_Building? building, String label, CityMapLayer layer) {
      issueTitle = label;
      issuePanelTitle =
          layer == CityMapLayer.workplaces ? 'Экономика' : 'Население';
      issueLayer = layer;
      if (building != null) {
        issueColumn = building.column;
        issueRow = building.row;
      }
    }

    if (resident.needs.hunger >= .65) {
      issueText =
          'Проблема: житель голодает. Проверьте еду, кошелёк и доступ к рынку.';
      final foodSource = nearest((b) => b.kind == 1 || b.kind == 2);
      if (foodSource != null) {
        pointTo(foodSource, 'Показать ближайшую точку еды',
            CityMapLayer.workplaces);
      } else {
        issueTitle = 'Открыть экономику';
        issuePanelTitle = 'Экономика';
      }
    } else if (resident.needs.thirst >= .65) {
      issueText =
          'Проблема: жителю не хватает воды. Проверьте доступность городских служб.';
      final water = map.people.sites
          .where((site) => site.role.contains('вод'))
          .firstOrNull;
      final cell = water == null ? null : map.cellAtPosition(water.position);
      if (cell != null) {
        issueTitle = 'Показать источник воды';
        issueColumn = cell.column;
        issueRow = cell.row;
        issuePanelTitle = 'Здоровье';
      } else {
        issueTitle = 'Открыть здоровье';
        issuePanelTitle = 'Здоровье';
      }
    } else if (resident.needs.shelter >= .65) {
      issueText = 'Проблема: жителю нужен отдых или подходящее жильё.';
      final homeCell = resident.homePosition == null
          ? null
          : map.cellAtPosition(resident.homePosition!);
      final nearestHome = nearest((b) => b.kind == 0);
      issueTitle = 'Показать жильё';
      issuePanelTitle = 'Население';
      issueLayer = CityMapLayer.housing;
      issueColumn = homeCell?.column ?? nearestHome?.column;
      issueRow = homeCell?.row ?? nearestHome?.row;
    } else if (resident.age >= ResidentAge.adult &&
        resident.age < ResidentAge.senior &&
        (resident.job == null || resident.job == 'Безработный')) {
      issueText =
          'Проблема: у жителя нет работы и заработка. Нужна подходящая вакансия и дорога.';
      final work = nearest((b) =>
          const {1, 2, 3, 5, 6, 8, 9}.contains(b.kind) ||
          b.name == 'Каменоломня' ||
          b.name == 'Завод');
      if (work != null) {
        pointTo(
            work, 'Показать ближайшее рабочее здание', CityMapLayer.workplaces);
      } else {
        issueTitle = 'Открыть население';
        issuePanelTitle = 'Население';
        issueLayer = CityMapLayer.workplaces;
      }
    } else if (resident.sick || resident.health < .6) {
      issueText =
          'Проблема: здоровье ухудшилось. Проверьте медицинские службы и экологию.';
      final service = nearest((b) =>
          b.kind == 5 || (b.name?.toLowerCase().contains('больниц') ?? false));
      if (service != null) {
        pointTo(service, 'Показать ближайшую службу', CityMapLayer.workplaces);
        issuePanelTitle = 'Здоровье';
      } else {
        issueTitle = 'Открыть здоровье';
        issuePanelTitle = 'Здоровье';
      }
    }
    final industrialIssue = map.industrialSourceAffecting(resident);
    final industrialSource = industrialIssue?.$1;
    if (issueTitle == null &&
        industrialSource != null &&
        resident.happiness < .7) {
      issueText =
          'Проблема: шум и загрязнение от ${industrialSource.name?.toLowerCase() ?? 'производства'} рядом с домом.';
      pointTo(industrialSource, 'Показать источник: ${industrialSource.name}',
          CityMapLayer.noise);
      issuePanelTitle = 'Население';
    }
    return MapInspection(
      key: 'resident-${resident.id}',
      residentId: resident.id,
      icon: Icons.person,
      title: resident.name,
      summary:
          '${resident.age.floor()} лет · $job · $activity${destination == null ? '' : ' · цель: $destination'}',
      influence: issueText ??
          'Можно задать предпочтительную профессию взрослому жителю. Она обновится в следующем экономическом цикле.',
      panelTitle: 'Население',
      issueTitle: issueTitle,
      issueColumn: issueColumn,
      issueRow: issueRow,
      issueLayer: issueLayer,
      issuePanelTitle: issuePanelTitle,
      details:
          'Кошелёк ${resident.wallet.toStringAsFixed(1)} монет · здоровье ${(resident.health * 100).round()}% · настроение ${(resident.happiness * 100).round()}%\n${needs.isEmpty ? 'Срочных потребностей нет' : 'Нужны: ${needs.join(', ')}'}${resident.job == 'Безработный' ? '\nНет подходящей свободной вакансии. Проверьте профессию и рабочие здания.' : ''}${issueText == null ? '' : '\n$issueText'}',
    );
  }

  MapInspection? inspectAtScreen(Offset point) {
    final buildingHit = map.use3DPreview ? _buildingAt3DScreen(point) : null;
    final world = buildingHit == null
        ? _worldAtScreen(point)
        : map.cellCenter(buildingHit.column, buildingHit.row);
    if (world == null) return null;
    final residents =
        map.people.localResidents.where((resident) => !resident.onBus);
    ResidentAgent? closestResident;
    var nearestResidentDistance = double.infinity;
    for (final resident in residents) {
      final distance = math.sqrt(math.pow(resident.position.x - world.x, 2) +
          math.pow(resident.position.y - world.y, 2));
      if (distance < nearestResidentDistance) {
        closestResident = resident;
        nearestResidentDistance = distance;
      }
    }
    if (buildingHit == null &&
        closestResident != null &&
        nearestResidentDistance <= 10) {
      return inspectResident(closestResident);
    }

    final mapOrigin =
        map.cellCenter(SettlementMap.columns ~/ 2, SettlementMap.rows ~/ 2);
    final canvasPoint = Offset(world.x - mapOrigin.x, world.y - mapOrigin.y);
    for (final building in map._buildings.reversed) {
      if (buildingHit != null &&
          (building.column != buildingHit.column ||
              building.row != buildingHit.row)) {
        continue;
      }
      final center = map.cellCenter(building.column, building.row);
      final dx = (canvasPoint.dx - center.x).abs();
      final dy = canvasPoint.dy - center.y;
      if (building.kind == 7) {
        final insideRoad = dx / (SettlementMap.tileW / 2) +
                dy.abs() / (SettlementMap.tileH / 2) <=
            1;
        if (!insideRoad) continue;
      }
      final isTall = const {0, 2, 3, 5, 6}.contains(building.kind);
      final top = isTall
          ? -92.0
          : building.kind == 11
              ? -29.0
              : -35.0;
      final rightReach = building.kind == 8 ? 31.0 : 24.0;
      if (dx > rightReach || dy < top || dy > 20) continue;

      final kind = building.kind;
      final names = const [
        'Жилой дом',
        'Ферма',
        'Рынок',
        'Инфраструктура',
        'Парк',
        'Городская служба',
        'Уникальное здание',
        'Дорога',
        'Рыбная пристань',
        'Животноводческая ферма',
        'Склад',
        'Остановка',
      ];
      final summaries = const [
        'Даёт жильё семьям. Новые жители заселяются автоматически.',
        'Производит еду; выпуск зависит от фермеров, сезона и технологий.',
        'Обменивает излишки и приносит доход в городскую казну.',
        'Поддерживает развитие города и работу его служб.',
        'Место отдыха; зелёные зоны помогают благополучию города.',
        'Поддерживает городские услуги и безопасность жителей.',
        'Особое здание для развития цивилизации.',
        'Соединяйте дорожные клетки: по связной сети движется транспорт.',
        'Назначает рыбаков и пополняет запасы рыбы.',
        'Назначает скотников и производит мясо.',
        'Увеличивает вместимость городских запасов.',
        'Посадка работает, когда остановки соединены дорогами в маршрут.',
      ];
      final influence = const [
        'Влияйте через доступное жильё, здоровье и настроение жителей. Подробности — во вкладке «Население».',
        'Смотрите запасы еды в «Экономике»; число ферм и урожай влияют на производство.',
        'В «Экономике» регулируйте налоги, тарифы и приоритеты складов.',
        'Развитие государства и городских служб доступно в «Управлении».',
        'Благополучие и праздники города смотрите во вкладке «Культура».',
        'Состояние жителей — в «Здоровье»; городские решения — в «Управлении».',
        'Развитие города и новые решения доступны во вкладке «Управлении».',
        'Прокладывайте соседние дорожные клетки. Готовые главные улицы менять не нужно.',
        'Следите за запасами и торговлей во вкладке «Экономика».',
        'Следите за запасами и торговлей во вкладке «Экономика».',
        'Доли еды, материалов и других ресурсов меняются в «Экономике».',
        'Маршрут и стоимость проезда настраиваются во вкладке «Экономика».',
      ];
      final panelTitles = const [
        'Население',
        'Экономика',
        'Экономика',
        'Управление',
        'Культура',
        'Здоровье',
        'Управление',
        'Строительство',
        'Экономика',
        'Экономика',
        'Экономика',
        'Экономика',
      ];
      final siteCenter = map.cellCenter(building.column, building.row);
      final workers = map.people.localResidents.where((resident) {
        final site = resident.workSite;
        return site != null &&
            (site.position.x - siteCenter.x).abs() < 1 &&
            (site.position.y - siteCenter.y).abs() < 1;
      }).toList();
      final progress = map._constructionProgress[
          building.row * SettlementMap.columns + building.column];
      return MapInspection(
        key: 'building-${building.column}-${building.row}',
        column: building.column,
        row: building.row,
        canToggle:
            const {1, 2, 5, 8, 9, 10}.contains(kind) || building.name != null,
        enabled: map.isBuildingEnabled(building.column, building.row),
        icon: kind == 7
            ? Icons.add_road
            : building.name == 'Каменоломня'
                ? Icons.landscape
                : building.name == 'Завод'
                    ? Icons.factory
                    : Icons.apartment,
        title: building.name ?? names[kind],
        summary: switch (building.name) {
          'Школа' => 'Помогает жителям получать образование.',
          'Колледж' => 'Развивает образование жителей и исследования.',
          'Университет' => 'Поддерживает высшее образование и исследования.',
          'Больница' => 'Помогает лечить заболевших жителей.',
          'Полицейский участок' => 'Помогает бороться с преступностью.',
          'Пожарная часть' => 'Помогает предотвращать и тушить пожары.',
          'Транспортное депо' => 'Поддерживает развитие городского транспорта.',
          'Памятник' => 'Поддерживает культурное развитие города.',
          'Каменоломня' => 'Добывает стройматериалы силами строителей.',
          'Завод' =>
            'Производит товары из сырья, но шумит и загрязняет воздух.',
          _ => summaries[kind],
        },
        influence: building.name == 'Каменоломня'
            ? 'Даёт стройматериалы. Для работы нужны жители со строительной профессией.'
            : building.name == 'Завод'
                ? 'Использует стройматериалы для товаров. Шум и дым ухудшают настроение жителей рядом.'
                : influence[kind],
        panelTitle: switch (building.name) {
          'Школа' || 'Колледж' || 'Университет' => 'Образование',
          'Больница' => 'Здоровье',
          'Полицейский участок' || 'Пожарная часть' => 'Безопасность',
          'Памятник' => 'Культура',
          'Каменоломня' => 'Экономика',
          'Завод' => 'Экономика',
          'Транспортное депо' => 'Экономика',
          _ => panelTitles[kind],
        },
        details: !map.isBuildingEnabled(building.column, building.row)
            ? 'Работа приостановлена'
            : progress != null
                ? 'Строится · ${workers.isNotEmpty ? 'работников: ${workers.length}' : 'рабочие назначаются автоматически'}'
                : 'Назначено работников: ${workers.length}${workers.isEmpty ? '' : ' · ${workers.take(4).map((r) => r.name).join(', ')}'}',
      );
    }
    final cell = IsometricGrid(
      columns: SettlementMap.columns,
      rows: SettlementMap.rows,
      tileWidth: SettlementMap.tileW,
      tileHeight: SettlementMap.tileH,
    ).cellAt(world);
    if (cell != null &&
        SettlementMap.isPermanentRoadCell(cell.column, cell.row)) {
      return MapInspection(
        key: 'avenue-${cell.column}-${cell.row}',
        icon: Icons.add_road,
        title: 'Главная улица',
        summary:
            'Готовая дорога: жители и городской транспорт пользуются ею автоматически.',
        influence:
            'Не стройте поверх улицы. Новые здания ставьте рядом, а дополнительные дороги соединяйте с дорожной сетью.',
        details: 'Готовая инфраструктура',
        panelTitle: 'Строительство',
      );
    }
    return null;
  }

  GridCell? _buildingAt3DScreen(Offset point) {
    final zoom = camera.viewfinder.zoom;
    final projectedX =
        camera.viewfinder.position.x + (point.dx - size.x / 2) / zoom;
    final projectedY =
        camera.viewfinder.position.y + (point.dy - size.y / 2) / zoom;
    final projection = Camera3DProjection(camera3D);
    final centerColumn = (SettlementMap.columns ~/ 2).toDouble();
    final centerRow = (SettlementMap.rows ~/ 2).toDouble();
    GridCell? selected;
    var selectedDepth = double.negativeInfinity;
    for (final building in map._buildings) {
      if (building.kind == 7) continue;
      final base = (map._elevationOverrides[
                  building.row * SettlementMap.columns + building.column] ??
              0) *
          .16;
      final height = switch (building.kind) {
        0 => 1.35,
        1 => .55,
        2 => .82,
        3 => .95,
        4 => .2,
        5 => .95,
        6 => 1.7,
        8 || 9 => .58,
        10 => .62,
        11 => .35,
        _ => .7,
      };
      final x0 = building.column - .36, x1 = building.column + .36;
      final y0 = building.row - .36, y1 = building.row + .36;
      final points = [
        (x0, y0, base),
        (x1, y0, base),
        (x1, y1, base),
        (x0, y1, base),
        (x0, y0, base + height),
        (x1, y0, base + height),
        (x1, y1, base + height),
        (x0, y1, base + height),
      ].map((v) => projection.project(v.$1, v.$2, v.$3,
          centerColumn: centerColumn, centerRow: centerRow));
      final hull = _convexHull(
          points.map((p) => Offset(p.x, p.y)).toList(growable: false));
      final path = Path()..addPolygon(hull, true);
      if (path.contains(Offset(projectedX, projectedY))) {
        final depth = projection
            .project(building.column.toDouble(), building.row.toDouble(),
                base + height / 2,
                centerColumn: centerColumn, centerRow: centerRow)
            .depth;
        if (depth > selectedDepth) {
          selectedDepth = depth;
          selected = GridCell(building.column, building.row);
        }
      }
    }
    return selected;
  }

  List<Offset> _convexHull(List<Offset> points) {
    points.sort(
        (a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
    if (points.length <= 3) return points;
    double cross(Offset a, Offset b, Offset c) =>
        (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
    final lower = <Offset>[];
    for (final point in points) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, point) <= 0) {
        lower.removeLast();
      }
      lower.add(point);
    }
    final upper = <Offset>[];
    for (final point in points.reversed) {
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, point) <= 0) {
        upper.removeLast();
      }
      upper.add(point);
    }
    return [...lower.take(lower.length - 1), ...upper.take(upper.length - 1)];
  }

  @override
  void onRemove() {
    audio.dispose();
    residents.dispose();
    economy.dispose();
    worldState.dispose();
    civilization.dispose();
    districtShares.dispose();
    events.dispose();
    pauseState.dispose();
    speedIndex.dispose();
    uiRevision.dispose();
    threeDPreview.dispose();
    requestedTool.dispose();
    courseRevision.dispose();
    super.onRemove();
  }
}

class _Building {
  const _Building(this.column, this.row, this.kind,
      {this.visible = false, this.name});
  final int column, row, kind;
  final bool visible;
  final String? name;
}

class _MapUndoEntry {
  const _MapUndoEntry.move(this.removedBuilding, this.movedTo)
      : column = 0,
        row = 0,
        isBuilding = false,
        buildingKind = null,
        terrain = null,
        elevation = null,
        district = null,
        river = false,
        materialRefund = 0;

  const _MapUndoEntry.demolition(this.removedBuilding, this.materialRefund)
      : column = 0,
        row = 0,
        isBuilding = false,
        buildingKind = null,
        terrain = null,
        elevation = null,
        district = null,
        river = false,
        movedTo = null;

  const _MapUndoEntry.building({
    required this.column,
    required this.row,
    required this.buildingKind,
    required this.materialRefund,
  })  : removedBuilding = null,
        movedTo = null,
        isBuilding = true,
        terrain = null,
        elevation = null,
        district = null,
        river = false;

  const _MapUndoEntry.terrain({
    required this.column,
    required this.row,
    required this.terrain,
    required this.elevation,
    required this.district,
    required this.river,
  })  : removedBuilding = null,
        movedTo = null,
        isBuilding = false,
        buildingKind = null,
        materialRefund = 0;

  final int column, row;
  final bool isBuilding;
  final int? buildingKind, terrain, elevation, district;
  final bool river;
  final double materialRefund;
  final _Building? removedBuilding;
  final GridCell? movedTo;
}

class MapInspection {
  const MapInspection({
    required this.key,
    required this.icon,
    required this.title,
    required this.summary,
    required this.influence,
    required this.details,
    this.panelTitle,
    this.column,
    this.row,
    this.canToggle = false,
    this.enabled = true,
    this.residentId,
    this.issueTitle,
    this.issueColumn,
    this.issueRow,
    this.issueLayer,
    this.issuePanelTitle,
  });

  final String key;
  final IconData icon;
  final String title;
  final String summary;
  final String influence;
  final String details;
  final String? panelTitle;
  final int? column, row;
  final bool canToggle, enabled;
  final int? residentId;
  final String? issueTitle;
  final int? issueColumn, issueRow;
  final CityMapLayer? issueLayer;
  final String? issuePanelTitle;
}

class _BusRoute {
  const _BusRoute({required this.points, required this.stopProgress});
  final List<Offset> points;
  final Map<int, double> stopProgress;
}

/// Runtime state for one commuter car. Progress is measured along its route,
/// so braking and queueing affect the actual vehicle rather than its artwork.
class _TrafficVehicle {
  _TrafficVehicle(
      {required this.routeIndex, required this.progress, required this.speed});
  final int routeIndex;
  double progress;
  final double speed;
  bool stoppedAtSignal = false;
  bool queued = false;
}

const _decisionInfo = <String, (String, String, int, String)>{
  'drought': (
    'Помощь после засухи',
    'Выделить материалы на экстренную доставку еды. Запас увеличится на 8 ед. в пределах вместимости.',
    4,
    'Получить 8 еды',
  ),
  'flood': (
    'Восстановление после наводнения',
    'Направить бригаду на восстановление. Настроение жителей повысится.',
    3,
    'Восстановить',
  ),
  'festival': (
    'Городской праздник',
    'Организовать праздник для жителей. Настроение повысится.',
    6,
    'Провести праздник',
  ),
  'filters': (
    'Установить фильтры на заводы',
    'Оборудовать действующие и будущие заводы. Выбросы заводов уменьшатся на 45%.',
    12,
    'Установить фильтры',
  ),
  'cleanup': (
    'Очистка загрязнения',
    'Городская бригада очистит воздух: загрязнение уменьшится на 18 пунктов, почва и природа немного восстановятся.',
    8,
    'Очистить воздух',
  ),
};

enum CityMapLayer {
  none('Обычная карта'),
  roads('Дороги'),
  housing('Жильё'),
  workplaces('Рабочие места'),
  problems('Остановленные объекты'),
  pollution('Загрязнение'),
  noise('Шум'),
  factions('Влияние группировок'),
  sentiment('Доверие жителей');

  const CityMapLayer(this.label);
  final String label;
}

String _activityLabel(ResidentAgent resident) => switch (resident.activity) {
      ResidentActivity.atHome => 'Дома',
      ResidentActivity.working => 'Работает',
      ResidentActivity.waitingAtBusStop => 'Ждёт автобус',
      ResidentActivity.ridingBus => 'Едет в автобусе',
      ResidentActivity.walking => resident.travelingToWork
          ? 'Идёт на работу'
          : resident.returningHome
              ? 'Идёт домой'
              : 'Идёт по городу',
      ResidentActivity.wandering => 'Гуляет',
    };

class SettlementMap extends Component {
  SettlementMap({this.artwork, Camera3DState? camera3D})
      : camera3D = camera3D ?? Camera3DState() {
    _world3DRenderer = World3DRenderer(this.camera3D);
    final homes = _buildings.where((b) => b.kind == 0).toList();
    for (var i = 0; i < people.residents.length && homes.isNotEmpty; i++) {
      final home = homes[i % homes.length];
      final resident = people.residents[i];
      final point = cellCenter(home.column, home.row);
      resident
        ..homeId = home.row * columns + home.column
        ..homePosition = point
        ..position =
            IsometricPoint(point.x + (i.isEven ? 12 : -12), point.y + 12);
    }
    _seedStarterDistricts();
  }

  final Camera3DState camera3D;
  late final World3DRenderer _world3DRenderer;
  bool use3DPreview = false;

  void _seedStarterDistricts() {
    void paint(GridCell center, int district, int radius) {
      for (var row = math.max(0, center.row - radius);
          row <= math.min(rows - 1, center.row + radius);
          row++) {
        for (var column = math.max(0, center.column - radius);
            column <= math.min(columns - 1, center.column + radius);
            column++) {
          if ((column - center.column).abs() + (row - center.row).abs() >
              radius) {
            continue;
          }
          final key = row * columns + column;
          if (!isPermanentRoadCell(column, row)) {
            _districtOverrides.putIfAbsent(key, () => district);
          }
        }
      }
    }

    for (final building in _buildings.where((building) => building.kind == 0)) {
      paint(GridCell(building.column, building.row), 0, 1);
    }
    for (final building in _buildings.where((building) => building.kind == 2)) {
      paint(GridCell(building.column, building.row), 1, 1);
    }
    for (final building in _buildings.where((building) => building.kind == 1)) {
      paint(GridCell(building.column, building.row), 3, 1);
    }
    // Reserve a starter production site at the edge, with a planted buffer
    // between it and the existing homes.
    for (var row = 21; row <= 23; row++) {
      for (var column = 24; column <= 27; column++) {
        _districtOverrides[row * columns + column] = 2;
      }
    }
    for (var row = 21; row <= 23; row++) {
      _districtOverrides[row * columns + 23] = 3;
    }
    for (var column = 24; column <= 27; column++) {
      _districtOverrides[20 * columns + column] = 3;
    }
  }

  final ui.Image? artwork;
  static const columns = 28, rows = 24;
  static const tileW = 68.0, tileH = 36.0;
  ui.Rect get overviewBounds {
    final origin = cellCenter(columns ~/ 2, rows ~/ 2);
    final corners = [
      cellCenter(0, 0),
      cellCenter(columns - 1, 0),
      cellCenter(0, rows - 1),
      cellCenter(columns - 1, rows - 1),
    ];
    final xs = corners.map((point) => point.x - origin.x);
    final ys = corners.map((point) => point.y - origin.y);
    return ui.Rect.fromLTRB(
      xs.reduce(math.min) - tileW / 2,
      ys.reduce(math.min) - tileH / 2,
      corners.map((point) => point.x - origin.x).reduce(math.max) + tileW / 2,
      corners.map((point) => point.y - origin.y).reduce(math.max) + tileH / 2,
    );
  }

  IsometricPoint overviewPoint(int column, int row) {
    final center = cellCenter(column, row);
    final origin = cellCenter(columns ~/ 2, rows ~/ 2);
    return IsometricPoint(center.x - origin.x, center.y - origin.y);
  }

  final List<_Building> _buildings = [
    const _Building(12, 10, 3, visible: true),
    const _Building(10, 12, 0, visible: true),
    const _Building(16, 12, 1, visible: true),
    const _Building(12, 15, 2, visible: true),
    const _Building(18, 15, 0, visible: true),
    const _Building(8, 9, 1, visible: true),
    const _Building(20, 10, 2, visible: true),
    const _Building(15, 7, 0, visible: true),
    const _Building(6, 14, 0, visible: true),
    const _Building(21, 17, 1, visible: true),
  ];
  final Map<int, int> _terrainOverrides = {};
  final Map<int, int> _elevationOverrides = {};
  final Map<int, int> _districtOverrides = {};
  final Set<int> _riverCells = {};
  late ResidentSimulation people = ResidentSimulation.initial(
    sites: _defaultSites(),
    width: tileW * columns,
    height: tileH * rows,
  );
  MarketState market = MarketState();
  final NatureSimulation nature = NatureSimulation();
  CivilizationSimulation civilization = CivilizationSimulation();
  DistrictLife districtLife = DistrictLife();
  CityCouncil council = CityCouncil();
  WorldState climate = WorldState.initial();
  _BusRoute? _cachedBusRoute;
  bool _busRouteDirty = true;
  List<List<Offset>> _cachedTrafficRoutes = const [];
  bool _trafficRoutesDirty = true;
  final List<_TrafficVehicle> _trafficVehicles = [];
  double _timeOfDay = .35;
  double _signalClock = 0;
  double _housingGrowthTimer = 0;
  final List<String> recentEvents = [];
  final Map<int, double> _constructionProgress = {};
  final List<_MapUndoEntry> _undoHistory = [];
  int _roadUndoCount = 1;
  final Set<int> _disabledBuildings = {};
  final Set<String> claimedGoals = {};
  CityScenario scenario = CityScenario();
  final Set<String> pendingDecisions = {};
  bool _festivalOffered = false;
  bool filtersInstalled = false;
  double _cleanupDecisionTimer = 0;

  void _offerDecision(String id) {
    if (pendingDecisions.add(id)) {
      recentEvents.insert(
          0, 'Требуется решение города: ${_decisionInfo[id]!.$1}');
    }
  }

  bool resolveDecision(String id, {required bool accept}) {
    final info = _decisionInfo[id];
    if (info == null || !pendingDecisions.contains(id)) return false;
    if (accept) {
      if (market.materials < info.$3) return false;
      market.materials -= info.$3;
      if (id == 'drought') {
        market.food = math.min(market.foodStorageCapacity, market.food + 8);
      } else if (id == 'filters') {
        filtersInstalled = true;
      } else if (id == 'cleanup') {
        _cleanupDecisionTimer = 0;
        final nature = Map<String, double>.from(climate.nature);
        nature['pollution'] = math.max(0, nature['pollution']! - 18);
        nature['wildlife'] = math.min(100, nature['wildlife']! + 4);
        nature['soil'] = math.min(100, nature['soil']! + 3);
        climate = WorldState(
          seasonIndex: climate.seasonIndex,
          seasonTimer: climate.seasonTimer,
          worldYear: climate.worldYear,
          weather: climate.weather,
          weatherTimer: climate.weatherTimer,
          currentEraIndex: climate.currentEraIndex,
          nature: nature,
          natureEventTimer: climate.natureEventTimer,
        );
      } else {
        for (final resident in people.localResidents) {
          resident.morale = (resident.morale + (id == 'festival' ? .12 : .04))
              .clamp(0, 1)
              .toDouble();
        }
      }
    }
    pendingDecisions.remove(id);
    recentEvents.insert(
        0,
        accept
            ? 'Решение принято: ${info.$1}'
            : 'Решение отложено: ${info.$1}');
    return true;
  }

  int previewKind = 0;
  String? previewBuildingName;
  double _industryImpactTimer = 0;
  double _industryEventTimer = 0;
  GridCell? previewCell, previewHover, previewMoving;
  List<GridCell> previewRoads = [];
  int? routeResidentId;
  GridCell? highlightedIssueCell;
  CityMapLayer mapLayer = CityMapLayer.none;
  bool showResidentLabels = true;
  GridCell? tutorialCell;
  GridCell? suggestedCell;
  ui.Picture? _terrainPicture;
  ui.Picture? _districtPicture;
  CityMapLayer? _districtPictureLayer;
  CityNavigation? _navigation;

  CityNavigation get _cityNavigation => _navigation ??= CityNavigation(
        grid: IsometricGrid(
            columns: columns, rows: rows, tileWidth: tileW, tileHeight: tileH),
        blocked: [
          for (final b in _buildings)
            if (b.kind != 7) GridCell(b.column, b.row),
          for (final entry in _terrainOverrides.entries)
            if (entry.value == 2 || entry.value == 3)
              GridCell(entry.key % columns, entry.key ~/ columns),
          for (final key in _riverCells)
            GridCell(key % columns, key ~/ columns),
        ],
        roads: [
          for (var row = 0; row < rows; row++)
            for (var column = 0; column < columns; column++)
              if (isPermanentRoadCell(column, row)) GridCell(column, row),
          for (final building in _buildings)
            if (building.kind == 7) GridCell(building.column, building.row),
        ],
        crossings: [
          for (final row in [8, 13, 18])
            for (final column in [7, 13, 19]) GridCell(column, row),
        ],
      );
  void _invalidateTerrain() {
    _navigation = null;
    _terrainPicture?.dispose();
    _terrainPicture = null;
  }

  @override
  void onRemove() {
    _invalidateTerrain();
    _districtPicture?.dispose();
    _districtPicture = null;
    super.onRemove();
  }

  void clearPreview() {
    previewCell = previewHover = previewMoving = null;
    previewRoads = [];
  }

  int? kindAt(GridCell cell) => _buildings
      .where((b) => b.column == cell.column && b.row == cell.row)
      .firstOrNull
      ?.kind;

  String? terrainPlacementError(GridCell cell) {
    if (cell.column < 0 ||
        cell.column >= columns ||
        cell.row < 0 ||
        cell.row >= rows) {
      return 'Клетка вне карты';
    }
    if (isPermanentRoadCell(cell.column, cell.row) || kindAt(cell) != null) {
      return 'На этой клетке находится дорога или здание';
    }
    return null;
  }

  String? placementError(GridCell cell, int kind,
      {bool moving = false, String? name, bool ignoreZoning = false}) {
    if (cell.column < 0 ||
        cell.column >= columns ||
        cell.row < 0 ||
        cell.row >= rows ||
        kind < 0 ||
        kind >= buildingCosts.length) {
      return 'Клетка вне карты';
    }
    if (isPermanentRoadCell(cell.column, cell.row)) {
      return 'Здесь проходит главная улица';
    }
    if (kindAt(cell) != null) return 'Клетка занята';
    final key = cell.row * columns + cell.column;
    if (_terrainOverrides[key] == 2 ||
        _terrainOverrides[key] == 3 ||
        _riverCells.contains(key)) {
      return 'Здесь вода или холм';
    }
    if (kind == 8 && cell.column < 20) {
      return 'Рыбная пристань ставится у восточного берега';
    }
    if (kind == 11 && !_hasAdjacentRoad(cell.column, cell.row)) {
      return 'Остановка должна стоять рядом с дорогой';
    }
    if (moving) {
      final original = _buildings
          .where((building) => building.kind == kind)
          .where((building) => building.name != null)
          .map((building) => building.name)
          .firstOrNull;
      name ??= original;
    }
    final zoningError =
        ignoreZoning ? null : _zoningError(cell, kind, name: name);
    if (zoningError != null) return zoningError;
    if (!moving && market.materials < buildingCosts[kind]) {
      return 'Недостаточно стройматериалов';
    }
    return null;
  }

  GridCell? findCourseCell(int kind, {String? name}) {
    final homes = _buildings.where((b) => b.kind == 0).toList();
    GridCell? best;
    var bestScore = double.infinity;
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final cell = GridCell(col, row);
        if (placementError(cell, kind, name: name) != null) continue;
        final distance = homes.isEmpty
            ? ((col - columns / 2).abs() + (row - rows / 2).abs())
            : homes
                .map((h) => (col - h.column).abs() + (row - h.row).abs())
                .reduce(math.min)
                .toDouble();
        final score =
            distance + (kind == 7 && !_hasAdjacentRoad(col, row) ? 8 : 0);
        if (score < bestScore) {
          bestScore = score;
          best = cell;
        }
      }
    }
    return best;
  }

  /// Suggest a free plot for the district brush when no zoned plot fits.
  ({GridCell cell, int district})? findDistrictPlot(int kind, {String? name}) {
    if (kind == 7 || kind < 0 || kind > 11) return null;
    final industrial = name == 'Завод' || name == 'Каменоломня';
    final district = industrial
        ? 2
        : switch (kind) {
            1 || 4 => 3,
            2 => 1,
            8 || 9 || 10 => 2,
            _ => 0,
          };
    GridCell? best;
    var bestScore = double.infinity;
    for (var row = 0; row < rows; row++) {
      for (var column = 0; column < columns; column++) {
        final cell = GridCell(column, row);
        if (placementError(cell, kind, name: name, ignoreZoning: true) !=
            null) {
          continue;
        }
        if (industrial && _industrialDistanceError(cell) != null) continue;
        final existing = _districtOverrides[row * columns + column];
        if (existing != null && _zoningError(cell, kind, name: name) == null) {
          continue;
        }
        final score = (column - columns / 2).abs() +
            (row - rows / 2).abs() +
            (_hasAdjacentRoad(column, row) ? 0 : 4);
        if (score < bestScore) {
          best = cell;
          bestScore = score;
        }
      }
    }
    return best == null ? null : (cell: best, district: district);
  }

  bool canMove(GridCell from, GridCell to) {
    final building = _buildings
        .where((item) => item.column == from.column && item.row == from.row)
        .firstOrNull;
    return building != null &&
        placementError(to, building.kind, moving: true, name: building.name) ==
            null;
  }

  bool moveBuilding(GridCell from, GridCell to) {
    if (!canMove(from, to)) return false;
    final building = _buildings
        .firstWhere((b) => b.column == from.column && b.row == from.row);
    final oldKey = from.row * columns + from.column;
    final newKey = to.row * columns + to.column;
    final enabled = isBuildingEnabled(from.column, from.row);
    _removeBuilding(oldKey);
    _buildings.add(_Building(to.column, to.row, building.kind,
        visible: true, name: building.name));
    people.sites.add(ResidentSite(cellCenter(to.column, to.row),
        building.name?.toLowerCase() ?? _roleForKind(building.kind),
        mapId: newKey));
    setBuildingEnabled(to.column, to.row, enabled);
    _remember(_MapUndoEntry.move(building, to));
    recentEvents.insert(0, 'Объект перенесён');
    return true;
  }

  static const buildingCosts = [8, 12, 15, 20, 7, 22, 30, 4, 18, 20, 16, 6];

  bool get canUndo => _undoHistory.isNotEmpty;

  void _remember(_MapUndoEntry entry) {
    _roadUndoCount = 1;
    _undoHistory.add(entry);
    if (_undoHistory.length > 100) _undoHistory.removeAt(0);
  }

  void placeRoadBatch(List<GridCell> cells) {
    var placed = 0;
    for (final cell in cells) {
      if (placed >= 100) break;
      if (placeBuilding(cell, 7)) placed++;
    }
    _roadUndoCount = math.max(1, placed);
  }

  void _removeBuilding(int key) {
    _navigation = null;
    _buildings.removeWhere((b) => b.row * columns + b.column == key);
    _constructionProgress.remove(key);
    _disabledBuildings.remove(key);
    final removedSites = people.sites.where((s) => s.mapId == key).toSet();
    for (final resident in people.residents) {
      if (removedSites.contains(resident.target)) {
        resident.target = null;
        resident.activity = ResidentActivity.wandering;
      }
      if (removedSites.contains(resident.workSite)) {
        resident.workSite = null;
        resident.onShift = false;
        resident.travelingToWork = false;
      }
    }
    people.sites.removeWhere((s) => s.mapId == key);
    _trafficRoutesDirty = true;
    _busRouteDirty = true;
  }

  bool demolish(int column, int row) {
    final key = row * columns + column;
    final index =
        _buildings.indexWhere((b) => b.column == column && b.row == row);
    if (index < 0) return false;
    final building = _buildings[index];
    final refund = buildingCosts[building.kind] / 2;
    _removeBuilding(key);
    market.materials =
        math.min(market.materialStorageCapacity, market.materials + refund);
    _remember(_MapUndoEntry.demolition(building, refund));
    recentEvents.insert(0,
        'Снесено: ${_buildingName(building.kind)} · возврат ${refund.toStringAsFixed(1)} мат.');
    return true;
  }

  bool isBuildingEnabled(int column, int row) =>
      !_disabledBuildings.contains(row * columns + column);

  bool hasActiveSite(String role) => people.sites.any((site) =>
      !site.disabled && site.role.toLowerCase() == role.toLowerCase());

  void setBuildingEnabled(int column, int row, bool enabled) {
    final key = row * columns + column;
    if (enabled) {
      _disabledBuildings.remove(key);
    } else {
      _disabledBuildings.add(key);
    }
    for (final site in people.sites.where((s) => s.mapId == key)) {
      site.disabled = !enabled;
    }
  }

  bool undo() {
    final count = _roadUndoCount;
    _roadUndoCount = 1;
    var changed = false;
    for (var i = 0; i < count; i++) {
      if (!_undoSingle()) break;
      changed = true;
    }
    return changed;
  }

  bool _undoSingle() {
    if (_undoHistory.isEmpty) return false;
    final entry = _undoHistory.removeLast();
    final key = entry.row * columns + entry.column;
    if (entry.removedBuilding != null) {
      final building = entry.removedBuilding!;
      if (market.materials < entry.materialRefund ||
          _buildings.any(
              (b) => b.column == building.column && b.row == building.row)) {
        _undoHistory.add(entry);
        return false;
      }
      final movedTo = entry.movedTo;
      final wasEnabled =
          movedTo == null || isBuildingEnabled(movedTo.column, movedTo.row);
      if (movedTo != null) {
        _removeBuilding(movedTo.row * columns + movedTo.column);
      }
      market.materials -= entry.materialRefund;
      _buildings.add(building);
      people.sites.add(ResidentSite(cellCenter(building.column, building.row),
          building.name?.toLowerCase() ?? _roleForKind(building.kind),
          mapId: building.row * columns + building.column));
      setBuildingEnabled(building.column, building.row, wasEnabled);
      _trafficRoutesDirty = true;
      _busRouteDirty = true;
    } else if (entry.isBuilding) {
      final existing = _buildings
          .where((b) => b.row == entry.row && b.column == entry.column)
          .firstOrNull;
      if (existing == null || existing.kind != entry.buildingKind) return false;
      _removeBuilding(key);
      market.materials = math.min(market.materialStorageCapacity,
          market.materials + entry.materialRefund);
    } else {
      void restore(Map<int, int> values, int? value) {
        if (value == null) {
          values.remove(key);
        } else {
          values[key] = value;
        }
      }

      _invalidateTerrain();
      restore(_terrainOverrides, entry.terrain);
      restore(_elevationOverrides, entry.elevation);
      restore(_districtOverrides, entry.district);
      if (entry.river) {
        _riverCells.add(key);
      } else {
        _riverCells.remove(key);
      }
    }
    recentEvents.insert(0, 'Последнее действие отменено');
    return true;
  }

  Map<String, dynamic>? legacyHtmlSave;

  List<ResidentSite> _defaultSites() => [
        for (final b in _buildings)
          ResidentSite(cellCenter(b.column, b.row),
              b.name?.toLowerCase() ?? _roleForKind(b.kind),
              mapId: b.row * columns + b.column),
        ResidentSite(cellCenter(23, 12), 'источник воды'),
        ResidentSite(cellCenter(5, 18), 'парк отдыха'),
      ];

  List<int> get districtShares {
    final recognized = _districtOverrides.length;
    if (recognized == 0) return const [0, 0, 0, 0];
    return [
      for (var district = 0; district < 4; district++)
        (_districtOverrides.values.where((value) => value == district).length *
                100 /
                recognized)
            .round(),
    ];
  }

  double get zoningCoverage =>
      _districtOverrides.length * 100 / (columns * rows);

  String? _zoningError(GridCell cell, int kind, {String? name}) {
    final key = cell.row * columns + cell.column;
    final district = _districtOverrides[key];
    final industrial = name == 'Каменоломня' || name == 'Завод';
    if (district == null) {
      if (kind == 7) return null;
      return industrial
          ? 'Отметьте производственную зону кистью районов и оставьте пять клеток до жилья.'
          : 'Эта земля не зонирована. Сначала отметьте район кистью на карте.';
    }
    final allowed = switch (district) {
      0 => kind == 0 ||
          (kind == 6 && !industrial) ||
          kind == 3 ||
          kind == 4 ||
          kind == 5 ||
          kind == 7 ||
          kind == 11,
      1 => kind == 2 ||
          kind == 3 ||
          kind == 5 ||
          kind == 6 ||
          kind == 7 ||
          kind == 11,
      2 => industrial ||
          kind == 1 ||
          kind == 3 ||
          kind == 5 ||
          kind == 7 ||
          kind == 8 ||
          kind == 9 ||
          kind == 10 ||
          kind == 11,
      3 => kind == 1 || kind == 4 || kind == 7 || kind == 11,
      _ => true,
    };
    if (!allowed) {
      const labels = ['жилой', 'торговый', 'производственный', 'зелёный'];
      return 'Это ${labels[district]} район. Выберите подходящую зону или другую клетку.';
    }
    if (!industrial) return null;
    return _industrialDistanceError(cell);
  }

  String? _industrialDistanceError(GridCell cell) {
    final residentialZoneTooClose = _districtOverrides.entries.any((entry) {
      if (entry.value != 0) return false;
      final zoneColumn = entry.key % columns;
      final zoneRow = entry.key ~/ columns;
      return (zoneColumn - cell.column).abs() + (zoneRow - cell.row).abs() < 5;
    });
    final nearbyHome = _buildings.any((building) =>
        building.kind == 0 &&
        (building.column - cell.column).abs() +
                (building.row - cell.row).abs() <
            5);
    if (residentialZoneTooClose || nearbyHome) {
      return 'Нужна санитарная дистанция: не менее 5 клеток от жилья и жилой зоны.';
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'buildings': [
          for (final building in _buildings)
            {
              'column': building.column,
              'row': building.row,
              'kind': building.kind,
              'visible': building.visible,
              if (building.name != null) 'name': building.name,
            },
        ],
        'residents': people.toJson(),
        'market': market.toJson(),
        'civilization': civilization.toJson(),
        'districtLife': districtLife.toJson(),
        'council': council.toJson(),
        'worldState': climate.toJson(),
        'timeOfDay': _timeOfDay,
        'terrain': {
          for (final entry in _terrainOverrides.entries)
            '${entry.key}': entry.value,
        },
        'elevations': {
          for (final entry in _elevationOverrides.entries)
            '${entry.key}': entry.value,
        },
        'districts': {
          for (final entry in _districtOverrides.entries)
            '${entry.key}': entry.value,
        },
        'riverCells': _riverCells.toList(growable: false),
        'disabledBuildings': _disabledBuildings.toList(growable: false),
        'claimedGoals': claimedGoals.toList(growable: false),
        'mapLayer': mapLayer.name,
        'residentLabels': showResidentLabels,
        'pendingDecisions': pendingDecisions.toList(growable: false),
        'festivalOffered': _festivalOffered,
        'industrialFilters': filtersInstalled,
        'scenario': scenario.toJson(),
      };

  _BusRoute? get _busRoute {
    if (_busRouteDirty) {
      _cachedBusRoute = _createBusRoute();
      _busRouteDirty = false;
    }
    return _cachedBusRoute;
  }

  List<List<Offset>> get _trafficRoutes {
    if (_trafficRoutesDirty) {
      _cachedTrafficRoutes = _createTrafficRoutes();
      _trafficRoutesDirty = false;
      _trafficVehicles.clear();
    }
    return _cachedTrafficRoutes;
  }

  double get _busProgress => BusSchedule.routeProgressAt(_timeOfDay * 24);

  void restore(GameSave save) {
    _invalidateTerrain();
    _districtPicture?.dispose();
    _districtPicture = null;
    final legacy = save.legacyHtmlSave;
    legacyHtmlSave = legacy;
    final payload = save.payload;
    districtLife = DistrictLife.fromJson(payload['districtLife']);
    council = CityCouncil.fromJson(payload['council']);
    scenario = CityScenario.fromJson(payload['scenario']);
    final savedTerrain = payload['terrain'];
    if (savedTerrain is Map) {
      _terrainOverrides.clear();
      for (final entry in savedTerrain.entries) {
        final key = int.tryParse('${entry.key}');
        final type = entry.value;
        if (key != null &&
            key >= 0 &&
            key < columns * rows &&
            type is int &&
            type >= 0 &&
            type <= 3) {
          _terrainOverrides[key] = type;
        }
      }
    }
    void restoreCellTypes(Object? source, Map<int, int> target,
        {required int minimum, required int maximum}) {
      if (source is! Map) return;
      target.clear();
      for (final entry in source.entries) {
        final key = int.tryParse('${entry.key}');
        final type = entry.value;
        if (key != null &&
            key >= 0 &&
            key < columns * rows &&
            type is int &&
            type >= minimum &&
            type <= maximum) {
          target[key] = type;
        }
      }
    }

    restoreCellTypes(payload['elevations'], _elevationOverrides,
        minimum: 1, maximum: 3);
    restoreCellTypes(payload['districts'], _districtOverrides,
        minimum: 0, maximum: 3);
    _riverCells
      ..clear()
      ..addAll((payload['riverCells'] is List
              ? (payload['riverCells'] as List).whereType<num>()
              : const <num>[])
          .map((value) => value.toInt())
          .where((key) => key >= 0 && key < columns * rows));
    final savedBuildings = payload['buildings'];
    if (savedBuildings is List) {
      final restored = <_Building>[];
      for (final item in savedBuildings.whereType<Map>()) {
        final col = item['column'], row = item['row'], kind = item['kind'];
        if (col is int &&
            row is int &&
            kind is int &&
            col >= 0 &&
            col < columns &&
            row >= 0 &&
            row < rows &&
            kind >= 0 &&
            kind < 12) {
          var restoredColumn = col;
          var restoredRow = row;
          if (isPermanentRoadCell(col, row)) {
            if (kind == 7) continue;
            final replacement = _nearestBuildableLot(col, row, restored);
            if (replacement == null) continue;
            restoredColumn = replacement.column;
            restoredRow = replacement.row;
          }
          restored.add(_Building(restoredColumn, restoredRow, kind,
              name: item['name'] is String ? item['name'] as String : null,
              visible:
                  item['visible'] is bool ? item['visible'] as bool : true));
        }
      }
      if (restored.isNotEmpty) {
        _buildings
          ..clear()
          ..addAll(restored);
      }
    }
    if (_districtOverrides.isEmpty) _seedStarterDistricts();
    _busRouteDirty = true;
    _trafficRoutesDirty = true;
    final worldData = payload['worldState'];
    if (worldData is Map) {
      climate = WorldState.fromJson(Map<String, dynamic>.from(worldData));
    } else if (legacy != null) {
      climate = WorldState.fromLegacyHtml(legacy);
    }
    final marketData = payload['market'] is Map
        ? Map<String, dynamic>.from(payload['market'] as Map)
        : legacy?['market'] is Map
            ? Map<String, dynamic>.from(legacy!['market'] as Map)
            : null;
    if (marketData != null) {
      if (legacy != null) {
        marketData['treasury'] ??= legacy['cityTreasury'];
        marketData['taxRate'] ??= legacy['cityTaxRate'];
      }
      market = MarketState.fromJson(marketData);
    }
    final civilizationData = payload['civilization'];
    if (civilizationData is Map) {
      civilization = CivilizationSimulation.fromJson(
          Map<String, dynamic>.from(civilizationData));
    } else if (legacy != null) {
      civilization = CivilizationSimulation.fromLegacy(legacy);
    }
    final residentsData = payload['residents'];
    if (residentsData is List) {
      people = ResidentSimulation.restore(
        source: residentsData,
        sites: _defaultSites(),
        width: tileW * columns,
        height: tileH * rows,
        legacyYearsElapsed: payload['residentsAgeUnit'] == 'human_years_v1'
            ? 0
            : math.max(0, (civilization.year - 1).toDouble()),
      );
    } else if (legacy != null && legacy['residents'] is List) {
      people = ResidentSimulation.fromLegacySave(
        source: legacy['residents'],
        sites: [..._defaultSites(), ..._legacySites(legacy['objects'])],
        width: tileW * columns,
        height: tileH * rows,
      );
      legacyHtmlSave = legacy;
    }
    final time = payload['timeOfDay'];
    final disabled = payload['disabledBuildings'];
    mapLayer = CityMapLayer.values
            .where((layer) => layer.name == payload['mapLayer'])
            .firstOrNull ??
        CityMapLayer.none;
    showResidentLabels = payload['residentLabels'] != false;
    claimedGoals
      ..clear()
      ..addAll(payload['claimedGoals'] is List
          ? (payload['claimedGoals'] as List).whereType<String>()
          : const <String>[]);
    pendingDecisions
      ..clear()
      ..addAll(payload['pendingDecisions'] is List
          ? (payload['pendingDecisions'] as List)
              .whereType<String>()
              .where(_decisionInfo.containsKey)
          : const <String>[]);
    _festivalOffered = payload['festivalOffered'] == true;
    filtersInstalled = payload['industrialFilters'] == true;
    _disabledBuildings
      ..clear()
      ..addAll(disabled is List ? disabled.whereType<int>() : const <int>[]);
    for (final site in people.sites) {
      site.disabled = _disabledBuildings.contains(site.mapId);
    }
    if (time is num && time.isFinite) {
      _timeOfDay = time.toDouble().clamp(0, 1).toDouble();
    }
    if (legacy != null) {
      recentEvents.insert(0,
          'Сохранение HTML ${legacy['version'] ?? '?'} импортировано; исходные данные сохранены');
    }
  }

  List<ResidentSite> _legacySites(Object? source) {
    if (source is! List) return const [];
    final objects = source.whereType<Map>().toList();
    if (objects.isEmpty) return const [];
    final xs = objects
        .map((o) => o['x'])
        .whereType<num>()
        .map((n) => n.toDouble())
        .toList();
    final ys = objects
        .map((o) => o['y'])
        .whereType<num>()
        .map((n) => n.toDouble())
        .toList();
    if (xs.isEmpty || ys.isEmpty) return const [];
    final minX = xs.reduce(math.min), maxX = xs.reduce(math.max);
    final minY = ys.reduce(math.min), maxY = ys.reduce(math.max);
    return [
      for (final object in objects)
        if (object['x'] is num && object['y'] is num)
          ResidentSite(
            IsometricPoint(
              _normalizeCoordinate(
                      (object['x'] as num).toDouble(), minX, maxX) *
                  tileW *
                  columns,
              _normalizeCoordinate(
                      (object['y'] as num).toDouble(), minY, maxY) *
                  tileH *
                  rows,
            ),
            _legacyRole(object),
          ),
    ];
  }

  static double _normalizeCoordinate(
          double value, double minimum, double maximum) =>
      maximum == minimum
          ? 0
          : ((value - minimum) / (maximum - minimum) - .5) * .75;

  static String _legacyRole(Map object) {
    final role = object['role'];
    if (role is String && role.isNotEmpty) return role;
    return switch ('${object['type']}') {
      'boot' => 'дом',
      'puddle' => 'источник воды',
      'stick' => 'дерево',
      'stone' => 'алтарь',
      _ => 'парк отдыха',
    };
  }

  IsometricPoint cellCenter(int column, int row) => IsometricPoint(
        (column - row) * tileW / 2,
        (column + row) * tileH / 2,
      );

  static bool isPermanentRoadCell(int column, int row) =>
      ((row == 8 || row == 13 || row == 18) && column >= 1 && column <= 26) ||
      ((column == 7 || column == 13 || column == 19) && row >= 1 && row <= 22);

  GridCell? _nearestBuildableLot(
      int column, int row, Iterable<_Building> occupied) {
    final occupiedCells = {
      for (final building in occupied) building.row * columns + building.column,
    };
    for (var radius = 1; radius < columns + rows; radius++) {
      final candidates = <GridCell>[];
      for (var candidateRow = 0; candidateRow < rows; candidateRow++) {
        for (var candidateColumn = 0;
            candidateColumn < columns;
            candidateColumn++) {
          if ((candidateColumn - column).abs() + (candidateRow - row).abs() ==
              radius) {
            candidates.add(GridCell(candidateColumn, candidateRow));
          }
        }
      }
      candidates.sort((a, b) => a.row != b.row
          ? a.row.compareTo(b.row)
          : a.column.compareTo(b.column));
      for (final candidate in candidates) {
        final key = candidate.row * columns + candidate.column;
        final terrain = _terrainOverrides[key];
        if (isPermanentRoadCell(candidate.column, candidate.row) ||
            occupiedCells.contains(key) ||
            terrain == 2 ||
            terrain == 3 ||
            _riverCells.contains(key)) {
          continue;
        }
        return candidate;
      }
    }
    return null;
  }

  bool placeBuilding(GridCell cell, int kind, {String? name}) {
    if (cell.column < 0 ||
        cell.column >= columns ||
        cell.row < 0 ||
        cell.row >= rows ||
        kind < 0 ||
        kind > 11 ||
        isPermanentRoadCell(cell.column, cell.row) ||
        _buildings.any((b) => b.column == cell.column && b.row == cell.row)) {
      return false;
    }
    final key = cell.row * columns + cell.column;
    final terrain = _terrainOverrides[key];
    if (terrain == 2 || terrain == 3 || _riverCells.contains(key)) return false;
    if (kind == 8 && cell.column < 20) return false;
    if (kind == 11 && !_hasAdjacentRoad(cell.column, cell.row)) return false;
    if (_zoningError(cell, kind, name: name) != null) return false;
    final cost = buildingCosts[kind].toDouble();
    if (market.materials < cost) {
      return false;
    }
    market.materials -= cost;
    _navigation = null;
    _remember(_MapUndoEntry.building(
        column: cell.column,
        row: cell.row,
        buildingKind: kind,
        materialRefund: cost));
    final validName =
        _buildingOptions[kind]?.contains(name) == true ? name : null;
    _buildings.add(
        _Building(cell.column, cell.row, kind, visible: true, name: validName));
    _constructionProgress[key] = 0;
    _trafficRoutesDirty = true;
    people.sites.add(ResidentSite(cellCenter(cell.column, cell.row),
        validName?.toLowerCase() ?? _roleForKind(kind),
        mapId: cell.row * columns + cell.column));
    if (kind == 7 || kind == 11) _busRouteDirty = true;
    recentEvents.insert(
        0, 'Построено: ${_buildingName(kind)} (−${cost.toInt()} строймат.)');
    return true;
  }

  bool paintTerrain(GridCell cell, int terrain) {
    if (cell.column < 0 ||
        cell.column >= columns ||
        cell.row < 0 ||
        cell.row >= rows ||
        terrain < 0 ||
        terrain > 12 ||
        isPermanentRoadCell(cell.column, cell.row) ||
        _buildings.any((b) => b.column == cell.column && b.row == cell.row)) {
      return false;
    }
    _invalidateTerrain();
    final key = cell.row * columns + cell.column;
    final previous = _MapUndoEntry.terrain(
      column: cell.column,
      row: cell.row,
      terrain: _terrainOverrides[key],
      elevation: _elevationOverrides[key],
      district: _districtOverrides[key],
      river: _riverCells.contains(key),
    );
    if (terrain == 4) {
      final changedTerrain = _terrainOverrides.remove(key) != null;
      final changedElevation = _elevationOverrides.remove(key) != null;
      final changedDistrict = _districtOverrides.remove(key) != null;
      final changedRiver = _riverCells.remove(key);
      final changed =
          changedTerrain || changedElevation || changedDistrict || changedRiver;
      if (changed) {
        recentEvents.insert(0, 'Клетка карты возвращена к исходному ландшафту');
      }
    } else {
      if (terrain == 5) {
        if (_riverCells.add(key)) {
          recentEvents.insert(0, 'Добавлен участок русла реки');
        }
      } else if (terrain >= 6 && terrain <= 8) {
        final height = terrain - 5;
        if (_elevationOverrides[key] != height) {
          _elevationOverrides[key] = height;
          _terrainOverrides.remove(key);
          _riverCells.remove(key);
          recentEvents.insert(0, 'Высота клетки изменена: уровень $height');
        }
      } else if (terrain >= 9) {
        final district = terrain - 9;
        if (_districtOverrides[key] != district) {
          _districtOverrides[key] = district;
          const names = [
            'жилой район',
            'торговый район',
            'производственный район',
            'зелёная зона'
          ];
          recentEvents.insert(0, 'Клетка назначена: ${names[district]}');
        }
      } else if (_terrainOverrides[key] != terrain) {
        _terrainOverrides[key] = terrain;
        _elevationOverrides.remove(key);
        _riverCells.remove(key);
        final name = const ['луг', 'лес', 'вода', 'холм'][terrain];
        recentEvents.insert(0, 'На карте создан участок: $name');
      }
    }
    if (recentEvents.length > 8) {
      recentEvents.removeRange(8, recentEvents.length);
    }
    if (previous.terrain != _terrainOverrides[key] ||
        previous.elevation != _elevationOverrides[key] ||
        previous.district != _districtOverrides[key] ||
        previous.river != _riverCells.contains(key)) {
      _remember(previous);
    }
    return true;
  }

  bool _hasAdjacentRoad(int column, int row) =>
      const [(1, 0), (-1, 0), (0, 1), (0, -1)].any(
          (delta) => isPermanentRoadCell(column + delta.$1, row + delta.$2)) ||
      _buildings.any((building) =>
          building.kind == 7 &&
          (building.column - column).abs() + (building.row - row).abs() == 1);

  static String _buildingName(int kind) => const [
        'жилой дом',
        'ферма',
        'рынок',
        'инфраструктура',
        'парк',
        'служба',
        'уникальное здание',
        'дорога',
        'рыбная пристань',
        'животноводческая ферма',
        'склад',
        'автобусная остановка',
      ][kind];

  static String _roleForKind(int kind) => switch (kind) {
        0 => 'дом',
        1 => 'ферма',
        2 => 'рынок',
        4 => 'парк',
        5 => 'больница',
        6 => 'памятник',
        7 => 'дорога',
        8 => 'рыболовство',
        9 => 'животноводство',
        10 => 'склад',
        11 => 'автобусная остановка',
        _ => 'совет',
      };

  @override
  void update(double dt) {
    _cleanupDecisionTimer += dt;
    _timeOfDay = (_timeOfDay + dt / 180) % 1;
    _signalClock = (_signalClock + dt) % 18;
    _updateTraffic(dt);
    // Newly placed buildings rise from their foundations over 2.4 seconds.
    for (final key in _constructionProgress.keys.toList()) {
      final next =
          (_constructionProgress[key]! + dt / 2.4).clamp(0, 1).toDouble();
      if (next >= 1) {
        _constructionProgress.remove(key);
      } else {
        _constructionProgress[key] = next;
      }
    }
    _housingGrowthTimer += dt;
    final hour = (_timeOfDay * 24).floor();
    final route = _busRoute;
    people.update(
      dt,
      waypoint: (resident, target) => _cityNavigation.next(
        resident.id,
        resident.position,
        target,
        pedestrianGreen:
            (_signalClock >= 7 && _signalClock < 9) || _signalClock >= 16,
      ),
      endJourney: (id) => _navigation?.forget(id),
      onBirth: (parent, child) {
        recentEvents.insert(
            0, '👶 В семье ${parent.name} родился ребёнок ${child.name}.');
        if (recentEvents.length > 8) {
          recentEvents.removeRange(8, recentEvents.length);
        }
      },
      onDeath: (deceased) {
        recentEvents.insert(0,
            '🕯️ ${deceased.name} прожил ${deceased.age.floor()} лет. Город простился с жителем.');
        if (recentEvents.length > 8) {
          recentEvents.removeRange(8, recentEvents.length);
        }
      },
      isNight: hour < 6 || hour >= 20,
      hour: hour,
      busProgress: _busProgress,
      busStopProgress: route?.stopProgress ?? const {},
      busRoutePoints: route == null
          ? const []
          : route.points
              .map((point) => IsometricPoint(point.dx, point.dy))
              .toList(),
      // A depot dispatches three buses with four seats each.
      busCapacity: 4,
      onBusBoard: market.collectTransitFare,
      busFleetProgresses: BusSchedule.fleetProgressesAt(
        _timeOfDay * 24,
        fleetSize: BusSchedule.fleetSize(
          hasDepot: hasActiveSite('транспортное депо') ||
              civilization.civicBuildings.contains('Транспортное депо'),
        ),
      ),
    );
    market.update(
      dt: dt,
      residents: people.localResidents,
      sites: people.sites.where((site) => !site.disabled).toList(),
      technologyLevel: civilization.technologyLevel,
      eraIndex: civilization.eraIndex,
      warehouses: _buildings
          .where((building) =>
              building.kind == 10 &&
              isBuildingEnabled(building.column, building.row))
          .length,
      foodAccess: (resident, site) {
        final home = resident.homePosition ?? resident.position;
        final dx = site.position.x - home.x;
        final dy = site.position.y - home.y;
        if (dx * dx + dy * dy > 240 * 240) return false;
        return _cityNavigation.preview(home, site.position).isNotEmpty;
      },
    );
    final cityEvents = civilization.update(
      dt: dt,
      residents: people.localResidents,
      allResidents: people.residents,
      sites: people.sites.where((site) => !site.disabled).toList(),
      market: market,
    );
    final councilEvents = council.update(dt, (program) {
      var helped = 0;
      for (final resident in people.localResidents) {
        final cell = cellAtPosition(resident.homePosition ?? resident.position);
        if (cell == null ||
            DistrictLife.districtAt(cell.column, cell.row) !=
                program.district) {
          continue;
        }
        switch (program.type) {
          case CouncilProgramType.meetings:
            resident.morale = math.min(1, resident.morale + .025);
            helped++;
          case CouncilProgramType.foodAid:
            if (resident.needs.hunger < .65) continue;
            final food = market.provideCouncilFood(.35);
            if (food <= 0) continue;
            resident.needs.hunger =
                math.max(0, resident.needs.hunger - .3 * food / .35);
            helped++;
          case CouncilProgramType.education:
            if (resident.age < ResidentAge.adult ||
                resident.age >= ResidentAge.senior ||
                resident.education >= 100) {
              continue;
            }
            resident.education = math.min(100, resident.education + 1.5);
            helped++;
        }
      }
      return helped;
    });
    for (final event in councilEvents) {
      districtLife.addNews(event);
      recentEvents.insert(0, event);
    }
    if (districtLife.news.isEmpty) {
      districtLife.addNews(
          'Редакция открыла городскую газету. Здесь появятся новости районов.');
    }
    for (final event in cityEvents) {
      if (event.contains('группировк') ||
          event.contains('Спор за территорию') ||
          event.contains('расширила свой район') ||
          event.contains('объединилась')) {
        districtLife.addNews(event);
      }
    }
    if (districtLife.initialized && districtLife.timer + dt < 20) {
      districtLife.timer += dt;
    } else {
      final previousHeadline =
          districtLife.news.isEmpty ? null : districtLife.news.first;
      districtLife.update(
        dt,
        residents: [
          for (final resident in people.localResidents)
            if (cellAtPosition(resident.homePosition ?? resident.position)
                case final cell?)
              DistrictResidentSample(cell.column, cell.row, resident.morale,
                  hungry: resident.needs.hunger >= .65,
                  unemployed: resident.age >= ResidentAge.adult &&
                      resident.age < ResidentAge.senior &&
                      resident.job == 'Безработный',
                  sick: resident.sick),
        ],
        factions: [
          for (final faction in civilization.factions)
            if (cellAtPosition(IsometricPoint(faction.x, faction.y))
                case final cell?)
              DistrictFactionSample(faction.id, cell.column, cell.row,
                  faction.expansionLevel, faction.memberIds.length),
        ],
        civicServices:
            civilization.civicBuildings.contains('Полицейский участок') ||
                civilization.civicBuildings.contains('Больница'),
        serviceDistricts: {
          for (final site in people.sites)
            if (!site.disabled &&
                (site.role.toLowerCase().contains('больниц') ||
                    site.role.toLowerCase().contains('полицей') ||
                    site.role.toLowerCase().contains('школ')))
              if (cellAtPosition(site.position) case final cell?)
                DistrictLife.districtAt(cell.column, cell.row),
        },
        factionName: (id) =>
            civilization.factions.where((f) => f.id == id).firstOrNull?.name ??
            'Неизвестная группа',
      );
      _districtPicture?.dispose();
      _districtPicture = null;
      for (final resident in people.localResidents) {
        final cell = cellAtPosition(resident.homePosition ?? resident.position);
        if (cell == null) continue;
        final district = districtLife
            .districts[DistrictLife.districtAt(cell.column, cell.row)];
        resident.morale = (resident.morale +
                (district.trust - .65) * .012 -
                district.fear * .008)
            .clamp(0, 1);
      }
      if (districtLife.news.isNotEmpty &&
          districtLife.news.first != previousHeadline) {
        recentEvents.insert(0, districtLife.news.first);
      }
    }
    if (cityEvents.isNotEmpty) {
      recentEvents.insertAll(0, cityEvents);
      if (recentEvents.length > 8) {
        recentEvents.removeRange(8, recentEvents.length);
      }
    }
    if (_housingGrowthTimer >= 10) {
      _housingGrowthTimer %= 10;
      _growHousing();
    }
    final foodBeforeNature = market.food;
    final result = nature.update(
      state: climate,
      dt: dt,
      residentCount: people.localResidents.length,
      food: market.food,
      farmCount: _buildings
          .where((building) =>
              building.kind == 1 &&
              isBuildingEnabled(building.column, building.row))
          .length,
      technologyLevel: civilization.technologyLevel,
    );
    climate = result.state;
    final holidayEvent = civilization.celebrateSeasonalHoliday(
      seasonIndex: climate.seasonIndex,
      seasonTimer: climate.seasonTimer,
      worldYear: climate.worldYear,
      market: market,
      residents: people.localResidents,
    );
    if (holidayEvent != null) {
      recentEvents.insert(0, holidayEvent);
      if (recentEvents.length > 8) {
        recentEvents.removeRange(8, recentEvents.length);
      }
    }
    _applyIndustrialImpact(dt);
    final pollution = climate.nature['pollution']!;
    final hasFactory = _buildings.any((building) => building.name == 'Завод');
    if (hasFactory && !filtersInstalled && pollution >= 12) {
      _offerDecision('filters');
    }
    if (pollution >= 35 &&
        _cleanupDecisionTimer >= 90 &&
        !pendingDecisions.contains('cleanup')) {
      _cleanupDecisionTimer = 0;
      _offerDecision('cleanup');
    }
    market.food = math.min(result.food, market.foodStorageCapacity);
    market.recordSeasonalFoodChange(market.food - foodBeforeNature);
    if (result.residentMoraleDelta != 0) {
      for (final resident in people.localResidents) {
        resident.morale = (resident.morale + result.residentMoraleDelta)
            .clamp(0, 1)
            .toDouble();
      }
    }
    if (result.events.isNotEmpty) {
      recentEvents.insertAll(0, result.events);
      if (recentEvents.length > 8) {
        recentEvents.removeRange(8, recentEvents.length);
      }
      if (result.events.any((event) => event.startsWith('Засуха повредила'))) {
        _offerDecision('drought');
      }
      if (result.events.any((event) => event.startsWith('Наводнение'))) {
        _offerDecision('flood');
      }
    }
    if (!_festivalOffered && people.localResidents.length >= 12) {
      _festivalOffered = true;
      _offerDecision('festival');
    }
    if (scenario.tick(dt,
        population: people.localResidents.length,
        farms: _buildings
            .where((b) => b.kind == 1 && isBuildingEnabled(b.column, b.row))
            .length,
        homes: _buildings.where((b) => b.kind == 0).length,
        food: market.availableFood,
        treasury: market.treasury)) {
      if (scenario.status == ScenarioStatus.won) {
        market.materials =
            math.min(market.materialStorageCapacity, market.materials + 10);
        recentEvents.insert(
            0, 'Цель сценария достигнута. Награда: 10 материалов.');
      } else {
        recentEvents.insert(0, 'Сценарий завершён: длительная нехватка еды.');
      }
    }
  }

  void _applyIndustrialImpact(double dt) {
    _industryImpactTimer += dt;
    _industryEventTimer += dt;
    while (_industryImpactTimer >= 10) {
      _industryImpactTimer -= 10;
      final facilities = _buildings.where((building) =>
          (building.name == 'Завод' || building.name == 'Каменоломня') &&
          isBuildingEnabled(building.column, building.row));
      var pollutionAdded = 0.0;
      var noiseComplaints = 0;
      final greenPoints = _greenPoints();
      for (final building in facilities) {
        final factory = building.name == 'Завод';
        final center = cellCenter(building.column, building.row);
        final radius = tileW * (factory ? 4.5 : 2.5);
        final localGreen = greenPoints
            .where((point) =>
                math.sqrt(math.pow(point.dx - center.x, 2) +
                    math.pow(point.dy - center.y, 2)) <
                tileW * 2.5)
            .length;
        final emissionReduction = (localGreen * .08).clamp(0, .55).toDouble();
        final filterReduction = factory && filtersInstalled ? .45 : 0.0;
        pollutionAdded += (factory ? .22 : .06) *
            (1 - emissionReduction) *
            (1 - filterReduction);
        for (final resident in people.localResidents) {
          final home = resident.homePosition ?? resident.position;
          final dx = home.x - center.x, dy = home.y - center.y;
          final distance = math.sqrt(dx * dx + dy * dy);
          if (distance >= radius) continue;
          final exposure = (1 - distance / radius) *
              (1 -
                  _greenBufferStrength(
                      Offset(center.x, center.y), Offset(home.x, home.y),
                      points: greenPoints));
          final airExposure =
              exposure * (factory && filtersInstalled ? .55 : 1.0);
          resident
            ..happiness =
                (resident.happiness - exposure * (factory ? .003 : .001))
                    .clamp(.05, 1)
                    .toDouble()
            ..morale = (resident.morale - exposure * (factory ? .002 : .0006))
                .clamp(.05, 1)
                .toDouble()
            ..health =
                (resident.health - airExposure * (factory ? .0008 : .00015))
                    .clamp(.05, 1)
                    .toDouble();
          if (exposure > .12) noiseComplaints++;
        }
      }
      final updatedNature = Map<String, double>.from(climate.nature);
      final greenRecovery = (_districtOverrides.values
                      .where((district) => district == 3)
                      .length *
                  .002 +
              _buildings.where((building) => building.kind == 4).length * .03)
          .clamp(0, .25)
          .toDouble();
      updatedNature['pollution'] =
          (updatedNature['pollution']! + pollutionAdded - greenRecovery)
              .clamp(0, 100)
              .toDouble();
      climate = WorldState(
        seasonIndex: climate.seasonIndex,
        seasonTimer: climate.seasonTimer,
        worldYear: climate.worldYear,
        weather: climate.weather,
        weatherTimer: climate.weatherTimer,
        currentEraIndex: climate.currentEraIndex,
        nature: updatedNature,
        natureEventTimer: climate.natureEventTimer,
      );
      if (noiseComplaints > 0 && _industryEventTimer >= 60) {
        _industryEventTimer = 0;
        recentEvents.insert(0,
            '🏭 $noiseComplaints жителей недовольны шумом рядом с производством. Зелёный буфер снижает воздействие; фильтры уменьшают выбросы.');
        if (recentEvents.length > 8) {
          recentEvents.removeRange(8, recentEvents.length);
        }
      }
    }
  }

  (_Building, double)? industrialSourceAffecting(ResidentAgent resident) {
    final home = resident.homePosition ?? resident.position;
    _Building? nearest;
    var nearestExposure = 0.0;
    final greenPoints = _greenPoints();
    for (final building in _buildings) {
      if ((building.name != 'Завод' && building.name != 'Каменоломня') ||
          !isBuildingEnabled(building.column, building.row)) {
        continue;
      }
      final factory = building.name == 'Завод';
      final center = cellCenter(building.column, building.row);
      final distance = math.sqrt(
          math.pow(home.x - center.x, 2) + math.pow(home.y - center.y, 2));
      final radius = tileW * (factory ? 4.5 : 2.5);
      if (distance >= radius) continue;
      final exposure = (1 - distance / radius) *
          (1 -
              _greenBufferStrength(
                  Offset(center.x, center.y), Offset(home.x, home.y),
                  points: greenPoints));
      if (exposure > .12 && exposure > nearestExposure) {
        nearest = building;
        nearestExposure = exposure;
      }
    }
    if (nearest == null) return null;
    return (nearest, nearestExposure);
  }

  int industrialResidentsInRange(GridCell cell, String name) {
    final radius = tileW * (name == 'Завод' ? 4.5 : 2.5);
    final center = cellCenter(cell.column, cell.row);
    final greenPoints = _greenPoints();
    return people.localResidents.where((resident) {
      final home = resident.homePosition ?? resident.position;
      final distance = math.sqrt(
          math.pow(home.x - center.x, 2) + math.pow(home.y - center.y, 2));
      final exposure = (1 - distance / radius) *
          (1 -
              _greenBufferStrength(
                  Offset(center.x, center.y), Offset(home.x, home.y),
                  points: greenPoints));
      return distance < radius && exposure >= .4;
    }).length;
  }

  List<Offset> _greenPoints() => [
        for (final key in <int>{
          for (final entry in _districtOverrides.entries)
            if (entry.value == 3) entry.key,
          for (final building in _buildings)
            if (building.kind == 4) building.row * columns + building.column,
        })
          Offset(cellCenter(key % columns, key ~/ columns).x,
              cellCenter(key % columns, key ~/ columns).y),
      ];

  double _greenBufferStrength(Offset source, Offset home,
      {List<Offset>? points}) {
    final dx = home.dx - source.dx, dy = home.dy - source.dy;
    final lengthSquared = dx * dx + dy * dy;
    if (lengthSquared == 0) return 0;
    var barriers = 0;
    for (final point in points ?? _greenPoints()) {
      final t = (((point.dx - source.dx) * dx + (point.dy - source.dy) * dy) /
              lengthSquared)
          .clamp(0.0, 1.0);
      final nearestX = source.dx + t * dx;
      final nearestY = source.dy + t * dy;
      final distance = math.sqrt(
          math.pow(point.dx - nearestX, 2) + math.pow(point.dy - nearestY, 2));
      if (distance <= tileW * .28) barriers++;
    }
    return (barriers * .35).clamp(0, .7).toDouble();
  }

  GridCell? cellAtPosition(IsometricPoint point) => IsometricGrid(
        columns: columns,
        rows: rows,
        tileWidth: tileW,
        tileHeight: tileH,
      ).cellAt(point);

  void _growHousing() {
    final homes = _buildings.where((building) => building.kind == 0).length;
    if (people.localResidents.length <= homes * 4 ||
        market.treasury < 25 ||
        market.materials < 10) {
      return;
    }
    for (var row = 4; row < rows - 3; row++) {
      for (var column = 3; column < columns - 3; column++) {
        if (placementError(GridCell(column, row), 0, moving: true) != null) {
          continue;
        }
        market.treasury -= 25;
        market.materials -= 10;
        _buildings.add(_Building(column, row, 0, visible: true));
        _navigation = null;
        _constructionProgress[row * columns + column] = 0;
        people.sites.add(ResidentSite(cellCenter(column, row), 'дом',
            mapId: row * columns + column));
        recentEvents.insert(0, '🏘️ Город автоматически расширил жилой район');
        return;
      }
    }
  }

  @override
  void render(Canvas canvas) {
    if (use3DPreview) {
      final roadAxes = <int, int>{};
      for (var row = 0; row < rows; row++) {
        for (var column = 0; column < columns; column++) {
          var axes = 0;
          if ((row == 8 || row == 13 || row == 18) &&
              column >= 1 &&
              column <= 26) {
            axes |= 1;
          }
          if ((column == 7 || column == 13 || column == 19) &&
              row >= 1 &&
              row <= 22) {
            axes |= 2;
          }
          if (kindAt(GridCell(column, row)) == 7) {
            final joinsX = kindAt(GridCell(column - 1, row)) == 7 ||
                kindAt(GridCell(column + 1, row)) == 7;
            final joinsY = kindAt(GridCell(column, row - 1)) == 7 ||
                kindAt(GridCell(column, row + 1)) == 7;
            axes |= joinsX ? 1 : 0;
            axes |= joinsY ? 2 : 0;
            if (!joinsX && !joinsY) axes |= 3;
          }
          if (axes != 0) roadAxes[row * columns + column] = axes;
        }
      }
      final grid = IsometricGrid(
        columns: columns,
        rows: rows,
        tileWidth: tileW,
        tileHeight: tileH,
      );
      final people3D = people.localResidents.map((resident) {
        final position = grid.worldToGrid(resident.position);
        const colors = [
          Color(0xff4ea5d9),
          Color(0xffd47e54),
          Color(0xffe7c75a),
          Color(0xff9b80cb),
        ];
        return World3DPerson(
            position.x, position.y, colors[resident.id.abs() % colors.length]);
      }).toList(growable: false);
      final vehicles3D = <World3DVehicle>[];
      const carColors = [
        Color(0xffbd594a),
        Color(0xff6d9db7),
        Color(0xffd2c6a6),
        Color(0xff79966e),
        Color(0xff514c48),
      ];

      void addVehicle(
        List<Offset> route,
        double progress, {
        required Color color,
        required bool isBus,
        bool stopped = false,
        double laneSide = 0,
      }) {
        if (route.length < 2) return;
        final sample = _sampleRoute(route, progress);
        final position =
            grid.worldToGrid(IsometricPoint(sample.$1.dx, sample.$1.dy));
        final tangent =
            grid.worldToGrid(IsometricPoint(sample.$2.dx, sample.$2.dy));
        final directionLength = math.max(
            .0001, math.sqrt(tangent.x * tangent.x + tangent.y * tangent.y));
        final directionX = tangent.x / directionLength;
        final directionY = tangent.y / directionLength;
        vehicles3D.add(World3DVehicle(
          column: position.x - directionY * laneSide * .09,
          row: position.y + directionX * laneSide * .09,
          heading: math.atan2(directionY, directionX),
          color: color,
          isBus: isBus,
          stopped: stopped,
        ));
      }

      for (var index = 0; index < _trafficVehicles.length; index++) {
        final vehicle = _trafficVehicles[index];
        if (_trafficRoutes.isEmpty ||
            vehicle.routeIndex >= _trafficRoutes.length) {
          continue;
        }
        addVehicle(
          _trafficRoutes[vehicle.routeIndex],
          vehicle.progress,
          color: carColors[index % carColors.length],
          isBus: false,
          stopped: vehicle.stoppedAtSignal || vehicle.queued,
          laneSide: index.isEven ? -1 : 1,
        );
      }

      final busRoute = _busRoute?.points ?? const <Offset>[];
      if (busRoute.length > 1) {
        final fleet = BusSchedule.fleetProgressesAt(
          _timeOfDay * 24,
          fleetSize: BusSchedule.fleetSize(
            hasDepot: hasActiveSite('транспортное депо') ||
                civilization.civicBuildings.contains('Транспортное депо'),
          ),
        );
        for (final progress in fleet) {
          addVehicle(
            busRoute,
            progress,
            color: const Color(0xffd3a84c),
            isBus: true,
          );
        }
      }
      final holidayName = CivilizationSimulation
          .seasonalHolidays[climate.seasonIndex.clamp(0, 3)];
      final holidayActive = climate.seasonTimer >= 49 &&
          civilization.holidayYearsCelebrated[holidayName] == climate.worldYear;
      _world3DRenderer.render(
        canvas,
        timeOfDay: _timeOfDay,
        seasonIndex: climate.seasonIndex,
        weather: climate.weather,
        weatherTimer: climate.weatherTimer,
        holidayActive: holidayActive,
        holidayPhase: climate.seasonTimer - 49,
        columns: columns,
        rows: rows,
        buildings: _buildings
            .where((building) => building.kind != 7)
            .map((building) => World3DBuilding(
                  column: building.column,
                  row: building.row,
                  kind: building.kind,
                  name: building.name,
                  active: isBuildingEnabled(building.column, building.row),
                ))
            .toList(growable: false),
        people: people3D,
        vehicles: vehicles3D,
        terrainAt: (column, row) =>
            _terrainOverrides[row * columns + column] ?? 0,
        elevationAt: (column, row) =>
            _elevationOverrides[row * columns + column] ?? 0,
        districtAt: (column, row) =>
            _districtOverrides[row * columns + column] ?? -1,
        riverAt: (column, row) => _riverCells.contains(row * columns + column),
        roadAxesAt: (column, row) => roadAxes[row * columns + column] ?? 0,
        previewCell: previewCell ?? previewHover,
        highlightedCell: highlightedIssueCell,
      );
      return;
    }
    final origin = cellCenter(columns ~/ 2, rows ~/ 2);
    canvas.save();
    canvas.translate(-origin.x, -origin.y);
    if (_terrainPicture == null) {
      final recorder = ui.PictureRecorder();
      _drawTerrain(Canvas(recorder));
      _terrainPicture = recorder.endRecording();
    }
    canvas.drawPicture(_terrainPicture!);
    _drawRoads(canvas);
    _drawRiver(canvas);
    _drawTrees(canvas);
    if (mapLayer == CityMapLayer.factions ||
        mapLayer == CityMapLayer.sentiment) {
      if (_districtPicture == null || _districtPictureLayer != mapLayer) {
        _districtPicture?.dispose();
        final recorder = ui.PictureRecorder();
        _drawDistrictLife(Canvas(recorder));
        _districtPicture = recorder.endRecording();
        _districtPictureLayer = mapLayer;
      }
      canvas.drawPicture(_districtPicture!);
    }
    _drawRiverEdits(canvas);
    _drawElevation(canvas);
    if (mapLayer != CityMapLayer.factions &&
        mapLayer != CityMapLayer.sentiment) {
      _drawDistricts(canvas);
    }
    _drawMapLayer(canvas);
    _drawIndustrialPreview(canvas);
    _drawPlacementPreview(canvas);
    _drawTutorialMarker(canvas);
    final sorted = [..._buildings]
      ..sort((a, b) => (a.column + a.row).compareTo(b.column + b.row));
    final roadKeys = _buildings
        .where((building) => building.kind == 7)
        .map((building) => building.row * columns + building.column)
        .toSet();
    for (final building in sorted) {
      final key = building.row * columns + building.column;
      final progress = _constructionProgress[key];
      if (progress != null) {
        final center = cellCenter(building.column, building.row);
        canvas.save();
        canvas.translate(center.x, center.y);
        canvas.scale(.55 + .45 * progress, .18 + .82 * progress);
        canvas.translate(-center.x, -center.y);
        _drawBuilding(canvas, building, roadKeys);
        canvas.restore();
        _drawConstructionSite(canvas, Offset(center.x, center.y), progress);
      } else {
        _drawBuilding(canvas, building, roadKeys);
      }
      if (!isBuildingEnabled(building.column, building.row)) {
        final c = cellCenter(building.column, building.row);
        final paint = Paint()
          ..color = const Color(0xffe8a54d)
          ..strokeWidth = 2.5
          ..strokeCap = StrokeCap.round;
        canvas.drawCircle(Offset(c.x + 18, c.y - 12), 7,
            Paint()..color = const Color(0xff42342a));
        canvas.drawLine(
            Offset(c.x + 16, c.y - 15), Offset(c.x + 16, c.y - 9), paint);
        canvas.drawLine(
            Offset(c.x + 20, c.y - 15), Offset(c.x + 20, c.y - 9), paint);
      }
    }
    final ghostCell = previewCell ?? previewHover;
    if (ghostCell != null && previewKind < 12) {
      final center = cellCenter(ghostCell.column, ghostCell.row);
      final valid = placementError(ghostCell, previewKind,
              moving: previewMoving != null, name: previewBuildingName) ==
          null;
      final tint = Paint()
        ..color = valid ? const Color(0xaaadffbf) : const Color(0xaaff7777);
      canvas.saveLayer(
          Rect.fromLTWH(center.x - 45, center.y - 100, 90, 125), tint);
      _drawBuilding(
          canvas,
          _Building(ghostCell.column, ghostCell.row, previewKind,
              name: previewBuildingName),
          const {});
      canvas.restore();
    }
    _drawTraffic(canvas);
    _drawTrafficSignals(canvas);
    _drawPeople(canvas);
    if (showResidentLabels) _drawActivityLabels(canvas);
    _drawResidentDirections(canvas);
    _drawNightAtmosphere(canvas);
    canvas.restore();
  }

  final Map<String, TextPainter> _activityPainters = {};

  void _drawActivityLabels(Canvas canvas) {
    var count = 0;
    final occupied = <Rect>[];
    final visible = canvas.getLocalClipBounds().inflate(30);
    for (final resident in people.localResidents) {
      if (resident.onBus ||
          count >= 16 ||
          !visible.contains(Offset(resident.position.x, resident.position.y))) {
        continue;
      }
      final label = _activityLabel(resident);
      final painter = _activityPainters.putIfAbsent(
          label,
          () => TextPainter(
              text: TextSpan(
                  text: label,
                  style: const TextStyle(
                      color: Color(0xfffff3cf),
                      fontSize: 10,
                      fontWeight: FontWeight.w600)),
              textDirection: TextDirection.ltr)
            ..layout());
      final p = resident.position;
      final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(
              p.x - painter.width / 2 - 3, p.y - 25, painter.width + 6, 15),
          const Radius.circular(4));
      if (occupied.any((other) => other.overlaps(rect.outerRect))) continue;
      occupied.add(rect.outerRect);
      count++;
      canvas.drawRRect(rect, Paint()..color = const Color(0xd9233733));
      painter.paint(canvas, Offset(rect.left + 3, rect.top + 1));
    }
  }

  void _drawMapLayer(Canvas canvas) {
    if (mapLayer == CityMapLayer.none) return;
    void mark(int col, int row, Color color) {
      final c = cellCenter(col, row);
      final path = Path()
        ..moveTo(c.x, c.y - tileH / 2)
        ..lineTo(c.x + tileW / 2, c.y)
        ..lineTo(c.x, c.y + tileH / 2)
        ..lineTo(c.x - tileW / 2, c.y)
        ..close();
      canvas.drawPath(path, Paint()..color = color);
      canvas.drawPath(
          path,
          Paint()
            ..color = color.withAlpha(230)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2);
    }

    if (mapLayer == CityMapLayer.roads) {
      for (var row = 0; row < rows; row++) {
        for (var col = 0; col < columns; col++) {
          if (isPermanentRoadCell(col, row)) {
            mark(col, row, const Color(0x8849b9df));
          }
        }
      }
    }
    if (mapLayer == CityMapLayer.noise || mapLayer == CityMapLayer.pollution) {
      final greenPoints = _greenPoints();
      for (final building in _buildings) {
        if (building.name != 'Завод' && building.name != 'Каменоломня') {
          continue;
        }
        if (!isBuildingEnabled(building.column, building.row)) continue;
        final factory = building.name == 'Завод';
        final radius = tileW * (factory ? 4.5 : 2.5);
        final center = cellCenter(building.column, building.row);
        final color = mapLayer == CityMapLayer.noise
            ? (factory ? const Color(0xffec5947) : const Color(0xffffb74d))
            : (factory ? const Color(0xffb76be8) : const Color(0xffff8f50));
        for (var row = math.max(0, building.row - 9);
            row <= math.min(rows - 1, building.row + 9);
            row++) {
          for (var col = math.max(0, building.column - 9);
              col <= math.min(columns - 1, building.column + 9);
              col++) {
            final cell = cellCenter(col, row);
            final distance = math.sqrt(math.pow(cell.x - center.x, 2) +
                math.pow(cell.y - center.y, 2));
            if (distance >= radius) continue;
            final strength = (1 - distance / radius) *
                (1 -
                    _greenBufferStrength(
                        Offset(center.x, center.y), Offset(cell.x, cell.y),
                        points: greenPoints));
            if (strength < .05) continue;
            mark(col, row, color.withAlpha((35 + strength * 75).round()));
          }
        }
        canvas.drawCircle(
            Offset(center.x, center.y),
            radius,
            Paint()
              ..color = color.withAlpha(150)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 2);
      }
    }
    for (final b in _buildings) {
      final match = switch (mapLayer) {
        CityMapLayer.roads => b.kind == 7,
        CityMapLayer.housing => b.kind == 0,
        CityMapLayer.workplaces => !const {0, 4, 7, 11}.contains(b.kind),
        CityMapLayer.problems => !isBuildingEnabled(b.column, b.row),
        CityMapLayer.pollution => false,
        CityMapLayer.noise => false,
        CityMapLayer.factions => false,
        CityMapLayer.sentiment => false,
        CityMapLayer.none => false,
      };
      if (match) {
        mark(
            b.column,
            b.row,
            mapLayer == CityMapLayer.problems
                ? const Color(0x99f05b48)
                : const Color(0x8855d49a));
      }
    }
    final highlighted = highlightedIssueCell;
    if (highlighted != null) {
      final center = cellCenter(highlighted.column, highlighted.row);
      canvas.drawCircle(
          Offset(center.x, center.y),
          tileW * .7,
          Paint()
            ..color = const Color(0xffffdf67)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 4);
    }
  }

  void _drawIndustrialPreview(Canvas canvas) {
    final name = previewBuildingName;
    final focus = previewHover ?? previewCell;
    if (focus == null || (name != 'Завод' && name != 'Каменоломня')) return;
    final factory = name == 'Завод';
    final center = cellCenter(focus.column, focus.row);
    final radius = tileW * (factory ? 4.5 : 2.5);
    final color = factory ? const Color(0xffec5947) : const Color(0xffffb74d);
    canvas.drawCircle(
        Offset(center.x, center.y),
        radius,
        Paint()
          ..color = color.withAlpha(36)
          ..style = PaintingStyle.fill);
    canvas.drawCircle(
        Offset(center.x, center.y),
        radius,
        Paint()
          ..color = color.withAlpha(210)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
  }

  void _drawPlacementPreview(Canvas canvas) {
    final focus = previewHover ?? previewCell;
    if (focus == null) return;
    final marked = <GridCell>{
      ...previewRoads,
      if (previewCell != null) previewCell!
    };
    for (var row = math.max(0, focus.row - 2);
        row <= math.min(rows - 1, focus.row + 2);
        row++) {
      for (var col = math.max(0, focus.column - 2);
          col <= math.min(columns - 1, focus.column + 2);
          col++) {
        marked.add(GridCell(col, row));
      }
    }
    for (final cell in marked) {
      final center = cellCenter(cell.column, cell.row);
      final valid = previewKind >= 12
          ? kindAt(cell) == null && !isPermanentRoadCell(cell.column, cell.row)
          : placementError(cell, previewKind,
                  moving: previewMoving != null, name: previewBuildingName) ==
              null;
      final path = Path()
        ..moveTo(center.x, center.y - tileH / 2)
        ..lineTo(center.x + tileW / 2, center.y)
        ..lineTo(center.x, center.y + tileH / 2)
        ..lineTo(center.x - tileW / 2, center.y)
        ..close();
      final selected = cell == previewCell || previewRoads.contains(cell);
      canvas.drawPath(
          path,
          Paint()
            ..color = valid
                ? (selected ? const Color(0x9958e78a) : const Color(0x3358e78a))
                : (selected
                    ? const Color(0x99f35454)
                    : const Color(0x33f35454)));
      canvas.drawPath(
          path,
          Paint()
            ..color = valid ? const Color(0xff7dea9c) : const Color(0xfff76b61)
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 2 : .7);
    }
  }

  void _drawTutorialMarker(Canvas canvas) {
    final cell = suggestedCell ?? tutorialCell;
    if (cell == null) return;
    final c = cellCenter(cell.column, cell.row);
    final path = Path()
      ..moveTo(c.x, c.y - tileH / 2)
      ..lineTo(c.x + tileW / 2, c.y)
      ..lineTo(c.x, c.y + tileH / 2)
      ..lineTo(c.x - tileW / 2, c.y)
      ..close();
    final pulse = .65 + .25 * math.sin(_timeOfDay * 180 * 4);
    canvas.drawPath(
        path, Paint()..color = Color.fromRGBO(94, 239, 133, .28 * pulse));
    canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xff8bffa8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3);
    final arrow = Path()
      ..moveTo(c.x - 6, c.y - 35)
      ..lineTo(c.x + 6, c.y - 35)
      ..lineTo(c.x, c.y - 25)
      ..close();
    canvas.drawPath(arrow, Paint()..color = const Color(0xff8bffa8));
  }

  void _drawResidentDirections(Canvas canvas) {
    final resident =
        people.localResidents.where((r) => r.id == routeResidentId).firstOrNull;
    if (resident == null) return;
    final start = Offset(resident.position.x, resident.position.y);
    final targets = <(IsometricPoint?, Color)>[
      (resident.homePosition, const Color(0xff73c8ff)),
      (
        resident.workSite?.position ??
            people.sites
                .where((site) => site.mapId == resident.workplaceId)
                .firstOrNull
                ?.position,
        const Color(0xffffd05c)
      ),
      (resident.target?.position, const Color(0xff9aefaa)),
    ];
    for (final (target, color) in targets) {
      if (target == null) continue;
      final end = Offset(target.x, target.y);
      final route = _cityNavigation
          .preview(resident.position, target)
          .map((p) => Offset(p.x, p.y))
          .toList();
      final paint = Paint()
        ..color = color
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round;
      for (var i = 1; i < route.length; i++) {
        final a = route[i - 1], delta = route[i] - a;
        final length = delta.distance;
        if (length < 1) continue;
        final direction = delta / length;
        for (var d = 0.0; d < length; d += 9) {
          canvas.drawLine(a + direction * d,
              a + direction * math.min(d + 5, length), paint);
        }
      }
      canvas.drawCircle(end, 4, Paint()..color = color);
    }
    canvas.drawCircle(
        start,
        6,
        Paint()
          ..color = const Color(0xffffffff)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2);
  }

  List<Offset> get _trafficSignalCenters {
    final centers = <Offset>[];
    final keys = <int>{};
    for (final (column, row) in const [
      (7, 8),
      (13, 8),
      (19, 8),
      (7, 13),
      (13, 13),
      (19, 13),
      (7, 18),
      (13, 18),
      (19, 18),
    ]) {
      keys.add(row * columns + column);
    }
    for (final road in _buildings.where((b) => b.kind == 7)) {
      final degree = const [(1, 0), (-1, 0), (0, 1), (0, -1)]
          .where((d) => _buildings.any((other) =>
              other.kind == 7 &&
              other.column == road.column + d.$1 &&
              other.row == road.row + d.$2))
          .length;
      if (degree >= 3) keys.add(road.row * columns + road.column);
    }
    for (final key in keys) {
      final center = cellCenter(key % columns, key ~/ columns);
      centers.add(Offset(center.x, center.y));
    }
    return centers;
  }

  bool _signalAllows(Offset direction) {
    final phase = _signalClock;
    final amber = (phase >= 7 && phase < 9) || (phase >= 16 && phase < 18);
    if (amber) {
      return false; // amber is a clearance phase, not permission to enter
    }
    final greenAxis = phase < 7 ? 0 : 1;
    // In the isometric grid, the two road axes have opposite dx*dy signs.
    final vehicleAxis = direction.dx * direction.dy >= 0 ? 0 : 1;
    return vehicleAxis == greenAxis;
  }

  void _updateTraffic(double dt) {
    final routes = _trafficRoutes;
    final stage = (people.localResidents.length / 70).clamp(0, 1).toDouble();
    final targetCount = people.localResidents.length < 3 || routes.isEmpty
        ? 0
        : math.min(22, 2 + (stage * 20).floor());
    while (_trafficVehicles.length > targetCount) {
      _trafficVehicles.removeLast();
    }
    while (_trafficVehicles.length < targetCount) {
      final index = _trafficVehicles.length;
      _trafficVehicles.add(_TrafficVehicle(
        routeIndex: index % routes.length,
        progress: ((index * .173) % 1).toDouble(),
        speed: .0145 + (index % 4) * .00065,
      ));
    }
    final signals = _trafficSignalCenters;
    for (var i = 0; i < _trafficVehicles.length; i++) {
      final vehicle = _trafficVehicles[i];
      final route = routes[vehicle.routeIndex];
      final current = _sampleRoute(route, vehicle.progress);
      vehicle.stoppedAtSignal = false;
      vehicle.queued = false;

      // Look a short distance ahead along the route for the next junction.
      Offset? nextSignal;
      var nearestDistance = double.infinity;
      for (var step = 1; step <= 32; step++) {
        final lookAhead = (vehicle.progress + step * .00075) % 1;
        final ahead = _sampleRoute(route, lookAhead).$1;
        for (final signal in signals) {
          final distance = (signal - ahead).distance;
          if (distance < 13 && distance < nearestDistance) {
            nearestDistance = distance;
            nextSignal = signal;
          }
        }
        if (nextSignal != null) break;
      }

      var shouldStop = false;
      if (nextSignal != null && (nextSignal - current.$1).distance < 39) {
        shouldStop = !_signalAllows(current.$2);
      }

      // A following car keeps a safe gap to the nearest car ahead on the
      // same route. Circular distance handles closed commuter loops.
      var nearestGap = 1.0;
      for (var otherIndex = 0;
          otherIndex < _trafficVehicles.length;
          otherIndex++) {
        if (otherIndex == i) continue;
        final other = _trafficVehicles[otherIndex];
        if (other.routeIndex != vehicle.routeIndex) continue;
        final gap = (other.progress - vehicle.progress + 1) % 1;
        if (gap > .0001 && gap < nearestGap) nearestGap = gap;
      }
      if (nearestGap < .012) {
        shouldStop = true;
        vehicle.queued = true;
      }
      vehicle.stoppedAtSignal = shouldStop && !vehicle.queued;
      if (!shouldStop) {
        vehicle.progress = (vehicle.progress + vehicle.speed * dt) % 1;
      }
    }
  }

  void _drawTraffic(Canvas canvas) {
    final commuterRoutes = _trafficRoutes;
    final busRoutePoints = _busRoute?.points ?? const <Offset>[];
    final colors = [
      const Color(0xffbd594a),
      const Color(0xff6d9db7),
      const Color(0xffd2c6a6),
      const Color(0xff79966e),
      const Color(0xff514c48),
    ];
    for (var i = 0; i < _trafficVehicles.length; i++) {
      final vehicle = _trafficVehicles[i];
      if (commuterRoutes.isEmpty ||
          vehicle.routeIndex >= commuterRoutes.length) {
        continue;
      }
      final sample =
          _sampleRoute(commuterRoutes[vehicle.routeIndex], vehicle.progress);
      final tangentX = sample.$2.dx;
      final tangentY = sample.$2.dy;
      final tangentLength =
          math.max(1.0, math.sqrt(tangentX * tangentX + tangentY * tangentY));
      final laneSide = i.isEven ? -1.0 : 1.0;
      final x = sample.$1.dx + (-tangentY / tangentLength) * laneSide * 3.2;
      final y = sample.$1.dy + (tangentX / tangentLength) * laneSide * 3.2;
      final angle = math.atan2(tangentY, tangentX);
      const length = 17.0, height = 7.0;
      canvas.save();
      canvas.translate(x, y);
      canvas.rotate(angle);
      canvas.drawOval(
        Rect.fromCenter(center: Offset(1, 4), width: length + 3, height: 7),
        Paint()..color = const Color(0x880b1314),
      );
      final body = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: length, height: height),
        const Radius.circular(2),
      );
      // Dark chassis, painted body, glazed cabin and visible wheel arches.
      canvas.drawRRect(body, Paint()..color = const Color(0xff171b1b));
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
              center: Offset.zero, width: length - 1, height: height - 1),
          const Radius.circular(2),
        ),
        Paint()..color = colors[i % colors.length],
      );
      final wheelPaint = Paint()..color = const Color(0xff171b1b);
      for (final wx in [-5.5, 5.5]) {
        canvas.drawRRect(
            RRect.fromRectAndRadius(
                Rect.fromCenter(
                    center: Offset(wx, 3.2), width: 4.2, height: 2.5),
                const Radius.circular(1)),
            wheelPaint);
      }
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: const Offset(0, -1),
            width: 8,
            height: 3,
          ),
          const Radius.circular(1),
        ),
        Paint()..color = const Color(0xffb7d3d8),
      );
      // Windshield split, rear glass and warm headlamps make cars legible at zoom.
      canvas.drawLine(
          const Offset(2, -2.2),
          const Offset(2, 2.2),
          Paint()
            ..color = const Color(0xff426b78)
            ..strokeWidth = .7);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromCenter(
                  center: const Offset(-6.4, 0), width: 2.2, height: 3.5),
              const Radius.circular(.6)),
          Paint()..color = const Color(0xff8bbbc2));
      final lamp = Paint()..color = const Color(0xffffe6a3);
      canvas.drawCircle(Offset(length / 2 - 1, -1.5), .9, lamp);
      canvas.drawCircle(Offset(length / 2 - 1, 1.5), .9, lamp);
      canvas.drawCircle(Offset(-length / 2 + 1, -1.5), .65,
          Paint()..color = const Color(0xffd95c4c));
      canvas.drawCircle(Offset(-length / 2 + 1, 1.5), .65,
          Paint()..color = const Color(0xffd95c4c));
      if (vehicle.stoppedAtSignal || vehicle.queued) {
        final brake = Paint()..color = const Color(0xffff3028);
        canvas.drawCircle(Offset(-length / 2 + 1, -1.5), 1.25, brake);
        canvas.drawCircle(Offset(-length / 2 + 1, 1.5), 1.25, brake);
      }
      canvas.restore();
    }
    if (busRoutePoints.length > 1) {
      final hour = _timeOfDay * 24;
      final fleet = BusSchedule.fleetProgressesAt(
        hour,
        fleetSize: BusSchedule.fleetSize(
          hasDepot: hasActiveSite('транспортное депо') ||
              civilization.civicBuildings.contains('Транспортное депо'),
        ),
      );
      for (var vehicleId = 0; vehicleId < fleet.length; vehicleId++) {
        final sample = _sampleRoute(busRoutePoints, fleet[vehicleId]);
        final angle = math.atan2(sample.$2.dy, sample.$2.dx);
        canvas.save();
        canvas.translate(sample.$1.dx, sample.$1.dy);
        canvas.rotate(angle);
        const length = 28.0, height = 9.0;
        final body = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset.zero, width: length, height: height),
          const Radius.circular(2),
        );
        canvas.drawOval(
          Rect.fromCenter(
              center: const Offset(1, 4), width: length + 3, height: 7),
          Paint()..color = const Color(0x880b1314),
        );
        canvas.drawRRect(body, Paint()..color = const Color(0xffd3a84c));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
                center: const Offset(-1, -1), width: 16, height: 4.5),
            const Radius.circular(1),
          ),
          Paint()..color = const Color(0xffb7d3d8),
        );
        for (var window = -6; window <= 5; window += 4) {
          canvas.drawLine(
              Offset(window.toDouble(), -3.1),
              Offset(window.toDouble(), 1.2),
              Paint()
                ..color = const Color(0xff6d929a)
                ..strokeWidth = .6);
        }
        for (final wx in [-9.0, 9.0]) {
          canvas.drawCircle(
              Offset(wx, 4.1), 2.1, Paint()..color = const Color(0xff222b2d));
          canvas.drawCircle(
              Offset(wx, 4.1), .8, Paint()..color = const Color(0xffb8c1bd));
        }
        canvas.drawCircle(const Offset(13, -1.5), 1,
            Paint()..color = const Color(0xffffedb2));
        canvas.restore();
      }
    }
  }

  List<List<Offset>> _createTrafficRoutes() {
    List<List<Offset>> defaultRoutes() {
      // The starter district has six permanent avenues (three horizontal,
      // three vertical). Traffic follows these exact road centerlines.
      Offset point(int column, int row) {
        final p = cellCenter(column, row);
        return Offset(p.x, p.y);
      }

      return [
        [
          point(1, 8),
          point(7, 8),
          point(7, 13),
          point(13, 13),
          point(13, 8),
          point(19, 8),
          point(19, 13),
          point(26, 13)
        ],
        [
          point(26, 13),
          point(19, 13),
          point(19, 18),
          point(13, 18),
          point(13, 13),
          point(7, 13),
          point(7, 8),
          point(1, 8)
        ],
        [
          point(7, 1),
          point(7, 8),
          point(13, 8),
          point(13, 13),
          point(19, 13),
          point(19, 18),
          point(19, 22)
        ],
        [
          point(19, 22),
          point(19, 18),
          point(13, 18),
          point(13, 13),
          point(7, 13),
          point(7, 8),
          point(7, 1)
        ],
      ].map(_smoothRoute).toList(growable: false);
    }

    final roads = <int, _Building>{
      for (final road in _buildings.where((building) => building.kind == 7))
        road.row * columns + road.column: road,
    };
    if (roads.length < 2) return defaultRoutes();

    int? roadAtBuilding(_Building building) {
      for (final (dc, dr) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final column = building.column + dc, row = building.row + dr;
        if (column < 0 || column >= columns || row < 0 || row >= rows) continue;
        final key = row * columns + column;
        if (roads.containsKey(key)) return key;
      }
      return null;
    }

    List<int> roadPath(int start, int destination) {
      final queue = <int>[start];
      final previous = <int, int?>{start: null};
      for (var cursor = 0; cursor < queue.length; cursor++) {
        final current = queue[cursor];
        if (current == destination) break;
        final row = current ~/ columns, column = current % columns;
        for (final (dc, dr) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nextColumn = column + dc, nextRow = row + dr;
          if (nextColumn < 0 ||
              nextColumn >= columns ||
              nextRow < 0 ||
              nextRow >= rows) {
            continue;
          }
          final next = nextRow * columns + nextColumn;
          if (roads.containsKey(next) && !previous.containsKey(next)) {
            previous[next] = current;
            queue.add(next);
          }
        }
      }
      if (!previous.containsKey(destination)) return const [];
      final path = <int>[];
      int? current = destination;
      while (current != null) {
        path.add(current);
        current = previous[current];
      }
      return path.reversed.toList(growable: false);
    }

    final homes = _buildings.where((building) => building.kind == 0);
    final workplaces = _buildings.where(
        (building) => const {1, 2, 3, 5, 6, 8, 9, 10}.contains(building.kind));
    final routes = <List<Offset>>[];
    for (final home in homes) {
      final homeRoad = roadAtBuilding(home);
      if (homeRoad == null) continue;
      for (final workplace in workplaces) {
        final workRoad = roadAtBuilding(workplace);
        if (workRoad == null || workRoad == homeRoad) continue;
        final path = roadPath(homeRoad, workRoad);
        if (path.length < 2) continue;
        final homeCenter = cellCenter(home.column, home.row);
        final workCenter = cellCenter(workplace.column, workplace.row);
        final points = <Offset>[
          Offset(homeCenter.x, homeCenter.y),
          for (final key in path)
            Offset(cellCenter(roads[key]!.column, roads[key]!.row).x,
                cellCenter(roads[key]!.column, roads[key]!.row).y),
          Offset(workCenter.x, workCenter.y),
        ];
        routes
          ..add(points)
          ..add(points.reversed.toList(growable: false));
        if (routes.length >= 12) {
          return routes.map(_smoothRoute).toList(growable: false);
        }
      }
    }
    // Once the player has started laying roads, never send traffic onto the
    // hard-coded starter avenues when the custom network is disconnected.
    // That old fallback made cars appear to ignore the road tiles entirely.
    if (routes.isEmpty) {
      return roads.length >= 2 ? const <List<Offset>>[] : defaultRoutes();
    }
    return routes.map(_smoothRoute).toList(growable: false);
  }

  static List<Offset> _smoothRoute(List<Offset> points) {
    if (points.length < 3) return points;
    final result = <Offset>[points.first];
    for (var i = 1; i < points.length - 1; i++) {
      final previous = points[i - 1];
      final corner = points[i];
      final next = points[i + 1];
      final incoming = corner + (previous - corner) * .28;
      final outgoing = corner + (next - corner) * .28;
      result.add(incoming);
      for (var step = 1; step <= 5; step++) {
        final t = step / 5;
        final oneMinus = 1 - t;
        result.add(incoming * (oneMinus * oneMinus) +
            corner * (2 * oneMinus * t) +
            outgoing * (t * t));
      }
    }
    result.add(points.last);
    return result;
  }

  _BusRoute? _createBusRoute() {
    final stops = _buildings.where((building) => building.kind == 11).toList()
      ..sort((a, b) =>
          (a.row * columns + a.column).compareTo(b.row * columns + b.column));
    if (stops.length < 2) return null;
    final roads = <int, _Building>{
      for (final road in _buildings.where((building) => building.kind == 7))
        road.row * columns + road.column: road,
    };
    int? attachedRoadKey(_Building stop) {
      for (final (dc, dr) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
        final column = stop.column + dc, row = stop.row + dr;
        if (column < 0 || column >= columns || row < 0 || row >= rows) continue;
        final roadKey = row * columns + column;
        if (roads.containsKey(roadKey)) return roadKey;
      }
      return null;
    }

    List<int> roadPath(int start, int destination) {
      if (!roads.containsKey(start) || !roads.containsKey(destination)) {
        return const [];
      }
      final queue = <int>[start];
      final previous = <int, int?>{start: null};
      for (var cursor = 0; cursor < queue.length; cursor++) {
        final key = queue[cursor];
        if (key == destination) break;
        final row = key ~/ columns, column = key % columns;
        for (final (dc, dr) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nextColumn = column + dc, nextRow = row + dr;
          if (nextColumn < 0 ||
              nextColumn >= columns ||
              nextRow < 0 ||
              nextRow >= rows) {
            continue;
          }
          final nextKey = nextRow * columns + nextColumn;
          if (roads.containsKey(nextKey) && !previous.containsKey(nextKey)) {
            previous[nextKey] = key;
            queue.add(nextKey);
          }
        }
      }
      if (!previous.containsKey(destination)) return const [];
      final path = <int>[];
      int? key = destination;
      while (key != null) {
        path.add(key);
        key = previous[key];
      }
      return path.reversed.toList(growable: false);
    }

    final roadKeys = stops.map(attachedRoadKey).toList();
    if (roadKeys.any((key) => key == null)) return null;
    final points = <Offset>[];
    final stopPointIndexes = <int, int>{};
    for (var i = 0; i < stops.length; i++) {
      final from = stops[i], to = stops[(i + 1) % stops.length];
      final path = roadPath(roadKeys[i]!, roadKeys[(i + 1) % stops.length]!);
      if (path.isEmpty) return null;
      if (points.isEmpty) {
        final position = cellCenter(from.column, from.row);
        points.add(Offset(position.x, position.y));
        stopPointIndexes[from.row * columns + from.column] = 0;
      }
      for (final roadKey in path) {
        final road = roads[roadKey]!;
        final position = cellCenter(road.column, road.row);
        points.add(Offset(position.x, position.y));
      }
      final stopPosition = cellCenter(to.column, to.row);
      points.add(Offset(stopPosition.x, stopPosition.y));
      stopPointIndexes[to.row * columns + to.column] = points.length - 1;
    }
    if (points.length < 2) return null;
    var totalLength = 0.0;
    final lengthAtIndex = List<double>.filled(points.length, 0);
    for (var i = 1; i < points.length; i++) {
      totalLength += (points[i] - points[i - 1]).distance;
      lengthAtIndex[i] = totalLength;
    }
    if (totalLength == 0) return null;
    final progressByStop = <int, double>{
      for (final entry in stopPointIndexes.entries)
        entry.key: (lengthAtIndex[entry.value] / totalLength) % 1,
    };
    return _BusRoute(points: points, stopProgress: progressByStop);
  }

  static (Offset, Offset) _sampleRoute(List<Offset> points, double progress) {
    var totalLength = 0.0;
    final lengths = <double>[];
    for (var i = 1; i < points.length; i++) {
      final delta = points[i] - points[i - 1];
      final length = delta.distance;
      lengths.add(length);
      totalLength += length;
    }
    var remaining = totalLength * progress;
    for (var i = 0; i < lengths.length; i++) {
      final length = lengths[i];
      if (remaining <= length || i == lengths.length - 1) {
        final from = points[i], to = points[i + 1];
        final fraction =
            length == 0 ? 0.0 : (remaining / length).clamp(0, 1).toDouble();
        return (from + (to - from) * fraction, to - from);
      }
      remaining -= length;
    }
    return (points.last, points.last - points[points.length - 2]);
  }

  void _drawDistrictLife(Canvas canvas) {
    final stroke = Paint()
      ..color = const Color(0xffe2d8b0).withAlpha(190)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final id = DistrictLife.districtAt(col, row);
        final district = districtLife.districts[id];
        Color? color;
        if (mapLayer == CityMapLayer.sentiment) {
          color = Color.lerp(const Color(0xffe35c4d), const Color(0xff59bd86),
              (district.trust - district.fear * .35).clamp(0, 1));
        } else if (district.contested) {
          color = const Color(0xffffcf66);
        } else if (district.owner != null) {
          final faction = civilization.factions
              .where((f) => f.id == district.owner)
              .firstOrNull;
          if (faction != null) color = Color(faction.color);
        }
        final p = cellCenter(col, row);
        final top = Offset(p.x, p.y - tileH / 2);
        final right = Offset(p.x + tileW / 2, p.y);
        final bottom = Offset(p.x, p.y + tileH / 2);
        final left = Offset(p.x - tileW / 2, p.y);
        if (color != null) {
          final tile = Path()..addPolygon([top, right, bottom, left], true);
          canvas.drawPath(tile, Paint()..color = color.withAlpha(72));
        }
        if (col == 0 || DistrictLife.districtAt(col - 1, row) != id) {
          canvas.drawLine(left, top, stroke);
        }
        if (row == 0 || DistrictLife.districtAt(col, row - 1) != id) {
          canvas.drawLine(top, right, stroke);
        }
        if (col == columns - 1 || DistrictLife.districtAt(col + 1, row) != id) {
          canvas.drawLine(right, bottom, stroke);
        }
        if (row == rows - 1 || DistrictLife.districtAt(col, row + 1) != id) {
          canvas.drawLine(bottom, left, stroke);
        }
      }
    }
  }

  void _drawTerrain(Canvas canvas, {bool overridesOnly = false}) {
    final fill = Paint();
    for (var row = 0; row < rows; row++) {
      for (var col = 0; col < columns; col++) {
        final type = _terrainOverrides[row * columns + col];
        if (overridesOnly && type == null) continue;
        final c = cellCenter(col, row);
        final diamond = Path()
          ..moveTo(c.x, c.y - tileH / 2)
          ..lineTo(c.x + tileW / 2, c.y)
          ..lineTo(c.x, c.y + tileH / 2)
          ..lineTo(c.x - tileW / 2, c.y)
          ..close();
        fill.color = switch (type) {
          0 => const Color(0xff89a94d),
          1 => const Color(0xff285b35),
          2 => const Color(0xaa2789b6),
          3 => const Color(0xff8a795a),
          _ => Color.lerp(const Color(0xff467b48), const Color(0xff8da75d),
              ((col * 19 + row * 13) % 9) / 100)!,
        };
        canvas.drawPath(diamond, fill);
        canvas.drawPath(
            diamond,
            Paint()
              ..color = const Color(0x2276a75b)
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1);
        if (type == 3) {
          final hill = Path()
            ..moveTo(c.x - 16, c.y + 5)
            ..lineTo(c.x, c.y - 13)
            ..lineTo(c.x + 16, c.y + 5)
            ..close();
          canvas.drawPath(hill, Paint()..color = const Color(0xffb5a17b));
          canvas.drawPath(
              hill,
              Paint()
                ..color = const Color(0xff5d5344)
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.5);
        }
      }
    }
  }

  void _drawRiverEdits(Canvas canvas) {
    final waterEdge = Paint()
      ..color = const Color(0xaa317f91)
      ..strokeWidth = 19
      ..strokeCap = StrokeCap.round;
    final water = Paint()
      ..color = const Color(0xff56bfd0)
      ..strokeWidth = 11
      ..strokeCap = StrokeCap.round;
    for (final key in _riverCells) {
      final column = key % columns, row = key ~/ columns;
      final center = cellCenter(column, row);
      for (final (dc, dr) in const [(1, 0), (0, 1)]) {
        final nextColumn = column + dc, nextRow = row + dr;
        if (nextColumn >= columns || nextRow >= rows) continue;
        if (!_riverCells.contains(nextRow * columns + nextColumn)) continue;
        final next = cellCenter(nextColumn, nextRow);
        canvas.drawLine(
            Offset(center.x, center.y), Offset(next.x, next.y), waterEdge);
        canvas.drawLine(
            Offset(center.x, center.y), Offset(next.x, next.y), water);
      }
      canvas.drawCircle(
          Offset(center.x, center.y), 6, Paint()..color = water.color);
    }
  }

  void _drawElevation(Canvas canvas) {
    const contourColors = [
      Color(0xaae5d19c),
      Color(0xccd4bd85),
      Color(0xfff0dda5),
    ];
    for (final entry in _elevationOverrides.entries) {
      final column = entry.key % columns, row = entry.key ~/ columns;
      final center = cellCenter(column, row);
      for (var contour = 0; contour < entry.value; contour++) {
        final inset = contour * 5.0 + 2;
        final outline = Path()
          ..moveTo(center.x, center.y - tileH / 2 + inset)
          ..lineTo(center.x + tileW / 2 - inset, center.y)
          ..lineTo(center.x, center.y + tileH / 2 - inset)
          ..lineTo(center.x - tileW / 2 + inset, center.y)
          ..close();
        canvas.drawPath(
            outline,
            Paint()
              ..color = contourColors[entry.value - 1]
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5);
      }
      final peak = Offset(center.x, center.y - 3.0 * entry.value);
      canvas.drawCircle(peak, 2.5 + entry.value,
          Paint()..color = contourColors[entry.value - 1]);
    }
  }

  void _drawDistricts(Canvas canvas) {
    const colors = [
      Color(0x5574c7ff),
      Color(0x55ffc107),
      Color(0x55ff8f00),
      Color(0x554caf50),
    ];
    for (final entry in _districtOverrides.entries) {
      final column = entry.key % columns, row = entry.key ~/ columns;
      final center = cellCenter(column, row);
      final diamond = Path()
        ..moveTo(center.x, center.y - tileH / 2)
        ..lineTo(center.x + tileW / 2, center.y)
        ..lineTo(center.x, center.y + tileH / 2)
        ..lineTo(center.x - tileW / 2, center.y)
        ..close();
      canvas.drawPath(diamond, Paint()..color = colors[entry.value]);
      canvas.drawPath(
          diamond,
          Paint()
            ..color = colors[entry.value].withAlpha(210)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5);
    }
  }

  void _drawRoads(Canvas canvas) {
    // Streets are drawn as a layered system: planted verge, paved sidewalk,
    // curb, asphalt, lane markings and pedestrian crossings. This keeps the
    // city readable as a continuous world instead of disconnected tile icons.
    final roadLines = <(Offset, Offset)>[];
    for (final row in [8, 13, 18]) {
      final a = cellCenter(1, row), b = cellCenter(columns - 2, row);
      roadLines.add((Offset(a.x, a.y), Offset(b.x, b.y)));
    }
    for (final col in [7, 13, 19]) {
      final a = cellCenter(col, 1), b = cellCenter(col, rows - 2);
      roadLines.add((Offset(a.x, a.y), Offset(b.x, b.y)));
    }
    for (final (a, b) in roadLines) {
      canvas.drawLine(
          a,
          b,
          Paint()
            ..color = const Color(0xff31513b)
            ..strokeWidth = 34
            ..strokeCap = StrokeCap.round);
      canvas.drawLine(
          a,
          b,
          Paint()
            ..color = const Color(0xffc4b99b)
            ..strokeWidth = 29
            ..strokeCap = StrokeCap.round);
      canvas.drawLine(
          a,
          b,
          Paint()
            ..color = const Color(0xff777b78)
            ..strokeWidth = 23
            ..strokeCap = StrokeCap.round);
      canvas.drawLine(
          a,
          b,
          Paint()
            ..color = const Color(0xff565e5d)
            ..strokeWidth = 1.2
            ..strokeCap = StrokeCap.round);
      // Broken center lines, evenly spaced along every street.
      final delta = b - a;
      final length = delta.distance;
      final direction = delta / length;
      for (var d = 12.0; d < length - 8; d += 25) {
        final p1 = a + direction * d;
        final p2 = a + direction * math.min(d + 9, length - 4).toDouble();
        canvas.drawLine(
            p1,
            p2,
            Paint()
              ..color = const Color(0xffe8d9a9)
              ..strokeWidth = 1.4
              ..strokeCap = StrokeCap.round);
      }
      // Fine curb highlights on both sides.
      final normal = Offset(-direction.dy, direction.dx) * 13.5;
      canvas.drawLine(
          a + normal,
          b + normal,
          Paint()
            ..color = const Color(0x99f2e5c5)
            ..strokeWidth = 1.1);
      canvas.drawLine(
          a - normal,
          b - normal,
          Paint()
            ..color = const Color(0x99f2e5c5)
            ..strokeWidth = 1.1);
    }

    // Raised pedestrian crossings at each of the six major intersections.
    for (final row in [8, 13, 18]) {
      for (final col in [7, 13, 19]) {
        final c = cellCenter(col, row);
        for (var stripe = -3; stripe <= 3; stripe++) {
          final offset = stripe * 3.2;
          canvas.drawLine(
            Offset(c.x - 10 + offset, c.y + 5 + offset * .5),
            Offset(c.x + 10 + offset, c.y - 5 + offset * .5),
            Paint()
              ..color = const Color(0xfff1ead5)
              ..strokeWidth = 2.0
              ..strokeCap = StrokeCap.round,
          );
        }
        canvas.drawCircle(
            Offset(c.x, c.y), 2.2, Paint()..color = const Color(0xffe5c86e));
      }
    }

    // Roundabout in the central district, with planted island and curb rings.
    final center = cellCenter(13, 13);
    canvas.drawCircle(Offset(center.x, center.y + 2), 27,
        Paint()..color = const Color(0xffc5b99a));
    canvas.drawCircle(Offset(center.x, center.y), 23,
        Paint()..color = const Color(0xff626c68));
    canvas.drawCircle(Offset(center.x, center.y), 17,
        Paint()..color = const Color(0xffb6c49a));
    canvas.drawCircle(Offset(center.x, center.y - 2), 12,
        Paint()..color = const Color(0xff397e48));
    canvas.drawCircle(Offset(center.x - 3, center.y - 6), 5,
        Paint()..color = const Color(0xff69a85c));
    canvas.drawCircle(Offset(center.x + 4, center.y + 1), 3,
        Paint()..color = const Color(0xff8ab66a));
  }

  void _drawRiver(Canvas canvas) {
    final river = Path();
    for (var i = 0; i < rows; i++) {
      final p = cellCenter(24 + (i % 3 == 0 ? 1 : 0), i);
      if (i == 0) {
        river.moveTo(p.x, p.y);
      } else {
        river.lineTo(p.x, p.y);
      }
    }
    canvas.drawPath(
        river,
        Paint()
          ..color = const Color(0x994ec1d1)
          ..strokeWidth = 30
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round);
    canvas.drawPath(
        river,
        Paint()
          ..color = const Color(0xff64c7d0)
          ..strokeWidth = 19
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round);
  }

  void _drawTrees(Canvas canvas, {bool overridesOnly = false}) {
    final positions = <Offset>[];
    if (overridesOnly) {
      for (final entry in _terrainOverrides.entries) {
        if (entry.value != 1) continue;
        final c = cellCenter(entry.key % columns, entry.key ~/ columns);
        positions.add(Offset(c.x, c.y));
      }
    } else {
      for (var row = 1; row < rows; row += 2) {
        for (var col = 1; col < columns; col += 2) {
          final key = row * columns + col;
          final override = _terrainOverrides[key];
          if (override != null && override != 1) continue;
          if ((col * 7 + row * 11) % 13 < 5 || col > 22) continue;
          // Keep the main avenues and building footprints clear.
          if ([8, 13, 18].contains(row) || [7, 13, 19].contains(col)) continue;
          if (_buildings.any((b) =>
              (b.column - col).abs() <= 1 &&
              (b.row - row).abs() <= 1 &&
              b.kind != 7)) {
            continue;
          }
          final c = cellCenter(col, row);
          positions.add(Offset(c.x, c.y));
        }
      }
    }
    for (var i = 0; i < positions.length; i++) {
      final p = positions[i];
      final scale = .78 + (i % 4) * .12;
      final crown = 8.0 * scale;
      canvas.drawOval(
          Rect.fromCenter(
              center: Offset(p.dx + 3, p.dy + 7),
              width: 24 * scale,
              height: 9 * scale),
          Paint()..color = const Color(0x550b1c13));
      // Trunk and two visible branches give the tree a real 3D silhouette.
      canvas.drawRect(
          Rect.fromLTWH(
              p.dx - 2 * scale, p.dy - 12 * scale, 4 * scale, 17 * scale),
          Paint()..color = const Color(0xff725039));
      canvas.drawLine(
          Offset(p.dx, p.dy - 8 * scale),
          Offset(p.dx - 6 * scale, p.dy - 16 * scale),
          Paint()
            ..color = const Color(0xff806044)
            ..strokeWidth = 2 * scale);
      canvas.drawLine(
          Offset(p.dx, p.dy - 8 * scale),
          Offset(p.dx + 6 * scale, p.dy - 17 * scale),
          Paint()
            ..color = const Color(0xff806044)
            ..strokeWidth = 2 * scale);
      canvas.drawCircle(Offset(p.dx + 1, p.dy - 17 * scale), crown + 2,
          Paint()..color = const Color(0xff285d36));
      canvas.drawCircle(Offset(p.dx - 5 * scale, p.dy - 19 * scale),
          crown * .72, Paint()..color = const Color(0xff397c40));
      canvas.drawCircle(Offset(p.dx + 7 * scale, p.dy - 20 * scale),
          crown * .68, Paint()..color = const Color(0xff4a9149));
      canvas.drawCircle(Offset(p.dx - 1 * scale, p.dy - 24 * scale),
          crown * .58, Paint()..color = const Color(0xff70a952));
      canvas.drawCircle(Offset(p.dx - 4 * scale, p.dy - 25 * scale),
          2.5 * scale, Paint()..color = const Color(0x99c0d77a));
    }
  }

  void _drawBuilding(Canvas canvas, _Building b, Set<int> roadKeys) {
    final c = cellCenter(b.column, b.row);
    if (b.kind == 7) {
      final road = Path()
        ..moveTo(c.x, c.y - tileH / 2)
        ..lineTo(c.x + tileW / 2, c.y)
        ..lineTo(c.x, c.y + tileH / 2)
        ..lineTo(c.x - tileW / 2, c.y)
        ..close();
      canvas.drawPath(road, Paint()..color = const Color(0x880d1714));
      canvas.save();
      canvas.translate(0, 2);
      canvas.drawPath(road, Paint()..color = const Color(0xff69695f));
      canvas.restore();
      final centerLine = Paint()
        ..color = const Color(0xffe1d1a3)
        ..strokeWidth = 1.4
        ..strokeCap = StrokeCap.round;
      for (final (dc, dr, dx, dy) in const [
        (1, 0, 34.0, 18.0),
        (-1, 0, -34.0, -18.0),
        (0, 1, -34.0, 18.0),
        (0, -1, 34.0, -18.0),
      ]) {
        final nextColumn = b.column + dc, nextRow = b.row + dr;
        final connected = nextColumn >= 0 &&
            nextColumn < columns &&
            nextRow >= 0 &&
            nextRow < rows &&
            roadKeys.contains(nextRow * columns + nextColumn);
        if (connected) {
          canvas.drawLine(
              Offset(c.x, c.y), Offset(c.x + dx, c.y + dy), centerLine);
        }
      }
      return;
    }
    if (b.kind == 8) {
      canvas.drawLine(
          Offset(c.x - 5, c.y + 3),
          Offset(c.x + 28, c.y + 3),
          Paint()
            ..color = const Color(0xff8b6744)
            ..strokeWidth = 6
            ..strokeCap = StrokeCap.round);
      for (var plank = 0; plank < 4; plank++) {
        final x = c.x + plank * 7;
        canvas.drawLine(
            Offset(x, c.y - 2),
            Offset(x, c.y + 8),
            Paint()
              ..color = const Color(0xffc49a62)
              ..strokeWidth = 2);
      }
      canvas.drawLine(
          Offset(c.x + 22, c.y - 4),
          Offset(c.x + 22, c.y + 6),
          Paint()
            ..color = const Color(0xffe5d8a6)
            ..strokeWidth = 2);
      return;
    }
    if (b.kind == 11) {
      canvas.drawLine(
          Offset(c.x, c.y + 8),
          Offset(c.x, c.y - 14),
          Paint()
            ..color = const Color(0xffd7d5c8)
            ..strokeWidth = 2);
      final sign = RRect.fromRectAndRadius(
          Rect.fromLTWH(c.x - 10, c.y - 24, 20, 14), const Radius.circular(3));
      canvas.drawRRect(sign, Paint()..color = const Color(0xff246b84));
      canvas.drawRRect(
          sign,
          Paint()
            ..color = const Color(0xffc7edf0)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1);
      canvas.drawRect(Rect.fromLTWH(c.x - 5, c.y - 21, 10, 4),
          Paint()..color = const Color(0xfff2d778));
      canvas.drawCircle(Offset(c.x - 5, c.y - 15), 1,
          Paint()..color = const Color(0xffeaf7f7));
      canvas.drawCircle(Offset(c.x + 5, c.y - 15), 1,
          Paint()..color = const Color(0xffeaf7f7));
      return;
    }
    if (b.kind == 4) {
      canvas.drawOval(
          Rect.fromCenter(center: Offset(c.x, c.y + 2), width: 41, height: 17),
          Paint()..color = const Color(0xff658c4b));
      canvas.drawCircle(
          Offset(c.x, c.y - 12), 8, Paint()..color = const Color(0xff3d7d43));
      return;
    }
    if (b.kind == 1) {
      final field = Path()
        ..moveTo(c.x - 28, c.y + 7)
        ..lineTo(c.x - 7, c.y - 4)
        ..lineTo(c.x + 10, c.y + 5)
        ..lineTo(c.x - 12, c.y + 17)
        ..close();
      canvas.drawPath(field, Paint()..color = const Color(0xff765532));
      final cropColor = climate.seasonIndex == 3
          ? const Color(0xff9a895d)
          : climate.seasonIndex == 2
              ? const Color(0xffd3b24e)
              : const Color(0xff6e963e);
      final crops = Paint()
        ..color = cropColor
        ..strokeWidth = 1.7;
      for (var line = 0; line < 4; line++) {
        final y = c.y + 3 + line * 3.1;
        canvas.drawLine(Offset(c.x - 24 + line * 1.2, y),
            Offset(c.x - 4 + line * 1.2, y - 10), crops);
      }
    }
    if (b.kind == 9) {
      for (var animal = 0; animal < 3; animal++) {
        final point = Offset(c.x - 20 + animal * 8, c.y + 14);
        canvas.drawOval(
            Rect.fromCenter(center: point, width: 7, height: 5),
            Paint()
              ..color = animal.isEven
                  ? const Color(0xffeee3c7)
                  : const Color(0xff79553b));
        canvas.drawCircle(point + const Offset(3, -1), 2,
            Paint()..color = const Color(0xff2a2924));
      }
    }
    if (b.kind == 10) {
      for (var row = 0; row < 2; row++) {
        for (var crate = 0; crate < 3; crate++) {
          canvas.drawRect(
              Rect.fromLTWH(c.x - 11 + crate * 8, c.y + 5 + row * 6, 6, 5),
              Paint()..color = const Color(0xffb78242));
        }
      }
    }
    if (b.name == 'Каменоломня') {
      _drawQuarry(canvas, Offset(c.x, c.y));
      return;
    }
    if (b.name == 'Завод') {
      _drawFactory(canvas, Offset(c.x, c.y));
      return;
    }
    if ({0, 2, 3, 5, 6}.contains(b.kind)) {
      final styleSeed = (b.column * 17 + b.row * 31 + b.kind * 7) & 0x7fffffff;
      _drawDetailedBuilding(canvas, Offset(c.x, c.y), b.kind,
          styleSeed: styleSeed);
      if (b.name != null) {
        _drawCivicSign(canvas, Offset(c.x, c.y), b.name!, b.kind, styleSeed);
      }
      return;
    }
    final palette = [
      const Color(0xffe4d2a5),
      const Color(0xffc67e4b),
      const Color(0xffb4c3c1),
      const Color(0xffddc27e),
      const Color(0xffc1ad79),
      const Color(0xffbacbd0),
      const Color(0xffd3c19d),
      const Color(0xff80785d),
      const Color(0xff9a754d),
      const Color(0xffb1874f),
    ];
    final base = palette[b.kind.clamp(0, palette.length - 1)];
    final shadow = Path()
      ..moveTo(c.x, c.y - 21)
      ..lineTo(c.x + 23, c.y - 9)
      ..lineTo(c.x, c.y + 3)
      ..lineTo(c.x - 23, c.y - 9)
      ..close();
    canvas.drawPath(shadow, Paint()..color = const Color(0x660d1714));
    final left = Path()
      ..moveTo(c.x - 17, c.y - 15)
      ..lineTo(c.x, c.y - 7)
      ..lineTo(c.x, c.y + 14)
      ..lineTo(c.x - 17, c.y + 5)
      ..close();
    final right = Path()
      ..moveTo(c.x, c.y - 7)
      ..lineTo(c.x + 17, c.y - 15)
      ..lineTo(c.x + 17, c.y + 5)
      ..lineTo(c.x, c.y + 14)
      ..close();
    canvas.drawPath(left, Paint()..color = base);
    canvas.drawPath(
        right, Paint()..color = Color.lerp(base, Colors.black, .2)!);
    final roof = Path()
      ..moveTo(c.x - 20, c.y - 15)
      ..lineTo(c.x, c.y - 28)
      ..lineTo(c.x + 20, c.y - 15)
      ..lineTo(c.x, c.y - 5)
      ..close();
    final roofColor = b.kind == 9
        ? const Color(0xff76563a)
        : b.kind == 10
            ? const Color(0xff996333)
            : const Color(0xff9d4937);
    canvas.drawPath(roof, Paint()..color = roofColor);
    canvas.drawRect(Rect.fromLTWH(c.x - 3, c.y - 2, 6, 12),
        Paint()..color = const Color(0xff563d2b));
    canvas.drawRect(Rect.fromLTWH(c.x - 12, c.y - 8, 5, 5),
        Paint()..color = const Color(0xff75c4ce));
    canvas.drawRect(Rect.fromLTWH(c.x + 7, c.y - 10, 5, 5),
        Paint()..color = const Color(0xff75c4ce));
  }

  void _drawQuarry(Canvas canvas, Offset c) {
    canvas.drawOval(
        Rect.fromCenter(center: Offset(c.dx, c.dy + 5), width: 46, height: 17),
        Paint()..color = const Color(0x55301e13));
    final rocks = [
      (Offset(c.dx - 13, c.dy - 1), 10.0, const Color(0xff7b817b)),
      (Offset(c.dx + 1, c.dy - 4), 13.0, const Color(0xff989a8e)),
      (Offset(c.dx + 14, c.dy + 1), 9.0, const Color(0xff666f70)),
      (Offset(c.dx - 4, c.dy + 4), 8.0, const Color(0xffb0a58b)),
    ];
    for (final (center, radius, color) in rocks) {
      final stone = Path()
        ..moveTo(center.dx - radius, center.dy + radius * .35)
        ..lineTo(center.dx - radius * .55, center.dy - radius * .62)
        ..lineTo(center.dx + radius * .2, center.dy - radius)
        ..lineTo(center.dx + radius, center.dy - radius * .15)
        ..lineTo(center.dx + radius * .55, center.dy + radius * .72)
        ..close();
      canvas.drawPath(stone, Paint()..color = color);
      canvas.drawLine(
          Offset(center.dx - radius * .35, center.dy - radius * .45),
          Offset(center.dx + radius * .18, center.dy - radius * .8),
          Paint()
            ..color = const Color(0x668b938d)
            ..strokeWidth = 1.2);
    }
    canvas.drawLine(
        Offset(c.dx - 19, c.dy - 4),
        Offset(c.dx - 8, c.dy - 17),
        Paint()
          ..color = const Color(0xff725039)
          ..strokeWidth = 2.2
          ..strokeCap = StrokeCap.round);
    canvas.drawLine(
        Offset(c.dx - 13, c.dy - 18),
        Offset(c.dx - 5, c.dy - 15),
        Paint()
          ..color = const Color(0xffc1c4ba)
          ..strokeWidth = 2
          ..strokeCap = StrokeCap.round);
  }

  void _drawFactory(Canvas canvas, Offset c) {
    final front = Path()
      ..moveTo(c.dx - 23, c.dy - 3)
      ..lineTo(c.dx, c.dy + 8)
      ..lineTo(c.dx, c.dy - 12)
      ..lineTo(c.dx - 23, c.dy - 22)
      ..close();
    final side = Path()
      ..moveTo(c.dx, c.dy + 8)
      ..lineTo(c.dx + 23, c.dy - 3)
      ..lineTo(c.dx + 23, c.dy - 24)
      ..lineTo(c.dx, c.dy - 12)
      ..close();
    final roof = Path()
      ..moveTo(c.dx - 23, c.dy - 22)
      ..lineTo(c.dx, c.dy - 34)
      ..lineTo(c.dx + 23, c.dy - 24)
      ..lineTo(c.dx, c.dy - 12)
      ..close();
    canvas.drawPath(front, Paint()..color = const Color(0xff8c765d));
    canvas.drawPath(side, Paint()..color = const Color(0xff64736d));
    canvas.drawPath(roof, Paint()..color = const Color(0xff995e43));
    for (var i = 0; i < 3; i++) {
      canvas.drawRect(Rect.fromLTWH(c.dx - 16 + i * 9, c.dy - 14, 5, 8),
          Paint()..color = const Color(0xffbed3c6));
    }
    canvas.drawRect(Rect.fromLTWH(c.dx + 10, c.dy - 37, 6, 24),
        Paint()..color = const Color(0xff626d6a));
    canvas.drawRect(Rect.fromLTWH(c.dx + 8, c.dy - 39, 10, 4),
        Paint()..color = const Color(0xffa7503e));
    canvas.drawOval(
        Rect.fromCenter(
            center: Offset(c.dx + 17, c.dy - 47), width: 11, height: 6),
        Paint()..color = const Color(0x667c827d));
  }

  void _drawCivicSign(
      Canvas canvas, Offset c, String name, int kind, int seed) {
    final style = seed % 4;
    final floors = kind == 6
        ? 4
        : kind == 3
            ? 3
            : 2;
    final height = floors * (style == 2 ? 9.0 : 10.0);
    final center = Offset(c.dx, c.dy - height - 10);
    final color = switch (name) {
      'Больница' => const Color(0xffc74b46),
      'Полицейский участок' => const Color(0xff3971ab),
      'Пожарная часть' => const Color(0xffd66b35),
      'Школа' || 'Колледж' || 'Университет' => const Color(0xff548458),
      _ => const Color(0xffb58c3f),
    };
    canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromCenter(center: center, width: 15, height: 11),
            const Radius.circular(2)),
        Paint()..color = color);
    final ink = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    if (name == 'Больница' || name == 'Пожарная часть') {
      canvas.drawLine(
          center - const Offset(4, 0), center + const Offset(4, 0), ink);
      canvas.drawLine(
          center - const Offset(0, 4), center + const Offset(0, 4), ink);
    } else {
      canvas.drawLine(
          center + const Offset(-4, -2), center + const Offset(0, 2), ink);
      canvas.drawLine(
          center + const Offset(0, 2), center + const Offset(4, -2), ink);
      canvas.drawLine(
          center + const Offset(-4, 2), center + const Offset(-1, 3), ink);
      canvas.drawLine(
          center + const Offset(1, 3), center + const Offset(4, 2), ink);
    }
  }

  void _drawDetailedBuilding(Canvas canvas, Offset c, int kind,
      {required int styleSeed}) {
    // Each lot receives a stable architectural style. The seed is derived from
    // its grid coordinate, so buildings keep their appearance after saving.
    final style = styleSeed % 4;
    final isTower = kind == 0 || kind == 6;
    final baseFloors = kind == 0
        ? 5
        : kind == 6
            ? 4
            : kind == 3
                ? 3
                : 2;
    final floors =
        (baseFloors + (style == 1 && isTower ? 1 : 0)).clamp(2, 7).toInt();
    final height = floors * (style == 2 ? 9.0 : 10.0);
    final width = (kind == 3 ? 25.0 : 29.0) + (style == 3 ? 5.0 : 0.0);
    final depth = 17.0;
    final base = switch ((kind, style)) {
      (2, _) => const Color(0xffd7b77e),
      (3, 0) => const Color(0xffc8d0c9),
      (3, 1) => const Color(0xffd8c5a9),
      (3, 2) => const Color(0xffb8c9c7),
      (3, _) => const Color(0xffd9d0c1),
      (5, _) => const Color(0xffd5c7a9),
      (6, _) => const Color(0xffd7d5c8),
      (_, 1) => const Color(0xffd8c7b4),
      (_, 2) => const Color(0xffd2d8d2),
      (_, 3) => const Color(0xffe0c9a9),
      _ => const Color(0xffe6ddc9),
    };
    final leftWall = Path()
      ..moveTo(c.dx - width / 2, c.dy - 8)
      ..lineTo(c.dx, c.dy + depth / 2 - 8)
      ..lineTo(c.dx, c.dy - height + depth / 2 - 8)
      ..lineTo(c.dx - width / 2, c.dy - height - 8)
      ..close();
    final rightWall = Path()
      ..moveTo(c.dx, c.dy + depth / 2 - 8)
      ..lineTo(c.dx + width / 2, c.dy - 8)
      ..lineTo(c.dx + width / 2, c.dy - height - 8)
      ..lineTo(c.dx, c.dy - height + depth / 2 - 8)
      ..close();
    final roof = Path()
      ..moveTo(c.dx - width / 2, c.dy - height - 8)
      ..lineTo(c.dx, c.dy - height - depth / 2 - 13)
      ..lineTo(c.dx + width / 2, c.dy - height - 8)
      ..lineTo(c.dx, c.dy - height + depth / 2 - 8)
      ..close();

    final sunAngle = (_timeOfDay * math.pi * 2) - math.pi / 2;
    final shadowLength = 17.0 + 11.0 * math.sin(sunAngle).abs();
    final shadowOffset = Offset(math.cos(sunAngle) * shadowLength,
        math.sin(sunAngle) * shadowLength * .48);
    final castShadow = Path()
      ..moveTo(c.dx - width / 2 + shadowOffset.dx, c.dy - 5 + shadowOffset.dy)
      ..lineTo(c.dx + shadowOffset.dx, c.dy + depth / 2 + shadowOffset.dy)
      ..lineTo(c.dx + width / 2 + shadowOffset.dx, c.dy - 5 + shadowOffset.dy)
      ..lineTo(
          c.dx + shadowOffset.dx, c.dy - height - depth / 2 + shadowOffset.dy)
      ..close();
    canvas.drawPath(castShadow, Paint()..color = const Color(0x3309120e));
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(c.dx + 3, c.dy + 3),
        width: width + 27,
        height: depth + 13,
      ),
      Paint()..color = const Color(0x550b1711),
    );
    final paving = Path()
      ..moveTo(c.dx, c.dy + 2)
      ..lineTo(c.dx + width / 2 + 7, c.dy - depth / 2 + 2)
      ..lineTo(c.dx + width / 2 + 7, c.dy - depth / 2 + 7)
      ..lineTo(c.dx, c.dy + 7)
      ..lineTo(c.dx - width / 2 - 7, c.dy - depth / 2 + 7)
      ..lineTo(c.dx - width / 2 - 7, c.dy - depth / 2 + 2)
      ..close();
    canvas.drawPath(paving, Paint()..color = const Color(0xffa9a28b));
    canvas.drawPath(leftWall, Paint()..color = base);
    canvas.drawPath(
      rightWall,
      Paint()..color = Color.lerp(base, const Color(0xff303a3a), .20)!,
    );
    final hour = _timeOfDay * 24;
    final isNight = hour < 6.5 || hour >= 19.5;
    final windowPaint = Paint()
      ..color = isNight ? const Color(0xffffd88a) : const Color(0xff6fabb8);
    final windowEdge = Paint()
      ..color = const Color(0xfff3e8d2)
      ..strokeWidth = 1.2;
    for (var floor = 0; floor < floors; floor++) {
      final y = c.dy - 13 - floor * 10.0;
      for (var col = 0; col < 2; col++) {
        final x = c.dx - 11 + col * 8;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - 2, y - 3, 4.5, 6),
            const Radius.circular(1),
          ),
          windowPaint,
        );
        canvas.drawLine(Offset(x, y + 3), Offset(x, y - 3), windowEdge);
      }
      for (var col = 0; col < 2; col++) {
        final x = c.dx + 5 + col * 7;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x - 2, y - 3, 4.5, 6),
            const Radius.circular(1),
          ),
          Paint()
            ..color =
                isNight ? const Color(0xffffc96e) : const Color(0xff578d9b),
        );
      }
    }
    final roofColor = switch ((kind, style)) {
      (2, _) => const Color(0xff547d83),
      (3, 0) => const Color(0xffa6a69a),
      (3, 1) => const Color(0xff526c80),
      (3, 2) => const Color(0xff6c806f),
      (3, _) => const Color(0xff9a5542),
      (5, _) => const Color(0xff586f83),
      (6, _) => const Color(0xffb9b8a9),
      (_, 1) => const Color(0xff526d87),
      (_, 2) => const Color(0xff697b68),
      (_, 3) => const Color(0xff8c5143),
      _ => const Color(0xff9a5542),
    };
    canvas.drawPath(roof, Paint()..color = roofColor);
    canvas.drawPath(
      roof,
      Paint()
        ..color = const Color(0x66514b3e)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
    // Rooftop equipment, parapet and tiny terraces add depth to the silhouette.
    final roofTop = c.dy - height - 13;
    canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(c.dx - 5, roofTop - 4, 10, 5),
            const Radius.circular(1)),
        Paint()..color = const Color(0xff7d8985));
    canvas.drawRect(Rect.fromLTWH(c.dx - 3, roofTop - 3, 6, 2),
        Paint()..color = const Color(0xffb9c3bd));
    canvas.drawLine(
        Offset(c.dx - width / 2 + 3, c.dy - height - 8),
        Offset(c.dx, c.dy - height - depth / 2 - 13),
        Paint()
          ..color = const Color(0x66ffffff)
          ..strokeWidth = .8);
    if (floors >= 3) {
      for (var floor = 1; floor < floors; floor++) {
        final balconyY = c.dy - 13 - floor * 10.0 + 4;
        final balconyPaint = Paint()
          ..color = const Color(0xffd7d1bd)
          ..strokeWidth = style == 2 ? 1.8 : 1.3;
        if (style != 1 || floor.isEven) {
          canvas.drawLine(Offset(c.dx - 12, balconyY),
              Offset(c.dx - 3, balconyY), balconyPaint);
          canvas.drawLine(Offset(c.dx + 5, balconyY),
              Offset(c.dx + 13, balconyY), balconyPaint);
        }
      }
    }
    // Vertical facade ribs, corner columns and occasional decorative cornices.
    if (style == 1 || style == 3) {
      for (final sideX in [c.dx - width / 2 + 3, c.dx + width / 2 - 3]) {
        canvas.drawLine(
            Offset(sideX, c.dy - 8),
            Offset(sideX, c.dy - height - 7),
            Paint()
              ..color = const Color(0x55745e49)
              ..strokeWidth = 1.8);
      }
    }
    if (style == 2) {
      canvas.drawLine(
          Offset(c.dx - width / 2, c.dy - height - 8),
          Offset(c.dx + width / 2, c.dy - height - 8),
          Paint()
            ..color = const Color(0xffe9e0ce)
            ..strokeWidth = 2.2);
    }
    if (isTower) {
      canvas.drawRect(
        Rect.fromLTWH(c.dx - 2, c.dy - height - 18, 4, 7),
        Paint()..color = const Color(0xff8a8b82),
      );
    }
    canvas.drawRect(
      Rect.fromLTWH(c.dx - 3, c.dy - 9, 6, 11),
      Paint()..color = const Color(0xff654a36),
    );
    canvas.drawLine(
      Offset(c.dx - width / 2 + 2, c.dy - 8),
      Offset(c.dx, c.dy + depth / 2 - 8),
      Paint()
        ..color = const Color(0x55ffffff)
        ..strokeWidth = 1,
    );
  }

  void _drawConstructionSite(Canvas canvas, Offset center, double progress) {
    final radius = 13 + (1 - progress) * 8;
    final scaffold = Paint()
      ..color = const Color(0xffd5a34c)
      ..strokeWidth = 1.4;
    canvas.drawLine(Offset(center.dx - radius, center.dy + 5),
        Offset(center.dx - radius, center.dy - 13), scaffold);
    canvas.drawLine(Offset(center.dx + radius, center.dy + 5),
        Offset(center.dx + radius, center.dy - 13), scaffold);
    canvas.drawLine(Offset(center.dx - radius, center.dy - 13),
        Offset(center.dx + radius, center.dy - 13), scaffold);
    canvas.drawLine(Offset(center.dx - radius, center.dy - 3),
        Offset(center.dx + radius, center.dy - 3), scaffold);
    canvas.drawRect(Rect.fromLTWH(center.dx - 7, center.dy + 8, 14, 3),
        Paint()..color = const Color(0xff9b7040));
  }

  void _drawNightAtmosphere(Canvas canvas) {
    final hour = _timeOfDay * 24;
    final darkness = hour < 5.5
        ? .34
        : hour < 7
            ? .34 * (7 - hour) / 1.5
            : hour < 18
                ? 0.0
                : hour < 20
                    ? .28 * (hour - 18) / 2
                    : .28;
    if (darkness <= 0) return;
    canvas.drawRect(
      const Rect.fromLTWH(-1500, -1500, 3000, 3000),
      Paint()..color = Color.fromRGBO(9, 20, 42, darkness),
    );
    final glow = Paint()..color = Color.fromRGBO(255, 190, 92, darkness * .9);
    for (final building in _buildings) {
      if (![0, 2, 3, 5, 6].contains(building.kind)) continue;
      final center = cellCenter(building.column, building.row);
      final floors = building.kind == 0
          ? 5
          : building.kind == 6
              ? 4
              : building.kind == 3
                  ? 3
                  : 2;
      for (var floor = 0; floor < floors; floor++) {
        final y = center.y - 13 - floor * 10.0;
        for (var col = 0; col < 2; col++) {
          final x = center.x - 11 + col * 8;
          canvas.drawRect(Rect.fromLTWH(x - 1.7, y - 2.2, 3.4, 4.4), glow);
        }
        for (var col = 0; col < 2; col++) {
          final x = center.x + 5 + col * 7;
          canvas.drawRect(Rect.fromLTWH(x - 1.7, y - 2.2, 3.4, 4.4), glow);
        }
      }
    }
    // Street lamps glow at the permanent avenue crossings and on new roads.
    final lampCenters = <Offset>[
      for (final row in [8, 13, 18])
        for (final column in [7, 13, 19])
          Offset(cellCenter(column, row).x + 13, cellCenter(column, row).y - 7),
      for (final road in _buildings.where((b) => b.kind == 7))
        Offset(cellCenter(road.column, road.row).x + 13,
            cellCenter(road.column, road.row).y - 7),
    ];
    for (final lamp in lampCenters) {
      canvas.drawCircle(lamp, 10,
          Paint()..color = Color.fromRGBO(255, 190, 92, darkness * .13));
      canvas.drawCircle(lamp, 1.7, Paint()..color = const Color(0xffffdf9a));
    }
  }

  void _drawTrafficSignals(Canvas canvas) {
    // Signal cycle: north/south green, amber clearance, east/west green,
    // amber clearance. All lights share one clock, as a coordinated district.
    final phase = _signalClock;
    final northSouth = phase < 7 || phase >= 16;
    final amber = (phase >= 7 && phase < 9) || (phase >= 16 && phase < 18);
    final activeGreen = amber ? -1 : (northSouth ? 0 : 1);
    final intersections = <(int, int)>[
      for (final row in [8, 13, 18])
        for (final column in [7, 13, 19]) (column, row),
      // Add player-built junctions where at least three road cells meet.
      for (final road in _buildings.where((b) => b.kind == 7))
        if (const [(1, 0), (-1, 0), (0, 1), (0, -1)]
                .where((d) => _buildings.any((other) =>
                    other.kind == 7 &&
                    other.column == road.column + d.$1 &&
                    other.row == road.row + d.$2))
                .length >=
            3)
          (road.column, road.row),
    ];
    final drawn = <int>{};
    for (final (column, row) in intersections) {
      final key = row * columns + column;
      if (!drawn.add(key)) continue;
      final center = cellCenter(column, row);
      for (final side in const [-1.0, 1.0]) {
        final pole = Offset(center.x + side * 24, center.y - 12);
        canvas.drawOval(
          Rect.fromCenter(
              center: Offset(pole.dx + 1, pole.dy + 12), width: 5, height: 2.5),
          Paint()..color = const Color(0x5508110e),
        );
        canvas.drawLine(
            pole + const Offset(0, 12),
            pole + const Offset(0, -7),
            Paint()
              ..color = const Color(0xff343b3b)
              ..strokeWidth = 2.2);
        final housing = RRect.fromRectAndRadius(
            Rect.fromLTWH(pole.dx - 3.2, pole.dy - 17, 6.4, 13),
            const Radius.circular(2));
        canvas.drawRRect(housing, Paint()..color = const Color(0xff252d30));
        canvas.drawRRect(
            housing,
            Paint()
              ..color = const Color(0xff667274)
              ..style = PaintingStyle.stroke
              ..strokeWidth = .7);
        final red = activeGreen == -1 || activeGreen != (side < 0 ? 0 : 1);
        final green = activeGreen == (side < 0 ? 0 : 1);
        final redColor =
            red ? const Color(0xffff4b43) : const Color(0xff612b2b);
        final amberColor =
            amber ? const Color(0xffffc34f) : const Color(0xff66502b);
        final greenColor =
            green ? const Color(0xff54e17c) : const Color(0xff285a3a);
        canvas.drawCircle(
            Offset(pole.dx, pole.dy - 14), 1.65, Paint()..color = redColor);
        canvas.drawCircle(
            Offset(pole.dx, pole.dy - 10), 1.65, Paint()..color = amberColor);
        canvas.drawCircle(
            Offset(pole.dx, pole.dy - 6), 1.65, Paint()..color = greenColor);
        if (green || amber) {
          final glowColor =
              green ? const Color(0x6654e17c) : const Color(0x66ffc34f);
          canvas.drawCircle(Offset(pole.dx, pole.dy - (green ? 6 : 10)), 4.2,
              Paint()..color = glowColor);
        }
      }
      // Pedestrian push-button and compact walk signal. Pedestrians receive
      // a walk phase only while the vehicle axes are in clearance/red.
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(center.x - 31, center.y + 5, 4, 7),
              const Radius.circular(1)),
          Paint()..color = const Color(0xff4d6260));
      final pedestrianWalk = amber || activeGreen == -1;
      final pedestrianBox = RRect.fromRectAndRadius(
        Rect.fromLTWH(center.x + 27, center.y + 5, 6, 9),
        const Radius.circular(1.5),
      );
      canvas.drawRRect(pedestrianBox, Paint()..color = const Color(0xff20292b));
      canvas.drawCircle(
          Offset(center.x + 30, center.y + 8),
          1.35,
          Paint()
            ..color = pedestrianWalk
                ? const Color(0xff4fe18a)
                : const Color(0xffe64c48));
      canvas.drawLine(
          Offset(center.x + 30, center.y + 9),
          Offset(center.x + 30, center.y + 12),
          Paint()
            ..color = const Color(0xffdce7df)
            ..strokeWidth = .8);
    }
  }

  void _drawPeople(Canvas canvas) {
    for (final person in people.localResidents) {
      if (person.onBus) continue;
      final p = person.position;
      final phase = person.walkPhase;
      final stride = math.sin(phase) * 2.2;
      final bob = math.sin(phase * 2).abs() * 1.1;
      final color = switch (person.personality) {
        'builder' => const Color(0xffbf8c59),
        'explorer' => const Color(0xff73ad86),
        'mystic' => const Color(0xffa68bcc),
        _ => const Color(0xffe4bf8e),
      };
      final speed = math.sqrt(person.velocityX * person.velocityX +
          person.velocityY * person.velocityY);
      final forward = speed > 2
          ? Offset(person.velocityX / speed, person.velocityY / speed)
          : const Offset(0, 1);
      final side = Offset(-forward.dy, forward.dx);
      canvas.save();
      canvas.drawOval(
          Rect.fromCenter(
              center: Offset(p.x + 1, p.y + 5), width: 8, height: 3),
          Paint()..color = const Color(0x660d1714));
      // Keep the silhouette readable at the game's normal zoom. Limbs may
      // swing with travel direction, but the head and torso always stay upright.
      canvas.translate(p.x, p.y);
      canvas.scale(1.3);
      canvas.translate(-p.x, -p.y);
      // Legs alternate with the walking cycle; arms swing in opposition.
      final hip = Offset(p.x, p.y + 1 + bob);
      final legPaint = Paint()
        ..color = const Color(0xff293b48)
        ..strokeWidth = 1.8
        ..strokeCap = StrokeCap.round;
      final feet = Offset(p.x, p.y + 5 + bob);
      canvas.drawLine(hip, feet - side * 1.7 + forward * stride, legPaint);
      canvas.drawLine(hip, feet + side * 1.7 - forward * stride, legPaint);
      final shoulders = Offset(p.x, p.y - 1 + bob);
      canvas.drawLine(
          shoulders,
          shoulders - side * 3 - forward * (stride * .45),
          Paint()
            ..color = color
            ..strokeWidth = 1.5
            ..strokeCap = StrokeCap.round);
      canvas.drawLine(
          shoulders,
          shoulders + side * 3 + forward * (stride * .45),
          Paint()
            ..color = color
            ..strokeWidth = 1.5
            ..strokeCap = StrokeCap.round);
      canvas.drawRRect(
          RRect.fromRectAndRadius(
              Rect.fromLTWH(p.x - 2.1, p.y - 5 + bob, 4.2, 7),
              const Radius.circular(1.5)),
          Paint()..color = color);
      canvas.drawCircle(Offset(p.x, p.y - 7 + bob), 2.1,
          Paint()..color = const Color(0xffffd39a));
      final faceOffset = Offset(
        (forward.dx * 1.15).clamp(-1.15, 1.15).toDouble(),
        (forward.dy * .65).clamp(-.65, .65).toDouble(),
      );
      canvas.drawCircle(
        Offset(p.x + faceOffset.dx, p.y - 7 + bob + faceOffset.dy),
        .55,
        Paint()..color = const Color(0xff514237),
      );
      canvas.drawArc(
          Rect.fromCircle(center: Offset(p.x, p.y - 7.5 + bob), radius: 2.3),
          math.pi,
          math.pi,
          false,
          Paint()
            ..color = const Color(0xff514237)
            ..strokeWidth = 1.2
            ..style = PaintingStyle.stroke);
      canvas.restore();
      if (person.activity == ResidentActivity.waitingAtBusStop ||
          person.id == routeResidentId) {
        final badge = Offset(p.x, p.y - 15);
        final badgeColor = person.activity == ResidentActivity.waitingAtBusStop
            ? const Color(0xffe8b34e)
            : const Color(0xff72c9ef);
        canvas.drawCircle(badge, 3.4, Paint()..color = badgeColor);
        canvas.drawCircle(badge, 1.2, Paint()..color = const Color(0xff24383c));
      }
    }
  }
}

class _UndoButton extends StatelessWidget {
  const _UndoButton({required this.game});
  final SettlementGame game;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: game.uiRevision,
        builder: (context, _, child) => IconButton(
          visualDensity: VisualDensity.compact,
          tooltip: 'Отменить последнее действие',
          onPressed: game.isLoaded && game.map.canUndo
              ? () {
                  game.map.undo();
                  game.refreshFromMap();
                  unawaited(game.save());
                }
              : null,
          icon: const Icon(Icons.undo, size: 20),
        ),
      );
}

class _GoalButton extends StatelessWidget {
  const _GoalButton({required this.game});
  final SettlementGame game;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<EconomyMetrics>(
        valueListenable: game.economy,
        builder: (context, economy, _) =>
            ValueListenableBuilder<ResidentMetrics>(
          valueListenable: game.residents,
          builder: (context, residents, _) {
            final urgent = economy.food < residents.population * 2 ||
                economy.materials < 12 ||
                (game.isLoaded && game.map.pendingDecisions.isNotEmpty);
            return IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: urgent ? 'Есть советы по ресурсам' : 'Цели и советы',
              onPressed: () => _showCityGoals(context, game),
              icon: Badge(
                  isLabelVisible: urgent,
                  child: const Icon(Icons.flag_outlined,
                      color: Color(0xffffd05c), size: 20)),
            );
          },
        ),
      );
}

class _CompactTopBar extends StatelessWidget {
  const _CompactTopBar({required this.game, required this.onMainMenu});
  final SettlementGame game;
  final VoidCallback onMainMenu;

  @override
  Widget build(BuildContext context) => _GlassPanel(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Icon(Icons.park, color: Color(0xffffcb56), size: 20),
            const SizedBox(width: 5),
            const Expanded(
                child: Text('Один двор',
                    style: TextStyle(fontWeight: FontWeight.bold))),
            PopupMenuButton<String>(
              tooltip: 'Панели города',
              icon: const Icon(Icons.menu),
              onSelected: (title) {
                if (title == 'Главное меню') {
                  onMainMenu();
                } else if (title == 'Уроки') {
                  _showLessons(context, game);
                } else if (title == 'Ресурсы') {
                  _showResources(context);
                } else if (title == 'Вид карты') {
                  _showMapDisplay(context, game);
                } else if (title == 'Звук') {
                  _showAudioSettings(context, game);
                } else if (title == 'Подсказки') {
                  _showHintSettings(context, game);
                } else if (title == 'Как играть') {
                  _showGameGuide(context, game);
                } else {
                  _showCivilizationPanel(context, game, title);
                }
              },
              itemBuilder: (context) => [
                for (final title in _cityPanels)
                  PopupMenuItem(value: title, child: Text(title)),
                const PopupMenuDivider(),
                const PopupMenuItem(
                    value: 'Главное меню', child: Text('Главное меню')),
                const PopupMenuItem(value: 'Уроки', child: Text('Уроки')),
                const PopupMenuItem(value: 'Ресурсы', child: Text('Ресурсы')),
                const PopupMenuItem(
                    value: 'Вид карты', child: Text('Вид карты')),
                const PopupMenuItem(value: 'Звук', child: Text('Звук')),
                const PopupMenuItem(
                    value: 'Подсказки', child: Text('Подсказки')),
                const PopupMenuItem(
                    value: 'Как играть', child: Text('Как играть')),
              ],
            ),
          ]),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            _TimeControls(game: game),
            _UndoButton(game: game),
            _GoalButton(game: game),
            IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Сохранения',
                onPressed: () => _showSaveManager(context, game),
                icon: const Icon(Icons.save, size: 20)),
          ]),
        ]),
      );
}

class _TopBar extends StatelessWidget {
  const _TopBar(
      {required this.compact, required this.game, required this.onMainMenu});
  final bool compact;
  final SettlementGame game;
  final VoidCallback onMainMenu;
  @override
  Widget build(BuildContext context) => _GlassPanel(
        padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 12, vertical: compact ? 6 : 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(children: [
            const Icon(Icons.park, color: Color(0xffffcb56), size: 23),
            const SizedBox(width: 7),
            Expanded(
                child: Text(compact ? 'Один двор' : 'ОДИН ДВОР — ЦИВИЛИЗАЦИЯ',
                    maxLines: 1,
                    style: TextStyle(
                        fontWeight: FontWeight.w800,
                        letterSpacing: .5,
                        fontSize: compact ? 10 : 14))),
            if (!compact)
              ValueListenableBuilder<EconomyMetrics>(
                  valueListenable: game.economy,
                  builder: (context, e, _) =>
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        _Resource(
                            icon: Icons.paid,
                            value: e.treasury.toStringAsFixed(0)),
                        _Resource(
                            icon: Icons.grass,
                            value: e.food.toStringAsFixed(0)),
                        _Resource(
                            icon: Icons.forest,
                            value: e.materials.toStringAsFixed(0)),
                        _Resource(
                            icon: Icons.storefront,
                            value: e.goods.toStringAsFixed(0)),
                      ])),
            ValueListenableBuilder<ResidentMetrics>(
                valueListenable: game.residents,
                builder: (context, r, _) => _Resource(
                    icon: Icons.people_alt, value: '${r.population}')),
            if (!compact) ...[
              ValueListenableBuilder<CivilizationSimulation>(
                  valueListenable: game.civilization,
                  builder: (context, civilization, _) => Text(
                      'Год ${civilization.year} · ${civilization.currentEra}',
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.bold))),
              const SizedBox(width: 10),
              ValueListenableBuilder<WorldState>(
                  valueListenable: game.worldState,
                  builder: (context, world, _) => Row(children: [
                        Icon(
                            world.weather.toLowerCase().contains('дожд')
                                ? Icons.cloud
                                : world.weather.toLowerCase().contains('снег')
                                    ? Icons.ac_unit
                                    : Icons.wb_sunny,
                            color: const Color(0xffffd05c),
                            size: 18),
                        const SizedBox(width: 3),
                        Text(
                            '${[
                              12,
                              24,
                              9,
                              -4
                            ][world.seasonIndex]}° · ${world.weather}',
                            style: const TextStyle(fontSize: 10)),
                      ])),
              const SizedBox(width: 5),
              _TimeControls(game: game),
            ],
            const SizedBox(width: 2),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Главное меню',
              onPressed: onMainMenu,
              icon: const Icon(Icons.menu, size: 19),
            ),
            _GoalButton(game: game),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Вид карты',
              onPressed: () => _showMapDisplay(context, game),
              icon: const Icon(Icons.layers_outlined, size: 19),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Группировки',
              onPressed: () => _showFactionPanel(context, game),
              icon: const Icon(Icons.flag_outlined, size: 19),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Уроки',
              onPressed: () => _showLessons(context, game),
              icon: const Icon(Icons.school_outlined, size: 19),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Ресурсы',
              onPressed: () => _showResources(context),
              icon: const Icon(Icons.inventory_2_outlined, size: 19),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Звук',
              onPressed: () => _showAudioSettings(context, game),
              icon: const Icon(Icons.volume_up, size: 19),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Подсказки',
              onPressed: () => _showHintSettings(context, game),
              icon: const Icon(Icons.lightbulb_outline, size: 19),
            ),
            if (compact) ...[
              _TimeControls(game: game),
              PopupMenuButton<String>(
                tooltip: 'Панели города',
                icon: const Icon(Icons.menu),
                onSelected: (title) =>
                    _showCivilizationPanel(context, game, title),
                itemBuilder: (context) => [
                  for (final title in _cityPanels)
                    PopupMenuItem(value: title, child: Text(title)),
                ],
              ),
            ],
            _UndoButton(game: game),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Как играть',
              onPressed: () => _showGameGuide(context, game),
              icon: const Icon(Icons.help_outline,
                  size: 19, color: Color(0xffffd05c)),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Сохранения',
              onPressed: () => _showSaveManager(context, game),
              icon: const Icon(Icons.save, size: 19, color: Colors.white70),
            ),
          ]),
          if (!compact) ...[
            const SizedBox(height: 7),
            Row(children: [
              _NavButton(Icons.home_work, 'Строительство',
                  active: true,
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Строительство')),
              _NavButton(Icons.settings_suggest, 'Управление',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Управление')),
              _NavButton(Icons.query_stats, 'Экономика',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Экономика')),
              _NavButton(Icons.groups, 'Население',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Население')),
              _NavButton(Icons.school, 'Образование',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Образование')),
              _NavButton(Icons.health_and_safety, 'Здоровье',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Здоровье')),
              _NavButton(Icons.shield, 'Безопасность',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Безопасность')),
              _NavButton(Icons.theater_comedy, 'Культура',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Культура')),
              _NavButton(Icons.emoji_events, 'Достижения',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Достижения')),
              _NavButton(Icons.public, 'Мир',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Мир')),
              _NavButton(Icons.history, 'Летопись',
                  onPressed: () =>
                      _showCivilizationPanel(context, game, 'Летопись')),
            ]),
          ],
        ]),
      );
}

class _Resource extends StatelessWidget {
  const _Resource({required this.icon, required this.value});
  final IconData icon;
  final String value;
  @override
  Widget build(BuildContext context) => Tooltip(
      message: switch (icon) {
        Icons.paid => 'Казна · доход от торговли и налогов',
        Icons.grass => 'Еда · производится фермерами',
        Icons.forest => 'Материалы · нужны для строительства',
        Icons.storefront => 'Товары · производятся ремесленниками',
        Icons.people_alt => 'Число жителей',
        _ => 'Ресурс',
      },
      child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: const Color(0xffffd05c)),
            const SizedBox(width: 3),
            Text(value,
                style:
                    const TextStyle(fontWeight: FontWeight.bold, fontSize: 11))
          ])));
}

class _NavButton extends StatelessWidget {
  const _NavButton(this.icon, this.label,
      {this.active = false, this.onPressed});
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Expanded(
      child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 6),
          decoration: BoxDecoration(
              color: active ? const Color(0xff24576a) : const Color(0x99101c24),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: active ? const Color(0xff67d5e4) : Colors.white12)),
          child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(8),
              child:
                  Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(icon,
                    size: 16,
                    color: active ? const Color(0xffffd05c) : Colors.white),
                const SizedBox(width: 4),
                Flexible(
                    child: Text(label,
                        overflow: TextOverflow.ellipsis,
                        maxLines: 1,
                        style: const TextStyle(
                            fontSize: 9, fontWeight: FontWeight.w700)))
              ]))));
}

Future<void> _chooseResidentJob(
    BuildContext context, SettlementGame game, ResidentAgent resident) async {
  final choice = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
            title: Text('Профессия · ${resident.name}'),
            children: [
              const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 24, vertical: 8),
                  child: Text(
                      'Выбор применяется в следующем экономическом цикле. Для работы нужно подходящее здание.')),
              for (final job in const ['Авто', ...residentJobChoices])
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, job),
                    child: Text(
                        '${resident.preferredJob == job || (job == 'Авто' && resident.preferredJob == null) ? '✓ ' : ''}$job')),
            ],
          ));
  if (choice == null) return;
  resident.preferredJob = choice == 'Авто' ? null : choice;
  game.refreshFromMap();
  await game.save();
}

class _InspectionCard extends StatelessWidget {
  const _InspectionCard(
      {required this.inspection,
      required this.game,
      required this.onChanged,
      this.onMove,
      this.onRoute,
      this.onOpenPanel,
      this.onShowIssue,
      this.onDismiss});

  final MapInspection inspection;
  final SettlementGame game;
  final VoidCallback onChanged;
  final VoidCallback? onMove, onRoute;
  final VoidCallback? onOpenPanel;
  final VoidCallback? onShowIssue;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    if (inspection.residentId == null) return _buildCard(context);
    return ValueListenableBuilder<ResidentMetrics>(
      valueListenable: game.residents,
      builder: (context, _, child) => _buildCard(context),
    );
  }

  Widget _buildCard(BuildContext context) {
    final resident = inspection.residentId == null || !game.isLoaded
        ? null
        : game.map.people.localResidents
            .where((r) => r.id == inspection.residentId)
            .firstOrNull;
    final current =
        resident == null ? inspection : game.inspectResident(resident);
    return _GlassPanel(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(current.icon, size: 18, color: const Color(0xffffd05c)),
            const SizedBox(width: 7),
            Expanded(
              child: Text(current.title,
                  style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
            IconButton(
              tooltip: 'Закрыть карточку',
              visualDensity: VisualDensity.compact,
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 16),
            ),
          ]),
          Text(current.details,
              style: const TextStyle(fontSize: 10, color: Colors.white70)),
          const SizedBox(height: 4),
          Text(current.summary, style: const TextStyle(fontSize: 11)),
          const SizedBox(height: 4),
          Text('Как повлиять: ${current.influence}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 10, color: Colors.white70)),
          if (current.issueTitle != null && onShowIssue != null)
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                  onPressed: onShowIssue,
                  icon: const Icon(Icons.location_searching, size: 16),
                  label: Text(current.issueTitle!)),
            ),
          if (resident != null &&
              resident.age >= ResidentAge.adult &&
              resident.age < ResidentAge.senior &&
              resident.education < 58)
            TextButton.icon(
              icon: const Icon(Icons.work_outline, size: 16),
              label: Text('Профессия · ${resident.preferredJob ?? 'Авто'}'),
              onPressed: () => _chooseResidentJob(context, game, resident),
            ),
          if (onRoute != null) ...[
            TextButton.icon(
                onPressed: onRoute,
                icon: const Icon(Icons.route, size: 16),
                label: Text(game.map.routeResidentId == current.residentId
                    ? 'Скрыть направления'
                    : 'Показать маршруты')),
            if (game.map.routeResidentId == current.residentId)
              const Text(
                  'Пути по доступным клеткам. Синий — дом · жёлтый — работа · зелёный — цель',
                  style: TextStyle(fontSize: 10)),
          ],
          if (current.column != null)
            Wrap(alignment: WrapAlignment.end, children: [
              TextButton.icon(
                  onPressed: onMove,
                  icon: const Icon(Icons.open_with, size: 16),
                  label: const Text('Перенести')),
              if (current.canToggle)
                TextButton.icon(
                  onPressed: () {
                    game.map.setBuildingEnabled(
                        current.column!, current.row!, !current.enabled);
                    onChanged();
                  },
                  icon: Icon(current.enabled ? Icons.pause : Icons.play_arrow,
                      size: 16),
                  label: Text(current.enabled ? 'Приостановить' : 'Включить'),
                ),
              TextButton.icon(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                      context: context,
                      builder: (context) => AlertDialog(
                            title: const Text('Снести объект?'),
                            content: Text(
                                '«${current.title}» будет удалён. Вернётся половина стоимости в материалах.'),
                            actions: [
                              TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('Отмена')),
                              FilledButton(
                                  onPressed: () => Navigator.pop(context, true),
                                  child: const Text('Снести')),
                            ],
                          ));
                  if (confirmed == true) {
                    game.map.demolish(current.column!, current.row!);
                    onChanged();
                  }
                },
                icon: const Icon(Icons.delete_outline, size: 16),
                label: const Text('Снести'),
              ),
            ]),
          if (onOpenPanel != null)
            Align(
              alignment: Alignment.centerRight,
              heightFactor: .9,
              child: TextButton.icon(
                onPressed: onOpenPanel,
                icon: const Icon(Icons.tune, size: 16),
                label: Text('Открыть «${current.panelTitle}»'),
                style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 6)),
              ),
            ),
        ],
      ),
    );
  }
}

void _showSaveManager(BuildContext context, SettlementGame game) {
  showDialog<void>(
      context: context, builder: (context) => _SaveManager(game: game));
}

enum _StartAction { newGame, resume, training }

Future<(_StartAction, ScenarioKind)?> _showStartMenu(
    BuildContext context, SettlementGame game) {
  return showDialog<(_StartAction, ScenarioKind)>(
    context: context,
    barrierDismissible: false,
    builder: (context) => _StartMenu(game: game),
  );
}

class _StartMenu extends StatefulWidget {
  const _StartMenu({required this.game});
  final SettlementGame game;
  @override
  State<_StartMenu> createState() => _StartMenuState();
}

class _StartMenuState extends State<_StartMenu> {
  ScenarioKind scenario = ScenarioKind.free;

  Future<void> _newGame() async {
    if (widget.game.hasSavedCity) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Начать новый город?'),
          content: const Text(
              'Автосохранение будет заменено. Сохраните текущий город в отдельный слот через меню сохранений, если хотите к нему вернуться.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Начать')),
          ],
        ),
      );
      if (!mounted || confirmed != true) return;
    }
    Navigator.pop(context, (_StartAction.newGame, scenario));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Row(children: [
            Icon(Icons.location_city, color: Color(0xffffd05c)),
            SizedBox(width: 10),
            Expanded(child: Text('Один двор')),
          ]),
          content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                  child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                      'Симулятор города. Стройте дома и фермы, следите за ресурсами и помогайте жителям развивать поселение.'),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: widget.game.hasSavedCity
                        ? () => Navigator.pop(
                            context, (_StartAction.resume, scenario))
                        : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Продолжить'),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<ScenarioKind>(
                    initialValue: scenario,
                    isExpanded: true,
                    decoration:
                        const InputDecoration(labelText: 'Режим новой игры'),
                    items: [
                      for (final kind in ScenarioKind.values)
                        DropdownMenuItem(
                            value: kind,
                            child: Text(CityScenario(kind: kind).title,
                                overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (value) {
                      if (value != null) setState(() => scenario = value);
                    },
                  ),
                  Text(CityScenario(kind: scenario).objective,
                      style: Theme.of(context).textTheme.bodySmall),
                  const SizedBox(height: 8),
                  FilledButton.tonalIcon(
                      onPressed: _newGame,
                      icon: const Icon(Icons.add),
                      label: const Text('Новая игра')),
                  TextButton.icon(
                    onPressed: () => Navigator.pop(
                        context, (_StartAction.training, scenario)),
                    icon: const Icon(Icons.school_outlined),
                    label: const Text('Обучение'),
                  ),
                  TextButton.icon(
                      onPressed: () => _showAudioSettings(context, widget.game),
                      icon: const Icon(Icons.settings),
                      label: const Text('Настройки звука')),
                  if (widget.game.hasSavedCity)
                    TextButton(
                        onPressed: () => Navigator.pop(
                            context, (_StartAction.resume, scenario)),
                        child: const Text('Вернуться в город')),
                ],
              ))),
        ),
      );
}

class _CourseAssistant extends StatelessWidget {
  const _CourseAssistant(
      {required this.game,
      required this.onAction,
      required this.onGuide,
      required this.onHints,
      required this.onAdvisor,
      required this.onLessons,
      required this.collapsed,
      required this.onToggle});
  final SettlementGame game;
  final VoidCallback onAction, onGuide, onHints, onAdvisor, onLessons;
  final bool collapsed;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final course = game.course;
    if (collapsed) {
      return _GlassPanel(
          child: TextButton.icon(
              onPressed: onToggle,
              icon: const Icon(Icons.expand_more),
              label: const Text('Открыть помощника')));
    }
    if (!course.active) {
      return ValueListenableBuilder<EconomyMetrics>(
        valueListenable: game.economy,
        builder: (context, _, child) {
          final advice = game.isLoaded ? _currentAdvice(game) : null;
          return _GlassPanel(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (advice != null)
                    Text('Советник · ${advice.title}',
                        style: const TextStyle(
                            fontSize: 12, color: Color(0xffffd05c))),
                  Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        TextButton.icon(
                            onPressed: onAdvisor,
                            icon: const Icon(Icons.lightbulb_outline, size: 18),
                            label: const Text('Что делать сейчас?')),
                        IconButton(
                            tooltip: 'Уроки',
                            onPressed: onLessons,
                            icon: const Icon(Icons.school_outlined, size: 18)),
                        IconButton(
                            tooltip: 'Свернуть помощника',
                            onPressed: onToggle,
                            icon: const Icon(Icons.expand_less, size: 18)),
                      ]),
                ]),
          );
        },
      );
    }
    final action = switch (course.step) {
      CourseStep.inspect => 'Показать жителя',
      CourseStep.chooseFarm => 'Выбрать ферму',
      CourseStep.placeFarm => 'Показать место',
      CourseStep.reviewFood => course.reviewSeconds >= 10
          ? 'Открыть экономику'
          : 'Ожидание ${(10 - course.reviewSeconds).ceil()} сек.',
      CourseStep.placeRoad => 'Выбрать дорогу',
      CourseStep.claim => 'Получить 5 материалов',
      CourseStep.complete => 'Советник',
    };
    return _GlassPanel(
      padding: const EdgeInsets.all(10),
      child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              const Icon(Icons.school_outlined,
                  color: Color(0xffffd05c), size: 18),
              const SizedBox(width: 6),
              Expanded(
                  child: Text('Помощник · ${course.step.index + 1} из 6',
                      style: const TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 12))),
              IconButton(
                  tooltip: 'Свернуть помощника',
                  onPressed: onToggle,
                  icon: const Icon(Icons.expand_less, size: 18)),
              PopupMenuButton<String>(
                tooltip: 'Действия помощника',
                onSelected: (value) {
                  if (value == 'guide') onGuide();
                  if (value == 'hints') onHints();
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 'guide', child: Text('Инструкция')),
                  PopupMenuItem(
                      value: 'hints', child: Text('Настроить подсказки')),
                ],
                icon: const Icon(Icons.more_horiz, size: 18),
              ),
            ]),
            LinearProgressIndicator(value: course.step.index / 6, minHeight: 3),
            const SizedBox(height: 6),
            Text(course.title,
                style: const TextStyle(fontWeight: FontWeight.bold)),
            Text(course.description, style: const TextStyle(fontSize: 12)),
            Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
              TextButton(
                  onPressed: course.step == CourseStep.reviewFood &&
                          course.reviewSeconds < 10
                      ? null
                      : onAction,
                  child: Text(action)),
              TextButton(onPressed: onAdvisor, child: const Text('Почему?')),
            ]),
          ]),
    );
  }
}

Future<void> _showLessons(BuildContext context, SettlementGame game) async {
  if (game.course.active) {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(game.course.title),
        content: Text('${game.course.description}\n\n${game.course.why}'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Продолжить обучение')),
        ],
      ),
    );
    return;
  }
  final step = await showDialog<CourseStep>(
      context: context,
      builder: (context) => SimpleDialog(
            title: const Text('Уроки'),
            children: [
              for (final lesson
                  in CourseStep.values.where((s) => s != CourseStep.complete))
                SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, lesson),
                    child: Text(BeginnerCourse(step: lesson).title)),
            ],
          ));
  if (step != null) game.startCourse(step);
}

void _showMapDisplay(BuildContext context, SettlementGame game) {
  if (!game.isLoaded) return;
  showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
            builder: (context, setDialogState) => AlertDialog(
              title: const Text('Вид карты'),
              content: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final layer in CityMapLayer.values)
                  ListTile(
                      title: Text(layer.label),
                      subtitle: layer == CityMapLayer.noise
                          ? const Text(
                              'Зоны шума от работающих карьеров и заводов; зелёные буферы ослабляют эффект')
                          : layer == CityMapLayer.pollution
                              ? const Text(
                                  'Выбросы: фиолетовый — завод, оранжевый — карьер. Зелень очищает воздух.')
                              : layer == CityMapLayer.factions
                                  ? const Text(
                                      'Цвет показывает влияние группы по районам. Янтарный отмечает спорные районы.')
                                  : layer == CityMapLayer.sentiment
                                      ? const Text(
                                          'Зелёный показывает высокое доверие, красный — низкое.')
                                      : null,
                      leading: Icon(game.map.mapLayer == layer
                          ? Icons.radio_button_checked
                          : Icons.radio_button_unchecked),
                      onTap: () {
                        setDialogState(() => game.map.mapLayer = layer);
                        unawaited(game.save());
                      }),
                SwitchListTile(
                    title: const Text('Занятия над жителями'),
                    subtitle: const Text('Подписи до 16 жителей'),
                    value: game.map.showResidentLabels,
                    onChanged: (value) {
                      setDialogState(() => game.map.showResidentLabels = value);
                      unawaited(game.save());
                    }),
              ])),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Готово'))
              ],
            ),
          ));
}

void _showResources(BuildContext context) {
  showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
            title: const Text('Ресурсы города'),
            content: const SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Еда', style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    'Фермеры выращивают продукты. Жители расходуют еду, излишки продаются.'),
                SizedBox(height: 10),
                Text('Стройматериалы',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    'Строители производят материалы. Они нужны для зданий и дорог.'),
                SizedBox(height: 10),
                Text('Казна и товары',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    'Торговля и налоги пополняют казну. Ремесленники и торговцы помогают производить товары.'),
                SizedBox(height: 10),
                Text('Жильё и рабочие места',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                Text(
                    'Один дом даёт место четырём жителям. Профессии назначаются автоматически в цикле экономики.'),
              ],
            )),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Понятно'))
            ],
          ));
}

class _Advice {
  const _Advice(this.title, this.reason,
      {this.tool, this.panel, this.course = false, this.district});
  final String title, reason;
  final int? tool;
  final int? district;
  final String? panel;
  final bool course;
}

_Advice _currentAdvice(SettlementGame game) {
  if (game.course.active) {
    return _Advice(game.course.title, game.course.why, course: true);
  }
  final map = game.map;
  final population = map.people.localResidents.length;
  if (map.market.availableFood < population * 2) {
    return _Advice('Проверьте производство еды',
        'Запас еды меньше двух условных дней. Ферма даёт работу фермерам и увеличивает производство.',
        tool: map.market.materials >= SettlementMap.buildingCosts[1] ? 1 : null,
        panel: 'Экономика');
  }
  if (map.market.materials < 12) {
    return const _Advice('Проверьте стройматериалы',
        'Материалы расходуются на строительство. Проверьте профессию строителей и приоритет производства.',
        panel: 'Экономика');
  }
  final homes = map._buildings.where((b) => b.kind == 0).length;
  if (population >= homes * 4) {
    return const _Advice('Добавьте жильё',
        'В существующих домах мало свободных мест для новых жителей.',
        tool: 0);
  }
  if (map.pendingDecisions.isNotEmpty) {
    return const _Advice('Решите городской вопрос',
        'В городе есть событие, требующее вашего решения.',
        panel: 'Цели');
  }
  final troubled = map.districtLife.districts
      .where((d) => d.population > 0 && d.causes.values.any((n) => n > 0))
      .toList()
    ..sort((a, b) => b.causes.values
        .fold<int>(0, (x, y) => x + y)
        .compareTo(a.causes.values.fold<int>(0, (x, y) => x + y)));
  if (troubled.isNotEmpty) {
    final district = troubled.first;
    return _Advice('Проверьте район «${DistrictLife.names[district.id]}»',
        'В карточке района указаны причины жалоб и переход к жителям.',
        district: district.id);
  }
  final withoutJob = map.people.localResidents
      .where((r) =>
          r.age >= ResidentAge.adult &&
          r.age < ResidentAge.senior &&
          r.job == null)
      .length;
  if (withoutJob > 0) {
    return _Advice('Проверьте профессии',
        'Жителей без профессии: $withoutJob. Назначение обновляется каждые 10 игровых секунд. Проверьте приоритет в панели населения.',
        panel: 'Население');
  }
  return const _Advice('Развивайте кварталы',
      'Запасы и жильё пока достаточны. Соедините кварталы дорогой или откройте цели города.',
      tool: 7);
}

void _showAdvisor(
    BuildContext context, SettlementGame game, void Function(_Advice) perform) {
  if (!game.isLoaded) return;
  final advice = _currentAdvice(game);
  showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
            title: const Text('Что делать сейчас?'),
            content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(advice.title,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 8),
                  Text(advice.reason),
                  const SizedBox(height: 8),
                  TextButton.icon(
                      onPressed: () => _showResources(context),
                      icon: const Icon(Icons.help_outline),
                      label: const Text('Объяснить ресурсы')),
                  TextButton.icon(
                      onPressed: () => _showLessons(context, game),
                      icon: const Icon(Icons.school_outlined),
                      label: const Text('Повторить урок')),
                ]),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('Закрыть')),
              FilledButton(
                  onPressed: () {
                    Navigator.pop(context);
                    perform(advice);
                  },
                  child: const Text('Перейти')),
            ],
          ));
}

void _showAudioSettings(BuildContext context, SettlementGame game) {
  showDialog<void>(
      context: context, builder: (context) => _AudioSettings(game: game));
}

void _showHintSettings(BuildContext context, SettlementGame game) {
  showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('Подсказки'),
        content: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Автоматические подсказки'),
          subtitle: const Text(
              'Показывать советы о зданиях и сообщения о проблемах города. Шаги обучения всегда доступны.'),
          value: game.hintsEnabled,
          onChanged: (value) {
            setDialogState(() => game.hintsEnabled = value);
            unawaited(game.save());
          },
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Готово')),
        ],
      ),
    ),
  );
}

class _AudioSettings extends StatefulWidget {
  const _AudioSettings({required this.game});
  final SettlementGame game;
  @override
  State<_AudioSettings> createState() => _AudioSettingsState();
}

class _AudioSettingsState extends State<_AudioSettings> {
  @override
  Widget build(BuildContext context) {
    final audio = widget.game.audio;
    return AlertDialog(
      title: const Text('Звук'),
      content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Эффекты'),
              Slider(
                  value: audio.effectsVolume,
                  onChanged: (v) {
                    setState(() => audio.setVolumes(v, audio.ambienceVolume));
                  },
                  onChangeEnd: (_) {
                    audio.play('select');
                    unawaited(widget.game.save());
                  }),
              const Text('Звуки природы'),
              Slider(
                  value: audio.ambienceVolume,
                  onChanged: (v) {
                    setState(() => audio.setVolumes(audio.effectsVolume, v));
                  },
                  onChangeEnd: (_) => unawaited(widget.game.save())),
              TextButton(
                  onPressed: () => audio.play('build'),
                  child: const Text('Проверить звук')),
            ],
          )),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Готово'))
      ],
    );
  }
}

class _SaveManager extends StatefulWidget {
  const _SaveManager({required this.game});
  final SettlementGame game;

  @override
  State<_SaveManager> createState() => _SaveManagerState();
}

class _SaveManagerState extends State<_SaveManager> {
  final Map<int, GameSave?> slots = {};
  bool busy = false;
  String? message;

  @override
  void initState() {
    super.initState();
    unawaited(_readSlots());
  }

  Future<void> _readSlots() async {
    try {
      for (var slot = 1; slot <= 3; slot++) {
        final save = await widget.game.slotRepository(slot)?.load();
        if (!mounted) return;
        setState(() => slots[slot] = save);
      }
    } catch (error) {
      if (mounted) {
        setState(() => message = 'Не удалось прочитать сохранения: $error');
      }
    }
  }

  Future<void> _run(Future<void> Function() action) async {
    if (busy) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action();
      if (mounted) await _readSlots();
    } catch (error) {
      if (mounted) setState(() => message = 'Ошибка сохранения: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> _confirm(String title, String text) async =>
      await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
                title: Text(title),
                content: Text(text),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('Отмена')),
                  FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      child: const Text('Продолжить')),
                ],
              )) ==
      true;

  Future<void> _exportCity() async {
    final bytes = utf8.encode(widget.game.snapshot().encode());
    final result = await FilePicker.saveFile(
      dialogTitle: 'Экспорт города',
      fileName: 'one-yard-city.json',
      mimeType: 'application/json',
      bytes: bytes,
    );
    if (mounted && (result != null || kIsWeb)) {
      setState(() => message = 'Город экспортирован.');
    }
  }

  Future<void> _importCity() async {
    final file = await FilePicker.pickFile(
        type: FileType.custom, allowedExtensions: ['json']);
    if (file == null) return;
    final length = await file.length();
    if (length != null && length > 20 * 1024 * 1024) {
      throw const FormatException('Файл превышает 20 МБ');
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > 20 * 1024 * 1024) {
      throw const FormatException('Файл превышает 20 МБ');
    }
    final save = GameSave.decode(utf8.decode(bytes));
    if (save.payload['buildings'] is! List ||
        save.payload['residents'] is! List) {
      throw const FormatException('В файле нет полного города Flutter');
    }
    if (!mounted ||
        !await _confirm('Загрузить город из файла?',
            'Текущий город будет заменён. Сначала сохраните его в отдельный слот или экспортируйте.')) {
      return;
    }
    if (!mounted) return;
    await widget.game.switchCity(save);
    if (mounted) setState(() => message = 'Город импортирован.');
  }

  Future<ScenarioKind?> _chooseScenario() => showDialog<ScenarioKind>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Новый город'),
          children: [
            for (final kind in ScenarioKind.values)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, kind),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(CityScenario(kind: kind).title,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        Text(CityScenario(kind: kind).objective),
                        if (kind != ScenarioKind.free)
                          const Text(
                              'Поражение при нехватке еды 60 секунд. Победа приносит 10 материалов.'),
                      ]),
                ),
              ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Сохранения городов'),
        content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                    'Текущий город сохраняется автоматически. В трёх слотах можно хранить отдельные города.'),
                Wrap(children: [
                  TextButton(
                      onPressed: busy ? null : () => _run(_exportCity),
                      child: const Text('Экспорт в файл')),
                  TextButton(
                      onPressed: busy ? null : () => _run(_importCity),
                      child: const Text('Импорт из файла')),
                ]),
                for (var slot = 1; slot <= 3; slot++) ...[
                  const Divider(),
                  Text('Слот $slot',
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  if (slots[slot] case final save?)
                    Text(
                        '${save.savedAtUtc.toLocal().toString().split('.').first} · жителей ${(save.payload['residents'] as List?)?.length ?? 0}'),
                  if (slots[slot] == null) const Text('Пусто'),
                  Wrap(children: [
                    TextButton(
                        onPressed: busy
                            ? null
                            : () => _run(() async {
                                  if (slots[slot] != null &&
                                      !await _confirm(
                                          'Перезаписать слот $slot?',
                                          'Предыдущее сохранение в этом слоте будет заменено.')) {
                                    return;
                                  }
                                  if (!mounted) return;
                                  await widget.game.saveSlot(slot);
                                  if (mounted) {
                                    setState(
                                        () => message = 'Слот $slot сохранён');
                                  }
                                }),
                        child: const Text('Сохранить сюда')),
                    TextButton(
                        onPressed: busy || slots[slot] == null
                            ? null
                            : () => _run(() async {
                                  if (!await _confirm('Загрузить слот $slot?',
                                      'Автосохранение сменится загруженным городом. Чтобы сохранить текущий город, сначала запишите его в свободный слот.')) {
                                    return;
                                  }
                                  if (!mounted) return;
                                  await widget.game.switchCity(slots[slot]);
                                  if (mounted) Navigator.pop(this.context);
                                }),
                        child: const Text('Загрузить')),
                  ]),
                ],
                if (message != null) Text(message!),
                if (busy) const LinearProgressIndicator(),
              ],
            ))),
        actions: [
          TextButton(
              onPressed: busy
                  ? null
                  : () => _run(() async {
                        if (!await _confirm('Новый город?',
                            'Автосохранение будет заменено новым городом. Для сохранения текущего города сначала запишите его в отдельный слот.')) {
                          return;
                        }
                        if (!mounted) return;
                        final scenario = await _chooseScenario();
                        if (!mounted || scenario == null) return;
                        final game = widget.game;
                        await game.switchCity(null, scenario: scenario);
                        if (mounted) {
                          Navigator.pop(this.context);
                        }
                      }),
              child: const Text('Новый город')),
          TextButton(
              onPressed: busy ? null : () => Navigator.pop(context),
              child: const Text('Закрыть')),
        ],
      );
}

const _cityPanels = [
  'Строительство',
  'Управление',
  'Экономика',
  'Население',
  'Образование',
  'Здоровье',
  'Безопасность',
  'Группировки',
  'Районы и доверие',
  'Городской совет',
  'Городская газета',
  'Культура',
  'Достижения',
  'Мир',
  'Летопись',
];

void _showCityGoals(BuildContext context, SettlementGame game) {
  showDialog<void>(
      context: context, builder: (context) => _CityGoalsDialog(game: game));
}

class _CityGoalsDialog extends StatefulWidget {
  const _CityGoalsDialog({required this.game});
  final SettlementGame game;

  @override
  State<_CityGoalsDialog> createState() => _CityGoalsDialogState();
}

class _CityGoalsDialogState extends State<_CityGoalsDialog> {
  SettlementGame get game => widget.game;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<EconomyMetrics>(
        valueListenable: game.economy,
        builder: (context, _, child) => _buildGoals(context),
      );

  Widget _buildGoals(BuildContext context) {
    if (!game.isLoaded) {
      return const AlertDialog(content: Text('Город загружается…'));
    }
    final map = game.map;
    final population = map.people.localResidents.length;
    final farms = map._buildings
        .where((b) => b.kind == 1 && map.isBuildingEnabled(b.column, b.row))
        .length;
    final homes = map._buildings.where((b) => b.kind == 0).length;
    final roads = map._buildings.where((b) => b.kind == 7).length;
    final market = map.market;
    final civ = map.civilization;
    final unemployed = map.people.localResidents
        .where((r) =>
            r.age >= ResidentAge.adult &&
            r.age < ResidentAge.senior &&
            r.job == 'Безработный')
        .length;
    final hungry =
        map.people.localResidents.where((r) => r.needs.hunger > .7).length;
    final advice = <(String, String, String)>[
      if (market.availableFood < population * 2)
        (
          'Мало еды',
          'Добавьте ферму и проверьте запасы в экономике.',
          'Экономика'
        ),
      if (market.materials < 12)
        (
          'Мало стройматериалов',
          'Сократите расходы на строительство и проверьте работу города.',
          'Экономика'
        ),
      if ((market.lastCycle['householdsWithoutFood'] ?? 0) > 0)
        (
          'Еда не доходит до части жителей',
          '${market.lastCycle['householdsWithoutFood']!.round()} человек без еды. Проверьте ближайший рынок и достаток домохозяйств.',
          'Экономика'
        ),
      if (unemployed > 0)
        (
          'Взрослые без работы: $unemployed',
          'Для профессии нужны вакансия и соответствующее здание. Предпочтение указано в карточке жителя.',
          'Население'
        ),
      if (hungry > 0)
        (
          'Жители испытывают голод: $hungry',
          'Проверьте запасы, доступность рынка и кошельки жителей.',
          'Экономика'
        ),
      if (population >= homes * 4)
        (
          'Не хватает жилья',
          'Постройте жилой дом на свободной клетке.',
          'Население'
        ),
      if (civ.sickCount > 0)
        (
          'Есть заболевшие',
          'Проверьте профилактику и медицинские службы.',
          'Здоровье'
        ),
      if (civ.cityApproval < .45)
        (
          'Низкая поддержка',
          'Проверьте налоги и состояние жителей.',
          'Управление'
        ),
      if (market.storedResources >= market.storageCapacity * .8)
        (
          'Запасы близки к пределу',
          'Добавьте склад или измените доли хранения.',
          'Экономика'
        ),
    ];
    final goals = <(String, String, int, int, String)>[
      (
        'Запас еды',
        'Держите запас минимум на два условных дня.',
        market.availableFood.floor(),
        math.max(1, population * 2),
        'Экономика'
      ),
      ('Фермы', 'Постройте и включите две фермы.', farms, 2, 'Строительство'),
      (
        'Жильё',
        'Обеспечьте место для растущих семей.',
        homes * 4,
        math.max(1, population + 4),
        'Население'
      ),
      (
        'Дороги',
        'Добавьте три дорожные клетки к городу.',
        roads,
        3,
        'Строительство'
      ),
      (
        'Технологии',
        'Развивайте исследования до шестого уровня.',
        civ.technologyLevel,
        6,
        'Образование'
      ),
    ];
    final milestones = <(String, String, int, int, int?)>[
      (
        'Продовольствие',
        'Включите две фермы для производства еды.',
        farms,
        2,
        1
      ),
      ('Связь кварталов', 'Постройте три дорожные клетки.', roads, 3, 7),
      ('Новые дома', 'Постройте пять жилых домов.', homes, 5, 0),
      (
        'Развитие города',
        'Дождитесь роста населения до 16 жителей.',
        population,
        16,
        null
      ),
      (
        'Исследования',
        'Достигните второго уровня технологий.',
        civ.technologyLevel,
        2,
        null
      ),
    ];
    final nextMilestone = milestones
        .indexWhere((m) => !map.claimedGoals.contains('chapter:${m.$1}'));
    return AlertDialog(
      title: const Text('Цели и советы города'),
      content: SizedBox(
          width: 430,
          child: SingleChildScrollView(
              child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (map.scenario.isChallenge) ...[
                Text(map.scenario.title,
                    style: Theme.of(context).textTheme.titleMedium),
                Text(map.scenario.objective),
                Text(switch (map.scenario.status) {
                  ScenarioStatus.running =>
                    'Выполнено подряд: ${map.scenario.stableSeconds.floor()} сек. · нехватка еды: ${map.scenario.shortageSeconds.floor()} / 60 сек.',
                  ScenarioStatus.won => 'Победа! Награда зачислена в запасы.',
                  ScenarioStatus.lost =>
                    'Сценарий проигран из-за нехватки еды.',
                }),
                if (map.scenario.status != ScenarioStatus.running)
                  TextButton(
                      onPressed: () {
                        map.scenario = CityScenario();
                        setState(() {});
                        game.refreshFromMap();
                        unawaited(game.save());
                      },
                      child: const Text('Продолжить свободную игру')),
                const Divider(),
              ],
              if (map.pendingDecisions.isNotEmpty) ...[
                Text('Решения города',
                    style: Theme.of(context).textTheme.titleMedium),
                for (final id in map.pendingDecisions.toList())
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(_decisionInfo[id]!.$1,
                            style:
                                const TextStyle(fontWeight: FontWeight.bold)),
                        Text(_decisionInfo[id]!.$2),
                        Wrap(children: [
                          TextButton(
                            onPressed: map.market.materials <
                                    _decisionInfo[id]!.$3
                                ? null
                                : () {
                                    if (map.resolveDecision(id, accept: true)) {
                                      setState(() {});
                                      game.refreshFromMap();
                                      unawaited(game.save());
                                    }
                                  },
                            child: Text(
                                '${_decisionInfo[id]!.$4} · ${_decisionInfo[id]!.$3} мат.'),
                          ),
                          TextButton(
                              onPressed: () {
                                map.resolveDecision(id, accept: false);
                                setState(() {});
                                game.refreshFromMap();
                                unawaited(game.save());
                              },
                              child: const Text('Пропустить')),
                        ]),
                      ],
                    ),
                  ),
                const Divider(),
              ],
              Text('Сейчас', style: Theme.of(context).textTheme.titleMedium),
              if (advice.isEmpty)
                const Text(
                    'Срочных проблем не видно. Развивайте город по целям ниже.'),
              for (final (title, description, panel) in advice)
                ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading:
                        const Icon(Icons.warning_amber, color: Colors.amber),
                    title: Text(title),
                    subtitle: Text(description),
                    onTap: () {
                      final panelContext = Navigator.of(context).context;
                      Navigator.pop(context);
                      _showCivilizationPanel(panelContext, game, panel);
                    }),
              const Divider(),
              Text('Цели развития',
                  style: Theme.of(context).textTheme.titleMedium),
              if (nextMilestone >= 0) ...[
                const Text('Путь развития · последовательные задания'),
                Text(
                    '${nextMilestone + 1} из ${milestones.length} · ${milestones[nextMilestone].$1}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                Text(milestones[nextMilestone].$2),
                LinearProgressIndicator(
                    value: (milestones[nextMilestone].$3 /
                            milestones[nextMilestone].$4)
                        .clamp(0, 1)
                        .toDouble()),
                if (milestones[nextMilestone].$3 >=
                    milestones[nextMilestone].$4)
                  TextButton(
                      onPressed: () {
                        setState(() {
                          map.claimedGoals
                              .add('chapter:${milestones[nextMilestone].$1}');
                          market.materials = math.min(
                              market.materialStorageCapacity,
                              market.materials + 8);
                        });
                        game.refreshFromMap();
                        unawaited(game.save());
                      },
                      child: const Text('Получить 8 материалов'))
                else if (milestones[nextMilestone].$5 != null)
                  TextButton(
                      onPressed: () {
                        final tool = milestones[nextMilestone].$5!;
                        Navigator.pop(context);
                        game.requestedTool.value = tool;
                        final cell = map.findCourseCell(tool);
                        if (cell != null) {
                          game.focusPoint(
                              map.cellCenter(cell.column, cell.row));
                        }
                      },
                      child: const Text('Выбрать инструмент')),
                const Divider(),
              ] else
                const Text('Путь развития завершён.'),
              for (final (title, description, current, target, panel) in goals)
                Padding(
                    padding: const EdgeInsets.symmetric(vertical: 7),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Expanded(
                              child: Text(title,
                                  style: const TextStyle(
                                      fontWeight: FontWeight.bold))),
                          Text('${math.min(current, target)} / $target'),
                          IconButton(
                              tooltip: 'Открыть $panel',
                              icon: const Icon(Icons.open_in_new, size: 17),
                              onPressed: () {
                                final panelContext =
                                    Navigator.of(context).context;
                                Navigator.pop(context);
                                _showCivilizationPanel(
                                    panelContext, game, panel);
                              }),
                        ]),
                        LinearProgressIndicator(
                            value: (current / target).clamp(0, 1).toDouble()),
                        const SizedBox(height: 4),
                        Text(description, style: const TextStyle(fontSize: 12)),
                        if (current < target &&
                            const ['Фермы', 'Жильё', 'Дороги'].contains(title))
                          TextButton.icon(
                            onPressed: () {
                              Navigator.pop(context);
                              game.requestedTool.value = switch (title) {
                                'Фермы' => 1,
                                'Жильё' => 0,
                                _ => 7,
                              };
                            },
                            icon: const Icon(Icons.build, size: 16),
                            label: const Text('Выбрать инструмент'),
                          ),
                        if (current >= target)
                          TextButton.icon(
                            onPressed: map.claimedGoals.contains(title)
                                ? null
                                : () {
                                    setState(() {
                                      map.claimedGoals.add(title);
                                      market.materials = math.min(
                                          market.materialStorageCapacity,
                                          market.materials + 5);
                                    });
                                    game.refreshFromMap();
                                    unawaited(game.save());
                                  },
                            icon: const Icon(Icons.card_giftcard, size: 16),
                            label: Text(map.claimedGoals.contains(title)
                                ? 'Награда получена'
                                : 'Получить 5 материалов'),
                          ),
                      ],
                    )),
            ],
          ))),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'))
      ],
    );
  }
}

Future<bool?> _showGameGuide(
  BuildContext context,
  SettlementGame game, {
  bool firstLaunch = false,
}) async {
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: !firstLaunch,
    builder: (context) => PopScope(
      canPop: !firstLaunch,
      child: _GameGuideDialog(firstLaunch: firstLaunch),
    ),
  );
  return result;
}

class _GameGuideDialog extends StatefulWidget {
  const _GameGuideDialog({required this.firstLaunch});
  final bool firstLaunch;

  @override
  State<_GameGuideDialog> createState() => _GameGuideDialogState();
}

class _GameGuideDialogState extends State<_GameGuideDialog> {
  int page = 0;

  static const pages = <(IconData, String, String, List<String>)>[
    (
      Icons.flag,
      'Добро пожаловать в «Один двор»',
      'Ваша задача — превратить маленькое поселение в живой и устойчивый город. Жители сами работают, создают семьи, учатся и пользуются городскими службами.',
      [
        'Следите, чтобы городу хватало еды и стройматериалов.',
        'Развивайте жильё и службы, когда поселение растёт.',
        'Открывайте вкладки, чтобы разбираться в жизни города.'
      ],
    ),
    (
      Icons.explore,
      'Осмотритесь на карте',
      'На карте уже есть первые дома и фермы. Осмотрите поселение и выберите свободный участок для следующей постройки.',
      [
        'Перетаскивайте карту одним пальцем или мышью.',
        'Приближайте и отдаляйте двумя пальцами или колёсиком мыши.',
        'Наведите курсор на здание или жителя (на телефоне — коснитесь), чтобы посмотреть, что происходит и где этим управлять.',
        'Выберите инструмент, нажмите на клетку и проверьте цвет подсветки. Подтвердите постройку кнопкой.'
      ],
    ),
    (
      Icons.construction,
      'Ваш первый ход',
      'Внизу находятся инструменты строительства. Выберите категорию, отметьте клетку и подтвердите постройку. Остаток стройматериалов виден вверху.',
      [
        'Жильё нужно растущему населению.',
        'Фермы производят еду; следите за запасами в верхней панели.',
        'Дороги соединяют кварталы и помогают транспорту. Начните с одного здания, затем посмотрите, как изменится город.',
        'Для здания нужна подходящая зона. Кнопка «Показать место» предложит разметку, если свободной зоны нет.'
      ],
    ),
    (
      Icons.space_dashboard,
      'Где смотреть, что происходит',
      'Панели показывают состояние города. Не нужно управлять каждым жителем: многие процессы идут сами, пока движется игровое время.',
      [
        '«Экономика» — запасы, налоги, торговля и склады.',
        '«Население» — жители, семьи и профессии; «Образование», «Здоровье» и другие вкладки — городские службы.',
        'Научная панель показывает развитие технологий. События подскажут, на что обратить внимание.'
            ' Через значок флага группировок откройте районы, газету и помощника.'
            ' В разделе «Управление» городской совет запускает программы за счёт казны.'
      ],
    ),
    (
      Icons.play_circle_outline,
      'Начните спокойно',
      'Время можно поставить на паузу или ускорить кнопками вверху. Игра сохраняется автоматически и по кнопке сохранения.',
      [
        'Для начала оставьте скорость ×1.',
        'Проверьте запасы еды; если они сокращаются, попробуйте добавить ферму.',
        'Загляните в «Экономику», а если потеряетесь — снова нажмите «?» вверху.',
        'Подсказки включены по умолчанию. Их можно настроить в меню города.'
      ],
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final item = pages[page];
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(24, 22, 24, 4),
      contentPadding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
      title: Row(children: [
        Icon(item.$1, color: const Color(0xffffd05c)),
        const SizedBox(width: 10),
        Expanded(child: Text(item.$2, style: const TextStyle(fontSize: 19))),
      ]),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(item.$3),
              const SizedBox(height: 14),
              for (final line in item.$4)
                Padding(
                  padding: const EdgeInsets.only(bottom: 9),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.check_circle_outline,
                            size: 17, color: Color(0xff8bd6a6)),
                        const SizedBox(width: 8),
                        Expanded(child: Text(line)),
                      ]),
                ),
              const SizedBox(height: 5),
              LinearProgressIndicator(value: (page + 1) / pages.length),
              const SizedBox(height: 5),
              Align(
                alignment: Alignment.centerRight,
                child: Text('${page + 1} из ${pages.length}',
                    style: Theme.of(context).textTheme.labelSmall),
              ),
            ],
          ),
        ),
      ),
      actions: [
        if (page > 0)
          TextButton(
              onPressed: () => setState(() => page--),
              child: const Text('Назад')),
        if (page < pages.length - 1)
          TextButton(
              onPressed: () => setState(() => page++),
              child: const Text('Далее'))
        else
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, true),
            icon: const Icon(Icons.play_arrow),
            label: Text(widget.firstLaunch ? 'Начать игру' : 'Готово'),
          ),
      ],
    );
  }
}

void _showFactionPanel(BuildContext context, SettlementGame game) {
  if (!game.isLoaded) return;
  showDialog<void>(
    context: context,
    builder: (context) => _FactionPanel(game: game),
  );
}

void _showCityCouncil(BuildContext context, SettlementGame game,
    [int initialDistrict = 0]) {
  var district = initialDistrict;
  var type = CouncilProgramType.meetings;
  String? message;
  showDialog<void>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setDialogState) => AlertDialog(
        title: const Text('Городской совет'),
        content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        'Казна · ${game.map.market.treasury.toStringAsFixed(1)} монет'),
                    const Text(
                        'Выберите район и программу. Стоимость списывается при запуске.'),
                    DropdownButton<int>(
                      isExpanded: true,
                      value: district,
                      items: [
                        for (var i = 0; i < 16; i++)
                          DropdownMenuItem(
                              value: i, child: Text(DistrictLife.names[i]))
                      ],
                      onChanged: (value) {
                        if (value != null) {
                          setDialogState(() => district = value);
                        }
                      },
                    ),
                    DropdownButton<CouncilProgramType>(
                      isExpanded: true,
                      value: type,
                      items: [
                        for (final option in CouncilProgramType.values)
                          DropdownMenuItem(
                              value: option, child: Text(option.label))
                      ],
                      onChanged: (value) {
                        if (value != null) setDialogState(() => type = value);
                      },
                    ),
                    Text(type.description),
                    Text(
                        'Стоимость · ${type.cost.round()} монет · срок · ${type.seconds.round()} сек.'),
                    FilledButton(
                      onPressed: () {
                        final error = game.map.council
                            .start(type, district, game.map.market);
                        if (error == null) {
                          final event =
                              'Запущена программа «${type.label}» · ${DistrictLife.names[district]}.';
                          game.map.districtLife.addNews(event);
                          game.map.recentEvents.insert(0, event);
                          game.refreshFromMap();
                          unawaited(game.save());
                        }
                        setDialogState(
                            () => message = error ?? 'Программа запущена.');
                      },
                      child: const Text('Запустить программу'),
                    ),
                    if (message != null) Text(message!),
                    const Divider(),
                    const Text('Действующие программы',
                        style: TextStyle(fontWeight: FontWeight.bold)),
                    if (game.map.council.programs.isEmpty)
                      const Text('Активных программ нет.'),
                    for (final program in game.map.council.programs)
                      Text(
                          '${program.type.label} · ${DistrictLife.names[program.district]} · ${program.remaining.ceil()} сек.'),
                    Text(
                        'Всего потрачено · ${game.map.council.spent.toStringAsFixed(0)} монет'),
                  ]),
            )),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Закрыть'))
        ],
      ),
    ),
  );
}

void _showFactionHelp(BuildContext context) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Помощник по районам'),
      content: const SingleChildScrollView(
          child: Text(
        'Группировки возникают из связей жителей. В панели группировок можно создать свою группу и заключить временное соглашение.\n\n'
        'Улицы делят карту на районы. Цвет показывает преобладающее влияние, янтарный цвет отмечает спорные районы. '
        'В разделе «Районы и доверие» видны настроение, страх и история каждого района. '
        'Нажмите на причину жалобы, чтобы увидеть жителя. Программы совета помогают жителям выбранного района. '
        'Городские службы помогают снижать тревогу. Новости появляются в городской газете.',
      )),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Понятно'))
      ],
    ),
  );
}

void _showCityNews(BuildContext context, SettlementGame game) {
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Городская газета'),
      content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Новости районов и группировок',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  const Divider(),
                  if (game.map.districtLife.news.isEmpty)
                    const Text('Новости появятся по мере развития города.'),
                  for (final headline in game.map.districtLife.news)
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(headline)),
                ]),
          )),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'))
      ],
    ),
  );
}

void _showDistrictReport(BuildContext context, SettlementGame game) {
  final map = game.map;
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Районы и доверие'),
      content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Text(
                  'Показатели обновляются по мере развития города. Выберите район для подробностей.'),
              for (final district in map.districtLife.districts)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(DistrictLife.names[district.id]),
                  subtitle: Text(
                      'Жителей ${district.population} · доверие ${(district.trust * 100).round()}%'),
                  trailing: district.contested
                      ? const Icon(Icons.warning_amber, color: Colors.amber)
                      : null,
                  onTap: () => _showDistrictDetails(context, game, district),
                ),
            ]),
          )),
      actions: [
        TextButton(
            onPressed: () {
              map.mapLayer = CityMapLayer.sentiment;
              unawaited(game.save());
              Navigator.popUntil(context, (route) => route.isFirst);
            },
            child: const Text('Карта доверия')),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть')),
      ],
    ),
  );
}

void _showDistrictDetails(
    BuildContext context, SettlementGame game, DistrictRecord district) {
  final faction = game.map.civilization.factions
      .where((f) => f.id == district.owner)
      .firstOrNull;
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('Район «${DistrictLife.names[district.id]}»'),
      content: SingleChildScrollView(
          child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Жителей · ${district.population}'),
          Text('Настроение · ${(district.mood * 100).round()}%'),
          Text('Доверие · ${(district.trust * 100).round()}%'),
          Text('Тревога · ${(district.fear * 100).round()}%'),
          Text('Влияние · ${faction?.name ?? 'нет'}'),
          if (district.contested) const Text('Влияние оспаривается'),
          const Divider(),
          const Text('Причины жалоб',
              style: TextStyle(fontWeight: FontWeight.bold)),
          if (district.causes.isEmpty && !district.contested)
            const Text('Серьёзных жалоб по текущим данным нет.'),
          for (final (key, label) in const [
            ('hungry', 'Голодные жители'),
            ('unemployed', 'Безработные'),
            ('sick', 'Заболевшие'),
          ])
            if ((district.causes[key] ?? 0) > 0)
              TextButton.icon(
                onPressed: () {
                  final resident = game.map.people.localResidents.where((r) {
                    final cell =
                        game.map.cellAtPosition(r.homePosition ?? r.position);
                    if (cell == null ||
                        DistrictLife.districtAt(cell.column, cell.row) !=
                            district.id) {
                      return false;
                    }
                    return switch (key) {
                      'hungry' => r.needs.hunger >= .65,
                      'unemployed' => r.age >= ResidentAge.adult &&
                          r.age < ResidentAge.senior &&
                          r.job == 'Безработный',
                      _ => r.sick,
                    };
                  }).firstOrNull;
                  if (resident != null) {
                    game.focusPoint(resident.position);
                    final cell = game.map.cellAtPosition(resident.position);
                    game.map.highlightedIssueCell = cell;
                    game.map.mapLayer = CityMapLayer.housing;
                    Navigator.popUntil(context, (route) => route.isFirst);
                  }
                },
                icon: const Icon(Icons.location_on_outlined),
                label: Text('$label · ${district.causes[key]}'),
              ),
          const Divider(),
          const Text('История района'),
          if (district.history.isEmpty)
            const Text('Изменений границ пока нет.'),
          for (final event in district.history) Text(event),
        ],
      )),
      actions: [
        TextButton(
          onPressed: () => _showCityCouncil(context, game, district.id),
          child: const Text('Программы совета'),
        ),
        TextButton(
            onPressed: () {
              final x = district.id % 4, y = district.id ~/ 4;
              final col = (DistrictLife.columnEdges[x] +
                      DistrictLife.columnEdges[x + 1]) ~/
                  2;
              final row =
                  (DistrictLife.rowEdges[y] + DistrictLife.rowEdges[y + 1]) ~/
                      2;
              game.focusPoint(game.map.cellCenter(col, row));
              game.map.mapLayer = CityMapLayer.sentiment;
              unawaited(game.save());
              Navigator.popUntil(context, (route) => route.isFirst);
            },
            child: const Text('Показать на карте')),
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть')),
      ],
    ),
  );
}

void _showFactionDetails(
    BuildContext context, SettlementGame game, CityFaction faction) {
  final civ = game.map.civilization;
  final leader = game.map.people.localResidents
      .where((r) => r.id == faction.leaderId)
      .firstOrNull;
  final districts =
      game.map.districtLife.districts.where((d) => d.owner == faction.id);
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(faction.name),
      content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
              child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Лидер · ${leader?.name ?? 'не назначен'}'),
              Text('Участники · ${faction.memberIds.length}'),
              Text('Казна · ${faction.treasury.toStringAsFixed(1)}'),
              Text(
                  'Еда · ${faction.food.toStringAsFixed(1)} · материалы · ${faction.materials.toStringAsFixed(1)}'),
              Text('Настроение группы · ${(faction.morale * 100).round()}%'),
              Text('Споры · ${faction.conflictsWon + faction.conflictsLost}'),
              Text(
                  'Районы · ${districts.map((d) => DistrictLife.names[d.id]).join(', ')}'),
              const Divider(),
              const Text('Отношения'),
              for (final other in civ.factions.where((f) => f.id != faction.id))
                Text(
                    '${other.name} · ${civ.hasFactionAgreement(faction.id, other.id) ? 'соглашение' : 'без соглашения'}'),
            ],
          ))),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'))
      ],
    ),
  );
}

class _FactionPanel extends StatefulWidget {
  const _FactionPanel({required this.game});
  final SettlementGame game;

  @override
  State<_FactionPanel> createState() => _FactionPanelState();
}

class _FactionPanelState extends State<_FactionPanel> {
  String name = '';
  int color = 0xff658ed8;
  String? message;
  bool creating = false;

  void _changed(String result) {
    final game = widget.game;
    game.map.districtLife.addNews(result);
    game.map.districtLife.timer = 20;
    game.map.recentEvents.insert(0, result);
    if (game.map.recentEvents.length > 8) game.map.recentEvents.removeLast();
    game.refreshFromMap();
    unawaited(game.save());
    setState(() => message = result);
  }

  @override
  Widget build(BuildContext context) {
    final map = widget.game.map;
    final civ = map.civilization;
    final people = map.people.localResidents;
    final mood = people.isEmpty
        ? 0.0
        : people.fold<double>(0, (sum, r) => sum + r.morale) / people.length;
    const colors = [0xff658ed8, 0xffdc9160, 0xffa486d8, 0xff57bba3, 0xffd3b54c];
    return AlertDialog(
      title: const Text('Группировки города'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                  'Группировки возникают среди жителей. Их влияние и отношения меняются со временем.'),
              Text('Настроение жителей · ${(mood * 100).round()}%'),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () {
                  map.mapLayer = CityMapLayer.factions;
                  unawaited(widget.game.save());
                  Navigator.pop(context);
                },
                icon: const Icon(Icons.layers_outlined),
                label: const Text('Показать влияние на карте'),
              ),
              Wrap(spacing: 8, children: [
                TextButton(
                    onPressed: () => _showDistrictReport(context, widget.game),
                    child: const Text('Районы и доверие')),
                TextButton(
                    onPressed: () => _showCityNews(context, widget.game),
                    child: const Text('Городская газета')),
                TextButton(
                    onPressed: () => _showFactionHelp(context),
                    child: const Text('Как это работает')),
              ]),
              const Divider(),
              if (civ.factions.isEmpty)
                const Text(
                    'Группировок пока нет. Они появятся по мере развития связей между жителями.'),
              for (final faction in civ.factions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap: () =>
                      _showFactionDetails(context, widget.game, faction),
                  leading: CircleAvatar(
                      backgroundColor: Color(faction.color),
                      child: const Icon(Icons.flag, color: Colors.white)),
                  title: Text(faction.name),
                  subtitle: Text(
                      'Участников ${faction.memberIds.length} · влияние ${faction.territory.round()}\nСпоры ${faction.conflictsWon + faction.conflictsLost}'),
                ),
              if (!creating)
                OutlinedButton.icon(
                  onPressed: () => setState(() {
                    creating = true;
                    message = null;
                  }),
                  icon: const Icon(Icons.add),
                  label: const Text('Создать свою группировку'),
                )
              else ...[
                const Text(
                    'Для создания нужны три взрослых жителя. Часть может перейти из существующих групп.'),
                TextField(
                  maxLength: 24,
                  decoration: const InputDecoration(labelText: 'Название'),
                  onChanged: (value) => name = value,
                ),
                Wrap(spacing: 8, children: [
                  for (final candidate in colors)
                    ChoiceChip(
                      selected: color == candidate,
                      label: CircleAvatar(
                          radius: 9, backgroundColor: Color(candidate)),
                      onSelected: (_) => setState(() => color = candidate),
                    ),
                ]),
                TextButton(
                  onPressed: () {
                    final result = civ.createPlayerFaction(name, color, people);
                    if (result.startsWith('🎌')) {
                      creating = false;
                      name = '';
                      _changed(result);
                    } else {
                      setState(() => message = result);
                    }
                  },
                  child: const Text('Создать'),
                ),
                TextButton(
                    onPressed: () => setState(() => creating = false),
                    child: const Text('Отмена')),
              ],
              if (civ.factions.length >= 2) ...[
                const Divider(),
                const Text('Соглашения',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                const Text(
                    'Соглашение временно останавливает споры между выбранными группами.'),
                for (var i = 0; i < civ.factions.length; i++)
                  for (var j = i + 1; j < civ.factions.length; j++)
                    TextButton(
                      onPressed: civ.hasFactionAgreement(
                              civ.factions[i].id, civ.factions[j].id)
                          ? null
                          : () => _changed(civ.proposeFactionAgreement(
                              civ.factions[i].id, civ.factions[j].id)),
                      child: Text(
                          '${civ.factions[i].name} · ${civ.factions[j].name}'),
                    ),
              ],
              if (message != null)
                Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(message!)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'))
      ],
    );
  }
}

void _showCivilizationPanel(
    BuildContext context, SettlementGame game, String title) {
  if (title == 'Городской совет') {
    if (game.isLoaded) _showCityCouncil(context, game);
    return;
  }
  if (title == 'Районы и доверие') {
    if (game.isLoaded) _showDistrictReport(context, game);
    return;
  }
  if (title == 'Городская газета') {
    if (game.isLoaded) _showCityNews(context, game);
    return;
  }
  if (title == 'Группировки') {
    _showFactionPanel(context, game);
    return;
  }
  showDialog<void>(
    context: context,
    builder: (context) => title == 'Экономика'
        ? ValueListenableBuilder<EconomyMetrics>(
            valueListenable: game.economy,
            builder: (context, _, child) =>
                _CivilizationPanel(game: game, title: title))
        : _CivilizationPanel(game: game, title: title),
  );
}

class _CivilizationPanel extends StatefulWidget {
  const _CivilizationPanel({required this.game, required this.title});
  final SettlementGame game;
  final String title;

  @override
  State<_CivilizationPanel> createState() => _CivilizationPanelState();
}

class _CivilizationPanelState extends State<_CivilizationPanel> {
  String? message;

  void _act(String Function() action) {
    final result = action();
    setState(() => message = result);
    widget.game.map.recentEvents.insert(0, result);
    widget.game.refreshFromMap();
  }

  Widget _line(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          Expanded(child: Text(label)),
          Flexible(
            child: Text(value,
                textAlign: TextAlign.end,
                style: const TextStyle(fontWeight: FontWeight.bold)),
          )
        ]),
      );

  Widget _action(String label, VoidCallback onPressed) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: SizedBox(
          width: double.infinity,
          child: OutlinedButton(onPressed: onPressed, child: Text(label)),
        ),
      );

  void _configureStorage(MarketState market) {
    const resources = [
      (StoredResource.food, 'Еда'),
      (StoredResource.fish, 'Рыба'),
      (StoredResource.meat, 'Мясо'),
      (StoredResource.materials, 'Материалы'),
      (StoredResource.goods, 'Товары'),
    ];
    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Доли складских ёмкостей'),
          content: SizedBox(
            width: 380,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Меняйте приоритеты хранения. Общий объём складов останется прежним.',
                  ),
                  for (final (resource, label) in resources)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$label · ${(market.storageShare(resource) * 100).round()}%',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Slider(
                          value: market.storageShare(resource).clamp(.01, .8),
                          min: .01,
                          max: .8,
                          divisions: 16,
                          label:
                              '${(market.storageShare(resource) * 100).round()}%',
                          onChanged: (value) {
                            setDialogState(
                                () => market.setStorageShare(resource, value));
                            widget.game.refreshFromMap();
                          },
                        ),
                      ],
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Готово'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.game.isLoaded) {
      return AlertDialog(
          title: Text(widget.title), content: const LinearProgressIndicator());
    }
    final map = widget.game.map;
    final civ = map.civilization;
    final people = map.people.localResidents;
    final economy = map.market;
    final averageHealth = people.isEmpty
        ? 100
        : (people.fold<double>(0, (sum, r) => sum + r.health) /
                people.length *
                100)
            .round();
    final jobs = <String, int>{};
    for (final person in people) {
      final job = person.job ?? 'Распределяется';
      jobs[job] = (jobs[job] ?? 0) + 1;
    }
    final unemployedCount = people
        .where((r) =>
            r.age >= ResidentAge.adult &&
            r.age < ResidentAge.senior &&
            r.job == 'Безработный')
        .length;
    final hungryCount = people.where((r) => r.needs.hunger > .7).length;
    final averageWallet = people.isEmpty
        ? 0.0
        : people.fold<double>(0, (sum, r) => sum + r.wallet) / people.length;
    final body = switch (widget.title) {
      'Строительство' => <Widget>[
          _line('Построено зданий', '${map._buildings.length}'),
          _line('Стройматериалы', economy.materials.toStringAsFixed(1)),
          _line('Пассажиры: ожидают · едут',
              '${people.where((r) => r.activity == ResidentActivity.waitingAtBusStop).length} · ${people.where((r) => r.onBus).length}'),
          _line('Совершено автобусных поездок',
              '${people.fold<int>(0, (total, r) => total + r.transitTrips)}'),
          const SizedBox(height: 8),
          const Text(
              'Выберите инструмент в нижней панели и нажмите на свободную клетку карты.'),
          for (var i = 0; i < _BuildBar.items.length; i++)
            _line(_BuildBar.items[i].$2,
                '×${map._buildings.where((b) => b.kind == i).length}'),
        ],
      'Управление' => <Widget>[
          _action('Открыть городской совет',
              () => _showCityCouncil(context, widget.game)),
          _line('Государство', civ.nationName),
          _line('Год государства', '${civ.year}'),
          _line(
              'Правитель',
              people.where((r) => r.id == civ.rulerId).firstOrNull?.name ??
                  'Совет'),
          _line('Поддержка жителей', '${(civ.cityApproval * 100).round()}%'),
          _line('Казна', economy.treasury.toStringAsFixed(0)),
          _line('Армия · земли · слава',
              '${civ.army} · ${civ.territory} · ${civ.prestige.floor()}'),
          _line('Общины · жители в общинах',
              '${civ.factions.length} · ${civ.affiliatedResidents}'),
          _line('Семейные домохозяйства', '${civ.households.length}'),
          _action('Нанять до 5 бойцов · 8 монет за бойца',
              () => _act(() => civ.recruitArmy(economy))),
          _action('Отправить дипломатическую миссию · 12 монет',
              () => _act(() => civ.conductDiplomacy(economy))),
          _action('Начать военный поход · 20 монет',
              () => _act(() => civ.launchCampaign(economy, null))),
          _line('Походы · победы · поражения',
              '${civ.campaigns} · ${civ.victories} · ${civ.defeats}'),
          for (final relation in civ.diplomacy.entries)
            _line(relation.key,
                '${relation.value.round()}%${relation.value >= 80 ? ' · союз' : ''}'),
        ],
      'Экономика' => <Widget>[
          const Text('Последний экономический цикл',
              style: TextStyle(fontWeight: FontWeight.bold)),
          if (economy.lastCycle.isEmpty)
            const Text('Отчёт появится после первого цикла экономики.')
          else ...[
            const Text(
                'За цикл жители покупают еду в ближайшем магазине или на ферме, если до него есть пеший путь. Без денег или запасов паёк не выдаётся.'),
            for (final (label, key) in const [
              ('Еда поступила на склад', 'foodMade'),
              ('Урожай сезона / погодные потери', 'seasonalFoodChange'),
              ('Еда израсходована жителями', 'foodConsumed'),
              ('Потребность жителей в еде', 'foodDemand'),
              ('Рынок доступен, жителей', 'householdsWithFoodAccess'),
              ('Без доступа или денег', 'householdsWithoutFood'),
              ('Деньги от покупок еды', 'foodSalesToResidents'),
              ('Еда по программам совета', 'councilFood'),
              ('Заработок работников', 'wagesPaid'),
              ('Материалы произведены', 'materialsMade'),
              ('Товары произведены', 'goodsMade'),
              ('Сырьё на изготовление товаров', 'materialsUsedForGoods'),
              ('Еда продана', 'soldFood'),
              ('Материалы проданы', 'soldMaterials'),
              ('Товары проданы', 'soldGoods'),
              ('Доход казны от торговли', 'tradeIncome'),
              ('Выручка предприятий от торговли', 'businessTradeIncome'),
              ('Налоги', 'taxIncome'),
              ('Содержание города', 'upkeep'),
            ])
              _line(label, (economy.lastCycle[key] ?? 0).toStringAsFixed(1)),
          ],
          const Divider(),
          _line('Казна', economy.treasury.toStringAsFixed(0)),
          _line('Деньги предприятий на зарплаты',
              economy.businessFunds.toStringAsFixed(1)),
          _line('Товарооборот', economy.tradeVolume.floor().toString()),
          _line('Еда · материалы · товары',
              '${economy.food.floor()} · ${economy.materials.floor()} · ${economy.goods.floor()}'),
          const SizedBox(height: 10),
          Text('Налог: ${(economy.taxRate * 100).round()}%'),
          Slider(
            value: economy.taxRate.clamp(0, .5),
            min: 0,
            max: .5,
            divisions: 10,
            label: '${(economy.taxRate * 100).round()}%',
            onChanged: (value) {
              civ.setTaxRate(economy, value);
              widget.game.refreshFromMap();
              setState(() {});
            },
          ),
          const SizedBox(height: 5),
          Text(
              'Цена билета: ${economy.busTicketFare.toStringAsFixed(2)} монет'),
          Slider(
            value: economy.busTicketFare.clamp(0, 3),
            min: 0,
            max: 3,
            divisions: 12,
            label: economy.busTicketFare.toStringAsFixed(2),
            onChanged: (value) {
              economy.busTicketFare = value;
              widget.game.refreshFromMap();
              setState(() {});
            },
          ),
          _line('Билеты проданы · выручка',
              '${economy.ticketsSold} · ${economy.transitRevenue.toStringAsFixed(1)} монет'),
          _line(
              'Вместимость автобуса',
              map.hasActiveSite('транспортное депо') ||
                      civ.civicBuildings.contains('Транспортное депо')
                  ? '3 автобуса · 12 мест суммарно'
                  : '1 автобус · 4 места'),
          _line(
              'Расписание автобусов',
              BusSchedule.isOperatingAt(map._timeOfDay * 24)
                  ? '06:00–22:00 · круг каждые 2 игровых часа'
                  : 'перерыв · рейсы с 06:00 до 22:00'),
          _line('Мировая торговля', '${civ.worldTradeVolume.floor()}'),
          _line('Фермы · обрабатываемые поля',
              '${map._buildings.where((b) => b.kind == 1).length} · ${map._buildings.where((b) => b.kind == 1).length * 4}'),
          _line('Каменоломни · стройматериалы за цикл',
              '${map._buildings.where((b) => b.name == 'Каменоломня' && map.isBuildingEnabled(b.column, b.row)).length} · ${economy.lastCycle['materialsMade']?.toStringAsFixed(1) ?? '0.0'}'),
          _line('Заводы · товары за цикл',
              '${map._buildings.where((b) => b.name == 'Завод' && map.isBuildingEnabled(b.column, b.row)).length} · ${economy.lastCycle['factoryGoodsMade']?.toStringAsFixed(1) ?? '0.0'}'),
          _line('Урожаи · плодородие почвы',
              '${map.climate.nature['harvests']?.floor() ?? 0} · ${map.climate.nature['soil']?.round() ?? 0}%'),
          _line('Рыба · мясо за производственный цикл',
              '${economy.fishProduction.toStringAsFixed(1)} · ${economy.meatProduction.toStringAsFixed(1)}'),
          _line('Склады · занято / общий объём',
              '${map._buildings.where((b) => b.kind == 10).length} · ${map.market.storedResources.floor()} / ${economy.storageCapacity.floor()}'),
          _line('Еда · рыба · мясо',
              '${economy.food.floor()}/${economy.foodStorageCapacity.floor()} · ${economy.fishStock.floor()}/${economy.fishStorageCapacity.floor()} · ${economy.meatStock.floor()}/${economy.meatStorageCapacity.floor()}'),
          _line('Материалы · товары',
              '${economy.materials.floor()}/${economy.materialStorageCapacity.floor()} · ${economy.goods.floor()}/${economy.goodsStorageCapacity.floor()}'),
          _line('Продажи группировкам за игру',
              map.market.factionSales.toStringAsFixed(1)),
          _line('Расходы городского совета',
              map.council.spent.toStringAsFixed(1)),
          _action('Настроить доли складских ёмкостей',
              () => _configureStorage(economy)),
          _line('Открытые поселения', '${civ.foundedSettlements}'),
          _line('Переселения', '${civ.migrations}'),
        ],
      'Мир' => <Widget>[
          _line('Поселения · мировая торговля',
              '${civ.foundedSettlements} / ${civ.worldSettlements.length} · ${civ.worldTradeVolume.floor()}'),
          const SizedBox(height: 8),
          SizedBox(
            height: 190,
            width: double.infinity,
            child: CustomPaint(
              painter: _WorldMapPainter(cities: civ.worldSettlements),
            ),
          ),
          const SizedBox(height: 8),
          for (final city in civ.worldSettlements)
            _line(
                '${city.name} · ${city.unlocked ? '${city.population} жителей' : 'закрыто'}',
                city.unlocked
                    ? 'казна ${city.treasury.floor()} · армия ${city.army.floor()}'
                    : 'откроется при ${city.populationThreshold} жителях'),
          _line('Миграции',
              '${civ.migrations} · городам свой бюджет, запасы и оборона'),
          const Divider(),
          const Text('Соседние государства',
              style: TextStyle(fontWeight: FontWeight.w800)),
          for (final state in civ.foreignNations)
            _line('${state.name} · ${state.population} жителей',
                'казна ${state.treasury.floor()} · армия ${state.army} · связь ${state.relation.round()}%'),
        ],
      'Летопись' => <Widget>[
          _line('Записей', '${civ.history.length}'),
          _line('Текущий год · эпоха', '${civ.year} · ${civ.currentEra}'),
          const Divider(),
          if (civ.history.isEmpty)
            const Text('События появятся по мере развития поселения.'),
          for (final entry in civ.history.reversed.take(80))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                radius: 17,
                child:
                    Text('${entry.year}', style: const TextStyle(fontSize: 10)),
              ),
              title: Text(entry.text),
              subtitle: Text(entry.category),
            ),
        ],
      'Население' => <Widget>[
          const Text('Приоритет профессий'),
          const Text(
              'Выбранная отрасль получает больше работников без специального образования. Изменения применяются в следующем цикле экономики.'),
          DropdownButton<String>(
            value: economy.jobPriority,
            isExpanded: true,
            items: [
              for (final priority in const [
                'Авто',
                'Еда',
                'Материалы',
                'Торговля'
              ])
                DropdownMenuItem(value: priority, child: Text(priority))
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() => economy.jobPriority = value);
              widget.game.refreshFromMap();
              unawaited(widget.game.save());
            },
          ),
          _line('Жителей', '${people.length}'),
          _line('Взрослые без вакансии', '$unemployedCount'),
          _line('Работают взрослых', '${economy.employedAdults}'),
          _line('Свободные места в зданиях', '${economy.openWorkplaces}'),
          _line('Средний кошелёк', '${averageWallet.toStringAsFixed(1)} монет'),
          _line('Голодных жителей', '$hungryCount'),
          _line('Дети · взрослые · старейшины',
              '${people.where((r) => r.age < ResidentAge.school).length} · ${people.where((r) => r.age >= ResidentAge.adult && r.age < ResidentAge.senior).length} · ${people.where((r) => r.age >= ResidentAge.senior).length}'),
          _line('Семейные пары',
              '${people.where((r) => r.spouseId != null && r.gender == 'М').length}'),
          _line('Домохозяйства · жилые уровни',
              '${civ.households.length} · ${civ.households.where((h) => h.level > 1).length} многоэтажных'),
          _line('Фракции · участники',
              '${civ.factions.length} · ${civ.affiliatedResidents}'),
          _line('Образованные',
              '${people.where((r) => r.education >= 58).length}'),
          for (final entry in jobs.entries) _line(entry.key, '${entry.value}'),
          const Divider(),
          for (final person in people.take(12))
            _line('${person.name} · ${person.age.floor()} лет',
                '${person.job ?? 'без профессии'} · ${person.wallet.floor()} мон. · дом ${person.homeId ?? '—'}'),
        ],
      'Образование' => <Widget>[
          _line('Школы',
              '${map.hasActiveSite('школа') || civ.civicBuildings.contains('Школа') ? 1 : 0}'),
          _line('Колледжи',
              '${map.hasActiveSite('колледж') || civ.civicBuildings.contains('Колледж') ? 1 : 0}'),
          _line('Университеты',
              '${map.hasActiveSite('университет') || civ.civicBuildings.contains('Университет') ? 1 : 0}'),
          _line('Ученики',
              '${people.where((r) => r.age < ResidentAge.school).length}'),
          _line('Образованные жители',
              '${people.where((r) => r.education >= 58).length}'),
          _line('Научные очки',
              '${civ.researchPoints.floor()} / ${civ.technologyLevel >= 6 ? 'максимум' : civ.nextResearchTarget.floor()}'),
          _line('Технологии', '${civ.technologyLevel} / 6'),
          _line('Эпоха', civ.currentEra),
          LinearProgressIndicator(value: civ.researchProgress),
        ],
      'Здоровье' => <Widget>[
          _line('Среднее здоровье', '$averageHealth%'),
          _line('Заболевшие', '${civ.sickCount}'),
          _line('Вспышки · выздоровления · лечение',
              '${civ.outbreaks} · ${civ.recovered} · ${civ.treated}'),
          _line('Больницы и медпункты',
              '${civ.civicBuildings.where((b) => b == 'Больница' || b == 'Медпункт').length}'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Профилактика эпидемий'),
            value: civ.preventionEnabled,
            onChanged: (value) => setState(() {
              civ.preventionEnabled = value;
              widget.game.refreshFromMap();
            }),
          ),
        ],
      'Безопасность' => <Widget>[
          _line('Преступления', '${civ.crimes}'),
          _line('Раскрыто', '${civ.crimesResolved}'),
          _line('Пожары', '${civ.fireIncidents}'),
          _line('Предотвращено возгораний', '${civ.firesPrevented}'),
          _line(
              'Полиция',
              civ.civicBuildings.contains('Полицейский участок')
                  ? 'участок открыт'
                  : 'нет участка'),
          _line(
              'Пожарная часть',
              civ.civicBuildings.contains('Пожарная часть')
                  ? 'служба работает'
                  : 'нет службы'),
        ],
      'Культура' => <Widget>[
          _line('Культурный уровень', '${civ.cultureLevel} / 10'),
          _line('Культурные очки', '${civ.culturePoints.floor()}'),
          _line('Традиция', civ.tradition),
          _line('Единство', civ.dominantCulture),
          _line(
              'Следующий праздник',
              civ.holidayForecast(map.climate.seasonIndex,
                  map.climate.seasonTimer, map.climate.worldYear)),
          _line('Весна', 'Праздник весны'),
          _line('Лето', 'День города'),
          _line('Осень', 'Праздник урожая'),
          _line('Зима', 'Новый год'),
          const Text(
              'Праздники отмечаются в конце сезона. Город тратит монеты, если их хватает; при нехватке средств жители празднуют скромно.'),
          _line('Памятники · праздники', '${civ.monuments} · ${civ.festivals}'),
          _line('Наследие', civ.heritage.floor().toString()),
          _action(
              civ.festivalCooldown > 0
                  ? 'Праздник через ${civ.festivalCooldown.ceil()} с'
                  : 'Провести городской праздник',
              () => _act(() =>
                  civ.holdFestival(economy, people) ?? 'Праздник проведён')),
        ],
      _ => <Widget>[
          _line('Население', '${people.length} / 100 жителей'),
          _line('Уровень технологий', '${civ.technologyLevel} / 6'),
          _line('Эпоха', civ.currentEra),
          _line('Городские учреждения', '${civ.civicBuildings.length}'),
          _line('Союзы', '${civ.alliances}'),
          for (final milestone in [10, 20, 30, 50, 75, 100])
            _line(
                'Население $milestone',
                people.length >= milestone
                    ? 'достигнуто'
                    : '${people.length} / $milestone'),
          _line('Военные победы', '${civ.victories}'),
          _line('Городские праздники', '${civ.festivals}'),
        ],
    };

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              ...body,
              if (message != null) ...[
                const SizedBox(height: 10),
                Text(message!,
                    style: const TextStyle(color: Color(0xffffd05c))),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'))
      ],
    );
  }
}

class _LeftDashboard extends StatelessWidget {
  const _LeftDashboard({required this.game});
  final SettlementGame game;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
          child: Column(children: [
        ValueListenableBuilder<ResidentMetrics>(
            valueListenable: game.residents,
            builder: (context, r, _) => _InfoCard(
                    title: 'ЖИТЕЛИ ГОРОДА',
                    icon: Icons.people_alt,
                    rows: [
                      'Население       ${r.population}',
                      'Дети                   ${r.children}',
                      'Взрослые              ${r.adults}',
                      'Старейшины           ${r.elders}',
                      'Семьи                  ${r.couples}',
                      'Поколения         ${r.generations}'
                    ])),
        const SizedBox(height: 8),
        ValueListenableBuilder<EconomyMetrics>(
            valueListenable: game.economy,
            builder: (context, e, _) =>
                _InfoCard(title: 'ЭКОНОМИКА', icon: Icons.paid, rows: [
                  'Казна                 ${e.treasury.toStringAsFixed(0)}',
                  'Еда                     ${e.food.toStringAsFixed(1)}',
                  'Материалы       ${e.materials.toStringAsFixed(1)}',
                  'Товары                 ${e.goods.toStringAsFixed(1)}',
                  'Налог                   ${(e.taxRate * 100).toStringAsFixed(0)}%'
                ])),
        const SizedBox(height: 8),
        ValueListenableBuilder<WorldState>(
            valueListenable: game.worldState,
            builder: (context, w, _) {
              final map = game.isLoaded ? game.map : null;
              final greenCells =
                  map?._districtOverrides.values.where((d) => d == 3).length ??
                      0;
              final parks =
                  map?._buildings.where((b) => b.kind == 4).length ?? 0;
              return _InfoCard(
                  title: 'ПРИРОДА И ЭКОЛОГИЯ',
                  icon: Icons.forest,
                  rows: [
                    'Лес                   ${w.nature['forest']!.toStringAsFixed(0)}%',
                    'Животные           ${w.nature['wildlife']!.toStringAsFixed(0)}%',
                    'Плодородие        ${w.nature['soil']!.toStringAsFixed(0)}%',
                    'Загрязнение       ${w.nature['pollution']!.toStringAsFixed(0)}%',
                    'Фильтры заводов  ${map?.filtersInstalled == true ? 'установлены' : 'нет'}',
                    'Зелёные зоны    $greenCells клеток · $parks парков',
                    'Погода               ${w.weather}'
                  ]);
            }),
      ]));
}

class _DistrictPanel extends StatelessWidget {
  const _DistrictPanel({required this.game});
  final SettlementGame game;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<int>>(
      valueListenable: game.districtShares,
      builder: (context, shares, _) {
        final map = game.isLoaded ? game.map : null;
        return _GlassPanel(
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Row(children: [
            Icon(Icons.map, color: Color(0xffffcb56), size: 18),
            SizedBox(width: 6),
            Text('РАЙОНЫ ГОРОДА',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800))
          ]),
          const SizedBox(height: 9),
          Text(
              'Размечено ${map?.zoningCoverage.toStringAsFixed(0) ?? '0'}% территории · дороги можно строить везде',
              style: const TextStyle(fontSize: 9, color: Colors.white70)),
          const SizedBox(height: 6),
          for (final item in [
            (Color(0xff2196f3), 'Жилой · ${shares[0]}%'),
            (Color(0xffffc107), 'Торговый · ${shares[1]}%'),
            (Color(0xffff8f00), 'Производство · ${shares[2]}%'),
            (Color(0xff4caf50), 'Зелёный · ${shares[3]}%')
          ])
            Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(children: [
                  Container(
                      width: 10,
                      height: 10,
                      decoration: BoxDecoration(
                          color: item.$1,
                          borderRadius: BorderRadius.circular(3))),
                  const SizedBox(width: 6),
                  Expanded(
                      child:
                          Text(item.$2, style: const TextStyle(fontSize: 10))),
                ])),
          Container(
              margin: const EdgeInsets.only(top: 3),
              alignment: Alignment.centerLeft,
              child: const Text(
                  'Карта: один палец — двигать · два — поворот и масштаб · кнопка рамки — весь город',
                  style: TextStyle(fontSize: 9, color: Colors.white70))),
          Container(
              height: 98,
              decoration: BoxDecoration(
                  color: const Color(0xff264d40),
                  borderRadius: BorderRadius.circular(9)),
              child: map == null
                  ? const SizedBox.expand()
                  : LayoutBuilder(builder: (context, constraints) {
                      final miniSize =
                          Size(constraints.maxWidth, constraints.maxHeight);
                      return GestureDetector(
                        onTapDown: (details) => game.focusMapOverview(
                            details.localPosition, miniSize),
                        onPanUpdate: (details) => game.focusMapOverview(
                            details.localPosition, miniSize),
                        child: CustomPaint(
                          painter: _MiniMapPainter(game: game),
                          child: const SizedBox.expand(),
                        ),
                      );
                    })),
        ]));
      });
}

class _CameraControls extends StatelessWidget {
  const _CameraControls({required this.game});
  final SettlementGame game;

  @override
  Widget build(BuildContext context) => _GlassPanel(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 3),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Увеличить карту',
            onPressed: () => game.zoom(1.2),
            icon: const Icon(Icons.add, size: 20),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Уменьшить карту',
            onPressed: () => game.zoom(1 / 1.2),
            icon: const Icon(Icons.remove, size: 20),
          ),
          ValueListenableBuilder<bool>(
            valueListenable: game.threeDPreview,
            builder: (context, revision, child) {
              final enabled = revision;
              return IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: enabled
                    ? 'Вернуться к обычной карте'
                    : 'Включить объёмный 3D-прототип',
                onPressed: game.isLoaded ? game.toggle3DPreview : null,
                color: enabled ? const Color(0xffffd259) : null,
                icon: const Icon(Icons.view_in_ar, size: 19),
              );
            },
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Повернуть карту влево',
            onPressed: () => game.rotateView(-math.pi / 4),
            icon: const Icon(Icons.rotate_left, size: 19),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Повернуть карту вправо',
            onPressed: () => game.rotateView(math.pi / 4),
            icon: const Icon(Icons.rotate_right, size: 19),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Показать весь город сверху',
            onPressed: game.resetCamera,
            icon: const Icon(Icons.center_focus_strong, size: 17),
          ),
        ]),
      );
}

class _MiniMapPainter extends CustomPainter {
  const _MiniMapPainter({required this.game});
  final SettlementGame game;

  @override
  void paint(Canvas canvas, Size size) {
    final map = game.map;
    final bounds = map.overviewBounds;
    final area = Rect.fromLTWH(2, 2, size.width - 4, size.height - 4);
    Offset project(IsometricPoint point) => Offset(
          area.left + (point.x - bounds.left) / bounds.width * area.width,
          area.top + (point.y - bounds.top) / bounds.height * area.height,
        );
    canvas.save();
    canvas.clipRRect(RRect.fromRectAndRadius(area, const Radius.circular(7)));
    canvas.drawRect(area, Paint()..color = const Color(0xff315c48));
    const zoneColors = [
      Color(0x6674c7ff),
      Color(0x66ffc107),
      Color(0x66ff8f00),
      Color(0x664caf50),
    ];
    for (final entry in map._districtOverrides.entries) {
      final point = project(map.overviewPoint(entry.key % SettlementMap.columns,
          entry.key ~/ SettlementMap.columns));
      final rect = Rect.fromCenter(center: point, width: 6, height: 4);
      canvas.drawRect(rect, Paint()..color = zoneColors[entry.value]);
    }
    final roadPaint = Paint()
      ..color = const Color(0xffa9a99c)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    for (final row in [8, 13, 18]) {
      canvas.drawLine(
          project(map.overviewPoint(1, row)),
          project(map.overviewPoint(SettlementMap.columns - 2, row)),
          roadPaint);
    }
    for (final column in [7, 13, 19]) {
      canvas.drawLine(
          project(map.overviewPoint(column, 1)),
          project(map.overviewPoint(column, SettlementMap.rows - 2)),
          roadPaint);
    }
    for (final building in map._buildings) {
      final p = project(map.overviewPoint(building.column, building.row));
      final color = building.name == 'Завод' || building.name == 'Каменоломня'
          ? const Color(0xffff8b62)
          : building.kind == 0
              ? const Color(0xff90c7ed)
              : const Color(0xffffd36b);
      canvas.drawCircle(
          p, building.kind == 0 ? 2.2 : 2.8, Paint()..color = color);
    }
    final view = game.camera.viewfinder;
    final center = view.position;
    final halfWidth = game.size.x / view.zoom / 2;
    final halfHeight = game.size.y / view.zoom / 2;
    late final List<Offset> corners;
    if (map.use3DPreview) {
      final projection = Camera3DProjection(game.camera3D);
      final isoOrigin =
          map.cellCenter(SettlementMap.columns ~/ 2, SettlementMap.rows ~/ 2);
      corners = [
        (-halfWidth, -halfHeight),
        (halfWidth, -halfHeight),
        (halfWidth, halfHeight),
        (-halfWidth, halfHeight),
      ].map((corner) {
        final grid = projection.unprojectGround(
          center.x + corner.$1,
          center.y + corner.$2,
          centerColumn: (SettlementMap.columns ~/ 2).toDouble(),
          centerRow: (SettlementMap.rows ~/ 2).toDouble(),
        );
        return project(IsometricPoint(
          (grid.column - grid.row) * SettlementMap.tileW / 2 - isoOrigin.x,
          (grid.column + grid.row) * SettlementMap.tileH / 2 - isoOrigin.y,
        ));
      }).toList(growable: false);
    } else {
      final cosine = math.cos(view.angle);
      final sine = math.sin(view.angle);
      corners = [
        (-halfWidth, -halfHeight),
        (halfWidth, -halfHeight),
        (halfWidth, halfHeight),
        (-halfWidth, halfHeight),
      ].map((corner) {
        final x = cosine * corner.$1 + sine * corner.$2;
        final y = -sine * corner.$1 + cosine * corner.$2;
        return project(IsometricPoint(center.x + x, center.y + y));
      }).toList(growable: false);
    }
    final viewport = Path()..moveTo(corners.first.dx, corners.first.dy);
    for (final corner in corners.skip(1)) {
      viewport.lineTo(corner.dx, corner.dy);
    }
    viewport.close();
    canvas.drawPath(
        viewport,
        Paint()
          ..color = const Color(0xffefffd3)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _MiniMapPainter oldDelegate) => true;
}

class _EventsPanel extends StatelessWidget {
  const _EventsPanel({required this.events});
  final ValueListenable<List<String>> events;
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<String>>(
        valueListenable: events,
        builder: (context, items, _) => _GlassPanel(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Row(children: [
                Icon(Icons.notifications_active,
                    color: Color(0xffffd05c), size: 17),
                SizedBox(width: 6),
                Text('СОБЫТИЯ И УВЕДОМЛЕНИЯ',
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800))
              ]),
              const SizedBox(height: 7),
              if (items.isEmpty)
                const Text('🌱  Поселение развивается',
                    style: TextStyle(fontSize: 10))
              else
                for (final event in items.take(3))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(event,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 10)),
                  ),
            ],
          ),
        ),
      );
}

class _TimeControls extends StatelessWidget {
  const _TimeControls({required this.game});
  final SettlementGame game;
  @override
  Widget build(BuildContext context) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        ValueListenableBuilder<bool>(
          valueListenable: game.pauseState,
          builder: (context, paused, _) => IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: paused ? 'Продолжить' : 'Пауза',
            onPressed: game.togglePause,
            icon: Icon(paused ? Icons.play_arrow : Icons.pause,
                size: 20, color: const Color(0xffffd05c)),
          ),
        ),
        ValueListenableBuilder<int>(
          valueListenable: game.speedIndex,
          builder: (context, index, _) => TextButton(
            style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 5),
                minimumSize: Size.zero),
            onPressed: game.cycleSpeed,
            child: Text('×${SettlementGame.speeds[index].toInt()}',
                style: const TextStyle(color: Colors.white, fontSize: 11)),
          ),
        ),
      ]);
}

class _TechnologyPanel extends StatelessWidget {
  const _TechnologyPanel({required this.civilization});
  final ValueListenable<CivilizationSimulation> civilization;
  @override
  Widget build(BuildContext context) => SizedBox(
      width: 218,
      child: ValueListenableBuilder<CivilizationSimulation>(
          valueListenable: civilization,
          builder: (context, state, _) => _GlassPanel(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    const Row(children: [
                      Icon(Icons.science, color: Color(0xff6ed6ff), size: 18),
                      SizedBox(width: 6),
                      Text('ТЕХНОЛОГИИ',
                          style: TextStyle(
                              fontSize: 10, fontWeight: FontWeight.w800))
                    ]),
                    const SizedBox(height: 8),
                    Text(
                        'Уровень: ${state.technologyLevel} из 6 · ${state.currentEra}',
                        style: const TextStyle(fontSize: 10)),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                        value: state.researchProgress,
                        minHeight: 6,
                        color: Color(0xff4ade80),
                        backgroundColor: Colors.white24),
                    const SizedBox(height: 7),
                    Text(
                        state.technologyLevel >= 6
                            ? 'Максимальный уровень технологий'
                            : 'Наука: ${state.researchPoints.floor()} / ${state.nextResearchTarget.floor()}',
                        style: const TextStyle(fontSize: 10)),
                  ]))));
}

class _CompactStats extends StatelessWidget {
  const _CompactStats({required this.game});
  final SettlementGame game;
  @override
  Widget build(BuildContext context) => Tooltip(
      message: 'Жители · Еда · Стройматериалы · Казна',
      child: _GlassPanel(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          child: Row(children: [
            ValueListenableBuilder<ResidentMetrics>(
                valueListenable: game.residents,
                builder: (context, r, _) => Text('👥 ${r.population}',
                    style: const TextStyle(
                        fontSize: 11, fontWeight: FontWeight.bold))),
            const SizedBox(width: 10),
            ValueListenableBuilder<EconomyMetrics>(
                valueListenable: game.economy,
                builder: (context, e, _) => Text(
                    '🌾 ${e.food.toStringAsFixed(0)}   🪵 ${e.materials.toStringAsFixed(0)}   🪙 ${e.treasury.toStringAsFixed(0)}',
                    style: const TextStyle(
                        fontSize: 10, fontWeight: FontWeight.bold))),
          ])));
}

class _PlacementPanel extends StatelessWidget {
  const _PlacementPanel(
      {required this.message,
      this.hint,
      required this.canConfirm,
      required this.onConfirm,
      required this.onCancel,
      this.onSuggest});
  final String message;
  final String? hint;
  final bool canConfirm;
  final VoidCallback onConfirm, onCancel;
  final VoidCallback? onSuggest;

  @override
  Widget build(BuildContext context) => _GlassPanel(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(message,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12)),
          if (hint != null)
            Text(hint!,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.white70)),
          Wrap(alignment: WrapAlignment.end, spacing: 6, children: [
            if (onSuggest != null)
              TextButton(
                  onPressed: onSuggest, child: const Text('Показать место')),
            TextButton(onPressed: onCancel, child: const Text('Отмена')),
            FilledButton(
                onPressed: canConfirm ? onConfirm : null,
                child: const Text('Подтвердить')),
          ]),
        ]),
      );
}

class _BuildBar extends StatelessWidget {
  const _BuildBar(
      {required this.compact,
      required this.selected,
      required this.onSelect,
      required this.canUse,
      required this.inspecting,
      required this.onInspect,
      this.buildingName});
  final bool compact;
  final bool inspecting;
  final VoidCallback onInspect;
  final int selected;
  final String? buildingName;
  final ValueChanged<int> onSelect;
  final bool Function(int) canUse;
  static const items = [
    (Icons.home_work, 'Жилые дома'),
    (Icons.agriculture, 'Фермы'),
    (Icons.storefront, 'Торговля'),
    (Icons.add_road, 'Инфраструктура'),
    (Icons.park, 'Парки и отдых'),
    (Icons.shield, 'Службы'),
    (Icons.account_balance, 'Уникальные здания'),
    (Icons.alt_route, 'Дороги'),
    (Icons.set_meal, 'Рыболовство'),
    (Icons.pets, 'Скот'),
    (Icons.warehouse, 'Склады'),
    (Icons.directions_bus, 'Остановки'),
  ];
  static const _costs = SettlementMap.buildingCosts;
  static const _hints = [
    'Жильё для новых семей.',
    'Производит еду для жителей.',
    'Поддерживает торговлю и доход города.',
    'Постройка городской инфраструктуры.',
    'Место отдыха и городской культуры.',
    'Городская служба для жителей.',
    'Памятник, университет или каменоломня для добычи стройматериалов.',
    'Дороги соединяют здания и транспорт.',
    'Добывает рыбу.',
    'Добывает мясо.',
    'Увеличивает место для запасов.',
    'Остановка работает у дороги.',
  ];

  String get selectedTitle => selected >= 12
      ? const [
          'Луг',
          'Лес',
          'Вода',
          'Холм',
          'Исходный ландшафт',
          'Русло реки',
          'Низкая высота',
          'Средняя высота',
          'Высокая высота',
          'Жилой район',
          'Торговый район',
          'Производственный район',
          'Зелёная зона'
        ][selected - 12]
      : buildingName ?? items[selected].$2;

  String get selectedHint => selected >= 12
      ? selected >= 21
          ? 'Разметьте район кистью: строительство доступно только на зонированных клетках.'
          : 'Редактор карты: выберите кисть для рисования. В режиме обзора перетаскивайте одним пальцем, двумя пальцами двигайте, приближайте и поворачивайте.'
      : buildingName == 'Каменоломня'
          ? '${_costs[selected]} мат. · Только производство, от жилья — 5 клеток.'
          : buildingName == 'Завод'
              ? '${_costs[selected]} мат. · Только промзона; шум и выбросы. Зелёная полоса смягчает воздействие.'
              : '${_costs[selected]} мат. · ${_hints[selected]} Нажмите пустую клетку.';

  @override
  Widget build(BuildContext context) => _GlassPanel(
        padding: EdgeInsets.all(compact ? 5 : 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (compact)
            Row(children: [
              IconButton(
                  tooltip: 'Осмотр',
                  onPressed: onInspect,
                  color: inspecting ? const Color(0xffffd05c) : Colors.white,
                  icon: const Icon(Icons.touch_app)),
              Expanded(
                child: PopupMenuButton<int>(
                  tooltip: 'Выбрать здание',
                  onSelected: onSelect,
                  itemBuilder: (context) => [
                    for (var i = 0; i < items.length; i++)
                      PopupMenuItem(
                          value: i,
                          enabled: canUse(i),
                          child: ListTile(
                            leading: Icon(items[i].$1),
                            title: Text(items[i].$2),
                            subtitle: Text(canUse(i)
                                ? '${_costs[i]} мат. · ${_hints[i]}'
                                : 'Откроется по ходу обучения'),
                          )),
                  ],
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Row(children: [
                      Icon(selected >= 12 ? Icons.layers : items[selected].$1,
                          color: const Color(0xffffd05c)),
                      const SizedBox(width: 8),
                      Expanded(
                          child: Text('Выбрать здание · $selectedTitle',
                              overflow: TextOverflow.ellipsis)),
                      const Icon(Icons.arrow_drop_up),
                    ]),
                  ),
                ),
              ),
              _terrainMenu(context),
            ])
          else ...[
            if (compact)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 5),
                child: Row(children: [
                  Icon(selected >= 12 ? Icons.layers : items[selected].$1,
                      size: 15, color: const Color(0xffffd05c)),
                  const SizedBox(width: 5),
                  Text(selectedTitle,
                      style: const TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(selectedHint,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 9, color: Colors.white70)),
                  ),
                ]),
              ),
            Row(children: [
              IconButton(
                  tooltip: 'Осмотр',
                  onPressed: onInspect,
                  color: inspecting ? const Color(0xffffd05c) : Colors.white,
                  icon: const Icon(Icons.touch_app)),
              if (!compact)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text('СТРОИТЕЛЬСТВО',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 10,
                        color: Color(0xffffd05c),
                      )),
                ),
              for (var i = 0; i < items.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    child: Material(
                      color: selected == i
                          ? const Color(0xff245a70)
                          : const Color(0xff172c34),
                      borderRadius: BorderRadius.circular(10),
                      child: InkWell(
                        mouseCursor: SystemMouseCursors.click,
                        borderRadius: BorderRadius.circular(10),
                        onTap: canUse(i) ? () => onSelect(i) : null,
                        child: Tooltip(
                          message:
                              '${items[i].$2} · ${_costs[i]} строймат. ${_hints[i]}',
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                                vertical: compact ? 8 : 10),
                            child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(items[i].$1,
                                      color: selected == i
                                          ? const Color(0xffffd05c)
                                          : canUse(i)
                                              ? Colors.white
                                              : Colors.white30,
                                      size: compact ? 17 : 22),
                                  if (!compact) ...[
                                    const SizedBox(height: 3),
                                    Text(items[i].$2,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 9)),
                                  ],
                                ]),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              const SizedBox(width: 4),
              PopupMenuButton<int>(
                tooltip: 'Редактор карты',
                enabled: canUse(12),
                icon: Icon(Icons.layers,
                    color:
                        selected >= 12 ? const Color(0xffffd05c) : Colors.white,
                    size: 25),
                onSelected: (terrain) => onSelect(12 + terrain),
                itemBuilder: (context) => const [
                  PopupMenuItem(value: 0, child: Text('🌱 Луг')),
                  PopupMenuItem(value: 1, child: Text('🌲 Лес')),
                  PopupMenuItem(value: 2, child: Text('🌊 Вода')),
                  PopupMenuItem(value: 3, child: Text('⛰️ Холм')),
                  PopupMenuItem(value: 4, child: Text('↩️ Исходный ландшафт')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 5, child: Text('〰️ Русло реки')),
                  PopupMenuItem(value: 6, child: Text('▱ Высота: низкая')),
                  PopupMenuItem(value: 7, child: Text('▰ Высота: средняя')),
                  PopupMenuItem(value: 8, child: Text('▲ Высота: высокая')),
                  PopupMenuDivider(),
                  PopupMenuItem(value: 9, child: Text('🔵 Жилой район')),
                  PopupMenuItem(value: 10, child: Text('🟠 Торговый район')),
                  PopupMenuItem(
                      value: 11, child: Text('🟠 Производственный район')),
                  PopupMenuItem(value: 12, child: Text('🟢 Зелёная зона')),
                ],
              ),
            ]),
          ],
        ]),
      );

  Widget _terrainMenu(BuildContext context) => PopupMenuButton<int>(
        tooltip: 'Редактор карты',
        enabled: canUse(12),
        icon: const Icon(Icons.layers),
        onSelected: (terrain) => onSelect(12 + terrain),
        itemBuilder: (context) => [
          for (final (index, name) in const [
            'Луг',
            'Лес',
            'Вода',
            'Холм',
            'Исходный ландшафт',
            'Русло реки',
            'Низкая высота',
            'Средняя высота',
            'Высокая высота',
            'Жилой район',
            'Торговый район',
            'Производственный район',
            'Зелёная зона',
          ].indexed)
            PopupMenuItem(value: index, child: Text(name)),
        ],
      );
}

class _InfoCard extends StatelessWidget {
  const _InfoCard(
      {required this.title, required this.icon, required this.rows});
  final String title;
  final IconData icon;
  final List<String> rows;
  @override
  Widget build(BuildContext context) => _GlassPanel(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: const Color(0xffffcd55), size: 17),
          const SizedBox(width: 6),
          Text(title,
              style: const TextStyle(
                  fontWeight: FontWeight.w800, fontSize: 10, letterSpacing: .4))
        ]),
        const Divider(height: 14, color: Colors.white24),
        for (final row in rows)
          Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(row, style: const TextStyle(fontSize: 10))),
      ]));
}

class _GlassPanel extends StatelessWidget {
  const _GlassPanel(
      {required this.child, this.padding = const EdgeInsets.all(11)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Container(
      padding: padding,
      decoration: BoxDecoration(
          color: const Color(0xe9152428),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xff66848a)),
          boxShadow: const [
            BoxShadow(
                color: Colors.black38, blurRadius: 12, offset: Offset(0, 4))
          ]),
      child: child);
}

class _WorldMapPainter extends CustomPainter {
  const _WorldMapPainter({required this.cities});
  final List<WorldSettlementState> cities;

  @override
  void paint(Canvas canvas, Size size) {
    final bounds = Offset.zero & size;
    final clip = RRect.fromRectAndRadius(bounds, const Radius.circular(12));
    canvas.save();
    canvas.clipRRect(clip);
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0xff729e6c), Color(0xff365c4e)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ).createShader(bounds),
    );
    for (var i = 0; i < 22; i++) {
      final x = ((i * 73 + 19) % 101) / 100 * size.width;
      final y = ((i * 47 + 13) % 97) / 100 * size.height;
      canvas.drawOval(
        Rect.fromCenter(
            center: Offset(x, y), width: 9 + i % 5 * 5, height: 5 + i % 4 * 3),
        Paint()
          ..color =
              i.isEven ? const Color(0x2234442b) : const Color(0x22e2cf8a),
      );
    }
    final river = Path()
      ..moveTo(size.width * .02, size.height * .12)
      ..cubicTo(size.width * .3, size.height * .24, size.width * .27,
          size.height * .67, size.width * .56, size.height * .48)
      ..cubicTo(size.width * .76, size.height * .34, size.width * .78,
          size.height * .8, size.width * 1.03, size.height * .9);
    canvas.drawPath(
      river,
      Paint()
        ..color = const Color(0xff428fb4)
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(12, size.width * .045)
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawPath(
      river,
      Paint()
        ..color = const Color(0x779bd5df)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final openCities = cities.where((city) => city.unlocked).toList();
    final road = Paint()
      ..color = const Color(0xffd7c394)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i < openCities.length; i++) {
      final a = Offset(
          openCities[i - 1].x * size.width, openCities[i - 1].y * size.height);
      final b =
          Offset(openCities[i].x * size.width, openCities[i].y * size.height);
      canvas.drawLine(a, b, road);
      canvas.drawLine(
          a,
          b,
          Paint()
            ..color = const Color(0x99fff0cb)
            ..strokeWidth = .7);
    }
    for (final city in cities) {
      final center = Offset(city.x * size.width, city.y * size.height);
      if (!city.unlocked) {
        final outline = Paint()
          ..color = const Color(0x99f2e9c8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4;
        for (var segment = 0; segment < 8; segment++) {
          canvas.drawArc(Rect.fromCircle(center: center, radius: 8),
              segment * math.pi / 4, math.pi / 8, false, outline);
        }
        continue;
      }
      final capital = city.isCapital;
      final radius = capital ? 11.0 : 8.0;
      canvas.drawCircle(center + const Offset(0, 2), radius + 2,
          Paint()..color = const Color(0x660f2119));
      canvas.drawCircle(
          center,
          radius,
          Paint()
            ..color =
                capital ? const Color(0xffffd05c) : const Color(0xffe9ead4));
      canvas.drawCircle(
          center,
          radius,
          Paint()
            ..color = const Color(0xff394c3e)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4);
      canvas.drawRect(
          Rect.fromCenter(
              center: center.translate(-2, -1), width: 4, height: 6),
          Paint()..color = const Color(0xff557c68));
      canvas.drawRect(
          Rect.fromCenter(center: center.translate(3, -2), width: 4, height: 8),
          Paint()..color = const Color(0xff8aa181));
      final label = TextPainter(
        text: TextSpan(
          text: city.name,
          style: const TextStyle(
              color: Colors.white,
              fontSize: 8,
              fontWeight: FontWeight.w700,
              shadows: [Shadow(color: Colors.black, blurRadius: 2)]),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
        ellipsis: '…',
      )..layout(maxWidth: 100);
      label.paint(canvas, Offset(center.dx - label.width / 2, center.dy + 10));
      final population = TextPainter(
        text: TextSpan(
          text: '👥 ${city.population}',
          style: const TextStyle(color: Color(0xfff7e9bd), fontSize: 7),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      population.paint(
          canvas, Offset(center.dx - population.width / 2, center.dy + 20));
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _WorldMapPainter oldDelegate) => true;
}

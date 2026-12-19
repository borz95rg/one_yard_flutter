import 'dart:async';

import 'package:audioplayers/audioplayers.dart';

/// Separate players keep the environment and short feedback independent.
class GameAudio {
  double effectsVolume = .55;
  double ambienceVolume = .35;
  AudioPlayer? _effects, _ambience;
  bool _started = false, _foreground = true, _disposed = false;
  Future<void> _queue = Future.value();

  void _enqueue(Future<void> Function() action) {
    _queue = _queue.then((_) async {
      if (!_disposed) await action();
    }).catchError((Object _) {
      // Sound is optional on devices without an available audio output.
    });
  }

  void _startAmbience() {
    _enqueue(() async {
      if (!_foreground || ambienceVolume <= 0) return;
      _ambience ??= AudioPlayer();
      await _ambience!.setReleaseMode(ReleaseMode.loop);
      await _ambience!.play(AssetSource('audio/nature.wav'),
          volume: ambienceVolume * ambienceVolume);
    });
  }

  void play(String cue) {
    if (_disposed || !_foreground) return;
    if (!_started) {
      _started = true;
      _startAmbience();
    }
    _enqueue(() async {
      if (!_foreground || effectsVolume <= 0) return;
      _effects ??= AudioPlayer();
      await _effects!.stop();
      await _effects!.play(AssetSource('audio/$cue.wav'),
          volume: effectsVolume * effectsVolume);
    });
  }

  void setVolumes(double effects, double ambience) {
    final wasSilent = ambienceVolume <= 0;
    effectsVolume = effects.clamp(0, 1).toDouble();
    ambienceVolume = ambience.clamp(0, 1).toDouble();
    if (!_started) return;
    if (wasSilent && ambienceVolume > 0 && _foreground) {
      _startAmbience();
    } else {
      _enqueue(() async {
        await _ambience?.setVolume(ambienceVolume * ambienceVolume);
      });
    }
  }

  void setForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
    if (!_started) return;
    _enqueue(() async {
      if (foreground) {
        if (ambienceVolume > 0) await _ambience?.resume();
      } else {
        await _ambience?.pause();
        await _effects?.stop();
      }
    });
  }

  Map<String, double> toJson() =>
      {'effects': effectsVolume, 'ambience': ambienceVolume};

  void restore(Object? data) {
    if (data is! Map) return;
    final effects = data['effects'], ambience = data['ambience'];
    setVolumes(
        effects is num && effects.isFinite ? effects.toDouble() : effectsVolume,
        ambience is num && ambience.isFinite
            ? ambience.toDouble()
            : ambienceVolume);
  }

  void dispose() {
    _disposed = true;
    unawaited(_queue.then((_) async {
      await _effects?.dispose();
      await _ambience?.dispose();
    }).catchError((Object _) {}));
  }
}

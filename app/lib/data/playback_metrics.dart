import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'app_diagnostics.dart';

enum PlaybackEntry { open, switchEpisode, retry }

class PlaybackMetrics {
  PlaybackMetrics._(this._diagnostics, this._entry);

  static const _debug = bool.fromEnvironment('BAHA_DIAGNOSTICS');
  static const _channel = MethodChannel(
    'app.bahaplus.mobile/playback_download',
  );
  static int _sequence = 0;
  final int _session = ++_sequence;
  final AppDiagnostics _diagnostics;
  final PlaybackEntry _entry;
  final _clock = Stopwatch()..start();
  final _activated = Completer<void>();
  int? _contentAt;
  int _observation = 0;
  bool _frameRecorded = false, _closed = false;

  static PlaybackMetrics? start(
    AppDiagnostics diagnostics,
    PlaybackEntry entry,
  ) {
    if (!_debug && !diagnostics.enabled) return null;
    return PlaybackMetrics._(diagnostics, entry)..mark('request');
  }

  int get elapsedMs => _clock.elapsedMilliseconds;
  bool get needsFrame =>
      !_closed && !_frameRecorded && (_debug || _diagnostics.enabled);

  void mark(String stage, [Map<String, Object?> details = const {}]) {
    if ((_closed && stage != 'cache') || (!_debug && !_diagnostics.enabled)) {
      return;
    }
    final elapsed = elapsedMs;
    if (stage == 'content') _contentAt = elapsed;
    final data = {
      'session': _session,
      'entry': _entry.name,
      'stage': stage,
      'elapsedMs': elapsed,
      if (_contentAt != null) 'contentMs': elapsed - _contentAt!,
      ...details,
    };
    _diagnostics.record('player.timing', data);
    if (_debug) debugPrint('[BAHA_TIMING] $data');
  }

  void activated({required bool ad, required bool paused}) {
    mark('activated', {'ad': ad, 'paused': paused});
    if (!ad && !_activated.isCompleted) _activated.complete();
  }

  Future<void> observeFrame(String source, bool Function() isCurrent) async {
    if (!needsFrame || !isCurrent()) return;
    final observation = ++_observation;
    bool observing() =>
        observation == _observation && needsFrame && isCurrent();
    if (!_activated.isCompleted) await _activated.future;
    final deadline = elapsedMs + 5000;
    while (observing()) {
      bool? ready;
      try {
        ready = await _channel
            .invokeMethod<bool>('frameReady', {'source': source})
            .timeout(const Duration(seconds: 1), onTimeout: () => null);
      } on PlatformException {
        ready = null;
      } on MissingPluginException {
        ready = null;
      }
      if (!observing()) return;
      if (ready != false || elapsedMs >= deadline) {
        _frameRecorded = true;
        mark(ready == true ? 'firstFrame' : 'frameUnavailable');
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
  }

  void close() {
    _closed = true;
    if (!_activated.isCompleted) _activated.complete();
  }
}

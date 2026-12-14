import 'dart:async';
import 'dart:math';

import '../core/playback_state.dart';
import 'dlna_renderer.dart';
import 'native_hls_cache.dart';
import 'native_playback.dart';

enum DlnaIssue { connection, disconnected, command }

/// Owns one receiver and its temporary, per-episode HLS endpoint.
class DlnaCast {
  DlnaCast({
    required this.device,
    required NativePlayback player,
    required this.onState,
    required this.onEnd,
    required this.onIssue,
  }) : _relay = NativeHlsCache(
         headers: player.mediaHeaders,
         receiver: (local: device.localAddress, peer: device.address),
         maxBytes: 0,
       ),
       _source = player.source,
       _duration = player.state.duration,
       _position = player.state.position,
       wasPlaying = !player.state.paused,
       _quality = player.state.quality;

  final DlnaRenderer device;
  final bool wasPlaying;
  final NativeHlsCache _relay;
  final NativePlaybackSource _source;
  final void Function(PlaybackState) onState;
  final void Function(DlnaIssue?) onEnd;
  final void Function(DlnaIssue) onIssue;
  final double _duration;
  final int _quality;
  double _position;
  bool _paused = true, _ready = false, _ownsMedia = false;
  int _misses = 0;
  Stopwatch? _transition;
  Timer? _poll;
  Future<void> _pending = Future.value();
  Future<void>? _closing;
  bool get closing => _closing != null;
  bool get ready => _ready;

  void _publish({bool buffering = false, bool ended = false}) {
    if (closing) return;
    onState(
      PlaybackState(
        phase: PlaybackPhase.content,
        surfaceReady: _ready,
        castDevice: device.name,
        duration: _duration,
        position: _position,
        paused: _paused,
        buffering: buffering,
        ended: ended,
      ),
    );
  }

  Future<void> start(String title) {
    _publish(buffering: true);
    return _pending = _connect(title);
  }

  Future<void> _connect(String title) async {
    try {
      _source.seededPlaylists.forEach(_relay.seedPlaylist);
      await _relay.start();
      if (closing) return;
      final uri = _relay.playlist(_source.variants[_quality] ?? _source.master);
      await device.setMedia(uri, title, _duration);
      _ownsMedia = true;
      if (closing) return;
      await device.play();
      // Some renderers acknowledge Play before they have even opened the URL.
      final elapsed = Stopwatch()..start();
      while (!closing) {
        final status = await device.transportState();
        if (_relay.servedPlaylist && status == 'PLAYING') break;
        if (elapsed.elapsed > const Duration(seconds: 12)) {
          throw TimeoutException('DLNA playback did not start');
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (closing) return;
      if (_position >= 1) {
        try {
          await device.seek(_position);
        } catch (_) {
          // Some TVs support HLS playback but reject REL_TIME on this format.
          if (closing) return;
          _position = 0;
          onIssue(DlnaIssue.command);
        }
      }
      if (closing) return;
      _ready = true;
      _paused = false;
      _publish();
      _schedulePoll();
    } catch (_) {
      // The owner restores the original local play/pause state after start().
      _ready = false;
    }
  }

  void _schedulePoll() {
    if (closing) return;
    _poll?.cancel();
    _poll = Timer(const Duration(seconds: 1), () {
      _pending = _pending.then((_) => _refresh());
    });
  }

  Future<void> _refresh() async {
    if (closing) return;
    try {
      final status = await device.transportState();
      if (closing) return;
      if (status == 'STOPPED' || status == 'NO_MEDIA_PRESENT') {
        _ownsMedia = false;
        _paused = true;
        final margin = min(5.0, _duration * 0.25);
        final ended = _duration > 0 && _position >= _duration - margin;
        if (ended) _position = _duration;
        _publish(ended: ended);
        onEnd(ended ? null : DlnaIssue.disconnected);
        return;
      }
      if (status == 'TRANSITIONING') {
        final elapsed = _transition ??= Stopwatch()..start();
        if (elapsed.elapsed > const Duration(seconds: 30)) {
          onEnd(DlnaIssue.disconnected);
          return;
        }
        _publish(buffering: true);
      } else if (status == 'PLAYING' || status == 'PAUSED_PLAYBACK') {
        _transition = null;
        final sample = await device.position();
        if (closing) return;
        // Another controller can replace the TV's stream at any time.
        if (sample.uri.startsWith('http') && !_relay.ownsUrl(sample.uri)) {
          _ownsMedia = false;
          onEnd(DlnaIssue.disconnected);
          return;
        }
        _paused = status == 'PAUSED_PLAYBACK';
        if (sample.position case final seconds?) {
          _position = seconds.clamp(0, _duration);
        }
        _publish();
      } else {
        throw const FormatException('Unexpected DLNA playback state');
      }
      _misses = 0;
    } catch (_) {
      if (closing) return;
      if (++_misses >= 3) {
        _ownsMedia = false;
        onEnd(DlnaIssue.disconnected);
        return;
      }
    }
    _schedulePoll();
  }

  Future<bool> command(String action, double? value) {
    if (closing || !_ready) return Future.value(false);
    _poll?.cancel();
    final result = _pending.then((_) async {
      if (closing) return false;
      try {
        switch (action) {
          case 'play':
            await device.play();
            _paused = false;
          case 'pause':
            await device.pause();
            _paused = true;
          case 'seek':
            if (value == null || !value.isFinite) return false;
            final target = value.clamp(0.0, _duration);
            await device.seek(target);
            _position = target;
          default:
            return false;
        }
        _publish();
        return !closing;
      } catch (_) {
        if (!closing) onIssue(DlnaIssue.command);
        return false;
      } finally {
        _schedulePoll();
      }
    });
    _pending = result.then<void>((_) {});
    return result;
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    _poll?.cancel();
    final released = _relay.close();
    await _pending;
    if (_ownsMedia) {
      try {
        await device.stop();
      } catch (_) {
        // Revoking the relay also ends access when the TV cannot be reached.
      }
    }
    await released;
  }
}

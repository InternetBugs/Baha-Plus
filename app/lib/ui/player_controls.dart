import 'dart:math' as math;
import 'package:flutter/foundation.dart' show ValueListenable, listEquals;
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../core/playback_state.dart';
import 'buffered_playback_track.dart';

String formatDownloadSpeed(double bytesPerSecond) {
  if (!bytesPerSecond.isFinite || bytesPerSecond <= 0) return '0 B/s';
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${bytesPerSecond.round()} B/s';
}

String formatPlaybackSeconds(int totalSeconds) {
  final value = math.max(0, totalSeconds);
  final hours = value ~/ 3600;
  final minutes = (value % 3600) ~/ 60;
  final secs = value % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
}

String formatPlaybackTime(double seconds) =>
    formatPlaybackSeconds(seconds.isFinite ? seconds.floor() : 0);

class PlaybackLoadingSpeed extends StatefulWidget {
  const PlaybackLoadingSpeed({required this.playback, super.key});
  final ValueListenable<PlaybackState> playback;

  @override
  State<PlaybackLoadingSpeed> createState() => _PlaybackLoadingSpeedState();
}

class _PlaybackLoadingSpeedState extends State<PlaybackLoadingSpeed> {
  late String _label = formatDownloadSpeed(
    widget.playback.value.downloadBytesPerSecond,
  );

  @override
  void initState() {
    super.initState();
    widget.playback.addListener(_onPlayback);
  }

  @override
  void didUpdateWidget(covariant PlaybackLoadingSpeed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playback != widget.playback) {
      oldWidget.playback.removeListener(_onPlayback);
      _label = formatDownloadSpeed(
        widget.playback.value.downloadBytesPerSecond,
      );
      widget.playback.addListener(_onPlayback);
    }
  }

  void _onPlayback() {
    final next = formatDownloadSpeed(
      widget.playback.value.downloadBytesPerSecond,
    );
    if (next != _label && mounted) {
      setState(() => _label = next);
    }
  }

  @override
  void dispose() {
    widget.playback.removeListener(_onPlayback);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: Text(
      _label,
      key: const ValueKey('player-loading-speed'),
      textDirection: TextDirection.ltr,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontFeatures: [FontFeature.tabularFigures()],
        shadows: [Shadow(color: Colors.black87, blurRadius: 4)],
      ),
    ),
  );
}

@immutable
class PlayerChromeState {
  const PlayerChromeState({
    required this.phase,
    required this.surfaceReady,
    required this.canOperate,
    required this.canControl,
    required this.paused,
    required this.muted,
    required this.buffering,
    required this.ended,
    required this.hasDanmaku,
    this.castDevice,
    required this.browserError,
    required this.inOpWindow,
    required this.quality,
    required this.qualities,
    required this.duration,
    required this.rate,
  });

  factory PlayerChromeState.fromPlayback(
    PlaybackState state, {
    required bool browserError,
  }) => PlayerChromeState(
    phase: state.phase,
    surfaceReady: state.surfaceReady,
    canOperate: state.canOperate,
    canControl: state.canControl,
    paused: state.paused,
    muted: state.muted,
    buffering: state.buffering,
    ended: state.ended,
    hasDanmaku: state.hasDanmaku,
    castDevice: state.castDevice,
    browserError: browserError,
    inOpWindow: state.duration >= 300 && state.position < 240,
    quality: state.quality,
    qualities: state.qualities,
    duration: state.duration,
    rate: state.rate,
  );

  final PlaybackPhase phase;
  final bool surfaceReady, canOperate, canControl, paused, muted, buffering;
  final bool ended, hasDanmaku, browserError, inOpWindow;
  final String? castDevice;
  final int quality;
  final List<int> qualities;
  final double duration, rate;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PlayerChromeState &&
          phase == other.phase &&
          surfaceReady == other.surfaceReady &&
          canOperate == other.canOperate &&
          canControl == other.canControl &&
          paused == other.paused &&
          muted == other.muted &&
          buffering == other.buffering &&
          ended == other.ended &&
          hasDanmaku == other.hasDanmaku &&
          castDevice == other.castDevice &&
          browserError == other.browserError &&
          inOpWindow == other.inOpWindow &&
          quality == other.quality &&
          listEquals(qualities, other.qualities) &&
          duration == other.duration &&
          rate == other.rate;

  @override
  int get hashCode => Object.hash(
    phase,
    surfaceReady,
    canOperate,
    canControl,
    paused,
    muted,
    buffering,
    ended,
    hasDanmaku,
    castDevice,
    browserError,
    inOpWindow,
    quality,
    Object.hashAll(qualities),
    duration,
    rate,
  );
}

abstract class _TimelineControl extends StatefulWidget {
  const _TimelineControl({
    required this.playback,
    required this.active,
    required this.scrub,
    super.key,
  });

  final ValueListenable<PlaybackState> playback;
  final ValueListenable<double?> scrub;
  final bool active;
}

abstract class _TimelineState<Control extends _TimelineControl>
    extends State<Control> {
  void _capture();
  void _onPlayback();
  void _onScrub() => _onPlayback();

  void _listen() {
    if (!widget.active) return;
    widget.playback.addListener(_onPlayback);
    widget.scrub.addListener(_onScrub);
  }

  void _unlisten(Control control) {
    if (!control.active) return;
    control.playback.removeListener(_onPlayback);
    control.scrub.removeListener(_onScrub);
  }

  @override
  void initState() {
    super.initState();
    _capture();
    _listen();
  }

  @override
  void didUpdateWidget(covariant Control oldWidget) {
    super.didUpdateWidget(oldWidget);
    final changed =
        oldWidget.playback != widget.playback ||
        oldWidget.scrub != widget.scrub;
    if (!changed && oldWidget.active == widget.active) return;
    _unlisten(oldWidget);
    if (changed || widget.active) _capture();
    _listen();
  }

  @override
  void dispose() {
    _unlisten(widget);
    super.dispose();
  }
}

class PlaybackProgressBar extends _TimelineControl {
  const PlaybackProgressBar({
    required super.playback,
    required super.active,
    required this.seekable,
    required this.thumbRadius,
    required this.color,
    this.trackColor,
    this.bufferColor,
    this.trackHeight = 3.5,
    this.scrubTrackHeight = 5.0,
    this.height,
    required this.label,
    required super.scrub,
    required this.onBeginScrub,
    required this.onUpdateScrub,
    required this.onCommitScrub,
    required this.onCancelScrub,
    super.key,
  });

  final bool seekable;
  final double thumbRadius;
  final Color color;
  final Color? trackColor;
  final Color? bufferColor;
  final double trackHeight;
  final double scrubTrackHeight;
  final double? height;
  final String label;
  final ValueChanged<double> onBeginScrub;
  final ValueChanged<double> onUpdateScrub;
  final VoidCallback onCommitScrub;
  final VoidCallback onCancelScrub;

  @override
  State<PlaybackProgressBar> createState() => _PlaybackProgressBarState();
}

class _PlaybackProgressBarState extends _TimelineState<PlaybackProgressBar> {
  late PlaybackState _state;

  @override
  void _capture() => _state = widget.playback.value;

  @override
  void _onPlayback() {
    if (!mounted || !widget.active) return;
    final next = widget.playback.value;
    final scrubbing = widget.scrub.value != null;
    final bufferSame =
        next.duration == _state.duration &&
        next.buffered == _state.buffered &&
        listEquals(next.bufferedRanges, _state.bufferedRanges);
    if (bufferSame) {
      if (scrubbing || next.position == _state.position) return;
      final minDelta = next.duration > 0
          ? math.min(0.25, next.duration / 720.0)
          : 0.25;
      final atEndpoint = next.position <= 0 || next.position >= next.duration;
      if (!atEndpoint && (next.position - _state.position).abs() < minDelta) {
        return;
      }
    }
    setState(() => _state = next);
  }

  @override
  void _onScrub() {
    if (!mounted || !widget.active) return;
    setState(_capture);
  }

  @override
  Widget build(BuildContext context) {
    final duration = _state.duration;
    final scrubbing = widget.scrub.value != null;
    final position = (widget.scrub.value ?? _state.position).clamp(
      0.0,
      duration,
    );
    final trackHeight = scrubbing ? widget.scrubTrackHeight : widget.trackHeight;
    return RepaintBoundary(
      child: SizedBox(
        height: widget.height ?? (widget.thumbRadius * 2 + 14),
        child: Semantics(
          label: widget.label,
          child: Listener(
            onPointerCancel: (_) => widget.onCancelScrub(),
            child: BufferedPlaybackTrack(
              key: const ValueKey('player-buffered-track'),
              state: _state,
              color: widget.color,
              trackColor: widget.trackColor,
              bufferColor: widget.bufferColor,
              trackHeight: trackHeight,
              child: GlassSlider(
                key: const ValueKey('player-progress-slider'),
                value: position,
                max: duration > 0 ? duration : 1,
                thumbRadius: widget.thumbRadius,
                trackHeight: trackHeight,
                activeColor: widget.color,
                inactiveColor: Colors.transparent,
                onChangeStart: widget.seekable ? widget.onBeginScrub : null,
                onChanged: widget.seekable ? widget.onUpdateScrub : null,
                onChangeEnd: widget.seekable
                    ? (_) => widget.onCommitScrub()
                    : null,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum PlaybackTimeFormat { position, duration }

class PlaybackTimeText extends _TimelineControl {
  const PlaybackTimeText({
    required super.playback,
    required super.active,
    required super.scrub,
    required this.style,
    required this.format,
    super.key,
  });

  final TextStyle style;
  final PlaybackTimeFormat format;

  @override
  State<PlaybackTimeText> createState() => _PlaybackTimeTextState();
}

class _PlaybackTimeTextState extends _TimelineState<PlaybackTimeText> {
  late int _positionSeconds;
  late int _durationSeconds;

  ({int pos, int dur}) _readSeconds() {
    final state = widget.playback.value;
    final duration = state.duration;
    final position = (widget.scrub.value ?? state.position).clamp(
      0.0,
      duration,
    );
    return (pos: position.floor(), dur: duration.floor());
  }

  @override
  void _capture() {
    final (:pos, :dur) = _readSeconds();
    _positionSeconds = pos;
    _durationSeconds = dur;
  }

  @override
  void _onPlayback() {
    if (!mounted || !widget.active) return;
    final (:pos, :dur) = _readSeconds();
    final changed = switch (widget.format) {
      PlaybackTimeFormat.position => pos != _positionSeconds,
      PlaybackTimeFormat.duration => dur != _durationSeconds,
    };
    if (!changed) return;
    setState(() {
      _positionSeconds = pos;
      _durationSeconds = dur;
    });
  }

  @override
  Widget build(BuildContext context) {
    final text = switch (widget.format) {
      PlaybackTimeFormat.position => formatPlaybackSeconds(_positionSeconds),
      PlaybackTimeFormat.duration => formatPlaybackSeconds(_durationSeconds),
    };
    return RepaintBoundary(
      child: Text(
        text,
        textAlign: TextAlign.center,
        maxLines: 1,
        style: widget.style,
      ),
    );
  }
}

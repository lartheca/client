import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

/// Controls for the existing player, with a responsive compact layout.
/// No player, connection or media grant is created by this widget.
class PlaybackControls extends StatefulWidget {
  const PlaybackControls({super.key, required this.player, required this.language,
    required this.onFullscreen, required this.floating, required this.sourceOffsetMs,
    this.header});
  final Player player;
  final String language;
  final Future<void> Function() onFullscreen;
  final bool floating;
  final int sourceOffsetMs;
  final Widget? header;

  @override
  State<PlaybackControls> createState() => _PlaybackControlsState();
}

String playbackClock(Duration time) {
  final seconds = time.inSeconds < 0 ? 0 : time.inSeconds;
  final h = seconds ~/ 3600;
  final m = (seconds ~/ 60) % 60;
  final s = seconds % 60;
  return [h, m, s].map((n) => n.toString().padLeft(2, '0')).join(':');
}

Duration relativePlaybackSeek(Duration position, Duration duration, int seconds) {
  final limit = duration.inMilliseconds;
  if (limit <= 0) return position;
  return Duration(milliseconds: (position.inMilliseconds + seconds * 1000)
    .clamp(0, limit).toInt());
}

class _PlaybackControlsState extends State<PlaybackControls> {
  final _subscriptions = <StreamSubscription<dynamic>>[];
  final _focus = FocusNode();
  Timer? _hideTimer;
  bool _visible = true;
  bool _hoveringControls = false;
  bool _scrubbing = false;
  bool _busy = false;
  double _drag = 0;
  double _lastVolume = 100;
  String? _error;

  Player get _player => widget.player;
  String _t(String en, String fr) => widget.language == 'fr' ? fr : en;

  @override
  void initState() {
    super.initState();
    for (final stream in <Stream<dynamic>>[
      _player.stream.position, _player.stream.duration,
      _player.stream.volume, _player.stream.rate, _player.stream.buffer,
    ]) {
      _subscriptions.add(stream.listen((_) {
        if (mounted && _visible) setState(() {});
      }));
    }
    _subscriptions.add(_player.stream.playing.listen((playing) {
      if (!mounted) return;
      if (!playing) _show();
      setState(() {});
    }));
    _subscriptions.add(_player.stream.completed.listen((completed) {
      if (mounted && completed) _show();
    }));
    _show();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    for (final sub in _subscriptions) { unawaited(sub.cancel()); }
    _focus.dispose();
    super.dispose();
  }

  void _show() {
    if (!mounted) return;
    if (!_visible) setState(() => _visible = true);
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && !_hoveringControls && !_scrubbing && !_busy &&
          _player.state.playing && !widget.floating) setState(() => _visible = false);
    });
  }

  Future<void> _act(Future<void> Function() action) async {
    if (_busy || !mounted) return;
    _busy = true;
    try {
      await action();
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = _t('Playback command unavailable.', 'Commande de lecture indisponible.'));
    } finally {
      _busy = false;
      if (mounted) _show();
    }
  }

  Future<void> _toggle() => _act(() async {
    if (_player.state.completed) {
      await _player.seek(Duration.zero);
      await _player.play();
    } else {
      await _player.playOrPause();
    }
  });

  Future<void> _skip(int seconds) => _act(() async {
    if (_player.state.duration <= Duration.zero) return;
    await _player.seek(relativePlaybackSeek(_player.state.position, _player.state.duration, seconds));
  });

  Future<void> _mute() => _act(() async {
    final volume = _player.state.volume;
    if (volume > 0) {
      _lastVolume = volume;
      await _player.setVolume(0);
    } else {
      await _player.setVolume(_lastVolume.clamp(1.0, 100.0).toDouble());
    }
  });

  Future<void> _volume(double value) => _act(() =>
    _player.setVolume(value.clamp(0.0, 100.0).toDouble()));

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      unawaited(_toggle());
    } else if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(_skip(-10));
    } else if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(_skip(10));
    } else if (key == LogicalKeyboardKey.arrowUp) {
      unawaited(_volume(_player.state.volume + 5));
    } else if (key == LogicalKeyboardKey.arrowDown) {
      unawaited(_volume(_player.state.volume - 5));
    } else if (key == LogicalKeyboardKey.keyM) {
      unawaited(_mute());
    } else if (key == LogicalKeyboardKey.keyF && !widget.floating) {
      unawaited(_act(widget.onFullscreen));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  Widget _button(IconData icon, String label, VoidCallback? action) =>
    IconButton(icon: Icon(icon), tooltip: label, color: Colors.white,
      visualDensity: VisualDensity.compact, constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      padding: const EdgeInsets.all(6), onPressed: action);

  @override
  Widget build(BuildContext context) {
    final state = _player.state;
    final total = state.duration.inMilliseconds;
    final max = total > 0 ? total.toDouble() : 1.0;
    final current = (_scrubbing ? _drag : state.position.inMilliseconds.toDouble()).clamp(0.0, max).toDouble();
    final offset = Duration(milliseconds: widget.sourceOffsetMs);
    final show = _visible || !state.playing || widget.floating;
    return Focus(
      focusNode: _focus, autofocus: true, onKeyEvent: _key,
      child: MouseRegion(
        onHover: (_) => _show(),
        child: Stack(fit: StackFit.expand, children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () { _focus.requestFocus(); _show(); unawaited(_toggle()); },
            onDoubleTap: widget.floating ? null : () => unawaited(_act(widget.onFullscreen)),
          ),
          if (show && widget.header != null) Align(alignment: Alignment.topCenter,
            child: MouseRegion(
              onEnter: (_) { _hoveringControls = true; _show(); },
              onExit: (_) { _hoveringControls = false; _show(); },
              child: widget.header!)),
          if (show) Align(alignment: Alignment.bottomCenter,
            child: MouseRegion(
              onEnter: (_) { _hoveringControls = true; _show(); },
              onExit: (_) { _hoveringControls = false; _show(); },
              child: Container(
                decoration: const BoxDecoration(gradient: LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [Colors.transparent, Color(0xE6000000)])),
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
                child: LayoutBuilder(builder: (context, limits) {
                  final compact = limits.maxWidth < 540;
                  return Column(mainAxisSize: MainAxisSize.min, children: [
                    if (_error != null) Text(_error!, style: const TextStyle(color: Colors.white)),
                    SliderTheme(data: SliderTheme.of(context).copyWith(trackHeight: 3,
                      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6)),
                      child: Slider(value: current, max: max,
                        secondaryTrackValue: state.buffer.inMilliseconds.toDouble().clamp(0.0, max).toDouble(),
                        onChangeStart: total <= 0 ? null : (v) {
                          setState(() { _scrubbing = true; _drag = v; }); _show();
                        },
                        onChanged: total <= 0 ? null : (v) => setState(() => _drag = v),
                        onChangeEnd: total <= 0 ? null : (v) {
                          setState(() => _scrubbing = false);
                          unawaited(_act(() => _player.seek(Duration(milliseconds: v.round()))));
                        })),
                    if (compact) Align(alignment: Alignment.centerLeft,
                      child: Text(playbackClock(offset + Duration(milliseconds: current.round()))+
                        ' / '+playbackClock(offset + state.duration),
                        style: const TextStyle(color: Colors.white, fontSize: 11))),
                    Row(children: [
                      _button(Icons.replay_10, _t('Back 10 seconds', 'Reculer de 10 secondes'), () => unawaited(_skip(-10))),
                      _button(state.playing ? Icons.pause : Icons.play_arrow,
                        state.playing ? _t('Pause', 'Pause') : _t('Play', 'Lecture'), () => unawaited(_toggle())),
                      _button(Icons.forward_10, _t('Forward 10 seconds', 'Avancer de 10 secondes'), () => unawaited(_skip(10))),
                      _button(state.volume == 0 ? Icons.volume_off : Icons.volume_up,
                        _t('Mute / unmute', 'Couper / rétablir le son'), () => unawaited(_mute())),
                      if (!compact) SizedBox(width: 80, child: Slider(
                        value: state.volume.clamp(0.0, 100.0).toDouble(), max: 100,
                        onChanged: (v) { unawaited(_volume(v)); })),
                      if (compact) const Spacer(),
                      if (!compact) Expanded(child: Text(playbackClock(offset + Duration(milliseconds: current.round()))+
                        ' / '+playbackClock(offset + state.duration),
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Colors.white, fontSize: compact ? 11 : 13))),
                      PopupMenuButton<double>(
                        tooltip: _t('Playback speed', 'Vitesse de lecture'),
                        initialValue: state.rate,
                        onSelected: (rate) => unawaited(_act(() => _player.setRate(rate))),
                        itemBuilder: (_) => [
                          for (final rate in [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0])
                            PopupMenuItem(value: rate, child: Text(rate.toString()+'×')),
                        ],
                        child: Padding(padding: const EdgeInsets.all(8),
                          child: Text(state.rate.toString()+'×', style: const TextStyle(color: Colors.white))),
                      ),
                      if (!widget.floating)
                        _button(Icons.fullscreen, _t('Fullscreen', 'Plein écran'),
                          () => unawaited(_act(widget.onFullscreen))),
                    ]),
                  ]);
                }),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

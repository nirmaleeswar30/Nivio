import 'package:media_kit/media_kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/legacy.dart';
import 'package:nivio/services/window_fullscreen.dart';

import 'package:nivio/providers/watch_party_provider.dart';
import 'package:nivio/widgets/watch_party_chat_overlay.dart';
import 'package:nivio/widgets/watch_party_reactions_overlay.dart';
import 'package:nivio/widgets/watch_party_participants_sheet.dart';
import 'gesture_layer.dart';
import 'package:nivio/widgets/torrent_stats_overlay.dart';
import 'package:nivio/providers/service_providers.dart';
import 'package:nivio/providers/settings_providers.dart';
import 'package:nivio/core/app_platform.dart';
import 'package:nivio/widgets/dpad_focusable.dart';
import 'package:nivio/services/skip_times_models.dart';
import 'package:nivio/widgets/seek_preview.dart';

class CustomPlayerControls extends ConsumerStatefulWidget {
  final Player controller;
  final Function(bool visbility) onPlayerVisibilityChanged;
  final void Function(BoxFit)? onFitChanged;
  
  final String? title;
  final String? subtitle;
  final String? providerName;
  final VoidCallback? onBack;
  final VoidCallback? onSettings;
  final VoidCallback? onServerChange;
  final VoidCallback? onEpisodes;

  /// Previous/next episode buttons beside play/pause (series and anime).
  /// Null hides that button.
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final bool isLive;

  /// Intro/outro segments to mark on the seek bar.
  final List<SkipTime> skipSegments;

  /// Thumbnail previews shown above the seek bar while dragging, when the
  /// stream comes with a WebVTT sprite map.
  final SeekPreviewLoader? seekPreview;

  const CustomPlayerControls({
    super.key,
    required this.controller,
    required this.onPlayerVisibilityChanged,
    this.onFitChanged,
    this.title,
    this.subtitle,
    this.providerName,
    this.onBack,
    this.onSettings,
    this.onServerChange,
    this.onEpisodes,
    this.onPreviousEpisode,
    this.onNextEpisode,
    this.isLive = false,
    this.skipSegments = const [],
    this.seekPreview,
  });

  @override
  ConsumerState<CustomPlayerControls> createState() => CustomPlayerControlsState();
}

class CustomPlayerControlsState extends ConsumerState<CustomPlayerControls> {
  bool _isPlaying = false;
  bool _showControls = true;
  bool _showChatOnly = false;
  bool _isLocked = false;
  Timer? _hideControlsTimer;
  double? _dragValue;
  StreamSubscription<bool>? _playingSubscription;
  StreamSubscription<bool>? _bufferingSubscription;
  bool _isWindowFullScreen = false;
  bool _isBuffering = false;

  // TV remote: key events land on [_tvKeyNode] (wrapping the whole controls
  // layer) whenever no control button is focused.
  final FocusNode _tvKeyNode = FocusNode(debugLabel: 'tvPlayerKeys');
  final FocusNode _playPauseNode = FocusNode(debugLabel: 'tvPlayPause');
  final FocusNode _backNode = FocusNode(debugLabel: 'tvPlayerBack');

  void _toggleWindowFullScreen() async {
    _startHideTimer();
    final nextVal = !_isWindowFullScreen;
    await setWindowFullScreen(nextVal);
    if (mounted) {
      setState(() {
        _isWindowFullScreen = nextVal;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    _isPlaying = widget.controller.state.playing;
    _isBuffering = widget.controller.state.buffering;
    _playingSubscription = widget.controller.stream.playing.listen((isPlaying) {
      if (mounted) {
        setState(() {
          _isPlaying = isPlaying;
        });
        if (!_isPlaying) {
          if (!_isLocked) {
            setState(() => _showControls = true);
            widget.onPlayerVisibilityChanged(true);
          }
          _hideControlsTimer?.cancel();
        } else {
          _startHideTimer();
        }
      }
    });
    _bufferingSubscription = widget.controller.stream.buffering.listen((isBuffering) {
      if (mounted) {
        setState(() {
          _isBuffering = isBuffering;
        });
      }
    });
    if (!Platform.isAndroid && !Platform.isIOS) {
      windowManager.isFullScreen().then((val) {
        if (mounted) {
          setState(() {
            _isWindowFullScreen = val;
          });
        }
      });
    }
    _startHideTimer();
    if (AppPlatform.isTv) {
      FocusManager.instance.addListener(_onPrimaryFocusChanged);
    }
  }

  @override
  void dispose() {
    _playingSubscription?.cancel();
    _bufferingSubscription?.cancel();
    _hideControlsTimer?.cancel();
    if (AppPlatform.isTv) {
      FocusManager.instance.removeListener(_onPrimaryFocusChanged);
    }
    _tvKeyNode.dispose();
    _playPauseNode.dispose();
    _backNode.dispose();
    super.dispose();
  }

  /// Back on a TV remote first hides the controls; returns whether it did.
  bool hideControlsForBack() {
    if (!AppPlatform.isTv || !_showControls || _isLocked) return false;
    _setControlsVisible(false);
    return true;
  }

  void _setControlsVisible(bool visible) {
    setState(() {
      _showControls = visible;
      _showChatOnly = false;
    });
    widget.onPlayerVisibilityChanged(visible);
    if (visible) {
      _startHideTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _showControlsFocused() {
    if (!_showControls) _setControlsVisible(true);
    _startHideTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _playPauseNode.context != null) {
        _playPauseNode.requestFocus();
      }
    });
  }

  void _seekBy(int seconds) {
    final pos = widget.controller.state.position;
    final dur = widget.controller.state.duration;
    var target = pos + Duration(seconds: seconds);
    if (target < Duration.zero) target = Duration.zero;
    if (dur > Duration.zero && target > dur) target = dur;
    widget.controller.seek(target);
  }

  // Keeps key events flowing to [_tvKeyNode]: when the focused button goes
  // away (controls hidden, Skip Intro gone) focus falls back to the route's
  // scope, and the player screen itself grabs focus on open, both of which
  // would skip this widget. A focused leaf elsewhere on the page (e.g. Skip
  // Intro) and panels/dialogs on top are left alone.
  void _ensureTvFocus() {
    if (!mounted || _tvKeyNode.context == null) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final primary = FocusManager.instance.primaryFocus;
    final lost = primary == null ||
        primary is FocusScopeNode ||
        _tvKeyNode.ancestors.contains(primary);
    if (lost) _tvKeyNode.requestFocus();
  }

  void _onPrimaryFocusChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _ensureTvFocus());
  }

  /// D-pad remote handling (TV only). Also called by the player screen for
  /// keys that arrive while focus is outside the controls (e.g. on Skip
  /// Intro), so the remote can still seek and bring the controls up.
  ///  * Controls hidden: left/right seek, OK plays/pauses, up/down shows them.
  ///  * Controls shown: arrows move between buttons and OK presses the
  ///    focused one; left/right still seek while play/pause is focused;
  ///    Back hides them (see [hideControlsForBack]).
  KeyEventResult handleTvKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    // Still loading (or failed): nothing to play/pause or seek yet, but the
    // remote must still reach the controls, so the back arrow works.
    final ready =
        widget.controller.state.duration > Duration.zero || widget.isLive;
    final key = event.logicalKey;
    final controlsVisible = _showControls && !_isLocked;
    final primary = FocusManager.instance.primaryFocus;
    final onSelf = primary == _tvKeyNode;
    final onPlayPause = primary == _playPauseNode;
    if (controlsVisible) _startHideTimer();

    if (!ready) {
      final arrow = key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight;
      if (arrow && (!controlsVisible || onSelf)) {
        if (!controlsVisible) _setControlsVisible(true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _backNode.context != null) _backNode.requestFocus();
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Up from play/pause goes to the back arrow (top-left), like other TV
    // players; the default would pick whichever top button is nearest.
    if (key == LogicalKeyboardKey.arrowUp &&
        onPlayPause &&
        controlsVisible &&
        _backNode.context != null) {
      _backNode.requestFocus();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.gameButtonA) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      if (!controlsVisible) {
        widget.controller.playOrPause();
        _showControlsFocused();
        return KeyEventResult.handled;
      }
      if (onSelf) {
        _showControlsFocused();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Remote ⏮ / ⏭ keys: previous / next episode.
    if (key == LogicalKeyboardKey.mediaTrackNext || key == LogicalKeyboardKey.mediaTrackPrevious) {
      if (event is KeyRepeatEvent) return KeyEventResult.handled;
      final action = key == LogicalKeyboardKey.mediaTrackNext ? widget.onNextEpisode : widget.onPreviousEpisode;
      if (action == null) return KeyEventResult.ignored;
      action();
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (widget.isLive) {
        if (!controlsVisible || onSelf) _showControlsFocused();
        return controlsVisible && !onSelf
            ? KeyEventResult.ignored
            : KeyEventResult.handled;
      }
      if (!controlsVisible || onSelf || onPlayPause) {
        final step = ref.read(seekDurationProvider);
        _seekBy(key == LogicalKeyboardKey.arrowLeft ? -step : step);
        if (!controlsVisible) _showControlsFocused();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      if (!controlsVisible || onSelf) {
        _showControlsFocused();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Back is not handled here: Android delivers it as a key event *and* as
    // a system back, so it is handled once, via the player's PopScope
    // (_handleBackNavigation -> hideControlsForBack).
    return KeyEventResult.ignored;
  }

  void _startHideTimer() {
    _hideControlsTimer?.cancel();
    // TV: longer, so the controls don't vanish while moving between buttons
    // with the remote.
    _hideControlsTimer =
        Timer(Duration(seconds: AppPlatform.isTv ? 6 : 3), () {
      final isDesktop = !Platform.isAndroid && !Platform.isIOS;
      if (mounted && (_isPlaying || isDesktop)) {
        setState(() {
          _showControls = false;
          _showChatOnly = false;
        });
        widget.onPlayerVisibilityChanged(false);
      }
    });
  }

  void _showParticipantsPanel() {
    _startHideTimer();
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Participants Overlay',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return const WatchPartyParticipantsSheet();
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutExpo),
          ),
          child: child,
        );
      },
    );
  }

  void _onMouseMoved() {
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    if (!isDesktop) return;
    if (_isLocked) return;

    final isWatchParty = ref.read(watchPartySessionProvider).value != null;
    if (isWatchParty) {
      // In watch party on movement, show the chat overlay only
      if (!_showControls && !_showChatOnly) {
        setState(() {
          _showChatOnly = true;
          _showControls = false;
        });
        widget.onPlayerVisibilityChanged(false);
      }
      _startHideTimer();
    } else {
      // In normal player, show controls on movement
      if (!_showControls) {
        setState(() {
          _showControls = true;
          _showChatOnly = false;
        });
        widget.onPlayerVisibilityChanged(true);
      }
      _startHideTimer();
    }
  }

  void _onSingleTap() {
    if (_isLocked) {
      _onLockedSingleTap();
      return;
    }

    final isWatchParty = ref.read(watchPartySessionProvider).value != null;
    if (isWatchParty) {
      final isDesktop = !Platform.isAndroid && !Platform.isIOS;
      if (isDesktop) {
        // Desktop watch party tap toggles controls directly
        if (!_showControls) {
          setState(() {
            _showControls = true;
            _showChatOnly = false;
          });
          widget.onPlayerVisibilityChanged(true);
          _startHideTimer();
        } else {
          setState(() {
            _showControls = false;
            _showChatOnly = false;
          });
          widget.onPlayerVisibilityChanged(false);
          _hideControlsTimer?.cancel();
        }
        return;
      }

      // Mobile watch party cycles: Hidden -> Chat Only -> Both -> Hidden
      if (!_showControls && !_showChatOnly) {
        setState(() {
          _showChatOnly = true;
          _showControls = false;
        });
        widget.onPlayerVisibilityChanged(false);
        _startHideTimer();
      } else if (!_showControls && _showChatOnly) {
        setState(() {
          _showChatOnly = false;
          _showControls = true;
        });
        widget.onPlayerVisibilityChanged(true);
        _startHideTimer();
      } else {
        setState(() {
          _showChatOnly = false;
          _showControls = false;
        });
        widget.onPlayerVisibilityChanged(false);
        _hideControlsTimer?.cancel();
      }
      return;
    }

    _toggleControls();
  }

  void _toggleControls() {
    if (_isLocked) return;
    setState(() {
      _showControls = !_showControls;
      _showChatOnly = false;
    });
    widget.onPlayerVisibilityChanged(_showControls);
    if (_showControls) {
      _startHideTimer();
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _toggleLock() {
    setState(() {
      _isLocked = !_isLocked;
      if (_isLocked) {
        _showControls = false;
        widget.onPlayerVisibilityChanged(false);
      } else {
        _showControls = true;
        widget.onPlayerVisibilityChanged(true);
        _startHideTimer();
      }
    });

    final marginHorizontal = (MediaQuery.of(context).size.width - 250) / 2;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(bottom: 32, left: marginHorizontal, right: marginHorizontal),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        content: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(_isLocked ? Icons.lock : Icons.lock_open, color: Colors.white, size: 20),
            const SizedBox(width: 8),
            Text(
              _isLocked ? 'Screen Locked' : 'Screen Unlocked',
              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
            ),
          ],
        ),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xE6000000),
      ),
    );
  }

  void _onLockedSingleTap() {
    final marginHorizontal = (MediaQuery.of(context).size.width - 250) / 2;
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(bottom: 32, left: marginHorizontal, right: marginHorizontal),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(30)),
        content: const Text(
          'Long press to unlock',
          textAlign: TextAlign.center,
          style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
        ),
        duration: const Duration(seconds: 2),
        backgroundColor: const Color(0xE6000000),
      ),
    );
  }



  /// Skip segments as start/end fractions of [duration], for the seek bar.
  /// Previous/next episode button. With no callback (first or last episode)
  /// it keeps its space, so play/pause stays centred.
  Widget _episodeButton(IconData icon, String tooltip, VoidCallback? onPressed) {
    return Opacity(
      opacity: onPressed == null ? 0 : 1,
      child: IgnorePointer(
        ignoring: onPressed == null,
        child: ExcludeFocus(
          excluding: onPressed == null,
          child: IconButton(
            iconSize: 44,
            color: Colors.white,
            tooltip: tooltip,
            icon: Icon(icon),
            onPressed: onPressed == null
                ? null
                : () {
                    _startHideTimer();
                    onPressed();
                  },
          ),
        ),
      ),
    );
  }

  /// The thumbnail card above the slider thumb, kept inside the bar's width.
  Widget _seekPreviewOverlay(SeekPreviewLoader preview, double width, Duration duration) {
    final size = SeekPreviewThumbnail.displaySize;
    final value = _dragValue ?? 0;
    final fraction = duration.inMilliseconds > 0 ? (value / duration.inMilliseconds).clamp(0.0, 1.0) : 0.0;
    // The slider's track is inset by the thumb overlay radius on each side.
    const inset = 22.0;
    final thumbX = inset + fraction * (width - 2 * inset);
    final left = (thumbX - size.width / 2).clamp(0.0, (width - size.width).clamp(0.0, double.infinity));
    final position = Duration(milliseconds: value.toInt());
    return Positioned(
      left: left,
      bottom: 40,
      child: IgnorePointer(
        child: SeekPreviewThumbnail(
          loader: preview,
          position: position,
          label: _formatDuration(position),
          size: size,
        ),
      ),
    );
  }

  List<(double, double)> _segmentFractions(Duration duration) {
    final total = duration.inMilliseconds;
    if (total <= 0) return const [];
    return [
      for (final s in widget.skipSegments)
        (
          (s.startTime.inMilliseconds / total).clamp(0.0, 1.0),
          (s.endTime.inMilliseconds / total).clamp(0.0, 1.0),
        ),
    ].where((f) => f.$2 > f.$1).toList();
  }

  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    String twoDigitMinutes = twoDigits(duration.inMinutes.remainder(60));
    String twoDigitSeconds = twoDigits(duration.inSeconds.remainder(60));
    if (duration.inHours > 0) {
      return "${twoDigits(duration.inHours)}:$twoDigitMinutes:$twoDigitSeconds";
    }
    return "$twoDigitMinutes:$twoDigitSeconds";
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 250 || constraints.maxHeight < 200) {
          return const SizedBox.shrink();
        }
        final content = SizedBox.expand(
          child: Stack(
            children: [
              // 1. Background (Darken when controls are shown)
              IgnorePointer(
                ignoring: !_showControls || _isLocked,
                // A translucent colour, not an opacity layer: over the
                // Windows HDR video window, an opacity layer turned the
                // whole video black, while a plain translucent fill blends.
                child: TweenAnimationBuilder<double>(
                  duration: const Duration(milliseconds: 200),
                  tween: Tween(end: (_showControls && !_isLocked) ? 0.5 : 0.0),
                  builder: (context, alpha, _) => alpha <= 0
                      ? const SizedBox.expand()
                      : ColoredBox(color: Colors.black.withValues(alpha: alpha), child: const SizedBox.expand()),
                ),
              ),

              // 2. Gesture Layer (Always active, receives drags & taps)
              PlayerGestureLayer(
                key: const ValueKey('player_gesture_layer'),
                controller: widget.controller,
                isLocked: _isLocked,
                seekDuration: ref.watch(seekDurationProvider),
                onSingleTap: _onSingleTap,
                onLongPress: _toggleLock,
                onDoubleTapSeekStart: () {
                  if (_showControls && !_isLocked) {
                    setState(() {
                      _showControls = false;
                      _showChatOnly = false;
                    });
                    widget.onPlayerVisibilityChanged(false);
                    _hideControlsTimer?.cancel();
                  }
                },
                onPinchZoom: (zoomIn) {
                  final newFit = zoomIn ? BoxFit.cover : BoxFit.contain;
                  widget.onFitChanged?.call(newFit);
                },
              ),

            // Torrent Stats Overlay (Always visible during buffering, or when controls are shown)
            if (widget.providerName == 'Nivio Torrents' && (_isBuffering || _showControls))
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(
                  ignoring: true, // Don't block taps!
                  child: SafeArea(
                    bottom: false,
                    minimum: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 24.0),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: Container(
                        height: 48,
                        alignment: Alignment.center,
                        child: TorrentStatsOverlay(
                          service: ref.read(torrentStreamServiceProvider),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

          // 3. UI Controls Layer (Toggleable)
          if (_showControls && !_isLocked)
            Stack(
              children: [
                // Top Bar
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      bottom: false,
                      minimum: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 24.0),
                      child: Row(
                        children: [
                          IconButton(
                            focusNode: AppPlatform.isTv ? _backNode : null,
                            icon: const Icon(Icons.arrow_back, color: Colors.white, size: 30),
                            onPressed: widget.onBack ?? () => Navigator.of(context).pop(),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  widget.title ?? 'Playing',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.white,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (widget.subtitle != null)
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    children: [
                                      if (widget.subtitle != null)
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context).primaryColor,
                                            borderRadius: BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            widget.subtitle!,
                                            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                                          ),
                                        ),
                                       if (widget.providerName != null && widget.providerName!.isNotEmpty)
                                         Container(
                                           padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                           decoration: BoxDecoration(
                                             color: widget.providerName == 'Nivio Torrents'
                                                 ? Theme.of(context).primaryColor.withOpacity(0.35)
                                                 : Colors.white24,
                                             border: widget.providerName == 'Nivio Torrents'
                                                 ? Border.all(color: Theme.of(context).primaryColor, width: 1)
                                                 : null,
                                             borderRadius: BorderRadius.circular(4),
                                           ),
                                           child: Row(
                                             mainAxisSize: MainAxisSize.min,
                                             children: [
                                               if (widget.providerName == 'Nivio Torrents') ...[
                                                 const Icon(Icons.cloud_download_rounded, size: 10, color: Colors.white),
                                                 const SizedBox(width: 4),
                                               ],
                                               Text(
                                                 widget.providerName!.toUpperCase(),
                                                 style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                                               ),
                                             ],
                                           ),
                                         ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                          if (ref.watch(watchPartySessionProvider).value != null)
                            FocusableTap(
                              onTap: _showParticipantsPanel,
                              child: Container(
                                margin: const EdgeInsets.symmetric(horizontal: 8),
                                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.people, color: Colors.white, size: 16),
                                    const SizedBox(width: 4),
                                    Text(
                                      '${ref.watch(watchPartySessionProvider).value!.participants.length}',
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (widget.onEpisodes != null)
                            IconButton(
                              icon: const Icon(Icons.list, color: Colors.white, size: 28),
                              onPressed: () {
                                _startHideTimer();
                                widget.onEpisodes?.call();
                              },
                            ),
                          IconButton(
                            icon: const Icon(Icons.sync, color: Colors.white, size: 28),
                            onPressed: () {
                              _startHideTimer();
                              widget.onServerChange?.call();
                            },
                          ),

                          IconButton(
                            icon: const Icon(Icons.settings, color: Colors.white, size: 28),
                            onPressed: () {
                              _startHideTimer();
                              widget.onSettings?.call();
                            },
                          ),
                          if (!Platform.isAndroid && !Platform.isIOS)
                            IconButton(
                              icon: Icon(
                                _isWindowFullScreen ? Icons.fullscreen_exit : Icons.fullscreen,
                                color: Colors.white,
                                size: 28,
                              ),
                              onPressed: _toggleWindowFullScreen,
                            ),
                        ],
                      ),
                    ),
                  ),
                  
                  // Center: previous episode · play/pause · next episode
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.onPreviousEpisode != null || widget.onNextEpisode != null) ...[
                          _episodeButton(Icons.skip_previous_rounded, 'Previous episode', widget.onPreviousEpisode),
                          const SizedBox(width: 28),
                        ],
                        IconButton(
                          focusNode: AppPlatform.isTv ? _playPauseNode : null,
                          iconSize: 72,
                          color: Colors.white,
                          icon: Icon(_isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled),
                          onPressed: () {
                            if (_isPlaying) {
                              widget.controller.pause();
                            } else {
                              widget.controller.play();
                            }
                            _startHideTimer();
                          },
                        ),
                        if (widget.onPreviousEpisode != null || widget.onNextEpisode != null) ...[
                          const SizedBox(width: 28),
                          _episodeButton(Icons.skip_next_rounded, 'Next episode', widget.onNextEpisode),
                        ],
                      ],
                    ),
                  ),
                  
                  // Bottom Controls
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      top: false,
                      minimum: const EdgeInsets.all(24.0),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                        // Live streams can't be seeked: a LIVE badge
                        // instead of the time & progress bar.
                          if (widget.isLive)
                            const Align(
                              alignment: Alignment.centerLeft,
                              child: _LiveBadge(),
                            ),
                        // Time & Progress Bar
                          if (!widget.isLive)
                            StreamBuilder(
                              stream: Stream.periodic(const Duration(milliseconds: 500)),
                              builder: (context, _) {
                                final position = widget.controller.state.position;
                                final duration = widget.controller.state.duration;
                                var maxBuffered = widget.controller.state.buffer.inMilliseconds.toDouble();
                                
                                if (duration.inMilliseconds > 0 && maxBuffered > duration.inMilliseconds.toDouble()) {
                                  maxBuffered = duration.inMilliseconds.toDouble();
                                }

                                return Row(
                                  children: [
                                    Text(
                                      _formatDuration(_dragValue != null ? Duration(milliseconds: _dragValue!.toInt()) : position),
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                    ),
                                    const SizedBox(width: 16),
                                    Expanded(
                                      // On TV, left/right seek directly, so
                                      // keep the slider out of D-pad focus.
                                      child: ExcludeFocus(
                                      excluding: AppPlatform.isTv,
                                      child: LayoutBuilder(builder: (context, box) {
                                      final preview = widget.seekPreview;
                                      final showPreview = _dragValue != null && preview != null && preview.ready.value;
                                      return Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                      // While seeking, the bar grows, the thumb
                                      // pops and a time bubble follows it (or a
                                      // thumbnail preview, when the stream has one).
                                      TweenAnimationBuilder<double>(
                                        tween: Tween(end: _dragValue != null ? 1.0 : 0.0),
                                        duration: const Duration(milliseconds: 220),
                                        curve: Curves.easeOutBack,
                                        builder: (context, seek, child) => SliderTheme(
                                        data: SliderThemeData(
                                          trackHeight: 4.0 + 5.0 * seek,
                                          thumbShape: RoundSliderThumbShape(
                                            enabledThumbRadius: 8.0 + 4.0 * seek,
                                            elevation: 1.0 + 3.0 * seek,
                                          ),
                                          overlayShape: RoundSliderOverlayShape(overlayRadius: 16.0 + 6.0 * seek),
                                          overlayColor: Theme.of(context).primaryColor.withValues(alpha: 0.22),
                                          activeTrackColor: Theme.of(context).primaryColor,
                                          inactiveTrackColor: Colors.white30,
                                          secondaryActiveTrackColor: Colors.white70,
                                          thumbColor: Theme.of(context).primaryColor,
                                          showValueIndicator: showPreview ? ShowValueIndicator.never : ShowValueIndicator.onDrag,
                                          valueIndicatorShape: const RectangularSliderValueIndicatorShape(),
                                          valueIndicatorColor: const Color(0xE6151515),
                                          valueIndicatorTextStyle: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                          trackShape: _SkipSegmentTrackShape(
                                            segments: _segmentFractions(duration),
                                          ),
                                        ),
                                        child: child!,
                                        ),
                                        child: Slider(
                                          label: _formatDuration(Duration(
                                            milliseconds: (_dragValue ?? position.inMilliseconds.toDouble()).toInt(),
                                          )),
                                          value: (_dragValue ?? position.inMilliseconds.toDouble()).clamp(0, duration.inMilliseconds.toDouble()),
                                          secondaryTrackValue: maxBuffered.clamp(0, duration.inMilliseconds.toDouble()),
                                          max: duration.inMilliseconds > 0 ? duration.inMilliseconds.toDouble() : 1.0,
                                          onChanged: (val) {
                                            setState(() {
                                              _dragValue = val;
                                            });
                                            _hideControlsTimer?.cancel();
                                          },
                                          onChangeEnd: (val) {
                                            widget.controller.seek(Duration(milliseconds: val.toInt()));
                                            setState(() {
                                              _dragValue = null;
                                            });
                                            _startHideTimer();
                                          },
                                        ),
                                      ),
                                      if (showPreview)
                                        _seekPreviewOverlay(preview, box.maxWidth, duration),
                                      ],
                                      );
                                      }),
                                      ),
                                    ),
                                    const SizedBox(width: 16),
                                    Text(
                                      _formatDuration(duration),
                                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
          // 4. Watch Party Overlays
          Consumer(
            builder: (context, ref, child) {
              if (ref.watch(watchPartySessionProvider).value == null) {
                return const SizedBox.shrink();
              }
              return Stack(
                children: [
                  Positioned.fill(
                    child: WatchPartyReactionsOverlay(),
                  ),
                  Positioned(
                    top: 0,
                    bottom: 0,
                    right: 0,
                    child: WatchPartyChatOverlay(
                      areControlsVisible: _showChatOnly && !_isLocked,
                      forceHide: _showControls,
                      onFocusChanged: (hasFocus) {
                        if (!hasFocus) {
                          Future.delayed(const Duration(milliseconds: 300), () {
                            if (!mounted) return;
                            final isLandscape = MediaQuery.of(context).orientation == Orientation.landscape;
                            if (isLandscape) {
                              SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
                            }
                          });
                        }
                      },
                    ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );

    if (AppPlatform.isTv) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureTvFocus());
      return Focus(
        focusNode: _tvKeyNode,
        onKeyEvent: (_, event) => handleTvKey(event),
        child: content,
      );
    }

    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    if (isDesktop) {
      return MouseRegion(
        cursor: _showControls ? SystemMouseCursors.basic : SystemMouseCursors.none,
        onHover: (_) => _onMouseMoved(),
        child: content,
      );
    }
    return content;
      },
    );
  }
}


/// Red "● LIVE" pill shown in place of the seek bar on live streams.
class _LiveBadge extends StatelessWidget {
  const _LiveBadge();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: const Color(0xFFE53935),
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.circle, size: 8, color: Colors.white),
          SizedBox(width: 6),
          Text(
            'LIVE',
            style: TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.bold,
              letterSpacing: 1,
            ),
          ),
        ],
      ),
    );
  }
}

/// Seek-bar track that also marks skippable segments (intro / outro), like
/// chapter marks on YouTube's bar: a brighter band over the track, drawn on
/// top of the played/buffered colours so it stays visible everywhere.
class _SkipSegmentTrackShape extends RoundedRectSliderTrackShape {
  const _SkipSegmentTrackShape({required this.segments});

  /// Start/end of each segment as fractions (0..1) of the duration.
  final List<(double, double)> segments;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    super.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      textDirection: textDirection,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isDiscrete: isDiscrete,
      isEnabled: isEnabled,
      additionalActiveTrackHeight: additionalActiveTrackHeight,
    );
    if (segments.isEmpty) return;
    final track = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final paint = Paint()..color = const Color(0xE6FFC94D);
    for (final (start, end) in segments) {
      final rect = Rect.fromLTRB(
        track.left + track.width * start,
        track.top,
        track.left + track.width * end,
        track.bottom,
      );
      context.canvas.drawRRect(
        RRect.fromRectAndRadius(rect, Radius.circular(track.height / 2)),
        paint,
      );
    }
  }
}

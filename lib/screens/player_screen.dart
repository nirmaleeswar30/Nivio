import 'package:nivio/core/tmdb_artwork.dart';
import 'package:nivio/widgets/tab_artwork.dart';
import 'package:nivio/widgets/opening_overlay.dart';
import 'package:nivio/widgets/torrent_stats_overlay.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/src/video_controller/android_video_controller/android_video_controller.dart';
import 'package:simple_pip_mode/actions/pip_actions_layout.dart';
import 'package:nivio/services/ios_video_output.dart';
import 'package:nivio/services/mp4_metadata.dart';
import 'package:nivio/services/stream_audio_inspector.dart';
import 'package:nivio/widgets/ios_video_surface.dart';
import 'package:nivio/services/window_fullscreen.dart';
import 'dart:io';
import 'dart:typed_data' show BytesBuilder, Uint8List;
import 'package:nivio/core/screen_wake_lock.dart';
import 'package:simple_pip_mode/simple_pip.dart';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:go_router/go_router.dart';
import 'package:nivio/core/theme.dart';
import 'package:nivio/core/app_platform.dart';
import 'package:nivio/core/desktop_dolby_output.dart';
import 'package:nivio/widgets/dpad_focusable.dart';
import 'package:nivio/widgets/video_ambient_background.dart';
import 'package:nivio/widgets/seek_preview.dart';
import 'package:nivio/core/mpv_android_setup.dart';
import 'package:nivio/widgets/hdr_video_surface.dart';
import 'package:nivio/widgets/windows_hdr_video_surface.dart';
import 'package:nivio/widgets/linux_hdr_video_surface.dart';
import 'package:nivio/widgets/player_stats_overlay.dart';
import 'package:nivio/services/playback/stream_choice.dart';
import 'package:nivio/services/playback/stream_discovery.dart';
import 'package:nivio/widgets/stream_picker_sheet.dart';
import 'package:nivio/services/playback/stream_selection.dart';
import 'package:nivio/services/playback/stream_selection_settings.dart';
import 'package:nivio/services/hdr_tone_mapping.dart';
import 'package:nivio/models/search_result.dart';
import 'package:nivio/screens/player/playback_startup.dart';
import 'package:nivio/screens/player/widgets/custom_player_controls.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:http/http.dart' as http;
import 'package:nivio/core/debug_log.dart';
import 'package:file_picker/file_picker.dart';
import 'dart:convert';

import 'package:nivio/models/season_info.dart';
import 'package:nivio/providers/media_provider.dart';
import 'package:nivio/providers/parental_guide_provider.dart';
import 'package:nivio/providers/service_providers.dart';
import 'package:nivio/providers/watchlist_provider.dart';
import 'package:nivio/providers/settings_providers.dart';
import 'package:nivio/providers/language_preferences_provider.dart';
import 'package:nivio/providers/watch_party_provider.dart';
import 'package:nivio/models/stream_result.dart';
import 'package:nivio/services/watch_party/watch_party_models.dart';
import 'package:nivio/services/watch_party/watch_party_service_supabase.dart';
import 'package:nivio/models/watch_history.dart';
import 'package:nivio/services/watch_history_service.dart';

import 'dart:async';
import 'package:nivio/services/download_service.dart';
import 'package:nivio/services/hls_proxy_service.dart';
import 'package:nivio/services/m3u8_parser.dart';
import 'package:nivio/services/aniskip_service.dart';
import 'package:nivio/services/theintrodb_service.dart';
import 'package:nivio/services/skip_times_models.dart';
import 'package:nivio/providers/player_active_provider.dart';
import 'package:nivio/providers/mini_player_provider.dart';
import 'package:nivio/widgets/parental_guide_overlay.dart';
import 'package:nivio/services/torrent/torrent_stream_service.dart';
import 'package:nivio/services/anime_filler_service.dart';
import 'package:nivio/services/discord_rpc_service.dart';
import 'package:nivio/services/anime_tracking_coordinator.dart';
import 'package:nivio/services/simkl_auth_service.dart';
import 'package:nivio/providers/anime_tracking_provider.dart';
import 'package:nivio/models/anime_tracking_models.dart';
import 'package:nivio/models/watchlist_item.dart';
import 'package:nivio/widgets/anime_brand_logos.dart';
import 'dart:math' as math;
import 'package:nivio/services/media_session_service.dart';
import 'package:nivio/services/trailer_stream_resolver.dart';

class PlayerScreen extends ConsumerStatefulWidget {
  final int mediaId;
  final int season;
  final int episode;
  final String? mediaType;
  final int? providerIndex;
  final String? watchPartyCode;
  final WatchPartyRole? watchPartyRole;
  final String? localPath;
  // When set, play a still-downloading item (torrent via rqbit, or the source
  // URL for direct/HLS) so it can be watched while it downloads.
  final String? downloadStreamId;
  final String? directStreamUrl;
  final String? directStreamTitle;
  final bool isLive;
  // Optional Referer for gated direct streams (e.g. live sports CDNs).
  final String? directStreamReferer;
  // A trailer (TMDB site + key, e.g. YouTube + video id), resolved by
  // TrailerStreamResolver. Plays like a direct stream: nothing is saved.
  final String? trailerSite;
  final String? trailerKey;

  const PlayerScreen({
    super.key,
    required this.mediaId,
    required this.season,
    required this.episode,
    this.mediaType,
    this.providerIndex,
    this.watchPartyCode,
    this.watchPartyRole,
    this.localPath,
    this.downloadStreamId,
    this.directStreamUrl,
    this.directStreamTitle,
    this.isLive = false,
    this.directStreamReferer,
    this.trailerSite,
    this.trailerKey,
  });

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

/// One rendition listed in an HLS master playlist. [info] is its
/// #EXT-X-STREAM-INF line; [audioGroup] its AUDIO="…" group, if any.
typedef _HlsVariant = ({
  String url,
  int height,
  int bandwidth,
  String info,
  String? audioGroup,
});

/// A separate audio rendition (#EXT-X-MEDIA:TYPE=AUDIO) of an HLS master.
typedef _HlsAudio = ({
  String url,
  String group,
  String? language,
  String name,
  bool isDefault,
});

typedef _StreamProbe = ({
  bool ok,
  int? status,
  List<_HlsVariant>? variants,
  List<_HlsAudio> hlsAudio,
  List<int> videoHeights,
  List<String> audioTracks,
});

class _StreamProbeFailure implements Exception {
  const _StreamProbeFailure(this.status);

  final int? status;
  bool get rateLimited => status == HttpStatus.tooManyRequests;

  @override
  String toString() {
    if (rateLimited) {
      return 'Server is rate limiting this stream (HTTP 429). Try another stream or refresh later.';
    }
    return status == null
        ? 'Couldn’t reach the stream.'
        : 'The stream server returned HTTP $status.';
  }
}

class _PlayerScreenState extends ConsumerState<PlayerScreen>
    with WidgetsBindingObserver, TickerProviderStateMixin {
  WatchHistoryService? _cachedHistoryService;
  SearchResult? _cachedMedia;
  StateController<bool>? _cachedPlayerActiveNotifier;
  TorrentStreamService? _cachedTorrentService;
  int? _resolvedMalId;
  int? _lastTrackingSyncedEpisode;

  Future<void> _loadSubtitleDelay() async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      _subtitleDelayMs = prefs.getInt('subtitle_delay_${widget.mediaId}') ?? 0;
    });
  }

  void _updateSubtitleDelay(int change) async {
    setState(() {
      _subtitleDelayMs += change;
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('subtitle_delay_${widget.mediaId}', _subtitleDelayMs);
    
    if (_player.platform is NativePlayer) {
      await (_player.platform as NativePlayer).setProperty('sub-delay', '${_subtitleDelayMs / 1000.0}');
    }
  }

  Future<void> _updateSubtitleScalingForPip(bool isPip) async {
    if (_player.platform is NativePlayer) {
      try {
        final np = _player.platform as NativePlayer;
        final fontSize = ref.read(subtitleFontSizeProvider);
        final baseScale = fontSize / 18.0;
        final scale = isPip ? (baseScale * 0.45) : baseScale;
        await np.setProperty('sub-ass-override', 'scale');
        await np.setProperty('sub-scale', '$scale');
      } catch (e) {
        appDebugLog('Failed to update subtitle scale for PiP: $e');
      }
    }
  }

  void _syncPipPlayingState([bool? isPlaying]) {
    if (!Platform.isAndroid) return;
    try {
      final playing = isPlaying ?? _player.state.playing;
      unawaited(SimplePip().setIsPlaying(playing).catchError((_) => false));
    } catch (_) {}
  }

  Future<void> _setAutoPipEnabled(bool enabled) async {
    try {
      if (Platform.isAndroid) {
        await SimplePip().setAutoPipMode(
          aspectRatio: const (16, 9),
          autoEnter: enabled,
        );
      } else if (Platform.isIOS) {
        await IosVideoOutput.instance.setAutoPip(_player, enabled);
      }
    } catch (error) {
      appDebugLog('Could not update automatic PiP: $error');
    }
  }

  Future<void> _syncAutoPipAvailability() {
    if (!mounted || _isDisposing || _isDeactivated) {
      return Future<void>.value();
    }
    return _setAutoPipEnabled(
      !_showPlaybackLoading &&
          _error == null &&
          !_streamPickerOpen &&
          !_serverOverlayOpen &&
          ref.read(pipOnLostVisibilityProvider),
    );
  }

  void _guardVideoControllerWid(VideoController controller) {
    if (!Platform.isAndroid) return;
    controller.platform.future.then((platform) {
      if (platform is AndroidVideoController) {
        platform.wid.removeListener(platform.widListener);
        platform.wid.addListener(() {
          if (_useHdrSurface) {
            appDebugLog(
              '🛡️ [HDR_GUARD] AndroidVideoController wid changed (${platform.wid.value}) '
              'but HDR surface is active — ignoring hijack',
            );
            return;
          }
          platform.widListener();
        });
      }
    }).catchError((_) {});
  }

  static const List<String> _displayFitOrder = [
    'bestFit',
    'fitScreen',
    'fill',
    'none',
  ];
  static const Map<String, BoxFit> _displayFitOptions = {
    'bestFit': BoxFit.contain,
    'fitScreen': BoxFit.cover,
    'fill': BoxFit.fill,
    'none': BoxFit.none,
  };
  static const Map<String, String> _displayFitLabels = {
    'bestFit': 'Best Fit',
    'fitScreen': 'Fit Screen',
    'fill': 'Fill',
    'none': 'None',
  };

  late final Player _player;
  late final VideoController _videoController;
  final List<StreamSubscription> _subscriptions = [];
  StreamResult? _streamResult;
  bool _isLoading = true;
  PlaybackStartup? _playbackStartup;
  int? _previousTorrentId;
  bool _openingTorrent = false;
  bool get _showPlaybackLoading =>
      _isLoading || (_playbackStartup?.waitingForPlayback ?? false);
  String? _error;
  Timer? _progressTimer;
  String _currentProvider = '';
  int _retryCount = 0;
  int _currentProviderIndex = 0;
  StreamDiscovery? _streamDiscovery;
  StreamChoice? _lastStreamChoice;
  int _autoStreamAttempts = 0;
  Stopwatch? _streamSelectionClock;
  _StreamProbe? _firstReachableProbe;
  final _metadataProbes = Expando<({DateTime checkedAt, _StreamProbe probe})>();
  bool _streamPickerOpen = false;
  // Set while Autoplay searches behind the loading screen; completing it
  // stops Autoplay and opens the picker instead.
  Completer<void>? _autoplayInterrupt;
  String _autoplayPickerLabel = 'Choose stream';
  bool _serverOverlayOpen = false;

  /// IPTV, sports and trailers: a fixed stream with no media behind it, so no
  /// history, picker, episodes or tracking.
  bool get _isDirectStream =>
      widget.directStreamUrl != null || widget.trailerKey != null;

  /// A trailer's separate audio stream (YouTube serves sound apart from
  /// picture above 360p) and the User-Agent its URLs were issued for.
  String? _trailerAudioUrl;
  String? _trailerUserAgent;

  /// The detail page's selected media, put back when a trailer closes (it's
  /// cleared while the trailer plays so nothing is recorded against it).
  (StateController<SearchResult?>, SearchResult?)? _restoreSelectedMedia;

  bool get _usesStreamPicker {
    if (_isDirectStream ||
        widget.localPath != null ||
        widget.downloadStreamId != null) {
      return false;
    }
    // Watch party participants play the source the host picked, unless
    // they turned that off and choose their own.
    if (widget.watchPartyCode != null &&
        _resolvedWatchPartyRole != WatchPartyRole.host) {
      return !ref.read(watchPartyFollowHostSourceProvider);
    }
    return widget.providerIndex == null;
  }
  static const int _maxRetries = 3;
  final FocusNode _focusNode = FocusNode();
  final GlobalKey<CustomPlayerControlsState> _controlsKey = GlobalKey<CustomPlayerControlsState>();
  final GlobalKey _ambientCaptureKey = GlobalKey(debugLabel: 'ambientCapture');
  bool _showNextEpisodeButton = false;
  bool _nextEpisodeDismissed = false;
  Timer? _nextEpisodeTimer;
  int? _nextEpisodeCountdown;
  final Map<int, StreamResult> _prefetchedStreams = {};
  Map<int, Future<StreamResult?>>? _runningFetchers;
  bool _isPrefetching = false;
  // False until the first stream is attached to the player; watch-party sync
  // waits for it.
  bool _streamAttached = false;
  bool _reclaimedPlayback = false;
  bool _isManualProviderSwitch = false;
  Future<void>? _prepareProvidersFuture;
  // True when playing a still-downloading item (torrent rqbit stream or a direct
  // source URL).
  bool _isDownloadStream = false;
  // Binge Mode (torrents only): per-player-session. When on, the next episode
  // auto-advances without the picker, reusing the remembered release group.
  bool _bingeMode = false;
  String? _bingeGroup; // remembered release group, shown on the up-next card
  List<SkipTime> _skipTimes = [];

  /// Intro/outro taken from the file's own chapters (e.g. "Opening" and
  /// "Ending" in many anime releases). Timed to this exact file, so when
  /// present they replace the online AniSkip/TheIntroDB times entirely.
  List<SkipTime> _chapterSkipTimes = [];

  List<SkipTime> get _activeSkipTimes =>
      _chapterSkipTimes.isNotEmpty ? _chapterSkipTimes : _skipTimes;
  bool _isFetchingSkipTimes = false;
  AnimeFillerData _fillerData = const AnimeFillerData();
  bool _isFetchingFillerData = false;
  bool _isInIntroSegment = false;
  bool _isInOutroSegment = false;
  int _currentEpisode = 0;
  String? _selectedAudioOverride;
  bool _isInFullscreen = false;
  Duration? _resumePosition;
  WatchHistory? _currentHistory;
  
  bool _useNativePlayer = false;
  String? _nativeUrl;
  Duration _nativePosition = Duration.zero;
  Duration _nativeDuration = Duration.zero;
  bool _isNativePlaying = true;
  bool _isPipMode = false;
  final GlobalKey<_DummyState> _kwikPlayerKey = GlobalKey<_DummyState>();

  // Effective local file to play: either the explicit widget.localPath, or a
  // completed download discovered for this media. When set, playback is offline.
  String? _effectiveLocalPath;
  // ignore: unused_field
  String _localAudioLang = 'English';

  bool _arePlayerControlsVisible = true;
  String? _openTopActionMenuId;
  String _selectedDisplayFitKey = 'bestFit';
  bool _transferredToMiniPlayer = false; // When true, dispose skips player.dispose()
  bool _isDisposing = false; // Track disposal state to prevent ref usage
  bool _videoDetached = false; // When true, Video widget is replaced with black box before mini player handoff
  DateTime _lastDiscordSync = DateTime.fromMillisecondsSinceEpoch(0);
  Duration _lastDiscordPos = Duration.zero;
  final ValueNotifier<bool> _fullscreenTopBarVisibleNotifier = ValueNotifier(
    false,
  );
  OverlayEntry? _fullscreenTopBarOverlayEntry;

  // Notifier so overlay updates inside BetterPlayer fullscreen
  final ValueNotifier<_NextEpState> _nextEpNotifier = ValueNotifier(
    _NextEpState(show: false, countdown: null),
  );
  OverlayEntry? _nextEpOverlayEntry;
  OverlayEntry? _trackingPromptOverlayEntry;
  bool _trackingPromptDismissed = false;
  
  int _subtitleDelayMs = 0;

  SeasonData? _currentSeasonData;
  WatchPartyServiceSupabase? _watchPartyService;
  WatchPartySession? _watchPartySession;
  StreamSubscription<WatchPartyPlaybackState>? _watchPartyPlaybackSub;
  StreamSubscription<WatchPartySession?>? _watchPartySessionSub;
  StreamSubscription<String>? _watchPartyErrorSub;
  Timer? _watchPartyHostSyncTimer;
  WatchPartyPlaybackState? _pendingWatchPartyPlayback;
  bool _isApplyingWatchPartyState = false;
  DateTime? _lastWatchPartyBroadcastAt;
  bool _isPartyRouteSyncInFlight = false;

  static const Duration _watchPartyHostProgressInterval = Duration(
    milliseconds: 1800,
  );
  static const Duration _watchPartyHostPeriodicSyncInterval = Duration(
    seconds: 3,
  );

  static const int _watchPartyDriftThresholdMs = 1200;
  String? _loadingMessage;

  final GlobalKey<ScaffoldMessengerState> _messengerKey =
      GlobalKey<ScaffoldMessengerState>();
  ScaffoldMessengerState get _messenger =>
      _messengerKey.currentState ?? ScaffoldMessenger.of(context);

  // —— [STUCK_DEBUG] watchdog for "server loads but playback never leaves 0:00" ——
  Timer? _stuckWatchdog;
  DateTime? _openStartedAt; // when _player.open() returned for the current load
  bool _sawFirstFrame = false; // set once playback is ready
  bool _stuckReported = false; // one stuck report per load

  Future<void> _openPlaybackMedia(
    Media media, {
    PlaybackStartup? startup,
  }) async {
    if (startup != null) {
      setState(() {
        startup.startOpening();
        _loadingMessage = null;
      });
    }
    await _player.open(media, play: true);
    if (startup == null ||
        !mounted ||
        _isDeactivated ||
        !identical(startup, _playbackStartup)) {
      return;
    }
    startup.openReturned();
    _updatePlaybackStartup();
  }

  void _updatePlaybackStartup() {
    final startup = _playbackStartup;
    if (startup == null || !startup.waitingForPlayback || _error != null) return;
    final stage = startup.stage;
    startup.update(_player.state);
    if (stage == startup.stage) return;

    if (startup.stage == PlaybackStartupStage.started) {
      _markPlaybackStarted(_player.state.position);
      unawaited(_syncAutoPipAvailability());
    }
    setState(() {});
  }

  void _markPlaybackStarted(Duration position) {
    if (_sawFirstFrame) return;
    _sawFirstFrame = true;
    _stuckWatchdog?.cancel();
    final ms = _openStartedAt == null
        ? '?'
        : DateTime.now().difference(_openStartedAt!).inMilliseconds;
    appDebugLog(
      '▶️ [STUCK_DEBUG] PlayerScreen#$_sid playback ready for "$_currentProvider" '
      'after ${ms}ms (pos=$position)${_stuckReported ? ' (recovered)' : ''}',
    );
  }

  /// Called right after a successful direct-stream _player.open(). Arms a timer
  /// that fires if the position is still 0:00 after a grace period, and logs the
  /// full player state so we can tell which anime servers open but never play.
  void _startStuckWatchdog({VoidCallback? onAutomaticFailure}) {
    _stuckWatchdog?.cancel();
    _openStartedAt = DateTime.now();
    final startedAt = _openStartedAt;
    _stuckReported = false;
    if (_sawFirstFrame) return;

    void snapshot(String tag) {
      final s = _player.state;
      final vp = s.videoParams;
      appDebugLog(
        '⏱️ [STUCK_DEBUG] PlayerScreen#$_sid $tag — provider="$_currentProvider" '
        'pos=${s.position} dur=${s.duration} buffer=${s.buffer} '
        'playing=${s.playing} buffering=${s.buffering} completed=${s.completed} '
        'width=${vp.w} height=${vp.h} dw=${vp.dw} dh=${vp.dh} '
        'videoTracks=${s.tracks.video.length} audioTracks=${s.tracks.audio.length} '
        'url=${_streamResult?.url}',
      );
    }

    // Two checks: an early one (server never even started) and a later one.
    _stuckWatchdog = Timer(const Duration(seconds: 8), () {
      if (!mounted || _isDeactivated) return;
      if (_sawFirstFrame) return;
      _stuckReported = true;
      snapshot('STUCK at 0:00 after 8s');
      // Autoplay used to drop its pick here, so slow starters (a 29 GB REMUX
      // still reading its index, an HLS master opening its renditions) were
      // thrown away while the same stream picked by hand played. It now gets
      // the patience of a hand-picked stream (see below).

      // If a torrent stream is stuck at 0:00, rqbit may have finished hash-checking/connecting.
      // Re-trigger open() so mpv re-connects to the localhost stream endpoint.
      if (_currentProvider == 'Nivio Torrents' && _streamResult != null) {
        appDebugLog('🔄 [STUCK_DEBUG] Torrent stream stuck at 0:00 — reloading player stream...');
        unawaited(_openPlaybackMedia(
          Media(_streamResult!.url, httpHeaders: _streamResult!.headers),
          startup: _playbackStartup,
        ));
      }

      // Re-check once more a few seconds later to distinguish "slow" from "dead".
      _stuckWatchdog = Timer(const Duration(seconds: 7), () {
        if (!mounted || _isDeactivated || _openStartedAt != startedAt) return;
        if (_sawFirstFrame) {
          appDebugLog('✅ [STUCK_DEBUG] PlayerScreen#$_sid recovered — playback started late for "$_currentProvider"');
        } else {
          snapshot('STILL STUCK at 0:00 after 15s (server likely dead — user must switch)');
          if (onAutomaticFailure != null) {
            // Nothing recognised yet (no audio or video track): the server
            // isn't answering, so Autoplay tries its next pick.
            if (_playbackStartup?.stage != PlaybackStartupStage.buffering) {
              onAutomaticFailure();
              return;
            }
            // Connected and buffering, just slow: give it until 40 s.
            _stuckWatchdog = Timer(const Duration(seconds: 25), () {
              if (!mounted || _isDeactivated || _openStartedAt != startedAt) return;
              if (_sawFirstFrame) return;
              snapshot('Autoplay pick still buffering after 40s — trying the next one');
              onAutomaticFailure();
            });
            return;
          }
          if (_currentProvider == 'Nivio Torrents' && _streamResult != null) {
            unawaited(_openPlaybackMedia(
              Media(_streamResult!.url, httpHeaders: _streamResult!.headers),
              startup: _playbackStartup,
            ));
          } else if (_playbackStartup?.stage == PlaybackStartupStage.opening) {
            setState(() {
              _error = 'Playback could not start. Try another stream.';
              _isLoading = false;
            });
            unawaited(_player.stop());
          }
        }
      });
    });
  }

  // —— [CW_DEBUG] diagnostics for the continue-watching replay failure ——
  // Short id so logs from overlapping PlayerScreen instances can be told apart.
  late final String _sid = (identityHashCode(this) & 0xFFFF).toRadixString(16);
  static String _hash(Object? o) =>
      o == null ? 'null' : (identityHashCode(o) & 0xFFFF).toRadixString(16);
  // Set between deactivate() and dispose(). A deactivated State is still
  // `mounted`, so stream callbacks keep running and ref.read() throws.
  bool _isDeactivated = false;
  DateTime? _deactivatedAt;
  final Set<String> _zombieLogged = {};

  /// Returns true (and logs once per source) when a callback fires on a
  /// deactivated-but-not-disposed State.
  bool _isZombieCallback(String source) {
    if (!_isDeactivated) return false;
    if (_zombieLogged.add(source)) {
      final ageMs = _deactivatedAt == null
          ? '?'
          : DateTime.now().difference(_deactivatedAt!).inMilliseconds;
      appDebugLog(
        '🧟 [CW_DEBUG] PlayerScreen#$_sid ZOMBIE: "$source" fired ${ageMs}ms after '
        'deactivate() but dispose() has not run (player=${_hash(_player)}, '
        'transferredToMini=$_transferredToMiniPlayer). Skipping to avoid ref.read on '
        'a deactivated element. Further "$source" hits are silenced.',
      );
    }
    return true;
  }

  @override
  void deactivate() {
    _isDeactivated = true;
    _deactivatedAt = DateTime.now();
    appDebugLog(
      '🧪 [CW_DEBUG] PlayerScreen#$_sid deactivate() — media=${widget.mediaId} '
      'E$_currentEpisode transferredToMini=$_transferredToMiniPlayer '
      'player=${_hash(_player)} subs=${_subscriptions.length} '
      'progressTimerActive=${_progressTimer?.isActive}',
    );
    // A popped route is deactivated, then disposed at the end of the frame.
    // If that frame aborts (the debug semantics assertions), dispose() never
    // runs and a player that was NOT handed to the mini player keeps playing
    // in the background, so it's silenced here; dispose() still releases it.
    //
    // But the player is also deactivated when it only moves in the tree and
    // is activated again in the same frame: the route's page sits under a
    // GlobalKey, and the page transition's wrappers (zoom/snapshot) come and
    // go around it, e.g. when the route settles or the window is resized for
    // fullscreen. Stopping then left a black player at 0:00 and a dead
    // progress timer. So only a deactivation that lasts to the end of the
    // frame counts.
    if (!_transferredToMiniPlayer) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Re-activated (only moved), handed to the mini player, or already
        // disposed (dispose() releases the player itself).
        if (!mounted || !_isDeactivated || _transferredToMiniPlayer) return;
        _silenceDeactivatedPlayer();
      });
      WidgetsBinding.instance.ensureVisualUpdate();
    }
    super.deactivate();
  }

  void _silenceDeactivatedPlayer() {
    _progressTimer?.cancel();
    _nextEpisodeTimer?.cancel();
    try {
      _player.stop();
      appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid deactivated past the frame: stopped player=${_hash(_player)} (not handed to mini player)');
    } catch (e) {
      appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid deactivated past the frame: stop failed: $e');
    }
  }

  @override
  void activate() {
    super.activate();
    _isDeactivated = false;
    _deactivatedAt = null;
    appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid activate() (re-inserted into tree)');
  }

  bool _isAnimeMedia(SearchResult? media) {
    if (media == null) return false;
    if (media.mediaType == 'anime') return true;
    return false;
  }

  // Automatic fallback order for the current run: the start provider, then
  // every other provider (those after it, then wrapping round to those before
  // it). The wrap matters: a saved preferredProviderIndex is a raw index into
  // the *dynamic* anime server list, so starting at 4 must still reach 0–3.
  // Nivio Torrents is never chosen automatically (it opens the picker).
  List<int> _providerOrder = const [];
  int _providerOrderPos = 0;

  void _startProviderOrder(int start) {
    final media = ref.read(selectedMediaProvider) ?? _cachedMedia;
    final isAnime = _isAnimeMedia(media);
    final service = ref.read(streamingServiceProvider);
    final total = _maxProviders;
    _providerOrder = [
      start,
      for (var k = 1; k < total; k++)
        if (service.getProviderName((start + k) % total, isAnime: isAnime) !=
            'Nivio Torrents')
          (start + k) % total,
    ];
    _providerOrderPos = 0;
    appDebugLog('🔁 [FLOW] Provider fallback order: $_providerOrder');
  }

  // Streams that didn't come from a fallback run (prefetched episode, preloaded
  // audio) or a manual switch can leave the plan out of step; restart it here.
  void _ensureProviderOrder() {
    if (_providerOrderPos >= _providerOrder.length ||
        _providerOrder[_providerOrderPos] != _currentProviderIndex) {
      _startProviderOrder(_currentProviderIndex);
    }
  }

  bool get _hasNextProvider {
    _ensureProviderOrder();
    return _providerOrderPos + 1 < _providerOrder.length;
  }

  void _advanceProvider() {
    if (!_hasNextProvider) return;
    _providerOrderPos++;
    _currentProviderIndex = _providerOrder[_providerOrderPos];
  }

  int get _maxProviders {
    final media = ref.read(selectedMediaProvider) ?? _cachedMedia;
    final streamingService = ref.read(streamingServiceProvider);
    return streamingService.totalProvidersFor(isAnime: _isAnimeMedia(media));
  }

  /// Player screens currently alive (the next episode's opens before the old
  /// one is disposed).
  static int _liveScreens = 0;
  // Mini-player handoffs can reuse a native player on another screen.
  static final _originalAudioDrivers = Expando<String>();
  static final _activeDolbyRoutes = Expando<DolbyAudioRoute>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSubtitleDelay();
    ScreenWakeLock.acquire(this);
    _liveScreens++;

    // Pre-cache providers to prevent using ref after widget disposal in dispose() or in microtasks
    _cachedHistoryService = ref.read(watchHistoryServiceProvider);
    // Trailers and live channels play outside the title's watch history.
    _cachedMedia = _isDirectStream ? null : ref.read(selectedMediaProvider);
    _cachedPlayerActiveNotifier = ref.read(isPlayerActiveProvider.notifier);
    _cachedTorrentService = ref.read(torrentStreamServiceProvider);
    final cachedActiveNotifier = _cachedPlayerActiveNotifier;

    // Signal to the rest of the app that the player is active
    if (cachedActiveNotifier != null) {
      Future.microtask(() {
        cachedActiveNotifier.state = true;
      });
    }

    // Check if the mini player has an active player we can reclaim
    // (user tapped expand on mini player or navigated back to same media)
    final miniPlayerState = ref.read(miniPlayerProvider);
    final miniInfo = miniPlayerState.mediaInfo;
    appDebugLog(
      '🧪 [CW_DEBUG] PlayerScreen#$_sid initState — media=${widget.mediaId} '
      'S${widget.season}E${widget.episode} type=${widget.mediaType} '
      'providerIndex=${widget.providerIndex} | mini: active=${miniPlayerState.isActive} '
      'player=${_hash(miniPlayerState.player)} ctrl=${_hash(miniPlayerState.videoController)} '
      'miniMedia=${miniInfo?.mediaId} S${miniInfo?.season}E${miniInfo?.episode} '
      '| selectedMedia=${ref.read(selectedMediaProvider)?.id}',
    );
    if (miniPlayerState.isActive && miniPlayerState.player != null) {
      appDebugLog(
        '🧪 [CW_DEBUG] PlayerScreen#$_sid RECLAIMING mini player '
        '(same media: ${miniInfo?.mediaId == widget.mediaId && miniInfo?.episode == widget.episode}) '
        '— mini overlay may still have a Video on ctrl=${_hash(miniPlayerState.videoController)}',
      );
      _player = miniPlayerState.player!;
      _videoController = miniPlayerState.videoController!;
      _guardVideoControllerWid(_videoController);
      _streamAttached = true;
      _reclaimedPlayback = true;
      final miniNotifier = ref.read(miniPlayerProvider.notifier);
      Future.microtask(() {
        miniNotifier.reclaim();
      });
    } else {
      final logDolbyFallback =
          AppPlatform.supportsDolbyPassthrough &&
          ref.read(dolbyPassthroughProvider);
      _player = Player(
        configuration: PlayerConfiguration(
          logLevel: logDolbyFallback ? MPVLogLevel.v : MPVLogLevel.error,
        ),
      );
      _videoController = VideoController(
        _player,
        configuration: Platform.isIOS
            // iOS: mpv draws into a native display layer (IosVideoOutput).
            ? IosVideoOutput.controllerConfiguration
            : VideoControllerConfiguration(
                // Linux too: the desktop app uses a patched media_kit_video
                // (packages/vendor/media_kit_video) whose GPU output works
                // with Flutter 3.38+; it falls back to software by itself.
                enableHardwareAcceleration: true,
                // Android ships mpvlibAndroid's mpv (see android/app/build.gradle.kts),
                // whose libplacebo renderer tone-maps HDR far better and runs the
                // hdr-toys shaders (see HdrToneMapping).
                vo: Platform.isAndroid ? 'gpu-next' : null,
              ),
      );
      unawaited(IosVideoOutput.instance.prepare(_player));
      _guardVideoControllerWid(_videoController);
      appDebugLog(
        '🧪 [CW_DEBUG] PlayerScreen#$_sid created NEW player=${_hash(_player)} ctrl=${_hash(_videoController)}',
      );
    }

    // Register event listeners via stream subscriptions
    _setupPlayerStreams();

    // Hardware / Bluetooth media buttons and OS media overlay controls.
    MediaSessionService.instance.attach(
      owner: this,
      player: _player,
      metadata: _mediaSessionMetadata(),
      seekStep: Duration(seconds: ref.read(seekDurationProvider)),
    );

    if (Platform.isAndroid) {
      unawaited(() async {
        try {
          const MethodChannel('puntito.simple_pip_mode').setMethodCallHandler((call) async {
            if (call.method == 'onPipEntered') {
              setState(() => _isPipMode = true);
              _updateSubtitleScalingForPip(true);
              _syncPipPlayingState();
            } else if (call.method == 'onPipExited') {
              setState(() => _isPipMode = false);
              _updateSubtitleScalingForPip(false);
              _syncPipPlayingState();
            } else if (call.method == 'onPipAction') {
              final String arg = call.arguments as String;
              final actionStr = arg.toLowerCase();
              if (actionStr == 'play') {
                _player.play();
              } else if (actionStr == 'pause') {
                _player.pause();
              } else if (actionStr == 'next' || actionStr == 'forward') {
                final pos = _player.state.position;
                final dur = _player.state.duration;
                final step = ref.read(seekDurationProvider);
                final newPos = pos + Duration(seconds: step);
                _player.seek(newPos > dur ? dur : newPos);
              } else if (actionStr == 'previous' || actionStr == 'rewind') {
                final pos = _player.state.position;
                final step = ref.read(seekDurationProvider);
                final newPos = pos - Duration(seconds: step);
                _player.seek(newPos < Duration.zero ? Duration.zero : newPos);
              }
            }
          });
          await SimplePip().setPipActionsLayout(PipActionsLayout.mediaWithSeek10);
          if (mounted && !_isDisposing) _syncPipPlayingState();
        } catch (_) {}
      }());
    }
    _currentEpisode = widget.episode;
    _currentProviderIndex = math.max(0, widget.providerIndex ?? 0);
    // If we reclaimed from mini player, the player is already initialized and playing
    if (!miniPlayerState.isActive || miniPlayerState.player == null) {
      _initializePlayer(isRetry: false);
    } else {
      // Player is already playing — just mark as loaded and resume progress tracking
      _streamAttached = true;
      _startProgressTracking();
      setState(() {
        _isLoading = false;
      });
      unawaited(_syncAutoPipAvailability());
    }
    _initializeWatchParty();
    if (!_usesStreamPicker ||
        (miniPlayerState.isActive && miniPlayerState.player != null)) {
      _enterPlaybackLayout();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _focusNode.requestFocus();
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (_isDisposing) return;
    if (state == AppLifecycleState.resumed) ScreenWakeLock.acquire(this);
    final pauseOnLost = ref.read(pauseOnLostVisibilityProvider);
    if (pauseOnLost && !_isPipMode) {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.inactive ||
          state == AppLifecycleState.hidden) {
        if (_useNativePlayer) {
          _kwikPlayerKey.currentState?.pause();
        } else {
          _player.pause();
        }
      }
    }
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    if (!Platform.isAndroid || !mounted) return;
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    if (view != null) {
      final physicalSize = view.physicalSize;
      final dpr = view.devicePixelRatio;
      final width = physicalSize.width / (dpr > 0 ? dpr : 1);
      final height = physicalSize.height / (dpr > 0 ? dpr : 1);
      final isSmall = width < 500 && height < 400;
      if (isSmall != _isPipMode) {
        setState(() {
          _isPipMode = isSmall;
        });
        _updateSubtitleScalingForPip(isSmall);
        _syncPipPlayingState();
      }
    }
  }

  Future<void> _trackInitialPlay() async {
    if (_isDirectStream) return;
    final media = ref.read(selectedMediaProvider);
    if (media == null) return;
    
    final historyService = ref.read(watchHistoryServiceProvider);
    final existing = await historyService.getHistory(widget.mediaId);
    
    bool needsUpdate = false;
    if (existing == null || existing.progressPercent <= 0) {
      needsUpdate = true;
    } else if ((media.mediaType == 'tv' || media.mediaType == 'anime') && (existing.currentSeason != widget.season || existing.currentEpisode != _currentEpisode)) {
      needsUpdate = true;
    }

    if (needsUpdate) {
      await historyService.updateProgress(
        tmdbId: widget.mediaId,
        mediaType: media.mediaType,
        title: media.title ?? media.name ?? 'Unknown',
        posterPath: media.posterPath ?? media.backdropPath,
        currentSeason: widget.season,
        currentEpisode: _currentEpisode,
        totalSeasons: 1,
        totalEpisodes: null,
        lastPosition: const Duration(seconds: 1),
        totalDuration: const Duration(minutes: 120),
      );
    }

    // If already in Plan to Watch, automatically promote to Watching on start
    if (_isAnimeMedia(media)) {
      final watchlistService = ref.read(watchlistServiceProvider);
      final watchItem = watchlistService.getItem(widget.mediaId);
      if (watchItem != null && watchItem.watchStatus == WatchStatus.planning) {
        watchlistService.updateWatchStatus(
          widget.mediaId,
          WatchStatus.watching,
          currentEpisode: _currentEpisode,
        );
        ref.read(watchlistRefreshProvider.notifier).refresh();
        unawaited(
          AnimeTrackingCoordinator.instance.syncWatchStatus(
            anilistId: media.id,
            malId: media.malId ?? _resolvedMalId,
            status: WatchStatus.watching,
            episode: _currentEpisode,
          ),
        );
      }

      unawaited(_checkAndPromptTrackingIfNeeded());
    }
  }

  // ────────────────── Keyboard shortcuts ──────────────────
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // On TV the D-pad is handled by CustomPlayerControls. Keys only get here
    // when focus is outside the controls (e.g. on Skip Intro), so hand them
    // over: arrows there seek / show the controls instead of doing nothing.
    if (AppPlatform.isTv) {
      final controls = _controlsKey.currentState;
      if (controls != null) return controls.handleTvKey(event);
      // No controls yet (loading / error screen): the first arrow press
      // moves onto that screen's buttons, starting with the back arrow.
      final arrow = event.logicalKey == LogicalKeyboardKey.arrowUp ||
          event.logicalKey == LogicalKeyboardKey.arrowDown ||
          event.logicalKey == LogicalKeyboardKey.arrowLeft ||
          event.logicalKey == LogicalKeyboardKey.arrowRight;
      if (arrow && node.hasPrimaryFocus) {
        node.nextFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (_showPlaybackLoading || _player.state.duration == Duration.zero) {
      return KeyEventResult.ignored;
    }

    // Disable player keybinds when an editable text field (e.g. chat, search) has focus
    final primaryFocus = FocusManager.instance.primaryFocus;
    if (primaryFocus != null && primaryFocus != node) {
      final context = primaryFocus.context;
      if (context != null) {
        final isTextInput = context.widget is EditableText ||
            context.widget is TextField ||
            context.findAncestorWidgetOfExactType<EditableText>() != null ||
            context.findAncestorWidgetOfExactType<TextField>() != null;
        if (isTextInput) {
          return KeyEventResult.ignored;
        }
      }
    }

    switch (event.logicalKey) {
      case LogicalKeyboardKey.space:
      case LogicalKeyboardKey.keyK:
        if (_player.state.playing) {
          _player.pause();
        } else {
          _player.play();
        }
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowLeft:
      case LogicalKeyboardKey.keyJ:
        final pos = _player.state.position;
        final step = ref.read(seekDurationProvider);
        _player.seek(
          pos - Duration(seconds: step) < Duration.zero
              ? Duration.zero
              : pos - Duration(seconds: step),
        );
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowRight:
      case LogicalKeyboardKey.keyL:
        final pos = _player.state.position;
        final dur = _player.state.duration;
        final step = ref.read(seekDurationProvider);
        final newPos = pos + Duration(seconds: step);
        _player.seek(newPos > dur ? dur : newPos);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyM:
        final vol = _player.state.volume;
        _setPlaybackVolume(vol > 0 ? 0 : 100);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        final vol = _player.state.volume;
        _setPlaybackVolume((vol + 10).clamp(0.0, 100.0));
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowDown:
        final vol = _player.state.volume;
        _setPlaybackVolume((vol - 10).clamp(0.0, 100.0));
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  Future<void> _configureDolbyPassthrough(NativePlayer mpv, double speed) async {
    var route = ref.read(dolbyPassthroughProvider) && speed == 1.0
        ? await AppPlatform.dolbyAudioRoute()
        : null;
    if (!mounted || _isDeactivated) return;
    if (route != null &&
        Platform.isAndroid &&
        !AppPlatform.isTv &&
        await mpv.getProperty('options/audiotrack-raw-passthrough') != 'yes') {
      route = null;
    }
    if (!mounted || _isDeactivated) return;
    if (route == null) {
      await _usePcmAudio(mpv);
      return;
    }

    final previousRoute = _activeDolbyRoutes[mpv];
    if (route.driver != previousRoute?.driver) {
      _originalAudioDrivers[mpv] ??= await mpv.getProperty('options/ao');
      if (!mounted || _isDeactivated) return;
      await mpv.setProperty('ao', route.driver);
    }
    _activeDolbyRoutes[mpv] = route;
    await mpv.setProperty(
      'audio-spdif',
      _player.state.volume > 0 ? route.codecs : '',
    );
  }

  Future<void> _usePcmAudio(NativePlayer mpv) async {
    _activeDolbyRoutes[mpv] = null;
    await mpv.setProperty('audio-spdif', '');
    final previousDriver = _originalAudioDrivers[mpv];
    if (previousDriver != null &&
        mounted &&
        !_isDeactivated &&
        _activeDolbyRoutes[mpv] == null) {
      await mpv.setProperty('ao', previousDriver);
      _originalAudioDrivers[mpv] = null;
    }
  }

  Future<void> _setPlaybackVolume(double volume) async {
    final mpv = _player.platform;
    final changesMute = (volume == 0) != (_player.state.volume == 0);
    await _player.setVolume(volume);
    if (!mounted || _isDeactivated) return;
    if (changesMute && mpv is NativePlayer) {
      final route = _activeDolbyRoutes[mpv];
      if (route == null) return;
      // Software gain can't mute a compressed bitstream. Decode while muted.
      await mpv.setProperty(
        'audio-spdif',
        volume > 0 ? route.codecs : '',
      );
    }
  }

  Future<void> _recoverDolbyAudio(PlayerLog log) async {
    if (!mounted ||
        _isDeactivated ||
        log.prefix != 'cplayer' ||
        log.text.trim() != 'Falling back to PCM output.') {
      return;
    }
    final mpv = _player.platform;
    if (mpv is! NativePlayer || _activeDolbyRoutes[mpv] == null) return;

    // Some mpv builds reinitialize the PCM decoder without waking it up.
    // Clearing this option rebuilds the audio chain and resumes decoding.
    await _usePcmAudio(mpv);
    appDebugLog('[Dolby Audio] Audio output rejected the bitstream. Using PCM.');
  }

  /// Reads the playing file's chapters from mpv and keeps the ones titled
  /// like an opening or ending as skip segments.
  Future<void> _loadChapterSkipTimes(Duration duration) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    try {
      final count =
          int.tryParse(await platform.getProperty('chapter-list/count')) ?? 0;
      final found = <SkipTime>[];
      if (count >= 2) {
        final starts = <double>[];
        final titles = <String>[];
        for (var i = 0; i < count; i++) {
          starts.add(double.tryParse(
                await platform.getProperty('chapter-list/$i/time'),
              ) ??
              -1);
          String title;
          try {
            title = await platform.getProperty('chapter-list/$i/title');
          } catch (_) {
            title = '';
          }
          titles.add(title);
        }
        final total = duration.inMilliseconds / 1000.0;
        for (var i = 0; i < count; i++) {
          final type = _chapterSkipType(titles[i]);
          if (type == null || found.any((s) => s.type == type)) continue;
          final start = starts[i];
          final end = i + 1 < count ? starts[i + 1] : total;
          // Ignore implausible chapters (missing times, or too short/long to
          // be an opening or ending).
          if (start < 0 || end - start < 5 || end - start > 300) continue;
          found.add(SkipTime(
            startTime: Duration(milliseconds: (start * 1000).round()),
            endTime: Duration(milliseconds: (end * 1000).round()),
            type: type,
          ));
        }
      }
      if (!mounted) return;
      appDebugLog(
        '⏭️ [SKIP] ${found.isEmpty ? 'no intro/outro chapters in file' : 'using file chapters (ignoring online skip times): $found'}',
      );
      setState(() => _chapterSkipTimes = found);
    } catch (e) {
      appDebugLog('⏭️ [SKIP] could not read chapters: $e');
    }
  }

  /// 'op' / 'ed' for a chapter title like "Opening", "OP", "Intro",
  /// "Ending", "ED", "Outro", "Credits"; null for anything else.
  static String? _chapterSkipType(String title) {
    final t = title.toLowerCase().trim();
    if (t.isEmpty) return null;
    if (RegExp(r'^(op|opening|intro|introduction)(\s*\d+)?\b').hasMatch(t) ||
        RegExp(r'\b(opening|intro) (song|theme|credits)\b').hasMatch(t)) {
      return 'op';
    }
    if (RegExp(r'^(ed|ending|outro|credits|end credits|closing credits)(\s*\d+)?\b')
            .hasMatch(t) ||
        RegExp(r'\b(ending|outro) (song|theme|credits)\b').hasMatch(t)) {
      return 'ed';
    }
    return null;
  }

  Future<void> _fetchSkipTimes(SearchResult media, int episode) async {
    if (_isFetchingSkipTimes) return;
    _isFetchingSkipTimes = true;
    _skipTimes.clear();
    
    try {
      if (_isAnimeMedia(media)) {
        // Anime - AniSkip
        int? malId = media.malId;
        
        // Fallback for older Watchlist/History items that don't have malId
        if (malId == null) {
          final anilistService = ref.read(aniListServiceProvider);
          if (media.mediaType == 'anime') {
            // New architecture: media.id is the AniList ID
            final details = await anilistService.getAnimeDetails(media.id);
            malId = details.malId;
          } else if ((media.mediaType == 'tv' || media.mediaType == 'anime')) {
            // Old architecture: media.id is the TMDB ID
            final result = await anilistService.getAniListIdFromTMDB(title: media.title ?? media.name ?? '', year: media.firstAirDate?.split('-').first, tmdbId: media.id);
            malId = result?.idMal;
          }
        }
        
        _resolvedMalId = malId;
        if (malId != null) {
          final times = await AniSkipService.getSkipTimes(malId, episode);
          if (mounted) setState(() { _skipTimes = times; });
        }
      } else if ((media.mediaType == 'tv' || media.mediaType == 'anime')) {
        // Normal show - TheIntroDB (v4 public API)
        final times = await TheIntroDBService.getSkipTimes(media.id, widget.season, episode);
        if (mounted) setState(() { _skipTimes = times; });
      } else if (media.mediaType == 'movie') {
        // Movie - TheIntroDB (v4 public API)
        final times = await TheIntroDBService.getMovieSkipTimes(media.id);
        if (mounted) setState(() { _skipTimes = times; });
      }
    } finally {
      if (mounted) _isFetchingSkipTimes = false;
    }
  }

  Future<void> _fetchFillerData(SearchResult media) async {
    if (_isFetchingFillerData) return;
    if (_fillerData.fillerEpisodes.isNotEmpty || _fillerData.mixedEpisodes.isNotEmpty) return;
    _isFetchingFillerData = true;
    try {
      final fillerService = ref.read(animeFillerServiceProvider);
      final data = await fillerService.getFillerData(
        anilistId: media.id,
        title: media.title ?? media.name ?? '',
        malId: media.malId,
      );
      if (mounted) {
        setState(() {
          _fillerData = data;
        });
      }
    } catch (e) {
      appDebugLog('Error fetching filler data: $e');
    } finally {
      if (mounted) _isFetchingFillerData = false;
    }
  }

  // ├────────────────────────────────────────────────────────────────────────────────────────── Player initialization ──────────────────────────────────────────────────────────────────────────────────────────
  List<DeviceOrientation> _playerOrientations = const [];
  bool _enteredPlaybackLayout = false;

  void _enterPlaybackLayout() {
    if (_enteredPlaybackLayout || !(Platform.isAndroid || Platform.isIOS)) {
      return;
    }
    _enteredPlaybackLayout = true;
    unawaited(
      _setPlayerOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]),
    );
    unawaited(
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
    );
  }

  Future<void> _setPlayerOrientations(List<DeviceOrientation> orientations) {
    _playerOrientations = orientations;
    return SystemChrome.setPreferredOrientations(orientations);
  }

  Future<StreamPickerOutcome?> _chooseStream(
    SearchResult media,
    String? preferredQuality,
    String subDub, {
    bool allowAuto = false,
  }) async {
    if (_streamPickerOpen) return null;
    _streamPickerOpen = true;
    try {
      await _syncAutoPipAvailability();
      while (mounted && !_isDeactivated) {
        final settings = await ref.read(streamSelectionSettingsProvider.future);
        if (!mounted || _isDeactivated) return null;
        if (ref.read(enableTorrentsProvider)) {
          return await _chooseTorrentStream(
            media,
            preferredQuality,
            settings,
            allowAuto: allowAuto,
            binge: allowAuto && _bingeMode && _currentEpisode != widget.episode,
          );
        }
        final search = _discoverDirectStreams(
          media, preferredQuality, subDub, settings,
        );
        if (allowAuto && settings.mode != StreamSelectionMode.manual) {
          // Autoplay picks behind the loading screen; the picker only opens
          // if nothing plays or the viewer asks for it.
          final interrupt = _startAutoplay('Choose stream');
          StreamPickerOutcome? automatic;
          try {
            automatic = await Future.any([
              _autoSelectStream(search, settings),
              interrupt.future.then((_) => null),
            ]);
          } catch (error) {
            appDebugLog('Autoplay could not choose a stream: $error');
          } finally {
            _endAutoplay(interrupt);
          }
          if (!mounted || _isDeactivated) return null;
          if (automatic != null && !interrupt.isCompleted) return automatic;
          allowAuto = false;
        }
        final outcome = await DirectStreamPickerSheet.show(
          context,
          search,
          restoreOrientations: _playerOrientations,
        );
        if (!mounted || _isDeactivated) return null;
        if (outcome == null) return const StreamPickerOutcome(dismissed: true);
        if (!outcome.refresh) return outcome;
        allowAuto = false;
        // The picker has detached. Re-query with the updated settings.
        _streamDiscovery?.dispose();
        _streamDiscovery = null;
      }
      return null;
    } finally {
      _streamPickerOpen = false;
      unawaited(_syncAutoPipAvailability());
    }
  }

  Future<StreamPickerOutcome?> _chooseTorrentStream(
    SearchResult media,
    String? preferredQuality,
    StreamSelectionSettings settings, {
    bool allowAuto = false,
    bool binge = false,
    bool Function()? onManualSwitch,
  }) async {
    final streaming = ref.read(streamingServiceProvider);
    final episode = _currentEpisode;
    if (!mounted || _isDeactivated) return null;
    var dismissed = false;
    final autoplay = allowAuto && onManualSwitch == null &&
        ref.read(torrentAutoplayProvider);
    final interrupt = autoplay ? _startAutoplay('Choose torrent') : null;
    try {
      final result = await streaming.fetchTorrentStream(
        media: media,
        season: widget.season,
        episode: episode,
        preferredQuality: preferredQuality,
        context: context,
        binge: binge,
        restoreOrientations: _playerOrientations,
        autoSelect: false,
        autoplay: autoplay,
        autoplayInterrupted: interrupt?.future,
        onAutoplayCommitted: () => _endAutoplay(interrupt),
        onManualSwitch: onManualSwitch,
        onPickerDismissed: () => dismissed = true,
        onStatusUpdate: (status) {
          if (mounted && !_isDeactivated && episode == _currentEpisode && _isLoading) {
            setState(() => _loadingMessage = status);
          }
        },
      );
      return StreamPickerOutcome(result: result, dismissed: dismissed);
    } finally {
      _endAutoplay(interrupt);
    }
  }

  /// Shows the loading screen's picker button while Autoplay searches.
  Completer<void> _startAutoplay(String pickerLabel) {
    _enterPlaybackLayout();
    final interrupt = Completer<void>();
    setState(() {
      _autoplayInterrupt = interrupt;
      _autoplayPickerLabel = pickerLabel;
    });
    return interrupt;
  }

  void _endAutoplay(Completer<void>? interrupt) {
    if (interrupt == null || !identical(_autoplayInterrupt, interrupt)) return;
    if (mounted) {
      setState(() => _autoplayInterrupt = null);
    } else {
      _autoplayInterrupt = null;
    }
  }

  void _openPickerInsteadOfAutoplay() {
    final interrupt = _autoplayInterrupt;
    if (interrupt == null) return;
    if (!interrupt.isCompleted) interrupt.complete();
    setState(() => _autoplayInterrupt = null);
  }

  StreamDiscovery _discoverDirectStreams(
    SearchResult media,
    String? preferredQuality,
    String subDub,
    StreamSelectionSettings settings,
  ) {
    final presetHeight = settings.resolutions.firstOrNull;
    final directQuality =
        preferredQuality ?? (presetHeight == null ? null : '${presetHeight}p');
    final audioLanguage = StreamSelection.pickerAudioPreference(
      ref.read(preferredAudioLanguageProvider),
      savedTrack: _currentHistory?.preferredAudioTrack,
    );
    final String subtitleLanguage = _currentHistory?.preferredSubtitleTrack ??
        ref.read(preferredSubtitleLanguageProvider);
    final current = _streamDiscovery;
    if (current != null && current.episode == _currentEpisode &&
        current.season == widget.season && current.media.id == media.id &&
        current.media.mediaType == media.mediaType &&
        current.selection == settings && current.preferredAudio == audioLanguage &&
        current.preferredSubtitle == subtitleLanguage &&
        current.preferredQuality == directQuality && current.subDub == subDub) {
      return current;
    }

    current?.dispose();
    final search = StreamDiscovery(
      media: media,
      season: widget.season,
      episode: _currentEpisode,
      streaming: ref.read(streamingServiceProvider),
      subDub: subDub,
      preferredQuality: directQuality,
      preferredAudio: audioLanguage,
      preferredSubtitle: subtitleLanguage,
      previous: _lastStreamChoice,
      inspectVideoHeights: (stream) async {
        final probe = await _probeStreamCandidate(
          StreamSource(
            url: stream.url,
            quality: stream.quality,
            isM3U8: stream.isM3U8,
          ),
          _buildPlaybackHeaders(stream.headers),
          readVideoHeights: true,
        );
        if (probe == null || !probe.ok) return const [];
        _metadataProbes[stream] = (checkedAt: DateTime.now(), probe: probe);
        return probe.videoHeights;
      },
      inspectAudioTracks: (stream, cancelled) async {
        final headers = _buildPlaybackHeaders(stream.headers);
        final isMp4 = Uri.tryParse(stream.url)?.path.toLowerCase().endsWith('.mp4') == true;
        if (stream.isM3U8 || isMp4) {
          var cancelledBeforeProbe = false;
          final probe = await Future.any([
            _probeStreamCandidate(
              StreamSource(url: stream.url, quality: stream.quality, isM3U8: stream.isM3U8),
              headers,
              readAudioTracks: true,
            ),
            cancelled.then<_StreamProbe?>((_) {
              cancelledBeforeProbe = true;
              return null;
            }),
          ]);
          if (cancelledBeforeProbe || probe?.status == HttpStatus.tooManyRequests) {
            return const [];
          }
          final tracks = probe?.audioTracks ?? const <String>[];
          if (tracks.any((track) => !StreamSelection.isUnspecifiedAudioLanguage(track))) {
            return tracks;
          }
        }
        return inspectStreamAudioTracks(stream.url, headers, cancelled);
      },
      selection: settings,
    );
    _streamDiscovery = search;
    _autoStreamAttempts = 0;
    _streamSelectionClock = Stopwatch()..start();
    unawaited(search.search());
    return search;
  }

  String _streamBingeKey(SearchResult media) =>
      'stream_selection_binge_${media.mediaType}_${media.id}';

  Future<void> _rememberStreamChoice(SearchResult? media, StreamChoice choice) async {
    _lastStreamChoice = choice;
    if (media == null || media.mediaType == 'movie') return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_streamBingeKey(media), choice.bingeGroup);
  }

  Future<StreamPickerOutcome?> _autoSelectStream(
    StreamDiscovery search,
    StreamSelectionSettings settings,
  ) async {
    const maxAttempts = 4;
    if (_autoStreamAttempts >= maxAttempts) return null;
    final policy = search.policy;
    String? bingeGroup;
    if (settings.reuseBingeGroup && search.media.mediaType != 'movie') {
      final prefs = await SharedPreferences.getInstance();
      bingeGroup = prefs.getString(_streamBingeKey(search.media));
    }
    if (!mounted || _isDeactivated) return null;
    setState(() => _loadingMessage = 'Finding the best stream…');
    final budget = Duration(seconds: settings.timeoutSeconds);
    final remaining = budget - (_streamSelectionClock?.elapsed ?? budget);
    StreamChoice? fastChoice;
    if (_autoStreamAttempts == 0) {
      if (settings.mode == StreamSelectionMode.first) {
        final probes = <String, _StreamProbe>{};
        fastChoice = await search.firstReachable(policy, remaining, (choice) async {
          final direct = choice.direct;
          final result = await _probeStreamCandidate(
            StreamSource(url: direct.url, quality: direct.quality, isM3U8: direct.isM3U8),
            _buildPlaybackHeaders(direct.headers),
          );
          if (result == null || !result.ok) {
            if (result?.status == HttpStatus.tooManyRequests) {
              search.markFailed(choice, rateLimited: true);
            }
            return false;
          }
          probes[choice.id] = result;
          return true;
        });
        _firstReachableProbe = probes[fastChoice?.id];
      } else {
        // Stop waiting once the pick can't change; see autoplaySettled.
        await search.waitForResults(
          remaining,
          settled: () => search.autoplaySettled(bingeGroup: bingeGroup),
        );
      }
    }
    if (!mounted || _isDeactivated) return null;
    final candidates = fastChoice == null
        ? await policy.ranked(search.availableChoices, bingeGroup: bingeGroup)
        : [fastChoice];
    if (!mounted || _isDeactivated) return null;
    final choice = candidates.firstOrNull;
    if (choice == null) return null;
    _autoStreamAttempts++;
    return StreamPickerOutcome(choice: choice, result: choice.direct, automatic: true);
  }

  Future<void> _initializePlayer({
    bool isRetry = true,
    StreamPickerOutcome? picked,
    bool allowAuto = true,
  }) async {
    if (!mounted || _streamPickerOpen) return;
    appDebugLog(
      '🧪 [CW_DEBUG] PlayerScreen#$_sid _initializePlayer(isRetry=$isRetry) '
      'providerIdx=$_currentProviderIndex runningFetchers=${_runningFetchers?.keys.toList()} '
      'player=${_hash(_player)} playing=${_player.state.playing} '
      'dur=${_player.state.duration} deactivated=$_isDeactivated',
    );
    // Once the stream is open and playing, later failures (UI/snackbar/etc.)
    // must not be treated as a provider failure — that used to cycle through
    // every provider while the first stream kept playing in the background.
    var mediaOpened = false;
    StreamChoice? manualChoice;
    int? pickedDirectResolution;
    var choseAutomatically = false;
    _firstReachableProbe = null;
    // Cancel any watchdog from a previous load/retry before starting a new one.
    _stuckWatchdog?.cancel();
    _openStartedAt = null;
    _sawFirstFrame = false;
    _hasAppliedGlobalTracks = false;
    _useNativePlayer = false;
    _nativeUrl = null;
    _nativePosition = Duration.zero;
    _nativeDuration = Duration.zero;
    final startup = PlaybackStartup();
    setState(() {
      _playbackStartup = startup;
      _openingTorrent = false;
      _previousTorrentId = _cachedTorrentService?.activeTorrentId;
      _isLoading = true;
      _error = null;
      _loadingMessage = null;
    });
    unawaited(_syncAutoPipAvailability());

    try {
      await _loadSubtitleDelay();
      final historyService = ref.read(watchHistoryServiceProvider);
      await historyService.init();
      _currentHistory = await historyService.getHistory(widget.mediaId);

      var media = ref.read(selectedMediaProvider);
      final hasMatchingSelectedMedia =
          media != null &&
          media.id == widget.mediaId &&
          (widget.mediaType == null || media.mediaType == widget.mediaType);

      if (_isDirectStream) {
        media = null;
        final selected = ref.read(selectedMediaProvider.notifier);
        if (widget.trailerKey != null) {
          _restoreSelectedMedia = (selected, selected.state);
        }
        Future.microtask(() {
          if (mounted) selected.state = null;
        });
      } else if (!hasMatchingSelectedMedia) {
        setState(() => _currentProvider = 'Loading media details...');
        final tmdbService = ref.read(tmdbServiceProvider);
        try {
          if (widget.mediaType == 'anime') {
            final anilistService = ref.read(aniListServiceProvider);
            media = await anilistService.getAnimeDetails(widget.mediaId);
          } else if (widget.mediaType == 'tv') {
            media = await tmdbService.getTVShowDetails(widget.mediaId);
          } else if (widget.mediaType == 'movie') {
            media = await tmdbService.getMovieDetails(widget.mediaId);
          } else {
            try {
              media = await tmdbService.getTVShowDetails(widget.mediaId);
            } catch (_) {
              media = await tmdbService.getMovieDetails(widget.mediaId);
            }
          }
          ref.read(selectedMediaProvider.notifier).state = media;
        } catch (e) {
          appDebugLog('PlayerScreen: Could not load media details (offline or error): $e');
        }
      }

      if ((media?.mediaType == 'tv' || media?.mediaType == 'anime')) {
        _fetchSeasonData();
      }
      
      if (media != null && !_isFetchingSkipTimes) {
        _fetchSkipTimes(media, _currentEpisode);
      }

      if (media != null && _isAnimeMedia(media)) {
        _fetchFillerData(media);
      }

      final streamingService = ref.read(streamingServiceProvider);

      final isAnime = (media != null && _isAnimeMedia(media)) || widget.mediaType == 'anime';
      final isTorrentEnabled = streamingService.isTorrentEnabled(isAnime: isAnime);

      if (widget.providerIndex != null) {
        _currentProviderIndex = widget.providerIndex!;
      } else if (isRetry) {
        // Keep current provider index advanced by _advanceProvider
      } else if (_isManualProviderSwitch) {
        _isManualProviderSwitch = false;
        // Keep user-selected provider index from _switchToProvider
      } else if (isTorrentEnabled) {
        // When torrent streaming is enabled, instantly prioritize Nivio Torrents (index 0)
        // for both anime and movies/shows, instead of using a saved direct provider from history.
        _currentProviderIndex = 0;
      } else if (_currentHistory?.preferredProviderIndex != null) {
        _currentProviderIndex = _currentHistory!.preferredProviderIndex!;
      } else {
        _currentProviderIndex = 0;
      }

      appDebugLog(
        '🧪 [CW_DEBUG] PlayerScreen#$_sid history: '
        'S${_currentHistory?.currentSeason}E${_currentHistory?.currentEpisode} '
        'pos=${_currentHistory?.lastPositionSeconds}s/${_currentHistory?.totalDurationSeconds}s '
        'preferredProvider=${_currentHistory?.preferredProviderIndex} '
        'preferredRes=${_currentHistory?.preferredResolution} '
        'preferredAudio=${_currentHistory?.preferredAudioTrack} '
        'isTorrentEnabled=$isTorrentEnabled '
        '→ providerIdx=$_currentProviderIndex',
      );

      String subDubPref = ref.read(languagePreferencesProvider).animePreferredAudio;
      if (_selectedAudioOverride != null && _selectedAudioOverride!.isNotEmpty) {
        subDubPref = _selectedAudioOverride!.toLowerCase().contains('dub') ? 'dub' : 'sub';
      }
      
      if (media != null && _isAnimeMedia(media) && !_usesStreamPicker) {
        final isTorrent = streamingService.getProviderName(
          _currentProviderIndex,
          isAnime: true,
        ) == 'Nivio Torrents';

        if (isTorrent) {
          // If starting with Nivio Torrents, fire prepareProviders in the background
          // so the torrent picker sheet opens instantly without waiting for Miruro/Animex server queries.
          _prepareProvidersFuture ??= streamingService.prepareProviders(
            media: media,
            season: widget.season,
            episode: _currentEpisode,
            subDubPreference: subDubPref,
          );
        } else {
          // Direct anime provider is being used: ensure prepareProviders has completed
          setState(() => _currentProvider = 'Preparing servers...');
          appDebugLog('⏳ [FLOW] _initializePlayer: calling prepareProviders...');
          _prepareProvidersFuture ??= streamingService.prepareProviders(
            media: media,
            season: widget.season,
            episode: _currentEpisode,
            subDubPreference: subDubPref,
          );
          await _prepareProvidersFuture;
          appDebugLog('✅ [FLOW] _initializePlayer: prepareProviders done, _maxProviders=$_maxProviders');
        }
      }

      if (_maxProviders > 0 && _currentProviderIndex >= _maxProviders) {
        _currentProviderIndex = 0;
        _runningFetchers = null;
      }

      setState(() => _currentProvider = 'Fetching stream...');

      final settingsQuality = ref.read(videoQualityProvider);
      var manualQuality = ref.read(selectedQualityProvider);
      if (manualQuality == null && _currentHistory?.preferredResolution != null && _currentHistory!.preferredResolution!.isNotEmpty) {
        manualQuality = _currentHistory!.preferredResolution;
      }
      final preferredQuality =
          manualQuality ?? (settingsQuality == 'auto' ? null : settingsQuality);
      // using the subDubPref defined above

      StreamResult? result;

      // When advancing between episodes (e.g. autoplay or manual next), route
      // parameters like widget.localPath or widget.downloadStreamId only belong
      // to the episode that originally opened the player. Subsequent episodes
      // must resolve their own downloaded file or stream.
      final isInitialEpisode = (_currentEpisode == widget.episode);

      // Always prefer a local downloaded copy if one exists for this media,
      // regardless of how playback was launched. An explicit localPath (e.g.
      // from DownloadsScreen) applies to the initial episode; subsequent episodes
      // query Hive for their own downloadItem.
      final downloadItem = DownloadService.findPlayableDownload(
        mediaId: widget.mediaId,
        season: widget.season,
        episode: _currentEpisode,
      );

      _effectiveLocalPath = (isInitialEpisode && widget.localPath != null && widget.localPath!.isNotEmpty)
          ? widget.localPath
          : downloadItem?.savePath;

      String getLangName(String? code) {
        if (code == null || code.isEmpty) return 'English';
        final c = code.toLowerCase();
        if (c.contains('eng') || c.startsWith('en')) return 'English';
        if (c.contains('hin') || c.startsWith('hi')) return 'Hindi';
        if (c.contains('tam') || c.startsWith('ta')) return 'Tamil';
        if (c.contains('tel') || c.startsWith('te')) return 'Telugu';
        if (c.contains('spa') || c.startsWith('es')) return 'Spanish';
        if (c.contains('fra') || c.startsWith('fr')) return 'French';
        if (c.contains('jpn') || c.startsWith('ja')) return 'Japanese';
        if (c.contains('kor') || c.startsWith('ko')) return 'Korean';
        if (c.contains('deu') || c.startsWith('de')) return 'German';
        if (c.contains('ita') || c.startsWith('it')) return 'Italian';
        return code;
      }

      if (downloadItem != null) {
        _localAudioLang = getLangName(downloadItem.selectedAudioLanguage);
      }

      // Play-while-downloading: resolve a stream that reuses the bytes already
      // on disk — torrents via rqbit, direct files via the local range server,
      // HLS via a growing local playlist. Never falls back to re-streaming the
      // source; if it can't be resolved we surface an error instead.
      //
      // An explicit downloadStreamId (from the Downloads screen) is honoured
      // as-is for the initial episode. Otherwise, if this media/episode happens to be downloading right
      // now, reuse it automatically — so launching from media detail, continue
      // watching, or a watch-party sync doesn't waste a fresh remote stream.
      // A hard error is only surfaced for the explicit case; for auto-detected
      // in-progress items we fall through to normal providers if not yet ready.
      String? effectiveDownloadStreamId = isInitialEpisode ? widget.downloadStreamId : null;
      bool isExplicitDownload = effectiveDownloadStreamId != null;
      if (effectiveDownloadStreamId == null &&
          _effectiveLocalPath == null &&
          (isInitialEpisode ? !_isDirectStream : true) &&
          downloadItem == null) {
        final inProgress = DownloadService.findInProgressDownload(
          mediaId: widget.mediaId,
          season: widget.season,
          episode: _currentEpisode,
        );
        if (inProgress != null) {
          effectiveDownloadStreamId = inProgress.id;
          appDebugLog(
            '🧪 [CW_DEBUG] PlayerScreen#$_sid auto-reusing in-progress download '
            'id=${inProgress.id} (status=${inProgress.status}) for '
            'media=${widget.mediaId} S${widget.season}E$_currentEpisode',
          );
        }
      }

      if (effectiveDownloadStreamId != null) {
        final dl = await DownloadService.resolveInProgressStream(
          effectiveDownloadStreamId,
        );
        if (dl != null) {
          _isDownloadStream = true;
          // Register the download's torrent with the streaming service so the
          // live P2P stats overlay (speed/peers/%) shows for watch-while-
          // downloading torrents, not just picker-started ones. Both use the
          // same shared rqbit engine, so stats resolve by torrent id.
          if (dl.isTorrent && dl.torrentId != null) {
            await ref
                .read(torrentStreamServiceProvider)
                .adoptActiveTorrent(dl.torrentId!);
          }
          result = StreamResult(
            url: dl.url,
            quality: 'Downloading',
            // 'Nivio Torrents' reuses the player's torrent-stream handling
            // (no prefetch, tolerant of premature EOF while pieces arrive).
            provider: dl.isTorrent ? 'Nivio Torrents' : 'Local Stream',
            headers: dl.headers,
            isM3U8: dl.isM3u8,
          );
        } else if (isExplicitDownload) {
          if (!mounted) return;
          setState(() {
            _isLoading = false;
            _error =
                "This download isn't ready to stream yet — give it a moment and try again.";
          });
          return;
        } else {
          // Auto-detected but not streamable yet (e.g. HLS segments not
          // registered): fall through to normal remote providers.
          appDebugLog(
            '🧪 [CW_DEBUG] PlayerScreen#$_sid in-progress download not streamable yet — using remote providers',
          );
        }
      }

      if (result != null) {
        // Already resolved above (play-while-downloading).
      } else if (isInitialEpisode && widget.trailerKey != null) {
        setState(() => _currentProvider = 'Loading trailer…');
        try {
          final trailer = await TrailerStreamResolver.resolve(
            widget.trailerSite ?? 'YouTube',
            widget.trailerKey!,
          );
          _trailerAudioUrl = trailer.audio?.toString();
          _trailerUserAgent = trailer.userAgent;
          final video = trailer.video.toString();
          result = StreamResult(
            url: video,
            quality: 'Trailer',
            provider: 'Trailer',
            headers: {
              if (trailer.userAgent != null) 'User-Agent': trailer.userAgent!,
            },
            isM3U8: video.toLowerCase().contains('m3u8'),
            subtitles: [
              for (final caption in trailer.subtitles)
                StreamSubtitleTrack(lang: caption.label, url: caption.url),
            ],
          );
        } on TrailerUnavailableException catch (e) {
          if (!mounted) return;
          setState(() {
            _isLoading = false;
            _error = e.message;
          });
          return;
        }
      } else if (isInitialEpisode && widget.directStreamUrl != null) {
        final lowerUrl = widget.directStreamUrl!.toLowerCase();
        final isHls = lowerUrl.contains('.m3u8') || lowerUrl.contains('.m3u') || widget.isLive;

        result = StreamResult(
          url: widget.directStreamUrl!,
          quality: 'Live',
          provider: widget.directStreamReferer != null ? 'Sports' : 'IPTV',
          headers: {
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36',
            'Accept': '*/*',
            if (widget.directStreamReferer != null && widget.directStreamReferer!.isNotEmpty)
              'Referer': widget.directStreamReferer!,
          },
          isM3U8: isHls,
        );
      } else if (_effectiveLocalPath != null && _effectiveLocalPath!.isNotEmpty) {
        final String srtPath = _effectiveLocalPath!.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '.srt');
        final bool hasSrt = await File(srtPath).exists();

        String subLang = 'English';
        if (downloadItem != null) {
          subLang = getLangName(downloadItem.selectedSubtitleLanguage);
        }

        result = StreamResult(
          url: _effectiveLocalPath!,
          quality: 'Downloaded',
          provider: 'Local',
          headers: {},
          subtitles: hasSrt ? [StreamSubtitleTrack(lang: subLang, url: srtPath)] : [],
        );
      } else if (_usesStreamPicker && media != null) {
        final selected = picked ?? await _chooseStream(
          media, preferredQuality, subDubPref, allowAuto: allowAuto,
        );
        if (!mounted || _isDeactivated) return;
        if (selected == null) return;
        if (selected.dismissed) {
          if (ModalRoute.of(context)?.isCurrent == true) _forceExitPlayer();
          return;
        }
        if (selected.result == null) {
          setState(() {
            _isLoading = false;
            _error = selected.automatic
                ? 'No playable streams matched your preferences.'
                : 'Couldn’t start the selected stream.';
          });
          return;
        }
        manualChoice = selected.choice;
        choseAutomatically = selected.automatic;
        // Participants open the provider the host broadcasts, so it has to
        // be the source picked here.
        if (_hasWatchPartyContext || _hasActiveWatchPartySession) {
          final isAnime = _isAnimeMedia(media);
          final choice = selected.choice;
          final provider = choice == null
              ? 'Nivio Torrents'
              : choice.providerId.startsWith('builtin:')
              ? choice.providerId.substring('builtin:'.length)
              : choice.provider;
          final index = streamingService.providerIndexOf(
            provider,
            isAnime: isAnime,
          );
          if (index != null) _currentProviderIndex = index;
        }
        pickedDirectResolution = selected.preferredResolution;
        result = selected.result;
      } else if (_prefetchedStreams.containsKey(_currentEpisode) &&
          (!_bingeMode || streamingService.getProviderName(
            _currentProviderIndex,
            isAnime: _isAnimeMedia(media),
          ) != 'Nivio Torrents')) {
        // Use the silently prefetched stream to eliminate loading delays!
        result = _prefetchedStreams.remove(_currentEpisode);
      } else if (_selectedAudioOverride != null && _streamResult?.preloadedSources?.containsKey(_selectedAudioOverride) == true) {
        result = _streamResult!.preloadedSources![_selectedAudioOverride]!;
        // Preserve the cache for future switches
        result.preloadedSources = _streamResult!.preloadedSources;
      } else {
        String? targetAudio = _selectedAudioOverride ?? _currentHistory?.preferredAudioTrack ?? ref.read(preferredAudioLanguageProvider);
        if (targetAudio == 'Original') targetAudio = null;

        if (_runningFetchers == null) {
          // Fresh fallback run: plan the order providers are tried in (see _startProviderOrder).
          _startProviderOrder(_currentProviderIndex);
        }
        if (_runningFetchers == null || !_runningFetchers!.containsKey(_currentProviderIndex)) {
          appDebugLog('🚀 [FLOW] Launching fetchers starting from provider index $_currentProviderIndex');
          _runningFetchers ??= {};

          final isCurrentTorrent = streamingService.getProviderName(
            _currentProviderIndex,
            isAnime: _isAnimeMedia(media),
          ) == 'Nivio Torrents';

          if (isCurrentTorrent) {
            // For Nivio Torrents, launch ONLY the torrent provider.
            // Do NOT precheck or scrape direct sources in parallel while
            // the user is interactively choosing a torrent release.
            appDebugLog('🚀 [FLOW] Launching torrent fetcher for provider index $_currentProviderIndex');
            _runningFetchers![_currentProviderIndex] = streamingService.fetchStreamUrl(
              media: media!,
              season: widget.season,
              episode: _currentEpisode,
              preferredQuality: preferredQuality,
              providerIndex: _currentProviderIndex,
              subDubPreference: subDubPref,
              preferredAudio: targetAudio,
              binge: _bingeMode,
              context: context,
              onStatusUpdate: (msg) {
                if (mounted && _currentProviderIndex == _currentProviderIndex) {
                  setState(() => _loadingMessage = msg);
                }
              },
            );
          } else {
            // Fire all remaining providers in parallel (in fallback order) to eliminate sequential fallback latency!
            _ensureProviderOrder();
            for (final i in _providerOrder.skip(_providerOrderPos)) {
              if (_runningFetchers!.containsKey(i)) continue;
              appDebugLog('🚀 [FLOW] Launching fetcher for provider index $i');
              _runningFetchers![i] = streamingService.fetchStreamUrl(
                media: media!,
                season: widget.season,
                episode: _currentEpisode,
                preferredQuality: preferredQuality,
                providerIndex: i,
                subDubPreference: subDubPref,
                preferredAudio: targetAudio,
                binge: _bingeMode,
                context: (i == _currentProviderIndex ? context : null),
                onStatusUpdate: (msg) {
                  if (mounted && _currentProviderIndex == i) {
                    setState(() => _loadingMessage = msg);
                  }
                },
              );
            }
          }
        }

        appDebugLog('⏳ [FLOW] Awaiting _runningFetchers for _currentProviderIndex = $_currentProviderIndex');
        result = await _runningFetchers![_currentProviderIndex];
        appDebugLog('✅ [FLOW] _runningFetchers[$_currentProviderIndex] returned: ${result != null ? result.provider : 'null'}');
      }

      final res = result;
      if (res != null && res.sources.isNotEmpty && preferredQuality != null) {
        final isDubTarget = res.selectedAudio.toLowerCase() == 'dub' || res.selectedAudio.toLowerCase().contains('english');
        final normalizedTarget = _normalizeQualityLabel(preferredQuality);
        
        StreamSource? bestMatch;
        if (normalizedTarget == 'auto') {
           bestMatch = res.sources.firstWhere(
             (s) => s.isDub == isDubTarget,
             orElse: () => res.sources.first,
           );
        } else {
           bestMatch = res.sources.firstWhere(
             (s) => _normalizeQualityLabel(s.quality) == normalizedTarget && s.isDub == isDubTarget,
             orElse: () => res.sources.firstWhere(
               (s) => _normalizeQualityLabel(s.quality) == normalizedTarget,
               orElse: () => res.sources.first,
             ),
           );
        }
        result = res.copyWith(url: bestMatch.url, quality: bestMatch.quality);
      }

      if (!mounted) return;
      appDebugLog(
        '🧪 [CW_DEBUG] PlayerScreen#$_sid provider[$_currentProviderIndex/$_maxProviders] '
        'result=${result == null ? 'NULL' : '${result.provider} ${result.quality} m3u8=${result.isM3U8} url=${result.url}'}',
      );
      if (result == null) {
        if (_hasNextProvider) {
          _advanceProvider();
          setState(() => _error = 'Provider unavailable, trying next...');
          await Future.delayed(const Duration(milliseconds: 500));
          if (!mounted) return;
          _initializePlayer(isRetry: true);
          return;
        }
        throw Exception('Failed to get stream URL from all providers');
      }

      _streamResult = result;
      _currentProvider = result.provider;
      _setSeekPreview(result);
      _streamAttached = true;

      // Pre-verify the stream URL to instantly fall back without player errors.
      // Providers can expose several sources (e.g. VidRock's Nova/Luna/Orion servers). Verify each
      // in turn and promote the first reachable one BEFORE giving up on the whole provider — a single
      // dead server should not send us to the next provider while good ones remain.
      //
      // Torrent streams ("Nivio Torrents") are exempt: the localhost rqbit URL is
      // never "dead", but its stream endpoint blocks until the first pieces are
      // fetched from peers — a short HTTP probe would time out and wrongly skip
      // the provider. media_kit/mpv buffers the stream natively instead.
      final isTorrentStream = result.provider == 'Nivio Torrents';
      // Set when verification finds an HLS master; mpv then opens one variant
      // directly (see _probeStreamCandidate).
      if (isTorrentStream) setState(() => _openingTorrent = true);
      String? playbackVariantUrl;
      _hlsVariants = const [];
      _hlsVariantUrl = null;
      _hlsAudio = const [];
      _hlsPlaybackUrl = null;
      _hlsAudioExtras = const [];
      _hlsAudioSub?.cancel();
      _hlsAudioSub = null;
      if (result.url.startsWith('http') && !isTorrentStream) {
        if (mounted) setState(() => _loadingMessage = 'Verifying stream connection...');

        // Use the SAME headers (incl. browser User-Agent/Origin) that media_kit will use for
        // playback. Sending the raw scraper headers here meant the Dart default User-Agent
        // ("Dart/x (dart:io)") leaked through, which some CDNs (e.g. NetMirror/net27's
        // hakunaymatata CDN) reject with HTTP 428, causing a false "dead stream" fallback.
        final headers = _buildPlaybackHeaders(result.headers);

        // Candidate sources: primary first, then any distinct alternates.
        final candidates = <StreamSource>[
          StreamSource(url: result.url, quality: result.quality, isM3U8: result.isM3U8),
        ];
        final seen = <String>{result.url};
        for (final s in result.sources) {
          if (s.url.startsWith('http') && seen.add(s.url)) candidates.add(s);
        }

        StreamSource? working;
        int? lastStatus;

        // Fire all candidate verifications simultaneously to prevent 10-15s sequential timeout delays!
        appDebugLog('⏳ [FLOW] Starting parallel stream verification for ${candidates.length} candidates from ${result.provider}');
        final inspection = _metadataProbes[result];
        final recentProbe = inspection != null &&
                DateTime.now().difference(inspection.checkedAt) <
                    const Duration(seconds: 10)
            ? inspection.probe
            : null;
        final verified =
            (choseAutomatically ? _firstReachableProbe : null) ?? recentProbe;
        final checkFutures = [
          for (final (index, candidate) in candidates.indexed)
            if (index == 0 && verified != null)
              Future<_StreamProbe?>.value(verified)
            else
              _probeStreamCandidate(candidate, headers),
        ];

        // Take the first working one, strictly respecting original order (primary first, then
        // alternates), as soon as it answers instead of waiting for every candidate.
        for (int i = 0; i < candidates.length; i++) {
          final res = await checkFutures[i];
          if (res == null) continue;
          if (res.status != null) lastStatus = res.status;
          if (res.ok) {
            working = candidates[i];
            final variants = res.variants;
            if (variants != null) {
              final selection = choseAutomatically ? _streamDiscovery?.selection : null;
              final resolutions = selection?.mode == StreamSelectionMode.match &&
                      selection!.regex.isEmpty ? selection.resolutions : const <int>[];
              final presetVariant = resolutions.map(
                (height) => variants.where((variant) => variant.height == height).firstOrNull,
              ).nonNulls.firstOrNull;
              final matchedHeight = pickedDirectResolution ??
                  (selection?.mode == StreamSelectionMode.match &&
                      selection!.regex.isNotEmpty ? manualChoice?.resolution : null);
              final chosen = presetVariant ?? _pickVariant(
                variants, matchedHeight == null ? preferredQuality : '${matchedHeight}p',
              );
              _hlsAudio = res.hlsAudio;
              playbackVariantUrl = _hlsPlayableUrl(chosen);
              if (variants.length > 1 || _hlsPlaybackUrl != null) {
                _hlsVariants = variants;
                _hlsVariantUrl = chosen.url;
              }
            }
            break;
          }
        }

        if (!mounted) return;
        if (working == null) {
          appDebugLog('❌ All ${candidates.length} source(s) failed for ${result.provider}');
          if (manualChoice == null && _hasNextProvider) {
            _advanceProvider();
            setState(() => _error = lastStatus != null
                ? 'Stream returned $lastStatus, trying next...'
                : 'Stream unreachable, trying next provider...');
            await Future.delayed(const Duration(milliseconds: 400));
            if (!mounted) return;
            _initializePlayer(isRetry: true);
            return;
          } else {
            throw _StreamProbeFailure(lastStatus);
          }
        }

        // Promote the reachable source as primary if it wasn't already.
        if (working.url != result.url) {
          appDebugLog('🔁 Promoting reachable source "${working.quality}" as primary');
          result = result.copyWith(
            url: working.url,
            quality: working.quality,
            isM3U8: working.isM3U8,
          );
        }
      }
      
      if (!mounted || _isDeactivated || !identical(startup, _playbackStartup)) {
        return;
      }
      setState(() => _loadingMessage = null);
      _enterPlaybackLayout();
      _trackInitialPlay();

      if (media != null) {
        _preloadAvailableAudios(result, media);
      }

      // —————————————————————————————————————————————————————————————————————————————————————————— Check watch history for resume ——————————————————————————————————————————————————————————————————————————————————————————
      final history = _currentHistory;
      Duration? startAt;

      if (_resumePosition != null) {
        startAt = _resumePosition;
      } else if (history != null &&
          history.currentSeason == widget.season &&
          history.currentEpisode == _currentEpisode &&
          history.lastPositionSeconds > 0 &&
          history.totalDurationSeconds > 0 &&
          history.lastPositionSeconds < history.totalDurationSeconds - 30) {
        final cappedResumeUpperBound = math.max(
          0,
          history.totalDurationSeconds - 45,
        );
        final safeResumeSeconds = math.min(
          math.max(0, history.lastPositionSeconds - 3),
          cappedResumeUpperBound,
        );
        if (safeResumeSeconds > 0) {
          startAt = Duration(seconds: safeResumeSeconds);
        }
        _resumePosition = startAt;
      }

      final headers = _buildPlaybackHeaders(result.headers);

      // Configure mpv properties before opening
      if (_player.platform is NativePlayer) {
        final np = _player.platform as NativePlayer;
        await np.setProperty('hwdec', _hwdecFor(ref.read(videoDecoderProvider)));
        // Never shell out to yt-dlp from mpv's ytdl hook; streams are resolved
        // by Nivio itself. (Android's mpv has the Lua hook too and would try
        // to spawn it after every failed open.)
        await np.setProperty('ytdl', 'no');
        // Open on the preferred audio track. Switching after playback starts
        // makes mpv seek again, which on a big remote file (a 29 GB REMUX)
        // costs seconds before the first frame.
        await np.setProperty(
          'alang',
          StreamSelection.mpvLanguageTags(_preferredAudioTrackLanguage()),
        );
        final trailerAudio = _trailerAudioUrl;
        if (trailerAudio != null) {
          // YouTube serves picture and sound separately above 360p.
          await np.command(['change-list', 'audio-files', 'append', trailerAudio]);
        }
        final trailerUserAgent = _trailerUserAgent;
        if (trailerUserAgent != null) {
          // YouTube refuses URLs fetched with another client's User-Agent.
          await np.setProperty('user-agent', trailerUserAgent);
        }
        // Android's mpv checks HTTPS certificates and needs a CA bundle file.
        final caBundle = mpvCaBundlePath;
        if (caBundle != null) {
          await np.setProperty('tls-ca-file', caBundle);
          await np.setProperty('tls-verify', 'yes');
        }
        
        final debandEnabled = ref.read(videoDebandingProvider);
        appDebugLog('🔧 Video debanding filter status during player initialization: $debandEnabled');
        await np.setProperty('deband', debandEnabled ? 'yes' : 'no');
        
        await np.setProperty('volume-max', '200'); // Software volume boost
        await np.setProperty('demuxer-max-bytes', '104857600'); // 100MB buffer
        await np.setProperty('demuxer-readahead-secs', '120'); // Buffer 2 mins ahead
        await np.setProperty('sub-delay', '${_subtitleDelayMs / 1000.0}');
        // Disable mpv's internal subtitle rendering so Flutter's custom subtitle overlay
        // does not double-render with ghosting/black shadows underneath.
        await np.setProperty('sub-visibility', 'no');
        await np.setProperty('secondary-sub-visibility', 'no');
        final fontSize = ref.read(subtitleFontSizeProvider);
        final baseScale = fontSize / 18.0;
        final scale = _isPipMode ? (baseScale * 0.45) : baseScale;
        await np.setProperty('sub-ass-override', 'scale');
        await np.setProperty('sub-scale', '$scale');
        
      }

      // Open media
      String targetUrl = playbackVariantUrl ?? result.url;
      if (targetUrl.startsWith('/') && !targetUrl.startsWith('file://')) {
        targetUrl = 'file://$targetUrl';
      }
      if (playbackVariantUrl != null) {
        appDebugLog('⚡ [FLOW] HLS master — opening one variant directly (${_hlsVariants.length} available): $playbackVariantUrl');
      }

      // Open straight at the resume point instead of loading the start of the
      // video and seeking afterwards, which buffered twice. Torrents and
      // still-downloading files keep the seek-after-start path: the data at
      // the resume point may not be there yet.
      final openAtResume = startAt != null &&
          startAt.inSeconds > 0 &&
          !isTorrentStream &&
          !_isDownloadStream;

      // The user may have backed out while providers were resolving. A removed
      // screen still reports mounted == true, so check deactivation as well.
      if (!mounted || _isDeactivated) {
        appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid screen closed during load — NOT opening stream');
        return;
      }
      final speed = ref.read(playbackSpeedProvider);
      final platform = _player.platform;
      if (AppPlatform.supportsDolbyPassthrough && platform is NativePlayer) {
        await _configureDolbyPassthrough(platform, speed);
        if (!mounted || _isDeactivated) return;
      }
      appDebugLog('✅ [FLOW] Direct player loaded! Starting playback...');
      appDebugLog(
        '🧪 [CW_DEBUG] PlayerScreen#$_sid _player.open → player=${_hash(_player)} '
        'provider=${result.provider} startAt=$startAt url=$targetUrl',
      );
      // Start playback
      final title = (widget.directStreamTitle ?? media?.title ?? media?.name ?? '').toLowerCase();
      final url = (playbackVariantUrl ?? result.url).toLowerCase();
      final isDvOrHdr = title.contains('dv') || title.contains('dolby') || title.contains('dovi') ||
                        url.contains('dv') || url.contains('dolby') || url.contains('dovi');
      if (!isDvOrHdr) {
        _doviProfile = null;
        _hdrVideo = false;
      }
      _hdrSurfaceFailed = false;
      // iOS: mpv must know its display layer before the video output starts.
      await IosVideoOutput.instance.prepare(_player);
      if (!mounted || _isDeactivated || !identical(startup, _playbackStartup)) {
        return;
      }
      await _openPlaybackMedia(
        Media(
          targetUrl,
          httpHeaders: headers,
          start: openAtResume ? startAt : null,
        ),
        startup: startup,
      );
      mediaOpened = true;
      _scheduleDeferredHlsAudio();
      appDebugLog(
        '🧪 [CW_DEBUG] PlayerScreen#$_sid _player.open returned — mounted=$mounted '
        'deactivated=$_isDeactivated',
      );
      if (!mounted || _isDeactivated) {
        // Closed while open() was in flight; deactivate()'s stop() ran before
        // the media started, so stop it again.
        appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid screen closed during open — stopping player');
        if (!_transferredToMiniPlayer) await _player.stop();
        return;
      }
      if (!identical(startup, _playbackStartup)) return;
      // Watch for servers that open cleanly but never produce a frame.
      final automaticChoice = choseAutomatically ? manualChoice : null;
      _startStuckWatchdog(onAutomaticFailure: automaticChoice == null ? null : () {
        final discovery = _streamDiscovery;
        if (_streamPickerOpen || discovery?.episode != _currentEpisode) return;
        discovery?.markFailed(automaticChoice);
        _streamResult = null;
        _progressTimer?.cancel();
        unawaited(() async {
          await _player.stop();
          if (mounted && !_isDeactivated && discovery == _streamDiscovery) {
            await _initializePlayer();
          }
        }());
      });

      // Load custom remote subtitle if saved
      if (!_isDirectStream) try {
        final prefs = await SharedPreferences.getInstance();
        final customSubKey = 'custom_sub_${widget.mediaId}_${widget.season}_$_currentEpisode';
        final customSubJson = prefs.getString(customSubKey);
        if (customSubJson != null) {
          final data = json.decode(customSubJson);
          final url = data['url'] as String;
          final name = data['name'] as String;
          if (url.isNotEmpty) {
            await _player.setSubtitleTrack(SubtitleTrack.uri(url, title: name));
          }
        }
      } catch (e) {
        appDebugLog('Error loading saved custom remote subtitle: $e');
      }

      if (startAt != null && startAt.inSeconds > 0) {
        appDebugLog('🎬 SEEK_DEBUG: startAt is $startAt');
        late StreamSubscription<Duration> seekSub;
        seekSub = _player.stream.position.listen((pos) {
          if (!mounted) {
            appDebugLog('🎬 SEEK_DEBUG: Player screen not mounted, cancelling seek listener');
            seekSub.cancel();
            return;
          }
          if (pos > Duration.zero && _player.state.duration > Duration.zero) {
            seekSub.cancel();
            // Opened at the resume point already; only seek if mpv ignored it.
            if (openAtResume && (pos - startAt!).abs() < const Duration(seconds: 10)) {
              appDebugLog('🎬 SEEK_DEBUG: Opened at resume point ($pos), no seek needed');
              return;
            }
            appDebugLog('🎬 SEEK_DEBUG: Position tick is $pos (> zero) and duration is ${_player.state.duration}. Waiting 300ms for stream stabilization...');
            Future.delayed(const Duration(milliseconds: 300), () async {
              if (mounted) {
                appDebugLog('🎬 SEEK_DEBUG: Executing stabilized seek to $startAt');
                await _player.seek(startAt!);
              }
            });
          }
        });
        _subscriptions.add(seekSub);
      } else {
        appDebugLog('🎬 SEEK_DEBUG: startAt is null or zero');
      }

      await _player.setRate(speed);
      
      _applyDisplaySettings(refreshUi: false);
      if (_bingeMode && _currentProvider == 'Nivio Torrents') {
        await _refreshBingeGroup();
      }
      if (mounted) _prefetchNextEpisode();
      
      if (_resumePosition != null && mounted) {
        final marginHorizontal = (MediaQuery.of(context).size.width - 250) / 2;
        _messenger.showSnackBar(
          SnackBar(
            behavior: SnackBarBehavior.floating,
            margin: EdgeInsets.only(bottom: 32, left: marginHorizontal, right: marginHorizontal),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(30),
            ),
            content: Text(
              'Resumed from ${_formatDuration(_resumePosition!)}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.white),
            ),
            duration: const Duration(seconds: 3),
            backgroundColor: const Color(0xE6000000),
          ),
        );
        _resumePosition = null;
      }
      
      if (_pendingWatchPartyPlayback != null) {
        final pending = _pendingWatchPartyPlayback!;
        _pendingWatchPartyPlayback = null;
        unawaited(_applyWatchPartyPlayback(pending));
      }
      unawaited(_broadcastWatchPartyPlayback(force: true));

      if (!mounted || _isDeactivated || !identical(startup, _playbackStartup)) {
        return;
      }
      _dismissTooltips('loading → direct player');
      setState(() {
        _isLoading = false;
        _retryCount = 0;
      });
      unawaited(_syncAutoPipAvailability());

      _startProgressTracking();
      if (manualChoice != null) unawaited(_rememberStreamChoice(media, manualChoice));
      _updateWatchPartyHostSyncTimer();
      _scheduleWatchPartyBootstrapSyncs();
      appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid _initializePlayer SUCCESS on provider[$_currentProviderIndex] $_currentProvider');
    } catch (e, st) {
      if (!mounted || _isDeactivated || !identical(startup, _playbackStartup)) {
        return;
      }
      appDebugLog(
        '❌ [CW_DEBUG] PlayerScreen#$_sid _initializePlayer FAILED on provider[$_currentProviderIndex/$_maxProviders] '
        '"$_currentProvider" — mounted=$mounted deactivated=$_isDeactivated '
        'player=${_hash(_player)} playing=${_player.state.playing} dur=${_player.state.duration}\n'
        '   error: $e\n$st',
      );
      if (mediaOpened) {
        appDebugLog(
          '🧪 [CW_DEBUG] PlayerScreen#$_sid stream already playing — treating as non-fatal, NOT switching provider',
        );
        if (!mounted) return;
        setState(() {
          _isLoading = false;
          _retryCount = 0;
        });
        unawaited(_syncAutoPipAvailability());
        _startProgressTracking();
        return;
      }
      if (!mounted) return;
      if (e is TorrentStorageException) {
        setState(() {
          _error = TorrentStorageException.message;
          _isLoading = false;
        });
        return;
      }
      if (manualChoice != null) {
        _streamDiscovery?.markFailed(
          manualChoice,
          rateLimited: e is _StreamProbeFailure && e.rateLimited,
        );
        _streamResult = null;
        unawaited(_initializePlayer(allowAuto: choseAutomatically));
        return;
      }
      setState(() {
        _error = e.toString();
        _isLoading = false;
      });

      if (_usesStreamPicker) return;
      if (_hasNextProvider) {
        _advanceProvider();
        setState(() => _error = 'Switching to next provider...');
        await Future.delayed(const Duration(milliseconds: 500));
        _initializePlayer(isRetry: true);
        return;
      }

      if (_retryCount < _maxRetries &&
          (e.toString().contains('network') ||
              e.toString().contains('timeout'))) {
        await Future.delayed(const Duration(seconds: 2));
        _retryCount++;
        _initializePlayer(isRetry: true);
      }
    }
  }

  // —————————————————————————————————————————————————————————————————————————————————————————— media_kit event streams ——————————————————————————————————————————————————————————————————————————————————————————
  Map<String, String> _buildPlaybackHeaders(Map<String, String> incoming) {
    final headers = <String, String>{
      'User-Agent':
          'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
      ...incoming,
    };
    bool hasHeader(String name) =>
        headers.keys.any((k) => k.toLowerCase() == name.toLowerCase());
    void setIfMissing(String name, String value) {
      if (!hasHeader(name)) headers[name] = value;
    }

    String? referer;
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == 'referer') {
        referer = entry.value;
        break;
      }
    }

    final hasOrigin = headers.keys.any((k) => k.toLowerCase() == 'origin');
    if (!hasOrigin && referer != null && referer.isNotEmpty) {
      final refUri = Uri.tryParse(referer);
      if (refUri != null &&
          refUri.scheme.isNotEmpty &&
          refUri.host.isNotEmpty) {
        headers['Origin'] = '${refUri.scheme}://${refUri.host}';
      }
    }

    setIfMissing('Accept', '*/*');
    setIfMissing('Accept-Language', 'en-US,en;q=0.9');
    return headers;
  }


  bool _isLanguageMatch(String trackLang, String preferredLang) =>
      StreamSelection.matchesLanguage(trackLang, preferredLang);

  // Common ISO 639-1/639-2 codes → readable names for track labels.
  static const Map<String, String> _langNames = {
    'en': 'English', 'eng': 'English',
    'ja': 'Japanese', 'jpn': 'Japanese', 'jp': 'Japanese',
    'hi': 'Hindi', 'hin': 'Hindi',
    'ta': 'Tamil', 'tam': 'Tamil',
    'te': 'Telugu', 'tel': 'Telugu',
    'es': 'Spanish', 'spa': 'Spanish',
    'fr': 'French', 'fre': 'French', 'fra': 'French',
    'ko': 'Korean', 'kor': 'Korean',
    'de': 'German', 'ger': 'German', 'deu': 'German',
    'it': 'Italian', 'ita': 'Italian',
    'ar': 'Arabic', 'ara': 'Arabic',
    'pt': 'Portuguese', 'por': 'Portuguese',
    'ru': 'Russian', 'rus': 'Russian',
    'zh': 'Chinese', 'chi': 'Chinese', 'zho': 'Chinese',
    'ml': 'Malayalam', 'mal': 'Malayalam',
    'kn': 'Kannada', 'kan': 'Kannada',
    'bn': 'Bengali', 'ben': 'Bengali',
  };

  /// Maps a language code to a readable name; null when unknown/undetermined.
  String? _friendlyLang(String? code) {
    if (code == null) return null;
    final c = code.trim().toLowerCase();
    if (c.isEmpty ||
        c == 'und' ||
        c == 'unknown' ||
        c == 'unk' ||
        c == 'auto' ||
        c == 'default' ||
        c == 'none') {
      return null;
    }
    return _langNames[c] ?? (c.length <= 3 ? code.trim().toUpperCase() : code.trim());
  }

  /// Builds a track label that includes the language AND the embedded title
  /// (codec/name), e.g. "English · DDP5.1 Atmos". Empty titles/languages are
  /// treated as absent (mkv tracks often have an empty title), and a numbered
  /// fallback keeps otherwise-identical tracks distinguishable.
  String _trackLabel(String? title, String? language, int index, String kind) {
    final lang = _friendlyLang(language);
    var t = (title ?? '').trim();
    final tLower = t.toLowerCase();
    if (tLower == 'sub.vtt' ||
        tLower == 'sub.srt' ||
        tLower == 'subtitle.vtt' ||
        tLower == 'auto' ||
        tLower == 'default') {
      t = '';
    }
    if (lang != null && t.isNotEmpty && lang.toLowerCase() != t.toLowerCase()) {
      return '$lang · $t';
    }
    if (lang != null) return lang;
    if (t.isNotEmpty) return t;
    return index == 0 ? 'Default $kind' : '$kind ${index + 1}';
  }

  /// Trailers always start with captions: the preferred subtitle language
  /// when the trailer has it, else English (written before auto-generated),
  /// else the first track. A track already loaded is reselected rather than
  /// added again.
  void _applyTrailerSubtitle(
    String preferredSubtitle,
    List<SubtitleTrack> loaded,
  ) {
    // Once per trailer, so a track picked from the menu stays picked.
    if (_trailerSubtitleApplied) return;
    final captions = _streamResult?.subtitles ?? const <StreamSubtitleTrack>[];
    if (captions.isEmpty) return;
    _trailerSubtitleApplied = true;
    final wanted = preferredSubtitle.isNotEmpty &&
            preferredSubtitle != 'Auto' &&
            preferredSubtitle != 'Off'
        ? preferredSubtitle
        : null;
    final target = (wanted == null
            ? null
            : captions.where((c) => _isLanguageMatch(c.lang, wanted)).firstOrNull) ??
        captions.where((c) => _isLanguageMatch(c.lang, 'English')).firstOrNull ??
        captions.first;

    final already = loaded.where((t) => (t.title ?? '').trim() == target.lang).firstOrNull;
    if (already != null) {
      _player.setSubtitleTrack(already);
      return;
    }
    _player.setSubtitleTrack(SubtitleTrack.uri(target.url, title: target.lang));
  }

  bool _trailerSubtitleApplied = false;
  bool _hasAppliedGlobalTracks = false;
  int _lastAudioTrackCount = 0;
  int _lastSubtitleTrackCount = 0;

  /// The audio language to select: this title's saved track, else the
  /// Playback setting. "Original" means the title's own language, so a
  /// Hindi/English release of an English film starts in English rather than
  /// on whichever track comes first.
  String _preferredAudioTrackLanguage() {
    final String preferred = _currentHistory?.preferredAudioTrack ??
        ref.read(preferredAudioLanguageProvider);
    if (!StreamSelection.isOriginalAudio(preferred)) return preferred;
    final media = ref.read(selectedMediaProvider);
    final original = media?.originalLanguage;
    if (original != null && original.isNotEmpty && !_isAnimeMedia(media)) {
      return original;
    }
    return preferred;
  }

  void _applyTrackPreferences() {
    final audioTracks = _player.state.tracks.audio;
    final subtitleTracks = _player.state.tracks.subtitle;
    
    if (audioTracks.isEmpty && subtitleTracks.isEmpty) return;
    
    if (_hasAppliedGlobalTracks && 
        audioTracks.length == _lastAudioTrackCount && 
        subtitleTracks.length == _lastSubtitleTrackCount) {
      return;
    }
    
    _lastAudioTrackCount = audioTracks.length;
    _lastSubtitleTrackCount = subtitleTracks.length;

    // Determine Preferences
    String preferredAudio = _preferredAudioTrackLanguage();
    String preferredSubtitle = _currentHistory?.preferredSubtitleTrack ?? ref.read(preferredSubtitleLanguageProvider);

    // Apply Audio Track
    if (preferredAudio != 'Original' && preferredAudio.isNotEmpty) {
      for (final track in audioTracks) {
        final title = track.title ?? '';
        final lang = track.language ?? '';
        if (title == preferredAudio || lang == preferredAudio ||
            _isLanguageMatch(title, preferredAudio) || 
            _isLanguageMatch(lang, preferredAudio)) {
          _player.setAudioTrack(track);
          break;
        }
      }
    }

    // Apply Subtitle Track.
    // Selectable embedded subtitle tracks (excluding the synthetic auto/no).
    final selectableSubs =
        subtitleTracks.where((t) => t.id != 'auto' && t.id != 'no').toList();

    if (widget.trailerKey != null) {
      _applyTrailerSubtitle(preferredSubtitle, selectableSubs);
    } else if (preferredSubtitle == 'Off') {
      _player.setSubtitleTrack(SubtitleTrack.no());
    } else {
      SubtitleTrack? chosen;
      final externalSubtitles =
          _streamResult?.subtitles ?? const <StreamSubtitleTrack>[];
      StreamSubtitleTrack? externalMatch;

      if (preferredSubtitle.isNotEmpty && preferredSubtitle != 'Auto') {
        for (int i = 0; i < selectableSubs.length; i++) {
          final track = selectableSubs[i];
          final title = (track.title ?? '').trim();
          final lang = (track.language ?? '').trim();
          final label = _trackLabel(track.title, track.language, i, 'Subtitle');
          if (_isLanguageMatch(title, preferredSubtitle) ||
              _isLanguageMatch(lang, preferredSubtitle) ||
              _isLanguageMatch(label, preferredSubtitle)) {
            chosen = track;
            break;
          }
        }
        if (chosen == null) {
          externalMatch = externalSubtitles.where(
            (track) => _isLanguageMatch(track.lang, preferredSubtitle),
          ).firstOrNull;
        }
      }

      if (chosen == null && externalMatch == null) {
        // Some releases have one embedded track without language metadata.
        chosen = selectableSubs.firstOrNull;
        externalMatch = externalSubtitles.firstOrNull;
      }

      if (chosen != null) {
        _player.setSubtitleTrack(chosen);
      } else if (externalMatch != null) {
        _player.setSubtitleTrack(SubtitleTrack.uri(
          externalMatch.url,
          title: externalMatch.lang.isEmpty ? 'Default Subtitle' : externalMatch.lang,
        ));
      } else {
        _player.setSubtitleTrack(SubtitleTrack.auto());
      }
    }

    // Apply Saved Resolution/Video Track
    if (_currentHistory?.preferredResolution != null && _currentHistory!.preferredResolution!.isNotEmpty) {
      final videoTracks = _player.state.tracks.video;
      for (final track in videoTracks) {
        if ('${track.h}p' == _currentHistory!.preferredResolution) {
          _player.setVideoTrack(track);
          break;
        }
      }
    }

    _hasAppliedGlobalTracks = true;
  }

  Future<void> _updateLocalHistoryPreference({
    String? resolution,
    String? audioTrack,
    String? subtitleTrack,
    int? providerIndex,
  }) async {
    if (_isDirectStream) return;
    final service = ref.read(watchHistoryServiceProvider);
    await service.saveTrackPreferences(
      widget.mediaId,
      resolution: resolution,
      audioTrack: audioTrack,
      subtitleTrack: subtitleTrack,
      providerIndex: providerIndex,
    );
    _currentHistory = await service.getHistory(widget.mediaId);
  }

  void _setupPlayerStreams() {
    if (AppPlatform.supportsDolbyPassthrough) {
      _subscriptions.add(_player.stream.log.listen(_recoverDolbyAudio));
      if (ref.read(dolbyPassthroughProvider)) {
        ref.listenManual(dolbyAudioRouteProvider, (_, next) {
          if (!mounted || _isDeactivated || !next.hasValue) return;
          final mpv = _player.platform;
          if (mpv is! NativePlayer) return;
          final activeRoute = _activeDolbyRoutes[mpv];
          if (activeRoute != null && activeRoute != next.value) {
            unawaited(_usePcmAudio(mpv));
          }
        });
      }
    }

    // Position/Progress stream — track preferences, next episode, watch party
    _subscriptions.add(
      _player.stream.position.listen((position) {
        if (!mounted) return;
        if (_isZombieCallback('position stream')) return;
        _updatePlaybackStartup();
        if (_playbackStartup == null && position > Duration.zero) {
          _markPlaybackStarted(position);
        }
        _checkNextEpisode();
        unawaited(_broadcastWatchPartyPlayback(force: false));
        _updateDiscordActivity();
      }),
    );

    // HDR video (PQ / HLG transfer) on an HDR screen plays through the HDR
    // surface instead of media_kit's SDR texture (see _useHdrSurface);
    // otherwise it is tone-mapped to SDR (see _syncToneMapping).
    if (Platform.isAndroid || Platform.isWindows || Platform.isLinux || Platform.isIOS) {
      _refreshHdrDisplay();
    }
    if (Platform.isWindows || Platform.isLinux) {
      // HDR switched on/off for the screen, or the window moved to another one.
      _subscriptions.add(AppPlatform.hdrDisplayChanges.listen((_) {
        appDebugLog('🌈 Display changed (HDR toggled or window moved); checking HDR again');
        _refreshHdrDisplay();
      }));
    }
    // Keep the screen awake for the whole player session; re-asserted on each
    // play so nothing that cleared it in between leaves the video to sleep.
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (playing && !_isDisposing) ScreenWakeLock.acquire(this);
      }),
    );
    _subscriptions.add(
      _player.stream.videoParams.listen((params) {
        if (!mounted || _isZombieCallback('video params stream')) return;
        _updatePlaybackStartup();
        final gamma = params.gamma;
        if (gamma == null || gamma.isEmpty) return; // not decoded yet
        if (gamma == _videoGamma && params.primaries == _videoPrimaries) return;
        final hdr = gamma == 'pq' || gamma == 'hlg' || _doviProfile != null;
        appDebugLog('🌈 Video colour: $gamma / ${params.primaries} (HDR=$hdr, DOVI=$_doviProfile, peak=${params.sigPeak})');
        setState(() {
          _videoGamma = gamma;
          _videoPrimaries = params.primaries;
          if (hdr != _hdrVideo) _hdrSurfaceFailed = false;
          _hdrVideo = hdr;
        });
        unawaited(_refreshDolbyVision());
      }),
    );

    // A file's chapters are known once its duration is: look for intro /
    // outro chapters (see _chapterSkipTimes).
    _subscriptions.add(
      _player.stream.duration.listen((duration) {
        if (!mounted || duration <= Duration.zero) return;
        if (_isZombieCallback('duration stream')) return;
        unawaited(_loadChapterSkipTimes(duration));
      }),
    );

    // Playing state stream
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (!mounted) return;
        if (_isZombieCallback('playing stream')) return;
        _updatePlaybackStartup();
        unawaited(_broadcastWatchPartyPlayback(force: true));
        _updateDiscordActivity(isPlaying: playing, force: true);
        _syncPipPlayingState(playing);
        MediaSessionService.instance.updateMetadata(this, _mediaSessionMetadata());
      }),
    );

    // Completed stream
    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (!mounted || !completed) return;
        if (_isZombieCallback('completed stream')) return;

        final pos = _player.state.position;
        final dur = _player.state.duration;
        
        // Ignore premature EOF from network dropouts (especially on torrent streams 
        // where mpv times out if pieces aren't downloaded fast enough or before container headers are read).
        final isTorrentStream = _currentProvider == 'Nivio Torrents';
        final isPrematureEof = (dur.inSeconds > 60 && pos.inSeconds < dur.inSeconds - 15) ||
            (dur == Duration.zero && !_sawFirstFrame);

        if (isPrematureEof) {
          appDebugLog('⚠️ Ignoring premature EOF or instant completion (pos=${pos.inSeconds}s, dur=${dur.inSeconds}s, torrent=$isTorrentStream). Retrying stream...');
          
          _resumePosition = pos > Duration.zero ? pos : null;
          
          final startup = _playbackStartup;
          final stream = _streamResult;
          final showLoading = !isTorrentStream || _showPlaybackLoading;
          Future.microtask(() async {
            if (mounted && !_isDeactivated && identical(startup, _playbackStartup)) {
              if (showLoading) setState(() => _isLoading = true);

              if (isTorrentStream) {
                await Future.delayed(const Duration(milliseconds: 1000));
              }
              
              if (!mounted || _isDeactivated ||
                  !identical(startup, _playbackStartup) ||
                  !identical(stream, _streamResult)) {
                return;
              }
              if (stream != null) {
                await _openPlaybackMedia(
                  Media(
                    // The HLS variant (or trimmed master) that was playing,
                    // if one was opened directly.
                    _hlsPlaybackUrl ?? _hlsVariantUrl ?? stream.url,
                    httpHeaders: stream.headers,
                  ),
                  startup: startup?.waitingForPlayback == true ? startup : null,
                );
                _scheduleDeferredHlsAudio();
                if (pos > Duration.zero) {
                  await _player.seek(pos);
                }
              } else {
                // Fallback if _streamResult is somehow null
                _disposePlayer();
                _initializePlayer(isRetry: true);
              }
              
              if (mounted && showLoading && identical(startup, _playbackStartup)) {
                setState(() => _isLoading = false);
              }
            }
          });
          return;
        }

        if (widget.trailerKey != null) {
          // A finished trailer goes back to the detail page.
          _handleBackNavigation();
          return;
        }
        _markAsCompleted();
        if (_hasNextEpisode()) {
          _showNextEpisodePopup();
        } else {
          _markWatchlistCompletedIfNeeded();
        }
      }),
    );

    // Tracks stream — refresh UI when new tracks are parsed
    _subscriptions.add(
      _player.stream.tracks.listen((_) {
        if (!mounted) return;
        if (_isZombieCallback('tracks stream')) return;
        _updatePlaybackStartup();
        _applyTrackPreferences();
        unawaited(_refreshDolbyVision());
        setState(() {});
      }),
    );

    // Error stream
    _subscriptions.add(
      _player.stream.error.listen((error) {
        if (!mounted) return;
        appDebugLog(
          '🎬 Player error (screen#$_sid, player=${_hash(_player)}, '
          'deactivated=$_isDeactivated): $error',
        );
      }),
    );

    // Buffering stream
    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (!mounted) return;
        if (_isZombieCallback('buffering stream')) return;
        _updatePlaybackStartup();
        // Only log while we haven't seen playback yet — a server stuck at 0:00
        // usually sits in buffering=true forever, or flips to false with no frame.
        if (!_sawFirstFrame) {
          appDebugLog(
            '⏳ [STUCK_DEBUG] PlayerScreen#$_sid buffering=$buffering for "$_currentProvider" '
            '(pos=${_player.state.position} dur=${_player.state.duration})',
          );
        }
      }),
    );
  }

  String? _playbackArtworkUrl(SearchResult? media) {
    final poster = media?.posterPath;
    return poster != null && poster.isNotEmpty
        ? tmdbArtworkUrl(poster, 'w342')
        : tmdbArtworkUrl(media?.backdropPath, 'w300');
  }

  /// Title/artwork for the OS media session (headset & media-key controls).
  MediaSessionMetadata _mediaSessionMetadata() {
    final media = ref.read(selectedMediaProvider);
    final title = widget.directStreamTitle ?? media?.title ?? media?.name ?? 'Nivio';

    String? subtitle;
    if (widget.directStreamTitle != null) {
      subtitle = widget.isLive ? 'Live Stream' : null;
    } else if (widget.mediaType == 'tv' ||
        widget.mediaType == 'anime' ||
        (media?.mediaType == 'tv')) {
      subtitle = 'Season ${widget.season} · Episode $_currentEpisode';
    }

    final artUrl = widget.directStreamTitle == null
        ? _playbackArtworkUrl(media)
        : null;
    return MediaSessionMetadata(title: title, subtitle: subtitle, artUrl: artUrl);
  }

  void _updateDiscordActivity({bool? isPlaying, bool force = false}) {
    // DiscordRpcService routes to the desktop IPC or the mobile Gateway itself.
    final playing = isPlaying ?? _player.state.playing;
    final media = ref.read(selectedMediaProvider);
    final title = widget.directStreamTitle ??
        media?.title ??
        media?.name ??
        'Video';

    if (!playing) {
      DiscordRpcService.instance.setPaused(title: title);
      return;
    }

    final pos = _player.state.position;
    final now = DateTime.now();

    // Check if seek occurred (> 10s difference from expected time)
    if (!force) {
      final elapsedSinceLastSync = now.difference(_lastDiscordSync);
      if (elapsedSinceLastSync.inSeconds < 5) return;
      final expectedPos = _lastDiscordPos + elapsedSinceLastSync;
      final diff = (pos - expectedPos).inSeconds.abs();
      // If position is roughly what Discord is already displaying, don't spam IPC
      if (diff < 10) return;
    }

    _lastDiscordSync = now;
    _lastDiscordPos = pos;

    String? details;
    if (widget.directStreamTitle != null) {
      details = widget.isLive ? 'Live Stream' : 'Streaming';
    } else if (widget.mediaType == 'tv' ||
        widget.mediaType == 'anime' ||
        (media?.mediaType == 'tv')) {
      details = 'Season ${widget.season} · Episode $_currentEpisode';
    } else {
      details = 'Movie';
    }

    final posterUrl = _playbackArtworkUrl(media);
    final startedAt = now.subtract(pos);

    DiscordRpcService.instance.setWatching(
      title: title,
      details: details,
      posterUrl: posterUrl,
      startedAt: startedAt,
    );
  }

  bool get _hasWatchPartyContext {
    return _resolvedWatchPartyCode != null && _resolvedWatchPartyRole != null;
  }

  bool get _hasActiveWatchPartySession {
    final service = _watchPartyService ?? ref.read(watchPartyServiceProvider);
    return service?.isInSession == true;
  }

  String? get _resolvedWatchPartyCode {
    final fromRoute = (widget.watchPartyCode ?? '').trim();
    if (fromRoute.isNotEmpty) return fromRoute.toUpperCase();

    final service = _watchPartyService ?? ref.read(watchPartyServiceProvider);
    final fromService = (service?.sessionCode ?? '').trim();
    if (service?.isInSession == true && fromService.isNotEmpty) {
      return fromService.toUpperCase();
    }
    return null;
  }

  WatchPartyRole? get _resolvedWatchPartyRole {
    final fromRoute = widget.watchPartyRole;
    if (fromRoute != null) return fromRoute;

    final service = _watchPartyService ?? ref.read(watchPartyServiceProvider);
    if (service?.isInSession != true) return null;
    return service!.isHost ? WatchPartyRole.host : WatchPartyRole.participant;
  }

  void _initializeWatchParty() {
    if (!_hasWatchPartyContext && !_hasActiveWatchPartySession) return;
    unawaited(_initializeWatchPartyInternal());
  }

  Future<void> _initializeWatchPartyInternal() async {
    final service = ref.read(watchPartyServiceProvider);
    if (service == null) {
      if (!mounted) return;
      _messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'Watch Party unavailable. Configure SUPABASE_URL and SUPABASE_ANON_KEY.',
          ),
        ),
      );
      return;
    }

    _watchPartyService = service;
    _watchPartyPlaybackSub ??= service.playbackStream.listen((playback) {
      if ((!_hasWatchPartyContext && !service.isInSession)) {
        return;
      }
      unawaited(_applyWatchPartyPlayback(playback));
    });
    _watchPartySessionSub ??= service.sessionStream.listen((session) {
      if (!mounted) return;
      setState(() {
        _watchPartySession = session;
      });
      _updateWatchPartyHostSyncTimer();
    });
    _watchPartyErrorSub ??= service.errorStream.listen((message) {
      if (!mounted || message.trim().isEmpty) return;
      _messenger.showSnackBar(SnackBar(content: Text(message.trim())));
    });

    final targetCode = _resolvedWatchPartyCode;
    final targetRole = _resolvedWatchPartyRole;
    if (targetCode == null || targetRole == null) return;

    final existingCode = service.currentSession?.sessionCode.toUpperCase();

    bool ok = true;
    if (existingCode != targetCode) {
      if (targetRole == WatchPartyRole.host) {
        final created = await service.createSession(preferredCode: targetCode);
        ok = created != null;
      } else {
        ok = await service.joinSession(targetCode);
      }
    }
    if (!mounted) return;

    if (!ok) {
      _messenger.showSnackBar(
        const SnackBar(content: Text('Unable to connect to watch party')),
      );
      return;
    }

    setState(() {
      _watchPartySession = service.currentSession;
    });
    _updateWatchPartyHostSyncTimer();
    _scheduleWatchPartyBootstrapSyncs();

    if (!service.isHost) {
      unawaited(service.requestStateSync(reason: 'player_opened'));
    }
  }

  void _scheduleWatchPartyBootstrapSyncs() {
    if (_watchPartyService?.isInSession != true ||
        _watchPartyService?.isHost != true) {
      return;
    }

    unawaited(_broadcastWatchPartyPlayback(force: true));
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      unawaited(_broadcastWatchPartyPlayback(force: true));
    });
    Future.delayed(const Duration(milliseconds: 2600), () {
      if (!mounted) return;
      unawaited(_broadcastWatchPartyPlayback(force: true));
    });
  }

  void _updateWatchPartyHostSyncTimer() {
    final shouldSync =
        _watchPartyService?.isInSession == true &&
        _watchPartyService?.isHost == true &&
        (_watchPartyService?.controllerId == null ||
            (_watchPartyService?.controllerId ?? '').trim().isEmpty) &&
        _streamAttached;
    if (!shouldSync) {
      _watchPartyHostSyncTimer?.cancel();
      _watchPartyHostSyncTimer = null;
      return;
    }
    if (_watchPartyHostSyncTimer != null) return;
    _watchPartyHostSyncTimer = Timer.periodic(
      _watchPartyHostPeriodicSyncInterval,
      (_) => unawaited(_broadcastWatchPartyPlayback(force: true)),
    );
  }

  Future<void> _broadcastWatchPartyPlayback({required bool force}) async {
    final service = _watchPartyService;
    if (service == null ||
        !service.canControlPlayback ||
        _isApplyingWatchPartyState) {
      return;
    }

    if (!_useNativePlayer && _player.state.duration == Duration.zero) {
      return;
    }

    final now = DateTime.now();
    if (!force &&
        _lastWatchPartyBroadcastAt != null &&
        now.difference(_lastWatchPartyBroadcastAt!) <
            _watchPartyHostProgressInterval) {
      return;
    }

    final position = _player.state.position;
    final isPlaying = _player.state.playing;

    final mediaType = _resolvedWatchPartyMediaType();

    await service.syncPlayback(
      mediaId: widget.mediaId,
      mediaType: mediaType,
      providerIndex: _currentProviderIndex,
      season: widget.season,
      episode: _currentEpisode,
      positionMs: position.inMilliseconds,
      isPlaying: isPlaying,
    );
    _lastWatchPartyBroadcastAt = now;
  }


  String _resolvedWatchPartyMediaType() {
    final fromWidget = (widget.mediaType ?? '').trim();
    if (fromWidget.isNotEmpty) return fromWidget;
    final fromSelected = (ref.read(selectedMediaProvider)?.mediaType ?? '')
        .trim();
    if (fromSelected.isNotEmpty) return fromSelected;
    return 'movie';
  }

  Future<void> _applyWatchPartyPlayback(
    WatchPartyPlaybackState playback,
  ) async {
    final service = _watchPartyService;
    if (!mounted || service == null) return;
    if (playback.hostId == service.userId) return;

    if (playback.mediaId != widget.mediaId) {
      _syncRouteToWatchPartyPlayback(playback);
      return;
    }

    if (playback.season != widget.season ||
        playback.episode != _currentEpisode) {
      _syncRouteToWatchPartyPlayback(playback);
      return;
    }

    if (!_streamAttached) return;

    if (_useNativePlayer) {
      if (_isApplyingWatchPartyState) return;
      _isApplyingWatchPartyState = true;
      try {
        final state = _kwikPlayerKey.currentState;
        if (state == null) return;
        
        final expectedMs = playback.expectedPositionMs;
        final currentMs = _nativePosition.inMilliseconds;
        final driftMs = (currentMs - expectedMs).abs();

        if (driftMs > _watchPartyDriftThresholdMs) {
          await state.seekTo(Duration(milliseconds: math.max(0, expectedMs)));
        }

        if (playback.isPlaying && !_isNativePlaying) {
          await state.play();
        } else if (!playback.isPlaying && _isNativePlaying) {
          await state.pause();
        }
      } finally {
        Future.delayed(const Duration(milliseconds: 350), () {
          _isApplyingWatchPartyState = false;
        });
      }
      return;
    }

    if ((_player.state.duration == Duration.zero)) {
      _pendingWatchPartyPlayback = playback;
      return;
    }
    if (_isApplyingWatchPartyState) return;

    _isApplyingWatchPartyState = true;
    try {
      final expectedMs = playback.expectedPositionMs;
      final currentMs = _player.state.position.inMilliseconds;
      final driftMs = (currentMs - expectedMs).abs();

      if (driftMs > _watchPartyDriftThresholdMs) {
        await _player.seek(
          Duration(milliseconds: math.max(0, expectedMs)),
        );
      }

      final localIsPlaying = _player.state.playing;
      if (playback.isPlaying && !localIsPlaying) {
        await _player.play();
      } else if (!playback.isPlaying && localIsPlaying) {
        await _player.pause();
      }
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        _isApplyingWatchPartyState = false;
      });
    }
  }

  void _syncRouteToWatchPartyPlayback(WatchPartyPlaybackState playback) {
    if (_isPartyRouteSyncInFlight || !mounted) return;
    _isPartyRouteSyncInFlight = true;

    final playbackType = playback.mediaType.trim().isNotEmpty
        ? playback.mediaType.trim()
        : (widget.mediaType ?? 'movie');

    final query = <String, String>{
      'season': '${playback.season}',
      'episode': '${playback.episode}',
      if (playbackType.isNotEmpty) 'type': playbackType,
      if (playback.providerIndex != null)
        'provider': '${math.max(0, playback.providerIndex!)}',
      if (_resolvedWatchPartyCode != null)
        'partyCode': _resolvedWatchPartyCode!,
      if (_resolvedWatchPartyRole != null)
        'partyRole': _resolvedWatchPartyRole!.queryValue,
    };

    context.pushReplacement(
      Uri(
        path: '/player/${playback.mediaId}',
        queryParameters: query,
      ).toString(),
    );
  }

  Future<void> _showWatchPartyDetailsSheet() async {
    final service = _watchPartyService;
    final session = _watchPartySession;
    if (service == null || session == null || !mounted) return;

    final shouldLeave = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      useRootNavigator: true,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        final maxHeight = MediaQuery.sizeOf(sheetContext).height * 0.8;
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: ColoredBox(
              color: NivioTheme.sheetColorOf(context, fallback: const Color(0xFF141414)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 8),
                  Center(
                    child: Container(
                      width: 42,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white24,
                        borderRadius: BorderRadius.circular(999),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 10, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Watch Party ${session.sessionCode}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Close',
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(
                      '${session.participantCount} participants',
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      itemCount: session.participants.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (context, index) {
                        if (index == session.participants.length) {
                          return ListTile(
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            tileColor: Colors.red.withValues(alpha: 0.12),
                            leading: const Icon(
                              Icons.logout_rounded,
                              color: Colors.white,
                            ),
                            title: Text(
                              service.isHost
                                  ? 'End Watch Party'
                                  : 'Leave Watch Party',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            onTap: () => Navigator.pop(sheetContext, true),
                          );
                        }

                        final participant = session.participants[index];
                        final canManageControl =
                            service.isHost &&
                            !participant.isHost &&
                            participant.id != service.userId;
                        final hasControl =
                            session.controllerId == participant.id;
                        return ListTile(
                          dense: true,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          tileColor: Colors.white.withValues(alpha: 0.05),
                          leading: _buildWatchPartyAvatar(participant),
                          title: Text(
                            participant.name,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: participant.isHost
                              ? const Text(
                                  'Host',
                                  style: TextStyle(color: Colors.white70),
                                )
                              : (hasControl
                                    ? const Text(
                                        'Can control playback',
                                        style: TextStyle(color: Colors.white70),
                                      )
                                    : null),
                          trailing: canManageControl
                              ? TextButton(
                                  onPressed: () async {
                                    if (hasControl) {
                                      await service.setPlaybackController(null);
                                    } else {
                                      await service.setPlaybackController(
                                        participant.id,
                                      );
                                    }
                                    if (!mounted) return;
                                    _messenger.showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          hasControl
                                              ? '${participant.name} no longer has control'
                                              : '${participant.name} can now control playback',
                                        ),
                                        duration: const Duration(seconds: 2),
                                      ),
                                    );
                                  },
                                  child: Text(
                                    hasControl ? 'Revoke' : 'Give control',
                                    style: TextStyle(
                                      color: NivioTheme.accentColorOf(context),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                )
                              : null,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ).whenComplete(() {
      if (mounted && !_isPipMode) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });

    if (shouldLeave != true || !mounted) return;
    if (service.isHost) {
      await service.endSession();
    } else {
      await service.leaveSession();
    }
    if (!mounted) return;
    setState(() {
      _watchPartySession = null;
    });
    _watchPartyHostSyncTimer?.cancel();
    _watchPartyHostSyncTimer = null;
  }

  Widget _buildWatchPartyAvatar(WatchPartyParticipant participant) {
    final initials = _participantInitials(participant.name);
    final photoUrl = (participant.photoUrl ?? '').trim();
    if (photoUrl.isNotEmpty) {
      return CircleAvatar(
        radius: 18,
        backgroundColor: Colors.white12,
        backgroundImage: avatarArtworkImage(context, photoUrl, 36),
      );
    }

    return CircleAvatar(
      radius: 18,
      backgroundColor: participant.isHost
          ? NivioTheme.accentColorOf(context).withValues(alpha: 0.35)
          : Colors.white12,
      child: Text(
        initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  String _participantInitials(String name) {
    final parts = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) return parts.first[0].toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  void _checkNextEpisode() {
    late Duration position;
    late Duration duration;

    if (_useNativePlayer) {
      position = _nativePosition;
      duration = _nativeDuration;
    } else {
      if ((_player.state.duration == Duration.zero)) return;
      position = _player.state.position;
      duration = _player.state.duration;
    }

    if (duration.inSeconds <= 0) return;
    if (_isLoading) return;

    // --- Skip Intro/Outro tracking ---
    final opSkip = _activeSkipTimes.where((s) => s.type == 'op' || s.type == 'mixed-op').firstOrNull;
    final isInIntro = opSkip != null && position >= opSkip.startTime && position < opSkip.endTime;
    if (isInIntro != _isInIntroSegment) {
      setState(() { _isInIntroSegment = isInIntro; });
      if (isInIntro && ref.read(autoSkipIntroOutroProvider)) {
        _skipIntro();
      }
    }

    final edSkip = _activeSkipTimes.where((s) => s.type == 'ed' || s.type == 'mixed-ed').firstOrNull;
    final isInOutro = edSkip != null && position >= edSkip.startTime && position < edSkip.endTime;
    if (isInOutro != _isInOutroSegment) {
      setState(() { _isInOutroSegment = isInOutro; });
      if (isInOutro && ref.read(autoSkipIntroOutroProvider)) {
        _skipOutro();
      }
    }

    // --- Next Episode (trigger 15s before the actual end of the video) ---
    if (!_showNextEpisodeButton && !_nextEpisodeDismissed && _hasNextEpisode() && duration.inSeconds > 60) {
      final remaining = duration.inSeconds - position.inSeconds;
      if (remaining <= 15) {
        _showNextEpisodePopup();
      }
    }

    if (duration.inSeconds > 60 && position >= duration - const Duration(seconds: 10)) {
      _markAsCompleted();
    }
  }

  void _skipIntro() {
    final opSkip = _activeSkipTimes.where((s) => s.type == 'op' || s.type == 'mixed-op').firstOrNull;
    if (opSkip == null) return;

    if (_useNativePlayer) {
      _kwikPlayerKey.currentState?.seekTo(opSkip.endTime);
    } else {
      _player.seek(opSkip.endTime);
    }
    setState(() { _isInIntroSegment = false; });
  }

  void _skipOutro() {
    final edSkip = _activeSkipTimes.where((s) => s.type == 'ed' || s.type == 'mixed-ed').firstOrNull;
    if (edSkip == null) return;

    if (_useNativePlayer) {
      _kwikPlayerKey.currentState?.seekTo(edSkip.endTime);
    } else {
      _player.seek(edSkip.endTime);
    }
    setState(() { _isInOutroSegment = false; });
  }

  Future<void> _prefetchNextEpisode() async {
    if (_isPrefetching) return;
    if (!_hasNextEpisode()) return;
    
    // For P2P streams, prefetch next episode if binge mode is active
    if (_currentProvider == 'Nivio Torrents') {
      if (_bingeMode) {
        _prefetchBingeNext();
      }
      return;
    }
    if (_usesStreamPicker) return;
    // Don't prefetch while streaming a still-downloading item.
    if (_isDownloadStream) return;

    final nextEp = _currentEpisode + 1;
    if (_prefetchedStreams.containsKey(nextEp)) return;

    final media = ref.read(selectedMediaProvider);
    if (media == null || (media.mediaType != 'tv' && media.mediaType != 'anime')) return;

    _isPrefetching = true;
    try {
      final streamingService = ref.read(streamingServiceProvider);
      final settingsQuality = ref.read(videoQualityProvider);
      final manualQuality = ref.read(selectedQualityProvider);
      final preferredQuality = manualQuality ?? (settingsQuality == 'auto' ? null : settingsQuality);
      final subDubPref = ref.read(languagePreferencesProvider).animePreferredAudio;

      final result = await streamingService.fetchStreamUrl(
        media: media,
        season: widget.season,
        episode: nextEp,
        preferredQuality: preferredQuality,
        providerIndex: _currentProviderIndex,
        subDubPreference: subDubPref,
        preferredAudio: _selectedAudioOverride,
      );
      
      if (result != null && mounted) {
        _prefetchedStreams[nextEp] = result;
      }
    } catch (_) {
      // Ignore prefetch errors silently
    } finally {
      if (mounted) _isPrefetching = false;
    }
  }

  // —————————————————————————————————————————————————————————————————————————————————————————— Season data fetch ——————————————————————————————————————————————————————————————————————————————————————————
  Future<void> _fetchSeasonData() async {
    try {
      final media = ref.read(selectedMediaProvider);
      if (media?.mediaType == 'anime') {
        final anilistService = ref.read(aniListServiceProvider);
        final seasonData = await anilistService.getAnimeSeasonData(widget.mediaId);
        if (mounted) {
          setState(() {
            _currentSeasonData = seasonData;
          });
        }
        return;
      }

      final tmdbService = ref.read(tmdbServiceProvider);
      final seasonData = await tmdbService.getSeasonInfo(
        widget.mediaId,
        widget.season,
      );
      if (mounted) {
        setState(() {
          _currentSeasonData = seasonData;
        });
      }
    } catch (_) {}
  }

  // —————————————————————————————————————————————————————————————————————————————————————————— Next episode popup ——————————————————————————————————————————————————————————————————————————————————————————
  void _showNextEpisodePopup() {
    if (!mounted || _showNextEpisodeButton || _nextEpisodeDismissed || _nextEpisodeCountdown != null) return;
    // Binge mode always counts down (continuous play), even if the global
    // auto-play-next setting is off.
    final autoPlay = ref.read(autoPlayNextEpisodeProvider) || _bingeMode;
    if (!autoPlay) {
      setState(() {
        _showNextEpisodeButton = true;
        _nextEpisodeCountdown = null;
      });
      _nextEpNotifier.value = const _NextEpState(show: true, countdown: null);
      _showOverlayEntry();
      return;
    }
    setState(() {
      _showNextEpisodeButton = true;
      _nextEpisodeCountdown = 15;
    });
    _showOverlayEntry();
    _beginNextEpisodeCountdown(15);
  }

  /// Starts (or restarts) the auto-advance countdown, and — in binge mode —
  /// kicks off the medium prefetch so the next episode is ready by 0s.
  void _beginNextEpisodeCountdown(int start) {
    _nextEpisodeCountdown = start;
    _nextEpNotifier.value = _NextEpState(show: true, countdown: start);
    if (_bingeMode) _prefetchBingeNext();
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _nextEpisodeCountdown = (_nextEpisodeCountdown ?? 1) - 1);
      _nextEpNotifier.value = _NextEpState(
        show: true,
        countdown: _nextEpisodeCountdown,
      );
      if ((_nextEpisodeCountdown ?? 0) <= 0) {
        timer.cancel();
        _playNextEpisode();
      }
    });
  }

  Future<void> _toggleBingeMode() async {
    final enabling = !_bingeMode;
    setState(() => _bingeMode = enabling);
    if (enabling) {
      await _refreshBingeGroup();
      if (!mounted || !_bingeMode) return;
      _prefetchBingeNext();
    }
    // Rebuild the overlay so it reflects the new binge state immediately.
    if (_showNextEpisodeButton) {
      _removeOverlayEntry();
      _showOverlayEntry();
      // If the card was showing without a countdown, binge starts one now
      // (which also triggers the prefetch); turning binge off stops it.
      if (enabling && _nextEpisodeCountdown == null) {
        _beginNextEpisodeCountdown(15);
      } else if (!enabling) {
        _nextEpisodeTimer?.cancel();
        setState(() => _nextEpisodeCountdown = null);
        _nextEpNotifier.value = const _NextEpState(show: true, countdown: null);
      }
    }
  }

  Future<void> _refreshBingeGroup() async {
    final media = ref.read(selectedMediaProvider) ?? _cachedMedia;
    if (media == null) return;
    final group = await _cachedTorrentService?.recallReleaseGroup(media);
    if (mounted && _bingeMode && group != _bingeGroup) {
      setState(() => _bingeGroup = group);
    }
  }

  /// Medium prefetch: while the up-next card counts down, pre-add the next
  /// episode's torrent to rqbit so the switch is near-instant. Torrents only.
  void _prefetchBingeNext() {
    if (!_bingeMode || _currentProvider != 'Nivio Torrents') return;
    if (!_hasNextEpisode()) return;
    final media = ref.read(selectedMediaProvider) ?? _cachedMedia;
    if (media == null) return;
    final nextEp = _currentEpisode + 1;
    final resMatch = RegExp(r'\d{3,4}').firstMatch(_streamResult?.quality ?? '');
    final resolution = resMatch?.group(0) ?? '1080';
    unawaited(
      _cachedTorrentService?.prefetchEpisode(
        media: media,
        episode: nextEp,
        season: widget.season,
        resolution: resolution,
      ) ??
          Future.value(),
    );
  }

  Future<void> _markAsCompleted() async {
    if (_isDirectStream) return;
    final media = ref.read(selectedMediaProvider);
    if (media == null) return;
    
    Duration dur;
    if (_useNativePlayer) {
      dur = _nativeDuration;
    } else {
      dur = _player.state.duration;
    }

    if (dur.inSeconds <= 0) {
      appDebugLog('⚠️ Ignoring _markAsCompleted because duration is 0 (playback likely failed or stream ended prematurely)');
      return;
    }

    final historyService = ref.read(watchHistoryServiceProvider);
    await historyService.updateProgress(
      tmdbId: widget.mediaId,
      mediaType: media.mediaType,
      title: media.title ?? media.name ?? 'Unknown',
      posterPath: media.posterPath ?? media.backdropPath,
      currentSeason: widget.season,
      currentEpisode: _currentEpisode,
      totalSeasons: 1,
      totalEpisodes: null,
      lastPosition: dur,
      totalDuration: dur,
    );
  }

  bool _hasNextEpisode() {
    final media = ref.read(selectedMediaProvider);
    final effectiveMediaType = media?.mediaType ?? widget.mediaType;
    if (effectiveMediaType != 'tv' && effectiveMediaType != 'anime') return false; // Movies return false

    // Check if the next episode exists locally in completed downloads or active downloads
    final nextDownloaded = DownloadService.findPlayableDownload(
      mediaId: widget.mediaId,
      season: widget.season,
      episode: _currentEpisode + 1,
    );
    if (nextDownloaded != null) return true;

    final nextInProgress = DownloadService.findInProgressDownload(
      mediaId: widget.mediaId,
      season: widget.season,
      episode: _currentEpisode + 1,
    );
    if (nextInProgress != null) return true;
    
    if (_prefetchedStreams.containsKey(_currentEpisode + 1)) return true;
    
    if (_currentSeasonData != null) {
      final autoSkipFiller = ref.read(autoSkipFillerProvider);
      if (autoSkipFiller && _isAnimeMedia(media) && _fillerData.fillerEpisodes.isNotEmpty) {
        int next = _currentEpisode + 1;
        while (_fillerData.isFiller(next) && next <= _currentSeasonData!.episodes.length) {
          next++;
        }
        return next <= _currentSeasonData!.episodes.length;
      }
      return _currentEpisode < _currentSeasonData!.episodes.length;
    }
    
    return false;
  }

  /// When a title reaches its end, automatically move it to the Completed
  /// bucket of the watchlist instead of asking whether to remove it. Nothing
  /// is deleted — finished titles simply flow from Watching -> Completed and
  /// stay in the library. Anime completion is also pushed to AniList/MAL.
  Future<void> _markWatchlistCompletedIfNeeded() async {
    final media = ref.read(selectedMediaProvider);
    if (media == null) return;

    final watchlistService = ref.read(watchlistServiceProvider);
    final items = watchlistService.getAllItems();

    final mediaTitle = (media.title ?? media.name ?? '').toLowerCase();
    final match = items.where((w) =>
      w.id == widget.mediaId ||
      w.title.toLowerCase() == mediaTitle
    ).firstOrNull;

    if (match == null) return;
    if (match.watchStatus == WatchStatus.completed) return;

    await watchlistService.updateWatchStatus(
      match.id,
      WatchStatus.completed,
      currentEpisode: match.currentEpisode,
      totalEpisodes: match.totalEpisodes,
    );
    ref.read(watchlistRefreshProvider.notifier).refresh();

    if (match.mediaType == 'anime' || match.anilistId != null || match.malId != null) {
      unawaited(
        AnimeTrackingCoordinator.instance.syncWatchStatus(
          anilistId: match.anilistId ?? (match.mediaType == 'anime' ? match.id : null),
          malId: match.malId,
          status: WatchStatus.completed,
          episode: match.currentEpisode ?? 1,
        ),
      );
    }

    if (mounted) {
      _messenger.showSnackBar(
        SnackBar(content: Text('Marked ${match.title} as completed')),
      );
    }
  }

  void _playNextEpisode() {
    final autoSkipFiller = ref.read(autoSkipFillerProvider);
    final media = ref.read(selectedMediaProvider);
    int nextEpisode = _currentEpisode + 1;

    if (autoSkipFiller && _isAnimeMedia(media) && _fillerData.fillerEpisodes.isNotEmpty) {
      final maxEp = _currentSeasonData?.episodes.length ?? 99999;
      int skippedCount = 0;
      while (_fillerData.isFiller(nextEpisode) && nextEpisode <= maxEp) {
        nextEpisode++;
        skippedCount++;
      }

      if (skippedCount > 0 && mounted) {
        if (nextEpisode > maxEp) {
          _messenger.showSnackBar(
            SnackBar(
              content: const Text('Reached end of season (no more non-filler episodes)'),
              duration: const Duration(seconds: 3),
              backgroundColor: NivioTheme.accentColorOf(context),
            ),
          );
          return;
        }
        _messenger.showSnackBar(
          SnackBar(
            content: Text(
              'Skipped $skippedCount filler episode${skippedCount > 1 ? 's' : ''} -> Playing Episode $nextEpisode',
            ),
            duration: const Duration(seconds: 3),
            backgroundColor: NivioTheme.accentColorOf(context),
          ),
        );
      }
    }

    _playEpisode(nextEpisode);
  }

  /// A series/anime episode from a provider (not a live or IPTV direct stream),
  /// so previous/next episode make sense.
  bool _isEpisodic(SearchResult? media) {
    if (_isDirectStream || widget.isLive) return false;
    final type = media?.mediaType ?? widget.mediaType;
    return type == 'tv' || type == 'anime';
  }

  /// True while the season's episode list is unknown (still loading), so the
  /// button doesn't flicker; false on the season's last episode.
  bool get _hasNextEpisodeInSeason {
    final episodes = _currentSeasonData?.episodes;
    if (episodes == null || episodes.isEmpty) return true;
    return _currentEpisode < episodes.length;
  }

  void _playEpisode(int episodeNumber) {
    if (_currentEpisode == episodeNumber) return;
    _nextEpisodeTimer?.cancel();
    _removeOverlayEntry();
    
    final media = ref.read(selectedMediaProvider);
    final effectiveMediaType = media?.mediaType ?? widget.mediaType;
    if (effectiveMediaType != 'tv' && effectiveMediaType != 'anime') return;

    _player.stop();
    _progressTimer?.cancel();
    setState(() {
      _currentEpisode = episodeNumber;
      _reclaimedPlayback = false;
      _showNextEpisodeButton = false;
      _nextEpisodeDismissed = false;
      _nextEpisodeCountdown = null;
      _isLoading = true;
      _error = null;
      _retryCount = 0;
      _streamResult = null;
      _runningFetchers = null;
      _nativePosition = Duration.zero;
      _nativeDuration = Duration.zero;
      _skipTimes = [];
      _chapterSkipTimes = [];
      _isInIntroSegment = false;
      _isInOutroSegment = false;
      _isFetchingSkipTimes = false;
      _prepareProvidersFuture = null;
    });
    
    _initializePlayer(isRetry: false);
  }

  void _showEpisodesBottomSheet() {
    final media = ref.read(selectedMediaProvider);
    if (media == null || (media.mediaType != 'tv' && media.mediaType != 'anime')) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) => _EpisodePickerSheet(
        mediaId: widget.mediaId,
        currentSeason: widget.season,
        currentEpisode: _currentEpisode,
        mediaType: media.mediaType,
        watchPartyCode: widget.watchPartyCode,
        watchPartyRole: widget.watchPartyRole,
        providerIndex: _currentProviderIndex,
        fillerData: _fillerData,
        onEpisodeSelected: (episodeNum) {
          _playEpisode(episodeNum);
        },
      ),
    ).whenComplete(() {
      if (mounted && !_isPipMode) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });
  }

  Future<void> _switchToProvider(int providerIndex) async {
    if (providerIndex == _currentProviderIndex) return;

    await _saveProgress();

    if (mounted) {
      _messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Switching to ${_providerSelectorLabel(providerIndex)}...',
          ),
          duration: const Duration(seconds: 2),
          backgroundColor: NivioTheme.accentColorOf(context),
        ),
      );
    }

    _disposePlayer();

    setState(() {
      _isManualProviderSwitch = true;
      _currentProviderIndex = providerIndex;
      _isLoading = true;
      _error = null;
      _retryCount = 0;
      _streamResult = null;
      _runningFetchers = null;
    });

    ref.read(watchHistoryServiceProvider).saveTrackPreferences(widget.mediaId, providerIndex: providerIndex);

    await _initializePlayer();
  }

  String _providerSelectorLabel(int index) {
    final media = ref.read(selectedMediaProvider);
    return ref.read(streamingServiceProvider).getProviderName(
      index,
      isAnime: _isAnimeMedia(media),
    );
  }

  String _normalizeQualityLabel(String value) {
    final v = value.toLowerCase().trim();
    if (v.isEmpty) return '';
    if (v == 'default' || v == 'auto') return 'auto';

    final pMatch = RegExp(r'(\d{3,4})p').firstMatch(v);
    if (pMatch != null) return '${pMatch.group(1)}p';

    final rawNumber = RegExp(r'\b(\d{3,4})\b').firstMatch(v);
    if (rawNumber != null) return '${rawNumber.group(1)}p';

    return value;
  }

  int _qualityScore(String quality) {
    final normalized = _normalizeQualityLabel(quality);
    if (normalized == 'auto') return -1;
    final match = RegExp(r'(\d{3,4})p').firstMatch(normalized);
    if (match != null) return int.tryParse(match.group(1)!) ?? 0;
    return 0;
  }

  List<String> _buildQualityOptions() {
    final stream = _streamResult;
    if (stream == null) return const [];

    final options = <String>{};
    for (final quality in stream.availableQualities) {
      final normalized = _normalizeQualityLabel(quality);
      if (normalized.isNotEmpty) options.add(normalized);
    }
    for (final source in stream.sources) {
      final normalized = _normalizeQualityLabel(source.quality);
      if (normalized.isNotEmpty) options.add(normalized);
    }
    if (options.isEmpty) {
      final fallback = _normalizeQualityLabel(stream.quality);
      if (fallback.isNotEmpty) options.add(fallback);
    }

    options.add('auto');

    final ordered = options.toList()
      ..sort((a, b) => _qualityScore(b).compareTo(_qualityScore(a)));
    return ordered;
  }

  List<PopupMenuEntry<String>> _buildQualityMenuItems() {
    final selectedRaw =
        ref.read(selectedQualityProvider) ?? _streamResult?.quality ?? 'auto';
    final selected = _normalizeQualityLabel(selectedRaw);

    return _buildQualityOptions().map((quality) {
      final isSelected = quality == selected;
      return PopupMenuItem<String>(
        value: quality,
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.check_circle : Icons.circle_outlined,
              color: isSelected
                  ? NivioTheme.accentColorOf(context)
                  : Colors.white70,
              size: 18,
            ),
            const SizedBox(width: 12),
            Text(
              quality.toUpperCase(),
              style: TextStyle(
                color: isSelected
                    ? NivioTheme.accentColorOf(context)
                    : Colors.white,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      );
    }).toList();
  }

  void _applyDisplaySettings({bool refreshUi = true}) {
    if (refreshUi && mounted) {
      setState(() {});
    }
  }

  List<PopupMenuEntry<String>> _buildDisplayMenuItems() {
    return _displayFitOrder.map((fitKey) {
      final isSelected = fitKey == _selectedDisplayFitKey;
      final label = _displayFitLabels[fitKey] ?? fitKey;
      return PopupMenuItem<String>(
        value: fitKey,
        child: Row(
          children: [
            Icon(
              isSelected ? Icons.check_circle : Icons.circle_outlined,
              color: isSelected
                  ? NivioTheme.accentColorOf(context)
                  : Colors.white70,
              size: 18,
            ),
            const SizedBox(width: 12),
            Text(
              label,
              style: TextStyle(
                color: isSelected
                    ? NivioTheme.accentColorOf(context)
                    : Colors.white,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
              ),
            ),
          ],
        ),
      );
    }).toList();
  }

  Future<void> _loadSubtitleFromFile(StateSetter setDialogState) async {
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: ['srt', 'vtt'],
      );
      if (file != null && file.path != null) {
        final filePath = file.path!;
        final fileName = file.name;
        final trackName = 'Local: $fileName';
        final newTrack = SubtitleTrack.uri('file://' + filePath, title: trackName);
        await _player.setSubtitleTrack(newTrack);
        
        // Persist local custom subtitle
        try {
          final prefs = await SharedPreferences.getInstance();
          final customSubKey = 'custom_sub_${widget.mediaId}_${widget.season}_$_currentEpisode';
          await prefs.setString(customSubKey, json.encode({
            'type': 'file',
            'name': trackName,
            'url': filePath,
          }));
          await ref.read(watchHistoryServiceProvider).saveTrackPreferences(widget.mediaId, subtitleTrack: trackName);
        } catch (e) {
          debugPrint('Failed to save local custom subtitle: $e');
        }

        if (mounted) {
          setDialogState(() {});
          _messenger.showSnackBar(
            SnackBar(content: Text('Loaded local subtitle: $fileName')),
          );
        }
      }
    } catch (e) {
      debugPrint('Error picking subtitle file: $e');
    }
  }

  Future<void> _loadSubtitleFromUrl(StateSetter setDialogState) async {
    final textController = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (context) {
        return AlertDialog(
          backgroundColor: NivioTheme.sheetColorOf(context, fallback: const Color(0xFF1F1F1F)),
          title: const Text('Load Subtitle from URL', style: TextStyle(color: Colors.white, fontSize: 16)),
          content: TextField(
            controller: textController,
            style: const TextStyle(color: Colors.white),
            decoration: const InputDecoration(
              hintText: 'Enter .srt or .vtt link...',
              hintStyle: TextStyle(color: Colors.white30),
              enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.white30)),
              focusedBorder: UnderlineInputBorder(borderSide: BorderSide(color: Colors.redAccent)),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(context, textController.text.trim()),
              child: const Text('Load', style: TextStyle(color: Colors.redAccent)),
            ),
          ],
        );
      },
    );

    if (url != null && url.isNotEmpty) {
      Uri? parsedUri = Uri.tryParse(url);
      if (parsedUri == null || !parsedUri.hasAbsolutePath) {
        if (mounted) {
          _messenger.showSnackBar(
            const SnackBar(content: Text('Invalid URL entered.')),
          );
        }
        return;
      }
      
      final String name = parsedUri.pathSegments.isNotEmpty 
          ? parsedUri.pathSegments.last 
          : 'Remote Subtitle';

      final trackName = 'URL: $name';
      final newTrack = SubtitleTrack.uri(url, title: trackName);
      await _player.setSubtitleTrack(newTrack);

      // Persist remote custom subtitle
      try {
        final prefs = await SharedPreferences.getInstance();
        final customSubKey = 'custom_sub_${widget.mediaId}_${widget.season}_$_currentEpisode';
        await prefs.setString(customSubKey, json.encode({
          'type': 'network',
          'name': trackName,
          'url': url,
        }));
        await ref.read(watchHistoryServiceProvider).saveTrackPreferences(widget.mediaId, subtitleTrack: trackName);
      } catch (e) {
        debugPrint('Failed to save remote custom subtitle: $e');
      }

      if (mounted) {
        setDialogState(() {});
        _messenger.showSnackBar(
          SnackBar(content: Text('Loaded remote subtitle: $name')),
        );
      }
    }
  }

  // ignore: unused_element
  void _showDisplaySelectionBottomSheet() {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          top: false,
          child: ColoredBox(
            color: NivioTheme.sheetColorOf(context, fallback: const Color(0xFF1F1F1F)),
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              children: [
                Center(
                  child: Container(
                    width: 42,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 6, 10),
                  child: Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'Display',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(
                          Icons.close_rounded,
                          color: Colors.white70,
                        ),
                      ),
                    ],
                  ),
                ),
                ..._displayFitOrder.map((fitKey) {
                  final selected = fitKey == _selectedDisplayFitKey;
                  final label = _displayFitLabels[fitKey] ?? fitKey;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      tileColor: selected
                          ? NivioTheme.accentColorOf(
                              context,
                            ).withValues(alpha: 0.16)
                          : Colors.white.withValues(alpha: 0.05),
                      leading: Icon(
                        selected ? Icons.check_circle : Icons.circle_outlined,
                        color: selected
                            ? NivioTheme.accentColorOf(context)
                            : Colors.white70,
                      ),
                      title: Text(
                        label,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: selected
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                      onTap: () {
                        Navigator.of(context).pop();
                        _switchDisplayMode(fitKey);
                      },
                    ),
                  );
                }),
              ],
            ),
          ),
        );
      },
    ).whenComplete(() {
      if (mounted && !_isPipMode) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });
  }

  void _switchDisplayMode(String value) {
    if (!_displayFitOptions.containsKey(value)) return;
    if (value == _selectedDisplayFitKey) return;
    _selectedDisplayFitKey = value;
    _applyDisplaySettings();
  }

  /// Verification reads the first 64 KiB. Track inspection can follow MP4
  /// metadata to a second bounded range. An HLS master also returns variants.
  /// Playing one variant directly saves real time: mpv's
  /// HLS demuxer (ffmpeg) downloads every variant playlist one after another
  /// before the first frame, and slow CDNs take 1-6 s per playlist (VidRock's
  /// three-variant masters cost 10-15 s that way).
  Future<_StreamProbe?> _probeStreamCandidate(
    StreamSource cand,
    Map<String, String> headers, {
    bool readAudioTracks = false,
    bool readVideoHeights = false,
  }) async {
    final client = http.Client();
    final readMp4Tracks = !cand.isM3U8 && (readAudioTracks || readVideoHeights);
    try {
      final uri = Uri.parse(cand.url);
      appDebugLog('🔍 [FLOW] Verifying candidate: ${cand.quality} (${uri.host})');
      final request = http.Request('GET', uri);
      request.headers.addAll(headers);
      request.headers['Range'] = 'bytes=0-65535'; // range request avoids buffering the whole video
      final response = await client.send(request).timeout(const Duration(milliseconds: 2500));
      final status = response.statusCode;
      if (status >= 400) {
        appDebugLog('⚠️ Source "${cand.quality}" returned $status');
        return (
          ok: false, status: status, variants: null, hlsAudio: const <_HlsAudio>[],
          videoHeights: const <int>[], audioTracks: const <String>[],
        );
      }
      appDebugLog('✅ Stream pre-verification passed (${cand.quality}) with status: $status');

      List<_HlsVariant>? variants;
      List<_HlsAudio> hlsAudio = const [];
      List<int> videoHeights = const [];
      List<String> audioTracks = const [];
      try {
        final bytes = <int>[];
        await for (final chunk in response.stream.timeout(const Duration(seconds: 1))) {
          bytes.addAll(chunk.take(65536 - bytes.length));
          if (bytes.length >= 65536) break;
          // A reachability check only needs the first bytes of a progressive file.
          if (!readMp4Tracks && bytes.length >= 16 && !_looksLikeM3u(bytes)) break;
        }
        if (bytes.length < 65536 && _looksLikeM3u(bytes)) {
          final manifest = utf8.decode(bytes, allowMalformed: true);
          videoHeights = M3u8Parser.videoHeights(manifest);
          if (readAudioTracks) audioTracks = M3u8Parser.audioLanguages(manifest);
          variants = _masterVariants(manifest, cand.url);
          if (variants != null) hlsAudio = _masterAudio(manifest, cand.url);
        } else if (readMp4Tracks) {
          final movie = await _readMp4Movie(
            client,
            uri,
            headers,
            response,
            Uint8List.fromList(bytes),
            requireComplete: readAudioTracks,
          );
          if (movie != null) {
            if (readAudioTracks) {
              audioTracks = Mp4Metadata.audioLanguages(movie.data, movie.offset);
            }
            if (readVideoHeights) {
              videoHeights = Mp4Metadata.videoHeights(movie.data, movie.offset);
            }
          }
        }
      } on _StreamProbeFailure catch (failure) {
        return (
          ok: false,
          status: failure.status,
          variants: null,
          hlsAudio: const <_HlsAudio>[],
          videoHeights: const <int>[],
          audioTracks: const <String>[],
        );
      } catch (_) {}
      return (
        ok: true, status: status, variants: variants, hlsAudio: hlsAudio,
        videoHeights: videoHeights, audioTracks: audioTracks,
      );
    } catch (e) {
      appDebugLog('⚠️ Source "${cand.quality}" error: $e');
      return null;
    } finally {
      client.close(); // Abort so a video file isn't downloaded
    }
  }

  Future<({Uint8List data, int offset})?> _readMp4Movie(
    http.Client client,
    Uri uri,
    Map<String, String> headers,
    http.StreamedResponse prefix,
    Uint8List bytes, {
    required bool requireComplete,
  }) async {
    final movie = Mp4Metadata.moviePosition(bytes);
    if (movie == null) return null;
    if (movie.complete ||
        (!requireComplete &&
            Mp4Metadata.videoHeights(bytes, movie.offset).isNotEmpty)) {
      return (data: bytes, offset: movie.offset);
    }
    final contentRange = RegExp(r'^bytes 0-\d+/(\d+)$')
        .firstMatch(prefix.headers['content-range'] ?? '');
    final total = int.tryParse(contentRange?.group(1) ?? '');
    if (prefix.statusCode != HttpStatus.partialContent ||
        total == null ||
        movie.offset >= total) {
      return null;
    }
    // Follow the next atom offset, skipping the media payload. Read only a
    // bounded window of metadata on servers that support byte ranges.
    final limit = (requireComplete ? 512 : 128) * 1024;
    final end = math.min(total, movie.offset + limit) - 1;
    final request = http.Request('GET', uri)..headers.addAll(headers);
    request.headers['Range'] = 'bytes=${movie.offset}-$end';
    final response = await client.send(request).timeout(const Duration(seconds: 2));
    if (response.statusCode == HttpStatus.tooManyRequests) {
      throw const _StreamProbeFailure(HttpStatus.tooManyRequests);
    }
    final actualRange = response.headers['content-range'] ?? '';
    if (response.statusCode != HttpStatus.partialContent ||
        !actualRange.startsWith('bytes ${movie.offset}-')) {
      return null;
    }
    final result = BytesBuilder(copy: false);
    final expectedBytes = end - movie.offset + 1;
    await for (final chunk in response.stream.timeout(const Duration(seconds: 1))) {
      final remaining = expectedBytes - result.length;
      result.add(chunk.length > remaining ? chunk.sublist(0, remaining) : chunk);
      if (result.length == expectedBytes) break;
    }
    final data = result.takeBytes();
    final position = Mp4Metadata.moviePosition(data);
    return position != null && (position.complete || !requireComplete)
        ? (data: data, offset: position.offset)
        : null;
  }

  static bool _looksLikeM3u(List<int> bytes) {
    final head = utf8.decode(bytes.take(32).toList(), allowMalformed: true);
    return head.replaceFirst('﻿', '').trimLeft().startsWith('#EXTM3U');
  }

  /// Variants of an HLS master playlist, or null when the playlist isn't a
  /// master or has renditions other than audio (subtitles, …), which still
  /// need the whole master. Separate audio renditions are handled: see
  /// [_masterAudio] and [_hlsPlayableUrl].
  static List<_HlsVariant>? _masterVariants(String text, String masterUrl) {
    if (text.contains('#EXTINF') || text.contains('#EXT-X-SESSION-KEY')) {
      return null;
    }
    for (final line in const LineSplitter().convert(text)) {
      if (!line.trim().startsWith('#EXT-X-MEDIA:')) continue;
      // Linux only: the trimmed master (see _hlsPlayableUrl). There FFmpeg
      // took 25–40 s to load every rendition before the first frame, long
      // enough for the 15 s watchdog to give up; other platforms open the
      // whole master as before.
      if (!Platform.isLinux || _hlsAttribute(line, 'TYPE') != 'AUDIO') {
        return null;
      }
    }
    final lines = const LineSplitter().convert(text).map((l) => l.trim()).toList();
    final base = Uri.parse(masterUrl);
    final variants = <_HlsVariant>[];
    for (var i = 0; i < lines.length; i++) {
      if (!lines[i].startsWith('#EXT-X-STREAM-INF')) continue;
      String? uri;
      for (var j = i + 1; j < lines.length; j++) {
        if (lines[j].isEmpty) continue;
        if (!lines[j].startsWith('#')) uri = lines[j];
        break;
      }
      if (uri == null) continue;
      final height = int.tryParse(RegExp(r'RESOLUTION=\d+x(\d+)').firstMatch(lines[i])?.group(1) ?? '') ?? 0;
      final bandwidth = int.tryParse(RegExp(r'[^-]BANDWIDTH=(\d+)').firstMatch(' ${lines[i]}')?.group(1) ?? '') ?? 0;
      variants.add((
        url: base.resolve(uri).toString(),
        height: height,
        bandwidth: bandwidth,
        info: lines[i],
        audioGroup: _hlsAttribute(lines[i], 'AUDIO'),
      ));
    }
    if (variants.isEmpty) return null;
    // Highest quality first.
    variants.sort((a, b) => b.height != a.height ? b.height.compareTo(a.height) : b.bandwidth.compareTo(a.bandwidth));
    return variants;
  }

  /// An attribute of an HLS tag line, without quotes (e.g. TYPE, AUDIO).
  static String? _hlsAttribute(String line, String name) {
    final match = RegExp('(?:^|[:,])$name=("([^"]*)"|[^,]*)').firstMatch(line);
    if (match == null) return null;
    return match.group(2) ?? match.group(1);
  }

  /// The separate audio renditions of an HLS master (those with a URI; audio
  /// muxed into the variants has none and needs nothing extra).
  static List<_HlsAudio> _masterAudio(String text, String masterUrl) {
    final base = Uri.parse(masterUrl);
    return [
      for (final raw in const LineSplitter().convert(text))
        if (raw.trim() case final line
            when line.startsWith('#EXT-X-MEDIA:') &&
                _hlsAttribute(line, 'TYPE') == 'AUDIO')
          if ((_hlsAttribute(line, 'URI'), _hlsAttribute(line, 'GROUP-ID'))
              case (final String uri, final String group))
            (
              url: base.resolve(uri).toString(),
              group: group,
              language: _hlsAttribute(line, 'LANGUAGE'),
              name: _hlsAttribute(line, 'NAME') ??
                  _hlsAttribute(line, 'LANGUAGE') ??
                  'Audio',
              isDefault: _hlsAttribute(line, 'DEFAULT') == 'YES',
            ),
    ];
  }

  /// The audio rendition to open first: [language] (the track playing before a
  /// quality switch) or the preferred audio language, else the master's
  /// default, else the first.
  _HlsAudio _pickHlsAudio(List<_HlsAudio> renditions, String? language) {
    final tags = [
      if (language != null && language.isNotEmpty) language.toLowerCase(),
      ...StreamSelection.mpvLanguageTags(_preferredAudioTrackLanguage())
          .toLowerCase()
          .split(',')
          .where((tag) => tag.isNotEmpty),
    ];
    for (final tag in tags) {
      for (final audio in renditions) {
        if (audio.language?.toLowerCase() == tag ||
            audio.name.toLowerCase().contains(tag)) {
          return audio;
        }
      }
    }
    return renditions.where((a) => a.isDefault).firstOrNull ?? renditions.first;
  }

  /// What to open for [variant]. A master whose audio is in separate
  /// renditions makes FFmpeg load every audio and video playlist before the
  /// first frame (NetMirror: 4 languages + 3 qualities, each thousands of
  /// lines, 40–50 s on a slow CDN). So the local proxy serves a trimmed master
  /// with just [variant] and one audio rendition, and the other languages are
  /// added once playback has started (see [_scheduleDeferredHlsAudio]); other
  /// qualities stay on the Quality page. Returns null if the master can't be
  /// trimmed (open the master itself then), or the variant URL when its audio
  /// is muxed in.
  String? _hlsPlayableUrl(_HlsVariant variant, {String? audioLanguage}) {
    final group = variant.audioGroup;
    final renditions = [
      for (final audio in _hlsAudio)
        if (audio.group == group) audio,
    ];
    if (group == null || renditions.isEmpty) {
      _hlsPlaybackUrl = null;
      _hlsAudioExtras = const [];
      return variant.url;
    }
    final chosen = _pickHlsAudio(renditions, audioLanguage);
    final language = chosen.language;
    final master = [
      '#EXTM3U',
      '#EXT-X-VERSION:3',
      '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="${chosen.group}",'
          '${language != null ? 'LANGUAGE="$language",' : ''}'
          'NAME="${chosen.name}",DEFAULT=YES,AUTOSELECT=YES,URI="${chosen.url}"',
      variant.info,
      variant.url,
    ].join('\n');
    final url = HlsProxyService.instance.registerPlaylist(master);
    if (url == null) {
      _hlsPlaybackUrl = null;
      _hlsAudioExtras = const [];
      return null;
    }
    _hlsPlaybackUrl = url;
    _hlsAudioExtras = [
      for (final audio in renditions)
        if (audio.url != chosen.url) audio,
    ];
    appDebugLog(
      '⚡ [FLOW] HLS master with ${renditions.length} audio renditions — opening '
      '${_variantLabel(variant)} + "${chosen.name}" first; '
      '${_hlsAudioExtras.length} more audio track(s) load after playback starts',
    );
    return url;
  }

  /// Adds the audio renditions left out of the trimmed master once the stream
  /// is really playing (the position has moved on by a second), so the audio
  /// menu still offers every language.
  void _scheduleDeferredHlsAudio() {
    _hlsAudioSub?.cancel();
    _hlsAudioSub = null;
    final target = _hlsPlaybackUrl;
    final extras = _hlsAudioExtras;
    if (target == null || extras.isEmpty) return;
    Duration? firstPlaying;
    _hlsAudioSub = _player.stream.position.listen((position) {
      final state = _player.state;
      if (!state.playing || state.buffering || state.duration <= Duration.zero) {
        return;
      }
      firstPlaying ??= position;
      if (position - firstPlaying! < const Duration(seconds: 1)) return;
      _hlsAudioSub?.cancel();
      _hlsAudioSub = null;
      if (!mounted || target != _hlsPlaybackUrl) return;
      unawaited(_addDeferredHlsAudio(extras));
    });
  }

  Future<void> _addDeferredHlsAudio(List<_HlsAudio> extras) async {
    final platform = _player.platform;
    if (platform is! NativePlayer) return;
    for (final audio in extras) {
      try {
        // "async": mpv loads the playlist on another thread; a plain
        // audio-add blocks its core, freezing playback while each rendition's
        // playlist downloads. "auto": add the track without switching to it.
        await platform.command([
          'async',
          'audio-add',
          audio.url,
          'auto',
          audio.name,
          audio.language ?? '',
        ]);
      } catch (e) {
        appDebugLog('⚠️ Adding audio track "${audio.name}" failed: $e');
      }
    }
    appDebugLog('🎧 Added ${extras.length} more audio track(s) after playback started');
  }

  /// The variant to open: the one matching [preferredQuality] (e.g. "720p")
  /// when there is one, otherwise the highest.
  static _HlsVariant _pickVariant(List<_HlsVariant> variants, String? preferredQuality) {
    final want = int.tryParse(RegExp(r'(\d{3,4})').firstMatch(preferredQuality ?? '')?.group(1) ?? '');
    if (want != null) {
      final match = variants.where((v) => v.height == want).firstOrNull;
      if (match != null) return match;
      // Closest not above the preference, else the lowest available.
      final below = variants.where((v) => v.height > 0 && v.height <= want).firstOrNull;
      return below ?? variants.last;
    }
    return variants.first;
  }

  static String _variantLabel(_HlsVariant v) =>
      v.height > 0 ? '${v.height}p' : '${(v.bandwidth / 1000).round()} kbps';

  // Set when playback opened one variant of a multi-variant master directly
  // (see _probeStreamCandidate). mpv then only knows that one rendition, so the
  // Quality page lists these and switching reopens at the same position.
  List<_HlsVariant> _hlsVariants = const [];
  String? _hlsVariantUrl;
  // Separate audio renditions of the opened master, the trimmed master being
  // played (see _hlsPlayableUrl), and the renditions still to add to it.
  List<_HlsAudio> _hlsAudio = const [];
  String? _hlsPlaybackUrl;
  List<_HlsAudio> _hlsAudioExtras = const [];
  StreamSubscription<Duration>? _hlsAudioSub;

  Future<void> _switchHlsVariant(String url) async {
    if (url == _hlsVariantUrl) return;
    final position = _player.state.position;
    _hlsVariantUrl = url;
    final variant = _hlsVariants.where((v) => v.url == url).firstOrNull;
    final label = variant == null ? null : _variantLabel(variant);
    appDebugLog('🎚️ Switching HLS variant to $label at $position');
    // Separate audio renditions: a trimmed master for the new quality that
    // keeps the language being listened to (falls back to the master).
    final playable = variant == null || _hlsAudio.isEmpty
        ? url
        : _hlsPlayableUrl(
              variant,
              audioLanguage: _player.state.track.audio.language,
            ) ??
            _streamResult?.url ??
            url;
    await _player.open(
      Media(
        playable,
        httpHeaders: _buildPlaybackHeaders(_streamResult?.headers ?? const {}),
        start: position > Duration.zero ? position : null,
      ),
      play: true,
    );
    _scheduleDeferredHlsAudio();
    if (label != null) await _updateLocalHistoryPreference(resolution: label);
  }

  // True HDR output (Android): the screen supports HDR, the current video is
  // HDR, and the HDR surface hasn't failed for this video.
  bool _hdrDisplay = false;
  // Windows: the GPU driving the window's monitor (mpv's d3d11-adapter).
  String? _hdrAdapter;
  // Windows: the monitor can do HDR (Windows HDR may still be off). Linux:
  // false without HDR support in the desktop. Null if unknown.
  bool? _hdrScreenSupported;
  // Linux: the screen's peak brightness in nits (mpv tone-maps to it).
  double? _hdrPeak;
  bool _hdrVideo = false;
  bool _hdrSurfaceFailed = false;
  int? _doviProfile;
  // Stats for nerds: off until turned on from the player settings.
  bool _showStatsOverlay = false;

  String? _videoGamma;
  String? _videoPrimaries;

  Future<void> _refreshDolbyVision() async {
    if (_player.platform is! NativePlayer) return;
    final np = _player.platform as NativePlayer;
    int? detected;

    // 1. mpv track-level property for dolby vision profile
    try {
      final prop = await np.getProperty('current-tracks/video/dolby-vision-profile');
      final val = int.tryParse(prop.trim());
      if (val != null && val > 0) detected = val;
    } catch (_) {}

    // 2. mpv video-params/colormatrix (Profile 5 IPT)
    if (detected == null) {
      try {
        final matrix = (await np.getProperty('video-params/colormatrix')).trim().toLowerCase();
        if (matrix == 'dolbyvision') detected = 5;
      } catch (_) {}
    }

    // 3. mpv video-codec check (dvh1, dvhe)
    if (detected == null) {
      try {
        final vcodec = (await np.getProperty('video-codec')).trim().toLowerCase();
        if (vcodec.startsWith('dvh') || vcodec.startsWith('dvhe')) {
          detected = vcodec.contains('05') ? 5 : 8;
        }
      } catch (_) {}
    }

    // 4. Fallback: URL or stream title
    if (detected == null) {
      final url = (_streamResult?.url ?? widget.directStreamUrl ?? '').toLowerCase();
      final media = ref.read(selectedMediaProvider);
      final title = (widget.directStreamTitle ?? media?.title ?? media?.name ?? '').toLowerCase();
      final combined = '$url $title';
      if (combined.contains('dv') || combined.contains('dolby') || combined.contains('dovi')) {
        if (combined.contains('p5') || combined.contains('profile 5') || combined.contains('profile5')) {
          detected = 5;
        } else if (combined.contains('p8') || combined.contains('profile 8') || combined.contains('profile8')) {
          detected = 8;
        } else if (combined.contains('p7') || combined.contains('profile 7') || combined.contains('profile7')) {
          detected = 7;
        }
      }
    }

    if (detected != null && mounted && _doviProfile != detected) {
      appDebugLog('🌈 Dolby Vision detected: Profile $detected (hardware display tunnel engaged)');
      setState(() {
        _doviProfile = detected;
        _hdrVideo = true;
        _hdrSurfaceFailed = false;
      });
    }
  }

  void _refreshHdrDisplay() {
    unawaited(AppPlatform.hdrDisplay().then((info) {
      if (!mounted) return;
      if (info.isHdr == _hdrDisplay &&
          info.adapter == _hdrAdapter &&
          info.hdrSupported == _hdrScreenSupported &&
          info.maxLuminance == _hdrPeak) {
        return;
      }
      appDebugLog('🌈 HDR display: ${info.isHdr} (supported=${info.hdrSupported}, adapter=${info.adapter}, peak=${info.maxLuminance})');
      setState(() {
        _hdrDisplay = info.isHdr;
        _hdrAdapter = info.adapter;
        _hdrScreenSupported = info.hdrSupported;
        _hdrPeak = info.maxLuminance;
        if (info.isHdr) _hdrSurfaceFailed = false;
      });
    }));
  }

  /// HDR video on an HDR screen with HDR output on.
  bool get _trueHdr =>
      (Platform.isAndroid || Platform.isWindows || Platform.isLinux) &&
      _hdrDisplay &&
      _hdrVideo &&
      ref.read(hdrOutputProvider);

  /// Windows true HDR: mpv renders with gpu-next into a native window behind
  /// the (then see-through) app window, see WindowsHdrVideoSurface.
  bool get _useWindowsHdrSurface =>
      Platform.isWindows && _trueHdr && !_hdrSurfaceFailed && !_videoDetached && !_isPipMode;

  /// Linux true HDR (Wayland): mpv renders into an HDR10 subsurface below the
  /// (then see-through) app window, see LinuxHdrVideoSurface.
  bool get _useLinuxHdrSurface =>
      Platform.isLinux && _trueHdr && !_hdrSurfaceFailed && !_videoDetached && !_isPipMode;

  /// Desktop true HDR: the video is behind the app window, which is
  /// see-through over it.
  bool get _useDesktopHdrSurface => _useWindowsHdrSurface || _useLinuxHdrSurface;

  /// Video plays through an HDR surface (Android SurfaceView, the Windows HDR
  /// window or the Linux HDR subsurface) rather than media_kit's texture.
  bool get _hdrSurfaceActive => _useHdrSurface || _useDesktopHdrSurface;

  /// Tone-mapping settings for the current video and mode (null while loading).
  Map<String, String>? _toneMappingProps;
  String? _toneMappingPropsKey;
  // What the settings were last applied to the texture path for.
  String? _toneMappingAppliedKey;

  /// mpv renders on the Vulkan surface (HdrVideoSurface) instead of media_kit's
  /// texture for true HDR, and for HDR Toys: like mpvRx, its shaders need
  /// Vulkan (on the texture's OpenGL ES, Adreno's GLSL compiler rejects them
  /// and the tone mapper's buffers exceed the limits).
  bool get _useHdrSurface =>
      Platform.isAndroid &&
      !_hdrSurfaceFailed &&
      !_videoDetached &&
      (_trueHdr || (_toneMappingProps?['glsl-shaders'] ?? '').isNotEmpty);

  /// Loads the tone-mapping settings for the current video and mode, and
  /// applies them on the texture path (the HDR surface applies its own).
  /// Called from build; only acts when one of its inputs changed.
  void _syncToneMapping() {
    final mode = ref.read(toneMappingProvider);
    final propsKey = '$_videoGamma|$_videoPrimaries|$mode';
    if (propsKey != _toneMappingPropsKey) {
      _toneMappingPropsKey = propsKey;
      _toneMappingProps = null;
      HdrToneMapping.properties(mode: mode, gamma: _videoGamma, primaries: _videoPrimaries).then((props) {
        if (mounted && propsKey == _toneMappingPropsKey) setState(() => _toneMappingProps = props);
      });
      return;
    }
    final props = _toneMappingProps;
    if (props == null) return;
    final hdrSurface = _hdrSurfaceActive;
    final key = '$propsKey|$hdrSurface';
    if (key == _toneMappingAppliedKey) return;
    _toneMappingAppliedKey = key;
    if (hdrSurface || _player.platform is! NativePlayer) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      // Leaving the HDR surface restores media_kit's output first.
      await Future.delayed(const Duration(milliseconds: 300));
      if (!mounted || key != _toneMappingAppliedKey) return;
      final mpv = _player.platform as NativePlayer;
      for (final e in props.entries) {
        try {
          await mpv.setProperty(e.key, e.value);
        } catch (err) {
          appDebugLog('🌈 Tone mapping: ${e.key} not supported here ($err)');
        }
      }
      if (HdrToneMapping.needsMapping(_videoGamma, _videoPrimaries)) {
        appDebugLog('🌈 Tone mapping ($mode) for $_videoGamma / $_videoPrimaries');
      }
    });
  }

  // Seek-bar thumbnail previews for the current stream, when its server
  // provides a WebVTT sprite map (some AnimeX, Miruro and Animetsu servers).
  SeekPreviewLoader? _seekPreview;

  void _setSeekPreview(StreamResult result) {
    final vtt = result.thumbnailsVtt;
    if (vtt != null && vtt == _seekPreview?.vttUrl) return;
    _seekPreview?.dispose();
    _seekPreview = null;
    if (vtt == null || vtt.isEmpty) return;
    final loader = SeekPreviewLoader(
      vttUrl: vtt,
      headers: result.thumbnailsHeaders,
      tilePixels: SeekPreviewThumbnail.displaySize *
          MediaQuery.devicePixelRatioOf(context),
    );
    _seekPreview = loader;
    loader.load().then((_) {
      if (mounted && identical(_seekPreview, loader)) setState(() {});
    });
  }

  static const _decoderModeLabels = {'auto': 'Auto', 'hwplus': 'HW+', 'hw': 'HW', 'sw': 'SW'};

  // mpv hwdec value for a decoder mode. Lists are tried in order, and when no
  // hardware decoder can start mpv falls back to CPU decoding on its own.
  String _hwdecFor(String mode) {
    switch (mode) {
      case 'sw':
        return 'no';
      case 'hwplus':
        if (Platform.isAndroid) return 'mediacodec';
        if (Platform.isWindows) return 'd3d11va';
        if (Platform.isMacOS || Platform.isIOS) return 'videotoolbox';
        // Linux: zero-copy vaapi/nvdec with media_kit's GPU output. The copy
        // decoders follow so that if the GPU output can't start (software
        // rendering takes no zero-copy frames) mpv still decodes on the GPU
        // instead of falling back to software.
        return 'vaapi,nvdec,vaapi-copy,vulkan-copy,nvdec-copy';
      case 'hw':
        if (Platform.isAndroid) return 'mediacodec-copy';
        if (Platform.isWindows) return 'd3d11va-copy';
        if (Platform.isMacOS || Platform.isIOS) return 'videotoolbox-copy';
        return 'vaapi-copy,vulkan-copy,nvdec-copy';
      default:
        if (Platform.isAndroid) {
          return 'mediacodec,mediacodec-copy,no';
        }
        // iOS: VideoToolbox frames go to the display layer untouched, which
        // keeps HDR / Dolby Vision metadata intact.
        if (Platform.isIOS) return 'videotoolbox,videotoolbox-copy,no';
        return 'auto-safe';
    }
  }

  // Short label for mpv's hwdec-current (the decoder actually in use).
  static String _decoderLabel(String hwdecCurrent) {
    final value = hwdecCurrent.trim();
    if (value.isEmpty || value == 'no') return 'SW';
    return value.endsWith('-copy') ? 'HW' : 'HW+';
  }

  String? _hwdecCurrent;

  Future<void> _refreshHwdecCurrent(VoidCallback? onUpdated) async {
    if (_player.platform is! NativePlayer) return;
    try {
      _hwdecCurrent = await (_player.platform as NativePlayer).getProperty('hwdec-current');
      if (mounted) onUpdated?.call();
    } catch (_) {}
  }

  Future<void> _switchDecoder(String mode, VoidCallback onUpdated) async {
    await ref.read(videoDecoderProvider.notifier).setMode(mode);
    if (_player.platform is NativePlayer) {
      // mpv restarts the decoder in place; playback carries on.
      await (_player.platform as NativePlayer).setProperty('hwdec', _hwdecFor(mode));
    }
    _hwdecCurrent = null;
    onUpdated();
    // The new decoder starts asynchronously, so read back what mpv settled on.
    for (final delay in const [Duration(milliseconds: 600), Duration(milliseconds: 1500)]) {
      await Future.delayed(delay);
      await _refreshHwdecCurrent(onUpdated);
    }
  }

  Future<void> _switchQuality(String quality) async {
    final normalizedTarget = _normalizeQualityLabel(quality);
    final currentRaw =
        ref.read(selectedQualityProvider) ?? _streamResult?.quality ?? 'auto';
    final normalizedCurrent = _normalizeQualityLabel(currentRaw);
    if (normalizedTarget == normalizedCurrent) return;

    final currentPosition = _player.state.position;
    await _saveProgress();

    ref.read(selectedQualityProvider.notifier).state =
        normalizedTarget == 'auto' ? null : normalizedTarget;
    ref.read(watchHistoryServiceProvider).saveTrackPreferences(widget.mediaId, resolution: normalizedTarget);

    if (mounted) {
      _messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Switching quality to ${normalizedTarget.toUpperCase()}',
          ),
          duration: const Duration(seconds: 2),
          backgroundColor: NivioTheme.accentColorOf(context),
        ),
      );
    }
    
    if (normalizedTarget == 'auto') {
      _player.setVideoTrack(VideoTrack.auto());
      return;
    }
    final videoTracks = _player.state.tracks.video;
    for (final track in videoTracks) {
      final heightLabel = track.h != null && track.h! > 0 ? '${track.h}p' : '';
      if (heightLabel.isNotEmpty && _normalizeQualityLabel(heightLabel) == normalizedTarget) {
        _player.setVideoTrack(track);
        return;
      }
    }

    _disposePlayer();

    setState(() {
      _isLoading = true;
      _error = null;
      _retryCount = 0;
      _streamResult = null;
      _resumePosition = currentPosition;
    });

    await _initializePlayer();
  }

  bool _hasAudioSelection() {
    if (_streamResult != null && _streamResult!.availableAudios.isNotEmpty) {
      return true;
    }
    final provider = (_streamResult?.provider ?? '').toLowerCase();
    if (provider.isEmpty) return false;
    return provider.startsWith('aimi-') ||
        provider.contains('animepahe') ||
        provider.contains('allanime') ||
        provider.contains('anizone');
  }












  Future<void> _switchAudioMode(String audioOption) async {
    final availableAudios = _streamResult?.availableAudios ?? [];
    
    // Anime fallback logic
    if (availableAudios.isEmpty) {
      final target = audioOption.toLowerCase() == 'dub' ? 'dub' : 'sub';
      final current = ref.read(languagePreferencesProvider).animePreferredAudio.toLowerCase();
      if (target == current) return;

      final currentPosition = _player.state.position;
      await _saveProgress();

      await ref.read(languagePreferencesProvider.notifier).setAnimePreferredAudio(target);
      ref.read(selectedQualityProvider.notifier).state = null;

      if (mounted) {
        _messenger.showSnackBar(
          SnackBar(
            content: Text('Switching to ${target.toUpperCase()}'),
            duration: const Duration(seconds: 2),
            backgroundColor: NivioTheme.accentColorOf(context),
          ),
        );
      }
      
      _disposePlayer();
      setState(() {
        _isLoading = true;
        _error = null;
        _retryCount = 0;
        _streamResult = null;
        _resumePosition = currentPosition;
      });

      await _initializePlayer();
      return;
    }

    // Dynamic languages from scraper logic (NetMirror)
    final currentAudio = _streamResult?.selectedAudio ?? '';
    if (audioOption.toLowerCase() == currentAudio.toLowerCase()) return;

    final currentPosition = _player.state.position;
    await _saveProgress();

    _selectedAudioOverride = audioOption;
    ref.read(selectedQualityProvider.notifier).state = null;
    ref.read(watchHistoryServiceProvider).saveTrackPreferences(widget.mediaId, audioTrack: audioOption);

    if (mounted) {
      _messenger.showSnackBar(
        SnackBar(
          content: Text('Switching to $audioOption...'),
          duration: const Duration(seconds: 2),
          backgroundColor: NivioTheme.accentColorOf(context),
        ),
      );
    }

    final hasPreloaded = _streamResult?.preloadedSources?.containsKey(audioOption) == true;

    _disposePlayer();
    setState(() {
      _isLoading = true;
      _error = null;
      _retryCount = 0;
      if (!hasPreloaded) {
        _streamResult = null;
      }
      _resumePosition = currentPosition;
    });

    await _initializePlayer();
  }


  // —————————————————————————————————————————————————————————————————————————————————————————— Formatting & progress ——————————————————————————————————————————————————————————————————————————————————————————
  String _formatDuration(Duration duration) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final h = duration.inHours;
    final m = duration.inMinutes.remainder(60);
    final s = duration.inSeconds.remainder(60);
    if (h > 0) return '${twoDigits(h)}:${twoDigits(m)}:${twoDigits(s)}';
    return '${twoDigits(m)}:${twoDigits(s)}';
  }

  // Server picker cards, styled like the player settings tiles.
  Widget _buildProviderCard(int index, SearchResult? media, {bool wide = false}) {
    final isCurrent = index == _currentProviderIndex;
    final isAnime = _isAnimeMedia(media);
    final service = ref.read(streamingServiceProvider);
    final fullName = service.getProviderName(index, isAnime: isAnime);
    // Anime servers are listed under their source's heading, so drop the prefix.
    var providerName = fullName;
    final prefix = RegExp(r'^(Animetsu|Miruro|Animex) \((.*)\)$').firstMatch(fullName);
    if (prefix != null) providerName = prefix.group(2)!;

    final isTorrent = fullName == 'Nivio Torrents';
    final icon = isTorrent ? Icons.cloud_download_rounded : Icons.bolt_rounded;
    final kind = isTorrent ? 'P2P · High quality' : 'Direct';

    return _buildSourceCard(
      title: providerName,
      detail: kind,
      icon: icon,
      isCurrent: isCurrent,
      isTorrent: isTorrent,
      wide: wide,
      onTap: () {
        Navigator.of(context).pop();
        if (!isCurrent) _switchToProvider(index);
      },
    );
  }

  Widget _buildSourceCard({
    required String title,
    required String detail,
    required IconData icon,
    required bool isCurrent,
    required VoidCallback onTap,
    bool isTorrent = false,
    bool wide = false,
  }) {
    final accent = Theme.of(context).primaryColor;
    return Material(
      color: isCurrent ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(16),
      child: FocusableInkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isCurrent
                  ? accent.withValues(alpha: 0.6)
                  : isTorrent
                      ? Colors.greenAccent.withValues(alpha: 0.3)
                      : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 24,
                child: Row(
                  children: [
                    Icon(
                      icon,
                      size: 22,
                      color: isCurrent
                          ? accent
                          : isTorrent
                              ? Colors.greenAccent
                              : Colors.white,
                    ),
                    const Spacer(),
                    if (isCurrent) Icon(Icons.check_circle_rounded, color: accent, size: 20),
                  ],
                ),
              ),
              if (!wide) const Spacer() else const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isCurrent ? accent : Colors.white,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                isCurrent ? '$detail · Playing' : detail,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white60, fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _providerSectionLabel(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
        child: Text(
          text.toUpperCase(),
          style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0),
        ),
      );

  Widget _sourceCardGrid(List<Widget> cards) => GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 16),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.65,
        children: cards,
      );

  /// Server picker contents: Nivio Torrents as a full-width card, then
  /// sections of cards (anime: one per source; others: a single direct section).
  List<Widget> _buildProviderListTiles(SearchResult? media) {
    final List<Widget> widgets = [];
    final bool isAnime = _isAnimeMedia(media);
    final service = ref.read(streamingServiceProvider);

    // Ordered section name -> provider indices.
    final Map<String, List<int>> groups = {};
    for (int i = 0; i < _maxProviders; i++) {
      final name = service.getProviderName(i, isAnime: isAnime);
      if (name == 'Nivio Torrents') {
        widgets.add(Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: _buildProviderCard(i, media, wide: true),
        ));
        continue;
      }
      final String section;
      if (isAnime) {
        section = name.startsWith('Animetsu')
            ? 'Animetsu'
            : name.startsWith('Miruro')
                ? 'Miruro'
                : name.startsWith('Animex')
                    ? 'Animex'
                    : name;
      } else {
        section = 'Direct';
      }
      groups.putIfAbsent(section, () => []).add(i);
    }

    for (final entry in groups.entries) {
      widgets.add(_providerSectionLabel(entry.key));
      widgets.add(_sourceCardGrid([
        for (final i in entry.value) _buildProviderCard(i, media),
      ]));
    }
    widgets.add(const SizedBox(height: 16));
    return widgets;
  }

  void _startProgressTracking() {
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (_isZombieCallback('progress timer')) return;
      if (_player.state.duration > Duration.zero && _player.state.playing) {
        _saveProgress();
      }
    });
  }

  Future<void> _saveProgress() async {
    if (_isDirectStream) return;
    if (_player.state.duration == Duration.zero) return;
    final position = _player.state.position;
    var duration = _player.state.duration;

    // Fix for HLS streams: If the player hasn't parsed the full playlist duration yet,
    // it might report a duration smaller than our current seek position.
    // This causes progressPercent > 1.0, prematurely marking the movie as "Completed"
    // and removing it from Continue Watching. We pad the duration to prevent this.
    if (duration < position) {
      debugPrint('⚠️ WARNING: Player reported duration (${duration.inSeconds}s) is smaller than current position (${position.inSeconds}s)! Padding duration to prevent premature completion.');
      duration = position + const Duration(minutes: 30);
    }

    // Prevent division by zero crash in JSON encoding when duration is missing
    if (duration.inSeconds <= 0) return;
    
    // Cache providers safely if we are still mounted and active
    if (mounted && !_isDisposing) {
      try {
        _cachedHistoryService ??= ref.read(watchHistoryServiceProvider);
        _cachedMedia ??= ref.read(selectedMediaProvider);
      } catch (_) {}
    }
    
    SearchResult? media = _cachedMedia;
    if (media == null && mounted && !_isDisposing) {
      try {
        media = ref.read(selectedMediaProvider);
      } catch (_) {}
    }
    if (media == null) return;
    
    WatchHistoryService? historyService = _cachedHistoryService;
    if (historyService == null && mounted && !_isDisposing) {
      try {
        historyService = ref.read(watchHistoryServiceProvider);
      } catch (_) {}
    }
    if (historyService == null) return;
    
    // Attempt to get total seasons if available
    int totalSeasons = 1;
    
    // Fire and forget progress update
    historyService.updateProgress(
      tmdbId: widget.mediaId,
      mediaType: media.mediaType,
      title: media.title ?? media.name ?? 'Unknown',
      posterPath: media.posterPath ?? media.backdropPath,
      currentSeason: widget.season,
      currentEpisode: _currentEpisode,
      totalSeasons: totalSeasons,
      totalEpisodes: _currentSeasonData?.episodes.length,
      lastPosition: position,
      totalDuration: duration,
    );

    // Sync anime watch progress to AniList, MAL, and Watchlist if enabled
    if (_isAnimeMedia(media)) {
      final progressRatio = duration.inSeconds > 0
          ? (position.inSeconds / duration.inSeconds)
          : 0.0;

      if (progressRatio >= 0.80 &&
          _lastTrackingSyncedEpisode != _currentEpisode) {
        _lastTrackingSyncedEpisode = _currentEpisode;
        final isCompleted = _currentSeasonData?.episodes.length != null &&
            _currentEpisode >= _currentSeasonData!.episodes.length &&
            progressRatio >= 0.90;
        final anilistId = media.id;
        final malId = media.malId ?? _resolvedMalId;
        final targetStatus = isCompleted ? WatchStatus.completed : WatchStatus.watching;

        final watchlistService = ref.read(watchlistServiceProvider);
        final watchItem = watchlistService.getItem(widget.mediaId);

        bool autoSyncEnabled = true;
        try {
          autoSyncEnabled = ref.read(animeAutoSyncProgressProvider);
        } catch (_) {}

        if (watchItem != null) {
          watchlistService.updateWatchStatus(
            widget.mediaId,
            targetStatus,
            currentEpisode: _currentEpisode,
            totalEpisodes: _currentSeasonData?.episodes.length,
          );
          ref.read(watchlistRefreshProvider.notifier).refresh();
        } else if (autoSyncEnabled) {
          final newWatchItem = WatchlistItem(
            id: widget.mediaId,
            title: media.title ?? media.name ?? 'Unknown',
            posterPath: media.posterPath ?? media.backdropPath,
            mediaType: media.mediaType,
            addedAt: DateTime.now(),
            voteAverage: media.voteAverage,
            releaseDate: media.releaseDate ?? media.firstAirDate,
            overview: media.overview,
            watchStatus: targetStatus,
            currentEpisode: _currentEpisode,
            totalEpisodes: _currentSeasonData?.episodes.length,
            anilistId: anilistId,
            malId: malId,
          );
          watchlistService.addToWatchlist(newWatchItem, status: targetStatus);
          ref.read(watchlistRefreshProvider.notifier).refresh();
        }

        if (autoSyncEnabled) {
          unawaited(
            AnimeTrackingCoordinator.instance.syncWatchProgress(
              anilistId: anilistId,
              malId: malId,
              episode: _currentEpisode,
              isCompleted: isCompleted,
            ),
          );
          // Parity with AniList/MAL: also record the watched episode on Simkl
          // so its watched-episode count tracks real progress (status alone,
          // synced via the watchlist, would leave Simkl at 0/N).
          if (SimklAuthService.instance.isAuthenticated) {
            unawaited(
              SimklAuthService.instance.markWatched(
                mediaType: 'anime',
                tmdbId: widget.mediaId,
                malId: malId,
                anilistId: anilistId,
                season: widget.season,
                episode: _currentEpisode,
              ),
            );
          }
        }
      }
    }
  }

  Future<void> _disposePlayer() {
    _saveProgress(); // Ensure we save one last time on exit
    _progressTimer?.cancel();
    _removeFullscreenTopBarOverlayEntry();
    _removeTrackingPromptOverlay();
    return _player.stop();
  }

  @override
  void dispose() {
    _hlsAudioSub?.cancel();
    _streamDiscovery?.dispose();
    final zombieMs = _deactivatedAt == null
        ? 'n/a'
        : '${DateTime.now().difference(_deactivatedAt!).inMilliseconds}ms';
    appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid dispose() — $zombieMs after deactivate(), player=${_hash(_player)}');
    appDebugLog('🔴 [DISPOSE] Step 0: dispose() CALLED — mounted=$mounted, _transferredToMiniPlayer=$_transferredToMiniPlayer');
    _isDisposing = true;

    final restore = _restoreSelectedMedia;
    if (restore != null) {
      // After this frame: providers can't change while the tree is finalized.
      Future.microtask(() => restore.$1.state = restore.$2);
    }

    // Keep media buttons working while the mini player owns the player.
    if (_transferredToMiniPlayer) {
      MediaSessionService.instance.releaseOwner(this);
    } else {
      MediaSessionService.instance.detach(this);
    }

    try {
      if (!Platform.isAndroid && !Platform.isIOS) {
        appDebugLog('🔴 [DISPOSE] Step 1: setWindowFullScreen(false)...');
        setWindowFullScreen(false);
        appDebugLog('🔴 [DISPOSE] Step 1: ✅ done');
      }
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 1: ❌ FAILED — $e\n$st');
    }

    // Only this screen's hold: the next episode's screen (opened before this
    // one is disposed) or the mini player keep theirs.
    ScreenWakeLock.release(this);

    // The brightness gesture overrides the whole app window's brightness;
    // give it back to the system once no player screen is left (the next
    // episode's screen keeps the level the user picked).
    _liveScreens--;
    if (_liveScreens == 0) unawaited(AppPlatform.resetWindowBrightness());

    // Release the active torrent unless playback continues in the mini-player.
    if (!_transferredToMiniPlayer) {
      try {
        unawaited(_cachedTorrentService?.stopActive() ?? Future.value());
      } catch (_) {}
    }

    _seekPreview?.dispose();
    _seekPreview = null;

    if (Platform.isAndroid || (Platform.isIOS && !_transferredToMiniPlayer)) {
      unawaited(_setAutoPipEnabled(false));
    }
    if (Platform.isAndroid) {
      try {
        appDebugLog('🔴 [DISPOSE] Step 3: Android PIP cleanup...');
        const MethodChannel('com.nivio/gesture_exclusion').setMethodCallHandler(null);
        const MethodChannel('puntito.simple_pip_mode').setMethodCallHandler(null);
        appDebugLog('🔴 [DISPOSE] Step 3: ✅ done');
      } catch (e, st) {
        appDebugLog('🔴 [DISPOSE] Step 3: ❌ FAILED — $e\n$st');
      }
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 4: cancel timers...');
      _progressTimer?.cancel();
      _stuckWatchdog?.cancel();
      _watchPartyHostSyncTimer?.cancel();
      _watchPartyPlaybackSub?.cancel();
      _watchPartySessionSub?.cancel();
      _watchPartyErrorSub?.cancel();
      _nextEpisodeTimer?.cancel();
      appDebugLog('🔴 [DISPOSE] Step 4: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 4: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 5: _removeOverlayEntry()...');
      _removeOverlayEntry();
      appDebugLog('🔴 [DISPOSE] Step 5: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 5: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 6: _removeFullscreenTopBarOverlayEntry()...');
      _removeFullscreenTopBarOverlayEntry();
      _removeTrackingPromptOverlay();
      appDebugLog('🔴 [DISPOSE] Step 6: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 6: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 7: dispose notifiers...');
      _nextEpNotifier.dispose();
      _fullscreenTopBarVisibleNotifier.dispose();
      appDebugLog('🔴 [DISPOSE] Step 7: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 7: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 8: _saveProgress (duration=${_player.state.duration})...');
      if (_player.state.duration > Duration.zero) {
        _saveProgress();
      }
      appDebugLog('🔴 [DISPOSE] Step 8: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 8: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 9: _player.dispose() — _transferredToMiniPlayer=$_transferredToMiniPlayer...');
      if (!_transferredToMiniPlayer) {
        _player.dispose();
      }
      appDebugLog('🔴 [DISPOSE] Step 9: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 9: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 10: cancel stream subscriptions (${_subscriptions.length})...');
      for (final sub in _subscriptions) {
        sub.cancel();
      }
      _subscriptions.clear();
      _hasAppliedGlobalTracks = false;
      appDebugLog('🔴 [DISPOSE] Step 10: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 10: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 11: _focusNode.dispose()...');
      _focusNode.dispose();
      appDebugLog('🔴 [DISPOSE] Step 11: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 11: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 12: signal player inactive...');
      final cachedNotifier = _cachedPlayerActiveNotifier;
      if (cachedNotifier != null) {
        Future.microtask(() => cachedNotifier.state = false);
      }
      if (!_transferredToMiniPlayer) {
        DiscordRpcService.instance.setBrowsing();
      }
      appDebugLog('🔴 [DISPOSE] Step 12: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 12: ❌ FAILED — $e\n$st');
    }

    try {
      appDebugLog('🔴 [DISPOSE] Step 13: SystemChrome orientations + UI mode...');
      _setPlayerOrientations([
        DeviceOrientation.portraitUp,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      appDebugLog('🔴 [DISPOSE] Step 13: ✅ done');
    } catch (e, st) {
      appDebugLog('🔴 [DISPOSE] Step 13: ❌ FAILED — $e\n$st');
    }

    try {
      WidgetsBinding.instance.removeObserver(this);
    } catch (_) {}

    appDebugLog('🔴 [DISPOSE] Step 14: super.dispose()...');
    super.dispose();
    appDebugLog('🔴 [DISPOSE] Step 14: ✅ ALL DONE');
  }

  /// Closes any visible tooltip before a big subtree swap (route pop, loading →
  /// playing). A tooltip's overlay child left open while its owner is torn out
  /// is the prime suspect for the '!child.attached' semantics assertion.
  void _dismissTooltips(String where) {
    final hadTooltip = Tooltip.dismissAllToolTips();
    appDebugLog('🧪 [CW_DEBUG] PlayerScreen#$_sid tooltips dismissed at $where — anyVisible=$hadTooltip');
  }

  void _handleBackNavigation() {
    _dismissTooltips('back navigation');
    appDebugLog('🟡 [BACK_NAV] Step 0: _handleBackNavigation() CALLED — mounted=$mounted, _isInFullscreen=$_isInFullscreen, _useNativePlayer=$_useNativePlayer');
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;

    if (isDesktop) {
      try {
        appDebugLog('🟡 [BACK_NAV] Step 1: setWindowFullScreen(false)...');
        setWindowFullScreen(false);
        appDebugLog('🟡 [BACK_NAV] Step 1: ✅ done');
      } catch (e, st) {
        appDebugLog('🟡 [BACK_NAV] Step 1: ❌ FAILED — $e\n$st');
      }
    }
    FocusManager.instance.primaryFocus?.unfocus();


    // On desktop, enter mini player mode instead of fully closing.
    // CRITICAL FIX: We must detach the Video widget from the PlayerScreen's
    // tree FIRST, wait one frame for the native texture to be released, and
    // THEN activate the mini player + navigate. Otherwise, two Video widgets
    // share the same VideoController/native texture simultaneously, causing a
    // native DirectX crash on Windows.
    if (isDesktop &&
        widget.trailerKey == null &&
        !_showPlaybackLoading &&
        !_useNativePlayer &&
        _player.state.duration > Duration.zero) {
      appDebugLog('🟡 [BACK_NAV] Step 3: detaching Video widget before mini player handoff...');
      setState(() {
        _videoDetached = true;
      });

      // Wait one frame so the Video widget is fully removed from the tree
      // and the native rendering surface is released.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          appDebugLog('🟡 [BACK_NAV] Step 3b: activating mini player (post-frame)...');
          final media = ref.read(selectedMediaProvider);
          _transferredToMiniPlayer = true;
          ref.read(miniPlayerProvider.notifier).activate(
            player: _player,
            videoController: _videoController,
            mediaInfo: MiniPlayerMediaInfo(
              mediaId: widget.mediaId,
              season: widget.season,
              episode: _currentEpisode,
              mediaType: widget.mediaType ?? media?.mediaType,
              title: media?.title ?? media?.name ?? 'Playing',
              posterPath: media?.posterPath ?? media?.backdropPath,
              totalSeasons: 1,
              totalEpisodes: _currentSeasonData?.episodes.length,
            ),
          );
          appDebugLog('🟡 [BACK_NAV] Step 3b: ✅ mini player activated');
          appDebugLog(
            '🧪 [CW_DEBUG] PlayerScreen#$_sid handed player=${_hash(_player)} '
            'ctrl=${_hash(_videoController)} to mini player — this screen should dispose next',
          );
        } catch (e, st) {
          appDebugLog('🟡 [BACK_NAV] Step 3b: ❌ FAILED — $e\n$st');
        }

        _navigateAway(isDesktop);
      });
      return;
    }

    if (!isDesktop) {
      appDebugLog('🟡 [BACK_NAV] Step 4: mobile orientation reset...');
      _setPlayerOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }

    _navigateAway(isDesktop);
  }

  void _navigateAway(bool isDesktop) {
    try {
      appDebugLog('🟡 [BACK_NAV] Step 5: navigating away — canPop=${context.canPop()}...');
      if (context.canPop()) {
        Navigator.of(context).pop();
        appDebugLog('🟡 [BACK_NAV] Step 5: ✅ popped');
        return;
      }
      appDebugLog('🟡 [BACK_NAV] Step 5: cannot pop, using context.go("/home")...');
      context.go('/home');
      appDebugLog('🟡 [BACK_NAV] Step 5: ✅ navigated to /home');
    } catch (e, st) {
      appDebugLog('🟡 [BACK_NAV] Step 5: ❌ FAILED — $e\n$st');
    }
  }

  void _forceExitPlayer() {
    appDebugLog('🟠 [FORCE_EXIT] CALLED — mounted=$mounted');
    final isDesktop = !Platform.isAndroid && !Platform.isIOS;
    if (!isDesktop) {
      _setPlayerOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
      ]);
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
    
    try {
      appDebugLog('🟠 [FORCE_EXIT] navigating — canPop=${context.canPop()}...');
      if (context.canPop()) {
        Navigator.of(context).pop();
        appDebugLog('🟠 [FORCE_EXIT] ✅ popped');
        return;
      }
      context.go('/home');
      appDebugLog('🟠 [FORCE_EXIT] ✅ navigated to /home');
    } catch (e, st) {
      appDebugLog('🟠 [FORCE_EXIT] ❌ FAILED — $e\n$st');
    }
  }

  Future<void> _toggleTopActionMenu<T>({
    required BuildContext anchorContext,
    required String menuId,
    required List<PopupMenuEntry<T>> Function() itemBuilder,
    required ValueChanged<T> onSelected,
  }) async {
    if (!mounted) return;
    if (_openTopActionMenuId == menuId) {
      await Navigator.of(context, rootNavigator: true).maybePop();
      if (mounted) {
        setState(() => _openTopActionMenuId = null);
      }
      return;
    }
    if (_openTopActionMenuId != null) {
      return;
    }

    final button = anchorContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context, rootOverlay: true).context.findRenderObject()
            as RenderBox?;
    if (button == null || overlay == null) return;

    final buttonTopLeft = button.localToGlobal(Offset.zero, ancestor: overlay);
    final buttonBottomRight = button.localToGlobal(
      button.size.bottomRight(Offset.zero),
      ancestor: overlay,
    );
    const verticalGap = 4.0;
    final menuTop = buttonBottomRight.dy + verticalGap;
    final position = RelativeRect.fromLTRB(
      buttonTopLeft.dx,
      menuTop,
      overlay.size.width - buttonBottomRight.dx,
      overlay.size.height - menuTop,
    );

    setState(() => _openTopActionMenuId = menuId);
    final selected = await showMenu<T>(
      context: context,
      position: position,
      color: NivioTheme.sheetColorOf(context, fallback: const Color(0xFF1F1F1F)),
      items: itemBuilder(),
      useRootNavigator: true,
    );
    if (!mounted) return;
    setState(() => _openTopActionMenuId = null);
    if (selected != null) {
      onSelected(selected);
    }
  }

  Widget _buildTopActionMenuButton<T>({
    required String menuId,
    required Widget icon,
    required String tooltip,
    required List<PopupMenuEntry<T>> Function() itemBuilder,
    required ValueChanged<T> onSelected,
  }) {
    return Builder(
      builder: (buttonContext) {
        final isOtherMenuOpen =
            _openTopActionMenuId != null && _openTopActionMenuId != menuId;
        return IconButton(
          tooltip: tooltip,
          onPressed: isOtherMenuOpen
              ? null
              : () => _toggleTopActionMenu<T>(
                  anchorContext: buttonContext,
                  menuId: menuId,
                  itemBuilder: itemBuilder,
                  onSelected: onSelected,
                ),
          icon: icon,
        );
      },
    );
  }

  // ——————————————————————————————————————————————————————————————————————————————————————————
  Future<void> _showServerOverlayPanel() async {
    final media = ref.read(selectedMediaProvider) ?? _cachedMedia;
    if (_usesStreamPicker && media != null) {
      await _switchManualStream(media);
      return;
    }
    if (_serverOverlayOpen) return;
    _serverOverlayOpen = true;
    try {
      await _syncAutoPipAvailability();
      if (!mounted || _isDeactivated) return;
      await _showServerOverlay<void>(
        (_) => ListView(
          padding: EdgeInsets.zero,
          children: _buildProviderListTiles(media),
        ),
      );
    } finally {
      _serverOverlayOpen = false;
      unawaited(_syncAutoPipAvailability());
    }
  }

  Future<T?> _showServerOverlay<T>(WidgetBuilder content) {
    return showGeneralDialog<T>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Server Overlay',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (context, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(24.0)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16.0, sigmaY: 16.0),
                child: Material(
                  color: const Color(0x99101010),
                  child: SizedBox(
                    width: 350,
                    height: double.infinity,
              child: SafeArea(
                left: false,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(24.0),
                      child: Row(
                        children: [
                          const Icon(Icons.dns, color: Colors.white, size: 28),
                          const SizedBox(width: 16),
                          const Text('Select Server', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.close, color: Colors.white),
                            onPressed: () => Navigator.of(context).pop(),
                          ),
                        ],
                      ),
                    ),
                    Expanded(child: content(context)),
                  ],
                ), // Column
              ), // SafeArea
            ), // SizedBox
            ), // Material
          ), // BackdropFilter
        ), // ClipRRect
      ), // Material
    ); // Align
  },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutExpo),
          ),
          child: child,
        );
      },
    ).whenComplete(() {
      if (mounted && !_isPipMode) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });
  }

  Future<void> _switchManualStream(SearchResult media) async {
    final currentStream = _streamResult;
    if (_serverOverlayOpen || _isLoading || currentStream == null) return;
    final episode = _currentEpisode;
    bool isCurrentStream() =>
        mounted && !_isDeactivated && _currentEpisode == episode &&
        identical(_streamResult, currentStream);
    Duration playbackPosition() {
      if (_useNativePlayer) return _nativePosition;
      return _player.state.position;
    }

    _serverOverlayOpen = true;
    var switching = false;
    try {
      await _syncAutoPipAvailability();
      if (!isCurrentStream()) return;
      final settings = await ref.read(streamSelectionSettingsProvider.future);
      if (!isCurrentStream() || _isLoading) return;
      final quality = ref.read(videoQualityProvider);
      final preferredQuality = quality == 'auto' ? null : quality;
      StreamPickerOutcome? selected;
      Duration? resumePosition;

      if (ref.read(enableTorrentsProvider)) {
        final changeTorrent = await _showServerOverlay<bool>(
          (panelContext) => ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [
              _buildSourceCard(
                title: 'Nivio Torrents',
                detail: 'Choose a release',
                icon: Icons.cloud_download_rounded,
                isCurrent: currentStream.provider == 'Nivio Torrents',
                isTorrent: true,
                wide: true,
                onTap: () => Navigator.of(panelContext).pop(true),
              ),
            ],
          ),
        );
        if (changeTorrent != true || !isCurrentStream() || _isLoading) return;
        selected = await _chooseTorrentStream(
          media,
          preferredQuality,
          settings,
          onManualSwitch: () {
            if (!isCurrentStream() || _isLoading) return false;
            resumePosition = playbackPosition();
            switching = true;
            setState(() {
              _isLoading = true;
              _loadingMessage = 'Preparing torrent…';
            });
            return true;
          },
        );
      } else {
        final subDub = ref.read(languagePreferencesProvider).animePreferredAudio;
        final search = _discoverDirectStreams(
          media, preferredQuality, subDub, settings,
        );
        final choice = await _showServerOverlay<StreamChoice>(
          (panelContext) => _buildDirectSourceCards(
            panelContext, search, currentStream,
          ),
        );
        if (choice != null) {
          selected = StreamPickerOutcome(choice: choice, result: choice.direct);
        }
      }

      final result = selected?.result;
      if (!isCurrentStream() || result == null ||
          (result.url == currentStream.url && result.provider == currentStream.provider)) {
        return;
      }

      final position = resumePosition ?? playbackPosition();
      switching = true;
      setState(() {
        _isLoading = true;
        _loadingMessage = 'Switching source…';
      });
      await _disposePlayer();
      if (!isCurrentStream()) return;
      _resumePosition = position;
      await _initializePlayer(picked: selected);
    } catch (error) {
      appDebugLog('Could not switch playback source: $error');
      if (isCurrentStream()) {
        _messenger.showSnackBar(
          SnackBar(
            content: Text(
              error is TorrentFileSizeException
                  ? error.message
                  : error is TorrentStorageException
                      ? TorrentStorageException.message
                      : 'Could not switch source.',
            ),
          ),
        );
      }
    } finally {
      if (switching && isCurrentStream() && _isLoading) {
        setState(() {
          _isLoading = false;
          _loadingMessage = null;
        });
      }
      _serverOverlayOpen = false;
      unawaited(_syncAutoPipAvailability());
    }
  }

  Widget _buildDirectSourceCards(
    BuildContext panelContext,
    StreamDiscovery search,
    StreamResult currentStream,
  ) => ListenableBuilder(
    listenable: search,
    builder: (context, _) {
      final choices = search.orderForPicker(
        search.availableChoices,
        resolution: search.selection.resolutions.firstOrNull,
      );
      if (choices.isEmpty) {
        return Center(
          child: search.searching
              ? const CircularProgressIndicator()
              : Text(
                  search.fileSizeEmptyMessage ??
                      'No direct streams found.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white70),
                ),
        );
      }
      return ListView(
        padding: EdgeInsets.zero,
        children: [
          _providerSectionLabel('Direct'),
          _sourceCardGrid([
            for (final choice in choices)
              _buildSourceCard(
                title: choice.title,
                detail: [
                  if (choice.provider != choice.title) choice.provider,
                  if (choice.knownResolutions.isEmpty ||
                      (choice.reportedResolution == null &&
                          !const {'', 'auto', 'unknown', 'unknown quality'}
                              .contains(choice.quality.trim().toLowerCase())))
                    choice.quality,
                  if (choice.knownResolutions.isNotEmpty)
                    choice.knownResolutions.map((height) => '${height}p').join(' / '),
                  if (choice.pickerAudioLabel case final String audio) audio,
                ].join(' · '),
                icon: Icons.bolt_rounded,
                isCurrent: choice.direct.url == currentStream.url &&
                    choice.provider == currentStream.provider,
                onTap: () => Navigator.of(panelContext).pop(choice),
              ),
          ]),
          const SizedBox(height: 16),
        ],
      );
    },
  );

  // ignore: unused_element
  Future<void> _switchNativeStreamSource(StreamSource source) async {
    Navigator.of(context).pop(); // Close settings panel
    setState(() {
      _isLoading = true;
      _useNativePlayer = false; // Temporarily hide KwikNativePlayer
    });

    if (source.url.contains('kwik.cx')) {
      final dynamic extraction = null;
      if (extraction != null) {
        final proxy = HlsProxyService.instance;
        await proxy.start();
        final proxiedUrl = proxy.getProxyUrl(extraction.m3u8Url, extraction.userAgent, extraction.cookies, referer: source.url);
        _useNativePlayer = true;
        _nativeUrl = proxiedUrl;
        _streamResult = _streamResult!.copyWith(url: source.url);
        setState(() {
          _isLoading = false;
        });
        _startProgressTracking();
      } else {
        setState(() {
          _error = "Failed to extract video stream";
          _isLoading = false;
        });
      }
    } else {
      _useNativePlayer = true;
      _nativeUrl = source.url;
      _streamResult = _streamResult!.copyWith(url: source.url);
      setState(() {
        _isLoading = false;
      });
      _startProgressTracking();
    }
  }

  // ignore: unused_element
  void _showSettingsOverlayPanel() {
    String? tempSubtitleTrackId;
    String? tempAudioTrackId;
    String? tempVideoTrackId;
    // Which settings page is open; null shows the tile grid.
    String? settingsPage;
    // For async updates (decoder read-back) that may land after the sheet closes.
    var sheetOpen = true;
    StateSetter? sheetSetState;
    void refreshSheet() {
      if (sheetOpen) sheetSetState?.call(() {});
    }
    _refreshHwdecCurrent(refreshSheet);

    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Settings Overlay',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 300),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return Align(
          alignment: Alignment.centerRight,
          child: Material(
            color: Colors.transparent,
            child: ClipRRect(
              borderRadius: const BorderRadius.horizontal(left: Radius.circular(24.0)),
              child: BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 16.0, sigmaY: 16.0),
                child: Material(
                  color: const Color(0x99101010),
                  child: SizedBox(
                    width: 350,
                    height: double.infinity,
                    child: SafeArea(
                      left: false,
                      child: StatefulBuilder(
                        builder: (context, setDialogState) {
                          sheetSetState = setDialogState;
                          final videoTracks = _player.state.tracks.video;
                          final currentVideoTrack = _player.state.track.video;
                          final audioTracks = _player.state.tracks.audio;
                          final currentAudioTrack = _player.state.track.audio;
                          final subtitleTracks = _player.state.tracks.subtitle;
                          final currentSubtitleTrack = _player.state.track.subtitle;

                          final activeSubtitleId = tempSubtitleTrackId ?? currentSubtitleTrack.id;
                          final activeAudioId = tempAudioTrackId ?? currentAudioTrack.id;
                          final activeVideoId = tempVideoTrackId ?? currentVideoTrack.id;

                          final streamSources = _streamResult?.sources ?? [];
                          final useScraperQualities = streamSources.length > 1;

                          final scraperCurrentSource = useScraperQualities
                              ? streamSources.firstWhere((s) => s.url == _streamResult?.url, orElse: () => streamSources.first)
                              : null;

                          // Find unique qualities for current audio
                          final allQualitiesForCurrentAudio = useScraperQualities
                              ? streamSources.where((s) => s.isDub == scraperCurrentSource?.isDub).toList()
                              : <StreamSource>[];
                          final seenQualities = <String>{};
                          final scraperQualities = <StreamSource>[];
                          for (final q in allQualitiesForCurrentAudio) {
                            if (seenQualities.add(q.quality)) {
                              scraperQualities.add(q);
                            }
                          }

                          final scraperAudios = useScraperQualities ? [
                            if (streamSources.any((s) => !s.isDub)) 'Sub',
                            if (streamSources.any((s) => s.isDub)) 'Dub',
                          ] : <String>[];

                          final accent = Theme.of(context).primaryColor;
                          void openPage(String? page) => setDialogState(() => settingsPage = page);

                          // ── Page contents (same options and behaviour as before) ──

                          List<Widget> displayItems() => _displayFitOrder.map((fitKey) {
                                final label = _displayFitLabels[fitKey] ?? fitKey;
                                final isSelected = fitKey == _selectedDisplayFitKey;
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  title: Text(label, style: TextStyle(color: isSelected ? accent : Colors.white)),
                                  trailing: isSelected ? Icon(Icons.check, color: accent) : null,
                                  onTap: () {
                                    _switchDisplayMode(fitKey);
                                    setDialogState(() {});
                                  },
                                );
                              }).toList();

                          List<Widget> qualityItems() => [
                                // 0. Renditions of an HLS master that was opened one variant at a
                                //    time (mpv only sees the open one, so they're listed here)
                                ..._hlsVariants.map((variant) {
                                  final isCurrent = variant.url == _hlsVariantUrl;
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(_variantLabel(variant), style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      await _switchHlsVariant(variant.url);
                                      setDialogState(() {});
                                    },
                                  );
                                }),
                                // 1. Native HLS/manifest resolution tracks of the currently loaded stream
                                if (_hlsVariants.isEmpty && videoTracks.where((t) => t.id != 'auto' && t.id != 'no').isNotEmpty) ...[
                                  ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text('Auto', style: TextStyle(color: activeVideoId == 'auto' ? accent : Colors.white)),
                                    trailing: activeVideoId == 'auto' ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      tempVideoTrackId = 'auto';
                                      _player.setVideoTrack(VideoTrack.auto());
                                      await _updateLocalHistoryPreference(resolution: 'Auto');
                                      setDialogState(() {});
                                    },
                                  ),
                                  ...videoTracks.where((track) => track.id != 'auto' && track.id != 'no').map((track) {
                                    final label = track.title ?? ((track.h != null && track.h! > 0) ? '${track.h}p' : 'Track ${track.id}');
                                    final isCurrent = activeVideoId == track.id;
                                    return ListTile(
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                      title: Text(label, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                      trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                      onTap: () async {
                                        tempVideoTrackId = track.id;
                                        _player.setVideoTrack(track);
                                        await _updateLocalHistoryPreference(resolution: label);
                                        setDialogState(() {});
                                      },
                                    );
                                  }),
                                ],
                                // Divider between native resolution and different server options
                                if (useScraperQualities && (_hlsVariants.isNotEmpty || videoTracks.where((t) => t.id != 'auto' && t.id != 'no').isNotEmpty))
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 8.0),
                                    child: Divider(color: Colors.white24, height: 1),
                                  ),
                                // 2. Scraper-level sources/servers (if any)
                                if (useScraperQualities) ...[
                                  ...scraperQualities.map((source) {
                                    final isCurrent = source.url == _streamResult?.url;
                                    String label = source.quality;
                                    if (label.startsWith('auto (') && label.endsWith(')')) {
                                      final serverName = label.substring(6, label.length - 1);
                                      label = 'Server: $serverName';
                                    }
                                    return ListTile(
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                      title: Text(label, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                      trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                      onTap: () {
                                        _switchQuality(source.quality);
                                        setDialogState(() {});
                                      },
                                    );
                                  }),
                                ],
                                if (!useScraperQualities && _hlsVariants.isEmpty && videoTracks.where((t) => t.id != 'auto' && t.id != 'no').isEmpty)
                                  const ListTile(
                                    contentPadding: EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text('No other qualities for this stream', style: TextStyle(color: Colors.white54)),
                                  ),
                              ];

                          List<Widget> audioItems() => [
                                if (_hasAudioSelection()) ...[
                                  if ((_streamResult?.availableAudios ?? []).isNotEmpty) ...[
                                    ...(_streamResult!.availableAudios).map((audio) {
                                      final isCurrent = audio.toLowerCase() == (_streamResult!.selectedAudio).toLowerCase();
                                      return ListTile(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                        title: Text(audio, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                        trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                        onTap: () {
                                          Navigator.pop(context);
                                          _switchAudioMode(audio);
                                        },
                                      );
                                    }),
                                  ] else ...[
                                    ...['sub', 'dub'].map((mode) {
                                      final isCurrent = mode == ref.read(languagePreferencesProvider).animePreferredAudio.toLowerCase();
                                      return ListTile(
                                        contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                        title: Text(mode == 'dub' ? 'DUB' : 'SUB', style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                        trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                        onTap: () {
                                          Navigator.pop(context);
                                          _switchAudioMode(mode);
                                        },
                                      );
                                    }),
                                  ],
                                ] else if (useScraperQualities) ...[
                                  ...scraperAudios.map((audioLabel) {
                                    final isDubTarget = audioLabel == 'Dub';
                                    final isCurrent = scraperCurrentSource?.isDub == isDubTarget;
                                    return ListTile(
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                      title: Text(audioLabel, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                      trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                      onTap: () {
                                        if (!isCurrent) {
                                          final targetSources = streamSources.where((s) => s.isDub == isDubTarget).toList();
                                          if (targetSources.isNotEmpty) {
                                            final bestMatch = targetSources.firstWhere(
                                              (s) => s.quality == scraperCurrentSource?.quality,
                                              orElse: () => targetSources.first,
                                            );
                                            _switchQuality(bestMatch.quality);
                                            setDialogState(() {});
                                          }
                                        }
                                      },
                                    );
                                  }),
                                ] else if (audioTracks.isEmpty) ...[
                                  ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(_localAudioLang, style: TextStyle(color: accent)),
                                    trailing: Icon(Icons.check, color: accent),
                                  ),
                                ] else ...[
                                  ...audioTracks.where((track) => track.id != 'auto' && track.id != 'no').toList().asMap().entries.map((entry) {
                                    final track = entry.value;
                                    final isCurrent = activeAudioId == track.id;
                                    final label = _trackLabel(track.title, track.language, entry.key, 'Audio');
                                    return ListTile(
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                      title: Text(label, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                      trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                      onTap: () async {
                                        tempAudioTrackId = track.id;
                                        _player.setAudioTrack(track);
                                        await _updateLocalHistoryPreference(audioTrack: label);
                                        setDialogState(() {});
                                      },
                                    );
                                  }),
                                ],
                              ];

                          // Subtitle tracks, de-duplicated, plus not-yet-loaded external ones.
                          final rawSelectable = subtitleTracks.where((sub) => sub.id != 'auto' && sub.id != 'no').toList();
                          final displayedNativeTracks = <SubtitleTrack>[];
                          final seenTrackKeys = <String>{};
                          for (final sub in rawSelectable) {
                            final key = '${sub.title?.trim()}|${sub.language?.trim()}';
                            if (seenTrackKeys.add(key)) {
                              displayedNativeTracks.add(sub);
                            }
                          }
                          final externalSubs = <StreamSubtitleTrack>[];
                          if (_streamResult != null && _streamResult!.subtitles.isNotEmpty) {
                            for (final s in _streamResult!.subtitles) {
                              final sLang = s.lang.trim().toLowerCase();
                              final alreadyLoaded = displayedNativeTracks.any((t) {
                                final tTitle = (t.title ?? '').trim().toLowerCase();
                                final tLang = (t.language ?? '').trim().toLowerCase();
                                return (sLang.isNotEmpty && (tTitle == sLang || tLang == sLang)) ||
                                       (s.url.isNotEmpty && (tTitle.contains(s.url) || s.url.endsWith(tTitle)));
                              });
                              if (!alreadyLoaded) {
                                externalSubs.add(s);
                              }
                            }
                          }
                          bool isCurrentExternal(StreamSubtitleTrack sub) =>
                              activeSubtitleId == sub.url ||
                              (tempSubtitleTrackId == null && (currentSubtitleTrack.title?.toLowerCase() == sub.lang.toLowerCase() ||
                              currentSubtitleTrack.id.contains(sub.url)));
                          bool isCurrentNative(SubtitleTrack sub) =>
                              activeSubtitleId == sub.id ||
                              (tempSubtitleTrackId == null && currentSubtitleTrack.id == sub.id) ||
                              (rawSelectable.any((raw) => raw.id == activeSubtitleId && raw.title == sub.title && raw.language == sub.language));

                          List<Widget> subtitleTrackItems() => [
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  title: Text('Off', style: TextStyle(color: activeSubtitleId == 'no' ? accent : Colors.white)),
                                  trailing: activeSubtitleId == 'no' ? Icon(Icons.check, color: accent) : null,
                                  onTap: () async {
                                    tempSubtitleTrackId = 'no';
                                    _player.setSubtitleTrack(SubtitleTrack.no());
                                    await _updateLocalHistoryPreference(subtitleTrack: 'Off');
                                    setDialogState(() {});
                                  },
                                ),
                                ...externalSubs.map((sub) {
                                  final isCurrent = isCurrentExternal(sub);
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(sub.lang.isNotEmpty ? sub.lang : 'Default Subtitle', style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      tempSubtitleTrackId = sub.url;
                                      _player.setSubtitleTrack(SubtitleTrack.uri(sub.url, title: sub.lang.isNotEmpty ? sub.lang : 'Default Subtitle'));
                                      await _updateLocalHistoryPreference(subtitleTrack: sub.lang);
                                      setDialogState(() {});
                                    },
                                  );
                                }),
                                ...displayedNativeTracks.asMap().entries.map((entry) {
                                  final sub = entry.value;
                                  final isCurrent = isCurrentNative(sub);
                                  final label = _trackLabel(sub.title, sub.language, entry.key, 'Subtitle');
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(label, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      tempSubtitleTrackId = sub.id;
                                      _player.setSubtitleTrack(sub);
                                      await _updateLocalHistoryPreference(subtitleTrack: label);
                                      setDialogState(() {});
                                    },
                                  );
                                }),
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 8.0),
                                  child: Divider(color: Colors.white24, height: 1),
                                ),
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  leading: const Icon(Icons.folder_open, color: Colors.white70, size: 20),
                                  title: const Text('Load from Local File (.srt, .vtt)', style: TextStyle(color: Colors.white70)),
                                  onTap: () => _loadSubtitleFromFile(setDialogState),
                                ),
                                ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  leading: const Icon(Icons.link, color: Colors.white70, size: 20),
                                  title: const Text('Load from URL (Internet)', style: TextStyle(color: Colors.white70)),
                                  onTap: () => _loadSubtitleFromUrl(setDialogState),
                                ),
                              ];

                          Widget sectionLabel(String text) => Padding(
                                padding: const EdgeInsets.fromLTRB(24, 16, 24, 4),
                                child: Text(text, style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.bold, letterSpacing: 1.0)),
                              );

                          List<Widget> subtitleStyleItems() {
                            final currentFont = ref.watch(subtitleFontFamilyProvider);
                            final customFontName = ref.watch(customSubtitleFontNameProvider);
                            final customFontPath = ref.watch(customSubtitleFontPathProvider);

                            return [
                              sectionLabel('FONT'),
                              ...subtitleFontFamilyOptions.map((font) {
                                if (font == 'Custom') {
                                  final isCurrent = currentFont == 'Custom';
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    leading: Icon(Icons.font_download_outlined, color: isCurrent ? accent : Colors.white70),
                                    title: Text(
                                      customFontName != null ? 'Custom: $customFontName' : 'Custom Font (.ttf / .otf)',
                                      style: TextStyle(
                                        color: isCurrent ? accent : Colors.white,
                                        fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                                      ),
                                    ),
                                    subtitle: Text(
                                      customFontPath != null ? 'Tap to choose or re-import a font file' : 'Load your own font file (.ttf / .otf)',
                                      style: const TextStyle(color: Colors.white38, fontSize: 11),
                                    ),
                                    trailing: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        if (isCurrent) Icon(Icons.check, color: accent),
                                        IconButton(
                                          icon: const Icon(Icons.folder_open_rounded, color: Colors.white70, size: 20),
                                          tooltip: 'Browse font file',
                                          onPressed: () async {
                                            await pickAndImportCustomFont(context, ref);
                                            setDialogState(() {});
                                          },
                                        ),
                                      ],
                                    ),
                                    onTap: () async {
                                      if (customFontPath != null) {
                                        await ref.read(subtitleFontFamilyProvider.notifier).setFamily('Custom');
                                        setDialogState(() {});
                                      } else {
                                        await pickAndImportCustomFont(context, ref);
                                        setDialogState(() {});
                                      }
                                    },
                                  );
                                }

                                final isCurrent = currentFont == font;
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  title: Text(
                                    font,
                                    style: TextStyle(
                                      color: isCurrent ? accent : Colors.white,
                                      fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                                    ),
                                  ),
                                  subtitle: Text(
                                    'The quick brown fox jumps over the lazy dog',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: getSubtitleTextStyle(
                                      fontFamily: font,
                                      fontSize: 13,
                                      color: isCurrent ? accent.withOpacity(0.85) : Colors.white60,
                                    ),
                                  ),
                                  trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                  onTap: () async {
                                    await ref.read(subtitleFontFamilyProvider.notifier).setFamily(font);
                                    setDialogState(() {});
                                  },
                                );
                              }),
                              sectionLabel('SIZE'),
                                ...subtitleFontSizeOptions.entries.map((entry) {
                                  final currentSize = ref.watch(subtitleFontSizeProvider);
                                  final isCurrent = currentSize == entry.value;
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(entry.key, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      await ref.read(subtitleFontSizeProvider.notifier).setSize(entry.value);
                                      if (_player.platform is NativePlayer) {
                                        final baseScale = entry.value / 18.0;
                                        final scale = _isPipMode ? (baseScale * 0.45) : baseScale;
                                        await (_player.platform as NativePlayer).setProperty('sub-scale', '$scale');
                                      }
                                      setDialogState(() {});
                                    },
                                  );
                                }),
                                sectionLabel('BACKGROUND'),
                                ...['Transparent', 'Semi-Transparent', 'Solid'].map((bg) {
                                  final currentBg = ref.watch(subtitleBackgroundProvider);
                                  final isCurrent = currentBg == bg;
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(bg, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      await ref.read(subtitleBackgroundProvider.notifier).setBackground(bg);
                                      setDialogState(() {});
                                    },
                                  );
                                }),
                                sectionLabel('TEXT STYLE'),
                                ...['None', 'Subtle Shadow', 'Outline'].map((styleOpt) {
                                  final currentStyle = ref.watch(subtitleOutlineProvider);
                                  final isCurrent = currentStyle == styleOpt;
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(styleOpt, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      await ref.read(subtitleOutlineProvider.notifier).setOutline(styleOpt);
                                      setDialogState(() {});
                                    },
                                  );
                                }),
                              ];
                            }

                          List<Widget> syncItems() => [
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    children: [
                                      IconButton(
                                        icon: const Icon(Icons.remove, color: Colors.white),
                                        onPressed: () {
                                          _updateSubtitleDelay(-250);
                                          setDialogState(() {});
                                        },
                                      ),
                                      Text('${_subtitleDelayMs > 0 ? "+" : ""}$_subtitleDelayMs ms', style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold)),
                                      IconButton(
                                        icon: const Icon(Icons.add, color: Colors.white),
                                        onPressed: () {
                                          _updateSubtitleDelay(250);
                                          setDialogState(() {});
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
                                  child: Text('Negative values show subtitles earlier, positive values show them later.',
                                    style: TextStyle(color: Colors.white38, fontSize: 12), textAlign: TextAlign.center,
                                  ),
                                ),
                              ];

                          // ── Current values shown on the tiles ──

                          String qualityValue() {
                            final openVariant = _hlsVariants.where((v) => v.url == _hlsVariantUrl).firstOrNull;
                            if (openVariant != null) return _variantLabel(openVariant);
                            if (activeVideoId != 'auto' && activeVideoId != 'no') {
                              final track = videoTracks.where((t) => t.id == activeVideoId).firstOrNull;
                              if (track != null) {
                                return track.title ?? ((track.h != null && track.h! > 0) ? '${track.h}p' : 'Track ${track.id}');
                              }
                            }
                            if (useScraperQualities && scraperCurrentSource != null) {
                              final q = scraperCurrentSource.quality;
                              return q.startsWith('auto (') ? 'Auto' : q;
                            }
                            return 'Auto';
                          }

                          String audioValue() {
                            if (_hasAudioSelection()) {
                              if ((_streamResult?.availableAudios ?? []).isNotEmpty) return _streamResult!.selectedAudio;
                              return ref.read(languagePreferencesProvider).animePreferredAudio.toLowerCase() == 'dub' ? 'DUB' : 'SUB';
                            }
                            if (useScraperQualities) return scraperCurrentSource?.isDub == true ? 'Dub' : 'Sub';
                            if (audioTracks.isEmpty) return _localAudioLang;
                            final tracks = audioTracks.where((t) => t.id != 'auto' && t.id != 'no').toList();
                            final i = tracks.indexWhere((t) => t.id == activeAudioId);
                            return i < 0 ? 'Default' : _trackLabel(tracks[i].title, tracks[i].language, i, 'Audio');
                          }

                          String subtitleValue() {
                            if (activeSubtitleId == 'no') return 'Off';
                            for (final sub in externalSubs) {
                              if (isCurrentExternal(sub)) return sub.lang.isNotEmpty ? sub.lang : 'Default Subtitle';
                            }
                            for (final entry in displayedNativeTracks.asMap().entries) {
                              if (isCurrentNative(entry.value)) {
                                return _trackLabel(entry.value.title, entry.value.language, entry.key, 'Subtitle');
                              }
                            }
                            return 'On';
                          }

                          String subtitleStyleValue() {
                            final font = ref.watch(subtitleFontFamilyProvider);
                            final customName = ref.watch(customSubtitleFontNameProvider);
                            final fontLabel = (font == 'Custom' && customName != null) ? 'Custom ($customName)' : font;
                            final size = ref.watch(subtitleFontSizeProvider);
                            final sizeLabel = subtitleFontSizeOptions.entries.where((e) => e.value == size).firstOrNull?.key ?? 'Custom';
                            return '$fontLabel · $sizeLabel · ${ref.watch(subtitleBackgroundProvider)}';
                          }

                          final debanding = ref.watch(videoDebandingProvider);
                          final ambient = ref.watch(ambientModeProvider);
                          final decoderMode = ref.watch(videoDecoderProvider);

                          String decoderValue() {
                            final chosen = _decoderModeLabels[decoderMode] ?? 'Auto';
                            final inUse = _hwdecCurrent;
                            if (inUse == null) return chosen;
                            final actual = _decoderLabel(inUse);
                            if (decoderMode == 'auto') return 'Auto · $actual';
                            return actual == chosen ? chosen : '$chosen · using $actual';
                          }

                          final ambientStyle = ref.watch(ambientStyleProvider);
                          final ambientBlur = ref.watch(ambientBlurProvider);

                          String ambientValue() {
                            if (!ambient) return 'Off';
                            if (_selectedDisplayFitKey != 'bestFit') return 'On · Best Fit only';
                            return ambientStyle == 'fade' ? 'On · Edge fade' : 'On · Glow only';
                          }

                          List<Widget> ambientItems() {
                            const styleDescriptions = {
                              'fade': "The video's edges fade softly into the glow",
                              'glow': 'Glow in the bars only, with sharp video edges',
                            };
                            Widget sectionTitle(String text) => Padding(
                                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
                                  child: Text(text, style: const TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                                );
                            // Style and blur are still selectable while ambient is off.
                            Widget dimmed(Widget child) => ambient ? child : Opacity(opacity: 0.4, child: child);
                            return [
                              if (_selectedDisplayFitKey != 'bestFit' || _useHdrSurface)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                                  child: Text(
                                    _useHdrSurface
                                        ? 'Not shown for this video: it plays on the HDR surface, which ambient mode can\'t draw around.'
                                        : 'Shown with the Best Fit display mode only.',
                                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                                  ),
                                ),
                              SwitchListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                activeThumbColor: accent,
                                title: const Text('Ambient mode', style: TextStyle(color: Colors.white)),
                                subtitle: const Text(
                                  'Fill the black bars around the video with a soft glow',
                                  style: TextStyle(color: Colors.white38, fontSize: 11),
                                ),
                                value: ambient,
                                onChanged: (value) async {
                                  await ref.read(ambientModeProvider.notifier).setEnabled(value);
                                  refreshSheet();
                                },
                              ),
                              sectionTitle('Style'),
                              ...ambientStyles.map((style) {
                                final isCurrent = style == ambientStyle;
                                return dimmed(ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  title: Text(ambientStyleLabels[style]!, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                  subtitle: Text(styleDescriptions[style]!, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                                  trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                  onTap: () async {
                                    if (isCurrent) return;
                                    await ref.read(ambientStyleProvider.notifier).setStyle(style);
                                    refreshSheet();
                                  },
                                ));
                              }),
                              sectionTitle('Blur strength · $ambientBlur'),
                              // Applies live: the glow is re-blurred as the slider moves.
                              dimmed(Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 12.0),
                                child: Row(
                                  children: [
                                    const Padding(
                                      padding: EdgeInsets.only(left: 12),
                                      child: Icon(Icons.blur_off_rounded, color: Colors.white38, size: 18),
                                    ),
                                    Expanded(
                                      child: Slider(
                                        value: ambientBlur.toDouble(),
                                        min: ambientBlurMin.toDouble(),
                                        max: ambientBlurMax.toDouble(),
                                        divisions: ambientBlurMax - ambientBlurMin,
                                        label: '$ambientBlur',
                                        activeColor: accent,
                                        inactiveColor: Colors.white24,
                                        onChanged: (value) async {
                                          final level = value.round();
                                          if (level == ambientBlur) return;
                                          await ref.read(ambientBlurProvider.notifier).setLevel(level);
                                          refreshSheet();
                                        },
                                      ),
                                    ),
                                    const Padding(
                                      padding: EdgeInsets.only(right: 12),
                                      child: Icon(Icons.blur_on_rounded, color: Colors.white70, size: 22),
                                    ),
                                  ],
                                ),
                              )),
                            ];
                          }

                          List<Widget> decoderItems() {
                            const descriptions = {
                              'auto': 'Best hardware decoder available, CPU if none works',
                              'hwplus': 'Direct hardware decoding. Fastest, best battery',
                              'hw': 'Hardware decoding with copy-back. Avoids glitches on some devices',
                              'sw': 'CPU decoding. Plays anything, uses more battery',
                            };
                            final inUse = _hwdecCurrent;
                            return [
                              if (inUse != null)
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                                  child: Text(
                                    'In use: ${_decoderLabel(inUse)}${inUse.isEmpty || inUse == 'no' ? '' : ' ($inUse)'}',
                                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                                  ),
                                ),
                              ...videoDecoderModes.map((mode) {
                                final isCurrent = mode == decoderMode;
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  title: Text(_decoderModeLabels[mode]!, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                  subtitle: Text(descriptions[mode]!, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                                  trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                  onTap: () {
                                    if (!isCurrent) _switchDecoder(mode, refreshSheet);
                                  },
                                );
                              }),
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 24.0, vertical: 8.0),
                                child: Text(
                                  'Some formats (like 10-bit H.264 anime releases) have no hardware support and always use the CPU.',
                                  style: TextStyle(color: Colors.white38, fontSize: 12),
                                ),
                              ),
                            ];
                          }

                          final hdrOutput = ref.watch(hdrOutputProvider);
                          final toneMode = ref.watch(toneMappingProvider);
                          final surfaceBackend = ref.watch(hdrSurfaceBackendProvider);

                          String videoColourLabel() {
                            if (_doviProfile != null) {
                              final sub = _doviProfile == 8 ? '8.1' : '$_doviProfile';
                              return 'Dolby Vision (Profile $sub)';
                            }
                            return switch (_videoGamma) {
                              'pq' => 'HDR10 (PQ)',
                              'hlg' => 'HLG',
                              null => 'Unknown',
                              _ => _videoPrimaries == 'bt.2020' ? 'SDR · BT.2020' : 'SDR',
                            };
                          }

                          // iOS: mpv hands the frames to an AVSampleBufferDisplayLayer, which
                          // shows HDR / Dolby Vision itself on an HDR screen and tone-maps
                          // them to SDR on any other (see IosVideoOutput.setHdr).
                          final iosHdrNow = Platform.isIOS && _hdrDisplay && _hdrVideo && hdrOutput;

                          String hdrValue() {
                            final isDv = _doviProfile != null;
                            if (Platform.isIOS) {
                              if (iosHdrNow) return isDv ? 'Dolby Vision · iOS' : 'True HDR · iOS';
                              return _hdrVideo ? 'Tone mapped by iOS' : videoColourLabel();
                            }
                            if (_hdrSurfaceActive && _trueHdr) {
                              if (Platform.isWindows) return isDv ? 'True HDR (DV → HDR10)' : 'True HDR';
                              if (Platform.isLinux) return isDv ? 'True HDR (DV Base)' : 'True HDR';
                              if (surfaceBackend == 'mediacodecEmbed') {
                                return isDv ? 'True DV · MediaCodec' : 'True HDR · MediaCodec';
                              }
                              return isDv ? 'True HDR (DV Base)' : 'True HDR';
                            }
                            if (!HdrToneMapping.needsMapping(_videoGamma, _videoPrimaries) && !isDv) return videoColourLabel();
                            return toneMode == 'hdrToys' ? 'Tone mapped · HDR Toys' : 'Tone mapped';
                          }

                          List<Widget> hdrItems() {
                            const toneLabels = {'standard': 'Standard', 'hdrToys': 'HDR Toys'};
                            const toneDescriptions = {
                              'standard': "mpv's tone mapping with per-scene brightness detection",
                              'hdrToys': 'hdr-toys shaders: PQ, HLG and BT.2020 profiles picked from the video. Ambient mode is off while they run',
                            };
                            final trueHdrNow = _hdrSurfaceActive && _trueHdr;
                            final String status;
                            if (iosHdrNow) {
                              status = _doviProfile != null
                                  ? 'Playing in Dolby Vision on this screen (AVFoundation).'
                                  : 'Playing in HDR on this screen (AVFoundation).';
                            } else if (Platform.isIOS && _hdrVideo && !_hdrDisplay) {
                              status = _doviProfile != null
                                  ? "This screen isn't HDR, so iOS tone maps the Dolby Vision video to SDR using its metadata."
                                  : "This screen isn't HDR, so iOS tone maps the video to SDR.";
                            } else if (trueHdrNow && Platform.isWindows) {
                              status = _doviProfile != null
                                  ? 'Playing in HDR on this screen (Direct3D 11). Dolby Vision is converted to HDR10.'
                                  : 'Playing in HDR on this screen (Direct3D 11).';
                            } else if (trueHdrNow && Platform.isLinux) {
                              status = _doviProfile != null
                                  ? 'Playing in HDR10 on this screen (Wayland). Dolby Vision plays its HDR10 base layer.'
                                  : 'Playing in HDR10 on this screen (Wayland).';
                            } else if (trueHdrNow) {
                              if (surfaceBackend == 'mediacodecEmbed') {
                                status = _doviProfile != null
                                    ? 'Playing in Dolby Vision (Profile ${_doviProfile == 8 ? '8.1' : '$_doviProfile'}) direct to screen.'
                                    : 'Playing in HDR on this screen (MediaCodec Direct).';
                              } else {
                                status = _doviProfile != null
                                    ? 'Playing HDR10 base layer via Vulkan swapchain. (Video supports Dolby Vision Profile ${_doviProfile == 8 ? '8.1' : '$_doviProfile'} — switch to MediaCodec Direct for full DV hardware tunnel).'
                                    : 'Playing in HDR on this screen (Vulkan swapchain).';
                              }
                            } else if (!_hdrVideo) {
                              status = 'This video is ${videoColourLabel()}${_videoPrimaries == 'bt.2020' ? ', its colours are mapped to the screen.' : ', nothing to convert.'}';
                            } else if (!_hdrDisplay) {
                              status = Platform.isWindows && _hdrScreenSupported != false
                                  ? 'HDR is off for this screen in Windows, so the video is tone mapped to SDR. Turn on "Use HDR" in Settings → System → Display.'
                                  : Platform.isLinux && _hdrScreenSupported == false
                                      ? "This desktop doesn't support HDR, so the video is tone mapped to SDR. True HDR needs a Wayland session on KDE Plasma 6, GNOME 48+ or Hyprland."
                                      : Platform.isLinux
                                          ? "This screen isn't in HDR mode, so the video is tone mapped to SDR. If it supports HDR, turn HDR on for it in your desktop's display settings."
                                          : "This screen isn't HDR, so the video is tone mapped to SDR.";
                            } else if (!hdrOutput) {
                              status = 'HDR output is off, so the video is tone mapped to SDR.';
                            } else {
                              status = "HDR output couldn't start here, so the video is tone mapped to SDR.";
                            }
                            return [
                              Padding(
                                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                                child: Text('Video: ${videoColourLabel()}\n$status',
                                    style: const TextStyle(color: Colors.white54, fontSize: 12)),
                              ),
                              SwitchListTile(
                                contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                activeThumbColor: accent,
                                title: const Text('HDR output', style: TextStyle(color: Colors.white)),
                                subtitle: Text(
                                  _hdrDisplay
                                      ? 'Show HDR videos in HDR on this screen'
                                      : Platform.isWindows && _hdrScreenSupported != false
                                          ? 'Turn on HDR for this screen in Windows display settings'
                                          : Platform.isLinux && _hdrScreenSupported != false
                                              ? 'Turn on HDR for this screen in your display settings'
                                              : "This screen doesn't support HDR",
                                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                                ),
                                value: hdrOutput,
                                onChanged: _hdrDisplay
                                    ? (value) async {
                                        await ref.read(hdrOutputProvider.notifier).setEnabled(value);
                                        if (value) _hdrSurfaceFailed = false;
                                        refreshSheet();
                                      }
                                    : null,
                              ),
                              if (trueHdrNow && Platform.isAndroid) ...[
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(24, 12, 24, 4),
                                  child: Text('Surface output (Experimental)', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                                ),
                                ...hdrSurfaceBackends.map((backend) {
                                  final isCurrent = backend == surfaceBackend;
                                  const backendLabels = {
                                    'vulkan': 'Vulkan (gpu-next)',
                                    'mediacodecEmbed': 'MediaCodec Direct (mediacodec_embed)',
                                  };
                                  const backendDescriptions = {
                                    'vulkan': 'Standard HDR10 via Vulkan swapchain (HW copy-back). Note: Dolby Vision hardware tunnel is disabled in this mode.',
                                    'mediacodecEmbed': 'Zero-copy direct hardware decode (HW+). Required for Dolby Vision and optimal battery/thermals for all HDR.',
                                  };
                                  return ListTile(
                                    contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                    title: Text(backendLabels[backend]!, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                    subtitle: Text(backendDescriptions[backend]!, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                                    trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                    onTap: () async {
                                      if (isCurrent) return;
                                      await ref.read(hdrSurfaceBackendProvider.notifier).setBackend(backend);
                                      refreshSheet();
                                    },
                                  );
                                }),
                              ],
                              // Desktop always uses Standard tone mapping.
                              if (Platform.isAndroid) ...[
                              const Padding(
                                padding: EdgeInsets.fromLTRB(24, 12, 24, 4),
                                child: Text('Tone mapping (HDR on SDR)', style: TextStyle(color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
                              ),
                              // Unused during true HDR; still selectable for later.
                              if (trueHdrNow)
                                const Padding(
                                  padding: EdgeInsets.fromLTRB(24, 0, 24, 4),
                                  child: Text(
                                    'Not used while playing in HDR. Applies when HDR output is off or on screens without HDR.',
                                    style: TextStyle(color: Colors.white38, fontSize: 11),
                                  ),
                                ),
                              ...toneMappingModes.map((mode) {
                                final isCurrent = mode == toneMode;
                                final tileWidget = ListTile(
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 24.0),
                                  title: Text(toneLabels[mode]!, style: TextStyle(color: isCurrent ? accent : Colors.white)),
                                  subtitle: Text(toneDescriptions[mode]!, style: const TextStyle(color: Colors.white38, fontSize: 11)),
                                  trailing: isCurrent ? Icon(Icons.check, color: accent) : null,
                                  onTap: () async {
                                    if (isCurrent) return;
                                    await ref.read(toneMappingProvider.notifier).setMode(mode);
                                    refreshSheet();
                                  },
                                );
                                return trueHdrNow ? Opacity(opacity: 0.4, child: tileWidget) : tileWidget;
                              }),
                              ],
                            ];
                          }

                          // ── Tile grid ──

                          Widget tile({
                            required IconData icon,
                            required String title,
                            required String value,
                            required VoidCallback onTap,
                            bool? toggled,
                          }) {
                            return Material(
                              color: toggled == true ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(16),
                              child: FocusableInkWell(
                                onTap: onTap,
                                borderRadius: BorderRadius.circular(16),
                                child: Container(
                                  padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: toggled == true ? accent.withValues(alpha: 0.6) : Colors.white.withValues(alpha: 0.08)),
                                  ),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      // Fixed height so the bigger toggle icon can't
                                      // make toggle tiles taller than the others.
                                      SizedBox(
                                        height: 24,
                                        child: Row(
                                        children: [
                                          Icon(icon, color: toggled == true ? accent : Colors.white, size: 24),
                                          const Spacer(),
                                          if (toggled != null)
                                            Icon(toggled ? Icons.toggle_on : Icons.toggle_off, color: toggled ? accent : Colors.white38, size: 26)
                                          else
                                            const Icon(Icons.chevron_right, color: Colors.white38, size: 20),
                                        ],
                                        ),
                                      ),
                                      const Spacer(),
                                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w700)),
                                      const SizedBox(height: 2),
                                      Text(value, maxLines: 1, overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(color: Colors.white60, fontSize: 12)),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          }

                          Widget grid() => GridView.count(
                                key: const ValueKey('grid'),
                                crossAxisCount: 2,
                                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                                mainAxisSpacing: 10,
                                crossAxisSpacing: 10,
                                childAspectRatio: 1.65,
                                children: [
                                  tile(icon: Icons.high_quality, title: 'Quality', value: qualityValue(), onTap: () => openPage('quality')),
                                  tile(icon: Icons.audiotrack, title: 'Audio', value: audioValue(), onTap: () => openPage('audio')),
                                  tile(icon: Icons.subtitles, title: 'Subtitles', value: subtitleValue(), onTap: () => openPage('subtitles')),
                                  tile(
                                    icon: Icons.aspect_ratio,
                                    title: 'Display',
                                    value: _displayFitLabels[_selectedDisplayFitKey] ?? _selectedDisplayFitKey,
                                    onTap: () => openPage('display'),
                                  ),
                                  tile(icon: Icons.text_fields_rounded, title: 'Subtitle style', value: subtitleStyleValue(), onTap: () => openPage('subtitleStyle')),
                                  tile(
                                    icon: Icons.sync,
                                    title: 'Subtitle sync',
                                    value: _subtitleDelayMs == 0 ? 'In sync' : '${_subtitleDelayMs > 0 ? "+" : ""}$_subtitleDelayMs ms',
                                    onTap: () => openPage('sync'),
                                  ),
                                  tile(icon: Icons.memory, title: 'Decoder', value: decoderValue(), onTap: () => openPage('decoder')),
                                  // True HDR on Android, Windows, Linux and iOS; the tone-mapping
                                  // choice is Android-only (desktop uses Standard, iOS its own).
                                  if (Platform.isAndroid || Platform.isWindows || Platform.isLinux || Platform.isIOS)
                                    tile(
                                      icon: _doviProfile != null ? Icons.branding_watermark_rounded : Icons.hdr_on_outlined,
                                      title: _doviProfile != null ? 'Dolby Vision' : 'HDR',
                                      value: hdrValue(),
                                      onTap: () => openPage('hdr'),
                                    ),
                                  tile(
                                    icon: Icons.analytics_outlined,
                                    title: 'Stats for Nerds',
                                    value: _showStatsOverlay ? 'On' : 'Off',
                                    toggled: _showStatsOverlay,
                                    onTap: () {
                                      setState(() => _showStatsOverlay = !_showStatsOverlay);
                                      setDialogState(() {});
                                    },
                                  ),
                                  tile(
                                    icon: Icons.blur_linear_rounded,
                                    title: 'Debanding',
                                    value: debanding ? 'On · uses more battery' : 'Off',
                                    toggled: debanding,
                                    onTap: () async {
                                      final value = !debanding;
                                      await ref.read(videoDebandingProvider.notifier).setEnabled(value);
                                      appDebugLog('🔧 Video debanding filter status dynamically changed to: $value');
                                      if (_player.platform is NativePlayer) {
                                        await (_player.platform as NativePlayer).setProperty('deband', value ? 'yes' : 'no');
                                      }
                                      setDialogState(() {});
                                    },
                                  ),
                                  // Ambient glow exists on Android phones only.
                                  if (Platform.isAndroid && !AppPlatform.isTv)
                                    tile(
                                      icon: Icons.light_mode_outlined,
                                      title: 'Ambient',
                                      value: ambientValue(),
                                      onTap: () => openPage('ambient'),
                                    ),
                                ],
                              );

                          const pageTitles = {
                            'quality': 'Quality',
                            'audio': 'Audio',
                            'subtitles': 'Subtitles',
                            'subtitleStyle': 'Subtitle style',
                            'sync': 'Subtitle sync',
                            'display': 'Display',
                            'decoder': 'Decoder',
                            'ambient': 'Ambient',
                            'hdr': 'HDR',
                          };

                          Widget page(String name) {
                            final items = switch (name) {
                              'quality' => qualityItems(),
                              'audio' => audioItems(),
                              'subtitles' => subtitleTrackItems(),
                              'subtitleStyle' => subtitleStyleItems(),
                              'sync' => syncItems(),
                              'decoder' => decoderItems(),
                              'ambient' => ambientItems(),
                              'hdr' => hdrItems(),
                              _ => displayItems(),
                            };
                            return ListView(
                              key: ValueKey(name),
                              padding: const EdgeInsets.only(bottom: 16),
                              children: items,
                            );
                          }

                          final current = settingsPage;
                          return PopScope(
                            // Back closes an open page first, then the panel.
                            canPop: current == null,
                            onPopInvokedWithResult: (didPop, _) {
                              if (!didPop) openPage(null);
                            },
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 16, 12, 12),
                                  child: Row(
                                    children: [
                                      if (current == null)
                                        const Padding(
                                          padding: EdgeInsets.all(8),
                                          child: Icon(Icons.settings, color: Colors.white, size: 26),
                                        )
                                      else
                                        IconButton(
                                          icon: const Icon(Icons.arrow_back, color: Colors.white),
                                          onPressed: () => openPage(null),
                                        ),
                                      const SizedBox(width: 8),
                                      Text(
                                        current == null ? 'Settings' : (pageTitles[current] ?? 'Settings'),
                                        style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                                      ),
                                      const Spacer(),
                                      IconButton(
                                        icon: const Icon(Icons.close, color: Colors.white),
                                        onPressed: () => Navigator.of(context).pop(),
                                      ),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 240),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    transitionBuilder: (child, animation) {
                                      // Pages slide in from the right; the grid from the left.
                                      final fromRight = child.key != const ValueKey('grid');
                                      return FadeTransition(
                                        opacity: animation,
                                        child: SlideTransition(
                                          position: Tween<Offset>(
                                            begin: Offset(fromRight ? 0.25 : -0.25, 0),
                                            end: Offset.zero,
                                          ).animate(animation),
                                          child: child,
                                        ),
                                      );
                                    },
                                    child: current == null ? grid() : page(current),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(1.0, 0.0), end: Offset.zero).animate(
            CurvedAnimation(parent: animation, curve: Curves.easeOutExpo),
          ),
          child: child,
        );
      },
    ).whenComplete(() {
      sheetOpen = false;
      if (mounted && !_isPipMode) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      }
    });
  }

  Widget _buildPlayerBody(bool isPortrait) {
    if (_error != null && !_isLoading) return _buildErrorState();
    final showLoading = _showPlaybackLoading;
    final stage = _playbackStartup?.stage;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (!showLoading ||
            (stage != null && stage != PlaybackStartupStage.building))
          ExcludeFocus(
            key: const ValueKey('playback'),
            excluding: showLoading,
            child: IgnorePointer(
              ignoring: showLoading,
              child: _buildDirectStreamLayout(isPortrait),
            ),
          ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !showLoading,
            child: AnimatedSwitcher(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 300),
              child: showLoading ? _buildLoadingState() : null,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // No tooltips anywhere in the player. Every Tooltip builds an OverlayPortal,
    // and OverlayPortal semantics corrupt the accessibility tree when nearby
    // siblings change (snackbar hiding, mini-player handoff) — flutter#189902,
    // fix pending in flutter#190431. In debug that asserted every frame, which
    // blocked disposal of popped player screens. With visibility off, Tooltip
    // returns its child directly and no OverlayPortal is created.
    final screenSize = MediaQuery.sizeOf(context);
    final isPip = _isPipMode ||
        (Platform.isAndroid && screenSize.width < 500 && screenSize.height < 400);
    return TooltipVisibility(
      visible: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          _buildScreen(context, isPip: isPip),
          _buildParentalGuide(context, isPip: isPip),
        ],
      ),
    );
  }

  Widget _buildParentalGuide(BuildContext context, {required bool isPip}) {
    if (widget.isLive ||
        _isDirectStream ||
        widget.mediaId <= 0 ||
        _reclaimedPlayback ||
        !ref.watch(parentalGuideEnabledProvider)) {
      return const SizedBox.shrink();
    }
    final selected = ref.watch(selectedMediaProvider);
    final media = selected?.id == widget.mediaId &&
            (widget.mediaType == null || selected?.mediaType == widget.mediaType)
        ? selected
        : null;
    final type = widget.mediaType ?? media?.mediaType;
    if (type == null || !const {'movie', 'tv', 'anime'}.contains(type)) {
      return const SizedBox.shrink();
    }
    final warnings = ref.watch(parentalGuideProvider((
          id: widget.mediaId,
          type: type,
          title: type == 'anime' ? media?.title ?? media?.name : null,
          year: type == 'anime'
              ? (media?.releaseDate ?? media?.firstAirDate)?.split('-').first
              : null,
          animeFormat: type == 'anime' ? media?.animeFormat : null,
        )))
        .value;
    final animate = ref.watch(animationsEnabledProvider) &&
        !MediaQuery.disableAnimationsOf(context);
    final (sidePadding, topPadding) = switch (MediaQuery.sizeOf(context).width) {
      >= 1440 => (28.0, 24.0),
      >= 1024 => (24.0, 20.0),
      _ => (20.0, 16.0),
    };
    return IgnorePointer(
      child: SafeArea(
        bottom: false,
        child: AnimatedPadding(
          duration: animate ? const Duration(milliseconds: 180) : Duration.zero,
          padding: EdgeInsetsDirectional.only(
            start: sidePadding,
            end: sidePadding,
            top: _arePlayerControlsVisible ? 80 : topPadding,
          ),
          child: Align(
            alignment: AlignmentDirectional.topStart,
            child: StreamBuilder<bool>(
              stream: _player.stream.playing,
              initialData: _player.state.playing,
              builder: (context, playback) => ParentalGuideOverlay(
                key: ValueKey((
                  type,
                  widget.mediaId,
                  widget.season,
                  _currentEpisode,
                )),
                warnings: warnings ?? const [],
                playing: playback.data == true,
                canShow: !isPip && !_showPlaybackLoading && _error == null,
                animate: animate,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildScreen(BuildContext context, {required bool isPip}) {
    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;

    if (isPip) {
      return ScaffoldMessenger(
        key: _messengerKey,
        child: Scaffold(
          backgroundColor: Colors.black,
          body: _buildDirectStreamLayout(isPortrait, isPipMode: true),
        ),
      );
    }

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        debugPrint('🔵 [POP_SCOPE] onPopInvokedWithResult — didPop=$didPop, mounted=$mounted');
        if (!didPop) {
          // TV remote Back first hides the on-screen controls, like other
          // TV players (the on-screen back arrow exits straight away).
          if (_controlsKey.currentState?.hideControlsForBack() == true) return;
          _handleBackNavigation();
        }
      },
      child: GestureDetector(
        child: Focus(
          focusNode: _focusNode,
          onKeyEvent: _handleKeyEvent,
          // Player-local messenger: snackbars shown here never touch the
          // app-root messenger (which also drives the home Scaffold), and a
          // PlayerScreen that lingers after pop can't poison later snackbars.
          child: ScaffoldMessenger(
            key: _messengerKey,
            child: Scaffold(
              // See-through over the Windows HDR video window / Linux HDR subsurface.
              backgroundColor: _useDesktopHdrSurface ? Colors.transparent : Colors.black,
              extendBodyBehindAppBar: false,
              appBar: null,
              body: _buildPlayerBody(isPortrait),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildServerFloatingButton() {
    return Material(
      color: Colors.black54,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        onTap: () {
          _setFullscreenTopBarVisibility(false);
          _showServerOverlayPanel();
        },
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: const [
              Icon(Icons.dns, color: Colors.white, size: 20),
              SizedBox(width: 6),
              Text('Server', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDirectStreamLayout(bool isPortrait, {bool isPipMode = false}) {
    return Column(
      children: [
        Expanded(
          child: SizedBox.expand(
            child: Stack(
              children: [
                _useNativePlayer && _nativeUrl != null
                    ? _buildNativePlayer(isPipMode: isPipMode)
                    : _buildVideoPlayer(isPipMode: isPipMode),

                // Skip Intro button
                if (_isInIntroSegment && !isPipMode)
                  Positioned(
                    right: 24,
                    bottom: 80,
                    child: AnimatedOpacity(
                      opacity: 1.0,
                      duration: const Duration(milliseconds: 300),
                      child: SkipIntroButton(
                        onTap: _skipIntro,
                      ),

                  ),
                  ),
                // Skip Outro button
                if (_isInOutroSegment && !isPipMode)
                  Positioned(
                    right: 24,
                    bottom: 80,
                    child: AnimatedOpacity(
                      opacity: 1.0,
                      duration: const Duration(milliseconds: 300),
                      child: _PlayerHoverScale(
                        child: Material(
                          color: Colors.transparent,
                          child: FocusableInkWell(
                          requestFocusOnMount: AppPlatform.isTv,
                          onTap: _skipOutro,
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.95),
                              borderRadius: BorderRadius.circular(4),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.3),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ],
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.skip_next_rounded, color: Colors.black87, size: 22),
                                SizedBox(width: 8),
                                Text(
                                  'Skip Outro',
                                  style: TextStyle(
                                    color: Colors.black87,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.5,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildNativePlayer({bool isPipMode = false}) {
    final media = ref.read(selectedMediaProvider);
    String? subtitle = (media?.mediaType == 'tv' || media?.mediaType == 'anime') ? 'S${widget.season} E$_currentEpisode' : null;
    
    if ((media?.mediaType == 'tv' || media?.mediaType == 'anime') && _currentSeasonData != null) {
      try {
        final episode = _currentSeasonData!.episodes.firstWhere((e) => e.episodeNumber == _currentEpisode);
        if (episode.episodeName != null && episode.episodeName!.isNotEmpty && !episode.episodeName!.startsWith('Episode')) {
          subtitle = '$subtitle - ${episode.episodeName}';
        }
      } catch (e) {}
    }
    
    return const SizedBox.shrink();
  }

  // ignore: unused_element
  Widget _buildFullscreenFloatingTopBar() {
    final appTheme = Theme.of(context);
    final watchPartySession = _watchPartySession;
    final titleStyle =
        appTheme.textTheme.titleMedium?.copyWith(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ) ??
        TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        );
    final subtitleStyle =
        appTheme.textTheme.bodySmall?.copyWith(
          color: Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.w400,
        ) ??
        TextStyle(
          color: Colors.white70,
          fontSize: 12,
          fontWeight: FontWeight.w400,
        );

    return ValueListenableBuilder<bool>(
      valueListenable: _fullscreenTopBarVisibleNotifier,
      builder: (context, showInPlayer, _) {
        return IgnorePointer(
          ignoring: !showInPlayer,
          child: AnimatedOpacity(
            opacity: showInPlayer ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(left: 12, top: 6, right: 12),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IconButton(
                      onPressed: () {
                        _exitPlayerFromTopBar();
                      },
                      padding: EdgeInsets.zero,
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(
                        minWidth: 28,
                        minHeight: 28,
                      ),
                      icon: const Icon(
                        Icons.chevron_left,
                        color: Colors.white,
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                              Row(
                                children: [
                                  if (widget.isLive) ...[
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Colors.red.withValues(alpha: 0.8),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text(
                                        'LIVE',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                          letterSpacing: 0.5,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(
                                    child: Text(
                                      widget.directStreamTitle ??
                                          ref.read(selectedMediaProvider)?.title ??
                                          ref.read(selectedMediaProvider)?.name ??
                                          'Playing',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: titleStyle,
                                    ),
                                  ),
                              if (watchPartySession != null) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Transform.translate(
                                    offset: const Offset(0, 8),
                                    child: Text(
                                      '${watchPartySession.sessionCode} • ${watchPartySession.participantCount}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: titleStyle.copyWith(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w500,
                                        decoration: TextDecoration.none,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _buildFullscreenSubtitle(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: subtitleStyle,
                          ),
                        ],
                      ),
                    ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            _buildServerFloatingButton(),
                            const SizedBox(width: 8),
                            if (ref.read(selectedMediaProvider)?.mediaType == 'tv')
                              IconButton(
                                tooltip: 'Episodes',
                                onPressed: () {
                                  _setFullscreenTopBarVisibility(false);
                                  _showEpisodesBottomSheet();
                                },
                                icon: const Icon(
                                  Icons.list,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),
                            if (watchPartySession != null)
                              IconButton(
                                tooltip: 'Watch Party',
                                onPressed: _showWatchPartyDetailsSheet,
                                icon: const Icon(
                                  Icons.group,
                                  color: Colors.white,
                                  size: 20,
                                ),
                              ),

                             if (_buildQualityOptions().length > 1)
                              _buildTopActionMenuButton<String>(
                                menuId: 'fs-quality-menu',
                                icon: Icon(Icons.hd, color: Colors.white),
                                tooltip: 'Quality',
                                itemBuilder: _buildQualityMenuItems,
                                onSelected: _switchQuality,
                              ),
                            IconButton(
                              tooltip: 'Switch Server',
                              icon: const Icon(
                                Icons.sync,
                                color: Colors.white,
                                size: 20,
                              ),
                              onPressed: _showServerOverlayPanel,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _syncFullscreenTopBarVisibility() {
    final shouldShow = _isInFullscreen && _arePlayerControlsVisible;
    _setFullscreenTopBarVisibility(shouldShow);
  }

  void _setFullscreenTopBarVisibility(bool shouldShow) {
    if (_fullscreenTopBarVisibleNotifier.value != shouldShow) {
      _fullscreenTopBarVisibleNotifier.value = shouldShow;
    }
    if (shouldShow) {
      _showFullscreenTopBarOverlayEntry();
    } else {
      _removeFullscreenTopBarOverlayEntry();
    }
  }

  void _exitPlayerFromTopBar() {
    debugPrint('🟣 [TOPBAR_EXIT] CALLED — _isInFullscreen=$_isInFullscreen, mounted=$mounted');
    final isFullscreen = _isInFullscreen;
    if (isFullscreen) {
      Future.delayed(const Duration(milliseconds: 220), () {
        if (!mounted) return;
        _forceExitPlayer();
      });
      return;
    }
    _forceExitPlayer();
  }

  void _showFullscreenTopBarOverlayEntry() {
    // Disabled old overlay to prevent duplication
  }

  void _removeFullscreenTopBarOverlayEntry() {
    try {
      _fullscreenTopBarOverlayEntry?.remove();
    } catch (e) {
      appDebugLog('🔴 [DISPOSE] _removeFullscreenTopBarOverlayEntry failed: $e');
    }
    _fullscreenTopBarOverlayEntry = null;
  }

  String _buildFullscreenSubtitle() {
    final media = ref.read(selectedMediaProvider);
    if (media?.mediaType != 'tv' && media?.mediaType != 'anime') {
      return _streamResult?.provider.toUpperCase() ?? '';
    }

    String? episodeName;
    final seasonData = _currentSeasonData;
    if (seasonData != null) {
      for (final episode in seasonData.episodes) {
        if (episode.episodeNumber == _currentEpisode) {
          episodeName = episode.episodeName;
          break;
        }
      }
    }

    final fallback = 'S${widget.season} E$_currentEpisode';
    if (episodeName == null || episodeName.trim().isEmpty || episodeName.startsWith('Episode')) {
      return fallback;
    }
    return '$fallback - $episodeName';
  }

  // ignore: unused_element
  Widget _buildPortraitBottomControls() {
    return Container(
      color: const Color(0xCC000000),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: SafeArea(
        top: false,
        child: StreamBuilder<Duration>(
          stream: _player.stream.position,
          initialData: _player.state.position,
          builder: (context, posSnap) {
            final position = posSnap.data ?? Duration.zero;
            final duration = _player.state.duration;
            final durationMs = duration.inMilliseconds;
            final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
            final sliderValue = durationMs > 0
                ? position.inMilliseconds.clamp(0, durationMs).toDouble()
                : 0.0;
            final isMuted = _player.state.volume <= 0.01;

            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (!widget.isLive) ...[
                  Row(
                    children: [
                      Text(
                        _formatDuration(position),
                        style: TextStyle(fontSize: 11, color: Colors.white),
                      ),
                      const Spacer(),
                      Text(
                        _formatDuration(duration),
                        style: TextStyle(fontSize: 11, color: Colors.white),
                      ),
                    ],
                  ),
                  Slider(
                    value: sliderValue,
                    min: 0,
                    max: maxMs,
                    activeColor: NivioTheme.accentColorOf(context),
                    inactiveColor: Colors.white30,
                    onChanged: durationMs > 0 ? (_) {} : null,
                    onChangeEnd: durationMs > 0
                        ? (newValue) {
                            _player.seek(
                              Duration(milliseconds: newValue.round()),
                            );
                          }
                        : null,
                  ),
                ],
                Row(
                  children: [
                    IconButton(
                      onPressed: () =>
                          _setPlaybackVolume(isMuted ? 100.0 : 0.0),
                      icon: Icon(
                        isMuted ? Icons.volume_off : Icons.volume_up,
                        color: Colors.white,
                      ),
                    ),
                    const Spacer(),
                    if (ref.read(selectedMediaProvider)?.mediaType == 'tv')
                      IconButton(
                        onPressed: _showEpisodesBottomSheet,
                        icon: Icon(Icons.list, color: Colors.white),
                      ),
                    if (_buildQualityOptions().length > 1)
                      PopupMenuButton<String>(
                        icon: Icon(Icons.aspect_ratio, color: Colors.white),
                        tooltip: 'Display',
                        color: NivioTheme.sheetColorOf(context, fallback: const Color(0xFF1F1F1F)),
                        onSelected: _switchDisplayMode,
                        itemBuilder: (context) => _buildDisplayMenuItems(),
                      ),
                    IconButton(
                      onPressed: () {
                        setState(() {
                          _isInFullscreen = !_isInFullscreen;
                        });
                        if (_isInFullscreen) {
                          _setPlayerOrientations([
                            DeviceOrientation.landscapeLeft,
                            DeviceOrientation.landscapeRight,
                          ]);
                          SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
                        } else {
                          _setPlayerOrientations(DeviceOrientation.values);
                          SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
                        }
                      },
                      icon: Icon(
                        _isInFullscreen
                            ? Icons.fullscreen_exit
                            : Icons.fullscreen,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ── OverlayEntry management ─────────────────────────────────────
  void _showOverlayEntry() {
    _removeOverlayEntry();
    _nextEpOverlayEntry = OverlayEntry(
      builder: (_) => _NextEpisodeOverlayWidget(
        notifier: _nextEpNotifier,
        episode: _currentEpisode,
        season: widget.season,
        seasonData: _currentSeasonData,
        fillerData: _fillerData,
        autoSkipFiller: ref.read(autoSkipFillerProvider) && _isAnimeMedia(ref.read(selectedMediaProvider)),
        // Binge Mode: only offered while streaming a torrent.
        isTorrent: _currentProvider == 'Nivio Torrents',
        bingeMode: _bingeMode,
        bingeGroup: _bingeGroup,
        onToggleBinge: () => _toggleBingeMode(),
        onPlay: () {
          _nextEpisodeTimer?.cancel();
          _playNextEpisode();
        },
        onDismiss: () {
          _nextEpisodeTimer?.cancel();
          _showNextEpisodeButton = false;
          _nextEpisodeDismissed = true;
          _nextEpNotifier.value = _NextEpState(show: false, countdown: null);
          _removeOverlayEntry();
        },
      ),
    );
    Overlay.of(context, rootOverlay: true).insert(_nextEpOverlayEntry!);
  }

  void _removeOverlayEntry() {
    try {
      _nextEpOverlayEntry?.remove();
    } catch (e) {
      appDebugLog('🔴 [DISPOSE] _removeOverlayEntry failed: $e');
    }
    _nextEpOverlayEntry = null;
  }

  void _removeTrackingPromptOverlay() {
    try {
      _trackingPromptOverlayEntry?.remove();
    } catch (e) {
      appDebugLog('🔴 [DISPOSE] _removeTrackingPromptOverlay failed: $e');
    }
    _trackingPromptOverlayEntry = null;
  }

  Future<void> _checkAndPromptTrackingIfNeeded() async {
    if (_trackingPromptDismissed) return;
    if (!mounted) return;

    final media = ref.read(selectedMediaProvider);
    if (!_isAnimeMedia(media) || media == null) return;

    // Check if user set untracked behavior to 'prompt'
    final behavior = ref.read(untrackedAnimeBehaviorProvider);
    if (behavior != UntrackedAnimeBehavior.prompt) return;

    // Check if any tracking account is connected
    if (!AnimeTrackingCoordinator.instance.hasAnyAccountConnected) return;

    // Check if already in user's Nivio watchlist
    final watchlistService = ref.read(watchlistServiceProvider);
    final isAlreadyTracked = watchlistService.isInWatchlist(widget.mediaId);
    if (isAlreadyTracked) return;

    _showTrackingPromptOverlay(media);
  }

  void _showTrackingPromptOverlay(SearchResult media) {
    if (!mounted || _trackingPromptDismissed || _trackingPromptOverlayEntry != null) return;

    _trackingPromptOverlayEntry = OverlayEntry(
      builder: (ctx) => _AnimeTrackingPromptOverlay(
        mediaTitle: media.title ?? media.name ?? 'Anime',
        currentEpisode: _currentEpisode,
        onTrack: () async {
          _removeTrackingPromptOverlay();
          _trackingPromptDismissed = true;

          final watchlistService = ref.read(watchlistServiceProvider);
          final watchItem = WatchlistItem(
            id: widget.mediaId,
            title: media.title ?? media.name ?? 'Unknown',
            posterPath: media.posterPath ?? media.backdropPath,
            mediaType: 'anime',
            addedAt: DateTime.now(),
            voteAverage: media.voteAverage,
            releaseDate: media.releaseDate ?? media.firstAirDate,
            overview: media.overview,
            watchStatus: WatchStatus.watching,
            currentEpisode: _currentEpisode,
            anilistId: media.id,
            malId: media.malId ?? _resolvedMalId,
          );

          await watchlistService.addToWatchlist(watchItem, status: WatchStatus.watching);
          ref.read(watchlistRefreshProvider.notifier).refresh();

          unawaited(
            AnimeTrackingCoordinator.instance.syncWatchStatus(
              anilistId: media.id,
              malId: media.malId ?? _resolvedMalId,
              status: WatchStatus.watching,
              episode: _currentEpisode,
            ),
          );

          if (mounted) {
            _messenger.showSnackBar(
              SnackBar(
                content: Text('Added "${media.title ?? media.name}" to Watching!'),
                backgroundColor: NivioTheme.accentColorOf(context),
                duration: const Duration(seconds: 3),
              ),
            );
          }
        },
        onDismiss: () {
          _removeTrackingPromptOverlay();
          _trackingPromptDismissed = true;
        },
      ),
    );

    Overlay.of(context, rootOverlay: true).insert(_trackingPromptOverlayEntry!);
  }

  // ── Loading state ───────────────────────────────────────────────
  Widget _buildLoadingState() {
    final stage = _playbackStartup?.stage ?? PlaybackStartupStage.building;
    final message = stage == PlaybackStartupStage.opening ||
            stage == PlaybackStartupStage.buffering
        ? stage.message
        : _loadingMessage ?? stage.message;
    final torrent = _cachedTorrentService;
    final showTorrentStats = torrent != null &&
        torrent.hasActive &&
        (_openingTorrent || torrent.activeTorrentId != _previousTorrentId);
    return OpeningOverlay(
      media: ref.read(selectedMediaProvider),
      onClose: _handleBackNavigation,
      action: _autoplayInterrupt == null || showTorrentStats
          ? null
          : OpeningAction(
              label: _autoplayPickerLabel,
              onPressed: _openPickerInsteadOfAutoplay,
            ),
      message: _retryCount > 0
          ? '$message · Retry $_retryCount/$_maxRetries'
          : message,
      details: showTorrentStats
          ? TorrentStatsOverlay(
              key: ValueKey(torrent.activeTorrentId),
              service: torrent,
            )
          : null,
    );
  }

  // ── Error state ─────────────────────────────────────────────────
  Widget _buildErrorState() {
    return Container(
      color: Colors.black,
      width: double.infinity,
      height: double.infinity,
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: NivioTheme.accentColorOf(context).withValues(alpha: 0.1),
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.error_outline,
              color: NivioTheme.accentColorOf(context),
              size: 64,
            ),
          ),
          const SizedBox(height: 32),
          const Text(
            'Stream unavailable',
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Colors.white70, height: 1.5),
          ),
          const SizedBox(height: 40),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            alignment: WrapAlignment.center,
            children: [
              if (!_usesStreamPicker && _currentProviderIndex < _maxProviders - 1)
                ElevatedButton.icon(
                  onPressed: () {
                    _disposePlayer();
                    setState(() {
                      _error = null;
                      _isLoading = true;
                      _currentProviderIndex++;
                      _retryCount = 0;
                      _streamResult = null;
                    });
                    _initializePlayer();
                  },
                  icon: Icon(Icons.swap_horiz, size: 20),
                  label: const Text('SWITCH SERVER'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                  ),
                ),
              ElevatedButton.icon(
                onPressed: () {
                  _disposePlayer();
                  setState(() {
                    _retryCount = 0;
                    _currentProviderIndex = 0;
                    _streamResult = null;
                    _runningFetchers = null;
                  });
                  _initializePlayer(allowAuto: !_usesStreamPicker);
                },
                icon: Icon(Icons.refresh, size: 20),
                label: Text(_usesStreamPicker ? 'CHOOSE STREAM' : 'RETRY'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: NivioTheme.accentColorOf(context),
                  foregroundColor: Theme.of(context).colorScheme.onPrimary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: _handleBackNavigation,
                icon: Icon(Icons.arrow_back, size: 20),
                label: const Text('GO BACK'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white54, width: 1.5),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 32,
                    vertical: 16,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }


  // ── BetterPlayer widget ─────────────────────────────────────────
  Future<void> _preloadAvailableAudios(StreamResult currentResult, SearchResult media) async {
    if (currentResult.availableAudios.isEmpty) return;
    
    final streamingService = ref.read(streamingServiceProvider);
    currentResult.preloadedSources ??= {};
    
    final settingsQuality = ref.read(videoQualityProvider);
    final manualQuality = ref.read(selectedQualityProvider);
    final preferredQuality = manualQuality ?? (settingsQuality == 'auto' ? null : settingsQuality);

    for (final audio in currentResult.availableAudios) {
      if (audio.toLowerCase() == currentResult.selectedAudio.toLowerCase()) {
         continue;
      }
      
      if (!mounted || _currentProvider != currentResult.provider) break;
      
      try {
        final preloadedResult = await streamingService.fetchStreamUrl(
          media: media,
          season: widget.season,
          episode: _currentEpisode,
          preferredQuality: preferredQuality,
          providerIndex: _currentProviderIndex,
          subDubPreference: ref.read(languagePreferencesProvider).animePreferredAudio,
          preferredAudio: audio,
          onStatusUpdate: null,
        );
        
        if (preloadedResult != null && preloadedResult.url.isNotEmpty && mounted) {
           currentResult.preloadedSources![audio] = preloadedResult;
           appDebugLog('Preloaded audio: $audio');
        }
      } catch (e) {
        appDebugLog('Failed to preload audio $audio: $e');
      }
    }
  }

  Widget _buildVideoPlayer({bool isPipMode = false}) {
    final bgType = ref.watch(subtitleBackgroundProvider);
    final outlineType = ref.watch(subtitleOutlineProvider);

    Color? backgroundColor;
    if (bgType == 'Semi-Transparent') {
      backgroundColor = const Color(0x88000000);
    } else if (bgType == 'Solid') {
      backgroundColor = Colors.black;
    } else {
      backgroundColor = Colors.transparent;
    }

    List<Shadow>? shadows;
    if (outlineType == 'Outline') {
      shadows = const [
        // Cardinals
        Shadow(offset: Offset(0, -1.5), blurRadius: 1.0, color: Colors.black),
        Shadow(offset: Offset(0, 1.5), blurRadius: 1.0, color: Colors.black),
        Shadow(offset: Offset(-1.5, 0), blurRadius: 1.0, color: Colors.black),
        Shadow(offset: Offset(1.5, 0), blurRadius: 1.0, color: Colors.black),
        // Diagonals
        Shadow(offset: Offset(-1.2, -1.2), blurRadius: 1.0, color: Colors.black),
        Shadow(offset: Offset(1.2, -1.2), blurRadius: 1.0, color: Colors.black),
        Shadow(offset: Offset(1.2, 1.2), blurRadius: 1.0, color: Colors.black),
        Shadow(offset: Offset(-1.2, 1.2), blurRadius: 1.0, color: Colors.black),
      ];
    } else if (outlineType == 'Subtle Shadow') {
      shadows = const [
        Shadow(offset: Offset(2.0, 2.0), blurRadius: 4.0, color: Color(0xD9000000)),
      ];
    } else {
      shadows = null;
    }

    // When _videoDetached is true, the Video widget is removed from the tree
    // to release the native rendering surface before the mini player overlay
    // creates its own Video widget with the same controller. This prevents a
    // native DirectX crash on Windows caused by two Video widgets sharing the
    // same VideoController simultaneously.
    final screenSize = MediaQuery.sizeOf(context);
    final isEffectivePip = isPipMode ||
        (Platform.isAndroid && screenSize.width < 500 && screenSize.height < 400);

    // Ambient mode (Android phones only): a glow fills the letterbox bars.
    // Desktop, TV, PiP, "Fit Screen" and the mini-player handoff keep the
    // plain black bars.
    // True HDR and HDR Toys: an Android SurfaceView with mpv's Vulkan
    // renderer instead of media_kit's texture (which Flutter shows as SDR).
    // Ambient mode can't capture a SurfaceView, so it's off then.
    ref.watch(hdrOutputProvider);
    ref.watch(toneMappingProvider);
    _syncToneMapping();
    final hdrSurface = _useHdrSurface;
    final ambient = Platform.isAndroid &&
        !AppPlatform.isTv &&
        !isEffectivePip &&
        !_videoDetached &&
        !hdrSurface &&
        _selectedDisplayFitKey == 'bestFit' &&
        ref.watch(ambientModeProvider);

    if (Platform.isIOS) {
      unawaited(IosVideoOutput.instance.setHdr(_player, ref.watch(hdrOutputProvider) && _hdrVideo));
    }
    Widget videoWidget = _videoDetached
        ? Container(color: Colors.black)
        : Platform.isIOS
            ? IosVideoSurface(
                player: _player,
                fit: _displayFitOptions[_selectedDisplayFitKey] ?? BoxFit.contain,
              )
        : _useWindowsHdrSurface
            ? WindowsHdrVideoSurface(
                player: _player,
                adapter: _hdrAdapter,
                fit: _displayFitOptions[_selectedDisplayFitKey] ?? BoxFit.contain,
                onFailed: () {
                  appDebugLog('🌈 Windows HDR surface failed; back to normal video output');
                  if (mounted) setState(() => _hdrSurfaceFailed = true);
                },
              )
        : _useLinuxHdrSurface
            ? LinuxHdrVideoSurface(
                player: _player,
                videoController: _videoController,
                peak: _hdrPeak,
                fit: _displayFitOptions[_selectedDisplayFitKey] ?? BoxFit.contain,
                onFailed: () {
                  appDebugLog('🌈 Linux HDR surface failed; back to normal video output');
                  if (mounted) setState(() => _hdrSurfaceFailed = true);
                },
              )
        : hdrSurface
            ? HdrVideoSurface(
                player: _player,
                videoController: _videoController,
                backend: (ref.watch(hdrSurfaceBackendProvider) == 'mediacodecEmbed' &&
                          (_toneMappingProps?['glsl-shaders'] ?? '').isEmpty)
                    ? HdrSurfaceBackend.mediacodecEmbed
                    : HdrSurfaceBackend.vulkan,
                settings: _trueHdr
                    ? HdrOutputSettings.passthrough
                    : HdrOutputSettings.toneMapped(_toneMappingProps ?? const {}),
                fit: _displayFitOptions[_selectedDisplayFitKey] ?? BoxFit.contain,
                onFailed: () {
                  appDebugLog('🌈 HDR surface failed; back to normal video output');
                  if (mounted) setState(() => _hdrSurfaceFailed = true);
                },
              )
            : Video(
            controller: _videoController,
            controls: NoVideoControls,
            fit: _displayFitOptions[_selectedDisplayFitKey] ?? BoxFit.cover,
            // Transparent so the ambient glow shows through the bars.
            fill: ambient ? Colors.transparent : Colors.black,
            subtitleViewConfiguration: const SubtitleViewConfiguration(
              visible: false,
            ),
          );
    if (ambient) {
      videoWidget = VideoAmbientBackground(
        player: _player,
        captureKey: _ambientCaptureKey,
        blurStrength: ref.watch(ambientBlurProvider),
        edgeFade: ref.watch(ambientStyleProvider) == 'fade',
        child: RepaintBoundary(key: _ambientCaptureKey, child: videoWidget),
      );
    }

    if (isEffectivePip) {
      final baseFontSize = ref.watch(subtitleFontSizeProvider) * 1.1;
      final pipFontSize = (baseFontSize * 0.45).clamp(8.0, 11.5);
      return RepaintBoundary(
        child: Stack(
          children: [
            videoWidget,
            Positioned(
              left: 8,
              right: 8,
              bottom: 4,
              child: IgnorePointer(
                child: StreamBuilder<List<String>>(
                  stream: _player.stream.subtitle,
                  initialData: const [],
                  builder: (context, snapshot) {
                    final subtitleLines = snapshot.data ?? const [];
                    if (subtitleLines.isEmpty) return const SizedBox.shrink();

                    final cleanedLines = subtitleLines.map((line) {
                      return line.trim().replaceAll('\r', '').replaceAll('\u0000', '');
                    }).where((line) => line.isNotEmpty).toList();

                    if (cleanedLines.isEmpty) return const SizedBox.shrink();

                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: cleanedLines.map((line) {
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 1.0),
                          child: Text(
                            line,
                            textAlign: TextAlign.center,
                            style: getSubtitleTextStyle(
                              fontFamily: ref.watch(subtitleFontFamilyProvider),
                              fontSize: pipFontSize,
                              color: Colors.white,
                              backgroundColor: backgroundColor,
                              shadows: shadows,
                            ),
                          ),
                        );
                      }).toList(),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      );
    }

    final media = ref.read(selectedMediaProvider);
    String title = 'Playing';
    String? subtitle;
    
    if (media != null && (media.mediaType == 'tv' || media.mediaType == 'anime')) {
      String? episodeName;
      if (_currentSeasonData != null) {
        for (final episode in _currentSeasonData!.episodes) {
          if (episode.episodeNumber == _currentEpisode) {
            episodeName = episode.episodeName;
            break;
          }
        }
      }
      final fallback = 'S${widget.season} E$_currentEpisode';
      if (episodeName == null || episodeName.trim().isEmpty || episodeName.startsWith('Episode')) {
        title = fallback;
      } else {
        title = '$fallback - $episodeName';
      }
      subtitle = null;
    } else {
      title = media?.title ?? media?.name ?? 'Playing';
      subtitle = null;
    }

    return RepaintBoundary(
      child: Stack(
        children: [
          videoWidget,
          Positioned(
            left: 24,
            right: 24,
            bottom: 20,
            child: IgnorePointer(
              child: StreamBuilder<List<String>>(
                stream: _player.stream.subtitle,
                initialData: const [],
                builder: (context, snapshot) {
                  final subtitleLines = snapshot.data ?? const [];
                  if (subtitleLines.isEmpty) return const SizedBox.shrink();

                  final cleanedLines = subtitleLines.map((line) {
                    return line.trim().replaceAll('\r', '').replaceAll('\u0000', '');
                  }).where((line) => line.isNotEmpty).toList();

                  if (cleanedLines.isEmpty) return const SizedBox.shrink();

                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: cleanedLines.map((line) {
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8.0, vertical: 2.0),
                        child: Text(
                          line,
                          textAlign: TextAlign.center,
                          style: getSubtitleTextStyle(
                            fontFamily: ref.watch(subtitleFontFamilyProvider),
                            fontSize: ref.watch(subtitleFontSizeProvider) * 1.1,
                            color: Colors.white,
                            backgroundColor: backgroundColor,
                            shadows: shadows,
                          ),
                        ),
                      );
                    }).toList(),
                  );
                },
              ),
            ),
          ),
          if (_showStatsOverlay)
            PlayerStatsOverlay(
              player: _player,
              doviProfile: _doviProfile,
              isHdr: _hdrVideo,
              // iOS: the display layer shows HDR itself on an HDR screen.
              isHdrOutput: Platform.isIOS
                  ? _hdrDisplay && _hdrVideo && ref.watch(hdrOutputProvider)
                  : _trueHdr && _hdrSurfaceActive,
              screen: Platform.isIOS
                  ? (_hdrDisplay
                      ? 'HDR${_hdrPeak != null ? ' (up to ${_hdrPeak!.round()} nits)' : ''}'
                      : 'SDR (HDR video is tone-mapped by iOS)')
                  : null,
              toneMappingMode: ref.watch(toneMappingProvider),
              onClose: () => setState(() => _showStatsOverlay = false),
            ),
          if (!_showPlaybackLoading) CustomPlayerControls(
            key: AppPlatform.isTv ? _controlsKey : null,
            controller: _player,
            title: title,
            subtitle: subtitle,
            providerName: _currentProvider,
            isLive: widget.isLive,
            skipSegments: _activeSkipTimes,
            seekPreview: _seekPreview,
            onBack: _handleBackNavigation,
            onServerChange: () {
              _showServerOverlayPanel();
            },
            onSettings: () {
              _showSettingsOverlayPanel();
            },
            onEpisodes: ((media?.mediaType == 'tv' || media?.mediaType == 'anime')) ? () {
              _showEpisodesBottomSheet();
            } : null,
            onPreviousEpisode: _isEpisodic(media) && _currentEpisode > 1
                ? () => _playEpisode(_currentEpisode - 1)
                : null,
            onNextEpisode: _isEpisodic(media) && _hasNextEpisodeInSeason ? _playNextEpisode : null,
            onFitChanged: (fit) {
              final key = fit == BoxFit.cover ? 'fitScreen' : 'bestFit';
              _switchDisplayMode(key);
            },
            onPlayerVisibilityChanged: (visible) {
              setState(() {
                _arePlayerControlsVisible = visible;
              });
              _syncFullscreenTopBarVisibility();
            },
          ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────
// Redesigned Episode Picker with thumbnails and search
// ─────────────────────────────────────────────────────────────────
class _EpisodePickerSheet extends ConsumerStatefulWidget {
  final int mediaId;
  final int currentSeason;
  final int currentEpisode;
  final String? mediaType;
  final String? watchPartyCode;
  final WatchPartyRole? watchPartyRole;
  final int providerIndex;
  final AnimeFillerData? fillerData;
  final void Function(int) onEpisodeSelected;

  const _EpisodePickerSheet({
    required this.mediaId,
    required this.currentSeason,
    required this.currentEpisode,
    required this.onEpisodeSelected,
    this.mediaType,
    this.watchPartyCode,
    this.watchPartyRole,
    this.providerIndex = 0,
    this.fillerData,
  });

  @override
  ConsumerState<_EpisodePickerSheet> createState() =>
      _EpisodePickerSheetState();
}

class _EpisodePickerSheetState extends ConsumerState<_EpisodePickerSheet> {
  String _searchQuery = '';
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<EpisodeData> _filterEpisodes(List<EpisodeData> episodes) {
    if (_searchQuery.isEmpty) return episodes;
    final query = _searchQuery.toLowerCase();
    return episodes.where((ep) {
      final name = ep.episodeName?.toLowerCase() ?? '';
      final num = ep.episodeNumber.toString();
      final overview = ep.overview?.toLowerCase() ?? '';
      return name.contains(query) ||
          num.contains(query) ||
          overview.contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.75,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      expand: false,
      builder: (context, scrollController) {
        final seasonDataAsync = ref.watch(
          seasonDataProvider((
            showId: widget.mediaId,
            seasonNumber: widget.currentSeason,
          )),
        );

        return Container(
          decoration: BoxDecoration(
            color: NivioTheme.sheetColorOf(
              context,
              fallback: const Color(0xFF141414),
            ),
            borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
          ),
          child: seasonDataAsync.when(
            data: (seasonData) {
              final filtered = _filterEpisodes(seasonData.episodes);
              return Column(
                children: [
                  // Handle
                  Center(
                    child: Container(
                      width: 40,
                      height: 4,
                      margin: const EdgeInsets.only(top: 12, bottom: 16),
                      decoration: BoxDecoration(
                        color: Colors.grey[600],
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  // Header
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Season ${widget.currentSeason}',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                            Text(
                              '${seasonData.episodes.length} Episodes',
                              style: TextStyle(
                                fontSize: 13,
                                color: Colors.grey[400],
                              ),
                            ),
                          ],
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(context),
                          icon: Icon(Icons.close, color: Colors.white70),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Search
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: TextField(
                      controller: _searchController,
                      onChanged: (val) => setState(() => _searchQuery = val),
                      style: TextStyle(color: Colors.white, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: 'Search episodes...',
                        hintStyle: TextStyle(color: Colors.grey[500]),
                        prefixIcon: Icon(
                          Icons.search,
                          color: Colors.grey[500],
                          size: 20,
                        ),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: Icon(
                                  Icons.clear,
                                  color: Colors.grey[500],
                                  size: 18,
                                ),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: const Color(0xFF2A2A2A),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  // Episode list
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.search_off,
                                  color: Colors.grey[600],
                                  size: 48,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No episodes match "$_searchQuery"',
                                  style: TextStyle(
                                    color: Colors.grey[400],
                                    fontSize: 14,
                                  ),
                                ),
                              ],
                            ),
                          )
                        : ListView.builder(
                            controller: scrollController,
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            itemCount: filtered.length,
                            itemBuilder: (context, index) {
                              final episode = filtered[index];
                              final isCurrent =
                                  episode.episodeNumber ==
                                  widget.currentEpisode;
                              final stillUrl = episode.stillPath ?? '';

                              return FocusableTap(
                                onTap: () {
                                  Navigator.pop(context);
                                  if (!isCurrent) {
                                    widget.onEpisodeSelected(episode.episodeNumber);
                                  }
                                },
                                child: Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? NivioTheme.accentColorOf(
                                            context,
                                          ).withValues(alpha: 0.15)
                                        : const Color(0xFF1E1E1E),
                                    borderRadius: BorderRadius.circular(10),
                                    border: isCurrent
                                        ? Border.all(
                                            color: NivioTheme.accentColorOf(
                                              context,
                                            ),
                                            width: 1.5,
                                          )
                                        : null,
                                  ),
                                  child: Row(
                                    children: [
                                      // Thumbnail
                                      ClipRRect(
                                        borderRadius:
                                            const BorderRadius.horizontal(
                                              left: Radius.circular(10),
                                            ),
                                        child: SizedBox(
                                          width: 140,
                                          height: 80,
                                          child: stillUrl.isNotEmpty
                                              ? Stack(
                                                  fit: StackFit.expand,
                                                  children: [
                                                    ArtworkImage(
                                                      imageUrl: stillUrl,
                                                      kind: ArtworkKind.still,
                                                      fit: BoxFit.cover,
                                                      placeholder:
                                                          (context, url) =>
                                                              Container(
                                                                color: Colors
                                                                    .grey[900],
                                                              ),
                                                      errorWidget:
                                                          (
                                                            context,
                                                            url,
                                                            error,
                                                          ) => Container(
                                                            color: Colors
                                                                .grey[900],
                                                            child: Icon(
                                                              Icons.movie,
                                                              color: Colors
                                                                  .white24,
                                                              size: 28,
                                                            ),
                                                          ),
                                                    ),
                                                    Center(
                                                      child: Container(
                                                        width: 36,
                                                        height: 36,
                                                        decoration:
                                                            BoxDecoration(
                                                              color: Colors
                                                                  .black
                                                                  .withValues(
                                                                    alpha: 0.6,
                                                                  ),
                                                              shape: BoxShape
                                                                  .circle,
                                                            ),
                                                        child: Icon(
                                                          isCurrent
                                                              ? Icons.equalizer
                                                              : Icons
                                                                    .play_arrow,
                                                          color: isCurrent
                                                              ? NivioTheme
                                                                    .netflixRed
                                                              : Colors.white,
                                                          size: 20,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                )
                                              : Container(
                                                  color: Colors.grey[900],
                                                  child: Icon(
                                                    Icons.movie,
                                                    color: Colors.white24,
                                                    size: 28,
                                                  ),
                                                ),
                                        ),
                                      ),
                                      // Info
                                      Expanded(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 12,
                                            vertical: 8,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                children: [
                                                  if (isCurrent)
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 6,
                                                            vertical: 2,
                                                          ),
                                                      margin:
                                                          const EdgeInsets.only(
                                                            right: 6,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: NivioTheme
                                                            .netflixRed,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              3,
                                                            ),
                                                      ),
                                                      child: const Text(
                                                        'NOW',
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Colors.white,
                                                        ),
                                                      ),
                                                    ),
                                                  if (widget.fillerData != null &&
                                                      widget.fillerData!.isFiller(episode.episodeNumber))
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 5,
                                                            vertical: 2,
                                                          ),
                                                      margin:
                                                          const EdgeInsets.only(
                                                            right: 6,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.amber
                                                            .withValues(alpha: 0.2),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              3,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.amber,
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: const Text(
                                                        'FILLER',
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Colors.amber,
                                                        ),
                                                      ),
                                                    )
                                                  else if (widget.fillerData != null &&
                                                      widget.fillerData!.isMixed(episode.episodeNumber))
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 5,
                                                            vertical: 2,
                                                          ),
                                                      margin:
                                                          const EdgeInsets.only(
                                                            right: 6,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color: Colors.lightBlue
                                                            .withValues(alpha: 0.2),
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              3,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors.lightBlue,
                                                          width: 0.8,
                                                        ),
                                                      ),
                                                      child: const Text(
                                                        'MIXED',
                                                        style: TextStyle(
                                                          fontSize: 9,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: Colors.lightBlue,
                                                        ),
                                                      ),
                                                    ),
                                                  Expanded(
                                                    child: Text(
                                                      'E${episode.episodeNumber} - ${episode.episodeName ?? 'Episode ${episode.episodeNumber}'}',
                                                      style: TextStyle(
                                                        fontSize: 14,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: isCurrent
                                                            ? NivioTheme
                                                                  .netflixRed
                                                            : Colors.white,
                                                      ),
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 4),
                                              if (episode.runtime != null)
                                                Text(
                                                  '${episode.runtime} min',
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    color: Colors.grey[500],
                                                  ),
                                                ),
                                              if (episode.overview != null &&
                                                  episode.overview!.isNotEmpty)
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        top: 4,
                                                      ),
                                                  child: Text(
                                                    episode.overview!,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: Colors.grey[500],
                                                      height: 1.3,
                                                    ),
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              );
            },
            loading: () => Center(
              child: CircularProgressIndicator(
                color: NivioTheme.accentColorOf(context),
              ),
            ),
            error: (error, stack) => Center(
              child: Text(
                'Error loading episodes',
                style: TextStyle(color: Colors.white),
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── Helper class for next episode overlay state ──
class _NextEpState {
  final bool show;
  final int? countdown;

  const _NextEpState({required this.show, required this.countdown});
}

// ── Netflix-style loading spinner ──
class _NivioLoadingSpinner extends StatefulWidget {
  @override
  State<_NivioLoadingSpinner> createState() => _NivioLoadingSpinnerState();
}

class _NivioLoadingSpinnerState extends State<_NivioLoadingSpinner>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return CustomPaint(
          painter: _SpinnerPainter(
            _controller.value,
            NivioTheme.accentColorOf(context),
          ),
          size: const Size(56, 56),
        );
      },
    );
  }
}

class _SpinnerPainter extends CustomPainter {
  final double progress;
  final Color accentColor;

  _SpinnerPainter(this.progress, this.accentColor);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 3;

    // Track circle
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawCircle(center, radius, trackPaint);

    // Spinning arc
    final arcPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        startAngle: 0,
        endAngle: math.pi * 2,
        colors: [accentColor.withValues(alpha: 0), accentColor],
        transform: GradientRotation(progress * math.pi * 2),
      ).createShader(Rect.fromCircle(center: center, radius: radius));

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      progress * math.pi * 2,
      math.pi * 1.5,
      false,
      arcPaint,
    );

    // Glowing dot at the leading edge
    final dotAngle = progress * math.pi * 2 + math.pi * 1.5;
    final dotX = center.dx + radius * math.cos(dotAngle);
    final dotY = center.dy + radius * math.sin(dotAngle);
    final dotPaint = Paint()
      ..color = accentColor
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
    canvas.drawCircle(Offset(dotX, dotY), 3, dotPaint);
    canvas.drawCircle(Offset(dotX, dotY), 2, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SpinnerPainter oldDelegate) =>
      oldDelegate.progress != progress;
}

// ── Separate widget for the OverlayEntry (renders above everything) ──
class _NextEpisodeOverlayWidget extends StatelessWidget {
  final ValueNotifier<_NextEpState> notifier;
  final int episode;
  final int season;
  final SeasonData? seasonData;
  final AnimeFillerData? fillerData;
  final bool autoSkipFiller;
  final bool isTorrent;
  final bool bingeMode;
  final String? bingeGroup;
  final VoidCallback onToggleBinge;
  final VoidCallback onPlay;
  final VoidCallback onDismiss;

  const _NextEpisodeOverlayWidget({
    required this.notifier,
    required this.episode,
    required this.season,
    required this.seasonData,
    this.fillerData,
    this.autoSkipFiller = false,
    this.isTorrent = false,
    this.bingeMode = false,
    this.bingeGroup,
    required this.onToggleBinge,
    required this.onPlay,
    required this.onDismiss,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<_NextEpState>(
      valueListenable: notifier,
      builder: (context, state, _) {
        if (!state.show) return const SizedBox.shrink();

        int nextEpNum = episode + 1;
        if (autoSkipFiller && fillerData != null && fillerData!.fillerEpisodes.isNotEmpty) {
          final maxEp = seasonData?.episodes.length ?? 99999;
          while (fillerData!.isFiller(nextEpNum) && nextEpNum <= maxEp) {
            nextEpNum++;
          }
        }

        EpisodeData? nextEpisode;
        if (seasonData != null) {
          nextEpisode = seasonData!.episodes
              .where((e) => e.episodeNumber == nextEpNum)
              .firstOrNull;
        }

        return Positioned(
          right: 16,
          bottom: 80,
          child: SafeArea(
            child: Material(
              color: Colors.transparent,
              child: Container(
                width: 280,
                decoration: BoxDecoration(
                  color: const Color(0xFF181818),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white24, width: 0.5),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.8),
                      blurRadius: 20,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (nextEpisode?.stillPath != null)
                      Builder(
                        builder: (_) {
                          final stillPath = nextEpisode?.stillPath;
                          if (stillPath == null) {
                            return const SizedBox.shrink();
                          }
                          return ClipRRect(
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(12),
                            ),
                            child: ArtworkImage(
                              imageUrl: stillPath,
                              kind: ArtworkKind.still,
                              width: 280,
                              height: 120,
                              fit: BoxFit.cover,
                              errorWidget: (context, url, error) => Container(
                                height: 60,
                                color: Colors.grey[900],
                              ),
                            ),
                          );
                        },
                      ),
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                bingeMode ? 'BINGE · UP NEXT' : 'UP NEXT',
                                style: TextStyle(
                                  color: bingeMode
                                      ? const Color(0xFF4ADE80)
                                      : Colors.grey,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 1.2,
                                ),
                              ),
                              const Spacer(),
                              if (isTorrent)
                                _BingeModeToggleButton(
                                  bingeMode: bingeMode,
                                  onToggle: onToggleBinge,
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            nextEpisode?.episodeName ?? 'Episode $nextEpNum',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          Text(
                            bingeMode
                                ? 'S$season E$nextEpNum · ${(bingeGroup != null && bingeGroup!.isNotEmpty) ? 'Same group ($bingeGroup)' : 'No picker — auto-playing'}'
                                : 'S$season E$nextEpNum${nextEpNum > episode + 1 ? ' (Skipping filler)' : ''}',
                            style: const TextStyle(color: Colors.grey, fontSize: 12),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: onPlay,
                                  icon: Icon(Icons.play_arrow, size: 18),
                                  label: Text(
                                    state.countdown != null
                                        ? 'Play in ${state.countdown}s'
                                        : 'Play Now',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 8,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              IconButton(
                                onPressed: onDismiss,
                                icon: Icon(
                                  Icons.close,
                                  color: Colors.white70,
                                  size: 20,
                                ),
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.white.withValues(
                                    alpha: 0.1,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (state.countdown != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: LinearProgressIndicator(
                                value: (state.countdown ?? 0) / 15,
                                backgroundColor: Colors.white12,
                                valueColor: AlwaysStoppedAnimation<Color>(
                                  NivioTheme.accentColorOf(context),
                                ),
                                minHeight: 3,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _BingeModeToggleButton extends StatefulWidget {
  final bool bingeMode;
  final VoidCallback onToggle;

  const _BingeModeToggleButton({
    required this.bingeMode,
    required this.onToggle,
  });

  @override
  State<_BingeModeToggleButton> createState() => _BingeModeToggleButtonState();
}

class _BingeModeToggleButtonState extends State<_BingeModeToggleButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final active = widget.bingeMode;
    const green = Color(0xFF4ADE80);

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
        onExit: (_) => setState(() => _isHovered = false),
        cursor: SystemMouseCursors.click,
        child: AnimatedScale(
          scale: _isHovered ? 1.04 : 1.0,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onToggle,
              borderRadius: BorderRadius.circular(20),
              splashColor: active
                  ? green.withValues(alpha: 0.25)
                  : Colors.white.withValues(alpha: 0.15),
              highlightColor: active
                  ? green.withValues(alpha: 0.1)
                  : Colors.white.withValues(alpha: 0.08),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: active
                      ? green.withValues(alpha: _isHovered ? 0.28 : 0.20)
                      : Colors.white.withValues(alpha: _isHovered ? 0.14 : 0.07),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: active
                        ? green
                        : Colors.white.withValues(alpha: _isHovered ? 0.40 : 0.22),
                    width: active ? 1.2 : 1.0,
                  ),
                  boxShadow: active
                      ? [
                          BoxShadow(
                            color: green.withValues(alpha: _isHovered ? 0.45 : 0.25),
                            blurRadius: _isHovered ? 12 : 8,
                            offset: const Offset(0, 1),
                          ),
                        ]
                      : (_isHovered
                          ? [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 6,
                                offset: const Offset(0, 2),
                              ),
                            ]
                          : null),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (active) ...[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: green,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: green,
                              blurRadius: 5,
                              spreadRadius: 0.5,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Icon(
                      Icons.all_inclusive_rounded,
                      size: 14,
                      color: active ? green : (_isHovered ? Colors.white : Colors.white70),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      active ? 'Binge ON' : 'Binge Mode',
                      style: TextStyle(
                        color: active ? green : (_isHovered ? Colors.white : Colors.white70),
                        fontSize: 11.5,
                        fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
  }
}

class _DummyState extends State<StatefulWidget> {
  @override Widget build(BuildContext context) => const SizedBox.shrink();
  dynamic get player => null;
  void setSubtitleDelay(int a) {}
  Future<void> play() async {}
  Future<void> pause() async {}
  Future<void> seekTo(dynamic a) async {}
  Future<void> seekRelative(Duration a) async {}
  void togglePlayPause() {}
  void handleSkipIntro() {}
}

class _PlayerHoverScale extends StatefulWidget {
  final Widget child;
  const _PlayerHoverScale({required this.child});

  @override
  State<_PlayerHoverScale> createState() => _PlayerHoverScaleState();
}

class _PlayerHoverScaleState extends State<_PlayerHoverScale> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: AnimatedScale(
        scale: _isHovered ? 1.05 : 1.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

class SkipIntroButton extends StatefulWidget {
  final VoidCallback onTap;
  const SkipIntroButton({super.key, required this.onTap});

  @override
  State<SkipIntroButton> createState() => _SkipIntroButtonState();
}

class _SkipIntroButtonState extends State<SkipIntroButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final accentColor = NivioTheme.accentColorOf(context);
    
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.click,
      child: FocusableTap(
        requestFocusOnMount: AppPlatform.isTv,
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
            horizontal: _isHovered ? 26 : 22, 
            vertical: 12,
          ),
          decoration: BoxDecoration(
            color: _isHovered ? accentColor : Colors.white.withValues(alpha: 0.95),
            borderRadius: BorderRadius.circular(6),
            boxShadow: [
              BoxShadow(
                color: _isHovered ? accentColor.withValues(alpha: 0.4) : Colors.black.withValues(alpha: 0.3),
                blurRadius: _isHovered ? 16 : 8,
                spreadRadius: _isHovered ? 2 : 0,
                offset: Offset(0, _isHovered ? 4 : 2),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.skip_next_rounded,
                color: _isHovered
                    ? Theme.of(context).colorScheme.onPrimary
                    : Colors.black87,
                size: 22,
              ),
              const SizedBox(width: 8),
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 300),
                style: TextStyle(
                  color: _isHovered
                      ? Theme.of(context).colorScheme.onPrimary
                      : Colors.black87,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  letterSpacing: _isHovered ? 1.0 : 0.5,
                ),
                child: const Text('Skip Intro'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AnimeTrackingPromptOverlay extends StatefulWidget {
  final String mediaTitle;
  final int currentEpisode;
  final VoidCallback onTrack;
  final VoidCallback onDismiss;

  const _AnimeTrackingPromptOverlay({
    required this.mediaTitle,
    required this.currentEpisode,
    required this.onTrack,
    required this.onDismiss,
  });

  @override
  State<_AnimeTrackingPromptOverlay> createState() => _AnimeTrackingPromptOverlayState();
}

class _AnimeTrackingPromptOverlayState extends State<_AnimeTrackingPromptOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _animController;
  late Animation<double> _fadeAnim;
  late Animation<Offset> _slideAnim;
  Timer? _autoDismissTimer;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 350),
    );
    _fadeAnim = CurvedAnimation(parent: _animController, curve: Curves.easeOut);
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, -0.4),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _animController, curve: Curves.easeOutCubic));

    _animController.forward();

    // Auto dismiss after 10 seconds if untouched
    _autoDismissTimer = Timer(const Duration(seconds: 10), () {
      if (mounted) {
        _dismissWithAnimation();
      }
    });
  }

  void _dismissWithAnimation() {
    _autoDismissTimer?.cancel();
    _animController.reverse().then((_) {
      if (mounted) {
        widget.onDismiss();
      }
    });
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = NivioTheme.accentColorOf(context);
    return SafeArea(
      child: Align(
        alignment: Alignment.topRight,
        child: Padding(
          padding: const EdgeInsets.only(top: 24.0, right: 24.0),
          child: FadeTransition(
            opacity: _fadeAnim,
            child: SlideTransition(
              position: _slideAnim,
              child: Material(
                color: Colors.transparent,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 400),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xF2181824),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.12), width: 1),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black54,
                        blurRadius: 18,
                        offset: Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: accent.withOpacity(0.15),
                          shape: BoxShape.circle,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: const [
                            AniListLogo(size: 14),
                            SizedBox(width: 4),
                            MalLogo(size: 14),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Track Anime?',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Track "${widget.mediaTitle}" (Ep ${widget.currentEpisode}) as Watching?',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.7),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      ElevatedButton(
                        onPressed: () {
                          _autoDismissTimer?.cancel();
                          widget.onTrack();
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Theme.of(context).colorScheme.onPrimary,
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                        ),
                        child: const Text(
                          'Track',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        onPressed: _dismissWithAnimation,
                        icon: Icon(Icons.close_rounded, size: 18, color: Colors.white.withOpacity(0.6)),
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(4),
                        splashRadius: 16,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}


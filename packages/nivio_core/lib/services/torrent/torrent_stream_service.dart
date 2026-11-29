import 'dart:async';

import 'package:hive_ce/hive.dart';
import 'package:rqbit_ffi/rqbit_ffi.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/debug_log.dart';
import '../../models/search_result.dart';
import '../../providers/settings_providers.dart' show TorrentCacheSettingsNotifier;
import '../download_service.dart';
import '../tmdb_service.dart';
import 'anitomy.dart';
import 'anime_query_builder.dart';
import 'media_ranking.dart';
import 'media_torrent_models.dart';
import 'ranking.dart';
import 'resolver.dart';
import 'sources/nyaa_source.dart';
import 'sources/piratebay_source.dart';
import 'sources/torrent_source.dart';
import 'sources/torrentio_source.dart';
import 'torrent_models.dart';

class TorrentFileSizeException implements Exception {
  const TorrentFileSizeException(this.message);

  final String message;

  @override
  String toString() => message;
}

class TorrentStorageException implements Exception {
  const TorrentStorageException();

  static const message = 'Not enough free space for the torrent playback buffer.';

  @override
  String toString() => message;
}

/// The result of resolving a torrent stream: a localhost URL ready for the
/// player, plus the handles needed for stats and teardown.
class TorrentStreamHandle {
  TorrentStreamHandle({
    required this.url,
    required this.torrentId,
    required this.fileIndex,
    required this.fileName,
    required this.client,
    required this.title,
    this.resolution,
    this.releaseGroup,
    this.fromPack = false,
  });

  final String url;
  final int torrentId;
  final int fileIndex;
  final String fileName;
  final RqbitClient client;
  final String title;
  final int? resolution;
  final String? releaseGroup;
  final bool fromPack;

  Future<TorrentStats> stats() => client.getStats(torrentId);
}

/// A next episode pre-added to rqbit for binge mode.
typedef _BingeEpisode = ({String mediaType, int mediaId, int season, int episode, String? group});

class _PrefetchEntry {
  final _BingeEpisode target;
  final int torrentId;
  final int fileIndex;
  final String title;
  final String fileName;
  final bool fromPack;
  final int? resolution;
  final String? releaseGroup;

  _PrefetchEntry({
    required this.target,
    required this.torrentId,
    required this.fileIndex,
    required this.title,
    required this.fileName,
    required this.fromPack,
    this.resolution,
    this.releaseGroup,
  });
}

/// Orchestrates the torrent streaming pipeline:
/// - Anime: NyaaSource via AnimeQuery and TorrentRanking
/// - Movies & Shows: TorrentioSource via MediaTorrentQuery and MediaRanking
/// build query → search sources → merge/rank → add to rqbit → resolve file →
/// return a seekable localhost stream URL for media_kit.
class TorrentStreamService {
  TorrentStreamService({
    List<TorrentSource>? animeSources,
    List<TorrentSource>? sources,
    List<MediaTorrentSource>? mediaSources,
    AnimeQueryBuilder? queryBuilder,
    TmdbService? tmdbService,
  })  : _animeSources = animeSources ?? sources ?? [NyaaSource()],
        _mediaSources = mediaSources ?? [TorrentioSource(), PirateBaySource()],
        _queryBuilder = queryBuilder ?? AnimeQueryBuilder(),
        _tmdbService = tmdbService;

  final List<TorrentSource> _animeSources;
  final List<MediaTorrentSource> _mediaSources;
  final AnimeQueryBuilder _queryBuilder;
  final TmdbService? _tmdbService;

  List<TorrentSource> get animeSources => _animeSources;
  List<TorrentSource> get sources => _animeSources;
  List<MediaTorrentSource> get mediaSources => _mediaSources;
  AnimeQueryBuilder get queryBuilder => _queryBuilder;
  TmdbService? get tmdbService => _tmdbService;

  int? _activeTorrentId;
  String? _activeReleaseGroup;
  ({String mediaType, int mediaId})? _activeMedia;
  int? _lastStreamedTorrentId;
  // True when _activeTorrentId points at a torrent owned by DownloadService
  // (adopted only so stats can be shown). We must NOT forget/delete it on
  // stopActive — that would kill the user's ongoing download.
  bool _activeIsAdopted = false;
  RqbitClient? _client;
  final _playbackMetadata = <int, AddTorrentResponse>{};
  final _temporaryTorrentIds = <int>{};

  Future<AddTorrentResponse> _resolveMetadata(
    RqbitClient client,
    TorrentResult torrent,
    Duration timeout,
  ) => client.addTorrent(
    torrent.link,
    listOnly: true,
    timeout: timeout,
  ).timeout(timeout);

  Future<AddTorrentResponse> _addPlaybackFile(
    RqbitClient client,
    AddTorrentResponse metadata,
    TorrentFileInfo file,
    SharedPreferences prefs, {
    bool prefetch = false,
  }) async {
    final persist = prefs.getBool('torrent_persist_files') ?? false;
    final cache = TorrentCacheSettingsNotifier.read(prefs);
    try {
      final add = await client.addResolvedTorrent(
        metadata,
        fileIndex: file.index,
        playbackCacheBytes: persist ? null : cache.limitMiB * 1024 * 1024,
        rollingCache: !persist && (prefetch || cache.alwaysRolling),
      );
      final id = add.id;
      if (id != null) {
        _playbackMetadata[id] = metadata;
        if (!persist) _temporaryTorrentIds.add(id);
      }
      return add;
    } on RqbitApiException catch (error) {
      if (error.body.contains(TorrentStorageException.message)) {
        throw const TorrentStorageException();
      }
      rethrow;
    }
  }

  void _warmPlaybackFile(RqbitClient client, int id, TorrentFileInfo file) {
    if (!_temporaryTorrentIds.contains(id)) return;
    unawaited(client.warmStream(id, file.index, file.length).catchError((Object error) {
      _log('Could not prefetch torrent pieces: $error');
    }));
  }

  // Binge prefetch: the next episode pre-added to rqbit (metadata + first
  // pieces) so switching to it is near-instant.
  _PrefetchEntry? _prefetch;
  Object? _prefetching;

  _BingeEpisode _bingeEpisode(SearchResult media, int season, int episode, String? group) => (
    mediaType: media.mediaType,
    mediaId: media.id,
    season: season,
    episode: episode,
    group: group?.trim().toLowerCase(),
  );

  void _log(String m) => appDebugLog('🌀 [TORRENT] $m');

  /// Finds and starts the best torrent for [media] episode [episode], returning
  /// a playable handle, or null if nothing suitable/streamable was found.
  Future<TorrentStreamHandle?> resolveStream({
    required SearchResult media,
    required int episode,
    required int season,
    String resolution = '1080',
    List<String> exclusions = const [],
    int? absoluteEpisode,
    String? preferredGroup,
    bool binge = false,
    void Function(String status)? onStatus,
  }) async {
    final isAnime = media.mediaType == 'anime';

    if (isAnime) {
      final query = await _queryBuilder.build(
        media,
        episode,
        season: season,
        resolution: resolution,
        exclusions: exclusions,
        absoluteEpisode: absoluteEpisode,
      );

      if (binge && (query.season != season || query.absoluteEpisode != absoluteEpisode)) {
        final pack = await nextEpisodeInActiveTorrent(
          media: media,
          episode: episode,
          season: query.season,
          absoluteEpisode: query.absoluteEpisode,
          preferredGroup: preferredGroup,
        );
        if (pack != null) return pack;
      }

      final results = await searchTorrents(query: query, onStatus: onStatus);
      if (results.isEmpty) return null;

      return _startRanked(results, TorrentRanking.best(results, query), query,
          media, episode, preferredGroup, binge, onStatus);
    } else {
      // Movies and TV series
      final isMovie = media.mediaType == 'movie';
      onStatus?.call('Resolving IMDb ID…');

      String? imdbId;
      if (_tmdbService != null) {
        imdbId = await _tmdbService.getImdbId(
          tmdbId: media.id,
          isMovie: isMovie,
        );
      }

      if (imdbId == null || imdbId.isEmpty) {
        _log('=> could not resolve IMDb ID for media TMDB ${media.id}');
        onStatus?.call('IMDb ID not found for torrent lookup');
        return null;
      }

      final query = MediaTorrentQuery(
        imdbId: imdbId,
        tmdbId: media.id,
        title: media.title ?? media.name ?? '',
        isMovie: isMovie,
        season: isMovie ? null : season,
        episode: isMovie ? null : episode,
        resolution: resolution,
      );

      final results = await searchMediaTorrents(query: query, onStatus: onStatus);
      if (results.isEmpty) return null;

      return _startRanked(results, results.first, query, media, episode,
          preferredGroup, binge, onStatus);
    }
  }

  Future<TorrentStreamHandle?> _startRanked(
    List<TorrentResult> ranked,
    TorrentResult? best,
    Object query,
    SearchResult media,
    int episode,
    String? preferredGroup,
    bool binge,
    void Function(String)? onStatus,
  ) async {
    final preferred = _pickByGroup(ranked, preferredGroup);
    if (preferred != null) {
      try {
        final handle = await startTorrent(preferred, query, episode, onStatus,
            media: media, requireEpisodeMatch: binge);
        if (handle != null) return handle;
      } catch (error) {
        if (error is TorrentStorageException) rethrow;
        _log('Preferred release could not start: $error');
      }
    }
    final fallback = preferred != null && preferred == best
        ? ranked.where((item) => item != preferred).firstOrNull
        : best;
    if (fallback == null) {
      onStatus?.call('No suitable release found');
      return null;
    }
    return startTorrent(fallback, query, episode, onStatus,
        media: media, requireEpisodeMatch: binge);
  }

  /// Returns the highest-ranked candidate whose release group matches [group]
  /// (case-insensitive), or null if none match. Candidates are already ranked
  /// best-first, so the first match is the best same-group release.
  TorrentResult? _pickByGroup(List<TorrentResult> ranked, String? group) {
    if (group == null || group.trim().isEmpty) return null;
    final g = group.trim().toLowerCase();
    for (final r in ranked) {
      final rg = r.parsed.releaseGroup?.trim().toLowerCase();
      if (rg != null && rg.isNotEmpty && rg == g) return r;
    }
    return null;
  }

  /// Persists the release group of [chosen] as the binge preference for the
  /// series, so future episodes prefer the same group.
  Future<void> rememberReleaseGroup(SearchResult media, TorrentResult chosen,
      {required String fileName}) async {
    final group = chosen.parsed.releaseGroup ?? Anitomy.parse(fileName).releaseGroup;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('binge_group_${media.mediaType}_${media.id}', group?.trim() ?? '');
    } catch (_) {}
  }

  /// The remembered binge release group for this series, if any.
  Future<String?> recallReleaseGroup(SearchResult media) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final g = prefs.getString('binge_group_${media.mediaType}_${media.id}') ??
          prefs.getString('binge_group_${media.id}');
      return (g != null && g.trim().isNotEmpty) ? g.trim() : null;
    } catch (_) {
      return null;
    }
  }

  /// Season-pack fast path: if the currently-streaming torrent is a multi-file
  /// pack that also contains [episode], reuses its resolved metadata.
  Future<TorrentStreamHandle?> nextEpisodeInActiveTorrent({
    required SearchResult media,
    required int episode,
    int? season,
    int? absoluteEpisode,
    String? preferredGroup,
    bool prepareOnly = false,
  }) async {
    final id = _activeTorrentId;
    final client = _client;
    if (id == null || client == null ||
        _activeMedia != (mediaType: media.mediaType, mediaId: media.id) ||
        (preferredGroup != null && _activeReleaseGroup?.toLowerCase() != preferredGroup.toLowerCase())) return null;
    try {
      final details = await client.getDetails(id);
      if (details.files.length <= 1) return null; // single-file, not a pack
      final file = TorrentFileResolver.resolve(
        details.files,
        episode: episode,
        season: season,
        absoluteEpisode: absoluteEpisode,
        requireEpisodeMatch: true,
      );
      if (file == null) return null;
      var episodeTorrentId = id;
      final metadata = _playbackMetadata[id];
      final prefs = await SharedPreferences.getInstance();
      if (_activeTorrentId != id) return null;
      if (metadata != null && !_activeIsAdopted &&
          (_temporaryTorrentIds.contains(id) || prefs.getBool('torrent_persist_files') != true)) {
        final add = await _addPlaybackFile(client, metadata, file, prefs, prefetch: prepareOnly);
        episodeTorrentId = add.id ?? id;
        if (_activeTorrentId != id) {
          if (episodeTorrentId != id && episodeTorrentId != _activeTorrentId) {
            await _releaseTorrent(episodeTorrentId);
          }
          return null;
        }
      }
      if (prepareOnly) {
        if (episodeTorrentId != id) _warmPlaybackFile(client, episodeTorrentId, file);
      } else {
        final releaseGroup = _activeReleaseGroup;
        await _promoteTorrent(media, episodeTorrentId, releaseGroup);
        await _preparePlayback(client, episodeTorrentId, file.index);
      }
      _log('season-pack fast path: episode $episode -> file[${file.index}] "${file.name}"');
      return TorrentStreamHandle(
        url: client.streamUrl(episodeTorrentId, file.index),
        torrentId: episodeTorrentId,
        fileIndex: file.index,
        fileName: file.name,
        client: client,
        title: details.name?.trim().isNotEmpty == true ? details.name! : file.name,
        releaseGroup: _activeReleaseGroup,
        fromPack: true,
      );
    } on TorrentStorageException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  /// Binge medium-prefetch: while the current episode is still playing, search
  /// for [episode], pick the same-group (or best) release, and pre-add it to
  /// rqbit so its metadata + first pieces are ready. Does NOT touch the active
  /// stream — the swap only happens later in [consumePrefetch].
  Future<void> prefetchEpisode({
    required SearchResult media,
    required int episode,
    required int season,
    String resolution = '1080',
    int? absoluteEpisode,
  }) async {
    final activeId = _activeTorrentId;
    if (activeId == null) return;
    final preferredGroup = await recallReleaseGroup(media);
    final target = _bingeEpisode(media, season, episode, preferredGroup);
    if (_activeTorrentId != activeId || _prefetching != null || _prefetch?.target == target) return;
    final request = Object();
    _prefetching = request;
    int? addedId;
    try {
      // Reuse pack metadata when it already contains the next episode.
      var pack = await nextEpisodeInActiveTorrent(
        media: media,
        episode: episode,
        season: season,
        absoluteEpisode: absoluteEpisode,
        preferredGroup: preferredGroup,
        prepareOnly: true,
      );
      if (pack != null && pack.torrentId != activeId) addedId = pack.torrentId;
      if (_prefetching != request || _activeTorrentId != activeId) return;
      if (pack != null) {
        _cachePack(target, pack);
        return;
      }

      final isAnime = media.mediaType == 'anime';
      TorrentResult? best;
      var fileSeason = season;
      var fileAbsoluteEpisode = absoluteEpisode;
      if (isAnime) {
        final query = await _queryBuilder.build(
          media,
          episode,
          season: season,
          resolution: resolution,
          absoluteEpisode: absoluteEpisode,
        );
        fileSeason = query.season;
        fileAbsoluteEpisode = query.absoluteEpisode;
        if (fileSeason != season || fileAbsoluteEpisode != absoluteEpisode) {
          pack = await nextEpisodeInActiveTorrent(
            media: media,
            episode: episode,
            season: fileSeason,
            absoluteEpisode: fileAbsoluteEpisode,
            preferredGroup: preferredGroup,
            prepareOnly: true,
          );
          if (pack != null && pack.torrentId != activeId) addedId = pack.torrentId;
          if (_prefetching != request || _activeTorrentId != activeId) return;
          if (pack != null) {
            _cachePack(target, pack);
            return;
          }
        }
        final results = await searchTorrents(query: query);
        if (results.isEmpty) return;
        best = _pickByGroup(results, preferredGroup) ?? TorrentRanking.best(results, query);
      } else {
        final isMovie = media.mediaType == 'movie';
        final imdbId = _tmdbService != null
            ? await _tmdbService.getImdbId(tmdbId: media.id, isMovie: isMovie)
            : null;
        if (imdbId == null || imdbId.isEmpty) return;
        final query = MediaTorrentQuery(
          imdbId: imdbId,
          tmdbId: media.id,
          title: media.title ?? media.name ?? '',
          isMovie: isMovie,
          season: isMovie ? null : season,
          episode: isMovie ? null : episode,
          resolution: resolution,
        );
        final results = await searchMediaTorrents(query: query);
        if (results.isEmpty) return;
        best = _pickByGroup(results, preferredGroup) ?? MediaRanking.best(results, query);
      }
      if (best == null || _prefetching != request || _activeTorrentId != activeId) return;

      final client = await RqbitEngine.instance.ensureStarted();
      _client ??= client;
      final prefs = await SharedPreferences.getInstance();
      if (_prefetching != request || _activeTorrentId != activeId) return;
      final metadata = await _resolveMetadata(client, best, const Duration(seconds: 30));
      final details = metadata.details;
      if (details.files.isEmpty || _prefetching != request || _activeTorrentId != activeId) return;

      TorrentFileInfo? file = best.fileIndex != null
          ? details.files.where((f) => f.index == best!.fileIndex).firstOrNull
          : null;
      file ??= TorrentFileResolver.resolve(
        details.files,
        episode: episode,
        absoluteEpisode: fileAbsoluteEpisode,
        season: fileSeason,
        requireEpisodeMatch: true,
        allowUnnumberedSingle: !best.isBatch,
      );
      if (file == null) return;
      final add = await _addPlaybackFile(client, metadata, file, prefs, prefetch: true);
      final id = add.id;
      if (id == null) return;
      addedId = id;
      if (_prefetching != request || _activeTorrentId != activeId) return;

      _cachePrefetch(_PrefetchEntry(
        target: target,
        torrentId: id,
        fileIndex: file.index,
        title: best.title,
        fileName: file.name,
        fromPack: false,
        resolution: best.parsed.resolution,
        releaseGroup: best.parsed.releaseGroup ?? Anitomy.parse(file.name).releaseGroup,
      ));
      if (id != activeId) _warmPlaybackFile(client, id, file);
      _log('prefetched episode $episode -> torrent $id file[${file.index}]');
    } catch (e) {
      _log('prefetch error: $e');
    } finally {
      if (_prefetching == request) _prefetching = null;
      if (addedId != null && addedId != _activeTorrentId && addedId != _prefetch?.torrentId) {
        await _releaseTorrent(addedId);
      }
    }
  }

  void _cachePack(_BingeEpisode target, TorrentStreamHandle pack) {
    _cachePrefetch(_PrefetchEntry(
      target: target,
      torrentId: pack.torrentId,
      fileIndex: pack.fileIndex,
      title: pack.title,
      fileName: pack.fileName,
      fromPack: true,
      resolution: pack.resolution,
      releaseGroup: pack.releaseGroup,
    ));
  }

  void _cachePrefetch(_PrefetchEntry entry) {
    final old = _prefetch;
    _prefetch = entry;
    if (old != null && old.torrentId != entry.torrentId &&
        old.torrentId != _activeTorrentId) {
      unawaited(_releaseTorrent(old.torrentId));
    }
  }

  /// Returns the prefetched handle for [episode] (if any) and promotes it to the
  /// active stream, releasing the previously-active torrent. Null if nothing was
  /// prefetched for that episode.
  Future<TorrentStreamHandle?> consumePrefetch({
    required SearchResult media,
    required int episode,
    required int season,
    required String? preferredGroup,
  }) async {
    final p = _prefetch;
    final target = _bingeEpisode(media, season, episode, preferredGroup);
    if (p == null || p.target != target) return null;
    _prefetch = null;
    final client = _client;
    if (client == null) return null;

    var id = p.torrentId;
    final metadata = _playbackMetadata[id];
    if (metadata != null && !_isDownloadTorrent(id)) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final file = metadata.details.files[p.fileIndex];
        final add = await _addPlaybackFile(client, metadata, file, prefs);
        id = add.id ?? id;
      } catch (_) {
        if (p.torrentId != _activeTorrentId) await _releaseTorrent(p.torrentId);
        rethrow;
      }
      if (id != p.torrentId && p.torrentId != _activeTorrentId) {
        await _releaseTorrent(p.torrentId);
      }
    }
    await _promoteTorrent(media, id, p.releaseGroup);
    await _preparePlayback(client, id, p.fileIndex);
    _log('consuming prefetch for episode $episode (torrent $id)');
    return TorrentStreamHandle(
      url: client.streamUrl(id, p.fileIndex),
      torrentId: id,
      fileIndex: p.fileIndex,
      fileName: p.fileName,
      client: client,
      title: p.title,
      resolution: p.resolution,
      releaseGroup: p.releaseGroup,
      fromPack: p.fromPack,
    );
  }

  /// Releases a torrent from rqbit, honouring the persist-files setting.
  Future<void> _releaseTorrent(int id) async {
    final client = _client;
    if (client == null) return;
    final knownPlayback = _playbackMetadata.remove(id) != null;
    final temporary = _temporaryTorrentIds.remove(id);
    try {
      if (_isDownloadTorrent(id)) return;
      final prefs = await SharedPreferences.getInstance();
      final persist = knownPlayback ? !temporary : prefs.getBool('torrent_persist_files') ?? false;
      persist ? await client.forget(id) : await client.delete(id);
    } catch (_) {}
  }

  bool _isDownloadTorrent(int id) => Hive.isBoxOpen('downloads') &&
      DownloadService.box.values.any((item) => item.torrentId == id);

  Future<void> _promoteTorrent(SearchResult media, int id, String? releaseGroup) async {
    final previous = _activeTorrentId ?? _lastStreamedTorrentId;
    final previousAdopted = _activeIsAdopted;
    _activeTorrentId = id;
    _lastStreamedTorrentId = id;
    _activeIsAdopted = _isDownloadTorrent(id);
    _activeMedia = (mediaType: media.mediaType, mediaId: media.id);
    _activeReleaseGroup = releaseGroup?.trim();
    if (previous != null && previous != id && !previousAdopted) {
      await _releaseTorrent(previous);
    }
  }

  Future<void> _preparePlayback(RqbitClient client, int id, int fileIndex,
      [void Function(String)? onStatus]) async {
    if (_isDownloadTorrent(id)) return;
    for (var retry = 0; retry < 40; retry++) {
      try {
        final stats = await client.getStats(id);
        if (stats.state == 'paused') {
          await client.start(id);
          break;
        }
        if (stats.state == 'live' || stats.state == 'error') break;
        onStatus?.call('Verifying cached data…');
      } catch (_) {}
      await Future.delayed(const Duration(milliseconds: 500));
    }
    // A persistent torrent already in the session may be on another pack file.
    if (!_temporaryTorrentIds.contains(id)) {
      try {
        await client.updateOnlyFiles(id, [fileIndex]);
      } catch (_) {}
    }
  }

  /// Searches and ranks torrents for a given anime query, returning all candidates.
  Future<List<TorrentResult>> searchTorrents({
    required AnimeQuery query,
    void Function(String status)? onStatus,
  }) async {
    onStatus?.call('Searching sources…');
    _log('query anilistId=${query.anilistId} titles=${query.titles} episodeCount=${query.episodeCount}');

    final all = await _gather(query);
    _log('gathered ${all.length} total results from anime sources');
    if (all.isEmpty) {
      _log('=> NO torrents found from any anime source; giving up (engine not started)');
      onStatus?.call('No torrents found');
      return [];
    }

    final merged = _dedupe(_enrichSeeders(all));
    var ranked = TorrentRanking.rank(merged, query, requireEpisodeCoverage: true);
    if (ranked.isEmpty && merged.isNotEmpty) {
      _log('=> strict episode filtering dropped all results; falling back to unfiltered list');
      ranked = TorrentRanking.rank(merged, query, requireEpisodeCoverage: false);
    }
    return ranked;
  }

  /// Searches and ranks torrents for movies and TV shows via Torrentio.
  /// When [rank] is false (e.g. a manual free-text search), the results are
  /// returned raw — deduped and sorted by seeders only, with no resolution/
  /// quality weighting — so the user sees exactly what the source returned.
  Future<List<TorrentResult>> searchMediaTorrents({
    required MediaTorrentQuery query,
    void Function(String status)? onStatus,
    bool rank = true,
  }) async {
    onStatus?.call('Searching sources…');
    _log('media query imdbId=${query.imdbId} title=${query.title} isMovie=${query.isMovie} S${query.season}E${query.episode}');

    final all = await _gatherMedia(query);
    _log('gathered ${all.length} total results from media sources');
    if (all.isEmpty) {
      _log('=> NO torrents found from any media source; giving up');
      onStatus?.call('No torrents found');
      return [];
    }

    final merged = _dedupe(_enrichSeeders(all));
    if (!rank) {
      // Raw manual search: no quality/resolution ranking, just most-seeded first.
      final list = [...merged]..sort((a, b) => b.seeders.compareTo(a.seeders));
      return list;
    }
    final ranked = MediaRanking.rank(merged, query);
    return ranked;
  }

  /// Starts downloading the [best] torrent and resolves the file to stream.
  Future<TorrentStreamHandle?> startTorrent(
    TorrentResult best,
    dynamic query,
    int episode,
    void Function(String status)? onStatus, {
    required SearchResult media,
    bool requireEpisodeMatch = false,
    Duration? metadataTimeout,
    bool Function()? cancelled,
    int? maxFileBytes,
  }) async {
    _log('best="${best.title}" src=${best.source} seeders=${best.seeders} '
        'res=${best.parsed.resolution} type=${best.type} link=${best.link.substring(0, best.link.length.clamp(0, 60))}…');

    final prefs = await SharedPreferences.getInstance();

    onStatus?.call('Starting: ${best.title}');
    _log('starting rqbit engine…');
    final client = await RqbitEngine.instance.ensureStarted();
    _log('engine ready at ${RqbitEngine.instance.baseUrl}; adding torrent…');
    _client = client;

    if (cancelled?.call() == true) return null;
    final AddTorrentResponse metadata;
    onStatus?.call('Fetching torrent file list…');
    try {
      metadata = await _resolveMetadata(client, best, metadataTimeout ?? const Duration(seconds: 60));
    } on TimeoutException {
      if (cancelled?.call() != true) onStatus?.call('Could not fetch metadata (no peers?)');
      return null;
    }
    if (cancelled?.call() == true) return null;
    final details = metadata.details;
    _log('metadata ready: ${details.files.length} file(s) in torrent');
    final season = query is MediaTorrentQuery
        ? query.season
        : (query is AnimeQuery ? query.season : null);
    final absoluteEpisode = query is AnimeQuery ? query.absoluteEpisode : null;
    TorrentFileInfo? file;
    if (best.fileIndex != null) {
      file = details.files.where((f) => f.index == best.fileIndex).firstOrNull;
      if (file != null && requireEpisodeMatch) {
        file = TorrentFileResolver.resolve(
          [file], episode: episode, season: season, absoluteEpisode: absoluteEpisode,
          requireEpisodeMatch: true,
        );
      }
    }
    file ??= TorrentFileResolver.resolve(
      details.files,
      episode: episode,
      absoluteEpisode: absoluteEpisode,
      season: season,
      requireEpisodeMatch: requireEpisodeMatch,
      allowUnnumberedSingle: !best.isBatch,
    );
    if (file == null) {
      _log('=> resolver found no playable file');
      onStatus?.call('No playable file in torrent');
      return null;
    }
    if (maxFileBytes != null && (file.length <= 0 || file.length > maxFileBytes)) {
      throw TorrentFileSizeException(
        file.length <= 0
            ? 'Could not verify the torrent video’s file size.'
            : 'The torrent video exceeds your maximum file size.',
      );
    }
    _log('resolved file[${file.index}]="${file.name}" -> streaming');
    final add = await _addPlaybackFile(client, metadata, file, prefs);
    final id = add.id;
    if (id == null) return null;
    if (cancelled?.call() == true) {
      if (id != _activeTorrentId && id != _prefetch?.torrentId) await _releaseTorrent(id);
      return null;
    }

    final releaseGroup = (best.parsed.releaseGroup ?? Anitomy.parse(file.name).releaseGroup)?.trim();
    final prefetched = _prefetch;
    _prefetch = null;
    _prefetching = null;
    if (prefetched != null && prefetched.torrentId != id &&
        prefetched.torrentId != _activeTorrentId) {
      await _releaseTorrent(prefetched.torrentId);
    }
    await _promoteTorrent(media, id, releaseGroup);
    await _preparePlayback(client, id, file.index, onStatus);

    // Keep the process alive for peers while backgrounded (Android; no-op else).
    unawaited(TorrentForegroundService.instance
        .start(text: 'Streaming: ${best.title}'));

    onStatus?.call('Streaming: ${file.name}');
    return TorrentStreamHandle(
      url: client.streamUrl(id, file.index),
      torrentId: id,
      fileIndex: file.index,
      fileName: file.name,
      client: client,
      title: best.title,
      resolution: best.parsed.resolution,
      releaseGroup: releaseGroup,
    );
  }

  /// The id of the torrent currently being streamed, if any.
  int? get activeTorrentId => _activeTorrentId;

  bool get hasActive => _activeTorrentId != null && _client != null;

  /// Adopts a torrent that was started elsewhere (e.g. a DownloadService
  /// "watch while downloading" torrent running on the same shared rqbit engine)
  /// so the player's live P2P stats overlay can report it. The engine client is
  /// shared, so getStats(id) works once we point [_activeTorrentId] at it.
  Future<void> adoptActiveTorrent(int torrentId) async {
    try {
      _client ??= await RqbitEngine.instance.ensureStarted();
      _activeTorrentId = torrentId;
      _activeIsAdopted = true;
      _activeMedia = null;
      _activeReleaseGroup = null;
    } catch (_) {}
  }

  /// Live stats for the active torrent (peers, speed, progress), or null when
  /// nothing is playing or on error. Safe to poll from the player UI.
  Future<TorrentStats?> activeStats() async {
    final id = _activeTorrentId;
    final client = _client;
    if (id == null || client == null) return null;
    try {
      return await client.getStats(id);
    } catch (_) {
      return null;
    }
  }

  /// Stops the active torrent and halts network/seeding activity.
  /// Keeps downloaded chunks in cache so re-opening the same video resumes instantly.
  /// Old video cache is automatically deleted when a different video is played.
  Future<void> stopActive({bool deleteFiles = false}) async {
    final id = _activeTorrentId;
    final client = _client;
    final wasAdopted = _activeIsAdopted;
    _activeTorrentId = null;
    _activeIsAdopted = false;
    _activeMedia = null;
    _activeReleaseGroup = null;
    _prefetching = null;
    final prefetched = _prefetch;
    _prefetch = null;
    if (prefetched != null && prefetched.torrentId != id) {
      unawaited(_releaseTorrent(prefetched.torrentId));
    }
    // An adopted torrent is owned by DownloadService's ongoing download — just
    // stop reporting it; forgetting/deleting it would abort that download.
    if (wasAdopted) {
      unawaited(TorrentForegroundService.instance.stop());
      return;
    }
    if (id != null && client != null) {
      try {
        if (deleteFiles) {
          await client.delete(id);
          _playbackMetadata.remove(id);
          _temporaryTorrentIds.remove(id);
          _lastStreamedTorrentId = null;
        } else {
          _lastStreamedTorrentId = id;
          await client.pause(id);
        }
      } catch (_) {}
    }
    unawaited(TorrentForegroundService.instance.stop());
  }

  Future<List<TorrentResult>> _gather(AnimeQuery query) async {
    final prefs = await SharedPreferences.getInstance();
    final nyaaEnabled = prefs.getBool('torrent_source_nyaa') ?? true;

    final activeSources = _animeSources.where((s) {
      if (s is NyaaSource) return nyaaEnabled;
      return true;
    }).toList();

    if (activeSources.isEmpty) {
      _log('all anime torrent sources are disabled in settings');
      return [];
    }

    final lists = await Future.wait(activeSources.map((s) async {
      try {
        final r = await s.search(query);
        _log('source ${s.name}: ${r.length} result(s)');
        return r;
      } catch (e) {
        _log('source ${s.name}: ERROR $e');
        return <TorrentResult>[];
      }
    }));
    return [for (final l in lists) ...l];
  }

  Future<List<TorrentResult>> _gatherMedia(MediaTorrentQuery query) async {
    final prefs = await SharedPreferences.getInstance();
    final torrentioEnabled = prefs.getBool('torrent_source_torrentio') ?? true;
    final pirateBayEnabled = prefs.getBool('torrent_source_piratebay') ?? true;

    final activeSources = _mediaSources.where((s) {
      if (s is TorrentioSource) return torrentioEnabled;
      if (s is PirateBaySource) return pirateBayEnabled;
      return true;
    }).toList();

    if (activeSources.isEmpty) {
      _log('all media torrent sources are disabled in settings');
      return [];
    }

    final lists = await Future.wait(activeSources.map((s) async {
      try {
        final r = await s.searchMedia(query);
        _log('media source ${s.name}: ${r.length} result(s)');
        return r;
      } catch (e) {
        _log('media source ${s.name}: ERROR $e');
        return <TorrentResult>[];
      }
    }));
    return [for (final l in lists) ...l];
  }

  /// Fill in seeder counts for entries that lack them (SeaDex/Tosho) by matching
  /// info-hashes against entries that do (Nyaa).
  List<TorrentResult> _enrichSeeders(List<TorrentResult> all) {
    final maxByHash = <String, int>{};
    for (final r in all) {
      final h = r.infoHash?.toLowerCase();
      if (h != null && r.seeders > (maxByHash[h] ?? -1)) {
        maxByHash[h] = r.seeders;
      }
    }
    return all.map((r) {
      final h = r.infoHash?.toLowerCase();
      final best = h != null ? (maxByHash[h] ?? r.seeders) : r.seeders;
      if (best <= r.seeders) return r;
      return TorrentResult(
        title: r.title,
        link: r.link,
        infoHash: r.infoHash,
        seeders: best,
        leechers: r.leechers,
        downloads: r.downloads,
        sizeBytes: r.sizeBytes,
        source: r.source,
        accuracy: r.accuracy,
        type: r.type,
        date: r.date,
      );
    }).toList();
  }

  /// Collapse duplicates by info-hash, keeping the richest entry (curated best
  /// > higher accuracy > more seeders).
  List<TorrentResult> _dedupe(List<TorrentResult> all) {
    final byHash = <String, TorrentResult>{};
    final noHash = <TorrentResult>[];
    for (final r in all) {
      final h = r.infoHash?.toLowerCase();
      if (h == null || h.isEmpty) {
        noHash.add(r);
        continue;
      }
      final existing = byHash[h];
      if (existing == null || _preferable(r, existing)) byHash[h] = r;
    }
    return [...byHash.values, ...noHash];
  }

  bool _preferable(TorrentResult a, TorrentResult b) {
    if (a.isBest != b.isBest) return a.isBest;
    final acc = _accuracyRank(a.accuracy) - _accuracyRank(b.accuracy);
    if (acc != 0) return acc > 0;
    return a.seeders > b.seeders;
  }

  static int _accuracyRank(String a) =>
      switch (a) { 'high' => 2, 'medium' => 1, _ => 0 };
}

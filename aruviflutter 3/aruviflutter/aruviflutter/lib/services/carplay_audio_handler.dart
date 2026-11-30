import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:rxdart/rxdart.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'audio_service.dart' as app_audio;
import 'collab_api_service.dart';
import 'database_service.dart';
import '../models/audio_model.dart';
import '../models/artist_category.dart';
import '../models/home_response.dart';
import '../models/playlist_section.dart';
import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

class CarPlayAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  static CarPlayAudioHandler? instance;

  final app_audio.AudioService _appAudioService;
  late final AudioPlayer _player;
  
  bool _initialized = false;
  static const _channel = MethodChannel('com.saalai.salaimusicapp/carplay');

  CarPlayAudioHandler(this._appAudioService) {
    instance = this;
    _player = _appAudioService.player;
    _init();
    _setupMethodChannel();
  }

  Future<void> _notifyNativeCarPlay(String method, [dynamic arguments]) async {
    try {
      await _channel.invokeMethod(method, arguments);
    } catch (_) {
      // Ignore when CarPlay scene is not connected (e.g. on Android or disconnected iOS)
    }
  }

  void _setupMethodChannel() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'getHomeData':
          _refreshCarSessionOnReentry();
          return await _handleGetHomeData();
        case 'getRecentsData':
          _refreshCarSessionOnReentry();
          return await _handleGetRecentsData();
        case 'getLibraryData':
          return await _handleGetLibraryData();
        case 'refreshNowPlaying':
          _syncActiveMediaItem(force: true);
          _broadcastState(_player.playbackEvent);
          _pushNativeNowPlaying();
          return true;
        case 'getPlaylistSongs':
          final playlistId = call.arguments['playlistId']?.toString() ?? '';
          return await _handleGetPlaylistSongs(playlistId);
        case 'search':
          final query = call.arguments['query']?.toString() ?? '';
          return await _handleSearch(query);
        case 'getRecentSearches':
          return await _handleGetRecentSearches();
        case 'playSong':
          final songId = call.arguments['songId']?.toString() ?? '';
          final playlistId = call.arguments['playlistId']?.toString();
          final fallbackTitle = call.arguments['title']?.toString();
          unawaited(_handlePlaySong(songId, playlistId, fallbackTitle: fallbackTitle));
          return true;
        case 'remotePlay':
          await _appAudioService.play();
          _pushNativeNowPlaying();
          return true;
        case 'remotePause':
          await _appAudioService.pause();
          _pushNativeNowPlaying();
          return true;
        case 'remoteTogglePlayPause':
          await _appAudioService.togglePlayPause();
          _pushNativeNowPlaying();
          return true;
        case 'remoteNext':
          final now = DateTime.now();
          if (now.difference(_lastRemoteTrackSkipAt).inMilliseconds >= 250) {
            _lastRemoteTrackSkipAt = now;
            await _appAudioService.skipToNext();
            _pushNativeNowPlaying();
          }
          return true;
        case 'remotePrevious':
          final now = DateTime.now();
          if (now.difference(_lastRemoteTrackSkipAt).inMilliseconds >= 250) {
            _lastRemoteTrackSkipAt = now;
            await _appAudioService.skipToPrevious();
            _pushNativeNowPlaying();
          }
          return true;
        case 'remoteSeek':
          final posMs = (call.arguments is Map ? (call.arguments['positionMs'] as num?)?.toInt() : null) ?? 0;
          await seek(Duration(milliseconds: posMs));
          _pushNativeNowPlaying();
          return true;
        default:
          throw PlatformException(
            code: 'Unimplemented',
            details: 'Method ${call.method} not implemented',
          );
      }
    });

    Future.delayed(const Duration(milliseconds: 350), () {
      _notifyNativeCarPlay('reloadCarPlay');
    });
  }

  Future<List<String>> _handleGetRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getStringList('recent_searches') ?? [];
    } catch (e) {
      debugPrint('CarPlay MethodChannel getRecentSearches error: $e');
      return [];
    }
  }

  Future<Map<String, dynamic>> _handleGetHomeData() async {
    try {
      final sections = await _fetchAutoHomeSections();
      if (sections.isEmpty) {
        return await _handleGetHomeDataFallback();
      }

      final List<Map<String, dynamic>> carPlaySections = [];
      for (final section in sections) {
        final List<Map<String, dynamic>> items = [];
        for (final cat in section.categories) {
          final cid = cat.categoryId ?? '';
          if (cid.isEmpty) continue;
          _cachedAutoCategories[cid] = cat;
          final coverUrl = cat.categoryImage ??
              (cat.songs.isNotEmpty ? cat.songs.first.imageUrl : null);
          items.add({
            'playlistId': cid,
            'title': cat.categoryName ?? 'Playlist',
            'subtitle': _categorySubtitle(cat),
            'imageUrl': _safeArtUri(coverUrl)?.toString() ?? '',
          });
        }
        if (items.isNotEmpty) {
          carPlaySections.add({
            'title': section.sectionTitle ?? 'Playlists',
            'items': items,
          });
        }
      }

      if (carPlaySections.isEmpty) {
        return await _handleGetHomeDataFallback();
      }

      return {'sections': carPlaySections};
    } catch (e) {
      debugPrint('CarPlay MethodChannel getHomeData error: $e. Using fallback.');
      return await _handleGetHomeDataFallback();
    }
  }

  Future<Map<String, dynamic>> _handleGetRecentsData() async {
    try {
      final recentCats = await _fetchLocalRecentCategories();
      final List<Map<String, dynamic>> playlists = [];
      for (final cat in recentCats.take(18)) {
        final cid = cat.categoryId ?? '';
        if (cid.isEmpty) continue;
        _cachedAutoCategories[cid] = cat;
        final coverUrl = cat.categoryImage ??
            (cat.songs.isNotEmpty ? cat.songs.first.imageUrl : null);
        playlists.add({
          'playlistId': cid,
          'title': cat.categoryName ?? 'Playlist',
          'subtitle': _categorySubtitle(cat),
          'imageUrl': _safeArtUri(coverUrl)?.toString() ?? '',
        });
      }

      final recentSongs = await DatabaseService().getRecentlyPlayedSongs();
      final List<Map<String, dynamic>> songs = [];
      for (final s in recentSongs.take(20)) {
        final sid = s.songId ?? '';
        if (sid.isEmpty) continue;
        songs.add({
          'songId': sid,
          'title': s.audioName ?? 'Unknown Title',
          'subtitle': s.displaySubtitle,
          'imageUrl': _safeArtUri(s.imageUrl)?.toString() ?? '',
        });
      }

      return {
        'playlists': playlists,
        'songs': songs,
      };
    } catch (e) {
      debugPrint('CarPlay MethodChannel getRecentsData error: $e');
      return {'playlists': [], 'songs': []};
    }
  }

  Future<Map<String, dynamic>> _handleGetLibraryData() async {
    try {
      final db = DatabaseService();
      final List<Map<String, dynamic>> playlists = [];
      final List<Map<String, dynamic>> sharedPlaylists = [];

      final liked = await db.getLikedSongs();
      playlists.add({
        'playlistId': '__liked__',
        'title': 'Your Likes',
        'subtitle': '${liked.length} Songs',
        'imageUrl': liked.isNotEmpty
            ? (_safeArtUri(liked.first.imageUrl)?.toString() ?? '')
            : '',
      });

      final customPlaylists = await db.getCustomPlaylists();
      for (final p in customPlaylists) {
        final pid = (p['playlistId'] ?? p['id'] ?? '').toString();
        if (pid.isEmpty) continue;
        playlists.add({
          'playlistId': pid,
          'title': p['name']?.toString() ?? 'Playlist',
          'subtitle': 'Playlist',
          'imageUrl': _safeArtUri(p['imageUrl']?.toString())?.toString() ?? '',
        });
      }

      try {
        final collabRes = await CollabApiService.getMyPlaylists();
        if (collabRes['status'] == true && collabRes['playlists'] is List) {
          for (final raw in (collabRes['playlists'] as List)) {
            if (raw is! Map) continue;
            final pid = raw['id']?.toString() ?? '';
            if (pid.isEmpty) continue;
            sharedPlaylists.add({
              'playlistId': pid,
              'title': raw['name']?.toString() ?? 'Shared Room',
              'subtitle': '${raw['songCount'] ?? 0} Songs',
              'imageUrl': _safeArtUri(raw['imageUrl']?.toString())?.toString() ?? '',
            });
          }
        }
      } catch (_) {}

      return {
        'playlists': playlists,
        'sharedPlaylists': sharedPlaylists,
      };
    } catch (e) {
      debugPrint('CarPlay MethodChannel getLibraryData error: $e');
      return {'playlists': [], 'sharedPlaylists': []};
    }
  }

  Future<Map<String, dynamic>> _handleGetHomeDataFallback() async {
    try {
      final db = DatabaseService();

      // Playlists Fallback
      final playlists = await db.getCustomPlaylists();
      final playlistsMap = playlists.map((p) => {
        'playlistId': (p['playlistId'] ?? p['id'] ?? '').toString(),
        'title': p['name']?.toString() ?? 'Playlist',
        'subtitle': 'Playlist',
        'imageUrl': _safeArtUri(p['imageUrl']?.toString())?.toString() ?? '',
      }).toList();

      // Recently Played Fallback
      final recent = await db.getRecentlyPlayedSongs();
      final recentMap = recent.map((s) => {
        'songId': s.songId ?? '',
        'playlistId': '',
        'title': s.audioName ?? 'Unknown Title',
        'subtitle': s.displaySubtitle,
        'imageUrl': _safeArtUri(s.imageUrl)?.toString() ?? '',
      }).toList();

      final List<Map<String, dynamic>> sections = [];
      if (playlistsMap.isNotEmpty) {
        sections.add({
          'title': 'My Playlists',
          'items': playlistsMap,
        });
      }
      if (recentMap.isNotEmpty) {
        sections.add({
          'title': 'Recently Played',
          'items': recentMap,
        });
      }

      return {'sections': sections};
    } catch (e) {
      debugPrint('CarPlay fallback error: $e');
      return {'sections': []};
    }
  }

  Future<List<Map<String, dynamic>>> _handleGetPlaylistSongs(String playlistId) async {
    try {
      if (playlistId.isEmpty) return [];
      final songs = await _resolvePlaylistSongs(playlistId);
      final fallbackCover = _cachedAutoCategories[playlistId]?.categoryImage;
      return songs.map((s) => {
        'songId': s.songId ?? '',
        'title': s.audioName ?? 'Unknown Title',
        'subtitle': s.displaySubtitle,
        'imageUrl': _safeArtUri(s.imageUrl ?? fallbackCover)?.toString() ?? '',
      }).toList();
    } catch (e) {
      debugPrint('CarPlay MethodChannel getPlaylistSongs error: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _handleSearch(String query) async {
    try {
      final trimmed = query.trim();
      if (trimmed.isEmpty) return [];
      final results = await DatabaseService().searchApi(trimmed);
      final songs = results['songs'] as List<AudioModel>? ?? [];
      final playlists = results['playlists'] as List<ArtistCategory>? ?? [];
      _cachedQuerySongs[trimmed] = songs;

      final List<Map<String, dynamic>> items = [];

      // Add matching playlists first (rendered as 3-column cover-art cards)
      for (final p in playlists) {
        final cid = p.categoryId ?? '';
        if (cid.isEmpty) continue;
        _cachedAutoCategories[cid] = p;
        final coverUrl = p.categoryImage ??
            (p.songs.isNotEmpty ? p.songs.first.imageUrl : null);
        items.add({
          'playlistId': cid,
          'songId': cid,
          'title': p.categoryName ?? 'Playlist',
          'subtitle': _categorySubtitle(p),
          'imageUrl': _safeArtUri(coverUrl)?.toString() ?? '',
          'isPlaylist': true,
        });
      }

      // Add matching songs next
      for (final s in songs) {
        items.add({
          'songId': s.songId ?? '',
          'title': s.audioName ?? 'Unknown Title',
          'subtitle': s.displaySubtitle,
          'imageUrl': _safeArtUri(s.imageUrl)?.toString() ?? '',
          'isPlaylist': false,
        });
      }

      return items;
    } catch (e) {
      debugPrint('CarPlay MethodChannel search error: $e');
      return [];
    }
  }

  Future<void> _handlePlaySong(String songId, String? playlistId, {String? fallbackTitle}) async {
    try {
      final db = DatabaseService();

      if (playlistId != null && playlistId.isNotEmpty) {
        if (playlistId == '__recent__') {
          final recentSongs = await db.getRecentlyPlayedSongs();
          if (recentSongs.isNotEmpty) {
            final idx = recentSongs.indexWhere((s) =>
                (songId.isNotEmpty && s.songId == songId) ||
                (fallbackTitle != null && fallbackTitle.isNotEmpty && s.audioName == fallbackTitle));
            await _appAudioService.playSongs(
              recentSongs,
              initialIndex: idx >= 0 ? idx : 0,
              playlistName: 'Recently Played',
              skipPreRollAd: true,
              fromCarPlay: true,
            );
            return;
          }
        }

        final bool isKnownPlaylist = playlistId == '__liked__' ||
            playlistId.startsWith('custom_') ||
            playlistId.startsWith('dj_') ||
            playlistId.startsWith('cpl_') ||
            playlistId.startsWith('cat_') ||
            _cachedAutoCategories.containsKey(playlistId) ||
            int.tryParse(playlistId.replaceAll('cat_', '')) != null;

        List<AudioModel> songs = [];
        String? resolvedPlaylistName;
        String? resolvedPlaylistId;

        if (isKnownPlaylist) {
          songs = await _resolvePlaylistSongs(playlistId);
          resolvedPlaylistName = playlistId == '__liked__'
              ? 'Your Likes'
              : (_cachedAutoCategories[playlistId]?.categoryName ?? 'Aruvi');
          resolvedPlaylistId = playlistId == '__liked__' ? null : playlistId;
        } else if (playlistId == _activeSearchQuery && _activeSearchSongs.isNotEmpty) {
          songs = _activeSearchSongs;
          resolvedPlaylistName = 'Search: $playlistId';
        } else if (_cachedQuerySongs.containsKey(playlistId)) {
          songs = _cachedQuerySongs[playlistId]!;
          resolvedPlaylistName = 'Search: $playlistId';
        } else {
          final results = await db.searchApi(playlistId);
          songs = results['songs'] as List<AudioModel>? ?? [];
          resolvedPlaylistName = 'Search: $playlistId';
        }

        if (songs.isNotEmpty) {
          int index = songs.indexWhere((s) => songId.isNotEmpty && s.songId == songId);
          if (index < 0 && fallbackTitle != null && fallbackTitle.trim().isNotEmpty) {
            index = songs.indexWhere((s) => (s.audioName ?? '').trim() == fallbackTitle.trim());
          }
          await _appAudioService.playSongs(
            songs,
            initialIndex: index >= 0 ? index : 0,
            playlistName: resolvedPlaylistName,
            playlistId: resolvedPlaylistId,
            skipPreRollAd: true,
            fromCarPlay: true,
          );
          return;
        }
      }

      AudioModel? song;

      // 1. Check recently played
      final recent = await db.getRecentlyPlayedSongs();
      final recentIndex = recent.indexWhere((s) => s.songId == songId);
      if (recentIndex >= 0) {
        song = recent[recentIndex];
      }

      // 2. Check liked songs
      if (song == null) {
        final liked = await db.getLikedSongs();
        final likedIndex = liked.indexWhere((s) => s.songId == songId);
        if (likedIndex >= 0) {
          song = liked[likedIndex];
        }
      }

      // 3. Check downloads
      dataLookup: {
        if (song != null) break dataLookup;
        song = await db.getDownload(songId);
      }

      if (song != null) {
        await _appAudioService.playSongs(
          [song],
          initialIndex: 0,
          playlistName: 'Aruvi',
          skipPreRollAd: true,
          fromCarPlay: true,
        );
      } else {
        final results = await db.searchApi(songId);
        final apiSongs = results['songs'] as List<AudioModel>? ?? [];
        if (apiSongs.isNotEmpty) {
          final idx = apiSongs.indexWhere((s) => s.songId == songId);
          await _appAudioService.playSongs(
            apiSongs,
            initialIndex: idx >= 0 ? idx : 0,
            playlistName: 'Search Results',
            skipPreRollAd: true,
            fromCarPlay: true,
          );
        }
      }
    } catch (e) {
      debugPrint('CarPlay MethodChannel playSong error: $e');
    }
  }

  DateTime _lastRemoteTrackSkipAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastReentryRefresh = DateTime.fromMillisecondsSinceEpoch(0);
  String _lastQueueSignature = '';

  void _refreshCarSessionOnReentry() {
    final now = DateTime.now();
    if (now.difference(_lastReentryRefresh).inMilliseconds < 1200) return;
    _lastReentryRefresh = now;
    _syncActiveMediaItem(force: true);
    _broadcastState(_player.playbackEvent);
  }

  Duration? _parseSongDuration(AudioModel? song) {
    if (song == null) return null;
    if (song.durationInMillis != null && song.durationInMillis! > 0) {
      return Duration(milliseconds: song.durationInMillis!);
    }
    if (song.duration != null && song.duration!.isNotEmpty) {
      final parts = song.duration!.split(':');
      if (parts.length == 2) {
        final minutes = int.tryParse(parts[0]) ?? 0;
        final seconds = int.tryParse(parts[1]) ?? 0;
        final d = Duration(minutes: minutes, seconds: seconds);
        if (d > Duration.zero) return d;
      } else if (parts.length == 3) {
        final hours = int.tryParse(parts[0]) ?? 0;
        final minutes = int.tryParse(parts[1]) ?? 0;
        final seconds = int.tryParse(parts[2]) ?? 0;
        final d = Duration(hours: hours, minutes: minutes, seconds: seconds);
        if (d > Duration.zero) return d;
      }
    }
    return null;
  }

  Duration? _resolveActiveDuration(MediaItem baseItem) {
    final playerDur = _player.duration;
    if (playerDur != null && playerDur > Duration.zero) {
      return playerDur;
    }
    if (baseItem.duration != null && baseItem.duration! > Duration.zero) {
      return baseItem.duration;
    }
    final existing = mediaItem.value;
    if (existing != null &&
        existing.id == baseItem.id &&
        existing.duration != null &&
        existing.duration! > Duration.zero) {
      return existing.duration;
    }
    final fallbackDur = _parseSongDuration(_appAudioService.currentSong);
    if (fallbackDur != null && fallbackDur > Duration.zero) {
      return fallbackDur;
    }
    return null;
  }

  void _syncActiveMediaItem({bool force = false}) {
    if (_appAudioService.isAdPlaying) {
      final ad = _appAudioService.currentAd;
      final adController = _appAudioService.adVideoController;
      final adDur = adController?.value.duration;

      final media = MediaItem(
        id: 'ad_${ad?.id ?? "0"}',
        album: 'Advertisement',
        title: ad?.adTitle ?? 'Sponsored Advertisement',
        artist: 'Sponsor',
        duration: (adDur != null && adDur > Duration.zero) ? adDur : null,
        artUri: _safeArtUri(ad?.imageUrl),
      );

      final cur = mediaItem.value;
      if (force || cur?.id != media.id || cur?.duration != media.duration) {
        mediaItem.add(media);
      }
      return;
    }

    MediaItem? baseMedia;
    final activeAppSong = _appAudioService.currentSong;
    final currentSource = _player.sequenceState?.currentSource;
    if (activeAppSong != null) {
      final fallbackPlaylistArt = _appAudioService.currentPlaylistId != null
          ? _cachedAutoCategories[_appAudioService.currentPlaylistId!]?.categoryImage
          : null;
      baseMedia = MediaItem(
        id: activeAppSong.songId?.toString() ?? activeAppSong.audioName ?? 'unknown',
        album: _appAudioService.currentPlaylistName ?? activeAppSong.categoryName ?? 'Aruvi',
        title: activeAppSong.audioName ?? 'Unknown Title',
        artist: activeAppSong.displaySubtitle,
        artUri: _safeArtUri(activeAppSong.imageUrl ?? fallbackPlaylistArt),
        duration: _parseSongDuration(activeAppSong),
      );
    } else if (currentSource != null && currentSource.tag is MediaItem) {
      baseMedia = currentSource.tag as MediaItem;
    }

    if (baseMedia == null) return;

    final resolvedDuration = _resolveActiveDuration(baseMedia);
    final candidate = (resolvedDuration != null && baseMedia.duration != resolvedDuration)
        ? baseMedia.copyWith(duration: resolvedDuration)
        : baseMedia;

    final cur = mediaItem.value;
    final bool songChanged = cur?.id != candidate.id;
    final bool metadataChanged = songChanged ||
        cur?.duration != candidate.duration ||
        cur?.title != candidate.title ||
        cur?.artist != candidate.artist ||
        cur?.artUri != candidate.artUri;

    if (metadataChanged || force) {
      mediaItem.add(candidate);
      if (songChanged) {
        notifyTreeChanged('recents');
        _notifyNativeCarPlay('reloadRecents');
      }
    }
    _pushNativeNowPlaying();
  }

  void _pushNativeNowPlaying() {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    final s = _appAudioService.currentSong;
    if (s == null) return;
    final fallbackPlaylistArt = _appAudioService.currentPlaylistId != null
        ? _cachedAutoCategories[_appAudioService.currentPlaylistId!]?.categoryImage
        : null;
    final artUrl = _safeArtUri(s.imageUrl ?? fallbackPlaylistArt)?.toString() ?? '';
    final dur = _player.duration ?? _parseSongDuration(s);
    final bool activeOrLoading = _appAudioService.isPlaying || _appAudioService.isBufferingOrLoading;

    _notifyNativeCarPlay('updateNowPlaying', {
      'songId': s.songId ?? '',
      'title': s.audioName ?? 'Unknown Title',
      'subtitle': s.displaySubtitle,
      'album': _appAudioService.currentPlaylistName ?? s.categoryName ?? 'Aruvi',
      'imageUrl': artUrl,
      'durationMs': (dur != null && dur > Duration.zero) ? dur.inMilliseconds : 0,
      'positionMs': _player.position.inMilliseconds,
      'isPlaying': activeOrLoading,
      'speed': _player.speed <= 0 ? 1.0 : _player.speed,
    });
  }

  void _init() {
    if (_initialized) return;
    _initialized = true;

    // Broadcast playback state and ensure duration stays attached on every player event
    _player.playbackEventStream.listen((event) {
      _syncActiveMediaItem();
      _broadcastState(event);
    });
    _player.playerStateStream.listen((_) {
      _syncActiveMediaItem();
      _broadcastState(_player.playbackEvent);
    });

    // Broadcast current media item changes without ever stripping resolved duration
    _player.sequenceStateStream.listen((sequenceState) {
      if (sequenceState == null) return;
      _syncActiveMediaItem();
      _broadcastState(_player.playbackEvent);
    });

    // Dynamically update duration of the current mediaItem as soon as just_audio resolves it
    _player.durationStream.listen((duration) {
      if (duration != null && duration > Duration.zero) {
        _syncActiveMediaItem();
        _broadcastState(_player.playbackEvent);
      }
    });

    // Keep CarPlay & Android Auto seek bar and elapsed timer synced once per second & on seeks
    int lastBroadcastPosMs = -2000;
    _player.positionStream.listen((pos) {
      final posMs = pos.inMilliseconds;
      if ((posMs - lastBroadcastPosMs).abs() >= 1000) {
        lastBroadcastPosMs = posMs;
        _syncActiveMediaItem();
        _broadcastState(_player.playbackEvent);
      }
    });

    _appAudioService.songOrStateChanged.addListener(_onAppAudioServiceChanged);
    _appAudioService.recentPlaylistsChanged.addListener(() {
      notifyTreeChanged('recents');
      notifyTreeChanged('home');
      _notifyNativeCarPlay('reloadRecents');
    });
    _onAppAudioServiceChanged();
  }

  void _onAppAudioServiceChanged() {
    _updateQueue();
    _syncActiveMediaItem();
    _broadcastState(_player.playbackEvent);
  }

  void _updateQueue() {
    final queueSongs = _appAudioService.queue;
    final sig = queueSongs.map((s) => s.songId ?? '').join(',');
    if (sig == _lastQueueSignature) return;
    _lastQueueSignature = sig;

    final List<MediaItem> queueItems = [];
    for (int i = 0; i < queueSongs.length; i++) {
      final song = queueSongs[i];
      queueItems.add(
        MediaItem(
          id: 'queue_${i}_${song.songId ?? i}',
          album: song.categoryName ?? 'Unknown Album',
          title: song.audioName ?? 'Unknown Title',
          artist: song.displaySubtitle,
          artUri: _safeArtUri(song.imageUrl),
          duration: _parseSongDuration(song),
          extras: {'url': song.audioUrl},
        ),
      );
    }
    queue.add(queueItems);
  }

  static const MediaControl _closeControl = MediaControl(
    androidIcon: 'drawable/ic_close',
    label: 'Close',
    action: MediaAction.stop,
  );

  void _broadcastState(PlaybackEvent event) {
    final bool isAdPlaying = _appAudioService.isAdPlaying;
    final adController = _appAudioService.adVideoController;
    final bool isIos = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    
    final rawPlaying = isAdPlaying 
        ? (adController?.value.isPlaying ?? false) 
        : _player.playing;
    final playing = isIos
        ? (rawPlaying || (!isAdPlaying && _appAudioService.isBufferingOrLoading))
        : rawPlaying;

    playbackState.add(playbackState.value.copyWith(
      controls: isAdPlaying
          ? [
              if (playing) MediaControl.pause else MediaControl.play,
              if (!isIos) _closeControl,
            ]
          : [
              MediaControl.skipToPrevious,
              if (playing) MediaControl.pause else MediaControl.play,
              if (!isIos) _closeControl,
              MediaControl.skipToNext,
            ],
      systemActions: {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.playPause,
        if (!isIos) MediaAction.stop,
        MediaAction.skipToNext,
        MediaAction.skipToPrevious,
      },
      androidCompactActionIndices: const [0, 1, 3],
      processingState: isAdPlaying
          ? (adController?.value.isBuffering ?? false 
              ? AudioProcessingState.buffering 
              : AudioProcessingState.ready)
          : (const {
              ProcessingState.idle: AudioProcessingState.idle,
              ProcessingState.loading: AudioProcessingState.loading,
              ProcessingState.buffering: AudioProcessingState.buffering,
              ProcessingState.ready: AudioProcessingState.ready,
              ProcessingState.completed: AudioProcessingState.completed,
            }[_player.processingState] ?? AudioProcessingState.idle),
      playing: playing,
      updatePosition: isAdPlaying 
          ? (adController?.value.position ?? Duration.zero) 
          : _player.position,
      bufferedPosition: isAdPlaying 
          ? (adController?.value.buffered.isNotEmpty == true
              ? adController!.value.buffered.last.end 
              : Duration.zero)
          : _player.bufferedPosition,
      speed: isAdPlaying ? 1.0 : _player.speed,
      queueIndex: isAdPlaying ? null : event.currentIndex,
      repeatMode: const {
        LoopMode.off: AudioServiceRepeatMode.none,
        LoopMode.one: AudioServiceRepeatMode.one,
        LoopMode.all: AudioServiceRepeatMode.all,
      }[_player.loopMode] ?? AudioServiceRepeatMode.none,
      shuffleMode: _player.shuffleModeEnabled 
          ? AudioServiceShuffleMode.all 
          : AudioServiceShuffleMode.none,
    ));
    _pushNativeNowPlaying();
  }

  @override
  Future<void> setShuffleMode(AudioServiceShuffleMode shuffleMode) async {
    final enabled = shuffleMode == AudioServiceShuffleMode.all;
    await _player.setShuffleModeEnabled(enabled);
  }

  @override
  Future<void> setRepeatMode(AudioServiceRepeatMode repeatMode) async {
    LoopMode loopMode;
    switch (repeatMode) {
      case AudioServiceRepeatMode.none:
        loopMode = LoopMode.off;
        break;
      case AudioServiceRepeatMode.one:
        loopMode = LoopMode.one;
        break;
      case AudioServiceRepeatMode.all:
      case AudioServiceRepeatMode.group:
        loopMode = LoopMode.all;
        break;
    }
    await _player.setLoopMode(loopMode);
  }

  @override
  Future<void> play() => _appAudioService.play();

  @override
  Future<void> pause() => _appAudioService.pause();

  @override
  Future<void> seek(Duration position) async {
    await _appAudioService.seek(position);
    _syncActiveMediaItem();
    _broadcastState(_player.playbackEvent);
  }

  @override
  Future<void> stop() => _appAudioService.pause();

  @override
  Future<void> skipToNext() => _appAudioService.skipToNext();

  @override
  Future<void> skipToPrevious() => _appAudioService.skipToPrevious();

  final Map<String, ArtistCategory> _cachedAutoCategories = {};
  final Map<String, List<AudioModel>> _cachedQuerySongs = {};
  final Map<String, BehaviorSubject<Map<String, dynamic>>> _childrenSubjects = {};

  String _activeSearchQuery = '';
  List<AudioModel> _activeSearchSongs = [];
  List<ArtistCategory> _activeSearchPlaylists = [];

  static const String _groupTitleHint =
      'android.media.browse.CONTENT_STYLE_GROUP_TITLE_HINT';
  static const String _browsableHint =
      'android.media.browse.CONTENT_STYLE_BROWSABLE_HINT';
  static const String _playableHint =
      'android.media.browse.CONTENT_STYLE_PLAYABLE_HINT';

  @override
  ValueStream<Map<String, dynamic>> subscribeToChildren(String parentMediaId) {
    return _childrenSubjects
        .putIfAbsent(
          parentMediaId,
          () => BehaviorSubject<Map<String, dynamic>>.seeded(const {}),
        )
        .stream;
  }

  void notifyTreeChanged(String parentMediaId) {
    _childrenSubjects[parentMediaId]?.add(<String, dynamic>{});
  }

  void updateActiveSearch(
    String query,
    List<AudioModel> songs,
    List<ArtistCategory> playlists,
  ) {
    _activeSearchQuery = query.trim();
    _activeSearchSongs = List<AudioModel>.from(songs);
    _activeSearchPlaylists = List<ArtistCategory>.from(playlists);
    for (final p in playlists) {
      final cid = p.categoryId ?? '';
      if (cid.isNotEmpty) {
        _cachedAutoCategories[cid] = p;
      }
    }
    notifyTreeChanged('search');
  }

  void notifyRecentSearchesChanged() {
    notifyTreeChanged('search');
    _notifyNativeCarPlay('reloadRecentSearches');
  }

  static const String _singleItemHint =
      'android.media.browse.CONTENT_STYLE_SINGLE_ITEM_HINT';

  Uri? _safeArtUri(String? raw) {
    return app_audio.AudioService.normalizeArtUri(raw);
  }

  String _categorySubtitle(ArtistCategory cat) {
    if (cat.songs.isNotEmpty) {
      final first = cat.songs.first;
      for (final candidate in [
        first.musicDirector,
        first.singerName,
        first.actorName,
      ]) {
        if (candidate != null && candidate.trim().isNotEmpty) {
          return candidate.trim();
        }
      }
      return '${cat.songs.length} Songs';
    }
    return 'Playlist';
  }

  Future<List<ArtistCategory>> _fetchLocalRecentCategories() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRecent = prefs.getString('offline_recent_playlists');
      if (cachedRecent != null && cachedRecent.isNotEmpty) {
        final decoded = json.decode(cachedRecent) as List;
        final list = decoded.map((c) => ArtistCategory.fromJson(c)).toList();
        for (final cat in list) {
          final cid = cat.categoryId ?? '';
          if (cid.isNotEmpty) _cachedAutoCategories[cid] = cat;
        }
        return list;
      }
    } catch (_) {}
    return [];
  }

  Future<List<PlaylistSection>> _fetchAutoHomeSections() async {
    try {
      final localRecent = await _fetchLocalRecentCategories();
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      final headers = <String, String>{};
      if (token.isNotEmpty) {
        headers['Authorization'] =
            token.startsWith('Bearer ') ? token : 'Bearer $token';
      }
      List<PlaylistSection> sections = [];
      final response = await http
          .get(Uri.parse('http://aruvi.thirai.net/api/home'), headers: headers)
          .timeout(const Duration(seconds: 8));
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final homeResponse = HomeResponse.fromJson(data);
        sections = homeResponse.sections;
        sections.removeWhere(
          (s) => s.sectionTitle?.toLowerCase().contains('recently played') ?? false,
        );
        for (final sec in sections) {
          for (final cat in sec.categories) {
            final cid = cat.categoryId ?? '';
            if (cid.isNotEmpty) _cachedAutoCategories[cid] = cat;
          }
        }
      }

      if (localRecent.isNotEmpty) {
        sections.insert(
          0,
          PlaylistSection(
            sectionTitle: 'Recently Played',
            categories: localRecent.take(6).toList(),
            layoutType: 3,
          ),
        );
      }
      return sections;
    } catch (e) {
      debugPrint('Android Auto home sections error: $e');
      return [];
    }
  }

  Future<List<AudioModel>> _resolvePlaylistSongs(String cid) async {
    if (cid == '__liked__') {
      return await DatabaseService().getLikedSongs();
    }
    final cached = _cachedAutoCategories[cid]?.songs ?? <AudioModel>[];
    if (cached.isNotEmpty) return cached;
    if (cid.startsWith('custom_') || cid.startsWith('dj_')) {
      return await DatabaseService().getCustomPlaylistSongs(cid);
    }
    if (cid.startsWith('cpl_')) {
      final details = await CollabApiService.getPlaylistDetails(cid);
      if (details['status'] == true && details['songs'] is List) {
        return (details['songs'] as List)
            .map((s) => AudioModel.fromJson(Map<String, dynamic>.from(s as Map)))
            .toList();
      }
    }
    final cleanId = cid.replaceAll('cat_', '');
    return await DatabaseService().getCategorySongs(cleanId);
  }

  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) async {
    try {
      _refreshCarSessionOnReentry();
      if (parentMediaId == AudioService.recentRootId) {
        final current = _appAudioService.currentSong;
        if (current != null && (current.songId ?? '').isNotEmpty) {
          return [
            MediaItem(
              id: 'play_recent_${current.songId}',
              title: current.audioName ?? 'Unknown Title',
              artist: current.displaySubtitle,
              artUri: _safeArtUri(current.imageUrl),
              playable: true,
            ),
          ];
        }
        final recentSongs = await DatabaseService().getRecentlyPlayedSongs();
        if (recentSongs.isNotEmpty) {
          final s = recentSongs.first;
          if ((s.songId ?? '').isNotEmpty) {
            return [
              MediaItem(
                id: 'play_recent_${s.songId}',
                title: s.audioName ?? 'Unknown Title',
                artist: s.displaySubtitle,
                artUri: _safeArtUri(s.imageUrl),
                playable: true,
              ),
            ];
          }
        }
        return [];
      } else if (parentMediaId == AudioService.browsableRootId) {
        return [
          MediaItem(
            id: 'home',
            title: 'Home',
            artUri: Uri.parse('android.resource://com.example.aruviflutter/drawable/ic_auto_home'),
            playable: false,
            extras: const {
              _browsableHint: 2,
              _playableHint: 1,
            },
          ),
          MediaItem(
            id: 'recents',
            title: 'Recents',
            artUri: Uri.parse('android.resource://com.example.aruviflutter/drawable/ic_auto_recents'),
            playable: false,
            extras: const {
              _browsableHint: 2,
              _playableHint: 1,
            },
          ),
          MediaItem(
            id: 'search',
            title: 'Browse',
            artUri: Uri.parse('android.resource://com.example.aruviflutter/drawable/ic_auto_search'),
            playable: false,
            extras: const {
              _browsableHint: 2,
              _playableHint: 1,
            },
          ),
          MediaItem(
            id: 'library',
            title: 'Library',
            artUri: Uri.parse('android.resource://com.example.aruviflutter/drawable/ic_auto_library'),
            playable: false,
            extras: const {
              _browsableHint: 2,
              _playableHint: 1,
            },
          ),
        ];
      } else if (parentMediaId == 'home') {
        final sections = await _fetchAutoHomeSections();
        final List<MediaItem> items = [];
        for (final sec in sections) {
          final header = sec.sectionTitle ?? 'Playlists';
          for (final cat in sec.categories) {
            final cid = cat.categoryId ?? '';
            if (cid.isEmpty) continue;
            final coverUrl = cat.categoryImage ??
                (cat.songs.isNotEmpty ? cat.songs.first.imageUrl : null);
            items.add(
              MediaItem(
                id: 'auto_cat_${header.hashCode}_$cid',
                title: cat.categoryName ?? 'Playlist',
                artist: _categorySubtitle(cat),
                artUri: _safeArtUri(coverUrl),
                playable: false,
                extras: {
                  _groupTitleHint: header,
                  _singleItemHint: 2,
                  _browsableHint: 2,
                  _playableHint: 1,
                },
              ),
            );
          }
        }
        return items;
      } else if (parentMediaId == 'recents') {
        final List<MediaItem> items = [];
        final recentCats = await _fetchLocalRecentCategories();
        for (final cat in recentCats.take(18)) {
          final cid = cat.categoryId ?? '';
          if (cid.isEmpty) continue;
          final coverUrl = cat.categoryImage ??
              (cat.songs.isNotEmpty ? cat.songs.first.imageUrl : null);
          items.add(
            MediaItem(
              id: 'auto_cat_rec_$cid',
              title: cat.categoryName ?? 'Playlist',
              artist: _categorySubtitle(cat),
              artUri: _safeArtUri(coverUrl),
              playable: false,
              extras: const {
                _groupTitleHint: 'Recently Played',
                _singleItemHint: 2,
                _browsableHint: 2,
                _playableHint: 1,
              },
            ),
          );
        }
        final recentSongs = await DatabaseService().getRecentlyPlayedSongs();
        for (final s in recentSongs.take(20)) {
          final sid = s.songId ?? '';
          if (sid.isEmpty) continue;
          items.add(
            MediaItem(
              id: 'play_recent_$sid',
              title: s.audioName ?? 'Unknown Title',
              artist: s.displaySubtitle,
              artUri: _safeArtUri(s.imageUrl),
              playable: true,
              extras: const {
                _groupTitleHint: 'Recently Played Songs',
                _singleItemHint: 1,
              },
            ),
          );
        }
        return items;
      } else if (parentMediaId == 'library') {
        final List<MediaItem> items = [];
        final liked = await DatabaseService().getLikedSongs();
        items.add(
          MediaItem(
            id: 'auto_cat_lib___liked__',
            title: 'Your Likes',
            artist: '${liked.length} Songs',
            artUri: liked.isNotEmpty ? _safeArtUri(liked.first.imageUrl) : null,
            playable: false,
            extras: const {
              _groupTitleHint: 'Library',
              _singleItemHint: 2,
              _browsableHint: 2,
              _playableHint: 1,
            },
          ),
        );

        final customPlaylists = await DatabaseService().getCustomPlaylists();
        for (final p in customPlaylists) {
          final pid = (p['playlistId'] ?? p['id'] ?? '').toString();
          if (pid.isEmpty) continue;
          items.add(
            MediaItem(
              id: 'auto_cat_lib_$pid',
              title: p['name']?.toString() ?? 'Playlist',
              artist: 'Playlist',
              artUri: _safeArtUri(p['imageUrl']?.toString()),
              playable: false,
              extras: const {
                _groupTitleHint: 'Library',
                _singleItemHint: 2,
                _browsableHint: 2,
                _playableHint: 1,
              },
            ),
          );
        }

        try {
          final collabRes = await CollabApiService.getMyPlaylists();
          if (collabRes['status'] == true && collabRes['playlists'] is List) {
            for (final raw in (collabRes['playlists'] as List)) {
              if (raw is! Map) continue;
              final pid = raw['id']?.toString() ?? '';
              if (pid.isEmpty) continue;
              items.add(
                MediaItem(
                  id: 'auto_cat_lib_$pid',
                  title: raw['name']?.toString() ?? 'Shared Room',
                  artist: '${raw['songCount'] ?? 0} Songs',
                  artUri: _safeArtUri(raw['imageUrl']?.toString()),
                  playable: false,
                  extras: const {
                    _groupTitleHint: 'Shared & Listen Together',
                    _singleItemHint: 2,
                    _browsableHint: 2,
                    _playableHint: 1,
                  },
                ),
              );
            }
          }
        } catch (_) {}

        return items;
      } else if (parentMediaId == 'search') {
        final List<MediaItem> items = [];

        if (_activeSearchQuery.isNotEmpty) {
          final groupTitle = 'Results for "$_activeSearchQuery"';
          for (final p in _activeSearchPlaylists) {
            final cid = p.categoryId ?? '';
            if (cid.isEmpty) continue;
            _cachedAutoCategories[cid] = p;
            final coverUrl = p.categoryImage ??
                (p.songs.isNotEmpty ? p.songs.first.imageUrl : null);
            items.add(
              MediaItem(
                id: 'auto_cat_search_$cid',
                title: p.categoryName ?? 'Playlist',
                artist: _categorySubtitle(p),
                artUri: _safeArtUri(coverUrl),
                playable: false,
                extras: {
                  _groupTitleHint: groupTitle,
                  _singleItemHint: 2,
                  _browsableHint: 2,
                  _playableHint: 1,
                },
              ),
            );
          }
          for (final s in _activeSearchSongs) {
            final sid = s.songId ?? '';
            if (sid.isEmpty) continue;
            items.add(
              MediaItem(
                id: 'play_active_song_$sid',
                title: s.audioName ?? 'Unknown Title',
                artist: s.displaySubtitle,
                artUri: _safeArtUri(s.imageUrl),
                playable: true,
                extras: {
                  _groupTitleHint: groupTitle,
                  _singleItemHint: 1,
                },
              ),
            );
          }
          if (_activeSearchPlaylists.isEmpty && _activeSearchSongs.isEmpty) {
            items.add(
              MediaItem(
                id: 'no_active_results',
                title: 'No results found',
                playable: false,
                extras: {
                  _groupTitleHint: groupTitle,
                  _singleItemHint: 1,
                },
              ),
            );
          }
        }

        final recentQueries = await _handleGetRecentSearches();
        if (recentQueries.isNotEmpty) {
          for (final q in recentQueries) {
            items.add(
              MediaItem(
                id: 'recent_query_$q',
                title: q,
                artist: 'Recent Search',
                playable: false,
                extras: const {
                  _groupTitleHint: 'Recent Searches',
                  _singleItemHint: 1,
                  _browsableHint: 2,
                  _playableHint: 1,
                },
              ),
            );
          }
        }

        // Also include Browse categories when no active query is typed
        if (_activeSearchQuery.isEmpty) {
          final sections = await _fetchAutoHomeSections();
          for (final sec in sections) {
            final header = sec.sectionTitle ?? 'Browse';
            for (final cat in sec.categories) {
              final cid = cat.categoryId ?? '';
              if (cid.isEmpty) continue;
              final coverUrl = cat.categoryImage ??
                  (cat.songs.isNotEmpty ? cat.songs.first.imageUrl : null);
              items.add(
                MediaItem(
                  id: 'auto_cat_br_${header.hashCode}_$cid',
                  title: cat.categoryName ?? 'Playlist',
                  artist: _categorySubtitle(cat),
                  artUri: _safeArtUri(coverUrl),
                  playable: false,
                  extras: {
                    _groupTitleHint: header,
                    _singleItemHint: 2,
                    _browsableHint: 2,
                    _playableHint: 1,
                  },
                ),
              );
            }
          }
        }

        return items;
      } else if (parentMediaId.startsWith('recent_query_')) {
        final q = parentMediaId.replaceFirst('recent_query_', '');
        return await search(q);
      } else if (parentMediaId.startsWith('auto_cat_')) {
        String withoutPrefix = parentMediaId.replaceFirst('auto_cat_', '');
        if (withoutPrefix.startsWith('br_')) {
          withoutPrefix = withoutPrefix.replaceFirst('br_', '');
        }
        final sepIdx = withoutPrefix.indexOf('_');
        final cid = sepIdx >= 0
            ? withoutPrefix.substring(sepIdx + 1)
            : withoutPrefix;
        final songs = await _resolvePlaylistSongs(cid);
        if (songs.isEmpty) return [];
        final playlistTitle = cid == '__liked__'
            ? 'Your Likes'
            : (_cachedAutoCategories[cid]?.categoryName ?? songs.first.categoryName ?? 'Playlist');
        return [
          MediaItem(
            id: 'play_all_cat_$cid',
            title: 'Play All',
            artist: '${songs.length} ${songs.length == 1 ? 'Song' : 'Songs'} • $playlistTitle',
            album: playlistTitle,
            artUri: Uri.parse('android.resource://com.example.aruviflutter/drawable/ic_auto_play'),
            playable: true,
            extras: const {
              _singleItemHint: 1,
            },
          ),
          ...songs.map((song) => MediaItem(
            id: 'play_cat_${cid}__${song.songId}',
            title: song.audioName ?? 'Unknown Title',
            artist: song.displaySubtitle,
            album: playlistTitle,
            artUri: _safeArtUri(song.imageUrl ?? _cachedAutoCategories[cid]?.categoryImage),
            playable: true,
            extras: const {
              _singleItemHint: 1,
            },
          )),
        ];
      }
      return [];
    } catch (e) {
      debugPrint('CarPlay getChildren Error: $e');
      return [];
    }
  }

  @override
  Future<List<MediaItem>> search(String query, [Map<String, dynamic>? extras]) async {
    try {
      final trimmed = query.trim();
      if (trimmed.isEmpty) return [];
      final results = await DatabaseService().searchApi(trimmed);
      final songs = results['songs'] as List<AudioModel>? ?? [];
      final playlists = results['playlists'] as List<ArtistCategory>? ?? [];
      _cachedQuerySongs[trimmed] = songs;

      final groupTitle = 'Results for "$trimmed"';
      final List<MediaItem> items = [];

      for (final p in playlists) {
        final cid = p.categoryId ?? '';
        if (cid.isEmpty) continue;
        _cachedAutoCategories[cid] = p;
        final coverUrl = p.categoryImage ??
            (p.songs.isNotEmpty ? p.songs.first.imageUrl : null);
        items.add(
          MediaItem(
            id: 'auto_cat_q_$cid',
            title: p.categoryName ?? 'Playlist',
            artist: _categorySubtitle(p),
            artUri: _safeArtUri(coverUrl),
            playable: false,
            extras: {
              _groupTitleHint: groupTitle,
              _singleItemHint: 2,
              _browsableHint: 2,
              _playableHint: 1,
            },
          ),
        );
      }

      for (final s in songs) {
        final sid = s.songId ?? '';
        if (sid.isEmpty) continue;
        items.add(
          MediaItem(
            id: 'play_query_${trimmed}__$sid',
            title: s.audioName ?? 'Unknown Title',
            artist: s.displaySubtitle,
            artUri: _safeArtUri(s.imageUrl),
            playable: true,
            extras: {
              _groupTitleHint: groupTitle,
              _singleItemHint: 1,
            },
          ),
        );
      }

      return items;
    } catch (e) {
      debugPrint('CarPlay search Error: $e');
      return [];
    }
  }

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    try {
      if (mediaId.startsWith('play_all_cat_')) {
        final cid = mediaId.replaceFirst('play_all_cat_', '');
        final songs = await _resolvePlaylistSongs(cid);
        if (songs.isNotEmpty) {
          await _player.setShuffleModeEnabled(false);
          await _appAudioService.playSongs(
            songs,
            initialIndex: 0,
            playlistName: cid == '__liked__'
                ? 'Your Likes'
                : (_cachedAutoCategories[cid]?.categoryName ?? 'Aruvi'),
            playlistId: cid == '__liked__' ? null : cid,
          );
        }
      } else if (mediaId.startsWith('play_cat_')) {
        final rest = mediaId.replaceFirst('play_cat_', '');
        final splitIdx = rest.indexOf('__');
        if (splitIdx > 0) {
          final cid = rest.substring(0, splitIdx);
          final songId = rest.substring(splitIdx + 2);
          final songs = await _resolvePlaylistSongs(cid);
          if (songs.isNotEmpty) {
            final idx = songs.indexWhere((s) => s.songId == songId);
            await _appAudioService.playSongs(
              songs,
              initialIndex: idx >= 0 ? idx : 0,
              playlistName: cid == '__liked__'
                  ? 'Your Likes'
                  : (_cachedAutoCategories[cid]?.categoryName ?? 'Aruvi'),
              playlistId: cid == '__liked__' ? null : cid,
            );
          }
        }
      } else if (mediaId.startsWith('play_recent_')) {
        final songId = mediaId.replaceFirst('play_recent_', '');
        final recentSongs = await DatabaseService().getRecentlyPlayedSongs();
        if (recentSongs.isNotEmpty) {
          final idx = recentSongs.indexWhere((s) => s.songId == songId);
          await _appAudioService.playSongs(
            recentSongs,
            initialIndex: idx >= 0 ? idx : 0,
            playlistName: 'Recently Played',
          );
        }
      } else if (mediaId.startsWith('play_active_song_')) {
        final songId = mediaId.replaceFirst('play_active_song_', '');
        if (_activeSearchSongs.isNotEmpty) {
          final idx = _activeSearchSongs.indexWhere((s) => s.songId == songId);
          await _appAudioService.playSongs(
            _activeSearchSongs,
            initialIndex: idx >= 0 ? idx : 0,
            playlistName: _activeSearchQuery.isNotEmpty
                ? 'Search: $_activeSearchQuery'
                : 'Search Results',
          );
        } else {
          await _handlePlaySong(songId, _activeSearchQuery);
        }
      } else if (mediaId.startsWith('play_query_')) {
        final rest = mediaId.replaceFirst('play_query_', '');
        final splitIdx = rest.indexOf('__');
        if (splitIdx > 0) {
          final q = rest.substring(0, splitIdx);
          final songId = rest.substring(splitIdx + 2);
          final cached = _cachedQuerySongs[q] ?? <AudioModel>[];
          if (cached.isNotEmpty) {
            final idx = cached.indexWhere((s) => s.songId == songId);
            await _appAudioService.playSongs(
              cached,
              initialIndex: idx >= 0 ? idx : 0,
              playlistName: 'Search: $q',
            );
          } else {
            await _handlePlaySong(songId, q);
          }
        }
      }
    } catch (e) {
      debugPrint('CarPlay playFromMediaId Error: $e');
    }
  }

  @override
  Future<void> playFromSearch(String query, [Map<String, dynamic>? extras]) async {
    try {
      if (query.trim().isEmpty) {
        final secs = await _fetchAutoHomeSections();
        for (final sec in secs) {
          for (final cat in sec.categories) {
            if (cat.songs.isNotEmpty) {
              await _appAudioService.playSongs(
                cat.songs,
                initialIndex: 0,
                playlistName: cat.categoryName ?? 'Aruvi',
                playlistId: cat.categoryId,
              );
              return;
            }
          }
        }
        return;
      }
      final results = await DatabaseService().searchApi(query.trim());
      final songs = results['songs'] as List<AudioModel>? ?? [];
      if (songs.isNotEmpty) {
        await _appAudioService.playSongs(
          songs,
          initialIndex: 0,
          playlistName: query.trim(),
        );
      }
    } catch (e) {
      debugPrint('CarPlay playFromSearch Error: $e');
    }
  }
}

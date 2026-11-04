import 'package:audio_service/audio_service.dart';
import 'package:just_audio/just_audio.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'audio_service.dart' as app_audio;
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
  final app_audio.AudioService _appAudioService;
  late final AudioPlayer _player;
  
  bool _initialized = false;
  static const _channel = MethodChannel('com.saalai.salaimusicapp/carplay');

  CarPlayAudioHandler(this._appAudioService) {
    _player = _appAudioService.player;
    _init();
    _setupMethodChannel();
  }

  void _setupMethodChannel() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'getHomeData':
          return await _handleGetHomeData();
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
          await _handlePlaySong(songId, playlistId);
          return true;
        default:
          throw PlatformException(
            code: 'Unimplemented',
            details: 'Method ${call.method} not implemented',
          );
      }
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
      final prefs = await SharedPreferences.getInstance();
      
      // Load local recently played playlists first
      List<ArtistCategory> localRecent = [];
      final cachedRecent = prefs.getString('offline_recent_playlists');
      if (cachedRecent != null && cachedRecent.isNotEmpty) {
        try {
          final decoded = json.decode(cachedRecent) as List;
          localRecent = decoded.map((c) => ArtistCategory.fromJson(c)).toList();
        } catch (e) {
          // ignore
        }
      }

      // Fetch from home API
      final token = prefs.getString('access_token') ?? '';
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      final response = await http.get(
        Uri.parse('http://aruvi.thirai.net/api/home'),
        headers: {'Authorization': authHeader},
      );

      List<PlaylistSection> sections = [];
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final homeResponse = HomeResponse.fromJson(data);
        sections = homeResponse.sections;
        sections.removeWhere((s) => s.sectionTitle?.toLowerCase().contains('recently played') ?? false);
      }

      // Add local recently played (max 6)
      if (localRecent.isNotEmpty) {
        sections.insert(0, PlaylistSection(
          sectionTitle: 'Recently Played',
          categories: localRecent.take(6).toList(),
          layoutType: 3,
        ));
      }

      if (sections.isEmpty) {
        return await _handleGetHomeDataFallback();
      }

      final List<Map<String, dynamic>> carPlaySections = [];
      for (var section in sections) {
        final List<Map<String, dynamic>> items = [];
        for (var cat in section.categories) {
          items.add({
            'playlistId': cat.categoryId ?? '',
            'title': cat.categoryName ?? 'Playlist',
            'subtitle': cat.songs.isNotEmpty ? '${cat.songs.length} Songs Added' : 'Playlist',
            'imageUrl': cat.categoryImage ?? '',
          });
        }
        if (items.isNotEmpty) {
          carPlaySections.add({
            'title': section.sectionTitle ?? 'Playlists',
            'items': items,
          });
        }
      }

      return {'sections': carPlaySections};
    } catch (e) {
      debugPrint('CarPlay MethodChannel getHomeData error: $e. Using fallback.');
      return await _handleGetHomeDataFallback();
    }
  }

  Future<Map<String, dynamic>> _handleGetHomeDataFallback() async {
    try {
      final db = DatabaseService();
      
      // Recently Played Fallback
      final recent = await db.getRecentlyPlayedSongs();
      final recentMap = recent.map((s) => {
        'songId': s.songId ?? '',
        'playlistId': '',
        'title': s.audioName ?? 'Unknown Title',
        'subtitle': s.categoryName ?? 'Recent',
        'imageUrl': s.imageUrl ?? '',
      }).toList();

      // Playlists Fallback
      final playlists = await db.getCustomPlaylists();
      final playlistsMap = playlists.map((p) => {
        'playlistId': p['playlistId'] ?? '',
        'title': p['name'] ?? 'Playlist',
        'subtitle': 'Playlist',
        'imageUrl': p['imageUrl'] ?? '',
      }).toList();

      final List<Map<String, dynamic>> sections = [];
      if (recentMap.isNotEmpty) {
        sections.add({
          'title': 'Recently Played (Songs)',
          'items': recentMap,
        });
      }
      if (playlistsMap.isNotEmpty) {
        sections.add({
          'title': 'My Playlists',
          'items': playlistsMap,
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
      final db = DatabaseService();
      List<AudioModel> songs = [];
      if (playlistId.startsWith('custom_')) {
        songs = await db.getCustomPlaylistSongs(playlistId);
      } else {
        final cleanCatId = playlistId.replaceAll('cat_', '');
        songs = await db.getCategorySongs(cleanCatId);
      }
      return songs.map((s) => {
        'songId': s.songId ?? '',
        'title': s.audioName ?? 'Unknown Title',
        'subtitle': s.categoryName ?? 'Playlist',
        'imageUrl': s.imageUrl ?? '',
      }).toList();
    } catch (e) {
      debugPrint('CarPlay MethodChannel getPlaylistSongs error: $e');
      return [];
    }
  }

  Future<List<Map<String, dynamic>>> _handleSearch(String query) async {
    try {
      if (query.trim().isEmpty) return [];
      final results = await DatabaseService().searchApi(query);
      final songs = results['songs'] as List<AudioModel>? ?? [];
      final playlists = results['playlists'] as List<ArtistCategory>? ?? [];
      
      final List<Map<String, dynamic>> items = [];
      
      // Add matching songs
      for (var s in songs) {
        items.add({
          'songId': s.songId ?? '',
          'title': s.audioName ?? 'Unknown Title',
          'subtitle': s.categoryName ?? 'Song',
          'imageUrl': s.imageUrl ?? '',
          'isPlaylist': false,
        });
      }
      
      // Add matching playlists
      for (var p in playlists) {
        items.add({
          'songId': p.categoryId ?? '',
          'title': p.categoryName ?? 'Playlist',
          'subtitle': 'Playlist',
          'imageUrl': p.categoryImage ?? '',
          'isPlaylist': true,
        });
      }
      
      return items;
    } catch (e) {
      debugPrint('CarPlay MethodChannel search error: $e');
      return [];
    }
  }

  Future<void> _handlePlaySong(String songId, String? playlistId) async {
    try {
      final db = DatabaseService();
      
      if (playlistId != null && playlistId.isNotEmpty) {
        List<AudioModel> songs = [];
        if (playlistId.startsWith('custom_')) {
          songs = await db.getCustomPlaylistSongs(playlistId);
        } else if (playlistId.startsWith('cat_') || int.tryParse(playlistId.replaceAll('cat_', '')) != null) {
          final cleanCatId = playlistId.replaceAll('cat_', '');
          songs = await db.getCategorySongs(cleanCatId);
        } else {
          final results = await db.searchApi(playlistId);
          songs = results['songs'] as List<AudioModel>? ?? [];
        }
        
        if (songs.isNotEmpty) {
          final index = songs.indexWhere((s) => s.songId == songId);
          if (index >= 0) {
            await _appAudioService.playSongs(
              songs,
              initialIndex: index,
            );
            return;
          }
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
      if (song == null) {
        song = await db.getDownload(songId);
      }
      
      if (song != null) {
        await _appAudioService.playSongs([song], initialIndex: 0, playlistName: 'Search Results');
      } else {
        // Fallback: If we don't have it locally, run an API search to find the song
        final results = await db.searchApi(songId);
        final apiSongs = results['songs'] as List<AudioModel>? ?? [];
        if (apiSongs.isNotEmpty) {
          final songFromApi = apiSongs.firstWhere((s) => s.songId == songId, orElse: () => apiSongs.first);
          await _appAudioService.playSongs([songFromApi], initialIndex: 0, playlistName: 'Search Results');
        }
      }
    } catch (e) {
      debugPrint('CarPlay MethodChannel playSong error: $e');
    }
  }

  void _init() {
    if (_initialized) return;
    _initialized = true;

    // Broadcast playback state changes from just_audio
    _player.playbackEventStream.listen(_broadcastState);
    _player.playerStateStream.listen((_) => _broadcastState(_player.playbackEvent));
    
    // Broadcast current media item changes
    _player.sequenceStateStream.listen((sequenceState) {
      if (sequenceState == null) return;
      if (!_appAudioService.isAdPlaying) {
        final currentItem = sequenceState.currentSource;
        if (currentItem != null && currentItem.tag is MediaItem) {
          mediaItem.add(currentItem.tag as MediaItem);
        }
      }
    });

    // Dynamically update duration of the current mediaItem as soon as just_audio resolves it
    _player.durationStream.listen((duration) {
      if (duration != null && !_appAudioService.isAdPlaying) {
        final current = mediaItem.value;
        if (current != null && (current.duration == null || current.duration != duration)) {
          mediaItem.add(current.copyWith(duration: duration));
        }
      }
    });

    _appAudioService.addListener(_onAppAudioServiceChanged);
    _onAppAudioServiceChanged();
  }

  void _onAppAudioServiceChanged() {
    _updateQueue();
    
    if (_appAudioService.isAdPlaying) {
      final ad = _appAudioService.currentAd;
      final adController = _appAudioService.adVideoController;
      
      final media = MediaItem(
        id: 'ad_${ad?.id ?? "0"}',
        album: 'Advertisement',
        title: ad?.adTitle ?? 'Sponsored Advertisement',
        artist: 'Sponsor',
        duration: adController?.value.duration,
        artUri: ad?.imageUrl != null && ad!.imageUrl.isNotEmpty ? Uri.parse(ad.imageUrl) : null,
      );
      
      if (mediaItem.value?.id != media.id) {
        mediaItem.add(media);
      }
    } else {
      final currentItem = _player.sequenceState?.currentSource;
      if (currentItem != null && currentItem.tag is MediaItem) {
        final currentMedia = currentItem.tag as MediaItem;
        if (mediaItem.value?.id != currentMedia.id) {
          mediaItem.add(currentMedia);
        }
      }
    }
    
    _broadcastState(_player.playbackEvent);
  }

  void _updateQueue() {
    final queueItems = _appAudioService.queue.map((song) {
      Duration? songDuration;
      if (song.durationInMillis != null && song.durationInMillis! > 0) {
        songDuration = Duration(milliseconds: song.durationInMillis!);
      } else if (song.duration != null && song.duration!.isNotEmpty) {
        final parts = song.duration!.split(':');
        if (parts.length == 2) {
          final minutes = int.tryParse(parts[0]) ?? 0;
          final seconds = int.tryParse(parts[1]) ?? 0;
          songDuration = Duration(minutes: minutes, seconds: seconds);
        } else if (parts.length == 3) {
          final hours = int.tryParse(parts[0]) ?? 0;
          final minutes = int.tryParse(parts[1]) ?? 0;
          final seconds = int.tryParse(parts[2]) ?? 0;
          songDuration = Duration(hours: hours, minutes: minutes, seconds: seconds);
        }
      }
      return MediaItem(
        id: song.songId ?? '',
        album: song.categoryName ?? 'Unknown Album',
        title: song.audioName ?? 'Unknown Title',
        artist: song.displaySubtitle,
        artUri: song.imageUrl != null ? Uri.parse(song.imageUrl!) : null,
        duration: songDuration,
        extras: {'url': song.audioUrl},
      );
    }).toList();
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
    
    final playing = isAdPlaying 
        ? (adController?.value.isPlaying ?? false) 
        : _player.playing;

    playbackState.add(playbackState.value.copyWith(
      controls: isAdPlaying
          ? [
              if (playing) MediaControl.pause else MediaControl.play,
              _closeControl,
            ]
          : [
              MediaControl.skipToPrevious,
              if (playing) MediaControl.pause else MediaControl.play,
              _closeControl,
              MediaControl.skipToNext,
            ],
            systemActions: const {
        MediaAction.seek,
        MediaAction.seekForward,
        MediaAction.seekBackward,
        MediaAction.play,
        MediaAction.pause,
        MediaAction.playPause,
        MediaAction.stop,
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
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> stop() => _appAudioService.pause();

  @override
  Future<void> skipToNext() => _appAudioService.skipToNext();

  @override
  Future<void> skipToPrevious() => _appAudioService.skipToPrevious();

  // Implement getChildren for CarPlay/Android Auto browsable menu
  @override
  Future<List<MediaItem>> getChildren(String parentMediaId, [Map<String, dynamic>? options]) async {
    try {
      if (parentMediaId == AudioService.browsableRootId) {
        // Root Menu
        return [
          const MediaItem(
            id: 'recent',
            title: 'Recently Played',
            playable: false,
          ),
          const MediaItem(
            id: 'playlists',
            title: 'My Playlists',
            playable: false,
          ),
          const MediaItem(
            id: 'favorites',
            title: 'Favorites',
            playable: false,
          ),
        ];
      } else if (parentMediaId == 'recent') {
        // Fetch recently played songs
        final recentSongs = await DatabaseService().getRecentlyPlayedSongs();
        return recentSongs.map((song) => MediaItem(
          id: 'play_recent_${song.songId}',
          title: song.audioName ?? 'Unknown Title',
          artist: song.displaySubtitle,
          album: song.categoryName ?? 'Recent',
          artUri: song.imageUrl != null ? Uri.parse(song.imageUrl!) : null,
          playable: true,
        )).toList();
      } else if (parentMediaId == 'favorites') {
        // Fetch liked songs
        final favoriteSongs = await DatabaseService().getLikedSongs();
        return favoriteSongs.map((song) => MediaItem(
          id: 'play_favorite_${song.songId}',
          title: song.audioName ?? 'Unknown Title',
          artist: song.displaySubtitle,
          album: song.categoryName ?? 'Favorites',
          artUri: song.imageUrl != null ? Uri.parse(song.imageUrl!) : null,
          playable: true, // User taps to play
        )).toList();
      } else if (parentMediaId == 'playlists') {
        // Fetch saved playlists
        final localPlaylists = await DatabaseService().getCustomPlaylists();
        return localPlaylists.map((p) => MediaItem(
          id: 'playlist_${p['id']}',
          title: p['name'] ?? 'Playlist',
          playable: false,
        )).toList();
      } else if (parentMediaId.startsWith('playlist_')) {
        // Fetch songs for a specific playlist
        final pId = parentMediaId.replaceFirst('playlist_', '');
        final songs = await DatabaseService().getCustomPlaylistSongs(pId);
        return songs.map((song) => MediaItem(
          id: 'play_pl_${song.songId}',
          title: song.audioName ?? 'Unknown Title',
          artist: song.displaySubtitle,
          album: song.categoryName,
          artUri: song.imageUrl != null ? Uri.parse(song.imageUrl!) : null,
          playable: true,
        )).toList();
      }
      return [];
    } catch (e) {
      debugPrint('CarPlay getChildren Error: $e');
      return [];
    }
  }

  @override
  Future<void> playFromMediaId(String mediaId, [Map<String, dynamic>? extras]) async {
    // Tapped a playable item in CarPlay
    try {
      if (mediaId.startsWith('play_favorite_')) {
        final favoriteSongs = await DatabaseService().getLikedSongs();
        final songId = mediaId.replaceFirst('play_favorite_', '');
        final index = favoriteSongs.indexWhere((s) => s.songId == songId);
        if (index >= 0) {
          await _appAudioService.playSongs(favoriteSongs, initialIndex: index, playlistName: 'Favorites');
        }
      } else if (mediaId.startsWith('play_recent_')) {
        final recentSongs = await DatabaseService().getRecentlyPlayedSongs();
        final songId = mediaId.replaceFirst('play_recent_', '');
        final index = recentSongs.indexWhere((s) => s.songId == songId);
        if (index >= 0) {
          await _appAudioService.playSongs(recentSongs, initialIndex: index, playlistName: 'Recently Played');
        }
      } else if (mediaId.startsWith('play_pl_')) {
        // We might just load the whole queue from favorites if we clicked it.
      }
    } catch (e) {
      debugPrint('CarPlay playFromMediaId Error: $e');
    }
  }
}

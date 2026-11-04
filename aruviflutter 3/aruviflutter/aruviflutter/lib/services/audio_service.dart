import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../models/audio_model.dart';
import '../models/ad_model.dart';
import 'database_service.dart';

class AudioService extends ChangeNotifier {
  static final AudioService _instance = AudioService._internal();
  factory AudioService() => _instance;
  AudioService._internal() {
    _init();
  }

  final AudioPlayer _player = AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: false,
  );
  AudioPlayer get player => _player;
  VideoPlayerController? _adPlayer; // Secondary player for ads
  ConcatenatingAudioSource? _audioSource;

  /// Notifies listeners ONLY when the active song, play/pause state, queue, or mode changes
  /// (ignores high-frequency positionStream / bufferedPositionStream ticks).
  final ValueNotifier<int> songOrStateChanged = ValueNotifier<int>(0);

  void _notifySongOrStateChanged() {
    songOrStateChanged.value++;
    notifyListeners();
  }
  
  List<AudioModel> _playlist = [];
  List<AudioModel> get playlist => _playlist;
  int _currentIndex = -1;
  String? _currentPlaylistName;
  int _queuedCount = 0;
  
  int get queuedCount => _queuedCount;
  List<AudioModel> get queue {
    if (_currentIndex < 0 || _playlist.isEmpty || _queuedCount == 0) return [];
    final startIndex = _currentIndex + 1;
    final endIndex = startIndex + _queuedCount;
    if (startIndex >= _playlist.length) return [];
    return _playlist.sublist(startIndex, endIndex > _playlist.length ? _playlist.length : endIndex);
  }
  
  List<AudioModel> get upcomingPlaylist {
    if (_currentIndex < 0 || _playlist.isEmpty) return [];
    final startIndex = _currentIndex + 1 + _queuedCount;
    if (startIndex >= _playlist.length) return [];
    return _playlist.sublist(startIndex);
  }
  
  AdModel? _currentAd;
  bool isAdPlaying = false;
  
  bool _isAdPrefetching = false;
  bool _adPrefetchedAndReady = false;
  bool _isCheckingForAd = false;
  AdModel? _prefetchedAd;
  VideoPlayerController? _prefetchedAdController;
  
  AdModel? get currentAd => _currentAd;
  VideoPlayerController? get adVideoController => _adPlayer;

  InterstitialAd? _googleInterstitialAd;
  bool _isGoogleAdLoading = false;
  bool isGoogleAdsEnabled = true;

  Future<void> fetchAdSettings() async {
    try {
      final response = await http.get(
        Uri.parse('http://aruvi.thirai.net/api/ad/settings'),
      ).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data is Map && data.containsKey('googleAdsEnabled')) {
          final bool newStatus = data['googleAdsEnabled'] == true;
          if (isGoogleAdsEnabled != newStatus) {
            isGoogleAdsEnabled = newStatus;
            if (!isGoogleAdsEnabled && _googleInterstitialAd != null) {
              _googleInterstitialAd?.dispose();
              _googleInterstitialAd = null;
            }
          }
        }
        if (data['status'] == true && data.containsKey('googleAdsEnabled')) {
          final bool newStatus = data['googleAdsEnabled'] == true;
          if (isGoogleAdsEnabled != newStatus) {
            isGoogleAdsEnabled = newStatus;
            debugPrint('Google Ads enabled status updated: $isGoogleAdsEnabled');
            if (!isGoogleAdsEnabled && _googleInterstitialAd != null) {
              _googleInterstitialAd?.dispose();
              _googleInterstitialAd = null;
            }
            _notifySongOrStateChanged();
          }
        }
      }
    } catch (e) {
      debugPrint('Error fetching ad settings: $e');
    }
  }

  AudioModel? get currentSong => _currentIndex >= 0 && _currentIndex < _playlist.length ? _playlist[_currentIndex] : null;
  String? get currentPlaylistName => _currentPlaylistName;
  bool get isPlaying => isAdPlaying ? (_adPlayer?.value.isPlaying ?? false) : _player.playing;
  bool get isBufferingOrLoading =>
      !isAdPlaying &&
      (_player.processingState == ProcessingState.loading ||
          _player.processingState == ProcessingState.buffering);
  Duration get position => isAdPlaying ? (_adPlayer?.value.position ?? Duration.zero) : _player.position;
  Duration get duration => isAdPlaying ? (_adPlayer?.value.duration ?? Duration.zero) : (_player.duration ?? Duration.zero);
  
  String? adErrorMessage; // Add error message to display in UI

  Duration get bufferedPosition => isAdPlaying ? (_adPlayer != null && _adPlayer!.value.buffered.isNotEmpty ? _adPlayer!.value.buffered.last.end : Duration.zero) : _player.bufferedPosition;

  // Sleep Timer State
  Timer? _sleepTimer;
  DateTime? _sleepTimerEndTime;
  bool get isSleepTimerActive => _sleepTimer != null && _sleepTimer!.isActive;
  Duration? get sleepTimerRemaining => _sleepTimerEndTime?.difference(DateTime.now());

  // Clip Mode State
  bool _isClipModeActive = false;
  Duration _clipStartPosition = Duration.zero;
  Duration _clipDuration = const Duration(seconds: 30);
  bool get isClipModeActive => _isClipModeActive;
  Duration get clipStartPosition => _clipStartPosition;
  Duration get clipDuration => _clipDuration;

  // Repeat Mode
  LoopMode _loopMode = LoopMode.off;
  LoopMode get loopMode => _loopMode;
  bool get isRepeatOne => _loopMode == LoopMode.one;

  Future<void> toggleRepeatOne() async {
    _loopMode = _loopMode == LoopMode.off ? LoopMode.one : LoopMode.off;
    await _player.setLoopMode(_loopMode);
    _notifySongOrStateChanged();
  }

  Future<void> setClipDuration(Duration duration) async {
    _clipDuration = duration;
    _notifySongOrStateChanged();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('clip_duration_seconds', duration.inSeconds);
  }

  void _init() {
    fetchAdSettings();
    SharedPreferences.getInstance().then((prefs) {
      final savedClipDuration = prefs.getInt('clip_duration_seconds');
      if (savedClipDuration != null) {
        _clipDuration = Duration(seconds: savedClipDuration);
        _notifySongOrStateChanged();
      }
    });

    _player.playbackEventStream.listen((event) {}, onError: (Object e, StackTrace stackTrace) {
      debugPrint('Audio stream error occurred: $e');
      _player.pause();
      _notifySongOrStateChanged();
    });

    _player.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        if (currentSong != null) {
          _sendTelemetryEvent(
            eventType: 'complete',
            songId: currentSong!.songId,
            categoryId: currentSong!.categoryId,
            listenDuration: _player.duration?.inSeconds ?? 0,
            completionPercent: 100.0,
          );
        }
        if (_isClipModeActive && _currentIndex < _playlist.length - 1) {
          _player.seekToNext();
        }
      }
      _notifySongOrStateChanged();
    });

    int lastSavedPositionInSeconds = 0;
    int lastNotifiedPositionMs = -1000;
    int lastNotifiedBufferedMs = -1000;

    _player.positionStream.listen((pos) {
      final seconds = pos.inSeconds;
      // Save position every 5 seconds to avoid spamming SharedPreferences
      if ((seconds - lastSavedPositionInSeconds).abs() >= 5) {
        lastSavedPositionInSeconds = seconds;
        SharedPreferences.getInstance().then((prefs) {
          prefs.setInt('last_position', seconds);
        });
      }
      
      // Clip Mode Logic
      if (_isClipModeActive) {
        if (pos >= _clipStartPosition + _clipDuration) {
          _player.seek(_clipStartPosition);
        }
      }

      // Ad prefetching: 5 seconds before song ends
      if (_player.duration != null && !_isClipModeActive && !isAdPlaying && _player.playing) {
        if (currentSong == null || !currentSong!.isDownloaded) {
          if (_player.duration!.inSeconds - seconds <= 5) {
            _prefetchAd();
          }
        }
      }

      // Throttle UI notifications to ~200ms intervals so position ticks don't saturate animations
      final posMs = pos.inMilliseconds;
      if ((posMs - lastNotifiedPositionMs).abs() >= 200) {
        lastNotifiedPositionMs = posMs;
        notifyListeners();
      }
    });

    _player.bufferedPositionStream.listen((bufPos) {
      final bufMs = bufPos.inMilliseconds;
      if ((bufMs - lastNotifiedBufferedMs).abs() >= 1000) {
        lastNotifiedBufferedMs = bufMs;
        notifyListeners();
      }
    });

    _player.currentIndexStream.listen((index) {
      if (index != null && index != _currentIndex) {
        if (_currentIndex != -1 && _currentIndex < _playlist.length) {
          _checkForAd();

          final prevSong = _playlist[_currentIndex];
          final pos = _player.position.inSeconds;
          final dur = _player.duration?.inSeconds ?? 0;
          final pct = dur > 0 ? (pos / dur) * 100.0 : 0.0;
          if (pos < 20 && dur >= 30) {
            _sendTelemetryEvent(
              eventType: 'skip',
              songId: prevSong.songId,
              categoryId: prevSong.categoryId,
              listenDuration: pos,
              completionPercent: pct,
            );
          } else if (pct >= 80.0) {
            _sendTelemetryEvent(
              eventType: 'complete',
              songId: prevSong.songId,
              categoryId: prevSong.categoryId,
              listenDuration: pos,
              completionPercent: pct,
            );
          }
        }
        
        // Queue cleanup logic
        if (index == _currentIndex + 1) {
          if (_queuedCount > 0) _queuedCount--;
        } else {
          _queuedCount = 0;
        }
        
        _currentIndex = index;
        if (_currentIndex >= 0 && _currentIndex < _playlist.length) {
          final newSong = _playlist[_currentIndex];
          _sendTelemetryEvent(
            eventType: 'play',
            songId: newSong.songId,
            categoryId: newSong.categoryId,
            listenDuration: 0,
            completionPercent: 0.0,
          );
        }

        _isClipModeActive = false; // Reset clip mode when song changes
        lastSavedPositionInSeconds = 0; // Reset saved position for new song
        SharedPreferences.getInstance().then((prefs) {
          prefs.setInt('last_position', 0);
        });
        _saveState();
        _notifySongOrStateChanged();
        _refreshCurrentSongLyrics();
      }
    });

    _restoreState();
  }

  void _sendTelemetryEvent({
    required String eventType,
    String? songId,
    String? categoryId,
    int? listenDuration,
    double? completionPercent,
  }) {
    if (songId == null) return;
    SharedPreferences.getInstance().then((prefs) {
      final token = prefs.getString('access_token') ?? '';
      if (token.isEmpty) return;
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      http.post(
        Uri.parse('http://aruvi.thirai.net/api/user/track-event'),
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'eventType': eventType,
          'songId': songId,
          if (categoryId != null) 'categoryId': categoryId,
          'listenDuration': listenDuration ?? 0,
          'completionPercent': completionPercent ?? 0.0,
        }),
      ).catchError((_) => http.Response('', 500));
    }).catchError((_) {});
  }

  Future<void> _saveState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_playlist.isNotEmpty && _currentIndex >= 0 && _currentIndex < _playlist.length) {
        final playlistJson = json.encode(_playlist.map((s) => s.toJson()).toList());
        await prefs.setString('last_playlist', playlistJson);
        await prefs.setInt('last_index', _currentIndex);
        if (_currentPlaylistName != null) {
          await prefs.setString('last_playlist_name', _currentPlaylistName!);
        }
      }
    } catch (e) {
      debugPrint('Error saving audio state: $e');
    }
  }

  static String normalizeAudioUrl(String? url) {
    if (url == null || url.trim().isEmpty) return '';
    String clean = url.trim();
    clean = clean.replaceAll('http://192.168.0.188:3000', 'http://aruvi.thirai.net');
    clean = clean.replaceAll('https://192.168.0.188:3000', 'http://aruvi.thirai.net');
    clean = clean.replaceAll('http://localhost:3000', 'http://aruvi.thirai.net');
    clean = clean.replaceAll('https://localhost:3000', 'http://aruvi.thirai.net');
    if (clean.startsWith('/uploads/')) {
      clean = 'http://aruvi.thirai.net$clean';
    } else if (clean.startsWith('uploads/')) {
      clean = 'http://aruvi.thirai.net/$clean';
    }
    return clean;
  }

  AudioSource _createAudioSource(AudioModel song, {String? localPath, String? fallbackArtworkUrl}) {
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

    String? validArtUrl;
    if (song.imageUrl != null && song.imageUrl!.trim().isNotEmpty) {
      final trimmed = song.imageUrl!.trim();
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        validArtUrl = trimmed;
      }
    }
    if (validArtUrl == null && fallbackArtworkUrl != null && fallbackArtworkUrl.trim().isNotEmpty) {
      final trimmed = fallbackArtworkUrl.trim();
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        validArtUrl = trimmed;
      }
    }

    final mediaItem = MediaItem(
      id: song.songId?.toString() ?? song.audioName ?? 'unknown',
      album: song.categoryName ?? 'Unknown Album',
      title: song.audioName ?? 'Unknown Title',
      artist: song.displaySubtitle,
      artUri: validArtUrl != null ? Uri.tryParse(validArtUrl) : null,
      duration: songDuration,
    );

    final cleanAudioUrl = normalizeAudioUrl(song.audioUrl);

    if (localPath != null) {
      return AudioSource.uri(Uri.file(localPath), tag: mediaItem);
    } else if (cleanAudioUrl.isNotEmpty) {
      return AudioSource.uri(Uri.parse(cleanAudioUrl), tag: mediaItem);
    } else {
      return AudioSource.uri(Uri.parse('asset:///assets/empty.mp3'), tag: mediaItem);
    }
  }

  Future<void> _restoreState() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      _isClipModeActive = prefs.getBool('clip_mode_active') ?? false;
      final clipStartSeconds = prefs.getInt('clip_start_position') ?? 0;
      final clipDurationSeconds = prefs.getInt('clip_duration') ?? 30;
      
      _clipStartPosition = Duration(seconds: clipStartSeconds);
      _clipDuration = Duration(seconds: clipDurationSeconds);

      final playlistJson = prefs.getString('last_playlist');
      final currentIndex = prefs.getInt('last_index');
      final savedPositionSeconds = prefs.getInt('last_position') ?? 0;
      _currentPlaylistName = prefs.getString('last_playlist_name');

      if (playlistJson != null && currentIndex != null) {
        final List<dynamic> decodedList = jsonDecode(playlistJson);
        final List<AudioModel> songs = decodedList.map((item) => AudioModel.fromJson(item)).toList();
        
        if (songs.isNotEmpty) {
          _playlist = songs;
          _currentIndex = currentIndex;
          
          final List<AudioSource> audioSources = [];
          final dir = await getApplicationDocumentsDirectory();
          
          for (var song in songs) {
            String? localPath;
            if (song.songId != null) {
              final dbSong = await DatabaseService().getDownload(song.songId!);
              if (dbSong != null) {
                final localFile = File('${dir.path}/song_${song.songId}.mp3');
                if (localFile.existsSync()) {
                  localPath = localFile.path;
                }
              }
            }
            audioSources.add(_createAudioSource(song, localPath: localPath));
          }
          _audioSource = ConcatenatingAudioSource(children: audioSources);
          _queuedCount = 0;
          // Set source but don't play, preserving the last known position
          await _player.setAudioSource(_audioSource!, initialIndex: _currentIndex, initialPosition: Duration(seconds: savedPositionSeconds));
          await _player.pause(); // Explicitly force pause to prevent auto-play on app launch
          _notifySongOrStateChanged();

          // Fetch fresh lyrics for the current song in the background
          _refreshCurrentSongLyrics();
        }
      }
    } catch (e) {
      debugPrint('Error restoring audio state: $e');
    }
  }

  /// Fetches fresh lyrics for the current song from the server and updates the playlist in memory
  Future<void> _refreshCurrentSongLyrics() async {
    try {
      if (_currentIndex < 0 || _currentIndex >= _playlist.length) return;
      final song = _playlist[_currentIndex];
      if (song.categoryId == null || song.categoryId!.isEmpty) return;

      // categoryId is like "cat_027", extract the numeric part
      final categoryNumericId = song.categoryId!.replaceAll(RegExp(r'[^0-9]'), '');
      if (categoryNumericId.isEmpty) return;

      final freshSongs = await DatabaseService().getCategorySongs(categoryNumericId);
      // Find matching song by songId and grab lyrics
      for (final fresh in freshSongs) {
        if (fresh.songId == song.songId && fresh.lyrics != null) {
          _playlist[_currentIndex] = AudioModel(
            songId: song.songId,
            audioName: song.audioName,
            audioUrl: song.audioUrl,
            categoryName: song.categoryName,
            categoryId: song.categoryId,
            imageUrl: song.imageUrl,
            downloadPath: song.downloadPath,
            isDownloaded: song.isDownloaded,
            fileSize: song.fileSize,
            duration: song.duration,
            durationInMillis: song.durationInMillis,
            playlistId: song.playlistId,
            lyrics: fresh.lyrics,
          );
          _notifySongOrStateChanged();
          break;
        }
      }
    } catch (e) {
      debugPrint('Error refreshing lyrics: $e');
    }
  }

  Future<void> playSongs(List<AudioModel> songs, {int initialIndex = 0, String? playlistName}) async {
    if (songs.isEmpty) return;
    
    _playlist = songs;
    _currentIndex = initialIndex;
    _currentPlaylistName = playlistName;
    _isClipModeActive = false; // Reset clip mode when playing new playlist/song
    
    try {
      final List<AudioSource> audioSources = [];
      final dir = await getApplicationDocumentsDirectory();
      
          for (var song in songs) {
            String? localPath;
            if (song.songId != null) {
              final dbSong = await DatabaseService().getDownload(song.songId!);
              if (dbSong != null) {
                final localFile = File('${dir.path}/song_${song.songId}.mp3');
                if (localFile.existsSync()) {
                  localPath = localFile.path;
                  song.isDownloaded = true;
                }
              }
            }
            audioSources.add(_createAudioSource(song, localPath: localPath));
          }
      _audioSource = ConcatenatingAudioSource(children: audioSources);
      _queuedCount = 0;
      
      // Pause BEFORE setting audio source to prevent 2-sec audio bleed
      await _player.pause();
      await _player.setAudioSource(_audioSource!, initialIndex: initialIndex, initialPosition: Duration.zero);
      _saveState(); // Save after setting new playlist
      
      // Explicitly check for ad when a new playlist/song is selected
      await _checkForAd();
      
      if (!isAdPlaying) {
        unawaited(_player.play());
      }
    } catch (e) {
      debugPrint("Error loading audio source: $e");
      await _player.pause();
    }
    _notifySongOrStateChanged();
  }
  
  Future<void> addToQueue(AudioModel song) async {
    if (_audioSource == null || _playlist.isEmpty) {
      // If nothing is playing, just start playing this song
      await playSongs([song]);
      return;
    }

    final insertIndex = _currentIndex + 1 + _queuedCount;
    
    // Create the audio source for the new song
    String? localPath;
    if (song.songId != null) {
      final dbSong = await DatabaseService().getDownload(song.songId!);
      if (dbSong != null) {
        final dir = await getApplicationDocumentsDirectory();
        final localFile = File('${dir.path}/song_${song.songId}.mp3');
        if (localFile.existsSync()) {
          localPath = localFile.path;
          song.isDownloaded = true;
        }
      }
    }
    final source = _createAudioSource(song, localPath: localPath);

    // Insert into lists
    _playlist.insert(insertIndex, song);
    await _audioSource!.insert(insertIndex, source);
    
    _queuedCount++;
    _notifySongOrStateChanged();
    _saveState();
  }

  Future<void> removeFromQueue(AudioModel song) async {
    final startIndex = _currentIndex + 1;
    final endIndex = startIndex + _queuedCount;
    
    for (int i = startIndex; i < endIndex; i++) {
      if (_playlist[i].songId == song.songId) {
        _playlist.removeAt(i);
        if (_audioSource != null) {
          await _audioSource!.removeAt(i);
        }
        _queuedCount--;
        _notifySongOrStateChanged();
        _saveState();
        return;
      }
    }
  }

  Future<void> play() async {
    debugPrint('[ARUVI_AUDIO] play() called: currentSong="${currentSong?.audioName}", isAdPlaying=$isAdPlaying, playerPlaying=${_player.playing}');
    if (isAdPlaying) {
      try {
        await _adPlayer?.play();
      } catch (e) {
        debugPrint("[ARUVI_AUDIO] Error playing ad: $e");
        await _adPlayer?.pause();
      }
    } else {
      try {
        if (_player.audioSource == null && _playlist.isNotEmpty) {
          final index = _currentIndex >= 0 && _currentIndex < _playlist.length ? _currentIndex : 0;
          debugPrint('[ARUVI_AUDIO] play() initializing player with playlist at index $index');
          await playSongs(_playlist, initialIndex: index);
          return;
        }
        unawaited(_player.play());
        debugPrint('[ARUVI_AUDIO] _player.play() invoked successfully');
      } catch (e) {
        debugPrint("[ARUVI_AUDIO] Error playing audio: $e");
        await _player.pause();
      }
    }
    _notifySongOrStateChanged();
  }

  Future<void> pause() async {
    debugPrint('[ARUVI_AUDIO] pause() called: currentSong="${currentSong?.audioName}", isAdPlaying=$isAdPlaying');
    if (isAdPlaying) {
      await _adPlayer?.pause();
    } else {
      await _player.pause();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt('last_position', _player.position.inSeconds);
      debugPrint('[ARUVI_AUDIO] _player.pause() completed successfully at position ${_player.position.inSeconds}s');
    }
    _notifySongOrStateChanged();
  }

  Future<void> stop() async {
    if (isAdPlaying) {
      await _adPlayer?.pause();
      isAdPlaying = false;
    }
    await _player.stop();
    _notifySongOrStateChanged();
  }
  
  bool _isTogglingPlayPause = false;
  DateTime _lastUserActionTime = DateTime.fromMillisecondsSinceEpoch(0);
  bool get wasRecentlyToggled =>
      DateTime.now().difference(_lastUserActionTime).inMilliseconds < 1800;

  Future<void> togglePlayPause() async {
    if (_isTogglingPlayPause) {
      debugPrint('[ARUVI_AUDIO] togglePlayPause ignored due to debounce');
      return;
    }
    _isTogglingPlayPause = true;
    _lastUserActionTime = DateTime.now();

    try {
      if (isAdPlaying) {
        if (_adPlayer?.value.isPlaying ?? false) {
          await _adPlayer?.pause();
        } else {
          await _adPlayer?.play();
        }
      } else {
        if (_player.playing) {
          await _player.pause();
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt('last_position', _player.position.inSeconds);
        } else {
          await play();
        }
      }
      _notifySongOrStateChanged();
    } finally {
      Future.delayed(const Duration(milliseconds: 350), () {
        _isTogglingPlayPause = false;
      });
    }
  }

  Future<void> seek(Duration position) async {
    if (isAdPlaying) {
      await _adPlayer?.seekTo(position);
    } else {
      await _player.seek(position);
    }
  }

  Future<void> skipToNext({bool autoPlay = true}) async {
    if (isAdPlaying) return;
    final wasPlaying = _player.playing || autoPlay;
    debugPrint('[ARUVI_AUDIO] skipToNext(autoPlay: $autoPlay) called: hasNext=${_player.hasNext}, wasPlaying=$wasPlaying, currentIndex=$_currentIndex, total=${_playlist.length}');
    if (_player.hasNext) {
      await _player.seekToNext();
      if (wasPlaying) {
        unawaited(_player.play());
        debugPrint('[ARUVI_AUDIO] skipToNext seekToNext completed, playing track');
      }
    } else if (_playlist.isNotEmpty) {
      await _player.seek(Duration.zero, index: 0);
      if (wasPlaying) {
        unawaited(_player.play());
        debugPrint('[ARUVI_AUDIO] skipToNext wrapped to index 0, playing track');
      }
    }
    _notifySongOrStateChanged();
  }

  Future<void> skipToPrevious({bool autoPlay = true}) async {
    if (isAdPlaying) return;
    final wasPlaying = _player.playing || autoPlay;
    debugPrint('[ARUVI_AUDIO] skipToPrevious(autoPlay: $autoPlay) called: hasPrevious=${_player.hasPrevious}, wasPlaying=$wasPlaying, currentIndex=$_currentIndex, pos=${_player.position.inSeconds}s');
    if (_player.hasPrevious) {
      await _player.seekToPrevious();
      if (wasPlaying) {
        unawaited(_player.play());
        debugPrint('[ARUVI_AUDIO] skipToPrevious seekToPrevious completed, playing track');
      }
    } else if (_playlist.isNotEmpty) {
      if (_player.position.inSeconds > 3) {
        await _player.seek(Duration.zero);
      } else {
        await _player.seek(Duration.zero, index: _playlist.length - 1);
      }
      if (wasPlaying) {
        unawaited(_player.play());
        debugPrint('[ARUVI_AUDIO] skipToPrevious seek completed, playing track');
      }
    }
    _notifySongOrStateChanged();
  }

  static const MethodChannel _volumeChannel = MethodChannel('com.saalai.salaimusicapp/volume');

  Future<void> volumeUp() async {
    debugPrint('[ARUVI_AUDIO] volumeUp() called');
    try {
      await _volumeChannel.invokeMethod('volumeUp');
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] Error adjusting system volume up: $e');
    }
    if (_player.volume < 1.0) {
      final newVol = (_player.volume + 0.15).clamp(0.0, 1.0);
      await _player.setVolume(newVol);
    }
  }

  Future<void> volumeDown() async {
    debugPrint('[ARUVI_AUDIO] volumeDown() called');
    try {
      await _volumeChannel.invokeMethod('volumeDown');
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] Error adjusting system volume down: $e');
    }
  }

  Future<void> setVolumeLevel(int level) async {
    final clamped = level.clamp(1, 10);
    debugPrint('[ARUVI_AUDIO] setVolumeLevel($clamped) called');
    try {
      await _volumeChannel.invokeMethod('setVolumeLevel', {'level': clamped});
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] Error setting system volume level: $e');
    }
    try {
      await _player.setVolume(1.0);
    } catch (_) {}
  }

  double? _preDuckVolume;

  Future<void> duckVolume() async {
    try {
      _preDuckVolume = _player.volume;
      await _player.setVolume(0.25);
      debugPrint('[ARUVI_AUDIO] duckVolume: lowered player volume to 0.25');
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] duckVolume error: $e');
    }
  }

  Future<void> unduckVolume() async {
    try {
      final restore = _preDuckVolume ?? 1.0;
      await _player.setVolume(restore);
      _preDuckVolume = null;
      debugPrint('[ARUVI_AUDIO] unduckVolume: restored player volume to $restore');
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] duckVolume error: $e');
    }
  }
  
  void disposeService() {
    _sleepTimer?.cancel();
    _player.dispose();
    _adPlayer?.dispose();
  }

  // Sleep Timer Actions
  void startSleepTimer(Duration duration) {
    _sleepTimer?.cancel();
    _sleepTimerEndTime = DateTime.now().add(duration);
    _sleepTimer = Timer(duration, () {
      pause();
      _sleepTimer = null;
      _sleepTimerEndTime = null;
      _notifySongOrStateChanged();
    });
    _notifySongOrStateChanged();
  }

  void cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTimerEndTime = null;
    _notifySongOrStateChanged();
  }

  // Clip Mode Actions
  void toggleClipMode() {
    _isClipModeActive = !_isClipModeActive;
    if (_isClipModeActive) {
      _clipStartPosition = _player.position;
    }
    _notifySongOrStateChanged();
  }

  void notifyAdState() {
    _notifySongOrStateChanged();
  }

  void _closeAd() {
    if (!isAdPlaying) return;
    isAdPlaying = false;
    _currentAd = null;
    _adPlayer?.pause();
    _adPlayer?.dispose();
    _adPlayer = null;
    _notifySongOrStateChanged();
    _player.play();
  }

  Future<void> _prefetchAd() async {
    if (_isAdPrefetching || _adPrefetchedAndReady) return;
    _isAdPrefetching = true;

    // Refresh Google Ads setting
    await fetchAdSettings();
    
    // 1. Try to prefetch Google Interstitial Ad only if enabled
    if (isGoogleAdsEnabled) {
      if (_googleInterstitialAd == null && !_isGoogleAdLoading) {
        _isGoogleAdLoading = true;
        InterstitialAd.load(
          // Using Google's Official Test Ad ID to guarantee it loads!
          adUnitId: 'ca-app-pub-3940256099942544/1033173712', 
          request: const AdRequest(),
          adLoadCallback: InterstitialAdLoadCallback(
            onAdLoaded: (ad) {
              if (!isGoogleAdsEnabled) {
                ad.dispose();
                _googleInterstitialAd = null;
              } else {
                _googleInterstitialAd = ad;
              }
              _isGoogleAdLoading = false;
              debugPrint('Google Interstitial Ad pre-loaded successfully.');
            },
            onAdFailedToLoad: (LoadAdError error) {
              debugPrint('Google Interstitial Ad failed to load: $error');
              _isGoogleAdLoading = false;
            },
          ),
        );
      }
    } else {
      if (_googleInterstitialAd != null) {
        _googleInterstitialAd?.dispose();
        _googleInterstitialAd = null;
      }
    }

    // 2. Prefetch custom backend ad as fallback
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      
      final response = await http.get(
        Uri.parse('http://aruvi.thirai.net/api/ad/random'),
        headers: { 'Authorization': 'Bearer $token' },
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == true && data['hasAd'] == true && data['response'] != null) {
          _prefetchedAd = AdModel.fromJson(data['response']);
          if (_prefetchedAd!.mediaUrl.isNotEmpty) {
            try {
              final tempDir = await getTemporaryDirectory();
              // Create a unique file name so old ones can be overwritten or ignored
              final file = File('${tempDir.path}/ad_cache_${DateTime.now().millisecondsSinceEpoch}.mp4');
              
              final request = http.Request('GET', Uri.parse(_prefetchedAd!.mediaUrl));
              final streamedResponse = await request.send().timeout(const Duration(seconds: 15));
              
              final fileStream = file.openWrite();
              await streamedResponse.stream.pipe(fileStream);
              await fileStream.flush();
              await fileStream.close();
              
              _prefetchedAdController = VideoPlayerController.file(file);
              await _prefetchedAdController!.initialize().timeout(const Duration(seconds: 8));
              _adPrefetchedAndReady = true;
              debugPrint('Ad successfully cached locally at: ${file.path}');
            } catch (e) {
              debugPrint('Error caching ad video locally: $e');
              // Fallback to network stream if local download fails
              _prefetchedAdController = VideoPlayerController.networkUrl(Uri.parse(_prefetchedAd!.mediaUrl));
              await _prefetchedAdController!.initialize().timeout(const Duration(seconds: 8));
              _adPrefetchedAndReady = true;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Ad prefetch failed: $e');
    }
    _isAdPrefetching = false;
  }

  Future<void> _checkForAd() async {
    if (_isCheckingForAd) return;
    _isCheckingForAd = true;

    if (currentSong != null && currentSong!.isDownloaded) {
      _isCheckingForAd = false;
      return;
    }

    try {
      // 1. Check if Google Ad is ready (and Google Ads are enabled)
      if (isGoogleAdsEnabled && _googleInterstitialAd != null) {
        await _player.pause();
        adErrorMessage = null;
        isAdPlaying = true;
        _notifySongOrStateChanged();
        
        _googleInterstitialAd!.fullScreenContentCallback = FullScreenContentCallback(
          onAdDismissedFullScreenContent: (InterstitialAd ad) {
            ad.dispose();
            _googleInterstitialAd = null;
            _closeAd();
          },
          onAdFailedToShowFullScreenContent: (InterstitialAd ad, AdError error) {
            debugPrint('Google Ad failed to show: $error');
            ad.dispose();
            _googleInterstitialAd = null;
            _closeAd();
          },
        );
        
        await _googleInterstitialAd!.show();
        _isCheckingForAd = false;
        
        // Pre-load the next ad in the background
        _googleInterstitialAd = null;
        _prefetchAd();
        return;
      } else if (!isGoogleAdsEnabled && _googleInterstitialAd != null) {
        _googleInterstitialAd?.dispose();
        _googleInterstitialAd = null;
      }
      
      // 2. Fast path: use prefetched custom ad
      if (_adPrefetchedAndReady && _prefetchedAdController != null && _prefetchedAdController!.value.isInitialized) {
        await _player.pause();
        _currentAd = _prefetchedAd;
        _adPlayer?.dispose();
        _adPlayer = _prefetchedAdController;
        
        // Reset prefetch state
        _adPrefetchedAndReady = false;
        _prefetchedAd = null;
        _prefetchedAdController = null;
        
        isAdPlaying = true;
        _notifySongOrStateChanged();
        
        try {
          _adPlayer!.addListener(() {
            try {
              final player = _adPlayer;
              if (player == null) return;
              if (player.value.hasError) {
                adErrorMessage = 'Video Error: ${player.value.errorDescription ?? 'Codec not supported by device'}';
                debugPrint('Ad player error: ${player.value.errorDescription}');
                Future.microtask(() => _closeAd());
                return;
              }
              if (isAdPlaying && player.value.isInitialized && player.value.position >= player.value.duration && player.value.duration.inMilliseconds > 0) {
                Future.microtask(() => _closeAd());
              }
              notifyListeners();
            } catch (e) {
              debugPrint('Ad listener error: $e');
            }
          });
          await _adPlayer!.play();
        } catch (e) {
          debugPrint('Ad playback failed (prefetched): $e');
          _closeAd();
        }
        _isCheckingForAd = false;
        return;
      }
      
      // Fallback: fetch ad if prefetching failed or didn't trigger
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      
      final response = await http.get(
        Uri.parse('http://aruvi.thirai.net/api/ad/random'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      );
      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (data['status'] == true && data['hasAd'] == true && data['response'] != null) {
          _currentAd = AdModel.fromJson(data['response']);
          
          if (_currentAd!.mediaUrl.isNotEmpty) {
            await _player.pause();
            isAdPlaying = true;
            _notifySongOrStateChanged(); // Update UI immediately to show ad
            
            try {
              _adPlayer?.dispose();
              _adPlayer = VideoPlayerController.networkUrl(Uri.parse(_currentAd!.mediaUrl));
              await _adPlayer!.initialize().timeout(const Duration(seconds: 4));
              _adPlayer!.addListener(() {
                try {
                  final player = _adPlayer;
                  if (player == null) return;
                  if (player.value.hasError) {
                    adErrorMessage = 'Video Error: ${player.value.errorDescription ?? 'Codec not supported by device'}';
                    debugPrint('Ad player error: ${player.value.errorDescription}');
                    Future.microtask(() => _closeAd());
                    return;
                  }
                  if (isAdPlaying && player.value.isInitialized && player.value.position >= player.value.duration && player.value.duration.inMilliseconds > 0) {
                    Future.microtask(() => _closeAd());
                  }
                  notifyListeners();
                } catch (e) {
                  debugPrint('Ad listener error: $e');
                }
              });
              await _adPlayer!.play();
              _isCheckingForAd = false;
              return;
            } catch (e) {
              adErrorMessage = 'Ad playback failed: $e';
              debugPrint('Ad playback failed: $e');
              _closeAd();
              _isCheckingForAd = false;
              return;
            }
          }
        }
      }
      _isCheckingForAd = false;
    } catch (e) {
      debugPrint('Ad error: $e');
      _isCheckingForAd = false;
    }
  }
}

import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:video_player/video_player.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'dart:io';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../models/audio_model.dart';
import '../models/artist_category.dart';
import '../models/ad_model.dart';
import '../models/home_response.dart';
import '../models/playlist_section.dart';
import 'database_service.dart';
import 'monetization_service.dart';

class AudioService extends ChangeNotifier with WidgetsBindingObserver {
  static final AudioService _instance = AudioService._internal();
  factory AudioService() => _instance;
  AudioService._internal() {
    _init();
  }

  final AudioPlayer _player = AudioPlayer(
    handleInterruptions: false,
    handleAudioSessionActivation: false,
  );

  bool _isAppInForeground = true;
  int _lastOwnSpeechStartMs = 0;
  bool _wasPausedByTransientInterruption = false;
  bool lostFocusToExternalApp = false;
  VoidCallback? onExternalAudioFocusLost;

  void markOwnSpeechListenStart() {
    _lastOwnSpeechStartMs = DateTime.now().millisecondsSinceEpoch;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _isAppInForeground = (state == AppLifecycleState.resumed);
    if (_isAppInForeground && isPlaying) {
      lostFocusToExternalApp = false;
    }
  }

  Future<void> _acquireAudioFocus() async {
    if (kIsWeb) return;
    _wasPausedByTransientInterruption = false;
    lostFocusToExternalApp = false;
    if (Platform.isAndroid) {
      try {
        final session = await AudioSession.instance;
        await session.setActive(true);
      } catch (e) {
        debugPrint('[ARUVI_AUDIO] _acquireAudioFocus error: $e');
      }
    }
  }

  Future<void> reassertAndroidAudioFocusIfPlaying() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (lostFocusToExternalApp || !isPlaying) return;
    try {
      final session = await AudioSession.instance;
      await session.setActive(true);
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] reassertAndroidAudioFocusIfPlaying error: $e');
    }
  }

  int _pendingPhoneCallResumeUntilMs = 0;

  Future<void> handleExternalInterruptionBegan({bool isPhoneCall = false}) async {
    final currentlyActive = isPlaying || _player.playing || isBufferingOrLoading;
    debugPrint('[ARUVI_AUDIO] External audio interruption BEGAN (isPhoneCall: $isPhoneCall, currentlyActive: $currentlyActive)');
    lostFocusToExternalApp = true;
    // Preserve `true` across duplicate `.began` notifications (e.g. CallKit + AVAudioSession both firing on incoming call)
    if (currentlyActive) {
      _wasPausedByTransientInterruption = true;
    }
    onExternalAudioFocusLost?.call();
    if (currentlyActive) {
      await pause();
    }
  }

  Future<void> handleExternalInterruptionEnded({
    required bool shouldResume,
    bool fromPhoneCall = false,
  }) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final withinPhoneCallRetryWindow = nowMs < _pendingPhoneCallResumeUntilMs;
    debugPrint(
      '[ARUVI_AUDIO] External audio interruption ENDED (shouldResume: $shouldResume, fromPhoneCall: $fromPhoneCall, wasPausedByInterruption: $_wasPausedByTransientInterruption, withinRetry: $withinPhoneCallRetryWindow)',
    );

    if ((shouldResume || fromPhoneCall) && (_wasPausedByTransientInterruption || withinPhoneCallRetryWindow)) {
      if (_wasPausedByTransientInterruption) {
        _pendingPhoneCallResumeUntilMs = nowMs + 2600;
      }
      _wasPausedByTransientInterruption = false;
      lostFocusToExternalApp = false;
      if (!_player.playing) {
        await play();
      } else if (Platform.isIOS) {
        await ensureIosPlaybackActive(forceKickRate: true, userInitiatedPlay: true);
      }
    } else if (!fromPhoneCall && !withinPhoneCallRetryWindow) {
      // On iOS, an answered call can emit InterruptionType.ended(shouldResume: false) ~100ms BEFORE CXCallObserver fires call-ended;
      // only clear `_wasPausedByTransientInterruption` immediately on non-iOS!
      if (!Platform.isIOS) {
        _wasPausedByTransientInterruption = false;
      }
    }
  }

  Future<void> _initAudioSession() async {
    if (kIsWeb) return;
    try {
      final session = await AudioSession.instance;
      if (Platform.isAndroid) {
        await session.configure(const AudioSessionConfiguration.music());
      }
      session.becomingNoisyEventStream.listen((_) {
        if (isPlaying || _player.playing) {
          debugPrint('[ARUVI_AUDIO] Audio becoming noisy (headset unplugged) -> pausing');
          _wasPausedByTransientInterruption = false;
          _pendingPhoneCallResumeUntilMs = 0;
          unawaited(pause());
        }
      });
      // On iOS, AppDelegate.swift handles AVAudioSession.interruptionNotification + CallKit CXCallObserver natively;
      // audio_session's iOS bridge maps phone calls to `AudioInterruptionType.unknown` which would wipe `_wasPausedByTransientInterruption`!
      if (Platform.isAndroid) {
        session.interruptionEventStream.listen((event) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          final isOwnRecentSpeechStart =
              _isAppInForeground && (nowMs - _lastOwnSpeechStartMs) < 950;
          debugPrint(
            '[ARUVI_AUDIO] InterruptionEvent(begin=${event.begin}, type=${event.type}, inForeground=$_isAppInForeground, ownRecentSpeech=$isOwnRecentSpeechStart)',
          );
          if (event.begin) {
            switch (event.type) {
              case AudioInterruptionType.duck:
                unawaited(duckVolume());
                break;
              case AudioInterruptionType.unknown:
                // Permanent AudioFocus loss on Android (Spotify, YouTube Music, etc. started playing)
                lostFocusToExternalApp = true;
                _wasPausedByTransientInterruption = false;
                onExternalAudioFocusLost?.call();
                if (isPlaying || _player.playing || isBufferingOrLoading) {
                  unawaited(pause());
                }
                break;
              case AudioInterruptionType.pause:
                // Ignore our own foreground SpeechRecognizer transient focus so hands-free music never pauses
                if (isOwnRecentSpeechStart) {
                  break;
                }
                lostFocusToExternalApp = true;
                onExternalAudioFocusLost?.call();
                if (isPlaying || _player.playing) {
                  _wasPausedByTransientInterruption = true;
                  unawaited(pause());
                }
                break;
            }
          } else {
            switch (event.type) {
              case AudioInterruptionType.duck:
                unawaited(unduckVolume());
                break;
              case AudioInterruptionType.pause:
                if (_wasPausedByTransientInterruption) {
                  _wasPausedByTransientInterruption = false;
                  lostFocusToExternalApp = false;
                  unawaited(play());
                }
                break;
              case AudioInterruptionType.unknown:
                _wasPausedByTransientInterruption = false;
                break;
            }
          }
        });
      }
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] _initAudioSession error: $e');
    }
  }
  AudioPlayer get player => _player;
  VideoPlayerController? _adPlayer; // Secondary player for ads
  ConcatenatingAudioSource? _audioSource;

  /// Notifies listeners ONLY when the active song, play/pause state, queue, or mode changes
  /// (ignores high-frequency positionStream / bufferedPositionStream ticks).
  final ValueNotifier<int> songOrStateChanged = ValueNotifier<int>(0);

  /// Notifies HomeAllTab, RecentlyPlayedPlaylistsScreen, CarPlay, and Android Auto whenever
  /// a playlist is added to `offline_recent_playlists` (including auto-advance to next playlist).
  final ValueNotifier<int> recentPlaylistsChanged = ValueNotifier<int>(0);

  final Set<String> _sessionPlayedPlaylistIds = <String>{};
  bool _isAdvancingToNextPlaylist = false;

  void _notifySongOrStateChanged() {
    songOrStateChanged.value++;
    notifyListeners();
  }

  Future<void> recordRecentPlaylist(ArtistCategory category) async {
    final cid = category.categoryId?.trim() ?? '';
    final cname = category.categoryName?.trim() ?? '';
    if (cid.isEmpty || cname.isEmpty) return;
    if (cid.startsWith('cpl_') || cid == '__liked__' || cid == 'liked_playlist') return;
    if (category.adapterType >= 3 && category.adapterType <= 6) return;

    // 1. Sync to backend `recordRecentPlay` for server-side catalog categories
    if (!cid.startsWith('custom_') && !cid.startsWith('dj_') && !cid.startsWith('blend_')) {
      unawaited(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          final token = prefs.getString('access_token') ?? '';
          if (token.isNotEmpty) {
            final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
            await http.post(
              Uri.parse('http://aruvi.thirai.net/api/user/recordRecentPlay'),
              headers: {
                'Authorization': authHeader,
                'Content-Type': 'application/json',
              },
              body: json.encode({'categoryId': cid}),
            ).timeout(const Duration(seconds: 6));
          }
        } catch (e) {
          debugPrint('[ARUVI_AUDIO] recordRecentPlay API error: $e');
        }
      }());
    }

    // 2. Prepend to local `offline_recent_playlists` & notify all Recent Playlists listeners
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedListJson = prefs.getString('offline_recent_playlists');
      List<ArtistCategory> recentList = [];
      if (cachedListJson != null && cachedListJson.isNotEmpty) {
        try {
          final decoded = json.decode(cachedListJson) as List;
          recentList = decoded.map((c) => ArtistCategory.fromJson(c)).toList();
        } catch (_) {}
      }

      ArtistCategory? existing;
      for (final item in recentList) {
        if (item.categoryId == cid || item.categoryName == cname) {
          existing = item;
          break;
        }
      }

      final resolvedImage = (category.categoryImage != null && category.categoryImage!.trim().isNotEmpty)
          ? category.categoryImage
          : (existing?.categoryImage ??
              (category.songs.isNotEmpty ? category.songs.first.imageUrl : null));
      final resolvedAdapterType = category.adapterType != 1
          ? category.adapterType
          : (existing?.adapterType ?? 1);
      final resolvedSongs = category.songs.isNotEmpty
          ? category.songs
          : (existing?.songs ?? const <AudioModel>[]);

      final updatedCategory = ArtistCategory(
        categoryId: cid,
        categoryName: cname,
        categoryImage: resolvedImage,
        adapterType: resolvedAdapterType,
        songs: resolvedSongs,
      );

      recentList.removeWhere((c) => c.categoryId == cid || c.categoryName == cname);
      recentList.insert(0, updatedCategory);
      if (recentList.length > 50) {
        recentList = recentList.sublist(0, 50);
      }

      await prefs.setString(
        'offline_recent_playlists',
        json.encode(recentList.map((c) => c.toJson()).toList()),
      );
      recentPlaylistsChanged.value++;
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] Failed to save recent playlist locally: $e');
    }
  }

  Future<void> _recordPlaylistFromPlaySongs({
    required String playlistId,
    required String? playlistName,
    required List<AudioModel> songs,
  }) async {
    final cid = playlistId.trim();
    if (cid.isEmpty || cid.startsWith('cpl_') || cid == '__liked__' || cid == 'liked_playlist') {
      return;
    }
    String cleanTitle = (playlistName ?? '').trim();
    if (cleanTitle.isEmpty && songs.isNotEmpty) {
      cleanTitle = (songs.first.categoryName ?? '').trim();
    }
    const genericLabels = {
      'Recently Played',
      'Recently Uploaded',
      'Recently Uploaded Songs',
      'Search Results',
      'Song',
      'Aruvi',
    };
    if (cleanTitle.isEmpty || genericLabels.contains(cleanTitle)) return;

    int adapterType = 1;
    String? categoryImage = songs.isNotEmpty ? songs.first.imageUrl : null;
    try {
      final cachedHome = await DatabaseService().getApiCache('api/home');
      if (cachedHome != null && cachedHome.isNotEmpty) {
        final data = json.decode(cachedHome);
        final home = HomeResponse.fromJson(data);
        for (final sec in home.sections) {
          for (final cat in sec.categories) {
            if (cat.categoryId == cid || cat.categoryName == cleanTitle) {
              adapterType = cat.adapterType;
              if (cat.categoryImage != null && cat.categoryImage!.trim().isNotEmpty) {
                categoryImage = cat.categoryImage;
              }
              break;
            }
          }
        }
      }
    } catch (_) {}

    await recordRecentPlaylist(
      ArtistCategory(
        categoryId: cid,
        categoryName: cleanTitle,
        categoryImage: categoryImage,
        adapterType: adapterType,
        songs: songs,
      ),
    );
  }

  Future<Map<String, ArtistCategory>> _loadCandidatePlaylistPool() async {
    final Map<String, ArtistCategory> pool = {};

    void absorbSections(List<PlaylistSection> sections) {
      for (final section in sections) {
        if (section.sectionTitle?.toLowerCase().contains('recently played') ?? false) {
          continue;
        }
        for (final cat in section.categories) {
          final cid = cat.categoryId?.trim() ?? '';
          final cname = cat.categoryName?.trim() ?? '';
          if (cid.isEmpty || cname.isEmpty) continue;
          if (cid.startsWith('cpl_') || (cat.adapterType >= 3 && cat.adapterType <= 6)) continue;
          pool[cid] = cat;
        }
      }
    }

    // 1. Fast local SQLite Home cache
    try {
      final cachedData = await DatabaseService().getApiCache('api/home');
      if (cachedData != null && cachedData.isNotEmpty) {
        final data = json.decode(cachedData);
        final homeResponse = HomeResponse.fromJson(data);
        absorbSections(homeResponse.sections);
      }
    } catch (_) {}

    // 2. Network fallback if cache was empty
    if (pool.isEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final token = prefs.getString('access_token') ?? '';
        final headers = <String, String>{};
        if (token.isNotEmpty) {
          headers['Authorization'] = token.startsWith('Bearer ') ? token : 'Bearer $token';
        }
        final response = await http
            .get(Uri.parse('http://aruvi.thirai.net/api/home'), headers: headers)
            .timeout(const Duration(seconds: 7));
        if (response.statusCode == 200) {
          await DatabaseService().saveApiCache('api/home', response.body);
          final data = json.decode(response.body);
          final homeResponse = HomeResponse.fromJson(data);
          absorbSections(homeResponse.sections);
        }
      } catch (e) {
        debugPrint('[ARUVI_AUDIO] Network pool fetch failed: $e');
      }
    }

    // 3. Also include offline recent playlists as fallback
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRecent = prefs.getString('offline_recent_playlists');
      if (cachedRecent != null && cachedRecent.isNotEmpty) {
        final decoded = json.decode(cachedRecent) as List;
        for (final raw in decoded) {
          final cat = ArtistCategory.fromJson(raw);
          final cid = cat.categoryId?.trim() ?? '';
          final cname = cat.categoryName?.trim() ?? '';
          if (cid.isEmpty || cname.isEmpty) continue;
          if (cid.startsWith('cpl_') || (cat.adapterType >= 3 && cat.adapterType <= 6)) continue;
          pool.putIfAbsent(cid, () => cat);
        }
      }
    } catch (_) {}

    return pool;
  }

  /// Automatically jumps to another related playlist when the current playlist or queue finishes,
  /// starts playback, and records the new playlist into Recent Playlists.
  Future<bool> _jumpToNextPlaylist({bool fromCarPlay = false}) async {
    if (_isAdvancingToNextPlaylist || _isListenTogetherMode) return false;
    if (!MonetizationService().canPlay) return false;

    _isAdvancingToNextPlaylist = true;
    try {
      final finishedPlaylistId = _currentPlaylistId?.trim() ?? '';
      final finishedPlaylistName = _currentPlaylistName?.trim() ?? '';
      final lastSong = currentSong ?? (_playlist.isNotEmpty ? _playlist.last : null);
      final lastSongCatId = lastSong?.categoryId?.trim() ?? '';

      if (finishedPlaylistId.isNotEmpty) {
        _sessionPlayedPlaylistIds.add(finishedPlaylistId);
      }
      if (finishedPlaylistId.isEmpty && lastSongCatId.isNotEmpty) {
        _sessionPlayedPlaylistIds.add(lastSongCatId);
      }

      final pool = await _loadCandidatePlaylistPool();
      if (pool.isEmpty) return false;

      bool isImmediateRepeat(ArtistCategory cat) {
        final cid = cat.categoryId?.trim() ?? '';
        final cname = cat.categoryName?.trim() ?? '';
        if (finishedPlaylistId.isNotEmpty && cid == finishedPlaylistId) return true;
        if (finishedPlaylistName.isNotEmpty &&
            cname.toLowerCase() == finishedPlaylistName.toLowerCase()) {
          return true;
        }
        if (finishedPlaylistId.isEmpty && lastSongCatId.isNotEmpty && cid == lastSongCatId) {
          return true;
        }
        return false;
      }

      var candidates = pool.values
          .where((cat) =>
              !isImmediateRepeat(cat) &&
              !_sessionPlayedPlaylistIds.contains(cat.categoryId?.trim() ?? ''))
          .toList();

      // If user has listened through every cached playlist in this session, reset session history
      // (while still excluding the just-finished playlist so it never repeats back-to-back).
      if (candidates.isEmpty) {
        _sessionPlayedPlaylistIds.clear();
        if (finishedPlaylistId.isNotEmpty) {
          _sessionPlayedPlaylistIds.add(finishedPlaylistId);
        }
        candidates = pool.values.where((cat) => !isImmediateRepeat(cat)).toList();
      }

      if (candidates.isEmpty) return false;

      // Score candidates by musical affinity (artist, music director, singer, title keywords)
      const stopWords = {
        'the', 'of', 'in', 'and', 'songs', 'playlist', 'hits', 'mix', 'top', 'best', 'new', 'a', 'an'
      };
      final Set<String> affinityTokens = {};
      for (final raw in [
        finishedPlaylistName,
        lastSong?.musicDirector,
        lastSong?.singerName,
        lastSong?.actorName,
        lastSong?.categoryName,
      ]) {
        if (raw == null || raw.trim().isEmpty) continue;
        for (final w in raw.toLowerCase().split(RegExp(r'\W+'))) {
          if (w.length > 2 && !stopWords.contains(w)) {
            affinityTokens.add(w);
          }
        }
      }
      final String lastDirector = (lastSong?.musicDirector ?? '').trim().toLowerCase();
      final String lastSinger = (lastSong?.singerName ?? '').trim().toLowerCase();

      final scored = <MapEntry<ArtistCategory, double>>[];
      for (int i = 0; i < candidates.length; i++) {
        final cat = candidates[i];
        double score = 0;
        final catNameLower = (cat.categoryName ?? '').toLowerCase();
        for (final tok in affinityTokens) {
          if (catNameLower.contains(tok)) score += 3.0;
        }
        if (lastDirector.isNotEmpty && catNameLower.contains(lastDirector)) {
          score += 4.0;
        }
        if (cat.songs.isNotEmpty) {
          score += 1.0;
          for (final s in cat.songs.take(5)) {
            final dir = (s.musicDirector ?? '').trim().toLowerCase();
            final sng = (s.singerName ?? '').trim().toLowerCase();
            if (lastDirector.isNotEmpty && dir == lastDirector) {
              score += 2.5;
              break;
            }
            if (lastSinger.isNotEmpty && sng.isNotEmpty && sng == lastSinger) {
              score += 1.5;
              break;
            }
          }
        }
        // Small deterministic tie-breaker so order stays varied
        score += ((i * 7 + DateTime.now().second) % 11) / 100.0;
        scored.add(MapEntry(cat, score));
      }
      scored.sort((a, b) => b.value.compareTo(a.value));

      for (final entry in scored.take(8)) {
        final chosen = entry.key;
        final nextId = chosen.categoryId?.trim() ?? '';
        final nextTitle = chosen.categoryName?.trim() ?? 'Playlist';
        if (nextId.isEmpty) continue;

        List<AudioModel> nextSongs = List<AudioModel>.from(chosen.songs);
        final numericId = nextId.replaceAll(RegExp(r'[^0-9]'), '');
        if (!nextId.startsWith('custom_') &&
            !nextId.startsWith('dj_') &&
            numericId.isNotEmpty) {
          try {
            final fetched = await DatabaseService()
                .getCategorySongs(numericId)
                .timeout(const Duration(seconds: 5));
            if (fetched.isNotEmpty) {
              nextSongs = fetched;
            }
          } catch (_) {}
        } else if ((nextId.startsWith('custom_') || nextId.startsWith('dj_')) &&
            nextSongs.isEmpty) {
          try {
            nextSongs = await DatabaseService().getCustomPlaylistSongs(nextId);
          } catch (_) {}
        }

        if (nextSongs.isEmpty) continue;

        _sessionPlayedPlaylistIds.add(nextId);
        debugPrint(
          '[ARUVI_AUDIO] Finished "$finishedPlaylistName" -> Auto-jumping to playlist "$nextTitle" ($nextId, ${nextSongs.length} songs)',
        );

        await recordRecentPlaylist(
          ArtistCategory(
            categoryId: nextId,
            categoryName: nextTitle,
            categoryImage: chosen.categoryImage ?? nextSongs.first.imageUrl,
            adapterType: chosen.adapterType,
            songs: nextSongs,
          ),
        );

        await playSongs(
          nextSongs,
          initialIndex: 0,
          playlistName: nextTitle,
          playlistId: nextId,
          autoPlay: true,
          fromCarPlay: fromCarPlay,
        );
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] _jumpToNextPlaylist error: $e');
      return false;
    } finally {
      _isAdvancingToNextPlaylist = false;
    }
  }
  
  List<AudioModel> _playlist = [];
  List<AudioModel> get playlist => _playlist;
  int _currentIndex = -1;
  String? _currentPlaylistName;
  String? _currentPlaylistId;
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
  Completer<InterstitialAd?>? _googleAdLoadCompleter;
  Future<void>? _mobileAdsInitFuture;

  String get _googleInterstitialAdUnitId => Platform.isIOS
      ? 'ca-app-pub-3940256099942544/4411468910'
      : 'ca-app-pub-3940256099942544/1033173712';

  Future<void> _ensureMobileAdsInitialized() {
    _mobileAdsInitFuture ??=
        MobileAds.instance.initialize().then((_) {}).catchError((_) {});
    return _mobileAdsInitFuture!;
  }

  Future<InterstitialAd?> _preloadGoogleInterstitialAd({
    Duration? waitTimeout,
  }) async {
    if (!MonetizationService().showAds) {
      isGoogleAdsEnabled = false;
      if (_googleInterstitialAd != null) {
        _googleInterstitialAd?.dispose();
        _googleInterstitialAd = null;
      }
      return null;
    }

    isGoogleAdsEnabled = true;
    if (_googleInterstitialAd != null) {
      return _googleInterstitialAd;
    }

    if (_isGoogleAdLoading && _googleAdLoadCompleter != null) {
      if (waitTimeout != null) {
        return _googleAdLoadCompleter!.future.timeout(
          waitTimeout,
          onTimeout: () => _googleInterstitialAd,
        );
      }
      return _googleAdLoadCompleter!.future;
    }

    _isGoogleAdLoading = true;
    final completer = Completer<InterstitialAd?>();
    _googleAdLoadCompleter = completer;

    await _ensureMobileAdsInitialized();
    if (!MonetizationService().showAds) {
      _isGoogleAdLoading = false;
      _googleAdLoadCompleter = null;
      if (!completer.isCompleted) completer.complete(null);
      return null;
    }

    InterstitialAd.load(
      adUnitId: _googleInterstitialAdUnitId,
      request: const AdRequest(),
      adLoadCallback: InterstitialAdLoadCallback(
        onAdLoaded: (ad) {
          _isGoogleAdLoading = false;
          _googleAdLoadCompleter = null;
          if (!MonetizationService().showAds) {
            ad.dispose();
            _googleInterstitialAd = null;
            if (!completer.isCompleted) completer.complete(null);
          } else {
            _googleInterstitialAd = ad;
            debugPrint('Google Interstitial Ad pre-loaded successfully.');
            if (!completer.isCompleted) completer.complete(ad);
          }
        },
        onAdFailedToLoad: (LoadAdError error) {
          debugPrint('Google Interstitial Ad failed to load: $error');
          _isGoogleAdLoading = false;
          _googleAdLoadCompleter = null;
          if (!completer.isCompleted) completer.complete(null);
        },
      ),
    );

    if (waitTimeout != null) {
      return completer.future.timeout(
        waitTimeout,
        onTimeout: () => _googleInterstitialAd,
      );
    }
    return completer.future;
  }

  /// Invoked when playback is blocked by Monetization Mode (e.g. Subscription Mode + Free/Expired user)
  void Function(String reason)? onPlaybackBlocked;

  /// Invoked before starting any non-Listen-Together song or playlist so active rooms exit cleanly.
  Future<void> Function()? onExternalPlaybackRequested;

  bool _isListenTogetherMode = false;
  bool get isListenTogetherMode => _isListenTogetherMode;
  void exitListenTogetherMode() {
    _isListenTogetherMode = false;
  }

  Future<void> fetchAdSettings() async {
    final bool shouldShow = MonetizationService().showAds;
    if (isGoogleAdsEnabled != shouldShow) {
      isGoogleAdsEnabled = shouldShow;
      if (!isGoogleAdsEnabled && _googleInterstitialAd != null) {
        _googleInterstitialAd?.dispose();
        _googleInterstitialAd = null;
      }
      _notifySongOrStateChanged();
    }
    if (shouldShow && _googleInterstitialAd == null && !_isGoogleAdLoading) {
      unawaited(_preloadGoogleInterstitialAd());
    }
  }

  AudioModel? get currentSong => _currentIndex >= 0 && _currentIndex < _playlist.length ? _playlist[_currentIndex] : null;
  String? get currentPlaylistName => _currentPlaylistName;
  String? get currentPlaylistId => _currentPlaylistId;

  bool isCategoryActive(
    ArtistCategory category, {
    String? activeLivePlaylistId,
    String? activeLivePlaylistName,
  }) {
    final catId = category.categoryId?.toString().trim() ?? '';
    final catName = category.categoryName?.trim() ?? '';

    if (activeLivePlaylistId != null && activeLivePlaylistId.isNotEmpty) {
      if (catId.isNotEmpty && catId == activeLivePlaylistId.trim()) {
        return true;
      }
      if (catId.isEmpty &&
          catName.isNotEmpty &&
          activeLivePlaylistName != null &&
          catName == activeLivePlaylistName.trim()) {
        return true;
      }
      return false;
    }

    if (currentSong == null) return false;

    if (_currentPlaylistId != null && _currentPlaylistId!.trim().isNotEmpty) {
      return catId.isNotEmpty && catId == _currentPlaylistId!.trim();
    }

    if (_currentPlaylistName != null &&
        _currentPlaylistName!.trim().isNotEmpty) {
      final cleanName = _currentPlaylistName!
          .replaceFirst(RegExp(r'^🎧\s*'), '')
          .replaceFirst(RegExp(r'\s*\(DJ Mix\)$'), '')
          .trim();
      const genericSources = {
        'Aruvi Recommended',
        'Recently Uploaded',
        'Recently Uploaded Songs',
        'AI Recommendation',
        'Song',
        'Playlist',
        'Search Results',
      };
      if (cleanName.isNotEmpty && !genericSources.contains(cleanName)) {
        return catName.isNotEmpty && catName == cleanName;
      }
    }

    if (category.adapterType == 3 ||
        category.adapterType == 4 ||
        category.adapterType == 5 ||
        category.adapterType == 6) {
      return false;
    }

    return (catId.isNotEmpty && currentSong?.categoryId == catId) ||
        (catName.isNotEmpty && currentSong?.categoryName == catName);
  }
  bool _isRecoveringIosAudio = false;
  bool get isPlaying => isAdPlaying
      ? (_adPlayer?.value.isPlaying ?? false)
      : (_isRecoveringIosAudio || _player.playing);
  bool _isPreparingSong = false;
  String? _loadingSongId;
  String? _loadingAudioUrl;

  bool get isBufferingOrLoading =>
      _isPreparingSong ||
      (!isAdPlaying &&
          (_player.processingState == ProcessingState.loading ||
              _player.processingState == ProcessingState.buffering));

  bool isSongLoading(AudioModel song) {
    if (!isBufferingOrLoading) return false;
    final active = currentSong;
    if (active != null) {
      if (song.songId != null &&
          song.songId!.isNotEmpty &&
          active.songId == song.songId) {
        return true;
      }
      if (song.audioUrl != null &&
          song.audioUrl!.isNotEmpty &&
          active.audioUrl == song.audioUrl) {
        return true;
      }
    }
    if (_loadingSongId != null &&
        _loadingSongId!.isNotEmpty &&
        song.songId == _loadingSongId) {
      return true;
    }
    if (_loadingAudioUrl != null &&
        _loadingAudioUrl!.isNotEmpty &&
        song.audioUrl == _loadingAudioUrl) {
      return true;
    }
    return false;
  }
  Duration? _pendingSeekPosition;
  DateTime? _pendingSeekUntil;

  Duration get position {
    if (isAdPlaying) {
      return _adPlayer?.value.position ?? Duration.zero;
    }
    if (_pendingSeekPosition != null && _pendingSeekUntil != null) {
      if (DateTime.now().isBefore(_pendingSeekUntil!) &&
          (_player.position - _pendingSeekPosition!).abs() >
              const Duration(milliseconds: 850)) {
        return _pendingSeekPosition!;
      }
      _pendingSeekPosition = null;
      _pendingSeekUntil = null;
    }
    return _player.position;
  }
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
    if (isAdPlaying || MonetizationService().isTransportRestricted) {
      if (_loopMode != LoopMode.off) {
        _loopMode = LoopMode.off;
        await _player.setLoopMode(_loopMode);
        _notifySongOrStateChanged();
      }
      return;
    }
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
    try {
      WidgetsBinding.instance.addObserver(this);
    } catch (_) {}
    unawaited(_initAudioSession());
    fetchAdSettings();
    MonetizationService().addListener(() {
      if (MonetizationService().isTransportRestricted && _loopMode != LoopMode.off) {
        _loopMode = LoopMode.off;
        _player.setLoopMode(_loopMode);
        _notifySongOrStateChanged();
      }
      fetchAdSettings();
    });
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
        } else if (!_isListenTogetherMode && _loopMode == LoopMode.off && !isAdPlaying && !_player.hasNext) {
          unawaited(_jumpToNextPlaylist());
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

      // Ad prefetching: 5 seconds before song ends (never during synchronized Listen Together)
      if (!_isListenTogetherMode && _player.duration != null && !_isClipModeActive && !isAdPlaying && _player.playing) {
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
        _pendingSeekPosition = null;
        _pendingSeekUntil = null;
        if (_currentIndex != -1 && _currentIndex < _playlist.length) {
          if (!_isListenTogetherMode) {
            _checkForAd();
          }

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
        } else {
          await prefs.remove('last_playlist_name');
        }
        if (_currentPlaylistId != null && _currentPlaylistId!.isNotEmpty) {
          await prefs.setString('last_playlist_id', _currentPlaylistId!);
        } else {
          await prefs.remove('last_playlist_id');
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

  static Uri? normalizeArtUri(String? url) {
    if (url == null || url.trim().isEmpty) return null;
    String clean = url.trim();
    if (clean.startsWith('android.resource://')) {
      return Uri.tryParse(clean);
    }
    clean = clean.replaceAll('http://192.168.0.188:3000', 'https://aruvi.thirai.net');
    clean = clean.replaceAll('https://192.168.0.188:3000', 'https://aruvi.thirai.net');
    clean = clean.replaceAll('http://localhost:3000', 'https://aruvi.thirai.net');
    clean = clean.replaceAll('https://localhost:3000', 'https://aruvi.thirai.net');
    clean = clean.replaceAll('http://aruvi.thirai.net', 'https://aruvi.thirai.net');
    if (clean.startsWith('/uploads/')) {
      clean = 'https://aruvi.thirai.net$clean';
    } else if (clean.startsWith('uploads/')) {
      clean = 'https://aruvi.thirai.net/$clean';
    }
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) {
      return null;
    }
    clean = clean.replaceAll(' ', '%20');
    return Uri.tryParse(clean);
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

    final artUri = normalizeArtUri(song.imageUrl) ?? normalizeArtUri(fallbackArtworkUrl);

    final mediaItem = MediaItem(
      id: song.songId?.toString() ?? song.audioName ?? 'unknown',
      album: song.categoryName ?? 'Unknown Album',
      title: song.audioName ?? 'Unknown Title',
      artist: song.displaySubtitle,
      artUri: artUri,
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
      _currentPlaylistId = prefs.getString('last_playlist_id');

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

  Future<void> playSongs(
    List<AudioModel> songs, {
    int initialIndex = 0,
    String? playlistName,
    String? playlistId,
    Duration initialPosition = Duration.zero,
    bool autoPlay = true,
    bool skipPreRollAd = false,
    bool fromListenTogetherSync = false,
    bool fromCarPlay = false,
  }) async {
    if (songs.isEmpty) return;

    if (fromCarPlay) {
      skipPreRollAd = true;
    }

    if (!fromListenTogetherSync && onExternalPlaybackRequested != null) {
      await onExternalPlaybackRequested!();
    }
    _isListenTogetherMode = fromListenTogetherSync;
    if (fromListenTogetherSync && _loopMode != LoopMode.off) {
      _loopMode = LoopMode.off;
      unawaited(_player.setLoopMode(LoopMode.off));
    }

    final targetSong = (initialIndex >= 0 && initialIndex < songs.length) ? songs[initialIndex] : songs.first;
    _isPreparingSong = true;
    _loadingSongId = targetSong.songId;
    _loadingAudioUrl = targetSong.audioUrl;
    _playlist = songs;
    _currentIndex = initialIndex;
    _currentPlaylistName = playlistName;
    _currentPlaylistId = playlistId;
    _isClipModeActive = false; // Reset clip mode when playing new playlist/song
    if (!fromListenTogetherSync && playlistId != null && playlistId.trim().isNotEmpty) {
      _sessionPlayedPlaylistIds.add(playlistId.trim());
      unawaited(
        _recordPlaylistFromPlaySongs(
          playlistId: playlistId,
          playlistName: playlistName,
          songs: songs,
        ),
      );
    }
    _notifySongOrStateChanged();

    final monetization = MonetizationService();
    if (!monetization.canPlay) {
      _isPreparingSong = false;
      _loadingSongId = null;
      _loadingAudioUrl = null;
      await _player.pause();
      onPlaybackBlocked?.call(
        monetization.playbackReason ?? 'An active subscription is required to play songs.',
      );
      _notifySongOrStateChanged();
      return;
    }

    // In CarPlay (or when already verified), validate in background so cellular latency never blocks instant start
    if (fromCarPlay) {
      unawaited(monetization.verifyPlaybackPermission(songId: targetSong.songId).then((allowed) async {
        if (!allowed) {
          await _player.pause();
          onPlaybackBlocked?.call(
            monetization.playbackReason ?? 'An active subscription is required to play songs.',
          );
          _notifySongOrStateChanged();
        }
      }));
    } else {
      final allowedByBackend = await monetization.verifyPlaybackPermission(songId: targetSong.songId);
      if (!allowedByBackend) {
        _isPreparingSong = false;
        _loadingSongId = null;
        _loadingAudioUrl = null;
        await _player.pause();
        onPlaybackBlocked?.call(
          monetization.playbackReason ?? 'An active subscription is required to play songs.',
        );
        _notifySongOrStateChanged();
        return;
      }
    }
    
    try {
      final List<AudioSource> audioSources = [];
      final dir = await getApplicationDocumentsDirectory();
      final bool allowOffline = monetization.canDownload;
      final Set<String> downloadedIds = allowOffline
          ? await DatabaseService().getAllDownloadedSongIds()
          : const <String>{};
      final String? playlistFallbackArt = songs.firstWhere(
        (s) => s.imageUrl != null && s.imageUrl!.trim().isNotEmpty,
        orElse: () => targetSong,
      ).imageUrl;
      
      for (var song in songs) {
        String? localPath;
        if (allowOffline && song.songId != null && downloadedIds.contains(song.songId)) {
          final localFile = File('${dir.path}/song_${song.songId}.mp3');
          if (localFile.existsSync()) {
            localPath = localFile.path;
            song.isDownloaded = true;
          } else {
            song.isDownloaded = false;
          }
        } else {
          song.isDownloaded = false;
        }
        audioSources.add(
          _createAudioSource(
            song,
            localPath: localPath,
            fallbackArtworkUrl: playlistFallbackArt,
          ),
        );
      }
      _audioSource = ConcatenatingAudioSource(children: audioSources);
      _queuedCount = 0;
      
      // Pause BEFORE setting audio source to prevent 2-sec audio bleed
      await _player.pause();
      if (Platform.isIOS) {
        await ensureIosPlaybackActive(forceKickRate: false);
      }
      await _player.setAudioSource(_audioSource!, initialIndex: initialIndex, initialPosition: initialPosition);
      _saveState(); // Save after setting new playlist
      
      // Explicitly check for ad when a new playlist/song is selected (skipped during live Listen Together sync or CarPlay/Android Auto)
      if (!skipPreRollAd && !fromCarPlay) {
        await _checkForAd();
      }
      
      if (!isAdPlaying && autoPlay) {
        _preDuckVolume = null;
        if (_player.volume < 0.95) {
          await _player.setVolume(1.0);
        }
        await _acquireAudioFocus();
        if (Platform.isIOS) {
          await ensureIosPlaybackActive(forceKickRate: false, userInitiatedPlay: true);
        }
        unawaited(_player.play());
        if (Platform.isIOS) {
          _scheduleIosPlaybackKick();
        }
      }
    } catch (e) {
      debugPrint("Error loading audio source: $e");
      await _player.pause();
    } finally {
      _isPreparingSong = false;
      _loadingSongId = null;
      _loadingAudioUrl = null;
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
    final monetization = MonetizationService();
    if (!monetization.canPlay) {
      await _player.pause();
      onPlaybackBlocked?.call(
        monetization.playbackReason ?? 'An active subscription is required to play songs.',
      );
      _notifySongOrStateChanged();
      return;
    }

    unawaited(monetization.verifyPlaybackPermission(songId: currentSong?.songId).then((allowedByBackend) async {
      if (!allowedByBackend) {
        await _player.pause();
        onPlaybackBlocked?.call(
          monetization.playbackReason ?? 'An active subscription is required to play songs.',
        );
        _notifySongOrStateChanged();
      }
    }));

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
        _preDuckVolume = null;
        if (_player.volume < 0.95) {
          await _player.setVolume(1.0);
        }
        await _acquireAudioFocus();
        if (Platform.isIOS) {
          await ensureIosPlaybackActive(forceKickRate: false, userInitiatedPlay: true);
        }
        unawaited(_player.play());
        if (Platform.isIOS) {
          await kickIosPlayerRateIfPlaying();
          _scheduleIosPlaybackKick();
        }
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
    _wasPausedByTransientInterruption = false;
    _pendingPhoneCallResumeUntilMs = 0;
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
          _wasPausedByTransientInterruption = false;
          _pendingPhoneCallResumeUntilMs = 0;
          await _adPlayer?.pause();
        } else {
          await _adPlayer?.play();
        }
      } else {
        if (_player.playing) {
          _wasPausedByTransientInterruption = false;
          _pendingPhoneCallResumeUntilMs = 0;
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
      _pendingSeekPosition = position;
      _pendingSeekUntil = DateTime.now().add(const Duration(milliseconds: 1200));
      notifyListeners();
      await _player.seek(position);
      notifyListeners();
    }
  }

  /// Fast in-place track switch within an already-loaded ConcatenatingAudioSource
  /// (avoids rebuilding audio sources or aborting active streams during Listen Together).
  Future<void> seekToPlaylistIndex(
    int targetIndex, {
    Duration position = Duration.zero,
    bool autoPlay = true,
  }) async {
    if (_audioSource == null || targetIndex < 0 || targetIndex >= _playlist.length) {
      return;
    }
    _currentIndex = targetIndex;
    await _player.seek(position, index: targetIndex);
    if (autoPlay) {
      await _acquireAudioFocus();
      if (Platform.isIOS) {
        await ensureIosPlaybackActive(forceKickRate: false, userInitiatedPlay: true);
      }
      unawaited(_player.play());
      if (Platform.isIOS) {
        _scheduleIosPlaybackKick();
      }
    } else {
      await _player.pause();
    }
    _saveState();
    _notifySongOrStateChanged();
  }

  Future<void> skipToNext({bool autoPlay = true}) async {
    if (isAdPlaying || MonetizationService().isTransportRestricted) return;
    if (_playlist.isEmpty) return;
    final wasPlaying = _player.playing || autoPlay || _isPreparingSong;
    debugPrint('[ARUVI_AUDIO] skipToNext(autoPlay: $autoPlay) called: hasNext=${_player.hasNext}, isPreparing=$_isPreparingSong, wasPlaying=$wasPlaying, currentIndex=$_currentIndex, total=${_playlist.length}');
    if (wasPlaying) {
      await _acquireAudioFocus();
      if (Platform.isIOS) {
        await ensureIosPlaybackActive(forceKickRate: false, userInitiatedPlay: true);
      }
    }
    if (!_isPreparingSong && _player.hasNext) {
      await _player.seekToNext();
      if (wasPlaying) {
        unawaited(_player.play());
        if (Platform.isIOS) _scheduleIosPlaybackKick();
      }
    } else if (_isPreparingSong && _playlist.length > 1 && _currentIndex < _playlist.length - 1) {
      final nextIndex = _currentIndex + 1;
      _currentIndex = nextIndex;
      unawaited(playSongs(
        _playlist,
        initialIndex: nextIndex,
        playlistName: _currentPlaylistName,
        playlistId: _currentPlaylistId,
        autoPlay: wasPlaying,
        skipPreRollAd: true,
        fromCarPlay: Platform.isIOS,
      ));
      return;
    } else {
      if (!_isListenTogetherMode && _loopMode == LoopMode.off) {
        final jumped = await _jumpToNextPlaylist(fromCarPlay: Platform.isIOS);
        if (jumped) return;
      }
      if (_playlist.length > 1) {
        final nextIndex = (_currentIndex + 1) % _playlist.length;
        _currentIndex = nextIndex;
        if (!_isPreparingSong && _audioSource != null) {
          await _player.seek(Duration.zero, index: nextIndex);
          if (wasPlaying) {
            unawaited(_player.play());
            if (Platform.isIOS) _scheduleIosPlaybackKick();
          }
        } else {
          unawaited(playSongs(
            _playlist,
            initialIndex: nextIndex,
            playlistName: _currentPlaylistName,
            playlistId: _currentPlaylistId,
            autoPlay: wasPlaying,
            skipPreRollAd: true,
            fromCarPlay: Platform.isIOS,
          ));
          return;
        }
      } else {
        await _player.seek(Duration.zero, index: 0);
        if (wasPlaying) {
          unawaited(_player.play());
          if (Platform.isIOS) _scheduleIosPlaybackKick();
        }
      }
    }
    _notifySongOrStateChanged();
  }

  Future<void> skipToPrevious({bool autoPlay = true}) async {
    if (isAdPlaying || MonetizationService().isTransportRestricted) return;
    if (_playlist.isEmpty) return;
    final wasPlaying = _player.playing || autoPlay || _isPreparingSong;
    debugPrint('[ARUVI_AUDIO] skipToPrevious(autoPlay: $autoPlay) called: hasPrevious=${_player.hasPrevious}, isPreparing=$_isPreparingSong, wasPlaying=$wasPlaying, currentIndex=$_currentIndex, pos=${_player.position.inSeconds}s');
    if (wasPlaying) {
      await _acquireAudioFocus();
      if (Platform.isIOS) {
        await ensureIosPlaybackActive(forceKickRate: false, userInitiatedPlay: true);
      }
    }
    if (!_isPreparingSong && _player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      if (wasPlaying) {
        unawaited(_player.play());
        if (Platform.isIOS) _scheduleIosPlaybackKick();
      }
    } else if (!_isPreparingSong && _player.hasPrevious) {
      await _player.seekToPrevious();
      if (wasPlaying) {
        unawaited(_player.play());
        if (Platform.isIOS) _scheduleIosPlaybackKick();
      }
    } else if (_playlist.length > 1) {
      final prevIndex = (_currentIndex - 1 + _playlist.length) % _playlist.length;
      _currentIndex = prevIndex;
      if (!_isPreparingSong && _audioSource != null) {
        await _player.seek(Duration.zero, index: prevIndex);
        if (wasPlaying) {
          unawaited(_player.play());
          if (Platform.isIOS) _scheduleIosPlaybackKick();
        }
      } else {
        unawaited(playSongs(
          _playlist,
          initialIndex: prevIndex,
          playlistName: _currentPlaylistName,
          playlistId: _currentPlaylistId,
          autoPlay: wasPlaying,
          skipPreRollAd: true,
          fromCarPlay: Platform.isIOS,
        ));
        return;
      }
    } else {
      await _player.seek(Duration.zero, index: 0);
      if (wasPlaying) {
        unawaited(_player.play());
        if (Platform.isIOS) _scheduleIosPlaybackKick();
      }
    }
    _notifySongOrStateChanged();
  }

  static const MethodChannel _volumeChannel = MethodChannel('com.saalai.salaimusicapp/volume');
  static const MethodChannel _speechAudioChannel = MethodChannel('com.saalai.salaimusicapp/speech_audio');

  /// Ensures iOS AVAudioSession is active (`setActive(true)`) and routed to speaker/Bluetooth
  /// (never `.soloAmbient` or deactivated by `speech_to_text`), and kicks `AVQueuePlayer.rate`
  /// if CoreAudio paused the underlying `AVQueuePlayer` while `just_audio` still marks `playing == true`.
  Future<void> ensureIosPlaybackActive({
    bool forceKickRate = true,
    bool? voiceActive,
    bool? inBackground,
    bool userInitiatedPlay = false,
  }) async {
    if (!Platform.isIOS) return;
    try {
      await _speechAudioChannel.invokeMethod('ensureAudioSession', {
        if (voiceActive != null) 'voiceActive': voiceActive,
        if (inBackground != null) 'inBackground': inBackground,
        if (userInitiatedPlay) 'userInitiatedPlay': true,
      });
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] ensureIosPlaybackActive channel error: $e');
    }
    if (forceKickRate) {
      await kickIosPlayerRateIfPlaying();
    }
  }

  /// On iOS, `just_audio`'s `AudioPlayer.m` ignores `_player.play()` when `_playing` is already `YES`,
  /// even if iOS CoreAudio paused `AVQueuePlayer.rate` to `0.0` during an `AVAudioSession` transition.
  /// Calling `setSpeed(speed)` unconditionally sets `_player.rate = speed` on the native `AVQueuePlayer`.
  Future<void> kickIosPlayerRateIfPlaying({bool hardRebind = false}) async {
    if (!Platform.isIOS) return;
    if (isAdPlaying || (!_player.playing && !_isRecoveringIosAudio)) return;
    try {
      final targetVol = _preDuckVolume != null ? 0.25 : (_player.volume <= 0.05 ? 1.0 : _player.volume);
      await _player.setVolume(targetVol);
      final currentSpeed = _player.speed <= 0 ? 1.0 : _player.speed;
      if (hardRebind && _player.playing && !lostFocusToExternalApp) {
        _isRecoveringIosAudio = true;
        try {
          await _player.pause();
          await _speechAudioChannel.invokeMethod('ensureAudioSession', {
            'inBackground': !_isAppInForeground,
          });
          unawaited(_player.play());
        } finally {
          _isRecoveringIosAudio = false;
        }
      }
      await _player.setSpeed(currentSpeed);
    } catch (e) {
      _isRecoveringIosAudio = false;
      debugPrint('[ARUVI_AUDIO] kickIosPlayerRateIfPlaying error: $e');
    }
  }

  /// Restores full volume, switches iOS AVAudioSession out of `.playAndRecord` back to `.playback`
  /// (unless hands-free ambient voice is actively listening), and rebinds `AVQueuePlayer` output
  /// so closing the modal mic sheet never leaves playback silent on iOS.
  Future<void> recoverIosPlaybackAfterMicClosed({required bool voiceStillActive}) async {
    final restore = _preDuckVolume ?? 1.0;
    _preDuckVolume = null;
    try {
      await _player.setVolume(restore <= 0.35 ? 1.0 : restore);
    } catch (_) {}

    if (!Platform.isIOS) return;
    if (lostFocusToExternalApp) return;

    await ensureIosPlaybackActive(
      forceKickRate: true,
      voiceActive: voiceStillActive && _isAppInForeground,
      inBackground: !_isAppInForeground,
      userInitiatedPlay: !voiceStillActive,
    );
  }

  void _scheduleIosPlaybackKick() {
    if (!Platform.isIOS) return;
    for (final delayMs in const [180, 450, 850]) {
      Future.delayed(Duration(milliseconds: delayMs), () {
        if (!isAdPlaying && _player.playing) {
          ensureIosPlaybackActive(forceKickRate: true);
        }
      });
    }
  }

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
      if (_preDuckVolume == null || _player.volume > 0.35) {
        _preDuckVolume = _player.volume;
      }
      await _player.setVolume(0.25);
      debugPrint('[ARUVI_AUDIO] duckVolume: lowered player volume to 0.25');
    } catch (e) {
      debugPrint('[ARUVI_AUDIO] duckVolume error: $e');
    }
  }

  Future<void> unduckVolume() async {
    try {
      final restore = _preDuckVolume ?? 1.0;
      _preDuckVolume = null;
      await _player.setVolume(restore);
      if (Platform.isIOS) {
        await ensureIosPlaybackActive(forceKickRate: true);
        _scheduleIosPlaybackKick();
      }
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

  Future<void> _closeAd() async {
    if (!isAdPlaying) return;
    isAdPlaying = false;
    _currentAd = null;
    _adPlayer?.pause();
    _adPlayer?.dispose();
    _adPlayer = null;
    _notifySongOrStateChanged();
    await _acquireAudioFocus();
    if (Platform.isIOS) {
      await ensureIosPlaybackActive(forceKickRate: false, userInitiatedPlay: true);
    }
    unawaited(_player.play());
    if (Platform.isIOS) {
      _scheduleIosPlaybackKick();
    }
  }

  Future<void> _prefetchAd() async {
    if (!MonetizationService().showAds) {
      isGoogleAdsEnabled = false;
      if (_googleInterstitialAd != null) {
        _googleInterstitialAd?.dispose();
        _googleInterstitialAd = null;
      }
      if (_prefetchedAdController != null) {
        _prefetchedAdController?.dispose();
        _prefetchedAdController = null;
        _prefetchedAd = null;
        _adPrefetchedAndReady = false;
      }
      return;
    }

    isGoogleAdsEnabled = true;
    if (_googleInterstitialAd == null && !_isGoogleAdLoading) {
      unawaited(_preloadGoogleInterstitialAd());
    }

    if (_isAdPrefetching || _adPrefetchedAndReady) return;
    _isAdPrefetching = true;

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

    final monetization = MonetizationService();
    if (!monetization.showAds) {
      if (_googleInterstitialAd != null) {
        _googleInterstitialAd?.dispose();
        _googleInterstitialAd = null;
      }
      if (_prefetchedAdController != null) {
        _prefetchedAdController?.dispose();
        _prefetchedAdController = null;
        _prefetchedAd = null;
        _adPrefetchedAndReady = false;
      }
      _isCheckingForAd = false;
      return;
    }

    if (monetization.canDownload && currentSong != null && currentSong!.isDownloaded) {
      _isCheckingForAd = false;
      return;
    }

    try {
      isGoogleAdsEnabled = monetization.showAds;
      if (isGoogleAdsEnabled && _googleInterstitialAd == null) {
        await _preloadGoogleInterstitialAd(
          waitTimeout: const Duration(milliseconds: 3500),
        );
      }

      // 1. Check if Google Ad is ready (and Google Ads are enabled)
      if (isGoogleAdsEnabled && _googleInterstitialAd != null) {
        final adToShow = _googleInterstitialAd!;
        _googleInterstitialAd = null;
        await _player.pause();
        adErrorMessage = null;
        isAdPlaying = true;
        _notifySongOrStateChanged();
        
        adToShow.fullScreenContentCallback = FullScreenContentCallback(
          onAdDismissedFullScreenContent: (InterstitialAd ad) {
            ad.dispose();
            unawaited(_closeAd());
          },
          onAdFailedToShowFullScreenContent: (InterstitialAd ad, AdError error) {
            debugPrint('Google Ad failed to show: $error');
            ad.dispose();
            unawaited(_closeAd());
          },
        );
        
        await adToShow.show();
        _isCheckingForAd = false;
        
        // Pre-load the next ad in the background
        unawaited(_prefetchAd());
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

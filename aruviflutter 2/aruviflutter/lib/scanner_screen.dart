import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'playlist_screen.dart';
import 'models/artist_category.dart';
import 'models/audio_model.dart';
import 'services/database_service.dart';
import 'services/audio_service.dart';
import 'aruvi_code_generator_sheet.dart' show AruviCodeUtils;


// ─────────────────────────────────────────────────────────────────

// ─────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────
class ScannerScreen extends StatefulWidget {
  final void Function(ArtistCategory playlist)? onPlaylistScanned;
  final void Function(AudioModel song)? onSongScanned;
  const ScannerScreen({super.key, this.onPlaylistScanned, this.onSongScanned});

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  CameraController? _controller;
  bool _isInitialized = false;
  bool _isProcessing = false;
  bool _isAnalyzing = false; // throttle: only one frame at a time
  bool _isCameraBusy = false;

  late final AnimationController _scanAnimController;

  final Map<String, ArtistCategory> _playlistMap = {};
  final Map<String, String> _songToCategoryMap = {};
  final Map<String, AudioModel> _songMap = {};
  String? _cachedLastGeneratedId;
  String _loadingText = 'Loading...';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scanAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    _loadData().then((_) {
      if (mounted) _initCamera();
    });
  }

  Future<void> _disposeController() async {
    final controller = _controller;
    _controller = null;
    if (mounted) {
      setState(() => _isInitialized = false);
    }
    if (controller != null) {
      try {
        if (controller.value.isInitialized && controller.value.isStreamingImages) {
          await controller.stopImageStream();
        }
      } catch (e) {
        debugPrint('⚠️ [Scanner] stopImageStream error during dispose: $e');
      }
      try {
        await controller.dispose();
      } catch (e) {
        debugPrint('⚠️ [Scanner] controller dispose error: $e');
      }
    }
  }

  Future<void> _safeStopImageStream() async {
    try {
      if (_controller != null &&
          _controller!.value.isInitialized &&
          _controller!.value.isStreamingImages) {
        await _controller!.stopImageStream();
      }
    } catch (e) {
      debugPrint('⚠️ [Scanner] safeStopImageStream caught: $e');
    }
  }

  Future<void> _safeStartImageStream() async {
    try {
      if (_controller != null &&
          _controller!.value.isInitialized &&
          !_controller!.value.isStreamingImages &&
          mounted &&
          !_isProcessing) {
        await _controller!.startImageStream(_onCameraFrame);
      }
    } catch (e) {
      debugPrint('⚠️ [Scanner] safeStartImageStream caught: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _scanAnimController.stop();
      _disposeController();
    } else if (state == AppLifecycleState.resumed) {
      if (mounted) {
        if (!_isProcessing && !_scanAnimController.isAnimating) {
          _scanAnimController.repeat(reverse: true);
        }
        _initCamera();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scanAnimController.dispose();
    _disposeController();
    super.dispose();
  }

  // ── API load ────────────────────────────────────────────────────
  Future<void> _loadData() async {
    debugPrint('🔵 [Scanner] _loadData() started');
    try {
      final prefs = await SharedPreferences.getInstance();
      _cachedLastGeneratedId = prefs.getString('last_aruvi_code_id');
      final lastSongJson = prefs.getString('last_aruvi_song_json');
      if (lastSongJson != null && lastSongJson.isNotEmpty) {
        try {
          final s = AudioModel.fromJson(json.decode(lastSongJson));
          final sId = (s.songId ?? '').toLowerCase();
          if (sId.isNotEmpty) {
            final songKey = sId.startsWith('song_') ? sId : 'song_$sId';
            _songMap[songKey] = s;
            if (s.categoryId != null && s.categoryId!.isNotEmpty) {
              final catKey = s.categoryId!.toLowerCase();
              _songToCategoryMap[songKey] = catKey.startsWith('cat_') ? catKey : 'cat_$catKey';
            }
          }
        } catch (_) {}
      }

      if (AruviCodeUtils.lastGeneratedSong != null) {
        final s = AruviCodeUtils.lastGeneratedSong!;
        final sId = (s.songId ?? '').toLowerCase();
        if (sId.isNotEmpty) {
          final songKey = sId.startsWith('song_') ? sId : 'song_$sId';
          _songMap[songKey] = s;
          if (s.categoryId != null && s.categoryId!.isNotEmpty) {
            final catKey = s.categoryId!.toLowerCase();
            _songToCategoryMap[songKey] = catKey.startsWith('cat_') ? catKey : 'cat_$catKey';
          }
        }
      }

      final token = prefs.getString('access_token') ?? '';
      final auth = token.startsWith('Bearer ') ? token : 'Bearer $token';
      debugPrint('🔵 [Scanner] token present: ${token.isNotEmpty}');

      void parseCategories(List? cats) {
        if (cats == null) return;
        for (var cat in cats) {
          final raw = (cat['categoryId'] ?? '').toString().toLowerCase();
          final key = raw.startsWith('cat_') ? raw : 'cat_$raw';
          final playlist = ArtistCategory.fromJson(cat);
          _playlistMap[key] = playlist;

          final songs = cat['songs'] as List?;
          if (songs != null) {
            for (var s in songs) {
              final songRaw = (s['songId'] ?? s['id'] ?? '').toString().toLowerCase();
              if (songRaw.isNotEmpty) {
                final songKey = songRaw.startsWith('song_') ? songRaw : 'song_$songRaw';
                _songToCategoryMap[songKey] = key;
              }
            }
          }

          for (var s in playlist.songs) {
            final sId = (s.songId ?? '').toLowerCase();
            if (sId.isNotEmpty) {
              final songKey = sId.startsWith('song_') ? sId : 'song_$sId';
              _songToCategoryMap[songKey] = key;
              _songMap[songKey] = s;
            }
          }
        }
      }

      void parseSections(List? sections) {
        if (sections == null) return;
        for (var section in sections) {
          parseCategories(section['categories'] as List?);
        }
      }

      // 1. Instant load from SQLite api_cache
      final db = DatabaseService();
      for (final endpoint in ['api/home', 'api/artist', 'api/devotional']) {
        try {
          final cached = await db.getApiCache(endpoint);
          if (cached != null) {
            final data = json.decode(cached);
            parseSections(data['sections'] as List?);
          }
        } catch (_) {}
      }

      // 2. Load from liked songs
      try {
        final liked = await db.getLikedSongs();
        for (var s in liked) {
          final sId = (s.songId ?? '').toLowerCase();
          if (sId.isNotEmpty) {
            final songKey = sId.startsWith('song_') ? sId : 'song_$sId';
            _songMap[songKey] = s;
            if (s.categoryId != null && s.categoryId!.isNotEmpty) {
              final catKey = s.categoryId!.toLowerCase();
              _songToCategoryMap[songKey] = catKey.startsWith('cat_') ? catKey : 'cat_$catKey';
            }
          }
        }
      } catch (_) {}

      // 3. Load from current AudioService queue
      final currentAudio = AudioService();
      for (var s in currentAudio.playlist) {
        final sId = (s.songId ?? '').toLowerCase();
        if (sId.isNotEmpty) {
          final songKey = sId.startsWith('song_') ? sId : 'song_$sId';
          _songMap[songKey] = s;
          if (s.categoryId != null && s.categoryId!.isNotEmpty) {
            final catKey = s.categoryId!.toLowerCase();
            _songToCategoryMap[songKey] = catKey.startsWith('cat_') ? catKey : 'cat_$catKey';
          }
        }
      }
      if (currentAudio.currentSong != null) {
        final s = currentAudio.currentSong!;
        final sId = (s.songId ?? '').toLowerCase();
        if (sId.isNotEmpty) {
          final songKey = sId.startsWith('song_') ? sId : 'song_$sId';
          _songMap[songKey] = s;
          if (s.categoryId != null && s.categoryId!.isNotEmpty) {
            final catKey = s.categoryId!.toLowerCase();
            _songToCategoryMap[songKey] = catKey.startsWith('cat_') ? catKey : 'cat_$catKey';
          }
        }
      }

      // 4. Fresh network fetch
      final endpoints = [
        'http://aruvi.thirai.net/api/home',
        'http://aruvi.thirai.net/api/artist',
        'http://aruvi.thirai.net/api/devotional',
      ];

      final responses = await Future.wait(
        endpoints.map((url) => http
            .get(Uri.parse(url), headers: {'Authorization': auth, 'Content-Type': 'application/json'})
            .catchError((_) => http.Response('{}', 500))),
      );

      for (final response in responses) {
        if (response.statusCode == 200) {
          try {
            final data = json.decode(response.body);
            parseSections(data['sections'] as List?);
          } catch (_) {}
        }
      }

      debugPrint('✅ [Scanner] Loaded ${_playlistMap.length} playlists and ${_songToCategoryMap.length} songs');
    } catch (e, st) {
      debugPrint('❌ [Scanner] _loadData error: $e');
      debugPrint(st.toString());
    }
  }

  // ── Camera init ─────────────────────────────────────────────────
  Future<void> _initCamera() async {
    if (_isCameraBusy) return;
    _isCameraBusy = true;
    debugPrint('🔵 [Scanner] _initCamera() started');

    try {
      await _disposeController();

      final cameras = await availableCameras();
      debugPrint('🔵 [Scanner] availableCameras count: ${cameras.length}');
      if (cameras.isEmpty) {
        debugPrint('❌ [Scanner] No cameras found!');
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No camera found on this device'),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Color(0xFF282828),
            ),
          );
        }
        return;
      }

      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      debugPrint('🔵 [Scanner] Using camera: ${back.name}');

      CameraController? newController;

      // Try medium preset first, fall back to low preset if device hardware limits surface combinations
      final presets = [ResolutionPreset.medium, ResolutionPreset.low];
      for (final preset in presets) {
        try {
          final c = CameraController(
            back,
            preset,
            enableAudio: false,
            imageFormatGroup: ImageFormatGroup.yuv420,
          );
          await c.initialize();
          newController = c;
          debugPrint('✅ [Scanner] Camera initialized with preset: $preset');
          break;
        } catch (initErr) {
          debugPrint('⚠️ [Scanner] Preset $preset init failed: $initErr');
        }
      }

      // Fallback without specifying imageFormatGroup if YUV420 combination is not supported
      if (newController == null) {
        try {
          final c = CameraController(
            back,
            ResolutionPreset.low,
            enableAudio: false,
          );
          await c.initialize();
          newController = c;
          debugPrint('✅ [Scanner] Camera initialized with fallback (no format specified)');
        } catch (fallbackErr) {
          debugPrint('❌ [Scanner] Fallback init failed: $fallbackErr');
          rethrow;
        }
      }

      if (!mounted) {
        await newController.dispose();
        return;
      }

      _controller = newController;
      setState(() {
        _isInitialized = true;
      });

      debugPrint('🔵 [Scanner] Starting image stream...');
      await _safeStartImageStream();
      debugPrint('✅ [Scanner] Image stream started');
    } catch (e, st) {
      debugPrint('❌ [Scanner] Camera init error: $e');
      debugPrint(st.toString());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Camera unavailable. You can still scan from photos.'),
            behavior: SnackBarBehavior.floating,
            backgroundColor: Color(0xFF282828),
          ),
        );
      }
    } finally {
      _isCameraBusy = false;
    }
  }

  // ── Frame analysis for live camera ──────────────────────────────
  String? _analyzeGrayscaleFrame(
    Uint8List grayscale,
    int width,
    int height,
    int rowStride,
    bool isRotated,
  ) {
    const int barCount = AruviCodeUtils.barCount; // 23
    final int scanWidth = isRotated ? height : width;
    final int scanHeight = isRotated ? width : height;

    // Scan across the middle 70% of the screen height (15% to 85%), step 8
    final int startLine = (scanHeight * 0.15).toInt();
    final int endLine = (scanHeight * 0.85).toInt();

    for (int linePos = startLine; linePos <= endLine; linePos += 8) {
      // 1. Calculate local contrast in the middle 50% of this scanline
      int minV = 255;
      int maxV = 0;
      final int sampleStart = (scanWidth * 0.25).toInt();
      final int sampleEnd = (scanWidth * 0.75).toInt();

      for (int i = sampleStart; i < sampleEnd; i++) {
        final int idx = isRotated ? i * rowStride + linePos : linePos * rowStride + i;
        if (idx < grayscale.length) {
          final int v = grayscale[idx] & 0xFF;
          if (v < minV) minV = v;
          if (v > maxV) maxV = v;
        }
      }

      if (maxV - minV < 25) continue;
      final int threshold = minV + (maxV - minV) ~/ 3;

      // 2. Detect dark bars along the line (with hysteresis)
      final List<int> rawBarPositions = [];
      bool inBar = false;
      final int searchStart = (scanWidth * 0.10).toInt();
      final int searchEnd = (scanWidth * 0.90).toInt();

      for (int i = searchStart; i < searchEnd; i++) {
        final int idx = isRotated ? i * rowStride + linePos : linePos * rowStride + i;
        if (idx >= grayscale.length) continue;
        final int pixel = grayscale[idx] & 0xFF;

        if (pixel < threshold && !inBar) {
          inBar = true;
          rawBarPositions.add(i);
        } else if (pixel > threshold + 10 && inBar) {
          inBar = false;
        }
      }

      // 3. Merge close bars (noise splitting a bar)
      final List<int> barPositions = [];
      for (int p in rawBarPositions) {
        if (barPositions.isEmpty || (p - barPositions.last) > 6) {
          barPositions.add(p);
        }
      }

      if (barPositions.length >= barCount) {
        // 4. Find the sequence of 23 bars with the most uniform spacing
        int bestStart = 0;
        double bestVariance = double.infinity;
        for (int i = 0; i <= barPositions.length - barCount; i++) {
          final sublist = barPositions.sublist(i, i + barCount);
          final double avgSpacing = (sublist.last - sublist.first) / (barCount - 1);
          double variance = 0;
          for (int j = 1; j < sublist.length; j++) {
            final double diff = (sublist[j] - sublist[j - 1]).toDouble();
            variance += (diff - avgSpacing) * (diff - avgSpacing);
          }
          if (variance < bestVariance) {
            bestVariance = variance;
            bestStart = i;
          }
        }
        final positions = barPositions.sublist(bestStart, bestStart + barCount);

        // 5. Measure heights of each bar upwards and downwards
        final rawHeights = List<int>.filled(barCount, 0);
        int maxH = 0;

        for (int j = 0; j < barCount; j++) {
          final int barX = positions[j];
          int barH = 0;

          // Upwards
          for (int dy = 0; dy >= -100; dy--) {
            final int pY = linePos + dy;
            if (pY < 0) break;
            final int idx2 = isRotated ? barX * rowStride + pY : pY * rowStride + barX;
            if (idx2 < 0 || idx2 >= grayscale.length) break;
            if ((grayscale[idx2] & 0xFF) < threshold + 12) {
              barH++;
            } else {
              break;
            }
          }

          // Downwards
          for (int dy = 1; dy < 100; dy++) {
            final int pY = linePos + dy;
            if (pY >= scanHeight) break;
            final int idx2 = isRotated ? barX * rowStride + pY : pY * rowStride + barX;
            if (idx2 < 0 || idx2 >= grayscale.length) break;
            if ((grayscale[idx2] & 0xFF) < threshold + 12) {
              barH++;
            } else {
              break;
            }
          }

          rawHeights[j] = barH;
          if (barH > maxH) maxH = barH;
        }

        // 6. Convert to levels and check for match directly
        if (maxH > 8) {
          final levels = List<int>.filled(barCount, 0);
          for (int j = 0; j < barCount; j++) {
            levels[j] = (rawHeights[j] * 9 / maxH - 2).round().clamp(0, 7);
          }

          final match = _findMatch(levels);
          if (match != null) {
            debugPrint('🎯 [Scanner] Live matched at linePos=$linePos: $match');
            return match;
          }
        }
      }
    }
    return null;
  }

  void _onCameraFrame(CameraImage image) {
    if (_isAnalyzing || _isProcessing) return;
    _isAnalyzing = true;

    try {
      final yPlane = image.planes[0];
      final bytes = yPlane.bytes;
      final rowStride = yPlane.bytesPerRow;
      final width = image.width;
      final height = image.height;

      // 1. Try rotated (sensor mounted in landscape, phone held in portrait)
      String? matchedId = _analyzeGrayscaleFrame(bytes, width, height, rowStride, true);

      // 2. Fallback: try non-rotated
      matchedId ??= _analyzeGrayscaleFrame(bytes, width, height, rowStride, false);

      if (matchedId != null) {
        _safeStopImageStream();
        _scanAnimController.stop();
        debugPrint('🏆 [Scanner] Live frame MATCHED: $matchedId');
        final id = matchedId;
        if (mounted) {
          setState(() {
            _isProcessing = true;
            _loadingText = id.startsWith('song_') ? 'Loading Song...' : 'Loading Playlist...';
          });
          _handleMatchedId(id);
        }
        return;
      }
    } catch (e, st) {
      debugPrint('❌ [Scanner] Frame error: $e');
      debugPrint(st.toString());
    } finally {
      _isAnalyzing = false;
    }
  }

  // ── Match levels against known IDs (checks forward + reversed) ──
  String? _findMatch(List<int> levels) {
    final reversedLevels = levels.reversed.toList();

    // 0. High priority: check last generated / viewed ID first to avoid collisions
    final candidateLastId = AruviCodeUtils.lastGeneratedId ?? _cachedLastGeneratedId;
    if (candidateLastId != null && candidateLastId.isNotEmpty) {
      final errFwdNew = AruviCodeUtils.matchError(candidateLastId, levels);
      final errRevNew = AruviCodeUtils.matchError(candidateLastId, reversedLevels);
      final errNew = errFwdNew < errRevNew ? errFwdNew : errRevNew;

      final errFwdLeg = AruviCodeUtils.matchLegacyError(candidateLastId, levels);
      final errRevLeg = AruviCodeUtils.matchLegacyError(candidateLastId, reversedLevels);
      final errLeg = errFwdLeg < errRevLeg ? errFwdLeg : errRevLeg;

      final bestLastErr = errNew < errLeg ? errNew : errLeg;
      if (bestLastErr <= 14) {
        debugPrint('🎯 [Scanner] Instant match with candidateLastId: $candidateLastId (score: $bestLastErr)');
        return candidateLastId;
      }
    }

    String? bestMatch;
    int minError = 999;

    // 1. Check all individual songs with NEW formula first
    final allSongKeys = <String>{..._songToCategoryMap.keys, ..._songMap.keys};
    for (final id in allSongKeys) {
      final errFwd = AruviCodeUtils.matchError(id, levels);
      final errRev = AruviCodeUtils.matchError(id, reversedLevels);
      final err = errFwd < errRev ? errFwd : errRev;
      if (err < minError) {
        minError = err;
        bestMatch = id;
      }
    }

    // 2. Check all playlists with NEW formula
    for (final id in _playlistMap.keys) {
      final errFwd = AruviCodeUtils.matchError(id, levels);
      final errRev = AruviCodeUtils.matchError(id, reversedLevels);
      final err = errFwd < errRev ? errFwd : errRev;
      if (err < minError) {
        minError = err;
        bestMatch = id;
      }
    }

    if (minError <= 12) {
      debugPrint('🏆 [Scanner] Best match (new formula): $bestMatch with score: $minError');
      return bestMatch;
    }

    // 3. Fallback: Check songs with LEGACY formula
    for (final id in allSongKeys) {
      final errFwd = AruviCodeUtils.matchLegacyError(id, levels);
      final errRev = AruviCodeUtils.matchLegacyError(id, reversedLevels);
      final err = errFwd < errRev ? errFwd : errRev;
      if (err < minError) {
        minError = err;
        bestMatch = id;
      }
    }

    // 4. Fallback: Check playlists with LEGACY formula
    for (final id in _playlistMap.keys) {
      final errFwd = AruviCodeUtils.matchLegacyError(id, levels);
      final errRev = AruviCodeUtils.matchLegacyError(id, reversedLevels);
      final err = errFwd < errRev ? errFwd : errRev;
      if (err < minError) {
        minError = err;
        bestMatch = id;
      }
    }

    if (minError <= 12) {
      debugPrint('🏆 [Scanner] Best match (legacy formula): $bestMatch with score: $minError');
      return bestMatch;
    }

    return null;
  }

  // ── Handle matched code (Song or Playlist) ───────────────────────
  Future<void> _handleMatchedId(String matchedId) async {
    final isSong = matchedId.startsWith('song_');
    if (mounted) {
      setState(() {
        _loadingText = isSong ? 'Loading Song...' : 'Loading Playlist...';
      });
    }

    String resolvedCatId = matchedId;
    if (!_playlistMap.containsKey(resolvedCatId) && _songToCategoryMap.containsKey(matchedId)) {
      resolvedCatId = _songToCategoryMap[matchedId]!;
    }

    final playlist = _playlistMap[resolvedCatId];

    if (isSong) {
      AudioModel? targetSong;
      List<AudioModel> songsToPlay = [];
      int initialIndex = 0;

      if (_songMap.containsKey(matchedId)) {
        targetSong = _songMap[matchedId];
      }

      if (targetSong == null && AruviCodeUtils.lastGeneratedSong != null) {
        final lastSong = AruviCodeUtils.lastGeneratedSong!;
        final rawId = lastSong.songId ?? lastSong.categoryId ?? '';
        final cleanRaw = (rawId.startsWith('song_') || rawId.startsWith('cat_')) ? rawId : 'song_$rawId';
        if (cleanRaw == matchedId || matchedId == AruviCodeUtils.lastGeneratedId) {
          targetSong = lastSong;
        }
      }

      if (playlist != null && playlist.songs.isNotEmpty) {
        final foundIndex = playlist.songs.indexWhere((s) {
          final sId = (s.songId ?? '').toLowerCase();
          final cleanSId = sId.startsWith('song_') ? sId : 'song_$sId';
          return cleanSId == matchedId;
        });
        if (foundIndex != -1) {
          targetSong ??= playlist.songs[foundIndex];
          songsToPlay = playlist.songs;
          initialIndex = foundIndex;
        }
      }

      // If playlist is empty or didn't contain targetSong, try to fetch playlist songs from DB / API
      if (targetSong != null && songsToPlay.isEmpty && resolvedCatId.isNotEmpty) {
        try {
          final catNum = resolvedCatId.replaceAll('cat_', '');
          final dbSongs = await DatabaseService().getCategorySongs(catNum);
          if (dbSongs.isNotEmpty) {
            final idx = dbSongs.indexWhere((s) {
              final sId = (s.songId ?? '').toLowerCase();
              final cleanSId = sId.startsWith('song_') ? sId : 'song_$sId';
              return cleanSId == matchedId;
            });
            if (idx != -1) {
              songsToPlay = dbSongs;
              initialIndex = idx;
            }
          }
        } catch (_) {}
      }

      if (targetSong != null && songsToPlay.isEmpty) {
        songsToPlay = [targetSong];
        initialIndex = 0;
      }

      if (targetSong != null && songsToPlay.isNotEmpty) {
        // Start playback immediately!
        await AudioService().playSongs(
          songsToPlay,
          initialIndex: initialIndex,
          playlistName: playlist?.categoryName ?? targetSong.categoryName ?? 'Scanned',
        );

        if (!mounted) return;

        if (widget.onSongScanned != null) {
          Navigator.of(context).pop();
          widget.onSongScanned!(targetSong);
          return;
        }

        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop(targetSong);
          return;
        }

        return;
      }

      // Song not found
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Song not found. Try again.'),
            backgroundColor: Color(0xFF282828),
            behavior: SnackBarBehavior.floating,
          ),
        );
        setState(() {
          _isProcessing = false;
        });
        if (!_scanAnimController.isAnimating) {
          _scanAnimController.repeat(reverse: true);
        }
        await _safeStartImageStream();
      }
      return;
    }

    // Otherwise, handle as Playlist
    if (playlist != null && mounted) {
      if (widget.onPlaylistScanned != null) {
        Navigator.of(context).pop();
        widget.onPlaylistScanned!(playlist);
        return;
      }
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(playlist);
        return;
      }
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => PlaylistScreen(
            title: playlist.categoryName ?? 'Scanned Playlist',
            subtitle: playlist.songs.isNotEmpty
                ? '${playlist.songs.length} Songs'
                : 'Playlist',
            imageUrl: playlist.categoryImage ?? '',
            categoryId: resolvedCatId,
            songs: playlist.songs,
          ),
        ),
      );
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Playlist not found. Try again.'),
          backgroundColor: Color(0xFF282828),
          behavior: SnackBarBehavior.floating,
        ),
      );
      setState(() {
        _isProcessing = false;
      });
      if (!_scanAnimController.isAnimating) {
        _scanAnimController.repeat(reverse: true);
      }
      await _safeStartImageStream();
    }
  }

  // ── Gallery scan ────────────────────────────────────────────────
  Future<void> _pickImageAndScan() async {
    try {
      final picker = ImagePicker();
      final XFile? file = await picker.pickImage(source: ImageSource.gallery);
      if (file == null) return;

      setState(() {
        _isProcessing = true;
        _loadingText = 'Scanning Code...';
      });
      _scanAnimController.stop();
      await _safeStopImageStream();

      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final uiImage = frame.image;

      final byteData =
          await uiImage.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) {
        _resumeAfterFail('Could not decode image');
        return;
      }

      final rgbaBytes = byteData.buffer.asUint8List();
      final matchedId = _analyzeBitmapRgba(rgbaBytes, uiImage.width, uiImage.height);

      if (matchedId != null) {
        await _handleMatchedId(matchedId);
      } else {
        _resumeAfterFail('No Aruvi Code found. Try a clearer photo.');
      }
    } catch (e) {
      _resumeAfterFail('Error: $e');
    }
  }

  void _resumeAfterFail(String msg) {
    if (!mounted) return;
    setState(() {
      _isProcessing = false;
    });
    if (!_scanAnimController.isAnimating) {
      _scanAnimController.repeat(reverse: true);
    }
    _safeStartImageStream();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: const Color(0xFF282828),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  /// RGBA bitmap analysis — port of ScannerFragment.analyzeBitmap()
  String? _analyzeBitmapRgba(Uint8List rgba, int width, int height) {
    // Convert RGBA → grayscale
    final grayscale = Uint8List(width * height);
    for (int i = 0; i < width * height; i++) {
      final r = rgba[i * 4];
      final g = rgba[i * 4 + 1];
      final b = rgba[i * 4 + 2];
      grayscale[i] = ((r + g + b) ~/ 3);
    }

    for (int rowY = height ~/ 4; rowY < height * 0.95; rowY += 15) {
      int minV = 255, maxV = 0;
      for (int x = width ~/ 4; x < width * 3 ~/ 4; x++) {
        final v = grayscale[rowY * width + x];
        if (v < minV) minV = v;
        if (v > maxV) maxV = v;
      }
      if (maxV - minV < 30) continue;
      final threshold = minV + (maxV - minV) ~/ 3;

      final List<int> rawBarPositions = [];
      bool inBar = false;
      for (int x = (width * 0.15).toInt(); x < (width * 0.9).toInt(); x++) {
        final v = grayscale[rowY * width + x];
        if (v < threshold && !inBar) {
          inBar = true;
          rawBarPositions.add(x);
        } else if (v > threshold + 10 && inBar) {
          inBar = false;
        }
      }

      final List<int> barPositions = [];
      for (int p in rawBarPositions) {
        if (barPositions.isEmpty || (p - barPositions.last) > 8) {
          barPositions.add(p);
        }
      }

      if (barPositions.length >= AruviCodeUtils.barCount) {
        int bestStart = 0;
        double bestVariance = double.infinity;
        for (int i = 0; i <= barPositions.length - AruviCodeUtils.barCount; i++) {
          final sublist = barPositions.sublist(i, i + AruviCodeUtils.barCount);
          double avgSpacing = (sublist.last - sublist.first) / (AruviCodeUtils.barCount - 1);
          double variance = 0;
          for (int j = 1; j < sublist.length; j++) {
            double diff = (sublist[j] - sublist[j-1]).toDouble();
            variance += (diff - avgSpacing) * (diff - avgSpacing);
          }
          if (variance < bestVariance) {
            bestVariance = variance;
            bestStart = i;
          }
        }
        final positions = barPositions.sublist(bestStart, bestStart + AruviCodeUtils.barCount);

        final rawHeights = List<int>.filled(AruviCodeUtils.barCount, 0);
        int maxH = 0;
        for (int i = 0; i < AruviCodeUtils.barCount; i++) {
          final barX = positions[i];
          int barH = 0;
          
          // Count upwards
          for (int dy = 0; dy >= -120; dy--) {
            final y = rowY + dy;
            if (y < 0) break;
            if (grayscale[y * width + barX] < threshold + 10) {
              barH++;
            } else {
              break;
            }
          }
          
          // Count downwards
          for (int dy = 1; dy < 120; dy++) {
            final y = rowY + dy;
            if (y >= height) break;
            if (grayscale[y * width + barX] < threshold + 10) {
              barH++;
            } else {
              break;
            }
          }
          
          rawHeights[i] = barH;
          if (barH > maxH) maxH = barH;
        }

        if (maxH > 10) {
          final levels = List<int>.filled(AruviCodeUtils.barCount, 0);
          for (int i = 0; i < AruviCodeUtils.barCount; i++) {
            levels[i] = (rawHeights[i] * 9 / maxH - 2).round().clamp(0, 7);
          }
          final match = _findMatch(levels);
          if (match != null) return match;
        }
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final mediaQuery = MediaQuery.of(context);
    final screenW = mediaQuery.size.width;
    final topSafe = mediaQuery.padding.top;
    final bottomSafe = mediaQuery.padding.bottom;

    // Cutout frame dimensions matching Spotify's design
    final cutoutW = (screenW * 0.80).clamp(260.0, 360.0);
    final cutoutH = cutoutW * 1.25;
    final cutoutX = (screenW - cutoutW) / 2;
    final cutoutY = topSafe + 56.0;
    final cutoutRect = Rect.fromLTWH(cutoutX, cutoutY, cutoutW, cutoutH);

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // ── Camera preview (full-bleed cover) ───────────────────
          if (_isInitialized && _controller != null && _controller!.value.isInitialized)
            ClipRect(
              child: SizedBox.expand(
                child: FittedBox(
                  fit: BoxFit.cover,
                  child: SizedBox(
                    width: 100,
                    height: 100 *
                        ((_controller!.value.aspectRatio > 1.0)
                            ? _controller!.value.aspectRatio
                            : (1.0 / (_controller!.value.aspectRatio > 0 ? _controller!.value.aspectRatio : (9 / 16)))),
                    child: CameraPreview(_controller!),
                  ),
                ),
              ),
            )
          else
            const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),

          // ── Dark overlay with clear cutout & crisp white border ──
          CustomPaint(
            size: Size.infinite,
            painter: ScannerOverlayPainter(cutoutRect: cutoutRect),
          ),

          // ── Close button (X) top left ──────────────────────────
          Positioned(
            top: 0,
            left: 0,
            child: SafeArea(
              bottom: false,
              child: Padding(
                padding: const EdgeInsets.only(left: 8.0, top: 4.0),
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white, size: 28),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ),

          // ── Bottom section: Dots, Heading & Select from photos ──
          Positioned(
            top: cutoutRect.bottom + 22,
            left: 24,
            right: 24,
            bottom: bottomSafe + 24,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // ── Spotify-style wave dots indicator ─────────────
                    AnimatedBuilder(
                      animation: _scanAnimController,
                      builder: (context, child) {
                        return Row(
                          mainAxisSize: MainAxisSize.min,
                          children: List.generate(6, (i) {
                            final phase = i / 6.0;
                            final v = (_scanAnimController.value + phase) % 1.0;
                            final opacity = (0.35 + 0.65 * (1.0 - (v - 0.5).abs() * 2)).clamp(0.3, 1.0);
                            return Container(
                              margin: const EdgeInsets.symmetric(horizontal: 2.5),
                              width: 3.5,
                              height: 3.5,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: opacity),
                                shape: BoxShape.circle,
                              ),
                            );
                          }),
                        );
                      },
                    ),
                    const SizedBox(height: 28),

                    // ── Bold instruction heading ──────────────────────
                    const Text(
                      'Point your camera at an Aruvi\nCode',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        letterSpacing: -0.3,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),

                // ── Select from photos text button ────────────────────
                GestureDetector(
                  onTap: _isProcessing ? null : _pickImageAndScan,
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    child: Text(
                      'Select from photos',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // ── Processing overlay ──────────────────────────────────
          if (_isProcessing)
            Container(
              color: Colors.black54,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: Colors.white),
                    const SizedBox(height: 16),
                    Text(
                      _loadingText,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────────────────────────
// Overlay painter with Spotify-style white rectangular frame
// ─────────────────────────────────────────────────────────────────
class ScannerOverlayPainter extends CustomPainter {
  final Rect cutoutRect;

  ScannerOverlayPainter({
    required this.cutoutRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(cutoutRect, const Radius.circular(4));

    // 1. Dark overlay outside cutout (~72% black overlay)
    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());

    final overlayPaint = Paint()
      ..color = const Color(0xB8000000)
      ..style = PaintingStyle.fill;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), overlayPaint);

    final clearPaint = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, clearPaint);

    canvas.restore();

    // 2. Crisp solid white border around cutout (Spotify scanner style)
    final whiteBorderPaint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0;
    canvas.drawRRect(rrect, whiteBorderPaint);
  }

  @override
  bool shouldRepaint(covariant ScannerOverlayPainter oldDelegate) {
    return oldDelegate.cutoutRect != cutoutRect;
  }
}

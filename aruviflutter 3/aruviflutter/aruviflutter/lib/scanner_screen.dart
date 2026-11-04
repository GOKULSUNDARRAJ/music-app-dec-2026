import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:ui' as ui;
import 'playlist_screen.dart';
import 'models/artist_category.dart';
import 'models/audio_model.dart';
import 'services/database_service.dart';
import 'services/audio_service.dart';
import 'aruvi_code_generator_sheet.dart' show AruviCodeUtils;

// ─────────────────────────────────────────────────────────────────
// Enums
// ─────────────────────────────────────────────────────────────────
enum FramePixelFormat {
  yuv,
  bgra,
  rgba,
}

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
  final Map<String, List<int>> _expectedLevels = {};
  final Map<String, List<int>> _legacyLevels = {};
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

  // ── Pre-computation helpers ──────────────────────────────────────
  void _registerId(String id) {
    if (id.isEmpty) return;
    if (!_expectedLevels.containsKey(id)) {
      _expectedLevels[id] = AruviCodeUtils.getLevels(id);
      _legacyLevels[id] = AruviCodeUtils.getLegacyLevels(id);
    }
  }

  void _indexSong(AudioModel s) {
    final rawId = (s.songId ?? '').toString().trim();
    if (rawId.isEmpty) return;
    final clean = rawId.toLowerCase();
    final withPrefix = clean.startsWith('song_') ? clean : 'song_$clean';
    final withoutPrefix = clean.startsWith('song_') ? clean.substring(5) : clean;

    _songMap[withPrefix] = s;
    _songMap[withoutPrefix] = s;
    _registerId(withPrefix);
    _registerId(withoutPrefix);

    if (s.categoryId != null && s.categoryId!.isNotEmpty) {
      final catRaw = s.categoryId!.toString().trim().toLowerCase();
      final catPrefixed = catRaw.startsWith('cat_') ? catRaw : 'cat_$catRaw';
      final catUnprefixed = catRaw.startsWith('cat_') ? catRaw.substring(4) : catRaw;
      _songToCategoryMap[withPrefix] = catPrefixed;
      _songToCategoryMap[withoutPrefix] = catPrefixed;
      _registerId(catPrefixed);
      _registerId(catUnprefixed);
    }
  }

  void _indexPlaylist(ArtistCategory playlist) {
    final rawId = (playlist.categoryId ?? '').toString().trim();
    if (rawId.isEmpty) return;
    final clean = rawId.toLowerCase();
    final withPrefix = clean.startsWith('cat_') ? clean : 'cat_$clean';
    final withoutPrefix = clean.startsWith('cat_') ? clean.substring(4) : clean;

    _playlistMap[withPrefix] = playlist;
    _playlistMap[withoutPrefix] = playlist;
    _registerId(withPrefix);
    _registerId(withoutPrefix);

    for (var s in playlist.songs) {
      _indexSong(s);
    }
  }

  // ── Catalog Data Load ───────────────────────────────────────────
  Future<void> _loadData() async {
    debugPrint('🔵 [Scanner] _loadData() started');
    try {
      final prefs = await SharedPreferences.getInstance();
      _cachedLastGeneratedId = prefs.getString('last_aruvi_code_id');
      if (_cachedLastGeneratedId != null) {
        _registerId(_cachedLastGeneratedId!);
      }
      if (AruviCodeUtils.lastGeneratedId != null) {
        _registerId(AruviCodeUtils.lastGeneratedId!);
      }

      final lastSongJson = prefs.getString('last_aruvi_song_json');
      if (lastSongJson != null && lastSongJson.isNotEmpty) {
        try {
          final s = AudioModel.fromJson(json.decode(lastSongJson));
          _indexSong(s);
        } catch (_) {}
      }
      if (AruviCodeUtils.lastGeneratedSong != null) {
        _indexSong(AruviCodeUtils.lastGeneratedSong!);
      }

      final db = DatabaseService();

      // 1. Instant load from Liked Songs
      try {
        final liked = await db.getLikedSongs();
        for (var s in liked) {
          _indexSong(s);
        }
      } catch (_) {}

      // 2. Load from current AudioService queue
      final currentAudio = AudioService();
      for (var s in currentAudio.playlist) {
        _indexSong(s);
      }
      if (currentAudio.currentSong != null) {
        _indexSong(currentAudio.currentSong!);
      }

      // 3. Load from SQLite api_cache
      for (final endpoint in ['api/home', 'api/artist', 'api/devotional']) {
        try {
          final cached = await db.getApiCache(endpoint);
          if (cached != null) {
            final data = json.decode(cached);
            final sections = data['sections'] as List?;
            if (sections != null) {
              for (var sec in sections) {
                final cats = sec['categories'] as List?;
                if (cats != null) {
                  for (var c in cats) {
                    _indexPlaylist(ArtistCategory.fromJson(c));
                  }
                }
              }
            }
          }
        } catch (_) {}
      }

      // 4. Fetch all 600+ songs from API to populate catalog lookup
      try {
        final allSongs = await db.getAllSongs();
        for (var s in allSongs) {
          _indexSong(s);
        }
      } catch (_) {}

      // 5. Fresh network fetch of category sections
      final token = prefs.getString('access_token') ?? '';
      final auth = token.startsWith('Bearer ') ? token : 'Bearer $token';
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
            final sections = data['sections'] as List?;
            if (sections != null) {
              for (var sec in sections) {
                final cats = sec['categories'] as List?;
                if (cats != null) {
                  for (var c in cats) {
                    _indexPlaylist(ArtistCategory.fromJson(c));
                  }
                }
              }
            }
          } catch (_) {}
        }
      }

      debugPrint('✅ [Scanner] Loaded ${_playlistMap.length ~/ 2} playlists and ${_songMap.length ~/ 2} songs, ${_expectedLevels.length} precomputed codes');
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
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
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
      final format = Platform.isIOS ? ImageFormatGroup.bgra8888 : ImageFormatGroup.yuv420;
      final presets = [ResolutionPreset.medium, ResolutionPreset.low];

      for (final preset in presets) {
        try {
          final c = CameraController(
            back,
            preset,
            enableAudio: false,
            imageFormatGroup: format,
          );
          await c.initialize();
          newController = c;
          debugPrint('✅ [Scanner] Camera initialized with ($preset, $format)');
          break;
        } catch (initErr) {
          debugPrint('⚠️ [Scanner] Preset $preset init failed: $initErr');
        }
      }

      // Fallback without specifying imageFormatGroup if hardware limits format
      if (newController == null) {
        try {
          final c = CameraController(
            back,
            ResolutionPreset.low,
            enableAudio: false,
          );
          await c.initialize();
          newController = c;
          debugPrint('✅ [Scanner] Camera initialized with fallback');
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

  // ── Universal Core Frame Decoder (Local Adaptive Moving Window) ───
  String? _decodeAruviFrame({
    required Uint8List bytes,
    required int width,
    required int height,
    required int rowStride,
    required FramePixelFormat format,
    required bool isTransposed,
  }) {
    const int barCount = AruviCodeUtils.barCount; // 23
    final int scanWidth = isTransposed ? height : width;
    final int scanHeight = isTransposed ? width : height;

    int getLum(int x, int y) {
      final int col = isTransposed ? y : x;
      final int row = isTransposed ? x : y;
      if (col < 0 || col >= width || row < 0 || row >= height) return 255;
      switch (format) {
        case FramePixelFormat.rgba:
          final int idx = row * rowStride + col * 4;
          if (idx + 2 >= bytes.length) return 255;
          return (bytes[idx] * 299 + bytes[idx + 1] * 587 + bytes[idx + 2] * 114) ~/ 1000;
        case FramePixelFormat.bgra:
          final int idx = row * rowStride + col * 4;
          if (idx + 2 >= bytes.length) return 255;
          return (bytes[idx + 2] * 299 + bytes[idx + 1] * 587 + bytes[idx] * 114) ~/ 1000;
        case FramePixelFormat.yuv:
          final int idx = row * rowStride + col;
          if (idx >= bytes.length) return 255;
          return bytes[idx];
      }
    }

    // Scan across 10% to 96% of the frame height (ensures banner at bottom or center is scanned)
    final int startLine = (scanHeight * 0.10).toInt();
    final int endLine = (scanHeight * 0.96).toInt();
    const int windowRadius = 16;

    final lumRow = List<int>.filled(scanWidth, 0);
    final sumRow = List<int>.filled(scanWidth + 1, 0);

    for (int lineY = startLine; lineY <= endLine; lineY += 3) {
      // 1. Fill 1D luminance array and prefix sum for O(1) moving window
      int minV = 255;
      int maxV = 0;
      for (int x = 0; x < scanWidth; x++) {
        final v = getLum(x, lineY);
        lumRow[x] = v;
        sumRow[x + 1] = sumRow[x] + v;
        if (v < minV) minV = v;
        if (v > maxV) maxV = v;
      }

      if (maxV - minV < 15) continue; // Skip completely uniform / flat scanlines

      // 2. Local adaptive threshold: detect dark bars relative to their immediate surrounding
      // This is 100% immune to white brand logos, dark outer card borders, and lighting glares
      int barStart = -1;
      final List<double> barCenters = [];

      final int startX = windowRadius;
      final int endX = scanWidth - windowRadius;

      for (int x = startX; x < endX; x++) {
        final int x0 = (x - windowRadius).clamp(0, scanWidth - 1);
        final int x1 = (x + windowRadius).clamp(0, scanWidth - 1);
        final int localAvg = (sumRow[x1 + 1] - sumRow[x0]) ~/ (x1 - x0 + 1);

        // A bar pixel is noticeably darker than its surrounding background
        final bool isDark = lumRow[x] < (localAvg - 11) && lumRow[x] < 65;

        if (isDark && barStart == -1) {
          barStart = x;
        } else if (!isDark && barStart != -1) {
          final int barW = x - barStart;
          if (barW >= 1 && barW <= 45) {
            barCenters.add((barStart + x - 1) / 2.0);
          }
          barStart = -1;
        }
      }

      if (barCenters.length < barCount) continue;

      // 3. Search for 23 consecutive bars with uniform spacing
      for (int i = 0; i <= barCenters.length - barCount; i++) {
        final sub = barCenters.sublist(i, i + barCount);
        final double totalSpan = sub.last - sub.first;
        final double avgSpacing = totalSpan / (barCount - 1);

        if (avgSpacing < 3.0 || avgSpacing > 45.0) continue;

        bool isUniform = true;
        for (int j = 1; j < barCount; j++) {
          final double diff = sub[j] - sub[j - 1];
          if ((diff - avgSpacing).abs() > avgSpacing * 0.45) {
            isUniform = false;
            break;
          }
        }
        if (!isUniform) continue;

        // 4. Measure heights of each of the 23 bars
        final rawHeights = List<double>.filled(barCount, 0.0);
        for (int j = 0; j < barCount; j++) {
          final int cX = sub[j].round();

          int up = 0;
          while (up < 120 && lineY - up - 1 >= 0) {
            if (getLum(cX, lineY - up - 1) > 55) break;
            up++;
          }

          int down = 0;
          while (down < 120 && lineY + down + 1 < scanHeight) {
            if (getLum(cX, lineY + down + 1) > 55) break;
            down++;
          }

          rawHeights[j] = (up + down + 1).toDouble();
        }

        // 5. Guard bars at index 0 and 22 are level 3 standard
        final double guardH = (rawHeights[0] + rawHeights[22]) / 2.0;
        if (guardH < 4.0) continue;

        // Banner height = guardH / 0.50 = 2.0 * guardH
        // Level step = 0.10 * bannerH = 0.20 * guardH
        // Level base (level 0) = 0.20 * bannerH = 0.40 * guardH
        final levels = List<int>.filled(barCount, 0);
        for (int j = 0; j < barCount; j++) {
          final double normalized = (rawHeights[j] - 0.40 * guardH) / (0.20 * guardH);
          levels[j] = normalized.round().clamp(0, 7);
        }
        levels[0] = 3;
        levels[22] = 3;

        final match = _findMatch(levels);
        if (match != null) {
          debugPrint('🎯 [Scanner] Detected code at lineY=$lineY: $match');
          return match;
        }
      }
    }
    return null;
  }

  void _onCameraFrame(CameraImage image) {
    if (_isAnalyzing || _isProcessing) return;
    _isAnalyzing = true;

    try {
      final plane0 = image.planes[0];
      final bytes = plane0.bytes;
      final rowStride = plane0.bytesPerRow;
      final width = image.width;
      final height = image.height;
      final isBgra = image.format.group == ImageFormatGroup.bgra8888 ||
          (plane0.bytesPerPixel != null && plane0.bytesPerPixel! >= 4) ||
          bytes.length >= width * height * 3;
      final format = isBgra ? FramePixelFormat.bgra : FramePixelFormat.yuv;

      // 1. Try transposed (portrait with standard 90/270 degree sensor)
      String? matchedId = _decodeAruviFrame(
        bytes: bytes,
        width: width,
        height: height,
        rowStride: rowStride,
        format: format,
        isTransposed: true,
      );

      // 2. Fallback: try non-transposed
      matchedId ??= _decodeAruviFrame(
        bytes: bytes,
        width: width,
        height: height,
        rowStride: rowStride,
        format: format,
        isTransposed: false,
      );

      if (matchedId != null) {
        HapticFeedback.mediumImpact();
        _safeStopImageStream();
        _scanAnimController.stop();
        debugPrint('🏆 [Scanner] Live frame MATCHED: $matchedId');
        final id = matchedId;
        if (mounted) {
          setState(() {
            _isProcessing = true;
            _loadingText = id.startsWith('song_') || _songMap.containsKey(id)
                ? 'Loading Song...'
                : 'Loading Playlist...';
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

  // ── Match levels against precomputed hash lookup table ───────────
  String? _findMatch(List<int> levels) {
    final reversedLevels = levels.reversed.toList();

    int computeError(List<int> target, List<int> query, List<int> queryRev) {
      int errFwd = 0;
      int errRev = 0;
      for (int i = 0; i < AruviCodeUtils.barCount; i++) {
        errFwd += (target[i] - query[i]).abs();
        errRev += (target[i] - queryRev[i]).abs();
      }
      return errFwd < errRev ? errFwd : errRev;
    }

    // 0. High priority: check last generated / viewed ID first
    final candidateLastId = AruviCodeUtils.lastGeneratedId ?? _cachedLastGeneratedId;
    if (candidateLastId != null && candidateLastId.isNotEmpty) {
      final exp = _expectedLevels[candidateLastId] ?? AruviCodeUtils.getLevels(candidateLastId);
      final err = computeError(exp, levels, reversedLevels);
      if (err <= 18) {
        debugPrint('🎯 [Scanner] Instant match with candidateLastId: $candidateLastId (score: $err)');
        return candidateLastId;
      }
    }

    String? bestMatch;
    int bestError = 999;
    int secondBestError = 999;

    for (final entry in _expectedLevels.entries) {
      final err = computeError(entry.value, levels, reversedLevels);
      if (err < bestError) {
        secondBestError = bestError;
        bestError = err;
        bestMatch = entry.key;
      } else if (err < secondBestError) {
        secondBestError = err;
      }
    }

    // Fallback: check legacy levels if bestError is above tight threshold
    if (bestError > 12) {
      for (final entry in _legacyLevels.entries) {
        final err = computeError(entry.value, levels, reversedLevels);
        if (err < bestError) {
          secondBestError = bestError;
          bestError = err;
          bestMatch = entry.key;
        }
      }
    }

    if (bestMatch != null) {
      // Very close match (average error < 0.6 per bar)
      if (bestError <= 14) {
        debugPrint('🏆 [Scanner] Best match: $bestMatch with score: $bestError');
        return bestMatch;
      }
      // Confident match with gap over runner-up
      if (bestError <= 20 && (secondBestError - bestError) >= 5) {
        debugPrint('🏆 [Scanner] Confident match: $bestMatch (score: $bestError, runner-up: $secondBestError)');
        return bestMatch;
      }
    }

    return null;
  }

  // ── Handle matched code (Song or Playlist) ───────────────────────
  Future<void> _handleMatchedId(String matchedId) async {
    final cleanId = matchedId.toLowerCase();

    // Determine whether this ID corresponds to a song or a playlist
    bool isSong = false;
    if (cleanId.startsWith('song_')) {
      isSong = true;
    } else if (cleanId.startsWith('cat_')) {
      isSong = false;
    } else if (_songMap.containsKey(cleanId) || _songMap.containsKey('song_$cleanId')) {
      isSong = true;
    } else if (_playlistMap.containsKey(cleanId) || _playlistMap.containsKey('cat_$cleanId')) {
      isSong = false;
    } else {
      isSong = !cleanId.startsWith('cat_');
    }

    if (mounted) {
      setState(() {
        _loadingText = isSong ? 'Playing Song...' : 'Opening Playlist...';
      });
    }

    String resolvedCatId = cleanId;
    if (!_playlistMap.containsKey(resolvedCatId) && _songToCategoryMap.containsKey(cleanId)) {
      resolvedCatId = _songToCategoryMap[cleanId]!;
    }

    final playlist = _playlistMap[resolvedCatId] ??
        _playlistMap[cleanId] ??
        _playlistMap['cat_$cleanId'];

    // ─────────────────────────────────────────────────────────────
    // 1. If Song: Play the song!
    // ─────────────────────────────────────────────────────────────
    if (isSong) {
      AudioModel? targetSong;
      List<AudioModel> songsToPlay = [];
      int initialIndex = 0;

      if (_songMap.containsKey(cleanId)) {
        targetSong = _songMap[cleanId];
      } else if (_songMap.containsKey('song_$cleanId')) {
        targetSong = _songMap['song_$cleanId'];
      }

      if (targetSong == null && AruviCodeUtils.lastGeneratedSong != null) {
        final lastSong = AruviCodeUtils.lastGeneratedSong!;
        final rawId = (lastSong.songId ?? lastSong.categoryId ?? '').toLowerCase();
        final cleanRaw = (rawId.startsWith('song_') || rawId.startsWith('cat_')) ? rawId : 'song_$rawId';
        if (cleanRaw == cleanId || cleanId == AruviCodeUtils.lastGeneratedId) {
          targetSong = lastSong;
        }
      }

      if (playlist != null && playlist.songs.isNotEmpty) {
        final foundIndex = playlist.songs.indexWhere((s) {
          final sId = (s.songId ?? '').toLowerCase();
          final cleanSId = sId.startsWith('song_') ? sId : 'song_$sId';
          return cleanSId == cleanId || sId == cleanId;
        });
        if (foundIndex != -1) {
          targetSong ??= playlist.songs[foundIndex];
          songsToPlay = playlist.songs;
          initialIndex = foundIndex;
        }
      }

      // If playlist is empty or didn't contain targetSong, try to fetch playlist songs from DB
      if (targetSong != null && songsToPlay.isEmpty && resolvedCatId.isNotEmpty) {
        try {
          final catNum = resolvedCatId.replaceAll('cat_', '');
          final dbSongs = await DatabaseService().getCategorySongs(catNum);
          if (dbSongs.isNotEmpty) {
            final idx = dbSongs.indexWhere((s) {
              final sId = (s.songId ?? '').toLowerCase();
              final cleanSId = sId.startsWith('song_') ? sId : 'song_$sId';
              return cleanSId == cleanId || sId == cleanId;
            });
            if (idx != -1) {
              songsToPlay = dbSongs;
              initialIndex = idx;
            }
          }
        } catch (_) {}
      }

      // Fallback: fetch directly from song search endpoint if not found in memory
      if (targetSong == null) {
        try {
          final sNum = cleanId.replaceAll('song_', '');
          final res = await http.get(Uri.parse('http://aruvi.thirai.net/api/search/song/$sNum'));
          if (res.statusCode == 200) {
            final data = json.decode(res.body);
            if (data['status'] == true && data['song'] != null) {
              targetSong = AudioModel.fromJson(data['song']);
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
          playlistName: playlist?.categoryName ?? targetSong.categoryName ?? 'Scanned Song',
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

    // ─────────────────────────────────────────────────────────────
    // 2. Else if Playlist: Open the Playlist Screen!
    // ─────────────────────────────────────────────────────────────
    ArtistCategory? targetPlaylist = playlist;

    // If playlist songs are empty or not in memory, fetch songs from DB / API
    if (targetPlaylist == null || targetPlaylist.songs.isEmpty) {
      try {
        final catNum = resolvedCatId.replaceAll('cat_', '');
        final dbSongs = await DatabaseService().getCategorySongs(catNum);
        if (dbSongs.isNotEmpty) {
          targetPlaylist = ArtistCategory(
            categoryId: targetPlaylist?.categoryId ?? resolvedCatId,
            categoryName: targetPlaylist?.categoryName ?? dbSongs.first.categoryName ?? 'Playlist',
            categoryImage: targetPlaylist?.categoryImage?.isNotEmpty == true
                ? targetPlaylist!.categoryImage
                : dbSongs.first.imageUrl ?? '',
            songs: dbSongs,
          );
        }
      } catch (_) {}
    }

    if (targetPlaylist != null && mounted) {
      final finalPlaylist = targetPlaylist;
      if (widget.onPlaylistScanned != null) {
        Navigator.of(context).pop();
        widget.onPlaylistScanned!(finalPlaylist);
        return;
      }

      // Open the Playlist Screen directly!
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => PlaylistScreen(
            title: finalPlaylist.categoryName ?? 'Playlist',
            subtitle: finalPlaylist.songs.isNotEmpty
                ? '${finalPlaylist.songs.length} Songs'
                : 'Playlist',
            imageUrl: finalPlaylist.categoryImage ?? '',
            categoryId: finalPlaylist.categoryId ?? resolvedCatId,
            songs: finalPlaylist.songs,
          ),
        ),
      );
      return;
    }

    if (mounted) {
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
      final matchedId = _decodeAruviFrame(
        bytes: rgbaBytes,
        width: uiImage.width,
        height: uiImage.height,
        rowStride: uiImage.width * 4,
        format: FramePixelFormat.rgba,
        isTransposed: false,
      );

      if (matchedId != null) {
        HapticFeedback.mediumImpact();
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

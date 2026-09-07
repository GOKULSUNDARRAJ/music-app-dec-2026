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
import 'aruvi_code_generator_sheet.dart' show AruviCodeUtils;


// ─────────────────────────────────────────────────────────────────

// ─────────────────────────────────────────────────────────────────
// Screen
// ─────────────────────────────────────────────────────────────────
class ScannerScreen extends StatefulWidget {
  const ScannerScreen({super.key});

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
  String _statusText = 'Align the Aruvi Code inside the frame';

  late final AnimationController _scanAnimController;
  late final Animation<double> _scanAnimation;

  final Map<String, ArtistCategory> _playlistMap = {};
  final Map<String, String> _songToCategoryMap = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _scanAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);
    _scanAnimation = CurvedAnimation(
      parent: _scanAnimController,
      curve: Curves.easeInOut,
    );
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
      final token = prefs.getString('access_token') ?? '';
      final auth = token.startsWith('Bearer ') ? token : 'Bearer $token';
      debugPrint('🔵 [Scanner] token present: ${token.isNotEmpty}');

      void parseCategories(List? cats) {
        if (cats == null) return;
        for (var cat in cats) {
          final raw = (cat['categoryId'] ?? '').toString().toLowerCase();
          final key = raw.startsWith('cat_') ? raw : 'cat_$raw';
          _playlistMap[key] = ArtistCategory.fromJson(cat);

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
        }
      }

      void parseSections(List? sections) {
        if (sections == null) return;
        for (var section in sections) {
          parseCategories(section['categories'] as List?);
        }
      }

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
          setState(() => _statusText = 'No camera found on this device');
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
        _statusText = 'Align the Aruvi Code inside the frame';
      });

      debugPrint('🔵 [Scanner] Starting image stream...');
      await _safeStartImageStream();
      debugPrint('✅ [Scanner] Image stream started');
    } catch (e, st) {
      debugPrint('❌ [Scanner] Camera init error: $e');
      debugPrint(st.toString());
      if (mounted) {
        setState(() => _statusText = 'Camera unavailable. You can still scan from Gallery.');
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
        if (mounted) {
          setState(() {
            _isProcessing = true;
            _statusText = 'Found! Loading...';
          });
          _handleMatchedId(matchedId);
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
    String? bestMatch;
    int minError = 999;
    final reversedLevels = levels.reversed.toList();

    // 1. Check all playlists / categories
    for (final id in _playlistMap.keys) {
      final errFwd = AruviCodeUtils.matchError(id, levels);
      final errRev = AruviCodeUtils.matchError(id, reversedLevels);
      final err = errFwd < errRev ? errFwd : errRev;
      if (err < minError) {
        minError = err;
        bestMatch = id;
      }
    }

    // 2. Check all individual songs
    for (final id in _songToCategoryMap.keys) {
      final errFwd = AruviCodeUtils.matchError(id, levels);
      final errRev = AruviCodeUtils.matchError(id, reversedLevels);
      final err = errFwd < errRev ? errFwd : errRev;
      if (err < minError) {
        minError = err;
        bestMatch = id;
      }
    }

    if (minError <= 15) {
      debugPrint('🏆 [Scanner] Best match: $bestMatch with score: $minError');
      return bestMatch;
    }
    return null;
  }

  // ── Navigate to matched playlist ────────────────────────────────
  Future<void> _handleMatchedId(String matchedId) async {
    String resolvedCatId = matchedId;
    if (!_playlistMap.containsKey(resolvedCatId) && _songToCategoryMap.containsKey(matchedId)) {
      resolvedCatId = _songToCategoryMap[matchedId]!;
    }

    final playlist = _playlistMap[resolvedCatId];
    if (playlist != null && mounted) {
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
        const SnackBar(content: Text('Playlist not found. Try again.')),
      );
      setState(() {
        _isProcessing = false;
        _statusText = 'Align the Aruvi Code inside the frame';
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
        _statusText = 'Analyzing image...';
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
      _statusText = 'Align the Aruvi Code inside the frame';
    });
    if (!_scanAnimController.isAnimating) {
      _scanAnimController.repeat(reverse: true);
    }
    _safeStartImageStream();
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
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
              child: CircularProgressIndicator(color: Color(0xFFEB1C24)),
            ),

          // ── Dark overlay with clear cutout & laser scan line ───
          CustomPaint(
            size: Size.infinite,
            painter: ScannerOverlayPainter(
              scanAnimation: _scanAnimation,
              isScanning: !_isProcessing,
            ),
          ),

          // ── Pinned Top Bar ─────────────────────────────────────
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              bottom: false,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black87,
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: () => Navigator.pop(context),
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Icon(Icons.arrow_back, color: Colors.white, size: 22),
                      ),
                    ),
                    const SizedBox(width: 14),
                    const Text(
                      'Scan Aruvi Code',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Bottom status + gallery button ─────────────────────
          Positioned(
            bottom: 30,
            left: 20,
            right: 20,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    _statusText,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                GestureDetector(
                  onTap: _isProcessing ? null : _pickImageAndScan,
                  child: AnimatedOpacity(
                    opacity: _isProcessing ? 0.5 : 1.0,
                    duration: const Duration(milliseconds: 200),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 26, vertical: 13),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEB1C24),
                        borderRadius: BorderRadius.circular(30),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x66EB1C24),
                            blurRadius: 12,
                            offset: Offset(0, 4),
                          ),
                        ],
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.photo_library_outlined, color: Colors.white, size: 20),
                          SizedBox(width: 8),
                          Text(
                            'Scan from Gallery',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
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
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Color(0xFFEB1C24)),
                    SizedBox(height: 16),
                    Text(
                      'Loading Playlist...',
                      style: TextStyle(color: Colors.white, fontSize: 16),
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
// Overlay painter with Spotify-style frame and animated laser beam
// ─────────────────────────────────────────────────────────────────
class ScannerOverlayPainter extends CustomPainter {
  final Animation<double>? scanAnimation;
  final bool isScanning;

  ScannerOverlayPainter({
    this.scanAnimation,
    this.isScanning = true,
  }) : super(repaint: scanAnimation);

  @override
  void paint(Canvas canvas, Size size) {
    final double cutoutW = size.width * 0.82;
    final double cutoutH = size.width * 0.40;
    final double dx = (size.width - cutoutW) / 2;
    final double dy = (size.height - cutoutH) / 2 - 40;
    final rect = Rect.fromLTWH(dx, dy, cutoutW, cutoutH);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(16));

    // 1. Dark overlay outside cutout
    canvas.saveLayer(Rect.fromLTWH(0, 0, size.width, size.height), Paint());

    final overlayPaint = Paint()
      ..color = const Color(0x9E000000)
      ..style = PaintingStyle.fill;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), overlayPaint);

    final clearPaint = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.fill;
    canvas.drawRRect(rrect, clearPaint);

    canvas.restore();

    // 2. Subtle frame border around cutout
    final frameBorderPaint = Paint()
      ..color = const Color(0x33FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawRRect(rrect, frameBorderPaint);

    // 3. Red corner brackets (Spotify code scanner style)
    final cornerPaint = Paint()
      ..color = const Color(0xFFEB1C24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    const double corner = 28;
    // Top-left
    canvas.drawLine(Offset(dx, dy + corner), Offset(dx, dy), cornerPaint);
    canvas.drawLine(Offset(dx, dy), Offset(dx + corner, dy), cornerPaint);

    // Top-right
    canvas.drawLine(Offset(rect.right - corner, dy), Offset(rect.right, dy), cornerPaint);
    canvas.drawLine(Offset(rect.right, dy), Offset(rect.right, dy + corner), cornerPaint);

    // Bottom-left
    canvas.drawLine(Offset(dx, rect.bottom - corner), Offset(dx, rect.bottom), cornerPaint);
    canvas.drawLine(Offset(dx, rect.bottom), Offset(dx + corner, rect.bottom), cornerPaint);

    // Bottom-right
    canvas.drawLine(Offset(rect.right - corner, rect.bottom), Offset(rect.right, rect.bottom), cornerPaint);
    canvas.drawLine(Offset(rect.right, rect.bottom), Offset(rect.right, rect.bottom - corner), cornerPaint);

    // 4. Subtle red laser scanning beam strictly inside cutout
    if (isScanning && scanAnimation != null) {
      final double progress = scanAnimation!.value;
      final double lineY = dy + 8 + (cutoutH - 16) * progress;

      canvas.save();
      canvas.clipRRect(rrect);

      // Red laser soft glow
      final glowPaint = Paint()
        ..shader = ui.Gradient.linear(
          Offset(dx + 10, lineY),
          Offset(rect.right - 10, lineY),
          [
            const Color(0x00EB1C24),
            const Color(0x80EB1C24),
            const Color(0x00EB1C24),
          ],
        )
        ..strokeWidth = 6.0
        ..style = PaintingStyle.stroke;
      canvas.drawLine(Offset(dx + 10, lineY), Offset(rect.right - 10, lineY), glowPaint);

      // Bright center laser line
      final laserPaint = Paint()
        ..shader = ui.Gradient.linear(
          Offset(dx + 14, lineY),
          Offset(rect.right - 14, lineY),
          [
            const Color(0x00FFFFFF),
            const Color(0xFFFFFFFF),
            const Color(0x00FFFFFF),
          ],
        )
        ..strokeWidth = 1.5
        ..style = PaintingStyle.stroke;
      canvas.drawLine(Offset(dx + 14, lineY), Offset(rect.right - 14, lineY), laserPaint);

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant ScannerOverlayPainter oldDelegate) {
    return oldDelegate.isScanning != isScanning ||
        oldDelegate.scanAnimation != scanAnimation;
  }
}

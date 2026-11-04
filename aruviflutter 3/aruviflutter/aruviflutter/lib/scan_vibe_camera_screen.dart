import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:math' as math;

import 'models/artist_category.dart';
import 'services/expression_classifier.dart';
import 'services/vibe_recommendation_service.dart';
import 'playlist_screen.dart';
import 'widgets/safe_network_image.dart';

class ScanVibeCameraScreen extends StatefulWidget {
  const ScanVibeCameraScreen({super.key});

  @override
  State<ScanVibeCameraScreen> createState() => _ScanVibeCameraScreenState();
}

class _ScanVibeCameraScreenState extends State<ScanVibeCameraScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  List<CameraDescription> _cameras = [];
  CameraController? _controller;
  int _selectedCameraIndex = 0;
  bool _isCameraInitialized = false;
  bool _isCameraPermissionDenied = false;

  late final FaceDetector _faceDetector;
  final ExpressionClassifier _classifier = const HeuristicExpressionClassifier();
  final TemporalVibeStabilizer _stabilizer = TemporalVibeStabilizer(requiredFrames: 4);

  bool _isAnalyzingFrame = false;
  String _guidanceMessage = 'Looking for face...';

  // Animation for the scanning laser
  late final AnimationController _scanAnimController;
  late final Animation<double> _scanAnimation;

  // Detection and result state
  VibeCategory? _detectedVibe;
  bool _isLoadingRecommendations = false;
  List<ArtistCategory> _recommendedPlaylists = [];
  bool _isResultView = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    _scanAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    )..repeat(reverse: true);

    _scanAnimation = Tween<double>(begin: 0.08, end: 0.92).animate(
      CurvedAnimation(parent: _scanAnimController, curve: Curves.easeInOut),
    );

    _faceDetector = FaceDetector(
      options: FaceDetectorOptions(
        enableClassification: true,
        enableLandmarks: true,
        enableTracking: false,
        performanceMode: FaceDetectorMode.fast,
      ),
    );

    _initCamera();
  }

  // ── Camera Initialization ─────────────────────────────────────────
  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() => _isCameraPermissionDenied = true);
        return;
      }

      // Default: FRONT camera as requested
      _selectedCameraIndex = _cameras.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
      );
      if (_selectedCameraIndex == -1) _selectedCameraIndex = 0;

      await _startController(_cameras[_selectedCameraIndex]);
    } catch (e) {
      debugPrint('❌ [ScanVibe] Camera init error: $e');
      if (mounted) setState(() => _isCameraPermissionDenied = true);
    }
  }

  Future<void> _startController(CameraDescription cameraDescription) async {
    await _stopController();

    final controller = CameraController(
      cameraDescription,
      ResolutionPreset.medium,
      enableAudio: false,
      imageFormatGroup: Platform.isAndroid ? ImageFormatGroup.nv21 : ImageFormatGroup.bgra8888,
    );

    try {
      await controller.initialize();
      if (!mounted) {
        await controller.dispose();
        return;
      }

      _controller = controller;
      setState(() {
        _isCameraInitialized = true;
        _isCameraPermissionDenied = false;
      });

      await controller.startImageStream(_processCameraFrame);
    } catch (e) {
      debugPrint('❌ [ScanVibe] Camera controller error: $e');
      if (mounted) {
        setState(() {
          _isCameraInitialized = false;
          _isCameraPermissionDenied = true;
        });
      }
    }
  }

  Future<void> _stopController() async {
    final c = _controller;
    _controller = null;
    if (mounted) setState(() => _isCameraInitialized = false);

    if (c != null) {
      try {
        if (c.value.isInitialized && c.value.isStreamingImages) {
          await c.stopImageStream();
        }
      } catch (_) {}
      try {
        await c.dispose();
      } catch (_) {}
    }
  }

  Future<void> _flipCamera() async {
    if (_cameras.length < 2 || _isResultView) return;
    HapticFeedback.lightImpact();

    final newIndex = (_selectedCameraIndex + 1) % _cameras.length;
    _selectedCameraIndex = newIndex;
    _stabilizer.reset();
    await _startController(_cameras[_selectedCameraIndex]);
  }

  // ── Frame Processing & Face Expression Detection ─────────────────
  Future<void> _processCameraFrame(CameraImage image) async {
    if (_isAnalyzingFrame || _isResultView || !mounted) return;
    _isAnalyzingFrame = true;

    try {
      final inputImage = _convertCameraImageToInputImage(image);
      if (inputImage == null) {
        _isAnalyzingFrame = false;
        return;
      }

      final faces = await _faceDetector.processImage(inputImage);

      if (!mounted || _isResultView) {
        _isAnalyzingFrame = false;
        return;
      }

      if (faces.isEmpty) {
        _stabilizer.reset();
        if (_guidanceMessage != 'Move your face inside the frame') {
          setState(() => _guidanceMessage = 'Move your face inside the frame');
        }
      } else if (faces.length > 1) {
        _stabilizer.reset();
        if (_guidanceMessage != 'Please keep only one face in the frame') {
          setState(() => _guidanceMessage = 'Please keep only one face in the frame');
        }
      } else {
        final face = faces.first;
        final box = face.boundingBox;

        // Check if face is too small / far
        final faceSize = math.max(box.width, box.height);
        if (faceSize < 90) {
          _stabilizer.reset();
          if (_guidanceMessage != 'Move a little closer') {
            setState(() => _guidanceMessage = 'Move a little closer');
          }
        } else {
          // Classify expression
          final vibeResult = _classifier.classify(face);
          if (vibeResult != null) {
            if (_guidanceMessage != 'Analyzing your vibe...') {
              setState(() => _guidanceMessage = 'Analyzing your vibe...');
            }

            // Check multi-frame stability
            final lockedVibe = _stabilizer.addSample(vibeResult.vibe);
            if (lockedVibe != null) {
              // 4 consecutive matching frames detected!
              _onVibeConfirmed(lockedVibe);
            }
          }
        }
      }
    } catch (e) {
      debugPrint('⚠️ [ScanVibe] Frame analysis error: $e');
    } finally {
      _isAnalyzingFrame = false;
    }
  }

  InputImage? _convertCameraImageToInputImage(CameraImage image) {
    if (_controller == null) return null;
    final camera = _cameras[_selectedCameraIndex];

    final sensorOrientation = camera.sensorOrientation;
    InputImageRotation? rotation;
    if (Platform.isAndroid) {
      var rotationCompensation = _orientations[_controller!.value.deviceOrientation];
      if (rotationCompensation == null) return null;
      if (camera.lensDirection == CameraLensDirection.front) {
        rotationCompensation = (sensorOrientation + rotationCompensation) % 360;
      } else {
        rotationCompensation = (sensorOrientation - rotationCompensation + 360) % 360;
      }
      rotation = InputImageRotationValue.fromRawValue(rotationCompensation);
    } else {
      rotation = InputImageRotationValue.fromRawValue(sensorOrientation);
    }
    if (rotation == null) return null;

    final format = Platform.isIOS ? InputImageFormat.bgra8888 : InputImageFormat.nv21;

    return InputImage.fromBytes(
      bytes: image.planes[0].bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: format,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  static const Map<DeviceOrientation, int> _orientations = {
    DeviceOrientation.portraitUp: 0,
    DeviceOrientation.landscapeLeft: 90,
    DeviceOrientation.portraitDown: 180,
    DeviceOrientation.landscapeRight: 270,
  };

  // ── Manual Shutter Trigger ─────────────────────────────────────────
  void _onManualShutterTap() {
    if (_isResultView) return;
    HapticFeedback.mediumImpact();

    // If a candidate vibe is actively in the stabilizer buffer, accept it immediately
    final candidate = _stabilizer.candidateVibe ?? VibeCategory.happy;
    _onVibeConfirmed(candidate);
  }

  // ── Gallery Picker ────────────────────────────────────────────────
  Future<void> _pickFromGallery() async {
    if (_isResultView) return;
    HapticFeedback.lightImpact();

    try {
      final picker = ImagePicker();
      final picked = await picker.pickImage(source: ImageSource.gallery, imageQuality: 85);
      if (picked == null) return;

      setState(() => _guidanceMessage = 'Analyzing photo vibe...');

      final inputImage = InputImage.fromFilePath(picked.path);
      final faces = await _faceDetector.processImage(inputImage);

      if (faces.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('No face detected in selected photo. Try another image.'),
              behavior: SnackBarBehavior.floating,
              backgroundColor: Color(0xFF27272A),
            ),
          );
          setState(() => _guidanceMessage = 'Look at the camera for a moment');
        }
        return;
      }

      final vibeResult = _classifier.classify(faces.first);
      if (vibeResult != null) {
        _onVibeConfirmed(vibeResult.vibe);
      }
    } catch (e) {
      debugPrint('❌ [ScanVibe] Gallery error: $e');
    }
  }

  // ── Vibe Confirmation & Recommendation Fetch ─────────────────────
  void _onVibeConfirmed(VibeCategory vibe) {
    if (_isResultView) return;
    HapticFeedback.heavyImpact();

    _scanAnimController.stop();
    _controller?.stopImageStream().catchError((_) {});
    _stopController();

    if (mounted) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop(vibe);
      } else {
        setState(() {
          _detectedVibe = vibe;
          _isResultView = true;
          _isLoadingRecommendations = true;
        });
        _fetchPlaylists(vibe);
      }
    }
  }

  Future<void> _fetchPlaylists(VibeCategory vibe) async {
    try {
      final playlists = await VibeRecommendationService.getRecommendations(vibe: vibe);
      if (mounted) {
        setState(() {
          _recommendedPlaylists = playlists;
          _isLoadingRecommendations = false;
        });
      }
    } catch (e) {
      debugPrint('❌ [ScanVibe] Failed to fetch vibe playlists: $e');
      if (mounted) setState(() => _isLoadingRecommendations = false);
    }
  }

  void _scanAgain() {
    HapticFeedback.lightImpact();
    setState(() {
      _isResultView = false;
      _detectedVibe = null;
      _recommendedPlaylists = [];
      _guidanceMessage = 'Look at the camera for a moment';
    });
    _stabilizer.reset();
    _scanAnimController.repeat(reverse: true);
    _controller?.startImageStream(_processCameraFrame).catchError((_) {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _scanAnimController.stop();
      _stopController();
    } else if (state == AppLifecycleState.resumed && mounted && !_isResultView) {
      _scanAnimController.repeat(reverse: true);
      _initCamera();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scanAnimController.dispose();
    _stopController();
    _faceDetector.close();
    super.dispose();
  }

  // ── BUILD ─────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0C),
      body: AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 350),
            child: _isResultView ? _buildResultView() : _buildCameraView(),
          ),
        ),
      ),
    );
  }

  // ── 1. Camera View (Matching Reference Screenshot) ─────────────────
  Widget _buildCameraView() {
    final size = MediaQuery.of(context).size;

    return Column(
      key: const ValueKey('camera_view'),
      children: [
        // Top Bar: (X) Close + Centered Wave Logo + Title + Subtitle
        _buildTopBar(),

        const SizedBox(height: 14),

        // Camera Preview Area (Large 32dp Rounded Rectangle)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24.0),
            child: Center(
              child: AspectRatio(
                aspectRatio: 0.88, // Modern social-selfie aspect ratio
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(32),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.6),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(32),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // Live Camera Feed
                        if (_isCameraInitialized && _controller != null)
                          FittedBox(
                            fit: BoxFit.cover,
                            child: SizedBox(
                              width: _controller!.value.previewSize?.height ?? size.width,
                              height: _controller!.value.previewSize?.width ?? size.height,
                              child: CameraPreview(_controller!),
                            ),
                          )
                        else
                          Container(
                            color: const Color(0xFF18181B),
                            child: Center(
                              child: _isCameraPermissionDenied
                                  ? Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.videocam_off_outlined, color: Colors.white54, size: 48),
                                        const SizedBox(height: 12),
                                        const Text(
                                          'Camera permission required',
                                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                                        ),
                                        const SizedBox(height: 12),
                                        ElevatedButton(
                                          onPressed: _initCamera,
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: const Color(0xFFEB1C24),
                                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                                          ),
                                          child: const Text('Grant Access', style: TextStyle(color: Colors.white)),
                                        ),
                                      ],
                                    )
                                  : const CircularProgressIndicator(color: Color(0xFFA855F7)),
                            ),
                          ),

                        // Corner Brackets Overlay
                        const Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _CornerBracketsPainter(),
                            ),
                          ),
                        ),

                        // Animated Laser Scan Line (Gleaming Purple/Violet Neon)
                        if (_isCameraInitialized)
                          AnimatedBuilder(
                            animation: _scanAnimation,
                            builder: (context, child) {
                              return Align(
                                alignment: Alignment(0, (_scanAnimation.value * 2) - 1),
                                child: Container(
                                  height: 2.5,
                                  width: double.infinity,
                                  margin: const EdgeInsets.symmetric(horizontal: 20),
                                  decoration: BoxDecoration(
                                    gradient: const LinearGradient(
                                      colors: [
                                        Colors.transparent,
                                        Color(0xFFE879F9),
                                        Color(0xFFA855F7),
                                        Color(0xFFC084FC),
                                        Colors.transparent,
                                      ],
                                      stops: [0.0, 0.25, 0.5, 0.75, 1.0],
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFFA855F7).withValues(alpha: 0.75),
                                        blurRadius: 10,
                                        spreadRadius: 2,
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),

                        // Dynamic Guidance Overlay
                        Positioned(
                          bottom: 16,
                          left: 20,
                          right: 20,
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(color: Colors.white12),
                              ),
                              child: Text(
                                _guidanceMessage,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                                textAlign: TextAlign.center,
                              ),
                            ),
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

        const SizedBox(height: 24),

        // Controls Row: Gallery (Left) | Circular Shutter (Center) | Camera Flip (Right)
        _buildControlsRow(),

        const SizedBox(height: 24),

        // Privacy Pill Badge
        _buildPrivacyPill(),

        const SizedBox(height: 16),
      ],
    );
  }

  // ── Top Bar ───────────────────────────────────────────────────────
  Widget _buildTopBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Stack(
        alignment: Alignment.center,
        children: [
          // Close (X) button top left
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 26),
              onPressed: () => Navigator.of(context).pop(),
              tooltip: 'Close',
            ),
          ),

          // Centered Header
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Aruvi White Wave Logo
              const SizedBox(
                width: 32,
                height: 22,
                child: CustomPaint(painter: _AruviWaveLogoPainter()),
              ),
              const SizedBox(height: 6),
              const Text(
                'Scan Your Vibe',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.3,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                'Look at the camera for a moment',
                style: TextStyle(
                  color: Color(0xFF9E9E9E),
                  fontSize: 12.5,
                  fontWeight: FontWeight.w400,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── Controls Row ──────────────────────────────────────────────────
  Widget _buildControlsRow() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 40.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Left: Gallery Button
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                onTap: _pickFromGallery,
                borderRadius: BorderRadius.circular(28),
                child: Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF222226),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: const Icon(Icons.photo_library_outlined, color: Colors.white, size: 22),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Gallery',
                style: TextStyle(color: Colors.white70, fontSize: 11, fontWeight: FontWeight.w500),
              ),
            ],
          ),

          // Center: Large Circular Shutter / Manual Scan Button
          GestureDetector(
            onTap: _onManualShutterTap,
            child: Container(
              width: 76,
              height: 76,
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white, width: 3),
              ),
              child: Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white,
                ),
              ),
            ),
          ),

          // Right: Camera Flip Button
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              InkWell(
                onTap: _flipCamera,
                borderRadius: BorderRadius.circular(28),
                child: Container(
                  width: 54,
                  height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF222226),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: const Icon(Icons.flip_camera_android_rounded, color: Colors.white, size: 22),
                ),
              ),
              const SizedBox(height: 6),
              const SizedBox(height: 14), // balance height with gallery label
            ],
          ),
        ],
      ),
    );
  }

  // ── Privacy Notice Pill ───────────────────────────────────────────
  Widget _buildPrivacyPill() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 24.0),
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 10.0),
      decoration: BoxDecoration(
        color: const Color(0xFF161619),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.shield_outlined, color: Colors.white70, size: 18),
          SizedBox(width: 10),
          Flexible(
            child: Text(
              'Your camera is processed on this device.\nWe don\'t save your face or camera images.',
              style: TextStyle(
                color: Color(0xFF9E9E9E),
                fontSize: 10.5,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ── 2. Vibe Result Screen ─────────────────────────────────────────
  Widget _buildResultView() {
    final vibe = _detectedVibe ?? VibeCategory.happy;

    return Padding(
      key: const ValueKey('result_view'),
      padding: const EdgeInsets.symmetric(horizontal: 20.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top row with close
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 26),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),

          const SizedBox(height: 10),

          // Vibe Emoji & Detection Title
          Center(
            child: Column(
              children: [
                Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      colors: [
                        const Color(0xFFA855F7).withValues(alpha: 0.3),
                        const Color(0xFFEC4899).withValues(alpha: 0.3),
                      ],
                    ),
                    border: Border.all(color: const Color(0xFFA855F7), width: 2),
                  ),
                  child: Center(
                    child: Text(vibe.emoji, style: const TextStyle(fontSize: 38)),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  vibe.detectedTitle,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 4),
                const Text(
                  'Here are some playlists for your vibe',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 13,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),

          const SizedBox(height: 20),

          // Recommended Playlists List
          Expanded(
            child: _isLoadingRecommendations
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(color: Color(0xFFA855F7)),
                        SizedBox(height: 16),
                        Text('Personalizing your vibe playlists...', style: TextStyle(color: Colors.white70, fontSize: 13)),
                      ],
                    ),
                  )
                : _recommendedPlaylists.isEmpty
                    ? const Center(
                        child: Text(
                          'No matching playlists found for this vibe right now.',
                          style: TextStyle(color: Colors.white60),
                        ),
                      )
                    : ListView.separated(
                        itemCount: _recommendedPlaylists.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 12),
                        itemBuilder: (context, index) {
                          final p = _recommendedPlaylists[index];
                          return _buildPlaylistTile(p, isTopPick: index == 0);
                        },
                      ),
          ),

          const SizedBox(height: 16),

          // Action Buttons: Play Recommended | Shuffle | Scan Again
          _buildResultActionButtons(),

          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildPlaylistTile(ArtistCategory playlist, {bool isTopPick = false}) {
    final title = playlist.categoryName ?? 'Playlist';
    final count = playlist.songs.length;

    return InkWell(
      onTap: () {
        final catImg = playlist.categoryImage ?? '';
        for (var s in playlist.songs) {
          if ((s.imageUrl == null || s.imageUrl!.trim().isEmpty) && catImg.isNotEmpty) {
            s.imageUrl = catImg;
          }
        }
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PlaylistScreen(
              title: title,
              subtitle: '$count Songs',
              imageUrl: playlist.categoryImage ?? '',
              categoryId: playlist.categoryId ?? '',
              songs: playlist.songs,
            ),
          ),
        );
      },
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: isTopPick ? const Color(0xFF1E1B2E) : const Color(0xFF161619),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isTopPick ? const Color(0xFFA855F7).withValues(alpha: 0.5) : const Color(0xFF27272A),
            width: isTopPick ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            // Artwork
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 58,
                height: 58,
                child: playlist.categoryImage != null && playlist.categoryImage!.isNotEmpty
                    ? SafeNetworkImage(
                        url: playlist.categoryImage!,
                        fit: BoxFit.cover,
                        memCacheWidth: 150,
                      )
                    : Container(
                        color: const Color(0xFF27272A),
                        child: const Icon(Icons.music_note, color: Colors.white54, size: 28),
                      ),
              ),
            ),
            const SizedBox(width: 14),

            // Info
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isTopPick)
                    Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFA855F7).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: const Text(
                        '★ TOP MATCH',
                        style: TextStyle(color: Color(0xFFC084FC), fontSize: 9.5, fontWeight: FontWeight.bold),
                      ),
                    ),
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '$count Songs',
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, color: Colors.white38, size: 20),
          ],
        ),
      ),
    );
  }

  Widget _buildResultActionButtons() {
    return Center(
      child: TextButton.icon(
        onPressed: _scanAgain,
        icon: const Icon(Icons.refresh_rounded, color: Color(0xFFC084FC), size: 18),
        label: const Text(
          'Scan Again',
          style: TextStyle(color: Color(0xFFC084FC), fontSize: 13.5, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

// ── Custom Painters ─────────────────────────────────────────────────

/// Draws the 4 white corner brackets framing the face inside the camera preview
class _CornerBracketsPainter extends CustomPainter {
  const _CornerBracketsPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 3.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    const double inset = 16.0;
    const double length = 38.0;
    const double radius = 14.0;

    // Top-Left Corner
    final tlPath = Path()
      ..moveTo(inset, inset + length)
      ..lineTo(inset, inset + radius)
      ..quadraticBezierTo(inset, inset, inset + radius, inset)
      ..lineTo(inset + length, inset);
    canvas.drawPath(tlPath, paint);

    // Top-Right Corner
    final trPath = Path()
      ..moveTo(size.width - inset - length, inset)
      ..lineTo(size.width - inset - radius, inset)
      ..quadraticBezierTo(size.width - inset, inset, size.width - inset, inset + radius)
      ..lineTo(size.width - inset, inset + length);
    canvas.drawPath(trPath, paint);

    // Bottom-Left Corner
    final blPath = Path()
      ..moveTo(inset, size.height - inset - length)
      ..lineTo(inset, size.height - inset - radius)
      ..quadraticBezierTo(inset, size.height - inset, inset + radius, size.height - inset)
      ..lineTo(inset + length, size.height - inset);
    canvas.drawPath(blPath, paint);

    // Bottom-Right Corner
    final brPath = Path()
      ..moveTo(size.width - inset - length, size.height - inset)
      ..lineTo(size.width - inset - radius, size.height - inset)
      ..quadraticBezierTo(size.width - inset, size.height - inset, size.width - inset, size.height - inset - radius)
      ..lineTo(size.width - inset, size.height - inset - length);
    canvas.drawPath(brPath, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Draws the Aruvi 3-wave logo in white for the top header
class _AruviWaveLogoPainter extends CustomPainter {
  const _AruviWaveLogoPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final w = size.width;
    final h = size.height;

    // 3 subtle vertical S-curved wave bars
    final wave1 = Path()
      ..moveTo(w * 0.28, h * 0.15)
      ..cubicTo(w * 0.18, h * 0.45, w * 0.38, h * 0.65, w * 0.28, h * 0.85);
    canvas.drawPath(wave1, paint);

    final wave2 = Path()
      ..moveTo(w * 0.50, h * 0.10)
      ..cubicTo(w * 0.40, h * 0.45, w * 0.60, h * 0.65, w * 0.50, h * 0.90);
    canvas.drawPath(wave2, paint);

    final wave3 = Path()
      ..moveTo(w * 0.72, h * 0.15)
      ..cubicTo(w * 0.62, h * 0.45, w * 0.82, h * 0.65, w * 0.72, h * 0.85);
    canvas.drawPath(wave3, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

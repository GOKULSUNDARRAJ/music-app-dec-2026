import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

class TvQrScannerScreen extends StatefulWidget {
  const TvQrScannerScreen({super.key});

  @override
  State<TvQrScannerScreen> createState() => _TvQrScannerScreenState();
}

class _TvQrScannerScreenState extends State<TvQrScannerScreen>
    with SingleTickerProviderStateMixin {
  late final MobileScannerController _scannerController;
  late final AnimationController _laserAnimController;
  bool _hasDetected = false;
  bool _isTorchOn = false;

  @override
  void initState() {
    super.initState();
    _scannerController = MobileScannerController(
      detectionSpeed: DetectionSpeed.noDuplicates,
      facing: CameraFacing.back,
      torchEnabled: false,
      formats: const [BarcodeFormat.qrCode],
    );

    _laserAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _laserAnimController.dispose();
    _scannerController.dispose();
    super.dispose();
  }

  String? _extractCode(String raw) {
    // 1. Try URL query parameter (?code=XXXXXX)
    try {
      final uri = Uri.tryParse(raw);
      if (uri != null && uri.queryParameters.containsKey('code')) {
        final c = uri.queryParameters['code']?.trim().toUpperCase();
        if (c != null && c.length == 6) return c;
      }
    } catch (_) {}

    // 2. Regex for code parameter in URL or scheme
    if (raw.contains('code=')) {
      final match = RegExp(r'code=([A-Za-z0-9]{6})').firstMatch(raw);
      if (match != null && match.group(1) != null) {
        return match.group(1)!.toUpperCase();
      }
    }

    // 3. Raw 6-character alphanumeric code
    final clean = raw.trim().toUpperCase();
    final directMatch = RegExp(r'\b([2-9A-HJ-NP-Z]{6}|[A-Z0-9]{6})\b').firstMatch(clean);
    if (directMatch != null && directMatch.group(1) != null) {
      return directMatch.group(1)!;
    }

    return null;
  }

  void _onDetect(BarcodeCapture capture) {
    if (_hasDetected) return;

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw != null && raw.isNotEmpty) {
        final code = _extractCode(raw);
        if (code != null && code.length == 6) {
          _hasDetected = true;
          HapticFeedback.mediumImpact();
          _scannerController.stop();
          Navigator.pop(context, code);
          return;
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final scanBoxSize = (screenSize.width * 0.70).clamp(240.0, 300.0);

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black.withOpacity(0.6),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          'Scan TV QR Code',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 18),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            icon: Icon(
              _isTorchOn ? Icons.flash_on : Icons.flash_off,
              color: _isTorchOn ? const Color(0xFFEB1C24) : Colors.white,
            ),
            tooltip: 'Toggle Flashlight',
            onPressed: () async {
              await _scannerController.toggleTorch();
              setState(() {
                _isTorchOn = !_isTorchOn;
              });
            },
          ),
          IconButton(
            icon: const Icon(Icons.flip_camera_ios, color: Colors.white),
            tooltip: 'Switch Camera',
            onPressed: () async {
              await _scannerController.switchCamera();
            },
          ),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: Stack(
        alignment: Alignment.center,
        children: [
          // Camera Preview
          MobileScanner(
            controller: _scannerController,
            onDetect: _onDetect,
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.camera_alt_outlined, color: Colors.white54, size: 48),
                      const SizedBox(height: 16),
                      Text(
                        'Camera error: ${error.errorCode.name}',
                        style: const TextStyle(color: Colors.white70),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEB1C24)),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Back to Code Entry', style: TextStyle(color: Colors.white)),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          // Custom Darkened Cutout Overlay
          CustomPaint(
            size: screenSize,
            painter: _ScannerOverlayPainter(cutoutSize: scanBoxSize),
          ),

          // Center Viewfinder with Corner Brackets & Laser
          SizedBox(
            width: scanBoxSize,
            height: scanBoxSize,
            child: Stack(
              children: [
                // Corner Brackets
                CustomPaint(
                  size: Size(scanBoxSize, scanBoxSize),
                  painter: _CornerBracketPainter(color: const Color(0xFFEB1C24)),
                ),

                // Animated Scanning Laser Line
                AnimatedBuilder(
                  animation: _laserAnimController,
                  builder: (context, child) {
                    final topOffset = _laserAnimController.value * (scanBoxSize - 20) + 10;
                    return Positioned(
                      top: topOffset,
                      left: 12,
                      right: 12,
                      child: Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEB1C24),
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: [
                            BoxShadow(
                              color: const Color(0xFFEB1C24).withOpacity(0.8),
                              blurRadius: 10,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),

          // Bottom Instruction Banner
          Positioned(
            bottom: 50,
            left: 24,
            right: 24,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                color: const Color(0xFF141721).withOpacity(0.92),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.white12),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black54,
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEB1C24).withOpacity(0.15),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(Icons.qr_code, color: Color(0xFFEB1C24), size: 20),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Text(
                      'Point camera at the QR code displayed on your TV screen',
                      style: TextStyle(color: Colors.white, fontSize: 13, height: 1.3),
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

class _ScannerOverlayPainter extends CustomPainter {
  final double cutoutSize;

  _ScannerOverlayPainter({required this.cutoutSize});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.black.withOpacity(0.65)
      ..style = PaintingStyle.fill;

    final center = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCenter(center: center, width: cutoutSize, height: cutoutSize);
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(16));

    final backgroundPath = Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height));
    final cutoutPath = Path()..addRRect(rrect);

    final combinedPath = Path.combine(PathOperation.difference, backgroundPath, cutoutPath);
    canvas.drawPath(combinedPath, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _CornerBracketPainter extends CustomPainter {
  final Color color;

  _CornerBracketPainter({
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const double bracketLength = 30.0;
    const double strokeWidth = 4.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final w = size.width;
    final h = size.height;
    const r = 16.0;

    // Top-Left
    final tl = Path()
      ..moveTo(0, bracketLength)
      ..lineTo(0, r)
      ..arcToPoint(const Offset(r, 0), radius: const Radius.circular(r))
      ..lineTo(bracketLength, 0);
    canvas.drawPath(tl, paint);

    // Top-Right
    final tr = Path()
      ..moveTo(w - bracketLength, 0)
      ..lineTo(w - r, 0)
      ..arcToPoint(Offset(w, r), radius: const Radius.circular(r))
      ..lineTo(w, bracketLength);
    canvas.drawPath(tr, paint);

    // Bottom-Left
    final bl = Path()
      ..moveTo(0, h - bracketLength)
      ..lineTo(0, h - r)
      ..arcToPoint(Offset(r, h), radius: const Radius.circular(r))
      ..lineTo(bracketLength, h);
    canvas.drawPath(bl, paint);

    // Bottom-Right
    final br = Path()
      ..moveTo(w - bracketLength, h)
      ..lineTo(w - r, h)
      ..arcToPoint(Offset(w, h - r), radius: const Radius.circular(r))
      ..lineTo(w, h - bracketLength);
    canvas.drawPath(br, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

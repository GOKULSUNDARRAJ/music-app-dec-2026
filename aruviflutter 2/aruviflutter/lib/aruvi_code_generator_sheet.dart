import 'dart:io';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'models/audio_model.dart';

// ──────────────────────────────────────────────
// Wave code generator: high-entropy MurmurHash3 barcode generator
// with backward compatibility for legacy Aruvi codes
// ──────────────────────────────────────────────
class AruviCodeUtils {
  static const int barCount = 23;

  /// Holds the ID and song model of the most recently viewed or generated Aruvi Code
  static String? lastGeneratedId;
  static AudioModel? lastGeneratedSong;

  /// High-entropy 32-bit MurmurHash3 implementation.
  /// Eliminates the modulo-8 collision collapse of javaHashCode.
  static int _murmur3(String key, int seed) {
    int h = seed & 0xFFFFFFFF;
    for (int i = 0; i < key.length; i++) {
      int k = key.codeUnitAt(i) & 0xFFFFFFFF;
      k = (k * 0xcc9e2d51) & 0xFFFFFFFF;
      k = (((k << 15) & 0xFFFFFFFF) | (k >> 17)) & 0xFFFFFFFF;
      k = (k * 0x1b873593) & 0xFFFFFFFF;

      h = (h ^ k) & 0xFFFFFFFF;
      h = (((h << 13) & 0xFFFFFFFF) | (h >> 19)) & 0xFFFFFFFF;
      h = ((h * 5) + 0xe6546b64) & 0xFFFFFFFF;
    }
    h = (h ^ key.length) & 0xFFFFFFFF;
    h = (h ^ (h >> 16)) & 0xFFFFFFFF;
    h = (h * 0x85ebca6b) & 0xFFFFFFFF;
    h = (h ^ (h >> 13)) & 0xFFFFFFFF;
    h = (h * 0xc2b2ae35) & 0xFFFFFFFF;
    h = (h ^ (h >> 16)) & 0xFFFFFFFF;
    return h & 0x7FFFFFFF;
  }

  /// Produces the 23-level array for a given ID using high-entropy MurmurHash3.
  /// Guard bars at 0 and 22 are set to 3. Inner 21 bars range [0..7].
  static List<int> getLevels(String id) {
    final levels = List<int>.filled(barCount, 0);
    for (int i = 0; i < barCount; i++) {
      if (i == 0 || i == barCount - 1) {
        levels[i] = 3; // guard bars
      } else {
        final h = _murmur3(id, i * 7919 + 104729);
        levels[i] = h % 8;
      }
    }
    return levels;
  }

  /// Legacy 23-level generator matching earlier app versions.
  /// Retained for backward-compatibility with previously saved/printed codes.
  static List<int> getLegacyLevels(String id) {
    final int seed = javaHashCode(id);
    final levels = List<int>.filled(barCount, 0);
    for (int i = 0; i < barCount; i++) {
      if (i == 0 || i == barCount - 1) {
        levels[i] = 3; // guard bars
      } else {
        levels[i] = ((seed ^ (i * 997)).abs() % 8);
      }
    }
    return levels;
  }

  /// Exact replica of Java's String.hashCode()
  static int javaHashCode(String s) {
    int hash = 0;
    for (int i = 0; i < s.length; i++) {
      hash = (31 * hash + s.codeUnitAt(i)) & 0xFFFFFFFF;
    }
    if ((hash & 0x80000000) != 0) {
      hash = hash - 0x100000000;
    }
    return hash;
  }

  /// Returns the error score between a scanned pattern and a candidate ID (using new formula).
  static int matchError(String id, List<int> scanned) {
    final expected = getLevels(id);
    int total = 0;
    for (int i = 0; i < barCount; i++) {
      total += (expected[i] - scanned[i]).abs();
    }
    return total;
  }

  /// Returns the error score between a scanned pattern and a candidate ID (using legacy formula).
  static int matchLegacyError(String id, List<int> scanned) {
    final expected = getLegacyLevels(id);
    int total = 0;
    for (int i = 0; i < barCount; i++) {
      total += (expected[i] - scanned[i]).abs();
    }
    return total;
  }
}

// ──────────────────────────────────────────────
// Custom wave painter – matches Android SpotifyCodeView exactly
// ──────────────────────────────────────────────
class WaveBarcodePainter extends CustomPainter {
  final String categoryId;
  final Color barColor;

  WaveBarcodePainter({required this.categoryId, this.barColor = Colors.black});

  @override
  void paint(Canvas canvas, Size size) {
    final levels = AruviCodeUtils.getLevels(categoryId);
    final paint = Paint()
      ..color = barColor
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    const int count = AruviCodeUtils.barCount;
    final double barWidth = size.width / (count * 1.8);
    final double spacing = barWidth * 0.8;
    final double totalWidth = (count * barWidth) + ((count - 1) * spacing);
    final double startX = (size.width - totalWidth) / 2;
    final double centerY = size.height / 2;

    for (int i = 0; i < count; i++) {
      final double x = startX + i * (barWidth + spacing);
      final double heightFactor = 0.2 + (levels[i] * 0.1);
      final double barHeight = size.height * heightFactor;

      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x + barWidth / 2, centerY),
          width: barWidth,
          height: barHeight,
        ),
        Radius.circular(barWidth / 2),
      );

      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant WaveBarcodePainter old) =>
      old.categoryId != categoryId || old.barColor != barColor;
}

// ──────────────────────────────────────────────
// Wave code icon widget (matches Spotify soundwave / code icon)
// ──────────────────────────────────────────────
class AruviWaveIcon extends StatelessWidget {
  final double size;
  final Color color;

  const AruviWaveIcon({
    super.key,
    this.size = 26,
    this.color = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _AruviWaveIconPainter(color: color),
      ),
    );
  }
}

class _AruviWaveIconPainter extends CustomPainter {
  final Color color;

  _AruviWaveIconPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;

    // 6 bars with relative heights matching Spotify's code icon:
    // Bar 1: 42%, Bar 2: 92% (tallest), Bar 3: 58%, Bar 4: 35% (shortest), Bar 5: 72%, Bar 6: 42%
    const barFactors = [0.42, 0.92, 0.58, 0.35, 0.72, 0.42];
    final barCount = barFactors.length;

    final barWidth = size.width * 0.095;
    final totalBarsWidth = barCount * barWidth;
    final remainingSpace = size.width - totalBarsWidth;
    final spacing = remainingSpace / (barCount - 1);

    final centerY = size.height / 2;

    for (int i = 0; i < barCount; i++) {
      final x = i * (barWidth + spacing) + barWidth / 2;
      final barHeight = size.height * barFactors[i];

      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, centerY),
          width: barWidth,
          height: barHeight,
        ),
        Radius.circular(barWidth / 2),
      );

      canvas.drawRRect(rect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AruviWaveIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

// ──────────────────────────────────────────────
// Bottom sheet UI
// ──────────────────────────────────────────────
class AruviCodeGeneratorSheet extends StatelessWidget {
  final String categoryId;
  final String title;
  final String? subtitle;
  final String? imageUrl;

  const AruviCodeGeneratorSheet({
    super.key,
    required this.categoryId,
    required this.title,
    this.subtitle,
    this.imageUrl,
  });

  @override
  Widget build(BuildContext context) {
    AruviCodeUtils.lastGeneratedId = categoryId;
    SharedPreferences.getInstance().then((prefs) {
      prefs.setString('last_aruvi_code_id', categoryId);
    });

    return Container(
      color: const Color(0xFF151515),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Drag handle
              Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 20),
                decoration: BoxDecoration(
                  color: Colors.grey[700],
                  borderRadius: BorderRadius.circular(2),
                ),
              ),

              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (subtitle != null && subtitle!.trim().isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 4.0),
                            child: Text(
                              subtitle!,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 14,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    onTap: () => Navigator.pop(context),
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.5),
                      ),
                      child: const Icon(Icons.close, color: Colors.white, size: 20),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 30),

              // Card: album art + red wave banner
              Expanded(
                child: Center(
                  child: AspectRatio(
                    aspectRatio: 0.8,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(24),
                      child: Stack(
                        children: [
                          // Album art
                          Positioned.fill(
                            child: (imageUrl != null && imageUrl!.isNotEmpty)
                                ? (imageUrl!.startsWith('http')
                                    ? Image.network(
                                        imageUrl!,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Container(
                                          color: Colors.grey[850],
                                          child: const Icon(Icons.music_note, color: Colors.white24, size: 64),
                                        ),
                                      )
                                    : Image.file(
                                        File(imageUrl!),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => Container(
                                          color: Colors.grey[850],
                                          child: const Icon(Icons.music_note, color: Colors.white24, size: 64),
                                        ),
                                      ))
                                : Container(
                                    color: Colors.grey[850],
                                    child: const Icon(Icons.music_note, color: Colors.white24, size: 64),
                                  ),
                          ),

                          // Red wave banner at bottom
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            height: 80,
                            child: Container(
                              color: const Color(0xFFEB1C24),
                              padding: const EdgeInsets.symmetric(horizontal: 16),
                              child: Row(
                                children: [
                                  // Round Aruvi brand logo
                                  Container(
                                    width: 36,
                                    height: 36,
                                    decoration: const BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: Colors.white,
                                    ),
                                    child: ClipOval(
                                      child: Image.asset(
                                        'assets/images/aruvi_round_logo.png',
                                        width: 36,
                                        height: 36,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => const Icon(
                                          Icons.waves,
                                          color: Color(0xFFEB1C24),
                                          size: 22,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  // Wave barcode
                                  Expanded(
                                    child: CustomPaint(
                                      size: const Size(double.infinity, 50),
                                      painter: WaveBarcodePainter(
                                        categoryId: categoryId,
                                        barColor: Colors.black,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 30),

              // Action buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Save Image coming soon!')),
                      );
                    },
                    icon: const Icon(Icons.download, color: Colors.white, size: 18),
                    label: const Text('Save Image', style: TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFEB1C24),
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                  ),
                  const SizedBox(width: 16),
                  ElevatedButton.icon(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Share coming soon!')),
                      );
                    },
                    icon: const Icon(Icons.reply, color: Colors.white, size: 18),
                    label: const Text('Share', style: TextStyle(color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.grey[800],
                      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 40),
            ],
          ),
        ),
      ),
    );
  }
}

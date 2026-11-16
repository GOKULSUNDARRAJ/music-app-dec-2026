import 'dart:math' as math;
import 'package:flutter/material.dart';

class DjWaveformBar extends StatelessWidget {
  final List<double> waveform;
  final double progress;
  final double height;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double>? onSeek;

  const DjWaveformBar({
    super.key,
    required this.waveform,
    this.progress = 0.0,
    this.height = 38.0,
    this.activeColor = const Color(0xFF00E5FF),
    this.inactiveColor = const Color(0xFF3E3456),
    this.onSeek,
  });

  @override
  Widget build(BuildContext context) {
    final bars = waveform.isNotEmpty
        ? waveform
        : List<double>.generate(48, (i) => 0.28 + 0.62 * (math.sin(i * 0.37).abs()));

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth > 0 ? constraints.maxWidth : 240.0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: onSeek == null
              ? null
              : (details) {
                  final frac = (details.localPosition.dx / width).clamp(0.0, 1.0);
                  onSeek!(frac);
                },
          onHorizontalDragUpdate: onSeek == null
              ? null
              : (details) {
                  final frac = (details.localPosition.dx / width).clamp(0.0, 1.0);
                  onSeek!(frac);
                },
          child: SizedBox(
            width: width,
            height: height,
            child: CustomPaint(
              painter: _WaveformCustomPainter(
                bars: bars,
                progress: progress.clamp(0.0, 1.0),
                activeColor: activeColor,
                inactiveColor: inactiveColor,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WaveformCustomPainter extends CustomPainter {
  final List<double> bars;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;

  _WaveformCustomPainter({
    required this.bars,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (bars.isEmpty) return;
    final int n = bars.length;
    final double slotWidth = size.width / n;
    final double barWidth = (slotWidth * 0.62).clamp(1.6, 5.0);
    final double midY = size.height / 2.0;

    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.fill;
    final inactivePaint = Paint()
      ..color = inactiveColor
      ..style = PaintingStyle.fill;

    for (int i = 0; i < n; i++) {
      final double frac = i / n;
      final double amp = bars[i].clamp(0.12, 1.0);
      final double h = amp * size.height * 0.92;
      final double x = i * slotWidth + (slotWidth - barWidth) / 2.0;
      final RRect rrect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x + barWidth / 2, midY), width: barWidth, height: h),
        const Radius.circular(2.0),
      );
      canvas.drawRRect(rrect, frac <= progress ? activePaint : inactivePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformCustomPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.bars != bars ||
        oldDelegate.activeColor != activeColor;
  }
}

class DjSpinningTurntable extends StatefulWidget {
  final bool isPlaying;
  final String coverUrl;
  final double bpm;
  final double size;

  const DjSpinningTurntable({
    super.key,
    required this.isPlaying,
    required this.coverUrl,
    this.bpm = 126.0,
    this.size = 180.0,
  });

  @override
  State<DjSpinningTurntable> createState() => _DjSpinningTurntableState();
}

class _DjSpinningTurntableState extends State<DjSpinningTurntable>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 6),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant DjSpinningTurntable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.isPlaying && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.rotate(
          angle: _controller.value * 2 * math.pi,
          child: child,
        );
      },
      child: Container(
        width: widget.size,
        height: widget.size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: const RadialGradient(
            colors: [
              Color(0xFF28194B),
              Color(0xFF0E0B18),
              Color(0xFF1A1429),
              Color(0xFF09070F),
            ],
            stops: [0.2, 0.55, 0.82, 1.0],
          ),
          border: Border.all(
            color: widget.isPlaying ? const Color(0xFF9D4EDD) : const Color(0xFF3A2D5C),
            width: 3.0,
          ),
          boxShadow: [
            BoxShadow(
              color: (widget.isPlaying ? const Color(0xFF9D4EDD) : Colors.black)
                  .withOpacity(0.45),
              blurRadius: 24,
              spreadRadius: 2,
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            // Vinyl groove rings
            for (final factor in [0.85, 0.72, 0.58])
              Container(
                width: widget.size * factor,
                height: widget.size * factor,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withOpacity(0.06),
                    width: 1.0,
                  ),
                ),
              ),
            // Center artwork label
            Container(
              width: widget.size * 0.42,
              height: widget.size * 0.42,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFF00E5FF), width: 2),
                image: widget.coverUrl.isNotEmpty
                    ? DecorationImage(
                        image: NetworkImage(widget.coverUrl),
                        fit: BoxFit.cover,
                      )
                    : null,
                color: const Color(0xFF1E1633),
              ),
              child: widget.coverUrl.isEmpty
                  ? const Icon(Icons.album, color: Color(0xFF00E5FF), size: 32)
                  : null,
            ),
            // Spindle hole
            Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: const Color(0xFF09070F),
                border: Border.all(color: Colors.white54, width: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String formatDjDuration(num seconds) {
  final int total = seconds.round().clamp(0, 86400);
  final int hrs = total ~/ 3600;
  final int mins = (total % 3600) ~/ 60;
  final int secs = total % 60;
  if (hrs > 0) {
    return '${hrs}h ${mins.toString().padLeft(2, '0')}m ${secs.toString().padLeft(2, '0')}s';
  }
  return '${mins}:${secs.toString().padLeft(2, '0')}';
}

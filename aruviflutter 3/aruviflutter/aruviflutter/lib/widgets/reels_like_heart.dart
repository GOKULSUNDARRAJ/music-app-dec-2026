import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class ReelsFloatingHeartBurstData {
  final int id;
  final Offset? localPosition;
  final double initialTilt;
  final double horizontalDrift;

  const ReelsFloatingHeartBurstData({
    required this.id,
    required this.localPosition,
    required this.initialTilt,
    required this.horizontalDrift,
  });
}

class ReelsFloatingHeartBurst extends StatefulWidget {
  final ReelsFloatingHeartBurstData data;
  final Size areaSize;
  final VoidCallback onCompleted;

  const ReelsFloatingHeartBurst({
    super.key,
    required this.data,
    required this.areaSize,
    required this.onCompleted,
  });

  static int _burstSeed = 0;

  /// Spawns the Reels-style floating Instagram gradient heart burst on the root Overlay.
  static void show(
    BuildContext context, {
    Offset? globalPosition,
  }) {
    HapticFeedback.lightImpact();
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;

    Offset? tapPos = globalPosition;
    if (tapPos == null) {
      final box = context.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        tapPos = box.localToGlobal(Offset(box.size.width / 2, box.size.height / 2));
      }
    }

    final int id = ++_burstSeed;
    final math.Random rng =
        math.Random(id * 9973 + DateTime.now().microsecondsSinceEpoch);
    final double direction = (id.isEven ? 1.0 : -1.0);
    final double initialTilt = direction * (0.14 + rng.nextDouble() * 0.14);
    final double horizontalDrift = direction * (10.0 + rng.nextDouble() * 14.0);

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayContext) {
        final Size screenSize = MediaQuery.of(overlayContext).size;
        return IgnorePointer(
          child: Material(
            type: MaterialType.transparency,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                ReelsFloatingHeartBurst(
                  key: ValueKey<int>(id),
                  data: ReelsFloatingHeartBurstData(
                    id: id,
                    localPosition: tapPos,
                    initialTilt: initialTilt,
                    horizontalDrift: horizontalDrift,
                  ),
                  areaSize: screenSize,
                  onCompleted: () {
                    try {
                      entry.remove();
                    } catch (_) {}
                  },
                ),
              ],
            ),
          ),
        );
      },
    );

    overlay.insert(entry);
  }

  @override
  State<ReelsFloatingHeartBurst> createState() =>
      _ReelsFloatingHeartBurstState();
}

class _ReelsFloatingHeartBurstState extends State<ReelsFloatingHeartBurst>
    with SingleTickerProviderStateMixin {
  static const double _heartSize = 112.0;

  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;
  late final Animation<double> _dyAnim;
  late final Animation<double> _dxAnim;
  late final Animation<double> _rotationAnim;
  late final Animation<double> _opacityAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );

    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.24)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 22,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.24, end: 0.94)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 14,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.94, end: 1.05)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 16,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.05, end: 1.18)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 28,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.18, end: 0.88)
            .chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 20,
      ),
    ]).animate(_controller);

    _dyAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: -10.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 24,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: -10.0, end: -165.0)
            .chain(CurveTween(curve: Curves.easeInOutCubic)),
        weight: 76,
      ),
    ]).animate(_controller);

    _dxAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: widget.data.horizontalDrift * 0.35)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: widget.data.horizontalDrift * 0.35,
          end: widget.data.horizontalDrift,
        ).chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 70,
      ),
    ]).animate(_controller);

    final double tilt = widget.data.initialTilt;
    _rotationAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: tilt * 1.15, end: -tilt * 0.55)
            .chain(CurveTween(curve: Curves.easeOutCubic)),
        weight: 26,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: -tilt * 0.55, end: tilt * 0.25)
            .chain(CurveTween(curve: Curves.easeInOutSine)),
        weight: 24,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: tilt * 0.25, end: 0.0)
            .chain(CurveTween(curve: Curves.easeOutSine)),
        weight: 50,
      ),
    ]).animate(_controller);

    _opacityAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.0, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 8,
      ),
      TweenSequenceItem(
        tween: ConstantTween<double>(1.0),
        weight: 60,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.0)
            .chain(CurveTween(curve: Curves.easeInCubic)),
        weight: 32,
      ),
    ]).animate(_controller);

    _controller.forward().whenComplete(() {
      if (mounted) {
        widget.onCompleted();
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Offset tapCenter = widget.data.localPosition ??
        Offset(widget.areaSize.width / 2, widget.areaSize.height / 2);

    final double clampedX = tapCenter.dx.clamp(
      _heartSize * 0.55,
      math.max(_heartSize * 0.55, widget.areaSize.width - _heartSize * 0.55),
    );
    final double clampedY = tapCenter.dy.clamp(
      _heartSize * 0.85,
      math.max(_heartSize * 0.85, widget.areaSize.height - _heartSize * 0.55),
    );

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final double t = _controller.value;
        // Smoothly morph gradient from Instagram purple/magenta/pink to warm red/orange/gold
        final double colorMorph =
            Curves.easeInOut.transform((t * 1.35).clamp(0.0, 1.0));
        final Color c1 = Color.lerp(
          const Color(0xFF833AB4), // Instagram Royal Purple
          const Color(0xFFFF0844), // Vibrant Crimson Pink
          colorMorph,
        )!;
        final Color c2 = Color.lerp(
          const Color(0xFFE1306C), // Instagram Magenta Pink
          const Color(0xFFFF4E50), // Fiery Coral Red
          colorMorph,
        )!;
        final Color c3 = Color.lerp(
          const Color(0xFFFD1D1D), // Warm Red-Orange
          const Color(0xFFF9D423), // Golden Amber
          colorMorph,
        )!;

        return Positioned(
          left: clampedX - (_heartSize / 2) + _dxAnim.value,
          top: clampedY - (_heartSize / 2) + _dyAnim.value,
          child: Opacity(
            opacity: _opacityAnim.value.clamp(0.0, 1.0),
            child: Transform.rotate(
              angle: _rotationAnim.value,
              child: Transform.scale(
                scale: _scaleAnim.value,
                child: SizedBox(
                  width: _heartSize,
                  height: _heartSize,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      // Soft ambient glow / drop shadow
                      Icon(
                        Icons.favorite_rounded,
                        size: _heartSize,
                        color: c2.withOpacity(0.28),
                        shadows: const [
                          Shadow(
                            color: Colors.black38,
                            blurRadius: 18,
                            offset: Offset(0, 6),
                          ),
                        ],
                      ),
                      // Vibrant Instagram gradient heart
                      ShaderMask(
                        blendMode: BlendMode.srcIn,
                        shaderCallback: (Rect bounds) {
                          return LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: <Color>[c1, c2, c3],
                            stops: const <double>[0.0, 0.52, 1.0],
                          ).createShader(bounds);
                        },
                        child: const Icon(
                          Icons.favorite_rounded,
                          size: _heartSize,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class ReelsLikeHeartBounceIcon extends StatefulWidget {
  final bool isLiked;
  final int bounceVersion;
  final double size;
  final Color unlikedColor;

  const ReelsLikeHeartBounceIcon({
    super.key,
    required this.isLiked,
    required this.bounceVersion,
    this.size = 28,
    this.unlikedColor = Colors.white,
  });

  @override
  State<ReelsLikeHeartBounceIcon> createState() =>
      _ReelsLikeHeartBounceIconState();
}

class _ReelsLikeHeartBounceIconState extends State<ReelsLikeHeartBounceIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _scaleAnim;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 0.75)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 18,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.75, end: 1.32)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 42,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.32, end: 0.93)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 20,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 0.93, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 20,
      ),
    ]).animate(_controller);
  }

  @override
  void didUpdateWidget(covariant ReelsLikeHeartBounceIcon oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.bounceVersion != oldWidget.bounceVersion ||
        widget.isLiked != oldWidget.isLiked) {
      _controller.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScaleTransition(
      scale: _scaleAnim,
      child: Icon(
        widget.isLiked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        color: widget.isLiked ? const Color(0xFFFF2D55) : widget.unlikedColor,
        size: widget.size,
      ),
    );
  }
}

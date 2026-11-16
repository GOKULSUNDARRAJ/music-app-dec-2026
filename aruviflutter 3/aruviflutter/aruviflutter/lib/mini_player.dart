import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:app_settings/app_settings.dart';
import 'package:marquee/marquee.dart';
import 'color_utils.dart';

class MiniPlayer extends StatefulWidget {
  final bool isBluetoothConnected;
  final bool isPlaying;
  final bool isLoading;
  final double progress;
  final String songTitle;
  final String artistName;
  final String? imageUrl;
  final VoidCallback onPlayPause;
  final VoidCallback onAdd;
  final VoidCallback onTap;
  final VoidCallback? onNext;
  final VoidCallback? onPrevious;
  final bool isAdPlaying;
  final bool isOffline;
  final VoidCallback? onLearnMore;

  const MiniPlayer({
    super.key,
    this.isBluetoothConnected = false,
    this.isOffline = false,
    this.isPlaying = false,
    this.isLoading = false,
    this.progress = 0.0,
    this.songTitle = 'Song Name',
    this.artistName = 'Artist',
    this.imageUrl,
    required this.onPlayPause,
    required this.onAdd,
    required this.onTap,
    this.onNext,
    this.onPrevious,
    this.isAdPlaying = false,
    this.onLearnMore,
  });

  @override
  State<MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends State<MiniPlayer> {
  Color _backgroundColor = const Color(0xFF242628);

  @override
  void initState() {
    super.initState();
    final cached = PaletteCache.getMiniPlayerColor(widget.imageUrl);
    if (cached != null) {
      _backgroundColor = cached;
    } else {
      _updatePalette();
    }
  }

  @override
  void didUpdateWidget(MiniPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl) {
      final cached = PaletteCache.getMiniPlayerColor(widget.imageUrl);
      if (cached != null) {
        setState(() => _backgroundColor = cached);
      } else {
        _updatePalette();
      }
    }
  }

  Future<void> _updatePalette() async {
    final url = widget.imageUrl;
    if (url == null || url.isEmpty) {
      if (mounted) setState(() => _backgroundColor = const Color(0xFF242628));
      return;
    }

    await PaletteCache.warmUp(url);
    if (!mounted || widget.imageUrl != url) return;
    final selected = PaletteCache.getMiniPlayerColor(url) ?? const Color(0xFF242628);
    if (_backgroundColor != selected) {
      setState(() {
        _backgroundColor = selected;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onHorizontalDragEnd: (details) {
          if (details.primaryVelocity != null) {
            if (details.primaryVelocity! > 0) {
              // Swiped Right - Previous track
              widget.onPrevious?.call();
            } else if (details.primaryVelocity! < 0) {
              // Swiped Left - Next track
              widget.onNext?.call();
            }
          }
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.isAdPlaying)
              GestureDetector(
                onTap: widget.onLearnMore,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: const BoxDecoration(
                    color: Color(0xFF905562),
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(8),
                      topRight: Radius.circular(8),
                    ),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: const [
                      Text('Learn more', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      Icon(Icons.chevron_right, color: Colors.white, size: 18),
                    ],
                  ),
                ),
              ),
            if (!widget.isAdPlaying && widget.isOffline)
              GestureDetector(
                onTap: () {
                  AppSettings.openAppSettings(type: AppSettingsType.wifi);
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
                  margin: const EdgeInsets.symmetric(horizontal: 10), // NO BOTTOM MARGIN!
                  decoration: const BoxDecoration(
                    color: Color(0xFF905562), // Matches Learn More exactly
                    borderRadius: BorderRadius.only(
                      topLeft: Radius.circular(8),
                      topRight: Radius.circular(8),
                    ), // SQUARE BOTTOM CORNERS!
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: const [
                      Text(
                        'Aruvi is set to Offline',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13), // White text
                      ),
                      Icon(Icons.chevron_right, color: Colors.white, size: 18),
                    ],
                  ),
                ),
              ),
            Container(
              height: 56,
              decoration: BoxDecoration(
                color: widget.isAdPlaying ? const Color(0xFF1E1E1E) : _backgroundColor, // Dynamic color
                borderRadius: (widget.isAdPlaying || widget.isOffline)
                    ? const BorderRadius.only(bottomLeft: Radius.circular(8), bottomRight: Radius.circular(8))
                    : BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.35),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              margin: const EdgeInsets.only(left: 8, right: 8, bottom: 2),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Column(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          // Album Art
                          Container(
                            width: 38,
                            height: 38,
                            margin: const EdgeInsets.only(left: 8),
                            decoration: BoxDecoration(
                              color: Colors.black,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: widget.imageUrl != null && widget.imageUrl!.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: widget.imageUrl!,
                                      fit: BoxFit.cover,
                                      errorWidget: (context, url, error) => const Icon(Icons.music_note, color: Colors.white54),
                                    )
                                  : const Icon(Icons.music_note, color: Colors.white54),
                            ),
                          ),

                          const SizedBox(width: 8),

                          // Song Info
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                SizedBox(
                                  height: 17,
                                  child: Marquee(
                                    text: widget.songTitle,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                    scrollAxis: Axis.horizontal,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    blankSpace: 30.0,
                                    velocity: 30.0,
                                    pauseAfterRound: const Duration(seconds: 2),
                                    startPadding: 0.0,
                                    accelerationDuration: const Duration(seconds: 1),
                                    accelerationCurve: Curves.linear,
                                    decelerationDuration: const Duration(milliseconds: 500),
                                    decelerationCurve: Curves.easeOut,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  widget.artistName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFFB3B3B3),
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                          ),

                          // Bluetooth Icon
                          if (widget.isBluetoothConnected)
                            const Padding(
                              padding: EdgeInsets.only(right: 10),
                              child: Icon(
                                Icons.headphones, // closest to headphones1
                                color: Color(0xFFEB1C24), // bgred
                                size: 20,
                              ),
                            ),

                          // Device Icon (Spotify-style)
                          const Padding(
                            padding: EdgeInsets.only(right: 12),
                            child: Icon(
                              Icons.devices_other,
                              color: Colors.white70,
                              size: 18,
                            ),
                          ),

                          // Add Button
                          if (!widget.isAdPlaying)
                            GestureDetector(
                              onTap: widget.onAdd,
                              child: const Padding(
                                padding: EdgeInsets.only(right: 12),
                                child: Icon(
                                  Icons.add_circle_outline,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),

                          // Play/Pause Button
                          GestureDetector(
                            onTap: widget.onPlayPause,
                            child: Padding(
                              padding: const EdgeInsets.only(right: 12),
                              child: Icon(
                                widget.isPlaying ? Icons.pause : Icons.play_arrow,
                                color: Colors.white,
                                size: 26,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Progress Bar (Spotify-style thin white bar)
                    LinearProgressIndicator(
                      value: widget.progress,
                      backgroundColor: Colors.white.withOpacity(0.18),
                      color: Colors.white,
                      minHeight: 2,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

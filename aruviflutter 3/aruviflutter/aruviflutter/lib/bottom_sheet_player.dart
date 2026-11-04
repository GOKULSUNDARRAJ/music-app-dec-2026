import 'dart:ui';
import 'package:video_player/video_player.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'color_utils.dart';
import 'models/audio_model.dart';
import 'services/audio_service.dart';
import 'widgets/song_options_sheet.dart';
import 'widgets/sleep_timer_sheet.dart';
import 'widgets/bluetooth_devices_sheet.dart';
import 'widgets/lyrics_view.dart';
import 'services/bluetooth_service.dart';
import 'package:url_launcher/url_launcher.dart';
import 'queue_screen.dart';

class BottomSheetPlayer extends StatefulWidget {
  final AudioModel currentSong;

  const BottomSheetPlayer({super.key, required this.currentSong});

  @override
  State<BottomSheetPlayer> createState() => _BottomSheetPlayerState();
}

class _BottomSheetPlayerState extends State<BottomSheetPlayer> {
  static final AnimationStyle _smoothSheetAnimation = AnimationStyle(
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 200),
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  Color _dominantColor = const Color(0xFF1E1E1E);
  bool _showLyrics = false;
  String? _lastImageUrl;
  Future<Map<String, String>?>? _connectedDeviceFuture;

  @override
  void initState() {
    super.initState();
    final initialSong = AudioService().currentSong ?? widget.currentSong;
    _lastImageUrl = initialSong.imageUrl;

    // 1. Synchronous 0ms lookup if MiniPlayer already warmed the palette cache
    final cachedColor = PaletteCache.getDominantColor(_lastImageUrl);
    if (cachedColor != null) {
      _dominantColor = cachedColor;
    } else {
      // Defer any palette work until after the sheet slide-up animation finishes
      Future.delayed(const Duration(milliseconds: 320), () {
        if (mounted) _updatePalette(_lastImageUrl);
      });
    }

    // 2. Defer native Bluetooth query until after sheet entrance animation starts/settles
    _connectedDeviceFuture = Future.delayed(
      const Duration(milliseconds: 300),
      () => BluetoothService().getConnectedDevice(),
    );
  }

  Future<void> _updatePalette(String? imageUrl) async {
    if (imageUrl == null || imageUrl.isEmpty) return;

    final cached = PaletteCache.getDominantColor(imageUrl);
    if (cached != null) {
      if (mounted && _dominantColor != cached) {
        setState(() {
          _dominantColor = cached;
        });
      }
      return;
    }

    await PaletteCache.warmUp(imageUrl);
    if (!mounted || _lastImageUrl != imageUrl) return;
    final resolved = PaletteCache.getDominantColor(imageUrl);
    if (resolved != null && _dominantColor != resolved) {
      setState(() {
        _dominantColor = resolved;
      });
    }
  }

  void _syncSongPaletteIfNeeded(AudioModel song) {
    if (song.imageUrl != _lastImageUrl) {
      _lastImageUrl = song.imageUrl;
      final cached = PaletteCache.getDominantColor(_lastImageUrl);
      if (cached != null) {
        _dominantColor = cached;
      } else {
        _updatePalette(_lastImageUrl);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: AudioService(),
        builder: (context, child) {
          final audioService = AudioService();
          final song = audioService.currentSong ?? widget.currentSong;
          _syncSongPaletteIfNeeded(song);

          final duration = audioService.duration;
          final position = audioService.position;

          // Reset lyrics view when song changes
          final hasLyrics = song.lyrics != null && song.lyrics!.trim().isNotEmpty;
          if (!hasLyrics && _showLyrics) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) setState(() => _showLyrics = false);
            });
          }

          double sliderVal = 0.0;
          double secondaryVal = 0.0;
          if (duration.inMilliseconds > 0) {
            sliderVal = position.inMilliseconds / duration.inMilliseconds;
            if (sliderVal > 1.0) sliderVal = 1.0;

            if (audioService.isClipModeActive) {
              final clipEndMs = audioService.clipStartPosition.inMilliseconds + audioService.clipDuration.inMilliseconds;
              secondaryVal = clipEndMs / duration.inMilliseconds;
            } else {
              secondaryVal = audioService.bufferedPosition.inMilliseconds / duration.inMilliseconds;
            }
            if (secondaryVal > 1.0) secondaryVal = 1.0;
          }

          final backgroundGradient = LinearGradient(
            colors: [
              _dominantColor.withValues(alpha: 1.0),
              Color.lerp(_dominantColor, const Color(0xFF121212), 0.5)!.withValues(alpha: 1.0),
              const Color(0xFF121212),
            ],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            stops: const [0.0, 0.5, 1.0],
          );

          return Container(
            height: MediaQuery.of(context).size.height,
            decoration: BoxDecoration(gradient: backgroundGradient),
            padding: const EdgeInsets.only(top: 40, left: 16, right: 16, bottom: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Top Bar: Close + Lyrics Toggle
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 28),
                      padding: EdgeInsets.zero,
                      onPressed: () => Navigator.pop(context),
                    ),
                    if (hasLyrics && !audioService.isAdPlaying)
                      GestureDetector(
                        onTap: () => setState(() => _showLyrics = !_showLyrics),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: _showLyrics
                                ? const Color(0xFFEB1C24)
                                : Colors.white.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: _showLyrics
                                  ? const Color(0xFFEB1C24)
                                  : Colors.white.withValues(alpha: 0.3),
                              width: 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.lyrics_outlined,
                                color: _showLyrics ? Colors.white : Colors.white70,
                                size: 16,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                'LYRICS',
                                style: TextStyle(
                                  color: _showLyrics ? Colors.white : Colors.white70,
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 1.2,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),

                // 2. Main area: Album Art OR Lyrics
                Expanded(
                  child: RepaintBoundary(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      transitionBuilder: (child, animation) => FadeTransition(
                        opacity: animation,
                        child: child,
                      ),
                      child: _showLyrics && hasLyrics
                          ? LyricsView(
                              key: ValueKey('lyrics_${song.songId}'),
                              lyrics: song.lyrics!,
                              position: position,
                              duration: duration,
                            )
                          : _buildAlbumArtSection(song, audioService),
                    ),
                  ),
                ),

                // 3. Song Info & Actions Row
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            audioService.isAdPlaying ? (audioService.currentAd?.adTitle ?? 'Advertisement') : (song.audioName ?? 'Unknown Song'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            audioService.isAdPlaying
                                ? 'Advertisement'
                                : (song.displaySubtitle != 'Unknown Artist'
                                    ? song.displaySubtitle
                                    : (audioService.currentPlaylistName ?? 'Unknown Artist')),
                            style: const TextStyle(color: Colors.white70, fontSize: 18),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),

                          // Bluetooth Device Chip (uses cached Future instead of polling on every position tick)
                          if (!audioService.isAdPlaying)
                            FutureBuilder<Map<String, String>?>(
                              future: _connectedDeviceFuture,
                              builder: (context, snapshot) {
                                if (!snapshot.hasData || snapshot.data == null) {
                                  return const SizedBox.shrink();
                                }
                                final deviceName = snapshot.data!['name'] ?? 'Connected';
                                return GestureDetector(
                                  onTap: () async {
                                    await showModalBottomSheet(
                                      context: context,
                                      backgroundColor: Colors.transparent,
                                      isScrollControlled: true,
                                      useRootNavigator: true,
                                      sheetAnimationStyle: _smoothSheetAnimation,
                                      builder: (context) => const BluetoothDevicesSheet(),
                                    );
                                    if (mounted) {
                                      setState(() {
                                        _connectedDeviceFuture = BluetoothService().getConnectedDevice();
                                      });
                                    }
                                  },
                                  child: Container(
                                    margin: const EdgeInsets.only(top: 8),
                                    padding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.headset, color: Colors.red, size: 16),
                                        const SizedBox(width: 8),
                                        Text(
                                          deviceName,
                                          style: const TextStyle(color: Colors.red, fontSize: 12),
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
                    // Actions (Timer, Clip, Menu)
                    if (!audioService.isAdPlaying)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(
                              audioService.isSleepTimerActive ? Icons.timer : Icons.access_time,
                              color: audioService.isSleepTimerActive ? const Color(0xFFEB1C24) : Colors.white,
                              size: 24,
                            ),
                            onPressed: () {
                              showModalBottomSheet(
                                context: context,
                                backgroundColor: Colors.transparent,
                                useRootNavigator: true,
                                sheetAnimationStyle: _smoothSheetAnimation,
                                builder: (context) => const SleepTimerSheet(),
                              );
                            },
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                          const SizedBox(width: 16),
                          IconButton(
                            icon: Icon(
                              Icons.timer_outlined,
                              color: audioService.isClipModeActive ? const Color(0xFFEB1C24) : Colors.white,
                              size: 24,
                            ),
                            onPressed: () {
                              audioService.toggleClipMode();
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(audioService.isClipModeActive
                                      ? 'Clip Mode Enabled'
                                      : 'Clip Mode Disabled'),
                                  duration: const Duration(seconds: 2),
                                ),
                              );
                            },
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                          const SizedBox(width: 16),
                          IconButton(
                            icon: const Icon(Icons.more_vert, color: Colors.white, size: 24),
                            onPressed: () {
                              showModalBottomSheet(
                                context: context,
                                backgroundColor: Colors.transparent,
                                isScrollControlled: true,
                                useRootNavigator: true,
                                sheetAnimationStyle: _smoothSheetAnimation,
                                builder: (context) => SongOptionsSheet(song: song),
                              );
                            },
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                          ),
                        ],
                      ),
                  ],
                ),

                const SizedBox(height: 30),

                // 4. Progress Slider
                Stack(
                  alignment: Alignment.center,
                  children: [
                    SliderTheme(
                      data: SliderThemeData(
                        trackHeight: 2.0,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.0),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 14.0),
                        activeTrackColor: const Color(0xFFEB1C24),
                        inactiveTrackColor: const Color(0xFF1E1E1E),
                        secondaryActiveTrackColor: audioService.isClipModeActive
                            ? Colors.green
                            : Colors.grey.shade600,
                        thumbColor: const Color(0xFFEB1C24),
                        overlayColor: const Color(0xFFEB1C24).withValues(alpha: 0.2),
                      ),
                      child: Slider(
                        value: sliderVal,
                        secondaryTrackValue: secondaryVal,
                        onChanged: (value) {
                          if (audioService.isAdPlaying) return; // Disable seeking for ads
                          final newPosition = Duration(
                            milliseconds: (value * duration.inMilliseconds).round(),
                          );
                          audioService.seek(newPosition);
                        },
                      ),
                    ),
                  ],
                ),

                // Time Labels
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16.0),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(_formatDuration(position),
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      Text(_formatDuration(duration),
                          style: const TextStyle(color: Colors.white70, fontSize: 12)),
                    ],
                  ),
                ),

                const SizedBox(height: 20),

                // 5. Playback Controls
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    IconButton(
                      icon: Icon(
                        audioService.isRepeatOne ? Icons.repeat_one : Icons.repeat,
                        color: audioService.isRepeatOne ? const Color(0xFFEB1C24) : Colors.white,
                        size: 28,
                      ),
                      onPressed: () => audioService.toggleRepeatOne(),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: Icon(Icons.skip_previous, color: audioService.isAdPlaying ? Colors.white30 : Colors.white, size: 36),
                      onPressed: audioService.isAdPlaying ? null : () => audioService.skipToPrevious(),
                      padding: const EdgeInsets.all(12),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 74,
                      height: 74,
                      decoration: const BoxDecoration(
                        color: Color(0xFFEB1C24),
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: Icon(
                          audioService.isPlaying ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                          size: 38,
                        ),
                        onPressed: () => audioService.togglePlayPause(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: Icon(Icons.skip_next, color: audioService.isAdPlaying ? Colors.white30 : Colors.white, size: 36),
                      onPressed: audioService.isAdPlaying ? null : () => audioService.skipToNext(),
                      padding: const EdgeInsets.all(12),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: const Icon(Icons.queue_music, color: Colors.white, size: 28),
                      onPressed: () {
                        showModalBottomSheet(
                          context: context,
                          backgroundColor: Colors.transparent,
                          isScrollControlled: true,
                          useRootNavigator: true,
                          sheetAnimationStyle: _smoothSheetAnimation,
                          builder: (_) => const QueueScreen(),
                        );
                      },
                      padding: const EdgeInsets.all(12),
                    ),
                  ],
                ),

                const SizedBox(height: 40),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _buildAlbumArtSection(AudioModel song, AudioService audioService) {
    return Column(
      key: const ValueKey('album_art'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Center(
          child: Container(
            width: 300,
            height: 300,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.3),
                  spreadRadius: 2,
                  blurRadius: 10,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(16),
              child: audioService.isAdPlaying && audioService.currentAd != null
                  ? (audioService.currentAd!.adType == 'video' && audioService.adVideoController != null
                      ? (audioService.adVideoController!.value.isInitialized
                          ? AspectRatio(
                              aspectRatio: audioService.adVideoController!.value.aspectRatio > 0 ? audioService.adVideoController!.value.aspectRatio : 16 / 9,
                              child: Stack(
                                children: [
                                  Positioned.fill(child: VideoPlayer(audioService.adVideoController!)),
                                  if (audioService.adVideoController!.value.isBuffering)
                                    const Center(child: CircularProgressIndicator(color: Colors.white)),
                                ],
                              ),
                            )
                          : const Center(child: CircularProgressIndicator(color: Colors.white)))
                      : (audioService.currentAd!.imageUrl.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: audioService.currentAd!.imageUrl,
                              fit: BoxFit.cover,
                              errorWidget: (context, url, error) => _buildPlaceholder(),
                            )
                          : _buildPlaceholder()))
                  : (song.imageUrl != null && song.imageUrl!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: song.imageUrl!,
                          fit: BoxFit.cover,
                          errorWidget: (context, url, error) => _buildPlaceholder(),
                        )
                      : _buildPlaceholder()),
            ),
          ),
        ),
      ],
    );
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, "0");
    return "${twoDigits(d.inMinutes.remainder(60))}:${twoDigits(d.inSeconds.remainder(60))}";
  }

  Widget _buildPlaceholder() {
    return Container(
      color: Colors.grey.shade800,
      child: const Center(
        child: Icon(Icons.music_note, size: 100, color: Colors.white24),
      ),
    );
  }
}

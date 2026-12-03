import 'dart:ui';
import 'package:video_player/video_player.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'color_utils.dart';
import 'models/audio_model.dart';
import 'services/audio_service.dart';
import 'services/listen_together_service.dart';
import 'services/monetization_service.dart';
import 'widgets/collab_invite_sheet.dart';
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
  double? _draggingSliderVal;
  int _seekCommitId = 0;
  String? _lastSongIdForScrub;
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
        animation: Listenable.merge([
          AudioService(),
          MonetizationService(),
          ListenTogetherService(),
        ]),
        builder: (context, child) {
          final audioService = AudioService();
          final monetization = MonetizationService();
          final lt = ListenTogetherService();
          final bool inLiveSession = lt.isInSession && !audioService.isAdPlaying;
          final bool controlsDisabled = audioService.isAdPlaying ||
              monetization.isTransportRestricted ||
              (inLiveSession && !lt.canControlPlayback);
          final song = audioService.currentSong ?? widget.currentSong;
          _syncSongPaletteIfNeeded(song);
          if (_lastSongIdForScrub != song.songId) {
            _lastSongIdForScrub = song.songId;
            _draggingSliderVal = null;
          }

          final duration = audioService.duration;
          final position = audioService.position;
          final Duration effectivePosition =
              (_draggingSliderVal != null && duration.inMilliseconds > 0)
                  ? Duration(
                      milliseconds:
                          (_draggingSliderVal!.clamp(0.0, 1.0) *
                                  duration.inMilliseconds)
                              .round(),
                    )
                  : position;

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
                // 1. Top Bar: Close + Live Session Pill + Lyrics Toggle
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 28),
                      padding: EdgeInsets.zero,
                      onPressed: () => Navigator.pop(context),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (inLiveSession) ...[
                          GestureDetector(
                            onTap: () => _showLiveSessionSheet(context),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1DB954).withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: const Color(0xFF1DB954).withValues(alpha: 0.7),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFF1DB954),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    'LIVE • ${lt.activeSession?['listeningCount'] ?? 1}',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.6,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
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
                              position: effectivePosition,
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
                        trackHeight: 3.5,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.0),
                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 20.0),
                        activeTrackColor: const Color(0xFFEB1C24),
                        inactiveTrackColor: const Color(0xFF1E1E1E),
                        secondaryActiveTrackColor: audioService.isClipModeActive
                            ? Colors.green
                            : Colors.grey.shade600,
                        thumbColor: const Color(0xFFEB1C24),
                        overlayColor: const Color(0xFFEB1C24).withValues(alpha: 0.2),
                      ),
                      child: Slider(
                        value: (_draggingSliderVal ?? sliderVal).clamp(0.0, 1.0),
                        secondaryTrackValue: secondaryVal,
                        onChangeStart: (value) {
                          if (audioService.isAdPlaying) return;
                          if (inLiveSession && !lt.canControlPlayback) return;
                          _seekCommitId++;
                          setState(() => _draggingSliderVal = value);
                        },
                        onChanged: (value) {
                          if (audioService.isAdPlaying) return;
                          if (inLiveSession && !lt.canControlPlayback) return;
                          setState(() => _draggingSliderVal = value);
                        },
                        onChangeEnd: (value) async {
                          if (audioService.isAdPlaying) return;
                          if (inLiveSession && !lt.canControlPlayback) {
                            if (mounted) setState(() => _draggingSliderVal = null);
                            return;
                          }
                          final int commitId = ++_seekCommitId;
                          setState(() => _draggingSliderVal = value);
                          final newPosition = Duration(
                            milliseconds: (value.clamp(0.0, 1.0) * duration.inMilliseconds).round(),
                          );
                          await audioService.seek(newPosition);
                          if (inLiveSession) {
                            lt.sendSeek(newPosition);
                          }
                          if (mounted && _seekCommitId == commitId) {
                            setState(() => _draggingSliderVal = null);
                          }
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
                      Text(_formatDuration(effectivePosition),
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
                        audioService.isRepeatOne && !controlsDisabled ? Icons.repeat_one : Icons.repeat,
                        color: controlsDisabled
                            ? Colors.white24
                            : (audioService.isRepeatOne ? const Color(0xFFEB1C24) : Colors.white),
                        size: 28,
                      ),
                      onPressed: controlsDisabled ? null : () => audioService.toggleRepeatOne(),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: Icon(Icons.skip_previous, color: controlsDisabled ? Colors.white24 : Colors.white, size: 36),
                      onPressed: controlsDisabled
                          ? null
                          : () {
                              if (inLiveSession) {
                                lt.sendPrevious();
                              } else {
                                audioService.skipToPrevious();
                              }
                            },
                      padding: const EdgeInsets.all(12),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 74,
                      height: 74,
                      decoration: BoxDecoration(
                        color: (inLiveSession && !lt.canControlPlayback)
                            ? Colors.white24
                            : const Color(0xFFEB1C24),
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: Icon(
                          audioService.isPlaying ? Icons.pause : Icons.play_arrow,
                          color: Colors.white,
                          size: 38,
                        ),
                        onPressed: () {
                          if (inLiveSession) {
                            lt.sendTogglePlayPause();
                          } else {
                            audioService.togglePlayPause();
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton(
                      icon: Icon(Icons.skip_next, color: controlsDisabled ? Colors.white24 : Colors.white, size: 36),
                      onPressed: controlsDisabled
                          ? null
                          : () {
                              if (inLiveSession) {
                                lt.sendNext();
                              } else {
                                audioService.skipToNext();
                              }
                            },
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

  void _showLiveSessionSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      sheetAnimationStyle: _smoothSheetAnimation,
      builder: (sheetCtx) {
        return AnimatedBuilder(
          animation: ListenTogetherService(),
          builder: (sheetCtx, _) {
            final lt = ListenTogetherService();
            final session = lt.activeSession ?? const {};
            final members = session['members'] is List
                ? List<Map<String, dynamic>>.from(
                    (session['members'] as List).map((e) => Map<String, dynamic>.from(e as Map)),
                  )
                : <Map<String, dynamic>>[];
            final pName = session['playlistName']?.toString() ?? 'Listen Together';
            final sCode = session['sessionCode']?.toString() ?? '';
            final pid = session['playlistId']?.toString() ?? '';
            final invCode = session['inviteCode']?.toString() ?? '';

            return Container(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
              decoration: const BoxDecoration(
                color: Color(0xFF1A1A1E),
                borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: const BoxDecoration(
                            color: Color(0xFF1DB954),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 17,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (sCode.isNotEmpty)
                                Text(
                                  'Session Code: $sCode • Synced (${lt.lastRttMs}ms)',
                                  style: const TextStyle(color: Colors.white54, fontSize: 12),
                                ),
                            ],
                          ),
                        ),
                        if (pid.isNotEmpty)
                          OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              showModalBottomSheet(
                                context: context,
                                backgroundColor: Colors.transparent,
                                isScrollControlled: true,
                                useRootNavigator: true,
                                builder: (_) => CollabInviteSheet(
                                  playlistId: pid,
                                  playlistName: pName,
                                  inviteCode: invCode,
                                  sessionCode: sCode.isNotEmpty ? sCode : null,
                                ),
                              );
                            },
                            icon: const Icon(Icons.person_add_alt_1, color: Colors.white, size: 16),
                            label: const Text('Invite', style: TextStyle(color: Colors.white, fontSize: 12)),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Colors.white30),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                            ),
                          ),
                      ],
                    ),
                    if (lt.isHost) ...[
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          const Text(
                            'Playback Control:',
                            style: TextStyle(color: Colors.white70, fontSize: 13),
                          ),
                          const SizedBox(width: 10),
                          ChoiceChip(
                            label: const Text('Everyone'),
                            selected: lt.controlMode == 'everyone',
                            selectedColor: const Color(0xFFEB1C24),
                            labelStyle: TextStyle(
                              color: lt.controlMode == 'everyone' ? Colors.white : Colors.white70,
                              fontSize: 12,
                            ),
                            onSelected: (_) => lt.switchControlMode('everyone'),
                          ),
                          const SizedBox(width: 8),
                          ChoiceChip(
                            label: const Text('Host Only'),
                            selected: lt.controlMode == 'host_only',
                            selectedColor: const Color(0xFFEB1C24),
                            labelStyle: TextStyle(
                              color: lt.controlMode == 'host_only' ? Colors.white : Colors.white70,
                              fontSize: 12,
                            ),
                            onSelected: (_) => lt.switchControlMode('host_only'),
                          ),
                        ],
                      ),
                    ],
                    if (members.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Listening Together (${members.length})',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: members.map((m) {
                          final uName = m['userName']?.toString() ?? 'Member';
                          final isMemberHost = m['userId'] == session['hostUserId'];
                          final isOnline = m['isListening'] == true || m['isConnected'] == true;
                          return GestureDetector(
                            onTap: lt.isHost && !isMemberHost && m['userId'] is int
                                ? () => lt.transferHost(m['userId'] as int)
                                : null,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: const Color(0xFF28282E),
                                borderRadius: BorderRadius.circular(18),
                                border: Border.all(
                                  color: isOnline
                                      ? const Color(0xFF1DB954).withValues(alpha: 0.7)
                                      : Colors.white12,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  CircleAvatar(
                                    radius: 10,
                                    backgroundColor: const Color(0xFFEB1C24),
                                    child: Text(
                                      uName.isNotEmpty ? uName[0].toUpperCase() : 'U',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  if (isMemberHost)
                                    const Padding(
                                      padding: EdgeInsets.only(right: 4),
                                      child: Icon(Icons.star_rounded, color: Colors.amber, size: 14),
                                    ),
                                  Text(
                                    uName,
                                    style: const TextStyle(color: Colors.white, fontSize: 12),
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ],
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () async {
                              await lt.leaveCurrentSession();
                              if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                            },
                            icon: const Icon(Icons.logout, color: Colors.white70, size: 18),
                            label: const Text('Leave Session', style: TextStyle(color: Colors.white)),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Colors.white24),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                          ),
                        ),
                        if (lt.isHost) ...[
                          const SizedBox(width: 10),
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () async {
                                await lt.endCurrentSession();
                                if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                              },
                              icon: const Icon(Icons.stop_circle_outlined, color: Colors.white, size: 18),
                              label: const Text('End for All', style: TextStyle(color: Colors.white)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFEB1C24),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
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

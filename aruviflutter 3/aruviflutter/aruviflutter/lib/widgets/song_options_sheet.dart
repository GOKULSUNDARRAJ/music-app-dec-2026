import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import '../models/audio_model.dart';
import '../services/audio_service.dart';
import '../services/download_service.dart';
import '../services/database_service.dart';
import '../services/deep_link_service.dart';
import '../services/monetization_service.dart';
import '../main_activity.dart';
import '../queue_screen.dart';
import '../aruvi_code_generator_sheet.dart';
import 'add_to_playlist_sheet.dart';
import 'reels_like_heart.dart';

class SongOptionsSheet extends StatefulWidget {
  final AudioModel song;

  const SongOptionsSheet({super.key, required this.song});

  @override
  State<SongOptionsSheet> createState() => _SongOptionsSheetState();
}

class _SongOptionsSheetState extends State<SongOptionsSheet> {
  bool _isLiked = false;
  int _likeBounceVersion = 0;
  bool _isDownloaded = false;
  bool _isDownloading = false;

  @override
  void initState() {
    super.initState();
    _isDownloaded = DownloadService().isSongDownloaded(widget.song.songId);
    _checkStatus();
  }

  Future<void> _checkStatus() async {
    if (widget.song.songId != null) {
      final isLiked = await DatabaseService().isSongLiked(widget.song.songId!);
      final isDownloaded = await DatabaseService().isDownloaded(widget.song.songId!);
      if (isDownloaded) {
        DownloadService().downloadedSongIds.add(widget.song.songId!);
      } else {
        DownloadService().downloadedSongIds.remove(widget.song.songId!);
      }
      if (mounted) {
        setState(() {
          _isLiked = isLiked;
          _isDownloaded = isDownloaded;
        });
      }
    }
  }

  Future<void> _toggleLike() async {
    if (widget.song.songId == null) return;
    final bool nextLiked = !_isLiked;
    setState(() {
      _isLiked = nextLiked;
      _likeBounceVersion++;
    });

    if (nextLiked && mounted) {
      ReelsFloatingHeartBurst.show(context);
    }

    if (nextLiked) {
      await DatabaseService().likeSong(widget.song);
    } else {
      await DatabaseService().unlikeSong(widget.song.songId!);
    }
  }

  void _showAddToPlaylist(BuildContext context) {
    final navContext = Navigator.of(context, rootNavigator: true).context;
    Navigator.pop(context); // Close this sheet
    showModalBottomSheet(
      context: navContext,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (context) => AddToPlaylistSheet(song: widget.song),
    );
  }

  Widget _buildOptionTile(dynamic icon, String title, VoidCallback onTap, {Color iconColor = Colors.white, Widget? trailing}) {
    Widget leadingWidget;
    if (icon is IconData) {
      leadingWidget = SizedBox(
        width: 28,
        height: 28,
        child: Center(child: Icon(icon, color: iconColor, size: 28)),
      );
    } else if (icon is Widget) {
      leadingWidget = SizedBox(
        width: 28,
        height: 28,
        child: Center(child: icon),
      );
    } else {
      leadingWidget = const SizedBox(width: 28, height: 28);
    }

    return ListTile(
      leading: leadingWidget,
      title: Text(
        title,
        style: const TextStyle(color: Colors.white, fontSize: 16),
      ),
      trailing: trailing,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFF1E1E1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 90),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
          // Header
          Padding(
            padding: const EdgeInsets.only(top: 24, left: 20, right: 20, bottom: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.song.audioName ?? 'Unknown Song',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                if (widget.song.displaySubtitle != 'Unknown Artist') ...[
                  const SizedBox(height: 6),
                  Text(
                    widget.song.displaySubtitle,
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 14,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ],
            ),
          ),
          
          const Divider(color: Colors.white24, height: 1),
          
          // Options List
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              children: [
                _buildOptionTile(
                  ReelsLikeHeartBounceIcon(
                    isLiked: _isLiked,
                    bounceVersion: _likeBounceVersion,
                    size: 28,
                    unlikedColor: Colors.white,
                  ),
                  _isLiked ? 'Liked' : 'Like',
                  () async {
                    await _toggleLike();
                    await Future.delayed(const Duration(milliseconds: 280));
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  },
                ),
                AnimatedBuilder(
                  animation: AudioService(),
                  builder: (context, child) {
                    final isCurrentSong = AudioService().currentSong?.songId == widget.song.songId;
                    final isPlaying = isCurrentSong && AudioService().isPlaying;
                    
                    return _buildOptionTile(
                      isPlaying ? Icons.pause : Icons.play_arrow,
                      isPlaying ? 'Pause' : 'Play',
                      () {
                        Navigator.pop(context);
                        if (isCurrentSong) {
                          AudioService().togglePlayPause();
                        } else {
                          AudioService().playSongs([widget.song], initialIndex: 0, playlistName: widget.song.categoryName ?? 'Song');
                        }
                      },
                    );
                  },
                ),
                _buildOptionTile(Icons.playlist_add, 'Add to Playlist', () => _showAddToPlaylist(context)),
                _buildOptionTile(Icons.queue_music, 'Add to Queue', () {
                  AudioService().addToQueue(widget.song);
                  ScaffoldMessenger.of(context).clearSnackBars();
                  Navigator.pop(context);
                  MainActivity.triggerQueueAddedBanner();
                }),
                _buildOptionTile(Icons.queue_play_next, 'Go to Queue', () {
                  final navContext = Navigator.of(context, rootNavigator: true).context;
                  Navigator.pop(context);
                  showModalBottomSheet(
                    context: navContext,
                    backgroundColor: Colors.transparent,
                    isScrollControlled: true,
                    useRootNavigator: true,
                    builder: (context) => const QueueScreen(),
                  );
                }),
                AnimatedBuilder(
                  animation: DownloadService(),
                  builder: (context, _) {
                    final String sId = widget.song.songId ?? '';
                    final bool activeSingle = _isDownloading || DownloadService().isSingleDownloading(sId);
                    final double singleProg = DownloadService().getSingleProgress(sId);
                    final int singlePct = (singleProg * 100).clamp(1, 100).toInt();
                    final bool isDownloaded = _isDownloaded || DownloadService().isSongDownloaded(sId);

                    return _buildOptionTile(
                      isDownloaded ? Icons.download_done : Icons.download_outlined,
                      activeSingle
                          ? 'Downloading $singlePct%...'
                          : (isDownloaded
                              ? 'Remove from download'
                              : (MonetizationService().canDownload ? 'Download' : 'Download (Premium)')),
                      () async {
                        if (activeSingle) return;

                        if (isDownloaded) {
                          setState(() {
                            _isDownloaded = false;
                          });
                          await DownloadService().removeSingleSong(widget.song);
                          if (context.mounted) {
                            final sm = ScaffoldMessenger.of(context);
                            sm.clearSnackBars();
                            sm.showSnackBar(
                              const SnackBar(
                                content: Text('Removed from downloads'),
                                backgroundColor: Colors.red,
                                duration: Duration(seconds: 2),
                              ),
                            );
                          }
                          if (mounted) {
                            _checkStatus();
                          }
                          return;
                        }

                        final monetization = MonetizationService();
                        final navContext = Navigator.of(context, rootNavigator: true).context;
                        if (!monetization.canDownload) {
                          Navigator.pop(context);
                          monetization.showRestrictionSheet(navContext, isForDownload: true);
                          return;
                        }

                        setState(() {
                          _isDownloading = true;
                        });

                        final ok = await DownloadService().downloadSingleSong(widget.song);
                        if (context.mounted && ok) {
                          final sm = ScaffoldMessenger.of(context);
                          sm.clearSnackBars();
                          sm.showSnackBar(
                            const SnackBar(
                              content: Text('Downloaded successfully'),
                              backgroundColor: Colors.green,
                              duration: Duration(seconds: 2),
                            ),
                          );
                        }

                        if (mounted) {
                          setState(() {
                            _isDownloading = false;
                            if (ok) _isDownloaded = true;
                          });
                          _checkStatus();
                        }
                      },
                      iconColor: isDownloaded ? const Color(0xFFEB1C24) : Colors.white,
                      trailing: activeSingle
                          ? SizedBox(
                              width: 32,
                              height: 32,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  CircularProgressIndicator(
                                    value: singleProg.clamp(0.03, 1.0),
                                    backgroundColor: Colors.white24,
                                    strokeWidth: 2.4,
                                    color: const Color(0xFFEB1C24),
                                  ),
                                  Text(
                                    '$singlePct%',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 8.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : null,
                    );
                  },
                ),
                _buildOptionTile(
                  const AruviWaveIcon(size: 26, color: Colors.white),
                  'Show Aruvi Code',
                  () {
                    final navContext = Navigator.of(context, rootNavigator: true).context;
                    Navigator.pop(context);
                    final rawId = widget.song.songId ?? widget.song.categoryId ?? '0';
                    final codeId = (rawId.startsWith('song_') || rawId.startsWith('cat_'))
                        ? rawId
                        : 'song_$rawId';
                    AruviCodeUtils.lastGeneratedId = codeId;
                    AruviCodeUtils.lastGeneratedSong = widget.song;
                    SharedPreferences.getInstance().then((prefs) {
                      prefs.setString('last_aruvi_code_id', codeId);
                      try {
                        prefs.setString('last_aruvi_song_json', json.encode(widget.song.toJson()));
                      } catch (_) {}
                    });
                    showModalBottomSheet(
                      context: navContext,
                      backgroundColor: Colors.transparent,
                      isScrollControlled: true,
                      useRootNavigator: true,
                      builder: (context) => AruviCodeGeneratorSheet(
                        categoryId: codeId,
                        title: widget.song.audioName ?? 'Unknown Song',
                        subtitle: widget.song.displaySubtitle,
                        imageUrl: widget.song.imageUrl,
                      ),
                    );
                  },
                ),
                _buildOptionTile(
                  Icons.share,
                  'Share Song',
                  () {
                    Navigator.pop(context);
                    final songLink = DeepLinkService.buildSongLink(widget.song);
                    final songTitle = widget.song.audioName ?? 'Song';
                    final artistText = widget.song.displaySubtitle.isNotEmpty && widget.song.displaySubtitle != 'Unknown Artist'
                        ? ' by ${widget.song.displaySubtitle}'
                        : '';
                    SharePlus.instance.share(
                      ShareParams(
                        text: 'Listen to "$songTitle"$artistText on Aruvi:\n$songLink',
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          
          const SizedBox(height: 10),
        ],
      ),
      ),
    );
  }
}

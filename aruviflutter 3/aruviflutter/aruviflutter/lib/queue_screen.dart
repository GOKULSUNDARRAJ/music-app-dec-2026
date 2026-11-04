import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'services/audio_service.dart';
import 'models/audio_model.dart';
import 'widgets/song_options_sheet.dart';

class QueueScreen extends StatelessWidget {
  const QueueScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF1E1E1E),
          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
        ),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Handle bar
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 12, bottom: 8),
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 8),
              child: Text(
                'Queue',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
            const Divider(color: Colors.white24, height: 1),
            Expanded(
              child: AnimatedBuilder(
                animation: AudioService(),
                builder: (context, child) {
                  final audioService = AudioService();
                  final currentSong = audioService.currentSong;
                  final queue = audioService.queue;
                  final upcoming = audioService.upcomingPlaylist;
                  final playlistName = audioService.currentPlaylistName ?? 'Playlist';

                  return CustomScrollView(
                    slivers: [
                      if (currentSong != null)
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                          sliver: SliverToBoxAdapter(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Now Playing',
                                  style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                                ),
                                const SizedBox(height: 16),
                                _buildSongTile(context, currentSong, isPlaying: true),
                                const SizedBox(height: 16),
                              ],
                            ),
                          ),
                        ),
                      if (queue.isNotEmpty) ...[
                        const SliverPadding(
                          padding: EdgeInsets.fromLTRB(16, 16, 16, 16),
                          sliver: SliverToBoxAdapter(
                            child: Text(
                              'Next in queue',
                              style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) => _buildSongTile(
                                context,
                                queue[index],
                                index: index,
                                isQueueItem: true,
                              ),
                              childCount: queue.length,
                            ),
                          ),
                        ),
                      ],
                      if (upcoming.isNotEmpty) ...[
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                          sliver: SliverToBoxAdapter(
                            child: Text(
                              'Next from: $playlistName',
                              style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) => _buildSongTile(
                                context,
                                upcoming[index],
                                index: index,
                              ),
                              childCount: upcoming.length,
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSongTile(BuildContext context, AudioModel song, {int index = 0, bool isPlaying = false, bool isQueueItem = false}) {
    Widget tile = Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: song.imageUrl != null && song.imageUrl!.isNotEmpty
                ? CachedNetworkImage(
                    imageUrl: song.imageUrl!,
                    width: 50,
                    height: 50,
                    fit: BoxFit.cover,
                    errorWidget: (context, url, error) => _buildPlaceholder(),
                  )
                : _buildPlaceholder(),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  song.audioName ?? 'Unknown Title',
                  style: TextStyle(
                    color: isPlaying ? const Color(0xFF1DB954) : Colors.white,
                    fontSize: 16,
                    fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 4),
                Text(
                  song.displaySubtitle,
                  style: const TextStyle(color: Colors.white54, fontSize: 14),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.more_vert, color: Colors.white54),
            onPressed: () {
              showModalBottomSheet(
                context: context,
                backgroundColor: Colors.transparent,
                isScrollControlled: true,
                useRootNavigator: true,
                sheetAnimationStyle: AnimationStyle(
                  duration: const Duration(milliseconds: 260),
                  reverseDuration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  reverseCurve: Curves.easeInCubic,
                ),
                builder: (context) => SongOptionsSheet(song: song),
              );
            },
          ),
        ],
      ),
    );

    if (isPlaying) return tile;

    return Dismissible(
      key: Key('swipe_queue_screen_${isQueueItem ? 'q' : 'u'}_${index}_${song.songId ?? song.hashCode}'),
      direction: isQueueItem ? DismissDirection.horizontal : DismissDirection.startToEnd,
      dismissThresholds: const {
        DismissDirection.startToEnd: 0.25,
        DismissDirection.endToStart: 0.25,
      },
      background: Container(
        color: const Color(0xFF1DB954),
        alignment: Alignment.centerLeft,
        padding: const EdgeInsets.only(left: 20.0),
        child: const Icon(Icons.playlist_add, color: Colors.white, size: 30),
      ),
      secondaryBackground: isQueueItem
          ? Container(
              color: Colors.red,
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 20.0),
              child: const Icon(Icons.remove_circle_outline, color: Colors.white, size: 30),
            )
          : const SizedBox(),
      confirmDismiss: (direction) async {
        if (direction == DismissDirection.startToEnd) {
          AudioService().addToQueue(song);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Added to Queue', style: TextStyle(color: Colors.black)),
              duration: Duration(seconds: 3),
              backgroundColor: Colors.white,
              behavior: SnackBarBehavior.floating,
              margin: EdgeInsets.only(bottom: 75.0, left: 16.0, right: 16.0),
            ),
          );
        } else if (direction == DismissDirection.endToStart && isQueueItem) {
          AudioService().removeFromQueue(song);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Removed from Queue', style: TextStyle(color: Colors.black)),
              duration: Duration(seconds: 2),
              backgroundColor: Colors.white,
              behavior: SnackBarBehavior.floating,
              margin: EdgeInsets.only(bottom: 75.0, left: 16.0, right: 16.0),
            ),
          );
        }
        return false;
      },
      child: tile,
    );
  }

  Widget _buildPlaceholder() {
    return Container(
      width: 50,
      height: 50,
      color: Colors.white12,
      child: const Icon(Icons.music_note, color: Colors.white54),
    );
  }
}

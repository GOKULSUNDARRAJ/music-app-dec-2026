import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'models/artist_category.dart';
import 'services/audio_service.dart';
import 'services/expression_classifier.dart';
import 'services/vibe_recommendation_service.dart';
import 'playlist_screen.dart';
import 'scan_vibe_camera_screen.dart';
import 'widgets/safe_network_image.dart';

/// Displays the detected vibe and personalized playlists within the tab navigator,
/// ensuring both the BottomNavigationBar and MiniPlayer remain visible and interactive.
class VibeResultScreen extends StatefulWidget {
  final VibeCategory vibe;
  final List<ArtistCategory>? initialPlaylists;

  const VibeResultScreen({
    super.key,
    required this.vibe,
    this.initialPlaylists,
  });

  @override
  State<VibeResultScreen> createState() => _VibeResultScreenState();
}

class _VibeResultScreenState extends State<VibeResultScreen> {
  late VibeCategory _currentVibe;
  bool _isLoading = true;
  List<ArtistCategory> _recommendedPlaylists = [];

  @override
  void initState() {
    super.initState();
    _currentVibe = widget.vibe;
    if (widget.initialPlaylists != null && widget.initialPlaylists!.isNotEmpty) {
      _recommendedPlaylists = widget.initialPlaylists!;
      _isLoading = false;
    } else {
      _fetchPlaylists(_currentVibe);
    }
  }

  Future<void> _fetchPlaylists(VibeCategory vibe) async {
    setState(() => _isLoading = true);
    try {
      final playlists = await VibeRecommendationService.getRecommendations(vibe: vibe);
      if (mounted) {
        setState(() {
          _recommendedPlaylists = playlists;
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('❌ [VibeResult] Failed to fetch playlists: $e');
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _scanAgain() async {
    HapticFeedback.lightImpact();
    final newVibe = await Navigator.of(context, rootNavigator: true).push<VibeCategory>(
      PageRouteBuilder(
        fullscreenDialog: true,
        pageBuilder: (context, animation, secondaryAnimation) => const ScanVibeCameraScreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(opacity: animation, child: child);
        },
      ),
    );

    if (newVibe != null && mounted) {
      setState(() {
        _currentVibe = newVibe;
      });
      _fetchPlaylists(newVibe);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0C),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: AudioService(),
          builder: (context, child) {
            final bool hasMiniPlayer = AudioService().currentSong != null;
            // Provide bottom clearance for floating MiniPlayer above the BottomNavigationBar
            final double bottomPadding = hasMiniPlayer ? 88.0 : 16.0;

            return Padding(
              padding: EdgeInsets.only(left: 20.0, right: 20.0, bottom: bottomPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top Row: (X) Close Button
                  Align(
                    alignment: Alignment.centerLeft,
                    child: IconButton(
                      icon: const Icon(Icons.close, color: Colors.white, size: 26),
                      onPressed: () => Navigator.of(context).pop(),
                      tooltip: 'Close',
                    ),
                  ),

                  const SizedBox(height: 6),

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
                            child: Text(_currentVibe.emoji, style: const TextStyle(fontSize: 38)),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _currentVibe.detectedTitle,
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

                  const SizedBox(height: 16),

                  // Recommended Playlists List
                  Expanded(
                    child: _isLoading
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(color: Color(0xFFA855F7)),
                                SizedBox(height: 16),
                                Text(
                                  'Personalizing your vibe playlists...',
                                  style: TextStyle(color: Colors.white70, fontSize: 13),
                                ),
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
                                physics: const AlwaysScrollableScrollPhysics(
                                  parent: BouncingScrollPhysics(),
                                ),
                                itemCount: _recommendedPlaylists.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 12),
                                itemBuilder: (context, index) {
                                  final p = _recommendedPlaylists[index];
                                  return _buildPlaylistTile(p, isTopPick: index == 0);
                                },
                              ),
                  ),

                  const SizedBox(height: 12),

                  // Action Buttons: Play Recommended | Shuffle | Scan Again
                  _buildActionButtons(),
                ],
              ),
            );
          },
        ),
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

  Widget _buildActionButtons() {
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

import 'dart:async';
import 'package:flutter/material.dart';

import '../color_utils.dart';
import '../models/audio_model.dart';
import '../services/audio_service.dart';
import '../services/database_service.dart';
import 'safe_network_image.dart';

/// 3D Stacked Deck Carousel Widget for Recently Uploaded Songs,
/// matching the IPTV mobile app's SlidingContentCarousel animation and card UI.
class RecentlyUploadedCarousel extends StatefulWidget {
  final String? sectionTitle;
  final List<AudioModel> songs;
  final VoidCallback? onSeeAll;
  final Function(AudioModel song)? onSongPlayed;
  final bool autoSlide;
  final Duration autoSlideInterval;

  const RecentlyUploadedCarousel({
    super.key,
    this.sectionTitle = 'Recently Uploaded Songs',
    required this.songs,
    this.onSeeAll,
    this.onSongPlayed,
    this.autoSlide = true,
    this.autoSlideInterval = const Duration(seconds: 4),
  });

  @override
  State<RecentlyUploadedCarousel> createState() => _RecentlyUploadedCarouselState();
}

class _RecentlyUploadedCarouselState extends State<RecentlyUploadedCarousel>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _animController;
  Timer? _autoSlideTimer;

  int _currentIndex = 0;
  double _dragOffset = 0.0;
  bool _isUserDragging = false;
  bool _isScreenVisible = true;
  int _animDirection = 1; // 1 for next (swipe left), -1 for prev (swipe right)

  final Set<String> _likedSongIds = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadLikedSongs();

    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 480),
    );
    _animController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        if (!mounted || widget.songs.isEmpty) return;
        setState(() {
          if (_animDirection == 1) {
            _currentIndex = (_currentIndex + 1) % widget.songs.length;
          } else {
            _currentIndex = (_currentIndex - 1 + widget.songs.length) % widget.songs.length;
          }
          _dragOffset = 0.0;
          _animController.reset();
        });
      }
    });

    if (widget.autoSlide && widget.songs.length > 1) {
      _startAutoSlide();
    }
  }

  Future<void> _loadLikedSongs() async {
    try {
      final liked = await DatabaseService().getLikedSongs();
      if (!mounted) return;
      setState(() {
        _likedSongIds
          ..clear()
          ..addAll(liked.map((s) => s.songId).whereType<String>());
      });
    } catch (_) {}
  }

  @override
  void didUpdateWidget(RecentlyUploadedCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.songs.length != widget.songs.length) {
      if (widget.songs.isNotEmpty && _currentIndex >= widget.songs.length) {
        _currentIndex = 0;
      }
      if (widget.autoSlide && widget.songs.length > 1) {
        _startAutoSlide();
      } else {
        _stopAutoSlide();
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _isScreenVisible = true;
      if (widget.autoSlide && widget.songs.length > 1) {
        _startAutoSlide();
      }
    } else {
      _isScreenVisible = false;
      _stopAutoSlide();
    }
  }

  void _startAutoSlide() {
    _stopAutoSlide();
    if (!widget.autoSlide || widget.songs.length <= 1) return;

    _autoSlideTimer = Timer.periodic(widget.autoSlideInterval, (timer) {
      if (!mounted || _isUserDragging || !_isScreenVisible || _animController.isAnimating) {
        return;
      }
      _animateToNext();
    });
  }

  void _stopAutoSlide() {
    _autoSlideTimer?.cancel();
    _autoSlideTimer = null;
  }

  void _animateToNext() {
    if (_animController.isAnimating || widget.songs.length <= 1) return;
    _animDirection = 1;
    _animController.forward(from: 0.0);
  }

  Future<void> _playOrToggleSong(AudioModel song) async {
    PaletteCache.warmUp(song.imageUrl);
    final audioService = AudioService();
    final isCurrentSong = audioService.currentSong != null &&
        ((song.songId != null && audioService.currentSong?.songId == song.songId) ||
            audioService.currentSong?.audioName == song.audioName);

    if (isCurrentSong) {
      audioService.togglePlayPause();
      return;
    }

    final index = widget.songs.indexWhere(
      (s) => (s.songId != null && s.songId == song.songId) || s.audioName == song.audioName,
    );
    await audioService.playSongs(
      widget.songs,
      initialIndex: index >= 0 ? index : 0,
      playlistName: widget.sectionTitle ?? 'Recently Uploaded Songs',
    );
    widget.onSongPlayed?.call(song);
  }

  Future<void> _toggleBookmark(AudioModel song) async {
    final songId = song.songId;
    if (songId == null || songId.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    final isCurrentlyLiked = _likedSongIds.contains(songId);

    setState(() {
      if (isCurrentlyLiked) {
        _likedSongIds.remove(songId);
      } else {
        _likedSongIds.add(songId);
      }
    });

    if (isCurrentlyLiked) {
      await DatabaseService().unlikeSong(songId);
    } else {
      await DatabaseService().likeSong(song);
    }

    if (!mounted) return;
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          !isCurrentlyLiked
              ? 'Added "${song.audioName ?? 'Song'}" to Liked Songs'
              : 'Removed from Liked Songs',
          style: const TextStyle(color: Colors.white),
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1E222D),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _stopAutoSlide();
    _animController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.songs.isEmpty) return const SizedBox.shrink();

    final hasHeader = widget.sectionTitle != null && widget.sectionTitle!.trim().isNotEmpty;

    return Padding(
      padding: const EdgeInsets.only(bottom: 25, top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasHeader) ...[
            _buildHeader(context),
            const SizedBox(height: 12),
          ],
          _buildContent(context),
        ],
      ),
    );
  }

  Widget _buildHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              widget.sectionTitle!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (widget.onSeeAll != null)
            GestureDetector(
              onTap: widget.onSeeAll,
              child: const Row(
                children: [
                  Text(
                    'See All',
                    style: TextStyle(
                      color: Color(0xFFEB1C24),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Icon(
                    Icons.chevron_right,
                    color: Color(0xFFEB1C24),
                    size: 16,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;

    // Card height matching IPTV reference video & screenshot (~45% of screen height, 375-415dp)
    final carouselHeight = (screenHeight * 0.45).clamp(375.0, 415.0);

    // Stacked deck geometry matching IPTV SlidingContentCarousel:
    // Left margin = 15dp, Card + 1 peeks by 22dp on the right, Card + 2 peeks by 36dp
    const leftMargin = 15.0;
    const double peek1 = 22.0;
    const double peek2 = 36.0;
    final double cardWidth = (screenWidth - leftMargin - 52.0).clamp(270.0, 360.0);

    return SizedBox(
      height: carouselHeight,
      width: screenWidth,
      child: GestureDetector(
        onHorizontalDragStart: (_) {
          _isUserDragging = true;
          _stopAutoSlide();
        },
        onHorizontalDragUpdate: (details) {
          if (_animController.isAnimating) return;
          setState(() {
            _dragOffset += details.primaryDelta ?? 0.0;
          });
        },
        onHorizontalDragEnd: (details) {
          _isUserDragging = false;
          final velocity = details.primaryVelocity ?? 0.0;
          final dragFraction = _dragOffset / cardWidth;

          if (velocity < -300 || dragFraction < -0.22) {
            // Dragged left -> animate to NEXT
            _animDirection = 1;
            final currentProgress = (-dragFraction).clamp(0.0, 0.95);
            _animController.forward(from: currentProgress);
          } else if (velocity > 300 || dragFraction > 0.22) {
            // Dragged right -> animate to PREV
            _animDirection = -1;
            final currentProgress = dragFraction.clamp(0.0, 0.95);
            _animController.forward(from: currentProgress);
          } else {
            // Cancel drag -> snap back to 0
            final start = _dragOffset;
            final revertAnim = AnimationController(
              vsync: this,
              duration: const Duration(milliseconds: 200),
            );
            revertAnim.addListener(() {
              if (!mounted) return;
              setState(() {
                _dragOffset = start * (1.0 - revertAnim.value);
              });
            });
            revertAnim.forward().then((_) => revertAnim.dispose());
          }

          if (widget.autoSlide && widget.songs.length > 1) {
            _startAutoSlide();
          }
        },
        child: AnimatedBuilder(
          animation: _animController,
          builder: (context, _) {
            double t = 0.0;
            if (_animController.isAnimating) {
              t = Curves.fastOutSlowIn.transform(_animController.value);
            } else if (_dragOffset != 0.0) {
              t = (_dragOffset.abs() / cardWidth).clamp(0.0, 1.0);
              _animDirection = _dragOffset < 0 ? 1 : -1;
            }

            return _buildCardDeck(
              screenWidth: screenWidth,
              carouselHeight: carouselHeight,
              cardWidth: cardWidth,
              leftMargin: leftMargin,
              peek1: peek1,
              peek2: peek2,
              t: t,
              direction: _animDirection,
            );
          },
        ),
      ),
    );
  }

  Widget _buildCardDeck({
    required double screenWidth,
    required double carouselHeight,
    required double cardWidth,
    required double leftMargin,
    required double peek1,
    required double peek2,
    required double t,
    required int direction,
  }) {
    final count = widget.songs.length;
    if (count == 0) return const SizedBox.shrink();

    final activeItem = widget.songs[_currentIndex % count];
    final nextItem = widget.songs[(_currentIndex + 1) % count];
    final nextNextItem = widget.songs[(_currentIndex + 2) % count];
    final prevItem = widget.songs[(_currentIndex - 1 + count) % count];

    final layers = <Widget>[];

    if (direction == 1) {
      // SWIPING NEXT (Active card slides left, right stacked cards advance forward)

      // Layer 2 on right (Deepest card in stack)
      if (count >= 3) {
        final curOffset = peek2 - (peek2 - peek1) * t;
        final curScale = 0.88 + (0.94 - 0.88) * t;
        final curOpacity = (0.75 + 0.15 * t).clamp(0.0, 1.0);

        layers.add(
          Positioned(
            left: leftMargin + curOffset,
            top: 0,
            bottom: 0,
            width: cardWidth,
            child: Transform.scale(
              scale: curScale,
              alignment: Alignment.centerRight,
              child: Opacity(
                opacity: curOpacity,
                child: _buildCardContent(nextNextItem, carouselHeight, cardWidth),
              ),
            ),
          ),
        );
      }

      // Layer 1 on right (Card + 1 advancing to active)
      if (count >= 2) {
        final curOffset = peek1 * (1.0 - t);
        final curScale = 0.94 + (1.0 - 0.94) * t;
        final curOpacity = (0.90 + 0.10 * t).clamp(0.0, 1.0);

        layers.add(
          Positioned(
            left: leftMargin + curOffset,
            top: 0,
            bottom: 0,
            width: cardWidth,
            child: Transform.scale(
              scale: curScale,
              alignment: Alignment.centerRight,
              child: Opacity(
                opacity: curOpacity,
                child: InkWell(
                  onTap: () => _animateToNext(),
                  child: _buildCardContent(nextItem, carouselHeight, cardWidth),
                ),
              ),
            ),
          ),
        );
      }

      // Active Card (Sliding out to the left)
      final activeLeft = leftMargin - (cardWidth + 40) * t;
      final activeOpacity = (1.0 - t * 0.9).clamp(0.0, 1.0);
      final activeAngle = -0.03 * t;

      layers.add(
        Positioned(
          left: activeLeft,
          top: 0,
          bottom: 0,
          width: cardWidth,
          child: Transform.rotate(
            angle: activeAngle,
            alignment: Alignment.bottomRight,
            child: Opacity(
              opacity: activeOpacity,
              child: _buildCardContent(activeItem, carouselHeight, cardWidth, isInteractive: true),
            ),
          ),
        ),
      );
    } else {
      // SWIPING PREV (Card from left sliding back over the active card)

      // Layer 2 on right
      if (count >= 3) {
        layers.add(
          Positioned(
            left: leftMargin + peek2,
            top: 0,
            bottom: 0,
            width: cardWidth,
            child: Transform.scale(
              scale: 0.88,
              alignment: Alignment.centerRight,
              child: Opacity(
                opacity: 0.75,
                child: _buildCardContent(nextNextItem, carouselHeight, cardWidth),
              ),
            ),
          ),
        );
      }

      // Active Card (Moving back towards right stack)
      final curOffset = peek1 * t;
      final curScale = 1.0 - (1.0 - 0.94) * t;
      final curOpacity = (1.0 - t * 0.10).clamp(0.0, 1.0);

      layers.add(
        Positioned(
          left: leftMargin + curOffset,
          top: 0,
          bottom: 0,
          width: cardWidth,
          child: Transform.scale(
            scale: curScale,
            alignment: Alignment.centerRight,
            child: Opacity(
              opacity: curOpacity,
              child: _buildCardContent(activeItem, carouselHeight, cardWidth),
            ),
          ),
        ),
      );

      // Previous Card (Sliding in from the left over the deck)
      final prevLeft = leftMargin - (cardWidth + 40) * (1.0 - t);
      final prevOpacity = t.clamp(0.0, 1.0);

      layers.add(
        Positioned(
          left: prevLeft,
          top: 0,
          bottom: 0,
          width: cardWidth,
          child: Opacity(
            opacity: prevOpacity,
            child: _buildCardContent(prevItem, carouselHeight, cardWidth, isInteractive: true),
          ),
        ),
      );
    }

    return Stack(
      clipBehavior: Clip.none,
      children: layers,
    );
  }

  Widget _buildCardContent(
    AudioModel song,
    double height,
    double width, {
    bool isInteractive = false,
  }) {
    final imageUrl = song.imageUrl ?? '';
    final isLiked = song.songId != null && _likedSongIds.contains(song.songId);

    final movieOrCategory = (song.movieName != null &&
            song.movieName!.trim().isNotEmpty &&
            song.movieName!.trim().toLowerCase() != 'unknown')
        ? song.movieName!.trim()
        : (song.categoryName ?? 'Aruvi Music');

    final descriptionText = song.displaySubtitle != 'Unknown Artist'
        ? 'Featuring ${song.displaySubtitle} in full original studio quality.'
        : 'Experience this newly uploaded track in full original quality with progressive streaming.';

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF161922),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withOpacity(0.14),
          width: 1.0,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.6),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(19),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Poster Artwork
            if (imageUrl.isNotEmpty)
              SafeNetworkImage(
                url: imageUrl,
                fit: BoxFit.cover,
                placeholder: _buildFallbackImage(),
              )
            else
              _buildFallbackImage(),

            // 2. Cinematic Multi-Stop Gradient
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withOpacity(0.20),
                    Colors.transparent,
                    Colors.black.withOpacity(0.25),
                    Colors.black.withOpacity(0.72),
                    Colors.black.withOpacity(0.95),
                    Colors.black.withOpacity(0.99),
                  ],
                  stops: const [0.0, 0.30, 0.48, 0.68, 0.86, 1.0],
                ),
              ),
            ),

            // 3. Top-Left Badge (Hotstar/IMDb style pill)
            Positioned(
              top: 12,
              left: 12,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.72),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withOpacity(0.18), width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF5C518),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: const Text(
                        'NEW',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 9.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),
                    const Text(
                      'HD',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // 4. Top-Right Bookmark / Like Button
            Positioned(
              top: 12,
              right: 12,
              child: GestureDetector(
                onTap: isInteractive ? () => _toggleBookmark(song) : null,
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.65),
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white.withOpacity(0.2), width: 0.8),
                  ),
                  child: Icon(
                    isLiked ? Icons.bookmark_added_rounded : Icons.bookmark_add_outlined,
                    color: isLiked ? const Color(0xFF10B981) : Colors.white,
                    size: 19,
                  ),
                ),
              ),
            ),

            // 5. Tap Target & Bottom Overlay Content with Circular Play Button
            Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(19),
                onTap: isInteractive ? () => _playOrToggleSong(song) : null,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          // Left side text information
                          Expanded(
                            child: AnimatedBuilder(
                              animation: AudioService().songOrStateChanged,
                              builder: (context, _) {
                                final audioService = AudioService();
                                final isCurrentSong = audioService.currentSong != null &&
                                    ((song.songId != null &&
                                            audioService.currentSong?.songId == song.songId) ||
                                        audioService.currentSong?.audioName == song.audioName);

                                return Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // Title (Bold, prominent)
                                    Text(
                                      song.audioName ?? 'Unknown',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: isCurrentSong
                                            ? const Color(0xFFEB1C24)
                                            : Colors.white,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                        height: 1.15,
                                        letterSpacing: -0.3,
                                        shadows: const [
                                          Shadow(
                                            color: Colors.black,
                                            blurRadius: 8,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                    ),
                                    if (movieOrCategory.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        movieOrCategory,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white.withOpacity(0.92),
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 0.1,
                                          shadows: const [
                                            Shadow(
                                              color: Colors.black,
                                              blurRadius: 6,
                                              offset: Offset(0, 1),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                    const SizedBox(height: 3),
                                    Text(
                                      descriptionText,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: Colors.white.withOpacity(0.78),
                                        fontSize: 11.5,
                                        height: 1.25,
                                        shadows: const [
                                          Shadow(
                                            color: Colors.black,
                                            blurRadius: 6,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    // Metadata Row
                                    _buildMetadataRow(song),
                                    const SizedBox(height: 3),
                                    // Highlight note
                                    const Text(
                                      'Now Streaming in Ultra HD',
                                      style: TextStyle(
                                        color: Color(0xFFF5C518),
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w700,
                                        shadows: [
                                          Shadow(
                                            color: Colors.black,
                                            blurRadius: 6,
                                            offset: Offset(0, 1),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          // Circular Play/Pause Button
                          AnimatedBuilder(
                            animation: AudioService().songOrStateChanged,
                            builder: (context, _) {
                              final audioService = AudioService();
                              final isCurrentSong = audioService.currentSong != null &&
                                  ((song.songId != null &&
                                          audioService.currentSong?.songId == song.songId) ||
                                      audioService.currentSong?.audioName == song.audioName);
                              final isPlayingThis = isCurrentSong && audioService.isPlaying;

                              return GestureDetector(
                                onTap: isInteractive ? () => _playOrToggleSong(song) : null,
                                child: Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFE2E8F0),
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withOpacity(0.55),
                                        blurRadius: 14,
                                        offset: const Offset(0, 4),
                                      ),
                                    ],
                                  ),
                                  child: Center(
                                    child: Icon(
                                      isPlayingThis
                                          ? Icons.pause_rounded
                                          : Icons.play_arrow_rounded,
                                      color: Colors.black,
                                      size: 32,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetadataRow(AudioModel song) {
    final parts = <String>[];
    if (song.releaseYear != null &&
        song.releaseYear!.trim().isNotEmpty &&
        song.releaseYear!.trim().toLowerCase() != 'null') {
      parts.add(song.releaseYear!.trim());
    } else {
      parts.add('2025');
    }

    if (song.duration != null && song.duration!.trim().isNotEmpty) {
      parts.add(song.duration!.trim());
    }

    if (song.musicDirector != null &&
        song.musicDirector!.trim().isNotEmpty &&
        song.musicDirector!.trim().toLowerCase() != 'unknown') {
      parts.add(song.musicDirector!.trim());
    } else if (song.categoryName != null && song.categoryName!.trim().isNotEmpty) {
      parts.add(song.categoryName!.trim());
    }

    parts.add('Tamil');

    return Text(
      parts.join('  •  '),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: Colors.white.withOpacity(0.8),
        fontSize: 12,
        fontWeight: FontWeight.w500,
        shadows: const [
          Shadow(color: Colors.black, blurRadius: 6, offset: Offset(0, 1)),
        ],
      ),
    );
  }

  Widget _buildFallbackImage() {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF232734),
            Color(0xFF161922),
          ],
        ),
      ),
      child: Center(
        child: Icon(
          Icons.music_note_rounded,
          color: Colors.white.withOpacity(0.3),
          size: 56,
        ),
      ),
    );
  }
}

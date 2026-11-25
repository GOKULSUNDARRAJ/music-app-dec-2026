import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../color_utils.dart';
import '../models/home_response.dart';
import '../models/playlist_section.dart';
import '../models/artist_category.dart';
import '../playlist_screen.dart';
import '../section_see_all_screen.dart';
import '../services/audio_service.dart';
import '../services/database_service.dart';
import 'package:shimmer/shimmer.dart';

class DynamicTab extends StatefulWidget {
  final String endpoint;
  const DynamicTab({super.key, required this.endpoint});

  @override
  State<DynamicTab> createState() => _DynamicTabState();
}

class _DynamicTabState extends State<DynamicTab> {
  bool _isLoading = true;
  String? _errorMessage;
  List<PlaylistSection> _sections = [];

  @override
  void initState() {
    super.initState();
    _fetchData();
    PlaylistScreen.communityPlaylistsChanged.addListener(_onCommunityPlaylistsChanged);
  }

  @override
  void dispose() {
    PlaylistScreen.communityPlaylistsChanged.removeListener(_onCommunityPlaylistsChanged);
    super.dispose();
  }

  void _onCommunityPlaylistsChanged() {
    if (mounted) {
      _fetchData();
    }
  }

  Future<void> _fetchData() async {
    // Attempt to load from Database API cache first
    final dbService = DatabaseService();
    final cachedData = await dbService.getApiCache(widget.endpoint);
    if (cachedData != null) {
      try {
        final data = json.decode(cachedData);
        final homeResponse = HomeResponse.fromJson(data);
        if (mounted) {
          setState(() {
            _sections = homeResponse.sections;
            _isLoading = false;
          });
        }
      } catch (e) {
        debugPrint('Error parsing cached data: $e');
      }
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      final response = await http.get(
        Uri.parse(widget.endpoint),
        headers: {'Authorization': authHeader},
      );

      if (response.statusCode == 200) {
        await dbService.saveApiCache(widget.endpoint, response.body);
        final data = json.decode(response.body);
        final homeResponse = HomeResponse.fromJson(data);

        if (mounted) {
          setState(() {
            _sections = homeResponse.sections;
            _isLoading = false;
          });
        }
      } else {
        if (mounted) {
          setState(() {
            _errorMessage = 'Failed to load data: ${response.statusCode}';
            _isLoading = false;
          });
        }
      }
    } catch (e) {
      if (mounted) {
        if (_sections.isNotEmpty) {
          setState(() {
            _isLoading = false;
            _errorMessage = null;
          });
          return;
        }
        
        setState(() {
          if (e.toString().contains('SocketException')) {
            _errorMessage = 'You are currently offline.\nCheck your connection.';
          } else {
            _errorMessage = 'Network Error. Please try again later.';
          }
          _isLoading = false;
        });
      }
    }
  }

  Widget _buildImage(String? url, {bool isCircle = false, double borderRadius = 8}) {
    if (url == null || url.isEmpty) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFF2B2B2B),
          shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
          borderRadius: isCircle ? null : BorderRadius.circular(borderRadius),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF2B2B2B),
        shape: isCircle ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: isCircle ? null : BorderRadius.circular(borderRadius),
        image: DecorationImage(
          image: CachedNetworkImageProvider(url),
          fit: BoxFit.cover,
          onError: (exception, stackTrace) {
            debugPrint('home_devotional_tab: Failed to load image $url — $exception');
          },
        ),
      ),
    );
  }

  Widget _buildGridCardItem(ArtistCategory category) {
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: category.categoryName ?? 'Unknown',
              subtitle: category.songs.isNotEmpty ? '${category.songs.length} Songs' : 'Artist',
              imageUrl: category.categoryImage ?? '',
              categoryId: category.categoryId?.toString() ?? '',
              songs: category.songs,
            ),
          ),
        );
        _fetchData();
      },
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E1E),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 55,
              height: 55,
              child: ClipRRect(
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(6),
                  bottomLeft: Radius.circular(6),
                ),
                child: _buildImage(category.categoryImage, borderRadius: 0),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedBuilder(
                    animation: AudioService().songOrStateChanged,
                    builder: (context, child) {
                      final isActive = AudioService().isCategoryActive(category);
                      return Text(
                        category.categoryName ?? 'Unknown',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      );
                    }
                  ),
                  if (category.songs.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      '${category.songs.length} Songs',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFAAAAAA),
                        fontSize: 10,
                      ),
                    ),
                  ]
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSquareItem(ArtistCategory category) {
    double size = 135;
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: category.categoryName ?? 'Unknown',
              subtitle: category.songs.isNotEmpty ? '${category.songs.length} Songs' : 'Album',
              imageUrl: category.categoryImage ?? '',
              categoryId: category.categoryId?.toString() ?? '',
              songs: category.songs,
            ),
          ),
        );
        _fetchData();
      },
      child: Container(
        width: size,
        margin: const EdgeInsets.only(right: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: _buildImage(category.categoryImage, borderRadius: 12),
            ),
            const SizedBox(height: 8),
            AnimatedBuilder(
              animation: AudioService().songOrStateChanged,
              builder: (context, child) {
                final isActive = AudioService().isCategoryActive(category);
                     
                final firstSong = category.songs.isNotEmpty ? category.songs.first : null;
                final details = [
                  firstSong?.musicDirector,
                  firstSong?.actorName,
                  firstSong?.movieName,
                ].where((s) => s != null && s.trim().isNotEmpty).join(' • ');

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.categoryName ?? 'Unknown',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.start,
                      style: TextStyle(
                        color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (details.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        details,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.start,
                        style: const TextStyle(
                          color: Color(0xFFAAAAAA),
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                );
              }
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCircleItem(ArtistCategory category) {
    double size = 120;
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: category.categoryName ?? 'Unknown',
              subtitle: 'Artist',
              imageUrl: category.categoryImage ?? '',
              categoryId: category.categoryId?.toString() ?? '',
              songs: category.songs,
            ),
          ),
        );
        _fetchData();
      },
      child: Container(
        width: size,
        margin: const EdgeInsets.only(right: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            SizedBox(
              width: size,
              height: size,
              child: _buildImage(category.categoryImage, isCircle: true),
            ),
            const SizedBox(height: 10),
            AnimatedBuilder(
              animation: AudioService().songOrStateChanged,
              builder: (context, child) {
                final isActive = AudioService().isCategoryActive(category);
                return Text(
                  category.categoryName ?? 'Unknown',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                );
              }
            ),
            if (category.songs.isNotEmpty) ...[
              const SizedBox(height: 2),
              Text(
                '${category.songs.length} Songs',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  color: Color(0xFFAAAAAA),
                  fontSize: 11,
                ),
              ),
            ]
          ],
        ),
      ),
    );
  }

  Widget _buildRadioItem(ArtistCategory category) {
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: category.categoryName ?? 'Unknown',
              subtitle: category.songs.isNotEmpty ? '${category.songs.length} Songs • Radio' : 'Radio Station',
              imageUrl: category.categoryImage ?? '',
              categoryId: category.categoryId?.toString() ?? '',
              songs: category.songs,
            ),
          ),
        );
        _fetchData();
      },
      child: Container(
        width: 146,
        margin: const EdgeInsets.only(right: 15),
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF231829), Color(0xFF141418)],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withOpacity(0.10), width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEB1C24).withOpacity(0.18),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFEB1C24).withOpacity(0.55), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: const [
                      Icon(Icons.podcasts_rounded, color: Color(0xFFEB1C24), size: 11),
                      SizedBox(width: 4),
                      Text(
                        'RADIO',
                        style: TextStyle(
                          color: Color(0xFFFF6B72),
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.7,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(Icons.graphic_eq_rounded, color: Colors.white38, size: 15),
              ],
            ),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(color: const Color(0xFFEB1C24).withOpacity(0.55), width: 1.5),
              ),
              child: SizedBox(
                width: 88,
                height: 88,
                child: _buildImage(category.categoryImage, isCircle: true),
              ),
            ),
            const SizedBox(height: 10),
            AnimatedBuilder(
              animation: AudioService().songOrStateChanged,
              builder: (context, child) {
                final isActive = AudioService().isCategoryActive(category);
                return Text(
                  category.categoryName ?? 'Unknown',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                );
              },
            ),
            const SizedBox(height: 2),
            Text(
              category.songs.isNotEmpty ? 'Non-stop • ${category.songs.length} tracks' : 'Non-stop Radio',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFAAAAAA),
                fontSize: 10.5,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWideSpotlightItem(ArtistCategory category) {
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () async {
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: category.categoryName ?? 'Unknown',
              subtitle: category.songs.isNotEmpty ? '${category.songs.length} Songs' : 'Featured Mix',
              imageUrl: category.categoryImage ?? '',
              categoryId: category.categoryId?.toString() ?? '',
              songs: category.songs,
            ),
          ),
        );
        _fetchData();
      },
      child: Container(
        width: 215,
        margin: const EdgeInsets.only(right: 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 215,
              height: 126,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _buildImage(category.categoryImage, borderRadius: 14),
                  ),
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.transparent,
                            Colors.black.withOpacity(0.55),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: const BoxDecoration(
                        color: Color(0xFFEB1C24),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 2)),
                        ],
                      ),
                      child: const Icon(Icons.play_arrow_rounded, color: Colors.white, size: 22),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            AnimatedBuilder(
              animation: AudioService().songOrStateChanged,
              builder: (context, child) {
                final isActive = AudioService().isCategoryActive(category);
                final firstSong = category.songs.isNotEmpty ? category.songs.first : null;
                final details = [
                  firstSong?.musicDirector,
                  firstSong?.actorName,
                ].where((s) => s != null && s.trim().isNotEmpty).join(' • ');

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      category.categoryName ?? 'Unknown',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      details.isNotEmpty ? details : '${category.songs.length} Songs',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFAAAAAA),
                        fontSize: 11,
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSection(PlaylistSection section) {
    if (section.categories.isEmpty) return const SizedBox.shrink();

    if (widget.endpoint.toLowerCase().contains('/artist')) {
      return Padding(
        padding: const EdgeInsets.only(left: 14, right: 14, bottom: 25, top: 10),
        child: LayoutBuilder(
          builder: (context, constraints) {
            const crossAxisSpacing = 12.0;
            final cardWidth = (constraints.maxWidth - (crossAxisSpacing * 2)) / 3;
            final circleSize = (cardWidth * 0.86).clamp(82.0, 96.0);
            final mainAxisExtent = circleSize + 44;

            return GridView.builder(
              padding: EdgeInsets.zero,
              physics: const NeverScrollableScrollPhysics(),
              shrinkWrap: true,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                crossAxisSpacing: crossAxisSpacing,
                mainAxisSpacing: 16,
                mainAxisExtent: mainAxisExtent,
              ),
              itemCount: section.categories.length,
              itemBuilder: (context, index) {
                final category = section.categories[index];
                return GestureDetector(
                  onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
                  onTap: () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => PlaylistScreen(
                          title: category.categoryName ?? 'Unknown',
                          subtitle: category.songs.isNotEmpty
                              ? '${category.songs.length} Songs'
                              : 'Artist',
                          imageUrl: category.categoryImage ?? '',
                          categoryId: category.categoryId?.toString() ?? '',
                          songs: category.songs,
                          isArtist: true,
                        ),
                      ),
                    );
                    _fetchData();
                  },
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      SizedBox(
                        width: circleSize,
                        height: circleSize,
                        child: _buildImage(category.categoryImage, isCircle: true),
                      ),
                      const SizedBox(height: 9),
                      AnimatedBuilder(
                        animation: AudioService().songOrStateChanged,
                        builder: (context, child) {
                          final isActive = AudioService().isCategoryActive(category);
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(
                                category.categoryName ?? 'Unknown',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              if (category.songs.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  '${category.songs.length} Songs',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Color(0xFFAAAAAA),
                                    fontSize: 10.5,
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      );
    }

    final bool isGrid = section.layoutType == 3;
    final int rowStyle = section.layoutType;
    final double rowHeight = rowStyle == 4
        ? 202
        : rowStyle == 5
            ? 184
            : rowStyle == 2
                ? 176
                : 215;

    return Padding(
      padding: const EdgeInsets.only(left: 15, bottom: 25, top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 15, bottom: 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    section.sectionTitle ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (!isGrid)
                  GestureDetector(
                    onTap: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => SectionSeeAllScreen(section: section),
                        ),
                      );
                    },
                    child: Row(
                      children: const [
                        Text(
                          'See All',
                          style: TextStyle(
                            color: Color(0xFFEB1C24),
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Icon(Icons.chevron_right, color: Color(0xFFEB1C24), size: 16),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (isGrid)
            Padding(
              padding: const EdgeInsets.only(right: 15),
              child: GridView.builder(
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                shrinkWrap: true,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  childAspectRatio: 2.8,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                ),
                itemCount: section.categories.length,
                itemBuilder: (context, index) {
                  return _buildGridCardItem(section.categories[index]);
                },
              ),
            )
          else
            SizedBox(
              height: rowHeight,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: section.categories.length,
                itemBuilder: (context, index) {
                  final category = section.categories[index];
                  if (rowStyle == 4) {
                    return _buildRadioItem(category);
                  }
                  if (rowStyle == 5) {
                    return _buildWideSpotlightItem(category);
                  }
                  if (rowStyle == 2 || category.adapterType == 2) {
                    return _buildCircleItem(category);
                  }
                  return _buildSquareItem(category);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildShimmerLoading() {
    final List<PlaylistSection> dummySections = [
      PlaylistSection(
        sectionTitle: '████████████',
        layoutType: 3,
        categories: List.generate(4, (index) => ArtistCategory(
          categoryId: index.toString(),
          categoryName: '████████',
          categoryImage: '',
          songs: [],
        )),
      ),
      PlaylistSection(
        sectionTitle: '████████████████',
        layoutType: 1,
        categories: List.generate(4, (index) => ArtistCategory(
          categoryId: index.toString(),
          categoryName: '████████',
          categoryImage: '',
          songs: [],
        )),
      ),
      PlaylistSection(
        sectionTitle: '████████████████',
        layoutType: 1,
        categories: List.generate(4, (index) => ArtistCategory(
          categoryId: index.toString(),
          categoryName: '████████',
          categoryImage: '',
          songs: [],
        )),
      ),
    ];

    return Shimmer.fromColors(
      baseColor: Colors.grey[900]!,
      highlightColor: Colors.grey[800]!,
      child: IgnorePointer(
        child: ListView.builder(
          padding: const EdgeInsets.only(top: 0, bottom: 20),
          itemCount: dummySections.length,
          itemBuilder: (context, index) {
            return _buildSection(dummySections[index]);
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return _buildShimmerLoading();
    }

    if (_errorMessage != null) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(_errorMessage!, style: const TextStyle(color: Colors.white)),
            const SizedBox(height: 15),
            ElevatedButton(
              onPressed: () {
                setState(() {
                  _isLoading = true;
                  _errorMessage = null;
                });
                _fetchData();
              },
              child: const Text('Retry'),
            ),
          ],
        ),
      );
    }

    if (_sections.isEmpty) {
      return const Center(
        child: Text('No data found.', style: TextStyle(color: Colors.white)),
      );
    }

    return RefreshIndicator(
      onRefresh: _fetchData,
      color: const Color(0xFFEB1C24),
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 0, bottom: 20),
        itemCount: _sections.length,
        itemBuilder: (context, index) {
          return _buildSection(_sections[index]);
        },
      ),
    );
  }
}

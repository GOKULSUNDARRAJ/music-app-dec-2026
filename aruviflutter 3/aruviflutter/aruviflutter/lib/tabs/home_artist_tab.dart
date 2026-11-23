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
import '../services/audio_service.dart';
import '../services/database_service.dart';
import 'package:shimmer/shimmer.dart';

class HomeArtistTab extends StatefulWidget {
  const HomeArtistTab({super.key});

  @override
  State<HomeArtistTab> createState() => _HomeArtistTabState();
}

class _HomeArtistTabState extends State<HomeArtistTab> {
  bool _isLoading = true;
  String? _errorMessage;
  List<PlaylistSection> _sections = [];

  @override
  void initState() {
    super.initState();
    _fetchArtistData();
  }

  Future<void> _fetchArtistData() async {
    final prefs = await SharedPreferences.getInstance();    // Attempt to load from Database API cache first
    final dbService = DatabaseService();
    final cachedData = await dbService.getApiCache('api/artist');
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
      final token = prefs.getString('access_token') ?? '';
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      final response = await http.get(
        Uri.parse('http://aruvi.thirai.net/api/artist'),
        headers: {'Authorization': authHeader},
      );

      if (response.statusCode == 200) {
        await dbService.saveApiCache('api/artist', response.body);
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
            debugPrint('home_artist_tab: Failed to load image $url — $exception');
          },
        ),
      ),
    );
  }

  Widget _buildTwoColumnSquareCard(ArtistCategory category) {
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
              isArtist: true,
            ),
          ),
        );
        _fetchArtistData();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1.0,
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
              final subtitleText = details.isNotEmpty
                  ? details
                  : (category.songs.isNotEmpty ? '${category.songs.length} Songs' : '');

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
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitleText.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitleText,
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
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSection(PlaylistSection section) {
    if (section.categories.isEmpty) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(left: 15, right: 15, bottom: 25, top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if ((section.sectionTitle ?? '').trim().isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 14),
              child: Text(
                section.sectionTitle ?? '',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              const crossAxisSpacing = 16.0;
              final cardWidth = (constraints.maxWidth - crossAxisSpacing) / 2;
              final mainAxisExtent = cardWidth + 64;

              return GridView.builder(
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                shrinkWrap: true,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: crossAxisSpacing,
                  mainAxisSpacing: 18,
                  mainAxisExtent: mainAxisExtent,
                ),
                itemCount: section.categories.length,
                itemBuilder: (context, index) {
                  return _buildTwoColumnSquareCard(section.categories[index]);
                },
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildShimmerLoading() {
    final List<PlaylistSection> dummySections = [
      PlaylistSection(
        sectionTitle: '████████',
        layoutType: 2,
        categories: List.generate(6, (index) => ArtistCategory(
          categoryId: index.toString(),
          categoryName: '██████████',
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
                _fetchArtistData();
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
      onRefresh: _fetchArtistData,
      color: const Color(0xFFEB1C24),
      child: ListView.builder(
        padding: const EdgeInsets.only(top: 0, bottom: 130),
        itemCount: _sections.length,
        itemBuilder: (context, index) {
          return _buildSection(_sections[index]);
        },
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cached_network_image/cached_network_image.dart';

import '../color_utils.dart';
import '../models/home_response.dart';
import '../models/playlist_section.dart';
import '../models/artist_category.dart';
import '../models/audio_model.dart';
import '../playlist_screen.dart';
import '../collaborative_playlist_details_screen.dart';
import '../listen_together_screen.dart';
import '../section_see_all_screen.dart';
import '../services/audio_service.dart';
import '../services/listen_together_service.dart';
import '../services/database_service.dart';
import '../widgets/recently_uploaded_carousel.dart';
import 'package:shimmer/shimmer.dart';

class HomeAllTab extends StatefulWidget {
  const HomeAllTab({super.key});

  @override
  State<HomeAllTab> createState() => _HomeAllTabState();
}

class _HomeAllTabState extends State<HomeAllTab> {
  bool _isLoading = true;
  String? _errorMessage;
  List<PlaylistSection> _sections = [];

  @override
  void initState() {
    super.initState();
    _fetchHomeData();
    _migrateLegacyListenTogetherRecents();
    PlaylistScreen.communityPlaylistsChanged.addListener(_onCommunityPlaylistsChanged);
    AudioService().recentPlaylistsChanged.addListener(_onRecentPlaylistsChanged);
  }

  @override
  void dispose() {
    PlaylistScreen.communityPlaylistsChanged.removeListener(_onCommunityPlaylistsChanged);
    AudioService().recentPlaylistsChanged.removeListener(_onRecentPlaylistsChanged);
    super.dispose();
  }

  void _onRecentPlaylistsChanged() {
    if (mounted) {
      _refreshLocalRecent();
    }
  }

  void _onCommunityPlaylistsChanged() {
    if (mounted) {
      _fetchHomeData(isRefresh: true);
    }
  }

  Future<void> _migrateLegacyListenTogetherRecents() async {
    final changed = await ListenTogetherRoomScreen.migrateLegacyRecents();
    if (changed && mounted) {
      await _refreshLocalRecent();
    }
  }

  Future<void> _trackEvent({
    required String eventType,
    String? songId,
    String? categoryId,
    String? shelfId,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      if (token.isEmpty) return;
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      await http.post(
        Uri.parse('http://aruvi.thirai.net/api/user/track-event'),
        headers: {
          'Authorization': authHeader,
          'Content-Type': 'application/json',
        },
        body: json.encode({
          'eventType': eventType,
          if (songId != null) 'songId': songId,
          if (categoryId != null) 'categoryId': categoryId,
          if (shelfId != null) 'shelfId': shelfId,
        }),
      );
    } catch (_) {}
  }

  int _parseNumericSongId(String? songId) {
    if (songId == null || songId.isEmpty) return 0;
    final digits = songId.replaceAll(RegExp(r'[^0-9]'), '');
    return int.tryParse(digits) ?? 0;
  }

  void _injectRecentlyUploadedSection(List<PlaylistSection> sections) {
    sections.removeWhere((s) => s.type == 'recently_uploaded_carousel' || s.sectionId == 'sec_recently_uploaded');

    final seenKeys = <String>{};
    final allSongs = <AudioModel>[];

    for (final sec in sections) {
      for (final song in sec.songs) {
        final key = song.songId ?? song.audioUrl ?? song.audioName ?? '';
        if (key.isEmpty || seenKeys.contains(key)) continue;
        if (song.audioUrl == null || song.audioUrl!.isEmpty) continue;
        seenKeys.add(key);
        allSongs.add(song);
      }
      for (final cat in sec.categories) {
        for (final song in cat.songs) {
          final key = song.songId ?? song.audioUrl ?? song.audioName ?? '';
          if (key.isEmpty || seenKeys.contains(key)) continue;
          if (song.audioUrl == null || song.audioUrl!.isEmpty) continue;
          seenKeys.add(key);
          if ((song.imageUrl == null || song.imageUrl!.isEmpty) &&
              cat.categoryImage != null &&
              cat.categoryImage!.isNotEmpty) {
            song.imageUrl = cat.categoryImage;
          }
          allSongs.add(song);
        }
      }
    }

    if (allSongs.isEmpty) return;

    allSongs.sort((a, b) => _parseNumericSongId(b.songId).compareTo(_parseNumericSongId(a.songId)));
    final recentSongs = allSongs.take(15).toList();

    // Place in the 5th row (0-based index 4) on the Home page
    final insertIndex = sections.length >= 4 ? 4 : sections.length;
    sections.insert(
      insertIndex,
      PlaylistSection(
        sectionId: 'sec_recently_uploaded',
        id: 'sec_recently_uploaded',
        sectionTitle: 'Recently Uploaded',
        type: 'recently_uploaded_carousel',
        songs: recentSongs,
      ),
    );
  }

  Future<void> _refreshLocalRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRecent = prefs.getString('offline_recent_playlists');
      List<ArtistCategory> localRecent = [];
      if (cachedRecent != null && cachedRecent.isNotEmpty) {
        final decoded = json.decode(cachedRecent) as List;
        localRecent =
            decoded.map((c) => ArtistCategory.fromJson(c)).toList();
      }
      if (!mounted || _sections.isEmpty) return;

      setState(() {
        _sections.removeWhere(
          (s) => s.sectionTitle?.toLowerCase().contains('recently played') ?? false,
        );
        if (localRecent.isNotEmpty) {
          _sections.insert(
            0,
            PlaylistSection(
              sectionTitle: 'Recently Played',
              categories: localRecent.take(6).toList(),
              layoutType: 3,
            ),
          );
        }
        _injectRecentlyUploadedSection(_sections);
      });
    } catch (_) {}
  }

  Future<void> _fetchHomeData({bool isRefresh = false}) async {
    final prefs = await SharedPreferences.getInstance();
    
    // Load local recently played playlists first
    List<ArtistCategory> localRecent = [];
    final cachedRecent = prefs.getString('offline_recent_playlists');
    if (cachedRecent != null && cachedRecent.isNotEmpty) {
      try {
        final decoded = json.decode(cachedRecent) as List;
        localRecent = decoded.map((c) => ArtistCategory.fromJson(c)).toList();
      } catch (e) {
        // ignore parse error
      }
    }

    // Attempt to load from Database API cache first if not refreshing
    final dbService = DatabaseService();
    if (!isRefresh) {
      try {
        final cachedData = await dbService.getApiCache('api/home');
        if (cachedData != null) {
          final data = json.decode(cachedData);
          final isPlayStoreMode = (data is Map && data['user'] is Map && data['user']['releaseMode'] == 'play_store_release');
          final homeResponse = HomeResponse.fromJson(data);
          var sections = homeResponse.sections;
          PlaylistScreen.cacheSections(sections);
          sections.removeWhere((s) => s.sectionTitle?.toLowerCase().contains('recently played') ?? false);
          final validCatIds = <String>{
            for (final s in sections)
              for (final c in s.categories)
                if (c.categoryId != null) c.categoryId!,
          };
          final filteredRecent = isPlayStoreMode
              ? localRecent.where((c) => c.categoryId != null && validCatIds.contains(c.categoryId)).toList()
              : localRecent;
          if (filteredRecent.isNotEmpty) {
            sections.insert(0, PlaylistSection(
              sectionTitle: 'Recently Played',
              categories: filteredRecent.take(6).toList(),
              layoutType: 3,
            ));
          }
          _injectRecentlyUploadedSection(sections);
          if (mounted) {
            setState(() {
              _sections = sections;
              _isLoading = false;
            });
          }
        }
      } catch (e) {
        debugPrint('Error parsing cached data: $e');
      }
    }

    try {
      final token = prefs.getString('access_token') ?? '';
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      final url = isRefresh
          ? 'http://aruvi.thirai.net/api/home?refresh=true'
          : 'http://aruvi.thirai.net/api/home';

      final response = await http.get(
        Uri.parse(url),
        headers: {'Authorization': authHeader},
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final isPlayStoreMode = (data is Map && data['user'] is Map && data['user']['releaseMode'] == 'play_store_release');
        final homeResponse = HomeResponse.fromJson(data);
        
        var sections = homeResponse.sections;
        PlaylistScreen.cacheSections(sections);
        final validCatIds = <String>{
          for (final s in sections)
            for (final c in s.categories)
              if (c.categoryId != null) c.categoryId!,
        };
        final filteredRecent = isPlayStoreMode
            ? localRecent.where((c) => c.categoryId != null && validCatIds.contains(c.categoryId)).toList()
            : localRecent;
        // If local recent exists, remove server recently played and prepend local
        if (filteredRecent.isNotEmpty) {
          sections.removeWhere((s) => s.sectionTitle?.toLowerCase().contains('recently played') ?? false);
          sections.insert(0, PlaylistSection(
            sectionTitle: 'Recently Played',
            categories: filteredRecent.take(6).toList(),
            layoutType: 3,
          ));
        }
        _injectRecentlyUploadedSection(sections);

        if (mounted) {
          setState(() {
            _sections = sections;
            _isLoading = false;
          });
        }
        // Save to local cache asynchronously without blocking UI render
        dbService.saveApiCache('api/home', response.body);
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

        if (localRecent.isNotEmpty) {
          setState(() {
            _sections = [
              PlaylistSection(
                sectionTitle: 'Recently Played',
                categories: localRecent.take(6).toList(),
                layoutType: 3,
              )
            ];
            _isLoading = false;
            _errorMessage = null; 
          });
          return;
        }

        setState(() {
          if (e.toString().contains('SocketException')) {
            _errorMessage = 'You are currently offline.\nGo to Library > Downloaded to listen to your saved music!';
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
            debugPrint('home_all_tab: Failed to load image $url — $exception');
          },
        ),
      ),
    );
  }

  Future<void> _openCategory(
    ArtistCategory category, {
    String? shelfId,
    String defaultSubtitle = 'Artist',
  }) async {
    _trackEvent(
      eventType: 'card_click',
      categoryId: category.categoryId,
      shelfId: shelfId,
    );
    final openInLt =
        await ListenTogetherRoomScreen.shouldOpenInListenTogether(category);
    if (!mounted) return;
    if (openInLt) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => ListenTogetherRoomScreen(
            playlistId: category.categoryId ?? '',
            playlistName: category.categoryName ?? 'Listen Together',
            isOwner: category.adapterType == 5 || category.adapterType == 3,
            inviteCode: '',
          ),
        ),
      );
    } else if (category.adapterType == 3 || category.adapterType == 4) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CollaborativePlaylistDetailsScreen(
            playlistId: category.categoryId ?? '',
            playlistName: category.categoryName ?? 'Unknown',
            isOwner: category.adapterType == 3,
            inviteCode: '',
          ),
        ),
      );
    } else {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => PlaylistScreen(
            title: category.categoryName ?? 'Unknown',
            subtitle: category.songs.isNotEmpty
                ? '${category.songs.length} Songs'
                : defaultSubtitle,
            imageUrl: category.categoryImage ?? '',
            categoryId: category.categoryId?.toString() ?? '',
            songs: category.songs,
            isArtist: category.adapterType == 2,
          ),
        ),
      );
    }
    _refreshLocalRecent();
  }

  bool _isCategoryActive(ArtistCategory category) {
    final lt = ListenTogetherService();
    return AudioService().isCategoryActive(
      category,
      activeLivePlaylistId: lt.isInSession ? lt.activePlaylistId : null,
      activeLivePlaylistName:
          lt.isInSession ? (lt.activeSession?['playlistName']?.toString()) : null,
    );
  }

  Widget _buildGridCardItem(ArtistCategory category, String? shelfId) {
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () => _openCategory(
        category,
        shelfId: shelfId,
        defaultSubtitle: 'Artist',
      ),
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
                    animation: Listenable.merge([
                      AudioService().songOrStateChanged,
                      ListenTogetherService(),
                    ]),
                    builder: (context, child) {
                      final isActive = _isCategoryActive(category);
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
                  if (category.songs.isNotEmpty || (category.categoryName?.contains("Songs Added") ?? false)) ...[
                    const SizedBox(height: 2),
                    Text(
                      category.songs.isNotEmpty ? '${category.songs.length} Songs Added' : 'Artist',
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

  Widget _buildSongItem(AudioModel song, List<AudioModel> shelfSongs, String? shelfId) {
    double size = 135;
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(song.imageUrl),
      onTap: () async {
        final index = shelfSongs.indexWhere((s) => s.songId == song.songId);
        await AudioService().playSongs(
          shelfSongs,
          initialIndex: index >= 0 ? index : 0,
          playlistName: song.categoryName ?? 'Aruvi Recommended',
        );
        _trackEvent(eventType: 'play', songId: song.songId, shelfId: shelfId);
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
              child: Stack(
                children: [
                  Positioned.fill(
                    child: _buildImage(song.imageUrl, borderRadius: 12),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: Container(
                      padding: const EdgeInsets.all(6),
                      decoration: const BoxDecoration(
                        color: Color(0xFFEB1C24),
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(color: Colors.black45, blurRadius: 4, offset: Offset(0, 2))
                        ],
                      ),
                      child: const Icon(Icons.play_arrow, color: Colors.white, size: 18),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            AnimatedBuilder(
              animation: AudioService().songOrStateChanged,
              builder: (context, child) {
                final audioService = AudioService();
                final isActive = audioService.currentSong != null && 
                    (audioService.currentSong?.songId == song.songId || 
                     audioService.currentSong?.audioName == song.audioName);
                
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.audioName ?? 'Unknown',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: isActive ? const Color(0xFFEB1C24) : Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.displaySubtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFFAAAAAA),
                        fontSize: 11,
                      ),
                    ),
                  ],
                );
              }
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSquareItem(ArtistCategory category, String? shelfId) {
    double size = 135;
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () => _openCategory(
        category,
        shelfId: shelfId,
        defaultSubtitle: 'Album',
      ),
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
              animation: Listenable.merge([
                AudioService().songOrStateChanged,
                ListenTogetherService(),
              ]),
              builder: (context, child) {
                final isActive = _isCategoryActive(category);
                
                final firstSong = category.songs.isNotEmpty ? category.songs.first : null;
                final details = [
                  firstSong?.musicDirector,
                  firstSong?.actorName,
                  firstSong?.movieName,
                ].where((s) => s != null && s.trim().isNotEmpty).join(' • ');

                String subtitleText = details;
                if (subtitleText.isEmpty) {
                  subtitleText = category.songs.isNotEmpty ? '${category.songs.length} Songs' : 'Playlist';
                }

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
                    if (subtitleText.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitleText,
                        maxLines: 1,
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

  Widget _buildCircleItem(ArtistCategory category, String? shelfId) {
    double size = 120;
    return GestureDetector(
      onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
      onTap: () async {
        _trackEvent(eventType: 'card_click', categoryId: category.categoryId, shelfId: shelfId);
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: category.categoryName ?? 'Unknown',
              subtitle: 'Artist',
              imageUrl: category.categoryImage ?? '',
              categoryId: category.categoryId?.toString() ?? '',
              songs: category.songs,
              isArtist: true,
            ),
          ),
        );
        _refreshLocalRecent();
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
              animation: Listenable.merge([
                AudioService().songOrStateChanged,
                ListenTogetherService(),
              ]),
              builder: (context, child) {
                final isActive = _isCategoryActive(category);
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

  Widget _buildSection(PlaylistSection section) {
    final bool hasSongs = section.songs.isNotEmpty;
    final bool hasCategories = section.categories.isNotEmpty;
    if (!hasSongs && !hasCategories) return const SizedBox.shrink();

    final String shelfId = section.id ?? section.sectionId ?? 'shelf';

    if (section.type == 'recently_uploaded_carousel' && hasSongs) {
      return RecentlyUploadedCarousel(
        sectionTitle: section.sectionTitle ?? 'Recently Uploaded',
        songs: section.songs,
        onSongPlayed: (song) {
          _trackEvent(eventType: 'play', songId: song.songId, shelfId: shelfId);
        },
        onSeeAll: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => PlaylistScreen(
                title: section.sectionTitle ?? 'Recently Uploaded',
                subtitle: '${section.songs.length} Songs',
                imageUrl: section.songs.first.imageUrl ?? '',
                categoryId: shelfId,
                songs: section.songs,
              ),
            ),
          );
        },
      );
    }

    final bool isGrid = section.layoutType == 3 && hasCategories;
    final bool isSongShelf = hasSongs && (section.type == 'song' || !hasCategories);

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
                if (!isGrid && hasCategories)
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
                  return _buildGridCardItem(section.categories[index], shelfId);
                },
              ),
            )
          else if (isSongShelf)
            SizedBox(
              height: 200,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: section.songs.length,
                itemBuilder: (context, index) {
                  return _buildSongItem(section.songs[index], section.songs, shelfId);
                },
              ),
            )
          else
            SizedBox(
              height: 215,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                itemCount: section.categories.length,
                itemBuilder: (context, index) {
                  final category = section.categories[index];
                  if (category.adapterType == 2 || section.type == 'artist') {
                    return _buildCircleItem(category, shelfId);
                  }
                  return _buildSquareItem(category, shelfId);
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
                _fetchHomeData();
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
      onRefresh: () => _fetchHomeData(isRefresh: true),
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

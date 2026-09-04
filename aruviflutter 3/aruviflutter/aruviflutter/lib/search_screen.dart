import 'package:flutter/material.dart';
import 'dart:async';
import 'package:flutter/services.dart';
import 'services/database_service.dart';
import 'services/audio_service.dart';
import 'models/audio_model.dart';
import 'models/artist_category.dart';
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import 'widgets/safe_network_image.dart';
import 'widgets/song_options_sheet.dart';
import 'playlist_screen.dart';

class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;

  String _currentQuery = '';
  
  // Pagination State
  int _currentPage = 1;
  bool _isLoading = false;
  bool _hasMore = false;
  
  List<AudioModel> _songs = [];
  List<ArtistCategory> _playlists = [];
  
  // Recent Searches
  List<String> _recentSearches = [];
  
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadRecentSearches();
  }

  Future<void> _loadRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final recent = prefs.getStringList('recent_searches') ?? [];
      if (mounted) {
        setState(() {
          _recentSearches = recent;
        });
      }
    } catch (e) {
      debugPrint('Error loading recent searches: $e');
    }
  }

  Future<void> _saveRecentSearch(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return;
    
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getStringList('recent_searches') ?? [];
      
      // Remove if it already exists to put it at the top
      current.remove(trimmed);
      
      // Add to top
      current.insert(0, trimmed);
      
      // Keep only last 10
      if (current.length > 10) {
        current.removeLast();
      }
      
      await prefs.setStringList('recent_searches', current);
      
      if (mounted) {
        setState(() {
          _recentSearches = current;
        });
      }
    } catch (e) {
      debugPrint('Error saving recent search: $e');
    }
  }

  Future<void> _removeRecentSearch(String query) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final current = prefs.getStringList('recent_searches') ?? [];
      current.remove(query);
      await prefs.setStringList('recent_searches', current);
      
      if (mounted) {
        setState(() {
          _recentSearches = current;
        });
      }
    } catch (e) {
      debugPrint('Error removing recent search: $e');
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _debounce?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200) {
      if (!_isLoading && _hasMore && _currentQuery.isNotEmpty) {
        _loadMore();
      }
    }
  }

  static const _carplayChannel = MethodChannel('com.saalai.salaimusicapp/carplay');

  Future<void> _notifyCarPlayOfSearchResults(String query, List<AudioModel> songs, List<ArtistCategory> playlists) async {
    try {
      final List<Map<String, dynamic>> songList = songs.map((s) => {
        'songId': (s.songId ?? '').toString(),
        'title': s.audioName ?? 'Unknown Title',
        'subtitle': s.categoryName ?? '',
      }).toList();

      final List<Map<String, dynamic>> playlistList = playlists.map((p) => {
        'playlistId': (p.categoryId ?? '').toString(),
        'title': p.categoryName ?? 'Playlist',
      }).toList();

      await _carplayChannel.invokeMethod('updateActiveSearch', {
        'query': query,
        'songs': songList,
        'playlists': playlistList,
      });
    } catch (e) {
      debugPrint('Error notifying CarPlay of search results: $e');
    }
  }

  void _onSearchChanged(String query) {
    if (_debounce?.isActive ?? false) _debounce!.cancel();
    _debounce = Timer(const Duration(milliseconds: 500), () {
      if (query != _currentQuery) {
        setState(() {
          _currentQuery = query;
        });
        if (query.isNotEmpty) {
          _performSearch(query);
        } else {
          setState(() {
            _songs = [];
            _playlists = [];
            _hasMore = false;
          });
          _notifyCarPlayOfSearchResults('', [], []);
        }
      }
    });
  }

  Future<void> _performSearch(String query) async {
    setState(() {
      _isLoading = true;
      _currentPage = 1;
      _songs = [];
      _playlists = [];
    });

    _saveRecentSearch(query);

    final result = await DatabaseService().searchApi(query, page: _currentPage);

    if (mounted) {
      setState(() {
        _songs = result['songs'] as List<AudioModel>;
        _playlists = result['playlists'] as List<ArtistCategory>;
        _hasMore = result['hasMore'] as bool;
        _isLoading = false;
      });
      _notifyCarPlayOfSearchResults(query, _songs, _playlists);
    }
  }

  Future<void> _loadMore() async {
    setState(() {
      _isLoading = true;
      _currentPage++;
    });

    final result = await DatabaseService().searchApi(_currentQuery, page: _currentPage);

    if (mounted) {
      setState(() {
        _songs.addAll(result['songs'] as List<AudioModel>);
        _playlists.addAll(result['playlists'] as List<ArtistCategory>);
        _hasMore = result['hasMore'] as bool;
        _isLoading = false;
      });
      _notifyCarPlayOfSearchResults(_currentQuery, _songs, _playlists);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF181A20),
      appBar: AppBar(
        backgroundColor: const Color(0xFF181A20),
        elevation: 0,
        title: Container(
          height: 40,
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(6),
          ),
          child: TextField(
            controller: _searchController,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: "Search songs and playlists",
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.5)),
              border: InputBorder.none,
              prefixIcon: Icon(Icons.search, color: Colors.white.withValues(alpha: 0.7), size: 20),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear, color: Colors.white, size: 20),
                      onPressed: () {
                        _searchController.clear();
                        _onSearchChanged('');
                      },
                    )
                  : null,
            ),
            onChanged: _onSearchChanged,
          ),
        ),
      ),
      body: _buildUnifiedList(),
    );
  }

  Widget _buildUnifiedList() {
    if (_currentQuery.isEmpty) {
      return _buildRecentSearches();
    }

    if (_isLoading && _currentPage == 1) {
      return const Center(child: CircularProgressIndicator(color: Colors.red));
    }

    final totalItems = _songs.length + _playlists.length;

    if (totalItems == 0) {
      return _buildEmptyState("No results found");
    }

    return ListView.builder(
      controller: _scrollController,
      padding: const EdgeInsets.only(bottom: 100),
      itemCount: totalItems + (_hasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index == totalItems) {
          return const Padding(
            padding: EdgeInsets.all(16.0),
            child: Center(child: CircularProgressIndicator(color: Colors.red)),
          );
        }

        if (index < _songs.length) {
          return _buildSongTile(_songs[index], index);
        } else {
          return _buildPlaylistTile(_playlists[index - _songs.length]);
        }
      },
    );
  }

  Widget _buildSongTile(AudioModel song, int index) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: 50,
          height: 50,
          child: song.imageUrl != null
              ? SafeNetworkImage(
                  url: song.imageUrl!,
                  fit: BoxFit.cover,
                  memCacheWidth: 150,
                )
              : Container(
                  color: const Color(0xFF2B2B2B),
                  child: const Icon(Icons.music_note, color: Colors.white54),
                ),
        ),
      ),
      title: Text(
        song.audioName ?? 'Unknown Title',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        "Song • ${song.categoryName ?? 'Unknown Artist'}",
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.5),
          fontSize: 14,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: IconButton(
        icon: const Icon(Icons.more_vert, color: Colors.white54),
        onPressed: () {
          showModalBottomSheet(
            context: context,
            backgroundColor: Colors.transparent,
            isScrollControlled: true,
            builder: (context) => SongOptionsSheet(song: song),
          );
        },
      ),
      onTap: () async {
        if (song.categoryId == null || song.categoryId!.isEmpty) {
          AudioService().playSongs([song], initialIndex: 0, playlistName: song.categoryName ?? "Search Results");
          return;
        }

        setState(() {
          _isLoading = true;
        });

        // Fetch the full playlist this song belongs to
        final categoryId = song.categoryId!.replaceAll('cat_', '');
        final categorySongs = await DatabaseService().getCategorySongs(categoryId);

        if (mounted) {
          setState(() {
            _isLoading = false;
          });

          if (categorySongs.isNotEmpty) {
            // Find the index of the tapped song in the full playlist
            final initialIndex = categorySongs.indexWhere((s) => s.songId == song.songId);
            AudioService().playSongs(
              categorySongs,
              initialIndex: initialIndex != -1 ? initialIndex : 0,
              playlistName: song.categoryName ?? "Search Results"
            );
          } else {
            // Fallback to playing just the song if playlist is empty or fails
            AudioService().playSongs(
              [song],
              initialIndex: 0,
              playlistName: song.categoryName ?? "Search Results"
            );
          }
        }
      },
    );
  }

  Widget _buildPlaylistTile(ArtistCategory playlist) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 0),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: SizedBox(
          width: 50,
          height: 50,
          child: playlist.categoryImage != null
              ? SafeNetworkImage(
                  url: playlist.categoryImage!,
                  fit: BoxFit.cover,
                  memCacheWidth: 150,
                )
              : Container(
                  color: const Color(0xFF2B2B2B),
                  child: const Icon(Icons.album, color: Colors.white54),
                ),
        ),
      ),
      title: Text(
        playlist.categoryName ?? 'Unknown',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 16,
          fontWeight: FontWeight.w500,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        "Playlist",
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.5),
          fontSize: 14,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      onTap: () {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => PlaylistScreen(
              title: playlist.categoryName ?? 'Unknown',
              subtitle: 'Playlist',
              categoryId: playlist.categoryId ?? '',
              imageUrl: playlist.categoryImage ?? '',
              songs: playlist.songs,
            ),
          ),
        );
      },
    );
  }

  Widget _buildRecentSearches() {
    if (_recentSearches.isEmpty) {
      return _buildEmptyState("Search for your favorite songs and playlists");
    }
    
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
          child: Text(
            "Recent searches",
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            itemCount: _recentSearches.length,
            itemBuilder: (context, index) {
              final query = _recentSearches[index];
              return ListTile(
                leading: const Icon(Icons.history, color: Colors.white54),
                title: Text(
                  query,
                  style: const TextStyle(color: Colors.white),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white54, size: 20),
                  onPressed: () {
                    _removeRecentSearch(query);
                  },
                ),
                onTap: () {
                  _searchController.text = query;
                  _onSearchChanged(query);
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState(String message) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.search, size: 64, color: Colors.white.withValues(alpha: 0.2)),
          const SizedBox(height: 16),
          Text(
            message,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.5),
              fontSize: 16,
            ),
          ),
        ],
      ),
    );
  }
}

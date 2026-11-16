import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'models/audio_model.dart';
import 'services/database_service.dart';
import 'widgets/safe_network_image.dart';

class SelectSongsScreen extends StatefulWidget {
  final String playlistId;
  final String playlistName;
  final bool isCollaborative;
  final bool isSuggestMode;

  const SelectSongsScreen({
    super.key,
    required this.playlistId,
    required this.playlistName,
    this.isCollaborative = false,
    this.isSuggestMode = false,
  });

  @override
  State<SelectSongsScreen> createState() => _SelectSongsScreenState();
}

class _SelectSongsScreenState extends State<SelectSongsScreen> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  Timer? _searchDebounce;

  String _currentQuery = '';
  int _currentPage = 1;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  bool _hasMore = false;
  String? _errorMessage;
  bool _isSaving = false;

  List<AudioModel> _songs = [];
  // Persist selected songs across pagination and search queries
  final Map<String, AudioModel> _selectedSongs = {};

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _fetchSongs(reset: true);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_scrollController.position.pixels >= _scrollController.position.maxScrollExtent - 200) {
      if (!_isLoading && !_isLoadingMore && _hasMore) {
        _loadMore();
      }
    }
  }

  void _onSearchChanged(String query) {
    if (_searchDebounce?.isActive ?? false) _searchDebounce!.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      final trimmed = query.trim();
      if (trimmed != _currentQuery) {
        setState(() {
          _currentQuery = trimmed;
        });
        _fetchSongs(reset: true);
      }
    });
  }

  Future<void> _fetchSongs({bool reset = false}) async {
    if (reset) {
      setState(() {
        _isLoading = true;
        _currentPage = 1;
        _songs = [];
        _hasMore = false;
        _errorMessage = null;
      });
    }

    try {
      final result = await DatabaseService().getSongsPaginated(
        query: _currentQuery.isNotEmpty ? _currentQuery : null,
        page: _currentPage,
        limit: 20,
      );

      if (mounted) {
        final List<AudioModel> fetchedSongs = (result['songs'] as List<AudioModel>)
            .where((s) => !(s.audioName ?? '').trim().startsWith('._'))
            .toList();
        final bool hasMore = result['hasMore'] as bool;

        setState(() {
          if (reset) {
            _songs = fetchedSongs;
          } else {
            final existingIds = _songs.map((s) => s.songId).toSet();
            for (var s in fetchedSongs) {
              if (s.songId != null && !existingIds.contains(s.songId)) {
                _songs.add(s);
                existingIds.add(s.songId);
              }
            }
          }
          _hasMore = hasMore;
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Failed to load songs: $e';
          _isLoading = false;
          _isLoadingMore = false;
        });
      }
    }
  }

  Future<void> _loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;

    setState(() {
      _isLoadingMore = true;
      _currentPage++;
    });

    await _fetchSongs(reset: false);
  }

  void _toggleSelection(AudioModel song) {
    final id = song.songId;
    if (id == null || id.isEmpty) return;

    setState(() {
      if (_selectedSongs.containsKey(id)) {
        _selectedSongs.remove(id);
      } else {
        _selectedSongs[id] = song;
      }
    });
  }

  Future<void> _saveSelection() async {
    if (_selectedSongs.isEmpty || _isSaving) return;

    setState(() {
      _isSaving = true;
    });

    final selectedSongs = _selectedSongs.values.toList();
    
    if (selectedSongs.isNotEmpty) {
      if (widget.isCollaborative) {
        final prefs = await SharedPreferences.getInstance();
        final token = prefs.getString('access_token');
        if (token != null) {
          final endpoint = widget.isSuggestMode ? 'suggestions' : 'song';
          final url = Uri.parse('http://aruvi.thirai.net/api/user/collaborative-playlist/${widget.playlistId}/$endpoint');
          int duplicateCount = 0;
          String? feedbackMessage;
          for (var song in selectedSongs) {
            try {
              final resp = await http.post(
                url,
                headers: {
                  'Authorization': token.startsWith('Bearer ') ? token : 'Bearer $token',
                  'Content-Type': 'application/json',
                },
                body: json.encode({
                  'songId': song.songId,
                  'audioUrl': song.audioUrl,
                  'audioName': song.audioName,
                  'imageUrl': song.imageUrl,
                }),
              );
              final decoded = json.decode(resp.body);
              if (resp.statusCode == 400) {
                duplicateCount++;
              } else if (decoded is Map && decoded['suggested'] == true) {
                feedbackMessage = decoded['message']?.toString();
              }
            } catch (e) {
              debugPrint('Error adding song to collaborative playlist: $e');
            }
          }
          if (mounted && (duplicateCount > 0 || feedbackMessage != null)) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  feedbackMessage ??
                      '$duplicateCount duplicate song(s) skipped (already in playlist).',
                ),
              ),
            );
          }
        }
      } else {
        await DatabaseService().addMultipleSongsToCustomPlaylist(widget.playlistId, selectedSongs);
      }
    }
    
    if (mounted) {
      Navigator.pop(context, true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF151515),
      appBar: AppBar(
        backgroundColor: const Color(0xFF151515),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.close, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.isSuggestMode ? 'Suggest Songs' : 'Add Songs',
              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
            ),
            Text(
              'to ${widget.playlistName}',
              style: const TextStyle(color: Colors.white54, fontSize: 12),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ),
        actions: [
          if (_isSaving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 16.0),
              child: Center(
                child: SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Color(0xFFEB1C24),
                  ),
                ),
              ),
            )
          else
            TextButton(
              onPressed: _selectedSongs.isEmpty ? null : _saveSelection,
              child: Text(
                'Done (${_selectedSongs.length})',
                style: TextStyle(
                  color: _selectedSongs.isEmpty ? Colors.white38 : const Color(0xFFEB1C24),
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                ),
              ),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Container(
              height: 44,
              decoration: BoxDecoration(
                color: Colors.grey[900],
                borderRadius: BorderRadius.circular(8),
              ),
              child: TextField(
                controller: _searchController,
                onChanged: _onSearchChanged,
                style: const TextStyle(color: Colors.white),
                decoration: InputDecoration(
                  hintText: 'Search songs to add...',
                  hintStyle: const TextStyle(color: Colors.white54),
                  prefixIcon: const Icon(Icons.search, color: Colors.white54, size: 20),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, color: Colors.white54, size: 20),
                          onPressed: () {
                            _searchController.clear();
                            _onSearchChanged('');
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 10),
                ),
              ),
            ),
          ),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator(color: Color(0xFFEB1C24)))
                : _errorMessage != null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(20.0),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                _errorMessage!,
                                style: const TextStyle(color: Colors.white70),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 12),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEB1C24)),
                                onPressed: () => _fetchSongs(reset: true),
                                child: const Text('Retry', style: TextStyle(color: Colors.white)),
                              ),
                            ],
                          ),
                        ),
                      )
                    : _songs.isEmpty
                        ? const Center(
                            child: Text(
                              'No songs found.',
                              style: TextStyle(color: Colors.white70, fontSize: 16),
                            ),
                          )
                        : ListView.builder(
                            controller: _scrollController,
                            padding: const EdgeInsets.only(bottom: 40),
                            itemCount: _songs.length + (_hasMore ? 1 : 0),
                            itemBuilder: (context, index) {
                              if (index == _songs.length) {
                                return const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 20.0),
                                  child: Center(
                                    child: SizedBox(
                                      width: 24,
                                      height: 24,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.5,
                                        color: Color(0xFFEB1C24),
                                      ),
                                    ),
                                  ),
                                );
                              }

                              final song = _songs[index];
                              final isSelected = song.songId != null && _selectedSongs.containsKey(song.songId);

                              return ListTile(
                                visualDensity: const VisualDensity(horizontal: 0, vertical: -4),
                                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
                                minVerticalPadding: 0,
                                leading: ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: SizedBox(
                                    width: 50,
                                    height: 50,
                                    child: song.imageUrl != null && song.imageUrl!.isNotEmpty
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
                                  song.audioName ?? 'Unknown Song',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  song.displaySubtitle,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 13,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Theme(
                                  data: ThemeData(
                                    unselectedWidgetColor: Colors.white54,
                                  ),
                                  child: Checkbox(
                                    value: isSelected,
                                    activeColor: const Color(0xFFEB1C24),
                                    checkColor: Colors.white,
                                    onChanged: (bool? value) {
                                      _toggleSelection(song);
                                    },
                                  ),
                                ),
                                onTap: () {
                                  _toggleSelection(song);
                                },
                              );
                            },
                          ),
          ),
        ],
      ),
    );
  }
}

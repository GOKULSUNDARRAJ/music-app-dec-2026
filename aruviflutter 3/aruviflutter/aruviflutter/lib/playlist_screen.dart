import 'package:flutter/material.dart';
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'dart:io';

import 'color_utils.dart';
import 'models/audio_model.dart';
import 'models/artist_category.dart';
import 'models/playlist_section.dart';
import 'services/audio_service.dart';
import 'services/download_service.dart';
import 'services/database_service.dart';
import 'services/monetization_service.dart';
import 'services/dj_api_service.dart';
import 'services/listen_together_service.dart';
import 'widgets/song_options_sheet.dart';
import 'widgets/safe_network_image.dart';
import 'widgets/reels_like_heart.dart';
import 'playlist_search_screen.dart';
import 'aruvi_code_generator_sheet.dart';
import 'select_songs_screen.dart';
import 'main_activity.dart';
import 'queue_screen.dart';
import 'package:share_plus/share_plus.dart';
import 'services/deep_link_service.dart';

class PlaylistScreen extends StatefulWidget {
  final String title;
  final String subtitle;
  final String imageUrl;
  final String categoryId;
  final List<AudioModel> songs;
  final bool isLocal;
  final bool isCustomPlaylist;
  final bool isArtist;
  final bool isDjPlaylist;

  const PlaylistScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.imageUrl,
    required this.categoryId,
    required this.songs,
    this.isLocal = false,
    this.isCustomPlaylist = false,
    this.isArtist = false,
    this.isDjPlaylist = false,
  });

  /// Shared in-memory category pool so "More like this" renders in 0ms without network loading.
  static final Map<String, ArtistCategory> _cachedCategories = {};

  /// Notifies HomeAllTab & DynamicTab to refresh immediately when a playlist is published/unpublished.
  static final ValueNotifier<int> communityPlaylistsChanged = ValueNotifier<int>(0);

  static void cacheSections(List<PlaylistSection> sections) {
    _cachedCategories.clear();
    for (final section in sections) {
      if (section.sectionTitle?.toLowerCase().contains('recently played') ?? false) continue;
      for (final category in section.categories) {
        final id = category.categoryId;
        final name = category.categoryName?.trim() ?? '';
        if (id != null && id.isNotEmpty && name.isNotEmpty) {
          _cachedCategories[id] = category;
        }
      }
    }
  }

  @override
  State<PlaylistScreen> createState() => _PlaylistScreenState();
}

class _PlaylistScreenState extends State<PlaylistScreen> {
  Color _dominantColor = const Color(0xFF181A20); // Default dark background
  bool _isLiked = false;
  bool _isLoadingLike = true;
  int _likeBounceVersion = 0;
  final GlobalKey _heartButtonKey = GlobalKey();
  Offset? _lastAlbumDoubleTapGlobalPos;
  bool _isAddedToPlaylist = false;
  bool _isLoadingPlaylistStatus = true;

  // Custom Playlist Public Publish State
  bool _canPublishPlaylist = false;
  bool _isPublished = false;
  bool _isTogglingPublish = false;
  String _clientPlaylistKey = '';
  String? _publishedCategoryId;
  
  late List<AudioModel> _songs;

  final ScrollController _scrollController = ScrollController();
  bool _showTitleInAppBar = false;

  // Keys and cached initial anchor offset for smooth scroll-linked Play button
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _playButtonAnchorKey = GlobalKey();
  double? _anchorTopAtZeroScroll;
  
  // Cache for smooth opening & scrolling (avoids synchronous disk I/O during build)
  String _localPlaylistCoverPath = '';
  Map<String, String> _localSongCoverPaths = {};
  Set<String> _downloadedSongIds = {};

  List<ArtistCategory>? _recommendedPlaylists;

  // DJ Playlist Mixing State
  bool _isMixingDj = false;
  int _djMixProgress = 0;
  String _djMixStageMessage = 'AI Listening to Songs';
  int? _djMixEtaSec;
  String? _djMixedAudioUrl;
  Timer? _djMixPollTimer;

  // User-configurable DJ Mix Settings (Cut Portion, Sound Loudness, Bass, Beat, Style)
  bool _djAutoMode = true;
  String _djMixStyle = 'Tamil DJ Kuthu';
  double _djStartOffsetSec = 0.0; // Cut song starting from this second
  double _djMaxPerSongSec = 60.0; // Play this many seconds of each song (0 = Full song)
  int _djTransitionSec = 10;
  int _djBassIntensity = 85;
  int _djBeatIntensity = 90;
  int _djSoundVolumePct = 110; // 50% - 150% master sound loudness
  int _djCutsPerSong = 2; // Cut & mix each song multiple times (2 = Multi-Cut Mashup)
  Map<String, Map<String, double>> _djSongCuts = {}; // Per-song {start_sec, duration_sec}

  bool get _isDj => widget.isDjPlaylist || widget.categoryId.startsWith('dj_');

  @override
  void initState() {
    super.initState();
    _songs = List.from(widget.songs);
    final bool isOwnedCustom = !widget.isArtist &&
        !widget.categoryId.startsWith('blend_') &&
        widget.categoryId != 'liked_playlist' &&
        (widget.isCustomPlaylist ||
            widget.categoryId.startsWith('custom_') ||
            widget.categoryId.startsWith('dj_') ||
            widget.categoryId.startsWith('cat_playlist_'));
    _canPublishPlaylist = isOwnedCustom;
    _clientPlaylistKey = widget.categoryId;
    final playlistArt = widget.imageUrl.trim();
    if (playlistArt.isNotEmpty) {
      for (var s in _songs) {
        if (s.imageUrl == null || s.imageUrl!.trim().isEmpty) {
          s.imageUrl = playlistArt;
        }
      }
      // Synchronously use cached playlist color if available (0ms on UI thread)
      final cachedColor = PaletteCache.getPlaylistColor(playlistArt);
      if (cachedColor != null) {
        _dominantColor = cachedColor;
      }
    }

    // Synchronously populate "More like this" from in-memory cache if available (0ms, no loading)
    if (PlaylistScreen._cachedCategories.isNotEmpty) {
      _recommendedPlaylists = _scoreRecommendations(PlaylistScreen._cachedCategories);
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureAnchorTop();
    });

    // Defer heavy I/O, JSON decoding, SQLite queries, and palette extraction
    // until after the page route push transition completes (~320ms) for 60/120fps opening.
    Future.delayed(const Duration(milliseconds: 320), () {
      if (mounted) {
        _initializeDeferredData();
      }
    });
    
    _scrollController.addListener(() {
      // Toggle app bar title when the content title scrolls under the pinned toolbar (~270px)
      if (_scrollController.offset > 270 && !_showTitleInAppBar) {
        setState(() => _showTitleInAppBar = true);
      } else if (_scrollController.offset <= 270 && _showTitleInAppBar) {
        setState(() => _showTitleInAppBar = false);
      }
    });
  }

  List<ArtistCategory> _scoreRecommendations(Map<String, ArtistCategory> pool) {
    final commonWords = {'the', 'of', 'in', 'and', 'songs', 'playlist', 'hits', 'mix', 'top', 'best', 'new', 'a', 'an'};
    final keywords = widget.title
        .toLowerCase()
        .split(RegExp(r'\W+'))
        .where((w) => w.length > 2 && !commonWords.contains(w))
        .toSet();
    final isArtist = widget.isArtist;

    final scoredCategories = <MapEntry<ArtistCategory, double>>[];
    int idx = 0;
    for (final entry in pool.entries) {
      if (entry.key == widget.categoryId) continue;
      final category = entry.value;
      int score = 0;
      final catName = category.categoryName?.toLowerCase() ?? '';
      for (final kw in keywords) {
        if (catName.contains(kw)) {
          score += 3;
        }
      }
      final catIsArtist = category.adapterType == 2;
      if (catIsArtist == isArtist) {
        score += 1;
      }
      final tieBreaker = (idx % 10) / 100.0;
      idx++;
      scoredCategories.add(MapEntry(category, score + tieBreaker));
    }

    scoredCategories.sort((a, b) => b.value.compareTo(a.value));
    return scoredCategories.take(6).map((e) => e.key).toList();
  }

  void _measureAnchorTop() {
    if (!mounted) return;
    final anchorContext = _playButtonAnchorKey.currentContext;
    final stackContext = _stackKey.currentContext;
    if (anchorContext != null && stackContext != null) {
      final anchorBox = anchorContext.findRenderObject() as RenderBox?;
      final stackBox = stackContext.findRenderObject() as RenderBox?;
      if (anchorBox != null && stackBox != null && anchorBox.hasSize && stackBox.hasSize) {
        final anchorOffsetInStack = anchorBox.localToGlobal(Offset.zero, ancestor: stackBox);
        final currentScroll = _scrollController.hasClients ? _scrollController.offset : 0.0;
        final calculatedZeroTop = anchorOffsetInStack.dy + currentScroll;
        if (_anchorTopAtZeroScroll == null || (_anchorTopAtZeroScroll! - calculatedZeroTop).abs() > 0.5) {
          setState(() {
            _anchorTopAtZeroScroll = calculatedZeroTop;
          });
        }
      }
    }
  }

  Future<void> _initializeDeferredData() async {
    if (!mounted) return;

    // 1. Extract downsampled 24x24 palette if not already cached
    Color newColor = _dominantColor;
    final playlistArt = widget.imageUrl.trim();
    if (playlistArt.isNotEmpty) {
      final existing = PaletteCache.getPlaylistColor(playlistArt);
      if (existing != null) {
        newColor = existing;
      } else {
        await PaletteCache.warmUp(playlistArt);
        newColor = PaletteCache.getPlaylistColor(playlistArt) ?? _dominantColor;
      }
    }

    if (!mounted) return;

    // 2. Read SharedPreferences once and compute custom order, like status, and playlist status
    bool liked = _isLiked;
    bool addedToPlaylist = _isAddedToPlaylist;
    bool savedPublished = _isPublished;
    String? savedPublishedCatId = _publishedCategoryId;
    List<AudioModel> orderedSongs = _songs;

    try {
      final prefs = await SharedPreferences.getInstance();
      if (_canPublishPlaylist) {
        savedPublished = prefs.getBool('published_playlist_${widget.categoryId}') ?? false;
        savedPublishedCatId = prefs.getString('published_cat_id_${widget.categoryId}');
      }
      final customOrder = prefs.getStringList('custom_order_${widget.categoryId}');
      if (customOrder != null && customOrder.isNotEmpty) {
        orderedSongs = List.from(_songs);
        orderedSongs.sort((a, b) {
          int indexA = customOrder.indexOf(a.songId ?? '');
          int indexB = customOrder.indexOf(b.songId ?? '');
          if (indexA == -1) indexA = 99999;
          if (indexB == -1) indexB = 99999;
          return indexA.compareTo(indexB);
        });
      }

      final likedListStr = prefs.getStringList('local_liked_playlists_data') ?? [];
      liked = likedListStr.any((item) {
        try {
          final decoded = json.decode(item);
          return decoded['categoryId'] == widget.categoryId;
        } catch (_) {
          return false;
        }
      });

      final addedListStr = prefs.getStringList('local_added_playlists_data') ?? [];
      addedToPlaylist = addedListStr.any((item) {
        try {
          final decoded = json.decode(item);
          return decoded['categoryId'] == widget.categoryId;
        } catch (_) {
          return false;
        }
      });
    } catch (e) {
      debugPrint('Error reading playlist prefs: $e');
    }

    if (!mounted) return;

    // 3. Cache local cover paths and downloaded song IDs asynchronously
    String localPlaylistCover = '';
    final Map<String, String> localSongCovers = {};
    Set<String> allDownloaded = {};

    try {
      final dir = await getApplicationDocumentsDirectory();
      final appDir = dir.path;
      final playlistFile = File('$appDir/playlist_${widget.categoryId}.jpg');
      if (await playlistFile.exists()) {
        localPlaylistCover = playlistFile.path;
      }
      allDownloaded = await DatabaseService().getAllDownloadedSongIds();
      DownloadService().syncDownloadedSongIds(allDownloaded);
      for (final song in orderedSongs) {
        final sid = song.songId;
        if (sid != null && allDownloaded.contains(sid)) {
          final songFile = File('$appDir/song_$sid.jpg');
          if (await songFile.exists()) {
            localSongCovers[sid] = songFile.path;
          }
        }
      }
    } catch (e) {
      debugPrint('Error initializing scroll cache: $e');
    }

    if (!mounted) return;

    // Batch all initial state updates into a SINGLE rebuild
    setState(() {
      _dominantColor = newColor;
      _songs = orderedSongs;
      _isLiked = liked;
      _isLoadingLike = false;
      _isAddedToPlaylist = addedToPlaylist;
      _isLoadingPlaylistStatus = false;
      _isPublished = savedPublished;
      _publishedCategoryId = savedPublishedCatId;
      _localPlaylistCoverPath = localPlaylistCover;
      _localSongCoverPaths = localSongCovers;
      _downloadedSongIds = allDownloaded;
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureAnchorTop();
    });

    // 4. Fire non-blocking background tasks after UI is settled
    _recordRecentPlay();
    if (!widget.isArtist && !widget.categoryId.startsWith('blend_') && widget.categoryId != 'liked_playlist') {
      _checkPublishStatusFromServer();
    }
    if (_recommendedPlaylists == null || _recommendedPlaylists!.isEmpty) {
      _fetchRecommendedPlaylists();
    }
    if (widget.categoryId.startsWith('blend_')) {
      _fetchBlendSongs();
    }
    if (_isDj) {
      _loadSavedDjMixUrl();
    }
  }

  Future<void> _loadSavedDjMixUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedUrl = prefs.getString('dj_mix_url_${widget.categoryId}');
      final savedCfgStr = prefs.getString('dj_mix_cfg_${widget.categoryId}');
      if (savedCfgStr != null && savedCfgStr.isNotEmpty) {
        final cfg = jsonDecode(savedCfgStr) as Map<String, dynamic>;
        _djAutoMode = cfg['auto_dj'] as bool? ?? true;
        _djMixStyle = cfg['mix_style'] as String? ?? 'Tamil DJ Kuthu';
        _djStartOffsetSec = (cfg['start_offset_sec'] as num?)?.toDouble() ?? 0.0;
        _djMaxPerSongSec = (cfg['max_per_song_sec'] as num?)?.toDouble() ?? 60.0;
        _djTransitionSec = (cfg['transition_sec'] as num?)?.toInt() ?? 10;
        _djBassIntensity = (cfg['bass_intensity'] as num?)?.toInt() ?? 85;
        _djBeatIntensity = (cfg['beat_intensity'] as num?)?.toInt() ?? 90;
        _djSoundVolumePct = (cfg['sound_volume_pct'] as num?)?.toInt() ?? 110;
        _djCutsPerSong = (cfg['cuts_per_song'] as num?)?.toInt() ?? 2;
        if (cfg['song_cuts'] is Map) {
          final rawCuts = cfg['song_cuts'] as Map;
          _djSongCuts = rawCuts.map((k, v) {
            final m = (v as Map?) ?? {};
            return MapEntry(
              k.toString(),
              {
                'start_sec': (m['start_sec'] as num?)?.toDouble() ?? _djStartOffsetSec,
                'duration_sec': (m['duration_sec'] as num?)?.toDouble() ?? _djMaxPerSongSec,
              },
            );
          });
        }
      }
      if (mounted) {
        setState(() {
          if (savedUrl != null && savedUrl.isNotEmpty) {
            _djMixedAudioUrl = savedUrl;
          }
        });
      }
    } catch (_) {}
  }

  Future<void> _saveDjMixSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'dj_mix_cfg_${widget.categoryId}',
        jsonEncode({
          'auto_dj': _djAutoMode,
          'mix_style': _djMixStyle,
          'start_offset_sec': _djStartOffsetSec,
          'max_per_song_sec': _djMaxPerSongSec,
          'transition_sec': _djTransitionSec,
          'bass_intensity': _djBassIntensity,
          'beat_intensity': _djBeatIntensity,
          'sound_volume_pct': _djSoundVolumePct,
          'cuts_per_song': _djCutsPerSong,
          'song_cuts': _djSongCuts,
        }),
      );
    } catch (_) {}
  }

  String _formatCutSec(double sec) {
    final total = sec.round();
    final m = total ~/ 60;
    final s = total % 60;
    if (m > 0) {
      return '${m}m ${s}s';
    }
    return '${s}s';
  }

  void _openDjMixSettingsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: const Color(0xFF0E0E0E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            const styles = [
              'Tamil DJ Kuthu',
              'Bass Boost',
              'Club Mix',
              'Fast Beat Mix',
              'Smooth Transition',
              'Melody Mix',
            ];
            const startPresets = [0.0, 15.0, 30.0, 45.0, 60.0, 90.0];
            const durationPresets = [0.0, 30.0, 45.0, 60.0, 90.0, 120.0];
            const transOptions = [5, 10, 15, 20, 30];

            final thinBwSliderTheme = SliderTheme.of(ctx).copyWith(
              trackHeight: 1.8,
              activeTrackColor: Colors.white,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              overlayColor: Colors.white12,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 5.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12.0),
              tickMarkShape: SliderTickMarkShape.noTickMark,
            );

            return SliderTheme(
              data: thinBwSliderTheme,
              child: DraggableScrollableSheet(
                expand: false,
                initialChildSize: 0.82,
                minChildSize: 0.55,
                maxChildSize: 0.94,
                builder: (_, scrollCtrl) {
                  return ListView(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 32),
                    children: [
                      Center(
                        child: Container(
                          width: 36,
                          height: 3,
                          decoration: BoxDecoration(
                            color: Colors.white24,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'DJ Mix Settings',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Row(
                            children: [
                              const Text(
                                'Auto AI DJ',
                                style: TextStyle(color: Colors.white70, fontSize: 12),
                              ),
                              Transform.scale(
                                scale: 0.8,
                                child: Switch(
                                  value: _djAutoMode,
                                  activeColor: Colors.black,
                                  activeTrackColor: Colors.white,
                                  inactiveThumbColor: Colors.white54,
                                  inactiveTrackColor: Colors.white12,
                                  onChanged: (v) {
                                    setModalState(() => _djAutoMode = v);
                                    setState(() {});
                                  },
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'DJ Mix Style',
                        style: TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: styles.map((st) {
                          final selected = _djMixStyle == st;
                          return InkWell(
                            onTap: () {
                              setModalState(() => _djMixStyle = st);
                              setState(() {});
                            },
                            borderRadius: BorderRadius.circular(16),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: selected ? Colors.white : const Color(0xFF181818),
                                borderRadius: BorderRadius.circular(16),
                                border: Border.all(
                                  color: selected ? Colors.white : Colors.white12,
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                st,
                                style: TextStyle(
                                  color: selected ? Colors.black : Colors.white70,
                                  fontSize: 12,
                                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141414),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12, width: 0.7),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Song Cut Portion & Multi-Cut Mashup',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 8),
                            const Text(
                              'Cuts Per Song (Multi-Cut & Interleaved DJ Mix)',
                              style: TextStyle(color: Colors.white54, fontSize: 11),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [1, 2, 3].map((cutsCount) {
                                final selected = _djCutsPerSong == cutsCount;
                                final label = cutsCount == 1
                                    ? '1 Cut'
                                    : (cutsCount == 2 ? '2 Cuts (Mashup)' : '3 Cuts (Mega)');
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: InkWell(
                                      onTap: () {
                                        setModalState(() => _djCutsPerSong = cutsCount);
                                        setState(() {});
                                      },
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 6),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? Colors.white
                                              : const Color(0xFF1E1E1E),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(
                                            color: selected ? Colors.white : Colors.white12,
                                            width: 0.7,
                                          ),
                                        ),
                                        child: Text(
                                          label,
                                          style: TextStyle(
                                            color: selected ? Colors.black : Colors.white70,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Cut Song Start From',
                                  style: TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                                Text(
                                  _djStartOffsetSec <= 0
                                      ? '0s (Beginning)'
                                      : 'From ${_formatCutSec(_djStartOffsetSec)}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 28,
                              child: Slider(
                                value: _djStartOffsetSec.clamp(0.0, 120.0),
                                min: 0.0,
                                max: 120.0,
                                onChanged: (v) {
                                  setModalState(() => _djStartOffsetSec = (v / 5).round() * 5.0);
                                  setState(() {});
                                },
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: startPresets.map((sec) {
                                final active = (_djStartOffsetSec - sec).abs() < 1.0;
                                return InkWell(
                                  onTap: () {
                                    setModalState(() => _djStartOffsetSec = sec);
                                    setState(() {});
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: active ? Colors.white : const Color(0xFF1E1E1E),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: active ? Colors.white : Colors.white12,
                                        width: 0.6,
                                      ),
                                    ),
                                    child: Text(
                                      sec == 0 ? '0s' : '${sec.toInt()}s',
                                      style: TextStyle(
                                        color: active ? Colors.black : Colors.white70,
                                        fontSize: 11,
                                        fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Play Duration Per Cut',
                                  style: TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                                Text(
                                  _djMaxPerSongSec <= 0
                                      ? 'Full Song'
                                      : '${_djMaxPerSongSec.toInt()}s (${_formatCutSec(_djMaxPerSongSec)})',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 28,
                              child: Slider(
                                value: _djMaxPerSongSec.clamp(0.0, 180.0),
                                min: 0.0,
                                max: 180.0,
                                onChanged: (v) {
                                  setModalState(() => _djMaxPerSongSec = (v / 5).round() * 5.0);
                                  setState(() {});
                                },
                              ),
                            ),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: durationPresets.map((sec) {
                                final active = (_djMaxPerSongSec - sec).abs() < 1.0;
                                return InkWell(
                                  onTap: () {
                                    setModalState(() => _djMaxPerSongSec = sec);
                                    setState(() {});
                                  },
                                  borderRadius: BorderRadius.circular(12),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: active ? Colors.white : const Color(0xFF1E1E1E),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: active ? Colors.white : Colors.white12,
                                        width: 0.6,
                                      ),
                                    ),
                                    child: Text(
                                      sec == 0 ? 'Full' : '${sec.toInt()}s',
                                      style: TextStyle(
                                        color: active ? Colors.black : Colors.white70,
                                        fontSize: 11,
                                        fontWeight: active ? FontWeight.w600 : FontWeight.normal,
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFF141414),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white12, width: 0.7),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Sound Loudness, Bass & Beats',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Sound Loudness (Volume)',
                                  style: TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                                Text(
                                  '$_djSoundVolumePct%',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 26,
                              child: Slider(
                                value: _djSoundVolumePct.toDouble().clamp(50.0, 150.0),
                                min: 50.0,
                                max: 150.0,
                                onChanged: (v) {
                                  setModalState(() => _djSoundVolumePct = v.round());
                                  setState(() {});
                                },
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'Bass Boost Level',
                                  style: TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                                Text(
                                  '$_djBassIntensity%',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 26,
                              child: Slider(
                                value: _djBassIntensity.toDouble().clamp(0.0, 100.0),
                                min: 0.0,
                                max: 100.0,
                                onChanged: (v) {
                                  setModalState(() => _djBassIntensity = v.round());
                                  setState(() {});
                                },
                              ),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text(
                                  'DJ Beat / Kick Drop',
                                  style: TextStyle(color: Colors.white70, fontSize: 12),
                                ),
                                Text(
                                  '$_djBeatIntensity%',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            SizedBox(
                              height: 26,
                              child: Slider(
                                value: _djBeatIntensity.toDouble().clamp(0.0, 100.0),
                                min: 0.0,
                                max: 100.0,
                                onChanged: (v) {
                                  setModalState(() => _djBeatIntensity = v.round());
                                  setState(() {});
                                },
                              ),
                            ),
                            const SizedBox(height: 4),
                            const Text(
                              'Transition Crossfade Duration',
                              style: TextStyle(color: Colors.white70, fontSize: 12),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: transOptions.map((sec) {
                                final selected = _djTransitionSec == sec;
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: InkWell(
                                      onTap: () {
                                        setModalState(() => _djTransitionSec = sec);
                                        setState(() {});
                                      },
                                      borderRadius: BorderRadius.circular(8),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 6),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? Colors.white
                                              : const Color(0xFF1E1E1E),
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(
                                            color: selected ? Colors.white : Colors.white12,
                                            width: 0.7,
                                          ),
                                        ),
                                        child: Text(
                                          '${sec}s',
                                          style: TextStyle(
                                            color: selected ? Colors.black : Colors.white70,
                                            fontWeight: FontWeight.w600,
                                            fontSize: 11,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                      if (_songs.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF141414),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.white12, width: 0.7),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Per-Song Custom Cut (Optional)',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              const Text(
                                'Adjust start time & duration for individual songs',
                                style: TextStyle(color: Colors.white54, fontSize: 11),
                              ),
                              const SizedBox(height: 8),
                              ...List.generate(_songs.length, (i) {
                                final s = _songs[i];
                                final key = s.songId ?? '$i';
                                final curStart = _djSongCuts[key]?['start_sec'] ?? _djStartOffsetSec;
                                final curDur = _djSongCuts[key]?['duration_sec'] ?? _djMaxPerSongSec;
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0E0E0E),
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(color: Colors.white10, width: 0.6),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${i + 1}. ${s.audioName ?? "Song"}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                        const SizedBox(height: 4),
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    'Start: ${curStart.toInt()}s',
                                                    style: const TextStyle(
                                                      color: Colors.white70,
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                                  SizedBox(
                                                    height: 24,
                                                    child: Slider(
                                                      value: curStart.clamp(0.0, 120.0),
                                                      min: 0.0,
                                                      max: 120.0,
                                                      onChanged: (v) {
                                                        setModalState(() {
                                                          _djSongCuts[key] = {
                                                            'start_sec': (v / 5).round() * 5.0,
                                                            'duration_sec': curDur,
                                                          };
                                                        });
                                                        setState(() {});
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment: CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    curDur <= 0
                                                        ? 'Play: Full'
                                                        : 'Play: ${curDur.toInt()}s',
                                                    style: const TextStyle(
                                                      color: Colors.white70,
                                                      fontSize: 11,
                                                    ),
                                                  ),
                                                  SizedBox(
                                                    height: 24,
                                                    child: Slider(
                                                      value: curDur.clamp(0.0, 180.0),
                                                      min: 0.0,
                                                      max: 180.0,
                                                      onChanged: (v) {
                                                        setModalState(() {
                                                          _djSongCuts[key] = {
                                                            'start_sec': curStart,
                                                            'duration_sec': (v / 5).round() * 5.0,
                                                          };
                                                        });
                                                        setState(() {});
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              }),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 44,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(22),
                            ),
                          ),
                          onPressed: () async {
                            await _saveDjMixSettings();
                            if (ctx.mounted) Navigator.pop(ctx);
                            _startDjMix();
                          },
                          icon: const Icon(Icons.auto_fix_high, color: Colors.black, size: 18),
                          label: const Text(
                            'SAVE & MIX PLAYLIST',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                              letterSpacing: 0.4,
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        );
      },
    );
  }

  AudioModel _buildMixedAudioModel(String mixUrl) {
    final coverArt = widget.imageUrl.trim().isNotEmpty
        ? widget.imageUrl.trim()
        : (_songs.isNotEmpty ? (_songs.first.imageUrl ?? '') : '');
    return AudioModel(
      songId: 'djmix_${widget.categoryId}',
      audioName: '${widget.title} (DJ Mix)',
      audioUrl: mixUrl,
      categoryName: 'DJ Mix • ${_songs.length} Songs',
      categoryId: widget.categoryId,
      imageUrl: coverArt,
    );
  }

  Future<void> _startDjMix() async {
    if (_isMixingDj || _songs.isEmpty) return;
    setState(() {
      _isMixingDj = true;
      _djMixProgress = 0;
      _djMixStageMessage = 'AI Listening to Songs';
      _djMixEtaSec = null;
    });

    try {
      final coverArt = widget.imageUrl.trim().isNotEmpty
          ? widget.imageUrl.trim()
          : (_songs.isNotEmpty ? (_songs.first.imageUrl ?? '') : '');
      final songPayload = _songs
          .where((s) => s.audioUrl != null && s.audioUrl!.isNotEmpty)
          .map((s) => {
                'song_id': s.songId ?? s.audioName ?? 'song',
                'title': s.audioName ?? 'Song',
                'artist': s.displaySubtitle,
                'audio_url': s.audioUrl ?? '',
                'cover_url': s.imageUrl ?? coverArt,
              })
          .toList();
      final selectedSongIds = songPayload.map((s) => s['song_id'].toString()).toList();

      final createdPl = await DjApiService().createPlaylist(
        name: widget.title,
        coverUrl: coverArt,
        songs: songPayload,
      );

      if (createdPl == null || createdPl['id'] == null) {
        if (mounted) {
          setState(() => _isMixingDj = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not start DJ mix. Please try again.')),
          );
        }
        return;
      }

      final mix = await DjApiService().startPlaylistMix(
        createdPl['id'].toString(),
        mixName: '${widget.title} (DJ Mix)',
        mixStyle: _djMixStyle,
        autoDj: _djAutoMode,
        transitionDuration: _djTransitionSec,
        bassIntensity: _djBassIntensity,
        beatIntensity: _djBeatIntensity,
        startOffsetSec: _djStartOffsetSec,
        maxPerSongSec: _djMaxPerSongSec,
        masterGain: _djSoundVolumePct / 100.0,
        cutsPerSong: _djCutsPerSong,
        songCuts: _djSongCuts,
        selectedSongIds: selectedSongIds,
      );

      if (mix == null || mix['id'] == null) {
        if (mounted) setState(() => _isMixingDj = false);
        return;
      }

      if (mounted) {
        setState(() {
          _djMixProgress = (mix['progress'] as num?)?.toInt() ?? 0;
          final initStage = mix['current_stage']?.toString() ?? '';
          if (initStage.isNotEmpty) {
            _djMixStageMessage = initStage;
          }
          _djMixEtaSec = (mix['eta_seconds'] as num?)?.toInt();
        });
      }

      final String mixId = mix['id'].toString();
      _djMixPollTimer?.cancel();
      _djMixPollTimer = Timer.periodic(const Duration(milliseconds: 1500), (timer) async {
        final statusObj = await DjApiService().getMix(mixId);
        if (!mounted) {
          timer.cancel();
          return;
        }
        if (statusObj != null) {
          final st = statusObj['status']?.toString() ?? 'processing';
          final prog = (statusObj['progress'] as num?)?.toInt() ?? _djMixProgress;
          final liveStage = statusObj['current_stage']?.toString() ?? '';
          final liveMsg = statusObj['status_message']?.toString() ?? '';
          final etaVal = (statusObj['eta_seconds'] as num?)?.toInt();
          setState(() {
            _djMixProgress = prog.clamp(0, 100);
            if (liveStage.isNotEmpty && liveStage != 'Completed') {
              _djMixStageMessage = liveStage;
            } else if (liveMsg.isNotEmpty) {
              _djMixStageMessage = liveMsg;
            }
            _djMixEtaSec = etaVal;
          });
          if (st == 'completed') {
            timer.cancel();
            final mixUrl = statusObj['audio_url']?.toString() ?? '';
            if (mixUrl.isNotEmpty) {
              final prefs = await SharedPreferences.getInstance();
              await prefs.setString('dj_mix_url_${widget.categoryId}', mixUrl);
              if (mounted) {
                setState(() {
                  _isMixingDj = false;
                  _djMixProgress = 100;
                  _djMixedAudioUrl = mixUrl;
                });
                final mixedTrack = _buildMixedAudioModel(mixUrl);
                AudioService().playSongs(
                  [mixedTrack, ..._songs],
                  initialIndex: 0,
                  playlistName: '${widget.title} (DJ Mix)',
                  playlistId: widget.categoryId,
                );
              }
            } else {
              setState(() => _isMixingDj = false);
            }
          } else if (st == 'failed') {
            timer.cancel();
            setState(() => _isMixingDj = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(statusObj['status_message']?.toString() ?? 'Mix failed'),
              ),
            );
          }
        }
      });
    } catch (e) {
      if (mounted) setState(() => _isMixingDj = false);
    }
  }

  @override
  void dispose() {
    _djMixPollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _fetchBlendSongs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      if (token.isEmpty) return;

      final blendId = widget.categoryId.replaceAll('blend_', '');
      final url = Uri.parse('http://aruvi.thirai.net/api/user/blend/$blendId');
      
      final response = await http.get(url, headers: {
        'Authorization': 'Bearer $token',
      });

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data['status'] == true) {
          final List<dynamic> songsData = data['data'] ?? [];
          final latestSongs = songsData.map((s) => AudioModel.fromJson(s)).toList();
          
          if (mounted) {
            setState(() {
              _songs = latestSongs;
            });
            // Update the cached version in Library
            _forceRefreshStorageIfCached();
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to fetch latest blend songs: $e');
    }
  }

  Future<void> _forceRefreshStorageIfCached() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      final category = ArtistCategory(
        categoryId: widget.categoryId,
        categoryName: widget.title,
        categoryImage: widget.imageUrl,
        songs: _songs,
        adapterType: (widget.isArtist || widget.subtitle.toLowerCase() == 'artist') ? 2 : 1,
      );
      final categoryJson = json.encode(category.toJson());

      // Check liked
      final likedListStr = prefs.getStringList('local_liked_playlists_data') ?? [];
      final likedIndex = likedListStr.indexWhere((item) {
        try { return json.decode(item)['categoryId'] == widget.categoryId; } catch (_) { return false; }
      });
      if (likedIndex != -1) {
        likedListStr[likedIndex] = categoryJson;
        await prefs.setStringList('local_liked_playlists_data', likedListStr);
      }

      // Check added
      final addedListStr = prefs.getStringList('local_added_playlists_data') ?? [];
      final addedIndex = addedListStr.indexWhere((item) {
        try { return json.decode(item)['categoryId'] == widget.categoryId; } catch (_) { return false; }
      });
      if (addedIndex != -1) {
        addedListStr[addedIndex] = categoryJson;
        await prefs.setStringList('local_added_playlists_data', addedListStr);
      }
    } catch (e) {
      debugPrint('Failed to force refresh storage: $e');
    }
  }

  Future<void> _fetchRecommendedPlaylists() async {
    try {
      // 1. Check in-memory cache first
      if (PlaylistScreen._cachedCategories.isNotEmpty) {
        if (mounted) {
          setState(() {
            _recommendedPlaylists = _scoreRecommendations(PlaylistScreen._cachedCategories);
          });
        }
        return;
      }

      // 2. Check local SQLite API cache ('api/home') before making any network request
      final cachedHomeJson = await DatabaseService().getApiCache('api/home');
      if (cachedHomeJson != null && cachedHomeJson.isNotEmpty) {
        final data = json.decode(cachedHomeJson);
        final sections = (data['sections'] as List).map((s) => PlaylistSection.fromJson(s)).toList();
        PlaylistScreen.cacheSections(sections);
        if (PlaylistScreen._cachedCategories.isNotEmpty && mounted) {
          setState(() {
            _recommendedPlaylists = _scoreRecommendations(PlaylistScreen._cachedCategories);
          });
          return;
        }
      }

      // 3. Fallback to network only if local cache was empty
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      final response = await http.get(
        Uri.parse('http://aruvi.thirai.net/api/home'),
        headers: {'Authorization': token.startsWith('Bearer') ? token : 'Bearer $token'},
      );
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final sections = (data['sections'] as List).map((s) => PlaylistSection.fromJson(s)).toList();
        PlaylistScreen.cacheSections(sections);
        if (PlaylistScreen._cachedCategories.isNotEmpty && mounted) {
          setState(() {
            _recommendedPlaylists = _scoreRecommendations(PlaylistScreen._cachedCategories);
          });
        }
      }
    } catch (e) {
      debugPrint("Error fetching recommended: $e");
    }
  }

  Future<void> _saveCustomOrder() async {
    final prefs = await SharedPreferences.getInstance();
    final orderList = _songs.map((s) => s.songId ?? '').toList();
    await prefs.setStringList('custom_order_${widget.categoryId}', orderList);
  }

  Future<void> _recordRecentPlay() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      if (token.isNotEmpty) {
        final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
        await http.post(
          Uri.parse('http://aruvi.thirai.net/api/user/recordRecentPlay'),
          headers: {
            'Authorization': authHeader,
            'Content-Type': 'application/json'
          },
          body: json.encode({"categoryId": widget.categoryId}),
        );
      }
    } catch (e) {
      debugPrint('Failed to record recent play to API: $e');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      
      // Save locally
      final category = ArtistCategory(
        categoryId: widget.categoryId,
        categoryName: widget.title,
        categoryImage: widget.imageUrl,
        songs: _songs,
        adapterType: (widget.isArtist || widget.subtitle.toLowerCase() == 'artist') ? 2 : 1,
      );

      final cachedListJson = prefs.getString('offline_recent_playlists');
      List<ArtistCategory> recentList = [];
      if (cachedListJson != null && cachedListJson.isNotEmpty) {
        final decoded = json.decode(cachedListJson) as List;
        recentList = decoded.map((c) => ArtistCategory.fromJson(c)).toList();
      }

      // Remove if already exists
      recentList.removeWhere((c) => c.categoryId == widget.categoryId || c.categoryName == widget.title);

      // Add to front
      recentList.insert(0, category);

      // Keep up to 50 for the full history screen
      if (recentList.length > 50) {
        recentList = recentList.sublist(0, 50);
      }

      await prefs.setString('offline_recent_playlists', json.encode(recentList.map((c) => c.toJson()).toList()));
      AudioService().recentPlaylistsChanged.value++;
    } catch (e) {
      debugPrint('Failed to save recent play locally: $e');
    }
  }

  Future<void> _toggleLike({Offset? burstPosition}) async {
    final bool nextLiked = !_isLiked;
    setState(() {
      _isLiked = nextLiked; // Optimistic UI update
      _likeBounceVersion++;
    });

    if (nextLiked && mounted) {
      Offset? pos = burstPosition;
      if (pos == null) {
        final heartBox =
            _heartButtonKey.currentContext?.findRenderObject() as RenderBox?;
        if (heartBox != null && heartBox.hasSize) {
          pos = heartBox.localToGlobal(
            Offset(heartBox.size.width / 2, heartBox.size.height / 2),
          );
        }
      }
      ReelsFloatingHeartBurst.show(context, globalPosition: pos);
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final likedListStr = prefs.getStringList('local_liked_playlists_data') ?? [];
      
      likedListStr.removeWhere((item) {
        try {
          final decoded = json.decode(item);
          return decoded['categoryId'] == widget.categoryId;
        } catch (e) {
          return false;
        }
      });

      if (_isLiked) {
        final category = ArtistCategory(
          categoryId: widget.categoryId,
          categoryName: widget.title,
          categoryImage: widget.imageUrl,
          songs: _songs,
          adapterType: (widget.isArtist || widget.subtitle.toLowerCase() == 'artist') ? 2 : 1,
        );
        likedListStr.add(json.encode(category.toJson()));
      }
      
      await prefs.setStringList('local_liked_playlists_data', likedListStr);
    } catch (e) {
      debugPrint('Failed to toggle like locally: $e');
      if (mounted) {
        setState(() {
          _isLiked = !_isLiked;
        });
      }
    }
  }

  Future<void> _togglePlaylist() async {
    setState(() {
      _isAddedToPlaylist = !_isAddedToPlaylist; // Optimistic UI update
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      final addedListStr = prefs.getStringList('local_added_playlists_data') ?? [];
      
      addedListStr.removeWhere((item) {
        try {
          final decoded = json.decode(item);
          return decoded['categoryId'] == widget.categoryId;
        } catch (e) {
          return false;
        }
      });

      if (_isAddedToPlaylist) {
        final category = ArtistCategory(
          categoryId: widget.categoryId,
          categoryName: widget.title,
          categoryImage: widget.imageUrl,
          songs: _songs,
          adapterType: (widget.isArtist || widget.subtitle.toLowerCase() == 'artist') ? 2 : 1,
        );
        addedListStr.add(json.encode(category.toJson()));
      }
      
      await prefs.setStringList('local_added_playlists_data', addedListStr);
    } catch (e) {
      debugPrint('Failed to toggle playlist status locally: $e');
      if (mounted) {
        setState(() {
          _isAddedToPlaylist = !_isAddedToPlaylist;
        });
      }
    }
  }

  Future<void> _refreshStorageWithNewSongs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      
      final category = ArtistCategory(
        categoryId: widget.categoryId,
        categoryName: widget.title,
        categoryImage: widget.imageUrl,
        songs: _songs,
        adapterType: (widget.isArtist || widget.subtitle.toLowerCase() == 'artist') ? 2 : 1,
      );
      final categoryJson = json.encode(category.toJson());

      if (_isLiked) {
        final likedListStr = prefs.getStringList('local_liked_playlists_data') ?? [];
        likedListStr.removeWhere((item) {
          try { return json.decode(item)['categoryId'] == widget.categoryId; } catch (_) { return false; }
        });
        likedListStr.add(categoryJson);
        await prefs.setStringList('local_liked_playlists_data', likedListStr);
      }

      if (_isAddedToPlaylist) {
        final addedListStr = prefs.getStringList('local_added_playlists_data') ?? [];
        addedListStr.removeWhere((item) {
          try { return json.decode(item)['categoryId'] == widget.categoryId; } catch (_) { return false; }
        });
        addedListStr.add(categoryJson);
        await prefs.setStringList('local_added_playlists_data', addedListStr);
      }
    } catch (e) {
      debugPrint('Failed to refresh storage: $e');
    }
  }

  Widget _buildIconButton(IconData icon, VoidCallback onTap) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white70, width: 1),
      ),
      child: IconButton(
        icon: Icon(icon, color: Colors.white, size: 20),
        onPressed: onTap,
        padding: const EdgeInsets.all(8),
        constraints: const BoxConstraints(),
      ),
    );
  }

  void _sharePlaylist() {
    final effectiveShareId = (_isPublished &&
            _publishedCategoryId != null &&
            _publishedCategoryId!.isNotEmpty)
        ? _publishedCategoryId!
        : widget.categoryId;
    final playlistLink = DeepLinkService.buildPlaylistLink(
      categoryId: effectiveShareId,
      title: widget.title,
      imageUrl: widget.imageUrl,
    );
    SharePlus.instance.share(
      ShareParams(
        text: 'Check out the playlist "${widget.title}" on Aruvi:\n$playlistLink',
      ),
    );
  }

  Future<void> _checkPublishStatusFromServer() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      if (token.isEmpty) return;
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';

      final bool isLocalKey = widget.categoryId.startsWith('custom_') ||
          widget.categoryId.startsWith('dj_') ||
          widget.categoryId.startsWith('cat_playlist_');
      final queryParams = <String, String>{
        'categoryId': widget.categoryId,
        if (isLocalKey) 'clientPlaylistKey': widget.categoryId,
      };
      final uri = Uri.parse('http://aruvi.thirai.net/api/playlist/publish-status')
          .replace(queryParameters: queryParams);

      final response = await http.get(uri, headers: {'Authorization': authHeader});
      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        if (data is Map && data['status'] == true) {
          final bool isOwner = data['isOwner'] == true;
          final bool isPub = data['isPublished'] == true;
          final String? pubCatId = data['publishedCategoryId']?.toString();
          final String? serverKey = data['clientPlaylistKey']?.toString();

          if (isOwner) {
            final effectiveKey = (serverKey != null && serverKey.isNotEmpty)
                ? serverKey
                : _clientPlaylistKey;
            await prefs.setBool('published_playlist_$effectiveKey', isPub);
            if (pubCatId != null && pubCatId.isNotEmpty) {
              await prefs.setString('published_cat_id_$effectiveKey', pubCatId);
            }
            if (mounted) {
              setState(() {
                _canPublishPlaylist = true;
                _isPublished = isPub;
                _publishedCategoryId = pubCatId;
                if (effectiveKey.isNotEmpty) {
                  _clientPlaylistKey = effectiveKey;
                }
              });
              WidgetsBinding.instance.addPostFrameCallback((_) {
                _measureAnchorTop();
              });
            }
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to check publish status: $e');
    }
  }

  Future<void> _togglePublishPlaylist(bool nextPublished) async {
    if (_isTogglingPublish) return;

    if (nextPublished && _songs.isEmpty) {
      ScaffoldMessenger.of(context).clearSnackBars();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please add at least 1 song before publishing this playlist.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('access_token') ?? '';
    if (token.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please log in to publish your playlist.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    setState(() {
      _isPublished = nextPublished;
      _isTogglingPublish = true;
    });

    if (nextPublished) {
      await _syncPublishToBackend(showFeedback: true);
    } else {
      try {
        final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
        final keyToUse = _clientPlaylistKey.isNotEmpty ? _clientPlaylistKey : widget.categoryId;
        final response = await http.post(
          Uri.parse('http://aruvi.thirai.net/api/playlist/unpublish'),
          headers: {
            'Authorization': authHeader,
            'Content-Type': 'application/json',
          },
          body: json.encode({
            'clientPlaylistKey': keyToUse,
            'categoryId': _publishedCategoryId ?? widget.categoryId,
          }),
        );

        if (response.statusCode == 200) {
          await prefs.setBool('published_playlist_$keyToUse', false);
          await prefs.setBool('published_playlist_${widget.categoryId}', false);
          await DatabaseService().clearPublishedFeedCaches();
          PlaylistScreen.communityPlaylistsChanged.value++;

          if (mounted) {
            setState(() {
              _isPublished = false;
              _isTogglingPublish = false;
            });
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Playlist unpublished (visible only to you)'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        } else {
          throw Exception('HTTP ${response.statusCode}');
        }
      } catch (e) {
        debugPrint('Failed to unpublish playlist: $e');
        if (mounted) {
          setState(() {
            _isPublished = true;
            _isTogglingPublish = false;
          });
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to unpublish playlist. Please try again.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }
  }

  Future<void> _syncPublishToBackend({bool showFeedback = false}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('access_token') ?? '';
      if (token.isEmpty) {
        if (mounted) setState(() => _isTogglingPublish = false);
        return;
      }
      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
      final keyToUse = _clientPlaylistKey.isNotEmpty ? _clientPlaylistKey : widget.categoryId;
      final songIds = _songs
          .map((s) => s.songId)
          .where((id) => id != null && id.trim().isNotEmpty)
          .cast<String>()
          .toList();
      final audioUrls = _songs
          .map((s) => s.audioUrl)
          .where((u) => u != null && u.trim().isNotEmpty)
          .cast<String>()
          .toList();
      final fallbackImage = widget.imageUrl.trim().isNotEmpty
          ? widget.imageUrl.trim()
          : (_songs.isNotEmpty ? (_songs.first.imageUrl ?? '') : '');

      http.Response response;
      final hasLocalCover = _localPlaylistCoverPath.isNotEmpty &&
          File(_localPlaylistCoverPath).existsSync() &&
          fallbackImage.isEmpty;

      if (hasLocalCover) {
        final req = http.MultipartRequest(
          'POST',
          Uri.parse('http://aruvi.thirai.net/api/playlist/publish'),
        );
        req.headers['Authorization'] = authHeader;
        req.fields['clientPlaylistKey'] = keyToUse;
        req.fields['categoryId'] = _publishedCategoryId ?? widget.categoryId;
        req.fields['title'] = widget.title;
        req.fields['songIds'] = json.encode(songIds);
        req.fields['audioUrls'] = json.encode(audioUrls);
        req.files.add(await http.MultipartFile.fromPath('image', _localPlaylistCoverPath));
        final streamed = await req.send();
        response = await http.Response.fromStream(streamed);
      } else {
        response = await http.post(
          Uri.parse('http://aruvi.thirai.net/api/playlist/publish'),
          headers: {
            'Authorization': authHeader,
            'Content-Type': 'application/json',
          },
          body: json.encode({
            'clientPlaylistKey': keyToUse,
            'categoryId': _publishedCategoryId ?? widget.categoryId,
            'title': widget.title,
            'imageUrl': fallbackImage,
            'songIds': songIds,
            'audioUrls': audioUrls,
          }),
        );
      }

      final data = json.decode(response.body);
      if (response.statusCode == 200 && data is Map && data['status'] == true) {
        final pubCatId = data['publishedCategoryId']?.toString();
        await prefs.setBool('published_playlist_$keyToUse', true);
        await prefs.setBool('published_playlist_${widget.categoryId}', true);
        if (pubCatId != null && pubCatId.isNotEmpty) {
          await prefs.setString('published_cat_id_$keyToUse', pubCatId);
          await prefs.setString('published_cat_id_${widget.categoryId}', pubCatId);
        }
        await DatabaseService().clearPublishedFeedCaches();
        PlaylistScreen.communityPlaylistsChanged.value++;

        if (mounted) {
          setState(() {
            _isPublished = true;
            _publishedCategoryId = pubCatId ?? _publishedCategoryId;
            _isTogglingPublish = false;
          });
          if (showFeedback) {
            ScaffoldMessenger.of(context).clearSnackBars();
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Playlist published! Now visible to all users.'),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        }
      } else {
        final errMsg = (data is Map ? data['message']?.toString() : null) ??
            'Failed to publish playlist.';
        if (mounted) {
          setState(() {
            if (showFeedback) _isPublished = false;
            _isTogglingPublish = false;
          });
          if (showFeedback) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(errMsg),
                behavior: SnackBarBehavior.floating,
              ),
            );
          }
        }
      }
    } catch (e) {
      debugPrint('Failed to publish playlist: $e');
      if (mounted) {
        setState(() {
          if (showFeedback) _isPublished = false;
          _isTogglingPublish = false;
        });
        if (showFeedback) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Failed to publish playlist. Check your connection.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }
  }

  Widget _buildPublishSwitch() {
    return Container(
      padding: const EdgeInsets.only(left: 10, right: 4, top: 2, bottom: 2),
      decoration: BoxDecoration(
        color: _isPublished
            ? const Color(0xFFEB1C24).withOpacity(0.16)
            : Colors.white.withOpacity(0.08),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _isPublished
              ? const Color(0xFFEB1C24).withOpacity(0.70)
              : Colors.white24,
          width: 1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_isTogglingPublish) ...[
            const SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: Color(0xFFEB1C24),
              ),
            ),
            const SizedBox(width: 6),
          ] else ...[
            Icon(
              _isPublished ? Icons.public : Icons.lock_outline,
              size: 14,
              color: _isPublished ? const Color(0xFFEB1C24) : Colors.white70,
            ),
            const SizedBox(width: 5),
          ],
          Text(
            _isPublished ? 'Published' : 'Publish',
            style: TextStyle(
              color: _isPublished ? Colors.white : Colors.white70,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 2),
          SizedBox(
            height: 26,
            width: 40,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Switch(
                value: _isPublished,
                activeColor: Colors.white,
                activeTrackColor: const Color(0xFFEB1C24),
                inactiveThumbColor: Colors.white70,
                inactiveTrackColor: Colors.white24,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                onChanged: _isTogglingPublish ? null : _togglePublishPlaylist,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final double statusBarHeight = MediaQuery.of(context).padding.top;
    // Minimum Y position: Play button straddles the bottom edge of the pinned app bar by 50%
    final double minPlayBtnTop = statusBarHeight + kToolbarHeight - 28.0;

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      body: Stack(
        key: _stackKey,
        children: [
          CustomScrollView(
        controller: _scrollController,
        slivers: [
          // Collapsing App Bar with Gradient
          SliverAppBar(
            pinned: true,
            elevation: 0,
            scrolledUnderElevation: 0,
            surfaceTintColor: Colors.transparent,
            backgroundColor: _dominantColor,
            expandedHeight: 320.0,
            leading: IconButton(
              icon: const Icon(Icons.arrow_back, color: Colors.white, size: 28),
              onPressed: () => Navigator.pop(context),
            ),
            title: AnimatedOpacity(
              opacity: _showTitleInAppBar ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 200),
              child: Text(
                widget.title,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 18,
                ),
              ),
            ),


            flexibleSpace: FlexibleSpaceBar(
              collapseMode: CollapseMode.pin,
              background: RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _scrollController,
                  builder: (context, child) {
                    const double expandedHeight = 320.0;
                    final double collapsedHeight = kToolbarHeight + statusBarHeight;
                    final double offset = _scrollController.hasClients ? _scrollController.offset : 0.0;
                    // progress: 1.0 = fully expanded, 0.0 = fully collapsed
                    final double progress = (1.0 - offset / (expandedHeight - kToolbarHeight)).clamp(0.0, 1.0);

                    final double imageSize = 185.0 * progress;
                    final double opacity = (progress * 1.5).clamp(0.0, 1.0);

                    return AnimatedContainer(
                      duration: const Duration(milliseconds: 250),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            _dominantColor,
                            Color.lerp(_dominantColor, _dominantColor.withOpacity(0.5), progress)!,
                            Color.lerp(_dominantColor, const Color(0xFF121212), progress)!,
                          ],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.0, 0.5, 1.0],
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          // Search bar
                          if (progress > 0.05)
                            Positioned(
                              top: collapsedHeight + 8,
                              left: 20,
                              right: 20,
                              child: Opacity(
                                opacity: (progress * 2).clamp(0.0, 1.0),
                                child: GestureDetector(
                                  onTap: () {
                                    Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (context) => PlaylistSearchScreen(
                                          songs: _songs,
                                          title: widget.title,
                                        ),
                                      ),
                                    );
                                  },
                                  child: Container(
                                    height: 40,
                                    decoration: BoxDecoration(
                                      color: Colors.white.withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Row(
                                      children: [
                                        const SizedBox(width: 15),
                                        Icon(Icons.search, color: Colors.white.withOpacity(0.7), size: 20),
                                        const SizedBox(width: 10),
                                        Text(
                                          "Find on this page",
                                          style: TextStyle(
                                            color: Colors.white.withOpacity(0.7),
                                            fontSize: 14,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          // Album art — centered, shrinks and fades as bar collapses
                          if (imageSize > 5)
                            Positioned(
                              bottom: 20,
                              left: 0,
                              right: 0,
                              child: Opacity(
                                opacity: opacity,
                                child: Center(
                                  child: GestureDetector(
                                    onDoubleTapDown: (details) {
                                      _lastAlbumDoubleTapGlobalPos =
                                          details.globalPosition;
                                    },
                                    onDoubleTap: () {
                                      if (_isLoadingLike) return;
                                      if (!_isLiked) {
                                        _toggleLike(
                                          burstPosition:
                                              _lastAlbumDoubleTapGlobalPos,
                                        );
                                      } else {
                                        setState(() {
                                          _likeBounceVersion++;
                                        });
                                        ReelsFloatingHeartBurst.show(
                                          context,
                                          globalPosition:
                                              _lastAlbumDoubleTapGlobalPos,
                                        );
                                      }
                                    },
                                    child: Container(
                                      width: imageSize,
                                      height: imageSize,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF2B2B2B),
                                        borderRadius: BorderRadius.circular(12),
                                        boxShadow: [
                                          BoxShadow(
                                            color: Colors.black.withOpacity(0.4),
                                            blurRadius: 12,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: _localPlaylistCoverPath.isNotEmpty
                                          ? ClipRRect(
                                              borderRadius: BorderRadius.circular(12),
                                              child: Image.file(
                                                File(_localPlaylistCoverPath),
                                                fit: BoxFit.cover,
                                                errorBuilder: (context, error, stackTrace) => Icon(
                                                  Icons.movie_creation_outlined,
                                                  size: imageSize * 0.4,
                                                  color: Colors.white24,
                                                ),
                                              ),
                                            )
                                          : (widget.imageUrl.isNotEmpty
                                              ? ClipRRect(
                                                  borderRadius: BorderRadius.circular(12),
                                                  child: CachedNetworkImage(
                                                    imageUrl: SafeNetworkImage.normalizeUrl(widget.imageUrl),
                                                    fit: BoxFit.cover,
                                                    fadeInDuration: Duration.zero,
                                                    fadeOutDuration: Duration.zero,
                                                    errorWidget: (context, url, error) => Icon(
                                                      Icons.movie_creation_outlined,
                                                      size: imageSize * 0.4,
                                                      color: Colors.white24,
                                                    ),
                                                  ),
                                                )
                                              : Icon(
                                                  Icons.movie_creation_outlined,
                                                  size: imageSize * 0.4,
                                                  color: Colors.white24,
                                                )),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),



          
          // Header Texts and Actions
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 10.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: AnimatedBuilder(
                          animation: AudioService().songOrStateChanged,
                          builder: (context, child) {
                            final audioService = AudioService();
                            final isThisPlaylistActive = _songs.isNotEmpty &&
                                audioService.currentSong != null &&
                                _songs.any((s) => s.audioUrl == audioService.currentSong!.audioUrl);

                            return Text(
                              widget.title,
                              style: TextStyle(
                                color: isThisPlaylistActive ? const Color(0xFFEB1C24) : Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            );
                          },
                        ),
                      ),
                      if (_canPublishPlaylist) ...[
                        const SizedBox(width: 12),
                        _buildPublishSwitch(),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  Builder(
                    builder: (context) {
                      final firstSong = _songs.isNotEmpty ? _songs.first : null;
                      final details = [
                        firstSong?.musicDirector,
                        firstSong?.actorName,
                        firstSong?.movieName,
                      ].where((s) => s != null && s.trim().isNotEmpty).join(' • ');

                      final detailText = details.isNotEmpty
                          ? details
                          : (widget.isLocal ? '${_songs.length} Songs' : widget.subtitle);

                      return Text(
                        detailText,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.7),
                          fontSize: 14,
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 20),
                  // Action row — scrolls naturally under the app bar while the overlay Play button glides over it
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AnimatedBuilder(
                        animation: DownloadService(),
                        builder: (context, child) {
                          final isDownloading = DownloadService().isDownloading(widget.categoryId);
                          if (isDownloading) {
                            final double progress = DownloadService().getProgress(widget.categoryId);
                            final int percent = (progress * 100).clamp(1, 100).toInt();
                            return Container(
                              margin: const EdgeInsets.only(right: 8.0),
                              width: 38,
                              height: 38,
                              child: Stack(
                                alignment: Alignment.center,
                                children: [
                                  SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: CircularProgressIndicator(
                                      value: progress.clamp(0.03, 1.0),
                                      backgroundColor: Colors.white24,
                                      color: const Color(0xFFEB1C24),
                                      strokeWidth: 2.6,
                                    ),
                                  ),
                                  Text(
                                    '$percent%',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }
                          
                          // Fast reactive in-memory check via DownloadService().downloadedSongIds
                          final isAllDownloaded = MonetizationService().canDownload &&
                              _songs.isNotEmpty &&
                              _songs.every((s) => s.songId != null && DownloadService().isSongDownloaded(s.songId));
                          if (isAllDownloaded) {
                            return _buildIconButton(Icons.download_done, () {});
                          }
                          return _buildIconButton(Icons.download_outlined, () async {
                            final monetization = MonetizationService();
                            if (!monetization.canDownload) {
                              monetization.showRestrictionSheet(context, isForDownload: true);
                              return;
                            }
                            final ok = await DownloadService().downloadPlaylist(
                              widget.categoryId,
                              widget.title,
                              _songs,
                            );
                            if (ok && mounted) {
                              final allDownloaded = await DownloadService().refreshDownloadedSongIds();
                              if (mounted) {
                                setState(() {
                                  _downloadedSongIds = Set<String>.from(allDownloaded);
                                });
                              }
                            }
                          });
                        }
                      ),

                      _buildIconButton(Icons.reply, _sharePlaylist),
                      if (widget.subtitle.toLowerCase() != 'artist' && !widget.isArtist) ...[
                        _buildIconButton(
                          _isLoadingPlaylistStatus ? Icons.add : (_isAddedToPlaylist ? Icons.check : Icons.add),
                          _isLoadingPlaylistStatus ? () {} : _togglePlaylist,
                        ),
                      ],
                      const SizedBox(width: 5),
                      IconButton(
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                        icon: const Icon(Icons.more_vert, color: Colors.white, size: 24),
                        onPressed: () {
                          AruviCodeUtils.lastGeneratedSong = null;
                          showModalBottomSheet(
                            context: context,
                            backgroundColor: Colors.transparent,
                            isScrollControlled: true,
                            useRootNavigator: true,
                            builder: (context) => AruviCodeGeneratorSheet(
                              categoryId: widget.categoryId,
                              title: widget.title,
                              imageUrl: widget.imageUrl,
                            ),
                          );
                        },
                      ),
                      const Spacer(),
                        if (widget.subtitle.toLowerCase() == 'artist' || widget.isArtist)
                          GestureDetector(
                            onTap: _isLoadingLike ? null : _toggleLike,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                              decoration: BoxDecoration(
                                color: _isLiked ? Colors.transparent : Colors.white,
                                border: Border.all(color: Colors.white),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Text(
                                _isLiked ? 'Following' : 'Follow',
                                style: TextStyle(
                                  color: _isLiked ? Colors.white : Colors.black,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          )
                        else
                          IconButton(
                            key: _heartButtonKey,
                            icon: ReelsLikeHeartBounceIcon(
                              isLiked: !_isLoadingLike && _isLiked,
                              bounceVersion: _likeBounceVersion,
                              size: 28,
                              unlikedColor: _isLoadingLike ? Colors.white54 : Colors.white,
                            ),
                            onPressed: _isLoadingLike ? null : () => _toggleLike(),
                          ),
                      const SizedBox(width: 4),
                      // Invisible 56x56 anchor slot for the scroll-linked Play button overlay
                      SizedBox(
                        key: _playButtonAnchorKey,
                        width: 56,
                        height: 56,
                      ),
                    ],
                  ),
                  if (_isDj) ...[
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 46,
                            child: ElevatedButton.icon(
                              onPressed: (_isMixingDj || _songs.isEmpty) ? null : _startDjMix,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFFEB1C24),
                                disabledBackgroundColor: const Color(0xFFEB1C24).withOpacity(0.55),
                                foregroundColor: Colors.white,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(24),
                                ),
                              ),
                              icon: _isMixingDj
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.auto_fix_high, color: Colors.white, size: 20),
                              label: Text(
                                _isMixingDj
                                    ? '$_djMixStageMessage... $_djMixProgress%'
                                    : (_djMixedAudioUrl != null && _djMixedAudioUrl!.isNotEmpty
                                        ? 'AI GENERATE DJ MIX AGAIN'
                                        : 'AI GENERATE DJ MIX'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.4,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        InkWell(
                          onTap: _openDjMixSettingsSheet,
                          borderRadius: BorderRadius.circular(23),
                          child: Container(
                            width: 46,
                            height: 46,
                            decoration: BoxDecoration(
                              color: const Color(0xFF222222),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white24),
                            ),
                            child: const Icon(Icons.tune, color: Colors.white, size: 20),
                          ),
                        ),
                      ],
                    ),
                    if (_isMixingDj) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: (_djMixProgress / 100.0).clamp(0.0, 1.0),
                          minHeight: 2.0,
                          backgroundColor: Colors.white12,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Expanded(
                            child: Text(
                              _djMixStageMessage,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 11.5,
                              ),
                            ),
                          ),
                          Text(
                            _djMixEtaSec != null && _djMixEtaSec! > 0
                                ? '$_djMixProgress% • ~${_djMixEtaSec}s left'
                                : '$_djMixProgress%',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ],
                    if (_djMixedAudioUrl != null && _djMixedAudioUrl!.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Builder(
                        builder: (context) {
                          final mixedTrack = _buildMixedAudioModel(_djMixedAudioUrl!);
                          final coverArt = widget.imageUrl.trim().isNotEmpty
                              ? widget.imageUrl.trim()
                              : (_songs.isNotEmpty ? (_songs.first.imageUrl ?? '') : '');
                          return ListTile(
                            contentPadding: const EdgeInsets.symmetric(horizontal: 0, vertical: 4),
                            leading: Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                color: const Color(0xFF2A2A2A),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  if (_localPlaylistCoverPath.isNotEmpty)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.file(
                                        File(_localPlaylistCoverPath),
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, __, ___) => const Icon(
                                          Icons.movie_creation_outlined,
                                          color: Colors.white24,
                                        ),
                                      ),
                                    )
                                  else if (coverArt.isNotEmpty)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: SafeNetworkImage(
                                        url: coverArt,
                                        fit: BoxFit.cover,
                                      ),
                                    )
                                  else
                                    const Icon(
                                      Icons.movie_creation_outlined,
                                      color: Colors.white24,
                                    ),
                                  AnimatedBuilder(
                                    animation: AudioService().songOrStateChanged,
                                    builder: (context, _) {
                                      if (!AudioService().isSongLoading(mixedTrack)) {
                                        return const SizedBox.shrink();
                                      }
                                      return Container(
                                        decoration: BoxDecoration(
                                          color: Colors.black.withOpacity(0.45),
                                          borderRadius: BorderRadius.circular(8),
                                        ),
                                        alignment: Alignment.center,
                                        child: const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2.0,
                                            color: Color(0xFFEB1C24),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                            title: AnimatedBuilder(
                              animation: AudioService().songOrStateChanged,
                              builder: (context, _) {
                                final isPlayingMix =
                                    AudioService().currentSong?.audioUrl == _djMixedAudioUrl;
                                return Text(
                                  mixedTrack.audioName ?? '${widget.title} (DJ Mix)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: isPlayingMix
                                        ? const Color(0xFFEB1C24)
                                        : Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w500,
                                  ),
                                );
                              },
                            ),
                            subtitle: Padding(
                              padding: const EdgeInsets.only(top: 4.0),
                              child: Text(
                                mixedTrack.displaySubtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.6),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            trailing: IconButton(
                              icon: const Icon(Icons.more_vert, color: Colors.white54, size: 20),
                              onPressed: () {
                                showModalBottomSheet(
                                  context: context,
                                  backgroundColor: Colors.transparent,
                                  isScrollControlled: true,
                                  useRootNavigator: true,
                                  builder: (context) => SongOptionsSheet(song: mixedTrack),
                                );
                              },
                            ),
                            onTap: () {
                              AudioService().playSongs(
                                [mixedTrack, ..._songs],
                                initialIndex: 0,
                                playlistName: '${widget.title} (DJ Mix)',
                                playlistId: widget.categoryId,
                              );
                            },
                          );
                        },
                      ),
                    ],
                  ],
                  const SizedBox(height: 20),
                ],
              ),
            ),
          ),

          // Songs List
          if (widget.isCustomPlaylist && _songs.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Padding(
                padding: const EdgeInsets.only(top: 40.0, bottom: 40.0),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.music_note, color: Colors.white24, size: 64),
                    const SizedBox(height: 16),
                    const Text(
                      "It's a bit empty here...",
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      "Let's find some songs for your playlist",
                      style: TextStyle(color: Colors.white54, fontSize: 14),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                      ),
                      onPressed: () async {
                        final result = await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => SelectSongsScreen(
                              playlistId: widget.categoryId,
                              playlistName: widget.title,
                            ),
                          ),
                        );
                        if (result == true) {
                          final updatedSongs = await DatabaseService().getCustomPlaylistSongs(widget.categoryId);
                          if (mounted) {
                            setState(() {
                              _songs = updatedSongs;
                            });
                            _refreshStorageWithNewSongs();
                            if (_isPublished) {
                              _syncPublishToBackend(showFeedback: false);
                            }
                          }
                        }
                      },
                      child: const Text('Add Songs', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverReorderableList(
              itemBuilder: (context, index) {
              final song = _songs[index];
              return ReorderableDelayedDragStartListener(
                key: ValueKey(song.songId ?? index.toString()),
                index: index,
                child: RepaintBoundary(
                  child: Dismissible(
                    key: Key('swipe_queue_${song.songId ?? index}'),
                    direction: DismissDirection.startToEnd,
                    dismissThresholds: const {
                      DismissDirection.startToEnd: 0.25,
                    },
                    background: Container(
                      color: const Color(0xFF1DB954),
                      alignment: Alignment.centerLeft,
                      padding: const EdgeInsets.only(left: 20.0),
                      child: const Icon(Icons.playlist_add, color: Colors.white, size: 30),
                    ),
                    confirmDismiss: (direction) async {
                      AudioService().addToQueue(song);
                      ScaffoldMessenger.of(context).clearSnackBars();
                      MainActivity.triggerQueueAddedBanner();
                      return false;
                    },
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                      leading: Container(
                        width: 50,
                        height: 50,
                        decoration: BoxDecoration(
                          color: const Color(0xFF2A2A2A),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Builder(
                              builder: (context) {
                                String localPath = '';
                                if (song.songId != null && _localSongCoverPaths.containsKey(song.songId)) {
                                  localPath = _localSongCoverPaths[song.songId]!;
                                } else if (_localPlaylistCoverPath.isNotEmpty) {
                                  localPath = _localPlaylistCoverPath;
                                }
                                
                                if (localPath.isNotEmpty) {
                                  return ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.file(
                                      File(localPath), 
                                      fit: BoxFit.cover,
                                      errorBuilder: (context, error, stackTrace) => const Icon(Icons.movie_creation_outlined, color: Colors.white24),
                                    ),
                                  );
                                }
                                final imgUrl = (song.imageUrl != null && song.imageUrl!.trim().isNotEmpty)
                                    ? song.imageUrl!.trim()
                                    : widget.imageUrl.trim();
                                if (imgUrl.isNotEmpty) {
                                  return ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: SafeNetworkImage(
                                      url: imgUrl,
                                      fit: BoxFit.cover,
                                    ),
                                  );
                                }
                                return const Icon(Icons.movie_creation_outlined, color: Colors.white24);
                              }
                            ),
                            AnimatedBuilder(
                              animation: AudioService().songOrStateChanged,
                              builder: (context, _) {
                                if (!AudioService().isSongLoading(song)) {
                                  return const SizedBox.shrink();
                                }
                                return Container(
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.45),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  alignment: Alignment.center,
                                  child: const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.0,
                                      color: Color(0xFFEB1C24),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      title: AnimatedBuilder(
                        animation: AudioService().songOrStateChanged,
                        builder: (context, child) {
                          final isPlaying = AudioService().currentSong?.audioUrl == song.audioUrl;
                          return Text(
                            song.audioName ?? 'Unknown Song',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isPlaying ? const Color(0xFFEB1C24) : Colors.white,
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          );
                        }
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4.0),
                        child: Text(
                          song.displaySubtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.6),
                            fontSize: 13,
                          ),
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AnimatedBuilder(
                            animation: DownloadService(),
                            builder: (context, _) {
                              final String? sid = song.songId;
                              if (sid == null || sid.isEmpty) {
                                return const SizedBox.shrink();
                              }
                              if (DownloadService().isSingleDownloading(sid)) {
                                final double prog = DownloadService().getSingleProgress(sid);
                                return Padding(
                                  padding: const EdgeInsets.only(right: 8.0),
                                  child: SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      value: prog.clamp(0.05, 1.0),
                                      backgroundColor: Colors.white24,
                                      color: const Color(0xFFEB1C24),
                                      strokeWidth: 2.0,
                                    ),
                                  ),
                                );
                              }
                              if (DownloadService().isSongDownloaded(sid)) {
                                return const Padding(
                                  padding: EdgeInsets.only(right: 8.0),
                                  child: Icon(Icons.download_done, color: Color(0xFFEB1C24), size: 18),
                                );
                              }
                              return const SizedBox.shrink();
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.more_vert, color: Colors.white54, size: 20),
                            onPressed: () {
                              showModalBottomSheet(
                                context: context,
                                backgroundColor: Colors.transparent,
                                isScrollControlled: true,
                                useRootNavigator: true,
                                builder: (context) => SongOptionsSheet(song: song),
                              );
                            },
                          ),
                        ],
                      ),
                      onTap: () {
                        AudioService().playSongs(
                          _songs,
                          initialIndex: index,
                          playlistName: widget.title,
                          playlistId: widget.categoryId,
                        );
                      },
                    ),
                  ),
                ),
              );
            },
            itemCount: _songs.length,
            onReorder: (int oldIndex, int newIndex) {
              setState(() {
                if (oldIndex < newIndex) {
                  newIndex -= 1;
                }
                final AudioModel item = _songs.removeAt(oldIndex);
                _songs.insert(newIndex, item);
                
                // Save this new order to SharedPreferences
                _saveCustomOrder();
              });
              if (_isPublished) {
                _syncPublishToBackend(showFeedback: false);
              }
            },
          ),
          
          // Bottom padding / Recommended
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.isCustomPlaylist && _songs.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 20.0),
                    child: InkWell(
                      onTap: () async {
                        final result = await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => SelectSongsScreen(
                              playlistId: widget.categoryId,
                              playlistName: widget.title,
                            ),
                          ),
                        );
                        if (result == true) {
                          final updatedSongs = await DatabaseService().getCustomPlaylistSongs(widget.categoryId);
                          if (mounted) {
                            setState(() {
                              _songs = updatedSongs;
                            });
                            _refreshStorageWithNewSongs();
                            if (_isPublished) {
                              _syncPublishToBackend(showFeedback: false);
                            }
                          }
                        }
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white24),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.add, color: Colors.white, size: 20),
                            SizedBox(width: 8),
                            Text(
                              'Add songs',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                if (_recommendedPlaylists != null && _recommendedPlaylists!.isNotEmpty) ...[
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 20, 20, 10),
                    child: Text(
                      'More like this',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                  ),
                  SizedBox(
                    height: 180,
                    child: ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      scrollDirection: Axis.horizontal,
                      itemCount: _recommendedPlaylists!.length,
                      itemBuilder: (context, index) {
                        final category = _recommendedPlaylists![index];
                        return GestureDetector(
                          onTapDown: (_) => PaletteCache.warmUp(category.categoryImage),
                          onTap: () {
                            Navigator.pushReplacement(
                              context,
                              MaterialPageRoute(
                                builder: (context) => PlaylistScreen(
                                  title: category.categoryName ?? 'Unknown',
                                  subtitle: category.songs.isNotEmpty ? '${category.songs.length} Songs' : 'Playlist',
                                  imageUrl: category.categoryImage ?? '',
                                  categoryId: category.categoryId ?? '',
                                  songs: category.songs,
                                ),
                              ),
                            );
                          },
                          child: Container(
                            width: 135,
                            margin: const EdgeInsets.only(right: 15),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: SizedBox(
                                    width: 135,
                                    height: 135,
                                    child: category.categoryImage != null && category.categoryImage!.isNotEmpty
                                        ? SafeNetworkImage(
                                            url: category.categoryImage!,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(color: const Color(0xFF2B2B2B)),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  category.categoryName ?? 'Unknown',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 170),
              ],
            ),
          ),
        ],
      ), // END CustomScrollView

          // Spotify-style scroll-linked floating Play button in overlay layer above SliverAppBar:
          // Moves 1:1 with the Action Row as the other icons scroll UNDER the header,
          // and clamps OVER the bottom edge of the pinned header (50% on header, 50% below).
          AnimatedBuilder(
            animation: _scrollController,
            child: RepaintBoundary(
              child: AnimatedBuilder(
                animation: Listenable.merge([
                  AudioService().songOrStateChanged,
                  ListenTogetherService(),
                ]),
                builder: (context, child) {
                  final audioService = AudioService();
                  final isThisPlaylistActive = _songs.isNotEmpty &&
                      audioService.currentSong != null &&
                      !ListenTogetherService().isInSession &&
                      (_songs.any((s) => s.audioUrl == audioService.currentSong!.audioUrl) ||
                          (_djMixedAudioUrl != null &&
                              audioService.currentSong!.audioUrl == _djMixedAudioUrl));
                  final isPlaying = isThisPlaylistActive && audioService.isPlaying;

                  return Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEB1C24),
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.4),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: IconButton(
                      icon: Icon(
                        isPlaying ? Icons.pause : Icons.play_arrow,
                        color: Colors.white,
                        size: 30,
                      ),
                      onPressed: () {
                        if (_songs.isNotEmpty) {
                          if (isThisPlaylistActive) {
                            audioService.togglePlayPause();
                          } else if (_isDj && _djMixedAudioUrl != null && _djMixedAudioUrl!.isNotEmpty) {
                            final mixedTrack = _buildMixedAudioModel(_djMixedAudioUrl!);
                            audioService.playSongs(
                              [mixedTrack, ..._songs],
                              initialIndex: 0,
                              playlistName: '${widget.title} (DJ Mix)',
                              playlistId: widget.categoryId,
                            );
                          } else {
                            audioService.playSongs(
                              _songs,
                              playlistName: widget.title,
                              playlistId: widget.categoryId,
                            );
                          }
                        }
                      },
                    ),
                  );
                },
              ),
            ),
            builder: (context, child) {
              final double scrollOffset = _scrollController.hasClients ? _scrollController.offset : 0.0;
              final double baseTop = _anchorTopAtZeroScroll ?? (320.0 + statusBarHeight + 80.0);
              final double currentPlayBtnTop = (baseTop - scrollOffset).clamp(minPlayBtnTop, double.infinity);

              return Positioned(
                top: currentPlayBtnTop,
                right: 20,
                child: child!,
              );
            },
          ),
        ],
      ),
    );
  }
}

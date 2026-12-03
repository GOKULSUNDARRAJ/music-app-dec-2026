import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/audio_model.dart';
import '../listen_together_screen.dart';
import '../playlist_screen.dart';
import '../link_tv_screen.dart';
import 'audio_service.dart';
import 'collab_api_service.dart';
import 'database_service.dart';
import 'listen_together_service.dart';
import 'monetization_service.dart';

class DeepLinkService {
  static final DeepLinkService _instance = DeepLinkService._internal();
  factory DeepLinkService() => _instance;
  DeepLinkService._internal();

  static const MethodChannel _channel = MethodChannel('com.saalai.salaimusicapp/deeplink');

  GlobalKey<NavigatorState>? navigatorKey;
  bool _isAppReady = false;
  String? _pendingLink;

  /// Initialize deep link service with global navigator key
  void init(GlobalKey<NavigatorState> navKey) {
    navigatorKey = navKey;
    _channel.setMethodCallHandler(_handleMethodCall);
    _checkInitialLink();
  }

  /// Called by MainActivity when main screen is mounted and ready to navigate/play
  void setAppReady(bool ready) {
    _isAppReady = ready;
    if (_isAppReady && _pendingLink != null) {
      final link = _pendingLink!;
      _pendingLink = null;
      Future.delayed(const Duration(milliseconds: 300), () {
        handleLink(link);
      });
    }
  }

  Future<void> _checkInitialLink() async {
    try {
      final String? initialLink = await _channel.invokeMethod<String>('getInitialLink');
      if (initialLink != null && initialLink.isNotEmpty) {
        debugPrint('🔗 [DeepLink] Initial link: $initialLink');
        handleLink(initialLink);
      }
    } catch (e) {
      debugPrint('❌ [DeepLink] getInitialLink error: $e');
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    if (call.method == 'onDeepLink') {
      final String? link = call.arguments as String?;
      if (link != null && link.isNotEmpty) {
        debugPrint('🔗 [DeepLink] onDeepLink: $link');
        handleLink(link);
      }
    }
  }

  static bool _matchId(String? id1, String? id2) {
    if (id1 == null || id2 == null || id1.isEmpty || id2.isEmpty) return false;
    if (id1.toLowerCase() == id2.toLowerCase()) return true;
    final c1 = id1.replaceAll(RegExp(r'^(song_|cat_)'), '');
    final c2 = id2.replaceAll(RegExp(r'^(song_|cat_)'), '');
    return c1.toLowerCase() == c2.toLowerCase();
  }

  /// Construct a shareable deep link for a song
  static String buildSongLink(AudioModel song) {
    final base = 'https://aruvi.thirai.net/song';
    final query = <String, String>{
      'id': song.songId ?? '',
      if (song.audioName != null && song.audioName!.isNotEmpty) 'name': song.audioName!,
      if (song.displaySubtitle.isNotEmpty && song.displaySubtitle != 'Unknown Artist') 'artist': song.displaySubtitle,
    };
    return Uri.parse(base).replace(queryParameters: query).toString();
  }

  /// Construct a shareable deep link for a playlist
  static String buildPlaylistLink({
    required String categoryId,
    required String title,
    String? imageUrl,
  }) {
    final base = 'https://aruvi.thirai.net/playlist';
    final query = <String, String>{
      'id': categoryId,
      'title': title,
    };
    return Uri.parse(base).replace(queryParameters: query).toString();
  }

  /// Parse and handle an incoming deep link URL (e.g. aruvi://... or https://aruvi.thirai.net/...)
  Future<void> handleLink(String linkStr) async {
    if (!_isAppReady) {
      debugPrint('🔗 [DeepLink] App not ready yet. Storing pending link: $linkStr');
      _pendingLink = linkStr;
      return;
    }

    try {
      final uri = Uri.tryParse(linkStr);
      if (uri == null) return;

      final scheme = uri.scheme.toLowerCase();
      final host = uri.host.toLowerCase();
      final path = uri.path.toLowerCase();

      bool isSong = false;
      bool isPlaylist = false;
      bool isLinkTv = false;
      bool isCollab = false;

      if (scheme == 'aruvi' && (host == 'stripe-return' || path.startsWith('/stripe-return'))) {
        try {
          await closeInAppWebView();
        } catch (_) {}
        final status = (uri.queryParameters['status'] ?? '').toLowerCase();
        final sessionId = (uri.queryParameters['session_id'] ?? '').trim();
        if (status == 'success' && sessionId.isNotEmpty) {
          final res = await MonetizationService().verifyStripeSession(sessionId);
          await MonetizationService().fetchConfig(showLoader: true);
          if (res['status'] == true || MonetizationService().isActivePaidSubscriber) {
            _showFeedback('🎉 Aruvi Premium activated!');
          }
        }
        return;
      }

      if (scheme == 'aruvi') {
        if (host == 'song' || path.startsWith('/song')) isSong = true;
        if (host == 'playlist' || path.startsWith('/playlist')) isPlaylist = true;
        if (host == 'link-tv' || path.startsWith('/link-tv')) isLinkTv = true;
        if (host == 'collab' || path.startsWith('/collab')) isCollab = true;
      } else if (host.contains('aruvi.thirai.net')) {
        if (path.startsWith('/song')) isSong = true;
        if (path.startsWith('/playlist')) isPlaylist = true;
        if (path.startsWith('/tv/activate') || path.startsWith('/link-tv')) isLinkTv = true;
        if (path.startsWith('/collab')) isCollab = true;
      }

      if (isLinkTv) {
        final code = uri.queryParameters['code'];
        navigatorKey?.currentState?.push(
          MaterialPageRoute(builder: (_) => LinkTvScreen(initialCode: code)),
        );
        return;
      }

      if (isCollab) {
        await _handleCollabLink(uri);
        return;
      }

      if (isSong) {
        await _handleSongLink(uri);
      } else if (isPlaylist) {
        await _handlePlaylistLink(uri);
      }
    } catch (e, st) {
      debugPrint('❌ [DeepLink] handleLink error: $e\n$st');
    }
  }

  Future<void> _handleCollabLink(Uri uri) async {
    String code = (uri.queryParameters['code'] ?? '').trim();
    final sessionParam = (uri.queryParameters['session'] ?? '').trim();

    if (code.isEmpty && uri.pathSegments.isNotEmpty) {
      final idx = uri.pathSegments.indexWhere((s) => s.toLowerCase() == 'collab');
      if (idx != -1 && idx + 1 < uri.pathSegments.length) {
        code = uri.pathSegments[idx + 1].trim();
      } else {
        code = uri.pathSegments.last.trim();
      }
    }

    if (code.isEmpty && sessionParam.isEmpty) {
      _showFeedback('Invalid collaborative invite link', isError: true);
      return;
    }

    final nav = navigatorKey?.currentState;
    if (nav == null) return;

    // Direct Listen Together session code (LT-XXXXXX)
    if (sessionParam.isNotEmpty || code.toUpperCase().startsWith('LT-')) {
      final targetSessionCode = sessionParam.isNotEmpty ? sessionParam : code;
      final res = await ListenTogetherService().joinSession(
        sessionCode: targetSessionCode,
        inviteCode: code.isNotEmpty && !code.toUpperCase().startsWith('LT-') ? code : null,
      );
      if (res['status'] == true) {
        final sessionMap = res['session'] is Map
            ? Map<String, dynamic>.from(res['session'] as Map)
            : const <String, dynamic>{};
        final pid = sessionMap['playlistId']?.toString() ?? '';
        final pName = sessionMap['playlistName']?.toString() ?? 'Listen Together';
        final invCode = sessionMap['inviteCode']?.toString() ?? code;
        _showFeedback('Joined Listen Together session!');
        if (pid.isNotEmpty) {
          nav.push(
            MaterialPageRoute(
              builder: (_) => ListenTogetherRoomScreen(
                playlistId: pid,
                playlistName: pName,
                isOwner: false,
                inviteCode: invCode,
              ),
            ),
          );
        }
      } else {
        _showFeedback(
          res['message']?.toString() ?? 'Unable to join live session',
          isError: true,
        );
      }
      return;
    }

    // Standard Listen Together / Invite Link code
    final joinRes = await CollabApiService.joinPlaylist(inviteCodeOrLink: code);
    if (joinRes['status'] == true && joinRes['playlist'] is Map) {
      final pl = Map<String, dynamic>.from(joinRes['playlist'] as Map);
      final currentUserId = await CollabApiService.getCurrentUserId();
      final isOwner = currentUserId != null && pl['ownerId'] == currentUserId;
      final playlistId = pl['id']?.toString() ?? '';
      final playlistName = pl['name']?.toString() ?? 'Listen Together';
      final inviteCode = pl['inviteCode']?.toString() ?? code;

      _showFeedback('Joined "$playlistName"');
      nav.push(
        MaterialPageRoute(
          builder: (_) => ListenTogetherRoomScreen(
            playlistId: playlistId,
            playlistName: playlistName,
            isOwner: isOwner,
            inviteCode: inviteCode,
          ),
        ),
      );
    } else {
      _showFeedback(
        joinRes['message']?.toString() ?? 'Unable to join collaborative playlist',
        isError: true,
      );
    }
  }

  Future<void> _handleSongLink(Uri uri) async {
    String songId = uri.queryParameters['id'] ?? '';
    if (songId.isEmpty && uri.pathSegments.isNotEmpty) {
      final idx = uri.pathSegments.indexOf('song');
      if (idx != -1 && idx + 1 < uri.pathSegments.length) {
        songId = uri.pathSegments[idx + 1];
      }
    }

    final name = uri.queryParameters['name'];
    final artist = uri.queryParameters['artist'];
    final catId = uri.queryParameters['cat'];
    final catName = uri.queryParameters['catName'];
    final image = uri.queryParameters['image'];
    final audio = uri.queryParameters['audio'];

    AudioModel? targetSong;

    // 1. If full audio URL is present in params, create model directly
    if (audio != null && audio.isNotEmpty) {
      targetSong = AudioModel(
        songId: songId,
        audioName: name ?? 'Shared Song',
        audioUrl: audio,
        imageUrl: image,
        categoryId: catId,
        categoryName: catName ?? artist ?? 'Shared Song',
        singerName: artist,
      );
    }

    // 2. Fetch directly from backend API by song ID
    if (targetSong == null && songId.isNotEmpty) {
      try {
        targetSong = await DatabaseService().getSongById(songId);
      } catch (e) {
        debugPrint('⚠️ [DeepLink] getSongById API failed: $e');
      }
    }

    // 3. Search local cache (recently played, liked songs)
    if (targetSong == null && songId.isNotEmpty) {
      try {
        final recent = await DatabaseService().getRecentlyPlayedSongs();
        for (final s in recent) {
          if (_matchId(s.songId, songId) || (s.audioName != null && s.audioName == name)) {
            targetSong = s;
            break;
          }
        }
      } catch (_) {}
      if (targetSong == null) {
        try {
          final liked = await DatabaseService().getLikedSongs();
          for (final s in liked) {
            if (_matchId(s.songId, songId) || (s.audioName != null && s.audioName == name)) {
              targetSong = s;
              break;
            }
          }
        } catch (_) {}
      }
    }

    // 4. Search via API if still not found
    if (targetSong == null && (name != null || songId.isNotEmpty)) {
      try {
        final searchQuery = name ?? songId;
        final results = await DatabaseService().searchApi(searchQuery);
        final songs = results['songs'] as List<AudioModel>? ?? [];
        for (final s in songs) {
          if (_matchId(s.songId, songId) || (name != null && s.audioName?.toLowerCase() == name.toLowerCase())) {
            targetSong = s;
            break;
          }
        }
        if (targetSong == null && songs.isNotEmpty) {
          targetSong = songs.first;
        }
      } catch (_) {}
    }

    // 5. Fallback search via category songs if categoryId is available
    if (targetSong == null && catId != null && catId.isNotEmpty) {
      try {
        final catSongs = await DatabaseService().getCategorySongs(catId);
        for (final s in catSongs) {
          if (_matchId(s.songId, songId) || (name != null && s.audioName == name)) {
            targetSong = s;
            break;
          }
        }
      } catch (_) {}
    }

    if (targetSong != null) {
      debugPrint('🎵 [DeepLink] Starting playback for: ${targetSong.audioName}');
      AudioService().playSongs(
        [targetSong],
        initialIndex: 0,
        playlistName: targetSong.categoryName ?? 'Shared Song',
      );
      _showFeedback('Playing ${targetSong.audioName ?? "Song"}');
    } else {
      debugPrint('⚠️ [DeepLink] Could not resolve song with id: $songId');
      _showFeedback('Unable to load shared song', isError: true);
    }
  }

  Future<void> _handlePlaylistLink(Uri uri) async {
    String playlistId = uri.queryParameters['id'] ?? '';
    if (playlistId.isEmpty && uri.pathSegments.isNotEmpty) {
      final idx = uri.pathSegments.indexOf('playlist');
      if (idx != -1 && idx + 1 < uri.pathSegments.length) {
        playlistId = uri.pathSegments[idx + 1];
      }
    }

    final title = uri.queryParameters['title'] ?? 'Playlist';
    final image = uri.queryParameters['image'] ?? '';

    if (playlistId.isEmpty) return;

    debugPrint('📂 [DeepLink] Opening playlist: $title ($playlistId)');

    List<AudioModel> songs = [];
    try {
      songs = await DatabaseService().getCategorySongs(playlistId);
      if (songs.isEmpty) {
        final cleanId = playlistId.replaceAll('cat_', '');
        songs = await DatabaseService().getCategorySongs(cleanId);
      }
    } catch (e) {
      debugPrint('❌ [DeepLink] Error fetching playlist songs: $e');
    }

    final nav = navigatorKey?.currentState;
    if (nav != null) {
      nav.push(
        MaterialPageRoute(
          builder: (context) => PlaylistScreen(
            categoryId: playlistId,
            imageUrl: image,
            title: title,
            subtitle: '',
            songs: songs,
          ),
        ),
      );
    }
  }

  void _showFeedback(String message, {bool isError = false}) {
    final navContext = navigatorKey?.currentContext;
    if (navContext == null) return;

    final hasMiniPlayer = AudioService().currentSong != null;
    final double bottomMargin = hasMiniPlayer
        ? (AudioService().isAdPlaying ? 105.0 : 75.0)
        : 16.0;

    ScaffoldMessenger.of(navContext).hideCurrentSnackBar();
    ScaffoldMessenger.of(navContext).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            Icon(
              isError ? Icons.error_outline : Icons.music_note,
              color: isError ? Colors.red : const Color(0xFFEB1C24),
              size: 20,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        backgroundColor: const Color(0xFF282828),
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(bottom: bottomMargin, left: 16, right: 16),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        duration: const Duration(seconds: 3),
      ),
    );
  }
}

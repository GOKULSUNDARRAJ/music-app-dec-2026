import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database_service.dart';

class DjApiService {
  static final DjApiService _instance = DjApiService._internal();
  factory DjApiService() => _instance;
  DjApiService._internal();

  static const String _baseUrl = 'https://aruvi.thirai.net/api/dj';

  Future<String> _getUserId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getInt('user_id') ?? prefs.getString('user_id');
      if (id != null && id.toString().isNotEmpty) {
        return 'user_$id';
      }
    } catch (_) {}
    return 'default';
  }

  Future<List<Map<String, dynamic>>> getCatalog({String query = ''}) async {
    final List<Map<String, dynamic>> results = [];
    try {
      final uri = Uri.parse('$_baseUrl/catalog').replace(
        queryParameters: query.isNotEmpty ? {'q': query, 'limit': '150'} : {'limit': '150'},
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final list = data['songs'] as List<dynamic>? ?? [];
        for (final item in list) {
          if (item is Map<String, dynamic>) {
            results.add(item);
          }
        }
      }
    } catch (e) {
      debugPrint('[DjApiService] getCatalog error: $e');
    }

    // Also include local downloaded songs from device storage
    try {
      final downloads = await DatabaseService().getAllDownloads();
      for (final d in downloads) {
        final existing = results.any((r) => r['song_id'] == d.songId);
        if (!existing && (d.audioUrl != null || d.downloadPath != null)) {
          final title = d.audioName ?? 'Downloaded Song';
          final artist = d.categoryName ?? 'Local Device';
          if (query.isEmpty ||
              title.toLowerCase().contains(query.toLowerCase()) ||
              artist.toLowerCase().contains(query.toLowerCase())) {
            results.add({
              'song_id': d.songId ?? 'local_${title.hashCode}',
              'title': title,
              'audioName': title,
              'artist': artist,
              'audio_url': d.audioUrl ?? '',
              'local_path': d.downloadPath ?? '',
              'cover_url': d.imageUrl ?? '',
              'is_local_download': true,
            });
          }
        }
      }
    } catch (_) {}

    return results;
  }

  Future<Map<String, dynamic>> getPresets() async {
    try {
      final resp = await http.get(Uri.parse('$_baseUrl/presets')).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return (data['presets'] as Map<String, dynamic>?) ?? {};
      }
    } catch (e) {
      debugPrint('[DjApiService] getPresets error: $e');
    }
    return {};
  }

  Future<List<Map<String, dynamic>>> getPlaylists() async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .get(Uri.parse('$_baseUrl/playlists?user_id=$userId'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final list = data['playlists'] as List<dynamic>? ?? [];
        return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[DjApiService] getPlaylists error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> getPlaylist(String playlistId) async {
    try {
      final resp = await http
          .get(Uri.parse('$_baseUrl/playlists/$playlistId'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        if (data['playlist'] != null) {
          return Map<String, dynamic>.from(data['playlist'] as Map);
        }
      }
    } catch (e) {
      debugPrint('[DjApiService] getPlaylist error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> createPlaylist({
    required String name,
    String description = '',
    String coverUrl = '',
    List<Map<String, dynamic>>? songs,
  }) async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/playlists'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'user_id': userId,
              'name': name,
              'description': description,
              'cover_url': coverUrl,
              if (songs != null) 'songs': songs,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] createPlaylist error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> updatePlaylist(
    String playlistId, {
    String? name,
    String? description,
    String? coverUrl,
    Map<String, dynamic>? settings,
  }) async {
    try {
      final resp = await http
          .put(
            Uri.parse('$_baseUrl/playlists/$playlistId'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              if (name != null) 'name': name,
              if (description != null) 'description': description,
              if (coverUrl != null) 'cover_url': coverUrl,
              if (settings != null) 'settings': settings,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] updatePlaylist error: $e');
    }
    return null;
  }

  Future<bool> deletePlaylist(String playlistId) async {
    try {
      final resp = await http
          .delete(Uri.parse('$_baseUrl/playlists/$playlistId'))
          .timeout(const Duration(seconds: 12));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> addSongsToPlaylist(
    String playlistId,
    List<Map<String, dynamic>> songs,
  ) async {
    try {
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/playlists/$playlistId/songs'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'songs': songs}),
          )
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] addSongsToPlaylist error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> removeSongFromPlaylist(String playlistId, String entryId) async {
    try {
      final resp = await http
          .delete(Uri.parse('$_baseUrl/playlists/$playlistId/songs/$entryId'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] removeSongFromPlaylist error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> reorderPlaylistSongs(
    String playlistId, {
    List<String>? orderedIds,
    int? fromIndex,
    int? toIndex,
  }) async {
    try {
      final resp = await http
          .put(
            Uri.parse('$_baseUrl/playlists/$playlistId/reorder'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              if (orderedIds != null) 'ordered_ids': orderedIds,
              if (fromIndex != null) 'from_index': fromIndex,
              if (toIndex != null) 'to_index': toIndex,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] reorderPlaylistSongs error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> updateTrackSettings(
    String playlistId,
    String entryId, {
    double? customBpm,
    double? customGain,
    int? transitionDuration,
    String? transitionEffect,
  }) async {
    try {
      final resp = await http
          .put(
            Uri.parse('$_baseUrl/playlists/$playlistId/songs/$entryId'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              if (customBpm != null) 'custom_bpm': customBpm,
              if (customGain != null) 'custom_gain': customGain,
              if (transitionDuration != null) 'transition_duration': transitionDuration,
              if (transitionEffect != null) 'transition_effect': transitionEffect,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] updateTrackSettings error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> analyzePlaylist(String playlistId) async {
    try {
      final resp = await http
          .post(Uri.parse('$_baseUrl/playlists/$playlistId/analyze'))
          .timeout(const Duration(seconds: 60));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['playlist'] != null ? Map<String, dynamic>.from(data['playlist'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] analyzePlaylist error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> uploadLocalSong({
    required String filePath,
    String? title,
    String? artist,
    String? playlistId,
  }) async {
    try {
      final req = http.MultipartRequest('POST', Uri.parse('$_baseUrl/upload-song'));
      req.files.add(await http.MultipartFile.fromPath('file', filePath));
      if (title != null && title.isNotEmpty) req.fields['title'] = title;
      if (artist != null && artist.isNotEmpty) req.fields['artist'] = artist;
      if (playlistId != null && playlistId.isNotEmpty) req.fields['playlist_id'] = playlistId;

      final streamed = await req.send().timeout(const Duration(seconds: 90));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] uploadLocalSong error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> startPlaylistMix(
    String playlistId, {
    String? mixName,
    String mixStyle = 'Tamil DJ Kuthu',
    bool autoDj = true,
    bool autoBpm = true,
    String bpmMode = 'target',
    double targetBpm = 128.0,
    int transitionDuration = 10,
    int bassIntensity = 85,
    int beatIntensity = 90,
    int crossfadeIntensity = 80,
    String exportFormat = 'mp3',
    int bitrate = 320,
    double durationLimitMinutes = 0,
    double startOffsetSec = 0,
    double maxPerSongSec = 0,
    double masterGain = 1.0,
    int cutsPerSong = 2,
    Map<String, dynamic>? songCuts,
    List<String>? selectedSongIds,
  }) async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/playlists/$playlistId/mix'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'user_id': userId,
              if (mixName != null && mixName.isNotEmpty) 'mix_name': mixName,
              'mix_style': mixStyle,
              'auto_dj': autoDj,
              'auto_bpm': autoBpm,
              'bpm_mode': bpmMode,
              'target_bpm': targetBpm,
              'transition_duration': transitionDuration,
              'bass_intensity': bassIntensity,
              'beat_intensity': beatIntensity,
              'crossfade_intensity': crossfadeIntensity,
              'export_format': exportFormat,
              'bitrate': bitrate,
              'duration_limit_minutes': durationLimitMinutes,
              'start_offset_sec': startOffsetSec,
              'max_per_song_sec': maxPerSongSec,
              'master_gain': masterGain,
              'cuts_per_song': cutsPerSong,
              if (songCuts != null) 'song_cuts': songCuts,
              if (selectedSongIds != null) 'selected_song_ids': selectedSongIds,
            }),
          )
          .timeout(const Duration(seconds: 25));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['mix'] != null ? Map<String, dynamic>.from(data['mix'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] startPlaylistMix error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> previewTransition(
    String playlistId, {
    required int transitionIndex,
    required int transitionDuration,
    required String transitionEffect,
    double targetBpm = 126.0,
    int bassIntensity = 80,
    int beatIntensity = 80,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/playlists/$playlistId/preview-transition'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'transition_index': transitionIndex,
              'transition_duration': transitionDuration,
              'transition_effect': transitionEffect,
              'target_bpm': targetBpm,
              'bass_intensity': bassIntensity,
              'beat_intensity': beatIntensity,
            }),
          )
          .timeout(const Duration(seconds: 60));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] previewTransition error: $e');
    }
    return null;
  }

  Future<List<Map<String, dynamic>>> getMixes() async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .get(Uri.parse('$_baseUrl/mixes?user_id=$userId'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final list = data['mixes'] as List<dynamic>? ?? [];
        return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[DjApiService] getMixes error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> getMix(String mixId) async {
    try {
      final resp = await http
          .get(Uri.parse('$_baseUrl/mixes/$mixId'))
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        return data['mix'] != null ? Map<String, dynamic>.from(data['mix'] as Map) : null;
      }
    } catch (e) {
      debugPrint('[DjApiService] getMix error: $e');
    }
    return null;
  }

  Future<bool> deleteMix(String mixId) async {
    try {
      final resp = await http
          .delete(Uri.parse('$_baseUrl/mixes/$mixId'))
          .timeout(const Duration(seconds: 12));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> exportMix(
    String mixId, {
    required String format,
    required int bitrate,
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/mixes/$mixId/export'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'format': format,
              'bitrate': bitrate,
            }),
          )
          .timeout(const Duration(seconds: 90));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] exportMix error: $e');
    }
    return null;
  }

  Future<String?> downloadMixToDevice(
    String url,
    String fileName, {
    void Function(double progress)? onProgress,
  }) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final mixesDir = Directory('${dir.path}/dj_mixes');
      if (!await mixesDir.exists()) {
        await mixesDir.create(recursive: true);
      }
      final safeName = fileName.replaceAll(RegExp(r'[^\w\-. ]'), '_');
      final filePath = '${mixesDir.path}/$safeName';
      final client = http.Client();
      final req = http.Request('GET', Uri.parse(url));
      final resp = await client.send(req);
      if (resp.statusCode == 200) {
        final total = resp.contentLength ?? 0;
        int received = 0;
        final file = File(filePath);
        final sink = file.openWrite();
        await for (final chunk in resp.stream) {
          sink.add(chunk);
          received += chunk.length;
          if (total > 0 && onProgress != null) {
            onProgress(received / total);
          }
        }
        await sink.close();
        client.close();
        return filePath;
      }
      client.close();
    } catch (e) {
      debugPrint('[DjApiService] downloadMixToDevice error: $e');
    }
    return null;
  }

  // --- ChatGPT-Style AI DJ Assistant Conversations ---

  Future<List<Map<String, dynamic>>> getConversations() async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .get(Uri.parse('$_baseUrl/conversations?user_id=$userId'))
          .timeout(const Duration(seconds: 12));
      if (resp.statusCode == 200) {
        final data = jsonDecode(resp.body);
        final list = data['conversations'] as List<dynamic>? ?? [];
        return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
      }
    } catch (e) {
      debugPrint('[DjApiService] getConversations error: $e');
    }
    return [];
  }

  Future<Map<String, dynamic>?> getConversationMessages(String conversationId) async {
    try {
      final resp = await http
          .get(Uri.parse('$_baseUrl/conversations/$conversationId/messages'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] getConversationMessages error: $e');
    }
    return null;
  }

  Future<bool> deleteConversation(String conversationId) async {
    try {
      final resp = await http
          .delete(Uri.parse('$_baseUrl/conversations/$conversationId'))
          .timeout(const Duration(seconds: 12));
      return resp.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> sendChatMessage({
    String? conversationId,
    required String message,
    String? activePlaylistId,
  }) async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .post(
            Uri.parse('$_baseUrl/chat'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              if (conversationId != null && conversationId.isNotEmpty)
                'conversation_id': conversationId,
              'user_id': userId,
              'message': message,
              if (activePlaylistId != null && activePlaylistId.isNotEmpty)
                'active_playlist_id': activePlaylistId,
            }),
          )
          .timeout(const Duration(seconds: 45));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] sendChatMessage error: $e');
    }
    return null;
  }

  // --- Specification Mix Plan & Live Feedback Endpoints (/api/v1/dj/sessions) ---

  Future<Map<String, dynamic>?> createDjSession({
    String albumId = '',
    String playlistId = '',
    int minutes = 30,
    int highlightSeconds = 90,
    double energy = 0.65,
    bool beatSync = true,
    List<Map<String, dynamic>>? songs,
  }) async {
    try {
      final userId = await _getUserId();
      final resp = await http
          .post(
            Uri.parse('https://aruvi.thirai.net/api/v1/dj/sessions'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'album_id': albumId,
              'playlist_id': playlistId,
              'user_id': userId,
              'minutes': minutes,
              'highlight_seconds': highlightSeconds,
              'energy': energy,
              'beat_sync': beatSync,
              if (songs != null) 'songs': songs,
            }),
          )
          .timeout(const Duration(seconds: 35));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] createDjSession error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> extendDjSession(String sessionId, {int count = 5}) async {
    try {
      final resp = await http
          .get(Uri.parse('https://aruvi.thirai.net/api/v1/dj/sessions/$sessionId/next?count=$count'))
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] extendDjSession error: $e');
    }
    return null;
  }

  Future<Map<String, dynamic>?> sendSessionFeedback(
    String sessionId, {
    required dynamic trackId,
    required String action, // 'skip' | 'extend' | 'less_like_this' | 'like'
  }) async {
    try {
      final resp = await http
          .post(
            Uri.parse('https://aruvi.thirai.net/api/v1/dj/sessions/$sessionId/feedback'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'track_id': trackId,
              'action': action,
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode == 200) {
        return Map<String, dynamic>.from(jsonDecode(resp.body) as Map);
      }
    } catch (e) {
      debugPrint('[DjApiService] sendSessionFeedback error: $e');
    }
    return null;
  }
}

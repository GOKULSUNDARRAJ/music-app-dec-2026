import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class CollabApiService {
  static const String baseUrl = 'http://aruvi.thirai.net';
  static const String apiBase = '$baseUrl/api/user';

  static String normalizeMediaUrl(dynamic raw) {
    if (raw == null) return '';
    final str = raw.toString().trim();
    if (str.isEmpty) return '';
    if (str.startsWith('http://') || str.startsWith('https://')) return str;
    final prefix = str.startsWith('/') ? baseUrl : '$baseUrl/';
    return '$prefix$str';
  }

  static Map<String, dynamic> normalizeSongMap(Map<String, dynamic> raw) {
    final copy = Map<String, dynamic>.from(raw);
    copy['imageUrl'] = normalizeMediaUrl(
      copy['imageUrl'] ?? copy['song_image'] ?? copy['image'],
    );
    copy['audioUrl'] = normalizeMediaUrl(
      copy['audioUrl'] ?? copy['song_url'] ?? copy['url'],
    );
    copy['audioName'] =
        (copy['audioName'] ?? copy['song_name'] ?? copy['name'] ?? 'Unknown Track')
            .toString();
    return copy;
  }

  static Map<String, dynamic> normalizePlaylistMap(Map<String, dynamic> raw) {
    final copy = Map<String, dynamic>.from(raw);
    final img = normalizeMediaUrl(
      copy['imageUrl'] ?? copy['image'] ?? copy['playlist_image'],
    );
    copy['imageUrl'] = img.isEmpty ? null : img;
    return copy;
  }

  static Future<String?> getToken() async {
    final prefs = await SharedPreferences.getInstance();
    final t = prefs.getString('access_token');
    if (t == null || t.trim().isEmpty) return null;
    return t.startsWith('Bearer ') ? t.substring(7).trim() : t.trim();
  }

  static Future<int?> getCurrentUserId() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getInt('userId');
    if (stored != null && stored > 0) return stored;

    final token = await getToken();
    if (token == null) return null;
    try {
      final parts = token.split('.');
      if (parts.length >= 2) {
        final normalized = base64Url.normalize(parts[1]);
        final payloadStr = utf8.decode(base64Url.decode(normalized));
        final payload = jsonDecode(payloadStr);
        final sub = payload['sub'] ?? payload['userId'] ?? payload['id'];
        final parsed = int.tryParse(sub.toString());
        if (parsed != null && parsed > 0) {
          await prefs.setInt('userId', parsed);
          return parsed;
        }
      }
    } catch (e) {
      debugPrint('[CollabApi] JWT decode error: $e');
    }
    return null;
  }

  static Future<String> getCurrentUserName() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('username') ??
        prefs.getString('userName') ??
        'Aruvi Friend';
  }

  static String buildInviteLink(String inviteCode) {
    return 'https://aruvi.thirai.net/collab/$inviteCode';
  }

  static Future<void> shareViaWhatsApp({
    required String playlistName,
    required String inviteCode,
    String? sessionCode,
  }) async {
    final link = buildInviteLink(inviteCode);
    final sessionPart = sessionCode != null && sessionCode.isNotEmpty
        ? '\nLive Listen Together Code: $sessionCode'
        : '';
    final message =
        '🎧 Join my collaborative playlist "$playlistName" on Aruvi Music and listen together in real time!\n\n'
        'Invite Code: $inviteCode$sessionPart\n'
        'Link: $link';

    final waUri = Uri.parse(
      'whatsapp://send?text=${Uri.encodeComponent(message)}',
    );
    try {
      if (await canLaunchUrl(waUri)) {
        await launchUrl(waUri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}
    final waWebUri = Uri.parse(
      'https://wa.me/?text=${Uri.encodeComponent(message)}',
    );
    try {
      if (await launchUrl(waWebUri, mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {}
    await Share.share(message);
  }

  static Future<Map<String, String>> _headers({bool jsonContent = true}) async {
    final token = await getToken();
    return {
      if (token != null) 'Authorization': 'Bearer $token',
      if (jsonContent) 'Content-Type': 'application/json',
    };
  }

  static Map<String, dynamic> _decode(http.Response res) {
    try {
      final body = jsonDecode(res.body);
      if (body is Map<String, dynamic>) return body;
    } catch (_) {}
    return {'status': false, 'message': 'Unexpected server response (${res.statusCode})'};
  }

  // ── Collaborative Playlists ─────────────────────────────────────────────────
  static Future<Map<String, dynamic>> getMyPlaylists() async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlists'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['playlists'] is List) {
      data['playlists'] = (data['playlists'] as List)
          .map((e) => normalizePlaylistMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return data;
  }

  static Future<List<Map<String, dynamic>>> getPublicPlaylists() async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlists/public'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['status'] == true && data['playlists'] is List) {
      return (data['playlists'] as List)
          .map((e) => normalizePlaylistMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> createPlaylist({
    required String name,
    String description = '',
    File? coverImageFile,
    bool isPublic = false,
    String playbackControlMode = 'everyone',
  }) async {
    final token = await getToken();
    if (coverImageFile != null) {
      final req = http.MultipartRequest(
        'POST',
        Uri.parse('$apiBase/collaborative-playlist'),
      );
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      req.fields['name'] = name;
      req.fields['description'] = description;
      req.fields['isPublic'] = isPublic.toString();
      req.fields['playbackControlMode'] = playbackControlMode;
      req.files.add(await http.MultipartFile.fromPath('image', coverImageFile.path));
      final streamed = await req.send();
      final res = await http.Response.fromStream(streamed);
      return _decode(res);
    }

    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist'),
      headers: await _headers(),
      body: jsonEncode({
        'name': name,
        'description': description,
        'isPublic': isPublic,
        'playbackControlMode': playbackControlMode,
      }),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> joinPlaylist({
    String? inviteCodeOrLink,
    String? playlistId,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/join'),
      headers: await _headers(),
      body: jsonEncode({
        if (inviteCodeOrLink != null) 'inviteCode': inviteCodeOrLink,
        if (playlistId != null) 'playlistId': playlistId,
      }),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> leavePlaylist(String playlistId) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/leave'),
      headers: await _headers(),
      body: jsonEncode({}),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> deletePlaylist(String playlistId) async {
    final res = await http.delete(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId'),
      headers: await _headers(jsonContent: false),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> getPlaylistDetails(String playlistId) async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['playlist'] is Map) {
      data['playlist'] = normalizePlaylistMap(
        Map<String, dynamic>.from(data['playlist'] as Map),
      );
    }
    if (data['songs'] is List) {
      data['songs'] = (data['songs'] as List)
          .map((s) => normalizeSongMap(Map<String, dynamic>.from(s as Map)))
          .toList();
    }
    return data;
  }

  static Future<Map<String, dynamic>> removeSong(
    String playlistId,
    dynamic entryId,
  ) async {
    final res = await http.delete(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/song/$entryId'),
      headers: await _headers(jsonContent: false),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> reorderSongs(
    String playlistId,
    List<int> orderedEntryIds,
  ) async {
    final res = await http.put(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/reorder'),
      headers: await _headers(),
      body: jsonEncode({'orderedEntryIds': orderedEntryIds}),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> updateSettings(
    String playlistId, {
    String? name,
    String? description,
    File? coverImageFile,
    bool? adminOnlyRemove,
    bool? isLocked,
    bool? isPublic,
    String? playbackControlMode,
  }) async {
    final token = await getToken();
    if (coverImageFile != null) {
      final req = http.MultipartRequest(
        'PUT',
        Uri.parse('$apiBase/collaborative-playlist/$playlistId/settings'),
      );
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      if (name != null) req.fields['name'] = name;
      if (description != null) req.fields['description'] = description;
      if (adminOnlyRemove != null) req.fields['adminOnlyRemove'] = adminOnlyRemove.toString();
      if (isLocked != null) req.fields['isLocked'] = isLocked.toString();
      if (isPublic != null) req.fields['isPublic'] = isPublic.toString();
      if (playbackControlMode != null) req.fields['playbackControlMode'] = playbackControlMode;
      req.files.add(await http.MultipartFile.fromPath('image', coverImageFile.path));
      final streamed = await req.send();
      final res = await http.Response.fromStream(streamed);
      return _decode(res);
    }

    final body = <String, dynamic>{
      if (name != null) 'name': name,
      if (description != null) 'description': description,
      if (adminOnlyRemove != null) 'adminOnlyRemove': adminOnlyRemove,
      if (isLocked != null) 'isLocked': isLocked,
      if (isPublic != null) 'isPublic': isPublic,
      if (playbackControlMode != null) 'playbackControlMode': playbackControlMode,
    };
    final res = await http.put(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/settings'),
      headers: await _headers(),
      body: jsonEncode(body),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> getMembers(String playlistId) async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/members'),
      headers: await _headers(jsonContent: false),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> removeMember(
    String playlistId,
    int memberUserId,
  ) async {
    final res = await http.delete(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/members/$memberUserId'),
      headers: await _headers(jsonContent: false),
    );
    return _decode(res);
  }

  // ── User Search & Invitations ───────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> searchUsers(
    String query, {
    String? playlistId,
  }) async {
    if (query.trim().isEmpty) return [];
    final uri = Uri.parse('$apiBase/collaborative-playlist/users/search').replace(
      queryParameters: {
        'q': query.trim(),
        if (playlistId != null) 'playlistId': playlistId,
      },
    );
    final res = await http.get(uri, headers: await _headers(jsonContent: false));
    final data = _decode(res);
    if (data['status'] == true && data['users'] is List) {
      return (data['users'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> inviteUser(
    String playlistId,
    int inviteeId, {
    String? message,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/invite'),
      headers: await _headers(),
      body: jsonEncode({
        'inviteeId': inviteeId,
        if (message != null) 'message': message,
      }),
    );
    return _decode(res);
  }

  static Future<List<Map<String, dynamic>>> getPendingInvitations() async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlist-invitations'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['status'] == true && data['invitations'] is List) {
      return (data['invitations'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> respondInvitation(
    int invId,
    String action,
  ) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist-invitations/$invId/respond'),
      headers: await _headers(),
      body: jsonEncode({'action': action}),
    );
    return _decode(res);
  }

  // ── Song Suggestions & Voting ───────────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> getSuggestions(String playlistId) async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/suggestions'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['status'] == true && data['suggestions'] is List) {
      return (data['suggestions'] as List)
          .map((e) => normalizeSongMap(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> suggestSong(
    String playlistId, {
    String? songId,
    String? audioUrl,
    String? audioName,
    String? imageUrl,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/suggestions'),
      headers: await _headers(),
      body: jsonEncode({
        if (songId != null) 'songId': songId,
        if (audioUrl != null) 'audioUrl': audioUrl,
        if (audioName != null) 'audioName': audioName,
        if (imageUrl != null) 'imageUrl': imageUrl,
      }),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> voteSuggestion(
    String playlistId,
    int sugId,
    String vote,
  ) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/suggestions/$sugId/vote'),
      headers: await _headers(),
      body: jsonEncode({'vote': vote}),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> moderateSuggestion(
    String playlistId,
    int sugId,
    String action,
  ) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/suggestions/$sugId/moderate'),
      headers: await _headers(),
      body: jsonEncode({'action': action}),
    );
    return _decode(res);
  }

  // ── Activity, Comments & Reporting ──────────────────────────────────────────
  static Future<List<Map<String, dynamic>>> getActivity(String playlistId) async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/activity'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['status'] == true && data['activity'] is List) {
      return (data['activity'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  static Future<List<Map<String, dynamic>>> getComments(String playlistId) async {
    final res = await http.get(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/comments'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['status'] == true && data['comments'] is List) {
      return (data['comments'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> addComment(
    String playlistId,
    String text, {
    int? parentId,
    String? replyToUserName,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/comments'),
      headers: await _headers(),
      body: jsonEncode({
        'text': text,
        if (parentId != null) 'parentId': parentId,
        if (replyToUserName != null) 'replyToUserName': replyToUserName,
      }),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> toggleCommentLike(
    String playlistId,
    int commentId,
  ) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/comments/$commentId/like'),
      headers: await _headers(),
      body: jsonEncode({}),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> deleteComment(
    String playlistId,
    int commentId,
  ) async {
    final res = await http.delete(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/comments/$commentId'),
      headers: await _headers(jsonContent: false),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> reportPlaylist(
    String playlistId, {
    required String reason,
    String? details,
    int? reportedUserId,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/collaborative-playlist/$playlistId/report'),
      headers: await _headers(),
      body: jsonEncode({
        'reason': reason,
        if (details != null) 'details': details,
        if (reportedUserId != null) 'reportedUserId': reportedUserId,
      }),
    );
    return _decode(res);
  }

  // ── Listen Together REST Session Endpoints ──────────────────────────────────
  static Future<Map<String, dynamic>> startListenTogether({
    String? playlistId,
    String? quickCreateName,
    String? controlMode,
    String? songId,
    int positionMs = 0,
    bool autoPlay = false,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/listen-together/start'),
      headers: await _headers(),
      body: jsonEncode({
        if (playlistId != null) 'playlistId': playlistId,
        if (quickCreateName != null) 'quickCreateName': quickCreateName,
        if (controlMode != null) 'controlMode': controlMode,
        if (songId != null) 'songId': songId,
        'positionMs': positionMs,
        'autoPlay': autoPlay,
      }),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> joinListenTogether({
    String? sessionCode,
    String? inviteCode,
    String? sessionId,
    String? playlistId,
  }) async {
    final res = await http.post(
      Uri.parse('$apiBase/listen-together/join'),
      headers: await _headers(),
      body: jsonEncode({
        if (sessionCode != null) 'sessionCode': sessionCode,
        if (inviteCode != null) 'inviteCode': inviteCode,
        if (sessionId != null) 'sessionId': sessionId,
        if (playlistId != null) 'playlistId': playlistId,
      }),
    );
    return _decode(res);
  }

  static Future<List<Map<String, dynamic>>> getActiveSessions() async {
    final res = await http.get(
      Uri.parse('$apiBase/listen-together/active'),
      headers: await _headers(jsonContent: false),
    );
    final data = _decode(res);
    if (data['status'] == true && data['sessions'] is List) {
      return (data['sessions'] as List)
          .map((e) => Map<String, dynamic>.from(e as Map))
          .toList();
    }
    return [];
  }

  static Future<Map<String, dynamic>> updateSessionMode(
    String sessionId,
    String controlMode,
  ) async {
    final res = await http.put(
      Uri.parse('$apiBase/listen-together/$sessionId/mode'),
      headers: await _headers(),
      body: jsonEncode({'controlMode': controlMode}),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> transferSessionHost(
    String sessionId,
    int newHostUserId,
  ) async {
    final res = await http.post(
      Uri.parse('$apiBase/listen-together/$sessionId/transfer-host'),
      headers: await _headers(),
      body: jsonEncode({'newHostUserId': newHostUserId}),
    );
    return _decode(res);
  }

  static Future<Map<String, dynamic>> endSession(String sessionId) async {
    final res = await http.post(
      Uri.parse('$apiBase/listen-together/$sessionId/end'),
      headers: await _headers(),
      body: jsonEncode({}),
    );
    return _decode(res);
  }
}

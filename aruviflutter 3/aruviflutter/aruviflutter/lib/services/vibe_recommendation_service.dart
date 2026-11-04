import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/artist_category.dart';
import 'database_service.dart';
import 'audio_service.dart';
import 'expression_classifier.dart';

class VibeRecommendationService {
  static const Map<VibeCategory, List<String>> _vibeKeywords = {
    VibeCategory.happy: [
      'happy', 'party', 'dance', 'celebration', 'fun', 'positive', 'kuthu', 'celebrate', 'energy', 'vibe', 'festival', 'beat', 'cheer', 'joy'
    ],
    VibeCategory.sad: [
      'melody', 'emotional', 'calm', 'sad', 'heartbreak', 'love failure', 'tears', 'pain', 'lonely', 'feeling', 'soul', 'soothing', 'sorrow'
    ],
    VibeCategory.neutral: [
      'chill', 'relax', 'focus', 'acoustic', 'peaceful', 'lofi', 'pleasant', 'smooth', 'coffee', 'study', 'zen', 'ambient'
    ],
    VibeCategory.surprised: [
      'trending', 'new', 'energetic', 'viral', 'latest', 'fresh', 'chartbusters', 'top', 'new release', 'blast', 'shock', 'hits'
    ],
    VibeCategory.intense: [
      'workout', 'rock', 'high energy', 'mass', 'gym', 'action', 'fast beat', 'boost', 'power', 'heavy', 'thunder', 'beast'
    ],
  };

  /// Primary recommendation method: Tries online API first, falls back to identical
  /// on-device ranking algorithm if offline or network error occurs.
  static Future<List<ArtistCategory>> getRecommendations({
    required VibeCategory vibe,
    List<ArtistCategory>? cachedCategories,
  }) async {
    try {
      final onlinePlaylists = await _fetchOnlineRecommendations(vibe);
      if (onlinePlaylists.isNotEmpty) {
        debugPrint('✅ [VibeRec] Loaded ${onlinePlaylists.length} playlists from backend API');
        return onlinePlaylists;
      }
    } catch (e) {
      debugPrint('⚠️ [VibeRec] Remote fetch error, falling back to local ranking: $e');
    }

    // Identical Offline Ranking Algorithm
    return _rankOfflineCategories(vibe, cachedCategories);
  }

  // ── Online API Call ───────────────────────────────────────────────
  static Future<List<ArtistCategory>> _fetchOnlineRecommendations(VibeCategory vibe) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('access_token') ?? '';
    final auth = token.startsWith('Bearer ') ? token : 'Bearer $token';

    final url = Uri.parse('https://aruvi.thirai.net/api/recommendations/vibe?category=${vibe.nameUpper}');
    final response = await http.get(
      url,
      headers: {
        'Authorization': auth,
        'Content-Type': 'application/json',
      },
    ).timeout(const Duration(seconds: 4));

    if (response.statusCode == 200) {
      final data = json.decode(response.body);
      final list = data['playlists'] as List?;
      if (list != null && list.isNotEmpty) {
        return list.map((item) => ArtistCategory.fromJson(item)).toList();
      }
    }
    return [];
  }

  // ── Offline / Fallback Ranking (Identical 50/25/15/10 Formula) ──────
  static Future<List<ArtistCategory>> _rankOfflineCategories(
    VibeCategory vibe,
    List<ArtistCategory>? providedCategories,
  ) async {
    final keywords = _vibeKeywords[vibe] ?? [];
    final db = DatabaseService();

    // 1. Gather all local categories
    final Map<String, ArtistCategory> categoryMap = {};
    if (providedCategories != null) {
      for (final c in providedCategories) {
        if (c.categoryId != null) categoryMap[c.categoryId!] = c;
      }
    }

    // Read cached sections from SQLite
    for (final endpoint in ['api/home', 'api/artist', 'api/devotional']) {
      try {
        final cached = await db.getApiCache(endpoint);
        if (cached != null) {
          final data = json.decode(cached);
          final sections = data['sections'] as List?;
          if (sections != null) {
            for (final sec in sections) {
              final cats = sec['categories'] as List?;
              if (cats != null) {
                for (final c in cats) {
                  final catObj = ArtistCategory.fromJson(c);
                  if (catObj.categoryId != null) {
                    categoryMap[catObj.categoryId!] = catObj;
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    final allCategories = categoryMap.values.toList();
    if (allCategories.isEmpty) return [];

    // 2. Fetch User Likes & Recent History
    final userFavoriteArtists = <String>{};
    final userLikedCatIds = <String>{};
    try {
      final likedSongs = await db.getLikedSongs();
      for (final s in likedSongs) {
        if (s.categoryId != null) userLikedCatIds.add(s.categoryId!.toLowerCase());
        if (s.actorName != null && s.actorName!.isNotEmpty) userFavoriteArtists.add(s.actorName!.toLowerCase());
        if (s.singerName != null && s.singerName!.isNotEmpty) userFavoriteArtists.add(s.singerName!.toLowerCase());
        if (s.musicDirector != null && s.musicDirector!.isNotEmpty) userFavoriteArtists.add(s.musicDirector!.toLowerCase());
      }
    } catch (_) {}

    final recentAudio = AudioService();
    final recentCatIds = <String>{};
    for (final s in recentAudio.playlist) {
      if (s.categoryId != null) recentCatIds.add(s.categoryId!.toLowerCase());
    }

    // 3. Score every category: 50% Vibe + 25% User + 15% Popularity + 10% Recent
    final scored = <_ScoredCategory>[];

    for (final cat in allCategories) {
      final nameLower = (cat.categoryName ?? '').toLowerCase();
      final songs = cat.songs;
      final songCount = songs.length;

      // A. Vibe Match (50%)
      double vibeScore = 0.2;
      int keywordHits = 0;
      for (final kw in keywords) {
        if (nameLower.contains(kw)) keywordHits += 2;
      }
      for (final s in songs) {
        final sTitle = (s.audioName ?? '').toLowerCase();
        final sGenre = (s.genre ?? '').toLowerCase();
        for (final kw in keywords) {
          if (sTitle.contains(kw) || sGenre.contains(kw)) {
            keywordHits++;
            break;
          }
        }
      }
      if (keywordHits >= 4) {
        vibeScore = 0.95;
      } else if (keywordHits >= 2) {
        vibeScore = 0.85;
      } else if (keywordHits >= 1) {
        vibeScore = 0.70;
      } else {
        vibeScore = 0.35;
      }

      // B. User History (25%)
      double userScore = 0.5;
      if (userFavoriteArtists.isNotEmpty || userLikedCatIds.isNotEmpty) {
        int matchingSongs = 0;
        for (final s in songs) {
          final actor = (s.actorName ?? '').toLowerCase();
          final singer = (s.singerName ?? '').toLowerCase();
          final director = (s.musicDirector ?? '').toLowerCase();
          if (userFavoriteArtists.contains(actor) ||
              userFavoriteArtists.contains(singer) ||
              userFavoriteArtists.contains(director)) {
            matchingSongs++;
          }
        }
        final ratio = songCount > 0 ? (matchingSongs / songCount) : 0.0;
        final isLiked = userLikedCatIds.contains((cat.categoryId ?? '').toLowerCase()) ? 0.3 : 0.0;
        userScore = (ratio * 0.7 + isLiked + 0.2).clamp(0.0, 1.0);
      }

      // C. Popularity (15%)
      double popScore = 0.4;
      if (songCount >= 20) {
        popScore = 0.95;
      } else if (songCount >= 10) {
        popScore = 0.85;
      } else if (songCount >= 5) {
        popScore = 0.70;
      } else if (songCount >= 1) {
        popScore = 0.50;
      }

      // D. Recent Activity (10%)
      final recentScore = recentCatIds.contains((cat.categoryId ?? '').toLowerCase()) ? 1.0 : 0.4;

      final finalScore = (0.50 * vibeScore) + (0.25 * userScore) + (0.15 * popScore) + (0.10 * recentScore);
      scored.add(_ScoredCategory(category: cat, score: (finalScore * 100).round(), songCount: songCount));
    }

    scored.sort((a, b) => b.score.compareTo(a.score));

    final withSongs = scored.where((s) => s.songCount > 0).toList();
    final pool = withSongs.length >= 3 ? withSongs : scored;
    return pool.take(5).map((s) => s.category).toList();
  }
}

class _ScoredCategory {
  final ArtistCategory category;
  final int score;
  final int songCount;
  const _ScoredCategory({required this.category, required this.score, required this.songCount});
}

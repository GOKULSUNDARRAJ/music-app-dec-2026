import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/audio_model.dart';
import '../models/artist_category.dart';
import 'database_service.dart';
import 'audio_service.dart';
import 'voice_command_service.dart';

enum AppActionType {
  openSettings,
  openScanVibe,
  openTvLink,
  openSearch,
  openLiked,
  openDownloads,
  openBlends,
}

class AppAction {
  final String label;
  final IconData icon;
  final AppActionType type;

  const AppAction({
    required this.label,
    required this.icon,
    required this.type,
  });

  Map<String, dynamic> toJson() => {
        'label': label,
        'type': type.name,
      };

  static IconData iconForType(AppActionType type) {
    switch (type) {
      case AppActionType.openSettings:
        return Icons.settings_outlined;
      case AppActionType.openScanVibe:
        return Icons.camera_alt_outlined;
      case AppActionType.openTvLink:
        return Icons.tv;
      case AppActionType.openSearch:
        return Icons.search;
      case AppActionType.openLiked:
        return Icons.favorite_border;
      case AppActionType.openDownloads:
        return Icons.cloud_download_outlined;
      case AppActionType.openBlends:
        return Icons.merge_type;
    }
  }

  factory AppAction.fromJson(Map<String, dynamic> json) {
    final type = AppActionType.values.firstWhere(
      (e) => e.name == json['type'],
      orElse: () => AppActionType.openSearch,
    );
    return AppAction(
      label: json['label'] as String? ?? '',
      icon: iconForType(type),
      type: type,
    );
  }
}

class ChatMessage {
  final String id;
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final List<AudioModel>? songs;
  final List<ArtistCategory>? playlists;
  final List<AppAction>? appActions;

  ChatMessage({
    required this.id,
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.songs,
    this.playlists,
    this.appActions,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'text': text,
        'isUser': isUser,
        'timestamp': timestamp.millisecondsSinceEpoch,
        'songs': songs?.map((s) => s.toJson()).toList(),
        'playlists': playlists?.map((p) => p.toJson()).toList(),
        'appActions': appActions?.map((a) => a.toJson()).toList(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String? ?? DateTime.now().millisecondsSinceEpoch.toString(),
        text: json['text'] as String? ?? '',
        isUser: json['isUser'] as bool? ?? false,
        timestamp: DateTime.fromMillisecondsSinceEpoch(
          json['timestamp'] as int? ?? DateTime.now().millisecondsSinceEpoch,
        ),
        songs: (json['songs'] as List?)
            ?.map((s) => AudioModel.fromJson(Map<String, dynamic>.from(s as Map)))
            .toList(),
        playlists: (json['playlists'] as List?)
            ?.map((p) => ArtistCategory.fromJson(Map<String, dynamic>.from(p as Map)))
            .toList(),
        appActions: (json['appActions'] as List?)
            ?.map((a) => AppAction.fromJson(Map<String, dynamic>.from(a as Map)))
            .toList(),
      );
}

class ChatBotService {
  static final ChatBotService _instance = ChatBotService._internal();
  factory ChatBotService() => _instance;
  ChatBotService._internal();

  static const String _storageKey = 'aruvi_chatbot_history_v1';
  final List<ChatMessage> _messages = [];
  bool _isLoaded = false;

  List<ChatMessage> get messages => List.unmodifiable(_messages);

  /// Load persistent chat history from SharedPreferences
  Future<List<ChatMessage>> loadHistory() async {
    if (_isLoaded && _messages.isNotEmpty) {
      return _messages;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedJson = prefs.getString(_storageKey);
      if (savedJson != null && savedJson.trim().isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(savedJson);
        _messages.clear();
        for (final item in decoded) {
          try {
            _messages.add(ChatMessage.fromJson(Map<String, dynamic>.from(item as Map)));
          } catch (e) {
            debugPrint('[ChatBotService] Error parsing saved message: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('[ChatBotService] Error loading history: $e');
    }

    if (_messages.isEmpty) {
      _messages.add(_createWelcomeMessage());
    }

    _isLoaded = true;
    return _messages;
  }

  /// Save persistent chat history to SharedPreferences
  Future<void> saveHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _messages.map((m) => m.toJson()).toList();
      await prefs.setString(_storageKey, jsonEncode(list));
    } catch (e) {
      debugPrint('[ChatBotService] Error saving history: $e');
    }
  }

  /// Clear chat history completely until user requests it
  Future<void> clearHistory() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey);
    } catch (_) {}

    _messages.clear();
    _messages.add(_createWelcomeMessage());
    await saveHistory();
  }

  ChatMessage _createWelcomeMessage() {
    return ChatMessage(
      id: 'welcome',
      text: '👋 **Hello! I\'m your Aruvi AI Music Assistant.**\n\n'
          'I can recommend songs, find playlists, or help you with any feature in the Aruvi app.\n\n'
          'What would you like to listen to today?',
      isUser: false,
      timestamp: DateTime.now(),
      appActions: const [
        AppAction(label: 'Party Playlists', icon: Icons.album_outlined, type: AppActionType.openSearch),
        AppAction(label: 'Scan Your Vibe', icon: Icons.camera_alt_outlined, type: AppActionType.openScanVibe),
        AppAction(label: 'Link Android TV', icon: Icons.tv, type: AppActionType.openTvLink),
      ],
    );
  }

  /// Record user message
  void addUserMessage(ChatMessage msg) {
    _messages.add(msg);
    saveHistory();
  }

  /// Processes user input and produces a bot message with text, songs, playlists, or app actions.
  Future<ChatMessage> processMessage(String rawInput) async {
    final input = rawInput.trim();
    final lower = input.toLowerCase();

        // Check for playback voice commands
    final playback = VoiceCommandService.parseVoiceCommand(input);
    if (playback != null) {
      if (playback.type == VoiceActionType.play) {
        AudioService().play();
        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: '▶ **Playing music**.',
          isUser: false,
          timestamp: DateTime.now(),
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      } else if (playback.type == VoiceActionType.pause) {
        AudioService().pause();
        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: '⏸ **Music paused**.',
          isUser: false,
          timestamp: DateTime.now(),
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      } else if (playback.type == VoiceActionType.next) {
        AudioService().skipToNext();
        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: '⏭ **Skipped to next song**.',
          isUser: false,
          timestamp: DateTime.now(),
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      } else if (playback.type == VoiceActionType.previous) {
        AudioService().skipToPrevious();
        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: '⏮ **Playing previous song**.',
          isUser: false,
          timestamp: DateTime.now(),
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      }
    }

    // 1. Check if user is asking about the app or features
    final appHelpMessage = _checkAppHelp(lower);
    if (appHelpMessage != null) {
      _messages.add(appHelpMessage);
      await saveHistory();
      return appHelpMessage;
    }

    // 2. Check for playlist requests
    final isPlaylistRequest = _isPlaylistQuery(lower);
    final isSongRequest = _isSongQuery(lower);

    // Clean search keywords for database search
    final cleanKeyword = _extractSearchTerm(lower);

    try {
      final searchResult = await DatabaseService().searchApi(
        cleanKeyword.isNotEmpty ? cleanKeyword : input,
        limit: 15,
      );

      final List<AudioModel> songs = (searchResult['songs'] as List<AudioModel>?) ?? [];
      final List<ArtistCategory> playlists = (searchResult['playlists'] as List<ArtistCategory>?) ?? [];

      // If user specifically asked for playlists
      if (isPlaylistRequest && playlists.isNotEmpty) {
        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: 'Here are recommended playlists matching "${cleanKeyword.isNotEmpty ? cleanKeyword : input}". Tap any playlist to explore its full tracklist:',
          isUser: false,
          timestamp: DateTime.now(),
          playlists: playlists,
          songs: songs.isNotEmpty ? songs.take(4).toList() : null,
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      }

      // If user specifically asked for songs or general recommendation
      if (songs.isNotEmpty || playlists.isNotEmpty) {
        String replyText;
        if (isSongRequest) {
          replyText = 'Here are recommended songs for "${cleanKeyword.isNotEmpty ? cleanKeyword : input}". Tap any song to play it immediately:';
        } else if (playlists.isNotEmpty && songs.isNotEmpty) {
          replyText = 'Found playlists and songs for "${cleanKeyword.isNotEmpty ? cleanKeyword : input}". Tap a song to play or a playlist to open:';
        } else if (songs.isNotEmpty) {
          replyText = 'Here are the best song recommendations for you. Tap to start playback:';
        } else {
          replyText = 'Here are matching playlists for you:';
        }

        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: replyText,
          isUser: false,
          timestamp: DateTime.now(),
          songs: songs.isNotEmpty ? songs.take(8).toList() : null,
          playlists: playlists.isNotEmpty ? playlists.take(6).toList() : null,
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      }
    } catch (e) {
      debugPrint('[ChatBotService] search error: $e');
    }

    // 3. Fallback: try fetching popular songs
    try {
      final popular = await DatabaseService().getAllSongs(query: cleanKeyword.isNotEmpty ? cleanKeyword : 'hits');
      if (popular.isNotEmpty) {
        final reply = ChatMessage(
          id: DateTime.now().millisecondsSinceEpoch.toString(),
          text: 'Here are some top tracks you might enjoy. Tap any track to play:',
          isUser: false,
          timestamp: DateTime.now(),
          songs: popular.take(6).toList(),
        );
        _messages.add(reply);
        await saveHistory();
        return reply;
      }
    } catch (_) {}

    // 4. Default conversational response if no songs found
    final reply = ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: 'I couldn\'t find specific songs or playlists for "$input". Try searching for an artist like "Anirudh" or "Yuvan", a genre like "Melody", or ask me about Aruvi app features!',
      isUser: false,
      timestamp: DateTime.now(),
      appActions: const [
        AppAction(label: 'Search Music', icon: Icons.search, type: AppActionType.openSearch),
        AppAction(label: 'Scan Your Vibe', icon: Icons.camera_alt_outlined, type: AppActionType.openScanVibe),
        AppAction(label: 'Link TV Device', icon: Icons.tv, type: AppActionType.openTvLink),
      ],
    );
    _messages.add(reply);
    await saveHistory();
    return reply;
  }

  /// Checks if the query is an inquiry about the app, features, or tutorials.
  ChatMessage? _checkAppHelp(String lower) {
    // What is Aruvi / About app / Features
    if (lower.contains('what is aruvi') ||
        lower.contains('about app') ||
        lower.contains('about aruvi') ||
        lower.contains('who are you') ||
        lower.contains('features') ||
        lower.contains('tell me about app') ||
        lower == 'help' ||
        lower == 'hi' ||
        lower == 'hello') {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '🎵 Welcome to **Aruvi Music**!\n\n'
            'Aruvi is your ultimate music streaming companion with high-fidelity sound and smart features:\n'
            '• **Smart Recommendations**: Curated playlists, top hits, and artist collections.\n'
            '• **Scan Your Vibe**: Detects your mood using AI camera facial expressions and plays music tailored to how you feel.\n'
            '• **Offline Downloads**: Save full playlists and tracks for listening with zero internet.\n'
            '• **Hands-free Voice Commands**: Say "open mic" or "open search page and search [song]" anytime.\n'
            '• **Android TV Linking**: Wirelessly pair and control your Android TV music directly from your phone.\n'
            '• **Custom Playlists & Blends**: Combine music tastes with friends into shared playlists.',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Scan Your Vibe', icon: Icons.camera_alt_outlined, type: AppActionType.openScanVibe),
          AppAction(label: 'Link Android TV', icon: Icons.tv, type: AppActionType.openTvLink),
          AppAction(label: 'Go to Settings', icon: Icons.settings_outlined, type: AppActionType.openSettings),
        ],
      );
    }

    // How to download / offline listening
    if (lower.contains('download') || lower.contains('offline') || lower.contains('no internet')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '📥 **How to Download Songs for Offline Play:**\n\n'
            '1. On any song in Search, Home, or Playlist, tap the **three dots (⋮)**.\n'
            '2. Select **"Download Song"** from the options.\n'
            '3. To download an entire playlist, open the playlist and tap the download icon at the top.\n'
            '4. Access all downloaded music anytime from **Library > Downloaded Songs** with zero data usage!',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Downloaded Songs', icon: Icons.cloud_download_outlined, type: AppActionType.openDownloads),
        ],
      );
    }

    // How to link Android TV
    if (lower.contains('tv') || lower.contains('television') || lower.contains('android tv') || lower.contains('pair')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '📺 **How to Connect Your Android TV:**\n\n'
            '1. Launch the **Aruvi TV App** on your television.\n'
            '2. A QR code and a 6-digit pairing code will appear on the TV screen.\n'
            '3. On this mobile app, open the camera scanner (top-right of Library) or go to **Settings > Link TV Device**.\n'
            '4. Scan the QR code or enter the 6-digit code to link instantly. You can now browse and control TV playback straight from your phone!',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Link TV Device', icon: Icons.tv, type: AppActionType.openTvLink),
        ],
      );
    }

    // Scan Your Vibe / Mood recommendations
    if (lower.contains('vibe') || lower.contains('face') || lower.contains('mood') || lower.contains('scan')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '📸 **Scan Your Vibe - Mood Recognition:**\n\n'
            'Scan Your Vibe uses intelligent on-device computer vision to detect your facial expression (Happy, Energetic, Calm, Romantic, or Melancholy) and instantly serves a personalized playlist matching your energy!\n\n'
            'Tap below to try it now:',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Scan Your Vibe', icon: Icons.camera_alt_outlined, type: AppActionType.openScanVibe),
        ],
      );
    }

    // Hands-Free Voice Commands
    if (lower.contains('voice') || lower.contains('open mic') || lower.contains('speech') || lower.contains('mic')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '🎙 **Hands-Free Voice Commands:**\n\n'
            'While the Aruvi app is open, you can speak naturally anytime:\n'
            '• **"Open mic"**: Opens the voice listening sheet with real-time audio wave reactivity.\n'
            '• **"Open search page and search [query]"**: Jumps straight to search and fetches results.\n'
            '• **"Search [query]"** (e.g. *"Search Anirudh"*): Directly executes music search.\n'
            '• **"Open home"** or **"Open library"**: Quick tab navigation.\n\n'
            'You can enable or disable hands-free voice commands in Settings.',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Voice Settings', icon: Icons.settings_outlined, type: AppActionType.openSettings),
        ],
      );
    }

    // Custom Playlists & Blends
    if (lower.contains('playlist create') || lower.contains('create playlist') || lower.contains('make playlist') || lower.contains('blend')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '✨ **Creating Playlists & Blends:**\n\n'
            '• **Create Playlist**: Tap the **(+) Create** icon on the bottom navigation bar and select **"Create Playlist"**.\n'
            '• **Add Songs**: Tap **(⋮)** on any song and choose **"Add to Playlist"**.\n'
            '• **My Blends**: Combine your taste profile with friends to generate a daily collaborative mix under **Library > My Blends**.',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'My Blends', icon: Icons.merge_type, type: AppActionType.openBlends),
        ],
      );
    }

    // Clip mode & duration
    if (lower.contains('clip') || lower.contains('loop') || lower.contains('repeat')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '🔁 **Clip Looping Mode:**\n\n'
            'Clip mode allows you to repeat custom segments (5 to 100 seconds) of any track. You can customize the default clip duration under **Settings > Clip Settings**.',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Settings', icon: Icons.settings_outlined, type: AppActionType.openSettings),
        ],
      );
    }

    // Liked songs / Favorites
    if (lower.contains('like') || lower.contains('favorite') || lower.contains('favourite')) {
      return ChatMessage(
        id: DateTime.now().millisecondsSinceEpoch.toString(),
        text: '❤️ **Liked Songs:**\n\n'
            'Tap the heart icon on any playing song to save it to your favorites. View all your favorite songs anytime in **Library > Your Likes**.',
        isUser: false,
        timestamp: DateTime.now(),
        appActions: const [
          AppAction(label: 'Your Likes', icon: Icons.favorite_border, type: AppActionType.openLiked),
        ],
      );
    }

    return null;
  }

  bool _isPlaylistQuery(String lower) {
    return lower.contains('playlist') ||
        lower.contains('playlists') ||
        lower.contains('album') ||
        lower.contains('albums') ||
        lower.contains('collection');
  }

  bool _isSongQuery(String lower) {
    return lower.contains('song') ||
        lower.contains('songs') ||
        lower.contains('track') ||
        lower.contains('music') ||
        lower.contains('play') ||
        lower.contains('recommend') ||
        lower.contains('sing');
  }

  String _extractSearchTerm(String lower) {
    String clean = lower;
    final stopWords = [
      'can you', 'please', 'i want', 'give me', 'show me', 'recommend',
      'search for', 'search', 'play', 'find', 'playlist of', 'playlists of',
      'playlist', 'playlists', 'songs of', 'song of', 'songs', 'song',
      'some', 'best', 'top', 'hits', 'tracks', 'music'
    ];

    for (final word in stopWords) {
      clean = clean.replaceAll(RegExp('\\b$word\\b', caseSensitive: false), ' ');
    }
    clean = clean.replaceAll(RegExp(r'\s+'), ' ').trim();
    return clean;
  }
}

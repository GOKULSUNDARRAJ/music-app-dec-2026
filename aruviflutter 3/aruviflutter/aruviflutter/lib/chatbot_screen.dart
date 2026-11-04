import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'models/audio_model.dart';
import 'models/artist_category.dart';
import 'playlist_screen.dart';
import 'settings_screen.dart';
import 'scan_vibe_camera_screen.dart';
import 'link_tv_screen.dart';
import 'downloaded_screen.dart';
import 'liked_screen.dart';
import 'blend_screen.dart';
import 'vibe_result_screen.dart';
import 'services/audio_service.dart';
import 'services/chatbot_service.dart';
import 'services/search_trigger_service.dart';
import 'widgets/safe_network_image.dart';
import 'widgets/voice_search_sheet.dart';
import 'main_activity.dart';

class ChatBotScreen extends StatefulWidget {
  const ChatBotScreen({super.key});

  @override
  State<ChatBotScreen> createState() => _ChatBotScreenState();
}

class _ChatBotScreenState extends State<ChatBotScreen> {
  final TextEditingController _textController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  List<ChatMessage> _messages = [];
  bool _isLoadingHistory = true;
  bool _isThinking = false;

  @override
  void initState() {
    super.initState();
    _loadChatHistory();
  }

  Future<void> _loadChatHistory() async {
    final history = await ChatBotService().loadHistory();
    if (mounted) {
      setState(() {
        _messages = List.from(history);
        _isLoadingHistory = false;
      });
      _scrollToBottom();
    }
  }

  Future<void> _sendMessage(String text) async {
    final query = text.trim();
    if (query.isEmpty) return;

    _textController.clear();
    FocusScope.of(context).unfocus();

    final userMsg = ChatMessage(
      id: DateTime.now().millisecondsSinceEpoch.toString(),
      text: query,
      isUser: true,
      timestamp: DateTime.now(),
    );

    ChatBotService().addUserMessage(userMsg);

    setState(() {
      _messages = List.from(ChatBotService().messages);
      _isThinking = true;
    });

    _scrollToBottom();

    // Process query through ChatBotService
    await ChatBotService().processMessage(query);

    if (mounted) {
      setState(() {
        _isThinking = false;
        _messages = List.from(ChatBotService().messages);
      });
      _scrollToBottom();
    }
  }

  Future<void> _startVoiceInput() async {
    FocusScope.of(context).unfocus();
    final spoken = await VoiceSearchSheet.show(context);
    if (spoken == '__playback_action_handled__') {
      debugPrint('[ARUVI_VOICE] Voice playback action executed from ChatBotScreen voice input');
      return;
    }
    if (spoken != null && spoken.trim().isNotEmpty) {
      _sendMessage(spoken.trim());
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 200,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void _handleAppAction(AppAction action) async {
    switch (action.type) {
      case AppActionType.openSettings:
        Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
        break;
      case AppActionType.openScanVibe:
        final detectedVibe = await Navigator.of(context, rootNavigator: true).push(
          PageRouteBuilder(
            fullscreenDialog: true,
            pageBuilder: (context, animation, secondaryAnimation) => const ScanVibeCameraScreen(),
            transitionsBuilder: (context, animation, secondaryAnimation, child) {
              return FadeTransition(opacity: animation, child: child);
            },
          ),
        );
        if (mounted && detectedVibe != null) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => VibeResultScreen(vibe: detectedVibe),
            ),
          );
        }
        break;
      case AppActionType.openTvLink:
        Navigator.push(context, MaterialPageRoute(builder: (_) => const LinkTvScreen()));
        break;
      case AppActionType.openSearch:
        if (Navigator.canPop(context)) {
          Navigator.pop(context);
        }
        SearchTriggerService.instance.triggerSearch('party');
        break;
      case AppActionType.openLiked:
        Navigator.push(context, MaterialPageRoute(builder: (_) => const LikedScreen()));
        break;
      case AppActionType.openDownloads:
        Navigator.push(context, MaterialPageRoute(builder: (_) => const DownloadedScreen()));
        break;
      case AppActionType.openBlends:
        Navigator.push(context, MaterialPageRoute(builder: (_) => const BlendScreen()));
        break;
    }
  }

  void _playSong(AudioModel song, List<AudioModel> songList) {
    HapticFeedback.lightImpact();
    final index = songList.indexWhere((s) => s.songId == song.songId);
    AudioService().playSongs(
      songList,
      initialIndex: index != -1 ? index : 0,
      playlistName: 'AI Recommendation',
    );
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF22242B),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
        content: Row(
          children: [
            const Icon(Icons.play_circle_fill, color: Color(0xFFEB1C24), size: 20),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Playing: ${song.audioName ?? "Song"}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openPlaylist(ArtistCategory playlist) {
    HapticFeedback.lightImpact();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlaylistScreen(
          title: playlist.categoryName ?? 'Playlist',
          subtitle: 'Playlist',
          categoryId: playlist.categoryId ?? '',
          imageUrl: playlist.categoryImage ?? '',
          songs: playlist.songs,
        ),
      ),
    );
  }

  Future<void> _clearHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF22242B),
        title: const Text('Clear Chat History', style: TextStyle(color: Colors.white)),
        content: const Text(
          'Are you sure you want to clear your conversation with the assistant?',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel', style: TextStyle(color: Colors.white60)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Clear', style: TextStyle(color: Color(0xFFEB1C24), fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await ChatBotService().clearHistory();
      if (mounted) {
        setState(() {
          _messages = List.from(ChatBotService().messages);
        });
        _scrollToBottom();
      }
    }
  }

  @override
  void dispose() {
    MainActivity.hideBottomNavAndPlayer.value = false;
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, result) {
        MainActivity.hideBottomNavAndPlayer.value = false;
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF151515),
      appBar: AppBar(
        backgroundColor: const Color(0xFF1E1E1E),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            }
          },
        ),
        title: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFFEB1C24),
              ),
              child: ClipOval(
                child: Image.asset(
                  'assets/images/app_icon.png',
                  width: 38,
                  height: 38,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Icon(Icons.waves, color: Colors.white, size: 22),
                ),
              ),
            ),
            const SizedBox(width: 12),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Aruvi Assistant',
                  style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.bold),
                ),
                Text(
                  'Online • Music & Help',
                  style: TextStyle(color: Colors.white54, fontSize: 11),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: Colors.white70),
            tooltip: 'Clear Chat History',
            onPressed: _clearHistory,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            // Chat message list
            Expanded(
              child: _isLoadingHistory
                  ? const Center(
                      child: CircularProgressIndicator(color: Color(0xFFEB1C24)),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      itemCount: _messages.length + (_isThinking ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index == _messages.length && _isThinking) {
                          return _buildThinkingBubble();
                        }
                        final msg = _messages[index];
                        return _buildMessageItem(msg);
                      },
                    ),
            ),

            // Input Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF1E1E1E),
                border: Border(top: BorderSide(color: Colors.white.withValues(alpha: 0.08))),
              ),
              child: Row(
                children: [
                  // Mic button
                  IconButton(
                    icon: const Icon(Icons.mic, color: Color(0xFFEB1C24), size: 24),
                    tooltip: 'Speak message',
                    onPressed: _startVoiceInput,
                  ),
                  // Text input
                  Expanded(
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      alignment: Alignment.center,
                      child: TextField(
                        controller: _textController,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        decoration: InputDecoration(
                          hintText: 'Ask for songs, playlists, or app help...',
                          hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.4), fontSize: 13),
                          border: InputBorder.none,
                          isDense: true,
                        ),
                        onSubmitted: _sendMessage,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  // Send button
                  Container(
                    width: 44,
                    height: 44,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0xFFEB1C24),
                    ),
                    child: IconButton(
                      icon: const Icon(Icons.send_rounded, color: Colors.white, size: 20),
                      onPressed: () => _sendMessage(_textController.text),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

  Widget _buildMessageItem(ChatMessage msg) {
    if (msg.isUser) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFEB1C24), Color(0xFFC4161D)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(18),
                    topRight: Radius.circular(18),
                    bottomLeft: Radius.circular(18),
                    bottomRight: Radius.circular(4),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.25),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ],
                ),
                child: Text(
                  msg.text,
                  style: const TextStyle(color: Colors.white, fontSize: 14.5, height: 1.3),
                ),
              ),
            ),
          ],
        ),
      );
    }

    // Bot message bubble
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            margin: const EdgeInsets.only(right: 8, top: 4),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFEB1C24),
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/images/app_icon.png',
                width: 30,
                height: 30,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(Icons.waves, color: Colors.white, size: 16),
              ),
            ),
          ),
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF23252E),
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(4),
                  topRight: Radius.circular(18),
                  bottomLeft: Radius.circular(18),
                  bottomRight: Radius.circular(18),
                ),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.3),
                    blurRadius: 8,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Formatted message text
                  Text(
                    msg.text,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),

                  // App Action Buttons
                  if (msg.appActions != null && msg.appActions!.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: msg.appActions!.map((action) {
                        return ElevatedButton.icon(
                          onPressed: () => _handleAppAction(action),
                          icon: Icon(action.icon, size: 16),
                          label: Text(action.label),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFEB1C24),
                            foregroundColor: Colors.white,
                            elevation: 1,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold),
                          ),
                        );
                      }).toList(),
                    ),
                  ],

                  // Playlists Cards
                  if (msg.playlists != null && msg.playlists!.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Row(
                      children: [
                        Icon(Icons.album_outlined, color: Color(0xFFEB1C24), size: 18),
                        SizedBox(width: 6),
                        Text(
                          'Recommended Playlists (Tap to open)',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...msg.playlists!.map((pl) => _buildPlaylistCard(pl)),
                  ],

                  // Songs Cards
                  if (msg.songs != null && msg.songs!.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Row(
                      children: [
                        Icon(Icons.music_note_rounded, color: Color(0xFFEB1C24), size: 18),
                        SizedBox(width: 6),
                        Text(
                          'Recommended Songs (Tap to play)',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ...msg.songs!.map((song) => _buildSongCard(song, msg.songs!)),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlaylistCard(ArtistCategory playlist) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: ListTile(
        dense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: SizedBox(
            width: 44,
            height: 44,
            child: playlist.categoryImage != null && playlist.categoryImage!.isNotEmpty
                ? SafeNetworkImage(
                    url: playlist.categoryImage!,
                    fit: BoxFit.cover,
                    memCacheWidth: 100,
                  )
                : Container(
                    color: const Color(0xFF2C2C2C),
                    child: const Icon(Icons.album, color: Color(0xFFEB1C24), size: 24),
                  ),
          ),
        ),
        title: Text(
          playlist.categoryName ?? 'Playlist',
          style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.bold),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          playlist.songs.isNotEmpty ? '${playlist.songs.length} songs • Tap to open' : 'Playlist • Tap to open',
          style: const TextStyle(color: Colors.white54, fontSize: 11.5),
        ),
        trailing: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: const Color(0xFFEB1C24).withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: const Icon(Icons.arrow_forward_ios_rounded, color: Color(0xFFEB1C24), size: 14),
        ),
        onTap: () => _openPlaylist(playlist),
      ),
    );
  }

  Widget _buildSongCard(AudioModel song, List<AudioModel> contextList) {
    return AnimatedBuilder(
      animation: AudioService(),
      builder: (context, _) {
        final bool isCurrent = AudioService().currentSong?.songId == song.songId;
        final bool isPlaying = isCurrent && AudioService().isPlaying;

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: isCurrent
                ? const Color(0xFFEB1C24).withValues(alpha: 0.12)
                : Colors.white.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isCurrent
                  ? const Color(0xFFEB1C24).withValues(alpha: 0.4)
                  : Colors.white.withValues(alpha: 0.08),
            ),
          ),
          child: ListTile(
            dense: true,
            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: SizedBox(
                width: 44,
                height: 44,
                child: song.imageUrl != null && song.imageUrl!.isNotEmpty
                    ? SafeNetworkImage(
                        url: song.imageUrl!,
                        fit: BoxFit.cover,
                        memCacheWidth: 100,
                      )
                    : Container(
                        color: const Color(0xFF2C2C2C),
                        child: const Icon(Icons.music_note, color: Color(0xFFEB1C24), size: 24),
                      ),
              ),
            ),
            title: Text(
              song.audioName ?? 'Unknown Title',
              style: TextStyle(
                color: isCurrent ? const Color(0xFFEB1C24) : Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Text(
              song.displaySubtitle,
              style: const TextStyle(color: Colors.white54, fontSize: 11.5),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: IconButton(
              icon: Icon(
                isPlaying ? Icons.pause_circle_filled : Icons.play_circle_fill,
                color: const Color(0xFFEB1C24),
                size: 32,
              ),
              onPressed: () {
                if (isCurrent) {
                  AudioService().togglePlayPause();
                } else {
                  _playSong(song, contextList);
                }
              },
            ),
            onTap: () => _playSong(song, contextList),
          ),
        );
      },
    );
  }

  Widget _buildThinkingBubble() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 30,
            height: 30,
            margin: const EdgeInsets.only(right: 8),
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              color: Color(0xFFEB1C24),
            ),
            child: ClipOval(
              child: Image.asset(
                'assets/images/app_icon.png',
                width: 30,
                height: 30,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const Icon(Icons.waves, color: Colors.white, size: 16),
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF23252E),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFEB1C24)),
                ),
                SizedBox(width: 10),
                Text(
                  'Searching songs & playlists...',
                  style: TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

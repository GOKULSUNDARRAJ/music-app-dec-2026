import 'dart:async';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'services/audio_service.dart';
import 'services/voice_command_service.dart';
import 'services/dj_api_service.dart';
import 'widgets/dj_waveform_painter.dart';

class DjChatAssistantTab extends StatefulWidget {
  final String? activePlaylistId;
  final ValueChanged<Map<String, dynamic>> onOpenPlaylistInStudio;
  final ValueChanged<Map<String, dynamic>> onPlayMixInLiveDeck;
  final ValueChanged<String> onPlayPreviewUrl;
  final VoidCallback onPickAndUploadLocalAudio;
  final VoidCallback onRefreshAll;

  const DjChatAssistantTab({
    super.key,
    required this.activePlaylistId,
    required this.onOpenPlaylistInStudio,
    required this.onPlayMixInLiveDeck,
    required this.onPlayPreviewUrl,
    required this.onPickAndUploadLocalAudio,
    required this.onRefreshAll,
  });

  @override
  State<DjChatAssistantTab> createState() => _DjChatAssistantTabState();
}

class _DjChatAssistantTabState extends State<DjChatAssistantTab> {
  final TextEditingController _inputController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final stt.SpeechToText _speech = stt.SpeechToText();

  List<Map<String, dynamic>> _conversations = [];
  String? _currentConversationId;
  List<Map<String, dynamic>> _messages = [];
  bool _isTyping = false;
  bool _isListening = false;
  bool _isLightTheme = false;

  // Streaming text animation state for latest assistant message
  String? _streamingMessageId;
  String _streamedSubstring = '';
  Timer? _streamTimer;
  Timer? _mixPollTimer;

  static const List<String> _quickPrompts = [
    'Create a Tamil Kuthu DJ mix',
    'Mix all songs in my playlist',
    'Match all songs to 128 BPM',
    'Increase bass',
    'Make the transition between songs 1 and 2 smoother',
    'Create an energetic club mix',
    'Make a 30-minute mix',
    'Export my playlist as MP3',
  ];

  @override
  void initState() {
    super.initState();
    _loadConversations();
    _mixPollTimer = Timer.periodic(const Duration(seconds: 3), (_) => _pollActiveMixCards());
  }

  @override
  void dispose() {
    _streamTimer?.cancel();
    _mixPollTimer?.cancel();
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadConversations() async {
    final convs = await DjApiService().getConversations();
    if (!mounted) return;
    setState(() {
      _conversations = convs;
    });
    if (convs.isNotEmpty && _currentConversationId == null) {
      await _selectConversation(convs.first['id'].toString());
    }
  }

  Future<void> _selectConversation(String convId) async {
    final res = await DjApiService().getConversationMessages(convId);
    if (!mounted || res == null) return;
    final list = (res['messages'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    setState(() {
      _currentConversationId = convId;
      _messages = list;
    });
    _scrollToBottom();
  }

  void _startNewConversation() {
    setState(() {
      _currentConversationId = null;
      _messages = [];
      _streamingMessageId = null;
    });
  }

  Future<void> _pollActiveMixCards() async {
    bool updated = false;
    for (final msg in _messages) {
      final cards = msg['cards'] as List<dynamic>? ?? [];
      for (int i = 0; i < cards.length; i++) {
        final card = Map<String, dynamic>.from(cards[i] as Map);
        if (card['type'] == 'mix') {
          final data = Map<String, dynamic>.from(card['data'] as Map);
          final status = data['status']?.toString() ?? '';
          if (status == 'processing' || status == 'queued') {
            final fresh = await DjApiService().getMix(data['id'].toString());
            if (fresh != null) {
              card['data'] = fresh;
              cards[i] = card;
              updated = true;
            }
          }
        }
      }
    }
    if (updated && mounted) {
      setState(() {});
      widget.onRefreshAll();
    }
  }

  Future<void> _sendMessage([String? presetText]) async {
    final text = (presetText ?? _inputController.text).trim();
    if (text.isEmpty || _isTyping) return;
    if (presetText == null) {
      _inputController.clear();
    }

    final userMsg = {
      'id': 'local_${DateTime.now().millisecondsSinceEpoch}',
      'role': 'user',
      'content': text,
      'cards': <dynamic>[],
      'tool_calls': <dynamic>[],
    };

    setState(() {
      _messages.add(userMsg);
      _isTyping = true;
    });
    _scrollToBottom();

    final res = await DjApiService().sendChatMessage(
      conversationId: _currentConversationId,
      message: text,
      activePlaylistId: widget.activePlaylistId,
    );

    if (!mounted) return;
    setState(() {
      _isTyping = false;
    });

    if (res != null && res['message'] != null) {
      final newConvId = res['conversation_id']?.toString();
      final asstMsg = Map<String, dynamic>.from(res['message'] as Map);
      setState(() {
        if (newConvId != null) _currentConversationId = newConvId;
        _messages.add(asstMsg);
      });
      _animateStreamingResponse(asstMsg['id'].toString(), asstMsg['content']?.toString() ?? '');
      widget.onRefreshAll();
      _loadConversations();
    } else {
      setState(() {
        _messages.add({
          'id': 'err_${DateTime.now().millisecondsSinceEpoch}',
          'role': 'assistant',
          'content': 'Could not reach the AI DJ Engine right now. Please try again.',
          'cards': <dynamic>[],
          'tool_calls': <dynamic>[],
        });
      });
    }
    _scrollToBottom();
  }

  void _animateStreamingResponse(String msgId, String fullText) {
    _streamTimer?.cancel();
    _streamingMessageId = msgId;
    _streamedSubstring = '';
    int index = 0;
    const int step = 5;
    _streamTimer = Timer.periodic(const Duration(milliseconds: 18), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      index += step;
      if (index >= fullText.length) {
        setState(() {
          _streamedSubstring = fullText;
          _streamingMessageId = null;
        });
        timer.cancel();
      } else {
        setState(() {
          _streamedSubstring = fullText.substring(0, index);
        });
      }
    });
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent + 180,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _toggleVoiceInput() async {
    if (_isListening) {
      await _speech.stop();
      setState(() => _isListening = false);
      unawaited(
        AudioService().recoverIosPlaybackAfterMicClosed(
          voiceStillActive: VoiceCommandService().isEffectivelyAllowed,
        ),
      );
      return;
    }
    final available = await _speech.initialize(
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          if (mounted) setState(() => _isListening = false);
          unawaited(
            AudioService().recoverIosPlaybackAfterMicClosed(
              voiceStillActive: VoiceCommandService().isEffectivelyAllowed,
            ),
          );
        }
      },
      onError: (_) {
        if (mounted) setState(() => _isListening = false);
        unawaited(
          AudioService().recoverIosPlaybackAfterMicClosed(
            voiceStillActive: VoiceCommandService().isEffectivelyAllowed,
          ),
        );
      },
    );
    if (available) {
      setState(() => _isListening = true);
      AudioService().markOwnSpeechListenStart();
      await _speech.listen(
        onResult: (result) {
          if (!mounted) return;
          setState(() {
            _inputController.text = result.recognizedWords;
          });
          if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
            setState(() => _isListening = false);
            _sendMessage(result.recognizedWords.trim());
          }
        },
      );
    }
  }

  void _showHistorySheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141022),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.history, color: Color(0xFF00E5FF)),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'AI DJ Chat History',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _startNewConversation();
                      },
                      icon: const Icon(Icons.add, color: Color(0xFF00E5FF), size: 18),
                      label: const Text('New Chat', style: TextStyle(color: Color(0xFF00E5FF))),
                    ),
                  ],
                ),
                const Divider(color: Colors.white12),
                if (_conversations.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'No saved conversations yet.',
                        style: TextStyle(color: Colors.white54),
                      ),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _conversations.length,
                      itemBuilder: (context, idx) {
                        final c = _conversations[idx];
                        final cid = c['id'].toString();
                        final isSelected = cid == _currentConversationId;
                        return ListTile(
                          selected: isSelected,
                          selectedTileColor: const Color(0xFF9D4EDD).withOpacity(0.18),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          leading: const Icon(Icons.chat_bubble_outline, color: Color(0xFF9D4EDD)),
                          title: Text(
                            c['title']?.toString() ?? 'DJ Session',
                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 20),
                            onPressed: () async {
                              await DjApiService().deleteConversation(cid);
                              if (_currentConversationId == cid) {
                                _startNewConversation();
                              }
                              await _loadConversations();
                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            _selectConversation(cid);
                          },
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = _isLightTheme ? const Color(0xFFF4F3F8) : const Color(0xFF09070F);
    final cardBg = _isLightTheme ? Colors.white : const Color(0xFF151125);
    final textColor = _isLightTheme ? const Color(0xFF141022) : Colors.white;
    final subTextColor = _isLightTheme ? Colors.black54 : Colors.white70;

    return Container(
      color: bgColor,
      child: Column(
        children: [
          // Top Chat Toolbar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(
                bottom: BorderSide(color: Colors.white.withOpacity(0.07)),
              ),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(7),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF9D4EDD), Color(0xFF00E5FF)],
                    ),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.auto_awesome, color: Colors.white, size: 18),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'AI DJ Music Assistant',
                        style: TextStyle(
                          color: textColor,
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        'Open-Source LLM • Real FFmpeg & Librosa Audio Engine',
                        style: TextStyle(color: subTextColor, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Chat History',
                  onPressed: _showHistorySheet,
                  icon: Icon(Icons.history, color: textColor, size: 21),
                ),
                IconButton(
                  tooltip: 'New Conversation',
                  onPressed: _startNewConversation,
                  icon: const Icon(Icons.add_comment_outlined, color: Color(0xFF00E5FF), size: 20),
                ),
                IconButton(
                  tooltip: 'Toggle Theme',
                  onPressed: () => setState(() => _isLightTheme = !_isLightTheme),
                  icon: Icon(
                    _isLightTheme ? Icons.dark_mode_outlined : Icons.light_mode_outlined,
                    color: textColor,
                    size: 20,
                  ),
                ),
              ],
            ),
          ),

          // Messages or Welcome Screen
          Expanded(
            child: _messages.isEmpty
                ? _buildWelcomePromptGrid(textColor, subTextColor, cardBg)
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(14, 14, 14, 20),
                    itemCount: _messages.length + (_isTyping ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return _buildTypingIndicator(cardBg, textColor);
                      }
                      return _buildMessageBubble(_messages[index], textColor, subTextColor, cardBg);
                    },
                  ),
          ),

          // Quick Suggestion Strip
          SizedBox(
            height: 38,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              scrollDirection: Axis.horizontal,
              itemCount: _quickPrompts.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, idx) {
                final prompt = _quickPrompts[idx];
                return ActionChip(
                  backgroundColor: cardBg,
                  side: BorderSide(color: const Color(0xFF9D4EDD).withOpacity(0.45)),
                  label: Text(
                    prompt,
                    style: TextStyle(color: textColor, fontSize: 11.5),
                  ),
                  onPressed: () => _sendMessage(prompt),
                );
              },
            ),
          ),
          const SizedBox(height: 6),

          // ChatGPT-Style Input Bar
          Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            decoration: BoxDecoration(
              color: cardBg,
              border: Border(top: BorderSide(color: Colors.white.withOpacity(0.08))),
            ),
            child: Row(
              children: [
                IconButton(
                  tooltip: 'Upload Local Song',
                  onPressed: widget.onPickAndUploadLocalAudio,
                  icon: const Icon(Icons.upload_file, color: Color(0xFF00E5FF)),
                ),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: _isLightTheme ? const Color(0xFFEAE8F2) : const Color(0xFF0E0B1A),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: _isListening
                            ? const Color(0xFFEB1C24)
                            : const Color(0xFF9D4EDD).withOpacity(0.45),
                      ),
                    ),
                    child: TextField(
                      controller: _inputController,
                      style: TextStyle(color: textColor, fontSize: 14),
                      decoration: InputDecoration(
                        hintText: _isListening
                            ? 'Listening... speak your DJ command'
                            : 'Ask AI DJ: "Create a Tamil Kuthu DJ mix"...',
                        hintStyle: TextStyle(color: subTextColor, fontSize: 13),
                        border: InputBorder.none,
                      ),
                      onSubmitted: (_) => _sendMessage(),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: 'Voice Input',
                  onPressed: _toggleVoiceInput,
                  icon: Icon(
                    _isListening ? Icons.mic : Icons.mic_none,
                    color: _isListening ? const Color(0xFFEB1C24) : const Color(0xFF9D4EDD),
                  ),
                ),
                GestureDetector(
                  onTap: () => _sendMessage(),
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        colors: [Color(0xFF9D4EDD), Color(0xFF00E5FF)],
                      ),
                    ),
                    child: const Icon(Icons.arrow_upward, color: Colors.white, size: 20),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildWelcomePromptGrid(Color textColor, Color subTextColor, Color cardBg) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          const SizedBox(height: 12),
          Container(
            width: 68,
            height: 68,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                colors: [Color(0xFF9D4EDD), Color(0xFF00E5FF)],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0xFF9D4EDD).withOpacity(0.45),
                  blurRadius: 24,
                ),
              ],
            ),
            child: const Icon(Icons.headphones, color: Colors.white, size: 34),
          ),
          const SizedBox(height: 14),
          Text(
            'What shall we mix today?',
            style: TextStyle(
              color: textColor,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'I can create playlists, analyze BPM & musical keys, beat-match songs, customize transitions, and render one continuous DJ mix.',
            textAlign: TextAlign.center,
            style: TextStyle(color: subTextColor, fontSize: 13),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _quickPrompts.map((prompt) {
              return InkWell(
                onTap: () => _sendMessage(prompt),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  width: (MediaQuery.of(context).size.width - 54) / 2,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.35)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.bolt, color: Color(0xFF00E5FF), size: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          prompt,
                          style: TextStyle(
                            color: textColor,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildTypingIndicator(Color cardBg, Color textColor) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.4)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Color(0xFF00E5FF),
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'AI DJ is analyzing & executing tools...',
              style: TextStyle(color: textColor, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMessageBubble(
    Map<String, dynamic> msg,
    Color textColor,
    Color subTextColor,
    Color cardBg,
  ) {
    final isUser = msg['role'] == 'user';
    final msgId = msg['id']?.toString() ?? '';
    final fullContent = msg['content']?.toString() ?? '';
    final displayedText = (_streamingMessageId == msgId) ? _streamedSubstring : fullContent;
    final toolCalls = msg['tool_calls'] as List<dynamic>? ?? [];
    final cards = msg['cards'] as List<dynamic>? ?? [];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Container(
            constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.86),
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 12),
            decoration: BoxDecoration(
              gradient: isUser
                  ? const LinearGradient(colors: [Color(0xFF7B2CBF), Color(0xFF3A0CA3)])
                  : null,
              color: isUser ? null : cardBg,
              borderRadius: BorderRadius.circular(16),
              border: isUser
                  ? null
                  : Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.32)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!isUser && toolCalls.isNotEmpty) ...[
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: toolCalls.map((tc) {
                      final name = (tc as Map)['tool']?.toString() ?? 'tool';
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF00E5FF).withOpacity(0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '⚡ $name()',
                          style: const TextStyle(
                            color: Color(0xFF00E5FF),
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                ],
                Text(
                  displayedText,
                  style: TextStyle(
                    color: isUser ? Colors.white : textColor,
                    fontSize: 13.8,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          // Render Interactive Rich Cards (Playlist, Transition Preview, or Mix Card)
          for (final rawCard in cards)
            _buildInteractiveCard(Map<String, dynamic>.from(rawCard as Map), cardBg, textColor, subTextColor),
        ],
      ),
    );
  }

  Widget _buildInteractiveCard(
    Map<String, dynamic> card,
    Color cardBg,
    Color textColor,
    Color subTextColor,
  ) {
    final type = card['type']?.toString() ?? '';
    final data = Map<String, dynamic>.from((card['data'] as Map?) ?? {});

    if (type == 'playlist') {
      final songs = (data['songs'] as List<dynamic>? ?? []);
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF17122B),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.5)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    color: const Color(0xFF281E46),
                    image: (data['cover_url']?.toString() ?? '').isNotEmpty
                        ? DecorationImage(
                            image: NetworkImage(data['cover_url'].toString()),
                            fit: BoxFit.cover,
                          )
                        : null,
                  ),
                  child: (data['cover_url']?.toString() ?? '').isEmpty
                      ? const Icon(Icons.queue_music, color: Color(0xFF00E5FF))
                      : null,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        data['name']?.toString() ?? 'DJ Playlist',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${data['song_count'] ?? songs.length} Songs • ${formatDjDuration((data['total_duration_sec'] as num?) ?? 0)} • Avg ${data['avg_bpm'] ?? 124} BPM',
                        style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (songs.isNotEmpty) ...[
              const SizedBox(height: 10),
              for (final s in songs.take(4))
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      const Icon(Icons.audiotrack, color: Color(0xFF9D4EDD), size: 15),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${(s as Map)['title']} — ${s['artist']}',
                          style: const TextStyle(color: Colors.white70, fontSize: 12),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Text(
                        '${s['bpm'] ?? 122} BPM • ${s['musical_key'] ?? '8A'}',
                        style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 11),
                      ),
                    ],
                  ),
                ),
            ],
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => widget.onOpenPlaylistInStudio(data),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF9D4EDD)),
                    ),
                    icon: const Icon(Icons.tune, size: 16),
                    label: const Text('Open Studio', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ElevatedButton.icon(
                    onPressed: () => _sendMessage('Mix all songs in my playlist'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF9D4EDD),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.auto_fix_high, size: 16),
                    label: const Text('MIX PLAYLIST', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (type == 'transition_preview') {
      final previewUrl = data['preview_url']?.toString() ?? '';
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: const Color(0xFF17122B),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.5)),
        ),
        child: Row(
          children: [
            const Icon(Icons.compare_arrows, color: Color(0xFF00E5FF)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Transition: ${data['from_song']} → ${data['to_song']} (${data['transition_effect']}, ${data['transition_duration']}s)',
                style: const TextStyle(color: Colors.white, fontSize: 12.5),
              ),
            ),
            if (previewUrl.isNotEmpty)
              ElevatedButton.icon(
                onPressed: () => widget.onPlayPreviewUrl(previewUrl),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00E5FF)),
                icon: const Icon(Icons.play_arrow, color: Colors.black, size: 18),
                label: const Text('Preview', style: TextStyle(color: Colors.black, fontSize: 12)),
              ),
          ],
        ),
      );
    }

    if (type == 'mix') {
      final status = data['status']?.toString() ?? 'processing';
      final progress = (data['progress'] as num?)?.toInt() ?? 0;
      final statusMsg = data['status_message']?.toString() ?? 'Mixing...';
      final waveform = (data['waveform'] as List<dynamic>? ?? [])
          .map((e) => (e as num).toDouble())
          .toList();

      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF1D1138), Color(0xFF10192E)],
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.6)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.album, color: Color(0xFF00E5FF), size: 28),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        status == 'completed'
                            ? 'Your ${data['mix_style']} Mix is Ready!'
                            : 'Mixing: ${data['name'] ?? 'DJ Mix'}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        '${data['song_count'] ?? 0} Songs • ${data['mix_style'] ?? 'DJ Mix'} • ${data['target_bpm'] ?? 126} BPM',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (status != 'completed') ...[
              LinearProgressIndicator(
                value: (progress / 100.0).clamp(0.05, 1.0),
                backgroundColor: Colors.white12,
                color: const Color(0xFF00E5FF),
                minHeight: 6,
              ),
              const SizedBox(height: 6),
              Text(
                '$progress% — $statusMsg',
                style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
              ),
            ] else ...[
              DjWaveformBar(waveform: waveform, progress: 0.35, height: 34),
              const SizedBox(height: 8),
              Text(
                'Total Mix Duration: ${formatDjDuration((data['duration_sec'] as num?) ?? 0)}',
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ElevatedButton.icon(
                    onPressed: () => widget.onPlayMixInLiveDeck(data),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF00E5FF),
                      foregroundColor: Colors.black,
                    ),
                    icon: const Icon(Icons.play_circle_fill, size: 18),
                    label: const Text('Play DJ Mix', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _sendMessage('Export my playlist as 320 MP3'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF00E5FF)),
                    ),
                    icon: const Icon(Icons.download, size: 16),
                    label: const Text('Download MP3'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _sendMessage('Mix all songs in my playlist'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: Colors.white24),
                    ),
                    icon: const Icon(Icons.refresh, size: 16),
                    label: const Text('Regenerate'),
                  ),
                ],
              ),
            ],
          ],
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

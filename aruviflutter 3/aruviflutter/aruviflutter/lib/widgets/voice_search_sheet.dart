import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_result.dart';
import '../services/audio_service.dart';
import '../services/voice_command_service.dart';

class VoiceSearchSheet extends StatefulWidget {
  const VoiceSearchSheet({super.key});

  static Future<String?> show(BuildContext context) {
    return showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => const VoiceSearchSheet(),
    );
  }

  @override
  State<VoiceSearchSheet> createState() => _VoiceSearchSheetState();
}

class _VoiceSearchSheetState extends State<VoiceSearchSheet> with SingleTickerProviderStateMixin {
  stt.SpeechToText? _speech;
  late final AnimationController _pulseController;
  late final Animation<double> _pulseAnimation;

  bool _isInitialized = false;
  bool _isListening = false;
  bool _hasPopped = false;
  String _words = '';
  String _statusText = 'Initializing voice recognition...';
  String? _errorMessage;
  double _soundLevel = 0.0;
  Timer? _autoSubmitTimer;
  Timer? _partialPlayTimer;
  int _lastSoundLevelLogMs = 0;

  bool _micTornDown = false;

  Future<void> _teardownMicAndRestoreAudio() async {
    if (_micTornDown) return;
    _micTornDown = true;

    if (Platform.isIOS) {
      final vc = VoiceCommandService();
      vc.onIosModalResult = null;
      vc.onIosModalStatus = null;
      vc.onIosModalError = null;
      await vc.stopIosModalVoiceSearch();
      vc.resumeFromTemporaryPause();
      await AudioService().recoverIosPlaybackAfterMicClosed(
        voiceStillActive: vc.isEffectivelyAllowed,
      );
      return;
    }

    try {
      await _speech?.stop();
      await _speech?.cancel();
    } catch (_) {}
    VoiceCommandService().resumeFromTemporaryPause();
    await AudioService().recoverIosPlaybackAfterMicClosed(
      voiceStillActive: VoiceCommandService().isEffectivelyAllowed,
    );
  }

  void _safePop([String? result]) {
    if (_hasPopped) return;
    _hasPopped = true;
    _autoSubmitTimer?.cancel();
    _partialPlayTimer?.cancel();
    unawaited(_teardownMicAndRestoreAudio());
    if (mounted && Navigator.of(context, rootNavigator: true).canPop()) {
      Navigator.of(context, rootNavigator: true).pop(result);
    }
  }

  @override
  void initState() {
    super.initState();
    if (!Platform.isIOS) {
      _speech = stt.SpeechToText();
    }

    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );

    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.35).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _pulseController.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        _pulseController.reverse();
      } else if (status == AnimationStatus.dismissed && _isListening) {
        _pulseController.forward();
      }
    });

    _initSpeech();
  }

  Future<void> _initSpeech() async {
    try {
      debugPrint('[ARUVI_VOICE] Initializing VoiceSearchSheet...');
      VoiceCommandService().pauseTemporarily();

      if (Platform.isIOS) {
        final vc = VoiceCommandService();
        vc.onIosModalStatus = _onSpeechStatus;
        vc.onIosModalResult = (words, isFinal) {
          _processRecognizedWords(words, isFinal: isFinal);
        };
        vc.onIosModalError = (errMsg) {
          if (!mounted) return;
          setState(() {
            _errorMessage = errMsg;
            _statusText = 'Tap the mic to speak';
            _isListening = false;
          });
          _pulseController.stop();
          _pulseController.reset();
        };
        if (mounted) {
          setState(() {
            _isInitialized = true;
          });
          await AudioService().duckVolume();
          _startListening();
        }
        return;
      }

      await Future.delayed(const Duration(milliseconds: 150));

      final available = await _speech!.initialize(
        onStatus: _onSpeechStatus,
        onError: (val) {
          debugPrint('[ARUVI_VOICE] Speech error: ${val.errorMsg} (permanent: ${val.permanent})');
          if (mounted) {
            setState(() {
              if (val.errorMsg == 'error_speech_timeout' || val.errorMsg == 'error_no_match') {
                _statusText = 'Didn\'t catch that. Tap the mic to try again.';
              } else {
                _statusText = 'Tap the mic to speak';
              }
              _isListening = false;
            });
            _pulseController.stop();
            _pulseController.reset();
          }
        },
        debugLogging: true,
        options: [
          stt.SpeechToText.androidAlwaysUseStop,
        ],
      );

      debugPrint('[ARUVI_VOICE] VoiceSearchSheet initialize returned available = $available');

      if (mounted) {
        setState(() {
          _isInitialized = available;
        });

        if (available) {
          AudioService().duckVolume();
          _startListening();
        } else {
          setState(() {
            _errorMessage = 'Microphone or speech service unavailable. Please grant microphone permission.';
            _statusText = 'Voice search unavailable';
          });
        }
      }
    } catch (e) {
      debugPrint('[ARUVI_VOICE] Speech init failed: $e');
      if (mounted) {
        setState(() {
          _errorMessage = 'Failed to initialize speech service: $e';
          _statusText = 'Error initializing';
        });
      }
    }
  }

  void _onSpeechStatus(String status) {
    debugPrint('[ARUVI_VOICE] VoiceSearchSheet status: $status');
    if (!mounted) return;

    if (status == 'listening') {
      setState(() {
        _isListening = true;
        _errorMessage = null;
        if (_words.isEmpty) {
          _statusText = 'Listening... (say song name, "play next", or "pause")';
        }
      });
      if (!_pulseController.isAnimating) {
        _pulseController.forward();
      }
    } else if (status == 'notListening' || status == 'done' || status == 'doneNoResult') {
      setState(() {
        _isListening = false;
      });
      _pulseController.stop();
      _pulseController.reset();

      // If we have captured words and stopped listening, schedule auto-submit
      if (_words.trim().isNotEmpty) {
        _scheduleAutoSubmit(_words.trim());
      } else if (_words.trim().isEmpty) {
        setState(() {
          _statusText = 'Tap the mic to try again';
        });
      }
    }
  }

  void _startListening() async {
    _autoSubmitTimer?.cancel();
    _partialPlayTimer?.cancel();
    if (!_isInitialized) {
      await _initSpeech();
      return;
    }

    setState(() {
      _words = '';
      _errorMessage = null;
      _statusText = 'Listening...';
      _isListening = true;
    });

    _pulseController.forward();

    if (Platform.isIOS) {
      await VoiceCommandService().startIosModalVoiceSearch();
      return;
    }

    try {
      String? targetLocaleId;
      try {
        final systemLocale = await _speech!.systemLocale();
        targetLocaleId = systemLocale?.localeId;
      } catch (_) {}

      debugPrint('[ARUVI_VOICE] Starting _speech.listen with ListenMode.dictation (locale: $targetLocaleId)...');
      AudioService().markOwnSpeechListenStart();
      await _speech!.listen(
        onResult: _onSpeechResult,
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          localeId: targetLocaleId,
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 8),
          cancelOnError: false,
          partialResults: true,
          onDevice: false,
        ),
        onSoundLevelChange: (level) {
          final now = DateTime.now().millisecondsSinceEpoch;
          if (now - _lastSoundLevelLogMs > 2500) {
            _lastSoundLevelLogMs = now;
            debugPrint('[ARUVI_VOICE] Mic sound level: $level dB');
          }
          if (mounted) {
            setState(() {
              _soundLevel = level;
            });
          }
        },
      );
    } catch (e) {
      debugPrint('[ARUVI_VOICE] Error starting listening: $e');
      if (mounted) {
        setState(() {
          _isListening = false;
          _statusText = 'Tap the mic to try again';
        });
        _pulseController.stop();
        _pulseController.reset();
      }
    }
  }

  void _stopListening() async {
    _autoSubmitTimer?.cancel();
    _partialPlayTimer?.cancel();
    if (Platform.isIOS) {
      await VoiceCommandService().stopIosModalVoiceSearch();
    } else {
      await _speech?.stop();
    }
    unawaited(
      AudioService().recoverIosPlaybackAfterMicClosed(
        voiceStillActive: VoiceCommandService().isEffectivelyAllowed,
      ),
    );
    if (mounted) {
      setState(() {
        _isListening = false;
      });
      _pulseController.stop();
      _pulseController.reset();
    }
  }

  bool _isPlaybackAction(VoiceActionType type) {
    return type == VoiceActionType.play ||
        type == VoiceActionType.pause ||
        type == VoiceActionType.next ||
        type == VoiceActionType.previous ||
        type == VoiceActionType.volumeUp ||
        type == VoiceActionType.volumeDown ||
        type == VoiceActionType.setVolumeLevel ||
        type == VoiceActionType.playMusicQuery;
  }

  void _onSpeechResult(SpeechRecognitionResult result) {
    _processRecognizedWords(result.recognizedWords, isFinal: result.finalResult);
  }

  void _processRecognizedWords(String spokenWords, {required bool isFinal}) {
    if (!mounted || _hasPopped) return;
    if (spokenWords.isEmpty) return;

    debugPrint('[ARUVI_VOICE] VoiceSearchSheet recognized: "$spokenWords" (final: $isFinal)');

    final playbackAction = VoiceCommandService.parseVoiceCommand(spokenWords);
    if (playbackAction != null && _isPlaybackAction(playbackAction.type)) {
      final cleanText = spokenWords.toLowerCase().trim();
      final isSingleWordPlay = (cleanText == 'play' || cleanText == 'paly');

      if ((isSingleWordPlay || playbackAction.type == VoiceActionType.setVolumeLevel) && !isFinal) {
        final waitMs = playbackAction.type == VoiceActionType.setVolumeLevel ? 500 : 1200;
        debugPrint('[ARUVI_VOICE] Partial "${playbackAction.type}" ("$spokenWords") heard. Waiting ${waitMs}ms for full phrase...');
        setState(() {
          _words = spokenWords;
          _statusText = 'Hearing: "$spokenWords"...';
        });
        _partialPlayTimer?.cancel();
        _partialPlayTimer = Timer(Duration(milliseconds: waitMs), () {
          if (mounted && !_hasPopped && _words.toLowerCase().trim() == cleanText) {
            _handlePlaybackAction(playbackAction, spokenWords);
          }
        });
        return;
      }

      _partialPlayTimer?.cancel();
      _handlePlaybackAction(playbackAction, spokenWords);
      return;
    }

    _partialPlayTimer?.cancel();
    setState(() {
      _words = spokenWords;
      _statusText = 'Hearing: "$spokenWords"';
    });

    _autoSubmitTimer?.cancel();
    final delay = isFinal ? 350 : 1400;
    _autoSubmitTimer = Timer(Duration(milliseconds: delay), () {
      if (mounted && !_hasPopped && _words.trim().isNotEmpty) {
        _safePop(_words.trim());
      }
    });
  }

  Future<void> _handlePlaybackAction(VoiceActionResult action, String spoken) async {
    _autoSubmitTimer?.cancel();
    _partialPlayTimer?.cancel();
    if (Platform.isIOS) {
      await VoiceCommandService().stopIosModalVoiceSearch();
    } else {
      try {
        await _speech?.stop();
      } catch (_) {}
    }

    VoiceCommandService().pauseTemporarily();
    await AudioService().unduckVolume();

    String feedback = '';
    switch (action.type) {
      case VoiceActionType.play:
        feedback = '▶ Playing music...';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing PLAY');
        await AudioService().play();
        break;
      case VoiceActionType.pause:
        feedback = '⏸ Paused music';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing PAUSE');
        await AudioService().pause();
        break;
      case VoiceActionType.next:
        feedback = '⏭ Playing next song...';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing NEXT');
        await AudioService().skipToNext(autoPlay: true);
        break;
      case VoiceActionType.previous:
        feedback = '⏮ Playing previous song...';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing PREVIOUS');
        await AudioService().skipToPrevious(autoPlay: true);
        break;
      case VoiceActionType.volumeUp:
        feedback = '🔊 Volume Up';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing VOLUME_UP');
        await AudioService().volumeUp();
        break;
      case VoiceActionType.volumeDown:
        feedback = '🔉 Volume Down';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing VOLUME_DOWN');
        await AudioService().volumeDown();
        break;
      case VoiceActionType.setVolumeLevel:
        final lvl = action.volumeLevel ?? 5;
        feedback = '🔊 Volume $lvl / 10';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing SET_VOLUME_LEVEL: $lvl');
        await AudioService().setVolumeLevel(lvl);
        break;
      case VoiceActionType.playMusicQuery:
        final q = action.query ?? spoken;
        feedback = '▶ Playing "$q"...';
        debugPrint('[ARUVI_AUDIO] VoiceSearchSheet executing PLAY_MUSIC_QUERY: "$q" (isPlaylist: ${action.isPlaylistRequest}, isSong: ${action.isSongRequest})');
        await VoiceCommandService().playMusicFromQuery(
          q,
          isPlaylistRequest: action.isPlaylistRequest,
          isSongRequest: action.isSongRequest,
        );
        break;
      default:
        break;
    }

    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}

    if (mounted && !_hasPopped) {
      setState(() {
        _words = spoken;
        _statusText = feedback;
        _isListening = false;
      });
      _pulseController.stop();
      _pulseController.reset();

      // Brief delay to allow user to see visual confirmation before closing
      await Future.delayed(const Duration(milliseconds: 400));
      if (mounted) {
        _safePop('__playback_action_handled__');
      }
    }
  }

  void _scheduleAutoSubmit(String query) {
    _autoSubmitTimer?.cancel();
    _autoSubmitTimer = Timer(const Duration(milliseconds: 650), () {
      if (mounted && !_hasPopped) {
        _safePop(query);
      }
    });
  }

  void _submitNow() {
    _autoSubmitTimer?.cancel();
    _partialPlayTimer?.cancel();
    final query = _words.trim();
    if (query.isNotEmpty) {
      _safePop(query);
    }
  }

  @override
  void dispose() {
    _hasPopped = true;
    _autoSubmitTimer?.cancel();
    _partialPlayTimer?.cancel();
    _pulseController.dispose();
    unawaited(_teardownMicAndRestoreAudio());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).viewInsets.bottom + MediaQuery.of(context).padding.bottom;

    return Container(
      padding: EdgeInsets.only(
        top: 12,
        left: 20,
        right: 20,
        bottom: 24 + bottomPadding,
      ),
      decoration: const BoxDecoration(
        color: Color(0xFF1E2028),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [
          BoxShadow(
            color: Colors.black54,
            blurRadius: 20,
            offset: Offset(0, -4),
          )
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Drag handle
          Container(
            width: 44,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 12),

          // Header row with close button
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.graphic_eq,
                    color: _isListening ? const Color(0xFFEB1C24) : Colors.white60,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Voice Search',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.9),
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white70, size: 22),
                splashRadius: 20,
                onPressed: () => _safePop(),
              ),
            ],
          ),

          const SizedBox(height: 20),

          // Recognized Text Display or Status
          ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 64),
            child: Center(
              child: _words.isNotEmpty
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '"$_words"',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _isListening ? 'Keep speaking or pause when done...' : 'Searching...',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.5),
                            fontSize: 13,
                          ),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _errorMessage ?? _statusText,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _errorMessage != null
                                ? const Color(0xFFFF5252)
                                : Colors.white.withValues(alpha: 0.85),
                            fontSize: 18,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (_errorMessage == null && _isListening) ...[
                          const SizedBox(height: 6),
                          Text(
                            'Say a song name, artist, or playlist...',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.5),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ],
                    ),
            ),
          ),

          const SizedBox(height: 28),

          // Central Microphone Button with Pulse Animation
          Center(
            child: GestureDetector(
              onTap: () {
                if (_isListening) {
                  _stopListening();
                } else {
                  _startListening();
                }
              },
              child: AnimatedBuilder(
                animation: _pulseAnimation,
                builder: (context, child) {
                  final scale = _isListening ? _pulseAnimation.value : 1.0;
                  final soundScale = _isListening ? (1.0 + (_soundLevel.clamp(0.0, 10.0) / 40.0)) : 1.0;
                  final effectiveScale = scale * soundScale;

                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      // Outer pulse ripple ring 2
                      if (_isListening)
                        Container(
                          width: 100 * effectiveScale,
                          height: 100 * effectiveScale,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFEB1C24).withValues(alpha: 0.12),
                          ),
                        ),
                      // Outer pulse ripple ring 1
                      if (_isListening)
                        Container(
                          width: 84 * effectiveScale,
                          height: 84 * effectiveScale,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFFEB1C24).withValues(alpha: 0.22),
                          ),
                        ),
                      // Main Core Mic Button
                      Container(
                        width: 72,
                        height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: _isListening
                              ? const Color(0xFFEB1C24)
                              : Colors.white.withValues(alpha: 0.12),
                          boxShadow: _isListening
                              ? [
                                  BoxShadow(
                                    color: const Color(0xFFEB1C24).withValues(alpha: 0.45),
                                    blurRadius: 18,
                                    spreadRadius: 2,
                                  )
                                ]
                              : null,
                        ),
                        child: Icon(
                          _isListening ? Icons.mic : Icons.mic_none,
                          color: Colors.white,
                          size: 34,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),

          const SizedBox(height: 24),

          // Action buttons when words are detected
          if (_words.trim().isNotEmpty) ...[
            SizedBox(
              width: double.infinity,
              height: 46,
              child: ElevatedButton.icon(
                onPressed: _submitNow,
                icon: const Icon(Icons.search, size: 20),
                label: Text('Search for "$_words"'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFEB1C24),
                  foregroundColor: Colors.white,
                  elevation: 2,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  textStyle: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],

          // Quick Suggestions
          if (_words.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  _buildSuggestionChip('Yuvan songs'),
                  _buildSuggestionChip('Party songs'),
                  _buildSuggestionChip('Anirudh'),
                  _buildSuggestionChip('Melody hits'),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSuggestionChip(String text) {
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () {
        _safePop(text);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1), width: 1),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.7),
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
    );
  }
}

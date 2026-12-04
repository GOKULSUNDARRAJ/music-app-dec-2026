import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'audio_service.dart';
import 'database_service.dart';
import '../models/audio_model.dart';
import '../models/artist_category.dart';

enum VoiceActionType {
  openMic,
  openSearchTab,
  searchQuery,
  openHome,
  openLibrary,
  play,
  pause,
  next,
  previous,
  volumeUp,
  volumeDown,
  setVolumeLevel,
  playMusicQuery,
}

class VoiceActionResult {
  final VoiceActionType type;
  final String? query;
  final int? volumeLevel;
  final bool isPlaylistRequest;
  final bool isSongRequest;

  const VoiceActionResult(
    this.type, [
    this.query,
    this.volumeLevel,
    this.isPlaylistRequest = false,
    this.isSongRequest = false,
  ]);

  const VoiceActionResult.volumeLevel(int level)
      : type = VoiceActionType.setVolumeLevel,
        query = null,
        volumeLevel = level,
        isPlaylistRequest = false,
        isSongRequest = false;

  const VoiceActionResult.musicQuery(
    this.query, {
    bool isPlaylist = false,
    bool isSong = false,
  })  : type = VoiceActionType.playMusicQuery,
        volumeLevel = null,
        isPlaylistRequest = isPlaylist,
        isSongRequest = isSong;
}

enum VoiceListeningMode {
  always,
  earpodOnly,
}

/// Service that handles voice commands while the app is running
class VoiceCommandService extends ChangeNotifier {
  static final VoiceCommandService _instance = VoiceCommandService._internal();
  factory VoiceCommandService() => _instance;
  VoiceCommandService._internal();

  static const String _prefKey = 'voice_commands_user_enabled';
  static const String _prefModeKey = 'voice_listening_mode';
  static const MethodChannel _speechAudioChannel = MethodChannel('com.saalai.salaimusicapp/speech_audio');

  final stt.SpeechToText _speech = stt.SpeechToText();

  bool _isInitialized = false;
  bool _isEnabled = false;
  VoiceListeningMode _listeningMode = VoiceListeningMode.always;
  bool _isEarPodConnected = false;
  bool _isListening = false;
  bool _isPausedTemporarily = false;
  bool _isExecuting = false;
  bool _isStartingListening = false;
  bool _isAppInForeground = true;
  String? _cachedLocaleId;

  Timer? _restartTimer;
  Timer? _bannerDismissTimer;
  Timer? _partialPlayTimer;
  VoiceActionResult? _pendingPartialAction;
  String? _pendingPartialWords;
  StreamSubscription? _playerStateSub;
  String? _bannerMessage;

  bool get isEnabled => _isEnabled;
  VoiceListeningMode get listeningMode => _listeningMode;
  bool get isEarPodConnected => _isEarPodConnected;
  bool get isEffectivelyAllowed =>
      _isEnabled && (_listeningMode == VoiceListeningMode.always || _isEarPodConnected);
  bool get isListening => _isListening;
  bool get isPausedTemporarily => _isPausedTemporarily;
  String? get bannerMessage => _bannerMessage;
  bool get isAppInForeground => _isAppInForeground;

  // Global callbacks
  VoidCallback? onOpenMicRequested;
  void Function(String? query)? onSearchRequested;
  VoidCallback? onHomeRequested;
  VoidCallback? onLibraryRequested;

  // Modal VoiceSearchSheet callbacks on iOS (so VoiceSearchSheet uses AppDelegate's native engine without setActive(false))
  void Function(String words, bool isFinal)? onIosModalResult;
  void Function(String status)? onIosModalStatus;
  void Function(String error)? onIosModalError;

  Future<void> startIosModalVoiceSearch({String? localeId}) async {
    if (!Platform.isIOS) return;
    try {
      await _speechAudioChannel.invokeMethod('startIosModalVoiceSearch', {
        if (localeId != null && localeId.isNotEmpty) 'localeId': localeId,
      });
    } catch (e) {
      debugPrint('[ARUVI_VOICE] startIosModalVoiceSearch error: $e');
      onIosModalError?.call('Failed to start voice search: $e');
    }
  }

  Future<void> stopIosModalVoiceSearch() async {
    if (!Platform.isIOS) return;
    try {
      await _speechAudioChannel.invokeMethod('stopIosModalVoiceSearch');
    } catch (e) {
      debugPrint('[ARUVI_VOICE] stopIosModalVoiceSearch error: $e');
    }
  }

  Future<void> _muteBeep() async {
    try {
      await _speechAudioChannel.invokeMethod('muteBeep');
    } catch (_) {}
  }

  Future<void> _unmuteBeep() async {
    try {
      await _speechAudioChannel.invokeMethod('unmuteBeep');
    } catch (_) {}
  }

  Future<bool> refreshEarPodStatus() async {
    try {
      final res = await _speechAudioChannel.invokeMethod<bool>('isEarPodConnected');
      _isEarPodConnected = res == true;
    } catch (_) {}
    notifyListeners();
    return _isEarPodConnected;
  }

  void _handleEarPodStateChanged(bool connected) {
    if (_isEarPodConnected == connected) return;
    _isEarPodConnected = connected;
    debugPrint('[ARUVI_VOICE] EarPod connection changed: connected=$connected (mode=$_listeningMode, enabled=$_isEnabled)');
    notifyListeners();

    if (!_isEnabled) return;
    if (_listeningMode == VoiceListeningMode.earpodOnly) {
      if (_isEarPodConnected) {
        _isPausedTemporarily = false;
        _isExecuting = false;
        startAmbientListening();
      } else {
        stopListening();
      }
    }
  }

  /// Initialize speech engine and load user preference.
  Future<void> init() async {
    AudioService().onExternalAudioFocusLost = _handleExternalAudioFocusLost;
    _speechAudioChannel.setMethodCallHandler((call) async {
      if (call.method == 'onEarPodStateChanged') {
        final connected = call.arguments == true;
        _handleEarPodStateChanged(connected);
      } else if (call.method == 'onIosModalVoiceStatus') {
        final status = (call.arguments ?? '').toString();
        onIosModalStatus?.call(status);
      } else if (call.method == 'onIosModalVoiceResult') {
        if (call.arguments is Map) {
          final map = call.arguments as Map;
          final words = (map['words'] ?? '').toString();
          final isFinal = map['isFinal'] == true;
          onIosModalResult?.call(words, isFinal);
        }
      } else if (call.method == 'onIosModalVoiceError') {
        final msg = (call.arguments ?? 'Voice search unavailable').toString();
        onIosModalError?.call(msg);
      } else if (call.method == 'onIosSpeechStatus') {
        final status = (call.arguments ?? '').toString();
        final listeningNow = status == 'listening';
        if (_isListening != listeningNow) {
          _isListening = listeningNow;
          notifyListeners();
        }
      } else if (call.method == 'onIosSpeechResult') {
        if (call.arguments is Map) {
          final map = call.arguments as Map;
          final words = (map['words'] ?? '').toString();
          final isFinal = map['isFinal'] == true;
          if (words.isNotEmpty) {
            debugPrint('[ARUVI_VOICE] iOS native ambient heard: "$words" (final: $isFinal)');
            _handleSpeechResult(words, isFinal: isFinal);
          }
        }
      } else if (call.method == 'onIosSpeechPermissionDenied') {
        _isListening = false;
        _isStartingListening = false;
        _isEnabled = false;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setBool(_prefKey, false);
        } catch (_) {}
        _showBanner('Allow Microphone & Speech Recognition in iPhone Settings');
        notifyListeners();
      } else if (call.method == 'onIosAudioSessionRestored') {
        if (Platform.isIOS && AudioService().isPlaying && !AudioService().lostFocusToExternalApp) {
          await AudioService().kickIosPlayerRateIfPlaying();
        }
      } else if (call.method == 'onExternalAudioInterruptionBegan') {
        final isPhoneCall = (call.arguments is Map) && (call.arguments['isPhoneCall'] == true);
        await AudioService().handleExternalInterruptionBegan(isPhoneCall: isPhoneCall);
      } else if (call.method == 'onExternalAudioInterruptionEnded') {
        final shouldResume = (call.arguments is Map) && (call.arguments['shouldResume'] == true);
        final fromPhoneCall = (call.arguments is Map) && (call.arguments['fromPhoneCall'] == true);
        await AudioService().handleExternalInterruptionEnded(
          shouldResume: shouldResume,
          fromPhoneCall: fromPhoneCall,
        );
      }
      return null;
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      _isEnabled = prefs.getBool(_prefKey) ?? false;
      final savedMode = prefs.getString(_prefModeKey) ?? 'always';
      _listeningMode = savedMode == 'earpod_only'
          ? VoiceListeningMode.earpodOnly
          : VoiceListeningMode.always;
    } catch (_) {
      _isEnabled = false;
      _listeningMode = VoiceListeningMode.always;
    }

    await refreshEarPodStatus();

    _playerStateSub?.cancel();
    _playerStateSub = AudioService().player.playerStateStream.listen((state) {
      debugPrint('[ARUVI_VOICE] PlayerState changed: playing=${state.playing}, processingState=${state.processingState}');
    });

    if (isEffectivelyAllowed && !_isPausedTemporarily) {
      // Start listening after 800ms delay so app launch finishes smoothly
      Future.delayed(const Duration(milliseconds: 800), () {
        if (isEffectivelyAllowed && !_isPausedTemporarily && !_isExecuting) {
          startAmbientListening();
        }
      });
    }
  }

  /// Toggle hands-free voice command listening (updates UI immediately without blocking main isolate).
  Future<void> setEnabled(bool enabled) async {
    _isEnabled = enabled;
    if (!_isEnabled) {
      _bannerDismissTimer?.cancel();
      _bannerMessage = null;
    } else {
      _isPausedTemporarily = false;
      _isExecuting = false;
    }
    notifyListeners();

    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefKey, enabled);
      } catch (_) {}

      if (_isEnabled) {
        await refreshEarPodStatus();
      }

      if (isEffectivelyAllowed) {
        await startAmbientListening();
      } else {
        await stopListening();
      }
    }());
  }

  /// Set whether voice assistant listens all the time or only while EarPod/Headset is connected.
  Future<void> setListeningMode(VoiceListeningMode mode) async {
    _listeningMode = mode;
    _isEnabled = true;
    _isPausedTemporarily = false;
    _isExecuting = false;
    notifyListeners();

    unawaited(() async {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(_prefKey, true);
        await prefs.setString(
          _prefModeKey,
          mode == VoiceListeningMode.earpodOnly ? 'earpod_only' : 'always',
        );
      } catch (_) {}

      await refreshEarPodStatus();
      if (isEffectivelyAllowed) {
        await startAmbientListening();
      } else {
        await stopListening();
      }
    }());
  }

  /// App lifecycle notification: track foreground state for UI features.
  void setAppForegroundState(bool inForeground) {
    _isAppInForeground = inForeground;
    debugPrint('[ARUVI_VOICE] setAppForegroundState: inForeground=$inForeground (isListening=$_isListening, isEnabled=$_isEnabled, mode=$_listeningMode)');

    if (Platform.isIOS) {
      if (!inForeground) {
        _restartTimer?.cancel();
        _partialPlayTimer?.cancel();
        _pendingPartialAction = null;
        _pendingPartialWords = null;
        _isStartingListening = false;
        _isListening = false;
        notifyListeners();
        Future.microtask(() async {
          try {
            await _speechAudioChannel.invokeMethod('onAppBackgrounded');
          } catch (_) {}
        });
      } else {
        Future.microtask(() async {
          try {
            await _speechAudioChannel.invokeMethod('onAppForegrounded');
          } catch (_) {}
          if (isEffectivelyAllowed && !_isPausedTemporarily && !_isExecuting && !_isListening) {
            _scheduleRestart(delayMs: 350);
          }
        });
      }
      return;
    }

    if (inForeground) {
      AudioService().lostFocusToExternalApp = false;
    }

    if (!inForeground && isEffectivelyAllowed && AudioService().isPlaying && !AudioService().lostFocusToExternalApp) {
      // Refresh native CPU & Wi-Fi wake locks and keep notification/system beep muted when screen locks while playing
      _muteBeep();
    }
    // Keep ambient listening active in foreground or when Aruvi is actively playing in background (never over Spotify!)
    if (isEffectivelyAllowed &&
        !_isPausedTemporarily &&
        !_isExecuting &&
        !_isListening &&
        !_speech.isListening &&
        (inForeground || (AudioService().isPlaying && !AudioService().lostFocusToExternalApp))) {
      _scheduleRestart(delayMs: 250);
    }
  }

  void _handleExternalAudioFocusLost() {
    debugPrint('[ARUVI_VOICE] External audio app took focus -> stopping background mic listening');
    _restartTimer?.cancel();
    _partialPlayTimer?.cancel();
    _pendingPartialAction = null;
    _pendingPartialWords = null;
    _isStartingListening = false;

    if (Platform.isIOS) {
      _isListening = false;
      notifyListeners();
      unawaited(() async {
        try {
          await _speechAudioChannel.invokeMethod('stopIosAmbientListening', {'keepVoiceSession': false});
        } catch (_) {}
      }());
      return;
    }

    if (_speech.isListening || _isListening) {
      _isListening = false;
      notifyListeners();
      unawaited(() async {
        try {
          await _speech.stop();
          await _speech.cancel();
        } catch (_) {}
        await _unmuteBeep();
      }());
    } else {
      unawaited(_unmuteBeep());
    }
  }

  /// Call this ONLY before opening a modal dialog/sheet (like VoiceSearchSheet)
  /// that needs exclusive microphone access.
  void pauseTemporarily() {
    debugPrint('[ARUVI_VOICE] pauseTemporarily() called');
    _isPausedTemporarily = true;
    _restartTimer?.cancel();
    _partialPlayTimer?.cancel();
    _pendingPartialAction = null;
    _pendingPartialWords = null;
    final wasListening = _isListening || (!Platform.isIOS && _speech.isListening);
    _isListening = false;

    if (Platform.isIOS) {
      unawaited(() async {
        try {
          await _speechAudioChannel.invokeMethod('stopIosAmbientListening', {'keepVoiceSession': true});
        } catch (_) {}
      }());
      notifyListeners();
      return;
    }

    try {
      if (wasListening) {
        _speech.cancel();
      }
      _muteBeep();
    } catch (_) {}
    notifyListeners();
  }

  /// Resume ambient listening after modal/dialog is dismissed.
  void resumeFromTemporaryPause() {
    debugPrint('[ARUVI_VOICE] resumeFromTemporaryPause() called (isEffectivelyAllowed=$isEffectivelyAllowed)');
    _isPausedTemporarily = false;
    if (isEffectivelyAllowed && (_isAppInForeground || Platform.isAndroid)) {
      _scheduleRestart(delayMs: 800);
    } else {
      unawaited(_unmuteBeep());
      if (Platform.isIOS && !AudioService().lostFocusToExternalApp) {
        unawaited(
          AudioService().recoverIosPlaybackAfterMicClosed(voiceStillActive: false),
        );
      }
    }
  }

  /// Start or restart ambient listening loop.
  Future<void> startAmbientListening() async {
    if (!isEffectivelyAllowed || _isPausedTemporarily || _isExecuting) {
      debugPrint('[ARUVI_VOICE] Ambient listening skipped (allowed: $isEffectivelyAllowed, enabled: $_isEnabled, mode: $_listeningMode, earPod: $_isEarPodConnected)');
      return;
    }

    if (Platform.isIOS && !_isAppInForeground) {
      debugPrint('[ARUVI_VOICE] Skipping iOS ambient listening because app is in background');
      return;
    }

    // On iOS, use the dedicated background-queue native Speech engine in AppDelegate.swift
    // (avoids speech_to_text main-thread AVAudioSession loops, Bluetooth HFP freezes, and 43Hz soundLevel spam)
    if (Platform.isIOS) {
      if (_isStartingListening) return;
      _isStartingListening = true;
      try {
        await _speechAudioChannel.invokeMethod('startIosAmbientListening', {
          if (_cachedLocaleId != null) 'localeId': _cachedLocaleId,
        });
      } catch (e) {
        debugPrint('[ARUVI_VOICE] startIosAmbientListening error: $e');
      } finally {
        _isStartingListening = false;
      }
      return;
    }

    if (Platform.isAndroid && !_isAppInForeground && (!AudioService().isPlaying || AudioService().lostFocusToExternalApp)) {
      debugPrint('[ARUVI_VOICE] Skipping Android background ambient listening because Aruvi is paused or external app holds audio focus');
      return;
    }

    // If speech engine is already actively listening, don't interrupt it!
    if (_speech.isListening) {
      _isListening = true;
      return;
    }

    if (_isStartingListening) {
      return;
    }
    _isStartingListening = true;

    try {
      if (!_isInitialized) {
        try {
          debugPrint('[ARUVI_VOICE] Initializing SpeechToText for VoiceCommandService...');
          _isInitialized = await _speech.initialize(
            onError: _onError,
            onStatus: _onStatus,
            debugLogging: false,
            options: [
              stt.SpeechToText.androidNoBluetooth,
              stt.SpeechToText.androidAlwaysUseStop,
            ],
          );
          debugPrint('[ARUVI_VOICE] VoiceCommandService SpeechToText initialized. Success = $_isInitialized');
        } catch (e) {
          debugPrint('[ARUVI_VOICE] Ambient speech init error: $e');
          _isInitialized = false;
        }
      }

      if (!_isInitialized) return;

      if (_cachedLocaleId == null) {
        try {
          final systemLocale = await _speech.systemLocale();
          _cachedLocaleId = systemLocale?.localeId;
        } catch (_) {}
      }

      debugPrint('[ARUVI_VOICE] Starting hands-free ambient listening (locale: $_cachedLocaleId, isPlaying: ${AudioService().isPlaying})...');
      await _muteBeep();
      AudioService().markOwnSpeechListenStart();
      await _speech.listen(
        onResult: (result) {
          debugPrint('[ARUVI_VOICE] Ambient heard: "${result.recognizedWords}" (final: ${result.finalResult})');
          _handleSpeechResult(result.recognizedWords, isFinal: result.finalResult);
        },
        listenOptions: stt.SpeechListenOptions(
          listenMode: stt.ListenMode.dictation,
          localeId: _cachedLocaleId,
          listenFor: const Duration(seconds: 45),
          pauseFor: const Duration(seconds: 12),
          partialResults: true,
          cancelOnError: false,
          onDevice: false,
        ),
      );
      _isListening = true;
      notifyListeners();
      debugPrint('[ARUVI_VOICE] Hands-free ambient listening active.');
    } catch (e) {
      debugPrint('[ARUVI_VOICE] Ambient listen start error: $e');
      _isListening = false;
      notifyListeners();
      _scheduleRestart(delayMs: 2000);
    } finally {
      _isStartingListening = false;
    }
  }

  /// Stop listening completely.
  Future<void> stopListening() async {
    _restartTimer?.cancel();
    _partialPlayTimer?.cancel();
    _pendingPartialAction = null;
    _pendingPartialWords = null;
    _isStartingListening = false;
    final bool wasSpeechActive = _isListening || (!Platform.isIOS && _speech.isListening);
    _isListening = false;
    notifyListeners();

    if (Platform.isIOS) {
      try {
        await _speechAudioChannel.invokeMethod('stopIosAmbientListening', {
          'keepVoiceSession': isEffectivelyAllowed && _isAppInForeground && !_isPausedTemporarily,
        });
      } catch (_) {}
      return;
    }

    try {
      if (wasSpeechActive) {
        if (Platform.isAndroid) {
          await _muteBeep();
        }
        await _speech.stop();
        await _speech.cancel();
      }
      if (!isEffectivelyAllowed) {
        Future.delayed(const Duration(milliseconds: 500), _unmuteBeep);
      }
    } catch (_) {}
  }

  void _onStatus(String status) {
    debugPrint('[ARUVI_VOICE] Ambient status: $status');
    if (status == 'listening') {
      _isListening = true;
      notifyListeners();
      if (Platform.isIOS && AudioService().isPlaying) {
        AudioService().kickIosPlayerRateIfPlaying();
      }
    } else if (status == 'notListening' || status == 'done' || status == 'doneNoResult') {
      _isListening = false;
      notifyListeners();
      if (Platform.isIOS) {
        // SpeechToTextPlugin.stopCurrentListen() on iOS calls audioSession.setActive(false);
        // immediately reactivate AVAudioSession and rebind AVQueuePlayer output if playing!
        if (!AudioService().lostFocusToExternalApp) {
          final stillActive = isEffectivelyAllowed && _isAppInForeground && !_isPausedTemporarily;
          unawaited(
            AudioService().recoverIosPlaybackAfterMicClosed(
              voiceStillActive: stillActive,
            ),
          );
        }
      } else if (Platform.isAndroid && AudioService().isPlaying && !AudioService().lostFocusToExternalApp) {
        unawaited(AudioService().reassertAndroidAudioFocusIfPlaying());
      }
      if ((status == 'done' || status == 'doneNoResult') &&
          isEffectivelyAllowed &&
          !_isPausedTemporarily &&
          !_isExecuting &&
          (_isAppInForeground || (Platform.isAndroid && AudioService().isPlaying && !AudioService().lostFocusToExternalApp))) {
        // If recognizer session ended while we were waiting for more words on a partial command, flush & execute it immediately!
        if (_partialPlayTimer != null && _partialPlayTimer!.isActive && _pendingPartialAction != null) {
          _partialPlayTimer?.cancel();
          final act = _pendingPartialAction!;
          final w = _pendingPartialWords ?? '';
          _pendingPartialAction = null;
          _pendingPartialWords = null;
          _executeAction(act, w);
          return;
        }
        _scheduleRestart(delayMs: Platform.isIOS ? 400 : 250);
      }
    }
  }

  void _onError(SpeechRecognitionError error) {
    debugPrint('[ARUVI_VOICE] Ambient Error: ${error.errorMsg} (permanent: ${error.permanent})');
    _isListening = false;
    notifyListeners();

    if (Platform.isIOS) {
      AudioService().ensureIosPlaybackActive(
        forceKickRate: true,
        voiceActive: isEffectivelyAllowed && _isAppInForeground && !_isPausedTemporarily,
        inBackground: !_isAppInForeground,
      );
    }

    // Only stop permanently if microphone permission was denied
    if (error.errorMsg.contains('permission')) {
      return;
    }

    if (Platform.isIOS && !_isAppInForeground) {
      return;
    }

    if (isEffectivelyAllowed && !_isPausedTemporarily && !_isExecuting) {
      if (_partialPlayTimer != null && _partialPlayTimer!.isActive && _pendingPartialAction != null) {
        _partialPlayTimer?.cancel();
        final act = _pendingPartialAction!;
        final w = _pendingPartialWords ?? '';
        _pendingPartialAction = null;
        _pendingPartialWords = null;
        _executeAction(act, w);
        return;
      }
      final delay = error.errorMsg.contains('busy') ? 1000 : (Platform.isIOS ? 500 : 120);
      _scheduleRestart(delayMs: delay);
    }
  }

  void _scheduleRestart({int delayMs = 250}) {
    _restartTimer?.cancel();
    if (Platform.isIOS && !_isAppInForeground) {
      return;
    }
    _restartTimer = Timer(Duration(milliseconds: delayMs), () {
      if (Platform.isIOS && !_isAppInForeground) return;
      final alreadyActive = Platform.isIOS ? _isListening : _speech.isListening;
      if (isEffectivelyAllowed && !_isPausedTemporarily && !_isExecuting && !alreadyActive) {
        startAmbientListening();
      }
    });
  }

  void _handleSpeechResult(String words, {required bool isFinal}) {
    if (_isExecuting || _isPausedTemporarily || !isEffectivelyAllowed) return;
    if (words.trim().isEmpty) return;

    final action = parseVoiceCommand(words);
    if (action == null) return;

    // Guard against manual play/pause bounce: ignore voice toggle if user recently clicked button
    if (AudioService().wasRecentlyToggled &&
        (action.type == VoiceActionType.play || action.type == VoiceActionType.pause)) {
      debugPrint('[ARUVI_VOICE] Ignoring voice play/pause because user recently toggled playback manually');
      return;
    }

    // If music is ALREADY playing and action is PLAY, ignore it so:
    // 1. Saying "play next", "play master playlist", or "play master song" doesn't get cut off on "play" / "play song"
    // 2. It doesn't redundantly re-trigger play while already playing
    if (action.type == VoiceActionType.play && AudioService().isPlaying) {
      debugPrint('[ARUVI_VOICE] Ignoring PLAY because music is already playing (waiting in case user says "play next" / "play master playlist" / "play master song")');
      return;
    }

    // If music is ALREADY paused and action is PAUSE, ignore it
    if (action.type == VoiceActionType.pause && !AudioService().isPlaying) {
      debugPrint('[ARUVI_VOICE] Ignoring PAUSE because music is already paused');
      return;
    }

    // When music is paused and partial result is PLAY (e.g. "play", "play the", "play song"),
    // wait 1000ms in case user is still saying "play next", "play master playlist", or "play song master"
    if (action.type == VoiceActionType.play && !isFinal) {
      debugPrint('[ARUVI_VOICE] Ambient partial PLAY ("$words") heard. Waiting 1000ms for full utterance...');
      _partialPlayTimer?.cancel();
      _pendingPartialAction = action;
      _pendingPartialWords = words;
      _partialPlayTimer = Timer(const Duration(milliseconds: 1000), () {
        if (!_isExecuting && !_isPausedTemporarily && _isEnabled && _pendingPartialAction != null) {
          final act = _pendingPartialAction!;
          final w = _pendingPartialWords ?? words;
          _pendingPartialAction = null;
          _pendingPartialWords = null;
          _executeAction(act, w);
        }
      });
      return;
    }

    // When a specific volume level is heard as a partial result (e.g. "volume 1" right before "volume 10"),
    // wait 450ms so multi-digit / revised recognition ("10" vs "1", "5" vs "4") settles cleanly!
    if (action.type == VoiceActionType.setVolumeLevel && !isFinal) {
      debugPrint('[ARUVI_VOICE] Ambient partial SET_VOLUME_LEVEL ("$words" -> ${action.volumeLevel}) heard. Waiting 450ms for final number...');
      _partialPlayTimer?.cancel();
      _pendingPartialAction = action;
      _pendingPartialWords = words;
      _partialPlayTimer = Timer(const Duration(milliseconds: 450), () {
        if (!_isExecuting && !_isPausedTemporarily && _isEnabled && _pendingPartialAction != null) {
          final act = _pendingPartialAction!;
          final w = _pendingPartialWords ?? words;
          _pendingPartialAction = null;
          _pendingPartialWords = null;
          _executeAction(act, w);
        }
      });
      return;
    }

    // When a song/playlist query is heard as a partial result (e.g. "play master" before "playlist" or "song"),
    // listen carefully and wait for the user to finish speaking "playlist" or "song" (or multi-word title)!
    if ((action.type == VoiceActionType.playMusicQuery || action.type == VoiceActionType.searchQuery) && !isFinal) {
      final waitMs = (action.isPlaylistRequest || action.isSongRequest) ? 650 : 1100;
      debugPrint('[ARUVI_VOICE] Ambient partial query ("$words", isPlaylist: ${action.isPlaylistRequest}, isSong: ${action.isSongRequest}). Waiting ${waitMs}ms for full phrase...');
      _partialPlayTimer?.cancel();
      _pendingPartialAction = action;
      _pendingPartialWords = words;
      _partialPlayTimer = Timer(Duration(milliseconds: waitMs), () {
        if (!_isExecuting && !_isPausedTemporarily && _isEnabled && _pendingPartialAction != null) {
          final act = _pendingPartialAction!;
          final w = _pendingPartialWords ?? words;
          _pendingPartialAction = null;
          _pendingPartialWords = null;
          _executeAction(act, w);
        }
      });
      return;
    }

    _partialPlayTimer?.cancel();
    _pendingPartialAction = null;
    _pendingPartialWords = null;
    _executeAction(action, words);
  }

  /// Parses voice command text into structured actions.
  static VoiceActionResult? parseVoiceCommand(String raw) {
    if (raw.trim().isEmpty) return null;

    // Clean common punctuation and normalize spaces
    String text = raw.toLowerCase().trim();
    text = text.replaceAll(RegExp(r'[.,\/#!$%\^&\*;:{}=\-_`~()?]'), ' ');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();

    // Strip polite / assistant / intent prefixes
    text = text.replaceAll(
      RegExp(r'^(?:hey\s+aruvi|aruvi|hey|hi|please|could you|can you|i\s+want\s+to|i\s+want|want\s+to|want|just)\s+'),
      '',
    ).trim();

    // 1. Playback controls: next, previous / preview, pause, play
    // Next song / skip
    if (RegExp(r'^(?:(?:play|paly|plea|plau|go\s+to|change|skip)\s+)?(?:the\s+)?(?:next|skip|nekst|nest|net|nex|necks|neck|text|nxt)(?:\s+(?:songs?|tracks?|music|one|please|play|paly))*$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:songs?|tracks?|music)\s+(?:next|skip|change|nekst|nest|net|neck|text)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^skip\s+(?:this\s+)?(?:songs?|tracks?|music)?$', caseSensitive: false).hasMatch(text) ||
        text == 'next' ||
        text == 'play next' ||
        text == 'paly next' ||
        text == 'next play' ||
        text == 'song next' ||
        text == 'next song' ||
        text == 'neck song' ||
        text == 'necks song' ||
        text == 'text song' ||
        text == 'nest song' ||
        text == 'net song' ||
        text == 'play neck' ||
        text == 'play neck song' ||
        text == 'play text song' ||
        text == 'skip' ||
        text == 'skip song' ||
        text == 'nekst' ||
        text == 'nest' ||
        text == 'net' ||
        text == 'nex' ||
        text == 'nxt' ||
        text == 'change song' ||
        text.contains('play next') ||
        text.contains('paly next') ||
        text.contains('next song') ||
        text.contains('song next') ||
        text.contains('skip song') ||
        text.contains('next track') ||
        text.contains('next music') ||
        text.contains('change song') ||
        text.contains('play the next') ||
        text.contains('go to next') ||
        text.contains('skip track')) {
      return const VoiceActionResult(VoiceActionType.next);
    }

    // Previous song / preview / back
    if (RegExp(r'^(?:(?:play|paly|plea|plau|go\s+to|go)\s+)?(?:the\s+)?(?:previous|preview|previews|prev|back|last|privious|pervious|priview|prevew|previos|freebie|freebies|tvs|pvs)(?:\s+(?:songs?|tracks?|music|one|please|play|paly))*$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:songs?|tracks?|music)\s+(?:previous|preview|previews|prev|back|last|freebie|tvs)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:go\s+)?back(?:\s+(?:songs?|tracks?))?$', caseSensitive: false).hasMatch(text) ||
        text == 'previous' ||
        text == 'preview' ||
        text == 'previews' ||
        text == 'prev' ||
        text == 'privious' ||
        text == 'pervious' ||
        text == 'priview' ||
        text == 'prevew' ||
        text == 'previos' ||
        text == 'play previous' ||
        text == 'play preview' ||
        text == 'play previews' ||
        text == 'paly previous' ||
        text == 'paly preview' ||
        text == 'previous play' ||
        text == 'preview play' ||
        text == 'song previous' ||
        text == 'song preview' ||
        text == 'preview song' ||
        text == 'previous song' ||
        text == 'previews song' ||
        text == 'freebie song' ||
        text == 'tvs song' ||
        text == 'play freebie' ||
        text == 'play freebie song' ||
        text == 'back' ||
        text == 'go back' ||
        text == 'last song' ||
        text.contains('play previous') ||
        text.contains('play preview') ||
        text.contains('play previews') ||
        text.contains('paly previous') ||
        text.contains('paly preview') ||
        text.contains('previous song') ||
        text.contains('preview song') ||
        text.contains('previews song') ||
        text.contains('song previous') ||
        text.contains('song preview') ||
        text.contains('last song') ||
        text.contains('previous track') ||
        text.contains('preview track') ||
        text.contains('prev song') ||
        text.contains('go back') ||
        text.contains('play back')) {
      return const VoiceActionResult(VoiceActionType.previous);
    }

    // Pause / stop / play pause - handles slow speech & Indian English lock-screen phonemes
    // (e.g. "pause the song" -> "pasta song", "pass the song", "past the song", "post the song", "fast the song")
    if (RegExp(r'^(?:(?:play|paly)\s+)?(?:pause|stop|paws|stopp|pose|paus|hold|halt)(?:\s+(?:the|this))?(?:\s+(?:the\s+|this\s+)?(?:music|songs?|tracks?|audio|player|playing|it|now|please))*$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:music|songs?|tracks?|audio|player)\s+(?:pause|stop|paws|stopp|pose|paus)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:pasta|basta|pass(?:\s+the)?|past(?:\s+the)?|post(?:\s+the)?|fast\s+the|first\s+the|force\s+the|boss(?:\s+the)?|cost\s+the|lost\s+the|was\s+the|watch\s+the|wash\s+the|cause\s+the|top(?:\s+the)?|shop\s+the|stock\s+the)\s+(?:music|songs?|tracks?|audio|player|playing)$', caseSensitive: false).hasMatch(text) ||
        text == 'pause' ||
        text == 'stop' ||
        text == 'play pause' ||
        text == 'paly pause' ||
        text == 'pose' ||
        text == 'paws' ||
        text == 'paus' ||
        text == 'pauses' ||
        text == 'pause the' ||
        text == 'stop the' ||
        text == 'pass the' ||
        text == 'past the' ||
        text == 'post the' ||
        text == 'pause music' ||
        text == 'stop music' ||
        text == 'pause song' ||
        text == 'stop song' ||
        text == 'pasta song' ||
        text == 'pasta music' ||
        text == 'basta song' ||
        text == 'pass the song' ||
        text == 'past the song' ||
        text == 'post the song' ||
        text == 'fast the song' ||
        text == 'pass song' ||
        text == 'past song' ||
        text == 'post song' ||
        text == 'top the song' ||
        text == 'top song' ||
        text == 'song pause' ||
        text == 'song stop' ||
        text == 'music pause' ||
        text == 'music stop' ||
        text == 'stop playing' ||
        text == 'pause playing' ||
        text == 'pause the music' ||
        text == 'stop the music' ||
        text == 'pause the song' ||
        text == 'stop the song' ||
        text.contains('pause the music') ||
        text.contains('pause the song') ||
        text.contains('stop the music') ||
        text.contains('stop the song') ||
        text.contains('pass the song') ||
        text.contains('past the song') ||
        text.contains('post the song') ||
        text.contains('play pause')) {
      return const VoiceActionResult(VoiceActionType.pause);
    }

    // Play / resume (also matches incomplete partial "play the", "play a", "play this", "play my")
    if (RegExp(r'^(?:play|paly|plea|plau|resume|start(?:\s+playing)?|continue)(?:\s+(?:the|a|an|this|some|my))?(?:\s+(?:the\s+|this\s+|some\s+|my\s+)?(?:music|songs?|tracks?|audio|player|it|now|please|play|paly))*$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:music|songs?|tracks?|audio|player)\s+(?:play|paly|resume|start)(?:\s+(?:music|songs?|play|paly))*$', caseSensitive: false).hasMatch(text) ||
        text == 'play' ||
        text == 'paly' ||
        text == 'play the' ||
        text == 'play a' ||
        text == 'play this' ||
        text == 'play my' ||
        text == 'resume' ||
        text == 'continue' ||
        text == 'play music' ||
        text == 'play song' ||
        text == 'play songs' ||
        text == 'song play' ||
        text == 'music play' ||
        text == 'play song play' ||
        text == 'play the song' ||
        text == 'play the music' ||
        text == 'play this song' ||
        text == 'start playing' ||
        text == 'resume music') {
      return const VoiceActionResult(VoiceActionType.play);
    }

    // 2. Set Specific Volume Level (0 to 10)
    // Supports: "volume 5", "vount 5", "valom 5", "valom4", "volume 8", "valom8", "volume 1", "volume 10", "mute",
    // "set volume to 8", "volume level 5", "volume four", "valom for", "volume eight", "sound 6", etc.
    if (text == 'mute' || text == 'mute audio' || text == 'mute sound' || text == 'mute music' || text == 'mute volume') {
      return const VoiceActionResult.volumeLevel(0);
    }

    const numberWords = {
      '0': 0, 'zero': 0,
      '1': 1, 'one': 1, 'won': 1,
      '2': 2, 'two': 2, 'to': 2, 'too': 2,
      '3': 3, 'three': 3, 'tree': 3,
      '4': 4, 'four': 4, 'for': 4, 'fore': 4,
      '5': 5, 'five': 5, 'fight': 5, 'fine': 5, 'file': 5,
      '6': 6, 'six': 6,
      '7': 7, 'seven': 7,
      '8': 8, 'eight': 8, 'ate': 8,
      '9': 9, 'nine': 9,
      '10': 10, 'ten': 10, 'full': 10, 'max': 10, 'maximum': 10,
    };

    final concatVolumeMatch = RegExp(
      r'\b(?:volume|volum|vol|valom|valium|vollum|walum|wollum|vount|vaunt|balum|vlosum|sound|audio)(10|[0-9])\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (concatVolumeMatch != null) {
      final lvl = int.tryParse(concatVolumeMatch.group(1)!);
      if (lvl != null && lvl >= 0 && lvl <= 10) {
        return VoiceActionResult.volumeLevel(lvl);
      }
    }

    final volumeLevelMatch = RegExp(
      r'(?:(?:set|change|make|turn)\s+)?(?:the\s+)?(?:volume|volum|vol|valom|valium|vollum|walum|wollum|vount|vaunt|balum|vlosum|sound|audio)\s*(?:level|at|to|is)?\s*(10|[0-9]|zero|one|won|two|to|too|three|tree|four|for|fore|five|fight|fine|file|six|seven|eight|ate|nine|ten|full|max|maximum)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (volumeLevelMatch != null && volumeLevelMatch.group(1) != null) {
      final token = volumeLevelMatch.group(1)!.toLowerCase().trim();
      final lvl = numberWords[token];
      if (lvl != null && lvl >= 0 && lvl <= 10) {
        return VoiceActionResult.volumeLevel(lvl);
      }
    }

    final reverseVolumeMatch = RegExp(
      r'\b(10|[0-9]|zero|one|two|three|four|five|six|seven|eight|nine|ten|full|max|maximum)\s+(?:level\s+)?(?:volume|volum|vol|valom|valium|vollum|walum|wollum|vount|vaunt|balum|vlosum|sound)\b',
      caseSensitive: false,
    ).firstMatch(text);
    if (reverseVolumeMatch != null && reverseVolumeMatch.group(1) != null) {
      final token = reverseVolumeMatch.group(1)!.toLowerCase().trim();
      final lvl = numberWords[token];
      if (lvl != null && lvl >= 0 && lvl <= 10) {
        return VoiceActionResult.volumeLevel(lvl);
      }
    }

    // 3. Volume Up / Increase volume
    if (RegExp(r'^(?:(?:turn|raise|boost|increase|incarea)\s+)?(?:the\s+)?volume\s+(?:up|raise|high|incarea)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:increase|raise|boost|incarea|up)\s+(?:the\s+)?(?:volume|sound|audio)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:volume|sound|audio)\s+(?:up|high|raise|increase|incarea)$', caseSensitive: false).hasMatch(text) ||
        text == 'volume up' ||
        text == 'vol up' ||
        text == 'sound up' ||
        text == 'audio up' ||
        text == 'louder' ||
        text == 'make it louder' ||
        text == 'increase volume' ||
        text == 'incarea volume' ||
        text == 'volume incarea' ||
        text == 'volume raise' ||
        text == 'volume increase' ||
        text == 'raise volume' ||
        text.contains('volume up') ||
        text.contains('increase volume') ||
        text.contains('raise volume') ||
        text.contains('volume incarea') ||
        text.contains('incarea volume') ||
        text.contains('make it louder') ||
        text.contains('sound up')) {
      return const VoiceActionResult(VoiceActionType.volumeUp);
    }

    // 3. Volume Down / Decrease volume / Quieter
    if (RegExp(r'^(?:(?:turn|lower|reduce|decrease|drop)\s+)?(?:the\s+)?(?:volume|vlosum)\s+(?:down|lower|low|reduce|decr)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:decrease|lower|reduce|drop|down|decr)\s+(?:the\s+)?(?:volume|sound|audio|vlosum)$', caseSensitive: false).hasMatch(text) ||
        RegExp(r'^(?:volume|sound|audio|vlosum)\s+(?:down|low|lower|reduce|decrease|decr)$', caseSensitive: false).hasMatch(text) ||
        text == 'volume down' ||
        text == 'vol down' ||
        text == 'sound down' ||
        text == 'audio down' ||
        text == 'quieter' ||
        text == 'make it quieter' ||
        text == 'decrease volume' ||
        text == 'reduce volume' ||
        text == 'lower volume' ||
        text == 'volume reduce' ||
        text == 'volume lower' ||
        text == 'volume decrease' ||
        text == 'volume decr' ||
        text == 'vlosum decr' ||
        text == 'vlosum down' ||
        text == 'decr volume' ||
        text.contains('volume down') ||
        text.contains('decrease volume') ||
        text.contains('reduce volume') ||
        text.contains('lower volume') ||
        text.contains('volume decr') ||
        text.contains('vlosum decr') ||
        text.contains('vlosum down') ||
        text.contains('make it quieter') ||
        text.contains('sound down')) {
      return const VoiceActionResult(VoiceActionType.volumeDown);
    }

    // 4. Specific Song / Playlist Play Request:
    // e.g. "play master playlist", "play master song", "playlist master", "song master",
    // "play coolie playlist", "play coolie song", "vaathi raid song"
    final hasPlaylistKeyword = RegExp(r'\b(?:playlist|playlists|album|albums)\b', caseSensitive: false).hasMatch(text);
    final hasSongKeyword = RegExp(r'\b(?:songs?|tracks?)\b', caseSensitive: false).hasMatch(text);

    bool resolveIsPlaylist() {
      if (hasPlaylistKeyword && !hasSongKeyword) return true;
      if (hasSongKeyword && !hasPlaylistKeyword) return false;
      if (hasPlaylistKeyword && hasSongKeyword) {
        final pIdx = text.indexOf(RegExp(r'\b(?:playlist|playlists|album|albums)\b'));
        final sIdx = text.indexOf(RegExp(r'\b(?:songs?|tracks?)\b'));
        return pIdx != -1 && (sIdx == -1 || pIdx < sIdx);
      }
      return false;
    }

    const ignoredQueryTokens = {
      'the', 'a', 'an', 'this', 'that', 'my', 'some', 'it', 'now', 'please',
      'song', 'songs', 'music', 'track', 'tracks', 'playlist', 'playlists',
      'album', 'albums', 'audio', 'next', 'previous', 'preview', 'previews',
      'pause', 'stop', 'play', 'paly', 'change', 'skip',
    };

    // Prefix phrases: e.g. "playlist master", "play playlist master", "playlist play master", "album coolie"
    final prefixPlaylistMatch = RegExp(
      r'^(?:(?:play|paly|start(?:\s+playing)?|listen\s+to)\s+)?(?:the\s+)?(?:playlist|playlists|album|albums)\s+(?:(?:play|paly|of|for|called|named)\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (prefixPlaylistMatch != null && prefixPlaylistMatch.group(1) != null) {
      String q = prefixPlaylistMatch.group(1)!.trim();
      q = q.replaceAll(RegExp(r'^(?:the|a|an|this|some|my)\b\s*', caseSensitive: false), '').trim();
      q = q.replaceAll(RegExp(r'\s+(?:songs?|tracks?|music|playlists?|albums?|audio|play|paly|please)$', caseSensitive: false), '').trim();
      if (q.isNotEmpty && !ignoredQueryTokens.contains(q)) {
        return VoiceActionResult.musicQuery(resolvePhoneticQuery(q), isPlaylist: true, isSong: false);
      }
    }

    // Prefix phrases: e.g. "song master", "play song master", "song play master", "song coolie", "track vaathi raid"
    final prefixSongMatch = RegExp(
      r'^(?:(?:play|paly|start(?:\s+playing)?|listen\s+to)\s+)?(?:the\s+)?(?:songs?|tracks?)\s+(?:(?:play|paly|of|by|from|called|named)\s+)?(.+)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (prefixSongMatch != null && prefixSongMatch.group(1) != null) {
      String q = prefixSongMatch.group(1)!.trim();
      q = q.replaceAll(RegExp(r'^(?:the|a|an|this|some|my)\b\s*', caseSensitive: false), '').trim();
      final isPl = resolveIsPlaylist();
      q = q.replaceAll(RegExp(r'\s+(?:songs?|tracks?|music|playlists?|albums?|audio|play|paly|please)$', caseSensitive: false), '').trim();
      if (q.isNotEmpty && !ignoredQueryTokens.contains(q)) {
        return VoiceActionResult.musicQuery(resolvePhoneticQuery(q), isPlaylist: isPl, isSong: !isPl);
      }
    }

    final playQueryMatch = RegExp(
      r'^(?:play|paly|start(?:\s+playing)?|listen\s+to)\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(text);

    if (playQueryMatch != null && playQueryMatch.group(1) != null) {
      String rawQ = playQueryMatch.group(1)!.trim();
      final isPlaylist = resolveIsPlaylist();
      final isSong = !isPlaylist && hasSongKeyword;

      String q = rawQ;
      // Strip leading articles and qualifiers
      q = q.replaceAll(RegExp(r'^(?:the|a|an|this|some|my)\b\s*', caseSensitive: false), '').trim();
      q = q.replaceAll(RegExp(r'^(?:songs?\s+(?:of|by|from|called|named)|songs?|tracks?|music|playlists?|albums?)\s+', caseSensitive: false), '').trim();

      // Strip trailing qualifiers
      q = q.replaceAll(RegExp(r'\s+(?:songs?|tracks?|music|playlists?|albums?|audio|play|paly|please)$', caseSensitive: false), '').trim();
      q = q.replaceAll(RegExp(r'\s+please$', caseSensitive: false), '').trim();

      if (q.isNotEmpty && !ignoredQueryTokens.contains(q)) {
        return VoiceActionResult.musicQuery(resolvePhoneticQuery(q), isPlaylist: isPlaylist, isSong: isSong);
      }
    }

    // Also support reverse phrasing: e.g. "coolie playlist play", "coolie song play", "powerhouse play"
    final reversePlayMatch = RegExp(
      r'^(.+?)\s+(?:songs?\s+|music\s+|playlists?\s+|albums?\s+)?(?:play|paly)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (reversePlayMatch != null && reversePlayMatch.group(1) != null) {
      String rawQ = reversePlayMatch.group(1)!.trim();
      final isPlaylist = resolveIsPlaylist();
      final isSong = !isPlaylist;

      String q = rawQ;
      q = q.replaceAll(RegExp(r'^(?:the|a|an|this|some|my)\b\s*', caseSensitive: false), '').trim();
      q = q.replaceAll(RegExp(r'\s+(?:songs?|tracks?|music|playlists?|albums?)$', caseSensitive: false), '').trim();
      if (q.isNotEmpty && !ignoredQueryTokens.contains(q)) {
        return VoiceActionResult.musicQuery(resolvePhoneticQuery(q), isPlaylist: isPlaylist, isSong: isSong);
      }
    }

    // Direct command without "play": e.g. "master playlist", "master song", "vaathi raid song", "coolie playlist", "coolie song"
    final directSongOrPlaylistMatch = RegExp(
      r'^(.+?)\s+(playlist|playlists|album|albums|songs?|tracks?)$',
      caseSensitive: false,
    ).firstMatch(text);
    if (directSongOrPlaylistMatch != null && directSongOrPlaylistMatch.group(1) != null) {
      final suffix = directSongOrPlaylistMatch.group(2)!.toLowerCase();
      final isPlaylist = suffix.startsWith('playlist') || suffix.startsWith('album');
      final isSong = !isPlaylist;
      String q = directSongOrPlaylistMatch.group(1)!.trim();
      q = q.replaceAll(RegExp(r'^(?:the|a|an|this|some|my)\b\s*', caseSensitive: false), '').trim();
      if (q.isNotEmpty && !ignoredQueryTokens.contains(q)) {
        return VoiceActionResult.musicQuery(resolvePhoneticQuery(q), isPlaylist: isPlaylist, isSong: isSong);
      }
    }

    // 5. "open (the)? search (page)? and search (for)? <query>"
    final searchComboRegex = RegExp(
      r'\b(?:open|go to)?\s*(?:the\s*)?search\s*(?:page\s*)?(?:and\s+)?(?:search|find|look)\s*(?:for\s+)?(.+)',
      caseSensitive: false,
    );
    var match = searchComboRegex.firstMatch(text);
    if (match != null && match.group(1) != null) {
      final q = match.group(1)!.trim();
      if (q.isNotEmpty && q != 'page' && q != 'mic' && q != 'mike' && q != 'microphone') {
        return VoiceActionResult(VoiceActionType.searchQuery, q);
      }
    }

    // 3. "open mic" / "open microphone" / "turn on mic" / "mic"
    final micRegex = RegExp(r'\b(?:open|start|turn on|launch)\s+(?:the\s*)?(?:mic|mike|microphone)\b', caseSensitive: false);
    if (micRegex.hasMatch(text) && !text.contains('search')) {
      return const VoiceActionResult(VoiceActionType.openMic);
    }

    // 4. "open search page" / "open search" / "go to search"
    final openSearchRegex = RegExp(r'\b(?:open|go to|show|launch)\s+(?:the\s+)?search(?:\s+page)?\b', caseSensitive: false);
    if (openSearchRegex.hasMatch(text) || text == 'search page') {
      return const VoiceActionResult(VoiceActionType.openSearchTab);
    }

    // 5. "search for <query>" or "search <query>"
    final searchDirectRegex = RegExp(r'^(?:search\s+for|search|find|look\s+for)\s+(.+)$', caseSensitive: false);
    match = searchDirectRegex.firstMatch(text);
    if (match != null && match.group(1) != null) {
      final q = match.group(1)!.trim();
      if (q.isNotEmpty && q != 'page' && q != 'mic' && q != 'mike' && q != 'microphone') {
        return VoiceActionResult(VoiceActionType.searchQuery, q);
      }
    }

    // 6. "open home"
    if (RegExp(r'\b(?:open|go to|show)\s+(?:the\s+)?home(?:\s+page)?\b', caseSensitive: false).hasMatch(text) || text == 'home page') {
      return const VoiceActionResult(VoiceActionType.openHome);
    }

    // 7. "open library"
    if (RegExp(r'\b(?:open|go to|show)\s+(?:the\s+)?library(?:\s+page)?\b', caseSensitive: false).hasMatch(text) || text == 'library page') {
      return const VoiceActionResult(VoiceActionType.openLibrary);
    }

    return null;
  }

  Future<void> _executeAction(VoiceActionResult action, String matchedWords) async {
    _isExecuting = true;
    _restartTimer?.cancel();
    _partialPlayTimer?.cancel();

    debugPrint('[ARUVI_VOICE] Executing action: ${action.type} from raw: "$matchedWords"');

    // Haptic feedback
    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}

    if (Platform.isIOS) {
      try {
        await _speechAudioChannel.invokeMethod('stopIosAmbientListening', {
          'keepVoiceSession': isEffectivelyAllowed && _isAppInForeground && !_isPausedTemporarily,
        });
      } catch (_) {}
    } else {
      try {
        await _muteBeep();
        await _speech.stop();
      } catch (_) {}
    }
    _isListening = false;
    notifyListeners();

    switch (action.type) {
      case VoiceActionType.play:
        _showBanner('▶ Playing music');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing PLAY');
        await AudioService().play();
        break;

      case VoiceActionType.pause:
        _showBanner('⏸ Paused');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing PAUSE');
        await AudioService().pause();
        break;

      case VoiceActionType.next:
        _showBanner('⏭ Next track');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing NEXT');
        await AudioService().skipToNext(autoPlay: true);
        break;

      case VoiceActionType.previous:
        _showBanner('⏮ Previous track');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing PREVIOUS');
        await AudioService().skipToPrevious(autoPlay: true);
        break;

      case VoiceActionType.volumeUp:
        _showBanner('🔊 Volume Up');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing VOLUME_UP');
        await AudioService().volumeUp();
        break;

      case VoiceActionType.volumeDown:
        _showBanner('🔉 Volume Down');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing VOLUME_DOWN');
        await AudioService().volumeDown();
        break;

      case VoiceActionType.setVolumeLevel:
        final lvl = action.volumeLevel ?? 5;
        _showBanner('🔊 Volume $lvl / 10');
        debugPrint('[ARUVI_AUDIO] VoiceCommandService executing SET_VOLUME_LEVEL: $lvl');
        await AudioService().setVolumeLevel(lvl);
        break;

      case VoiceActionType.openMic:
        _showBanner('Opening mic...');
        debugPrint('[ARUVI_VOICE] VoiceCommandService OPEN_MIC requested');
        pauseTemporarily();
        onOpenMicRequested?.call();
        break;

      case VoiceActionType.openSearchTab:
        _showBanner('Opening search page...');
        debugPrint('[ARUVI_VOICE] VoiceCommandService OPEN_SEARCH requested');
        onSearchRequested?.call(null);
        break;

      case VoiceActionType.searchQuery:
        final q = action.query ?? '';
        _showBanner('Searching: "$q"');
        debugPrint('[ARUVI_VOICE] VoiceCommandService SEARCH_QUERY requested: "$q"');
        onSearchRequested?.call(q);
        break;

      case VoiceActionType.openHome:
        _showBanner('Opening home...');
        onHomeRequested?.call();
        break;

      case VoiceActionType.openLibrary:
        _showBanner('Opening library...');
        onLibraryRequested?.call();
        break;

      case VoiceActionType.playMusicQuery:
        final q = action.query ?? '';
        debugPrint('[ARUVI_VOICE] VoiceCommandService PLAY_MUSIC_QUERY requested: "$q" (isPlaylist: ${action.isPlaylistRequest}, isSong: ${action.isSongRequest})');
        await playMusicFromQuery(
          q,
          isPlaylistRequest: action.isPlaylistRequest,
          isSongRequest: action.isSongRequest,
        );
        break;
    }

    final isVolumeOnlyAction =
        action.type == VoiceActionType.volumeUp ||
        action.type == VoiceActionType.volumeDown ||
        action.type == VoiceActionType.setVolumeLevel;

    if (Platform.isIOS && AudioService().isPlaying && !isVolumeOnlyAction) {
      await AudioService().ensureIosPlaybackActive(
        forceKickRate: true,
        voiceActive: isEffectivelyAllowed && _isAppInForeground && !_isPausedTemporarily,
        inBackground: !_isAppInForeground,
      );
    }

    Future.delayed(const Duration(milliseconds: 600), () {
      _isExecuting = false;
      if (_isEnabled && !_isPausedTemporarily) {
        _scheduleRestart(delayMs: Platform.isIOS ? 350 : 150);
      }
    });
  }

  void _showBanner(String message) {
    _bannerMessage = message;
    notifyListeners();

    _bannerDismissTimer?.cancel();
    _bannerDismissTimer = Timer(const Duration(milliseconds: 2600), () {
      _bannerMessage = null;
      notifyListeners();
    });
  }

  /// Maps common Indian English (en_IN) SpeechRecognizer phonetic mishearings
  /// to actual Tamil movie / song titles in the catalog.
  static String resolvePhoneticQuery(String rawQuery) {
    final q = rawQuery.toLowerCase().trim();
    const exactPhoneticMap = {
      'pasta': 'master',
      'basta': 'master',
      'faster': 'master',
      'muster': 'master',
      'monster': 'master',
      'mustard': 'master',
      'mastar': 'master',
      'mastha': 'master',
      'maaster': 'master',
      'kuli': 'coolie',
      'cooli': 'coolie',
      'culi': 'coolie',
      'kooli': 'coolie',
      'fully': 'coolie',
      'gully': 'coolie',
      'bully': 'coolie',
      'holy': 'coolie',
      'kohli': 'coolie',
      'koli': 'coolie',
      'collie': 'coolie',
      'pulley': 'coolie',
      'vaathi right': 'vaathi raid',
      'vaathi ride': 'vaathi raid',
      'vaathi red': 'vaathi raid',
      'vathi raid': 'vaathi raid',
      'vathi right': 'vaathi raid',
      'vathi ride': 'vaathi raid',
      'waathi raid': 'vaathi raid',
      'party raid': 'vaathi raid',
      'party ride': 'vaathi raid',
      'bathi raid': 'vaathi raid',
      'vathi coming': 'vaathi coming',
      'waathi coming': 'vaathi coming',
      'party coming': 'vaathi coming',
      'kutty story': 'kutti story',
      'kuti story': 'kutti story',
      'goody story': 'kutti story',
      'pretty story': 'kutti story',
      'peta': 'petta',
      'beta': 'petta',
      'patta': 'petta',
      'petah': 'petta',
      'bikram': 'vikram',
      'vicram': 'vikram',
      'taylor': 'jailer',
      'tailor': 'jailer',
      'sailor': 'jailer',
      'jaylor': 'jailer',
      'lio': 'leo',
      'neo': 'leo',
      'jio': 'leo',
    };
    return exactPhoneticMap[q] ?? rawQuery.trim();
  }

  /// Normalizes song / playlist title for robust speech matching:
  /// e.g. "04.Vaathi-Raid-MassTamilan.io" -> "vaathi raid"
  static String normalizeTitle(String? name) {
    if (name == null || name.isEmpty) return '';
    return name
        .toLowerCase()
        .replaceAll(RegExp(r'[-_.]'), ' ')
        .replaceAll(RegExp(r'\b(?:masstamilan|isaimini|starmusiq|senlyrics|tamiltunes|128kbps|320kbps|io|dev|com|org|net|mp3|m4a|wav|flac|aac)\b', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceFirst(RegExp(r'^\d+\s+'), '')
        .trim();
  }

  /// Search database for the requested song/playlist and start playback.
  /// If isPlaylistRequest is true (e.g. "play coolie playlist", "coolie playlist"):
  ///   Prioritizes matching playlist and starts from the FIRST song (index 0).
  /// Else (e.g. "play coolie song", "coolie song", "vaathi raid song", "play coolie", "play powerhouse"):
  ///   If any song name contains query (e.g. "Coolie Disco" contains "coolie",
  ///   or "Vaathi-Raid-MassTamilan.io" matches "vaathi raid"),
  ///   plays that specific song (queuing its full album).
  ///   Otherwise, falls back to playing the playlist from index 0.
  Future<void> playMusicFromQuery(
    String query, {
    bool isPlaylistRequest = false,
    bool isSongRequest = false,
  }) async {
    final rawClean = query.trim();
    if (rawClean.isEmpty) return;

    final stripped = rawClean
        .replaceAll(RegExp(r'^(?:the\s+|a\s+|an\s+)', caseSensitive: false), '')
        .replaceAll(RegExp(r'\b(?:songs?|tracks?|playlists?|albums?)\b', caseSensitive: false), '')
        .trim();
    final clean = resolvePhoneticQuery(stripped.isNotEmpty ? stripped : rawClean);

    _showBanner('🔍 Searching "$clean"...');
    debugPrint('[ARUVI_VOICE] playMusicFromQuery: "$clean" (raw: "$rawClean", isPlaylist: $isPlaylistRequest, isSong: $isSongRequest)');

    try {
      final targetQuery = clean;
      final normTarget = normalizeTitle(targetQuery);
      final targetWords = normTarget.split(' ').where((w) => w.isNotEmpty).toList();

      var results = await DatabaseService().searchApi(clean);
      var songs = results['songs'] as List<AudioModel>? ?? [];
      var playlists = results['playlists'] as List<ArtistCategory>? ?? [];

      // If initial search produced no songs or playlists, and targetQuery is different, try targetQuery
      if (songs.isEmpty && playlists.isEmpty && targetQuery != clean) {
        results = await DatabaseService().searchApi(targetQuery);
        songs = results['songs'] as List<AudioModel>? ?? [];
        playlists = results['playlists'] as List<ArtistCategory>? ?? [];
      }

      // If still empty and targetQuery has spaces, try hyphenated directly
      if (songs.isEmpty && playlists.isEmpty && targetQuery.contains(' ')) {
        final hyphenated = targetQuery.replaceAll(RegExp(r'\s+'), '-');
        results = await DatabaseService().searchApi(hyphenated);
        songs = results['songs'] as List<AudioModel>? ?? [];
        playlists = results['playlists'] as List<ArtistCategory>? ?? [];
      }

      // Find matching playlist category (e.g. "Master" or "Coolie")
      ArtistCategory? matchedPlaylist;
      if (playlists.isNotEmpty) {
        for (final p in playlists) {
          final pNorm = normalizeTitle(p.categoryName);
          if (pNorm == normTarget) {
            matchedPlaylist = p;
            break;
          }
        }
        matchedPlaylist ??= playlists.firstWhere(
          (p) => normalizeTitle(p.categoryName).contains(normTarget) || normTarget.contains(normalizeTitle(p.categoryName)),
          orElse: () => playlists.first,
        );
      }

      // Helper to fetch full songs for a playlist
      Future<List<AudioModel>> getPlaylistSongs(ArtistCategory playlist) async {
        if (playlist.songs.isNotEmpty) return playlist.songs;
        final cleanCatId = playlist.categoryId?.replaceAll('cat_', '');
        if (cleanCatId != null && cleanCatId.isNotEmpty && cleanCatId != '000') {
          return await DatabaseService().getCategorySongs(cleanCatId);
        }
        return [];
      }

      // =========================================================================
      // CASE 1: EXPLICIT PLAYLIST REQUEST (e.g. "play master playlist", "coolie playlist")
      // ALWAYS plays the playlist from the VERY FIRST song (index 0).
      // =========================================================================
      if (isPlaylistRequest) {
        debugPrint('[ARUVI_VOICE] Explicit playlist requested for "$targetQuery" (norm: "$normTarget")');

        if (matchedPlaylist != null) {
          final pSongs = await getPlaylistSongs(matchedPlaylist);
          if (pSongs.isNotEmpty) {
            debugPrint('[ARUVI_VOICE] Playing playlist "${matchedPlaylist.categoryName}" from FIRST song (index 0). Count: ${pSongs.length}');
            _showBanner('▶ Playing playlist "${matchedPlaylist.categoryName ?? targetQuery}"');
            await AudioService().playSongs(
              pSongs,
              initialIndex: 0,
              playlistName: matchedPlaylist.categoryName ?? targetQuery,
            );
            return;
          }
        }

        // Fallback: If no playlist in 'playlists' list, check if songs have a categoryId matching target
        if (songs.isNotEmpty) {
          final songWithCategory = songs.firstWhere(
            (s) => s.categoryId != null && s.categoryId!.isNotEmpty && s.categoryId != '000',
            orElse: () => songs.first,
          );
          final catId = songWithCategory.categoryId?.replaceAll('cat_', '');
          if (catId != null && catId.isNotEmpty && catId != '000') {
            final catSongs = await DatabaseService().getCategorySongs(catId);
            if (catSongs.isNotEmpty) {
              _showBanner('▶ Playing playlist "${songWithCategory.categoryName ?? targetQuery}"');
              await AudioService().playSongs(
                catSongs,
                initialIndex: 0,
                playlistName: songWithCategory.categoryName ?? targetQuery,
              );
              return;
            }
          }
        }
      }

      // =========================================================================
      // CASE 2: SONG REQUEST OR GENERAL QUERY
      // (e.g. "play master song", "play coolie song", "master song", "coolie song", "vaathi raid song")
      // Finds a song whose title contains the query (e.g. "Master the Blaster" for master,
      // "Coolie Disco" for coolie, "Vaathi Raid" for vaathi raid).
      // =========================================================================
      
      // Load songs from the matched playlist (e.g. "Master" playlist contains 11 songs)
      List<AudioModel> playlistSongs = [];
      if (matchedPlaylist != null) {
        playlistSongs = await getPlaylistSongs(matchedPlaylist);
      }

      // Candidate pool: Prioritize songs belonging to the matched playlist, then global songs
      final allCandidateSongs = <AudioModel>[];
      final seenSongIds = <String>{};
      for (final s in playlistSongs) {
        final id = s.songId ?? s.audioName ?? '';
        if (id.isNotEmpty && seenSongIds.add(id)) {
          allCandidateSongs.add(s);
        }
      }
      for (final s in songs) {
        final id = s.songId ?? s.audioName ?? '';
        if (id.isNotEmpty && seenSongIds.add(id)) {
          allCandidateSongs.add(s);
        }
      }

      AudioModel? targetSong;

      // Pass 1: Exact title match (e.g. "04.Vaathi-Raid" -> "vaathi raid" == "vaathi raid")
      for (final s in allCandidateSongs) {
        final normSong = normalizeTitle(s.audioName);
        if (normSong == normTarget) {
          targetSong = s;
          break;
        }
      }

      // Pass 2A: In the matched playlist songs, title STARTS with targetQuery
      // (e.g. "Master the Blaster" starts with "master", "Coolie Disco" starts with "coolie")
      if (targetSong == null && playlistSongs.isNotEmpty) {
        for (final s in playlistSongs) {
          final normSong = normalizeTitle(s.audioName);
          if (normSong.startsWith('$normTarget ') || normSong == normTarget) {
            targetSong = s;
            break;
          }
        }
      }

      // Pass 2B: In the matched playlist songs, non-instrumental song whose title contains targetQuery
      if (targetSong == null && playlistSongs.isNotEmpty) {
        for (final s in playlistSongs) {
          final normSong = normalizeTitle(s.audioName);
          if ((normSong.contains(normTarget) || normTarget.contains(normSong)) &&
              !normSong.contains('instrumental')) {
            targetSong = s;
            break;
          }
        }
      }

      // Pass 2C: In the matched playlist songs, any song whose title contains targetQuery
      if (targetSong == null && playlistSongs.isNotEmpty) {
        for (final s in playlistSongs) {
          final normSong = normalizeTitle(s.audioName);
          if (normSong.contains(normTarget) || normTarget.contains(normSong)) {
            targetSong = s;
            break;
          }
        }
      }

      // Pass 3: In all candidate songs, title starts with or contains targetQuery
      if (targetSong == null) {
        for (final s in allCandidateSongs) {
          final normSong = normalizeTitle(s.audioName);
          if (normSong.startsWith('$normTarget ')) {
            targetSong = s;
            break;
          }
        }
      }
      if (targetSong == null) {
        for (final s in allCandidateSongs) {
          final normSong = normalizeTitle(s.audioName);
          if (normSong.contains(normTarget) || normTarget.contains(normSong)) {
            targetSong = s;
            break;
          }
        }
      }

      // Pass 4: All query words present in song name
      if (targetSong == null && targetWords.isNotEmpty) {
        for (final s in allCandidateSongs) {
          final normSong = normalizeTitle(s.audioName);
          if (targetWords.every((w) => normSong.contains(w))) {
            targetSong = s;
            break;
          }
        }
      }

      // If a matching song was found: PLAY THAT SONG!
      if (targetSong != null && targetSong.songId != null) {
        debugPrint('[ARUVI_VOICE] Found song matching query: "${targetSong.audioName}" (songId: ${targetSong.songId})');
        _showBanner('▶ Playing "${targetSong.audioName ?? targetQuery}"');

        // If part of playlist, play with full album/playlist queued!
        if (playlistSongs.isNotEmpty) {
          final initialIndex = playlistSongs.indexWhere((s) => s.songId == targetSong!.songId);
          await AudioService().playSongs(
            playlistSongs,
            initialIndex: initialIndex != -1 ? initialIndex : 0,
            playlistName: targetSong.categoryName ?? matchedPlaylist?.categoryName ?? targetQuery,
          );
          return;
        }

        final categoryId = targetSong.categoryId?.replaceAll('cat_', '');
        if (categoryId != null && categoryId.isNotEmpty && categoryId != '000') {
          final categorySongs = await DatabaseService().getCategorySongs(categoryId);
          if (categorySongs.isNotEmpty) {
            final initialIndex = categorySongs.indexWhere((s) => s.songId == targetSong!.songId);
            await AudioService().playSongs(
              categorySongs,
              initialIndex: initialIndex != -1 ? initialIndex : 0,
              playlistName: targetSong.categoryName ?? targetSong.audioName ?? targetQuery,
            );
            return;
          }
        }

        // Play from candidate list starting at targetSong
        final targetIndex = allCandidateSongs.indexWhere((s) => s.songId == targetSong!.songId);
        await AudioService().playSongs(
          allCandidateSongs,
          initialIndex: targetIndex != -1 ? targetIndex : 0,
          playlistName: targetSong.categoryName ?? targetQuery,
        );
        return;
      }

      // Step B: No song title contains the query, but a playlist matches:
      // Play the playlist starting from the FIRST song (index 0)!
      if (matchedPlaylist != null) {
        final pSongs = await getPlaylistSongs(matchedPlaylist);
        if (pSongs.isNotEmpty) {
          debugPrint('[ARUVI_VOICE] No song matched "$normTarget", playing playlist "${matchedPlaylist.categoryName}" from index 0.');
          _showBanner('▶ Playing playlist "${matchedPlaylist.categoryName ?? targetQuery}"');
          await AudioService().playSongs(
            pSongs,
            initialIndex: 0,
            playlistName: matchedPlaylist.categoryName ?? targetQuery,
          );
          return;
        }
      }

      // Step C: Fallback to songs if available
      if (songs.isNotEmpty) {
        _showBanner('▶ Playing "${songs.first.audioName ?? targetQuery}"');
        await AudioService().playSongs(
          songs,
          initialIndex: 0,
          playlistName: targetQuery,
        );
        return;
      }

      // 4. Nothing found:
      debugPrint('[ARUVI_VOICE] No songs or playlists found for "$clean"');
      _showBanner('No songs found for "$clean"');
      onSearchRequested?.call(targetQuery);
    } catch (e) {
      debugPrint('[ARUVI_VOICE] Error in playMusicFromQuery: $e');
      _showBanner('Error searching "$clean"');
    }
  }

  @override
  void dispose() {
    _restartTimer?.cancel();
    _bannerDismissTimer?.cancel();
    _partialPlayTimer?.cancel();
    _playerStateSub?.cancel();
    _speech.stop();
    super.dispose();
  }
}

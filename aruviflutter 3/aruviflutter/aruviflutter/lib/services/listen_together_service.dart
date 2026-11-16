import 'dart:async';
import 'dart:math' as math;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../models/audio_model.dart';
import 'audio_service.dart';
import 'collab_api_service.dart';
import 'monetization_service.dart';

enum DriftCorrectionAction { none, softSpeedNudge, hardSeek }

class DriftDecision {
  final DriftCorrectionAction action;
  final int driftMs;
  final double targetSpeed;

  const DriftDecision({
    required this.action,
    required this.driftMs,
    required this.targetSpeed,
  });
}

/// Pure synchronization & drift math used by ListenTogetherService (and unit tested).
class SyncDriftMath {
  /// Estimates `serverNow - localNow` using NTP-style half-RTT compensation.
  static int estimateClockOffsetMs({
    required int clientSentAtMs,
    required int clientRecvAtMs,
    required int serverTimestampMs,
  }) {
    final rtt = math.max(0, clientRecvAtMs - clientSentAtMs);
    return (serverTimestampMs + (rtt / 2.0) - clientRecvAtMs).round();
  }

  /// Calculates authoritative playback position on the client at `localNowMs`.
  static int computeTargetPositionMs({
    required int basePositionMs,
    required int stateUpdatedAtMs,
    required bool isPlaying,
    required double playbackSpeed,
    required int localNowMs,
    required int clockOffsetMs,
  }) {
    if (!isPlaying) {
      return math.max(0, basePositionMs);
    }
    final estimatedServerNow = localNowMs + clockOffsetMs;
    final elapsed = math.max(0, estimatedServerNow - stateUpdatedAtMs);
    return math.max(0, (basePositionMs + elapsed * playbackSpeed).round());
  }

  /// Decides how to align playback smoothly without unnecessary audio restarts.
  static DriftDecision decideCorrection({
    required int localPositionMs,
    required int targetPositionMs,
    required bool isPlaying,
  }) {
    final drift = targetPositionMs - localPositionMs;
    final absDrift = drift.abs();

    if (!isPlaying) {
      if (absDrift > 400) {
        return DriftDecision(
          action: DriftCorrectionAction.hardSeek,
          driftMs: drift,
          targetSpeed: 1.0,
        );
      }
      return DriftDecision(
        action: DriftCorrectionAction.none,
        driftMs: drift,
        targetSpeed: 1.0,
      );
    }

    // Within 250ms while playing: perceptually aligned — avoid jarring restarts!
    if (absDrift <= 250) {
      return DriftDecision(
        action: DriftCorrectionAction.none,
        driftMs: drift,
        targetSpeed: 1.0,
      );
    }

    // Moderate drift (251ms .. 1800ms): smooth pitch-preserving speed nudge (1.03x / 0.97x)
    if (absDrift <= 1800) {
      return DriftDecision(
        action: DriftCorrectionAction.softSpeedNudge,
        driftMs: drift,
        targetSpeed: drift > 0 ? 1.03 : 0.97,
      );
    }

    // Large drift (> 1800ms): jump directly to authoritative position
    return DriftDecision(
      action: DriftCorrectionAction.hardSeek,
      driftMs: drift,
      targetSpeed: 1.0,
    );
  }
}

class ListenTogetherService extends ChangeNotifier {
  static final ListenTogetherService _instance = ListenTogetherService._internal();
  factory ListenTogetherService() => _instance;
  ListenTogetherService._internal() {
    _initConnectivityAndPlayerListeners();
  }

  io.Socket? _socket;
  String? _connectedToken;
  bool _isSocketConnected = false;
  bool get isSocketConnected => _isSocketConnected;

  int? _currentUserId;
  int? get currentUserId => _currentUserId;

  Map<String, dynamic>? _activeSession;
  Map<String, dynamic>? get activeSession => _activeSession;
  bool get isInSession =>
      _activeSession != null && _activeSession!['status'] == 'active';

  String? get activeSessionId => _activeSession?['sessionId']?.toString();
  String? get activePlaylistId => _activeSession?['playlistId']?.toString();
  String get controlMode =>
      (_activeSession?['controlMode'] ?? 'everyone').toString();

  bool get isHost =>
      isInSession &&
      _currentUserId != null &&
      (_activeSession?['hostUserId'] == _currentUserId ||
          _activeSession?['ownerId'] == _currentUserId);

  bool get canControlPlayback =>
      isInSession && (controlMode == 'everyone' || isHost);

  int _clockOffsetMs = 0;
  int _lastRttMs = 0;
  int get lastRttMs => _lastRttMs;

  bool _isApplyingRemoteSync = false;
  bool _isSpeedNudging = false;
  Timer? _nudgeResetTimer;
  Timer? _periodicPingTimer;
  Timer? _bannerClearTimer;

  String? _sessionBannerMessage;
  String? get sessionBannerMessage => _sessionBannerMessage;

  String? _lastLoadedQueueSignature;
  String? _lastEndedReportedSongId;
  String? _authoritativeSongId;
  String? _localAdvanceTargetSongId;
  int _localAdvanceGraceUntilMs = 0;
  int _sessionGeneration = 0;
  Future<void> _syncChain = Future.value();

  final StreamController<Map<String, dynamic>> _playlistEventController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get playlistEvents =>
      _playlistEventController.stream;

  final StreamController<Map<String, dynamic>> _invitationEventController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get invitationEvents =>
      _invitationEventController.stream;

  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  StreamSubscription<ProcessingState>? _playerStateSub;
  StreamSubscription<int?>? _currentIndexSub;

  void _initConnectivityAndPlayerListeners() {
    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) {
      final hasNet = results.any((r) => r != ConnectivityResult.none);
      if (hasNet) {
        ensureConnected().then((_) {
          if (isInSession && activeSessionId != null) {
            _rejoinActiveSessionAfterReconnect();
          }
        });
      }
    });

    AudioService().onExternalPlaybackRequested = () async {
      if (isInSession && !_isApplyingRemoteSync) {
        await leaveCurrentSession(notifyBanner: true);
      }
    };

    // Detect natural track transitions inside ConcatenatingAudioSource (Song 1 -> Song 2 -> ... -> Song N)
    _currentIndexSub =
        AudioService().player.currentIndexStream.listen((newIndex) {
      if (!isInSession || _isApplyingRemoteSync) return;
      final audioService = AudioService();
      if (!audioService.isListenTogetherMode || newIndex == null) return;
      if (newIndex < 0 || newIndex >= audioService.playlist.length) return;

      final newSong = audioService.playlist[newIndex];
      final newSongId = newSong.songId;
      final prevSongId = _authoritativeSongId;
      if (newSongId == null ||
          prevSongId == null ||
          newSongId == prevSongId ||
          _activeSession?['playbackStatus'] != 'playing') {
        return;
      }

      final rawQueue = _activeSession?['queue'] is List
          ? (_activeSession!['queue'] as List)
          : const [];
      Map<String, dynamic>? matchingQueueSong;
      for (final item in rawQueue) {
        if (item is Map) {
          final normalized = CollabApiService.normalizeSongMap(
            Map<String, dynamic>.from(item),
          );
          if (normalized['songId']?.toString() == newSongId) {
            matchingQueueSong = normalized;
            break;
          }
        }
      }
      if (matchingQueueSong == null) return;

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      _authoritativeSongId = newSongId;
      _localAdvanceTargetSongId = newSongId;
      _localAdvanceGraceUntilMs = nowMs + 3500;
      _lastEndedReportedSongId = null;

      if (_activeSession != null) {
        _activeSession = {
          ..._activeSession!,
          'currentSongId': newSongId,
          'currentSong': matchingQueueSong,
          'basePositionMs': 0,
          'stateUpdatedAtMs': nowMs + _clockOffsetMs,
        };
        notifyListeners();
      }

      _socket?.emit('playback:track_ended', {
        'sessionId': activeSessionId,
        'endedSongId': prevSongId,
        'clientSentAtMs': nowMs,
      });
    });

    // Detect end of the final track in ConcatenatingAudioSource so the room wraps cleanly to track 0
    _playerStateSub =
        AudioService().player.processingStateStream.listen((procState) {
      if (!isInSession || _isApplyingRemoteSync) return;
      if (!AudioService().isListenTogetherMode) return;
      if (procState == ProcessingState.completed) {
        final endedId = _authoritativeSongId ?? AudioService().currentSong?.songId;
        if (endedId != null && endedId != _lastEndedReportedSongId) {
          _lastEndedReportedSongId = endedId;
          _localAdvanceTargetSongId = null;
          _localAdvanceGraceUntilMs = 0;
          _socket?.emit('playback:track_ended', {
            'sessionId': activeSessionId,
            'endedSongId': endedId,
            'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
          });
        }
      }
    });
  }

  void showBanner(String msg) {
    _sessionBannerMessage = msg;
    notifyListeners();
    _bannerClearTimer?.cancel();
    _bannerClearTimer = Timer(const Duration(seconds: 4), () {
      _sessionBannerMessage = null;
      notifyListeners();
    });
  }

  Future<bool> ensureConnected() async {
    _currentUserId = await CollabApiService.getCurrentUserId();
    final token = await CollabApiService.getToken();
    if (token == null || token.isEmpty) return false;

    if (_socket != null && _isSocketConnected && _connectedToken == token) {
      return true;
    }

    if (_socket != null && _connectedToken != token) {
      _socket?.dispose();
      _socket = null;
    }

    final completer = Completer<bool>();

    final socket = io.io(
      CollabApiService.baseUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': token})
          .enableAutoConnect()
          .enableReconnection()
          .setReconnectionDelay(1200)
          .build(),
    );

    _connectedToken = token;
    _socket = socket;

    socket.onConnect((_) {
      _isSocketConnected = true;
      notifyListeners();
      if (!completer.isCompleted) completer.complete(true);
      if (isInSession && activeSessionId != null) {
        _rejoinActiveSessionAfterReconnect();
      }
    });

    socket.onDisconnect((_) {
      _isSocketConnected = false;
      notifyListeners();
    });

    socket.onConnectError((err) {
      debugPrint('[ListenTogether] Socket connect error: $err');
      if (!completer.isCompleted) completer.complete(false);
    });

    // ── Playlist Real-Time Listeners ──────────────────────────────────────────
    for (final evt in [
      'playlist:song_added',
      'playlist:song_removed',
      'playlist:song_reordered',
      'playlist:member_joined',
      'playlist:member_left',
      'playlist:suggestion_updated',
      'playlist:settings_updated',
      'playlist:deleted',
      'playlist:comment_added',
      'playlist:comment_deleted',
      'playlist:comment_liked',
    ]) {
      socket.on(evt, (data) {
        if (data is Map) {
          final map = Map<String, dynamic>.from(data);
          map['_event'] = evt;
          _playlistEventController.add(map);
        }
      });
    }

    socket.on('invitation:received', (data) {
      if (data is Map) {
        final map = Map<String, dynamic>.from(data);
        _invitationEventController.add(map);
        final inviter = map['inviterName'] ?? 'A friend';
        final pName = map['playlistName'] ?? 'a playlist';
        showBanner('$inviter invited you to "$pName"');
      }
    });

    // ── Session & Playback Real-Time Listeners ────────────────────────────────
    socket.on('session:member_joined', (data) {
      if (!isInSession) return;
      if (data is Map) {
        final snap = data['snapshot'] is Map
            ? Map<String, dynamic>.from(data['snapshot'] as Map)
            : null;
        if (snap != null && snap['sessionId']?.toString() != activeSessionId) {
          return;
        }
        final uName = data['userName']?.toString() ?? 'Friend';
        final uid = data['userId'];
        if (uid != _currentUserId) {
          showBanner('🎧 $uName joined Listen Together');
        }
        if (snap != null) {
          _applyAuthoritativeSnapshot(snap);
        }
      }
    });

    socket.on('session:member_left', (data) {
      if (!isInSession) return;
      if (data is Map) {
        final snap = data['snapshot'] is Map
            ? Map<String, dynamic>.from(data['snapshot'] as Map)
            : null;
        if (snap != null && snap['sessionId']?.toString() != activeSessionId) {
          return;
        }
        final uName = data['userName']?.toString() ?? 'Member';
        showBanner('$uName left the session');
        if (snap != null) {
          _applyAuthoritativeSnapshot(snap);
        }
      }
    });

    socket.on('playback:host_changed', (data) {
      if (!isInSession) return;
      if (data is Map) {
        final snap = data['snapshot'] is Map
            ? Map<String, dynamic>.from(data['snapshot'] as Map)
            : null;
        if (snap != null && snap['sessionId']?.toString() != activeSessionId) {
          return;
        }
        final newHostName = data['hostUserName']?.toString() ?? 'Member';
        showBanner('👑 $newHostName is now the session host');
        if (snap != null) {
          _applyAuthoritativeSnapshot(snap);
        }
      }
    });

    for (final pEvt in [
      'playback:start',
      'playback:play',
      'playback:pause',
      'playback:seek',
      'playback:next',
      'playback:previous',
      'playback:sync',
    ]) {
      socket.on(pEvt, (data) {
        if (data is Map) {
          final snap = Map<String, dynamic>.from(data);
          // Also forward playback:start / playback:sync to playlist screens for live badge updates
          if (pEvt == 'playback:start' || pEvt == 'playback:sync') {
            _playlistEventController.add({...snap, '_event': pEvt});
          }
          if (isInSession &&
              snap['sessionId']?.toString() == activeSessionId) {
            _applyAuthoritativeSnapshot(
              snap,
              forceHardSeek: pEvt == 'playback:seek' ||
                  pEvt == 'playback:next' ||
                  pEvt == 'playback:previous',
            );
          }
        }
      });
    }

    socket.on('session:ended', (data) {
      if (data is Map) {
        _playlistEventController.add({
          ...Map<String, dynamic>.from(data),
          '_event': 'session:ended',
        });
        if (isInSession &&
            data['sessionId']?.toString() == activeSessionId) {
          showBanner('Listen Together session ended');
          _cleanupLocalSessionState();
        }
      }
    });

    socket.connect();

    return completer.future.timeout(
      const Duration(seconds: 6),
      onTimeout: () => _isSocketConnected,
    );
  }

  Future<void> joinPlaylistRoom(String playlistId) async {
    await ensureConnected();
    _socket?.emitWithAck(
      'playlist:join',
      {'playlistId': playlistId},
      ack: (_) {},
    );
  }

  Future<void> leavePlaylistRoom(String playlistId) async {
    _socket?.emit('playlist:leave', {'playlistId': playlistId});
  }

  // ── Session Start / Join / Leave ────────────────────────────────────────────
  Future<Map<String, dynamic>> startSession({
    String? playlistId,
    String? quickCreateName,
    String? controlMode,
    String? initialSongId,
    int initialPositionMs = 0,
    bool autoPlay = false,
  }) async {
    final restRes = await CollabApiService.startListenTogether(
      playlistId: playlistId,
      quickCreateName: quickCreateName,
      controlMode: controlMode,
      songId: initialSongId,
      positionMs: initialPositionMs,
      autoPlay: autoPlay,
    );
    if (restRes['status'] != true || restRes['session'] == null) {
      return restRes;
    }

    final sessionMap = Map<String, dynamic>.from(restRes['session'] as Map);
    await ensureConnected();
    await _joinSessionOverSocket(sessionMap['sessionId'].toString(), fallbackSnapshot: sessionMap);
    return {'status': true, 'session': _activeSession ?? sessionMap};
  }

  Future<Map<String, dynamic>> joinSession({
    String? sessionId,
    String? sessionCode,
    String? inviteCode,
    String? playlistId,
  }) async {
    final restRes = await CollabApiService.joinListenTogether(
      sessionId: sessionId,
      sessionCode: sessionCode,
      inviteCode: inviteCode,
      playlistId: playlistId,
    );
    if (restRes['status'] != true || restRes['session'] == null) {
      return restRes;
    }

    final sessionMap = Map<String, dynamic>.from(restRes['session'] as Map);
    await ensureConnected();
    await _joinSessionOverSocket(sessionMap['sessionId'].toString(), fallbackSnapshot: sessionMap);
    return {'status': true, 'session': _activeSession ?? sessionMap};
  }

  Future<void> _joinSessionOverSocket(
    String sessionId, {
    Map<String, dynamic>? fallbackSnapshot,
  }) async {
    final joinGen = ++_sessionGeneration;
    final sentAt = DateTime.now().millisecondsSinceEpoch;
    final completer = Completer<void>();

    if (_socket != null && _isSocketConnected) {
      _socket!.emitWithAck(
        'session:join',
        {
          'sessionId': sessionId,
          'clientSentAtMs': sentAt,
        },
        ack: (resp) async {
          if (joinGen != _sessionGeneration) {
            if (!completer.isCompleted) completer.complete();
            return;
          }
          if (resp is Map && resp['status'] == true && resp['session'] is Map) {
            final snap = Map<String, dynamic>.from(resp['session'] as Map);
            if (fallbackSnapshot != null) {
              snap['inviteCode'] ??= fallbackSnapshot['inviteCode'];
              snap['shareUrl'] ??= fallbackSnapshot['shareUrl'];
            }
            await _applyAuthoritativeSnapshot(
              snap,
              forceHardSeek: true,
              allowSessionAttach: true,
            );
            if (joinGen == _sessionGeneration) {
              _socket?.emit('playback:member_ready', {
                'sessionId': sessionId,
                'isReady': true,
                'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
              });
            }
          } else if (fallbackSnapshot != null) {
            await _applyAuthoritativeSnapshot(
              fallbackSnapshot,
              forceHardSeek: true,
              allowSessionAttach: true,
            );
          }
          if (!completer.isCompleted) completer.complete();
        },
      );
    } else if (fallbackSnapshot != null) {
      await _applyAuthoritativeSnapshot(
        fallbackSnapshot,
        forceHardSeek: true,
        allowSessionAttach: true,
      );
      completer.complete();
    } else {
      completer.complete();
    }

    if (joinGen == _sessionGeneration) {
      _startPeriodicSyncPing();
    }
    await completer.future.timeout(const Duration(seconds: 4), onTimeout: () {});
  }

  void _rejoinActiveSessionAfterReconnect() {
    final sid = activeSessionId;
    if (sid == null) return;
    _joinSessionOverSocket(sid, fallbackSnapshot: _activeSession);
  }

  void _startPeriodicSyncPing() {
    _periodicPingTimer?.cancel();
    _periodicPingTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!isInSession || !_isSocketConnected || activeSessionId == null) return;
      final pingGen = _sessionGeneration;
      final expectedSid = activeSessionId;
      final sentAt = DateTime.now().millisecondsSinceEpoch;
      _socket?.emitWithAck(
        'playback:sync',
        {
          'sessionId': expectedSid,
          'isListening': true,
          'latencyMs': _lastRttMs,
          'clientSentAtMs': sentAt,
        },
        ack: (resp) {
          if (!isInSession ||
              pingGen != _sessionGeneration ||
              activeSessionId != expectedSid) {
            return;
          }
          if (resp is Map && resp['status'] == true && resp['session'] is Map) {
            _applyAuthoritativeSnapshot(
              Map<String, dynamic>.from(resp['session'] as Map),
            );
          }
        },
      );
    });
  }

  Future<void> leaveCurrentSession({bool notifyBanner = false}) async {
    final sid = activeSessionId;
    _sessionGeneration++;
    _cleanupLocalSessionState();
    if (sid != null) {
      _socket?.emit('session:leave', {'sessionId': sid});
    }
    if (notifyBanner) {
      showBanner('Left Listen Together room');
    }
  }

  Future<void> endCurrentSession() async {
    final sid = activeSessionId;
    _sessionGeneration++;
    _cleanupLocalSessionState();
    if (sid != null) {
      await CollabApiService.endSession(sid);
    }
  }

  void _cleanupLocalSessionState() {
    _periodicPingTimer?.cancel();
    _periodicPingTimer = null;
    _nudgeResetTimer?.cancel();
    _nudgeResetTimer = null;
    _isSpeedNudging = false;
    AudioService().exitListenTogetherMode();
    AudioService().player.setSpeed(1.0);
    _activeSession = null;
    _lastLoadedQueueSignature = null;
    _lastEndedReportedSongId = null;
    _authoritativeSongId = null;
    _localAdvanceTargetSongId = null;
    _localAdvanceGraceUntilMs = 0;
    notifyListeners();
  }

  // ── Apply Authoritative Server Snapshot & Drift Correction ──────────────────
  Future<void> _applyAuthoritativeSnapshot(
    Map<String, dynamic> snapshot, {
    bool forceHardSeek = false,
    bool allowSessionAttach = false,
  }) {
    _syncChain = _syncChain
        .then(
          (_) => _applyAuthoritativeSnapshotInternal(
            snapshot,
            forceHardSeek: forceHardSeek,
            allowSessionAttach: allowSessionAttach,
          ),
        )
        .catchError((e) {
          debugPrint('[ListenTogether] Sync chain error: $e');
        });
    return _syncChain;
  }

  Future<void> _applyAuthoritativeSnapshotInternal(
    Map<String, dynamic> snapshot, {
    bool forceHardSeek = false,
    bool allowSessionAttach = false,
  }) async {
    if (!allowSessionAttach) {
      if (!isInSession) return;
      final incomingSid = snapshot['sessionId']?.toString();
      if (incomingSid != null && incomingSid != activeSessionId) return;
    }
    final applyGen = _sessionGeneration;
    final recvAt = DateTime.now().millisecondsSinceEpoch;
    final sentAt = snapshot['clientSentAtMs'] is num
        ? (snapshot['clientSentAtMs'] as num).toInt()
        : null;
    final serverTs = snapshot['serverTimestampMs'] is num
        ? (snapshot['serverTimestampMs'] as num).toInt()
        : recvAt;

    if (sentAt != null && sentAt > 0) {
      _lastRttMs = math.max(0, recvAt - sentAt);
      final measuredOffset = SyncDriftMath.estimateClockOffsetMs(
        clientSentAtMs: sentAt,
        clientRecvAtMs: recvAt,
        serverTimestampMs: serverTs,
      );
      // Exponential smoothing on clock offset to filter out transient jitter
      _clockOffsetMs = _clockOffsetMs == 0
          ? measuredOffset
          : ((_clockOffsetMs * 0.7) + (measuredOffset * 0.3)).round();
    } else if (_clockOffsetMs == 0) {
      _clockOffsetMs = serverTs - recvAt;
    }

    // Ignore stale pre-advance heartbeats while our local player just transitioned naturally to the next song
    final incomingSongMap = snapshot['currentSong'] is Map
        ? CollabApiService.normalizeSongMap(
            Map<String, dynamic>.from(snapshot['currentSong'] as Map),
          )
        : null;
    final incomingSongId = incomingSongMap?['songId']?.toString();
    if (_localAdvanceTargetSongId != null && recvAt < _localAdvanceGraceUntilMs) {
      if (incomingSongId == _localAdvanceTargetSongId || forceHardSeek) {
        _localAdvanceTargetSongId = null;
        _localAdvanceGraceUntilMs = 0;
      } else {
        return;
      }
    } else if (_localAdvanceTargetSongId != null) {
      _localAdvanceTargetSongId = null;
      _localAdvanceGraceUntilMs = 0;
    }

    // Preserve inviteCode/shareUrl if previously set
    if (_activeSession != null) {
      snapshot['inviteCode'] ??= _activeSession!['inviteCode'];
      snapshot['shareUrl'] ??= _activeSession!['shareUrl'];
    }
    _activeSession = snapshot;
    notifyListeners();

    final rawQueue = snapshot['queue'] is List ? (snapshot['queue'] as List) : [];
    if (rawQueue.isEmpty || incomingSongMap == null || incomingSongId == null || incomingSongId.isEmpty) {
      return;
    }
    final currentSongId = incomingSongId;
    final bool shouldPlay = snapshot['playbackStatus'] == 'playing';
    final int basePosMs = (snapshot['basePositionMs'] as num?)?.toInt() ?? 0;

    // Reset track-ended guard once server advances or resets to 0ms
    if (_lastEndedReportedSongId != null &&
        (_lastEndedReportedSongId != currentSongId || basePosMs < 2000)) {
      _lastEndedReportedSongId = null;
    }
    _authoritativeSongId = currentSongId;

    // Do NOT auto-play or hijack the player when opening/starting a room until someone presses Play!
    if (!shouldPlay && _lastLoadedQueueSignature == null) {
      return;
    }

    // Respect subscription/playback restrictions gracefully
    final monetization = MonetizationService();
    if (!monetization.canPlay) {
      showBanner(
        monetization.playbackReason ??
            'Subscription required to play synchronized audio.',
      );
      return;
    }

    final queueModels = rawQueue
        .map((q) => AudioModel.fromJson(
              CollabApiService.normalizeSongMap(
                Map<String, dynamic>.from(q as Map),
              ),
            ))
        .toList();

    final targetIndex = math.max(
      0,
      queueModels.indexWhere((m) => m.songId == currentSongId),
    );
    final queueSig = queueModels.map((m) => m.songId ?? m.audioUrl).join('|');

    final int stateUpdatedAtMs =
        (snapshot['stateUpdatedAtMs'] as num?)?.toInt() ?? serverTs;
    final double speed = (snapshot['playbackSpeed'] as num?)?.toDouble() ?? 1.0;

    final int targetPosMs = SyncDriftMath.computeTargetPositionMs(
      basePositionMs: basePosMs,
      stateUpdatedAtMs: stateUpdatedAtMs,
      isPlaying: shouldPlay,
      playbackSpeed: speed,
      localNowMs: DateTime.now().millisecondsSinceEpoch,
      clockOffsetMs: _clockOffsetMs,
    );

    final audioService = AudioService();
    final player = audioService.player;
    final activeLocalSongId = audioService.currentSong?.songId;

    _isApplyingRemoteSync = true;
    try {
      if (applyGen != _sessionGeneration) return;

      // Case 1: Queue not loaded yet or queue composition/order changed -> load ConcatenatingAudioSource
      if (_lastLoadedQueueSignature != queueSig ||
          player.audioSource == null ||
          !audioService.isListenTogetherMode) {
        _lastLoadedQueueSignature = queueSig;
        if (_isSpeedNudging) {
          await player.setSpeed(1.0);
          _isSpeedNudging = false;
        }
        if (applyGen != _sessionGeneration) return;
        await audioService.playSongs(
          queueModels,
          initialIndex: targetIndex,
          playlistName:
              '🎧 ${snapshot['playlistName'] ?? 'Listen Together'}',
          playlistId: snapshot['playlistId']?.toString(),
          initialPosition: Duration(milliseconds: targetPosMs),
          autoPlay: shouldPlay,
          skipPreRollAd: true,
          fromListenTogetherSync: true,
        );
        if (!shouldPlay && applyGen == _sessionGeneration) {
          await audioService.pause();
        }
        return;
      }

      // Case 2: Same queue already loaded, different song (or wrap-around from completed) -> fast in-place index seek!
      if (activeLocalSongId != currentSongId ||
          (shouldPlay && player.processingState == ProcessingState.completed)) {
        if (_isSpeedNudging) {
          await player.setSpeed(1.0);
          _isSpeedNudging = false;
        }
        if (applyGen != _sessionGeneration) return;
        await audioService.seekToPlaylistIndex(
          targetIndex,
          position: Duration(milliseconds: targetPosMs),
          autoPlay: shouldPlay,
        );
        return;
      }

      // Case 3: Exact same track is already loaded — align play/pause and apply smooth drift correction!
      if (shouldPlay && !player.playing) {
        await player.seek(Duration(milliseconds: targetPosMs));
        await audioService.play();
      } else if (!shouldPlay && player.playing) {
        await audioService.pause();
        await player.seek(Duration(milliseconds: targetPosMs));
      } else {
        final localPosMs = player.position.inMilliseconds;
        if (forceHardSeek) {
          if ((targetPosMs - localPosMs).abs() > 150) {
            await player.seek(Duration(milliseconds: targetPosMs));
          }
          if (_isSpeedNudging) {
            await player.setSpeed(1.0);
            _isSpeedNudging = false;
          }
        } else {
          final decision = SyncDriftMath.decideCorrection(
            localPositionMs: localPosMs,
            targetPositionMs: targetPosMs,
            isPlaying: shouldPlay,
          );
          if (decision.action == DriftCorrectionAction.hardSeek) {
            if (_isSpeedNudging) {
              await player.setSpeed(1.0);
              _isSpeedNudging = false;
            }
            await player.seek(Duration(milliseconds: targetPosMs));
          } else if (decision.action == DriftCorrectionAction.softSpeedNudge) {
            _isSpeedNudging = true;
            await player.setSpeed(decision.targetSpeed);
            _nudgeResetTimer?.cancel();
            _nudgeResetTimer = Timer(const Duration(milliseconds: 1600), () {
              if (_isSpeedNudging) {
                player.setSpeed(1.0);
                _isSpeedNudging = false;
              }
            });
          } else if (_isSpeedNudging) {
            await player.setSpeed(1.0);
            _isSpeedNudging = false;
          }
        }
      }
    } catch (e) {
      debugPrint('[ListenTogether] Error applying sync snapshot: $e');
      showBanner('This song could not be played on your device.');
    } finally {
      Future.delayed(const Duration(milliseconds: 220), () {
        _isApplyingRemoteSync = false;
      });
    }
  }

  // ── Outbound Transport Controls (Respecting Mode A & Mode B) ────────────────
  bool _guardPermission() {
    if (!isInSession) return false;
    if (!canControlPlayback) {
      showBanner('🔒 Host Controls mode: only the host can control playback.');
      return false;
    }
    return true;
  }

  Future<void> sendTogglePlayPause() async {
    if (!_guardPermission()) return;
    final isCurrentlyPlaying = _activeSession?['playbackStatus'] == 'playing';
    if (isCurrentlyPlaying) {
      await sendPause();
    } else {
      await sendPlay();
    }
  }

  int _currentSyncedPositionMs() {
    final audioService = AudioService();
    if (_lastLoadedQueueSignature != null &&
        audioService.isListenTogetherMode &&
        audioService.currentSong?.songId == _authoritativeSongId) {
      return audioService.position.inMilliseconds;
    }
    return (_activeSession?['basePositionMs'] as num?)?.toInt() ?? 0;
  }

  Future<void> sendPlay({String? songId, int? positionMs}) async {
    if (!_guardPermission()) return;
    await ensureConnected();
    final pos = positionMs ?? (songId != null ? 0 : _currentSyncedPositionMs());
    _socket?.emitWithAck(
      'playback:play',
      {
        'sessionId': activeSessionId,
        if (songId != null) 'songId': songId,
        'positionMs': pos,
        'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
      },
      ack: (resp) {
        if (resp is Map && resp['status'] == false) {
          showBanner(resp['message']?.toString() ?? 'Action not permitted');
        }
      },
    );
  }

  Future<void> sendPause() async {
    if (!_guardPermission()) return;
    await ensureConnected();
    final pos = _currentSyncedPositionMs();
    _socket?.emitWithAck(
      'playback:pause',
      {
        'sessionId': activeSessionId,
        'positionMs': pos,
        'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
      },
      ack: (resp) {
        if (resp is Map && resp['status'] == false) {
          showBanner(resp['message']?.toString() ?? 'Action not permitted');
        }
      },
    );
  }

  Future<void> sendSeek(Duration target) async {
    if (!_guardPermission()) return;
    await ensureConnected();
    _socket?.emitWithAck(
      'playback:seek',
      {
        'sessionId': activeSessionId,
        'positionMs': target.inMilliseconds,
        'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
      },
      ack: (resp) {
        if (resp is Map && resp['status'] == false) {
          showBanner(resp['message']?.toString() ?? 'Action not permitted');
        }
      },
    );
  }

  Future<void> sendNext() async {
    if (!_guardPermission()) return;
    await ensureConnected();
    _socket?.emitWithAck(
      'playback:next',
      {
        'sessionId': activeSessionId,
        'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
      },
      ack: (resp) {
        if (resp is Map && resp['status'] == false) {
          showBanner(resp['message']?.toString() ?? 'Action not permitted');
        }
      },
    );
  }

  Future<void> sendPrevious() async {
    if (!_guardPermission()) return;
    await ensureConnected();
    _socket?.emitWithAck(
      'playback:previous',
      {
        'sessionId': activeSessionId,
        'clientSentAtMs': DateTime.now().millisecondsSinceEpoch,
      },
      ack: (resp) {
        if (resp is Map && resp['status'] == false) {
          showBanner(resp['message']?.toString() ?? 'Action not permitted');
        }
      },
    );
  }

  Future<bool> switchControlMode(String mode) async {
    if (activeSessionId == null) return false;
    final res = await CollabApiService.updateSessionMode(activeSessionId!, mode);
    if (res['status'] == true && res['session'] is Map) {
      await _applyAuthoritativeSnapshot(
        Map<String, dynamic>.from(res['session'] as Map),
      );
      showBanner(
        mode == 'host_only'
            ? 'Switched to Host Controls mode'
            : 'Switched to Everyone Controls mode',
      );
      return true;
    }
    showBanner(res['message']?.toString() ?? 'Failed to change mode');
    return false;
  }

  Future<bool> transferHost(int newHostUserId) async {
    if (activeSessionId == null) return false;
    await ensureConnected();
    final completer = Completer<bool>();
    _socket?.emitWithAck(
      'playback:host_changed',
      {
        'sessionId': activeSessionId,
        'newHostUserId': newHostUserId,
      },
      ack: (resp) {
        if (resp is Map && resp['status'] == true) {
          if (!completer.isCompleted) completer.complete(true);
        } else {
          showBanner(resp is Map ? (resp['message']?.toString() ?? 'Transfer failed') : 'Transfer failed');
          if (!completer.isCompleted) completer.complete(false);
        }
      },
    );
    return completer.future.timeout(
      const Duration(seconds: 4),
      onTimeout: () => false,
    );
  }

  @override
  void dispose() {
    _connectivitySub?.cancel();
    _playerStateSub?.cancel();
    _currentIndexSub?.cancel();
    _periodicPingTimer?.cancel();
    _nudgeResetTimer?.cancel();
    _bannerClearTimer?.cancel();
    _playlistEventController.close();
    _invitationEventController.close();
    _socket?.dispose();
    super.dispose();
  }
}

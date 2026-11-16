import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'main_activity.dart';
import 'models/artist_category.dart';
import 'models/audio_model.dart';
import 'select_songs_screen.dart';
import 'services/audio_service.dart';
import 'services/collab_api_service.dart';
import 'services/listen_together_service.dart';
import 'widgets/collab_invite_sheet.dart';

/// Entry widget if navigated directly to ListenTogetherScreen:
/// Opens the active ListenTogetherRoomScreen when in a session, or the Hub screen.
class ListenTogetherScreen extends StatelessWidget {
  const ListenTogetherScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final lt = ListenTogetherService();
    final session = lt.activeSession;
    final pid = session?['playlistId']?.toString() ?? '';
    final pName = session?['playlistName']?.toString() ?? 'Listen Together';
    final invCode = session?['inviteCode']?.toString() ?? '';

    if (pid.isNotEmpty) {
      return ListenTogetherRoomScreen(
        playlistId: pid,
        playlistName: pName,
        isOwner: lt.isHost,
        inviteCode: invCode,
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: const Color(0xFF181A20),
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'Listen Together',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
      ),
      body: ListenTogetherLauncherSheet(
        parentNavigator: Navigator.of(context),
        isFullPage: true,
      ),
    );
  }
}

/// Bottom sheet launched from "+ Create -> Listen Together"
class ListenTogetherLauncherSheet extends StatefulWidget {
  final NavigatorState? parentNavigator;
  final bool isFullPage;

  const ListenTogetherLauncherSheet({
    super.key,
    this.parentNavigator,
    this.isFullPage = false,
  });

  @override
  State<ListenTogetherLauncherSheet> createState() =>
      _ListenTogetherLauncherSheetState();
}

class _ListenTogetherLauncherSheetState
    extends State<ListenTogetherLauncherSheet> {
  bool _isLoading = true;
  bool _isStarting = false;
  int? _currentUserId;
  List<Map<String, dynamic>> _myPlaylists = [];
  List<Map<String, dynamic>> _activeSessions = [];
  List<Map<String, dynamic>> _invitations = [];
  final TextEditingController _codeController = TextEditingController();
  StreamSubscription<Map<String, dynamic>>? _invSub;

  @override
  void initState() {
    super.initState();
    ListenTogetherService().ensureConnected();
    _invSub = ListenTogetherService().invitationEvents.listen((_) {
      _loadData();
    });
    _loadData();
  }

  @override
  void dispose() {
    _invSub?.cancel();
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    final uid = await CollabApiService.getCurrentUserId();
    final results = await Future.wait([
      CollabApiService.getMyPlaylists(),
      CollabApiService.getActiveSessions(),
      CollabApiService.getPendingInvitations(),
    ]);
    if (!mounted) return;
    final loadedPlaylists = (results[0] as Map<String, dynamic>)['playlists'] is List
        ? List<Map<String, dynamic>>.from(
            (results[0] as Map<String, dynamic>)['playlists'] as List,
          )
        : <Map<String, dynamic>>[];
    ListenTogetherRoomScreen.syncListenTogetherPlaylists(loadedPlaylists);
    setState(() {
      _currentUserId = uid;
      _myPlaylists = loadedPlaylists;
      _activeSessions = results[1] as List<Map<String, dynamic>>;
      _invitations = results[2] as List<Map<String, dynamic>>;
      _isLoading = false;
    });
  }

  NavigatorState _nav() => widget.parentNavigator ?? Navigator.of(context);

  void _openRoom({
    required String playlistId,
    required String playlistName,
    required bool isOwner,
    required String inviteCode,
  }) {
    if (playlistId.isEmpty) return;
    ListenTogetherRoomScreen.markAsListenTogetherRoom(playlistId);
    final nav = _nav();
    if (!widget.isFullPage && Navigator.canPop(context)) {
      Navigator.pop(context);
    }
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
  }

  Future<void> _openSessionRoom(Map<String, dynamic> sessionMap) async {
    final lt = ListenTogetherService();
    final sid = sessionMap['sessionId']?.toString();
    if (!lt.isInSession && sid != null && sid.isNotEmpty) {
      await lt.joinSession(sessionId: sid);
    }
    if (!mounted) return;
    final pid = sessionMap['playlistId']?.toString() ?? '';
    final pName = sessionMap['playlistName']?.toString() ?? 'Listen Together';
    final invCode = sessionMap['inviteCode']?.toString() ?? '';
    final isOwner = _currentUserId != null &&
        (sessionMap['ownerId'] == _currentUserId ||
            sessionMap['hostUserId'] == _currentUserId);
    _openRoom(
      playlistId: pid,
      playlistName: pName,
      isOwner: isOwner,
      inviteCode: invCode,
    );
  }

  Map<String, dynamic>? get _myActiveLiveSession {
    final lt = ListenTogetherService();
    if (lt.isInSession && lt.activeSession != null) {
      return lt.activeSession;
    }
    if (_currentUserId == null) return null;
    for (final s in _activeSessions) {
      if (s['status'] != null && s['status'] != 'active') continue;
      if (s['hostUserId'] == _currentUserId) return s;
      final members = s['members'];
      if (members is List &&
          members.any(
            (m) =>
                m is Map &&
                m['userId'] == _currentUserId &&
                m['isConnected'] == true,
          )) {
        return s;
      }
    }
    return null;
  }

  Future<void> _openCreateRoomSheet() async {
    final existingLive = _myActiveLiveSession;
    if (existingLive != null) {
      final activeName =
          existingLive['playlistName']?.toString() ?? 'a live room';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You are currently in "$activeName". Leave that room first to create a new room.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    final created = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (_) => const _CreateListenTogetherRoomSheet(),
    );
    if (created != null && mounted) {
      final pid = created['id']?.toString() ?? '';
      final pName = created['name']?.toString() ?? 'Listen Together';
      final invCode = created['inviteCode']?.toString() ?? '';
      final mode = created['playbackControlMode']?.toString() ?? 'everyone';
      if (pid.isNotEmpty) {
        await ListenTogetherService().startSession(
          playlistId: pid,
          controlMode: mode,
          autoPlay: false,
        );
      }
      if (!mounted) return;
      _openRoom(
        playlistId: pid,
        playlistName: pName,
        isOwner: true,
        inviteCode: invCode,
      );
    }
  }

  Future<void> _joinByCode(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;

    final existingLive = _myActiveLiveSession;
    if (existingLive != null) {
      final upper = trimmed.toUpperCase();
      final curSessionCode =
          existingLive['sessionCode']?.toString().toUpperCase() ?? '';
      final curInviteCode =
          existingLive['inviteCode']?.toString().toUpperCase() ?? '';
      if ((curSessionCode.isNotEmpty && upper == curSessionCode) ||
          (curInviteCode.isNotEmpty && upper == curInviteCode)) {
        _openSessionRoom(existingLive);
        return;
      }
      final activeName =
          existingLive['playlistName']?.toString() ?? 'a live room';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You are currently in "$activeName". Leave that room first before joining another room.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isStarting = true);
    final isLtCode = trimmed.toUpperCase().startsWith('LT-');
    if (isLtCode) {
      final res = await ListenTogetherService().joinSession(
        sessionCode: trimmed,
      );
      if (!mounted) return;
      setState(() => _isStarting = false);
      if (res['status'] == true && res['session'] is Map) {
        _openSessionRoom(Map<String, dynamic>.from(res['session'] as Map));
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Session not found'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    // Try joining active live session by inviteCode first; if no live session yet, join playlist room
    final liveRes = await ListenTogetherService().joinSession(
      inviteCode: trimmed,
    );
    if (!mounted) return;
    if (liveRes['status'] == true && liveRes['session'] is Map) {
      setState(() => _isStarting = false);
      _openSessionRoom(Map<String, dynamic>.from(liveRes['session'] as Map));
      return;
    }

    final joinPlRes = await CollabApiService.joinPlaylist(
      inviteCodeOrLink: trimmed,
    );
    if (!mounted) return;
    setState(() => _isStarting = false);
    if (joinPlRes['status'] == true && joinPlRes['playlist'] is Map) {
      final pl = Map<String, dynamic>.from(joinPlRes['playlist'] as Map);
      _openRoom(
        playlistId: pl['id']?.toString() ?? '',
        playlistName: pl['name']?.toString() ?? 'Listen Together',
        isOwner: _currentUserId != null && pl['ownerId'] == _currentUserId,
        inviteCode: pl['inviteCode']?.toString() ?? trimmed,
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            joinPlRes['message']?.toString() ?? 'Invalid code or invite link',
          ),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _respondInvite(Map<String, dynamic> inv, String action) async {
    if (action == 'accept' && _myActiveLiveSession != null) {
      final activeName =
          _myActiveLiveSession!['playlistName']?.toString() ?? 'a live room';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You are currently in "$activeName". Leave that room first before joining another room.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }
    final invId = inv['id'] is int
        ? inv['id'] as int
        : int.tryParse(inv['id'].toString()) ?? 0;
    if (invId <= 0) return;
    final res = await CollabApiService.respondInvitation(invId, action);
    if (!mounted) return;
    if (res['status'] == true) {
      await _loadData();
      if (action == 'accept' && res['playlist'] is Map) {
        final pl = Map<String, dynamic>.from(res['playlist'] as Map);
        _openRoom(
          playlistId: pl['id']?.toString() ?? '',
          playlistName: pl['name']?.toString() ?? 'Listen Together',
          isOwner: false,
          inviteCode: pl['inviteCode']?.toString() ?? '',
        );
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Failed to respond'),
        ),
      );
    }
  }

  Future<void> _confirmDeleteFromLauncher(Map<String, dynamic> p) async {
    final pid = p['id']?.toString() ?? '';
    final pName = p['name']?.toString() ?? 'Room';
    if (pid.isEmpty) return;

    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E24),
        title: const Text('Delete Room?', style: TextStyle(color: Colors.white)),
        content: Text(
          'Are you sure you want to permanently delete "$pName" for everyone?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (yes != true) return;

    final lt = ListenTogetherService();
    if (lt.isInSession && lt.activePlaylistId == pid) {
      await lt.leaveCurrentSession();
    }
    final audioService = AudioService();
    if (audioService.currentPlaylistName == pName ||
        audioService.currentPlaylistName == '🎧 $pName') {
      await audioService.player.pause();
    }

    final res = await CollabApiService.deletePlaylist(pid);
    await ListenTogetherRoomScreen.unmarkListenTogetherRoom(pid);

    if (!mounted) return;
    if (res['status'] == true) {
      await _loadData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted "$pName"')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Failed to delete room'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: ListenTogetherService(),
      builder: (context, _) {
        final bottomInset = MediaQuery.of(context).viewInsets.bottom;
        final lt = ListenTogetherService();
        final activeLiveSession = _myActiveLiveSession;
        final bool isInAnyLiveRoom = activeLiveSession != null;
        final joinableSessions = _activeSessions
            .where(
              (s) =>
                  s['sessionId']?.toString() !=
                  activeLiveSession?['sessionId']?.toString(),
            )
            .toList();

        final content = SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(
            20,
            widget.isFullPage ? 16 : 14,
            20,
            24 + bottomInset,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.isFullPage)
                Center(
                  child: Container(
                    width: 40,
                    height: 4,
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEB1C24).withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.wifi_tethering,
                      color: Color(0xFFEB1C24),
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Listen Together',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 19,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Build a shared playlist & listen in real-time sync',
                          style: TextStyle(color: Colors.white54, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: _openCreateRoomSheet,
                    icon: Icon(
                      isInAnyLiveRoom ? Icons.lock_outline : Icons.add,
                      color: isInAnyLiveRoom ? Colors.white38 : Colors.white,
                      size: 16,
                    ),
                    label: Text(
                      'New Room',
                      style: TextStyle(
                        color: isInAnyLiveRoom ? Colors.white38 : Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    style: OutlinedButton.styleFrom(
                      side: BorderSide(
                        color: isInAnyLiveRoom
                            ? Colors.white12
                            : Colors.white30,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                    ),
                  ),
                ],
              ),

              // Active Session Card (if user is currently in/hosting a live room)
              if (activeLiveSession != null) ...[
                const SizedBox(height: 18),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF182820),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: const Color(0xFF1DB954).withValues(alpha: 0.6),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: const BoxDecoration(
                              color: Color(0xFF1DB954),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'LIVE • ${activeLiveSession['playlistName'] ?? 'Jam Session'}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 15,
                              ),
                            ),
                          ),
                          if (activeLiveSession['sessionCode'] != null)
                            GestureDetector(
                              onTap: () {
                                Clipboard.setData(
                                  ClipboardData(
                                    text: activeLiveSession['sessionCode']
                                        .toString(),
                                  ),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  const SnackBar(
                                    content: Text('Copied session code!'),
                                    duration: Duration(seconds: 2),
                                  ),
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 3,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white10,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  activeLiveSession['sessionCode'].toString(),
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              onPressed: () =>
                                  _openSessionRoom(activeLiveSession),
                              icon: const Icon(
                                Icons.queue_music,
                                color: Colors.white,
                                size: 17,
                              ),
                              label: const Text(
                                'Open Room',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1DB954),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(20),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton(
                            onPressed: () async {
                              if (lt.isInSession) {
                                await lt.leaveCurrentSession();
                              } else if (activeLiveSession['sessionId'] !=
                                  null) {
                                await CollabApiService.endSession(
                                  activeLiveSession['sessionId'].toString(),
                                );
                              }
                              await _loadData();
                            },
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Colors.white30),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20),
                              ),
                            ),
                            child: const Text(
                              'Leave',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

              // Pending Invitations
              if (_invitations.isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  'Pending Invitations (${_invitations.length})',
                  style: const TextStyle(
                    color: Colors.amber,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                ..._invitations.map((inv) {
                  final inviter = inv['inviterName']?.toString() ?? 'Friend';
                  final pName = inv['playlistName']?.toString() ?? 'Shared Room';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF25232A),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.amber.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.mail_outline,
                          color: Colors.amber,
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                pName,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                ),
                              ),
                              Text(
                                'Invited by $inviter',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => _respondInvite(inv, 'reject'),
                          child: const Text(
                            'Decline',
                            style: TextStyle(color: Colors.white54, fontSize: 12),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () => _respondInvite(inv, 'accept'),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1DB954),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: const Text(
                            'Accept',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],

              const SizedBox(height: 18),

              // Join by Session Code / Invite Link / QR Code
              const Text(
                'Join a Friend\'s Session or Room',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _codeController,
                      style: const TextStyle(color: Colors.white),
                      decoration: InputDecoration(
                        hintText: 'Enter code (LT-XXXXXX or invite code)',
                        hintStyle: const TextStyle(
                          color: Colors.white38,
                          fontSize: 13,
                        ),
                        filled: true,
                        fillColor: const Color(0xFF26262C),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                      ),
                      onSubmitted: _joinByCode,
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFF26262C),
                    ),
                    icon: const Icon(
                      Icons.qr_code_scanner,
                      color: Colors.white,
                    ),
                    onPressed: () async {
                      if (_myActiveLiveSession != null) {
                        final activeName =
                            _myActiveLiveSession!['playlistName']?.toString() ??
                            'a live room';
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'You are currently in "$activeName". Leave that room first before joining another room.',
                            ),
                            backgroundColor: Colors.redAccent,
                          ),
                        );
                        return;
                      }
                      final scanned = await Navigator.push<String>(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const QrInviteScannerScreen(),
                        ),
                      );
                      if (scanned != null && scanned.isNotEmpty) {
                        _codeController.text = scanned;
                        await _joinByCode(scanned);
                      }
                    },
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: _isStarting
                        ? null
                        : () => _joinByCode(_codeController.text),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isInAnyLiveRoom
                          ? Colors.white12
                          : const Color(0xFF1DB954),
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 13,
                      ),
                    ),
                    child: Text(
                      'Join',
                      style: TextStyle(
                        color: isInAnyLiveRoom ? Colors.white54 : Colors.white,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),

              if (joinableSessions.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  'Live Now in Your Rooms',
                  style: TextStyle(
                    color: Color(0xFF1DB954),
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                ...joinableSessions.map(
                  (s) => Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1D2922),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: ListTile(
                      leading: const Icon(
                        Icons.graphic_eq,
                        color: Color(0xFF1DB954),
                      ),
                      title: Text(
                        s['playlistName']?.toString() ?? 'Live Session',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      subtitle: Text(
                        'Host: ${s['hostUserName']} • ${s['listeningCount'] ?? 1} listening',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                        ),
                      ),
                      trailing: ElevatedButton(
                        onPressed: () async {
                          if (_myActiveLiveSession != null) {
                            final activeName =
                                _myActiveLiveSession!['playlistName']
                                    ?.toString() ??
                                'a live room';
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'You are currently in "$activeName". Leave that room first before joining another room.',
                                ),
                                backgroundColor: Colors.redAccent,
                              ),
                            );
                            return;
                          }
                          final res = await ListenTogetherService().joinSession(
                            sessionId: s['sessionId']?.toString(),
                          );
                          if (!context.mounted) return;
                          if (res['status'] == true) {
                            final sessionMap = res['session'] is Map
                                ? Map<String, dynamic>.from(
                                    res['session'] as Map,
                                  )
                                : s;
                            _openSessionRoom(sessionMap);
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  res['message']?.toString() ??
                                      'Could not join session',
                                ),
                                backgroundColor: Colors.redAccent,
                              ),
                            );
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: isInAnyLiveRoom
                              ? Colors.white12
                              : const Color(0xFF1DB954),
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(18),
                          ),
                        ),
                        child: Text(
                          'Join',
                          style: TextStyle(
                            color: isInAnyLiveRoom
                                ? Colors.white54
                                : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],

              if (!_isLoading && _myPlaylists.isNotEmpty) ...[
                const SizedBox(height: 18),
                const Text(
                  'Your Shared Rooms',
                  style: TextStyle(
                    color: Colors.white70,
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const SizedBox(height: 8),
                ..._myPlaylists.take(10).map((p) {
                  final pid = p['id']?.toString() ?? '';
                  final isCurrentActiveRoom =
                      activeLiveSession != null &&
                      activeLiveSession['playlistId']?.toString() == pid;
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    onTap: () {
                      _openRoom(
                        playlistId: pid,
                        playlistName:
                            p['name']?.toString() ?? 'Listen Together',
                        isOwner: p['isOwner'] == true,
                        inviteCode: p['inviteCode']?.toString() ?? '',
                      );
                    },
                    leading: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(
                        color: const Color(0xFF28282E),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: p['imageUrl'] != null &&
                              p['imageUrl'].toString().isNotEmpty
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.network(
                                p['imageUrl'].toString(),
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.wifi_tethering,
                                  color: Colors.white54,
                                ),
                              ),
                            )
                          : const Icon(
                              Icons.wifi_tethering,
                              color: Colors.white54,
                            ),
                    ),
                    title: AnimatedBuilder(
                      animation: AudioService().songOrStateChanged,
                      builder: (context, _) {
                        final audio = AudioService();
                        final roomTitle = p['name']?.toString() ?? 'Room';
                        final isRoomPlaying = isCurrentActiveRoom ||
                            (audio.currentSong != null &&
                                (audio.currentPlaylistId == pid ||
                                    audio.currentPlaylistName == roomTitle ||
                                    audio.currentPlaylistName ==
                                        '🎧 $roomTitle'));
                        return Text(
                          roomTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isRoomPlaying
                                ? const Color(0xFFEB1C24)
                                : Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        );
                      },
                    ),
                    subtitle: Text(
                      '${p['memberCount'] ?? 1} members • ${p['songCount'] ?? 0} songs',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: () {
                            if (isCurrentActiveRoom) {
                              _openSessionRoom(activeLiveSession);
                            } else {
                              _openRoom(
                                playlistId: pid,
                                playlistName:
                                    p['name']?.toString() ?? 'Listen Together',
                                isOwner: p['isOwner'] == true,
                                inviteCode: p['inviteCode']?.toString() ?? '',
                              );
                            }
                          },
                          style: OutlinedButton.styleFrom(
                            side: BorderSide(
                              color: isCurrentActiveRoom
                                  ? const Color(0xFF1DB954)
                                  : Colors.white24,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: Text(
                            isCurrentActiveRoom ? 'Open Live' : 'Open',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                        if (p['isOwner'] == true) ...[
                          const SizedBox(width: 4),
                          IconButton(
                            tooltip: 'Delete Room',
                            constraints: const BoxConstraints(
                              minWidth: 34,
                              minHeight: 34,
                            ),
                            padding: EdgeInsets.zero,
                            icon: const Icon(
                              Icons.delete_outline,
                              color: Colors.redAccent,
                              size: 20,
                            ),
                            onPressed: () => _confirmDeleteFromLauncher(p),
                          ),
                        ],
                      ],
                    ),
                  );
                }),
              ],
            ],
          ),
        );

        if (widget.isFullPage) {
          return content;
        }

        return Material(
          color: const Color(0xFF1A1A1E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.86,
            ),
            child: SafeArea(top: false, child: content),
          ),
        );
      },
    );
  }
}

/// Modal sheet to create a new private Listen Together shared playlist/room
/// (Cover photo, Name, Description, Playback Control Mode — NO Public toggle)
class _CreateListenTogetherRoomSheet extends StatefulWidget {
  const _CreateListenTogetherRoomSheet();

  @override
  State<_CreateListenTogetherRoomSheet> createState() =>
      _CreateListenTogetherRoomSheetState();
}

class _CreateListenTogetherRoomSheetState
    extends State<_CreateListenTogetherRoomSheet> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  File? _coverFile;
  String _controlMode = 'everyone';
  bool _isSaving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickCover() async {
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 82,
      );
      if (picked != null && mounted) {
        setState(() => _coverFile = File(picked.path));
      }
    } catch (_) {}
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a room / playlist name')),
      );
      return;
    }
    setState(() => _isSaving = true);
    final res = await CollabApiService.createPlaylist(
      name: name,
      description: _descController.text.trim(),
      coverImageFile: _coverFile,
      isPublic: false,
      playbackControlMode: _controlMode,
    );
    if (!mounted) return;
    setState(() => _isSaving = false);
    if (res['status'] == true && res['playlist'] is Map) {
      Navigator.pop(
        context,
        Map<String, dynamic>.from(res['playlist'] as Map),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content:
              Text(res['message']?.toString() ?? 'Failed to create room'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Material(
      color: const Color(0xFF1A1A1E),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 14, 20, 24 + bottomInset),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const Text(
                'New Listen Together Room',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 18),
              Row(
                children: [
                  GestureDetector(
                    onTap: _pickCover,
                    child: Container(
                      width: 84,
                      height: 84,
                      decoration: BoxDecoration(
                        color: const Color(0xFF26262C),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: _coverFile != null
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.file(_coverFile!, fit: BoxFit.cover),
                            )
                          : const Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.add_photo_alternate_outlined,
                                  color: Colors.white54,
                                  size: 26,
                                ),
                                SizedBox(height: 4),
                                Text(
                                  'Cover',
                                  style: TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11,
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      children: [
                        TextField(
                          controller: _nameController,
                          autofocus: true,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            hintText: 'Room / Playlist Name *',
                            hintStyle: const TextStyle(color: Colors.white38),
                            filled: true,
                            fillColor: const Color(0xFF26262C),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _descController,
                          style: const TextStyle(color: Colors.white),
                          decoration: InputDecoration(
                            hintText: 'Description (optional)',
                            hintStyle: const TextStyle(color: Colors.white38),
                            filled: true,
                            fillColor: const Color(0xFF26262C),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Playback Mode:',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  ChoiceChip(
                    label: const Text('Everyone Controls'),
                    selected: _controlMode == 'everyone',
                    selectedColor: const Color(0xFFEB1C24),
                    labelStyle: TextStyle(
                      color: _controlMode == 'everyone'
                          ? Colors.white
                          : Colors.white70,
                      fontSize: 12,
                    ),
                    onSelected: (_) => setState(() => _controlMode = 'everyone'),
                  ),
                  ChoiceChip(
                    label: const Text('Host Controls'),
                    selected: _controlMode == 'host_only',
                    selectedColor: const Color(0xFFEB1C24),
                    labelStyle: TextStyle(
                      color: _controlMode == 'host_only'
                          ? Colors.white
                          : Colors.white70,
                      fontSize: 12,
                    ),
                    onSelected: (_) =>
                        setState(() => _controlMode = 'host_only'),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEB1C24),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                  child: _isSaving
                      ? const SizedBox(
                          width: 22,
                          height: 22,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : const Text(
                          'Create Room',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// Dedicated self-contained Listen Together Room & Shared Playlist Screen.
/// Uses Aruvi's native MiniPlayer & BottomSheetPlayer for all audio playback —
/// zero duplicate transport controls!
class ListenTogetherRoomScreen extends StatefulWidget {
  static const String recentListenTogetherIdsKey = 'listen_together_room_ids';

  static Future<void> markAsListenTogetherRoom(String playlistId) async {
    if (playlistId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids =
          (prefs.getStringList(recentListenTogetherIdsKey) ?? <String>[])
              .toSet();
      ids.add(playlistId);
      await prefs.setStringList(recentListenTogetherIdsKey, ids.toList());

      final cached = prefs.getString('offline_recent_playlists');
      if (cached != null && cached.isNotEmpty) {
        final decoded = jsonDecode(cached) as List;
        final recentList =
            decoded.map((c) => ArtistCategory.fromJson(c)).toList();
        bool changed = false;
        for (final item in recentList) {
          if (item.categoryId == playlistId &&
              (item.adapterType == 3 || item.adapterType == 4)) {
            item.adapterType = item.adapterType == 3 ? 5 : 6;
            changed = true;
          }
        }
        if (changed) {
          await prefs.setString(
            'offline_recent_playlists',
            jsonEncode(recentList.map((c) => c.toJson()).toList()),
          );
        }
      }
    } catch (_) {}
  }

  static Future<void> unmarkListenTogetherRoom(String playlistId) async {
    if (playlistId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids =
          (prefs.getStringList(recentListenTogetherIdsKey) ?? <String>[])
              .toSet();
      if (ids.remove(playlistId)) {
        await prefs.setStringList(recentListenTogetherIdsKey, ids.toList());
      }

      final cached = prefs.getString('offline_recent_playlists');
      if (cached != null && cached.isNotEmpty) {
        final decoded = jsonDecode(cached) as List;
        final recentList =
            decoded.map((c) => ArtistCategory.fromJson(c)).toList();
        final before = recentList.length;
        recentList.removeWhere((c) => c.categoryId == playlistId);
        if (recentList.length != before) {
          await prefs.setString(
            'offline_recent_playlists',
            jsonEncode(recentList.map((c) => c.toJson()).toList()),
          );
        }
      }
    } catch (_) {}
  }

  static Future<bool> syncListenTogetherPlaylists(
    List<Map<String, dynamic>> playlists,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids =
          (prefs.getStringList(recentListenTogetherIdsKey) ?? <String>[])
              .toSet();
      final ltOwnerById = <String, bool>{};

      for (final p in playlists) {
        final pid = p['id']?.toString() ?? '';
        if (pid.isEmpty) continue;
        final isLt = p['isListenTogetherRoom'] == true ||
            p['hasActiveSession'] == true ||
            ids.contains(pid);
        if (isLt) {
          ids.add(pid);
          ltOwnerById[pid] = p['isOwner'] == true;
        }
      }
      await prefs.setStringList(recentListenTogetherIdsKey, ids.toList());

      final cached = prefs.getString('offline_recent_playlists');
      if (cached != null && cached.isNotEmpty) {
        final decoded = jsonDecode(cached) as List;
        final recentList =
            decoded.map((c) => ArtistCategory.fromJson(c)).toList();
        bool changed = false;
        for (final item in recentList) {
          final pid = item.categoryId ?? '';
          if (pid.isNotEmpty &&
              ids.contains(pid) &&
              (item.adapterType == 3 || item.adapterType == 4)) {
            final isOwner = ltOwnerById[pid] ?? (item.adapterType == 3);
            item.adapterType = isOwner ? 5 : 6;
            changed = true;
          }
        }
        if (changed) {
          await prefs.setString(
            'offline_recent_playlists',
            jsonEncode(recentList.map((c) => c.toJson()).toList()),
          );
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> migrateLegacyRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cached = prefs.getString('offline_recent_playlists');
      if (cached == null || cached.isEmpty) return false;
      final decoded = jsonDecode(cached) as List;
      final recentList =
          decoded.map((c) => ArtistCategory.fromJson(c)).toList();
      final hasLegacyCollab = recentList.any(
        (c) => c.adapterType == 3 || c.adapterType == 4,
      );
      if (!hasLegacyCollab) return false;

      final res = await CollabApiService.getMyPlaylists();
      if (res['status'] == true && res['playlists'] is List) {
        final list = List<Map<String, dynamic>>.from(res['playlists'] as List);
        return await syncListenTogetherPlaylists(list);
      }
    } catch (_) {}
    return false;
  }

  static Future<bool> shouldOpenInListenTogether(
    ArtistCategory category,
  ) async {
    if (category.adapterType == 5 || category.adapterType == 6) {
      return true;
    }
    if (category.adapterType != 3 && category.adapterType != 4) {
      return false;
    }
    final pid = category.categoryId ?? '';
    if (pid.isEmpty) return false;

    final lt = ListenTogetherService();
    if (lt.isInSession && lt.activePlaylistId == pid) {
      await markAsListenTogetherRoom(pid);
      return true;
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = prefs.getStringList(recentListenTogetherIdsKey) ?? <String>[];
      if (ids.contains(pid)) {
        await markAsListenTogetherRoom(pid);
        return true;
      }

      final details = await CollabApiService.getPlaylistDetails(pid);
      if (details['status'] == true) {
        final pl = details['playlist'] is Map
            ? Map<String, dynamic>.from(details['playlist'] as Map)
            : <String, dynamic>{};
        if (pl['isListenTogetherRoom'] == true ||
            details['activeSession'] != null) {
          await markAsListenTogetherRoom(pid);
          return true;
        }
      }
    } catch (_) {}
    return false;
  }

  final String playlistId;
  final String playlistName;
  final bool isOwner;
  final String inviteCode;

  const ListenTogetherRoomScreen({
    super.key,
    required this.playlistId,
    required this.playlistName,
    required this.isOwner,
    required this.inviteCode,
  });

  @override
  State<ListenTogetherRoomScreen> createState() =>
      _ListenTogetherRoomScreenState();
}

class _ListenTogetherRoomScreenState extends State<ListenTogetherRoomScreen> {
  bool _isLoading = true;
  bool _isSessionBusy = false;
  int? _currentUserId;

  String _roomName = '';
  String _description = '';
  String _ownerName = 'Owner';
  String? _coverImageUrl;
  String _inviteCode = '';
  bool _isOwner = false;
  bool _isLocked = false;
  bool _adminOnlyRemove = false;
  String _playbackControlMode = 'everyone';

  List<Map<String, dynamic>> _songs = [];
  List<Map<String, dynamic>> _members = [];
  List<Map<String, dynamic>> _suggestions = [];
  List<Map<String, dynamic>> _activity = [];
  List<Map<String, dynamic>> _comments = [];
  bool _isPostingComment = false;
  Map<String, dynamic>? _roomActiveSession;

  int _activeTab = 0; // 0 = Songs, 1 = Suggestions, 2 = Activity, 3 = Comments
  StreamSubscription<Map<String, dynamic>>? _socketSub;

  bool get _isJoinedLiveHere {
    final lt = ListenTogetherService();
    return lt.isInSession && lt.activePlaylistId == widget.playlistId;
  }

  bool get _canManageRoom {
    final lt = ListenTogetherService();
    return _isOwner || (_isJoinedLiveHere && lt.isHost);
  }

  @override
  void initState() {
    super.initState();
    _roomName = widget.playlistName;
    _inviteCode = widget.inviteCode;
    _isOwner = widget.isOwner;
    _initRoom();
  }

  Future<void> _initRoom() async {
    _currentUserId = await CollabApiService.getCurrentUserId();
    await ListenTogetherService().joinPlaylistRoom(widget.playlistId);
    _socketSub = ListenTogetherService().playlistEvents.listen(_onSocketEvent);
    await _refreshAll(showSpinner: true);
  }

  @override
  void dispose() {
    _socketSub?.cancel();
    ListenTogetherService().leavePlaylistRoom(widget.playlistId);
    super.dispose();
  }

  void _onSocketEvent(Map<String, dynamic> event) {
    if (!mounted) return;
    final type = event['_event']?.toString() ?? '';

    if (type == 'playlist:deleted') {
      final eventPid = event['playlistId']?.toString();
      if (eventPid == null || eventPid == widget.playlistId) {
        ListenTogetherRoomScreen.unmarkListenTogetherRoom(widget.playlistId);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('This room was deleted by the host.')),
        );
        if (Navigator.canPop(context)) {
          Navigator.pop(context);
        }
      }
      return;
    }

    if (type == 'playlist:song_added' && event['song'] is Map) {
      final incoming = CollabApiService.normalizeSongMap(
        Map<String, dynamic>.from(event['song'] as Map),
      );
      final exists = _songs.any(
        (s) => s['entryId']?.toString() == incoming['entryId']?.toString(),
      );
      if (!exists) {
        setState(() => _songs.add(incoming));
      }
      _loadActivity();
      return;
    }

    if (type == 'playlist:song_removed') {
      final targetEntry = event['entryId']?.toString();
      if (targetEntry != null) {
        setState(() {
          _songs.removeWhere((s) => s['entryId']?.toString() == targetEntry);
        });
      }
      _loadActivity();
      return;
    }

    if (type == 'playlist:song_reordered' &&
        event['orderedEntryIds'] is List) {
      final order = (event['orderedEntryIds'] as List)
          .map((e) => e.toString())
          .toList();
      final byId = {
        for (final s in _songs) s['entryId']?.toString() ?? '': s,
      };
      final reordered = <Map<String, dynamic>>[];
      for (final id in order) {
        if (byId.containsKey(id)) reordered.add(byId.remove(id)!);
      }
      reordered.addAll(byId.values);
      setState(() => _songs = reordered);
      return;
    }

    if (type == 'playlist:comment_added' && event['comment'] is Map) {
      final incoming = Map<String, dynamic>.from(event['comment'] as Map);
      final incomingId = incoming['id']?.toString();
      final exists = _comments.any((c) => c['id']?.toString() == incomingId);
      if (!exists) {
        setState(() => _comments.add(incoming));
      }
      return;
    }

    if (type == 'playlist:comment_liked') {
      final cidStr = event['commentId']?.toString();
      if (cidStr != null) {
        final likedIds = event['likedUserIds'] is List
            ? (event['likedUserIds'] as List)
                .map((x) => int.tryParse(x.toString()))
                .whereType<int>()
                .toList()
            : <int>[];
        final count = (event['likeCount'] as num?)?.toInt() ?? likedIds.length;
        setState(() {
          for (final c in _comments) {
            if (c['id']?.toString() == cidStr) {
              c['likeCount'] = count;
              if (_currentUserId != null) {
                c['isLiked'] = likedIds.contains(_currentUserId);
              }
            }
          }
        });
      }
      return;
    }

    if (type == 'playlist:comment_deleted') {
      final deletedId = event['commentId']?.toString();
      final deletedList = event['deletedIds'] is List
          ? (event['deletedIds'] as List).map((e) => e.toString()).toSet()
          : <String>{if (deletedId != null) deletedId};
      if (deletedList.isNotEmpty) {
        setState(() {
          _comments.removeWhere(
            (c) =>
                deletedList.contains(c['id']?.toString()) ||
                deletedList.contains(c['parentId']?.toString()),
          );
        });
      }
      return;
    }

    _refreshAll(showSpinner: false);
  }

  Future<void> _refreshAll({bool showSpinner = false}) async {
    if (showSpinner && mounted) setState(() => _isLoading = true);
    try {
      final results = await Future.wait([
        CollabApiService.getPlaylistDetails(widget.playlistId),
        CollabApiService.getSuggestions(widget.playlistId),
        CollabApiService.getActivity(widget.playlistId),
        CollabApiService.getComments(widget.playlistId),
      ]);
      if (!mounted) return;

      final details = results[0] as Map<String, dynamic>;
      if (details['status'] == true) {
        final pl = details['playlist'] is Map
            ? Map<String, dynamic>.from(details['playlist'] as Map)
            : <String, dynamic>{};
        _roomName = pl['name']?.toString() ?? _roomName;
        _description = pl['description']?.toString() ?? '';
        _ownerName = pl['ownerName']?.toString() ?? _ownerName;
        _coverImageUrl = pl['imageUrl']?.toString();
        _inviteCode = pl['inviteCode']?.toString() ?? _inviteCode;
        _isOwner =
            pl.containsKey('isOwner') ? (pl['isOwner'] == true) : _isOwner;
        _isLocked = pl['isLocked'] == true;
        _adminOnlyRemove = pl['adminOnlyRemove'] == true;
        _playbackControlMode =
            pl['playbackControlMode']?.toString() ?? 'everyone';

        _songs = details['songs'] is List
            ? List<Map<String, dynamic>>.from(details['songs'] as List)
            : [];
        _members = details['members'] is List
            ? List<Map<String, dynamic>>.from(
                (details['members'] as List)
                    .map((m) => Map<String, dynamic>.from(m as Map)),
              )
            : [];
        _roomActiveSession = details['activeSession'] is Map
            ? Map<String, dynamic>.from(details['activeSession'] as Map)
            : null;
      }

      _suggestions = results[1] as List<Map<String, dynamic>>;
      _activity = results[2] as List<Map<String, dynamic>>;
      _comments = results[3] as List<Map<String, dynamic>>;
      _isLoading = false;
      setState(() {});
      if (details['status'] == true) {
        _saveToRecentLocal();
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _loadActivity() async {
    final act = await CollabApiService.getActivity(widget.playlistId);
    if (mounted) setState(() => _activity = act);
  }

  Future<void> _saveToRecentLocal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final ids = (prefs.getStringList(
                ListenTogetherRoomScreen.recentListenTogetherIdsKey,
              ) ??
              <String>[])
          .toSet();
      ids.add(widget.playlistId);
      await prefs.setStringList(
        ListenTogetherRoomScreen.recentListenTogetherIdsKey,
        ids.toList(),
      );

      final category = ArtistCategory(
        categoryId: widget.playlistId,
        categoryName: _roomName,
        categoryImage: _coverImageUrl ??
            (_songs.isNotEmpty ? _songs.first['imageUrl']?.toString() : null),
        songs: _songs.map((s) => AudioModel.fromJson(s)).toList(),
        adapterType: _isOwner ? 5 : 6,
      );
      final cached = prefs.getString('offline_recent_playlists');
      List<ArtistCategory> recentList = [];
      if (cached != null && cached.isNotEmpty) {
        final decoded = jsonDecode(cached) as List;
        recentList = decoded.map((c) => ArtistCategory.fromJson(c)).toList();
      }
      recentList.removeWhere((c) => c.categoryId == widget.playlistId);
      recentList.insert(0, category);
      if (recentList.length > 50) recentList = recentList.sublist(0, 50);
      await prefs.setString(
        'offline_recent_playlists',
        jsonEncode(recentList.map((c) => c.toJson()).toList()),
      );
    } catch (_) {}
  }

  /// Plays directly in Aruvi's existing MiniPlayer & BottomSheetPlayer!
  Future<void> _playTrackAtIndex(int index) async {
    if (index < 0 || index >= _songs.length) return;
    final lt = ListenTogetherService();
    if (_isJoinedLiveHere) {
      final sid = _songs[index]['songId']?.toString();
      await lt.sendPlay(songId: sid, positionMs: 0);
      return;
    }
    final models = _songs.map((s) => AudioModel.fromJson(s)).toList();
    await AudioService().playSongs(
      models,
      initialIndex: index,
      playlistName: _roomName,
      playlistId: widget.playlistId,
    );
  }

  Future<void> _toggleRoomPlayback() async {
    if (_songs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add a song first to start playing!')),
      );
      return;
    }
    final lt = ListenTogetherService();
    if (_isJoinedLiveHere) {
      if (lt.activeSession?['currentSong'] == null) {
        await lt.sendPlay(
          songId: _songs.first['songId']?.toString(),
          positionMs: 0,
        );
      } else {
        await lt.sendTogglePlayPause();
      }
      return;
    }

    final audioService = AudioService();
    if (audioService.currentPlaylistName == _roomName &&
        audioService.currentSong != null) {
      await audioService.togglePlayPause();
    } else {
      await _playTrackAtIndex(0);
    }
  }

  Future<void> _startOrJoinLive() async {
    final lt = ListenTogetherService();
    if (lt.isInSession && lt.activePlaylistId != widget.playlistId) {
      final activeName =
          lt.activeSession?['playlistName']?.toString() ?? 'another live room';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'You are currently in "$activeName". Leave that room first before starting another live room.',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
      return;
    }

    setState(() => _isSessionBusy = true);
    final hasRemoteLive = _roomActiveSession != null &&
        _roomActiveSession!['status'] == 'active';

    final res = hasRemoteLive
        ? await lt.joinSession(playlistId: widget.playlistId)
        : await lt.startSession(
            playlistId: widget.playlistId,
            controlMode: _playbackControlMode,
            initialSongId: _songs.isNotEmpty
                ? _songs.first['songId']?.toString()
                : null,
            autoPlay: false,
          );

    if (!mounted) return;
    setState(() => _isSessionBusy = false);
    if (res['status'] == true) {
      await _refreshAll(showSpinner: false);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ?? 'Unable to start Listen Together',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _openAddSongs({bool forceSuggest = false}) async {
    final suggestOnly = forceSuggest || (_isLocked && !_canManageRoom);
    final added = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => SelectSongsScreen(
          playlistId: widget.playlistId,
          playlistName: _roomName,
          isCollaborative: true,
          isSuggestMode: suggestOnly,
        ),
      ),
    );
    if (added == true) {
      await _refreshAll(showSpinner: false);
    }
  }

  void _openInviteSheet() {
    final lt = ListenTogetherService();
    final sessionSrc = _isJoinedLiveHere ? lt.activeSession : _roomActiveSession;
    final sCode = sessionSrc != null ? sessionSrc['sessionCode']?.toString() : null;
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (_) => CollabInviteSheet(
        playlistId: widget.playlistId,
        playlistName: _roomName,
        inviteCode: _inviteCode,
        sessionCode: sCode,
      ),
    );
  }

  void _openMembersPermissionsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (_) => _ListenTogetherMembersSheet(
        playlistId: widget.playlistId,
        isOwner: _isOwner,
        initialAdminOnlyRemove: _adminOnlyRemove,
        initialIsLocked: _isLocked,
        initialControlMode: _isJoinedLiveHere
            ? ListenTogetherService().controlMode
            : _playbackControlMode,
        onChanged: () => _refreshAll(showSpinner: false),
      ),
    );
  }

  Future<void> _updateCoverPhoto() async {
    if (!_isOwner) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        imageQuality: 82,
      );
      if (picked == null) return;
      final res = await CollabApiService.updateSettings(
        widget.playlistId,
        coverImageFile: File(picked.path),
      );
      if (res['status'] == true && mounted) {
        await _refreshAll(showSpinner: false);
      }
    } catch (_) {}
  }

  Future<void> _removeSongAt(int index) async {
    final removed = _songs[index];
    final entryId = removed['entryId'];
    setState(() => _songs.removeAt(index));
    final res = await CollabApiService.removeSong(widget.playlistId, entryId);
    if (res['status'] != true && mounted) {
      setState(() => _songs.insert(index, removed));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Could not remove song'),
        ),
      );
    }
  }

  Future<void> _onReorderSongs(int oldIndex, int newIndex) async {
    if (_isLocked && !_canManageRoom) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex == newIndex) return;

    setState(() {
      final moved = _songs.removeAt(oldIndex);
      _songs.insert(newIndex, moved);
    });

    final orderedIds = _songs
        .map((s) => int.tryParse(s['entryId'].toString()) ?? 0)
        .where((id) => id > 0)
        .toList();

    final res = await CollabApiService.reorderSongs(
      widget.playlistId,
      orderedIds,
    );
    if (res['status'] != true && mounted) {
      await _refreshAll(showSpinner: false);
    }
  }

  Future<void> _showEditInfoDialog() async {
    final nameCtrl = TextEditingController(text: _roomName);
    final descCtrl = TextEditingController(text: _description);
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E24),
        title: const Text(
          'Edit Room Details',
          style: TextStyle(color: Colors.white),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: nameCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Name',
                labelStyle: TextStyle(color: Colors.white70),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: descCtrl,
              style: const TextStyle(color: Colors.white),
              decoration: const InputDecoration(
                labelText: 'Description',
                labelStyle: TextStyle(color: Colors.white70),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEB1C24),
            ),
            onPressed: () async {
              final res = await CollabApiService.updateSettings(
                widget.playlistId,
                name: nameCtrl.text.trim(),
                description: descCtrl.text.trim(),
              );
              if (ctx.mounted) Navigator.pop(ctx, res['status'] == true);
            },
            child: const Text('Save', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (saved == true) await _refreshAll(showSpinner: false);
  }

  Future<void> _showReportDialog() async {
    final reasonCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E24),
        title: const Text(
          'Report Room',
          style: TextStyle(color: Colors.white),
        ),
        content: TextField(
          controller: reasonCtrl,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Describe the issue...',
            hintStyle: TextStyle(color: Colors.white38),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () async {
              if (reasonCtrl.text.trim().isEmpty) return;
              final res = await CollabApiService.reportPlaylist(
                widget.playlistId,
                reason: reasonCtrl.text.trim(),
              );
              if (ctx.mounted) Navigator.pop(ctx, res['status'] == true);
            },
            child: const Text('Submit', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (ok == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Report submitted for moderation.')),
      );
    }
  }

  Future<void> _confirmLeaveRoom() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E24),
        title: const Text('Leave Room?', style: TextStyle(color: Colors.white)),
        content: const Text(
          'You will leave this shared playlist and any active Listen Together session.',
          style: TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Leave', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (yes != true) return;
    if (_isJoinedLiveHere) {
      await ListenTogetherService().leaveCurrentSession();
    }
    final res = await CollabApiService.leavePlaylist(widget.playlistId);
    if (res['status'] == true && mounted) {
      Navigator.pop(context);
    }
  }

  Future<void> _confirmDeleteRoom() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF1E1E24),
        title: const Text(
          'Delete Room?',
          style: TextStyle(color: Colors.white),
        ),
        content: Text(
          'Are you sure you want to permanently delete "$_roomName" for everyone?',
          style: const TextStyle(color: Colors.white70),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (yes != true) return;

    if (_isJoinedLiveHere) {
      await ListenTogetherService().leaveCurrentSession();
    }
    final audioService = AudioService();
    if (audioService.currentPlaylistName == _roomName ||
        audioService.currentPlaylistName == '🎧 $_roomName') {
      await audioService.player.pause();
    }

    final res = await CollabApiService.deletePlaylist(widget.playlistId);
    await ListenTogetherRoomScreen.unmarkListenTogetherRoom(widget.playlistId);

    if (!mounted) return;
    if (res['status'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Deleted "$_roomName"')),
      );
      Navigator.pop(context);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? 'Failed to delete room'),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([ListenTogetherService(), AudioService()]),
      builder: (context, _) {
        final lt = ListenTogetherService();
        final audioService = AudioService();
        final isLiveHere = _isJoinedLiveHere;
        final sessionSnap = isLiveHere ? lt.activeSession : _roomActiveSession;
        final isAnySessionActive =
            isLiveHere ||
            (_roomActiveSession != null &&
                _roomActiveSession!['status'] == 'active');

        final resolvedCover = (_coverImageUrl != null &&
                _coverImageUrl!.isNotEmpty)
            ? _coverImageUrl
            : (_songs.isNotEmpty ? _songs.first['imageUrl']?.toString() : null);

        final sessionCode = sessionSnap?['sessionCode']?.toString() ?? '';
        final listeningCount = sessionSnap?['listeningCount'] ?? 1;
        final effectiveMode = isLiveHere ? lt.controlMode : _playbackControlMode;

        final isPlayingRoom = isLiveHere
            ? (lt.activeSession?['playbackStatus'] == 'playing')
            : (audioService.currentPlaylistName == _roomName &&
                audioService.isPlaying);

        return Scaffold(
          backgroundColor: const Color(0xFF121212),
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            titleSpacing: 0,
            iconTheme: const IconThemeData(color: Colors.white),
            title: isAnySessionActive
                ? GestureDetector(
                    onTap: sessionCode.isNotEmpty
                        ? () {
                            Clipboard.setData(ClipboardData(text: sessionCode));
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Copied live code: $sessionCode'),
                                duration: const Duration(seconds: 2),
                              ),
                            );
                          }
                        : null,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1DB954).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: const Color(0xFF1DB954).withValues(alpha: 0.7),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: Color(0xFF1DB954),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              sessionCode.isNotEmpty
                                  ? 'LIVE • $sessionCode • $listeningCount'
                                  : 'LIVE • $listeningCount listening',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : null,
            actions: [
              IconButton(
                tooltip: 'Invite Friends',
                icon: const Icon(Icons.person_add_alt_1),
                onPressed: _openInviteSheet,
              ),
              IconButton(
                tooltip: 'Members & Permissions',
                icon: const Icon(Icons.tune),
                onPressed: _openMembersPermissionsSheet,
              ),
              PopupMenuButton<String>(
                color: const Color(0xFF222228),
                icon: const Icon(Icons.more_vert, color: Colors.white),
                onSelected: (v) {
                  if (v == 'edit') _showEditInfoDialog();
                  if (v == 'report') _showReportDialog();
                  if (v == 'leave') _confirmLeaveRoom();
                  if (v == 'delete') _confirmDeleteRoom();
                },
                itemBuilder: (_) => [
                  if (_isOwner)
                    const PopupMenuItem(
                      value: 'edit',
                      child: Text(
                        'Edit Name & Description',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'report',
                    child: Text(
                      'Report Abuse',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'leave',
                    child: Text(
                      'Leave Room',
                      style: TextStyle(color: Colors.redAccent),
                    ),
                  ),
                  if (_isOwner)
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(
                            Icons.delete_outline,
                            color: Colors.redAccent,
                            size: 19,
                          ),
                          SizedBox(width: 8),
                          Text(
                            'Delete Room',
                            style: TextStyle(
                              color: Colors.redAccent,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ],
          ),
          body: Stack(
            children: [
              // Native Aruvi top gradient header
              Container(
                height: 290,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      (isLiveHere
                              ? const Color(0xFF1DB954)
                              : const Color(0xFFEB1C24))
                          .withValues(alpha: 0.65),
                      const Color(0xFF121212),
                    ],
                  ),
                ),
              ),
              SafeArea(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Transient session status notification banner (never overlaps MiniPlayer!)
                    if (lt.sessionBannerMessage != null)
                      Container(
                        width: double.infinity,
                        margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF232825),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color:
                                const Color(0xFF1DB954).withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          lt.sessionBannerMessage!,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),

                    // Room / Playlist Header (Cover + Title + Owner + Members)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          GestureDetector(
                            onTap: _isOwner ? _updateCoverPhoto : null,
                            child: Stack(
                              children: [
                                Container(
                                  width: 108,
                                  height: 108,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF28282E),
                                    borderRadius: BorderRadius.circular(14),
                                    boxShadow: [
                                      BoxShadow(
                                        color:
                                            Colors.black.withValues(alpha: 0.45),
                                        blurRadius: 14,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: resolvedCover != null &&
                                          resolvedCover.isNotEmpty
                                      ? ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          child: Image.network(
                                            resolvedCover,
                                            fit: BoxFit.cover,
                                            errorBuilder: (_, __, ___) =>
                                                const Icon(
                                              Icons.wifi_tethering,
                                              color: Colors.white54,
                                              size: 44,
                                            ),
                                          ),
                                        )
                                      : const Icon(
                                          Icons.wifi_tethering,
                                          color: Colors.white54,
                                          size: 44,
                                        ),
                                ),
                                if (_isOwner)
                                  Positioned(
                                    right: 6,
                                    bottom: 6,
                                    child: Container(
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        color:
                                            Colors.black.withValues(alpha: 0.7),
                                        shape: BoxShape.circle,
                                      ),
                                      child: const Icon(
                                        Icons.camera_alt,
                                        color: Colors.white,
                                        size: 13,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _roomName,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 21,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (_description.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    _description,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 6),
                                Text(
                                  'By $_ownerName • ${_members.length} members • ${_songs.length} songs',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    if (_members.isNotEmpty)
                                      GestureDetector(
                                        onTap: _openMembersPermissionsSheet,
                                        child: _buildMemberAvatarStack(),
                                      ),
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: _openMembersPermissionsSheet,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.white12,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          effectiveMode == 'host_only'
                                              ? 'Host Controls'
                                              : 'Everyone Controls',
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Action Row (Plays in Aruvi's native MiniPlayer & BottomSheetPlayer!)
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(
                        children: [
                          ElevatedButton.icon(
                            onPressed: _songs.isEmpty ||
                                    (isLiveHere && !lt.canControlPlayback)
                                ? null
                                : _toggleRoomPlayback,
                            icon: Icon(
                              isPlayingRoom ? Icons.pause : Icons.play_arrow,
                              color: Colors.white,
                              size: 20,
                            ),
                            label: Text(
                              isPlayingRoom ? 'Pause' : 'Play',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFFEB1C24),
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(22),
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          if (!isLiveHere)
                            ElevatedButton.icon(
                              onPressed:
                                  _isSessionBusy ? null : _startOrJoinLive,
                              icon: const Icon(
                                Icons.wifi_tethering,
                                color: Colors.white,
                                size: 18,
                              ),
                              label: Text(
                                (_roomActiveSession != null &&
                                        _roomActiveSession!['status'] ==
                                            'active')
                                    ? 'Join Live'
                                    : 'Listen Together',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1DB954),
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 10,
                                ),
                              ),
                            )
                          else
                            OutlinedButton.icon(
                              onPressed: () async {
                                await lt.leaveCurrentSession();
                                await _refreshAll(showSpinner: false);
                              },
                              icon: const Icon(
                                Icons.logout,
                                color: Colors.redAccent,
                                size: 17,
                              ),
                              label: const Text(
                                'Leave Live',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: const BorderSide(color: Colors.white24),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                            ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: () => _openAddSongs(),
                            icon: const Icon(
                              Icons.add,
                              color: Colors.white,
                              size: 18,
                            ),
                            label: Text(
                              (_isLocked && !_canManageRoom)
                                  ? 'Suggest Song'
                                  : 'Add Song',
                              style: const TextStyle(color: Colors.white),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Colors.white30),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(22),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: _openInviteSheet,
                            icon: const Icon(
                              Icons.person_add_alt_1,
                              color: Colors.white,
                              size: 17,
                            ),
                            label: const Text(
                              'Invite',
                              style: TextStyle(color: Colors.white),
                            ),
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: Colors.white30),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(22),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 12),

                    // Clean Segmented Tabs: Songs | Suggestions | Activity | Comments
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: Row(
                        children: [
                          _buildTabChip(0, 'Songs (${_songs.length})'),
                          const SizedBox(width: 8),
                          _buildTabChip(
                            1,
                            'Suggestions (${_suggestions.length})',
                          ),
                          const SizedBox(width: 8),
                          _buildTabChip(2, 'Activity'),
                          const SizedBox(width: 8),
                          _buildTabChip(3, 'Comments (${_comments.length})'),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),

                    // Body List
                    Expanded(
                      child: Material(
                        type: MaterialType.transparency,
                        child: _isLoading
                            ? const Center(
                                child: CircularProgressIndicator(
                                  color: Color(0xFFEB1C24),
                                ),
                              )
                            : _activeTab == 0
                                ? _buildSongsTab(audioService, isLiveHere, lt)
                                : _activeTab == 1
                                    ? _buildSuggestionsTab()
                                    : _activeTab == 2
                                        ? _buildActivityTab()
                                        : _buildCommentsTab(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildMemberAvatarStack() {
    final visible = _members.length > 4 ? 4 : _members.length;
    return SizedBox(
      height: 32,
      width: 32.0 + (visible > 1 ? (visible - 1) * 18.0 : 0),
      child: Stack(
        children: List.generate(visible, (idx) {
          final isOverflow = idx == 3 && _members.length > 4;
          final m = _members[idx];
          final uName = m['userName']?.toString() ?? 'U';
          final label = isOverflow
              ? '+${_members.length - 3}'
              : (uName.isNotEmpty ? uName[0].toUpperCase() : 'U');
          final online = m['isListening'] == true || m['isOnline'] == true;
          final isHost = m['isHost'] == true;

          return Positioned(
            left: idx * 18.0,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isOverflow
                        ? Colors.grey[700]
                        : (m['isOwner'] == true
                            ? const Color(0xFFEB1C24)
                            : const Color(0xFF32323A)),
                    border: Border.all(
                      color: online
                          ? const Color(0xFF1DB954)
                          : const Color(0xFF121212),
                      width: 2,
                    ),
                  ),
                  child: Center(
                    child: Text(
                      label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                if (isHost && !isOverflow)
                  const Positioned(
                    right: -2,
                    top: -3,
                    child: Icon(
                      Icons.star_rounded,
                      color: Colors.amber,
                      size: 13,
                    ),
                  ),
              ],
            ),
          );
        }).reversed.toList(),
      ),
    );
  }

  Widget _buildTabChip(int tabIndex, String title) {
    final selected = _activeTab == tabIndex;
    return GestureDetector(
      onTap: () => setState(() => _activeTab = tabIndex),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFEB1C24) : const Color(0xFF222228),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          title,
          style: TextStyle(
            color: selected ? Colors.white : Colors.white70,
            fontSize: 12,
            fontWeight: selected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }

  Widget _buildSongsTab(
    AudioService audioService,
    bool isLiveHere,
    ListenTogetherService lt,
  ) {
    if (_songs.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.queue_music, size: 58, color: Colors.white24),
            const SizedBox(height: 12),
            const Text(
              'No songs in this room yet',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 16,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              'Add songs and press Play to listen together in Aruvi\'s player',
              style: TextStyle(color: Colors.white38, fontSize: 12),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: () => _openAddSongs(),
              icon: const Icon(Icons.add, color: Colors.white),
              label: const Text(
                'Add Songs',
                style: TextStyle(color: Colors.white),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEB1C24),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final canReorder = !_isLocked || _canManageRoom;

    return RefreshIndicator(
      color: const Color(0xFFEB1C24),
      backgroundColor: const Color(0xFF222228),
      onRefresh: () => _refreshAll(showSpinner: false),
      child: ReorderableListView.builder(
        buildDefaultDragHandles: false,
        padding: const EdgeInsets.only(bottom: 145),
        itemCount: _songs.length,
        onReorder: _onReorderSongs,
        proxyDecorator: (child, _, __) => Material(
          color: const Color(0xFF222228),
          elevation: 6,
          child: child,
        ),
        itemBuilder: (context, index) {
          final song = _songs[index];
          final entryKey = song['entryId']?.toString() ?? 'idx_$index';
          final songIdStr = song['songId']?.toString() ?? '';
          final isCurrentTrack =
              audioService.currentSong?.songId?.toString() == songIdStr;
          final addedBy =
              song['addedByUserName']?.toString() ?? 'Member';
          final isRecent = song['isRecentlyAdded'] == true;
          final canDelete = _isOwner ||
              (!_adminOnlyRemove &&
                  _currentUserId != null &&
                  song['addedById'] == _currentUserId);

          return Dismissible(
            key: ValueKey('lt_song_$entryKey'),
            direction: canDelete
                ? DismissDirection.horizontal
                : DismissDirection.startToEnd,
            background: Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.only(left: 20),
              color: const Color(0xFF1DB954),
              child: const Icon(
                Icons.playlist_add,
                color: Colors.white,
                size: 28,
              ),
            ),
            secondaryBackground: canDelete
                ? Container(
                    alignment: Alignment.centerRight,
                    padding: const EdgeInsets.only(right: 20),
                    color: Colors.red,
                    child: const Icon(Icons.delete, color: Colors.white),
                  )
                : null,
            confirmDismiss: (dir) async {
              if (dir == DismissDirection.startToEnd) {
                AudioService().addToQueue(AudioModel.fromJson(song));
                MainActivity.triggerQueueAddedBanner();
                return false;
              }
              return canDelete;
            },
            onDismissed: (dir) {
              if (dir == DismissDirection.endToStart && canDelete) {
                _removeSongAt(index);
              }
            },
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 18,
                vertical: 3,
              ),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(6),
                child: song['imageUrl'] != null &&
                        song['imageUrl'].toString().isNotEmpty
                    ? Image.network(
                        song['imageUrl'].toString(),
                        width: 48,
                        height: 48,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Container(
                          width: 48,
                          height: 48,
                          color: const Color(0xFF28282E),
                          child: const Icon(
                            Icons.music_note,
                            color: Colors.white54,
                          ),
                        ),
                      )
                    : Container(
                        width: 48,
                        height: 48,
                        color: const Color(0xFF28282E),
                        child: const Icon(
                          Icons.music_note,
                          color: Colors.white54,
                        ),
                      ),
              ),
              title: Text(
                song['audioName']?.toString() ?? 'Unknown Song',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isCurrentTrack
                      ? const Color(0xFFEB1C24)
                      : Colors.white,
                  fontWeight: FontWeight.w600,
                  fontSize: 15,
                ),
              ),
              subtitle: Row(
                children: [
                  CircleAvatar(
                    radius: 8,
                    backgroundColor: const Color(0xFFEB1C24),
                    child: Text(
                      addedBy.isNotEmpty ? addedBy[0].toUpperCase() : 'U',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 9,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'Added by $addedBy',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12,
                      ),
                    ),
                  ),
                  if (isRecent) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1DB954).withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: const Text(
                        'NEW',
                        style: TextStyle(
                          color: Color(0xFF1DB954),
                          fontSize: 9,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isCurrentTrack)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Icon(
                        audioService.isPlaying
                            ? Icons.graphic_eq
                            : Icons.pause_circle_outline,
                        color: const Color(0xFFEB1C24),
                        size: 20,
                      ),
                    ),
                  if (canDelete)
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(
                        Icons.remove_circle_outline,
                        color: Colors.white38,
                        size: 19,
                      ),
                      onPressed: () => _removeSongAt(index),
                    ),
                  if (canReorder)
                    ReorderableDragStartListener(
                      index: index,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: Icon(
                          Icons.drag_handle,
                          color: Colors.white38,
                          size: 20,
                        ),
                      ),
                    ),
                ],
              ),
              onTap: () => _playTrackAtIndex(index),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSuggestionsTab() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 145),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: () => _openAddSongs(forceSuggest: true),
            icon: const Icon(Icons.lightbulb_outline, color: Colors.amber, size: 17),
            label: const Text(
              'Suggest a Song for Voting / Host Approval',
              style: TextStyle(color: Colors.white, fontSize: 12),
            ),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: Colors.white24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        if (_suggestions.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 40),
            child: Center(
              child: Text(
                'No pending song suggestions.',
                style: TextStyle(color: Colors.white54),
              ),
            ),
          )
        else
          ..._suggestions.map((sug) {
            final sugId = sug['id'] is int
                ? sug['id'] as int
                : int.tryParse(sug['id'].toString()) ?? 0;
            final score = sug['voteScore'] ?? 0;
            final suggestedBy =
                sug['suggestedByUserName']?.toString() ?? 'Member';

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFF1D1D24),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: sug['imageUrl'] != null &&
                                sug['imageUrl'].toString().isNotEmpty
                            ? Image.network(
                                sug['imageUrl'].toString(),
                                width: 44,
                                height: 44,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  width: 44,
                                  height: 44,
                                  color: Colors.grey[850],
                                  child: const Icon(
                                    Icons.music_note,
                                    color: Colors.white54,
                                  ),
                                ),
                              )
                            : Container(
                                width: 44,
                                height: 44,
                                color: Colors.grey[850],
                                child: const Icon(
                                  Icons.music_note,
                                  color: Colors.white54,
                                ),
                              ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              sug['audioName']?.toString() ?? 'Song',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Suggested by $suggestedBy',
                              style: const TextStyle(
                                color: Colors.white54,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.thumb_up_alt_outlined,
                          color: Colors.white70,
                          size: 18,
                        ),
                        onPressed: () async {
                          await CollabApiService.voteSuggestion(
                            widget.playlistId,
                            sugId,
                            'up',
                          );
                          await _refreshAll(showSpinner: false);
                        },
                      ),
                      Text(
                        '$score',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.thumb_down_alt_outlined,
                          color: Colors.white54,
                          size: 18,
                        ),
                        onPressed: () async {
                          await CollabApiService.voteSuggestion(
                            widget.playlistId,
                            sugId,
                            'down',
                          );
                          await _refreshAll(showSpinner: false);
                        },
                      ),
                    ],
                  ),
                  if (_canManageRoom) ...[
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () async {
                            await CollabApiService.moderateSuggestion(
                              widget.playlistId,
                              sugId,
                              'reject',
                            );
                            await _refreshAll(showSpinner: false);
                          },
                          child: const Text(
                            'Reject',
                            style: TextStyle(color: Colors.redAccent),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton.icon(
                          onPressed: () async {
                            await CollabApiService.moderateSuggestion(
                              widget.playlistId,
                              sugId,
                              'approve',
                            );
                            await _refreshAll(showSpinner: false);
                          },
                          icon: const Icon(
                            Icons.check,
                            color: Colors.white,
                            size: 16,
                          ),
                          label: const Text(
                            'Approve & Add',
                            style: TextStyle(color: Colors.white, fontSize: 12),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF1DB954),
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildActivityTab() {
    if (_activity.isEmpty) {
      return const Center(
        child: Text(
          'No activity yet.',
          style: TextStyle(color: Colors.white54),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 145),
      itemCount: _activity.length,
      itemBuilder: (_, idx) {
        final item = _activity[idx];
        final summary = item['summary']?.toString() ??
            item['eventType']?.toString() ??
            'Activity';
        return ListTile(
          contentPadding: EdgeInsets.zero,
          dense: true,
          leading: const CircleAvatar(
            radius: 14,
            backgroundColor: Color(0xFF26262E),
            child: Icon(Icons.bolt, color: Color(0xFFEB1C24), size: 15),
          ),
          title: Text(
            summary,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
          subtitle: item['createdAt'] != null
              ? Text(
                  _formatRelativeTime(item['createdAt']?.toString()),
                  style: const TextStyle(color: Colors.white38, fontSize: 11),
                )
              : null,
        );
      },
    );
  }

  String _formatRelativeTime(String? rawIso) {
    if (rawIso == null || rawIso.isEmpty) return '';
    final dt = DateTime.tryParse(rawIso)?.toLocal();
    if (dt == null) return '';
    final diff = DateTime.now().difference(dt);
    if (diff.inSeconds < 60) return 'now';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    if (diff.inDays < 7) return '${diff.inDays}d';
    return '${(diff.inDays / 7).floor()}w';
  }

  Future<void> _submitCommentText(
    String raw, {
    int? parentId,
    String? replyToUserName,
  }) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || _isPostingComment) return;
    setState(() => _isPostingComment = true);
    final res = await CollabApiService.addComment(
      widget.playlistId,
      trimmed,
      parentId: parentId,
      replyToUserName: replyToUserName,
    );
    if (!mounted) return;
    setState(() => _isPostingComment = false);
    if (res['status'] == true && res['comment'] is Map) {
      final added = Map<String, dynamic>.from(res['comment'] as Map);
      final addedId = added['id']?.toString();
      if (!_comments.any((c) => c['id']?.toString() == addedId)) {
        setState(() => _comments.add(added));
      }
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ?? 'Failed to post comment',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Future<void> _openCommentComposerSheet({
    int? parentId,
    String? replyToUserName,
  }) async {
    final initialText =
        replyToUserName != null && replyToUserName.isNotEmpty
            ? '@$replyToUserName '
            : '';
    final ctrl = TextEditingController(text: initialText);
    ctrl.selection = TextSelection.fromPosition(
      TextPosition(offset: ctrl.text.length),
    );

    final submitted = await showModalBottomSheet<String>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
        return Material(
          color: const Color(0xFF1A1A1E),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          child: Padding(
            padding: EdgeInsets.fromLTRB(16, 12, 16, 14 + bottomInset),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (replyToUserName != null && replyToUserName.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        children: [
                          Text(
                            'Replying to @$replyToUserName',
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: ctrl,
                          autofocus: true,
                          maxLength: 500,
                          minLines: 1,
                          maxLines: 3,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                          ),
                          decoration: InputDecoration(
                            counterText: '',
                            hintText: replyToUserName != null
                                ? 'Add a reply...'
                                : 'Add a comment...',
                            hintStyle: const TextStyle(color: Colors.white38),
                            filled: true,
                            fillColor: const Color(0xFF26262C),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(22),
                              borderSide: BorderSide.none,
                            ),
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 11,
                            ),
                          ),
                          onSubmitted: (val) {
                            if (val.trim().isNotEmpty) {
                              Navigator.pop(ctx, val.trim());
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 10),
                      GestureDetector(
                        onTap: () {
                          if (ctrl.text.trim().isNotEmpty) {
                            Navigator.pop(ctx, ctrl.text.trim());
                          }
                        },
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: const BoxDecoration(
                            color: Color(0xFF3897F0),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_upward_rounded,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (submitted != null && submitted.isNotEmpty) {
      await _submitCommentText(
        submitted,
        parentId: parentId,
        replyToUserName: replyToUserName,
      );
    }
  }

  Future<void> _toggleLikeComment(Map<String, dynamic> comment) async {
    final cid = comment['id'] is int
        ? comment['id'] as int
        : int.tryParse(comment['id']?.toString() ?? '') ?? 0;
    if (cid <= 0) return;

    final prevLiked = comment['isLiked'] == true;
    final prevCount = (comment['likeCount'] as num?)?.toInt() ?? 0;
    setState(() {
      comment['isLiked'] = !prevLiked;
      comment['likeCount'] = !prevLiked
          ? prevCount + 1
          : (prevCount > 0 ? prevCount - 1 : 0);
    });

    final res = await CollabApiService.toggleCommentLike(
      widget.playlistId,
      cid,
    );
    if (!mounted) return;
    if (res['status'] == true) {
      setState(() {
        comment['isLiked'] = res['isLiked'] == true;
        comment['likeCount'] = (res['likeCount'] as num?)?.toInt() ?? 0;
      });
    } else {
      setState(() {
        comment['isLiked'] = prevLiked;
        comment['likeCount'] = prevCount;
      });
    }
  }

  Future<void> _deleteCommentItem(int commentId) async {
    final res = await CollabApiService.deleteComment(
      widget.playlistId,
      commentId,
    );
    if (!mounted) return;
    if (res['status'] == true) {
      setState(() {
        _comments.removeWhere(
          (c) =>
              c['id']?.toString() == '$commentId' ||
              c['parentId']?.toString() == '$commentId',
        );
      });
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ?? 'Could not delete comment',
          ),
          backgroundColor: Colors.redAccent,
        ),
      );
    }
  }

  Widget _buildMentionRichText(String text, {double fontSize = 14}) {
    final spans = <TextSpan>[];
    final mentionRegex = RegExp(r'(@[A-Za-z0-9_.\-]+)');
    int lastEnd = 0;

    for (final match in mentionRegex.allMatches(text)) {
      if (match.start > lastEnd) {
        spans.add(
          TextSpan(
            text: text.substring(lastEnd, match.start),
            style: TextStyle(
              color: Colors.white,
              fontSize: fontSize,
              height: 1.35,
            ),
          ),
        );
      }
      spans.add(
        TextSpan(
          text: match.group(0),
          style: TextStyle(
            color: const Color(0xFF4A99FF),
            fontSize: fontSize,
            fontWeight: FontWeight.w500,
            height: 1.35,
          ),
        ),
      );
      lastEnd = match.end;
    }

    if (lastEnd < text.length) {
      spans.add(
        TextSpan(
          text: text.substring(lastEnd),
          style: TextStyle(
            color: Colors.white,
            fontSize: fontSize,
            height: 1.35,
          ),
        ),
      );
    }

    return RichText(
      text: TextSpan(children: spans),
    );
  }

  Color _avatarColorForUser(String name) {
    const palette = [
      Color(0xFF4F46E5),
      Color(0xFFE11D48),
      Color(0xFF0D9488),
      Color(0xFFD97706),
      Color(0xFF7C3AED),
      Color(0xFF2563EB),
    ];
    if (name.isEmpty) return palette[0];
    final hash = name.codeUnits.fold<int>(0, (acc, v) => acc + v);
    return palette[hash % palette.length];
  }

  Widget _buildSingleCommentRow(
    Map<String, dynamic> c, {
    required bool isReply,
    required int rootParentId,
  }) {
    final cid = c['id'] is int
        ? c['id'] as int
        : int.tryParse(c['id']?.toString() ?? '') ?? 0;
    final author = c['userName']?.toString() ?? 'Member';
    final text = c['text']?.toString() ?? '';
    final isMine = _currentUserId != null && c['userId'] == _currentUserId;
    final canDelete = isMine || _isOwner;
    final isLiked = c['isLiked'] == true;
    final likeCount = (c['likeCount'] as num?)?.toInt() ?? 0;
    final avatarRadius = isReply ? 14.0 : 18.0;

    return Padding(
      padding: EdgeInsets.only(
        left: isReply ? 44 : 0,
        top: isReply ? 14 : 0,
        bottom: isReply ? 0 : 18,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: avatarRadius,
            backgroundColor: _avatarColorForUser(author),
            child: Text(
              author.isNotEmpty ? author[0].toUpperCase() : 'U',
              style: TextStyle(
                color: Colors.white,
                fontSize: isReply ? 11.5 : 13.5,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          SizedBox(width: isReply ? 10 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        author,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: isReply ? 13 : 13.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      _formatRelativeTime(c['createdAt']?.toString()),
                      style: TextStyle(
                        color: Colors.white38,
                        fontSize: isReply ? 12 : 12.5,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                _buildMentionRichText(
                  text,
                  fontSize: isReply ? 13.5 : 14,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (!isReply || !isMine) ...[
                      GestureDetector(
                        onTap: () => _openCommentComposerSheet(
                          parentId: rootParentId,
                          replyToUserName: author,
                        ),
                        child: const Text(
                          'Reply',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (canDelete && cid > 0) const SizedBox(width: 18),
                    ],
                    if (canDelete && cid > 0)
                      GestureDetector(
                        onTap: () => _deleteCommentItem(cid),
                        child: const Text(
                          'Delete',
                          style: TextStyle(
                            color: Color(0xFFEB1C24),
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: () => _toggleLikeComment(c),
            behavior: HitTestBehavior.opaque,
            child: Padding(
              padding: const EdgeInsets.only(top: 2, left: 4),
              child: Column(
                children: [
                  Icon(
                    isLiked ? Icons.favorite : Icons.favorite_border,
                    color:
                        isLiked ? const Color(0xFFEB1C24) : Colors.white54,
                    size: isReply ? 17 : 18,
                  ),
                  if (likeCount > 0) ...[
                    const SizedBox(height: 2),
                    Text(
                      '$likeCount',
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCommentsTab() {
    // Group into top-level comments (newest first) + chronological child replies under each parent
    final parentComments = _comments
        .where((c) => c['parentId'] == null)
        .toList()
        .reversed
        .toList();
    final repliesByParent = <int, List<Map<String, dynamic>>>{};
    for (final c in _comments) {
      final pidRaw = c['parentId'];
      if (pidRaw != null) {
        final pid = pidRaw is int
            ? pidRaw
            : int.tryParse(pidRaw.toString()) ?? 0;
        if (pid > 0) {
          repliesByParent.putIfAbsent(pid, () => []).add(c);
        }
      }
    }

    return RefreshIndicator(
      color: const Color(0xFFEB1C24),
      backgroundColor: const Color(0xFF222228),
      onRefresh: () => _refreshAll(showSpinner: false),
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 6, 18, 145),
        children: [
          // Clean minimal "Add a comment..." bar
          GestureDetector(
            onTap: _isPostingComment
                ? null
                : () => _openCommentComposerSheet(),
            child: Container(
              margin: const EdgeInsets.only(bottom: 18),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: const Color(0xFF1F1F25),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: Colors.white12),
              ),
              child: const Row(
                children: [
                  Expanded(
                    child: Text(
                      'Add a comment...',
                      style: TextStyle(color: Colors.white54, fontSize: 13.5),
                    ),
                  ),
                  Text(
                    'Post',
                    style: TextStyle(
                      color: Color(0xFF4A99FF),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),

          if (parentComments.isEmpty)
            const Padding(
              padding: EdgeInsets.only(top: 40),
              child: Center(
                child: Text(
                  'No comments yet',
                  style: TextStyle(color: Colors.white54, fontSize: 14),
                ),
              ),
            )
          else
            ...parentComments.map((parent) {
              final pid = parent['id'] is int
                  ? parent['id'] as int
                  : int.tryParse(parent['id']?.toString() ?? '') ?? 0;
              final replies = repliesByParent[pid] ?? const [];
              return Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSingleCommentRow(
                      parent,
                      isReply: false,
                      rootParentId: pid,
                    ),
                    if (replies.isNotEmpty)
                      Transform.translate(
                        offset: const Offset(0, -10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: replies
                              .map(
                                (reply) => _buildSingleCommentRow(
                                  reply,
                                  isReply: true,
                                  rootParentId: pid,
                                ),
                              )
                              .toList(),
                        ),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }
}

/// Self-contained Members & Playback Permissions Bottom Sheet for Listen Together
class _ListenTogetherMembersSheet extends StatefulWidget {
  final String playlistId;
  final bool isOwner;
  final bool initialAdminOnlyRemove;
  final bool initialIsLocked;
  final String initialControlMode;
  final VoidCallback onChanged;

  const _ListenTogetherMembersSheet({
    required this.playlistId,
    required this.isOwner,
    required this.initialAdminOnlyRemove,
    required this.initialIsLocked,
    required this.initialControlMode,
    required this.onChanged,
  });

  @override
  State<_ListenTogetherMembersSheet> createState() =>
      _ListenTogetherMembersSheetState();
}

class _ListenTogetherMembersSheetState
    extends State<_ListenTogetherMembersSheet> {
  bool _isLoading = true;
  List<Map<String, dynamic>> _members = [];
  late bool _adminOnlyRemove;
  late bool _isLocked;
  late String _controlMode;

  bool get _canControlSettings {
    final lt = ListenTogetherService();
    final isSessionHostHere =
        lt.isInSession && lt.activePlaylistId == widget.playlistId && lt.isHost;
    return widget.isOwner || isSessionHostHere;
  }

  @override
  void initState() {
    super.initState();
    _adminOnlyRemove = widget.initialAdminOnlyRemove;
    _isLocked = widget.initialIsLocked;
    _controlMode = widget.initialControlMode;
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    final res = await CollabApiService.getMembers(widget.playlistId);
    if (!mounted) return;
    if (res['status'] == true) {
      setState(() {
        _members = res['members'] is List
            ? List<Map<String, dynamic>>.from(
                (res['members'] as List)
                    .map((e) => Map<String, dynamic>.from(e as Map)),
              )
            : [];
        _adminOnlyRemove = res['adminOnlyRemove'] == true;
        _isLocked = res['isLocked'] == true;
        _controlMode = res['playbackControlMode']?.toString() ?? _controlMode;
        _isLoading = false;
      });
    } else {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _changeMode(String mode) async {
    setState(() => _controlMode = mode);
    await CollabApiService.updateSettings(
      widget.playlistId,
      playbackControlMode: mode,
    );
    final lt = ListenTogetherService();
    if (lt.isInSession && lt.activePlaylistId == widget.playlistId) {
      await lt.switchControlMode(mode);
    }
    widget.onChanged();
  }

  Future<void> _toggleLock(bool v) async {
    setState(() => _isLocked = v);
    await CollabApiService.updateSettings(widget.playlistId, isLocked: v);
    widget.onChanged();
  }

  Future<void> _toggleAdminRemove(bool v) async {
    setState(() => _adminOnlyRemove = v);
    await CollabApiService.updateSettings(
      widget.playlistId,
      adminOnlyRemove: v,
    );
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final lt = ListenTogetherService();
    final isLiveHere =
        lt.isInSession && lt.activePlaylistId == widget.playlistId;

    return Material(
      color: const Color(0xFF1A1A1E),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.82,
        ),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
        child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const Text(
              'Members & Playback Permissions',
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (_canControlSettings) ...[
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Text(
                    'Mode:',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                  ChoiceChip(
                    label: const Text('Everyone Controls'),
                    selected: _controlMode == 'everyone',
                    selectedColor: const Color(0xFFEB1C24),
                    labelStyle: TextStyle(
                      color: _controlMode == 'everyone'
                          ? Colors.white
                          : Colors.white70,
                      fontSize: 12,
                    ),
                    onSelected: (_) => _changeMode('everyone'),
                  ),
                  ChoiceChip(
                    label: const Text('Host Controls'),
                    selected: _controlMode == 'host_only',
                    selectedColor: const Color(0xFFEB1C24),
                    labelStyle: TextStyle(
                      color: _controlMode == 'host_only'
                          ? Colors.white
                          : Colors.white70,
                      fontSize: 12,
                    ),
                    onSelected: (_) => _changeMode('host_only'),
                  ),
                ],
              ),
            ],
            if (widget.isOwner) ...[
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Lock Playlist (Suggestions Only)',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
                subtitle: const Text(
                  'Members submit songs to Suggestions for host approval',
                  style: TextStyle(color: Colors.white54, fontSize: 12),
                ),
                value: _isLocked,
                activeThumbColor: const Color(0xFFEB1C24),
                onChanged: _toggleLock,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text(
                  'Only Owner Can Remove Songs',
                  style: TextStyle(color: Colors.white, fontSize: 14),
                ),
                value: _adminOnlyRemove,
                activeThumbColor: const Color(0xFFEB1C24),
                onChanged: _toggleAdminRemove,
              ),
            ],
            const Divider(color: Colors.white12),
            Text(
              'Members (${_members.length})',
              style: const TextStyle(
                color: Colors.white70,
                fontWeight: FontWeight.bold,
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: _isLoading
                  ? const Center(
                      child: Padding(
                        padding: EdgeInsets.all(24),
                        child: CircularProgressIndicator(
                          color: Color(0xFFEB1C24),
                        ),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      itemCount: _members.length,
                      itemBuilder: (_, idx) {
                        final m = _members[idx];
                        final uid = m['id'] is int
                            ? m['id'] as int
                            : int.tryParse(m['id'].toString()) ?? 0;
                        final uName = m['userName']?.toString() ?? 'Member';
                        final isMemberOwner = m['isOwner'] == true;
                        final isMemberHost = m['isHost'] == true;
                        final isListening = m['isListening'] == true;
                        final isOnline = m['isOnline'] == true || isListening;

                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            backgroundColor: isMemberOwner
                                ? const Color(0xFFEB1C24)
                                : const Color(0xFF2E2E36),
                            child: Text(
                              uName.isNotEmpty ? uName[0].toUpperCase() : 'U',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          title: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  uName,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                              if (isMemberHost) ...[
                                const SizedBox(width: 6),
                                const Icon(
                                  Icons.star_rounded,
                                  color: Colors.amber,
                                  size: 16,
                                ),
                              ],
                            ],
                          ),
                          subtitle: Text(
                            isListening
                                ? 'Listening live now'
                                : (isOnline ? 'Online' : 'Member'),
                            style: TextStyle(
                              color: isListening
                                  ? const Color(0xFF1DB954)
                                  : Colors.white54,
                              fontSize: 12,
                            ),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isLiveHere &&
                                  lt.isHost &&
                                  !isMemberHost &&
                                  uid > 0)
                                TextButton(
                                  onPressed: () async {
                                    await lt.transferHost(uid);
                                    await _loadMembers();
                                    widget.onChanged();
                                  },
                                  child: const Text(
                                    'Make Host',
                                    style: TextStyle(
                                      color: Colors.amber,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              if (widget.isOwner && !isMemberOwner && uid > 0)
                                IconButton(
                                  icon: const Icon(
                                    Icons.person_remove_outlined,
                                    color: Colors.redAccent,
                                    size: 19,
                                  ),
                                  onPressed: () async {
                                    await CollabApiService.removeMember(
                                      widget.playlistId,
                                      uid,
                                    );
                                    await _loadMembers();
                                    widget.onChanged();
                                  },
                                ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:share_plus/share_plus.dart';
import '../services/collab_api_service.dart';

class CollabInviteSheet extends StatefulWidget {
  final String playlistId;
  final String playlistName;
  final String inviteCode;
  final String? sessionCode;

  const CollabInviteSheet({
    super.key,
    required this.playlistId,
    required this.playlistName,
    required this.inviteCode,
    this.sessionCode,
  });

  @override
  State<CollabInviteSheet> createState() => _CollabInviteSheetState();
}

class _CollabInviteSheetState extends State<CollabInviteSheet>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  Timer? _debounce;
  bool _isSearching = false;
  List<Map<String, dynamic>> _searchResults = [];
  final Set<int> _sendingIds = {};

  String get _shareLink => CollabApiService.buildInviteLink(widget.inviteCode);

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String q) {
    _debounce?.cancel();
    if (q.trim().isEmpty) {
      setState(() => _searchResults = []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 320), () async {
      if (!mounted) return;
      setState(() => _isSearching = true);
      final users = await CollabApiService.searchUsers(
        q,
        playlistId: widget.playlistId,
      );
      if (mounted) {
        setState(() {
          _searchResults = users;
          _isSearching = false;
        });
      }
    });
  }

  Future<void> _sendDirectInvite(Map<String, dynamic> user) async {
    final uid = (user['id'] as num).toInt();
    setState(() => _sendingIds.add(uid));
    final res = await CollabApiService.inviteUser(widget.playlistId, uid);
    if (!mounted) return;
    setState(() {
      _sendingIds.remove(uid);
      if (res['status'] == true) {
        user['isInvited'] = true;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(res['message']?.toString() ?? 'Invitation sent'),
        backgroundColor:
            res['status'] == true ? const Color(0xFF1DB954) : Colors.red,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      padding: EdgeInsets.only(bottom: bottomInset),
      decoration: const BoxDecoration(
        color: Color(0xFF1A1A1A),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 540,
          child: Column(
            children: [
              Container(
                margin: const EdgeInsets.only(top: 10, bottom: 12),
                width: 42,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    const Icon(Icons.person_add_alt_1, color: Color(0xFFEB1C24)),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Invite Friends to "${widget.playlistName}"',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              TabBar(
                controller: _tabController,
                indicatorColor: const Color(0xFFEB1C24),
                labelColor: Colors.white,
                unselectedLabelColor: Colors.white54,
                tabs: const [
                  Tab(text: 'Link, WhatsApp & QR'),
                  Tab(text: 'Search Aruvi Users'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildLinkAndQrTab(),
                    _buildUserSearchTab(),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLinkAndQrTab() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: QrImageView(
              data: _shareLink,
              version: QrVersions.auto,
              size: 155,
              backgroundColor: Colors.white,
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Invite Code: ${widget.inviteCode}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.5,
            ),
          ),
          if (widget.sessionCode != null && widget.sessionCode!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Live Session Code: ${widget.sessionCode}',
              style: const TextStyle(
                color: Color(0xFF1DB954),
                fontSize: 13,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFF262626),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white12),
            ),
            child: Row(
              children: [
                const Icon(Icons.link, color: Colors.white54, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _shareLink,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _shareLink));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Invite link copied!')),
                    );
                  },
                  child: const Text(
                    'Copy',
                    style: TextStyle(
                      color: Color(0xFFEB1C24),
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => CollabApiService.shareViaWhatsApp(
                    playlistName: widget.playlistName,
                    inviteCode: widget.inviteCode,
                    sessionCode: widget.sessionCode,
                  ),
                  icon: const Icon(Icons.chat_bubble, color: Colors.white, size: 18),
                  label: const Text(
                    'WhatsApp',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF25D366),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () {
                    final extra = widget.sessionCode != null &&
                            widget.sessionCode!.isNotEmpty
                        ? '\nLive Session Code: ${widget.sessionCode}'
                        : '';
                    Share.share(
                      'Join "${widget.playlistName}" on Aruvi Music!\nInvite Code: ${widget.inviteCode}$extra\n$_shareLink',
                    );
                  },
                  icon: const Icon(Icons.share, color: Colors.white, size: 18),
                  label: const Text(
                    'Share Link',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEB1C24),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildUserSearchTab() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          TextField(
            controller: _searchController,
            onChanged: _onSearchChanged,
            style: const TextStyle(color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Search friends by username, email, or phone...',
              hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
              prefixIcon: const Icon(Icons.search, color: Colors.white54),
              filled: true,
              fillColor: const Color(0xFF282828),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 12),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _isSearching
                ? const Center(
                    child: CircularProgressIndicator(color: Color(0xFFEB1C24)),
                  )
                : _searchResults.isEmpty
                    ? Center(
                        child: Text(
                          _searchController.text.trim().isEmpty
                              ? 'Type a friend\'s name or email to send an in-app invite'
                              : 'No matching users found',
                          style: const TextStyle(color: Colors.white54, fontSize: 13),
                          textAlign: TextAlign.center,
                        ),
                      )
                    : ListView.builder(
                        itemCount: _searchResults.length,
                        itemBuilder: (context, i) {
                          final u = _searchResults[i];
                          final uid = (u['id'] as num).toInt();
                          final name = u['userName']?.toString() ?? 'User';
                          final isMember = u['isMember'] == true;
                          final isInvited = u['isInvited'] == true;
                          final isOnline = u['isOnline'] == true;
                          final sending = _sendingIds.contains(uid);

                          return ListTile(
                            contentPadding:
                                const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                            leading: Stack(
                              children: [
                                CircleAvatar(
                                  backgroundColor: const Color(0xFF2E2E2E),
                                  child: Text(
                                    name.isNotEmpty ? name[0].toUpperCase() : 'U',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                                if (isOnline)
                                  Positioned(
                                    right: 0,
                                    bottom: 0,
                                    child: Container(
                                      width: 10,
                                      height: 10,
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF1DB954),
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                          color: const Color(0xFF1A1A1A),
                                          width: 1.5,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            title: Text(
                              name,
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            subtitle: u['contactHint'] != null &&
                                    u['contactHint'].toString().isNotEmpty
                                ? Text(
                                    u['contactHint'].toString(),
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 12,
                                    ),
                                  )
                                : null,
                            trailing: isMember
                                ? const Chip(
                                    label: Text(
                                      'Member',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11,
                                      ),
                                    ),
                                    backgroundColor: Color(0xFF282828),
                                  )
                                : isInvited
                                    ? const Chip(
                                        label: Text(
                                          'Invited',
                                          style: TextStyle(
                                            color: Color(0xFF1DB954),
                                            fontSize: 11,
                                          ),
                                        ),
                                        backgroundColor: Color(0xFF1E2D24),
                                      )
                                    : ElevatedButton(
                                        onPressed: sending
                                            ? null
                                            : () => _sendDirectInvite(u),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor:
                                              const Color(0xFFEB1C24),
                                          shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(20),
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 16,
                                            vertical: 8,
                                          ),
                                        ),
                                        child: sending
                                            ? const SizedBox(
                                                width: 14,
                                                height: 14,
                                                child: CircularProgressIndicator(
                                                  color: Colors.white,
                                                  strokeWidth: 2,
                                                ),
                                              )
                                            : const Text(
                                                'Invite',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                      ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class QrInviteScannerScreen extends StatefulWidget {
  const QrInviteScannerScreen({super.key});

  @override
  State<QrInviteScannerScreen> createState() => _QrInviteScannerScreenState();
}

class _QrInviteScannerScreenState extends State<QrInviteScannerScreen> {
  bool _handled = false;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: const Text(
          'Scan Collaborative QR Code',
          style: TextStyle(color: Colors.white, fontSize: 16),
        ),
      ),
      body: Stack(
        children: [
          MobileScanner(
            onDetect: (capture) {
              if (_handled) return;
              for (final barcode in capture.barcodes) {
                final raw = barcode.rawValue;
                if (raw != null && raw.trim().isNotEmpty) {
                  _handled = true;
                  Navigator.pop(context, raw.trim());
                  break;
                }
              }
            },
          ),
          Center(
            child: Container(
              width: 240,
              height: 240,
              decoration: BoxDecoration(
                border: Border.all(color: const Color(0xFFEB1C24), width: 3),
                borderRadius: BorderRadius.circular(20),
              ),
            ),
          ),
          Positioned(
            bottom: 48,
            left: 24,
            right: 24,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.72),
                borderRadius: BorderRadius.circular(16),
              ),
              child: const Text(
                'Point your camera at a friend\'s Collaborative Playlist or Listen Together QR code',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white70, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

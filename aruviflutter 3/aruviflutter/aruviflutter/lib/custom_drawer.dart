import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'splash_screen.dart';
import 'color_utils.dart';
import 'edit_profile_screen.dart';
import 'recently_played_playlists_screen.dart';
import 'settings_screen.dart';
import 'privacy_policy_screen.dart';
import 'your_updates_screen.dart';
import 'services/audio_service.dart';
import 'services/monetization_service.dart';
import 'services/user_profile_service.dart';

class CustomDrawer extends StatefulWidget {
  const CustomDrawer({super.key});

  @override
  State<CustomDrawer> createState() => _CustomDrawerState();
}

class _CustomDrawerState extends State<CustomDrawer> {
  final UserProfileService _profileService = UserProfileService();
  bool _hasAppUpdate = false;

  @override
  void initState() {
    super.initState();
    _profileService.addListener(_onProfileChanged);
    _loadUserData();
    _checkUpdateBadge();
  }

  Future<void> _checkUpdateBadge() async {
    try {
      final check = await MonetizationService().checkUpdateAvailabilityForPayment();
      if (mounted && _hasAppUpdate != check.updateAvailable) {
        setState(() => _hasAppUpdate = check.updateAvailable);
      }
    } catch (_) {}
  }

  void _onProfileChanged() {
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _loadUserData() async {
    await _profileService.loadFromPrefs();
    await _profileService.syncFromBackend();
  }

  @override
  void dispose() {
    _profileService.removeListener(_onProfileChanged);
    super.dispose();
  }

  void _openViewProfile() {
    final navigator = Navigator.of(context);
    navigator.pop();
    navigator.push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => const EditProfileScreen(),
      ),
    );
  }

  Future<void> _logout() async {
    final bool? confirm = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          backgroundColor: const Color(0xFF181A20),
          title: const Text('Log out', style: TextStyle(color: Colors.white)),
          content: const Text('Are you sure you want to log out?', style: TextStyle(color: Colors.white70)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Log out', style: TextStyle(color: Colors.redAccent)),
            ),
          ],
        );
      },
    );

    if (confirm != true) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('access_token');
    await _profileService.clearOnLogout();

    // Stop any playing audio
    final audioService = AudioService();
    if (audioService.isPlaying || audioService.isAdPlaying) {
      await audioService.stop();
    }
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (context) => const SplashScreen()),
      (Route<dynamic> route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final userName = _profileService.userName;
    final userImage = _profileService.userImage;

    return Drawer(
      backgroundColor: const Color(0xFF181A20),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Tappable Profile Header -> Opens Edit Profile screen
            InkWell(
              onTap: _openViewProfile,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 20.0),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 28,
                      backgroundColor: getAvatarColor(userName),
                      backgroundImage: userImage.isNotEmpty
                          ? CachedNetworkImageProvider(userImage)
                          : null,
                      child: userImage.isEmpty
                          ? Text(
                              userName.isNotEmpty ? userName[0].toUpperCase() : 'U',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                              ),
                            )
                          : null,
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            userName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'View profile',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),

            Divider(color: Colors.grey[850], thickness: 1, height: 1),
            const SizedBox(height: 10),

            // Options
            _buildDrawerItem(
              icon: Icons.history,
              title: 'Recents',
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const RecentlyPlayedPlaylistsScreen()));
              },
            ),
            _buildDrawerItem(
              icon: Icons.campaign_outlined,
              title: 'Your Updates',
              badgeText: _hasAppUpdate ? 'UPDATE' : null,
              onTap: () {
                final navigator = Navigator.of(context);
                navigator.pop();
                navigator.push(
                  MaterialPageRoute(
                    builder: (_) => const YourUpdatesScreen(),
                  ),
                );
              },
            ),
            _buildDrawerItem(
              icon: Icons.settings_outlined,
              title: 'Settings',
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
              },
            ),
            _buildDrawerItem(
              icon: Icons.privacy_tip_outlined,
              title: 'Privacy Policy',
              onTap: () {
                Navigator.pop(context);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const PrivacyPolicyScreen()));
              },
            ),

            const Spacer(),

            Divider(color: Colors.grey[850], thickness: 1, height: 1),
            const SizedBox(height: 6),

            // Logout
            _buildDrawerItem(
              icon: Icons.logout,
              title: 'Log out',
              onTap: _logout,
              iconColor: Colors.redAccent,
              textColor: Colors.redAccent,
            ),
            const SizedBox(height: 16),
          ],
        ),
      ),
    );
  }

  Widget _buildDrawerItem({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    Color iconColor = Colors.white,
    Color textColor = Colors.white,
    String? badgeText,
  }) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 14.0),
        child: Row(
          children: [
            Icon(icon, color: iconColor, size: 28),
            const SizedBox(width: 20),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: textColor,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            if (badgeText != null && badgeText.isNotEmpty)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF1ED760),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

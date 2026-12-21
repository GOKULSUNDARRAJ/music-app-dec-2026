import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'services/monetization_service.dart';

class YourUpdatesScreen extends StatefulWidget {
  const YourUpdatesScreen({super.key});

  @override
  State<YourUpdatesScreen> createState() => _YourUpdatesScreenState();
}

class _YourUpdatesScreenState extends State<YourUpdatesScreen> {
  final MonetizationService _monetization = MonetizationService();

  bool _isChecking = true;
  bool _updateAvailable = false;
  String _installedVersion = '1.0.0';
  String _installedBuild = '38';
  String _latestVersionLabel = '1.0.0';
  String _storeUrl = '';
  DateTime _lastCheckedAt = DateTime.now();

  @override
  void initState() {
    super.initState();
    _checkForUpdates(showUpToDateSnack: false);
  }

  Future<void> _checkForUpdates({required bool showUpToDateSnack}) async {
    if (mounted) {
      setState(() => _isChecking = true);
    }

    try {
      final info = await PackageInfo.fromPlatform();
      if (info.version.trim().isNotEmpty) {
        _installedVersion = info.version.trim();
      }
      if (info.buildNumber.trim().isNotEmpty) {
        _installedBuild = info.buildNumber.trim();
      }
    } catch (_) {}

    final check = await _monetization.checkUpdateAvailabilityForPayment();
    if (!mounted) return;

    setState(() {
      _updateAvailable = check.updateAvailable;
      _storeUrl = check.storeUrl;
      _latestVersionLabel = check.latestVersionLabel;
      _lastCheckedAt = DateTime.now();
      _isChecking = false;
    });

    if (showUpToDateSnack) {
      try {
        HapticFeedback.selectionClick();
      } catch (_) {}
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              _updateAvailable
                  ? 'A new Aruvi update is ready to install!'
                  : 'You are on the latest version of Aruvi Music (v$_installedVersion+$_installedBuild).',
            ),
            backgroundColor: _updateAvailable
                ? const Color(0xFF1ED760)
                : const Color(0xFF282C34),
            behavior: SnackBarBehavior.floating,
            duration: const Duration(seconds: 3),
          ),
        );
    }
  }

  Future<void> _openStoreForUpdate() async {
    try {
      HapticFeedback.mediumImpact();
    } catch (_) {}

    final trimmed = _storeUrl.trim();
    if (trimmed.isNotEmpty) {
      final uri = Uri.tryParse(trimmed);
      if (uri != null) {
        try {
          final opened = await launchUrl(
            uri,
            mode: LaunchMode.externalApplication,
          );
          if (opened) return;
        } catch (_) {}
      }
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(
        const SnackBar(
          content: Text('Please open Google Play Store or the App Store to install the latest Aruvi update.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _formatCheckedTime(DateTime dt) {
    final h = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
    final m = dt.minute.toString().padLeft(2, '0');
    final ampm = dt.hour >= 12 ? 'PM' : 'AM';
    return '$h:$m $ampm';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: const Color(0xFF121212),
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, color: Colors.white, size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Your Updates',
          style: TextStyle(
            color: Colors.white,
            fontSize: 18,
            fontWeight: FontWeight.w800,
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Check for updates',
            onPressed: _isChecking ? null : () => _checkForUpdates(showUpToDateSnack: true),
            icon: _isChecking
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white70,
                    ),
                  )
                : const Icon(Icons.refresh_rounded, color: Colors.white),
          ),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          color: const Color(0xFF1ED760),
          backgroundColor: const Color(0xFF1E1E1E),
          onRefresh: () => _checkForUpdates(showUpToDateSnack: true),
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 36),
            children: [
              // 1. App Update Status Card
              Container(
                padding: const EdgeInsets.all(22),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: _updateAvailable
                        ? const [Color(0xFF143322), Color(0xFF1A1E24)]
                        : const [Color(0xFF1E2028), Color(0xFF17181D)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                    color: _updateAvailable
                        ? const Color(0xFF1ED760).withValues(alpha: 0.65)
                        : Colors.white.withValues(alpha: 0.1),
                    width: _updateAvailable ? 1.5 : 1.0,
                  ),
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
                            color: _updateAvailable
                                ? const Color(0xFF1ED760).withValues(alpha: 0.18)
                                : Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(15),
                          ),
                          child: Icon(
                            _isChecking
                                ? Icons.sync_rounded
                                : (_updateAvailable
                                    ? Icons.system_update_rounded
                                    : Icons.verified_rounded),
                            color: _updateAvailable
                                ? const Color(0xFF1ED760)
                                : (_isChecking ? Colors.white70 : const Color(0xFF1ED760)),
                            size: 28,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _isChecking
                                    ? 'Checking for Updates...'
                                    : (_updateAvailable
                                        ? 'New Update Available'
                                        : 'Aruvi is Up to Date'),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Installed: v$_installedVersion (Build $_installedBuild)',
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      _isChecking
                          ? 'Contacting Aruvi release server to check for newer app builds...'
                          : (_updateAvailable
                              ? 'A newer release of Aruvi Music ($_latestVersionLabel) is ready with the latest features, performance upgrades, and Premium subscription options.'
                              : 'You have the latest version of Aruvi Music installed. Last checked at ${_formatCheckedTime(_lastCheckedAt)}.'),
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 13.8,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 48,
                      child: _updateAvailable
                          ? ElevatedButton.icon(
                              onPressed: _isChecking ? null : _openStoreForUpdate,
                              icon: const Icon(Icons.download_rounded, color: Colors.black, size: 20),
                              label: const Text(
                                'Update Now',
                                style: TextStyle(
                                  color: Colors.black,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF1ED760),
                                foregroundColor: Colors.black,
                                elevation: 0,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                ),
                              ),
                            )
                          : OutlinedButton.icon(
                              onPressed: _isChecking
                                  ? null
                                  : () => _checkForUpdates(showUpToDateSnack: true),
                              icon: _isChecking
                                  ? const SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: Colors.white,
                                      ),
                                    )
                                  : const Icon(Icons.refresh_rounded, color: Colors.white, size: 19),
                              label: Text(
                                _isChecking ? 'Checking...' : 'Check for Updates',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(26),
                                ),
                              ),
                            ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 28),

              const Text(
                "What's New in Aruvi",
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 12),

              _buildReleaseFeatureTile(
                icon: Icons.mic_none_rounded,
                title: 'Hands-Free Voice Control & Search',
                subtitle: 'Search songs, skip tracks, and adjust volume seamlessly by voice.',
              ),
              _buildReleaseFeatureTile(
                icon: Icons.directions_car_filled_outlined,
                title: 'Apple CarPlay & Android Auto',
                subtitle: 'Browse playlists, recents, and play music directly from your car display.',
              ),
              _buildReleaseFeatureTile(
                icon: Icons.groups_outlined,
                title: 'Listen Together Collaborative Playlists',
                subtitle: 'Create shared playlists and jam in real time with friends.',
              ),
              _buildReleaseFeatureTile(
                icon: Icons.auto_awesome_outlined,
                title: 'AI Vibe & Personalized Mixes',
                subtitle: 'Smart mood detection and curated daily recommendations tailored to you.',
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildReleaseFeatureTile({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF1A1C22),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: const Color(0xFFEB1C24).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(icon, color: const Color(0xFFEB1C24), size: 21),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Colors.white60,
                    fontSize: 12.8,
                    height: 1.38,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

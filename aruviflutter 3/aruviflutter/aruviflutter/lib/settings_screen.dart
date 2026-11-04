import 'package:flutter/material.dart';
import 'services/audio_service.dart';
import 'link_tv_screen.dart';
import 'linked_devices_screen.dart';
import 'services/voice_command_service.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  @override
  void initState() {
    super.initState();
    VoiceCommandService().refreshEarPodStatus();
  }

  void _toggleVoiceAssistant(BuildContext context, bool enable) {
    VoiceCommandService().setEnabled(enable);
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          enable
              ? 'Voice Assistant enabled'
              : 'Voice Assistant disabled',
          style: const TextStyle(color: Colors.white),
        ),
        backgroundColor: enable ? const Color(0xFF1F7A3E) : const Color(0xFF333333),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _selectListeningMode(BuildContext context, VoiceListeningMode mode) {
    VoiceCommandService().setListeningMode(mode);
    ScaffoldMessenger.of(context).clearSnackBars();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          mode == VoiceListeningMode.earpodOnly
              ? 'Voice Assistant set to: Only While Using EarPod'
              : 'Voice Assistant set to: Allow All Time',
          style: const TextStyle(color: Colors.white),
        ),
        backgroundColor: const Color(0xFF1F7A3E),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Widget _buildModeOptionCard({
    required BuildContext context,
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
    Widget? badge,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFFEB1C24).withValues(alpha: 0.14)
              : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? const Color(0xFFEB1C24) : Colors.white12,
            width: isSelected ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 22,
              color: isSelected ? const Color(0xFFEB1C24) : Colors.white70,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                          ),
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 8),
                        badge,
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              isSelected ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
              color: isSelected ? const Color(0xFFEB1C24) : Colors.white38,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildVoiceAssistantSection(BuildContext context) {
    return AnimatedBuilder(
      animation: VoiceCommandService(),
      builder: (context, _) {
        final voice = VoiceCommandService();
        final isEnabled = voice.isEnabled;
        final mode = voice.listeningMode;
        final earPodConnected = voice.isEarPodConnected;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Voice Assistant',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: isEnabled
                        ? const Color(0xFFEB1C24).withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: isEnabled
                          ? const Color(0xFFEB1C24).withValues(alpha: 0.5)
                          : Colors.white24,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isEnabled ? Icons.mic_rounded : Icons.mic_off_rounded,
                        size: 14,
                        color: isEnabled ? const Color(0xFFEB1C24) : Colors.white54,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        !isEnabled
                            ? 'Disabled'
                            : (mode == VoiceListeningMode.earpodOnly
                                ? (earPodConnected ? 'EarPod Active' : 'EarPod Only')
                                : 'All Time'),
                        style: TextStyle(
                          color: isEnabled ? const Color(0xFFEB1C24) : Colors.white54,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF1C1C1E),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isEnabled
                      ? const Color(0xFFEB1C24).withValues(alpha: 0.35)
                      : Colors.white12,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: isEnabled
                              ? const Color(0xFFEB1C24).withValues(alpha: 0.15)
                              : Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(
                          isEnabled ? Icons.record_voice_over_rounded : Icons.voice_over_off_rounded,
                          color: isEnabled ? const Color(0xFFEB1C24) : Colors.white54,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Hands-free Voice Commands',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              isEnabled
                                  ? 'Say "play", "pause", "play next", or "open search"'
                                  : 'Turn on to control music playback with your voice',
                              style: const TextStyle(color: Colors.white54, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      Switch(
                        value: isEnabled,
                        activeThumbColor: const Color(0xFFEB1C24),
                        activeTrackColor: const Color(0xFFEB1C24).withValues(alpha: 0.5),
                        onChanged: (val) => _toggleVoiceAssistant(context, val),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _buildModeOptionCard(
                    context: context,
                    title: 'Only While Using EarPod',
                    subtitle: 'Auto-enable voice commands only when EarPods or headphones are connected',
                    icon: Icons.headphones_rounded,
                    isSelected: isEnabled && mode == VoiceListeningMode.earpodOnly,
                    onTap: () => _selectListeningMode(context, VoiceListeningMode.earpodOnly),
                    badge: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: earPodConnected
                            ? const Color(0xFF1F7A3E).withValues(alpha: 0.25)
                            : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        earPodConnected ? 'Connected' : 'No EarPod',
                        style: TextStyle(
                          color: earPodConnected ? const Color(0xFF4ADE80) : Colors.white54,
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _buildModeOptionCard(
                    context: context,
                    title: 'Allow All Time',
                    subtitle: 'Keep voice commands active at all times (Speaker & EarPod)',
                    icon: Icons.mic_rounded,
                    isSelected: isEnabled && mode == VoiceListeningMode.always,
                    onTap: () => _selectListeningMode(context, VoiceListeningMode.always),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF121212),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('Settings', style: TextStyle(color: Colors.white)),
        centerTitle: true,
        actions: [
          AnimatedBuilder(
            animation: VoiceCommandService(),
            builder: (context, _) {
              final enabled = VoiceCommandService().isEnabled;
              return IconButton(
                tooltip: enabled ? 'Disable Voice Assistant' : 'Enable Voice Assistant',
                icon: Icon(
                  enabled ? Icons.headset_mic_rounded : Icons.headset_off_rounded,
                  color: enabled ? const Color(0xFFEB1C24) : Colors.white54,
                ),
                onPressed: () => _toggleVoiceAssistant(context, !enabled),
              );
            },
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: AudioService(),
        builder: (context, child) {
          final audioService = AudioService();
          final durationSeconds = audioService.clipDuration.inSeconds.toDouble();

          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16.0, 16.0, 16.0, 180.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildVoiceAssistantSection(context),
                const SizedBox(height: 24),
                const Divider(color: Colors.white12),
                const SizedBox(height: 16),
                const Text(
                  'Clip Settings',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    const Icon(Icons.access_time, color: Color(0xFFEB1C24)),
                    const SizedBox(width: 16),
                    const Expanded(
                      child: Text(
                        'Default Clip Duration',
                        style: TextStyle(color: Colors.white, fontSize: 16),
                      ),
                    ),
                    Text(
                      '${durationSeconds.toInt()}s',
                      style: const TextStyle(
                        color: Color(0xFFEB1C24),
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                const Text(
                  'Duration (seconds)',
                  style: TextStyle(color: Colors.white70, fontSize: 14),
                ),
                const SizedBox(height: 8),
                SliderTheme(
                  data: SliderThemeData(
                    trackHeight: 2.0,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.0),
                    activeTrackColor: const Color(0xFFEB1C24),
                    inactiveTrackColor: Colors.grey.shade800,
                    thumbColor: const Color(0xFFEB1C24),
                    overlayColor: const Color(0xFFEB1C24).withValues(alpha: 0.2),
                  ),
                  child: Slider(
                    value: durationSeconds,
                    min: 5,
                    max: 100,
                    divisions: 95,
                    onChanged: (value) {
                      audioService.setClipDuration(Duration(seconds: value.toInt()));
                    },
                  ),
                ),
                const Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('5s', style: TextStyle(color: Colors.white54, fontSize: 12)),
                    Text('100s', style: TextStyle(color: Colors.white54, fontSize: 12)),
                  ],
                ),
                const SizedBox(height: 24),
                const Text(
                  'When clip mode is activated, it will loop the selected duration from your current position',
                  style: TextStyle(color: Colors.white54, fontSize: 14),
                ),
                const SizedBox(height: 24),
                const Divider(color: Colors.white12),
                const SizedBox(height: 16),
                const Text(
                  'Connected Devices',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: const Color(0xFFEB1C24).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.tv_rounded, color: Color(0xFFEB1C24), size: 22),
                  ),
                  title: const Text('Link TV Device', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  subtitle: const Text('Connect this account to your Android TV', style: TextStyle(color: Colors.white54, fontSize: 12)),
                  trailing: const Icon(Icons.arrow_forward_ios, color: Colors.white38, size: 16),
                  onTap: () {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const LinkTvScreen()));
                  },
                ),
                const SizedBox(height: 8),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(Icons.devices_rounded, color: Colors.white70, size: 22),
                  ),
                  title: const Text('Manage Linked TVs', style: TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w600)),
                  subtitle: const Text('View or revoke access for connected TVs', style: TextStyle(color: Colors.white54, fontSize: 12)),
                  trailing: const Icon(Icons.arrow_forward_ios, color: Colors.white38, size: 16),
                  onTap: () {
                    Navigator.push(context, MaterialPageRoute(builder: (_) => const LinkedDevicesScreen()));
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

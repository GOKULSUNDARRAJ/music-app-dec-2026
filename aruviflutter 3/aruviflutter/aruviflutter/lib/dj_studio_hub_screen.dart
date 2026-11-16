import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'dj_chat_assistant_tab.dart';
import 'dj_live_player_tab.dart';
import 'services/audio_service.dart';
import 'services/dj_api_service.dart';
import 'widgets/dj_waveform_painter.dart';

class DjStudioHubScreen extends StatefulWidget {
  final int initialTabIndex;
  const DjStudioHubScreen({super.key, this.initialTabIndex = 0});

  @override
  State<DjStudioHubScreen> createState() => _DjStudioHubScreenState();
}

class _DjStudioHubScreenState extends State<DjStudioHubScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final AudioPlayer _previewPlayer = AudioPlayer();

  List<Map<String, dynamic>> _playlists = [];
  Map<String, dynamic>? _activePlaylist;
  List<Map<String, dynamic>> _mixes = [];
  Map<String, dynamic>? _activeMix;
  List<Map<String, dynamic>> _catalogSongs = [];
  String _catalogSearchQuery = '';
  bool _isLoading = true;
  String? _playingPreviewUrl;
  Timer? _mixPollingTimer;

  // Global DJ Mixing Settings State
  String _mixStyle = 'Tamil DJ Kuthu';
  bool _autoDj = true;
  bool _autoBpm = true;
  String _bpmMode = 'target'; // 'target' or 'original'
  double _targetBpm = 128.0;
  int _transitionDuration = 10; // 5, 10, 15, 20, 30
  double _bassIntensity = 85;
  double _beatIntensity = 90;
  double _crossfadeIntensity = 80;
  String _exportFormat = 'mp3';
  int _bitrate = 320;

  static const List<String> _mixStyles = [
    'Tamil DJ Kuthu',
    'Professional DJ',
    'Club Mix',
    'EDM Festival',
    'Bass Boost',
    'Melody Mix',
    'Fast Beat Mix',
    'Smooth Transition',
  ];

  static const List<String> _transitionEffects = [
    'Kuthu Beat Drop',
    'Beat Crossfade',
    'Bass Swap + Drop',
    'Filter Sweep',
    'Smooth Blend',
    'Echo Out',
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 5),
    );
    _previewPlayer.playerStateStream.listen((state) {
      if (state.processingState == ProcessingState.completed) {
        if (mounted) setState(() => _playingPreviewUrl = null);
      }
    });
    _loadInitialData();
    _mixPollingTimer = Timer.periodic(const Duration(seconds: 3), (_) => _pollRunningMixes());
  }

  @override
  void dispose() {
    _mixPollingTimer?.cancel();
    _previewPlayer.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _loadInitialData() async {
    setState(() => _isLoading = true);
    final results = await Future.wait([
      DjApiService().getPlaylists(),
      DjApiService().getMixes(),
      DjApiService().getCatalog(),
    ]);
    if (!mounted) return;
    final pls = results[0];
    final mxs = results[1];
    final cat = results[2];

    setState(() {
      _playlists = pls;
      if (_activePlaylist == null && pls.isNotEmpty) {
        _activePlaylist = pls.first;
      } else if (_activePlaylist != null) {
        final match = pls.where((p) => p['id'] == _activePlaylist!['id']).toList();
        if (match.isNotEmpty) _activePlaylist = match.first;
      }
      _mixes = mxs;
      if (_activeMix == null && mxs.isNotEmpty) {
        _activeMix = mxs.first;
      } else if (_activeMix != null) {
        final match = mxs.where((m) => m['id'] == _activeMix!['id']).toList();
        if (match.isNotEmpty) _activeMix = match.first;
      }
      _catalogSongs = cat;
      _isLoading = false;
    });
  }

  Future<void> _pollRunningMixes() async {
    final hasRunning = _mixes.any((m) => m['status'] == 'processing' || m['status'] == 'queued');
    if (!hasRunning) return;
    final freshMixes = await DjApiService().getMixes();
    if (!mounted) return;
    setState(() {
      _mixes = freshMixes;
      if (_activeMix != null) {
        final match = freshMixes.where((m) => m['id'] == _activeMix!['id']).toList();
        if (match.isNotEmpty) _activeMix = match.first;
      }
    });
  }

  Future<void> _togglePreviewUrl(String url) async {
    if (url.isEmpty) return;
    if (_playingPreviewUrl == url && _previewPlayer.playing) {
      await _previewPlayer.pause();
      setState(() => _playingPreviewUrl = null);
      return;
    }
    try {
      await AudioService().pause();
      setState(() => _playingPreviewUrl = url);
      await _previewPlayer.setUrl(url);
      await _previewPlayer.play();
    } catch (e) {
      setState(() => _playingPreviewUrl = null);
    }
  }

  Future<void> _showCreateOrEditPlaylistDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl = TextEditingController(text: existing?['name']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');
    String coverUrl = existing?['cover_url']?.toString() ?? '';

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF161129),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Text(
                existing == null ? 'Create DJ Playlist' : 'Edit DJ Playlist',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: nameCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Playlist Name',
                        labelStyle: TextStyle(color: Color(0xFF00E5FF)),
                        hintText: 'e.g. Tamil Kuthu Party Mix',
                        hintStyle: TextStyle(color: Colors.white38),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Color(0xFF9D4EDD)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: descCtrl,
                      style: const TextStyle(color: Colors.white),
                      decoration: const InputDecoration(
                        labelText: 'Description',
                        labelStyle: TextStyle(color: Colors.white70),
                        hintText: 'High-energy party tracks for continuous DJ mixing',
                        hintStyle: TextStyle(color: Colors.white38),
                        enabledBorder: UnderlineInputBorder(
                          borderSide: BorderSide(color: Colors.white24),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: TextEditingController(text: coverUrl),
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                      onChanged: (v) => coverUrl = v,
                      decoration: const InputDecoration(
                        labelText: 'Cover Image URL (Optional)',
                        labelStyle: TextStyle(color: Colors.white70),
                        hintText: 'Auto-uses first song cover if blank',
                        hintStyle: TextStyle(color: Colors.white38),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF9D4EDD),
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () async {
                    final name = nameCtrl.text.trim();
                    if (name.isEmpty) return;
                    Navigator.pop(ctx);
                    if (existing == null) {
                      final created = await DjApiService().createPlaylist(
                        name: name,
                        description: descCtrl.text.trim(),
                        coverUrl: coverUrl.trim(),
                      );
                      if (created != null && mounted) {
                        setState(() {
                          _playlists.insert(0, created);
                          _activePlaylist = created;
                        });
                        _tabController.animateTo(3); // Open DJ Studio tab
                      }
                    } else {
                      final updated = await DjApiService().updatePlaylist(
                        existing['id'].toString(),
                        name: name,
                        description: descCtrl.text.trim(),
                        coverUrl: coverUrl.trim(),
                      );
                      if (updated != null && mounted) {
                        await _loadInitialData();
                      }
                    }
                  },
                  child: Text(existing == null ? 'Create & Open Studio' : 'Save Changes'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _showAddSongsSheet(String playlistId) async {
    final Set<String> selectedIds = {};
    final List<Map<String, dynamic>> selectedSongs = [];
    String filter = '';

    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF130E24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final filtered = _catalogSongs.where((s) {
              if (filter.isEmpty) return true;
              final q = filter.toLowerCase();
              final t = (s['title'] ?? '').toString().toLowerCase();
              final a = (s['artist'] ?? '').toString().toLowerCase();
              return t.contains(q) || a.contains(q);
            }).toList();

            return DraggableScrollableSheet(
              initialChildSize: 0.85,
              maxChildSize: 0.94,
              minChildSize: 0.5,
              expand: false,
              builder: (context, scrollCtrl) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.library_music, color: Color(0xFF00E5FF)),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'Add Songs to DJ Playlist',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 17,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () async {
                              Navigator.pop(ctx);
                              await _pickAndUploadLocalAudioFile(playlistId: playlistId);
                            },
                            icon: const Icon(Icons.folder_open, color: Color(0xFF00E5FF), size: 18),
                            label: const Text(
                              'Local Device',
                              style: TextStyle(color: Color(0xFF00E5FF)),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        style: const TextStyle(color: Colors.white),
                        onChanged: (v) => setSheetState(() => filter = v),
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search, color: Colors.white54),
                          hintText: 'Search unlimited songs (5, 10, 20+ tracks)...',
                          hintStyle: const TextStyle(color: Colors.white38),
                          filled: true,
                          fillColor: const Color(0xFF1F1836),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: ListView.builder(
                          controller: scrollCtrl,
                          itemCount: filtered.length,
                          itemBuilder: (context, index) {
                            final song = filtered[index];
                            final sid = song['song_id'].toString();
                            final isSel = selectedIds.contains(sid);
                            return CheckboxListTile(
                              value: isSel,
                              activeColor: const Color(0xFF00E5FF),
                              checkColor: Colors.black,
                              title: Text(
                                song['title']?.toString() ?? 'Track',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w600,
                                  fontSize: 13.5,
                                ),
                              ),
                              subtitle: Text(
                                song['artist']?.toString() ?? 'Artist',
                                style: const TextStyle(color: Colors.white60, fontSize: 12),
                              ),
                              onChanged: (val) {
                                setSheetState(() {
                                  if (val == true) {
                                    selectedIds.add(sid);
                                    selectedSongs.add(song);
                                  } else {
                                    selectedIds.remove(sid);
                                    selectedSongs.removeWhere((x) => x['song_id'].toString() == sid);
                                  }
                                });
                              },
                            );
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: selectedSongs.isEmpty
                              ? null
                              : () async {
                                  Navigator.pop(ctx);
                                  final updated = await DjApiService()
                                      .addSongsToPlaylist(playlistId, selectedSongs);
                                  if (updated != null && mounted) {
                                    setState(() => _activePlaylist = updated);
                                    await _loadInitialData();
                                  }
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF9D4EDD),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          icon: const Icon(Icons.add_circle),
                          label: Text('Add ${selectedSongs.length} Selected Song(s)'),
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        );
      },
    );
  }

  Future<void> _pickAndUploadLocalAudioFile({String? playlistId}) async {
    try {
      final picker = ImagePicker();
      final XFile? media = await picker.pickMedia();
      if (media == null) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF7B2CBF),
          content: Text('Uploading & analyzing local audio track with Librosa...'),
        ),
      );
      final targetPlId = playlistId ?? _activePlaylist?['id']?.toString();
      final res = await DjApiService().uploadLocalSong(
        filePath: media.path,
        title: media.name,
        playlistId: targetPlId,
      );
      if (res != null && mounted) {
        if (res['playlist'] != null) {
          setState(() => _activePlaylist = Map<String, dynamic>.from(res['playlist'] as Map));
        }
        await _loadInitialData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF00B4D8),
              content: Text(
                'Added "${res['song']?['title'] ?? media.name}" (${res['song']?['bpm'] ?? 122} BPM, ${res['song']?['musical_key'] ?? '8A'})!',
              ),
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('Upload local audio error: $e');
    }
  }

  Future<void> _triggerMixEntirePlaylist(Map<String, dynamic> playlist) async {
    final songs = playlist['songs'] as List<dynamic>? ?? [];
    if (songs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please add songs to the playlist before mixing!')),
      );
      return;
    }

    final mix = await DjApiService().startPlaylistMix(
      playlist['id'].toString(),
      mixName: '${playlist['name']} ($_mixStyle)',
      mixStyle: _mixStyle,
      autoDj: _autoDj,
      autoBpm: _autoBpm,
      bpmMode: _bpmMode,
      targetBpm: _targetBpm,
      transitionDuration: _transitionDuration,
      bassIntensity: _bassIntensity.round(),
      beatIntensity: _beatIntensity.round(),
      crossfadeIntensity: _crossfadeIntensity.round(),
      exportFormat: _exportFormat,
      bitrate: _bitrate,
    );

    if (mix != null && mounted) {
      setState(() {
        _mixes.insert(0, mix);
        _activeMix = mix;
      });
      _tabController.animateTo(4); // Switch to My Mixes tab to watch live progress
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF9D4EDD),
          content: Text(
            'AI DJ is mixing all ${songs.length} songs into one continuous $_mixStyle track!',
          ),
        ),
      );
    }
  }

  void _showMixingSettingsModal({Map<String, dynamic>? playlistToMix}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF130E24),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.86,
              maxChildSize: 0.94,
              minChildSize: 0.5,
              expand: false,
              builder: (context, scrollCtrl) {
                return ListView(
                  controller: scrollCtrl,
                  padding: const EdgeInsets.all(18),
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.tune, color: Color(0xFF00E5FF)),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Text(
                            'DJ Mixing Settings & Style',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        Row(
                          children: [
                            const Text('Auto DJ', style: TextStyle(color: Color(0xFF00E5FF), fontSize: 12)),
                            Switch(
                              value: _autoDj,
                              activeColor: const Color(0xFF00E5FF),
                              onChanged: (v) => setModalState(() => _autoDj = v),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Divider(color: Colors.white12),
                    const SizedBox(height: 8),
                    const Text(
                      '1. Select Mix Style Preset',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: _mixStyles.map((style) {
                        final isSel = _mixStyle == style;
                        return ChoiceChip(
                          label: Text(style),
                          selected: isSel,
                          selectedColor: const Color(0xFF9D4EDD),
                          backgroundColor: const Color(0xFF1F1836),
                          labelStyle: TextStyle(
                            color: isSel ? Colors.white : Colors.white70,
                            fontWeight: isSel ? FontWeight.bold : FontWeight.normal,
                          ),
                          onSelected: (_) => setModalState(() => _mixStyle = style),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 18),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Automatic BPM Matching & Beat Sync',
                        style: TextStyle(color: Colors.white, fontSize: 14),
                      ),
                      subtitle: const Text(
                        'Aligns consecutive song tempos and synchronizes beat grids',
                        style: TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                      value: _autoBpm,
                      activeColor: const Color(0xFF00E5FF),
                      onChanged: (v) => setModalState(() => _autoBpm = v),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: RadioListTile<String>(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Target BPM', style: TextStyle(color: Colors.white, fontSize: 13)),
                            value: 'target',
                            groupValue: _bpmMode,
                            activeColor: const Color(0xFF00E5FF),
                            onChanged: (v) => setModalState(() => _bpmMode = v!),
                          ),
                        ),
                        Expanded(
                          child: RadioListTile<String>(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Original BPM', style: TextStyle(color: Colors.white, fontSize: 13)),
                            value: 'original',
                            groupValue: _bpmMode,
                            activeColor: const Color(0xFF00E5FF),
                            onChanged: (v) => setModalState(() => _bpmMode = v!),
                          ),
                        ),
                      ],
                    ),
                    if (_bpmMode == 'target') ...[
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('Target Tempo', style: TextStyle(color: Colors.white70)),
                          Text(
                            '${_targetBpm.round()} BPM',
                            style: const TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.bold),
                          ),
                        ],
                      ),
                      Slider(
                        value: _targetBpm,
                        min: 85,
                        max: 160,
                        activeColor: const Color(0xFF00E5FF),
                        onChanged: (v) => setModalState(() => _targetBpm = v),
                      ),
                    ],
                    const SizedBox(height: 10),
                    const Text(
                      'Transition Duration (Seconds)',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [5, 10, 15, 20, 30].map((sec) {
                        final isSel = _transitionDuration == sec;
                        return ChoiceChip(
                          label: Text('${sec}s'),
                          selected: isSel,
                          selectedColor: const Color(0xFF00E5FF),
                          labelStyle: TextStyle(
                            color: isSel ? Colors.black : Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                          onSelected: (_) => setModalState(() => _transitionDuration = sec),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    _buildSliderSetting(
                      'Bass Intensity (Sub-Bass & Kick Boost)',
                      _bassIntensity,
                      (v) => setModalState(() => _bassIntensity = v),
                    ),
                    _buildSliderSetting(
                      'Beat & Percussion Intensity (Risers & Drops)',
                      _beatIntensity,
                      (v) => setModalState(() => _beatIntensity = v),
                    ),
                    _buildSliderSetting(
                      'Crossfade Smoothness Intensity',
                      _crossfadeIntensity,
                      (v) => setModalState(() => _crossfadeIntensity = v),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'Export Audio Quality',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final br in [128, 192, 256, 320])
                          ChoiceChip(
                            label: Text('MP3 $br kbps'),
                            selected: _exportFormat == 'mp3' && _bitrate == br,
                            selectedColor: const Color(0xFF9D4EDD),
                            labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                            onSelected: (_) => setModalState(() {
                              _exportFormat = 'mp3';
                              _bitrate = br;
                            }),
                          ),
                        ChoiceChip(
                          label: const Text('WAV Lossless'),
                          selected: _exportFormat == 'wav',
                          selectedColor: const Color(0xFF9D4EDD),
                          labelStyle: const TextStyle(color: Colors.white, fontSize: 12),
                          onSelected: (_) => setModalState(() => _exportFormat = 'wav'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    ElevatedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        setState(() {});
                        if (playlistToMix != null) {
                          _triggerMixEntirePlaylist(playlistToMix);
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF00E5FF),
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                      ),
                      icon: const Icon(Icons.auto_fix_high),
                      label: Text(
                        playlistToMix != null ? 'START MIXING PLAYLIST NOW' : 'SAVE DJ SETTINGS',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }

  Widget _buildSliderSetting(String label, double value, ValueChanged<double> onChanged) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.white70, fontSize: 13)),
            Text(
              '${value.round()}%',
              style: const TextStyle(color: Color(0xFF00E5FF), fontWeight: FontWeight.bold),
            ),
          ],
        ),
        Slider(
          value: value,
          min: 0,
          max: 100,
          activeColor: const Color(0xFF9D4EDD),
          onChanged: onChanged,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF09070F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF120D20),
        elevation: 0,
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF9D4EDD), Color(0xFF00E5FF)],
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.headphones, color: Colors.white, size: 20),
            ),
            const SizedBox(width: 10),
            const Expanded(
              child: Text(
                'AI DJ Studio & Mixer',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                  fontSize: 17,
                ),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'DJ Mixing Settings',
            onPressed: () => _showMixingSettingsModal(),
            icon: const Icon(Icons.tune, color: Color(0xFF00E5FF)),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loadInitialData,
            icon: const Icon(Icons.refresh, color: Colors.white70),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          indicatorColor: const Color(0xFF00E5FF),
          labelColor: const Color(0xFF00E5FF),
          unselectedLabelColor: Colors.white60,
          tabs: const [
            Tab(icon: Icon(Icons.auto_awesome, size: 18), text: '1. AI DJ Chat'),
            Tab(icon: Icon(Icons.queue_music, size: 18), text: '2. My Playlists'),
            Tab(icon: Icon(Icons.library_music, size: 18), text: '3. All Songs'),
            Tab(icon: Icon(Icons.equalizer, size: 18), text: '4. DJ Studio'),
            Tab(icon: Icon(Icons.album, size: 18), text: '5. My Mixes'),
            Tab(icon: Icon(Icons.speaker_group, size: 18), text: '6. Live DJ Deck'),
          ],
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF00E5FF)))
          : TabBarView(
              controller: _tabController,
              children: [
                // 1. Home / ChatGPT-Style AI DJ Music Assistant
                DjChatAssistantTab(
                  activePlaylistId: _activePlaylist?['id']?.toString(),
                  onOpenPlaylistInStudio: (pl) {
                    setState(() => _activePlaylist = pl);
                    _tabController.animateTo(3);
                  },
                  onPlayMixInLiveDeck: (mix) {
                    setState(() => _activeMix = mix);
                    _tabController.animateTo(5);
                  },
                  onPlayPreviewUrl: _togglePreviewUrl,
                  onPickAndUploadLocalAudio: () => _pickAndUploadLocalAudioFile(),
                  onRefreshAll: _loadInitialData,
                ),
                // 2. My Playlists
                _buildMyPlaylistsTab(),
                // 3. All Songs
                _buildAllSongsTab(),
                // 4. DJ Studio (Playlist Studio & Manual Transition Editor)
                _buildDjStudioTab(),
                // 5. My Mixes
                _buildMyMixesTab(),
                // 6. Live DJ Player & Settings
                DjLivePlayerTab(
                  activeMix: _activeMix,
                  allMixes: _mixes
                      .where((m) => m['status'] == 'completed')
                      .toList(),
                  onSelectMix: (m) => setState(() => _activeMix = m),
                ),
              ],
            ),
    );
  }

  // -------------------------------------------------------------------------
  // TAB 2: My Playlists
  // -------------------------------------------------------------------------
  Widget _buildMyPlaylistsTab() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My DJ Playlists',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                    ),
                    Text(
                      'Original playlists stay untouched when generating AI DJ mixes',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => _showCreateOrEditPlaylistDialog(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF9D4EDD),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.add, size: 18),
                label: const Text('New Playlist'),
              ),
            ],
          ),
        ),
        Expanded(
          child: _playlists.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.queue_music, color: Colors.white24, size: 60),
                      const SizedBox(height: 12),
                      const Text(
                        'No DJ Playlists Yet',
                        style: TextStyle(color: Colors.white70, fontSize: 16),
                      ),
                      const SizedBox(height: 12),
                      ElevatedButton.icon(
                        onPressed: () => _showCreateOrEditPlaylistDialog(),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00E5FF)),
                        icon: const Icon(Icons.add, color: Colors.black),
                        label: const Text(
                          'Create Your First DJ Playlist',
                          style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: _playlists.length,
                  itemBuilder: (context, idx) {
                    final pl = _playlists[idx];
                    final isCurrent = _activePlaylist?['id'] == pl['id'];
                    return Container(
                      margin: const EdgeInsets.only(bottom: 12),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFF151026),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: isCurrent ? const Color(0xFF00E5FF) : const Color(0xFF9D4EDD).withOpacity(0.3),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 58,
                                height: 58,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(12),
                                  color: const Color(0xFF231942),
                                  image: (pl['cover_url']?.toString() ?? '').isNotEmpty
                                      ? DecorationImage(
                                          image: NetworkImage(pl['cover_url'].toString()),
                                          fit: BoxFit.cover,
                                        )
                                      : null,
                                ),
                                child: (pl['cover_url']?.toString() ?? '').isEmpty
                                    ? const Icon(Icons.music_note, color: Color(0xFF00E5FF))
                                    : null,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      pl['name']?.toString() ?? 'Playlist',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    if ((pl['description']?.toString() ?? '').isNotEmpty)
                                      Text(
                                        pl['description'].toString(),
                                        style: const TextStyle(color: Colors.white60, fontSize: 12),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${pl['song_count'] ?? 0} Songs • ${formatDjDuration((pl['total_duration_sec'] as num?) ?? 0)} • Avg ${pl['avg_bpm'] ?? 124} BPM',
                                      style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, color: Colors.white60, size: 20),
                                onPressed: () => _showCreateOrEditPlaylistDialog(existing: pl),
                              ),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, color: Colors.redAccent, size: 20),
                                onPressed: () async {
                                  await DjApiService().deletePlaylist(pl['id'].toString());
                                  await _loadInitialData();
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    setState(() => _activePlaylist = pl);
                                    _tabController.animateTo(3);
                                  },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.white,
                                    side: const BorderSide(color: Color(0xFF9D4EDD)),
                                  ),
                                  icon: const Icon(Icons.equalizer, size: 17),
                                  label: const Text('Open DJ Studio'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: ElevatedButton.icon(
                                  onPressed: () {
                                    setState(() => _activePlaylist = pl);
                                    _showMixingSettingsModal(playlistToMix: pl);
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFF00E5FF),
                                    foregroundColor: Colors.black,
                                  ),
                                  icon: const Icon(Icons.auto_fix_high, size: 17),
                                  label: const Text(
                                    'MIX PLAYLIST',
                                    style: TextStyle(fontWeight: FontWeight.bold),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // TAB 3: All Songs (Search Catalog + Local Device Upload)
  // -------------------------------------------------------------------------
  Widget _buildAllSongsTab() {
    final filtered = _catalogSongs.where((s) {
      if (_catalogSearchQuery.isEmpty) return true;
      final q = _catalogSearchQuery.toLowerCase();
      return (s['title'] ?? '').toString().toLowerCase().contains(q) ||
          (s['artist'] ?? '').toString().toLowerCase().contains(q);
    }).toList();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  style: const TextStyle(color: Colors.white),
                  onChanged: (v) => setState(() => _catalogSearchQuery = v),
                  decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search, color: Color(0xFF00E5FF)),
                    hintText: 'Search all uploaded & local songs...',
                    hintStyle: const TextStyle(color: Colors.white38),
                    filled: true,
                    fillColor: const Color(0xFF151026),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                onPressed: () => _pickAndUploadLocalAudioFile(),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF9D4EDD),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                ),
                icon: const Icon(Icons.upload_file, size: 18),
                label: const Text('Upload Local'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            itemCount: filtered.length,
            itemBuilder: (context, index) {
              final s = filtered[index];
              final url = s['audio_url']?.toString() ?? '';
              final isPlaying = _playingPreviewUrl == url && _previewPlayer.playing;
              return Card(
                color: const Color(0xFF141022),
                margin: const EdgeInsets.only(bottom: 8),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                child: ListTile(
                  leading: GestureDetector(
                    onTap: () => _togglePreviewUrl(url),
                    child: CircleAvatar(
                      backgroundColor: const Color(0xFF28194B),
                      child: Icon(
                        isPlaying ? Icons.pause : Icons.play_arrow,
                        color: const Color(0xFF00E5FF),
                      ),
                    ),
                  ),
                  title: Text(
                    s['title']?.toString() ?? 'Song',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    s['artist']?.toString() ?? 'Artist',
                    style: const TextStyle(color: Colors.white60, fontSize: 12),
                  ),
                  trailing: ElevatedButton.icon(
                    onPressed: () async {
                      if (_activePlaylist == null) {
                        final created = await DjApiService().createPlaylist(
                          name: 'My DJ Mix Playlist',
                          songs: [s],
                        );
                        if (created != null && mounted) {
                          setState(() => _activePlaylist = created);
                          await _loadInitialData();
                        }
                      } else {
                        final updated = await DjApiService().addSongsToPlaylist(
                          _activePlaylist!['id'].toString(),
                          [s],
                        );
                        if (updated != null && mounted) {
                          setState(() => _activePlaylist = updated);
                        }
                      }
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: const Color(0xFF7B2CBF),
                            content: Text('Added "${s['title']}" to ${_activePlaylist?['name'] ?? 'Playlist'}'),
                          ),
                        );
                      }
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF231942),
                      foregroundColor: const Color(0xFF00E5FF),
                    ),
                    icon: const Icon(Icons.add, size: 16),
                    label: const Text('Add', style: TextStyle(fontSize: 12)),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  // -------------------------------------------------------------------------
  // TAB 4: DJ Playlist Studio (BPM, Key, Waveform, Drag & Drop, Transition Editor, MIX PLAYLIST)
  // -------------------------------------------------------------------------
  Widget _buildDjStudioTab() {
    final pl = _activePlaylist;
    if (pl == null) {
      return Center(
        child: ElevatedButton.icon(
          onPressed: () => _showCreateOrEditPlaylistDialog(),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF9D4EDD),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          ),
          icon: const Icon(Icons.add),
          label: const Text('Create a DJ Playlist to Open Studio'),
        ),
      );
    }

    final playlistId = pl['id'].toString();
    final songs = (pl['songs'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();

    return Column(
      children: [
        // Studio Header Banner
        Container(
          padding: const EdgeInsets.all(14),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Color(0xFF21133E), Color(0xFF0F0B1D)],
            ),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      color: const Color(0xFF2B1E4A),
                      image: (pl['cover_url']?.toString() ?? '').isNotEmpty
                          ? DecorationImage(
                              image: NetworkImage(pl['cover_url'].toString()),
                              fit: BoxFit.cover,
                            )
                          : null,
                    ),
                    child: (pl['cover_url']?.toString() ?? '').isEmpty
                        ? const Icon(Icons.equalizer, color: Color(0xFF00E5FF), size: 32)
                        : null,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          pl['name']?.toString() ?? 'DJ Studio',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${songs.length} Songs • Total ${formatDjDuration((pl['total_duration_sec'] as num?) ?? 0)} • Avg ${pl['avg_bpm'] ?? 124} BPM',
                          style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12.5),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Drag & drop to reorder tracks • Tap transition pills to customize transitions',
                          style: TextStyle(color: Colors.white54, fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _showAddSongsSheet(playlistId),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF00E5FF),
                      side: const BorderSide(color: Color(0xFF00E5FF)),
                    ),
                    icon: const Icon(Icons.add, size: 17),
                    label: const Text('Add Songs'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () async {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Analyzing BPM, Musical Keys & Waveforms...')),
                      );
                      final analyzed = await DjApiService().analyzePlaylist(playlistId);
                      if (analyzed != null && mounted) {
                        setState(() => _activePlaylist = analyzed);
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white70,
                      side: const BorderSide(color: Colors.white24),
                    ),
                    icon: const Icon(Icons.analytics_outlined, size: 17),
                    label: const Text('Analyze BPM'),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _showMixingSettingsModal(playlistToMix: pl),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF9D4EDD),
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.auto_fix_high, size: 18),
                      label: const Text(
                        'MIX PLAYLIST',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // Reorderable Song Cards + Individual Transition Controls
        Expanded(
          child: songs.isEmpty
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.library_add, color: Colors.white24, size: 54),
                      const SizedBox(height: 10),
                      const Text(
                        'Add 5, 10, 20 or more songs to mix into one continuous DJ track',
                        style: TextStyle(color: Colors.white60, fontSize: 13),
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        onPressed: () => _showAddSongsSheet(playlistId),
                        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF00E5FF)),
                        icon: const Icon(Icons.add, color: Colors.black),
                        label: const Text('Add Songs Now', style: TextStyle(color: Colors.black)),
                      ),
                    ],
                  ),
                )
              : ReorderableListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 28),
                  itemCount: songs.length,
                  onReorder: (oldIndex, newIndex) async {
                    if (newIndex > oldIndex) newIndex -= 1;
                    final moved = songs.removeAt(oldIndex);
                    songs.insert(newIndex, moved);
                    setState(() {
                      _activePlaylist!['songs'] = songs;
                    });
                    final orderedIds = songs.map((s) => s['id'].toString()).toList();
                    final updated = await DjApiService()
                        .reorderPlaylistSongs(playlistId, orderedIds: orderedIds);
                    if (updated != null && mounted) {
                      setState(() => _activePlaylist = updated);
                    }
                  },
                  itemBuilder: (context, index) {
                    final song = songs[index];
                    final entryId = song['id'].toString();
                    final audioUrl = song['audio_url']?.toString() ?? '';
                    final isPlaying = _playingPreviewUrl == audioUrl && _previewPlayer.playing;
                    final wf = (song['waveform'] as List<dynamic>? ?? [])
                        .map((e) => (e as num).toDouble())
                        .toList();

                    return Column(
                      key: ValueKey(entryId),
                      children: [
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF151026),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.32)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  GestureDetector(
                                    onTap: () => _togglePreviewUrl(audioUrl),
                                    child: Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(10),
                                        color: const Color(0xFF28194B),
                                      ),
                                      child: Icon(
                                        isPlaying ? Icons.pause : Icons.play_arrow,
                                        color: const Color(0xFF00E5FF),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${index + 1}. ${song['title']}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.bold,
                                            fontSize: 14,
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        Text(
                                          '${song['artist']} • ${formatDjDuration((song['duration_sec'] as num?) ?? 210)}',
                                          style: const TextStyle(color: Colors.white60, fontSize: 12),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF00E5FF).withOpacity(0.15),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${song['bpm'] ?? 122} BPM\n${song['musical_key'] ?? '8A'}',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Color(0xFF00E5FF),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.delete_outline, color: Colors.white38, size: 20),
                                    onPressed: () async {
                                      final updated = await DjApiService()
                                          .removeSongFromPlaylist(playlistId, entryId);
                                      if (updated != null && mounted) {
                                        setState(() => _activePlaylist = updated);
                                      }
                                    },
                                  ),
                                  const Icon(Icons.drag_handle, color: Colors.white38),
                                ],
                              ),
                              const SizedBox(height: 8),
                              DjWaveformBar(
                                waveform: wf,
                                progress: isPlaying ? 0.5 : 0.0,
                                height: 26,
                              ),
                            ],
                          ),
                        ),
                        // Transition Editor Connector between Song[index] -> Song[index + 1]
                        if (index < songs.length - 1)
                          _buildTransitionConnector(
                            playlistId: playlistId,
                            songIndex: index,
                            fromSong: song,
                            toSong: songs[index + 1],
                          ),
                      ],
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildTransitionConnector({
    required String playlistId,
    required int songIndex,
    required Map<String, dynamic> fromSong,
    required Map<String, dynamic> toSong,
  }) {
    final effect = fromSong['transition_effect']?.toString() ?? 'Beat Crossfade';
    final dur = (fromSong['transition_duration'] as num?)?.toInt() ?? 10;

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: () => _showSingleTransitionEditorModal(
          playlistId: playlistId,
          songIndex: songIndex,
          fromSong: fromSong,
          toSong: toSong,
        ),
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0xFF21153B),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: const Color(0xFF00E5FF).withOpacity(0.45)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.swap_vert, color: Color(0xFF00E5FF), size: 16),
              const SizedBox(width: 6),
              Text(
                'Transition ${songIndex + 1}→${songIndex + 2}: $effect (${dur}s) • Tap to Edit / Preview',
                style: const TextStyle(
                  color: Color(0xFF00E5FF),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showSingleTransitionEditorModal({
    required String playlistId,
    required int songIndex,
    required Map<String, dynamic> fromSong,
    required Map<String, dynamic> toSong,
  }) async {
    String effect = fromSong['transition_effect']?.toString() ?? 'Beat Crossfade';
    int transDur = (fromSong['transition_duration'] as num?)?.toInt() ?? 10;
    double customBpm = (fromSong['bpm'] as num?)?.toDouble() ?? 124.0;
    double customGain = (fromSong['custom_gain'] as num?)?.toDouble() ?? 1.0;
    bool isRenderingPreview = false;

    await showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF141024),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Edit Transition: ${fromSong['title']} → ${toSong['title']}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('Transition Effect:', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: _transitionEffects.map((eff) {
                      final isSel = effect == eff;
                      return ChoiceChip(
                        label: Text(eff, style: const TextStyle(fontSize: 12)),
                        selected: isSel,
                        selectedColor: const Color(0xFF9D4EDD),
                        labelStyle: const TextStyle(color: Colors.white),
                        onSelected: (_) => setModalState(() => effect = eff),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  const Text('Transition Duration:', style: TextStyle(color: Colors.white70, fontSize: 12)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [5, 10, 15, 20, 30].map((s) {
                      final isSel = transDur == s;
                      return ChoiceChip(
                        label: Text('${s}s'),
                        selected: isSel,
                        selectedColor: const Color(0xFF00E5FF),
                        labelStyle: TextStyle(color: isSel ? Colors.black : Colors.white),
                        onSelected: (_) => setModalState(() => transDur = s),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Track Tempo (BPM)', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      Text('${customBpm.round()} BPM', style: const TextStyle(color: Color(0xFF00E5FF))),
                    ],
                  ),
                  Slider(
                    value: customBpm.clamp(80, 165),
                    min: 80,
                    max: 165,
                    activeColor: const Color(0xFF00E5FF),
                    onChanged: (v) => setModalState(() => customBpm = v),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text('Track Volume Level', style: TextStyle(color: Colors.white70, fontSize: 12)),
                      Text('${(customGain * 100).round()}%', style: const TextStyle(color: Color(0xFF00E5FF))),
                    ],
                  ),
                  Slider(
                    value: customGain.clamp(0.4, 1.6),
                    min: 0.4,
                    max: 1.6,
                    activeColor: const Color(0xFF9D4EDD),
                    onChanged: (v) => setModalState(() => customGain = v),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: isRenderingPreview
                              ? null
                              : () async {
                                  setModalState(() => isRenderingPreview = true);
                                  final res = await DjApiService().previewTransition(
                                    playlistId,
                                    transitionIndex: songIndex,
                                    transitionDuration: transDur,
                                    transitionEffect: effect,
                                    targetBpm: customBpm,
                                  );
                                  setModalState(() => isRenderingPreview = false);
                                  if (res != null && res['preview_url'] != null) {
                                    await _togglePreviewUrl(res['preview_url'].toString());
                                  }
                                },
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFF00E5FF),
                            side: const BorderSide(color: Color(0xFF00E5FF)),
                          ),
                          icon: Icon(isRenderingPreview ? Icons.hourglass_top : Icons.play_arrow, size: 18),
                          label: Text(isRenderingPreview ? 'Rendering...' : 'Preview Transition'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ElevatedButton.icon(
                          onPressed: () async {
                            Navigator.pop(ctx);
                            final updated = await DjApiService().updateTrackSettings(
                              playlistId,
                              fromSong['id'].toString(),
                              customBpm: customBpm,
                              customGain: customGain,
                              transitionDuration: transDur,
                              transitionEffect: effect,
                            );
                            if (updated != null && mounted) {
                              setState(() => _activePlaylist = updated);
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF9D4EDD),
                            foregroundColor: Colors.white,
                          ),
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Save Transition'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  // -------------------------------------------------------------------------
  // TAB 5: My Mixes
  // -------------------------------------------------------------------------
  Widget _buildMyMixesTab() {
    if (_mixes.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.album_outlined, color: Colors.white24, size: 60),
            const SizedBox(height: 12),
            const Text(
              'No AI DJ Mixes Generated Yet',
              style: TextStyle(color: Colors.white70, fontSize: 16),
            ),
            const SizedBox(height: 8),
            const Text(
              'Open any playlist in DJ Studio and tap MIX PLAYLIST!',
              style: TextStyle(color: Colors.white54, fontSize: 12.5),
            ),
            const SizedBox(height: 14),
            ElevatedButton(
              onPressed: () => _tabController.animateTo(3),
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF9D4EDD)),
              child: const Text('Go to DJ Studio', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(14),
      itemCount: _mixes.length,
      itemBuilder: (context, index) {
        final m = _mixes[index];
        final status = m['status']?.toString() ?? 'processing';
        final progress = (m['progress'] as num?)?.toInt() ?? 0;
        final waveform = (m['waveform'] as List<dynamic>? ?? [])
            .map((e) => (e as num).toDouble())
            .toList();

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF151026),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: status == 'completed'
                  ? const Color(0xFF00E5FF).withOpacity(0.5)
                  : const Color(0xFF9D4EDD),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.album, color: Color(0xFF00E5FF), size: 36),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          m['name']?.toString() ?? 'DJ Mix',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            fontSize: 15.5,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${m['mix_style']} • ${m['song_count']} Songs • ${m['target_bpm']} BPM • ${formatDjDuration((m['duration_sec'] as num?) ?? 0)}',
                          style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline, color: Colors.white38),
                    onPressed: () async {
                      await DjApiService().deleteMix(m['id'].toString());
                      await _loadInitialData();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (status != 'completed') ...[
                LinearProgressIndicator(
                  value: (progress / 100.0).clamp(0.05, 1.0),
                  color: const Color(0xFF00E5FF),
                  backgroundColor: Colors.white12,
                  minHeight: 6,
                ),
                const SizedBox(height: 6),
                Text(
                  '$progress% — ${m['status_message'] ?? 'Processing audio...'}',
                  style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                ),
              ] else ...[
                DjWaveformBar(waveform: waveform, progress: 0.4, height: 30),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () {
                          setState(() => _activeMix = m);
                          _tabController.animateTo(5);
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF00E5FF),
                          foregroundColor: Colors.black,
                        ),
                        icon: const Icon(Icons.play_circle_fill, size: 18),
                        label: const Text(
                          'Open in Live DJ Player & Export',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

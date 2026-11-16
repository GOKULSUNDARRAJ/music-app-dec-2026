import 'dart:async';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:share_plus/share_plus.dart';
import 'services/audio_service.dart';
import 'services/dj_api_service.dart';
import 'services/listen_together_service.dart';
import 'widgets/dj_waveform_painter.dart';

class DjLivePlayerTab extends StatefulWidget {
  final Map<String, dynamic>? activeMix;
  final List<Map<String, dynamic>> allMixes;
  final ValueChanged<Map<String, dynamic>> onSelectMix;

  const DjLivePlayerTab({
    super.key,
    required this.activeMix,
    required this.allMixes,
    required this.onSelectMix,
  });

  @override
  State<DjLivePlayerTab> createState() => _DjLivePlayerTabState();
}

class _DjLivePlayerTabState extends State<DjLivePlayerTab> {
  final AudioPlayer _djPlayer = AudioPlayer();
  StreamSubscription<Duration>? _posSub;
  StreamSubscription<Duration?>? _durSub;
  StreamSubscription<PlayerState>? _stateSub;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _isPlaying = false;
  bool _isRepeat = false;
  bool _isShuffle = false;
  double _volume = 1.0;
  String? _loadedUrl;

  String _selectedFormat = 'mp3';
  int _selectedBitrate = 320;
  bool _isExporting = false;
  double? _downloadProgress;
  String? _downloadedFilePath;

  @override
  void initState() {
    super.initState();
    _posSub = _djPlayer.positionStream.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _durSub = _djPlayer.durationStream.listen((d) {
      if (mounted && d != null) setState(() => _duration = d);
    });
    _stateSub = _djPlayer.playerStateStream.listen((s) {
      if (!mounted) return;
      setState(() => _isPlaying = s.playing);
      if (s.processingState == ProcessingState.completed) {
        if (_isRepeat) {
          _djPlayer.seek(Duration.zero);
          _djPlayer.play();
        } else {
          _djPlayer.pause();
          _djPlayer.seek(Duration.zero);
        }
      }
    });
    _loadActiveMixAudio(autoPlay: false);
  }

  @override
  void didUpdateWidget(covariant DjLivePlayerTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldId = oldWidget.activeMix?['id']?.toString();
    final newId = widget.activeMix?['id']?.toString();
    final newUrl = widget.activeMix?['audio_url']?.toString() ?? '';
    if (newId != oldId || (newUrl.isNotEmpty && newUrl != _loadedUrl)) {
      _loadActiveMixAudio(autoPlay: true);
    }
  }

  Future<void> _loadActiveMixAudio({bool autoPlay = false}) async {
    final mix = widget.activeMix;
    if (mix == null) return;
    final url = mix['audio_url']?.toString() ?? '';
    if (url.isEmpty || url == _loadedUrl) {
      if (autoPlay && url.isNotEmpty && !_isPlaying) {
        if (ListenTogetherService().isInSession) {
          await ListenTogetherService().leaveCurrentSession(notifyBanner: true);
        }
        await AudioService().pause();
        await _djPlayer.play();
      }
      return;
    }
    try {
      _loadedUrl = url;
      await _djPlayer.setUrl(url);
      await _djPlayer.setVolume(_volume);
      if (autoPlay) {
        if (ListenTogetherService().isInSession) {
          await ListenTogetherService().leaveCurrentSession(notifyBanner: true);
        }
        await AudioService().pause();
        await _djPlayer.play();
      }
    } catch (e) {
      debugPrint('[DjLivePlayerTab] error loading mix url: $e');
    }
  }

  @override
  void dispose() {
    _posSub?.cancel();
    _durSub?.cancel();
    _stateSub?.cancel();
    _djPlayer.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> get _timeline {
    final raw = widget.activeMix?['timeline'] as List<dynamic>? ?? [];
    return raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  int get _currentTimelineIndex {
    final list = _timeline;
    if (list.isEmpty) return 0;
    final sec = _position.inMilliseconds / 1000.0;
    for (int i = list.length - 1; i >= 0; i--) {
      final start = (list[i]['start_sec'] as num?)?.toDouble() ?? 0.0;
      if (sec >= start) return i;
    }
    return 0;
  }

  void _jumpToTrackCue(int index) {
    final list = _timeline;
    if (index < 0 || index >= list.length) return;
    final startSec = (list[index]['start_sec'] as num?)?.toDouble() ?? 0.0;
    _djPlayer.seek(Duration(milliseconds: (startSec * 1000).round()));
    if (!_isPlaying) {
      AudioService().pause();
      _djPlayer.play();
    }
  }

  Future<void> _exportAndDownload() async {
    final mix = widget.activeMix;
    if (mix == null || _isExporting) return;
    setState(() {
      _isExporting = true;
      _downloadProgress = 0.02;
      _downloadedFilePath = null;
    });

    final mixId = mix['id'].toString();
    final exp = await DjApiService().exportMix(
      mixId,
      format: _selectedFormat,
      bitrate: _selectedBitrate,
    );

    if (!mounted) return;
    if (exp != null && exp['export_url'] != null) {
      final exportUrl = exp['export_url'].toString();
      final ext = _selectedFormat == 'wav' ? 'wav' : '${_selectedBitrate}kbps.mp3';
      final fileName = '${mix['name'] ?? 'DJ_Mix'}_$ext';
      final savedPath = await DjApiService().downloadMixToDevice(
        exportUrl,
        fileName,
        onProgress: (p) {
          if (mounted) setState(() => _downloadProgress = p);
        },
      );
      if (mounted) {
        setState(() {
          _isExporting = false;
          _downloadProgress = null;
          _downloadedFilePath = savedPath;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF7B2CBF),
            content: Text(
              savedPath != null
                  ? 'Downloaded continuous DJ Mix (${_selectedFormat.toUpperCase()} $_selectedBitrate kbps)!'
                  : 'Mix exported! Ready at $exportUrl',
            ),
          ),
        );
      }
    } else {
      setState(() {
        _isExporting = false;
        _downloadProgress = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final mix = widget.activeMix;
    if (mix == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.album_outlined, color: Color(0xFF9D4EDD), size: 64),
              const SizedBox(height: 14),
              const Text(
                'No Active DJ Mix Selected',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              const Text(
                'Open a playlist in DJ Studio and tap MIX PLAYLIST, or select one of your mixes from My Mixes.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white60, fontSize: 13),
              ),
              if (widget.allMixes.isNotEmpty) ...[
                const SizedBox(height: 18),
                ElevatedButton.icon(
                  onPressed: () => widget.onSelectMix(widget.allMixes.first),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF00E5FF),
                    foregroundColor: Colors.black,
                  ),
                  icon: const Icon(Icons.play_arrow),
                  label: Text('Load "${widget.allMixes.first['name']}"'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final timeline = _timeline;
    final currIdx = _currentTimelineIndex;
    final currentTrack = timeline.isNotEmpty ? timeline[currIdx] : null;
    final nextTrack = (timeline.isNotEmpty && currIdx + 1 < timeline.length)
        ? timeline[currIdx + 1]
        : null;

    final totalSec = _duration.inMilliseconds > 0
        ? _duration.inMilliseconds / 1000.0
        : ((mix['duration_sec'] as num?)?.toDouble() ?? 1.0);
    final posSec = _position.inMilliseconds / 1000.0;
    final progress = (posSec / (totalSec > 0 ? totalSec : 1.0)).clamp(0.0, 1.0);
    final waveform = (mix['waveform'] as List<dynamic>? ?? [])
        .map((e) => (e as num).toDouble())
        .toList();
    final currentBpm = currentTrack?['bpm'] ?? mix['target_bpm'] ?? 126.0;

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 32),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // Top Deck Status Bar
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF9D4EDD).withOpacity(0.2),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF9D4EDD)),
                ),
                child: Text(
                  'STYLE: ${(mix['mix_style'] ?? 'DJ Mix').toString().toUpperCase()}',
                  style: const TextStyle(
                    color: Color(0xFF00E5FF),
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF00E5FF).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFF00E5FF)),
                ),
                child: Text(
                  '$currentBpm BPM • ${currentTrack?['musical_key'] ?? '8A'}',
                  style: const TextStyle(
                    color: Color(0xFF00E5FF),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Spinning DJ Turntable Deck
          DjSpinningTurntable(
            isPlaying: _isPlaying,
            coverUrl: (currentTrack?['cover_url'] ?? mix['cover_url'] ?? '').toString(),
            bpm: (currentBpm as num).toDouble(),
            size: 185,
          ),
          const SizedBox(height: 18),

          // Current Playing & Next Song Banner
          Text(
            currentTrack?['title']?.toString() ?? mix['name']?.toString() ?? 'DJ Mix',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 19,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            currentTrack?['artist']?.toString() ?? '${mix['song_count'] ?? timeline.length} Continuous Mixed Tracks',
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          if (nextTrack != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF17122A),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.skip_next, color: Color(0xFF00E5FF), size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      'UP NEXT: ${nextTrack['title']} (${nextTrack['transition_effect'] ?? 'Beat Crossfade'})',
                      style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 18),

          // Animated Interactive Waveform Scrubber
          DjWaveformBar(
            waveform: waveform,
            progress: progress,
            height: 48,
            onSeek: (frac) {
              final targetMs = (frac * totalSec * 1000).round();
              _djPlayer.seek(Duration(milliseconds: targetMs));
            },
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDjDuration(posSec),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
              Text(
                formatDjDuration(totalSec),
                style: const TextStyle(color: Colors.white70, fontSize: 12),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // DJ Playback Controls (Shuffle, Prev Cue, Play/Pause, Next Cue, Repeat)
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                onPressed: () => setState(() => _isShuffle = !_isShuffle),
                icon: Icon(
                  Icons.shuffle,
                  color: _isShuffle ? const Color(0xFF00E5FF) : Colors.white54,
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                iconSize: 34,
                onPressed: () => _jumpToTrackCue((currIdx - 1).clamp(0, timeline.length - 1)),
                icon: const Icon(Icons.skip_previous, color: Colors.white),
              ),
              const SizedBox(width: 12),
              GestureDetector(
                onTap: () async {
                  if (_isPlaying) {
                    await _djPlayer.pause();
                  } else {
                    await AudioService().pause();
                    await _djPlayer.play();
                  }
                },
                child: Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [Color(0xFF9D4EDD), Color(0xFF00E5FF)],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: const Color(0xFF00E5FF).withOpacity(0.4),
                        blurRadius: 18,
                      ),
                    ],
                  ),
                  child: Icon(
                    _isPlaying ? Icons.pause : Icons.play_arrow,
                    color: Colors.white,
                    size: 34,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              IconButton(
                iconSize: 34,
                onPressed: () => _jumpToTrackCue((currIdx + 1).clamp(0, timeline.length - 1)),
                icon: const Icon(Icons.skip_next, color: Colors.white),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => setState(() => _isRepeat = !_isRepeat),
                icon: Icon(
                  Icons.repeat,
                  color: _isRepeat ? const Color(0xFF00E5FF) : Colors.white54,
                ),
              ),
            ],
          ),

          // Volume Slider
          Row(
            children: [
              const Icon(Icons.volume_mute, color: Colors.white54, size: 20),
              Expanded(
                child: Slider(
                  value: _volume,
                  activeColor: const Color(0xFF9D4EDD),
                  inactiveColor: Colors.white12,
                  onChanged: (v) {
                    setState(() => _volume = v);
                    _djPlayer.setVolume(v);
                  },
                ),
              ),
              const Icon(Icons.volume_up, color: Colors.white54, size: 20),
            ],
          ),
          const SizedBox(height: 16),

          // Export & Download Mixed Playlist Card
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF151026),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFF9D4EDD).withOpacity(0.4)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Export & Share Continuous DJ Mix',
                  style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    ChoiceChip(
                      label: const Text('MP3'),
                      selected: _selectedFormat == 'mp3',
                      selectedColor: const Color(0xFF9D4EDD),
                      labelStyle: const TextStyle(color: Colors.white),
                      onSelected: (_) => setState(() => _selectedFormat = 'mp3'),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('WAV (Lossless)'),
                      selected: _selectedFormat == 'wav',
                      selectedColor: const Color(0xFF9D4EDD),
                      labelStyle: const TextStyle(color: Colors.white),
                      onSelected: (_) => setState(() => _selectedFormat = 'wav'),
                    ),
                  ],
                ),
                if (_selectedFormat == 'mp3') ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [128, 192, 256, 320].map((br) {
                      return ChoiceChip(
                        label: Text('$br kbps'),
                        selected: _selectedBitrate == br,
                        selectedColor: const Color(0xFF00E5FF),
                        labelStyle: TextStyle(
                          color: _selectedBitrate == br ? Colors.black : Colors.white70,
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                        ),
                        onSelected: (_) => setState(() => _selectedBitrate = br),
                      );
                    }).toList(),
                  ),
                ],
                if (_downloadProgress != null) ...[
                  const SizedBox(height: 10),
                  LinearProgressIndicator(
                    value: _downloadProgress,
                    color: const Color(0xFF00E5FF),
                    backgroundColor: Colors.white12,
                  ),
                ],
                if (_downloadedFilePath != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Saved to device: $_downloadedFilePath',
                    style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 11.5),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: _isExporting ? null : _exportAndDownload,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF9D4EDD),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        icon: const Icon(Icons.download, size: 18),
                        label: Text(
                          _isExporting
                              ? 'Exporting...'
                              : 'Download ${_selectedFormat.toUpperCase()}',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    OutlinedButton.icon(
                      onPressed: () {
                        final url = mix['audio_url']?.toString() ?? '';
                        Share.share(
                          'Listen to my AI DJ Mix "${mix['name']}" (${mix['mix_style']}) on Aruvi Music! $url',
                        );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFF00E5FF),
                        side: const BorderSide(color: Color(0xFF00E5FF)),
                        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
                      ),
                      icon: const Icon(Icons.share, size: 18),
                      label: const Text('Share'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),

          // Continuous Mix Timeline Queue
          if (timeline.isNotEmpty) ...[
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Mix Tracklist & Cue Points (Tap to Jump)',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15),
              ),
            ),
            const SizedBox(height: 10),
            for (int i = 0; i < timeline.length; i++)
              Builder(builder: (context) {
                final item = timeline[i];
                final isCurr = i == currIdx;
                final startSec = (item['start_sec'] as num?)?.toDouble() ?? 0.0;
                return Card(
                  color: isCurr ? const Color(0xFF28194B) : const Color(0xFF141022),
                  margin: const EdgeInsets.only(bottom: 8),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: BorderSide(
                      color: isCurr ? const Color(0xFF00E5FF) : Colors.white10,
                    ),
                  ),
                  child: ListTile(
                    onTap: () => _jumpToTrackCue(i),
                    leading: CircleAvatar(
                      backgroundColor: isCurr ? const Color(0xFF00E5FF) : const Color(0xFF231C38),
                      child: Text(
                        '${i + 1}',
                        style: TextStyle(
                          color: isCurr ? Colors.black : Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    title: Text(
                      item['title']?.toString() ?? 'Track ${i + 1}',
                      style: TextStyle(
                        color: isCurr ? const Color(0xFF00E5FF) : Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 13.5,
                      ),
                    ),
                    subtitle: Text(
                      '${item['artist']} • ${item['bpm']} BPM • ${item['musical_key']} • ${item['transition_effect']}',
                      style: const TextStyle(color: Colors.white60, fontSize: 11.5),
                    ),
                    trailing: Text(
                      formatDjDuration(startSec),
                      style: const TextStyle(color: Color(0xFF00E5FF), fontSize: 12),
                    ),
                  ),
                );
              }),
          ],
        ],
      ),
    );
  }
}

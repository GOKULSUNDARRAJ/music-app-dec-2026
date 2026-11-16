import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:http/http.dart' as http;
import '../models/audio_model.dart';
import 'database_service.dart';
import 'monetization_service.dart';

class DownloadService extends ChangeNotifier {
  static final DownloadService _instance = DownloadService._internal();
  factory DownloadService() => _instance;
  DownloadService._internal();

  final Map<String, double> _downloadProgress = {};
  final Map<String, double> _singleSongProgress = {};
  final Set<String> _downloadedSongIds = {};
  Map<String, double> get downloadProgress => _downloadProgress;
  Set<String> get downloadedSongIds => _downloadedSongIds;

  bool isSongDownloaded(String? songId) {
    if (songId == null || songId.isEmpty) return false;
    return _downloadedSongIds.contains(songId);
  }

  void syncDownloadedSongIds(Set<String> ids) {
    _downloadedSongIds
      ..clear()
      ..addAll(ids);
    notifyListeners();
  }

  Future<Set<String>> refreshDownloadedSongIds() async {
    try {
      final ids = await DatabaseService().getAllDownloadedSongIds();
      _downloadedSongIds
        ..clear()
        ..addAll(ids);
      notifyListeners();
    } catch (e) {
      debugPrint('Error refreshing downloaded song IDs: $e');
    }
    return _downloadedSongIds;
  }

  bool isDownloading(String categoryId) {
    return _downloadProgress.containsKey(categoryId);
  }

  double getProgress(String categoryId) {
    return _downloadProgress[categoryId] ?? 0.0;
  }

  bool isSingleDownloading(String songId) {
    return _singleSongProgress.containsKey(songId);
  }

  double getSingleProgress(String songId) {
    return _singleSongProgress[songId] ?? 0.0;
  }

  Future<bool> _streamDownloadToFile(
    Uri uri,
    File destinationFile, {
    required void Function(double fraction) onChunkProgress,
  }) async {
    final client = http.Client();
    IOSink? sink;
    try {
      final request = http.Request('GET', uri);
      final streamedResponse = await client.send(request);
      if (streamedResponse.statusCode != 200) {
        return false;
      }

      final int totalBytes = streamedResponse.contentLength ?? 0;
      int receivedBytes = 0;
      int lastNotifiedMs = 0;
      sink = destinationFile.openWrite();

      await for (final chunk in streamedResponse.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastNotifiedMs >= 60) {
          lastNotifiedMs = nowMs;
          final double fraction = totalBytes > 0
              ? (receivedBytes / totalBytes).clamp(0.01, 0.99)
              : (receivedBytes / (5 * 1024 * 1024)).clamp(0.01, 0.95);
          onChunkProgress(fraction);
        }
      }

      await sink.flush();
      await sink.close();
      sink = null;
      onChunkProgress(1.0);
      return true;
    } catch (e) {
      debugPrint('Error streaming download $uri: $e');
      try {
        await sink?.close();
      } catch (_) {}
      return false;
    } finally {
      client.close();
    }
  }

  Future<bool> downloadPlaylist(String categoryId, String categoryName, List<AudioModel> songs) async {
    if (songs.isEmpty || isDownloading(categoryId)) return false;

    final monetization = MonetizationService();
    if (!monetization.canDownload) return false;

    // Immediately show progress indicator (1%) at tap time before any async I/O
    _downloadProgress[categoryId] = 0.01;
    notifyListeners();

    try {
      final dir = await getApplicationDocumentsDirectory();
      
      // Download playlist cover in background without blocking song #1 progress
      if (songs.isNotEmpty && songs[0].imageUrl != null && songs[0].imageUrl!.isNotEmpty) {
        () async {
          try {
            final imgUri = Uri.parse(songs[0].imageUrl!);
            final imgResponse = await http.get(imgUri);
            if (imgResponse.statusCode == 200) {
              final imgFile = File('${dir.path}/playlist_$categoryId.jpg');
              await imgFile.writeAsBytes(imgResponse.bodyBytes);
            }
          } catch (e) {
            debugPrint('Error downloading playlist image: $e');
          }
        }();
      }

      final int totalSongs = songs.length;
      int completed = 0;
      for (int i = 0; i < totalSongs; i++) {
        final song = songs[i];
        if (song.songId == null || song.audioUrl == null || song.audioUrl!.isEmpty) {
          completed++;
          _downloadProgress[categoryId] = (completed / totalSongs).clamp(0.01, 1.0);
          notifyListeners();
          continue;
        }

        final String sId = song.songId!;

        // Check if already downloaded
        final isDownloaded = await DatabaseService().isDownloaded(sId);
        if (isDownloaded) {
          await DatabaseService().updateDownloadCategory(sId, categoryId, categoryName);
          _downloadedSongIds.add(sId);
          completed++;
          _downloadProgress[categoryId] = (completed / totalSongs).clamp(0.01, 1.0);
          notifyListeners();
          continue;
        }

        // Stream Download Audio with live byte-level progress
        _singleSongProgress[sId] = 0.01;
        notifyListeners();
        try {
          final uri = Uri.parse(song.audioUrl!);
          final file = File('${dir.path}/song_$sId.mp3');
          final ok = await _streamDownloadToFile(
            uri,
            file,
            onChunkProgress: (songFraction) {
              _singleSongProgress[sId] = songFraction.clamp(0.01, 0.99);
              final overall = ((completed + songFraction) / totalSongs).clamp(0.01, 0.99);
              _downloadProgress[categoryId] = overall;
              notifyListeners();
            },
          );

          if (ok) {
            song.categoryName = categoryName;
            song.categoryId = categoryId;

            await DatabaseService().insertDownload(song, file.path, isPlaylist: true);
            _downloadedSongIds.add(sId);
            _singleSongProgress.remove(sId);
            notifyListeners();

            // Download song cover image in background without delaying check icon or next song
            if (song.imageUrl != null && song.imageUrl!.isNotEmpty) {
              final String imgUrl = song.imageUrl!;
              () async {
                try {
                  final imgUri = Uri.parse(imgUrl);
                  final imgResponse = await http.get(imgUri);
                  if (imgResponse.statusCode == 200) {
                    final imgFile = File('${dir.path}/song_$sId.jpg');
                    await imgFile.writeAsBytes(imgResponse.bodyBytes);
                  }
                } catch (e) {
                  debugPrint('Failed to download song image $sId: $e');
                }
              }();
            }
          }
        } catch (e) {
          debugPrint('Error downloading song $sId: $e');
        } finally {
          _singleSongProgress.remove(sId);
        }

        completed++;
        _downloadProgress[categoryId] = (completed / totalSongs).clamp(0.01, 1.0);
        notifyListeners();
      }
      _downloadProgress[categoryId] = 1.0;
      notifyListeners();
      return true;
    } catch (e) {
      debugPrint('Error in downloadPlaylist: $e');
      return false;
    } finally {
      await Future.delayed(const Duration(milliseconds: 300));
      _downloadProgress.remove(categoryId);
      notifyListeners();
    }
  }

  Future<bool> downloadSingleSong(AudioModel song) async {
    if (song.songId == null || song.audioUrl == null || song.audioUrl!.isEmpty) return false;
    final String sId = song.songId!;

    final monetization = MonetizationService();
    if (!monetization.canDownload) return false;

    _singleSongProgress[sId] = 0.01;
    notifyListeners();

    try {
      final isSingle = await DatabaseService().isSingleDownloaded(sId);
      if (isSingle) {
        _downloadedSongIds.add(sId);
        _singleSongProgress[sId] = 1.0;
        notifyListeners();
        return true;
      }

      final isDownloaded = await DatabaseService().isDownloaded(sId);
      if (isDownloaded) {
        await DatabaseService().markAsSingleDownload(sId);
        _downloadedSongIds.add(sId);
        _singleSongProgress[sId] = 1.0;
        notifyListeners();
        return true;
      }

      final dir = await getApplicationDocumentsDirectory();
      final uri = Uri.parse(song.audioUrl!);
      final file = File('${dir.path}/song_$sId.mp3');

      final ok = await _streamDownloadToFile(
        uri,
        file,
        onChunkProgress: (fraction) {
          _singleSongProgress[sId] = fraction.clamp(0.01, 0.99);
          notifyListeners();
        },
      );

      if (ok) {
        await DatabaseService().insertDownload(song, file.path, isSingle: true);
        _downloadedSongIds.add(sId);
        _singleSongProgress[sId] = 1.0;
        notifyListeners();

        if (song.imageUrl != null && song.imageUrl!.isNotEmpty) {
          final String imgUrl = song.imageUrl!;
          () async {
            try {
              final imgUri = Uri.parse(imgUrl);
              final imgResponse = await http.get(imgUri);
              if (imgResponse.statusCode == 200) {
                final imgFile = File('${dir.path}/song_$sId.jpg');
                await imgFile.writeAsBytes(imgResponse.bodyBytes);
              }
            } catch (e) {
              debugPrint('Failed to download song image $sId: $e');
            }
          }();
        }
        return true;
      }
      return false;
    } catch (e) {
      debugPrint('Error downloading single song $sId: $e');
      return false;
    } finally {
      _singleSongProgress.remove(sId);
      notifyListeners();
    }
  }

  Future<void> removeSingleSong(AudioModel song) async {
    if (song.songId == null) return;
    final String sId = song.songId!;

    try {
      // Immediately update in-memory state so UI checkmarks disappear at t=0ms
      _downloadedSongIds.remove(sId);
      notifyListeners();

      await DatabaseService().removeDownload(sId);

      final dir = await getApplicationDocumentsDirectory();
      final audioFile = File('${dir.path}/song_$sId.mp3');
      if (audioFile.existsSync()) {
        await audioFile.delete();
      }

      final imgFile = File('${dir.path}/song_$sId.jpg');
      if (imgFile.existsSync()) {
        await imgFile.delete();
      }
    } catch (e) {
      debugPrint('Error removing single song $sId: $e');
    }
  }
}

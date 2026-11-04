import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:palette_generator/palette_generator.dart';

Color getAvatarColor(String text) {
  // Always return the light brown color as requested by the user
  return const Color(0xFFB36B46);
}

/// Shared memory cache and fast downsampled extractor for album art colors.
/// Avoids decoding full-resolution images on the UI thread during page and bottom-sheet animations.
class PaletteCache {
  static final Map<String, Color> _dominantColors = {};
  static final Map<String, Color> _miniPlayerColors = {};
  static final Map<String, Color> _playlistColors = {};
  static final Map<String, Future<void>> _inFlight = {};

  static String _normalizeKey(String? imageUrl) {
    if (imageUrl == null) return '';
    return imageUrl.trim();
  }

  static Color? getDominantColor(String? imageUrl) {
    final key = _normalizeKey(imageUrl);
    if (key.isEmpty) return null;
    return _dominantColors[key];
  }

  static Color? getMiniPlayerColor(String? imageUrl) {
    final key = _normalizeKey(imageUrl);
    if (key.isEmpty) return null;
    return _miniPlayerColors[key];
  }

  static Color? getPlaylistColor(String? imageUrl) {
    final key = _normalizeKey(imageUrl);
    if (key.isEmpty) return null;
    return _playlistColors[key];
  }

  static Future<void> warmUp(String? imageUrl) {
    final key = _normalizeKey(imageUrl);
    if (key.isEmpty) return Future.value();
    if (_dominantColors.containsKey(key) &&
        _miniPlayerColors.containsKey(key) &&
        _playlistColors.containsKey(key)) {
      return Future.value();
    }
    return _inFlight.putIfAbsent(key, () async {
      try {
        final ImageProvider resizedProvider = ResizeImage(
          CachedNetworkImageProvider(key),
          width: 24,
          height: 24,
        );
        final PaletteGenerator generator = await PaletteGenerator.fromImageProvider(
          resizedProvider,
          size: const Size(24, 24),
          maximumColorCount: 8,
        );

        final Color dominant = generator.dominantColor?.color ??
            generator.vibrantColor?.color ??
            generator.mutedColor?.color ??
            const Color(0xFF1E1E1E);
        _dominantColors[key] = dominant;

        if (generator.dominantColor != null) {
          _playlistColors[key] = _darken(generator.dominantColor!.color, 0.3);
        } else {
          _playlistColors[key] = _darken(dominant, 0.3);
        }

        Color miniSelected;
        if (generator.darkMutedColor != null) {
          miniSelected = generator.darkMutedColor!.color;
        } else if (generator.darkVibrantColor != null) {
          miniSelected = generator.darkVibrantColor!.color;
        } else if (generator.mutedColor != null) {
          miniSelected = _darken(generator.mutedColor!.color, 0.35);
        } else if (generator.dominantColor != null) {
          miniSelected = _darken(generator.dominantColor!.color, 0.45);
        } else {
          miniSelected = const Color(0xFF242628);
        }

        final hsl = HSLColor.fromColor(miniSelected);
        if (hsl.lightness > 0.24) {
          miniSelected = hsl.withLightness(0.20).toColor();
        } else if (hsl.lightness < 0.12) {
          miniSelected = hsl.withLightness(0.16).toColor();
        }
        _miniPlayerColors[key] = miniSelected;
      } catch (e) {
        debugPrint('Failed to extract palette: $e');
      } finally {
        _inFlight.remove(key);
      }
    });
  }

  static Color _darken(Color c, [double amount = .1]) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness - amount).clamp(0.0, 1.0)).toColor();
  }
}

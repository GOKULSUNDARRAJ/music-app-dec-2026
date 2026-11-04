import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';

/// A safe network image widget that:
/// - Uses CachedNetworkImage to avoid repeated downloads
/// - Renders immediately from memory/disk cache with zero fade/spinner delay
/// - Gracefully handles AVIF/WebP decode failures on Android < 12
class SafeNetworkImage extends StatelessWidget {
  final String? url;
  final double? width;
  final double? height;
  final BoxFit fit;
  final Widget? placeholder;
  final BorderRadius? borderRadius;
  final int? memCacheWidth;
  final int? memCacheHeight;

  const SafeNetworkImage({
    Key? key,
    required this.url,
    this.width,
    this.height,
    this.fit = BoxFit.cover,
    this.placeholder,
    this.borderRadius,
    this.memCacheWidth,
    this.memCacheHeight,
  }) : super(key: key);

  static String normalizeUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return '';
    String cleanUrl = rawUrl.trim();
    if (cleanUrl.startsWith('/uploads/')) {
      cleanUrl = 'http://aruvi.thirai.net$cleanUrl';
    } else if (cleanUrl.startsWith('uploads/')) {
      cleanUrl = 'http://aruvi.thirai.net/$cleanUrl';
    } else if (cleanUrl.contains('192.168.0.188:3000')) {
      cleanUrl = cleanUrl
          .replaceAll('http://192.168.0.188:3000', 'http://aruvi.thirai.net')
          .replaceAll('https://192.168.0.188:3000', 'http://aruvi.thirai.net');
    } else if (cleanUrl.contains('localhost:3000')) {
      cleanUrl = cleanUrl
          .replaceAll('http://localhost:3000', 'http://aruvi.thirai.net')
          .replaceAll('https://localhost:3000', 'http://aruvi.thirai.net');
    }
    return cleanUrl;
  }

  @override
  Widget build(BuildContext context) {
    final Widget fallback = placeholder ??
        Container(
          width: width,
          height: height,
          color: const Color(0xFF2B2B2B),
          child: const Icon(Icons.music_note, color: Colors.white54, size: 32),
        );

    final String cleanUrl = normalizeUrl(url);
    if (cleanUrl.isEmpty) return _wrap(fallback);

    final Widget image = CachedNetworkImage(
      imageUrl: cleanUrl,
      width: width,
      height: height,
      fit: fit,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (context, url) => _wrap(
        Container(
          width: width,
          height: height,
          color: const Color(0xFF2B2B2B),
        ),
      ),
      errorWidget: (context, url, error) {
        debugPrint('SafeNetworkImage: Failed to load $url — $error');
        return _wrap(fallback);
      },
    );

    return _wrap(image);
  }

  Widget _wrap(Widget child) {
    if (borderRadius != null) {
      return ClipRRect(borderRadius: borderRadius!, child: child);
    }
    return child;
  }
}

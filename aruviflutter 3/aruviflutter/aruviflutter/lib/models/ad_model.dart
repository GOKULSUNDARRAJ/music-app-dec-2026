import 'package:flutter/foundation.dart';

class AdModel {
  final int id;
  final String adTitle;
  final String adType;
  final String mediaUrl;
  final String imageUrl;
  final String redirectUrl;

  AdModel({
    required this.id,
    required this.adTitle,
    required this.adType,
    required this.mediaUrl,
    required this.imageUrl,
    required this.redirectUrl,
  });

  factory AdModel.fromJson(Map<String, dynamic> json) {
    String mUrl = json['mediaUrl'] ?? '';
    if (mUrl.isNotEmpty && mUrl.startsWith('/')) {
      mUrl = 'http://aruvi.thirai.net$mUrl';
    }
    String iUrl = json['imageUrl'] ?? '';
    if (iUrl.isNotEmpty && iUrl.startsWith('/')) {
      iUrl = 'http://aruvi.thirai.net$iUrl';
    }

    return AdModel(
      id: json['id'],
      adTitle: json['adTitle'],
      adType: json['adType'] ?? 'audio',
      mediaUrl: mUrl,
      imageUrl: iUrl,
      redirectUrl: json['redirectUrl'] ?? '',
    );
  }
}

import 'artist_category.dart';
import 'audio_model.dart';

class PlaylistSection {
  String? sectionId;
  String? sectionTitle;
  String? id;
  String? source;
  String? type;
  Map<String, dynamic>? reason;
  List<ArtistCategory> categories;
  List<AudioModel> songs;
  int layoutType;
  int spanCount;

  PlaylistSection({
    this.sectionId,
    this.sectionTitle,
    this.id,
    this.source,
    this.type,
    this.reason,
    this.categories = const [],
    this.songs = const [],
    this.layoutType = 1,
    this.spanCount = 2,
  });

  factory PlaylistSection.fromJson(Map<String, dynamic> json) {
    var categoriesList = json['categories'] as List? ?? [];
    List<ArtistCategory> parsedCategories = categoriesList.map((c) => ArtistCategory.fromJson(c)).toList();

    var songsList = json['songs'] as List? ?? [];
    List<AudioModel> parsedSongs = songsList.map((s) => AudioModel.fromJson(s)).toList();

    final typeStr = json['type']?.toString().toLowerCase();
    if (parsedCategories.isEmpty && json['items'] != null && json['items'] is List && typeStr != 'song') {
      parsedCategories = (json['items'] as List).map((c) => ArtistCategory.fromJson(c)).toList();
    }
    if (parsedSongs.isEmpty && json['items'] != null && json['items'] is List && typeStr == 'song') {
      parsedSongs = (json['items'] as List).map((s) => AudioModel.fromJson(s)).toList();
    }

    return PlaylistSection(
      sectionId: json['sectionId']?.toString() ?? json['id']?.toString(),
      id: json['id']?.toString(),
      sectionTitle: json['sectionTitle']?.toString() ?? json['title']?.toString() ?? json['sectionName']?.toString(),
      source: json['source']?.toString(),
      type: typeStr,
      reason: json['reason'] is Map<String, dynamic> ? json['reason'] as Map<String, dynamic> : null,
      layoutType: json['layoutType'] != null ? int.tryParse(json['layoutType'].toString()) ?? 1 : 1,
      spanCount: json['spanCount'] != null ? int.tryParse(json['spanCount'].toString()) ?? 2 : 2,
      categories: parsedCategories,
      songs: parsedSongs,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'sectionId': sectionId,
      'id': id,
      'sectionTitle': sectionTitle,
      'source': source,
      'type': type,
      'reason': reason,
      'layoutType': layoutType,
      'spanCount': spanCount,
      'categories': categories.map((c) => c.toJson()).toList(),
      'songs': songs.map((s) => s.toJson()).toList(),
    };
  }
}


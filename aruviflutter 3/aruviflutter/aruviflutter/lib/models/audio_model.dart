class AudioModel {
  String? songId;
  String? audioName;
  String? audioUrl;
  String? categoryName;
  String? categoryId;
  String? imageUrl;
  String? downloadPath;
  bool isDownloaded;
  int? fileSize;
  String? duration;
  int? durationInMillis;
  String? playlistId;
  String? lyrics;
  String? actorName;
  String? heroineName;
  String? singerName;
  String? movieName;
  String? musicDirector;
  String? releaseYear;
  String? genre;

  AudioModel({
    this.songId,
    this.audioName,
    this.audioUrl,
    this.categoryName,
    this.categoryId,
    this.imageUrl,
    this.downloadPath,
    this.isDownloaded = false,
    this.fileSize,
    this.duration,
    this.durationInMillis,
    this.playlistId,
    this.lyrics,
    this.actorName,
    this.heroineName,
    this.singerName,
    this.movieName,
    this.musicDirector,
    this.releaseYear,
    this.genre,
  });

  static String? normalizeMediaUrl(dynamic url) {
    if (url == null) return null;
    String str = url.toString().trim();
    if (str.isEmpty) return '';
    if (str.startsWith('/uploads/')) return 'http://aruvi.thirai.net$str';
    if (str.startsWith('uploads/')) return 'http://aruvi.thirai.net/$str';
    if (str.contains('192.168.0.188:3000')) {
      str = str.replaceAll('http://192.168.0.188:3000', 'http://aruvi.thirai.net')
               .replaceAll('https://192.168.0.188:3000', 'http://aruvi.thirai.net');
    }
    if (str.contains('localhost:3000')) {
      str = str.replaceAll('http://localhost:3000', 'http://aruvi.thirai.net')
               .replaceAll('https://localhost:3000', 'http://aruvi.thirai.net');
    }
    return str;
  }

  factory AudioModel.fromJson(Map<String, dynamic> json) {
    return AudioModel(
      songId: json['songId']?.toString() ?? json['id']?.toString(),
      audioName: json['audioName'] ?? json['song_name'] ?? json['name'],
      audioUrl: normalizeMediaUrl(json['audioUrl'] ?? json['song_url'] ?? json['url']),
      categoryName: json['categoryName'] ?? json['category'] ?? json['artist'] ?? json['artist_name'],
      categoryId: json['categoryId']?.toString() ?? json['category_id']?.toString(),
      imageUrl: normalizeMediaUrl(json['imageUrl'] ?? json['song_image'] ?? json['image']),
      isDownloaded: json['isDownloaded'] ?? false,
      fileSize: json['fileSize'] != null ? int.tryParse(json['fileSize'].toString()) : null,
      duration: json['duration'],
      playlistId: json['playlistId']?.toString(),
      lyrics: json['lyrics'],
      actorName: json['actorName'] ?? json['actor'] ?? json['actor_name'],
      heroineName: json['heroineName'] ?? json['heroine'] ?? json['heroine_name'],
      singerName: json['singerName'] ?? json['singer'] ?? json['singer_name'] ?? json['singers'],
      movieName: json['movieName'] ?? json['movie'] ?? json['movie_name'],
      musicDirector: json['musicDirector'] ?? json['music_director'] ?? json['music'] ?? json['musicDirectorName'],
      releaseYear: json['releaseYear']?.toString(),
      genre: json['genre'],
    );
  }

  String get displaySubtitle {
    final parts = <String>[];
    void addPart(String? val) {
      if (val != null) {
        final clean = val.trim();
        if (clean.isNotEmpty &&
            clean.toLowerCase() != 'unknown' &&
            clean.toLowerCase() != 'unknown artist' &&
            clean.toLowerCase() != 'null' &&
            !parts.contains(clean)) {
          parts.add(clean);
        }
      }
    }

    // Prioritize actor name, then music director, then singer
    if (actorName != null && actorName!.trim().isNotEmpty) {
      addPart(actorName);
    } else if (heroineName != null && heroineName!.trim().isNotEmpty) {
      addPart(heroineName);
    }

    addPart(musicDirector);
    addPart(singerName);

    if (parts.isNotEmpty) {
      return parts.join(' • ');
    }

    if (movieName != null &&
        movieName!.trim().isNotEmpty &&
        movieName!.trim().toLowerCase() != 'unknown' &&
        movieName!.trim().toLowerCase() != 'unknown artist') {
      return movieName!.trim();
    }

    if (categoryName != null &&
        categoryName!.trim().isNotEmpty &&
        categoryName!.trim().toLowerCase() != 'unknown' &&
        categoryName!.trim().toLowerCase() != 'unknown artist') {
      return categoryName!.trim();
    }

    return 'Unknown Artist';
  }

  Map<String, dynamic> toJson() {
    return {
      'songId': songId,
      'audioName': audioName,
      'audioUrl': audioUrl,
      'categoryName': categoryName,
      'category': categoryName,
      'categoryId': categoryId,
      'imageUrl': imageUrl,
      'isDownloaded': isDownloaded,
      'downloadPath': downloadPath,
      'fileSize': fileSize,
      'duration': duration,
      'playlistId': playlistId,
      'lyrics': lyrics,
      'actorName': actorName,
      'heroineName': heroineName,
      'singerName': singerName,
      'movieName': movieName,
      'musicDirector': musicDirector,
      'releaseYear': releaseYear,
      'genre': genre,
    };
  }
}

const { Section, Category, Song, RecentlyPlayed, Like } = require('../models');

const formatEntityId = (prefix, value) => `${prefix}_${String(value).padStart(3, '0')}`;

const getContentData = async (req, res, next, contentType) => {
  try {
    contentType = contentType.replace(/\s+/g, '').toLowerCase();
    const sections = await Section.findAll({
      where: { contentType },
      order: [['id', 'ASC']],
      include: [
        {
          model: Category,
          as: 'categories',
          required: false,
          order: [['id', 'ASC']],
          include: [
            {
              model: Song,
              as: 'songs',
              required: false
            }
          ]
        }
      ]
    });

    const userLikedSongs = new Set();
    const userLikedCategories = new Set();

    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    const normalizeUrl = (url) => {
      if (!url) return '';
      if (url.startsWith('/uploads/')) return `${baseUrl}${url}`;
      if (url.includes('localhost:')) return url.replace(/http:\/\/localhost:\d+/, baseUrl);
      if (!url.startsWith('http')) return `${baseUrl}${url.startsWith('/') ? '' : '/'}${url}`;
      return url;
    };
    
    if (req.userId) {
      const likes = await Like.findAll({ where: { userId: req.userId } });
      likes.forEach(l => {
        if (l.categoryId) userLikedCategories.add(l.categoryId);
        if (l.songId) userLikedSongs.add(l.songId);
      });
    }

    const mappedSections = sections.map((section) => {
      const sectionData = section.toJSON();

      return {
        sectionId: formatEntityId('sec', sectionData.id),
        sectionTitle: sectionData.sectionTitle,
        layoutType: sectionData.layoutType,
        spanCount: sectionData.spanCount,
        categories: (sectionData.categories || []).map((category) => ({
          categoryId: formatEntityId('cat', category.id),
          categoryName: category.categoryName,
          categoryImage: normalizeUrl(category.categoryImage),
          adapterType: category.adapterType,
          isLiked: userLikedCategories.has(category.id),
          songs: (category.songs || []).map((song) => ({
            songId: formatEntityId('song', song.id),
            audioName: song.audioName,
            audioUrl: normalizeUrl(song.audioUrl),
            category: category.categoryName,
            categoryName: category.categoryName,
            imageUrl: normalizeUrl(song.imageUrl),
            categoryId: formatEntityId('cat', song.categoryId),
            isLiked: userLikedSongs.has(song.id),
            lyrics: song.lyrics || null,
            actorName: song.actorName || null,
            heroineName: song.heroineName || null,
            singerName: song.singerName || null,
            movieName: song.movieName || null,
            musicDirector: song.musicDirector || null,
            releaseYear: song.releaseYear || null,
            genre: song.genre || null
          }))
        }))
      };
    });

    // ── Prepend Recently Played if applicable ──
    if ((contentType === 'home' || contentType === 'all') && req.userId) {
      const recentPlays = await RecentlyPlayed.findAll({
        where: { userId: req.userId },
        limit: 10,
        order: [['playedAt', 'DESC']],
        include: [
          {
            model: Category,
            as: 'category',
            include: [{ model: Song, as: 'songs' }]
          }
        ]
      });

      if (recentPlays.length > 0) {
        const recentCategories = recentPlays
          .filter(rp => rp.category) // Ensure category exists
          .map(rp => ({
            categoryId: formatEntityId('cat', rp.category.id),
            categoryName: rp.category.categoryName,
            categoryImage: normalizeUrl(rp.category.categoryImage),
            adapterType: 4,
            isLiked: userLikedCategories.has(rp.category.id),
            songs: (rp.category.songs || []).map(song => ({
              songId: formatEntityId('song', song.id),
              audioName: song.audioName,
              audioUrl: normalizeUrl(song.audioUrl),
              category: rp.category.categoryName,
              categoryName: rp.category.categoryName,
              imageUrl: normalizeUrl(song.imageUrl),
              categoryId: formatEntityId('cat', song.categoryId),
              isLiked: userLikedSongs.has(song.id),
              lyrics: song.lyrics || null,
              actorName: song.actorName || null,
              heroineName: song.heroineName || null,
              singerName: song.singerName || null,
              movieName: song.movieName || null,
              musicDirector: song.musicDirector || null,
              releaseYear: song.releaseYear || null,
              genre: song.genre || null
            }))
          }));

        if (recentCategories.length > 0) {
          mappedSections.unshift({
            sectionId: 'sec_recent',
            sectionTitle: 'Recently Played',
            layoutType: 3,
            spanCount: 3,
            categories: recentCategories
          });
        }
      }
    }

    return res.status(200).json({ sections: mappedSections });
  } catch (error) {
    return next(error);
  }
};

exports.getHomeData = async (req, res, next) => getContentData(req, res, next, 'all');
exports.getDevotionalData = async (req, res, next) => getContentData(req, res, next, 'divotional');
exports.getArtistData = async (req, res, next) => getContentData(req, res, next, 'artist');

exports.getDynamicContentData = async (req, res, next) => {
  return getContentData(req, res, next, req.params.type);
};

exports.getLikedSongsSection = async (req, res, next) => {
  try {
    const userId = req.userId;
    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    const normalizeUrl = (url) => {
      if (!url) return '';
      if (url.startsWith('/uploads/')) return `${baseUrl}${url}`;
      if (url.includes('localhost:')) return url.replace(/http:\/\/localhost:\d+/, baseUrl);
      if (!url.startsWith('http')) return `${baseUrl}${url.startsWith('/') ? '' : '/'}${url}`;
      return url;
    };

    const likes = await Like.findAll({
      where: { userId, songId: { [require('sequelize').Op.ne]: null } },
      include: [
        {
          model: Song,
          as: 'song',
          include: [{ model: Category, as: 'category' }]
        }
      ]
    });

    const formatEntityId = (prefix, id) => `${prefix}_${String(id).padStart(3, '0')}`;

    const likedSongs = likes
      .filter(l => l.song)
      .map(l => ({
        songId: formatEntityId('song', l.song.id),
        audioName: l.song.audioName,
        audioUrl: normalizeUrl(l.song.audioUrl),
        category: l.song.category ? l.song.category.categoryName : 'Unknown',
        categoryName: l.song.category ? l.song.category.categoryName : 'Unknown',
        imageUrl: normalizeUrl(l.song.imageUrl),
        categoryId: l.song.categoryId ? formatEntityId('cat', l.song.categoryId) : null,
        isLiked: true,
        lyrics: l.song.lyrics || null,
        actorName: l.song.actorName || null,
        heroineName: l.song.heroineName || null,
        singerName: l.song.singerName || null,
        movieName: l.song.movieName || null,
        musicDirector: l.song.musicDirector || null,
        releaseYear: l.song.releaseYear || null,
        genre: l.song.genre || null
      }));

    const response = {
      success: true,
      section: {
        sectionId: "sec_liked",
        sectionTitle: "Your Liked Songs",
        layoutType: 1,
        spanCount: 1,
        categories: [
          {
            categoryId: "liked_playlist",
            categoryName: "Liked Songs",
            categoryImage: "https://example.com/liked_icon.png",
            adapterType: 1,
            isLiked: true,
            songs: likedSongs
          }
        ]
      }
    };

    return res.status(200).json(response);
  } catch (error) {
    return next(error);
  }
};




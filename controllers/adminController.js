const { Section, Category, Song, SongAttribute, User } = require('../models');
const crypto = require('crypto');

const adminUser = process.env.ADMIN_USER || 'admin';
const adminPass = process.env.ADMIN_PASS || 'admin123';

const getToken = () => Buffer.from(`${adminUser}:${adminPass}`).toString('base64');
const formatEntityId = (prefix, value) => `${prefix}_${String(value).padStart(3, '0')}`;
const sectionDto = (section) => ({
  ...section.toJSON(),
  sectionId: formatEntityId('sec', section.id)
});
const categoryDto = (category) => ({
  ...category.toJSON(),
  categoryId: formatEntityId('cat', category.id),
  sectionIdFormatted: formatEntityId('sec', category.sectionId)
});
const songDto = (song) => {
  const json = song.toJSON ? song.toJSON() : song;
  const primaryCatName = json.category?.categoryName || null;
  const junctionCatNames = Array.isArray(json.categories) ? json.categories.map(c => c.categoryName).filter(Boolean) : [];
  const allCategoryNames = Array.from(new Set([
    ...(primaryCatName ? [primaryCatName] : []),
    ...junctionCatNames
  ]));

  const categoryName = allCategoryNames.length > 0 ? allCategoryNames.join(', ') : null;
  const isAssigned = Boolean(json.categoryId || (json.categories && json.categories.length > 0));

  return {
    ...json,
    songId: formatEntityId('song', song.id),
    categoryIdFormatted: formatEntityId('cat', song.categoryId),
    categoryName,
    allCategoryNames,
    isAssigned
  };
};



exports.login = async (req, res) => {
  const { username, password } = req.body;

  if (!username || !password) {
    return res.status(400).json({
      status: false,
      error_type: '400',
      message: 'username and password are required'
    });
  }

  if (username !== adminUser || password !== adminPass) {
    return res.status(401).json({
      status: false,
      error_type: '401',
      message: 'Invalid credentials'
    });
  }

  return res.status(200).json({
    status: true,
    error_type: '200',
    message: 'You are successfully logged in.',
    response: {
      userId: 1,
      userName: adminUser,
      userEmail: process.env.ADMIN_EMAIL || 'admin@musicapp.local',
      userMobile: process.env.ADMIN_MOBILE || '',
      userCountry: process.env.ADMIN_COUNTRY || 'India',
      userCountryId: process.env.ADMIN_COUNTRY_ID || '91',
      userCreatedDate: new Date().toISOString().replace('T', ' ').slice(0, 19),
      userCountryCode: process.env.ADMIN_COUNTRY_CODE || '91',
      token_type: 'Bearer',
      expires_in: 31536000,
      access_token: getToken(),
      refresh_token: crypto.randomBytes(64).toString('hex')
    }
  });
};

exports.getDashboardCounts = async (req, res, next) => {
  try {
    const User = require('../models/User');
    const { contentType } = req.query;

    let sectionCount, categoryCount, songCount;

    if (contentType && contentType !== 'all') {
      sectionCount = await Section.count({ where: { contentType } });
      
      const sections = await Section.findAll({ where: { contentType }, attributes: ['id'] });
      const sectionIds = sections.map(s => s.id);
      
      categoryCount = await Category.count({ where: { sectionId: sectionIds } });
      
      const { Op } = require('sequelize');
      songCount = await Song.count({
        where: {
          [Op.or]: [
            { categoryId: null },
            { '$category.section.contentType$': contentType }
          ]
        },
        include: [
          {
            model: Category,
            as: 'category',
            required: false,
            attributes: [],
            include: [
              {
                model: Section,
                as: 'section',
                required: false,
                attributes: []
              }
            ]
          }
        ]
      });
    } else {
      sectionCount = await Section.count();
      categoryCount = await Category.count();
      songCount = await Song.count();
    }

    const users = await User.count();
    return res.status(200).json({ sections: sectionCount, categories: categoryCount, songs: songCount, users });
  } catch (error) {
    return next(error);
  }
};

exports.createSection = async (req, res, next) => {
  try {
    const { sectionTitle, layoutType = 1, spanCount = 1, contentType = 'home' } = req.body;

    if (!sectionTitle) {
      return res.status(400).json({ message: 'sectionTitle is required' });
    }


    const section = await Section.create({ sectionTitle, layoutType, spanCount, contentType });
    return res.status(201).json(sectionDto(section));
  } catch (error) {
    return next(error);
  }
};

exports.getSections = async (req, res, next) => {
  try {
    const where = {};
    if (req.query.contentType && req.query.contentType !== 'all') {
      where.contentType = req.query.contentType;
    }
    const sections = await Section.findAll({ where, order: [['id', 'DESC']] });
    return res.status(200).json(sections.map(sectionDto));
  } catch (error) {
    return next(error);
  }
};

exports.updateSection = async (req, res, next) => {
  try {
    const section = await Section.findByPk(req.params.id);

    if (!section) {
      return res.status(404).json({ message: 'Section not found' });
    }

    const { sectionTitle, layoutType, spanCount, contentType } = req.body;


    await section.update({
      sectionTitle: sectionTitle ?? section.sectionTitle,
      layoutType: layoutType ?? section.layoutType,
      spanCount: spanCount ?? section.spanCount,
      contentType: contentType ?? section.contentType
    });

    return res.status(200).json(sectionDto(section));
  } catch (error) {
    return next(error);
  }
};

exports.deleteSection = async (req, res, next) => {
  try {
    const section = await Section.findByPk(req.params.id);

    if (!section) {
      return res.status(404).json({ message: 'Section not found' });
    }

    await section.destroy();
    return res.status(200).json({ message: 'Section deleted' });
  } catch (error) {
    return next(error);
  }
};

exports.createCategory = async (req, res, next) => {
  try {
    const {
      categoryName,
      adapterType = 1,
      sectionId
    } = req.body;
    let categoryImage = req.body.categoryImage || '';

    if (req.file) {
      categoryImage = req.file.fileUrl || req.file.publicUrl;
      if (!process.env.FIREBASE_PROJECT_ID) {
        const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
        categoryImage = `${baseUrl}/uploads/${req.file.filename}`;
      }
    }

    let parsedSectionId = sectionId ? Number(sectionId) : null;

    if (!categoryName) {
      return res.status(400).json({ message: 'categoryName is required' });
    }

    if (parsedSectionId) {
      const section = await Section.findByPk(parsedSectionId);
      if (!section) {
        return res.status(400).json({ message: 'Invalid sectionId: section does not exist' });
      }
    }

    const category = await Category.create({
      categoryName,
      categoryImage,
      adapterType,
      sectionId: parsedSectionId
    });

    return res.status(201).json(categoryDto(category));
  } catch (error) {
    return next(error);
  }
};

exports.getCategories = async (req, res, next) => {
  try {
    const { Op } = require('sequelize');
    const where = {};
    const include = [];
    if (req.query.sectionId) {
      if (req.query.sectionId === 'unassigned') {
        where.sectionId = null;
      } else {
        where.sectionId = req.query.sectionId;
      }
    }
    if (req.query.contentType && req.query.contentType !== 'all') {
      include.push({
        model: Section,
        as: 'section',
        required: false,
        attributes: []
      });
      where[Op.or] = [
        { sectionId: null },
        { '$section.contentType$': req.query.contentType }
      ];
    }

    const categories = await Category.findAll({
      where,
      include,
      order: [['id', 'DESC']]
    });
    return res.status(200).json(categories.map(categoryDto));
  } catch (error) {
    return next(error);
  }
};

exports.updateCategory = async (req, res, next) => {
  try {
    const category = await Category.findByPk(req.params.id);

    if (!category) {
      return res.status(404).json({ message: 'Category not found' });
    }

    const { categoryName, adapterType, sectionId } = req.body;
    let categoryImage = req.body.categoryImage;
    let parsedSectionId = sectionId ? Number(sectionId) : null;

    if (req.file) {
      categoryImage = req.file.fileUrl || req.file.publicUrl;
      if (!process.env.FIREBASE_PROJECT_ID) {
        const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
        categoryImage = `${baseUrl}/uploads/${req.file.filename}`;
      }
    }

    if (parsedSectionId) {
      const section = await Section.findByPk(parsedSectionId);
      if (!section) {
        return res.status(400).json({ message: 'Invalid sectionId: section does not exist' });
      }
    }

    await category.update({
      categoryName: categoryName ?? category.categoryName,
      categoryImage: categoryImage !== undefined ? categoryImage : category.categoryImage,
      adapterType: adapterType ?? category.adapterType,
      sectionId: sectionId !== undefined ? parsedSectionId : category.sectionId
    });

    return res.status(200).json(categoryDto(category));
  } catch (error) {
    return next(error);
  }
};

exports.updateCategorySongs = async (req, res, next) => {
  const transaction = await require('../models').sequelize.transaction();
  try {
    const categoryId = req.params.id;
    const { selectedSongIds } = req.body; // Array of song IDs

    if (!Array.isArray(selectedSongIds)) {
      return res.status(400).json({ message: 'selectedSongIds must be an array' });
    }

    const category = await Category.findByPk(categoryId);
    if (!category) {
      await transaction.rollback();
      return res.status(404).json({ message: 'Category not found' });
    }

    const { Op } = require('sequelize');
    const { SongCategory } = require('../models');
    const numericSongIds = selectedSongIds.map(id => Number(id)).filter(id => !isNaN(id));

    // Use Many-to-Many association to update SongCategories table
    await category.setSongs(numericSongIds, { transaction });

    // Set categoryId on newly selected songs
    if (numericSongIds.length > 0) {
      await Song.update(
        { categoryId: categoryId },
        { where: { id: numericSongIds }, transaction }
      );
      // Unset primary categoryId for songs that were in this category but are no longer selected
      await Song.update(
        { categoryId: null },
        { where: { categoryId: categoryId, id: { [Op.notIn]: numericSongIds } }, transaction }
      );
    } else {
      // If no songs selected, unset categoryId for all songs in this category
      await Song.update(
        { categoryId: null },
        { where: { categoryId: categoryId }, transaction }
      );
    }

    // For any unselected song whose categoryId was set to null, check if it belongs to another category in SongCategories
    const otherCategoryLinks = await SongCategory.findAll({
      where: { categoryId: { [Op.ne]: categoryId } },
      transaction
    });

    for (const link of otherCategoryLinks) {
      await Song.update(
        { categoryId: link.categoryId },
        { where: { id: link.songId, categoryId: null }, transaction }
      );
    }

    await transaction.commit();
    return res.status(200).json({ message: 'Category songs updated successfully' });
  } catch (error) {
    if (transaction) await transaction.rollback();
    return next(error);
  }
};

exports.deleteCategory = async (req, res, next) => {
  try {
    const category = await Category.findByPk(req.params.id);

    if (!category) {
      return res.status(404).json({ message: 'Category not found' });
    }

    await category.destroy();
    return res.status(200).json({ message: 'Category deleted' });
  } catch (error) {
    return next(error);
  }
};

exports.createSong = async (req, res, next) => {
  try {
    const { audioName, audioUrl, imageUrl = '', categoryId, actorName, heroineName, singerName, movieName, musicDirector, releaseYear, genre } = req.body;

    if (!audioName || !audioUrl || !categoryId) {
      return res.status(400).json({ message: 'audioName, audioUrl and categoryId are required' });
    }

    const category = await Category.findByPk(categoryId);
    if (!category) {
      return res.status(400).json({ message: 'Invalid categoryId: category does not exist' });
    }

    const song = await Song.create({ audioName, audioUrl, imageUrl, categoryId, actorName, heroineName, singerName, movieName, musicDirector, releaseYear, genre });
    
    // Support multiple categories natively through SongCategories
    const catsToSet = req.body.categoryIds ? req.body.categoryIds : [categoryId];
    await song.setCategories(catsToSet);


    return res.status(201).json(songDto(song));
  } catch (error) {
    return next(error);
  }
};

exports.getSongs = async (req, res, next) => {
  try {
    const { Op } = require('sequelize');
    const where = {};

    const categoryInclude = {
      model: Category,
      as: 'category',
      required: false,
      attributes: ['id', 'categoryName', 'sectionId']
    };

    if (req.query.contentType && req.query.contentType !== 'all') {
      where[Op.or] = [
        { categoryId: null },
        { '$category.sectionId$': null },
        { '$category.section.contentType$': req.query.contentType }
      ];

      categoryInclude.include = [
        {
          model: Section,
          as: 'section',
          required: false,
          attributes: ['id', 'contentType']
        }
      ];
    }

    if (req.query.categoryId) {
      if (req.query.categoryId === 'unassigned') {
        where.categoryId = null;
      } else {
        where.categoryId = req.query.categoryId;
      }
    }

    const include = [
      categoryInclude,
      {
        model: Category,
        as: 'categories',
        through: { attributes: [] },
        attributes: ['id', 'categoryName']
      }
    ];

    const songs = await Song.findAll({
      where,
      include,
      order: [['id', 'DESC']]
    });
    return res.status(200).json(songs.map(songDto));
  } catch (error) {
    return next(error);
  }
};

exports.updateSong = async (req, res, next) => {
  try {
    const song = await Song.findByPk(req.params.id);

    if (!song) {
      return res.status(404).json({ message: 'Song not found' });
    }

    const { audioName, audioUrl, imageUrl, categoryId, actorName, heroineName, singerName, movieName, musicDirector, releaseYear, genre } = req.body;

    if (categoryId) {
      const category = await Category.findByPk(categoryId);
      if (!category) {
        return res.status(400).json({ message: 'Invalid categoryId: category does not exist' });
      }
    }

    await song.update({
      audioName: audioName ?? song.audioName,
      audioUrl: audioUrl ?? song.audioUrl,
      imageUrl: imageUrl ?? song.imageUrl,
      categoryId: categoryId ?? song.categoryId,
      actorName: actorName !== undefined ? actorName : song.actorName,
      heroineName: heroineName !== undefined ? heroineName : song.heroineName,
      singerName: singerName !== undefined ? singerName : song.singerName,
      movieName: movieName !== undefined ? movieName : song.movieName,
      musicDirector: musicDirector !== undefined ? musicDirector : song.musicDirector,
      releaseYear: releaseYear !== undefined ? releaseYear : song.releaseYear,
      genre: genre !== undefined ? genre : song.genre
    });

    if (req.body.categoryIds || categoryId) {
      const catsToSet = req.body.categoryIds ? req.body.categoryIds : [categoryId];
      await song.setCategories(catsToSet);
    }



    return res.status(200).json(songDto(song));
  } catch (error) {
    return next(error);
  }
};

exports.deleteSong = async (req, res, next) => {
  try {
    const song = await Song.findByPk(req.params.id);

    if (!song) {
      return res.status(404).json({ message: 'Song not found' });
    }

    await song.destroy();
    return res.status(200).json({ message: 'Song deleted' });
  } catch (error) {
    return next(error);
  }
};

exports.uploadSongs = async (req, res, next) => {
  const transaction = await require('../models').sequelize.transaction();
  try {
    const { categoryId, imageUrl } = req.body;
    const files = req.files;

    if (!files || files.length === 0) {
      return res.status(400).json({ message: 'No files uploaded' });
    }

    const { Song, Category } = require('../models');
    
    let category = null;
    if (categoryId) {
      category = await Category.findByPk(categoryId);
      if (!category) {
        await transaction.rollback();
        return res.status(404).json({ message: `Category ${categoryId} not found` });
      }
    }

    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    
    const songData = [];
    // If we have files, we assume the first is audio, and the rest (if any) could be image or more audio.
    // In 'Single-Single' mode, we send 1 or 2 files.
    
    const audioFile = files.find(f => f.mimetype.startsWith('audio/'));
    const imageFile = files.find(f => f.mimetype.startsWith('image/'));

    if (!audioFile) {
      await transaction.rollback();
      return res.status(400).json({ message: 'No audio file found in upload' });
    }

    let audioUrl = '';
    let finalImageUrl = imageUrl || '';
    
    if (process.env.FIREBASE_PROJECT_ID) {
      audioUrl = audioFile.fileUrl || audioFile.publicUrl;
      if (imageFile) finalImageUrl = imageFile.fileUrl || imageFile.publicUrl;
    } else {
      audioUrl = `/uploads/${audioFile.filename}`;
      if (imageFile) finalImageUrl = `/uploads/${imageFile.filename}`;
    }

    const newSong = {
      audioName: req.body.audioName || audioFile.originalname.replace(/\.[^/.]+$/, ""),
      audioUrl: audioUrl,
      imageUrl: finalImageUrl,
      categoryId: categoryId ? Number(categoryId) : null,
      actorName: req.body.actorName || null,
      heroineName: req.body.heroineName || null,
      singerName: req.body.singerName || null,
      movieName: req.body.movieName || null,
      musicDirector: req.body.musicDirector || null,
      releaseYear: req.body.releaseYear || null,
      genre: req.body.genre || null
    };

    const song = await Song.create(newSong, { transaction });
    await transaction.commit();

    return res.status(201).json({
      message: `Song uploaded successfully`,
      song: songDto(song)
    });
  } catch (error) {
    console.error('Upload Error:', error);
    if (transaction) await transaction.rollback();
    return next(error);
  }
};

exports.bulkCreateSongs = async (req, res, next) => {
  const transaction = await require('../models').sequelize.transaction();
  try {
    const { songs } = req.body;
    
    if (!Array.isArray(songs) || songs.length === 0) {
      await transaction.rollback();
      return res.status(400).json({ message: 'Songs array is required' });
    }

    // Basic validation
    const categoryIds = [...new Set(songs.map(s => Number(s.categoryId)))];
    const categories = await Category.findAll({ where: { id: categoryIds }, transaction });
    if (categories.length !== categoryIds.length) {
      await transaction.rollback();
      return res.status(400).json({ message: 'One or more invalid category IDs' });
    }

    const createdSongs = await Song.bulkCreate(songs.map(s => ({
      audioName: s.audioName,
      audioUrl: s.audioUrl,
      imageUrl: s.imageUrl || '',
      categoryId: Number(s.categoryId),
      actorName: s.actorName || null,
      heroineName: s.heroineName || null,
      singerName: s.singerName || null,
      movieName: s.movieName || null,
      musicDirector: s.musicDirector || null,
      releaseYear: s.releaseYear || null,
      genre: s.genre || null
    })), { transaction });

    // Populate SongCategories many-to-many junction table
    const { SongCategory } = require('../models');
    if (SongCategory) {
      const songCategories = createdSongs.map(song => ({
        songId: song.id,
        categoryId: song.categoryId
      }));
      await SongCategory.bulkCreate(songCategories, { transaction });
    }

    await transaction.commit();
    return res.status(201).json(createdSongs.map(songDto));
  } catch (error) {
    await transaction.rollback();
    return next(error);
  }
};

exports.fetchUrlMetadata = async (req, res, next) => {
  try {
    const { url } = req.query;
    if (!url) {
      return res.status(400).json({ message: 'URL query parameter is required' });
    }

    const response = await fetch(url, { 
      headers: { 'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64)' } 
    });
    
    if (!response.ok) {
      return res.status(response.status).json({ message: 'Failed to fetch' });
    }

    const html = await response.text();
    
    const titleMatch = html.match(/<title>([^<]*)<\/title>/i);
    const title = titleMatch ? titleMatch[1].trim() : '';

    const ogImageMatch1 = html.match(/<meta[^>]*property=["']og:image["'][^>]*content=["'](.*?)["']/i);
    const ogImageMatch2 = html.match(/<meta[^>]*content=["'](.*?)["'][^>]*property=["']og:image["']/i);
    let imageUrl = '';
    if (ogImageMatch1) imageUrl = ogImageMatch1[1];
    else if (ogImageMatch2) imageUrl = ogImageMatch2[1];

    return res.status(200).json({ title, imageUrl });
  } catch (error) {
    console.error('fetchUrlMetadata error', error);
    return res.status(500).json({ message: 'Error fetching metadata' });
  }
};

exports.getUsers = async (req, res, next) => {
  try {
    const User = require('../models/User');
    const users = await User.findAll({
      order: [['id', 'DESC']],
      attributes: { exclude: ['userPassword'] }
    });
    return res.status(200).json(users);
  } catch (error) {
    return next(error);
  }
};

exports.deleteUser = async (req, res, next) => {
  try {
    const User = require('../models/User');
    const user = await User.findByPk(req.params.id);

    if (!user) {
      return res.status(404).json({ message: 'User not found' });
    }

    await user.destroy();
    return res.status(200).json({ message: 'User deleted' });
  } catch (error) {
    return next(error);
  }
};

// ─── Update Song Lyrics ────────────────────────────────────────────────────────
exports.updateLyrics = async (req, res, next) => {
  try {
    const { id } = req.params;
    const { lyrics } = req.body;

    const song = await Song.findByPk(id);
    if (!song) {
      return res.status(404).json({ status: false, message: 'Song not found' });
    }

    await song.update({ lyrics: lyrics || null });

    return res.status(200).json({
      status: true,
      message: 'Lyrics updated successfully',
      songId: id,
      hasLyrics: !!lyrics
    });
  } catch (error) {
    return next(error);
  }
};

exports.getAttributes = async (req, res, next) => {
  try {
    const { type } = req.query;
    const where = type ? { type } : {};
    const attributes = await SongAttribute.findAll({ where, order: [['name', 'ASC']] });
    res.json(attributes);
  } catch (error) {
    next(error);
  }
};

exports.createAttribute = async (req, res, next) => {
  try {
    const { type, name } = req.body;
    if (!type || !name) return res.status(400).json({ message: 'Type and name are required' });
    const attribute = await SongAttribute.create({ type, name });
    res.status(201).json(attribute);
  } catch (error) {
    if (error.name === 'SequelizeUniqueConstraintError') {
      return res.status(400).json({ message: 'Attribute already exists' });
    }
    next(error);
  }
};

exports.deleteAttribute = async (req, res, next) => {
  try {
    const { id } = req.params;
    const attribute = await SongAttribute.findByPk(id);
    if (!attribute) return res.status(404).json({ message: 'Attribute not found' });
    await attribute.destroy();
    res.json({ message: 'Attribute deleted successfully' });
  } catch (error) {
    next(error);
  }
};



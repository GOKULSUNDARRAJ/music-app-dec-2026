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
      const { Op } = require('sequelize');
      sectionCount = await Section.count({ where: { contentType: { [Op.ne]: 'community_published' } } });
      categoryCount = await Category.count({ where: { ownerUserId: null } });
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
    const { Op } = require('sequelize');
    const where = {};
    if (req.query.contentType && req.query.contentType !== 'all') {
      where.contentType = req.query.contentType;
    } else {
      where.contentType = { [Op.ne]: 'community_published' };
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
    const isPaginated = req.query.page !== undefined || req.query.limit !== undefined;
    const include = [];
    const baseConditions = [];

    if (req.query.contentType && req.query.contentType !== 'all') {
      include.push({
        model: Section,
        as: 'section',
        required: false,
        attributes: []
      });
      baseConditions.push({
        [Op.or]: [
          { sectionId: null },
          { '$section.contentType$': req.query.contentType },
          ...(req.query.contentType === 'mixsongs' ? [{ isUserPublished: true }] : [])
        ]
      });
    } else {
      baseConditions.push({ ownerUserId: null });
    }

    const filterConditions = [...baseConditions];

    if (req.query.sectionId) {
      if (req.query.sectionId === 'unassigned') {
        filterConditions.push({ sectionId: null });
      } else {
        filterConditions.push({ sectionId: req.query.sectionId });
      }
    }

    if (req.query.search && req.query.search.trim() !== '') {
      const q = req.query.search.trim();
      filterConditions.push({
        categoryName: { [Op.like]: `%${q}%` }
      });
    }

    const baseWhere = baseConditions.length > 0 ? { [Op.and]: baseConditions } : {};
    const finalWhere = filterConditions.length > 0 ? { [Op.and]: filterConditions } : {};

    if (isPaginated) {
      const page = Math.max(1, parseInt(req.query.page, 10) || 1);
      const limit = Math.max(1, Math.min(500, parseInt(req.query.limit, 10) || 36));
      const offset = (page - 1) * limit;

      const hasExtraFilters = filterConditions.length !== baseConditions.length;
      const [total, unfilteredTotal, categories] = await Promise.all([
        Category.count({ where: finalWhere, include }),
        hasExtraFilters ? Category.count({ where: baseWhere, include }) : Promise.resolve(null),
        Category.findAll({
          where: finalWhere,
          include,
          order: [['id', 'DESC']],
          limit,
          offset,
          subQuery: false
        })
      ]);

      const items = categories.map(categoryDto);
      return res.status(200).json({
        items,
        total,
        unfilteredTotal: unfilteredTotal !== null ? unfilteredTotal : total,
        page,
        limit,
        hasMore: offset + items.length < total
      });
    }

    const categories = await Category.findAll({
      where: finalWhere,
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

exports.getCategorySongs = async (req, res, next) => {
  try {
    const category = await Category.findByPk(req.params.id, {
      include: [
        {
          model: Song,
          as: 'songs',
          through: { attributes: [] }
        },
        {
          model: Section,
          as: 'section',
          attributes: ['id', 'sectionTitle']
        }
      ]
    });

    if (!category) {
      return res.status(404).json({ message: 'Category not found' });
    }

    const directSongs = await Song.findAll({ where: { categoryId: category.id } });
    const songMap = new Map();
    (category.songs || []).forEach(s => songMap.set(s.id, s));
    directSongs.forEach(s => songMap.set(s.id, s));
    const allSongs = Array.from(songMap.values());

    return res.status(200).json({
      category: categoryDto(category),
      songs: allSongs.map(songDto)
    });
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
    const { sequelize } = require('../models');
    const isPaginated = req.query.page !== undefined || req.query.limit !== undefined;

    const categoryInclude = {
      model: Category,
      as: 'category',
      required: false,
      attributes: ['id', 'categoryName', 'sectionId']
    };

    const baseConditions = [];
    const needCategoryJoinForWhere = Boolean(req.query.contentType && req.query.contentType !== 'all');

    if (needCategoryJoinForWhere) {
      baseConditions.push({
        [Op.or]: [
          { categoryId: null },
          { '$category.sectionId$': null },
          { '$category.section.contentType$': req.query.contentType }
        ]
      });

      categoryInclude.include = [
        {
          model: Section,
          as: 'section',
          required: false,
          attributes: ['id', 'contentType']
        }
      ];
    }

    const filterConditions = [...baseConditions];

    if (req.query.categoryId) {
      if (req.query.categoryId === 'unassigned') {
        filterConditions.push({
          [Op.and]: [
            { categoryId: null },
            sequelize.literal('NOT EXISTS (SELECT 1 FROM `SongCategories` sc WHERE sc.`songId` = `Song`.`id`)')
          ]
        });
      } else if (req.query.categoryId === 'assigned') {
        filterConditions.push({
          [Op.or]: [
            { categoryId: { [Op.ne]: null } },
            sequelize.literal('EXISTS (SELECT 1 FROM `SongCategories` sc WHERE sc.`songId` = `Song`.`id`)')
          ]
        });
      } else {
        const catIdNum = parseInt(req.query.categoryId, 10);
        if (!isNaN(catIdNum)) {
          filterConditions.push({
            [Op.or]: [
              { categoryId: catIdNum },
              sequelize.literal(`EXISTS (SELECT 1 FROM \`SongCategories\` sc WHERE sc.\`songId\` = \`Song\`.\`id\` AND sc.\`categoryId\` = ${catIdNum})`)
            ]
          });
        } else {
          filterConditions.push({ categoryId: req.query.categoryId });
        }
      }
    }

    if (req.query.actorName) filterConditions.push({ actorName: req.query.actorName });
    if (req.query.heroineName) filterConditions.push({ heroineName: req.query.heroineName });
    if (req.query.singerName) filterConditions.push({ singerName: req.query.singerName });
    if (req.query.movieName) filterConditions.push({ movieName: req.query.movieName });
    if (req.query.musicDirector) filterConditions.push({ musicDirector: req.query.musicDirector });
    if (req.query.releaseYear) filterConditions.push({ releaseYear: String(req.query.releaseYear) });
    if (req.query.genre) filterConditions.push({ genre: req.query.genre });

    if (req.query.search && req.query.search.trim() !== '') {
      const q = req.query.search.trim();
      const searchOr = [
        { audioName: { [Op.like]: `%${q}%` } },
        { actorName: { [Op.like]: `%${q}%` } },
        { heroineName: { [Op.like]: `%${q}%` } },
        { singerName: { [Op.like]: `%${q}%` } },
        { movieName: { [Op.like]: `%${q}%` } },
        { musicDirector: { [Op.like]: `%${q}%` } },
        { genre: { [Op.like]: `%${q}%` } },
        { releaseYear: { [Op.like]: `%${q}%` } }
      ];
      const idMatch = q.match(/^(?:song_)?0*(\d+)$/i);
      if (idMatch) {
        searchOr.push({ id: parseInt(idMatch[1], 10) });
      }
      filterConditions.push({ [Op.or]: searchOr });
    }

    const baseWhere = baseConditions.length > 0 ? { [Op.and]: baseConditions } : {};
    const finalWhere = filterConditions.length > 0 ? { [Op.and]: filterConditions } : {};

    const fullInclude = [
      categoryInclude,
      {
        model: Category,
        as: 'categories',
        through: { attributes: [] },
        attributes: ['id', 'categoryName']
      }
    ];

    if (isPaginated) {
      const page = Math.max(1, parseInt(req.query.page, 10) || 1);
      const limit = Math.max(1, Math.min(500, parseInt(req.query.limit, 10) || 50));
      const offset = (page - 1) * limit;
      const countInclude = needCategoryJoinForWhere ? [categoryInclude] : [];
      const hasExtraFilters = filterConditions.length !== baseConditions.length;

      const tasks = [
        Song.count({ where: finalWhere, include: countInclude }),
        hasExtraFilters ? Song.count({ where: baseWhere, include: countInclude }) : Promise.resolve(null),
        Song.findAll({
          attributes: ['id'],
          where: finalWhere,
          include: countInclude,
          order: [['id', 'DESC']],
          limit,
          offset,
          subQuery: false,
          raw: true
        })
      ];

      if (req.query.includeFilters === 'true') {
        tasks.push(
          Promise.all([
            sequelize.query("SELECT DISTINCT `actorName` AS val FROM `songs` WHERE `actorName` IS NOT NULL AND `actorName` != '' ORDER BY `actorName` ASC", { type: sequelize.QueryTypes.SELECT }),
            sequelize.query("SELECT DISTINCT `heroineName` AS val FROM `songs` WHERE `heroineName` IS NOT NULL AND `heroineName` != '' ORDER BY `heroineName` ASC", { type: sequelize.QueryTypes.SELECT }),
            sequelize.query("SELECT DISTINCT `singerName` AS val FROM `songs` WHERE `singerName` IS NOT NULL AND `singerName` != '' ORDER BY `singerName` ASC", { type: sequelize.QueryTypes.SELECT }),
            sequelize.query("SELECT DISTINCT `movieName` AS val FROM `songs` WHERE `movieName` IS NOT NULL AND `movieName` != '' ORDER BY `movieName` ASC", { type: sequelize.QueryTypes.SELECT }),
            sequelize.query("SELECT DISTINCT `musicDirector` AS val FROM `songs` WHERE `musicDirector` IS NOT NULL AND `musicDirector` != '' ORDER BY `musicDirector` ASC", { type: sequelize.QueryTypes.SELECT }),
            sequelize.query("SELECT DISTINCT `releaseYear` AS val FROM `songs` WHERE `releaseYear` IS NOT NULL AND `releaseYear` != '' AND `releaseYear` != 'null' AND `releaseYear` != 'undefined' ORDER BY `releaseYear` DESC", { type: sequelize.QueryTypes.SELECT }),
            sequelize.query("SELECT DISTINCT `genre` AS val FROM `songs` WHERE `genre` IS NOT NULL AND `genre` != '' ORDER BY `genre` ASC", { type: sequelize.QueryTypes.SELECT })
          ])
        );
      }

      const [total, unfilteredTotal, idRows, filterLists] = await Promise.all(tasks);
      const pageIds = idRows.map(r => r.id);

      let songs = [];
      if (pageIds.length > 0) {
        songs = await Song.findAll({
          where: { id: { [Op.in]: pageIds } },
          include: fullInclude,
          order: [['id', 'DESC']]
        });
      }

      const items = songs.map(songDto);
      const responsePayload = {
        items,
        total,
        unfilteredTotal: unfilteredTotal !== null ? unfilteredTotal : total,
        page,
        limit,
        hasMore: offset + items.length < total
      };

      if (filterLists) {
        responsePayload.filterOptions = {
          actors: filterLists[0].map(r => r.val),
          heroines: filterLists[1].map(r => r.val),
          singers: filterLists[2].map(r => r.val),
          movies: filterLists[3].map(r => r.val),
          directors: filterLists[4].map(r => r.val),
          years: filterLists[5].map(r => String(r.val)),
          genres: filterLists[6].map(r => r.val)
        };
      }

      return res.status(200).json(responsePayload);
    }

    const songs = await Song.findAll({
      where: finalWhere,
      include: fullInclude,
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
    const monetizationService = require('../services/monetizationService');
    const settings = await monetizationService.getMonetizationSettings();
    const activeMode = settings.active_monetization_mode || 'ADVERTISEMENT';

    const users = await User.findAll({
      order: [['id', 'DESC']],
      attributes: { exclude: ['userPassword'] }
    });

    const enriched = await Promise.all(
      users.map(async (u) => {
        const json = u.toJSON();
        const subState = await monetizationService.getUserSubscriptionState(u.id);
        const latestSub = subState.subscription || null;
        const isActive = Boolean(subState.isActiveSubscriber);
        const isFreeTrial = Boolean(subState.isFreeTrial);
        const wasFreeTrial = Boolean(subState.wasFreeTrial);
        const isPaidActive = isActive && !isFreeTrial;
        const isPaidExpired = Boolean(subState.isExpiredSubscriber) && !wasFreeTrial;
        const freeTrialDaysRemaining = Number(subState.freeTrialDaysRemaining || 0);
        const effectiveStatus = isPaidActive
          ? 'active'
          : (isPaidExpired ? (subState.subscription_status || 'expired') : 'free');

        let currentUserMode = 'Ad Mode';
        if (isFreeTrial) {
          currentUserMode = `3-Month Trial (${freeTrialDaysRemaining} Days Left)`;
        } else if (isPaidActive) {
          currentUserMode = `Sub Mode (${latestSub?.planName || 'Active Subscriber'})`;
        } else if (activeMode === 'FREE') {
          currentUserMode = 'All Free Mode';
        } else if (activeMode === 'SUBSCRIPTION') {
          currentUserMode = 'Sub Mode';
        } else {
          currentUserMode = 'Ad Mode';
        }

        const latestCurrency = latestSub ? (latestSub.currency || 'GBP') : 'GBP';
        const latestPrice = latestSub ? Number(latestSub.price || 0) : null;
        const latestFormattedAmount = latestSub
          ? monetizationService.formatCurrencyAmount(latestPrice, latestCurrency)
          : null;

        return {
          ...json,
          subscription_status: effectiveStatus,
          effectiveSubscriptionStatus: effectiveStatus,
          subscription_expiry_date: (isPaidActive || isPaidExpired || isFreeTrial)
            ? (subState.subscription_expiry_date || null)
            : null,
          isPremium: isPaidActive,
          isFreeTrial,
          freeTrialDaysRemaining,
          currentUserMode,
          latestPaymentProvider: latestSub ? latestSub.paymentProvider : null,
          latestPlanName: latestSub ? latestSub.planName : null,
          latestBillingCycle: latestSub ? latestSub.billingCycle : null,
          latestPrice: (isPaidActive || isPaidExpired) ? latestPrice : 0,
          latestCurrency,
          latestFormattedAmount: (isPaidActive || isPaidExpired) ? latestFormattedAmount : null
        };
      })
    );

    return res.status(200).json(enriched);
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

// ─── Editorial Shelves Management ──────────────────────────────────────────────
exports.getEditorialShelves = async (req, res, next) => {
  try {
    const { EditorialShelf } = require('../models');
    const shelves = await EditorialShelf.findAll({ order: [['id', 'DESC']] });
    res.json(shelves);
  } catch (error) {
    next(error);
  }
};

exports.createEditorialShelf = async (req, res, next) => {
  try {
    const { EditorialShelf, RecommendationCache } = require('../models');
    const { title, subtitle, shelfType, itemIds, priority, layoutType, targetAudience, startDate, endDate, isActive, isPinned, pinnedPosition } = req.body;
    if (!title) return res.status(400).json({ message: 'Title is required' });

    const shelf = await EditorialShelf.create({
      title,
      subtitle,
      shelfType: shelfType || 'playlist',
      itemIds: Array.isArray(itemIds) ? itemIds : [],
      priority: priority || 'medium',
      layoutType: layoutType || 1,
      targetAudience: targetAudience || 'all',
      startDate: startDate || null,
      endDate: endDate || null,
      isActive: isActive !== undefined ? isActive : true,
      isPinned: isPinned !== undefined ? Boolean(isPinned) : false,
      pinnedPosition: pinnedPosition ? parseInt(pinnedPosition, 10) : null
    });

    // Invalidate all cached recommendations so editorial change reflects
    await RecommendationCache.destroy({ where: {} }).catch(() => {});

    res.status(201).json(shelf);
  } catch (error) {
    next(error);
  }
};

exports.updateEditorialShelf = async (req, res, next) => {
  try {
    const { EditorialShelf, RecommendationCache } = require('../models');
    const { id } = req.params;
    const shelf = await EditorialShelf.findByPk(id);
    if (!shelf) return res.status(404).json({ message: 'Editorial shelf not found' });

    await shelf.update(req.body);
    await RecommendationCache.destroy({ where: {} }).catch(() => {});

    res.json(shelf);
  } catch (error) {
    next(error);
  }
};

exports.deleteEditorialShelf = async (req, res, next) => {
  try {
    const { EditorialShelf, RecommendationCache } = require('../models');
    const { id } = req.params;
    const shelf = await EditorialShelf.findByPk(id);
    if (!shelf) return res.status(404).json({ message: 'Editorial shelf not found' });

    await shelf.destroy();
    await RecommendationCache.destroy({ where: {} }).catch(() => {});

    res.json({ message: 'Editorial shelf deleted successfully' });
  } catch (error) {
    next(error);
  }
};




exports.curateAiPlaylist = async (req, res, next) => {
  try {
    const { curateSongsForTheme, suggestEditorialTitleAndVibe } = require('../services/aiPlaylistScheduler');
    const prompt = (req.body.prompt || '').trim();
    const limit = Math.max(5, Math.min(100, parseInt(req.body.limit, 10) || 20));
    const excludeSongIds = Array.isArray(req.body.excludeSongIds) ? req.body.excludeSongIds.map(Number).filter(Boolean) : [];

    if (!prompt) {
      return res.status(400).json({ message: 'Prompt is required' });
    }

    const finalSelected = await curateSongsForTheme(prompt, limit, excludeSongIds);
    const { suggestedTitle, suggestedVibe } = suggestEditorialTitleAndVibe(prompt);

    return res.status(200).json({
      success: true,
      prompt,
      suggestedTitle,
      suggestedVibe,
      totalFound: finalSelected.length,
      songs: finalSelected.map(songDto)
    });
  } catch (error) {
    return next(error);
  }
};

exports.createAiPlaylist = async (req, res, next) => {
  try {
    const path = require('path');
    const fs = require('fs');
    const { persistCuratedPlaylist } = require('../services/aiPlaylistScheduler');
    const {
      categoryName,
      adapterType = 1,
      sectionId,
      vibe,
      selectedSongIds,
      coverImage
    } = req.body;

    if (!categoryName || !categoryName.trim()) {
      return res.status(400).json({ message: 'categoryName is required' });
    }

    let finalImageUrl = (coverImage || '').trim();

    // Check if coverImage is base64 Data URL (from Canvas collage)
    if (finalImageUrl.startsWith('data:image/')) {
      const match = finalImageUrl.match(/^data:image\/([a-zA-Z0-9]+);base64,(.+)$/);
      if (match) {
        const ext = match[1] === 'jpeg' ? 'jpg' : match[1];
        const base64Data = match[2];
        const buffer = Buffer.from(base64Data, 'base64');
        const filename = `playlist_ai_${Date.now()}_${Math.round(Math.random() * 1e6)}.${ext}`;
        const uploadsDir = path.join(__dirname, '..', 'uploads');

        if (!fs.existsSync(uploadsDir)) {
          fs.mkdirSync(uploadsDir, { recursive: true });
        }
        fs.writeFileSync(path.join(uploadsDir, filename), buffer);

        const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
        finalImageUrl = `${baseUrl}/uploads/${filename}`;
      }
    }

    let parsedSectionId = sectionId ? Number(sectionId) : null;
    if (parsedSectionId) {
      const section = await Section.findByPk(parsedSectionId);
      if (!section) {
        return res.status(400).json({ message: 'Selected section does not exist' });
      }
    }

    const numericSongIds = Array.isArray(selectedSongIds)
      ? selectedSongIds.map(Number).filter(id => !isNaN(id) && id > 0)
      : [];

    const category = await persistCuratedPlaylist({
      playlistTitle: categoryName.trim(),
      coverUrl: finalImageUrl,
      adapterType: Number(adapterType) || 1,
      sectionId: parsedSectionId,
      vibe: vibe ? vibe.trim() : null,
      songIds: numericSongIds
    });

    return res.status(201).json({
      success: true,
      category: categoryDto(category),
      songCount: numericSongIds.length
    });
  } catch (error) {
    return next(error);
  }
};

exports.getAiPlaylistScheduleConfig = async (req, res, next) => {
  try {
    const { getSchedulerConfig, THEME_DEFINITIONS } = require('../services/aiPlaylistScheduler');
    const config = await getSchedulerConfig();
    return res.status(200).json({ config, availableThemes: THEME_DEFINITIONS });
  } catch (error) {
    return next(error);
  }
};

exports.updateAiPlaylistScheduleConfig = async (req, res, next) => {
  try {
    const { saveSchedulerConfig } = require('../services/aiPlaylistScheduler');
    const updated = await saveSchedulerConfig(req.body);
    return res.status(200).json({ success: true, config: updated });
  } catch (error) {
    return next(error);
  }
};

exports.generateBatchAiPlaylists = async (req, res, next) => {
  try {
    const { generateBatchPlaylists } = require('../services/aiPlaylistScheduler');
    const { count = 2, selectedThemes, sectionId, tracksPerPlaylist = 20, coverStyle = 'collage' } = req.body;
    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;

    const playlists = await generateBatchPlaylists({
      count,
      selectedThemes,
      sectionId,
      tracksPerPlaylist,
      coverStyle,
      baseUrl
    });

    return res.status(201).json({
      success: true,
      count: playlists.length,
      playlists
    });
  } catch (error) {
    return next(error);
  }
};

exports.generateAiPlaylistCover = async (req, res, next) => {
  try {
    const { generateAiCoverImage } = require('../services/aiPlaylistScheduler');
    const { prompt = '', title = 'AI Playlist', showBanner = true } = req.body || {};
    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    const imageUrl = await generateAiCoverImage(prompt, title, baseUrl, { showBanner });
    return res.status(200).json({ success: true, imageUrl });
  } catch (error) {
    return next(error);
  }
};

exports.getAiPlaylistHistory = async (req, res, next) => {
  try {
    const { getSchedulerHistory } = require('../services/aiPlaylistScheduler');
    const history = await getSchedulerHistory();
    return res.status(200).json({ history });
  } catch (error) {
    return next(error);
  }
};

exports.deleteAiPlaylist = async (req, res, next) => {
  try {
    const { id } = req.params;
    const { deletePlaylistAndHistory } = require('../services/aiPlaylistScheduler');
    const result = await deletePlaylistAndHistory(id);
    return res.status(200).json(result);
  } catch (error) {
    return next(error);
  }
};

// ─────────────────────────────────────────────────────────────────────────────
// APP RELEASE CONFIGURATION (Pre-Release Mode vs Play Store Release Mode)
// ─────────────────────────────────────────────────────────────────────────────
const releaseConfigService = require('../services/releaseConfigService');

const buildReleaseConfigResponse = async (req) => {
  await releaseConfigService.ensureLicensedSongsSeeded();
  const config = await releaseConfigService.getReleaseConfig({ forceRefresh: true });
  const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
  const normalizeUrl = (url) => {
    if (!url) return '';
    if (url.startsWith('/uploads/')) return `${baseUrl}${url}`;
    if (url.includes('localhost:')) return url.replace(/http:\/\/localhost:\d+/, baseUrl);
    if (!url.startsWith('http')) return `${baseUrl}${url.startsWith('/') ? '' : '/'}${url}`;
    return url;
  };

  let songRows = [];
  if (config.licensedSongIds.length > 0) {
    songRows = await Song.findAll({
      where: { id: config.licensedSongIds },
      include: [
        { model: Category, as: 'category', required: false },
        { model: Category, as: 'categories', required: false, through: { attributes: [] } }
      ]
    });
  }

  const songById = new Map(songRows.map(s => [s.id, s]));
  const orderedLicensedSongs = config.licensedSongIds
    .map(id => songById.get(id))
    .filter(Boolean)
    .map(s => {
      const dto = songDto(s);
      return {
        ...dto,
        audioUrl: normalizeUrl(dto.audioUrl),
        imageUrl: normalizeUrl(dto.imageUrl)
      };
    });

  const totalCatalogSongs = await Song.count();

  return {
    status: true,
    mode: config.mode,
    isPlayStoreMode: config.isPlayStoreMode,
    isPreReleaseMode: config.isPreReleaseMode,
    licensedSongIds: orderedLicensedSongs.map(s => s.id),
    licensedSongs: orderedLicensedSongs,
    totalCatalogSongs
  };
};

exports.getReleaseConfig = async (req, res, next) => {
  try {
    const payload = await buildReleaseConfigResponse(req);
    return res.status(200).json(payload);
  } catch (error) {
    return next(error);
  }
};

exports.updateReleaseConfig = async (req, res, next) => {
  try {
    const { mode, licensedSongIds } = req.body;
    await releaseConfigService.updateReleaseConfig({ mode, licensedSongIds });
    const payload = await buildReleaseConfigResponse(req);
    return res.status(200).json({
      ...payload,
      message: `Release configuration updated (${payload.mode === 'play_store_release' ? 'Play Store Release Mode' : 'Pre-Release Mode'})`
    });
  } catch (error) {
    return next(error);
  }
};

exports.uploadLicensedSong = async (req, res, next) => {
  try {
    const files = req.files || [];
    const audioFile = files.find(f => f.mimetype && f.mimetype.startsWith('audio/'));
    const imageFile = files.find(f => f.mimetype && f.mimetype.startsWith('image/'));

    if (!audioFile && !req.body.audioUrl) {
      return res.status(400).json({ status: false, message: 'An audio file or audioUrl is required' });
    }

    await releaseConfigService.ensureLicensedSongsSeeded();
    const licensedSection = await Section.findOne({ where: { contentType: 'licensed_release' } });
    let licensedCategory = await Category.findOne({
      where: {
        categoryName: 'Licensed Originals',
        ...(licensedSection ? { sectionId: licensedSection.id } : {})
      }
    });
    if (!licensedCategory) {
      licensedCategory = await Category.findOne();
    }

    let audioUrl = req.body.audioUrl || '';
    let finalImageUrl = req.body.imageUrl || 'https://images.unsplash.com/photo-1511671782779-c97d3d27a1d4?w=600&auto=format&fit=crop&q=80';

    if (audioFile) {
      audioUrl = process.env.FIREBASE_PROJECT_ID
        ? (audioFile.fileUrl || audioFile.publicUrl)
        : `/uploads/${audioFile.filename}`;
    }
    if (imageFile) {
      finalImageUrl = process.env.FIREBASE_PROJECT_ID
        ? (imageFile.fileUrl || imageFile.publicUrl)
        : `/uploads/${imageFile.filename}`;
    }

    const defaultTitle = audioFile
      ? audioFile.originalname.replace(/\.[^/.]+$/, '').replace(/[-_]+/g, ' ')
      : 'Licensed Track';

    const newSong = await Song.create({
      audioName: (req.body.audioName || defaultTitle).trim(),
      audioUrl,
      imageUrl: finalImageUrl,
      categoryId: licensedCategory ? licensedCategory.id : null,
      actorName: req.body.actorName || req.body.singerName || 'Licensed Artist',
      heroineName: req.body.heroineName || null,
      singerName: req.body.singerName || 'Licensed Artist',
      movieName: req.body.movieName || 'Aruvi Licensed Originals',
      musicDirector: req.body.musicDirector || req.body.singerName || 'Licensed Artist',
      releaseYear: req.body.releaseYear || String(new Date().getFullYear()),
      genre: req.body.genre || 'Original'
    });

    if (licensedCategory && typeof newSong.setCategories === 'function') {
      await newSong.setCategories([licensedCategory.id]);
    }

    const currentConfig = await releaseConfigService.getReleaseConfig({ forceRefresh: true });
    const updatedIds = [...currentConfig.licensedSongIds, newSong.id];
    await releaseConfigService.updateReleaseConfig({ licensedSongIds: updatedIds });

    const payload = await buildReleaseConfigResponse(req);
    return res.status(201).json({
      ...payload,
      uploadedSong: songDto(newSong),
      message: `Licensed song "${newSong.audioName}" uploaded and added to licensed list`
    });
  } catch (error) {
    return next(error);
  }
};

exports.resetDefaultLicensedSongs = async (req, res, next) => {
  try {
    const seeded = await releaseConfigService.ensureLicensedSongsSeeded();
    if (seeded && Array.isArray(seeded.seededSongIds) && seeded.seededSongIds.length > 0) {
      await releaseConfigService.updateReleaseConfig({ licensedSongIds: seeded.seededSongIds });
    }
    const payload = await buildReleaseConfigResponse(req);
    return res.status(200).json({
      ...payload,
      message: 'Restored default 10 licensed songs'
    });
  } catch (error) {
    return next(error);
  }
};


require('dotenv').config();
const { sequelize, Song, Category, Section } = require('./models');
const { Op } = require('sequelize');

async function run() {
  try {
    const req = { query: { contentType: 'Artist' } };
    const where = {};
    const include = [
      {
        model: Category,
        as: 'categories',
        through: { attributes: [] },
        attributes: ['id', 'categoryName']
      }
    ];
    
    where[Op.or] = [
        { categoryId: null },
        { '$category.section.contentType$': req.query.contentType }
    ];

    include.push({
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
    });

    const songs = await Song.findAll({
      where,
      include,
      order: [['createdAt', 'DESC']]
    });

    console.log(`Found ${songs.length} songs for Artist.`);
    console.log(songs.map(s => s.audioName));
    process.exit(0);
  } catch (error) {
    console.error(error);
    process.exit(1);
  }
}

run();

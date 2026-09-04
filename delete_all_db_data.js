require('dotenv').config();
const { sequelize, Section, Category, Song, SongCategory, SongAttribute } = require('./models');

async function run() {
  try {
    await sequelize.query('SET FOREIGN_KEY_CHECKS = 0');

    const songCatCount = await SongCategory.destroy({ where: {} });
    console.log(`Successfully deleted ${songCatCount} SongCategory associations.`);

    const songAttrCount = await SongAttribute.destroy({ where: {} });
    console.log(`Successfully deleted ${songAttrCount} SongAttribute associations.`);

    const songCount = await Song.destroy({ where: {} });
    console.log(`Successfully deleted ${songCount} songs.`);

    const catCount = await Category.destroy({ where: {} });
    console.log(`Successfully deleted ${catCount} categories.`);
    
    const secCount = await Section.destroy({ where: {} });
    console.log(`Successfully deleted ${secCount} sections.`);

    await sequelize.query('SET FOREIGN_KEY_CHECKS = 1');
    
    console.log('Database cleanup completed successfully.');
    process.exit(0);
  } catch (error) {
    console.error('Cleanup failed:', error);
    process.exit(1);
  }
}

run();

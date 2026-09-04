require('dotenv').config();
const { sequelize, Song } = require('./models');

async function run() {
  try {
    const deletedCount = await Song.destroy({ where: { categoryId: null } });
    console.log(`Successfully hard-deleted ${deletedCount} orphaned songs.`);
    const remainingSongs = await Song.count();
    console.log(`Total songs remaining in DB: ${remainingSongs}`);
    process.exit(0);
  } catch (error) {
    console.error(error);
    process.exit(1);
  }
}

run();

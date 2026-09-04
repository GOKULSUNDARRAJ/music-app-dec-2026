require('dotenv').config();
const { sequelize, Song } = require('./models');

async function run() {
  try {
    const songs = await Song.findAll({ where: { categoryId: null } });
    console.log(`Found ${songs.length} orphaned songs with categoryId=null`);
    const totalSongs = await Song.count();
    console.log(`Total songs: ${totalSongs}`);
    process.exit(0);
  } catch (error) {
    console.error(error);
    process.exit(1);
  }
}

run();

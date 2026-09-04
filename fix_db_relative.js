require('dotenv').config();
const { sequelize } = require('./models');

async function run() {
  try {
    // Categories
    await sequelize.query("UPDATE categories SET categoryImage = REPLACE(categoryImage, 'http://192.168.0.188:3000', '')");
    await sequelize.query("UPDATE categories SET categoryImage = REPLACE(categoryImage, 'http://51.68.212.74', '')");
    await sequelize.query("UPDATE categories SET categoryImage = REPLACE(categoryImage, 'http://aruvi.thirai.net\r', '')");
    await sequelize.query("UPDATE categories SET categoryImage = REPLACE(categoryImage, 'http://aruvi.thirai.net', '')");
    await sequelize.query("UPDATE categories SET categoryImage = REPLACE(categoryImage, '//uploads/', '/uploads/')");

    // Songs
    await sequelize.query("UPDATE songs SET imageUrl = REPLACE(imageUrl, 'http://192.168.0.188:3000', '')");
    await sequelize.query("UPDATE songs SET imageUrl = REPLACE(imageUrl, 'http://51.68.212.74', '')");
    await sequelize.query("UPDATE songs SET imageUrl = REPLACE(imageUrl, 'http://aruvi.thirai.net\r', '')");
    await sequelize.query("UPDATE songs SET imageUrl = REPLACE(imageUrl, 'http://aruvi.thirai.net', '')");
    await sequelize.query("UPDATE songs SET imageUrl = REPLACE(imageUrl, '//uploads/', '/uploads/')");

    await sequelize.query("UPDATE songs SET audioUrl = REPLACE(audioUrl, 'http://192.168.0.188:3000', '')");
    await sequelize.query("UPDATE songs SET audioUrl = REPLACE(audioUrl, 'http://51.68.212.74', '')");
    await sequelize.query("UPDATE songs SET audioUrl = REPLACE(audioUrl, 'http://aruvi.thirai.net\r', '')");
    await sequelize.query("UPDATE songs SET audioUrl = REPLACE(audioUrl, 'http://aruvi.thirai.net', '')");
    await sequelize.query("UPDATE songs SET audioUrl = REPLACE(audioUrl, '//uploads/', '/uploads/')");

    // Playlists
    await sequelize.query("UPDATE playlists SET image = REPLACE(image, 'http://192.168.0.188:3000', '')");
    await sequelize.query("UPDATE playlists SET image = REPLACE(image, 'http://51.68.212.74', '')");
    await sequelize.query("UPDATE playlists SET image = REPLACE(image, 'http://aruvi.thirai.net\r', '')");
    await sequelize.query("UPDATE playlists SET image = REPLACE(image, 'http://aruvi.thirai.net', '')");
    await sequelize.query("UPDATE playlists SET image = REPLACE(image, '//uploads/', '/uploads/')");

    console.log('Database URLs made relative successfully!');
  } catch (err) {
    console.error(err);
  } finally {
    process.exit(0);
  }
}
run();

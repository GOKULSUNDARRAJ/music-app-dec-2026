const { sequelize } = require('./models');

async function run() {
  try {
    await sequelize.query("UPDATE categories SET categoryImage = REPLACE(categoryImage, 'http://192.168.0.188:3000', 'http://aruvi.thirai.net')");
    await sequelize.query("UPDATE songs SET imageUrl = REPLACE(imageUrl, 'http://192.168.0.188:3000', 'http://aruvi.thirai.net')");
    await sequelize.query("UPDATE songs SET audioUrl = REPLACE(audioUrl, 'http://192.168.0.188:3000', 'http://aruvi.thirai.net')");
    await sequelize.query("UPDATE playlists SET image = REPLACE(image, 'http://192.168.0.188:3000', 'http://aruvi.thirai.net')");
    console.log('URLs fixed in DB!');
  } catch (err) {
    console.error(err);
  } finally {
    process.exit(0);
  }
}
run();

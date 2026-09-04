require('dotenv').config();
const { Category } = require('./models');

async function run() {
  try {
    const cats = await Category.findAll();
    cats.forEach(c => console.log(`[CAT_DATA] ID: ${c.id} Name: ${c.categoryName} Image: ${c.categoryImage}`));
  } catch (err) {
    console.error(err);
  } finally {
    process.exit(0);
  }
}
run();

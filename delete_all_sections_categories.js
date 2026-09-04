require('dotenv').config();
const { sequelize, Section, Category } = require('./models');

async function run() {
  try {
    // Categories must be deleted before sections due to foreign key constraints
    const catCount = await Category.destroy({ where: {} });
    console.log(`Successfully deleted ${catCount} categories.`);
    
    const secCount = await Section.destroy({ where: {} });
    console.log(`Successfully deleted ${secCount} sections.`);
    
    process.exit(0);
  } catch (error) {
    console.error(error);
    process.exit(1);
  }
}

run();

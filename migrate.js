const { Section, Category, Song } = require('./models');

async function run() {
  try {
    await Section.update({ contentType: 'all' }, { where: { contentType: 'home' } });
    await Section.update({ contentType: 'divotional' }, { where: { contentType: 'devotional' } });
    
    await Category.update({ contentType: 'all' }, { where: { contentType: 'home' } });
    await Category.update({ contentType: 'divotional' }, { where: { contentType: 'devotional' } });
    
    await Song.update({ contentType: 'all' }, { where: { contentType: 'home' } });
    await Song.update({ contentType: 'divotional' }, { where: { contentType: 'devotional' } });
    
    console.log('Migration complete');
    process.exit(0);
  } catch (err) {
    console.error(err);
    process.exit(1);
  }
}

run();

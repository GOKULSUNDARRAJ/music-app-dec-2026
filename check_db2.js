require('dotenv').config();
const { Section, TopMenu } = require('./models');

async function check() {
  try {
    const sections = await Section.findAll();
    console.log("SECTIONS:", sections.map(s => ({ title: s.sectionTitle, contentType: s.contentType })));
    
    const menus = await TopMenu.findAll();
    console.log("MENUS:", menus.map(m => m.toJSON()));
  } catch (e) {
    console.error(e);
  }
}
check();

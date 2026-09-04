const axios = require('axios');
const jwt = require('jsonwebtoken');
require('dotenv').config();

const token = jwt.sign({ id: 1, role: 'admin' }, process.env.JWT_SECRET || 'secret', { expiresIn: '1h' });

async function run() {
  try {
    const res = await axios.get('http://localhost:3000/api/admin/songs?contentType=all', {
      headers: { Authorization: `Bearer ${token}` }
    });
    console.log(`API returned ${res.data.length} songs.`);
    console.log(res.data.map(s => s.audioName));
  } catch (err) {
    console.error('API Error:', err.response ? err.response.data : err.message);
  }
}
run();

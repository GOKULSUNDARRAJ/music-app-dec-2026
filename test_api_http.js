const http = require('http');
const jwt = require('jsonwebtoken');
require('dotenv').config();

const token = jwt.sign({ id: 1, role: 'admin' }, process.env.JWT_SECRET || 'secret', { expiresIn: '1h' });

const options = {
  hostname: 'localhost',
  port: 3000,
  path: '/api/admin/songs?contentType=all',
  method: 'GET',
  headers: {
    'Authorization': `Bearer ${token}`
  }
};

const req = http.request(options, res => {
  let data = '';
  res.on('data', chunk => { data += chunk; });
  res.on('end', () => {
    try {
      const parsed = JSON.parse(data);
      console.log(`API returned status ${res.statusCode}`);
      console.log(`API returned ${parsed.length} songs.`);
      console.log(parsed.map(s => s.audioName));
    } catch (e) {
      console.log('Error parsing response:', data);
    }
  });
});

req.on('error', error => {
  console.error(error);
});

req.end();

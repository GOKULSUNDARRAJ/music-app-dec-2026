require('dotenv').config();
const http = require('http');
const express = require('express');
const path = require('path');
const cors = require('cors');
const { sequelize, Song, Category, CollaborativePlaylist, User } = require('./models');
const homeRoutes = require('./routes/homeRoutes');
const adminRoutes = require('./routes/adminRoutes');
const userRoutes = require('./routes/userRoutes');
const searchRoutes = require('./routes/searchRoutes');
const playlistRoutes = require('./routes/playlistRoutes');
const likeRoutes = require('./routes/likeRoutes');
const artistRoutes = require('./routes/artistRoutes');
const adRoutes = require('./routes/adRoutes');
const recommendationRoutes = require('./routes/recommendations');
const authRoutes = require('./routes/authRoutes');
const monetizationRoutes = require('./routes/monetizationRoutes');
const djRoutes = require('./routes/djRoutes');
const monetizationService = require('./services/monetizationService');
const collabSocketService = require('./services/collabSocketService');
const authController = require('./controllers/authController');
const { notFound, errorHandler } = require('./controllers/errorController');

const app = express();
const PORT = process.env.PORT || 3000;
const zlib = require('zlib');

app.use(cors());
// Built-in gzip compression for large JSON API responses (> 2 KB)
app.use((req, res, next) => {
  const acceptEncoding = req.headers['accept-encoding'] || '';
  if (!acceptEncoding.includes('gzip')) return next();

  const origJson = res.json.bind(res);
  res.json = (body) => {
    try {
      const jsonStr = JSON.stringify(body);
      if (jsonStr && jsonStr.length > 2048 && !res.headersSent) {
        const compressed = zlib.gzipSync(Buffer.from(jsonStr, 'utf8'));
        res.setHeader('Content-Type', 'application/json; charset=utf-8');
        res.setHeader('Content-Encoding', 'gzip');
        res.setHeader('Vary', 'Accept-Encoding');
        res.setHeader('Content-Length', compressed.length);
        return res.send(compressed);
      }
    } catch (_) {}
    return origJson(body);
  };
  next();
});
app.use((req, res, next) => {
  console.log(`[REQUEST] ${req.method} ${req.url}`);
  next();
});
app.use(express.json());
app.use(express.urlencoded({ extended: true }));

// Backend enforcement for song downloads & Subscription Mode audio streams
app.use('/uploads', async (req, res, next) => {
  try {
    const isAudioFile = /\.(mp3|m4a|wav|aac|flac|ogg)$/i.test(req.path || '');
    const isDownloadRequest = req.query.download === '1' || req.headers['x-aruvi-action'] === 'download';

    if (!isAudioFile && !isDownloadRequest) return next();

    const jwt = require('jsonwebtoken');
    const JWT_SECRET = process.env.JWT_SECRET || 'music_app_secret_key';
    const authHeader = req.headers.authorization || '';
    let token = '';
    if (authHeader.startsWith('Bearer ')) token = authHeader.slice(7);
    else if (authHeader.length > 0) token = authHeader;
    else if (req.query.token) token = String(req.query.token);

    let userId = null;
    if (token) {
      try {
        const decoded = jwt.verify(token, JWT_SECRET);
        userId = parseInt(decoded.sub, 10);
      } catch (_) {}
    }

    if (isDownloadRequest) {
      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      if (!evaluation.permissions.canDownload) {
        return res.status(403).json({
          status: false,
          code: 'PREMIUM_REQUIRED_FOR_DOWNLOAD',
          message: 'Active Premium subscription is required to download songs.'
        });
      }
      return next();
    }

    const settings = await monetizationService.getMonetizationSettings();
    if (settings.active_monetization_mode === 'SUBSCRIPTION' && (token || req.query.strict === '1')) {
      const evaluation = await monetizationService.evaluateUserPermissions(userId);
      if (!evaluation.permissions.canPlay) {
        return res.status(403).json({
          status: false,
          code: 'SUBSCRIPTION_REQUIRED',
          message: 'An active subscription is required to play songs.'
        });
      }
    }
  } catch (_) {}
  return next();
}, express.static('uploads'));

// Deep Linking Constants
const PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.example.aruviflutter';
const APP_PACKAGE = 'com.example.aruviflutter';
const APP_SHA256 = 'D6:CE:DD:4E:B7:71:EF:B9:10:87:66:4B:90:2E:3C:F6:42:0D:01:24:1E:73:73:B4:D2:E6:FE:4E:7F:AF:28:9D';

function escapeHtml(str) {
  if (!str) return '';
  return String(str)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#039;');
}

function buildLandingHtml({ title, subtitle, imageUrl, audioUrl, schemeUrl, intentUrl }) {
  const safeTitle = escapeHtml(title);
  const safeSubtitle = escapeHtml(subtitle);
  const safeImage = escapeHtml(imageUrl);
  const safeAudio = escapeHtml(audioUrl);
  const safeScheme = escapeHtml(schemeUrl);
  const safeIntent = escapeHtml(intentUrl);
  const safePlayStore = escapeHtml(PLAY_STORE_URL);

  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no">
  <title>${safeTitle} | Aruvi Music</title>
  <meta name="theme-color" content="#EB1C24">

  <!-- Open Graph / WhatsApp Preview Meta Tags -->
  <meta property="og:site_name" content="Aruvi Music">
  <meta property="og:type" content="music.song">
  <meta property="og:title" content="${safeTitle} - Aruvi Music">
  <meta property="og:description" content="Listen to ${safeTitle}${safeSubtitle ? ' by ' + safeSubtitle : ''} on Aruvi">
  <meta property="og:image" content="${safeImage}">
  <meta property="og:image:width" content="500">
  <meta property="og:image:height" content="500">

  <!-- Twitter Meta Tags -->
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="${safeTitle} - Aruvi Music">
  <meta name="twitter:description" content="Listen to ${safeTitle}${safeSubtitle ? ' by ' + safeSubtitle : ''} on Aruvi">
  <meta name="twitter:image" content="${safeImage}">

  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, Helvetica, Arial, sans-serif; }
    body {
      background: radial-gradient(circle at 50% 10%, #2f0709 0%, #0d0d0d 65%, #050505 100%);
      color: #fff;
      min-height: 100vh;
      display: flex;
      flex-direction: column;
      align-items: center;
      justify-content: center;
      padding: 24px 16px;
      text-align: center;
    }
    .header {
      margin-bottom: 24px;
      display: flex;
      align-items: center;
      gap: 10px;
    }
    .logo-text {
      font-size: 26px;
      font-weight: 800;
      letter-spacing: -0.5px;
      color: #EB1C24;
      text-transform: uppercase;
    }
    .card {
      background: rgba(255, 255, 255, 0.05);
      border: 1px solid rgba(255, 255, 255, 0.1);
      backdrop-filter: blur(16px);
      -webkit-backdrop-filter: blur(16px);
      border-radius: 20px;
      padding: 28px 24px;
      max-width: 380px;
      width: 100%;
      box-shadow: 0 20px 50px rgba(0, 0, 0, 0.6);
      display: flex;
      flex-direction: column;
      align-items: center;
    }
    .cover-art {
      width: 200px;
      height: 200px;
      border-radius: 14px;
      object-fit: cover;
      box-shadow: 0 10px 30px rgba(0, 0, 0, 0.7);
      margin-bottom: 20px;
      background: #1e1e1e;
    }
    .title {
      font-size: 20px;
      font-weight: 700;
      color: #fff;
      margin-bottom: 6px;
      line-height: 1.3;
      max-width: 100%;
      overflow: hidden;
      text-overflow: ellipsis;
      white-space: nowrap;
    }
    .subtitle {
      font-size: 15px;
      color: #a0a0a0;
      margin-bottom: 24px;
      line-height: 1.3;
    }
    .btn-container {
      width: 100%;
      display: flex;
      flex-direction: column;
      gap: 12px;
    }
    .btn-primary {
      display: block;
      width: 100%;
      padding: 14px 20px;
      background: #EB1C24;
      color: #fff;
      font-size: 16px;
      font-weight: 700;
      border-radius: 50px;
      text-decoration: none;
      border: none;
      cursor: pointer;
      box-shadow: 0 6px 20px rgba(235, 28, 36, 0.4);
      transition: transform 0.15s ease, background 0.15s ease;
    }
    .btn-primary:active {
      transform: scale(0.97);
      background: #c5141b;
    }
    .btn-secondary {
      display: block;
      width: 100%;
      padding: 12px 20px;
      background: rgba(255, 255, 255, 0.08);
      color: #fff;
      font-size: 14px;
      font-weight: 600;
      border-radius: 50px;
      text-decoration: none;
      border: 1px solid rgba(255, 255, 255, 0.2);
      cursor: pointer;
      transition: background 0.15s ease;
    }
    .btn-secondary:active {
      background: rgba(255, 255, 255, 0.15);
    }
    .preview-audio {
      width: 100%;
      margin-top: 18px;
      height: 38px;
      border-radius: 19px;
      outline: none;
    }
    .footer {
      margin-top: 24px;
      font-size: 12px;
      color: #666;
    }
  </style>
</head>
<body>
  <div class="header">
    <span class="logo-text">ARUVI</span>
  </div>

  <div class="card">
    <img src="${safeImage}" alt="${safeTitle}" class="cover-art" onerror="this.src='https://aruvi.thirai.net/uploads/default_song.jpg'">
    <h1 class="title">${safeTitle}</h1>
    <p class="subtitle">${safeSubtitle}</p>

    <div class="btn-container">
      <button class="btn-primary" onclick="openApp()">Open in Aruvi App</button>
      <a href="${safePlayStore}" class="btn-secondary">Get it on Google Play</a>
    </div>

    ${safeAudio ? `<audio controls src="${safeAudio}" class="preview-audio" preload="none"></audio>` : ''}
  </div>

  <div class="footer">
    If the app does not open automatically, tap "Get it on Google Play".
  </div>

  <script>
    var schemeUrl = "${safeScheme}";
    var intentUrl = "${safeIntent}";
    var playStoreUrl = "${safePlayStore}";

    function openApp() {
      var startTime = Date.now();
      // Attempt Android Intent first (handles auto-fallback to Play Store if supported)
      window.location.href = intentUrl;

      // Backup check: If the app is NOT installed, user will remain on this page.
      // Redirect to Google Play Store after 1500ms!
      setTimeout(function() {
        if (!document.hidden && (Date.now() - startTime < 2500)) {
          window.location.href = playStoreUrl;
        }
      }, 1500);
    }

    // Automatically trigger app open on mobile browsers
    if (/Android|iPhone|iPad|iPod/i.test(navigator.userAgent)) {
      window.addEventListener('DOMContentLoaded', function() {
        setTimeout(openApp, 400);
      });
    }
  </script>
</body>
</html>`;
}

// Digital Asset Links for Android 12+ App Links autoVerify
app.get('/.well-known/assetlinks.json', (req, res) => {
  res.setHeader('Content-Type', 'application/json');
  res.json([
    {
      "relation": ["delegate_permission/common.handle_all_urls"],
      "target": {
        "namespace": "android_app",
        "package_name": APP_PACKAGE,
        "sha256_cert_fingerprints": [APP_SHA256]
      }
    }
  ]);
});

// Deep Link Landing Page: /song and /song/:id
app.get(['/song', '/song/:id'], async (req, res) => {
  try {
    const rawId = req.params.id || req.query.id || '';
    let title = req.query.name || 'Aruvi Song';
    let subtitle = req.query.artist || 'Aruvi Music';
    let imageUrl = req.query.image || '';
    let audioUrl = req.query.audio || '';

    if (rawId) {
      const numId = parseInt(String(rawId).replace('song_', ''), 10);
      if (!isNaN(numId)) {
        try {
          const dbSong = await Song.findByPk(numId, {
            include: [{ model: Category, as: 'category' }]
          });
          if (dbSong) {
            title = dbSong.audioName || title;
            subtitle = dbSong.singerName || dbSong.category?.categoryName || subtitle;
            if (dbSong.imageUrl) imageUrl = dbSong.imageUrl;
            if (dbSong.audioUrl) audioUrl = dbSong.audioUrl;
          }
        } catch (_) {}
      }
    }

    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    const normalizeUrl = (url) => {
      if (!url) return '';
      if (url.startsWith('/uploads/')) return `${baseUrl}${url}`;
      if (url.includes('localhost:')) return url.replace(/http:\/\/localhost:\d+/, baseUrl);
      if (!url.startsWith('http')) return `${baseUrl}${url.startsWith('/') ? '' : '/'}${url}`;
      return url;
    };

    imageUrl = normalizeUrl(imageUrl) || `${baseUrl}/uploads/default_song.jpg`;
    audioUrl = normalizeUrl(audioUrl);

    const cleanSongId = rawId.startsWith('song_') ? rawId : `song_${rawId}`;
    const schemeUrl = `aruvi://song?id=${encodeURIComponent(cleanSongId)}&name=${encodeURIComponent(title)}`;
    const intentUrl = `intent://song?id=${encodeURIComponent(cleanSongId)}&name=${encodeURIComponent(title)}#Intent;scheme=aruvi;package=${APP_PACKAGE};S.browser_fallback_url=${encodeURIComponent(PLAY_STORE_URL)};end`;

    const html = buildLandingHtml({
      title,
      subtitle,
      imageUrl,
      audioUrl,
      schemeUrl,
      intentUrl
    });

    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    return res.status(200).send(html);
  } catch (err) {
    console.error('Error serving song landing page:', err);
    return res.redirect(PLAY_STORE_URL);
  }
});

// Deep Link Landing Page: /playlist and /playlist/:id
app.get(['/playlist', '/playlist/:id'], async (req, res) => {
  try {
    const rawId = req.params.id || req.query.id || '';
    let title = req.query.title || 'Aruvi Playlist';
    let subtitle = 'Playlist on Aruvi Music';
    let imageUrl = req.query.image || '';

    if (rawId) {
      const numId = parseInt(String(rawId).replace('cat_', ''), 10);
      if (!isNaN(numId)) {
        try {
          const dbCat = await Category.findByPk(numId);
          if (dbCat) {
            title = dbCat.categoryName || title;
            if (dbCat.categoryImage) imageUrl = dbCat.categoryImage;
          }
        } catch (_) {}
      }
    }

    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    const normalizeUrl = (url) => {
      if (!url) return '';
      if (url.startsWith('/uploads/')) return `${baseUrl}${url}`;
      if (url.includes('localhost:')) return url.replace(/http:\/\/localhost:\d+/, baseUrl);
      if (!url.startsWith('http')) return `${baseUrl}${url.startsWith('/') ? '' : '/'}${url}`;
      return url;
    };

    imageUrl = normalizeUrl(imageUrl) || `${baseUrl}/uploads/default_playlist.jpg`;

    const cleanCatId = rawId.startsWith('cat_') ? rawId : `cat_${rawId}`;
    const schemeUrl = `aruvi://playlist?id=${encodeURIComponent(cleanCatId)}&title=${encodeURIComponent(title)}`;
    const intentUrl = `intent://playlist?id=${encodeURIComponent(cleanCatId)}&title=${encodeURIComponent(title)}#Intent;scheme=aruvi;package=${APP_PACKAGE};S.browser_fallback_url=${encodeURIComponent(PLAY_STORE_URL)};end`;

    const html = buildLandingHtml({
      title,
      subtitle,
      imageUrl,
      audioUrl: '',
      schemeUrl,
      intentUrl
    });

    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    return res.status(200).send(html);
  } catch (err) {
    console.error('Error serving playlist landing page:', err);
    return res.redirect(PLAY_STORE_URL);
  }
});

// Deep Link Landing Page: /collab and /collab/:code (Collaborative Playlist & Listen Together Share Link)
app.get(['/collab', '/collab/:code'], async (req, res) => {
  try {
    const inviteCode = String(req.params.code || req.query.code || '').trim();
    let title = 'Collaborative Playlist';
    let subtitle = 'Join & Listen Together in real time on Aruvi Music';
    let imageUrl = '';

    if (inviteCode) {
      try {
        const collab = await CollaborativePlaylist.findOne({
          where: { inviteCode },
          include: [{ model: User, as: 'owner', attributes: ['id', 'userName'] }]
        });
        if (collab) {
          title = collab.name || title;
          const ownerLabel = collab.owner?.userName ? `Created by ${collab.owner.userName}` : 'Collaborative Playlist';
          subtitle = collab.description ? `${ownerLabel} • ${collab.description}` : `${ownerLabel} • Tap to join & Listen Together`;
          if (collab.imageUrl) imageUrl = collab.imageUrl;
        }
      } catch (_) {}
    }

    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    const normalizeUrl = (url) => {
      if (!url) return '';
      if (url.startsWith('/uploads/')) return `${baseUrl}${url}`;
      if (url.includes('localhost:')) return url.replace(/http:\/\/localhost:\d+/, baseUrl);
      if (!url.startsWith('http')) return `${baseUrl}${url.startsWith('/') ? '' : '/'}${url}`;
      return url;
    };

    imageUrl = normalizeUrl(imageUrl) || `${baseUrl}/uploads/default_playlist.jpg`;
    const schemeUrl = `aruvi://collab?code=${encodeURIComponent(inviteCode)}&title=${encodeURIComponent(title)}`;
    const intentUrl = `intent://collab?code=${encodeURIComponent(inviteCode)}&title=${encodeURIComponent(title)}#Intent;scheme=aruvi;package=${APP_PACKAGE};S.browser_fallback_url=${encodeURIComponent(PLAY_STORE_URL)};end`;

    const html = buildLandingHtml({
      title,
      subtitle,
      imageUrl,
      audioUrl: '',
      schemeUrl,
      intentUrl
    });

    res.setHeader('Content-Type', 'text/html; charset=utf-8');
    return res.status(200).send(html);
  } catch (err) {
    console.error('Error serving collab landing page:', err);
    return res.redirect(PLAY_STORE_URL);
  }
});

// API Routes
app.get('/api', (req, res) => {
  res.status(200).json({ 
    status: 'success', 
    message: 'Music App API is running',
    timestamp: new Date().toISOString()
  });
});

app.use('/api/admin', adminRoutes);

// Mount home routes FIRST so exact matches like /api/artist are handled
// by homeRoutes (which has no strict user auth) before falling through
// to artistRoutes which has strict requireUserAuth middleware.
app.use('/api', homeRoutes);

app.use('/api/artist', artistRoutes);
app.use('/api/search', searchRoutes);
app.use('/api/user', userRoutes);
app.use('/api/likes', likeRoutes);
app.use('/api/playlist', playlistRoutes);
app.use('/api/ad', adRoutes);
app.use('/api/recommendations', recommendationRoutes);
app.use('/api/auth', authRoutes);
app.use('/api/monetization', monetizationRoutes);
app.use('/api/dj', djRoutes);
app.use('/api/v1/dj', djRoutes);

// Fallback for root /api mounts for specific routes that rely on it
app.use('/api', userRoutes);
app.use('/api', likeRoutes);
app.use('/api', playlistRoutes);

// TV Activation Landing Page
app.get('/tv/activate', authController.renderTvActivationPage);

// Serve Static Frontend
app.use(express.static(path.join(__dirname, 'frontend/dist')));

// For any non-API routes, serve the React app
app.get(/^(?!\/api).*/, (req, res) => {
  const indexPath = path.resolve(__dirname, 'frontend', 'dist', 'index.html');
  const fs = require('fs');
  if (fs.existsSync(indexPath)) {
    res.sendFile(indexPath);
  } else {
    res.status(200).json({ message: "Aruvi API is running successfully. Frontend UI is not yet deployed." });
  }
});

app.use(notFound);
app.use(errorHandler);

// Start HTTP + Socket.IO server first, then sync database
const httpServer = http.createServer(app);
collabSocketService.initCollabSocketServer(httpServer);

httpServer.listen(PORT, () => {
  console.log(`Server + Socket.IO running on port ${PORT}`);
  
  // Sync database in the background - alter:true adds new columns without dropping data
  sequelize.sync({ alter: true })
    .then(() => {
      console.log('Database connected and synced (alter mode)');
    })
    .catch((err) => {
      console.error('Failed to sync database:', err);
      console.log('API is still running, but database-dependent routes will fail.');
    });

  // Always attempt to seed attributes, ensuring the table exists even if global sync fails
  setTimeout(async () => {
    try {
      const { DataTypes } = require('sequelize');
      await sequelize.getQueryInterface().changeColumn('songs', 'categoryId', {
        type: DataTypes.INTEGER,
        allowNull: true
      });
      await sequelize.getQueryInterface().changeColumn('categories', 'sectionId', {
        type: DataTypes.INTEGER,
        allowNull: true
      });
      console.log('Successfully altered categoryId and sectionId to allow null');
      
      const {
        Blend,
        CollaborativePlaylist,
        CollaborativePlaylistUser,
        CollaborativePlaylistSong,
        PlaylistInvitation,
        PlaylistSongSuggestion,
        PlaybackSession,
        PlaybackSessionMember,
        PlaybackEvent,
        PlaylistReport,
        UserTasteProfile,
        RecommendationEvent,
        EditorialShelf,
        RecommendationCache,
        TvDevice,
        TvPairingSession,
        AppSetting,
        SubscriptionPlan,
        UserSubscription
      } = require('./models');
      const safeSync = async (model, name) => {
        try {
          await model.sync({ alter: true });
        } catch (syncErr) {
          // Fallback to non-alter sync (CREATE TABLE IF NOT EXISTS) if MySQL hits 64-key limit on legacy unique columns
          try {
            await model.sync();
          } catch (_) {}
          console.warn(`[DB Sync] Warning altering ${name}: ${syncErr.message}`);
        }
      };

      // Ensure new CollaborativePlaylist columns exist even if collaborative_playlists hit MySQL 64-key limit on inviteCode
      const ensureColumn = async (table, col, def) => {
        try {
          const desc = await sequelize.getQueryInterface().describeTable(table);
          if (!desc[col]) {
            await sequelize.getQueryInterface().addColumn(table, col, def);
            console.log(`[DB Sync] Added column ${table}.${col}`);
          }
        } catch (colErr) {
          console.warn(`[DB Sync] Could not check/add ${table}.${col}: ${colErr.message}`);
        }
      };

      await ensureColumn('users', 'userImage', { type: DataTypes.STRING(500), allowNull: true, defaultValue: '' });
      await safeSync(Blend, 'Blend');
      await safeSync(CollaborativePlaylist, 'CollaborativePlaylist');
      await ensureColumn('collaborative_playlists', 'description', { type: DataTypes.TEXT, allowNull: true });
      await ensureColumn('collaborative_playlists', 'isPublic', { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: false });
      await ensureColumn('collaborative_playlists', 'isLocked', { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: false });
      await ensureColumn('collaborative_playlists', 'playbackControlMode', { type: DataTypes.STRING(20), allowNull: false, defaultValue: 'everyone' });
      await ensureColumn('collaborative_playlists', 'maxMembers', { type: DataTypes.INTEGER, allowNull: true, defaultValue: null });
      await ensureColumn('collaborative_playlists', 'isDisabled', { type: DataTypes.BOOLEAN, allowNull: false, defaultValue: false });

      await safeSync(CollaborativePlaylistUser, 'CollaborativePlaylistUser');
      await ensureColumn('collaborative_playlist_users', 'role', { type: DataTypes.STRING(20), allowNull: false, defaultValue: 'member' });
      await ensureColumn('collaborative_playlist_users', 'lastActiveAt', { type: DataTypes.DATE, allowNull: true });

      await safeSync(CollaborativePlaylistSong, 'CollaborativePlaylistSong');
      await ensureColumn('collaborative_playlist_songs', 'position', { type: DataTypes.INTEGER, allowNull: false, defaultValue: 0 });

      await safeSync(PlaylistInvitation, 'PlaylistInvitation');
      await safeSync(PlaylistSongSuggestion, 'PlaylistSongSuggestion');
      await safeSync(PlaybackSession, 'PlaybackSession');
      await safeSync(PlaybackSessionMember, 'PlaybackSessionMember');
      await safeSync(PlaybackEvent, 'PlaybackEvent');
      await safeSync(PlaylistReport, 'PlaylistReport');
      await safeSync(UserTasteProfile, 'UserTasteProfile');
      await safeSync(RecommendationEvent, 'RecommendationEvent');
      await safeSync(EditorialShelf, 'EditorialShelf');
      await safeSync(RecommendationCache, 'RecommendationCache');
      await safeSync(TvDevice, 'TvDevice');
      await safeSync(TvPairingSession, 'TvPairingSession');
      await safeSync(AppSetting, 'AppSetting');
      await safeSync(SubscriptionPlan, 'SubscriptionPlan');
      await safeSync(UserSubscription, 'UserSubscription');
      await monetizationService.ensureMonetizationInitialized();
      console.log('Blend, CollaborativePlaylist, Recommendation, TV Auth, and Monetization tables ensured');
    } catch (err) {
      console.error('Failed to alter columns / sync tables:', err);
    }
    
    const seedAttributes = require('./seed_attributes');
    await seedAttributes();
    try {
      await require('./services/releaseConfigService').ensureLicensedSongsSeeded();
      const { RecommendationCache } = require('./models');
      await RecommendationCache.destroy({ where: {} });
      await require('./services/recommendationService').generatePersonalizedHome(null);
      console.log('Licensed songs, App Release Configuration, and Home cache warmed');
    } catch (e) {
      console.error('Failed to ensure licensed songs:', e.message);
    }
    try {
      require('./services/aiPlaylistScheduler').initScheduler();
    } catch (e) {
      console.error('Failed to init aiPlaylistScheduler:', e.message);
    }
  }, 2000);
});

const express = require('express');
const multer = require('multer');
const path = require('path');
const fs = require('fs');
const admin = require('firebase-admin');
const FirebaseStorage = require('multer-firebase-storage');
const userController = require('../controllers/userController');
const menuController = require('../controllers/menuController');
const blendController = require('../controllers/blendController');
const collaborativePlaylistController = require('../controllers/collaborativePlaylistController');
const { requireUserAuth, optionalUserAuth } = require('../middleware/authMiddleware');

const router = express.Router();

const uploadDir = 'uploads';
if (!fs.existsSync(uploadDir)) {
  fs.mkdirSync(uploadDir, { recursive: true });
}

if (process.env.FIREBASE_PROJECT_ID && !admin.getApps().length) {
  admin.initializeApp({
    credential: admin.cert({
      projectId: process.env.FIREBASE_PROJECT_ID,
      clientEmail: process.env.FIREBASE_CLIENT_EMAIL,
      privateKey: process.env.FIREBASE_PRIVATE_KEY?.replace(/\\n/g, '\n')
    }),
    storageBucket: process.env.FIREBASE_STORAGE_BUCKET
  });
}

const collabImageStorage = process.env.FIREBASE_PROJECT_ID
  ? FirebaseStorage({
      bucketName: process.env.FIREBASE_STORAGE_BUCKET,
      credentials: admin.cert({
        projectId: process.env.FIREBASE_PROJECT_ID,
        clientEmail: process.env.FIREBASE_CLIENT_EMAIL,
        privateKey: process.env.FIREBASE_PRIVATE_KEY?.replace(/\\n/g, '\n')
      }),
      public: true,
      namePrefix: 'music_app_collab_covers/',
      hooks: {
        beforeUpload: (req, file) => {
          file.originalname =
            Date.now() + '-' + Math.round(Math.random() * 1e9) + path.extname(file.originalname);
        }
      }
    })
  : multer.diskStorage({
      destination: (req, file, cb) => cb(null, uploadDir),
      filename: (req, file, cb) => {
        cb(null, 'collab-' + Date.now() + '-' + Math.round(Math.random() * 1e6) + path.extname(file.originalname));
      }
    });

const uploadCover = multer({ storage: collabImageStorage });

const profileImageStorage = process.env.FIREBASE_PROJECT_ID
  ? FirebaseStorage({
      bucketName: process.env.FIREBASE_STORAGE_BUCKET,
      credentials: admin.cert({
        projectId: process.env.FIREBASE_PROJECT_ID,
        clientEmail: process.env.FIREBASE_CLIENT_EMAIL,
        privateKey: process.env.FIREBASE_PRIVATE_KEY?.replace(/\\n/g, '\n')
      }),
      public: true,
      namePrefix: 'music_app_profile_images/',
      hooks: {
        beforeUpload: (req, file) => {
          file.originalname =
            Date.now() + '-' + Math.round(Math.random() * 1e9) + path.extname(file.originalname || '.jpg');
        }
      }
    })
  : multer.diskStorage({
      destination: (req, file, cb) => cb(null, uploadDir),
      filename: (req, file, cb) => {
        cb(null, 'profile-' + Date.now() + '-' + Math.round(Math.random() * 1e6) + (path.extname(file.originalname) || '.jpg'));
      }
    });

const uploadProfileImage = multer({ storage: profileImageStorage });

// Smart middleware: supports both multipart/form-data AND raw JSON
const formParser = multer().none();
const smartParser = (req, res, next) => {
  const ct = req.headers['content-type'] || '';
  if (ct.includes('multipart/form-data')) {
    return formParser(req, res, next);
  }
  return next();
};

const smartCoverParser = (req, res, next) => {
  const ct = req.headers['content-type'] || '';
  if (ct.includes('multipart/form-data')) {
    return uploadCover.single('image')(req, res, next);
  }
  return next();
};

const smartProfileParser = (req, res, next) => {
  const ct = req.headers['content-type'] || '';
  if (ct.includes('multipart/form-data')) {
    return uploadProfileImage.single('image')(req, res, next);
  }
  return next();
};

// ── Public routes ─────────────────────────────────────────────────────────────
router.all('/checkEmail', smartParser, userController.checkEmail);
router.post('/checkRegister', smartParser, userController.checkRegister);
router.post('/sendSignupOtp', smartParser, userController.sendSignupOtp);
router.post('/verifySignupOtp', smartParser, userController.verifySignupOtp);
router.post('/register', smartParser, userController.register);
router.post('/login', smartParser, userController.login);
router.all('/getTermsAndConditions', userController.getTermsAndConditions);

// ── Protected routes ──────────────────────────────────────────────────────────
router.get('/profile', requireUserAuth, userController.getProfile);
router.put('/profile', requireUserAuth, smartProfileParser, userController.updateProfile);
router.post('/profile', requireUserAuth, smartProfileParser, userController.updateProfile);
router.post('/secure/numberVerification', requireUserAuth, smartParser, userController.numberVerification);
router.post('/verifyOtp', requireUserAuth, smartParser, userController.numberVerification);
router.post('/resendVerificationCode', requireUserAuth, userController.resendVerificationCode);
router.all('/getNavigationMenu', optionalUserAuth, menuController.getMenu);
router.all('/secure/appMenuList', optionalUserAuth, menuController.getMenu);
router.post('/logout', requireUserAuth, userController.logout);

router.delete('/account', requireUserAuth, userController.deleteAccount);
router.post('/recordRecentPlay', requireUserAuth, smartParser, userController.recordRecentPlay);
router.post('/toggleLike', requireUserAuth, smartParser, require('../controllers/likeController').toggleCategoryLike);
router.post('/playlist/toggle', requireUserAuth, smartParser, require('../controllers/likeController').toggleCategoryLike);
router.get('/liked-items', requireUserAuth, require('../controllers/likeController').getLikedCategories);
router.get('/playlist-songs', requireUserAuth, require('../controllers/playlistController').getPlaylistList);
router.get('/following', requireUserAuth, require('../controllers/artistController').getFollowedArtists);
router.get('/playlist-status/:playlistId', requireUserAuth, require('../controllers/playlistController').checkPlaylistStatus);

// Blend routes
router.post('/blend/invite', requireUserAuth, blendController.invite);
router.post('/blend/join', requireUserAuth, smartParser, blendController.join);
router.get('/blends', requireUserAuth, blendController.list);
router.get('/blend/:blendId', requireUserAuth, blendController.getPlaylist);

// ── Collaborative Playlist & Invitations routes ───────────────────────────────
router.post('/collaborative-playlist', requireUserAuth, smartCoverParser, collaborativePlaylistController.create);
router.post('/collaborative-playlist/join', requireUserAuth, smartParser, collaborativePlaylistController.join);
router.get('/collaborative-playlist/users/search', requireUserAuth, collaborativePlaylistController.searchUsers);
router.get('/collaborative-playlists', requireUserAuth, collaborativePlaylistController.list);
router.get('/collaborative-playlists/public', requireUserAuth, collaborativePlaylistController.listPublic);
router.get('/collaborative-playlist-invitations', requireUserAuth, collaborativePlaylistController.listInvitations);
router.post('/collaborative-playlist-invitations/:invId/respond', requireUserAuth, smartParser, collaborativePlaylistController.respondInvitation);

router.get('/collaborative-playlist/:id', requireUserAuth, collaborativePlaylistController.getSongs);
router.delete('/collaborative-playlist/:id', requireUserAuth, collaborativePlaylistController.deletePlaylist);
router.post('/collaborative-playlist/:id/leave', requireUserAuth, smartParser, collaborativePlaylistController.leave);
router.post('/collaborative-playlist/:id/invite', requireUserAuth, smartParser, collaborativePlaylistController.inviteUser);
router.post('/collaborative-playlist/:id/song', requireUserAuth, smartParser, collaborativePlaylistController.addSong);
router.delete('/collaborative-playlist/:id/song/:entryId', requireUserAuth, collaborativePlaylistController.removeSong);
router.put('/collaborative-playlist/:id/reorder', requireUserAuth, smartParser, collaborativePlaylistController.reorderSongs);
router.get('/collaborative-playlist/:id/members', requireUserAuth, collaborativePlaylistController.getMembers);
router.delete('/collaborative-playlist/:id/members/:memberUserId', requireUserAuth, collaborativePlaylistController.removeMember);
router.put('/collaborative-playlist/:id/settings', requireUserAuth, smartCoverParser, collaborativePlaylistController.updateSettings);

// Suggested songs & voting
router.get('/collaborative-playlist/:id/suggestions', requireUserAuth, collaborativePlaylistController.getSuggestions);
router.post('/collaborative-playlist/:id/suggestions', requireUserAuth, smartParser, collaborativePlaylistController.suggestSong);
router.post('/collaborative-playlist/:id/suggestions/:sugId/vote', requireUserAuth, smartParser, collaborativePlaylistController.voteSuggestion);
router.post('/collaborative-playlist/:id/suggestions/:sugId/moderate', requireUserAuth, smartParser, collaborativePlaylistController.moderateSuggestion);

// Activity feed, comments & moderation reporting
router.get('/collaborative-playlist/:id/activity', requireUserAuth, collaborativePlaylistController.getActivity);
router.get('/collaborative-playlist/:id/comments', requireUserAuth, collaborativePlaylistController.getComments);
router.post('/collaborative-playlist/:id/comments', requireUserAuth, smartParser, collaborativePlaylistController.addComment);
router.post('/collaborative-playlist/:id/comments/:commentId/like', requireUserAuth, smartParser, collaborativePlaylistController.toggleCommentLike);
router.delete('/collaborative-playlist/:id/comments/:commentId', requireUserAuth, collaborativePlaylistController.deleteComment);
router.post('/collaborative-playlist/:id/report', requireUserAuth, smartParser, collaborativePlaylistController.reportPlaylistOrUser);

// ── Listen Together Live Session routes ───────────────────────────────────────
router.post('/listen-together/start', requireUserAuth, smartParser, collaborativePlaylistController.startListenTogether);
router.post('/listen-together/join', requireUserAuth, smartParser, collaborativePlaylistController.joinListenTogether);
router.get('/listen-together/active', requireUserAuth, collaborativePlaylistController.listActiveListenTogether);
router.get('/listen-together/:sessionId', requireUserAuth, collaborativePlaylistController.getListenTogetherSession);
router.post('/listen-together/:sessionId/leave', requireUserAuth, smartParser, collaborativePlaylistController.leaveListenTogether);
router.post('/listen-together/:sessionId/end', requireUserAuth, smartParser, collaborativePlaylistController.endListenTogether);
router.put('/listen-together/:sessionId/mode', requireUserAuth, smartParser, collaborativePlaylistController.updateListenTogetherMode);
router.post('/listen-together/:sessionId/transfer-host', requireUserAuth, smartParser, collaborativePlaylistController.transferListenTogetherHost);

// Recommendation Event Tracking & Taste Profile
router.post('/track-event', requireUserAuth, smartParser, userController.trackEvent);
router.get('/taste-profile', requireUserAuth, userController.getTasteProfile);

module.exports = router;

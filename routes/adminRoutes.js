const express = require('express');
const adminController = require('../controllers/adminController');
const menuController = require('../controllers/menuController');
const monetizationController = require('../controllers/monetizationController');
const collabAdminController = require('../controllers/collabAdminController');
const { requireAdminAuth } = require('../middleware/authMiddleware');
const multer = require('multer');
const path = require('path');
const fs = require('fs');
const admin = require('firebase-admin');
const FirebaseStorage = require('multer-firebase-storage');

const uploadDir = 'uploads';
if (!fs.existsSync(uploadDir)) {
  fs.mkdirSync(uploadDir);
}

// Initialize Firebase Admin if not already initialized
if (process.env.FIREBASE_PROJECT_ID && !admin.getApps().length) {
  admin.initializeApp({
    credential: admin.cert({
      projectId: process.env.FIREBASE_PROJECT_ID,
      clientEmail: process.env.FIREBASE_CLIENT_EMAIL,
      privateKey: process.env.FIREBASE_PRIVATE_KEY?.replace(/\\n/g, '\n'),
    }),
    storageBucket: process.env.FIREBASE_STORAGE_BUCKET
  });
}

// Dynamic Storage: Use Firebase if credentials exist, else fallback to local
const storage = process.env.FIREBASE_PROJECT_ID ? FirebaseStorage({
  bucketName: process.env.FIREBASE_STORAGE_BUCKET,
  credentials: admin.cert({
    projectId: process.env.FIREBASE_PROJECT_ID,
    clientEmail: process.env.FIREBASE_CLIENT_EMAIL,
    privateKey: process.env.FIREBASE_PRIVATE_KEY?.replace(/\\n/g, '\n'),
  }),
  public: true,
  namePrefix: 'music_app_uploads/',
  hooks: {
    beforeUpload: (req, file) => {
      // Create a unique filename
      file.originalname = Date.now() + '-' + Math.round(Math.random() * 1e9) + path.extname(file.originalname);
    }
  }
}) : multer.diskStorage({
  destination: (req, file, cb) => cb(null, uploadDir),
  filename: (req, file, cb) => {
    const uniqueSuffix = Date.now() + '-' + Math.round(Math.random() * 1e9);
    cb(null, uniqueSuffix + path.extname(file.originalname));
  }
});

const upload = multer({ 
  storage,
  fileFilter: (req, file, cb) => {
    const isAudio = file.mimetype.startsWith('audio/');
    const isImage = file.mimetype.startsWith('image/');
    console.log(`Filtering: ${file.originalname} | Mime: ${file.mimetype}`);
    
    if (isAudio || isImage) {
      return cb(null, true);
    }
    cb(new Error(`Only audio and image files are allowed! Rejected: ${file.originalname} (${file.mimetype})`));
  }
});

const router = express.Router();

router.post('/login', adminController.login);
router.get('/dashboard', requireAdminAuth, adminController.getDashboardCounts);
router.post('/upload', requireAdminAuth, upload.single('file'), (req, res) => {
  if (!req.file) return res.status(400).json({ message: 'No file uploaded' });
  
  let url = req.file.fileUrl || req.file.publicUrl; // Firebase returns fileUrl
  if (!process.env.FIREBASE_PROJECT_ID) {
    const baseUrl = process.env.BASE_URL || `${req.protocol}://${req.get('host')}`;
    url = `${baseUrl}/uploads/${req.file.filename}`;
  }
  
  res.json({ url });
});

router.post('/section', requireAdminAuth, adminController.createSection);
router.get('/sections', requireAdminAuth, adminController.getSections);
router.put('/section/:id', requireAdminAuth, adminController.updateSection);
router.delete('/section/:id', requireAdminAuth, adminController.deleteSection);

router.post('/category', requireAdminAuth, upload.single('image'), adminController.createCategory);
router.get('/categories', requireAdminAuth, adminController.getCategories);
router.put('/category/:id', requireAdminAuth, upload.single('image'), adminController.updateCategory);
router.get('/category/:id/songs', requireAdminAuth, adminController.getCategorySongs);
router.put('/category/:id/songs', requireAdminAuth, adminController.updateCategorySongs);
router.delete('/category/:id', requireAdminAuth, adminController.deleteCategory);

router.post('/song', requireAdminAuth, adminController.createSong);
router.post('/song/bulk', requireAdminAuth, adminController.bulkCreateSongs);
router.post('/song/upload', requireAdminAuth, upload.array('files'), adminController.uploadSongs);
router.get('/songs', requireAdminAuth, adminController.getSongs);
router.put('/song/:id', requireAdminAuth, adminController.updateSong);
router.delete('/song/:id', requireAdminAuth, adminController.deleteSong);
router.put('/song/:id/lyrics', requireAdminAuth, adminController.updateLyrics);

router.post('/attribute', requireAdminAuth, adminController.createAttribute);
router.get('/attributes', requireAdminAuth, adminController.getAttributes);
router.delete('/attribute/:id', requireAdminAuth, adminController.deleteAttribute);

router.get('/fetch-metadata', requireAdminAuth, adminController.fetchUrlMetadata);

router.post('/menu', requireAdminAuth, menuController.createMenuItem);
router.get('/menu', requireAdminAuth, menuController.getMenuItems);
router.put('/menu/:id', requireAdminAuth, menuController.updateMenuItem);
router.delete('/menu/:id', requireAdminAuth, menuController.deleteMenuItem);


router.get('/users', requireAdminAuth, adminController.getUsers);
router.delete('/user/:id', requireAdminAuth, adminController.deleteUser);

// Editorial Shelves
router.get('/editorial-shelves', requireAdminAuth, adminController.getEditorialShelves);
router.post('/editorial-shelf', requireAdminAuth, adminController.createEditorialShelf);
router.put('/editorial-shelf/:id', requireAdminAuth, adminController.updateEditorialShelf);
router.delete('/editorial-shelf/:id', requireAdminAuth, adminController.deleteEditorialShelf);

// AI Playlist Generator
router.post('/ai-playlist/curate', requireAdminAuth, adminController.curateAiPlaylist);
router.post('/ai-playlist/create', requireAdminAuth, adminController.createAiPlaylist);
router.get('/ai-playlist/schedule-config', requireAdminAuth, adminController.getAiPlaylistScheduleConfig);
router.put('/ai-playlist/schedule-config', requireAdminAuth, adminController.updateAiPlaylistScheduleConfig);
router.post('/ai-playlist/batch-generate', requireAdminAuth, adminController.generateBatchAiPlaylists);
router.post('/ai-playlist/generate-cover', requireAdminAuth, adminController.generateAiPlaylistCover);
router.get('/ai-playlist/history', requireAdminAuth, adminController.getAiPlaylistHistory);
router.delete('/ai-playlist/:id', requireAdminAuth, adminController.deleteAiPlaylist);

// App Release Configuration (Pre-Release Mode vs Play Store Release Mode)
router.get('/release-config', requireAdminAuth, adminController.getReleaseConfig);
router.put('/release-config', requireAdminAuth, adminController.updateReleaseConfig);
router.post('/release-config/upload-song', requireAdminAuth, upload.array('files'), adminController.uploadLicensedSong);
router.post('/release-config/reset-defaults', requireAdminAuth, adminController.resetDefaultLicensedSongs);

// Monetization Mode & Subscription Management
router.get('/monetization/settings', requireAdminAuth, monetizationController.adminGetMonetizationOverview);
router.put('/monetization/mode', requireAdminAuth, monetizationController.adminUpdateMonetizationMode);
router.post('/monetization/mode', requireAdminAuth, monetizationController.adminUpdateMonetizationMode);
router.post('/monetization/plans', requireAdminAuth, monetizationController.adminCreatePlan);
router.put('/monetization/plans/:id', requireAdminAuth, monetizationController.adminUpdatePlan);
router.delete('/monetization/plans/:id', requireAdminAuth, monetizationController.adminDeletePlan);
router.put('/monetization/subscriptions/:id', requireAdminAuth, monetizationController.adminUpdateSubscription);
router.post('/monetization/users/:userId/subscription', requireAdminAuth, monetizationController.adminManageUserSubscription);

// Payment Gateway (RevenueCat + Stripe UK) Admin Configuration & Diagnostics
router.get('/payment-gateway', requireAdminAuth, monetizationController.adminGetPaymentGatewaySettings);
router.put('/payment-gateway', requireAdminAuth, monetizationController.adminUpdatePaymentGatewaySettings);
router.post('/payment-gateway', requireAdminAuth, monetizationController.adminUpdatePaymentGatewaySettings);
router.post('/payment-gateway/test', requireAdminAuth, monetizationController.adminTestStripeConnection);
router.post('/payment-gateway/test-revenuecat', requireAdminAuth, monetizationController.adminTestRevenueCatConnection);

// Collaborative Playlists & Listen Together Admin Controls
router.get('/collab/overview', requireAdminAuth, collabAdminController.getOverview);
router.put('/collab/settings', requireAdminAuth, collabAdminController.updateSettings);
router.post('/collab/sessions/:sessionId/end', requireAdminAuth, collabAdminController.endActiveSession);
router.put('/collab/playlists/:id/toggle-disable', requireAdminAuth, collabAdminController.toggleDisablePlaylist);
router.put('/collab/reports/:id', requireAdminAuth, collabAdminController.moderateReport);

module.exports = router;

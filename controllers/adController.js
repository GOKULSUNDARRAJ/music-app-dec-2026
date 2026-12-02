const { Advertisement, AppSetting } = require('../models');
const { Op } = require('sequelize');
const monetizationService = require('../services/monetizationService');

exports.getRandomAd = async (req, res, next) => {
  try {
    const evaluation = await monetizationService.evaluateUserPermissions(req.userId || null);
    const shouldShowAds = evaluation.permissions.showAds;

    if (!shouldShowAds) {
      return res.status(200).json({
        status: true,
        googleAdsEnabled: false,
        hasAd: false,
        ad: null,
        active_monetization_mode: evaluation.active_monetization_mode,
        subscription_status: evaluation.subscription_status
      });
    }

    const activeAds = await Advertisement.findAll({
      where: { active: true }
    });

    const googleAdsEnabled = Boolean(evaluation.permissions.showAds);

    if (!activeAds || activeAds.length === 0) {
      return res.status(200).json({
        status: true,
        googleAdsEnabled,
        hasAd: false,
        ad: null,
        active_monetization_mode: evaluation.active_monetization_mode,
        subscription_status: evaluation.subscription_status
      });
    }

    // Pick a random ad
    const randomIndex = Math.floor(Math.random() * activeAds.length);
    const randomAd = activeAds[randomIndex];

    return res.status(200).json({
      status: true,
      googleAdsEnabled,
      hasAd: true,
      active_monetization_mode: evaluation.active_monetization_mode,
      subscription_status: evaluation.subscription_status,
      response: {
        id: randomAd.id,
        adTitle: randomAd.adTitle,
        adType: randomAd.adType,
        mediaUrl: randomAd.mediaUrl,
        imageUrl: randomAd.imageUrl,
        redirectUrl: randomAd.redirectUrl
      }
    });
  } catch (error) {
    return next(error);
  }
};

exports.getAdSettings = async (req, res, next) => {
  try {
    const evaluation = await monetizationService.evaluateUserPermissions(req.userId || null);
    const googleAdsEnabled = Boolean(evaluation.permissions.showAds);

    return res.status(200).json({
      status: true,
      googleAdsEnabled,
      advertisements_enabled: evaluation.advertisements_enabled,
      active_monetization_mode: evaluation.active_monetization_mode,
      subscription_status: evaluation.subscription_status,
      permissions: evaluation.permissions
    });
  } catch (error) {
    return next(error);
  }
};

exports.updateAdSettings = async (req, res, next) => {
  try {
    const { googleAdsEnabled } = req.body;
    const boolVal = (googleAdsEnabled === true || googleAdsEnabled === 'true' || googleAdsEnabled === 1 || googleAdsEnabled === '1');

    await monetizationService.updateMonetizationSettings({
      advertisements_enabled: boolVal
    });

    return res.status(200).json({
      status: true,
      message: `Advertisements ${boolVal ? 'enabled' : 'disabled'} successfully`,
      googleAdsEnabled: boolVal,
      advertisements_enabled: boolVal
    });
  } catch (error) {
    return next(error);
  }
};

exports.getAds = async (req, res, next) => {
  try {
    const ads = await Advertisement.findAll({
      order: [['createdAt', 'DESC']]
    });
    return res.status(200).json(ads);
  } catch (error) {
    return next(error);
  }
};

let ffmpeg = null;
try {
  ffmpeg = require('fluent-ffmpeg');
} catch (e) {
  // fluent-ffmpeg is optional
}
const fs = require('fs');
const path = require('path');

exports.createAd = async (req, res, next) => {
  try {
    const { adTitle, adType, redirectUrl } = req.body;
    let mediaUrl = '';
    let imageUrl = '';

    if (req.files) {
      if (req.files.media && req.files.media.length > 0) {
        const file = req.files.media[0];
        
        // If it's a local video upload (not Firebase) we can compress it if ffmpeg is available
        if (ffmpeg && file.mimetype && file.mimetype.startsWith('video/') && file.path && !file.publicUrl) {
          const inputPath = file.path;
          const outputFilename = `compressed_${file.filename}`;
          const outputPath = path.join(path.dirname(inputPath), outputFilename);

          await new Promise((resolve) => {
            console.log(`Starting compression for video: ${inputPath}`);
            ffmpeg(inputPath)
              .outputOptions([
                '-vf scale=-2:720', // Scale to 720p height
                '-crf 28',          // Higher compression
                '-preset fast',     // Fast encoding speed
                '-movflags faststart' // Optimize for web streaming
              ])
              .save(outputPath)
              .on('end', () => {
                console.log(`Video compression successful: ${outputPath}`);
                // Delete original file to save space
                fs.unlink(inputPath, (err) => {
                  if (err) console.error('Failed to delete original video:', err);
                });
                mediaUrl = `/uploads/${outputFilename}`;
                resolve();
              })
              .on('error', (err) => {
                console.error('Error compressing video (falling back to original):', err);
                // Fallback to original if ffmpeg is missing or fails
                mediaUrl = `/uploads/${file.filename}`;
                resolve();
              });
          });
        } else {
          // Firebase upload or audio file or image
          mediaUrl = file.publicUrl || `/uploads/${file.filename}`;
        }
      }
      
      if (req.files.image && req.files.image.length > 0) {
        imageUrl = req.files.image[0].publicUrl || `/uploads/${req.files.image[0].filename}`;
      }
    }

    if (!mediaUrl) {
      return res.status(400).json({ status: false, message: 'Media file is required' });
    }

    const newAd = await Advertisement.create({
      adTitle,
      adType: adType || 'audio',
      mediaUrl,
      imageUrl,
      redirectUrl,
      active: true
    });

    return res.status(201).json(newAd);
  } catch (error) {
    return next(error);
  }
};

exports.deleteAd = async (req, res, next) => {
  try {
    const { id } = req.params;
    const ad = await Advertisement.findByPk(id);
    if (!ad) {
      return res.status(404).json({ status: false, message: 'Ad not found' });
    }

    await ad.destroy();
    return res.status(200).json({ status: true, message: 'Ad deleted successfully' });
  } catch (error) {
    return next(error);
  }
};

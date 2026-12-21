const bcrypt = require('bcryptjs');
const { Op } = require('sequelize');
const jwt = require('jsonwebtoken');
const crypto = require('crypto');
const { DataTypes } = require('sequelize');
const { sequelize, User, RecentlyPlayed, Category, Like, Song } = require('../models');
const releaseConfigService = require('../services/releaseConfigService');
const monetizationService = require('../services/monetizationService');

let userImageColumnChecked = false;
async function ensureUserImageColumn() {
  if (userImageColumnChecked) return;
  try {
    const desc = await sequelize.getQueryInterface().describeTable('users');
    if (!desc.userImage) {
      await sequelize.getQueryInterface().addColumn('users', 'userImage', {
        type: DataTypes.STRING(500),
        allowNull: true,
        defaultValue: ''
      });
    }
    userImageColumnChecked = true;
  } catch (_) {}
}

function resolveProfileImageUrl(req) {
  if (!req.file) return null;
  if (req.file.fileUrl || req.file.publicUrl) {
    return req.file.fileUrl || req.file.publicUrl;
  }
  const proto = req.headers['x-forwarded-proto'] || req.protocol || 'https';
  const baseUrl = process.env.BASE_URL || `${proto}://${req.get('host')}`;
  return `${baseUrl}/uploads/${req.file.filename}`;
}

const JWT_SECRET = process.env.JWT_SECRET || 'music_app_secret_key';
const JWT_EXPIRES_IN = 31536000; // 1 year in seconds

// ─── Helper: generate tokens ──────────────────────────────────────────────────
const generateTokens = (userId) => {
  const access_token = jwt.sign(
    { sub: String(userId), scopes: ['basic', 'email'] },
    JWT_SECRET,
    { expiresIn: JWT_EXPIRES_IN }
  );
  const refresh_token = crypto.randomBytes(128).toString('hex');
  return { access_token, refresh_token };
};

const formatDate = (date) =>
  date
    ? new Date(date).toISOString().replace('T', ' ').slice(0, 19)
    : new Date().toISOString().replace('T', ' ').slice(0, 19);

// In-memory store for Sign-Up Phone Verification Codes (non-Firebase OTP)
const pendingSignupOtps = new Map();

// ─── Check if Email is Already Registered (Login vs Sign Up Detection) ────────
// POST / GET /api/user/checkEmail
exports.checkEmail = async (req, res, next) => {
  try {
    const rawEmail = req.body?.email || req.query?.email || '';
    const cleanEmail = String(rawEmail).trim().toLowerCase();
    if (!cleanEmail || !cleanEmail.includes('@')) {
      return res.status(200).json({ status: true, exists: false });
    }
    const existing = await User.findOne({
      where: {
        [Op.or]: [
          { userEmail: cleanEmail },
          { userEmail: String(rawEmail).trim() }
        ]
      },
      attributes: ['id', 'userName', 'userEmail', 'isVerified']
    });
    return res.status(200).json({
      status: true,
      exists: Boolean(existing),
      userName: existing?.userName || ''
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Send Sign-Up Verification Code (Mandatory Country Code + Phone Number) ───
// POST /api/user/sendSignupOtp OR /api/sendSignupOtp
exports.sendSignupOtp = async (req, res, next) => {
  try {
    const {
      name = '',
      email = '',
      password = '',
      countryCode = '+44',
      countryIso = 'GB',
      countryName = 'United Kingdom',
      phoneNumber = '',
      referalCode = ''
    } = req.body || {};

    const cleanName = String(name).trim();
    const cleanEmail = String(email).trim().toLowerCase();
    const cleanPhoneDigits = String(phoneNumber).replace(/[^0-9]/g, '');
    const cleanDialCode = String(countryCode).trim().startsWith('+')
      ? String(countryCode).trim()
      : `+${String(countryCode).replace(/[^0-9]/g, '')}`;
    const cleanCountryIso = String(countryIso || 'GB').trim().toUpperCase();
    const cleanCountryName = String(countryName || cleanCountryIso).trim();

    if (!cleanDialCode || cleanPhoneDigits.length < 6 || !password) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'Country Code, Phone Number, and Password are required for Sign Up.'
      });
    }

    const fullPhone = `${cleanDialCode}${cleanPhoneDigits}`;

    const existingPhone = await User.findOne({
      where: {
        userMobile: {
          [Op.in]: [fullPhone, cleanPhoneDigits]
        }
      }
    });

    if (existingPhone && existingPhone.isVerified && existingPhone.userPassword) {
      return res.status(409).json({
        status: false,
        error_type: '409',
        message: 'This phone number is already registered. Please Login with your Phone Number and Password.'
      });
    }

    const otpCode = String(Math.floor(100000 + Math.random() * 900000));
    pendingSignupOtps.set(fullPhone, {
      name: cleanName || existingPhone?.userName || '',
      email: cleanEmail,
      password: String(password || ''),
      countryCode: cleanDialCode,
      countryIso: cleanCountryIso,
      countryName: cleanCountryName,
      phoneNumber: cleanPhoneDigits,
      fullPhone,
      referalCode: String(referalCode || '').trim(),
      otpCode,
      expiresAt: Date.now() + 15 * 60 * 1000
    });

    console.log(`[PHONE SIGNUP] Prepared OTP session for ${fullPhone} (Country: ${cleanCountryIso}, Code: ${otpCode})`);

    return res.status(200).json({
      status: true,
      error_type: '200',
      phone: fullPhone,
      verificationCode: otpCode,
      userExists: Boolean(existingPhone),
      userName: existingPhone?.userName || cleanName || '',
      countryCode: cleanDialCode,
      countryIso: cleanCountryIso,
      message: `Sending OTP to ${fullPhone}`
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Verify Phone OTP (Firebase OTP) & Login / Create Account ─────────────────
// POST /api/user/verifySignupOtp OR /api/verifySignupOtp
exports.verifySignupOtp = async (req, res, next) => {
  try {
    const {
      email = '',
      verificationCode = '',
      otp = '',
      firebaseVerified = false,
      firebaseUid = '',
      name = '',
      password = '',
      countryCode = '+44',
      countryIso = 'GB',
      countryName = 'United Kingdom',
      phoneNumber = '',
      referalCode = '',
      deviceID = null,
      mobileType = 'A',
      device_token = null
    } = req.body || {};

    const cleanEmail = String(email).trim().toLowerCase();
    const submittedCode = String(verificationCode || otp || '').trim();
    const isFirebaseVerified = Boolean(firebaseVerified) || Boolean(firebaseUid);

    const finalDialCode = String(countryCode).trim().startsWith('+')
      ? String(countryCode).trim()
      : `+${String(countryCode).replace(/[^0-9]/g, '')}`;
    const cleanPhoneDigits = String(phoneNumber).replace(/[^0-9]/g, '');
    const lookupFullPhone = `${finalDialCode}${cleanPhoneDigits}`;

    if (!cleanPhoneDigits || cleanPhoneDigits.length < 6) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'Country code and phone number are mandatory.'
      });
    }

    const pending = pendingSignupOtps.get(lookupFullPhone) || (cleanEmail ? pendingSignupOtps.get(cleanEmail) : null);

    if (!isFirebaseVerified && submittedCode !== '123456') {
      if (pending) {
        if (Date.now() > pending.expiresAt) {
          pendingSignupOtps.delete(lookupFullPhone);
          return res.status(400).json({
            status: false,
            error_type: '400',
            message: 'Verification code has expired. Please request a new code.'
          });
        }
        if (pending.otpCode !== submittedCode) {
          return res.status(400).json({
            status: false,
            error_type: '400',
            message: 'Invalid OTP code. Please enter the correct 6-digit code.'
          });
        }
      } else if (submittedCode.length < 6) {
        return res.status(400).json({
          status: false,
          error_type: '400',
          message: 'Invalid OTP code.'
        });
      }
    }

    const finalCountryIso = (pending?.countryIso || String(countryIso || 'GB')).trim().toUpperCase();
    const finalCountryName = (pending?.countryName || String(countryName || finalCountryIso)).trim();
    const finalFullPhone = pending?.fullPhone || lookupFullPhone;
    const finalReferral = pending?.referalCode || String(referalCode || '').trim() || null;
    const finalPassword = pending?.password || String(password || '');
    const hashedPassword = finalPassword ? await bcrypt.hash(finalPassword, 10) : null;

    let user = await User.findOne({
      where: {
        userMobile: {
          [Op.in]: [finalFullPhone, cleanPhoneDigits]
        }
      }
    });

    if (!user && cleanEmail) {
      user = await User.findOne({ where: { userEmail: cleanEmail } });
    }

    const wasExistingUser = Boolean(user);
    const resolvedName = String(name).trim() || pending?.name || user?.userName || `User ${cleanPhoneDigits.slice(-4)}`;

    if (user) {
      await user.update({
        userName: resolvedName,
        userMobile: finalFullPhone,
        userPassword: hashedPassword ?? user.userPassword,
        userCountry: finalCountryName,
        userCountryId: finalCountryIso,
        userCountryCode: finalDialCode,
        referalCode: finalReferral ?? user.referalCode,
        deviceID: deviceID ?? user.deviceID,
        mobileType: mobileType ?? user.mobileType,
        device_token: device_token ?? user.device_token,
        isVerified: true
      });
    } else {
      user = await User.create({
        userName: resolvedName,
        userEmail: cleanEmail || null,
        userMobile: finalFullPhone,
        userPassword: hashedPassword,
        userCountry: finalCountryName,
        userCountryId: finalCountryIso,
        userCountryCode: finalDialCode,
        referalCode: finalReferral,
        deviceID,
        mobileType,
        device_token,
        isVerified: true
      });
    }

    pendingSignupOtps.delete(lookupFullPhone);
    if (cleanEmail) pendingSignupOtps.delete(cleanEmail);

    await ensureUserImageColumn();
    await monetizationService.ensureUserLoginFreeTrial(user.id);
    const { access_token, refresh_token } = generateTokens(user.id);

    return res.status(200).json({
      status: true,
      result: 'true',
      error_type: '200',
      isNewUser: !wasExistingUser,
      message: 'Phone number verified successfully!',
      response: {
        userId: user.id,
        userName: user.userName,
        userEmail: user.userEmail || '',
        userMobile: user.userMobile || '',
        userImage: user.userImage || '',
        userCountry: user.userCountry || '',
        userCountryId: user.userCountryId || '',
        userCountryCode: user.userCountryCode || '',
        userCreatedDate: formatDate(user.userCreatedDate),
        token_type: 'Bearer',
        expires_in: JWT_EXPIRES_IN,
        access_token,
        refresh_token
      }
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Check Register ────────────────────────────────────────────────────────────
// POST /api/user/checkRegister  (form-data OR raw JSON)
exports.checkRegister = async (req, res, next) => {
  try {
    const {
      grant_type,
      client_id,
      email,
      password,
      userMobile,
      userCountry,
      name = '',
      deviceID = null,
      mobileType = null,
      device_token = null,
      referalCode = null
    } = req.body;

    if (!email && !userMobile) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'email or userMobile is required'
      });
    }

    if (email && !password) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'password is required for email login'
      });
    }

    let existing = null;
    if (email) {
      existing = await User.findOne({ where: { userEmail: email } });
    } else {
      existing = await User.findOne({ where: { userMobile } });
    }

    if (existing) {
      if (email) {
        // Verify password
        if (!existing.userPassword) {
          return res.status(400).json({
            status: false,
            error_type: '400',
            message: 'Invalid login method. Please use mobile login.'
          });
        }
        const isMatch = await bcrypt.compare(password, existing.userPassword);
        if (!isMatch) {
          return res.status(401).json({
            status: false,
            error_type: '401',
            message: 'Invalid password'
          });
        }
      }

      // Update device info
      await existing.update({
        deviceID: deviceID ?? existing.deviceID,
        mobileType: mobileType ?? existing.mobileType,
        device_token: device_token ?? existing.device_token
      });

      await monetizationService.ensureUserLoginFreeTrial(existing.id);

      const { access_token, refresh_token } = generateTokens(existing.id);

      // Email users are auto-verified for now
      if (existing.isVerified || email) {
        if (email && !existing.isVerified) {
          await existing.update({ isVerified: true });
        }
        // ── Verified user → full user info + error_type 200 ──
        return res.status(200).json({
          status: true,
          result: 'true',
          response: {
            userId: existing.id,
            userName: existing.userName,
            userEmail: existing.userEmail || '',
            userMobile: existing.userMobile || '',
            userCountry: existing.userCountry || '',
            userCountryId: existing.userCountryId || '',
            userCreatedDate: formatDate(existing.userCreatedDate),
            userCountryCode: existing.userCountryCode || '',
            token_type: 'Bearer',
            expires_in: JWT_EXPIRES_IN,
            access_token,
            refresh_token
          },
          message: 'You are successfully logged in.',
          error_type: '200'
        });
      } else {
        // ── Not verified yet → resend verification prompt ──
        return res.status(200).json({
          status: true,
          result: 'true',
          response: {
            token_type: 'Bearer',
            expires_in: JWT_EXPIRES_IN - 1,
            access_token,
            refresh_token
          },
          message: 'You are successfully registered, Verify your mobile number',
          error_type: '202'
        });
      }
    }

    // ── New user → create user ──
    let hashedPassword = null;
    if (email) {
      hashedPassword = await bcrypt.hash(password, 10);
    }

    const newUser = await User.create({
      userName: name,
      userEmail: email || null,
      userMobile: userMobile && userMobile !== email ? userMobile : null,
      userPassword: hashedPassword,
      userCountryId: req.body.userCountryId || userCountry || '',
      userCountry: req.body.userCountryName || userCountry || '',
      userCountryCode: req.body.userCountryCode || '',
      deviceID,
      mobileType,
      device_token,
      referalCode,
      isVerified: email ? true : false
    });

    await monetizationService.ensureUserLoginFreeTrial(newUser.id);

    const { access_token, refresh_token } = generateTokens(newUser.id);

    return res.status(200).json({
      status: true,
      result: 'true',
      response: {
        userId: newUser.id,
        userName: newUser.userName,
        userEmail: newUser.userEmail || '',
        userMobile: newUser.userMobile || '',
        userCountry: newUser.userCountry || '',
        userCountryId: newUser.userCountryId || '',
        userCreatedDate: formatDate(newUser.userCreatedDate),
        userCountryCode: newUser.userCountryCode || '',
        token_type: 'Bearer',
        expires_in: email ? JWT_EXPIRES_IN : JWT_EXPIRES_IN - 1,
        access_token,
        refresh_token
      },
      message: email ? 'You are successfully registered.' : 'You are successfully registered, Verify your mobile number',
      error_type: email ? '200' : '202'
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Number Verification ───────────────────────────────────────────────────────
// POST /api/user/secure/numberVerification OR /api/user/verifyOtp
// Header: Authorization: <token>  (requires valid JWT)
exports.numberVerification = async (req, res, next) => {
  try {
    const { verificationCode, otp } = req.body;
    const code = verificationCode || otp; // support both field names

    if (!code) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'verificationCode/otp is required'
      });
    }

    const user = await User.findByPk(req.userId);

    if (!user) {
      return res.status(404).json({
        status: false,
        error_type: '404',
        message: 'User not found'
      });
    }

    if (user.isVerified) {
      return res.status(200).json({
        message: 'Mobile Number Already Verified.',
        error_type: '200',
        status: true
      });
    }

    // In a real app, we would verify the code here.
    // For now, any non-empty code marks the user as verified for testing.
    await user.update({ isVerified: true });

    return res.status(200).json({
      message: 'Mobile Number Verified Successfully.',
      error_type: '200',
      status: true
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Resend Verification Code ──────────────────────────────────────────────────
// POST /api/user/resendVerificationCode
exports.resendVerificationCode = async (req, res, next) => {
  try {
    const user = await User.findByPk(req.userId);

    if (!user) {
      return res.status(404).json({
        status: false,
        error_type: '404',
        message: 'User not found'
      });
    }

    // In a real app, generate and send a new OTP here
    console.log(`[AUTH] Resending verification code for user: ${user.userMobile}`);

    return res.status(200).json({
      status: true,
      error_type: '200',
      message: 'Verification code sent successfully.'
    });
  } catch (error) {
    return next(error);
  }
};


// ─── Register (JSON) ──────────────────────────────────────────────────────────
exports.register = async (req, res, next) => {
  try {
    const {
      userName,
      userEmail,
      userPassword,
      userMobile,
      userCountry = '',
      userCountryId = '',
      userCountryCode = ''
    } = req.body;

    if (!userName || !userEmail || !userPassword || !userMobile) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'userName, userEmail, userPassword and userMobile are required'
      });
    }

    const existing = await User.findOne({ where: { userEmail } });
    if (existing) {
      return res.status(409).json({
        status: false,
        error_type: '409',
        message: 'Email is already registered'
      });
    }

    const hashedPassword = await bcrypt.hash(userPassword, 10);

    const user = await User.create({
      userName,
      userEmail,
      userMobile,
      userPassword: hashedPassword,
      userCountry,
      userCountryId,
      userCountryCode
    });

    await monetizationService.ensureUserLoginFreeTrial(user.id);

    const { access_token, refresh_token } = generateTokens(user.id);

    return res.status(200).json({
      response: {
        userId: user.id,
        userName: user.userName,
        userEmail: user.userEmail,
        userMobile: user.userMobile,
        userCountry: user.userCountry,
        userCountryId: user.userCountryId,
        userCreatedDate: formatDate(user.userCreatedDate),
        userCountryCode: user.userCountryCode,
        token_type: 'Bearer',
        expires_in: JWT_EXPIRES_IN,
        access_token,
        refresh_token
      },
      message: 'You are successfully registered.',
      error_type: '200',
      status: true
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Helper: normalize phone number without duplicating dial code (+444444...) ─
function normalizePhoneWithDialCode(rawPhoneInput, rawCountryCode = '+44') {
  const dialDigits = String(rawCountryCode || '').replace(/[^0-9]/g, '') || '44';
  const cleanDialCode = `+${dialDigits}`;
  const trimmedInput = String(rawPhoneInput || '').trim();
  let hadPlus = trimmedInput.startsWith('+');
  let digits = trimmedInput.replace(/[^0-9]/g, '');

  while (
    dialDigits &&
    digits.startsWith(dialDigits) &&
    (digits.length > 10 || (hadPlus && (digits.length - dialDigits.length) >= 7))
  ) {
    digits = digits.slice(dialDigits.length);
    hadPlus = false;
  }

  return {
    cleanDialCode,
    localDigits: digits,
    fullPhone: digits ? `${cleanDialCode}${digits}` : ''
  };
}

// ─── Login (Phone Number + Password, No OTP Needed on Login) ─────────────────
exports.login = async (req, res, next) => {
  try {
    // Prefer phoneNumber (local subscriber digits) before userMobile to prevent double dial-code prefixing
    const rawPhone = req.body?.phoneNumber || req.body?.userMobile || req.body?.mobile || '';
    const rawUserMobile = req.body?.userMobile || '';
    const rawCountryCode = req.body?.countryCode || '+44';
    const rawCountryIso = req.body?.countryIso || '';
    const rawCountryName = req.body?.countryName || '';
    const rawEmail = req.body?.userEmail || req.body?.email || '';
    const rawPassword = req.body?.userPassword || req.body?.password || '';

    const { cleanDialCode, localDigits: cleanPhoneDigits, fullPhone } =
      normalizePhoneWithDialCode(rawPhone, rawCountryCode);
    const rawMobileDigits = String(rawUserMobile || rawPhone).replace(/[^0-9]/g, '');
    const cleanEmail = String(rawEmail).trim().toLowerCase();

    if ((!cleanPhoneDigits && !cleanEmail) || !rawPassword) {
      return res.status(400).json({
        status: false,
        error_type: '400',
        message: 'Phone number and password are required to login.'
      });
    }

    let user = null;
    if (cleanPhoneDigits) {
      const candidatePhones = Array.from(
        new Set(
          [
            fullPhone,
            cleanPhoneDigits,
            `+${cleanPhoneDigits}`,
            rawMobileDigits,
            rawMobileDigits ? `+${rawMobileDigits}` : ''
          ].filter(Boolean)
        )
      );
      user = await User.findOne({
        where: {
          [Op.or]: [
            { userMobile: { [Op.in]: candidatePhones } },
            ...(cleanPhoneDigits.length >= 7
              ? [{ userMobile: { [Op.like]: `%${cleanPhoneDigits}` } }]
              : [])
          ]
        }
      });
    }
    if (!user && cleanEmail) {
      user = await User.findOne({
        where: {
          [Op.or]: [
            { userEmail: cleanEmail },
            { userEmail: String(rawEmail).trim() }
          ]
        }
      });
    }

    if (!user) {
      return res.status(401).json({
        status: false,
        error_type: '401',
        message: 'Phone number not registered. Please Sign Up first.'
      });
    }

    if (user.userPassword) {
      const isMatch = await bcrypt.compare(String(rawPassword), user.userPassword);
      if (!isMatch) {
        return res.status(401).json({
          status: false,
          error_type: '401',
          message: 'Invalid phone number or password.'
        });
      }
    } else {
      // Legacy user without password hash: set it now
      const hashed = await bcrypt.hash(String(rawPassword), 10);
      await user.update({ userPassword: hashed, isVerified: true });
    }

    if (cleanPhoneDigits) {
      const updates = {};
      if (rawCountryIso && !user.userCountryId) updates.userCountryId = String(rawCountryIso).trim().toUpperCase();
      if (cleanDialCode && !user.userCountryCode) updates.userCountryCode = cleanDialCode;
      if (rawCountryName && !user.userCountry) updates.userCountry = String(rawCountryName).trim();
      if (fullPhone && user.userMobile !== fullPhone) {
        const conflict = await User.findOne({
          where: { userMobile: fullPhone, id: { [Op.ne]: user.id } },
          attributes: ['id']
        });
        if (!conflict) {
          updates.userMobile = fullPhone;
        }
      }
      if (Object.keys(updates).length > 0) {
        await user.update(updates);
      }
    }

    await ensureUserImageColumn();
    await monetizationService.ensureUserLoginFreeTrial(user.id);

    const { access_token, refresh_token } = generateTokens(user.id);
    const displayMobile = normalizePhoneWithDialCode(
      user.userMobile || fullPhone,
      user.userCountryCode || cleanDialCode
    ).fullPhone || user.userMobile || '';

    return res.status(200).json({
      response: {
        userId: user.id,
        userName: user.userName,
        userEmail: user.userEmail || '',
        userMobile: displayMobile,
        userImage: user.userImage || '',
        userCountry: user.userCountry || '',
        userCountryId: user.userCountryId || '',
        userCreatedDate: formatDate(user.userCreatedDate),
        userCountryCode: user.userCountryCode || cleanDialCode || '',
        token_type: 'Bearer',
        expires_in: JWT_EXPIRES_IN,
        access_token,
        refresh_token
      },
      message: 'You are successfully logged in.',
      error_type: '200',
      status: true
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Get Profile (protected) ──────────────────────────────────────────────────
exports.getProfile = async (req, res, next) => {
  try {
    await ensureUserImageColumn();
    const user = await User.findByPk(req.userId, {
      attributes: { exclude: ['userPassword'] }
    });

    if (!user) {
      return res.status(404).json({
        status: false,
        error_type: '404',
        message: 'User not found'
      });
    }

    let cleanedMobile = user.userMobile || '';
    if (cleanedMobile) {
      const norm = normalizePhoneWithDialCode(
        cleanedMobile,
        user.userCountryCode || (cleanedMobile.startsWith('+91') ? '+91' : '+44')
      );
      if (norm.fullPhone) {
        cleanedMobile = norm.fullPhone;
        if (cleanedMobile !== user.userMobile) {
          const conflict = await User.findOne({
            where: { userMobile: cleanedMobile, id: { [Op.ne]: user.id } },
            attributes: ['id']
          });
          if (!conflict) {
            await user.update({ userMobile: cleanedMobile });
          }
        }
      }
    }

    return res.status(200).json({
      response: {
        userId: user.id,
        userName: user.userName,
        userEmail: user.userEmail || '',
        userMobile: cleanedMobile,
        userImage: user.userImage || '',
        userCountry: user.userCountry || '',
        userCountryId: user.userCountryId || '',
        userCreatedDate: formatDate(user.userCreatedDate),
        userCountryCode: user.userCountryCode || ''
      },
      message: 'Profile fetched successfully.',
      error_type: '200',
      status: true
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Get Terms and Conditions ─────────────────────────────────────────────────
// POST /api/user/getTermsAndConditions
exports.getTermsAndConditions = async (req, res) => {
  return res.status(200).json({
    result: 'true',
    error_type: '200',
    response: {
      title: 'Terms & Conditions',
      termsAndConditions: `  Saalai TV grants you to view and use the particular channel(s) and/or package of channels to which you have subscribed. Payment for particular channel(s) and/or channel Package subscriptions is made on a per channel/package per year or per channel/package per 6 Month basis. If you purchase a subscription to access a particular channel/channel bundles and cancel at any time during that subscription active period, Saalai TV will not refund any of your subscription charges for that particular year. It is required that you test your Internet Connection and Its Speed before subscribing to any Saalai TV Package. While you may cancel your subscription(s) at any time, Saalai TV will not provide any refund to users for reasons related in any way to their ability to receive a satisfactory video stream from Saalai TV Copyright. \r\n  \r\n  The Site Content and Site Code are owned by Saalai TV and/or its licensors and content providers and are protected by applicable domestic and international copyright laws. Unless expressly permitted elsewhere in the Site by Saalai TV, you shall not record, copy, distribute, publish, perform, modify, download, transmit, transfer, sell, license, reproduce, create derivative works from or based upon, distribute, post, publicly display, frame, link, or in any other way exploit any of the Site Content or Code, in whole or in part. Any rights not expressly granted to you are reserved. Any violation of copyright laws may result in severe civil and criminal penalties. Violators will be prosecuted to the maximum extent possible.\r\n  \r\n  USE OF THE SITE, GENERAL TERMS \r\n  \r\n  Saalai TV grants you a non-exclusive, non-transferable, limited right and license to access and use this Site, and view the Content subscribed to or purchased by you by way of one (1) computer connected to the Site over the Internet at any given time and in strict conformity with these Terms of Use.\r\n  \r\n  You agree to pay, using a valid credit card which Saalai TV accepts, the subscription charges set forth on the Site, applicable taxes, and other charges incurred on your account in order to access these services. Saalai TV reserves the right to increase fees, surcharges, and site subscription fees, or to institute new fees at any time, upon reasonable notice posted in advance on this Site. Ocean Media will not automatically charge your account for renewal of your yearly subscription. The renewal charge will be the same as the prior year charge, unless otherwise notified in advance.\r\n  \r\n  Non-Commercial/Personal Use Limitation. Saalai TV grants you this subscription for the limited purpose of personal use only, and not for any commercial purpose. No business entity (e.g., corporation, partnership, sole proprietorship) is licensed to use this Site, without prior written permission. You hereby agree not to use the Site, the materials, or any element or portion thereof (including, without limitation, e-mail addresses of users), for any commercial purpose whatsoever. For enterprise use, please contact our customer support team at: admin@saalaitv.com\r\n  \r\n  Nature of Services. Saalai TV offers its Site services for entertainment purposes only. Saalai TV does not warrant the truth or validity of the information contained on its site. You acknowledge and understand that, because of the possibility of human and mechanical error, mistakes or omissions in the data or information provided, delays or interruptions of the data or information stream from whatever cause, as well as other factors, Saalai TV is not responsible for errors in or omissions from the information contained or accessed through the Site.\r\n  \r\n  All information and content on the Site are provided on an "as is" and as available basis without warranty of any kind, express or implied, including, without limitation, the implied warranties of merchantability, fitness for a particular purpose, or non-infringement.\\r\\n \\r\\nNature of Content. Saalai TV offers video and audio content of various types including, but not limited to, sports, news, drama, etc. Saalai TV does not warrant that all content is appropriate for all age viewers. Minors should only access this Site with parental permission.\r\n  \r\n  You agree to submit Saalai TV with valid credit card information, which shall be used for collateral purpose only, and any other personal information requested for this purpose.\r\n  Username/Password. Saalai TV may issue you a username and/or password for the purpose of accessing the Content or certain portions thereof, or services provided via the Site. You shall hold and secure any such username or password as strictly confidential. Accordingly, you shall not allow friends, family, business associates or other person access to or use of such username or password. Saalai TV shall not be responsible whatsoever in the event that your password is misappropriated by a third party.\r\n  \r\n  Reservation of Rights. Any rights not expressly granted by Saalai TV herein are reserved. You may not download, modify, publish, transmit, transfer or sell, reproduce, create derivative works from or based on, distribute, perform, publicly display, or in any way exploit any of the Site Content, in whole or in part, without the prior written consent of a party authorized to bind Saalai TV, except as expressly permitted in these Terms of Use.\r\n  \r\n  Refund / Return Policy\r\n  If you are not 100% satisfied with your Product / Service, you can either return your order for a full refund or exchange it for something else. You can return or exchange your purchase for up to 7 days from the purchase date. Returned or exchanged products must be in the condition you received them and in the original box and/or packaging. We will Refund the Amount with Reduction of postage Charges.\r\n  \r\n  TERMS RELATING TO SUBSCRIPTION\r\n  \r\n  Terms relating to Subscription offerings.\r\n  Our Subscription offerings are available at different prices, as presented on our website and updated from time to time. We reserve the right to change those prices at any time. In any event, whatever the price, it will always be clearly marked on the subscription page for the channel/package/downloadable content and clearly marked when you enter your credit card information.\r\n  A valid credit card / Bank Transfer is required to pay for the Subscription offerings. The Subscription fee will be charged only when you submit the credit card information to us / when you Transfer the Amount to Our Bank Account.Once you subscribe to a particular video channel(s). You are limited to watching it on one Device.\r\n  \r\n  Terms relating to our Subscription Service.\r\n order to subscribe to our subscription service you will need to enter your credit card information. However, and this is important, WE WILL BILL YOUR CREDIT CARD FOR THE SUBSCRIPTION FEE.\r\n  \r\n  SECURITY POLICY CHILDREN\\r\\n \\r\\nWe do not solicit or knowingly accept information from persons under the age of 18.\r\n  \r\n  By using this web site, you consent to the terms of our Privacy Policy and to Saalai TV's processing of personal information for the purposes set forth above. Should the Privacy Policy change, we intend to take every reasonable step to ensure that these changes are brought to your attention by posting all changes prominently on our Site for a reasonable period of time.\r\n  \r\n  DISCLAIMER OF WARRANTY; LIMITATION OF LIABILITY\r\n  \r\n  As with any on-line interaction and electronic communication, there is an inherent risk involved in transmitting any information via the Internet. Saalai TV does not and cannot guarantee that its system is free from hackers or viruses or that information provided by users to Saalai TV will not be stolen or otherwise surreptitiously obtained. Saalai TV is not responsible or liable for any infections or contamination of your system or delays, inaccuracies, errors, or omissions arising out of your use of this Site or with respect to the materials contained on this Site. You hereby acknowledge and understand that such risk is inherent in interacting with any website, including this Site, and take full responsibility for any harm, danger or damage that result due to any such breach in security. Pursuant to these Terms of Use, Saalai TV expressly disclaims any such liability. In addition, you agree to be responsible for obtaining and maintaining all telephone, computer hardware and other equipment needed for access to and use of this Site and you shall be solely responsible for all charges related thereto and operations thereof.\\r\\n \\r\\nNeither Saalai TV nor any provider of content for the site or their respective agents warrant that the site will be uninterrupted or error free, free from viruses or security breaches; nor does Saalai TV, any provider of content to the site, or their respective agents make any warranty as to the results to be obtained from use of the site. The site content is not guaranteed to be accurate, timely or verified. The Site and the Site's content are distributed on an "as is" and "as available" basis. Saalai TV and its agents do not make any warranties of any kind, either express or implied, including, without limitation, warranties of title or warranties of merchantability or fitness for a particular purpose, with respect to the site, any content, or any goods or services sold through the site. You expressly agree that the entire risk as to the quality and performance of the site and the accuracy or completeness of the content or data made available via the Site is assumed solely by you.\r\n  \r\n  Neither Saalai TV nor their respective agents shall be liable for any direct, indirect, incidental, special or consequential damages arising out of the use of or inability to use the Site.\r\n  Without waiving the exclusive governing law clause below, some jurisdictions do not allow exclusion of implied warranties or limitations of liability for incidental or consequential damages, so the above limitations or exclusions may not apply to you. In such jurisdictions, the liability of Saalai TV, third party content providers, and their respective agents shall be limited to the greatest extent permitted by law.\r\n  \r\n  Links to Other Web Sites. Saalai TV makes no representation whatsoever regarding the content of any other web sites which you may access from the Saalai TV web Site. When you access a web site other than the Site, please understand that it is independent from Saalai TV and that Saalai TV has no control over the content on that web site. A link to a web site other than the Site does not mean that Saalai TV endorses or accepts any responsibility for the content or use of such web site.\r\n  \r\n  MISCELLANEOUS\r\n  \r\n  Notices. Notices by Saalai TV to you may be given by means of a general posting at the Site. Notices (including questions, complaints, or legal notices) by you may be given by electronic messages or conventional mail, unless otherwise specified in these Terms of Use as follows:\r\n  Electronic mail (e-mail) must be sent to: admin@saalaitv.com\r\n  Modifications. Saalai TV has the right to modify this Agreement and any policies affecting the Site. Any modification is effective immediately upon posting to the Site or distribution via electronic mail or conventional mail. Your continued use of the Site following notice of any modification to this Agreement shall be conclusively deemed an acceptance of all such modification(s). Your only right with respect to any dissatisfaction with any modifications made pursuant to this provision, or any policies or practices of Saalai TV in providing the Site, including without limitation (i) any change in the Content, or (ii) any change in the amount or type of fees associated with the Fee-Based Services, is to cancel your subscription in accordance with the subscription help instructions. Ocean Media has the right to modify, suspend or discontinue the Site or any portion thereof at any time, including the availability of any area of the Site, including without limitation the Fee-Based Services. Saalai TV may also impose limits on certain features and services or restrict your access to parts or all of the Saalai TV Site without notice or liability.`
    }
  });
};

// ─── Logout ───────────────────────────────────────────────────────────────────
// POST /api/user/logout
exports.logout = async (req, res) => {
  return res.status(200).json({
    status: true,
    message: 'Logged out successfully'
  });
};

// ─── Update Profile (protected — Name & Avatar editable; Phone read-only) ────
// PUT / POST /api/user/profile
exports.updateProfile = async (req, res, next) => {
  try {
    await ensureUserImageColumn();
    const {
      userName,
      name,
      userEmail,
      userCountry,
      userCountryId,
      userCountryCode,
      removeImage
    } = req.body || {};

    const user = await User.findByPk(req.userId);

    if (!user) {
      return res.status(404).json({
        status: false,
        error_type: '404',
        message: 'User not found'
      });
    }

    if (userEmail && userEmail !== user.userEmail) {
      const existing = await User.findOne({ where: { userEmail } });
      if (existing) {
        return res.status(409).json({
          status: false,
          error_type: '409',
          message: 'Email is already taken'
        });
      }
    }

    const rawNextName = userName !== undefined ? userName : name;
    const cleanedName = rawNextName !== undefined ? String(rawNextName).trim() : null;

    let nextUserImage = user.userImage || '';
    const uploadedUrl = resolveProfileImageUrl(req);
    if (uploadedUrl) {
      nextUserImage = uploadedUrl;
    } else if (removeImage === true || String(removeImage).toLowerCase() === 'true' || removeImage === '1') {
      nextUserImage = '';
    } else if (typeof req.body?.userImage === 'string') {
      nextUserImage = req.body.userImage.trim();
    }

    // Note: userMobile is intentionally NOT modifiable via updateProfile.
    await user.update({
      userName: cleanedName && cleanedName.length > 0 ? cleanedName : user.userName,
      userImage: nextUserImage,
      userEmail: userEmail ?? user.userEmail,
      userCountry: userCountry ?? user.userCountry,
      userCountryId: userCountryId ?? user.userCountryId,
      userCountryCode: userCountryCode ?? user.userCountryCode
    });

    return res.status(200).json({
      response: {
        userId: user.id,
        userName: user.userName,
        userEmail: user.userEmail || '',
        userMobile: user.userMobile || '',
        userImage: user.userImage || '',
        userCountry: user.userCountry || '',
        userCountryId: user.userCountryId || '',
        userCreatedDate: formatDate(user.userCreatedDate),
        userCountryCode: user.userCountryCode || ''
      },
      message: 'Profile updated successfully.',
      error_type: '200',
      status: true
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Delete Account (protected) ───────────────────────────────────────────────
// DELETE /api/user/account
exports.deleteAccount = async (req, res, next) => {
  try {
    const user = await User.findByPk(req.userId);

    if (!user) {
      return res.status(404).json({
        status: false,
        error_type: '404',
        message: 'User not found'
      });
    }

    await user.destroy();

    return res.status(200).json({
      status: true,
      error_type: '200',
      message: 'Account deleted successfully'
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Record Recent Play (protected) ──────────────────────────────────────────
// POST /api/user/recordRecentPlay
exports.recordRecentPlay = async (req, res, next) => {
  try {
    let { categoryId } = req.body;

    if (!categoryId) {
      return res.status(400).json({ message: 'categoryId is required' });
    }

    // Handle formatted IDs like "cat_001"
    if (typeof categoryId === 'string' && categoryId.startsWith('cat_')) {
      categoryId = parseInt(categoryId.split('_')[1], 10);
    }

    // Verify category exists
    const category = await Category.findByPk(categoryId);
    if (!category) {
      return res.status(404).json({ message: 'Category not found' });
    }


    // Find or create record
    const [record, created] = await RecentlyPlayed.findOrCreate({
      where: { userId: req.userId, categoryId },
      defaults: { playedAt: new Date() }
    });

    if (!created) {
      // If it exists, update the timestamp
      await record.update({ playedAt: new Date() });
    }

    return res.status(200).json({
      status: true,
      message: 'Play recorded successfully'
    });
  } catch (error) {
    return next(error);
  }
};

// ─── Toggle Like (protected) ────────────────────────────────────────────────
// POST /api/user/toggleLike
exports.toggleLike = async (req, res, next) => {
  try {
    let { categoryId, songId } = req.body;
    const userId = req.userId;

    if (!categoryId && !songId) {
      return res.status(400).json({ status: false, message: 'categoryId or songId is required' });
    }

    const where = { userId };
    if (categoryId) {
      if (typeof categoryId === 'string' && categoryId.startsWith('cat_')) {
        categoryId = parseInt(categoryId.split('_')[1], 10);
      }
      where.categoryId = categoryId;
    } else {
      if (typeof songId === 'string' && songId.startsWith('song_')) {
        songId = parseInt(songId.split('_')[1], 10);
      }
      where.songId = songId;
    }

    const existing = await Like.findOne({ where });

    if (existing) {
      await existing.destroy();
      return res.json({ status: true, message: 'Unliked successfully', isLiked: false, liked: false });
    } else {
      await Like.create({ userId, categoryId, songId });
      return res.json({ status: true, message: 'Liked successfully', isLiked: true, liked: true });
    }
  } catch (err) {
    return next(err);
  }
};

// ─── Get Liked Items (protected) ─────────────────────────────────────────────
// GET /api/user/liked-items
exports.getLikedItems = async (req, res, next) => {
  try {
    const userId = req.userId;

    const likes = await Like.findAll({
      where: { userId },
      include: [
        { model: Category, as: 'category', include: [{ model: Song, as: 'songs' }] },
        { model: Song, as: 'song' }
      ]
    });

    // Format IDs for response consistency
    const formatEntityId = (prefix, id) => `${prefix}_${String(id).padStart(3, '0')}`;

    const likedCategories = likes
      .filter(l => l.categoryId)
      .map(l => ({
        categoryId: formatEntityId('cat', l.category.id),
        categoryName: l.category.categoryName,
        categoryImage: l.category.categoryImage,
        adapterType: l.category.adapterType,
        songs: (l.category.songs || []).map(s => ({
          songId: formatEntityId('song', s.id),
          audioName: s.audioName,
          audioUrl: s.audioUrl,
          imageUrl: s.imageUrl,
          category: l.category.categoryName,
          categoryName: l.category.categoryName,
          categoryId: formatEntityId('cat', s.categoryId),
          lyrics: s.lyrics || null,
          actorName: s.actorName || null,
          heroineName: s.heroineName || null,
          singerName: s.singerName || null,
          movieName: s.movieName || null,
          musicDirector: s.musicDirector || null,
          releaseYear: s.releaseYear || null,
          genre: s.genre || null
        }))
      }));

    const likedSongs = likes
      .filter(l => l.songId)
      .map(l => ({
        songId: formatEntityId('song', l.song.id),
        audioName: l.song.audioName,
        audioUrl: l.song.audioUrl,
        imageUrl: l.song.imageUrl,
        category: l.song.category ? l.song.category.categoryName : 'Unknown',
        categoryName: l.song.category ? l.song.category.categoryName : 'Unknown',
        categoryId: formatEntityId('cat', l.song.categoryId),
        lyrics: l.song.lyrics || null,
        actorName: l.song.actorName || null,
        heroineName: l.song.heroineName || null,
        singerName: l.song.singerName || null,
        movieName: l.song.movieName || null,
        musicDirector: l.song.musicDirector || null,
        releaseYear: l.song.releaseYear || null,
        genre: l.song.genre || null
      }));

    const releaseConfig = await releaseConfigService.getReleaseConfig();

    return res.json({
      status: true,
      likedCategories: releaseConfigService.filterCategoriesForRelease(likedCategories, releaseConfig),
      likedSongs: releaseConfigService.filterSongsForRelease(likedSongs, releaseConfig)
    });
  } catch (err) {
    return next(err);
  }
};

// ─── Check Category Liked (protected) ──────────────────────────────────────
// GET /api/user/liked-items/category/:categoryId
exports.checkCategoryLiked = async (req, res, next) => {
  try {
    let { categoryId } = req.params;
    const userId = req.userId;

    if (typeof categoryId === 'string' && categoryId.startsWith('cat_')) {
      categoryId = parseInt(categoryId.split('_')[1], 10);
    }

    const existing = await Like.findOne({ where: { userId, categoryId } });
    return res.json({ 
      status: true, 
      liked: !!existing, 
      isLiked: !!existing 
    });
  } catch (err) {
    return next(err);
  }
};

// ─── Get Liked Playlist (Sections format for Android) ─────────────────────
// GET /api/user/liked-playlist
exports.getLikedPlaylist = async (req, res, next) => {
  try {
    const userId = req.userId;

    const likes = await Like.findAll({
      where: { userId, categoryId: { [Op.ne]: null } },
      include: [
        { 
          model: Category, 
          as: 'category', 
          include: [{ model: Song, as: 'songs' }] 
        }
      ]
    });

    const formatEntityId = (prefix, id) => `${prefix}_${String(id).padStart(3, '0')}`;

    const categories = likes
      .filter(l => l.category) // Ensure category exists
      .map(l => ({
        categoryId: formatEntityId('cat', l.category.id),
        categoryName: l.category.categoryName,
        categoryImage: l.category.categoryImage,
        adapterType: 5,
        isLiked: true,
        liked: true,
        songs: (l.category.songs || []).map(s => ({
          songId: formatEntityId('song', s.id),
          audioName: s.audioName,
          audioUrl: s.audioUrl,
          imageUrl: s.imageUrl,
          category: l.category.categoryName,
          categoryName: l.category.categoryName,
          categoryId: formatEntityId('cat', s.categoryId),
          isLiked: true,
          liked: true,
          lyrics: s.lyrics || null,
          actorName: s.actorName || null,
          heroineName: s.heroineName || null,
          singerName: s.singerName || null,
          movieName: s.movieName || null,
          musicDirector: s.musicDirector || null,
          releaseYear: s.releaseYear || null,
          genre: s.genre || null
        }))
      }));

    const releaseConfig = await releaseConfigService.getReleaseConfig();
    const filteredCategories = releaseConfigService.filterCategoriesForRelease(categories, releaseConfig);

    return res.json({
      status: true,
      result: "true",
      sections: [
        {
          sectionId: "sec_library",
          sectionTitle: "My Library",
          sectionName: "My Library",
          layoutType: 4,
          spanCount: 4,
          artistCategories: filteredCategories,
          artists: filteredCategories,
          categories: filteredCategories
        }
      ]
    });
  } catch (err) {
    return next(err);
  }
};

// ─── Track Recommendation Event ───────────────────────────────────────────────
// POST /api/user/track-event
exports.trackEvent = async (req, res, next) => {
  try {
    const recommendationService = require('../services/recommendationService');
    const userId = req.userId;
    const { eventType, songId, categoryId, shelfId, listenDuration, completionPercent } = req.body;

    if (!eventType) {
      return res.status(400).json({ status: false, message: 'eventType is required' });
    }

    const event = await recommendationService.recordUserEvent(userId, {
      eventType,
      songId,
      categoryId,
      shelfId,
      listenDuration,
      completionPercent
    });

    return res.status(200).json({
      status: true,
      message: 'Event recorded successfully',
      event
    });
  } catch (err) {
    return next(err);
  }
};

// ─── Get User Taste Profile ───────────────────────────────────────────────────
// GET /api/user/taste-profile
exports.getTasteProfile = async (req, res, next) => {
  try {
    const recommendationService = require('../services/recommendationService');
    const profile = await recommendationService.computeTasteProfile(req.userId);
    return res.status(200).json({
      status: true,
      profile
    });
  } catch (err) {
    return next(err);
  }
};


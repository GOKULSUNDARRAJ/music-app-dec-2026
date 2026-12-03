const { DataTypes } = require('sequelize');
const sequelize = require('../config/database');

const User = sequelize.define('User', {
  id: {
    type: DataTypes.INTEGER,
    autoIncrement: true,
    primaryKey: true
  },
  userName: {
    type: DataTypes.STRING(100),
    allowNull: false,
    defaultValue: ''
  },
  userEmail: {
    type: DataTypes.STRING(150),
    allowNull: true,
    unique: true
  },
  userMobile: {
    type: DataTypes.STRING(20),
    allowNull: true,
    unique: true
  },
  userImage: {
    type: DataTypes.STRING(500),
    allowNull: true,
    defaultValue: ''
  },
  userPassword: {
    type: DataTypes.STRING(255),
    allowNull: true,
    defaultValue: null
  },
  userCountry: {
    type: DataTypes.STRING(100),
    allowNull: true,
    defaultValue: ''
  },
  userCountryId: {
    type: DataTypes.STRING(10),
    allowNull: true,
    defaultValue: ''
  },
  userCountryCode: {
    type: DataTypes.STRING(10),
    allowNull: true,
    defaultValue: ''
  },
  deviceID: {
    type: DataTypes.STRING(255),
    allowNull: true,
    defaultValue: null
  },
  mobileType: {
    type: DataTypes.STRING(5),
    allowNull: true,
    defaultValue: null
  },
  device_token: {
    type: DataTypes.TEXT,
    allowNull: true,
    defaultValue: null
  },
  referalCode: {
    type: DataTypes.STRING(50),
    allowNull: true,
    defaultValue: null
  },
  isVerified: {
    type: DataTypes.BOOLEAN,
    allowNull: false,
    defaultValue: false
  },
  subscription_status: {
    type: DataTypes.STRING(30),
    allowNull: false,
    defaultValue: 'free'
  },
  subscription_expiry_date: {
    type: DataTypes.DATE,
    allowNull: true,
    defaultValue: null
  },
  subscription_plan_id: {
    type: DataTypes.INTEGER,
    allowNull: true,
    defaultValue: null
  }
}, {
  tableName: 'users',
  timestamps: true,
  createdAt: 'userCreatedDate',
  updatedAt: 'userUpdatedDate'
});

module.exports = User;

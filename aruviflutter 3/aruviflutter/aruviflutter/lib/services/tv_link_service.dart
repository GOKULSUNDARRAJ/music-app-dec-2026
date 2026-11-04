import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class LinkedTvDevice {
  final int id;
  final String deviceId;
  final String deviceName;
  final String platform;
  final String appVersion;
  final DateTime? lastActiveAt;
  final DateTime? lastLoginAt;
  final String status;

  LinkedTvDevice({
    required this.id,
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.appVersion,
    this.lastActiveAt,
    this.lastLoginAt,
    required this.status,
  });

  factory LinkedTvDevice.fromJson(Map<String, dynamic> json) {
    return LinkedTvDevice(
      id: json['id'] is int ? json['id'] : int.tryParse(json['id'].toString()) ?? 0,
      deviceId: json['deviceId']?.toString() ?? '',
      deviceName: json['deviceName']?.toString() ?? 'Aruvi TV',
      platform: json['platform']?.toString() ?? 'android_tv',
      appVersion: json['appVersion']?.toString() ?? '1.0.0',
      lastActiveAt: json['lastActiveAt'] != null ? DateTime.tryParse(json['lastActiveAt'].toString()) : null,
      lastLoginAt: json['lastLoginAt'] != null ? DateTime.tryParse(json['lastLoginAt'].toString()) : null,
      status: json['status']?.toString() ?? 'ACTIVE',
    );
  }
}

class TvLinkService {
  static const String baseUrl = 'https://aruvi.thirai.net/api';

  static Future<String?> _getToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('access_token') ?? prefs.getString('token');
  }

  /// Approve and link a TV using its 6-digit code
  static Future<Map<String, dynamic>> approveTvPairing({
    required String code,
    String? deviceName,
  }) async {
    final token = await _getToken();
    if (token == null || token.isEmpty) {
      return {
        'status': false,
        'message': 'You must be logged in to link a TV device.',
      };
    }

    try {
      final res = await http.post(
        Uri.parse('$baseUrl/auth/tv/pair/approve'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
        body: jsonEncode({
          'code': code.trim().toUpperCase(),
          if (deviceName != null && deviceName.isNotEmpty) 'deviceName': deviceName,
        }),
      );

      final data = jsonDecode(res.body);
      if (res.statusCode == 200 && data['status'] == true) {
        return {
          'status': true,
          'message': data['message'] ?? 'TV linked successfully',
          'deviceName': data['deviceName'] ?? 'Aruvi Android TV',
        };
      } else {
        return {
          'status': false,
          'code': data['code'],
          'message': data['message'] ?? 'Failed to link TV. Please check the code.',
        };
      }
    } catch (e) {
      return {
        'status': false,
        'message': 'Network error: ${e.toString()}',
      };
    }
  }

  /// Fetch all active linked TV devices for this user
  static Future<List<LinkedTvDevice>> getLinkedDevices() async {
    final token = await _getToken();
    if (token == null || token.isEmpty) return [];

    try {
      final res = await http.get(
        Uri.parse('$baseUrl/auth/tv/devices'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data['status'] == true && data['data'] is List) {
          return (data['data'] as List)
              .map((item) => LinkedTvDevice.fromJson(item))
              .toList();
        }
      }
    } catch (e) {
      // ignore
    }
    return [];
  }

  /// Revoke / unlink a TV device
  static Future<bool> revokeTvDevice(int deviceId) async {
    final token = await _getToken();
    if (token == null || token.isEmpty) return false;

    try {
      final res = await http.delete(
        Uri.parse('$baseUrl/auth/tv/devices/$deviceId'),
        headers: {
          'Authorization': 'Bearer $token',
        },
      );

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        return data['status'] == true;
      }
    } catch (e) {
      // ignore
    }
    return false;
  }
}

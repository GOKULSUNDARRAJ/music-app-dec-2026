import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class UserProfileService extends ChangeNotifier {
  static final UserProfileService _instance = UserProfileService._internal();
  factory UserProfileService() => _instance;
  UserProfileService._internal();

  static const String _baseUrl = 'http://aruvi.thirai.net';

  String _userName = 'User';
  String _userMobile = '';
  String _userImage = '';
  bool _loaded = false;

  String get userName => _userName;
  String get userMobile => _userMobile;
  String get userImage => _userImage;
  bool get isLoaded => _loaded;

  Future<void> loadFromPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final savedName = (prefs.getString('userName') ?? '').trim();
    final savedMobile = (prefs.getString('userMobile') ?? '').trim();
    final savedImage = (prefs.getString('userImage') ?? '').trim();

    _userName = savedName.isNotEmpty ? savedName : 'User';
    _userMobile = savedMobile;
    _userImage = savedImage;
    _loaded = true;
    notifyListeners();
  }

  Future<void> syncFromBackend() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = (prefs.getString('access_token') ?? '').trim();
      if (token.isEmpty) return;

      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
      final res = await http
          .get(
            Uri.parse('$_baseUrl/api/user/profile'),
            headers: {'Authorization': authHeader},
          )
          .timeout(const Duration(seconds: 8));

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is Map && data['status'] == true && data['response'] is Map) {
          final resp = Map<String, dynamic>.from(data['response'] as Map);
          await _applyBackendProfile(prefs, resp);
        }
      }
    } catch (e) {
      debugPrint('UserProfileService.syncFromBackend error: $e');
    }
  }

  Future<({bool ok, String message})> updateProfile({
    required String newName,
    File? imageFile,
    bool removeImage = false,
  }) async {
    final cleanName = newName.trim();
    if (cleanName.isEmpty) {
      return (ok: false, message: 'Name cannot be empty');
    }

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = (prefs.getString('access_token') ?? '').trim();
      if (token.isEmpty) {
        return (ok: false, message: 'Please log in again');
      }

      final authHeader = token.startsWith('Bearer ') ? token : 'Bearer $token';
      http.Response res;

      if (imageFile != null) {
        final req = http.MultipartRequest(
          'PUT',
          Uri.parse('$_baseUrl/api/user/profile'),
        );
        req.headers['Authorization'] = authHeader;
        req.fields['userName'] = cleanName;
        req.files.add(await http.MultipartFile.fromPath('image', imageFile.path));
        final streamed = await req.send().timeout(const Duration(seconds: 25));
        res = await http.Response.fromStream(streamed);
      } else {
        res = await http
            .put(
              Uri.parse('$_baseUrl/api/user/profile'),
              headers: {
                'Authorization': authHeader,
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'userName': cleanName,
                if (removeImage) 'removeImage': true,
              }),
            )
            .timeout(const Duration(seconds: 12));
      }

      final decoded = jsonDecode(res.body);
      if (res.statusCode == 200 && decoded is Map && decoded['status'] == true) {
        final resp = decoded['response'] is Map
            ? Map<String, dynamic>.from(decoded['response'] as Map)
            : <String, dynamic>{'userName': cleanName};
        await _applyBackendProfile(prefs, resp);
        return (ok: true, message: 'Profile updated successfully');
      }

      final errMsg = (decoded is Map ? decoded['message'] : null)?.toString() ??
          'Failed to update profile';
      return (ok: false, message: errMsg);
    } catch (e) {
      debugPrint('UserProfileService.updateProfile error: $e');
      return (ok: false, message: 'Network error while saving profile');
    }
  }

  Future<void> _applyBackendProfile(
    SharedPreferences prefs,
    Map<String, dynamic> resp,
  ) async {
    final nextName = (resp['userName'] ?? '').toString().trim();
    final nextMobile = (resp['userMobile'] ?? '').toString().trim();
    final nextImage = (resp['userImage'] ?? '').toString().trim();

    if (nextName.isNotEmpty) {
      _userName = nextName;
      await prefs.setString('userName', nextName);
    }
    if (nextMobile.isNotEmpty) {
      _userMobile = nextMobile;
      await prefs.setString('userMobile', nextMobile);
    }
    _userImage = nextImage;
    await prefs.setString('userImage', nextImage);
    _loaded = true;
    notifyListeners();
  }

  Future<void> clearOnLogout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('userImage');
    await prefs.remove('userMobile');
    await prefs.remove('userName');
    _userName = 'User';
    _userMobile = '';
    _userImage = '';
    _loaded = false;
    notifyListeners();
  }
}

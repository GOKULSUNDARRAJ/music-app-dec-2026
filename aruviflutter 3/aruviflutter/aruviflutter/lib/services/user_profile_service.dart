import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class UserProfileService extends ChangeNotifier {
  static final UserProfileService _instance = UserProfileService._internal();
  factory UserProfileService() => _instance;
  UserProfileService._internal();

  static const String _baseUrl = 'https://aruvi.thirai.net';

  /// Strips accidentally duplicated leading dial codes (e.g. `+4444447700900123` -> `+447700900123`).
  static String normalizePhoneDisplay(String rawPhone, {String? dialCodeHint}) {
    final trimmed = rawPhone.trim();
    if (trimmed.isEmpty) return '';
    if (!trimmed.startsWith('+')) return trimmed;

    String dialDigits = (dialCodeHint ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (dialDigits.isEmpty) {
      for (final candidate in const ['971', '966', '974', '94', '91', '44', '65', '60', '61', '64', '49', '41', '27', '81', '1']) {
        if (trimmed.substring(1).startsWith(candidate)) {
          dialDigits = candidate;
          break;
        }
      }
    }
    if (dialDigits.isEmpty) return trimmed;

    String digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    bool firstPass = true;
    while (digits.startsWith(dialDigits) &&
        (digits.length > 10 || (firstPass && (digits.length - dialDigits.length) >= 7))) {
      digits = digits.substring(dialDigits.length);
      firstPass = false;
    }
    return digits.isNotEmpty ? '+$dialDigits$digits' : trimmed;
  }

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
    final savedDial = (prefs.getString('userCountryCode') ?? '').trim();
    final savedMobile = normalizePhoneDisplay(
      prefs.getString('userMobile') ?? '',
      dialCodeHint: savedDial,
    );
    final savedImage = (prefs.getString('userImage') ?? '').trim();

    _userName = savedName.isNotEmpty ? savedName : 'User';
    _userMobile = savedMobile;
    if (savedMobile.isNotEmpty && savedMobile != (prefs.getString('userMobile') ?? '')) {
      await prefs.setString('userMobile', savedMobile);
    }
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
    final dialHint = (resp['userCountryCode'] ?? prefs.getString('userCountryCode') ?? '').toString().trim();
    final nextMobile = normalizePhoneDisplay(
      (resp['userMobile'] ?? '').toString(),
      dialCodeHint: dialHint,
    );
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

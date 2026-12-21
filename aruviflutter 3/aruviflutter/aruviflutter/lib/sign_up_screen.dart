import 'dart:convert';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'choose_artists_screen.dart';
import 'main_activity.dart';
import 'privacy_policy_screen.dart';
import 'services/monetization_service.dart';
import 'terms_conditions_screen.dart';

class CountryDialOption {
  final String iso;
  final String name;
  final String dialCode;
  final String flag;

  const CountryDialOption({
    required this.iso,
    required this.name,
    required this.dialCode,
    required this.flag,
  });
}

const List<CountryDialOption> kCountryDialOptions = [
  CountryDialOption(iso: 'GB', name: 'United Kingdom', dialCode: '+44', flag: '🇬🇧'),
  CountryDialOption(iso: 'IN', name: 'India', dialCode: '+91', flag: '🇮🇳'),
  CountryDialOption(iso: 'US', name: 'United States', dialCode: '+1', flag: '🇺🇸'),
  CountryDialOption(iso: 'CA', name: 'Canada', dialCode: '+1', flag: '🇨🇦'),
  CountryDialOption(iso: 'AU', name: 'Australia', dialCode: '+61', flag: '🇦🇺'),
  CountryDialOption(iso: 'SG', name: 'Singapore', dialCode: '+65', flag: '🇸🇬'),
  CountryDialOption(iso: 'MY', name: 'Malaysia', dialCode: '+60', flag: '🇲🇾'),
  CountryDialOption(iso: 'AE', name: 'United Arab Emirates', dialCode: '+971', flag: '🇦🇪'),
  CountryDialOption(iso: 'LK', name: 'Sri Lanka', dialCode: '+94', flag: '🇱🇰'),
  CountryDialOption(iso: 'EU', name: 'Germany / Europe', dialCode: '+49', flag: '🇪🇺'),
  CountryDialOption(iso: 'FR', name: 'France', dialCode: '+33', flag: '🇫🇷'),
  CountryDialOption(iso: 'IE', name: 'Ireland', dialCode: '+353', flag: '🇮🇪'),
  CountryDialOption(iso: 'CH', name: 'Switzerland', dialCode: '+41', flag: '🇨🇭'),
  CountryDialOption(iso: 'SA', name: 'Saudi Arabia', dialCode: '+966', flag: '🇸🇦'),
  CountryDialOption(iso: 'QA', name: 'Qatar', dialCode: '+974', flag: '🇶🇦'),
  CountryDialOption(iso: 'NZ', name: 'New Zealand', dialCode: '+64', flag: '🇳🇿'),
  CountryDialOption(iso: 'ZA', name: 'South Africa', dialCode: '+27', flag: '🇿🇦'),
  CountryDialOption(iso: 'JP', name: 'Japan', dialCode: '+81', flag: '🇯🇵'),
];

class SignUpScreen extends StatefulWidget {
  final bool initialIsLogin;

  const SignUpScreen({super.key, this.initialIsLogin = true});

  @override
  State<SignUpScreen> createState() => _SignUpScreenState();
}

class _SignUpScreenState extends State<SignUpScreen> {
  static const String _baseUrl = 'http://aruvi.thirai.net';

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  late bool _isLoginMode;
  CountryDialOption _selectedCountry = kCountryDialOptions[0];
  bool _agreedToTerms = true;
  bool _isLoading = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _isLoginMode = widget.initialIsLogin;
    _detectDefaultCountry();
  }

  void _detectDefaultCountry() {
    try {
      final localeCountry = WidgetsBinding.instance.platformDispatcher.locale.countryCode?.toUpperCase() ?? '';
      final tzOffset = DateTime.now().timeZoneOffset;
      final tzName = DateTime.now().timeZoneName.toUpperCase();
      String targetIso = localeCountry;
      if (tzOffset.inMinutes == 330 || tzName.contains('IST') || localeCountry == 'IN') {
        targetIso = 'IN';
      }
      if (targetIso.isNotEmpty) {
        final match = kCountryDialOptions.where((c) => c.iso == targetIso).toList();
        if (match.isNotEmpty) {
          _selectedCountry = match.first;
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_isLoginMode) {
      await _submitPhonePasswordLogin();
    } else {
      await _submitRegisterWithOtp();
    }
  }

  String _extractLocalSubscriberDigits(String rawInput) {
    final trimmed = rawInput.trim();
    final dialDigits = _selectedCountry.dialCode.replaceAll(RegExp(r'[^0-9]'), '');
    String digits = trimmed.replaceAll(RegExp(r'[^0-9]'), '');
    bool hadPlus = trimmed.startsWith('+');
    while (dialDigits.isNotEmpty &&
        digits.startsWith(dialDigits) &&
        (digits.length > 10 || (hadPlus && (digits.length - dialDigits.length) >= 7))) {
      digits = digits.substring(dialDigits.length);
      hadPlus = false;
    }
    return digits;
  }

  /// LOGIN FLOW (Shown First): Country Code + Phone Number + Password ONLY (No OTP on Login)
  Future<void> _submitPhonePasswordLogin() async {
    final String phoneDigits = _extractLocalSubscriberDigits(_phoneController.text);
    final String password = _passwordController.text;

    if (phoneDigits.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter your Phone Number')),
      );
      return;
    }
    if (password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter your Password')),
      );
      return;
    }

    setState(() => _isLoading = true);

    try {
      final response = await http.post(
        Uri.parse('$_baseUrl/api/user/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'phoneNumber': phoneDigits,
          'userMobile': '${_selectedCountry.dialCode}$phoneDigits',
          'countryCode': _selectedCountry.dialCode,
          'countryIso': _selectedCountry.iso,
          'countryName': _selectedCountry.name,
          'userPassword': password,
        }),
      );

      final Map<String, dynamic> data = jsonDecode(response.body);
      if (!mounted) return;
      setState(() => _isLoading = false);

      if (response.statusCode == 200 && data['status'] == true) {
        await _saveSessionAndNavigate(data['response'] ?? {}, isNewSignup: false);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((data['message'] ?? 'Invalid phone number or password').toString()),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Network error: $e'), backgroundColor: Colors.redAccent),
      );
    }
  }

  /// REGISTER / SIGN UP FLOW: Name + Country Code + Phone Number + Password -> Verify OTP
  Future<void> _submitRegisterWithOtp() async {
    final String name = _nameController.text.trim();
    final String phoneDigits = _extractLocalSubscriberDigits(_phoneController.text);
    final String password = _passwordController.text;

    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter your Name')),
      );
      return;
    }
    if (phoneDigits.length < 6) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please select your Country Code and enter a valid Phone Number')),
      );
      return;
    }
    if (password.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a Password')),
      );
      return;
    }
    if (!_agreedToTerms) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please agree to Terms & Privacy Policy')),
      );
      return;
    }

    final String fullPhone = '${_selectedCountry.dialCode}$phoneDigits';
    setState(() => _isLoading = true);

    try {
      final prepRes = await http.post(
        Uri.parse('$_baseUrl/api/user/sendSignupOtp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'name': name,
          'password': password,
          'countryCode': _selectedCountry.dialCode,
          'countryIso': _selectedCountry.iso,
          'countryName': _selectedCountry.name,
          'phoneNumber': phoneDigits,
        }),
      );
      final Map<String, dynamic> prepData = jsonDecode(prepRes.body);
      if (prepRes.statusCode != 200 || prepData['status'] != true) {
        if (!mounted) return;
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((prepData['message'] ?? 'Unable to register phone number').toString()),
            backgroundColor: Colors.redAccent,
          ),
        );
        return;
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Network error: $e'), backgroundColor: Colors.redAccent),
      );
      return;
    }

    try {
      await FirebaseAuth.instance.verifyPhoneNumber(
        phoneNumber: fullPhone,
        timeout: const Duration(seconds: 60),
        verificationCompleted: (PhoneAuthCredential credential) async {
          try {
            final UserCredential userCred = await FirebaseAuth.instance.signInWithCredential(credential);
            if (!mounted) return;
            setState(() => _isLoading = false);
            await _completeBackendSignup(
              phoneDigits: phoneDigits,
              firebaseUid: userCred.user?.uid ?? 'firebase_auto_verified',
            );
          } catch (e) {
            if (!mounted) return;
            setState(() => _isLoading = false);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Firebase verification failed: $e'), backgroundColor: Colors.redAccent),
            );
          }
        },
        verificationFailed: (FirebaseAuthException e) {
          if (!mounted) return;
          setState(() => _isLoading = false);
          final String errMsg = (e.message ?? '').toLowerCase();
          if (e.code == 'operation-not-allowed' ||
              errMsg.contains('region') ||
              errMsg.contains('not allowed') ||
              e.code == 'app-not-authorized' ||
              e.code == 'quota-exceeded') {
            _showOtpVerificationDialog(
              fullPhone: fullPhone,
              phoneDigits: phoneDigits,
              initialVerificationId: '',
              initialResendToken: null,
            );
            return;
          }
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(e.message ?? 'Firebase OTP failed (${e.code})'),
              backgroundColor: Colors.redAccent,
            ),
          );
        },
        codeSent: (String verificationId, int? resendToken) {
          if (!mounted) return;
          setState(() => _isLoading = false);
          _showOtpVerificationDialog(
            fullPhone: fullPhone,
            phoneDigits: phoneDigits,
            initialVerificationId: verificationId,
            initialResendToken: resendToken,
          );
        },
        codeAutoRetrievalTimeout: (String verificationId) {},
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error sending Firebase OTP: $e'), backgroundColor: Colors.redAccent),
      );
    }
  }

  void _showOtpVerificationDialog({
    required String fullPhone,
    required String phoneDigits,
    required String initialVerificationId,
    required int? initialResendToken,
  }) {
    final TextEditingController otpController = TextEditingController();
    String currentVerificationId = initialVerificationId;
    int? currentResendToken = initialResendToken;
    bool isVerifying = false;
    bool isResending = false;
    String? dialogError;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1F222A),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: const Text(
                'Verify Phone Number',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Enter the 6-digit OTP sent to ${_selectedCountry.flag} $fullPhone:',
                      style: const TextStyle(color: Colors.white70, fontSize: 13.5, height: 1.4),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: otpController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 6,
                      ),
                      decoration: InputDecoration(
                        counterText: '',
                        hintText: '• • • • • •',
                        hintStyle: const TextStyle(color: Colors.white30, letterSpacing: 6),
                        filled: true,
                        fillColor: const Color(0xFF14161B),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Colors.white24),
                        ),
                      ),
                    ),
                    if (dialogError != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        dialogError!,
                        style: const TextStyle(color: Colors.redAccent, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(
                        onPressed: isResending
                            ? null
                            : () async {
                                setDialogState(() {
                                  isResending = true;
                                  dialogError = null;
                                });
                                try {
                                  await FirebaseAuth.instance.verifyPhoneNumber(
                                    phoneNumber: fullPhone,
                                    forceResendingToken: currentResendToken,
                                    timeout: const Duration(seconds: 60),
                                    verificationCompleted: (PhoneAuthCredential credential) async {
                                      final userCred = await FirebaseAuth.instance.signInWithCredential(credential);
                                      if (!mounted) return;
                                      Navigator.pop(dialogCtx);
                                      await _completeBackendSignup(
                                        phoneDigits: phoneDigits,
                                        firebaseUid: userCred.user?.uid ?? 'firebase_auto_verified',
                                      );
                                    },
                                    verificationFailed: (FirebaseAuthException e) {
                                      setDialogState(() {
                                        isResending = false;
                                        dialogError = e.message ?? 'Failed to resend OTP';
                                      });
                                    },
                                    codeSent: (String newVerId, int? newToken) {
                                      setDialogState(() {
                                        currentVerificationId = newVerId;
                                        currentResendToken = newToken;
                                        isResending = false;
                                      });
                                    },
                                    codeAutoRetrievalTimeout: (_) {},
                                  );
                                } catch (e) {
                                  setDialogState(() {
                                    isResending = false;
                                    dialogError = 'Error resending OTP';
                                  });
                                }
                              },
                        child: Text(
                          isResending ? 'Resending...' : 'Resend OTP',
                          style: const TextStyle(color: Colors.white70, fontSize: 12.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isVerifying ? null : () => Navigator.pop(dialogCtx),
                  child: const Text('Cancel', style: TextStyle(color: Colors.white54)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEB1C24),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  ),
                  onPressed: isVerifying
                      ? null
                      : () async {
                          final code = otpController.text.trim();
                          if (code.length < 6) {
                            setDialogState(() => dialogError = 'Please enter the 6-digit OTP code');
                            return;
                          }
                          setDialogState(() {
                            isVerifying = true;
                            dialogError = null;
                          });

                          try {
                            String firebaseUid = 'firebase_verified';
                            if (currentVerificationId.isNotEmpty) {
                              final PhoneAuthCredential credential = PhoneAuthProvider.credential(
                                verificationId: currentVerificationId,
                                smsCode: code,
                              );
                              final UserCredential userCred =
                                  await FirebaseAuth.instance.signInWithCredential(credential);
                              firebaseUid = userCred.user?.uid ?? 'firebase_verified';
                            }

                            if (!mounted) return;
                            Navigator.pop(dialogCtx);
                            await _completeBackendSignup(
                              phoneDigits: phoneDigits,
                              firebaseUid: currentVerificationId.isNotEmpty ? firebaseUid : '',
                              verificationCode: code,
                            );
                          } on FirebaseAuthException catch (e) {
                            setDialogState(() {
                              isVerifying = false;
                              dialogError = e.message ?? 'Invalid OTP code. Please try again.';
                            });
                          } catch (e) {
                            setDialogState(() {
                              isVerifying = false;
                              dialogError = 'Verification error: $e';
                            });
                          }
                        },
                  child: isVerifying
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                        )
                      : const Text(
                          'Verify & Sign Up',
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _completeBackendSignup({
    required String phoneDigits,
    required String firebaseUid,
    String verificationCode = '',
  }) async {
    setState(() => _isLoading = true);
    try {
      final res = await http.post(
        Uri.parse('$_baseUrl/api/user/verifySignupOtp'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'name': _nameController.text.trim(),
          'password': _passwordController.text,
          'firebaseVerified': firebaseUid.isNotEmpty,
          'firebaseUid': firebaseUid,
          'verificationCode': verificationCode,
          'countryCode': _selectedCountry.dialCode,
          'countryIso': _selectedCountry.iso,
          'countryName': _selectedCountry.name,
          'phoneNumber': phoneDigits,
          'deviceID': 'aruvi_mobile_device',
          'mobileType': 'A',
        }),
      );
      final Map<String, dynamic> data = jsonDecode(res.body);
      if (!mounted) return;
      setState(() => _isLoading = false);

      if (res.statusCode == 200 && data['status'] == true) {
        await _saveSessionAndNavigate(data['response'] ?? {}, isNewSignup: true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text((data['message'] ?? 'Verification failed').toString()),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Network error: $e'), backgroundColor: Colors.redAccent),
      );
    }
  }

  Future<void> _saveSessionAndNavigate(Map<String, dynamic> resp, {required bool isNewSignup}) async {
    final prefs = await SharedPreferences.getInstance();
    if (resp['access_token'] != null) {
      await prefs.setString('access_token', resp['access_token'].toString());
    }
    if (resp['refresh_token'] != null) {
      await prefs.setString('refresh_token', resp['refresh_token'].toString());
    }
    await prefs.setString('userEmail', (resp['userEmail'] ?? '').toString());
    await prefs.setString('userName', (resp['userName'] ?? _nameController.text.trim()).toString());
    if (resp['userMobile'] != null && resp['userMobile'].toString().isNotEmpty) {
      await prefs.setString('userMobile', resp['userMobile'].toString());
    }
    await prefs.setString('userImage', (resp['userImage'] ?? '').toString());
    final String savedCountryIso = (resp['userCountryId'] ?? _selectedCountry.iso).toString();
    final String savedCountryCode = (resp['userCountryCode'] ?? _selectedCountry.dialCode).toString();
    if (savedCountryIso.isNotEmpty) {
      await prefs.setString('userCountryId', savedCountryIso);
      await prefs.setString('selected_country_code', savedCountryIso);
    }
    if (savedCountryCode.isNotEmpty) {
      await prefs.setString('userCountryCode', savedCountryCode);
    }

    await MonetizationService().fetchConfig(showLoader: false);

    if (!mounted) return;
    if (isNewSignup) {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const ChooseArtistsScreen()),
      );
    } else {
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const MainActivity()),
      );
    }
  }

  void _showCountryPickerSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1F222A),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 16, 20, 10),
                child: Text(
                  'Select Country Code',
                  style: TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              const Divider(color: Colors.white12, height: 1),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: kCountryDialOptions.length,
                  itemBuilder: (context, index) {
                    final item = kCountryDialOptions[index];
                    final isSelected = item.iso == _selectedCountry.iso && item.dialCode == _selectedCountry.dialCode;
                    return ListTile(
                      leading: Text(item.flag, style: const TextStyle(fontSize: 24)),
                      title: Text(
                        item.name,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: isSelected ? FontWeight.w800 : FontWeight.w500,
                        ),
                      ),
                      trailing: Text(
                        '${item.dialCode} (${item.iso})',
                        style: TextStyle(
                          color: isSelected ? const Color(0xFFEB1C24) : Colors.white70,
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      onTap: () {
                        setState(() => _selectedCountry = item);
                        Navigator.pop(ctx);
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF181A20),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 10.0, vertical: 10.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 50),
              // Logo
              Container(
                width: 350,
                height: 150,
                padding: const EdgeInsets.all(20.0),
                child: Image.asset(
                  'assets/images/arivumusiclogo.png',
                  fit: BoxFit.contain,
                ),
              ),
              const SizedBox(height: 20),

              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10.0),
                child: Column(
                  children: [
                    // Sign Up only: Name
                    if (!_isLoginMode) ...[
                      _buildTextField('Name', _nameController),
                      const SizedBox(height: 20),
                    ],

                    // Country Code + Phone Number (Both Login and Sign Up)
                    Row(
                      children: [
                        InkWell(
                          onTap: _showCountryPickerSheet,
                          borderRadius: BorderRadius.circular(5),
                          child: Container(
                            height: 48,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(
                              color: const Color(0xFF1F222A),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_selectedCountry.flag, style: const TextStyle(fontSize: 18)),
                                const SizedBox(width: 6),
                                Text(
                                  _selectedCountry.dialCode,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(Icons.arrow_drop_down, color: Color(0xFF828993), size: 20),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _buildTextField(
                            'Phone Number',
                            _phoneController,
                            keyboardType: TextInputType.phone,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // Password (Both Login and Sign Up)
                    _buildPasswordField(),
                    const SizedBox(height: 20),

                    // Sign Up only: Terms & Conditions checkbox
                    if (!_isLoginMode) ...[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 24,
                            height: 24,
                            child: Checkbox(
                              value: _agreedToTerms,
                              onChanged: (val) {
                                setState(() {
                                  _agreedToTerms = val ?? false;
                                });
                              },
                              activeColor: const Color(0xFFEB1C24),
                              checkColor: Colors.white,
                              side: const BorderSide(color: Color(0xFF828993)),
                            ),
                          ),
                          const SizedBox(width: 5),
                          Expanded(
                            child: RichText(
                              text: TextSpan(
                                style: const TextStyle(
                                  color: Color(0xFF828993),
                                  fontSize: 13,
                                  height: 1.3,
                                  fontWeight: FontWeight.bold,
                                ),
                                children: [
                                  const TextSpan(text: 'By signing in, you are agreeing to our '),
                                  TextSpan(
                                    text: 'Terms and Conditions',
                                    style: const TextStyle(color: Color(0xFF828993), fontWeight: FontWeight.bold),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(builder: (context) => const TermsConditionsScreen()),
                                        );
                                      },
                                  ),
                                  const TextSpan(text: ' and '),
                                  TextSpan(
                                    text: 'Privacy Policy',
                                    style: const TextStyle(color: Color(0xFF828993), fontWeight: FontWeight.bold),
                                    recognizer: TapGestureRecognizer()
                                      ..onTap = () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(builder: (context) => const PrivacyPolicyScreen()),
                                        );
                                      },
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 20),
                    ],

                    // Submit Button
                    InkWell(
                      onTap: _isLoading ? null : _submit,
                      borderRadius: BorderRadius.circular(100),
                      child: Container(
                        width: double.infinity,
                        height: 45,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEB1C24),
                          borderRadius: BorderRadius.circular(100),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: _isLoading
                              ? const [
                                  SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      color: Colors.white,
                                      strokeWidth: 2.5,
                                    ),
                                  )
                                ]
                              : [
                                  Text(
                                    _isLoginMode ? 'Login' : 'Sign Up',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.white,
                                    ),
                                  ),
                                  const SizedBox(width: 5),
                                  const Icon(Icons.arrow_forward, color: Colors.white),
                                ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 20),

                    // Bottom Link ("Don't have an account? Sign Up" / "Already have an account? Login")
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isLoginMode = !_isLoginMode;
                        });
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8.0),
                        child: RichText(
                          textAlign: TextAlign.center,
                          text: TextSpan(
                            style: const TextStyle(
                              color: Color(0xFF828993),
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                            children: [
                              TextSpan(
                                text: _isLoginMode
                                    ? "Don't have an account? "
                                    : 'Already have an account? ',
                              ),
                              TextSpan(
                                text: _isLoginMode ? 'Sign Up' : 'Login',
                                style: const TextStyle(
                                  color: Color(0xFFEB1C24),
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTextField(
    String hint,
    TextEditingController controller, {
    TextInputType keyboardType = TextInputType.text,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: const TextStyle(color: Color(0xFF828993)),
        filled: true,
        fillColor: const Color(0xFF1F222A),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.all(13.0),
      ),
    );
  }

  Widget _buildPasswordField() {
    return TextField(
      controller: _passwordController,
      obscureText: _obscurePassword,
      style: const TextStyle(color: Colors.white),
      decoration: InputDecoration(
        hintText: 'Password',
        hintStyle: const TextStyle(color: Color(0xFF828993)),
        filled: true,
        fillColor: const Color(0xFF1F222A),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(5),
          borderSide: BorderSide.none,
        ),
        contentPadding: const EdgeInsets.all(13.0),
        suffixIcon: IconButton(
          icon: Icon(
            _obscurePassword ? Icons.visibility_off : Icons.visibility,
            color: const Color(0xFF828993),
          ),
          onPressed: () {
            setState(() {
              _obscurePassword = !_obscurePassword;
            });
          },
        ),
      ),
    );
  }
}

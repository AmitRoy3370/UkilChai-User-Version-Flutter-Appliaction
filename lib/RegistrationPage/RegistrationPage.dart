// RegistrationPage.dart - Register -> save contact -> login -> 2FA -> finish (with rollback on failure)
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:advocatechai/Utils/BaseURL.dart' as baseURL;
import 'Gender.dart';
import 'UserGender.dart';
import 'UserGenderService.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../main.dart';

class RegistrationPage extends StatefulWidget {
  const RegistrationPage({super.key});

  @override
  State<RegistrationPage> createState() => _RegistrationPageState();
}

class _RegistrationPageState extends State<RegistrationPage> {
  final TextEditingController nameController = TextEditingController();
  final TextEditingController fullNameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController googlePasswordController = TextEditingController();
  final TextEditingController confirmGooglePasswordController =
      TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController locationTextController = TextEditingController();

  bool _showPassword = false;
  bool _showGooglePassword = false;
  bool _showConfirmGooglePassword = false;
  Gender? _selectedGender;
  bool _isGoogleSignInLoading = false;
  bool _isSubmitting = false;

  File? pickedImage;
  Uint8List? webImageBytes;
  double lattitude = 0.0;
  double longititude = 0.0;

  final UserGenderService _userGenderService = UserGenderService();
  late GoogleSignIn _googleSignIn;

  List<Map<String, dynamic>> _locationSuggestions = [];
  bool _isSearchingLocation = false;
  bool _showLocationSuggestions = false;

  static const String _webClientId =
      '556137802637-se4ttcor4s9hnqsmacaeo4f96uvl8955.apps.googleusercontent.com';

  bool get _isMobile => MediaQuery.of(context).size.width < 600;
  bool get _isTablet =>
      MediaQuery.of(context).size.width >= 600 &&
      MediaQuery.of(context).size.width < 1024;
  bool get _isDesktop => MediaQuery.of(context).size.width >= 1024;

  double get _maxContentWidth {
    if (_isDesktop) return 600;
    if (_isTablet) return 700;
    return double.infinity;
  }

  double get _horizontalPadding {
    if (_isDesktop) return 24;
    if (_isTablet) return 20;
    return 16;
  }

  @override
  void initState() {
    super.initState();
    _initializeGoogleSignIn();
  }

  @override
  void dispose() {
    nameController.dispose();
    fullNameController.dispose();
    passwordController.dispose();
    googlePasswordController.dispose();
    confirmGooglePasswordController.dispose();
    emailController.dispose();
    phoneController.dispose();
    locationTextController.dispose();
    super.dispose();
  }

  void _initializeGoogleSignIn() {
    if (kIsWeb) {
      _googleSignIn = GoogleSignIn(
        clientId: _webClientId,
        scopes: ['email', 'profile', 'openid'],
      );
    } else {
      _googleSignIn = GoogleSignIn(scopes: ['email', 'profile', 'openid']);
    }
  }

  void _showSnack(String message, [Color color = Colors.orange]) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        margin: const EdgeInsets.all(10),
      ),
    );
  }

  void _closeLoading() {
    if (Navigator.of(context, rootNavigator: true).canPop()) {
      Navigator.of(context, rootNavigator: true).pop();
    }
  }

  void _navigateToHomePage() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
          builder: (context) => const MyHomePage(title: 'উকিল চাই')),
      (route) => false,
    );
    Future.delayed(const Duration(milliseconds: 500), () {
      homePageKey.currentState?.refreshUserData();
    });
  }

  // ============================================================
  // ROLLBACK
  // ============================================================
  Future<void> _rollbackRegistration(String userId, String token) async {
    try {
      final uri = Uri.parse(
          "${baseURL.Urls().baseURL}user/delete/$userId?tryingToDelete=$userId");
      final resp = await http.delete(
        uri,
        headers: {"Authorization": "Bearer $token"},
      );
      if (resp.statusCode == 200) {
        print("🧹 Rolled back user $userId");
      } else {
        print("Rollback status ${resp.statusCode}: ${resp.body}");
      }
    } catch (e) {
      print("Rollback failed: $e");
    }
  }

  // ============================================================
  // 2FA verify
  // ============================================================
  Future<bool> _verify2FA(String challengeId, String otp) async {
    final uri = Uri.parse("${baseURL.Urls().baseURL}auth/2fa/verify");
    try {
      final resp = await http.post(
        uri,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"challengeId": challengeId, "otp": otp}),
      );
      if (resp.statusCode == 200) return true;
      if (resp.statusCode == 429) {
        _showSnack("Too many failed attempts.", Colors.red);
        return false;
      }
      _showSnack(resp.body.isNotEmpty ? resp.body : "Invalid code", Colors.red);
      return false;
    } catch (e) {
      _showSnack("2FA network error: $e", Colors.red);
      return false;
    }
  }

  Future<String?> _showTwoFactorDialog({
    required String challengeId,
    required String channel,
    required String target,
  }) async {
    return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TwoFactorDialog(
        challengeId: challengeId,
        channel: channel,
        target: target,
      ),
    );
  }

  Future<Map<String, dynamic>?> _loginToTriggerOtp({
    required String userNameOrEmailOrPhone,
    required String password,
  }) async {
    final uri = Uri.parse("${baseURL.Urls().baseURL}auth/login");
    try {
      final resp = await http.post(
        uri,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "userName": userNameOrEmailOrPhone,
          "password": password,
        }),
      );
      if (resp.statusCode == 200 || resp.statusCode == 201) {
        return jsonDecode(resp.body) as Map<String, dynamic>;
      }
      _showSnack("Login after registration failed: ${resp.body}", Colors.red);
      return null;
    } catch (e) {
      _showSnack("Login network error: $e", Colors.red);
      return null;
    }
  }

  // ============================================================
  // Save contact info (only send non-empty fields)
  // ============================================================
  Future<void> _saveContactInfo({
    required String userId,
    required String token,
    String? email,
    String? phone,
  }) async {
    // Build body with only the fields the user provided
    final Map<String, dynamic> body = {"userId": userId};
    final String trimmedEmail = (email ?? "").trim();
    final String trimmedPhone = (phone ?? "").trim();

    if (trimmedEmail.isNotEmpty) body["email"] = trimmedEmail;
    if (trimmedPhone.isNotEmpty) body["phone"] = trimmedPhone;

    // If neither is provided, don't create a contact record
    if (body.length == 1) {
      print("⚠️ No email or phone provided; skipping contact info add.");
      return;
    }

    final url = Uri.parse(
        "${baseURL.Urls().baseURL}user/contact-info/add?userId=$userId");
    try {
      final resp = await http.post(
        url,
        headers: {
          "Authorization": "Bearer $token",
          "Content-Type": "application/json",
        },
        body: jsonEncode(body),
      );
      print("contact-info add -> ${resp.statusCode} ${resp.body}");
      if (resp.statusCode != 200 && resp.statusCode != 201) {
        _showSnack("Failed to save contact info: ${resp.body}", Colors.red);
      }
    } catch (e) {
      print("contact-info network error: $e");
      _showSnack("Failed to save contact info: $e", Colors.red);
    }
  }

  // ============================================================
  // REGISTRATION - REGULAR
  // ============================================================
  Future<void> _submitForm() async {
    if (_isSubmitting) return;

    if (fullNameController.text.isEmpty) {
      _showSnack("Please enter fullName");
      return;
    }
    if (nameController.text.isEmpty) {
      _showSnack("Please enter userName");
      return;
    }
    if (passwordController.text.isEmpty) {
      _showSnack("Please enter password");
      return;
    }
    if (_selectedGender == null) {
      _showSnack("Please select your gender");
      return;
    }
    if (locationTextController.text.isEmpty) {
      _showSnack("Please select location");
      return;
    }

    setState(() => _isSubmitting = true);

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text("Registering..."),
            ],
          ),
        ),
      ),
    );

    String? registeredUserId;
    String? registeredToken;

    try {
      // 1. Register
      final uri = Uri.parse("${baseURL.Urls().baseURL}auth/register");
      var request = http.MultipartRequest("POST", uri);
      request.fields["name"] = nameController.text.trim();
      request.fields["FullName"] = fullNameController.text.trim();
      request.fields["password"] = passwordController.text.trim();
      request.fields["profileImageId"] = "profileImageId";

      if (kIsWeb && webImageBytes != null) {
        request.files.add(http.MultipartFile.fromBytes(
          'file',
          webImageBytes!,
          filename: '${nameController.text.trim()}.png',
          contentType: http.MediaType('image', 'png'),
        ));
      } else if (!kIsWeb && pickedImage != null) {
        request.files
            .add(await http.MultipartFile.fromPath("file", pickedImage!.path));
      }

      final response = await request.send();
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode != 200 && response.statusCode != 201) {
        _showSnack("Registration failed: $responseBody", Colors.red);
        return;
      }

      final decoded = jsonDecode(responseBody);
      final String regToken = decoded["token"];
      final String userId = decoded["userId"];
      registeredUserId = userId;
      registeredToken = regToken;

      // 2. Add gender
      try {
        await _userGenderService.createUserGender(
          userId: userId,
          gender: _selectedGender!,
        );
      } catch (e) {
        print('❌ Failed to add gender: $e');
      }

      // 3. Add contact info (only non-empty fields)
      await _saveContactInfo(
        userId: userId,
        token: regToken,
        email: emailController.text,
        phone: phoneController.text,
      );

      // 4. Add location
      if (locationTextController.text.isNotEmpty) {
        final locationUrl = "${baseURL.Urls().baseURL}userLocation/add";
        await http.post(
          Uri.parse(locationUrl),
          headers: {
            "Authorization": "Bearer $regToken",
            "Content-Type": "application/json",
          },
          body: jsonEncode({
            "userId": userId,
            "locationName": locationTextController.text.trim(),
            "lattitude": lattitude,
            "longitude": longititude,
          }),
        );
      }

      _closeLoading();
      await Future.delayed(const Duration(milliseconds: 200));

      // 5. Login again → backend finds contact info and sends OTP
      final loginDecoded = await _loginToTriggerOtp(
        userNameOrEmailOrPhone: nameController.text.trim(),
        password: passwordController.text.trim(),
      );

      if (loginDecoded == null) {
        _showSnack("Could not start 2FA. Registration rolled back.", Colors.red);
        await _rollbackRegistration(userId, regToken);
        return;
      }

      final String token = loginDecoded["token"];
      final String loginUserId = loginDecoded["userId"];
      final bool mfaRequired = loginDecoded["mfaRequired"] == true;
      final String? challengeId = loginDecoded["challengeId"] as String?;
      final String? channel = loginDecoded["channel"] as String?;
      final String? target = loginDecoded["target"] as String?;

      if (mfaRequired && challengeId != null) {
        final enteredCode = await _showTwoFactorDialog(
          challengeId: challengeId,
          channel: channel ?? "EMAIL",
          target: target ?? "your registered contact",
        );
        if (enteredCode == null || enteredCode.isEmpty) {
          _showSnack("2FA cancelled. Registration rolled back.", Colors.red);
          await _rollbackRegistration(userId, regToken);
          return;
        }
        final verified = await _verify2FA(challengeId, enteredCode);
        if (!verified) {
          _showSnack("2FA failed. Registration rolled back.", Colors.red);
          await _rollbackRegistration(userId, regToken);
          return;
        }
      }

      // 6. 2FA passed → save token
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString("jwt_token", token);
      await prefs.setString("userId", loginUserId);

      _showSnack("Registration Successful", Colors.green);

      nameController.clear();
      passwordController.clear();
      emailController.clear();
      phoneController.clear();
      locationTextController.clear();
      pickedImage = null;
      webImageBytes = null;
      setState(() => _selectedGender = null);

      _navigateToHomePage();
    } catch (e) {
      _showSnack(e.toString(), Colors.red);
      if (registeredUserId != null && registeredToken != null) {
        await _rollbackRegistration(registeredUserId, registeredToken);
      }
    } finally {
      _closeLoading();
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  // ============================================================
  // GOOGLE SIGN-IN
  // ============================================================
  Future<void> _signInWithGoogle() async {
    if (googlePasswordController.text.isEmpty) {
      _showSnack("Please enter a password");
      return;
    }
    if (googlePasswordController.text.length < 6) {
      _showSnack("Password must be at least 6 characters");
      return;
    }
    if (googlePasswordController.text != confirmGooglePasswordController.text) {
      _showSnack("Passwords do not match");
      return;
    }

    setState(() => _isGoogleSignInLoading = true);

    try {
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      if (googleUser == null) return;

      final String? email = googleUser.email;
      final String? displayName = googleUser.displayName;
      final String? photoUrl = googleUser.photoUrl;
      if (email == null) throw Exception('Could not get email from Google');

      final GoogleSignInAuthentication googleAuth =
          await googleUser.authentication;
      final String? idToken = googleAuth.idToken;
      final String? accessToken = googleAuth.accessToken;

      if (accessToken != null) {
        try {
          final userInfoResponse = await http.get(
            Uri.parse('https://www.googleapis.com/oauth2/v3/userinfo'),
            headers: {'Authorization': 'Bearer $accessToken'},
          );
          if (userInfoResponse.statusCode == 200) {
            final userInfo = jsonDecode(userInfoResponse.body);
            final ok = await _registerUser(
              email: userInfo['email'] ?? email,
              displayName: userInfo['name'] ?? displayName,
              photoUrl: userInfo['picture'] ?? photoUrl,
            );
            if (ok && mounted) _navigateToHomePage();
            return;
          }
        } catch (e) {
          print('⚠️ Error getting user info: $e');
        }
      }

      if (idToken != null || accessToken != null) {
        final ok = await _registerUser(
          email: email,
          displayName: displayName,
          photoUrl: photoUrl,
        );
        if (ok && mounted) _navigateToHomePage();
      } else {
        throw Exception('No authentication token available');
      }
    } catch (e) {
      _showSnack('Google Sign-In failed: ${e.toString()}', Colors.red);
    } finally {
      if (mounted) setState(() => _isGoogleSignInLoading = false);
    }
  }

  Future<bool> _registerUser({
    required String email,
    required String? displayName,
    required String? photoUrl,
  }) async {
    Uint8List? profileImageBytes;
    if (photoUrl != null) {
      try {
        final response = await http.get(Uri.parse(photoUrl));
        if (response.statusCode == 200) {
          profileImageBytes = response.bodyBytes;
        }
      } catch (e) {
        print('Failed to download profile image: $e');
      }
    }

    final registrationUri = Uri.parse("${baseURL.Urls().baseURL}auth/register");
    final String userName = email.split('@').first;
    final String fullName = displayName ?? userName;

    var request = http.MultipartRequest("POST", registrationUri);
    request.fields["name"] = userName;
    request.fields["FullName"] = fullName;
    request.fields["password"] = googlePasswordController.text;
    request.fields["profileImageId"] = "profileImageId";

    if (profileImageBytes != null && profileImageBytes.isNotEmpty) {
      request.files.add(http.MultipartFile.fromBytes(
        'file',
        profileImageBytes,
        filename: '$userName.png',
        contentType: http.MediaType('image', 'png'),
      ));
    }

    final response = await request.send();
    final responseBody = await response.stream.bytesToString();

    if (response.statusCode != 200 && response.statusCode != 201) {
      throw Exception('Registration failed: $responseBody');
    }

    final decoded = jsonDecode(responseBody);
    final String regToken = decoded["token"];
    final String userId = decoded["userId"];

    // Save email as contact info (only email — no phone)
    await _saveContactInfo(
      userId: userId,
      token: regToken,
      email: email,
      phone: null,
    );

    final loginDecoded = await _loginToTriggerOtp(
      userNameOrEmailOrPhone: userName,
      password: googlePasswordController.text,
    );

    if (loginDecoded == null) {
      await _rollbackRegistration(userId, regToken);
      return false;
    }

    final String token = loginDecoded["token"];
    final bool mfaRequired = loginDecoded["mfaRequired"] == true;
    final String? challengeId = loginDecoded["challengeId"] as String?;
    final String? channel = loginDecoded["channel"] as String?;
    final String? target = loginDecoded["target"] as String?;

    if (mfaRequired && challengeId != null) {
      final enteredCode = await _showTwoFactorDialog(
        challengeId: challengeId,
        channel: channel ?? "EMAIL",
        target: target ?? "your registered contact",
      );
      if (enteredCode == null || enteredCode.isEmpty) {
        _showSnack("2FA cancelled. Registration rolled back.", Colors.red);
        await _rollbackRegistration(userId, regToken);
        return false;
      }
      final verified = await _verify2FA(challengeId, enteredCode);
      if (!verified) {
        _showSnack("2FA failed. Registration rolled back.", Colors.red);
        await _rollbackRegistration(userId, regToken);
        return false;
      }
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString("jwt_token", token);
    await prefs.setString("userId", userId);
    await prefs.setString("userEmail", email);
    await prefs.setString("userName", userName);
    await prefs.setString("fullName", fullName);
    return true;
  }

  // ============================================================
  // LOCATION SEARCH
  // ============================================================
  Future<void> _searchLocations(String query) async {
    if (query.trim().isEmpty) {
      setState(() {
        _locationSuggestions = [];
        _showLocationSuggestions = false;
      });
      return;
    }

    setState(() {
      _isSearchingLocation = true;
      _showLocationSuggestions = true;
    });

    try {
      final uri = Uri.parse(
        'https://photon.komoot.io/api/?q=${Uri.encodeComponent(query)}&limit=50&countrycode=BD',
      );
      final response = await http.get(
        uri,
        headers: {'User-Agent': 'AdvocateChaiApp/1.0'},
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        final features = data['features'] as List<dynamic>? ?? [];
        if (!mounted) return;

        setState(() {
          _locationSuggestions = features.map((feature) {
            final properties = feature['properties'] as Map<String, dynamic>?;
            final geometry = feature['geometry'] as Map<String, dynamic>?;
            final coordinates = geometry?['coordinates'] as List<dynamic>?;

            final name = properties?['name'] ?? '';
            final street = properties?['street'] ?? '';
            final city = properties?['city'] ?? '';
            final state = properties?['state'] ?? '';
            final country = properties?['country'] ?? '';

            final parts = <String>[];
            if (name.isNotEmpty) parts.add(name);
            if (street.isNotEmpty && street != name) parts.add(street);
            if (city.isNotEmpty && city != name) parts.add(city);
            if (state.isNotEmpty && state != city) parts.add(state);
            if (country.isNotEmpty) parts.add(country);

            final displayName = parts.join(', ');

            return {
              'displayName': displayName.isEmpty ? 'Unknown' : displayName,
              'lat': coordinates != null && coordinates.length > 1
                  ? (coordinates[1] as num).toDouble()
                  : 0.0,
              'lng': coordinates != null && coordinates.length > 0
                  ? (coordinates[0] as num).toDouble()
                  : 0.0,
            };
          }).toList();
        });
      }
    } catch (e) {
      if (kDebugMode) print('Photon search error: $e');
    } finally {
      if (mounted) setState(() => _isSearchingLocation = false);
    }
  }

  void _selectLocation(Map<String, dynamic> place) {
    setState(() {
      locationTextController.text = place['displayName'] as String;
      lattitude = place['lat'] as double;
      longititude = place['lng'] as double;
      _showLocationSuggestions = false;
      _locationSuggestions = [];
    });
    FocusScope.of(context).unfocus();
  }

  Future<void> pickImage() async {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_library, color: Colors.blue),
              title: const Text('Select from gallery'),
              onTap: () async {
                Navigator.pop(context);
                await _pickImageFromSource(ImageSource.gallery);
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Colors.blue),
              title: const Text('Take from camera'),
              onTap: () async {
                Navigator.pop(context);
                await _pickImageFromSource(ImageSource.camera);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickImageFromSource(ImageSource source) async {
    XFile? file = await ImagePicker().pickImage(source: source);
    if (file != null) {
      if (kIsWeb) {
        webImageBytes = await file.readAsBytes();
      } else {
        pickedImage = File(file.path);
      }
      if (mounted) setState(() {});
    }
  }

  // ============================================================
  // UI BUILDERS (unchanged)
  // ============================================================
  void _showGooglePasswordDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          return Dialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(20),
            ),
            insetPadding:
                EdgeInsets.symmetric(horizontal: _isMobile ? 16 : 40),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: _isDesktop ? 450 : double.infinity,
                maxHeight: MediaQuery.of(context).size.height * 0.85,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Google Sign-In',
                        style: TextStyle(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    const Text('Please set a password for your account.',
                        style: TextStyle(fontSize: 14)),
                    const SizedBox(height: 16),
                    TextField(
                      controller: googlePasswordController,
                      obscureText: !_showGooglePassword,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        prefixIcon:
                            const Icon(Icons.lock_outline, color: Colors.blue),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _showGooglePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                            color: Colors.blue,
                          ),
                          onPressed: () => setDialogState(() {
                            _showGooglePassword = !_showGooglePassword;
                          }),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: confirmGooglePasswordController,
                      obscureText: !_showConfirmGooglePassword,
                      decoration: InputDecoration(
                        labelText: 'Confirm Password',
                        prefixIcon:
                            const Icon(Icons.lock_outline, color: Colors.blue),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _showConfirmGooglePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                            color: Colors.blue,
                          ),
                          onPressed: () => setDialogState(() {
                            _showConfirmGooglePassword =
                                !_showConfirmGooglePassword;
                          }),
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: () {
                            Navigator.pop(context);
                            _signInWithGoogle();
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.blue,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Continue with Google'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildGoogleSignInButton() {
    return GestureDetector(
      onTap: _isGoogleSignInLoading ? null : _showGooglePasswordDialog,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: _isMobile ? 16 : 20,
          vertical: _isMobile ? 10 : 12,
        ),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(40),
          boxShadow: [
            BoxShadow(
              color: Colors.grey.withOpacity(0.3),
              blurRadius: 10,
              offset: const Offset(0, 4),
            ),
          ],
          border: Border.all(color: Colors.grey.shade300, width: 1),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isGoogleSignInLoading)
              const SizedBox(
                height: 22,
                width: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.blue),
              )
            else
              const Icon(Icons.g_mobiledata, size: 28, color: Colors.blue),
            const SizedBox(width: 10),
            Text(
              _isGoogleSignInLoading
                  ? 'Signing in...'
                  : 'Continue with Google',
              style: TextStyle(
                color: Colors.grey.shade800,
                fontWeight: FontWeight.w600,
                fontSize: _isMobile ? 13 : 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocationField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          decoration: BoxDecoration(
            color: Colors.grey[50],
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.grey[200]!),
          ),
          child: TextField(
            controller: locationTextController,
            style: TextStyle(fontSize: _isMobile ? 14 : 16),
            decoration: InputDecoration(
              labelText: "Location",
              labelStyle: TextStyle(
                  color: Colors.blue, fontSize: _isMobile ? 13 : 14),
              hintText: "Search your location...",
              hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
              prefixIcon: Icon(Icons.location_on_outlined,
                  color: Colors.blue, size: _isMobile ? 20 : 24),
              suffixIcon: _isSearchingLocation
                  ? const Padding(
                      padding: EdgeInsets.all(14.0),
                      child: SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.blue),
                      ),
                    )
                  : null,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
              filled: true,
              fillColor: Colors.transparent,
              contentPadding: EdgeInsets.symmetric(
                  horizontal: _isMobile ? 14 : 20,
                  vertical: _isMobile ? 14 : 16),
            ),
            onChanged: (value) {
              if (value.trim().length >= 2) {
                _searchLocations(value);
              } else if (value.trim().isEmpty) {
                setState(() {
                  _locationSuggestions = [];
                  _showLocationSuggestions = false;
                });
              }
            },
          ),
        ),
        if (_showLocationSuggestions && _locationSuggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 250),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey[300]!),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _locationSuggestions.length,
              separatorBuilder: (_, __) =>
                  Divider(height: 1, color: Colors.grey[200]),
              itemBuilder: (context, index) {
                final place = _locationSuggestions[index];
                return InkWell(
                  onTap: () => _selectLocation(place),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    child: Row(
                      children: [
                        const Icon(Icons.location_on,
                            color: Colors.blue, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            place['displayName'] as String,
                            style: TextStyle(
                                fontSize: _isMobile ? 13 : 14,
                                color: Colors.black87),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildGenderSelector() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      padding:
          EdgeInsets.symmetric(horizontal: _isMobile ? 12 : 16, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.transgender, color: Colors.blue, size: 22),
              SizedBox(width: 12),
              Text("Gender",
                  style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      color: Colors.blue)),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: Gender.values.map((gender) {
              final isSelected = _selectedGender == gender;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: GestureDetector(
                    onTap: () => setState(() => _selectedGender = gender),
                    child: Container(
                      padding: EdgeInsets.symmetric(
                          vertical: _isMobile ? 10 : 12, horizontal: 4),
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.blue : Colors.grey[100],
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSelected ? Colors.blue : Colors.grey[300]!,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            gender == Gender.MALE
                                ? Icons.male
                                : gender == Gender.FEMALE
                                    ? Icons.female
                                    : Icons.transgender,
                            color: isSelected ? Colors.white : Colors.grey[600],
                            size: _isMobile ? 18 : 20,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            gender.displayName,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color:
                                  isSelected ? Colors.white : Colors.grey[700],
                              fontWeight: isSelected
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              fontSize: _isMobile ? 11 : 13,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildFormField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    TextInputType keyboardType = TextInputType.text,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(
              color: Colors.blue, fontSize: _isMobile ? 13 : 14),
          hintText: hint,
          hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
          prefixIcon: Icon(icon, color: Colors.blue, size: _isMobile ? 20 : 24),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: EdgeInsets.symmetric(
              horizontal: _isMobile ? 14 : 20,
              vertical: _isMobile ? 14 : 16),
        ),
      ),
    );
  }

  Widget _buildPasswordField() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: TextField(
        controller: passwordController,
        obscureText: !_showPassword,
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: "Password",
          labelStyle: TextStyle(
              color: Colors.blue, fontSize: _isMobile ? 13 : 14),
          hintText: "At least 6 characters",
          hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
          prefixIcon: Icon(Icons.lock_outline,
              color: Colors.blue, size: _isMobile ? 20 : 24),
          suffixIcon: IconButton(
            icon: Icon(
              _showPassword ? Icons.visibility : Icons.visibility_off,
              color: Colors.blue,
              size: _isMobile ? 20 : 24,
            ),
            onPressed: () => setState(() => _showPassword = !_showPassword),
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: EdgeInsets.symmetric(
              horizontal: _isMobile ? 14 : 20,
              vertical: _isMobile ? 14 : 16),
        ),
      ),
    );
  }

  Widget _buildImagePicker() {
    final size = _isMobile ? 100.0 : 120.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text("Profile image",
            style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: Colors.blue)),
        const SizedBox(height: 8),
        Center(
          child: GestureDetector(
            onTap: pickImage,
            child: Container(
              height: size,
              width: size,
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey[300]!),
              ),
              child: pickedImage == null && webImageBytes == null
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.camera_alt,
                            size: _isMobile ? 32 : 40, color: Colors.grey[400]),
                        const SizedBox(height: 8),
                        Text("Add image",
                            style: TextStyle(
                                fontSize: 12, color: Colors.grey[600])),
                      ],
                    )
                  : kIsWeb
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.memory(webImageBytes!,
                              width: size, height: size, fit: BoxFit.cover),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.file(pickedImage!,
                              width: size, height: size, fit: BoxFit.cover),
                        ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Text("Registration",
            style: TextStyle(fontSize: _isMobile ? 16 : 20)),
        backgroundColor: Colors.blue,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding:
            EdgeInsets.symmetric(horizontal: _horizontalPadding, vertical: 16),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _maxContentWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: EdgeInsets.all(_isMobile ? 16 : 24),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Colors.blue, Colors.blueAccent],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: EdgeInsets.all(_isMobile ? 10 : 14),
                        decoration: const BoxDecoration(
                            color: Colors.white, shape: BoxShape.circle),
                        child: Icon(Icons.person_add_alt_1,
                            color: Colors.blue, size: _isMobile ? 22 : 28),
                      ),
                      const SizedBox(width: 14),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Registration Form',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold)),
                            Text('Fill with your data',
                                style: TextStyle(
                                    color: Colors.white70, fontSize: 12)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Center(child: _buildGoogleSignInButton()),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(child: Divider(color: Colors.grey[300])),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text('OR',
                          style: TextStyle(
                              color: Colors.grey[500],
                              fontWeight: FontWeight.w500)),
                    ),
                    Expanded(child: Divider(color: Colors.grey[300])),
                  ],
                ),
                const SizedBox(height: 20),
                _buildFormField(
                  controller: fullNameController,
                  label: "Full Name",
                  icon: Icons.person_outline,
                  hint: "Write your full name",
                ),
                const SizedBox(height: 14),
                _buildFormField(
                  controller: nameController,
                  label: "User Name",
                  icon: Icons.person_outline,
                  hint: "Write your user name (unique)",
                ),
                const SizedBox(height: 14),
                _buildFormField(
                  controller: emailController,
                  label: "Email",
                  icon: Icons.email_outlined,
                  hint: "Your mail address",
                  keyboardType: TextInputType.emailAddress,
                ),
                const SizedBox(height: 14),
                _buildFormField(
                  controller: phoneController,
                  label: "Mobile Number",
                  icon: Icons.phone_outlined,
                  hint: "01XXXXXXXXX",
                  keyboardType: TextInputType.phone,
                ),
                const SizedBox(height: 14),
                _buildPasswordField(),
                const SizedBox(height: 14),
                _buildGenderSelector(),
                const SizedBox(height: 14),
                _buildLocationField(),
                const SizedBox(height: 18),
                _buildImagePicker(),
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _isSubmitting ? null : _submitForm,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.blue,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16)),
                      elevation: 5,
                    ),
                    child: _isSubmitting
                        ? const SizedBox(
                            height: 22,
                            width: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white),
                          )
                        : const Text("Registration Complete",
                            style: TextStyle(
                                fontSize: 16, fontWeight: FontWeight.bold)),
                  ),
                ),
                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ============================================================
// 2FA Dialog
// ============================================================
class TwoFactorDialog extends StatefulWidget {
  final String challengeId;
  final String channel;
  final String target;

  const TwoFactorDialog({
    super.key,
    required this.challengeId,
    required this.channel,
    required this.target,
  });

  @override
  State<TwoFactorDialog> createState() => _TwoFactorDialogState();
}

class _TwoFactorDialogState extends State<TwoFactorDialog> {
  final TextEditingController _codeController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  void _submit() {
    final code = _codeController.text.trim();
    if (code.length != 6 || int.tryParse(code) == null) {
      setState(() => _error = "Enter the 6-digit code");
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    final via = widget.channel.toUpperCase() == "SMS" ? "SMS" : "email";
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text("Two-Factor Verification"),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "We sent a 6-digit code via $via to\n${widget.target}",
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14),
          ),
          const SizedBox(height: 8),
          Text(
            "It expires in 5 minutes. Max 5 attempts.",
            style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _codeController,
            keyboardType: TextInputType.number,
            maxLength: 6,
            autofocus: true,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, letterSpacing: 8),
            decoration: InputDecoration(
              counterText: "",
              errorText: _error,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text("Cancel"),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: const Text("Verify"),
        ),
      ],
    );
  }
}
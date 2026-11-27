import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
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
  final TextEditingController googlePasswordController =
      TextEditingController();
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
  bool _showSuccessMessage = false;

  File? pickedImage;
  Uint8List? webImageBytes;
  double lattitude = 0.0;
  double longititude = 0.0;

  final UserGenderService _userGenderService = UserGenderService();
  late GoogleSignIn _googleSignIn;

  // Photon location search state
  List<Map<String, dynamic>> _locationSuggestions = [];
  bool _isSearchingLocation = false;
  bool _showLocationSuggestions = false;

  static const String _webClientId =
      '556137802637-se4ttcor4s9hnqsmacaeo4f96uvl8955.apps.googleusercontent.com';

  // ============ RESPONSIVE HELPERS ============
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
      _googleSignIn = GoogleSignIn(
        scopes: ['email', 'profile', 'openid'],
      );
    }
  }

  // ============ PHOTON LOCATION SEARCH ============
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
        'https://photon.komoot.io/api/?q=${Uri.encodeComponent(query)}&limit=50',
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

            // Build a display label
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
      } else {
        if (mounted) {
          setState(() {
            _locationSuggestions = [];
          });
        }
      }
    } catch (e) {
      if (kDebugMode) print('Photon search error: $e');
      if (mounted) {
        setState(() {
          _locationSuggestions = [];
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isSearchingLocation = false;
        });
      }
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

  // ============ NAVIGATION HELPER ============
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

  // ============ GOOGLE SIGN-IN ============
  Future<void> _signInWithGoogle() async {
    if (googlePasswordController.text.isEmpty) {
      _showSnack("Please enter a password");
      return;
    }

    if (googlePasswordController.text.length < 6) {
      _showSnack("Password must be at least 6 characters");
      return;
    }

    if (googlePasswordController.text !=
        confirmGooglePasswordController.text) {
      _showSnack("Passwords do not match");
      return;
    }

    setState(() {
      _isGoogleSignInLoading = true;
      _showSuccessMessage = false;
    });

    try {
      final GoogleSignInAccount? googleUser = await _googleSignIn.signIn();
      if (googleUser == null) {
        setState(() {
          _isGoogleSignInLoading = false;
        });
        return;
      }

      final String? email = googleUser.email;
      final String? displayName = googleUser.displayName;
      final String? photoUrl = googleUser.photoUrl;

      if (email == null) {
        throw Exception('Could not get email from Google');
      }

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
            await _registerUser(
              email: userInfo['email'] ?? email,
              displayName: userInfo['name'] ?? displayName,
              photoUrl: userInfo['picture'] ?? photoUrl,
              accessToken: accessToken,
            );

            setState(() => _showSuccessMessage = true);

            Future.delayed(const Duration(milliseconds: 1500), () {
              if (mounted) _navigateToHomePage();
            });
            return;
          }
        } catch (e) {
          print('⚠️ Error getting user info: $e');
        }
      }

      if (idToken != null) {
        await _registerUser(
          email: email,
          displayName: displayName,
          photoUrl: photoUrl,
          accessToken: accessToken,
          idToken: idToken,
        );
        setState(() => _showSuccessMessage = true);

        Future.delayed(const Duration(milliseconds: 1500), () {
          if (mounted) _navigateToHomePage();
        });
      } else if (accessToken != null) {
        await _registerUser(
          email: email,
          displayName: displayName,
          photoUrl: photoUrl,
          accessToken: accessToken,
        );
        setState(() => _showSuccessMessage = true);

        Future.delayed(const Duration(milliseconds: 1500), () {
          if (mounted) _navigateToHomePage();
        });
      } else {
        throw Exception('No authentication token available');
      }
    } catch (e) {
      _showSnack('Google Sign-In failed: ${e.toString()}', Colors.red);
    } finally {
      if (mounted) {
        setState(() {
          _isGoogleSignInLoading = false;
        });
      }
    }
  }

  Future<void> _registerUser({
    required String email,
    required String? displayName,
    required String? photoUrl,
    String? accessToken,
    String? idToken,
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
      request.files.add(
        http.MultipartFile.fromBytes(
          'file',
          profileImageBytes,
          filename: '$userName.png',
          contentType: http.MediaType('image', 'png'),
        ),
      );
    }

    final response = await request.send();
    final responseBody = await response.stream.bytesToString();

    if (response.statusCode == 200 || response.statusCode == 201) {
      final decoded = jsonDecode(responseBody);
      final String token = decoded["token"];
      final String userId = decoded["userId"];

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString("jwt_token", token);
      await prefs.setString("userId", userId);
      await prefs.setString("userEmail", email);
      await prefs.setString("userName", userName);
      await prefs.setString("fullName", fullName);

      String contactInfoUri =
          "${baseURL.Urls().baseURL}user/contact-info/add?userId=$userId";
      final url = Uri.parse(contactInfoUri);

      if (email.isNotEmpty) {
        final responseForContactInfo = await http.post(
          url,
          headers: {
            "Authorization": "Bearer $token",
            "Content-Type": "application/json",
          },
          body: jsonEncode({
            "userId": userId,
            "email": email,
            "phone": null,
          }),
        );

        if (responseForContactInfo.statusCode == 200 ||
            responseForContactInfo.statusCode == 201) {
          print('✅ Contact info added successfully');
        }
      }

      if (locationTextController.text.isNotEmpty) {
        final String locationUrl =
            "${baseURL.Urls().baseURL}userLocation/add";
        final location = Uri.parse(locationUrl);

        await http.post(
          location,
          headers: {
            "Authorization": "Bearer $token",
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

      _showSnack('🎉 Google Sign-In Successful! Welcome to Ukil Chai!',
          Colors.green);
    } else {
      throw Exception('Registration failed: $responseBody');
    }
  }

  // ============ REGULAR REGISTRATION ============
  Future<void> _submitForm() async {
    try {
      final uri = Uri.parse("${baseURL.Urls().baseURL}auth/register");

      if (fullNameController.text.isEmpty) {
        _showSnack("Please enter fullName");
        return;
      } else if (nameController.text.isEmpty) {
        _showSnack("Please enter userName");
        return;
      } else if (passwordController.text.isEmpty) {
        _showSnack("Please enter password");
        return;
      } else if (_selectedGender == null) {
        _showSnack("Please select your gender");
        return;
      } else if (locationTextController.text.isEmpty) {
        _showSnack("Please select location");
        return;
      }

      var request = http.MultipartRequest("POST", uri);

      request.fields["name"] = nameController.text.trim();
      request.fields["FullName"] = fullNameController.text.trim();
      request.fields["password"] = passwordController.text.trim();
      request.fields["profileImageId"] = "profileImageId";

      if (kIsWeb && webImageBytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            webImageBytes!,
            filename: '${nameController.text.trim()}.png',
            contentType: http.MediaType('image', 'png'),
          ),
        );
      } else if (!kIsWeb && pickedImage != null) {
        request.files.add(
          await http.MultipartFile.fromPath("file", pickedImage!.path),
        );
      }

      final response = await request.send();
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decoded = jsonDecode(responseBody);
        final String token = decoded["token"];
        final String userId = decoded["userId"];

        final prefs = await SharedPreferences.getInstance();
        await prefs.setString("jwt_token", token);
        await prefs.setString("userId", userId);

        final sharedPreferences = await SharedPreferences.getInstance();
        final _token = sharedPreferences.getString("jwt_token");

        if (_token == null || token.isEmpty) {
          print("No token found. User not logged in.");
          return;
        }

        // ADD GENDER
        try {
          final userGender = await _userGenderService.createUserGender(
            userId: userId,
            gender: _selectedGender!,
          );
          print('✅ Gender added successfully: ${userGender.gender}');
        } catch (e) {
          print('❌ Failed to add gender: $e');
        }

        // ADD CONTACT INFO
        String contactInfoUri =
            "${baseURL.Urls().baseURL}user/contact-info/add?userId=$userId";
        final url = Uri.parse(contactInfoUri);

        if (emailController.text.isNotEmpty ||
            phoneController.text.isNotEmpty) {
          final responseForContactInfo = await http.post(
            url,
            headers: {
              "Authorization": "Bearer $_token",
              "Content-Type": "application/json",
            },
            body: jsonEncode({
              "userId": userId,
              "email": emailController.text.isNotEmpty
                  ? emailController.text.trim()
                  : null,
              "phone": phoneController.text.isNotEmpty
                  ? phoneController.text.trim()
                  : null,
            }),
          );
          if (responseForContactInfo.statusCode == 200 ||
              responseForContactInfo.statusCode == 201) {
            print('✅ Contact info added');
          }
        }

        // ADD LOCATION
        final String locationUrl = "${baseURL.Urls().baseURL}userLocation/add";
        final loaction = Uri.parse(locationUrl);

        final sharedPreferences1 = await SharedPreferences.getInstance();
        final token1 = sharedPreferences1.getString("jwt_token");

        await http.post(
          loaction,
          headers: {
            "Authorization": "Bearer $token1",
            "Content-Type": "application/json",
          },
          body: jsonEncode({
            "userId": userId,
            "locationName": locationTextController.text.trim(),
            "lattitude": lattitude,
            "longitude": longititude,
          }),
        );

        _showSnack("Registration Successful", Colors.green);

        setState(() {
          _selectedGender = null;
        });

        nameController.clear();
        passwordController.clear();
        emailController.clear();
        phoneController.clear();
        locationTextController.clear();
        pickedImage = null;
        webImageBytes = null;

        _navigateToHomePage();
      } else {
        _showSnack("Registration failed: $responseBody", Colors.red);
      }
    } catch (e) {
      _showSnack(e.toString(), Colors.red);
    }
  }

  // ============ SNACK HELPER ============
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

  // ============ GOOGLE PASSWORD DIALOG ============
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
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: Colors.blue.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Center(
                              child: Text(
                                'G',
                                style: TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.blue.shade700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'Google Sign-In',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'Please set a password for your account.',
                      style: TextStyle(fontSize: 14),
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: googlePasswordController,
                      obscureText: !_showGooglePassword,
                      decoration: InputDecoration(
                        labelText: 'Password',
                        hintText: 'At least 6 characters',
                        prefixIcon: const Icon(Icons.lock_outline,
                            color: Colors.blue),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _showGooglePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                            color: Colors.blue,
                          ),
                          onPressed: () {
                            setDialogState(() {
                              _showGooglePassword = !_showGooglePassword;
                            });
                          },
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
                        prefixIcon: const Icon(Icons.lock_outline,
                            color: Colors.blue),
                        suffixIcon: IconButton(
                          icon: Icon(
                            _showConfirmGooglePassword
                                ? Icons.visibility
                                : Icons.visibility_off,
                            color: Colors.blue,
                          ),
                          onPressed: () {
                            setDialogState(() {
                              _showConfirmGooglePassword =
                                  !_showConfirmGooglePassword;
                            });
                          },
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    if (_isMobile)
                      Column(
                        children: [
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton(
                              onPressed: () {
                                Navigator.pop(context);
                                _signInWithGoogle();
                              },
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.blue,
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                              child: const Text('Continue with Google'),
                            ),
                          ),
                          const SizedBox(height: 8),
                          SizedBox(
                            width: double.infinity,
                            child: TextButton(
                              onPressed: () => Navigator.pop(context),
                              child: const Text('Cancel'),
                            ),
                          ),
                        ],
                      )
                    else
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

  // ============ UI COMPONENTS ============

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
          border: Border.all(
            color: Colors.grey.shade300,
            width: 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_isGoogleSignInLoading)
              const SizedBox(
                height: 22,
                width: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.blue,
                ),
              )
            else
              Image.network(
                'https://www.gstatic.com/firebasejs/ui/2.0.0/images/auth/google.svg',
                height: 22,
                width: 22,
                errorBuilder: (context, error, stackTrace) {
                  return Container(
                    width: 22,
                    height: 22,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: Colors.grey.shade300),
                    ),
                    child: Center(
                      child: Text(
                        'G',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.blue.shade700,
                        ),
                      ),
                    ),
                  );
                },
              ),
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

  // ============ LOCATION SEARCH FIELD WITH AUTOCOMPLETE ============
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
                color: Colors.blue,
                fontSize: _isMobile ? 13 : 14,
              ),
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
                          strokeWidth: 2,
                          color: Colors.blue,
                        ),
                      ),
                    )
                  : locationTextController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear,
                              color: Colors.grey, size: 20),
                          onPressed: () {
                            locationTextController.clear();
                            setState(() {
                              _locationSuggestions = [];
                              _showLocationSuggestions = false;
                              lattitude = 0.0;
                              longititude = 0.0;
                            });
                          },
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
                vertical: _isMobile ? 14 : 16,
              ),
            ),
            onChanged: (value) {
              // Debounce-ish: search when user types
              if (value.trim().length >= 2) {
                _searchLocations(value);
              } else if (value.trim().isEmpty) {
                setState(() {
                  _locationSuggestions = [];
                  _showLocationSuggestions = false;
                });
              }
            },
            onTap: () {
              if (_locationSuggestions.isNotEmpty) {
                setState(() => _showLocationSuggestions = true);
              }
            },
          ),
        ),
        // Suggestions List
        if (_showLocationSuggestions && _locationSuggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 6),
            constraints: const BoxConstraints(maxHeight: 250),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey[300]!),
              boxShadow: [
                BoxShadow(
                  color: Colors.grey.withOpacity(0.2),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _locationSuggestions.length,
              separatorBuilder: (_, __) => Divider(
                height: 1,
                color: Colors.grey[200],
              ),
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
                              color: Colors.black87,
                            ),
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

  // ============ GENDER SELECTOR ============
  Widget _buildGenderSelector() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      padding: EdgeInsets.symmetric(
        horizontal: _isMobile ? 12 : 16,
        vertical: 10,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.transgender, color: Colors.blue, size: 22),
              const SizedBox(width: 12),
              const Text(
                "Gender",
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Colors.blue,
                ),
              ),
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
                    onTap: () {
                      setState(() {
                        _selectedGender = gender;
                      });
                    },
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        vertical: _isMobile ? 10 : 12,
                        horizontal: 4,
                      ),
                      decoration: BoxDecoration(
                        color: isSelected ? Colors.blue : Colors.grey[100],
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color:
                              isSelected ? Colors.blue : Colors.grey[300]!,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _getGenderIcon(gender),
                            color: isSelected
                                ? Colors.white
                                : Colors.grey[600],
                            size: _isMobile ? 18 : 20,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            gender.displayName,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: isSelected
                                  ? Colors.white
                                  : Colors.grey[700],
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

  IconData _getGenderIcon(Gender gender) {
    switch (gender) {
      case Gender.MALE:
        return Icons.male;
      case Gender.FEMALE:
        return Icons.female;
      case Gender.OTHER:
        return Icons.transgender;
    }
  }

  // ============ FORM FIELD ============
  Widget _buildFormField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    TextInputType keyboardType = TextInputType.text,
    bool readOnly = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: TextField(
        controller: controller,
        readOnly: readOnly,
        keyboardType: keyboardType,
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: TextStyle(
            color: Colors.blue,
            fontSize: _isMobile ? 13 : 14,
          ),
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
            vertical: _isMobile ? 14 : 16,
          ),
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
            color: Colors.blue,
            fontSize: _isMobile ? 13 : 14,
          ),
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
            vertical: _isMobile ? 14 : 16,
          ),
        ),
      ),
    );
  }

  Widget _buildImagePicker() {
    final size = _isMobile ? 100.0 : 120.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          "Profile image",
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w500,
            color: Colors.blue,
          ),
        ),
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
                            size: _isMobile ? 32 : 40,
                            color: Colors.grey[400]),
                        const SizedBox(height: 8),
                        Text(
                          "Add image",
                          style: TextStyle(
                              fontSize: 12, color: Colors.grey[600]),
                        ),
                      ],
                    )
                  : kIsWeb
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.memory(
                            webImageBytes!,
                            width: size,
                            height: size,
                            fit: BoxFit.cover,
                          ),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(16),
                          child: Image.file(
                            pickedImage!,
                            width: size,
                            height: size,
                            fit: BoxFit.cover,
                          ),
                        ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSubmitButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: () async {
          FocusScope.of(context).unfocus();

          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (BuildContext context) {
              return AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                ),
                content: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.blue),
                    ),
                    SizedBox(height: 16),
                    Text(
                      "Registering...",
                      style: TextStyle(fontSize: 16, color: Colors.blue),
                    ),
                    SizedBox(height: 8),
                    Text(
                      "Please wait",
                      style: TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              );
            },
          );

          await _submitForm();
        },
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.blue,
          foregroundColor: Colors.white,
          padding: EdgeInsets.symmetric(vertical: _isMobile ? 14 : 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          elevation: 5,
        ),
        child: Text(
          "Registration Complete",
          style: TextStyle(
            fontSize: _isMobile ? 15 : 16,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Text(
          "Registration",
          style: TextStyle(fontSize: _isMobile ? 16 : 20),
        ),
        backgroundColor: Colors.blue,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: EdgeInsets.symmetric(
          horizontal: _horizontalPadding,
          vertical: 16,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _maxContentWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header card
                Container(
                  padding: EdgeInsets.all(_isMobile ? 16 : 24),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Colors.blue, Colors.blueAccent],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.blue.withOpacity(0.3),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: EdgeInsets.all(_isMobile ? 10 : 14),
                        decoration: const BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.person_add_alt_1,
                          color: Colors.blue,
                          size: _isMobile ? 22 : 28,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Registration Form',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: _isMobile ? 18 : 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Fill with your data',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: _isMobile ? 12 : 14,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Google Sign-In button
                Center(child: _buildGoogleSignInButton()),
                const SizedBox(height: 20),

                // Divider with "OR"
                Row(
                  children: [
                    Expanded(child: Divider(color: Colors.grey[300])),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'OR',
                        style: TextStyle(
                          color: Colors.grey[500],
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    Expanded(child: Divider(color: Colors.grey[300])),
                  ],
                ),
                const SizedBox(height: 20),

                // Form fields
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
                _buildSubmitButton(),
                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
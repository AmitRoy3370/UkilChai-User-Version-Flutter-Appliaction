import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:advocatechai/ProfilePage/SeeMyProfile.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:advocatechai/Utils/BaseURL.dart' as baseURL;
import 'package:advocatechai/Auth/AuthService.dart';
import '../RegistrationPage/Gender.dart';
import '../RegistrationPage/UserGender.dart';
import '../RegistrationPage/UserGenderService.dart';

class UpdateProfile extends StatefulWidget {
  const UpdateProfile({super.key});

  @override
  State<UpdateProfile> createState() => _UpdateProfileState();
}

class _UpdateProfileState extends State<UpdateProfile> {
  final TextEditingController nameController = TextEditingController();
  final TextEditingController fullNameController = TextEditingController();
  final TextEditingController oldNameController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController oldPasswordController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController locationTextController = TextEditingController();

  bool _showPassword = false, _showOldPassword = false;
  Gender? _selectedGender;
  String? _existingGenderId;

  File? pickedImage;
  Uint8List? webImageBytes;
  double latitude = 0.0;
  double longitude = 0.0;

  bool loading = true;
  bool isUpdating = false;

  // Snapshot of the currently-persisted contact info — used both to
  // decide whether 2FA is needed AND to roll back if verification fails.
  String _originalEmail = "";
  String _originalPhone = "";
  String? _originalContactInfoId;

  final UserGenderService _userGenderService = UserGenderService();

  final FocusNode _oldNameFocus = FocusNode();
  final FocusNode _nameFocus = FocusNode();
  final FocusNode _oldPasswordFocus = FocusNode();
  final FocusNode _newPasswordFocus = FocusNode();
  final FocusNode _emailFocus = FocusNode();
  final FocusNode _phoneFocus = FocusNode();

  // Photon location search state
  List<Map<String, dynamic>> _locationSuggestions = [];
  bool _isSearchingLocation = false;
  bool _showLocationSuggestions = false;

  @override
  void initState() {
    super.initState();
    loadPreviousData();
  }

  @override
  void dispose() {
    nameController.dispose();
    fullNameController.dispose();
    oldNameController.dispose();
    passwordController.dispose();
    emailController.dispose();
    phoneController.dispose();
    locationTextController.dispose();
    _oldNameFocus.dispose();
    _nameFocus.dispose();
    _oldPasswordFocus.dispose();
    _newPasswordFocus.dispose();
    _emailFocus.dispose();
    _phoneFocus.dispose();
    super.dispose();
  }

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

  Future<File?> convertBytesToFile(
    Uint8List bytes, {
    required String extension,
  }) async {
    if (kIsWeb) {
      return null;
    } else {
      final tempDir = await getTemporaryDirectory();
      final tempPath = '${tempDir.path}/profile.$extension';
      final file = File(tempPath);
      await file.writeAsBytes(bytes);
      return file;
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
      latitude = place['lat'] as double;
      longitude = place['lng'] as double;
      _showLocationSuggestions = false;
      _locationSuggestions = [];
    });
    FocusScope.of(context).unfocus();
  }

  // ============ LOAD PREVIOUS DATA ============
  Future<void> loadPreviousData() async {
    final token = await AuthService.getToken();

    if (token == null || token.isEmpty) {
      print("No token found...");
      return;
    }

    SharedPreferences prefs = await SharedPreferences.getInstance();
    String? userId = prefs.getString("userId");

    final response = await http.get(
      Uri.parse("${baseURL.Urls().baseURL}user/search?userId=$userId"),
      headers: {
        "Content-Type": "application/json",
        "Authorization": "Bearer $token",
      },
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);

      setState(() {
        oldNameController.text = data["name"] ?? "";
        fullNameController.text = data["fullName"] ?? "";
        if (data['gender'] != null) {
          final genderStr = data['gender'].toString().toUpperCase();
          try {
            _selectedGender = GenderExtension.fromString(genderStr);
          } catch (e) {
            _selectedGender = null;
          }
        }
        _existingGenderId = data['userGenderId']?.toString();
      });

      final profileImageId = data["profileImageId"];
      if (profileImageId != null) {
        await _loadProfileImage(profileImageId, token);
      }

      await _loadLocationData(userId!, token);
      await _loadContactInfo(userId!, token);
      await _loadGenderData(userId!, token);
    }
  }

  Future<void> _loadGenderData(String userId, String token) async {
    try {
      final userGender = await _userGenderService.findByUserId(userId);
      if (mounted) {
        setState(() {
          _selectedGender = userGender.gender;
          _existingGenderId = userGender.id;
        });
        print('✅ Loaded gender: ${userGender.gender}');
      }
    } catch (e) {
      print('❌ No gender found or error loading: $e');
    }
  }

  Future<void> _loadProfileImage(String profileImageId, String token) async {
    final profileImageURL =
        "${baseURL.Urls().baseURL}user/download/$profileImageId";
    final profileImageResponse = await http.get(
      Uri.parse(profileImageURL),
      headers: {
        "Accept": "image/*,application/octet-stream",
        "Authorization": "Bearer $token",
      },
    );

    if (profileImageResponse.statusCode == 200 &&
        profileImageResponse.bodyBytes.isNotEmpty) {
      final bytes = profileImageResponse.bodyBytes;
      bool isJpeg = bytes.length > 4 && bytes[0] == 0xFF && bytes[1] == 0xD8;
      bool isPng = bytes.length > 4 &&
          bytes[0] == 0x89 &&
          bytes[1] == 0x50 &&
          bytes[2] == 0x4E &&
          bytes[3] == 0x47;
      bool isLikelyImage = isJpeg || isPng;

      if (isLikelyImage && mounted) {
        try {
          setState(() {
            webImageBytes = bytes;
            if (!kIsWeb) {
              _createTempFileFromBytes(bytes, isJpeg ? 'jpg' : 'png');
            }
            loading = false;
          });
        } catch (e) {
          print(e.toString());
          setState(() => loading = false);
        }
      } else {
        setState(() => loading = false);
      }
    } else {
      setState(() => loading = false);
    }
  }

  Future<void> _createTempFileFromBytes(
      Uint8List bytes, String extension) async {
    try {
      final tempDir = await getTemporaryDirectory();
      final tempPath = '${tempDir.path}/profile_image.$extension';
      final file = File(tempPath);
      await file.writeAsBytes(bytes);
      setState(() {
        pickedImage = file;
      });
    } catch (e) {
      print("Error creating temp file: $e");
    }
  }

  Future<void> _loadLocationData(String userId, String token) async {
    final locationURL =
        "${baseURL.Urls().baseURL}userLocation/findByUserId/$userId";
    final locationResponse = await http.get(
      Uri.parse(locationURL),
      headers: {
        "Content-Type": "application/json",
        "Authorization": "Bearer $token",
      },
    );

    if (locationResponse.statusCode == 200) {
      final locationResponseData = jsonDecode(locationResponse.body);
      setState(() {
        locationTextController.text = locationResponseData["locationName"] ?? "";
        latitude = locationResponseData["lattitude"] ?? 0.0;
        longitude = locationResponseData["longitude"] ?? 0.0;
      });
    }
  }

  Future<void> _loadContactInfo(String userId, String token) async {
    final userContactInfoURL =
        "${baseURL.Urls().baseURL}user/contact-info/user?userId=$userId";
    final userContactInfoResponse = await http.get(
      Uri.parse(userContactInfoURL),
      headers: {
        "Content-Type": "application/json",
        "Authorization": "Bearer $token",
      },
    );

    if (userContactInfoResponse.statusCode == 200) {
      final userContactInfoResponseData =
          jsonDecode(userContactInfoResponse.body);
      setState(() {
        emailController.text = userContactInfoResponseData["email"] ?? "";
        phoneController.text = userContactInfoResponseData["phone"] ?? "";
      });
      _originalEmail = (userContactInfoResponseData["email"] ?? "").toString();
      _originalPhone = (userContactInfoResponseData["phone"] ?? "").toString();
      _originalContactInfoId = userContactInfoResponseData["id"]?.toString();
    } else {
      // No existing contact info yet → originals stay empty, id null.
      _originalEmail = "";
      _originalPhone = "";
      _originalContactInfoId = null;
    }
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
                XFile? file =
                    await ImagePicker().pickImage(source: ImageSource.gallery);
                if (file != null) {
                  if (kIsWeb) {
                    webImageBytes = await file.readAsBytes();
                  } else {
                    pickedImage = File(file.path);
                  }
                  setState(() {});
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt, color: Colors.blue),
              title: const Text('Take from camera'),
              onTap: () async {
                Navigator.pop(context);
                XFile? file =
                    await ImagePicker().pickImage(source: ImageSource.camera);
                if (file != null) {
                  if (kIsWeb) {
                    webImageBytes = await file.readAsBytes();
                  } else {
                    pickedImage = File(file.path);
                  }
                  setState(() {});
                }
              },
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================
  // STEP 1 — LOGIN 2FA (OTP #1)
  // ============================================================
  Future<Map<String, dynamic>> _loginWith2FA(
      String userName, String password) async {
    final logInUri = Uri.parse("${baseURL.Urls().baseURL}auth/login");
    http.Response logInResponse;
    try {
      logInResponse = await http.post(
        logInUri,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "userName": userName.trim(),
          "password": password.trim(),
        }),
      );
    } catch (e) {
      _showSnackBar("Network error during login: $e", Colors.red);
      return {"verified": false};
    }

    debugPrint("login -> ${logInResponse.statusCode} ${logInResponse.body}");

    if (logInResponse.statusCode != 200) {
      _showSnackBar("Invalid credential", Colors.red);
      return {"verified": false};
    }

    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(logInResponse.body) as Map<String, dynamic>;
    } catch (_) {
      _showSnackBar("Malformed server response", Colors.red);
      return {"verified": false};
    }

    final String? token = decoded["token"] as String?;
    final String? userId = decoded["userId"] as String?;

    if (token == null || userId == null) {
      _showSnackBar(
          "Server did not return a session. Cannot continue.", Colors.red);
      return {"verified": false};
    }

    final bool mfaRequired = decoded["mfaRequired"] == true;
    final String? challengeId = decoded["challengeId"] as String?;
    final String? channel = decoded["channel"] as String?;
    final String? target = decoded["target"] as String?;

    if (!mfaRequired) {
      return {"verified": true, "token": token, "userId": userId};
    }

    if (challengeId == null || challengeId.isEmpty) {
      _showSnackBar(
          "Server said 2FA is required but returned no challenge.", Colors.red);
      return {"verified": false};
    }

    if (!mounted) return {"verified": false};

    setState(() => isUpdating = false);

    final String? enteredCode = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => LoginTwoFactorDialog(
        challengeId: challengeId,
        channel: channel ?? "EMAIL",
        target: target ?? "your registered contact",
      ),
    );

    debugPrint("login 2FA dialog returned: $enteredCode");

    setState(() => isUpdating = true);

    if (enteredCode == null || enteredCode.isEmpty) {
      _showSnackBar("Login 2FA cancelled. You are not logged in.", Colors.orange);
      return {"verified": false};
    }

    final bool ok = await _verify2FACode(challengeId, enteredCode);
    if (!ok) return {"verified": false};

    return {"verified": true, "token": token, "userId": userId};
  }

  // ============================================================
  // Verify a challenge via /auth/2fa/verify
  // ============================================================
  Future<bool> _verify2FACode(String challengeId, String otp) async {
    final uri = Uri.parse("${baseURL.Urls().baseURL}auth/2fa/verify");
    try {
      final resp = await http.post(
        uri,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({"challengeId": challengeId, "otp": otp}),
      );

      debugPrint("2FA verify -> ${resp.statusCode} ${resp.body}");

      if (resp.statusCode == 200) return true;

      if (resp.statusCode == 429) {
        _showSnackBar(
            "Too many failed attempts. Please try again later.", Colors.red);
        return false;
      }

      _showSnackBar(
        resp.body.isNotEmpty ? resp.body : "Invalid verification code",
        Colors.red,
      );
      return false;
    } catch (e) {
      _showSnackBar("Network error during verification: $e", Colors.red);
      return false;
    }
  }

  // ============================================================
  // STEP 2 — after the server writes contact info, it sends OTP#2
  // and (per the updated backend) should return challengeId in the
  // response body. This shows the dialog and verifies it.
  //
  // Returns: true  → verified, keep the new contact info
  //          false → failed/cancelled → caller must rollback
  // ============================================================
  Future<bool> _verifyContactInfoOtp(Map<String, dynamic> responseBody) async {
    final String? challengeId = responseBody["challengeId"]?.toString();
    final String channel = (responseBody["channel"] ?? "EMAIL").toString();
    final String target = (responseBody["target"] ??
            responseBody["email"] ??
            responseBody["phone"] ??
            "your new contact")
        .toString();

    if (challengeId == null || challengeId.isEmpty) {
      // Backend did not return a challenge — cannot verify.
      _showSnackBar(
        "Server did not return a challenge for the new email. "
        "Cannot verify — contact info was rolled back.",
        Colors.red,
      );
      return false;
    }

    if (!mounted) return false;

    setState(() => isUpdating = false);

    final String? enteredCode = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      useRootNavigator: true,
      builder: (_) => channel.toUpperCase() == "SMS"
          ? LoginTwoFactorDialog(
              challengeId: challengeId,
              channel: "SMS",
              target: target,
            )
          : Email2FADialog(
              challengeId: challengeId,
              target: target,
            ),
    );

    debugPrint("contact-info 2FA dialog returned: $enteredCode");

    setState(() => isUpdating = true);

    if (enteredCode == null || enteredCode.isEmpty) {
      return false;
    }

    return await _verify2FACode(challengeId, enteredCode);
  }

  // ============================================================
  // ROLLBACK — undo the contact-info change on verification failure
  // ============================================================
  Future<void> _rollbackContactInfo(String userId, String token) async {
    try {
      // Case A: no previous contact info existed → the row we just added
      // must be deleted.
      if (_originalContactInfoId == null ||
          (_originalEmail.isEmpty && _originalPhone.isEmpty)) {
        // Find the freshly-added row so we can delete it by id.
        final lookup = await http.get(
          Uri.parse(
              "${baseURL.Urls().baseURL}user/contact-info/user?userId=$userId"),
          headers: {
            "Content-Type": "application/json",
            "Authorization": "Bearer $token",
          },
        );
        if (lookup.statusCode == 200) {
          final info = jsonDecode(lookup.body);
          final newId = info["id"]?.toString();
          if (newId != null && newId.isNotEmpty) {
            await http.delete(
              Uri.parse(
                  "${baseURL.Urls().baseURL}user/contact-info/delete?userId=$userId&contactInfoId=$newId"),
              headers: {
                "Content-Type": "application/json",
                "Authorization": "Bearer $token",
              },
            );
          }
        }
        _showSnackBar("New contact info removed (verification failed).",
            Colors.orange);
        return;
      }

      // Case B: an old contact info existed → restore its original values.
      final updateUri = Uri.parse(
          "${baseURL.Urls().baseURL}user/contact-info/update?userId=$userId&contactInfoId=$_originalContactInfoId");
      final restore = await http.put(
        updateUri,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
        body: jsonEncode({
          "userId": userId,
          "email": _originalEmail.isNotEmpty ? _originalEmail : null,
          "phone": _originalPhone.isNotEmpty ? _originalPhone : null,
        }),
      );

      debugPrint("rollback -> ${restore.statusCode} ${restore.body}");
      _showSnackBar("Old contact info restored (verification failed).",
          Colors.orange);
    } catch (e) {
      _showSnackBar("Rollback failed: $e", Colors.red);
    }
  }

  // ============================================================
  // Contact-info write helpers — return the parsed JSON body so we
  // can read challengeId from it.
  // ============================================================
  Future<Map<String, dynamic>?> _updateContactInfo(
      String userId, String token) async {
    final contactInfoUri = Uri.parse(
        "${baseURL.Urls().baseURL}user/contact-info/user?userId=$userId");
    final response = await http.get(
      contactInfoUri,
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
    );

    if (response.statusCode != 200) return null;

    final data = jsonDecode(response.body);
    String contactInfoId = data["id"];
    final updateUri = Uri.parse(
        "${baseURL.Urls().baseURL}user/contact-info/update?userId=$userId&contactInfoId=$contactInfoId");
    final putResp = await http.put(
      updateUri,
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "userId": userId,
        "email":
            emailController.text.isNotEmpty ? emailController.text.trim() : null,
        "phone":
            phoneController.text.isNotEmpty ? phoneController.text.trim() : null,
      }),
    );

    debugPrint("contact-info update -> ${putResp.statusCode} ${putResp.body}");

    if (putResp.statusCode != 200 && putResp.statusCode != 201) return null;

    try {
      return jsonDecode(putResp.body) as Map<String, dynamic>;
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<Map<String, dynamic>?> _addContactInfo(
      String userId, String token) async {
    final url = Uri.parse(
        "${baseURL.Urls().baseURL}user/contact-info/add?userId=$userId");

    final postResp = await http.post(
      url,
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
      body: jsonEncode({
        "userId": userId,
        "email":
            emailController.text.isNotEmpty ? emailController.text.trim() : null,
        "phone":
            phoneController.text.isNotEmpty ? phoneController.text.trim() : null,
      }),
    );

    debugPrint("contact-info add -> ${postResp.statusCode} ${postResp.body}");

    if (postResp.statusCode != 200 && postResp.statusCode != 201) return null;

    try {
      return jsonDecode(postResp.body) as Map<String, dynamic>;
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  Future<void> _submitForm() async {
    if (!_validateForm()) return;

    setState(() => isUpdating = true);

    try {
      // -------- STEP 1: login + login 2FA (OTP #1) --------
      final loginResult = await _loginWith2FA(
        oldNameController.text,
        oldPasswordController.text,
      );

      if (loginResult["verified"] != true) {
        return;
      }

      final String token = loginResult["token"] as String;
      final String userId = loginResult["userId"] as String;

      // -------- STEP 2: user/update (name, fullName, password, image) ----
      await _updateGender(userId, token);

      final uri = Uri.parse("${baseURL.Urls().baseURL}user/update/$userId");
      var request = http.MultipartRequest("PUT", uri);
      request.headers['Authorization'] = 'Bearer $token';

      final newUserName = nameController.text.trim().isEmpty
          ? oldNameController.text.trim()
          : nameController.text.trim();

      final newPassword = passwordController.text.trim().isEmpty
          ? oldPasswordController.text.trim()
          : passwordController.text.trim();

      request.fields["name"] = newUserName;
      request.fields["FullName"] = fullNameController.text.trim();
      request.fields["password"] = newPassword;

      final imageFindingUri =
          Uri.parse("${baseURL.Urls().baseURL}user/search?userId=$userId");
      final imageFindingResponse = await http.get(
        imageFindingUri,
        headers: {
          "Content-Type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      if (imageFindingResponse.statusCode == 200) {
        final imageFindingResponseData = jsonDecode(imageFindingResponse.body);
        String? profileImageId = imageFindingResponseData["profileImageId"];
        if (profileImageId != null && profileImageId.isNotEmpty) {
          request.fields["profileImageId"] = profileImageId;
        }
      }

      if (kIsWeb && webImageBytes != null) {
        request.files.add(
          http.MultipartFile.fromBytes(
            'file',
            webImageBytes!,
            filename: '${newUserName}.png',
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

      if (response.statusCode != 200 && response.statusCode != 201) {
        _showSnackBar(
            (response.statusCode.toString() + ": " + responseBody), Colors.red);
        return;
      }

      // -------- STEP 3: contact-info write (server sends OTP #2) --------
      // Note: the user contact-info change may or may not be necessary
      // depending on whether email/phone were edited. We write it, then
      // verify the OTP that the server just sent.
      Map<String, dynamic>? contactResponse;
      bool contactChanged = false;

      final desiredEmail = emailController.text.trim();
      final desiredPhone = phoneController.text.trim();
      final emailChanged =
          desiredEmail.toLowerCase() != _originalEmail.toLowerCase();
      final phoneChanged = desiredPhone != _originalPhone;

      if (desiredEmail.isNotEmpty || desiredPhone.isNotEmpty) {
        if (_originalContactInfoId != null &&
            (_originalEmail.isNotEmpty || _originalPhone.isNotEmpty)) {
          contactResponse = await _updateContactInfo(userId, token);
          contactChanged = true;
        } else {
          contactResponse = await _addContactInfo(userId, token);
          contactChanged = true;
        }
      }

      // -------- STEP 4: if contact-info changed, verify the OTP --------
      if (contactChanged) {
        if (contactResponse == null) {
          _showSnackBar(
              "Failed to save contact info. Please try again.", Colors.red);
          return;
        }

        // Only need 2FA when the email or phone actually changed.
        if (emailChanged || phoneChanged) {
          final bool verified =
              await _verifyContactInfoOtp(contactResponse);
          if (!verified) {
            // ROLLBACK the contact-info change.
            await _rollbackContactInfo(userId, token);
            return;
          }
        }
      } else if (emailController.text.isEmpty &&
          phoneController.text.isEmpty) {
        // User cleared both — remove any existing contact info.
        if (_originalContactInfoId != null) {
          await http.delete(
            Uri.parse(
                "${baseURL.Urls().baseURL}user/contact-info/delete?userId=$userId&contactInfoId=$_originalContactInfoId"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": "Bearer $token",
            },
          );
        }
      }

      // -------- STEP 5: location + finish --------
      await _updateLocationInfo(userId, token);

      _originalEmail = emailController.text.trim();
      _originalPhone = phoneController.text.trim();

      _showSnackBar("Profile updated successfully 🎉", Colors.green);

      Future.delayed(const Duration(seconds: 2), () {
        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const SeeMyProfile()),
          );
        }
      });
    } catch (e) {
      _showSnackBar("Have an error: $e", Colors.red);
    } finally {
      if (mounted) setState(() => isUpdating = false);
    }
  }

  Future<void> _updateGender(String userId, String token) async {
    if (_selectedGender == null) return;

    try {
      var existingGender = null;

      try {
        existingGender = await _userGenderService.findByUserId(userId);
      } catch (e) {}

      if (existingGender != null) {
        final updatedGender = UserGender(
          id: existingGender.id,
          userId: userId,
          gender: _selectedGender!,
        );
        await _userGenderService.updateUserGender(
          id: existingGender.id!,
          userId: userId,
          userGender: updatedGender,
        );
        print('✅ Gender updated successfully: ${_selectedGender}');
      } else {
        await _userGenderService.createUserGender(
          userId: userId,
          gender: _selectedGender!,
        );
        print('✅ Gender created successfully: ${_selectedGender}');
      }
    } catch (e) {
      print('❌ Failed to update gender: $e');
      _showSnackBar('Failed to update gender: $e', Colors.orange);
    }
  }

  bool _validateForm() {
    if (oldPasswordController.text.isEmpty) {
      _showSnackBar("Write old password first to verify you", Colors.orange);
      return false;
    }
    if (_selectedGender == null) {
      _showSnackBar("Please select your gender", Colors.orange);
      return false;
    }
    if (emailController.text.isEmpty) {
      _showSnackBar("write email", Colors.orange);
    }
    if (phoneController.text.isEmpty) {
      _showSnackBar("write phone number", Colors.orange);
    }
    if (locationTextController.text.isEmpty) {
      _showSnackBar("select location....", Colors.orange);
      return false;
    }
    return true;
  }

  Future<void> _updateLocationInfo(String userId, String token) async {
    final locationUri = Uri.parse(
        "${baseURL.Urls().baseURL}userLocation/findByUserId/$userId");
    final response = await http.get(
      locationUri,
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      String locationInfoId = data["id"];
      final updateUri = Uri.parse(
          "${baseURL.Urls().baseURL}userLocation/update/$locationInfoId?userId=$userId");
      await http.put(
        updateUri,
        headers: {
          "Authorization": "Bearer $token",
          "Content-Type": "application/json",
        },
        body: jsonEncode({
          "userId": userId,
          "locationName": locationTextController.text.trim(),
          "lattitude": latitude,
          "longitude": longitude,
        }),
      );
    } else {
      final updateUri =
          Uri.parse("${baseURL.Urls().baseURL}userLocation/add");
      await http.post(
        updateUri,
        headers: {
          "Authorization": "Bearer $token",
          "Content-Type": "application/json",
        },
        body: jsonEncode({
          "userId": userId,
          "locationName": locationTextController.text.trim(),
          "lattitude": latitude,
          "longitude": longitude,
        }),
      );
    }
  }

  void _showSnackBar(String message, Color color) {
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

  // ============ GENDER SELECTOR WIDGET ============
  Widget _buildGenderSelector() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
                          color: isSelected ? Colors.blue : Colors.grey[300]!,
                          width: 2,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _getGenderIcon(gender),
                            color:
                                isSelected ? Colors.white : Colors.grey[600],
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
                              fontSize: _isMobile ? 12 : 14,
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
                              latitude = 0.0;
                              longitude = 0.0;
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
                horizontal: _isMobile ? 16 : 20,
                vertical: _isMobile ? 14 : 16,
              ),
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
            onTap: () {
              if (_locationSuggestions.isNotEmpty) {
                setState(() => _showLocationSuggestions = true);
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

  // ==================== UI COMPONENTS ====================

  Widget _buildProfileImage() {
    return Center(
      child: GestureDetector(
        onTap: pickImage,
        child: Container(
          width: _isMobile ? 90 : 110,
          height: _isMobile ? 90 : 110,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient:
                const LinearGradient(colors: [Colors.blue, Colors.blueAccent]),
            boxShadow: [
              BoxShadow(
                  color: Colors.blue.withOpacity(0.3),
                  blurRadius: 15,
                  offset: const Offset(0, 5)),
            ],
          ),
          child: ClipOval(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (pickedImage != null && !kIsWeb)
                  Image.file(pickedImage!, fit: BoxFit.cover)
                else if (webImageBytes != null && kIsWeb)
                  Image.memory(webImageBytes!, fit: BoxFit.cover)
                else
                  Container(
                    color: Colors.white,
                    child: Icon(Icons.person_add_alt_1,
                        size: _isMobile ? 40 : 50, color: Colors.blue),
                  ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  left: 0,
                  child: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: const BoxDecoration(
                      gradient: LinearGradient(
                          colors: [Colors.blue, Colors.blueAccent]),
                      borderRadius: BorderRadius.only(
                        bottomLeft: Radius.circular(55),
                        bottomRight: Radius.circular(55),
                      ),
                    ),
                    child: const Icon(Icons.camera_alt,
                        color: Colors.white, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hint,
    TextInputType keyboardType = TextInputType.text,
    bool readOnly = false,
    VoidCallback? onTap,
    FocusNode? focusNode,
    FocusNode? nextFocus,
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
        focusNode: focusNode,
        onTap: onTap,
        textInputAction:
            nextFocus != null ? TextInputAction.next : TextInputAction.done,
        onEditingComplete: () {
          if (nextFocus != null) {
            FocusScope.of(context).requestFocus(nextFocus);
          } else {
            FocusScope.of(context).unfocus();
          }
        },
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: label,
          labelStyle:
              TextStyle(color: Colors.blue, fontSize: _isMobile ? 13 : 14),
          hintText: hint,
          hintStyle: TextStyle(color: Colors.grey[400], fontSize: 13),
          prefixIcon:
              Icon(icon, color: Colors.blue, size: _isMobile ? 20 : 24),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: EdgeInsets.symmetric(
            horizontal: _isMobile ? 16 : 20,
            vertical: _isMobile ? 14 : 16,
          ),
        ),
      ),
    );
  }

  Widget _buildPasswordField({
    required TextEditingController controller,
    required String label,
    required bool isVisible,
    required VoidCallback onToggle,
    FocusNode? focusNode,
    FocusNode? nextFocus,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[50],
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.grey[200]!),
      ),
      child: TextField(
        controller: controller,
        obscureText: !isVisible,
        focusNode: focusNode,
        textInputAction:
            nextFocus != null ? TextInputAction.next : TextInputAction.done,
        onEditingComplete: () {
          if (nextFocus != null) {
            FocusScope.of(context).requestFocus(nextFocus);
          } else {
            FocusScope.of(context).unfocus();
          }
        },
        style: TextStyle(fontSize: _isMobile ? 14 : 16),
        decoration: InputDecoration(
          labelText: label,
          labelStyle:
              TextStyle(color: Colors.blue, fontSize: _isMobile ? 13 : 14),
          prefixIcon: Icon(Icons.lock_outline,
              color: Colors.blue, size: _isMobile ? 20 : 24),
          suffixIcon: IconButton(
            icon: Icon(isVisible ? Icons.visibility : Icons.visibility_off,
                color: Colors.blue, size: _isMobile ? 20 : 24),
            onPressed: onToggle,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: Colors.transparent,
          contentPadding: EdgeInsets.symmetric(
            horizontal: _isMobile ? 16 : 20,
            vertical: _isMobile ? 14 : 16,
          ),
        ),
      ),
    );
  }

  Widget _buildSubmitButton() {
    return SizedBox(
      width: double.infinity,
      child: ElevatedButton(
        onPressed: isUpdating
            ? null
            : () async {
                FocusScope.of(context).unfocus();
                await _submitForm();
              },
        style: ElevatedButton.styleFrom(
          backgroundColor: Colors.blue,
          foregroundColor: Colors.white,
          padding: EdgeInsets.symmetric(vertical: _isMobile ? 14 : 16),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          elevation: 5,
        ),
        child: isUpdating
            ? const SizedBox(
                height: 24,
                width: 24,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white))
            : Text(
                'Update',
                style: TextStyle(
                    fontSize: _isMobile ? 15 : 16,
                    fontWeight: FontWeight.bold),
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
          "Update profile",
          style: TextStyle(fontSize: _isMobile ? 18 : 20),
        ),
        backgroundColor: Colors.blue,
        elevation: 0,
        centerTitle: true,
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
                          Icons.edit,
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
                              'Update profile',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: _isMobile ? 18 : 22,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Update your data',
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
                _buildProfileImage(),
                const SizedBox(height: 24),
                _buildTextField(
                  controller: oldNameController,
                  label: "Old user name",
                  icon: Icons.person_outline,
                  readOnly: true,
                  focusNode: _oldNameFocus,
                ),
                const SizedBox(height: 16),
                _buildTextField(
                  controller: nameController,
                  label: "New User Name (Optional)",
                  icon: Icons.person,
                  hint: "Leave empty to keep old username",
                  focusNode: _nameFocus,
                  nextFocus: _oldPasswordFocus,
                ),
                const SizedBox(height: 16),
                _buildTextField(
                  controller: fullNameController,
                  label: "New Full Name",
                  icon: Icons.person,
                  hint: "Write your full name",
                  focusNode: _nameFocus,
                  nextFocus: _oldPasswordFocus,
                ),
                const SizedBox(height: 16),
                _buildPasswordField(
                  controller: oldPasswordController,
                  label: "Old password",
                  isVisible: _showOldPassword,
                  onToggle: () =>
                      setState(() => _showOldPassword = !_showOldPassword),
                  focusNode: _oldPasswordFocus,
                  nextFocus: _newPasswordFocus,
                ),
                const SizedBox(height: 16),
                _buildPasswordField(
                  controller: passwordController,
                  label: "New Password",
                  isVisible: _showPassword,
                  onToggle: () => setState(() => _showPassword = !_showPassword),
                  focusNode: _newPasswordFocus,
                  nextFocus: _emailFocus,
                ),
                const SizedBox(height: 16),
                _buildTextField(
                  controller: emailController,
                  label: "Email",
                  icon: Icons.email_outlined,
                  keyboardType: TextInputType.emailAddress,
                  focusNode: _emailFocus,
                  nextFocus: _phoneFocus,
                ),
                const SizedBox(height: 16),
                _buildTextField(
                  controller: phoneController,
                  label: "Mobile Number",
                  icon: Icons.phone_outlined,
                  keyboardType: TextInputType.phone,
                  focusNode: _phoneFocus,
                ),
                const SizedBox(height: 16),
                _buildGenderSelector(),
                const SizedBox(height: 16),
                _buildLocationField(),
                const SizedBox(height: 30),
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

// ============================================================
// Login 2FA dialog — OTP #1 (channel EMAIL/SMS)
// ============================================================
class LoginTwoFactorDialog extends StatefulWidget {
  final String challengeId;
  final String channel;
  final String target;

  const LoginTwoFactorDialog({
    super.key,
    required this.challengeId,
    required this.channel,
    required this.target,
  });

  @override
  State<LoginTwoFactorDialog> createState() => _LoginTwoFactorDialogState();
}

class _LoginTwoFactorDialogState extends State<LoginTwoFactorDialog> {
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

// ============================================================
// Email 2FA dialog — OTP #2 for the new email
// ============================================================
class Email2FADialog extends StatefulWidget {
  final String challengeId;
  final String target;

  const Email2FADialog({
    super.key,
    required this.challengeId,
    required this.target,
  });

  @override
  State<Email2FADialog> createState() => _Email2FADialogState();
}

class _Email2FADialogState extends State<Email2FADialog> {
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
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text("Verify New Email"),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            "We sent a 6-digit code to\n${widget.target}",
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
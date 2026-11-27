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
    oldPasswordController.dispose();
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

  Future<void> _submitForm() async {
    if (!_validateForm()) return;

    setState(() => isUpdating = true);

    try {
      final logInUri = Uri.parse("${baseURL.Urls().baseURL}auth/login");
      final logInResponse = await http.post(
        logInUri,
        headers: {"Content-Type": "application/json"},
        body: jsonEncode({
          "userName": oldNameController.text.trim(),
          "password": oldPasswordController.text.trim(),
        }),
      );

      if (logInResponse.statusCode != 200) {
        _showSnackBar("Invalid credential", Colors.red);
        setState(() => isUpdating = false);
        return;
      }

      final decoded = jsonDecode(logInResponse.body);
      String? token = decoded["token"];
      String? userId = decoded["userId"];

      // ============ UPDATE GENDER ============
      await _updateGender(userId!, token!);

      final uri = Uri.parse("${baseURL.Urls().baseURL}user/update/$userId");
      var request = http.MultipartRequest("PUT", uri);
      request.headers['Authorization'] = 'Bearer $token';

      // If new username is empty, use old username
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

      if (response.statusCode == 200 || response.statusCode == 201) {
        if (emailController.text.isNotEmpty ||
            phoneController.text.isNotEmpty) {
          final oldContactInfoResponse = await http.get(
            Uri.parse(
                "${baseURL.Urls().baseURL}user/contact-info/user?userId=$userId"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": "Bearer $token",
            },
          );

          if (oldContactInfoResponse.statusCode == 200) {
            await _updateContactInfo(userId!, token!);
          } else {
            String contactInfoUri =
                "${baseURL.Urls().baseURL}user/contact-info/add?userId=$userId";
            final url = Uri.parse(contactInfoUri);

            if (emailController.text.isNotEmpty ||
                phoneController.text.isNotEmpty) {
              final responseForContactInfo = await http.post(
                url,
                headers: {
                  "Authorization": "Bearer $token",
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
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text("Your contact Info added successfully...")),
                  );
                }
              } else {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text("Your contact Info not added...")),
                  );
                }
              }
            }
          }
        } else {
          final oldContactInfoResponse = await http.get(
            Uri.parse(
                "${baseURL.Urls().baseURL}user/contact-info/user?userId=$userId"),
            headers: {
              "Content-Type": "application/json",
              "Authorization": "Bearer $token",
            },
          );

          if (oldContactInfoResponse.statusCode == 200) {
            final deleteContactInfoResponse = await http.delete(
              Uri.parse(
                  "${baseURL.Urls().baseURL}user/contact-info/delete?userId=$userId&contactInfoId=${jsonDecode(oldContactInfoResponse.body)["id"]}"),
              headers: {
                "Content-Type": "application/json",
                "Authorization": "Bearer $token",
              },
            );

            if (deleteContactInfoResponse.statusCode == 200) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text("Old contact info is removed🎉"),
                    backgroundColor: Colors.green,
                  ),
                );
              }
            }
          }
        }

        await _updateLocationInfo(userId!, token!);

        _showSnackBar("Profile updated successfully 🎉", Colors.green);

        Future.delayed(const Duration(seconds: 2), () {
          if (mounted) {
            Navigator.pushReplacement(
              context,
              MaterialPageRoute(builder: (context) => const SeeMyProfile()),
            );
          }
        });
      } else {
        _showSnackBar(
            (response.statusCode.toString() + ": " + responseBody), Colors.red);
      }
    } catch (e) {
      _showSnackBar("Have an error: $e", Colors.red);
    } finally {
      if (mounted) setState(() => isUpdating = false);
    }
  }

  Future<void> _updateGender(String userId, String token) async {
    if (_selectedGender == null) return;

    try {
      final existingGender = await _userGenderService.findByUserId(userId);

      if (existingGender.id != null && existingGender.id!.isNotEmpty) {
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

  Future<void> _updateContactInfo(String userId, String token) async {
    final contactInfoUri = Uri.parse(
        "${baseURL.Urls().baseURL}user/contact-info/user?userId=$userId");
    final response = await http.get(
      contactInfoUri,
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
    );

    if (response.statusCode == 200) {
      final data = jsonDecode(response.body);
      String contactInfoId = data["id"];
      final updateUri = Uri.parse(
          "${baseURL.Urls().baseURL}user/contact-info/update?userId=$userId&contactInfoId=$contactInfoId");
      await http.put(
        updateUri,
        headers: {
          "Authorization": "Bearer $token",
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
    }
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
                _showLoadingDialog();
                await _submitForm();
                if (mounted) Navigator.pop(context);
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

  void _showLoadingDialog() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(
                valueColor: AlwaysStoppedAnimation<Color>(Colors.blue)),
            SizedBox(height: 16),
            Text("Updating...",
                style: TextStyle(fontSize: 16, color: Colors.blue)),
            SizedBox(height: 8),
            Text("Please wait",
                style: TextStyle(fontSize: 12, color: Colors.grey)),
          ],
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

                // Profile image
                _buildProfileImage(),
                const SizedBox(height: 24),

                // Form fields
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
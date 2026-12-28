import 'dart:async';
import 'dart:convert';
import '../AdvocatePages/AdvocateFilterPage.dart';
import '../PostRelatedPages/post_feed_page.dart';
import '../ProfilePage/ProfileAvatar.dart';
import '../ProfilePage/ProfileImageWidget.dart';
//import 'package:advocatechai/AdvocatePages/AdvocateHomePage.dart';
import '../DirectorsPages/director_profile_page.dart';
import '../ShareholderPages/shareholder_profile_page.dart';
import '../DirectorsPages/director_list_page.dart';
import '../ShareholderPages/shareholder_list_page.dart';
import '../AdvocatePages/advocate_home_page_pageview.dart';
import '../DirectorsPages/DirectorRegistrationScreen.dart';
import '../ShareholderPages/shareholder_registration_screen.dart';
import '../CompanyPages/company_registration_screen.dart';
import '../CompanyPages/my_company_page.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:advocatechai/Auth/AuthService.dart';
import 'TermsAndPrivacyScreen.dart';
import 'AboutUkilScreen.dart';
import 'ChatRelatedPages/AllUserChatListScreen.dart';
import 'ChatRelatedPages/chat_list_screen.dart';
import 'ChatRelatedPages/district_selection_page.dart';
import 'ChatRelatedPages/user_active_service.dart';
import 'HomePage.dart';
import 'LifeCycles/LifecycleManager.dart';
import 'LifeCycles/PresenceSocketService.dart';
import 'LogInPage/LogIn.dart';
import 'NotificationPages/notification_page.dart';
import 'NotificationPages/notification_service.dart';
import 'PostRelatedPages/post_feed_page_home_page.dart';
import 'ProfilePage/ProfileMenuPage.dart';
import 'Utils/BaseURL.dart' as BASE_URL;
import 'PageTransition.dart';
import 'splash_screen.dart';
import 'welcome_popup.dart';

// ✅ Import for Group Chat
import 'GroupChat/GroupChatListScreen.dart';

// Global key to access MyHomePage state from anywhere
final GlobalKey<_MyHomePageState> homePageKey = GlobalKey<_MyHomePageState>();

void main() {
  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => NotificationService()),
      ],
      child: LifecycleManager(child: MyApp()),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'উকিল',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
      ),
      home: MyHomePage(
        key: homePageKey,
        title: 'উকিল',
      ),
      debugShowCheckedModeBanner: false,
    );
  }
}

class MyHomePage extends StatefulWidget {
  final String? userId, userName, directorId, shareHolderId;

  const MyHomePage({
    super.key,
    required this.title,
    this.userId,
    this.userName,
    this.shareHolderId,
    this.directorId,
  });

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  late List<Widget> bottomPages = [];
  bool isLoading = true;
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  int _selectedIndex = 0;
  Timer? _heartbeatTimer;
  String? _userId;
  String? _userName;
  String? _directorId;
  String? _shareHolderId;
  bool _isOnline = false;
  bool _isAdmin = false;

  // ✅ Welcome Popup state
  bool _hasCheckedWelcomePopup = false;
  static const String _welcomeShownKey = 'welcome_popup_shown';

  // ============================================================
  // ✅ TOKEN FRESHNESS & ADMIN VERIFICATION HELPERS
  // ============================================================
  bool _isJwtExpired(String token, {int skewSeconds = 30}) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return true;

      final normalized = base64Url.normalize(parts[1]);
      final payloadJson = utf8.decode(base64Url.decode(normalized));
      final payload = jsonDecode(payloadJson);
      if (payload is! Map<String, dynamic>) return true;

      final exp = payload['exp'];
      if (exp == null) return false; // Non-expiring token format; defer to API

      final expSeconds = exp is num ? exp.toInt() : int.tryParse(exp.toString());
      if (expSeconds == null) return true;

      final nowSeconds = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
      return nowSeconds >= (expSeconds - skewSeconds);
    } catch (_) {
      return true;
    }
  }

  Future<bool> _isUserAdmin(String userId, String token) async {
    try {
      final response = await http.get(
        Uri.parse("${BASE_URL.Urls().baseURL}admin/by-user/$userId"),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 10));

      return response.statusCode == 200 || response.statusCode == 201;
    } catch (e) {
      if (kDebugMode) print('❌ Admin check error: $e');
      return false;
    }
  }

  Future<void> _forceLogout({String? message}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jwt_token');
    await prefs.remove('userId');
    await prefs.remove('directorId');
    await prefs.remove('shareHolderId');

    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;

    if (!mounted) return;
    setState(() {
      _userId = null;
      _userName = null;
      _directorId = null;
      _shareHolderId = null;
      _isAdmin = false;
      _isOnline = false;
      _selectedIndex = 0;
      bottomPages = [
        HomePage(key: UniqueKey()),
        PostFeedPage(key: UniqueKey()),
        AdvocateHomePage(key: UniqueKey(), isShow: false),
        DistrictSelectionPage(
          preSelectedDistrict: "AllDistrict",
          currentUserId: null,
          currentUserName: null,
        ),
        LogIn(key: UniqueKey()),
      ];
    });

    if (message != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Future<bool> _verifySessionAndAdmin({
    required String userId,
    required String? token,
  }) async {
    if (userId.isEmpty || token == null || token.isEmpty) {
      return false;
    }

    if (_isJwtExpired(token)) {
      if (kDebugMode) print('⚠️ JWT token expired or malformed');
      return false;
    }

    try {
      final userResp = await http.get(
        Uri.parse("${BASE_URL.Urls().baseURL}user/search?userId=$userId"),
        headers: {
          'content-type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      ).timeout(const Duration(seconds: 10));

      if (userResp.statusCode == 401 ||
          userResp.statusCode == 403 ||
          userResp.statusCode != 200) {
        return false;
      }

      /*final adminOk = await _isUserAdmin(userId, token);
      if (!adminOk) {
        if (kDebugMode) print('⚠️ User $userId is not an admin');
        return false;
      }*/

      return true;
    } catch (e) {
      if (kDebugMode) print('❌ Session verification error: $e');
      return false;
    }
  }

  // Public method to refresh user data - can be called from anywhere
  Future<void> refreshUserData() async {
    print("Refreshing user data...");
    await _loadUserData();
    print("Loaded userId: $_userId, isAdmin: $_isAdmin");
    print("Loaded userName: $_userName");

    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');

    if (!mounted) return;

    setState(() {
      if (userId == null || userId.isEmpty || !_isAdmin) {
        _userId = null;
        _userName = null;
        _isAdmin = false;
        _isOnline = false;

        _heartbeatTimer?.cancel();
        _heartbeatTimer = null;

        bottomPages = [
          HomePage(key: UniqueKey()),
          PostFeedPage(key: UniqueKey()),
          AdvocateHomePage(key: UniqueKey()),
          DistrictSelectionPage(
            preSelectedDistrict: "AllDistrict",
            currentUserId: _userId,
            currentUserName: _userName,
          ),
          LogIn(key: UniqueKey()),
        ];
        _selectedIndex = 0;
      } else {
        bottomPages = [
          HomePage(key: UniqueKey()),
          PostFeedPage(key: UniqueKey()),
          AdvocateHomePage(key: UniqueKey()),
          DistrictSelectionPage(
            preSelectedDistrict: "AllDistrict",
            currentUserId: _userId,
            currentUserName: _userName,
          ),
          LogIn(key: UniqueKey()),
        ];
      }
    });
  }

  @override
  void initState() {
    super.initState();

    if (widget.userId != null) {
      _userId = widget.userId;
    }
    if (widget.userName != null) {
      _userName = widget.userName;
    }
    if (widget.directorId != null) {
      _directorId = widget.directorId;
    }
    if (widget.shareHolderId != null) {
      _shareHolderId = widget.shareHolderId;
      print('Loaded shareHolderId :- $_shareHolderId');
    }

    _initializeData();
  }

  Future<void> _initializeData() async {
    final splashStart = DateTime.now();

    await Future.wait([
      _loadUserData().timeout(
        const Duration(seconds: 12),
        onTimeout: () {
          if (kDebugMode) print('⚠️ _loadUserData timeout');
        },
      ),
      _initializeNotification().timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          if (kDebugMode) print('⚠️ _initializeNotification timeout');
        },
      ),
    ]);

    final elapsed = DateTime.now().difference(splashStart);
    const minDuration = Duration(seconds: 2);
    if (elapsed < minDuration) {
      await Future.delayed(minDuration - elapsed);
    }

    if (!mounted) return;

    setState(() {
      bottomPages = [
        HomePage(),
        PostFeedPage(),
        AdvocateHomePage(isShow: false),
        DistrictSelectionPage(
          preSelectedDistrict: "AllDistrict",
          currentUserId: _userId,
          currentUserName: _userName,
        ),
        LogIn(),
      ];
      isLoading = false;
    });

    if (_userId != null && _userId!.isNotEmpty && _isAdmin) {
      _startPresence();
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showWelcomePopupIfFirstTime();
    });
  }

  Future<void> _showWelcomePopupIfFirstTime() async {
    if (_hasCheckedWelcomePopup) return;
    _hasCheckedWelcomePopup = true;

    if (!mounted) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final alreadyShown = prefs.getBool(_welcomeShownKey) ?? false;
      if (alreadyShown) return;
      if (!mounted) return;

      await showDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => WelcomePopup(
          onContinue: () async {
            final p = await SharedPreferences.getInstance();
            await p.setBool(_welcomeShownKey, true);
            if (ctx.mounted) Navigator.of(ctx).pop();
          },
          onSkip: () async {
            final p = await SharedPreferences.getInstance();
            await p.setBool(_welcomeShownKey, true);
            if (ctx.mounted) Navigator.of(ctx).pop();
          },
        ),
      );
    } catch (e) {
      if (kDebugMode) print('❌ Welcome popup error: $e');
    }
  }

  void _startPresence() {
    if (_userId != null && _userId!.isNotEmpty && _isAdmin) {
      final socketService = PresenceSocketService();
      socketService.connect(_userId!);
      _startHeartbeat(_userId!);
      if (mounted) {
        setState(() {
          _isOnline = true;
        });
      }
      print('🟢 Admin is now ONLINE');
    }
  }

  void _startHeartbeat(String userId) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(
      const Duration(seconds: 20),
      (timer) async {
        try {
          final token = await AuthService.getToken();
          if (token == null || token.isEmpty || _isJwtExpired(token)) {
            await _forceLogout(message: "Session expired. Please log in again.");
            return;
          }

          final url = Uri.parse(
              "${BASE_URL.Urls().baseURL}user-active/heartbeat/$userId");

          final response = await http.put(
            url,
            headers: {
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $token',
            },
          );

          if (response.statusCode == 401 || response.statusCode == 403) {
            await _forceLogout(message: "Session expired. Please log in again.");
          } else if (response.statusCode != 200) {
            print("❌ Heartbeat failed: ${response.statusCode}");
          }
        } catch (e) {
          print("❌ Heartbeat error: $e");
        }
      },
    );
  }

  Future<void> _loadUserData() async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');
    final token = prefs.getString('jwt_token') ?? await AuthService.getToken();
    final directorId = prefs.getString('directorId');
    final shareHolderId = prefs.getString('shareHolderId');

    if (userId == null || userId.isEmpty || token == null || token.isEmpty) {
      await _forceLogout();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Don't find any user Info....")),
        );
      }
      return;
    }

    final isValidAdmin = await _verifySessionAndAdmin(
      userId: userId,
      token: token,
    );

    if (!isValidAdmin) {
      await _forceLogout(
        message: "Session expired or account is not an admin. Logged out.",
      );
      return;
    }

    try {
      final response = await http.get(
        Uri.parse("${BASE_URL.Urls().baseURL}user/search?userId=$userId"),
        headers: {
          'content-type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body);
        if (!mounted) return;
        setState(() {
          _userId = userId;
          _userName = (data['fullName'] ?? data['name']) ?? "Admin";
          _shareHolderId = shareHolderId;
          _directorId = directorId;
          _isAdmin = true;
        });
      } else {
        await _forceLogout(message: "Unable to verify user session.");
      }
    } catch (e) {
      print('Error loading user: $e');
      await _forceLogout(message: "Session check failed.");
    }
  }

  Future<void> _initializeNotification() async {
    final prefs = await SharedPreferences.getInstance();
    final myId = prefs.getString('userId');
    final token = prefs.getString('jwt_token') ?? await AuthService.getToken();

    if (myId != null &&
        myId.isNotEmpty &&
        token != null &&
        token.isNotEmpty &&
        !_isJwtExpired(token)) {
      if (!mounted) return;
      final notificationService =
          Provider.of<NotificationService>(context, listen: false);
      notificationService.setContext(context);
      await notificationService.connectWebSocket();
      await notificationService.loadUnreadNotifications();
    }
  }

  Future<void> loadAllUser() async {
    if (!mounted) return;
    setState(() {
      bottomPages = [
        HomePage(),
        PostFeedPage(),
        AdvocateHomePage(),
        DistrictSelectionPage(
          preSelectedDistrict: "AllDistrict",
          currentUserId: _userId,
          currentUserName: _userName,
        ),
        const LogIn(),
        DirectorProfilePage(userId: _userId, directorId: _directorId),
        DirectorListPage(),
        ShareholderListPage(),
        ShareholderProfilePage(
            userId: _userId, shareholderId: _shareHolderId),
      ];
      isLoading = false;
    });
  }

  Future<bool> _ensureValidAdminSession() async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId') ?? _userId;
    final token = prefs.getString('jwt_token') ?? await AuthService.getToken();

    if (userId == null || userId.isEmpty || token == null || token.isEmpty) {
      await _forceLogout();
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LogIn()),
        );
        await refreshUserData();
      }
      return false;
    }

    final ok = await _verifySessionAndAdmin(userId: userId, token: token);
    if (!ok) {
      await _forceLogout(
        message: "Token expired or you are not an admin. Please log in.",
      );
      if (mounted) {
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const LogIn()),
        );
        await refreshUserData();
      }
      return false;
    }

    return true;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: Colors.white70,
      appBar: AppBar(
        title: const Text("উকিল"),
        centerTitle: true,
        backgroundColor: Colors.green,
        titleTextStyle: const TextStyle(
          color: Colors.white,
          fontSize: 20,
          fontWeight: FontWeight.bold,
        ),
        leading: IconButton(
          icon: const Icon(Icons.menu, color: Colors.white),
          onPressed: () {
            _scaffoldKey.currentState?.openDrawer();
          },
        ),
        actions: [
          Consumer<NotificationService>(
            builder: (context, notificationService, _) {
              return Stack(
                children: [
                  IconButton(
                    icon: const Icon(Icons.notifications, color: Colors.white),
                    onPressed: () async {
                      final ok = await _ensureValidAdminSession();
                      if (!ok || !mounted) return;
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const NotificationPage()),
                      );
                    },
                  ),
                  if (notificationService.unreadCount > 0)
                    Positioned(
                      right: 8,
                      top: 8,
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.red,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 18,
                          minHeight: 18,
                        ),
                        child: Text(
                          notificationService.unreadCount > 9
                              ? '9+'
                              : notificationService.unreadCount.toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          if (_userId != null && _isAdmin)
            Padding(
              padding: const EdgeInsets.only(right: 20),
              child: GestureDetector(
                onTap: () async {
                  final result = await Navigator.push(
                    context,
                    MaterialPageRoute(
                        builder: (_) => ProfileMenuPage(userId: _userId)),
                  );

                  if (result == true) {
                    await _forceLogout(message: "You have been logged out.");
                  }
                },
                child: ProfileImageWidget(
                  key: ValueKey(_userId),
                ),
              ),
            ),
        ],
      ),
      drawer: Drawer(
        width: 280,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.green.shade800,
                Colors.green.shade600,
                Colors.green.shade400,
              ],
            ),
          ),
          child: Column(
            children: [
              _buildModernDrawerHeader(),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    _buildModernDrawerItem(
                      icon: Icons.home,
                      title: "Home",
                      index: 0,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.article,
                      title: "Post",
                      index: 1,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.person,
                      title: "Advocate",
                      index: 2,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.chat,
                      title: "Chat",
                      index: 3,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.smart_toy,
                      title: "AI Chat",
                      index: 15,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.group,
                      title: "Group Chats",
                      index: 16,
                    ),
                    const Divider(
                        color: Colors.white38, height: 20, thickness: 1),
                    if (_directorId != null && _directorId!.isNotEmpty)
                      _buildModernDrawerItem(
                        icon: Icons.person,
                        title: "Director Profile",
                        index: 6,
                      ),
                    const Divider(
                        color: Colors.white38, height: 20, thickness: 1),
                    if (_shareHolderId != null && _shareHolderId!.isNotEmpty)
                      _buildModernDrawerItem(
                        icon: Icons.person,
                        title: "Shareholder Profile",
                        index: 9,
                      ),
                    const Divider(
                        color: Colors.white38, height: 20, thickness: 1),
                    _buildModernDrawerItem(
                      icon: Icons.people,
                      title: "All Directors",
                      index: 7,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.people_outline,
                      title: "All Shareholders",
                      index: 8,
                    ),
                    const Divider(
                        color: Colors.white38, height: 20, thickness: 1),
                    _buildModernDrawerItem(
                      icon: Icons.business,
                      title: "Company Registration",
                      index: 13,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.business_center,
                      title: "My Companies",
                      index: 14,
                    ),
                    const Divider(
                        color: Colors.white38, height: 20, thickness: 1),
                    _buildModernDrawerItem(
                      icon: Icons.info_outline,
                      title: "About Ukil",
                      index: 11,
                    ),
                    _buildModernDrawerItem(
                      icon: Icons.description,
                      title: "Terms & Privacy",
                      index: 12,
                    ),
                    const Divider(
                        color: Colors.white38, height: 20, thickness: 1),
                    _buildModernDrawerItem(
                      icon: (_userId != null && _isAdmin)
                          ? Icons.person
                          : Icons.login,
                      title: (_userId != null && _isAdmin)
                          ? "Profile"
                          : "LogIn",
                      index: 4,
                    ),
                  ],
                ),
              ),
              _buildModernFooter(),
            ],
          ),
        ),
      ),
      body: isLoading
          ? const SplashScreen()
          : (_selectedIndex == 3 && _userId != null && _isAdmin)
              ? ChatListScreen(
                  currentUserId: _userId ?? '',
                  currentUserName: _userName ?? '',
                )
              : bottomPages[_selectedIndex],
    );
  }

  Widget _buildModernDrawerHeader() {
    final isAuthenticatedAdmin = _userId != null && _isAdmin;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 40, 20, 20),
      child: Column(
        children: [
          Hero(
            tag: 'profileHero',
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black26,
                    blurRadius: 15,
                    spreadRadius: 5,
                  ),
                ],
              ),
              child: CircleAvatar(
                radius: 50,
                backgroundColor: Colors.white,
                child: ClipOval(
                  child: isAuthenticatedAdmin
                      ? ProfileAvatar(key: ValueKey(_userId))
                      : const Icon(Icons.person,
                          size: 50, color: Colors.green),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            isAuthenticatedAdmin ? (_userName ?? "Admin") : "Invited Guest",
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.2),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              isAuthenticatedAdmin ? "Online" : "Offline",
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildModernDrawerItem({
    required IconData icon,
    required String title,
    required int index,
  }) {
    final isSpecialPage = (index == 6 ||
        index == 7 ||
        index == 8 ||
        index == 9 ||
        index == 11 ||
        index == 12 ||
        index == 13 ||
        index == 14 ||
        index == 15 ||
        index == 16);
    final isSelected = isSpecialPage ? false : (_selectedIndex == index);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        color: isSelected ? Colors.white.withOpacity(0.2) : Colors.transparent,
      ),
      child: ListTile(
        leading: Icon(
          icon,
          color: isSelected ? Colors.white : Colors.white70,
          size: 24,
        ),
        title: Text(
          title,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.white70,
            fontSize: 16,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
        trailing: isSelected
            ? const Icon(Icons.arrow_forward_ios,
                color: Colors.white, size: 16)
            : null,
        onTap: () {
          _onItemTapped(index);
        },
      ),
    );
  }

  Widget _buildModernFooter() {
    return Container(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.circle,
                  color: Colors.white.withOpacity(0.5), size: 8),
              const SizedBox(width: 4),
              Icon(Icons.circle,
                  color: Colors.white.withOpacity(0.5), size: 8),
              const SizedBox(width: 4),
              Icon(Icons.circle,
                  color: Colors.white.withOpacity(0.5), size: 8),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            "© ${DateTime.now().year} উকিল চাই",
            style: TextStyle(
              color: Colors.white.withOpacity(0.6),
              fontSize: 11,
            ),
          ),
        ],
      ),
    );
  }

  void _onItemTapped(int newIndex) async {
    if (newIndex == 15) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("AI Chat is coming soon!"),
          backgroundColor: Colors.blue,
          duration: Duration(seconds: 2),
        ),
      );
      return;
    }

    if (newIndex == 11) {
      Navigator.pop(context);
      await NavigationHelper.push(
        context,
        const AboutUkilScreen(),
        transitionType: await AnimatedRoute.getRandomSafeAnimation(),
        duration: const Duration(milliseconds: 500),
      );
      return;
    }

    if (newIndex == 12) {
      Navigator.pop(context);
      await NavigationHelper.push(
        context,
        const TermsAndPrivacyScreen(),
        transitionType: await AnimatedRoute.getRandomSafeAnimation(),
        duration: const Duration(milliseconds: 500),
      );
      return;
    }

    if (newIndex == 4) {
      Navigator.pop(context);
      final ok = await _ensureValidAdminSession();
      if (!ok || !mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ProfileMenuPage(userId: _userId)),
      );
      await refreshUserData();
      return;
    }

    final ok = await _ensureValidAdminSession();
    if (!ok || !mounted) return;

    Navigator.pop(context);

    if (newIndex == 16) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const GroupChatListScreen()),
      );
      return;
    }

    if (newIndex == 13) {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CompanyRegistrationScreen(userId: _userId!),
        ),
      );
      return;
    }

    if (newIndex == 14) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const MyCompanyPage()),
      );
      return;
    }

    if (newIndex == 6) {
      final prefs = await SharedPreferences.getInstance();
      final directorIdToUse = _directorId ?? prefs.getString('directorId');
      if (directorIdToUse != null && directorIdToUse.isNotEmpty) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => DirectorProfilePage(
              userId: _userId ?? '',
              directorId: directorIdToUse,
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'You are not registered as a director. Please register first.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    if (newIndex == 7) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const DirectorListPage()),
      );
      return;
    }

    if (newIndex == 8) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (context) => const ShareholderListPage()),
      );
      return;
    }

    if (newIndex == 9) {
      final prefs = await SharedPreferences.getInstance();
      final shareHolderIdToUse =
          _shareHolderId ?? prefs.getString('shareHolderId');
      if (shareHolderIdToUse != null && shareHolderIdToUse.isNotEmpty) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => ShareholderProfilePage(
              userId: _userId ?? '',
              shareholderId: shareHolderIdToUse,
            ),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
                'You are not registered as a shareholder. Please register first.'),
            backgroundColor: Colors.orange,
          ),
        );
      }
      return;
    }

    if (newIndex >= 0 && newIndex < bottomPages.length) {
      setState(() {
        _selectedIndex = newIndex;
      });
    }
  }
}

// LogIn.dart - 2FA-enforced, channel-aware version
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../Auth/AuthService.dart';
import '../ChatRelatedPages/user_active_service.dart';
import '../RegistrationPage/RegistrationPage.dart';
import 'package:advocatechai/Utils/BaseURL.dart' as baseURL;
import '../Utils/BaseURL.dart' as BASE_URL;
import '../main.dart';

class LogIn extends StatefulWidget {
  const LogIn({super.key});

  @override
  State<StatefulWidget> createState() => LogInState();
}

class LogInState extends State<LogIn> with SingleTickerProviderStateMixin {
  final TextEditingController identifierController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();

  bool isVisible = false;
  bool _isPasswordVisible = false;
  bool _isLoading = false;

  late final AnimationController _spinController;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 5),
    )..repeat();
    doesItVisible();
  }

  @override
  void dispose() {
    _spinController.dispose();
    identifierController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<bool> doesItVisible() async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    String token = prefs.getString("jwt_token") ?? "";
    if (token.isEmpty) return false;

    String allAthleteURL = "${baseURL.Urls().baseURL}advocate/all";
    final response = await http.get(
      Uri.parse(allAthleteURL),
      headers: {
        "Authorization": "Bearer $token",
        "Content-Type": "application/json",
      },
    );
    if (response.statusCode == 403) return false;

    setState(() => isVisible = true);
    return true;
  }

  void setUserActive(bool active) async {
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      String? token = prefs.getString('jwt_token');
      String? userId = prefs.getString('userId');
      if (userId != null) {
        final response = await http.get(
          Uri.parse("${BASE_URL.Urls().baseURL}user-active/user/$userId"),
          headers: {
            'content-type': 'application/json',
            'Authorization': 'Bearer $token',
          },
        );
        if (response.statusCode == 200) {
          final body = jsonDecode(response.body);
          await UserActiveService.updateUserActive(
              body["id"], userId, active, token);
        } else {
          await UserActiveService.addUserActive(userId, active, token);
        }
      }
    } catch (e) {
      debugPrint("setUserActive error: $e");
    }
  }

  // ---------- identifier detection ----------
  String _detectLoginType(String input) {
    final trimmed = input.trim();
    final emailRegex = RegExp(r'^[\w\.\-\+]+@([\w\-]+\.)+[a-zA-Z]{2,}$');
    if (emailRegex.hasMatch(trimmed)) return 'email';

    final digitsOnly = trimmed.replaceAll(RegExp(r'\D'), '');
    final looksLikePhone = RegExp(r'^\+?[\d\s\-\(\)]+$').hasMatch(trimmed);
    if (looksLikePhone && digitsOnly.length >= 7 && digitsOnly.length <= 15) {
      return 'phone';
    }
    return 'username';
  }

  String _normalizePhone(String input) {
    final trimmed = input.trim();
    final hasPlus = trimmed.startsWith('+');
    final digits = trimmed.replaceAll(RegExp(r'\D'), '');
    return hasPlus ? '+$digits' : digits;
  }

  Uri _buildLoginUri(String loginType, String identifier, String password) {
    final base = baseURL.Urls().baseURL;
    switch (loginType) {
      case 'email':
        return Uri.parse("${base}auth/login/email").replace(queryParameters: {
          "email": identifier,
          "password": password,
        });
      case 'phone':
        return Uri.parse("${base}auth/login/phone").replace(queryParameters: {
          "phone": identifier,
          "password": password,
        });
      default:
        return Uri.parse("${base}auth/login");
    }
  }

  // ============================================================
  // Submit → login → (2FA verify if required) → save token
  // ============================================================
  Future<void> _submitForm() async {
    final String rawIdentifier = identifierController.text.trim();
    final String password = passwordController.text;

    if (rawIdentifier.isEmpty || password.isEmpty) {
      _showError("Please enter username/email/phone and password");
      return;
    }

    final String loginType = _detectLoginType(rawIdentifier);
    final String identifier =
        loginType == 'phone' ? _normalizePhone(rawIdentifier) : rawIdentifier;

    setState(() => _isLoading = true);

    final Uri uri = _buildLoginUri(loginType, identifier, password);
    final Map<String, dynamic> body = loginType == 'username'
        ? {"userName": identifier, "password": password}
        : {};

    http.Response logInResponse;
    try {
      logInResponse = await http.post(
        uri,
        headers: {"Content-Type": "application/json"},
        body: body.isEmpty ? null : jsonEncode(body),
      );
    } catch (e) {
      setState(() => _isLoading = false);
      _showError("Network error: $e");
      return;
    }

    setState(() => _isLoading = false);

    if (logInResponse.statusCode != 200 && logInResponse.statusCode != 201) {
      _showError(
          _describeLoginError(logInResponse.statusCode, uri, logInResponse.body));
      return;
    }

    // -------- Parse login response --------
    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(logInResponse.body) as Map<String, dynamic>;
    } catch (_) {
      _showError("Malformed server response");
      return;
    }

    final String? token = decoded["token"] as String?;
    final String? userId = decoded["userId"] as String?;

    if (token == null || userId == null) {
      _showError("Server did not return a session. Cannot continue.");
      return;
    }

    // 2FA fields — the backend sends the OTP directly via email/SMS.
    final bool mfaRequired = decoded["mfaRequired"] == true;
    final String? challengeId = decoded["challengeId"] as String?;
    final String? channel = decoded["channel"] as String?; // "EMAIL" | "SMS"
    final String? target = decoded["target"] as String?; // masked address

    // -------- Case A: user has no email and no phone → skip 2FA --------
    if (!mfaRequired) {
      await _finalizeLogin(token, userId);
      return;
    }

    // -------- Case B: 2FA required --------
    if (challengeId == null) {
      _showError("Server said 2FA is required but returned no challenge.");
      return;
    }

    final String? enteredCode = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => TwoFactorDialog(
        challengeId: challengeId,
        channel: channel ?? "EMAIL",
        target: target ?? "your registered contact",
      ),
    );

    if (enteredCode == null || enteredCode.isEmpty) {
      _showError("2FA cancelled. You are not logged in.");
      return;
    }

    final bool verified = await _verify2FA(challengeId, enteredCode);
    if (!verified) {
      // _verify2FA already showed the error. Do NOT save the token.
      return;
    }

    await _finalizeLogin(token, userId);
  }

  // ============================================================
  // Persist session + navigate — only called after 2FA succeeds
  // (or when mfaRequired == false)
  // ============================================================
  Future<void> _finalizeLogin(String token, String userId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString("jwt_token", token);
    await prefs.setString("userId", userId);

    AuthService.saveToken(token);
    AuthService.saveUserId(userId);
    setUserActive(true);

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text("Logged in successfully...")),
    );
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(
        builder: (_) => MyHomePage(
          title: 'উকিল',
          directorId: null,
          userId: userId,
          shareHolderId: null,
        ),
      ),
      (route) => false,
    );
  }

  // ============================================================
  // POST /auth/2fa/verify — returns true only on 200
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
        _showError("Too many failed attempts. Please log in again.");
        return false;
      }

      // 400 — wrong code / expired / challenge missing
      _showError(
          resp.body.isNotEmpty ? resp.body : "Invalid verification code");
      return false;
    } catch (e) {
      _showError("Network error during 2FA: $e");
      return false;
    }
  }

  String _describeLoginError(int code, Uri uri, String respBody) {
    if (code == 401 || code == 403) {
      return "Access denied ($code). Endpoint: $uri\n"
          "If this is /auth/login/email or /auth/login/phone, "
          "verify it is whitelisted in your SecurityConfig.";
    }
    if (code == 404) return "Endpoint not found: $uri";
    if (code == 400) {
      return "Bad request ($code). Server rejected the request shape.";
    }
    if (code >= 500) return "Server error ($code). Please try again.";
    return "Login failed ($code): $respBody";
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: Colors.red.shade700,
        duration: const Duration(seconds: 5),
      ),
    );
  }

  // ---------- spinning logo ----------
  Widget _buildSpinningLogo() {
    const double badgeSize = 120;
    const double ringWidth = 4;
    const double innerPadding = 6;

    return SizedBox(
      width: badgeSize,
      height: badgeSize,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: badgeSize,
            height: badgeSize,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.green.shade700.withOpacity(0.18),
                  blurRadius: 24,
                  spreadRadius: 2,
                ),
                BoxShadow(
                  color: Colors.green.shade200.withOpacity(0.5),
                  blurRadius: 14,
                  spreadRadius: 1,
                ),
              ],
            ),
          ),
          RotationTransition(
            turns: _spinController,
            child: CustomPaint(
              size: const Size(badgeSize, badgeSize),
              painter: _LoginRingPainter(
                ringWidth: ringWidth,
                colors: [
                  Colors.green.shade300,
                  Colors.green.shade700,
                  Colors.lightGreen.shade400,
                  Colors.green.shade700,
                  Colors.green.shade300,
                ],
              ),
            ),
          ),
          Container(
            width: badgeSize - (ringWidth * 2) - (innerPadding * 2),
            height: badgeSize - (ringWidth * 2) - (innerPadding * 2),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white,
              border: Border.all(color: Colors.green.shade50, width: 1.2),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.06),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            padding: const EdgeInsets.all(16),
            child: ClipOval(
              child: Image.asset(
                'assets/images/logo.png',
                fit: BoxFit.contain,
                errorBuilder: (_, __, ___) => Icon(
                  Icons.gavel_rounded,
                  color: Colors.green.shade700,
                  size: 42,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              const SizedBox(height: 40),
              _buildSpinningLogo(),
              const SizedBox(height: 20),
              Text(
                "Welcome Back!",
                style: GoogleFonts.poppins(
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  color: Colors.green.shade800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                "Login to your account",
                style: GoogleFonts.inter(
                  fontSize: 16,
                  color: Colors.grey.shade600,
                ),
              ),
              const SizedBox(height: 40),
              TextField(
                controller: identifierController,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                style: GoogleFonts.inter(fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Username, Email or Phone',
                  hintStyle: GoogleFonts.inter(color: Colors.grey.shade400),
                  prefixIcon: Icon(Icons.person_outline,
                      color: Colors.green.shade600),
                  filled: true,
                  fillColor: Colors.grey.shade50,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 16),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: passwordController,
                obscureText: !_isPasswordVisible,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitForm(),
                style: GoogleFonts.inter(fontSize: 16),
                decoration: InputDecoration(
                  hintText: 'Enter your password',
                  hintStyle: GoogleFonts.inter(color: Colors.grey.shade400),
                  prefixIcon:
                      Icon(Icons.lock_outline, color: Colors.green.shade600),
                  suffixIcon: IconButton(
                    icon: Icon(
                      _isPasswordVisible
                          ? Icons.visibility_off
                          : Icons.visibility,
                      color: Colors.grey.shade600,
                    ),
                    onPressed: () => setState(
                        () => _isPasswordVisible = !_isPasswordVisible),
                  ),
                  filled: true,
                  fillColor: Colors.grey.shade50,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 16),
                ),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 56,
                child: ElevatedButton(
                  onPressed: _isLoading ? null : _submitForm,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.green.shade600,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16),
                    ),
                  ),
                  child: _isLoading
                      ? const SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            color: Colors.white,
                            strokeWidth: 2,
                          ),
                        )
                      : Text(
                          "Login",
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text("Don't have an account? ",
                      style: GoogleFonts.inter(color: Colors.grey.shade600)),
                  GestureDetector(
                    onTap: () async {
                      final result = await Navigator.push(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const RegistrationPage()),
                      );
                      if (result == true) Navigator.pop(context, true);
                    },
                    child: Text(
                      "Register",
                      style: GoogleFonts.inter(
                        color: Colors.green.shade600,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================
// 2FA dialog — shows channel + masked target, collects the code
// ============================================================
class TwoFactorDialog extends StatefulWidget {
  final String challengeId;
  final String channel; // "EMAIL" | "SMS"
  final String target; // masked address shown to the user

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
            style: GoogleFonts.inter(fontSize: 14),
          ),
          const SizedBox(height: 8),
          Text(
            "It expires in 5 minutes. Max 5 attempts.",
            style: GoogleFonts.inter(fontSize: 12, color: Colors.grey.shade600),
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
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12)),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null), // cancel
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
// Custom painter — gradient ring
// ============================================================
class _LoginRingPainter extends CustomPainter {
  final double ringWidth;
  final List<Color> colors;

  _LoginRingPainter({required this.ringWidth, required this.colors});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - ringWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringWidth
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: colors,
        stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
        startAngle: 0,
        endAngle: math.pi * 2,
      ).createShader(rect);

    canvas.drawCircle(center, radius, paint);

    final shinePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringWidth * 0.5
      ..strokeCap = StrokeCap.round
      ..shader = SweepGradient(
        colors: [
          Colors.white.withOpacity(0.0),
          Colors.white.withOpacity(0.9),
          Colors.white.withOpacity(0.0),
        ],
        stops: const [0.0, 0.04, 0.09],
        startAngle: 0,
        endAngle: math.pi * 2,
      ).createShader(rect);

    canvas.drawCircle(center, radius, shinePaint);
  }

  @override
  bool shouldRepaint(covariant _LoginRingPainter old) {
    return old.ringWidth != ringWidth || old.colors != colors;
  }
}
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../Utils/BaseURL.dart' as BASE_URL;
import 'case_comment_model.dart';

class CaseCommentService {
  static String get _base => "${BASE_URL.Urls().baseURL}case-comments";

  static Future<String> _token() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token') ?? '';
  }

  static Future<String?> _userId() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('userId');
  }

  /// GET /api/case-comments/findByCaseId/{caseId}
  /// Returns [] when backend responds 404 (no comments found).
  static Future<List<CaseComment>> getCommentsByCase(String caseId) async {
    final token = await _token();
    final res = await http.get(
      Uri.parse('$_base/findByCaseId/$caseId'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
    );

    if (res.statusCode == 200) {
      final List<dynamic> data = jsonDecode(res.body);
      return data.map((e) => CaseComment.fromJson(e)).toList();
    }
    if (res.statusCode == 404) return [];
    throw Exception('Failed to load comments: ${res.statusCode} ${res.body}');
  }

  /// POST /api/case-comments/add?userId={userId}
  static Future<CaseComment> addComment({
    required String caseId,
    required String comment,
    String? userId,
  }) async {
    final uid = userId ?? await _userId();
    if (uid == null) throw Exception('Not authenticated');

    final token = await _token();
    final body = CaseComment(
      caseId: caseId,
      comment: comment,
      userId: uid,
      sendingTime: DateTime.now().toUtc(),
    );

    final res = await http.post(
      Uri.parse('$_base/add?userId=$uid'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body.toJson()),
    );

    if (res.statusCode == 201) {
      return CaseComment.fromJson(jsonDecode(res.body));
    }
    throw Exception(_extractError(res.body));
  }

  /// PUT /api/case-comments/update/{id}?userId={userId}
  static Future<CaseComment> updateComment({
    required String id,
    required String caseId,
    required String comment,
    String? userId,
  }) async {
    final uid = userId ?? await _userId();
    if (uid == null) throw Exception('Not authenticated');

    final token = await _token();
    final body = CaseComment(
      id: id,
      caseId: caseId,
      comment: comment,
      userId: uid,
      sendingTime: DateTime.now().toUtc(),
    );

    final res = await http.put(
      Uri.parse('$_base/update/$id?userId=$uid'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body.toJson()),
    );

    if (res.statusCode == 200) {
      return CaseComment.fromJson(jsonDecode(res.body));
    }
    throw Exception(_extractError(res.body));
  }

  /// DELETE /api/case-comments/delete/{id}?userId={userId}
  static Future<bool> deleteComment({
    required String id,
    String? userId,
  }) async {
    final uid = userId ?? await _userId();
    if (uid == null) throw Exception('Not authenticated');

    final token = await _token();
    final res = await http.delete(
      Uri.parse('$_base/delete/$id?userId=$uid'),
      headers: {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $token',
      },
    );

    if (res.statusCode == 200) return true;
    throw Exception(_extractError(res.body));
  }

  static String _extractError(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] != null) {
        return decoded['error'].toString();
      }
      if (decoded is String) return decoded;
    } catch (_) {}
    return body;
  }
}
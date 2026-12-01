// lib/ChatRelatedPages/FreeConsultantPage.dart

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import './CenterAdminChatListScreen.dart';
import './district_selection_page.dart';        // <-- NEW
import '../GroupChat/GroupChatModels.dart';
import '../GroupChat/GroupChatServices.dart';
import '../GroupChat/GroupChatScreen.dart';

class FreeConsultantPage extends StatefulWidget {
  final String? currentUserId, currentUserName;
  const FreeConsultantPage({
    super.key,
    required this.currentUserId,
    required this.currentUserName,
  });

  @override
  State<FreeConsultantPage> createState() => _FreeConsultantPageState();
}

class _FreeConsultantPageState extends State<FreeConsultantPage> {
  bool _isProcessing = false;
  final GroupChatServices _groupServices = GroupChatServices();

  String? _groupChatId;
  String? _groupChatName;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkAndCreateGroup();
    });
  }

  // ==================== গ্রুপ ম্যানেজমেন্ট ফাংশন ====================

  Future<List<String>> _getAllCenterAdminIds() async {
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      String? token = prefs.getString('jwt_token');

      if (token == null) throw Exception('No authentication token');

      final response = await http.get(
        Uri.parse('https://ukilchai.abrdns.com/api/center-admin/all'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      if (response.statusCode == 200) {
        List<dynamic> data = jsonDecode(response.body);
        List<String> adminIds = [];

        for (var admin in data) {
          String userId = admin['userId'] ?? '';
          if (userId.isNotEmpty && userId != widget.currentUserId) {
            adminIds.add(userId);
          }
        }

        return adminIds;
      } else {
        throw Exception('Failed to load center admins');
      }
    } catch (e) {
      print('Error loading center admins: $e');
      return [];
    }
  }

  Future<GroupModel?> _findExistingGroup() async {
    try {
      List<GroupModel> groups = await _groupServices.getUserGroups(
        widget.currentUserId!,
      );

      for (var group in groups) {
        if (widget.currentUserId! == group.createdBy &&
            group.groupName == widget.currentUserName) {
          return group;
        }
      }

      return null;
    } catch (e) {
      print('Error finding group: $e');
      return null;
    }
  }

  Future<List<GroupModel>> _getAdminGroups() async {
    try {
      List<GroupModel> allGroups = await _groupServices.getUserGroups(
        widget.currentUserId!,
      );

      List<GroupModel> adminGroups = [];
      for (var group in allGroups) {
        if (group.createdBy == widget.currentUserId! &&
            group.groupName == widget.currentUserName!) {
          adminGroups.add(group);
        }
      }
      _showSnackBar(
          'No admin group found. Creating one... $adminGroups', Colors.blue);
      return adminGroups;
    } catch (e) {
      print('Error getting admin groups: $e');
      return [];
    }
  }

  Future<void> _navigateToFirstAdminGroup() async {
    try {
      List<GroupModel> adminGroups = await _getAdminGroups();

      _showSnackBar(
          'No admin group found. Creating one... $adminGroups', Colors.blue);

      if (adminGroups.isEmpty) {
        _showSnackBar('No admin group found. Creating one...', Colors.blue);
        await _checkAndCreateGroup();

        adminGroups = await _getAdminGroups();

        if (adminGroups.isEmpty) {
          _showSnackBar('Failed to create admin group', Colors.red);
          return;
        }
      }

      GroupModel firstGroup = adminGroups.first;

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => GroupChatScreen(
              groupId: firstGroup.id,
              groupName: firstGroup.groupName,
              currentUserId: widget.currentUserId!,
              currentUserName: widget.currentUserName!,
              isAdmin: true,
            ),
          ),
        );
      }
    } catch (e) {
      _showSnackBar('Error: ${e.toString()}', Colors.red);
      print('Error in _navigateToFirstAdminGroup: $e');
    }
  }

  Future<GroupModel?> _createNewGroup(List<String> adminIds) async {
    try {
      List<String> members = [widget.currentUserId!, ...adminIds];
      members = members.toSet().toList();

      final group = await _groupServices.createGroup(
        groupName: widget.currentUserName!,
        members: members,
        creatorId: widget.currentUserId!,
      );

      return group;
    } catch (e) {
      print('Error creating group: $e');
      return null;
    }
  }

  Future<bool> _addMemberToGroup(String groupId, String memberId) async {
    try {
      SharedPreferences prefs = await SharedPreferences.getInstance();
      String? token = prefs.getString('jwt_token');

      if (token == null) throw Exception('No authentication token');

      final response = await http.post(
        Uri.parse(
            'https://ukilchai.abrdns.com/api/group-chat/$groupId/add-member?memberId=$memberId&adminId=${widget.currentUserId}'),
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $token',
        },
      );

      return response.statusCode == 200;
    } catch (e) {
      print('Error adding member: $e');
      return false;
    }
  }

  Future<void> _checkAndCreateGroup() async {
    if (_isProcessing) return;

    setState(() {
      _isProcessing = true;
    });

    try {
      List<String> centerAdminIds = await _getAllCenterAdminIds();

      if (centerAdminIds.isEmpty) {
        _showSnackBar('No center admins found', Colors.orange);
        setState(() {
          _isProcessing = false;
        });
        return;
      }

      GroupModel? existingGroup = await _findExistingGroup();

      if (existingGroup == null) {
        _showSnackBar(
            'Creating group "${widget.currentUserName}"...', Colors.blue);

        GroupModel? newGroup = await _createNewGroup(centerAdminIds);

        if (newGroup != null) {
          _groupChatId = newGroup.id;
          _groupChatName = newGroup.groupName;
          _showSnackBar(
            'Group "Ukil Chai" created successfully with ${newGroup.members.length} members!',
            Colors.green,
          );
        } else {
          _showSnackBar('Failed to create group', Colors.red);
        }
      } else {
        _groupChatId = existingGroup.id;
        _groupChatName = existingGroup.groupName;

        List<String> currentMembers = existingGroup.members;

        List<String> missingAdmins = [];
        for (String adminId in centerAdminIds) {
          if (!currentMembers.contains(adminId)) {
            missingAdmins.add(adminId);
          }
        }

        if (missingAdmins.isNotEmpty) {
          _showSnackBar(
            'Adding ${missingAdmins.length} new members to group...',
            Colors.blue,
          );

          int addedCount = 0;
          for (String adminId in missingAdmins) {
            bool success = await _addMemberToGroup(existingGroup.id, adminId);
            if (success) addedCount++;
          }

          if (addedCount > 0) {
            _showSnackBar(
              '$addedCount new members added to "Ukil Chai" group!',
              Colors.green,
            );
          } else {
            _showSnackBar('No new members were added', Colors.orange);
          }
        } else {
          _showSnackBar(
            '✅ All center admins are already in "Ukil Chai" group',
            Colors.green,
          );
        }
      }
    } catch (e) {
      _showSnackBar('Error: ${e.toString()}', Colors.red);
      print('Error in _checkAndCreateGroup: $e');
    } finally {
      setState(() {
        _isProcessing = false;
      });
    }
  }

  void _showSnackBar(String message, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: color,
        duration: const Duration(seconds: 3),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
        ),
      ),
    );
  }

  // ==================== আগের ফাংশনগুলো ====================

  Future<void> _launchURL(String url) async {
    try {
      final Uri uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      }
    } catch (e) {
      print('Error: $e');
    }
  }

  Future<void> _makePhoneCall(String phoneNumber) async {
    try {
      final Uri phoneUri = Uri(scheme: 'tel', path: phoneNumber);
      if (await canLaunchUrl(phoneUri)) {
        await launchUrl(phoneUri);
      }
    } catch (e) {
      print('Error: $e');
    }
  }

  Future<void> _sendEmail(String email) async {
    try {
      final Uri emailUri = Uri(scheme: 'mailto', path: email);
      if (await canLaunchUrl(emailUri)) {
        await launchUrl(emailUri);
      }
    } catch (e) {
      print('Error: $e');
    }
  }

  void _goToLiveChat() {
    if (widget.currentUserId != null && widget.currentUserName != null) {
      _navigateToFirstAdminGroup();
    } else {
      _showSnackBar('User information not available', Colors.orange);
    }
  }

  void _goToChatList() {
    if (widget.currentUserId != null && widget.currentUserName != null) {
      _checkAndCreateGroup().then((_) {
        if (mounted) {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => CenterAdminChatListScreen(
                currentUserId: widget.currentUserId!,
                currentUserName: widget.currentUserName!,
              ),
            ),
          );
        }
      });
    }
  }

  // ==================== NEW: Find Advocate ====================

  /// Opens the district picker with "AllDistrict" pre-selected so the user
  /// can browse advocates across the whole country, or pick a district.
  void _openFindAdvocate() {
    final userId = widget.currentUserId;
    final userName = widget.currentUserName;

    if (userId == null || userId.isEmpty) {
      _showSnackBar('User information not available', Colors.orange);
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => DistrictSelectionPage(
          preSelectedDistrict: 'AllDistrict',
          currentUserId: userId,
          currentUserName: userName ?? '',
        ),
      ),
    );
  }

  // ==================== Build ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey.shade50,
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            children: [
              _buildHeader(),
              const SizedBox(height: 16),
              if (_isProcessing) _buildProcessingIndicator(),

              // ===== NEW: Find Advocate hero card =====
              _buildFindAdvocateCard(),

              const SizedBox(height: 20),
              _buildContactSection(),
              const SizedBox(height: 24),
              _buildHelpSection(),
              const SizedBox(height: 30),
            ],
          ),
        ),
      ),
    );
  }

  // ===== NEW: Find Advocate card =====
  Widget _buildFindAdvocateCard() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Container(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF00695C),
              Color(0xFF00897B),
            ],
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF00695C).withOpacity(0.25),
              blurRadius: 12,
              spreadRadius: 1,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: _openFindAdvocate,
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.18),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.location_on_rounded,
                      color: Colors.white,
                      size: 30,
                    ),
                  ),
                  const SizedBox(width: 14),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Find an Advocate Near You',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        SizedBox(height: 4),
                        Text(
                          'Browse advocates by district — start anywhere or pick yours.',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 13,
                            height: 1.3,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProcessingIndicator() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.blue[50],
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.blue[200]!),
      ),
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(Colors.blue),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Setting up group chat...',
              style: TextStyle(
                color: Colors.blue[800],
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF00695C),
            Color(0xFF00897B),
            Color(0xFF26A69A),
          ],
        ),
        borderRadius: BorderRadius.only(
          bottomLeft: Radius.circular(30),
          bottomRight: Radius.circular(30),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Talk to Our Customer Care Team',
            style: TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Get free legal advice and guidance on\nyour legal concerns. We are here to help!',
            style: TextStyle(
              color: Colors.white70,
              fontSize: 14,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: Colors.white.withOpacity(0.2),
              ),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.access_time, color: Colors.white, size: 18),
                SizedBox(width: 8),
                Text(
                  'Available Time',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                SizedBox(width: 4),
                Text(
                  '10:00 AM - 10:00 PM',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                SizedBox(width: 4),
                Text(
                  '(Everyday)',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContactSection() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 12),
            child: Text(
              'Connect With Us',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF00695C),
              ),
            ),
          ),
          _buildContactCard(
            icon: Icons.phone,
            iconColor: Colors.green,
            title: 'Phone Number',
            subtitle: '+880 1815 696208',
            action: 'Call Now',
            bgColor: const Color(0xFFE8F5E9),
            borderColor: const Color(0xFFA5D6A7),
            onTap: () => _makePhoneCall('+8801815696208'),
          ),
          _buildContactCard(
            icon: Icons.chat,
            iconColor: Colors.green,
            title: 'WhatsApp',
            subtitle: 'Chat with us on WhatsApp',
            action: 'Chat Now',
            bgColor: const Color(0xFFE8F5E9),
            borderColor: const Color(0xFFA5D6A7),
            onTap: () => _launchURL('https://wa.me/8801815696208'),
          ),
          _buildContactCard(
            icon: Icons.facebook,
            iconColor: const Color(0xFF1565C0),
            title: 'Facebook Page',
            subtitle: 'm.me/ukil.com.bd',
            action: 'Message',
            bgColor: const Color(0xFFE3F2FD),
            borderColor: const Color(0xFF90CAF9),
            onTap: () => _launchURL('https://www.facebook.com/share/1LakTv4oRP/'),
          ),
          _buildContactCard(
            icon: Icons.work,
            iconColor: const Color(0xFF1565C0),
            title: 'LinkedIn',
            subtitle: 'linkedin.com/company/ukil',
            action: 'Follow',
            bgColor: const Color(0xFFE3F2FD),
            borderColor: const Color(0xFF90CAF9),
            onTap: () => _launchURL(
                'https://www.linkedin.com/company/%E0%A6%89%E0%A6%95%E0%A6%BF%E0%A6%B2-ukil/'),
          ),
          _buildContactCard(
            icon: Icons.email,
            iconColor: const Color(0xFFE65100),
            title: 'Email Us',
            subtitle: 'support@ukil.com.bd',
            action: 'Send Email',
            bgColor: const Color(0xFFFFF3E0),
            borderColor: const Color(0xFFFFCC80),
            onTap: () => _sendEmail('support@ukil.com.bd'),
          ),
          _buildContactCard(
            icon: Icons.live_help,
            iconColor: const Color(0xFF6A1B9A),
            title: 'Live Chat',
            subtitle: 'Chat instantly with our team',
            action: 'Start Chat',
            bgColor: const Color(0xFFF3E5F5),
            borderColor: const Color(0xFFCE93D8),
            onTap: _goToLiveChat,
          ),
          // NEW contact card so users can find an advocate from the grid too
          _buildContactCard(
            icon: Icons.person_search_rounded,
            iconColor: const Color(0xFF00695C),
            title: 'Chat with district representative',
            subtitle: 'Browse representative by district',
            action: 'Explore',
            bgColor: const Color(0xFFE0F2F1),
            borderColor: const Color(0xFF80CBC4),
            onTap: _openFindAdvocate,
          ),
        ],
      ),
    );
  }

  Widget _buildContactCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    required String action,
    required Color bgColor,
    required Color borderColor,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: ListTile(
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        leading: Container(
          width: 50,
          height: 50,
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(
            icon,
            color: iconColor,
            size: 24,
          ),
        ),
        title: Text(
          title,
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: Color(0xFF00695C),
          ),
        ),
        subtitle: Text(
          subtitle,
          style: TextStyle(
            fontSize: 13,
            color: Colors.grey.shade600,
          ),
        ),
        trailing: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: iconColor.withOpacity(0.12),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Text(
            action,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: iconColor,
            ),
          ),
        ),
        onTap: onTap,
      ),
    );
  }

  Widget _buildHelpSection() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 4, bottom: 12),
            child: Text(
              'What can we help with?',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: Color(0xFF00695C),
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.grey.withOpacity(0.08),
                  spreadRadius: 1,
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Column(
              children: [
                _buildHelpItem('General legal information and guidance'),
                _buildDivider(),
                _buildHelpItem(
                    'Questions about legal rights and procedures'),
                _buildDivider(),
                _buildHelpItem('Help with documents and legal processes'),
                _buildDivider(),
                _buildHelpItem('Guide you to the right advocate if needed'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHelpItem(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          const Icon(
            Icons.check_circle,
            color: Color(0xFF00695C),
            size: 22,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 14,
                color: Colors.grey.shade800,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDivider() {
    return Divider(
      height: 0.5,
      color: Colors.grey.shade200,
      thickness: 0.5,
    );
  }
}
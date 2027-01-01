// notification_page.dart

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../CaseRelatedPages/CaseDetailsPage.dart';
import '../CaseRelatedPages/case_request_details_page.dart';
import '../QuestionPages/QuestionListPage.dart';
import '../CaseRelatedPages/case_model.dart';
import '../CaseRelatedPages/case_request.dart';
import '../CaseRelatedPages/case_request_service.dart';
import '../CaseRelatedPages/case_service.dart';
import '../ChatRelatedPages/chat_screen.dart';
import '../GroupChat/GroupChatScreen.dart';
import '../ProfilePage/SeeMyProfile.dart';
import 'notification_model.dart';
import 'notification_service.dart';

class NotificationPage extends StatefulWidget {
  const NotificationPage({super.key});

  @override
  State<NotificationPage> createState() => _NotificationPageState();
}

class _NotificationPageState extends State<NotificationPage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _fadeAnimation;

  /// Locally persisted (read / deleted) notifications for the current user.
  List<NotificationModel> _archived = [];
  bool _archiveLoaded = false;
  String? _currentUserId;

  @override
  void initState() {
    super.initState();
    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 500),
    );
    _fadeAnimation =
        Tween<double>(begin: 0, end: 1).animate(_animationController);
    _animationController.forward();

    _loadArchived();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final service =
          Provider.of<NotificationService>(context, listen: false);
      service.setContext(context);
      // connectWebSocket() is idempotent — if main.dart already opened it,
      // this returns immediately without opening a second socket.
      service.connectWebSocket().then((ok) {
        if (!ok) service.loadUnreadNotifications();
      });
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reloadIfUserChanged();
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  // ─────────────────────── archive persistence (per-user) ───────────────────────

  /// Resolves the current userId from SharedPreferences.
  Future<void> _resolveCurrentUserId() async {
    final prefs = await SharedPreferences.getInstance();
    _currentUserId = prefs.getString('userId');
  }

  String _archiveKeyFor(String userId) => 'archived_notifications_$userId';

  Future<void> _reloadIfUserChanged() async {
    final prefs = await SharedPreferences.getInstance();
    final uid = prefs.getString('userId');
    if (uid != _currentUserId) {
      _currentUserId = uid;
      if (mounted) {
        setState(() {
          _archived = [];
          _archiveLoaded = false;
        });
      }
      await _loadArchived();
    }
  }

  Future<void> _loadArchived() async {
    await _resolveCurrentUserId();
    final userId = _currentUserId;
    if (userId == null || userId.isEmpty) {
      if (mounted) {
        setState(() {
          _archived = [];
          _archiveLoaded = true;
        });
      }
      return;
    }

    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_archiveKeyFor(userId));
    if (raw == null || raw.isEmpty) {
      if (mounted) {
        setState(() {
          _archived = [];
          _archiveLoaded = true;
        });
      }
      return;
    }
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      final list = decoded
          .map((e) => NotificationModel.fromJson(e as Map<String, dynamic>))
          .toList()
        ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
      if (!mounted) return;
      setState(() {
        _archived = list;
        _archiveLoaded = true;
      });
    } catch (e) {
      debugPrint('❌ Failed to load archived notifications: $e');
      if (mounted) setState(() => _archiveLoaded = true);
    }
  }

  Future<void> _saveArchived() async {
    await _resolveCurrentUserId();
    final userId = _currentUserId;
    if (userId == null || userId.isEmpty) return;

    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(_archived.map((e) => e.toJson()).toList());
    await prefs.setString(_archiveKeyFor(userId), raw);
  }

  /// Adds [notification] to the local archive (idempotent by id) and persists.
  /// Only archives notifications that belong to the current user.
  Future<void> _archiveNotification(NotificationModel notification) async {
    await _resolveCurrentUserId();
    if (_currentUserId == null ||
        _currentUserId!.isEmpty ||
        notification.userId != _currentUserId) {
      return;
    }

    if (_archived.any((n) => n.id == notification.id)) return;

    final archivedCopy = NotificationModel(
      id: notification.id,
      userId: notification.userId,
      message: notification.message,
      isRead: true,
      timeStamp: notification.timeStamp,
      destinations: notification.destinations,
      params: notification.params,
    );
    _archived.add(archivedCopy);
    _archived.sort((a, b) => b.timeStamp.compareTo(a.timeStamp));
    await _saveArchived();
    if (mounted) setState(() {});
  }

  Future<void> _clearArchived() async {
    await _resolveCurrentUserId();
    final userId = _currentUserId;
    setState(() => _archived = []);
    if (userId == null || userId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_archiveKeyFor(userId));
  }

  // ─────────────────────── split list ───────────────────────

  /// Returns {unread: [...], read: [...]} — both sorted by timeStamp desc.
  /// Live notifications override archived copies with the same id.
  Map<String, List<NotificationModel>> _splitList(
      NotificationService service) {
    final byId = <String, NotificationModel>{};

    // Archived first (older / already handled).
    for (final n in _archived) {
      byId[n.id] = n;
    }
    // Live notifications override archived copies with the same id.
    for (final n in service.notifications) {
      byId[n.id] = n;
    }

    final all = byId.values.toList()
      ..sort((a, b) => b.timeStamp.compareTo(a.timeStamp));

    final unread = <NotificationModel>[];
    final read = <NotificationModel>[];
    for (final n in all) {
      if (n.isRead) {
        read.add(n);
      } else {
        unread.add(n);
      }
    }
    return {'unread': unread, 'read': read};
  }

  // ─────────────────────── time formatting ───────────────────────

  String _formatTime(DateTime timestamp) {
    final diff = DateTime.now().difference(timestamp);
    if (diff.inDays > 7) return '${diff.inDays ~/ 7}w ago';
    if (diff.inDays > 0) return '${diff.inDays}d ago';
    if (diff.inHours > 0) return '${diff.inHours}h ago';
    if (diff.inMinutes > 0) return '${diff.inMinutes}m ago';
    return 'Just now';
  }

  // ─────────────────────── navigation ───────────────────────

  Future<void> _handleNotificationTap(
    NotificationService service,
    NotificationModel notification,
  ) async {
    // Archive first so the notification is never lost, even if DB call fails.
    await _archiveNotification(notification);

    // If it is already read (e.g. came from archive), just navigate.
    if (!notification.isRead) {
      await service.markAsRead(notification.id);
    }

    final destinations = notification.destinations;
    if (destinations.isEmpty) return;
    if (!mounted) return;

    final className = destinations.last;
    final params = notification.params;

    if (className == 'SeeMyProfile' || className == 'ProfilePage') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const SeeMyProfile()),
      );
    } else if (className == 'CaseDetailsPage') {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      final caseId = params['caseId'];
      if (token == null || caseId == null) return;
      try {
        final CaseModel caseModel =
            await CaseService(token).findById(caseId);
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CaseDetailsPage(
              caseModel: caseModel,
              userId: caseModel.userId,
              onDeleted: () => setState(() {}),
            ),
          ),
        );
      } catch (e) {
        debugPrint('❌ Failed to open case: $e');
      }
    } else if (className == 'ChatScreen') {
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => ChatScreen(
            currentUser: params['currentUser'],
            otherUser: params['otherUser'],
            myName: params['myName'],
            othersName: params['othersName'],
          ),
        ),
      );
    } else if (className == 'GroupChatScreen') {
      final groupId = params['groupId'];
      final groupName = params['groupName'];
      final currentUserId = params['currentUserId'];
      final currentUserName = params['currentUserName'];
      if (groupId == null || currentUserId == null) return;
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => GroupChatScreen(
            groupId: groupId,
            groupName: groupName ?? 'Group',
            currentUserId: currentUserId,
            currentUserName: currentUserName ?? '',
            isAdmin: false,
          ),
        ),
      );
    } else if(className == 'CaseRequestDetailsPage') {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token');
      final caseId = params['caseId'];
      if (token == null || caseId == null) return;
      try {
        final CaseRequest? caseModel =
            await CaseRequestService().get(caseId);
        if (!mounted) return;
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CaseRequestDetailsPage(
              caseRequest: caseModel!,
            ),
          ),
        );
      } catch (e) {
        debugPrint('❌ Failed to open case: $e');
      }  

    } else if(className == 'QuestionTypesPage') {

      String questionType = params['questionsTypes'] ?? '';
      Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => QuestionListPage(
              type: questionType
            ),
          ),
        );

    }
  }

  Future<void> _handleDismiss(
    NotificationService service,
    NotificationModel notification,
  ) async {
    // Archive before deleting from DB so it is never lost.
    await _archiveNotification(notification);
    await service.deleteNotification(notification.id);
  }

  // ─────────────────────── tile builder ───────────────────────

  Widget _sectionHeader(String title) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Colors.grey.shade700,
          ),
        ),
      );

  Widget _buildTile(
    NotificationService service,
    NotificationModel notification, {
    required int index,
    required bool isArchived,
  }) {
    return FadeTransition(
      opacity: _fadeAnimation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(CurvedAnimation(
          parent: _animationController,
          curve: Interval(
            (index * 0.05).clamp(0.0, 1.0),
            1.0,
            curve: Curves.easeOut,
          ),
        )),
        child: Dismissible(
          key: Key(notification.id),
          direction: DismissDirection.endToStart,
          background: Container(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.red,
              borderRadius: BorderRadius.circular(12),
            ),
            alignment: Alignment.centerRight,
            padding: const EdgeInsets.only(right: 20),
            child: const Icon(Icons.delete, color: Colors.white, size: 28),
          ),
          onDismissed: (_) => _handleDismiss(service, notification),
          child: Card(
            margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: CircleAvatar(
                backgroundColor: notification.isRead
                    ? Colors.grey.shade200
                    : Colors.green.shade100,
                child: Icon(
                  Icons.notifications_active,
                  color: notification.isRead
                      ? Colors.grey.shade600
                      : Colors.green.shade700,
                ),
              ),
              title: Text(
                notification.message,
                style: TextStyle(
                  fontWeight: notification.isRead
                      ? FontWeight.normal
                      : FontWeight.bold,
                  fontSize: 15,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Text(
                      _formatTime(notification.timeStamp),
                      style:
                          TextStyle(fontSize: 12, color: Colors.grey[600]),
                    ),
                    if (isArchived) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade300,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Archived',
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.grey.shade700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              trailing: notification.isRead
                  ? null
                  : Container(
                      decoration: const BoxDecoration(
                        color: Colors.green,
                        shape: BoxShape.circle,
                      ),
                      child: IconButton(
                        icon: const Icon(
                          Icons.check,
                          color: Colors.white,
                          size: 18,
                        ),
                        onPressed: () =>
                            _handleNotificationTap(service, notification),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ),
              onTap: () => _handleNotificationTap(service, notification),
            ),
          ),
        ),
      ),
    );
  }

  // ─────────────────────── build ───────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        backgroundColor: Colors.green,
        elevation: 0,
        centerTitle: true,
        actions: [
          Consumer<NotificationService>(
            builder: (context, service, _) => Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: service.isConnected
                          ? Colors.lightGreenAccent
                          : Colors.redAccent,
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    service.isConnected ? 'Live' : 'Offline',
                    style: const TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
          if (_archived.isNotEmpty)
            IconButton(
              tooltip: 'Clear archived',
              icon: const Icon(Icons.delete_sweep),
              onPressed: () async {
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    title: const Text('Clear archived notifications?'),
                    content: const Text(
                      'This will permanently remove all locally stored old notifications for this account.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('Cancel'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                );
                if (confirm == true) await _clearArchived();
              },
            ),
        ],
      ),
      body: Consumer<NotificationService>(
        builder: (context, service, _) {
          final split = _splitList(service);
          final unread = split['unread']!;
          final read = split['read']!;
          final hasAny = unread.isNotEmpty || read.isNotEmpty;

          final isLoading =
              (service.isLoading || !_archiveLoaded) && !hasAny;

          if (isLoading) {
            return const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircularProgressIndicator(
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.green),
                  ),
                  SizedBox(height: 16),
                  Text('Loading notifications...'),
                ],
              ),
            );
          }

          if (!hasAny) {
            return RefreshIndicator(
              onRefresh: () => service.loadUnreadNotifications(),
              color: Colors.green,
              child: ListView(
                children: [
                  const SizedBox(height: 120),
                  Icon(Icons.notifications_none,
                      size: 80, color: Colors.grey[400]),
                  const SizedBox(height: 16),
                  Center(
                    child: Text(
                      'No notifications',
                      style:
                          TextStyle(fontSize: 18, color: Colors.grey[600]),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Center(
                    child: Text(
                      'New notifications will appear here',
                      style:
                          TextStyle(fontSize: 14, color: Colors.grey[500]),
                    ),
                  ),
                ],
              ),
            );
          }

          return RefreshIndicator(
            onRefresh: () => service.loadUnreadNotifications(),
            color: Colors.green,
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 8),
              children: [
                if (unread.isNotEmpty) ...[
                  _sectionHeader('New Notifications (${unread.length})'),
                  ...List.generate(unread.length, (i) {
                    final n = unread[i];
                    final isArchived =
                        _archived.any((a) => a.id == n.id) &&
                            !service.notifications.any((s) => s.id == n.id);
                    return _buildTile(
                      service,
                      n,
                      index: i,
                      isArchived: isArchived,
                    );
                  }),
                ],
                if (read.isNotEmpty) ...[
                  _sectionHeader('Old Notifications (${read.length})'),
                  ...List.generate(read.length, (i) {
                    final n = read[i];
                    final isArchived =
                        _archived.any((a) => a.id == n.id) &&
                            !service.notifications.any((s) => s.id == n.id);
                    return _buildTile(
                      service,
                      n,
                      index: unread.length + i,
                      isArchived: isArchived,
                    );
                  }),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
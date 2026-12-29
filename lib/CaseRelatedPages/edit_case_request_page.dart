import 'dart:convert';
import 'dart:math';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_fonts/google_fonts.dart';
import '../Utils/BaseURL.dart' as BASE_URL;
import './case_request.dart';
import './case_request_service.dart';
import '../Utils/AdvocateSpeciality.dart';
import 'CaseRequestAttachmentViewer.dart';
import '../PageTransition.dart';

class EditCaseRequestPage extends StatefulWidget {
  final CaseRequest caseRequest;

  const EditCaseRequestPage({super.key, required this.caseRequest});

  @override
  State<EditCaseRequestPage> createState() => _EditCaseRequestPageState();
}

class _EditCaseRequestPageState extends State<EditCaseRequestPage> {
  final _formKey = GlobalKey<FormState>();
  final nameCtrl = TextEditingController();
  bool loading = false;
  late AdvocateSpeciality selectedType;
  late List<String> existingAttachments;
  final List<PlatformFile> newFiles = [];

  // Existing advocate (read-only on this page)
  String? _requestedAdvocateId;
  String? _requestedAdvocateName;
  bool _advocateNameLoading = false;

  final service = CaseRequestService();

  final List<PageTransitionType> _friendlyAnimations =
      AnimatedRoute.getCompanySafeAnimations();

  PageTransitionType _getRandomAnimation() {
    final random = Random().nextInt(_friendlyAnimations.length);
    return _friendlyAnimations[random];
  }

  @override
  void initState() {
    super.initState();
    nameCtrl.text = widget.caseRequest.caseName;
    selectedType = widget.caseRequest.caseType;
    existingAttachments = List.from(widget.caseRequest.attachmentId);

    _requestedAdvocateId = widget.caseRequest.requestedAdvocateId;
    if (_requestedAdvocateId != null && _requestedAdvocateId!.isNotEmpty) {
      _loadAdvocateName(_requestedAdvocateId!);
    }
  }

  @override
  void dispose() {
    nameCtrl.dispose();
    super.dispose();
  }

  // ============================================================
  // Resolve the advocate's display name from the advocate id.
  // /advocate/{id} -> userId -> /user/search?userId= -> name
  // ============================================================
  Future<void> _loadAdvocateName(String advocateId) async {
    if (!mounted) return;
    setState(() => _advocateNameLoading = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token') ?? '';

      final resp = await http.get(
        Uri.parse("${BASE_URL.Urls().baseURL}advocate/$advocateId"),
        headers: {
          "content-type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      if (resp.statusCode != 200) {
        debugPrint("advocate/$advocateId -> ${resp.statusCode}");
        if (mounted) {
          setState(() {
            _requestedAdvocateName = null;
            _advocateNameLoading = false;
          });
        }
        return;
      }

      final body = jsonDecode(resp.body);

      // Prefer name/fullName if the advocate object already carries it.
      String? name = (body["fullName"] ?? body["name"])?.toString();

      // Otherwise look up the user record.
      if ((name == null || name.trim().isEmpty) && body["userId"] != null) {
        final userResp = await http.get(
          Uri.parse(
              "${BASE_URL.Urls().baseURL}user/search?userId=${body["userId"]}"),
          headers: {
            "content-type": "application/json",
            "Authorization": "Bearer $token",
          },
        );
        if (userResp.statusCode == 200) {
          final user = jsonDecode(userResp.body);
          name = (user["fullName"] ?? user["name"])?.toString();
        }
      }

      if (!mounted) return;
      setState(() {
        _requestedAdvocateName =
            (name != null && name.trim().isNotEmpty) ? name.trim() : null;
        _advocateNameLoading = false;
      });
    } catch (e, st) {
      debugPrint("_loadAdvocateName error: $e\n$st");
      if (mounted) {
        setState(() {
          _requestedAdvocateName = null;
          _advocateNameLoading = false;
        });
      }
    }
  }

  Future<void> pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
    );

    if (result != null && mounted) {
      setState(() {
        newFiles.addAll(result.files);
      });
    }
  }

  Future<void> deleteExistingAttachment(String id) async {
    final ok = await service.deleteAttachment(id);
    if (ok && mounted) {
      setState(() {
        existingAttachments.remove(id);
      });
    }
  }

  Future<void> update() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => loading = true);

    final ok = await service.updateCaseRequest(
      caseRequestId: widget.caseRequest.id,
      caseName: nameCtrl.text.trim(),
      caseType: selectedType.apiValue,
      userId: widget.caseRequest.userId,
      existingFiles: existingAttachments,
      files: newFiles,
      // Re-send the existing advocate so the backend keeps it.
      // (Service must accept requestedAdvocateId as an optional parameter.)
      requestedAdvocateId: _requestedAdvocateId,
    );

    if (mounted) {
      setState(() => loading = false);
    }

    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Case updated successfully",
            style: GoogleFonts.inter(),
          ),
          backgroundColor: Colors.green,
          behavior: SnackBarBehavior.floating,
        ),
      );
      Navigator.pop(context, true);
    }
  }

  Future<void> _viewAttachment(String attachmentId) async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    String jwtToken = prefs.getString('jwt_token') ?? '';

    await NavigationHelper.push(
      context,
      CaseRequestAttachmentViewer(
        attachmentId: attachmentId,
        jwtToken: jwtToken,
      ),
      transitionType: _getRandomAnimation(),
      duration: const Duration(milliseconds: 400),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: Text(
          "Edit Case Request",
          style: GoogleFonts.inter(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: Colors.white,
          ),
        ),
        backgroundColor: const Color(0xFF1A237E),
        elevation: 0,
        centerTitle: false,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              physics: const BouncingScrollPhysics(),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header Section
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Color(0xFF1A237E),
                            Color(0xFF283593),
                            Color(0xFF3949AB),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.white.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              selectedType.icon,
                              color: Colors.white,
                              size: 28,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            "Edit Case",
                            style: GoogleFonts.inter(
                              fontSize: 24,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            "Update your case details",
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              color: Colors.white.withOpacity(0.9),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Case Description
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: _cardDecoration(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.description,
                                  size: 18, color: Colors.purple),
                              const SizedBox(width: 8),
                              Text(
                                "Case Description",
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.grey[700],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: nameCtrl,
                            style: GoogleFonts.inter(fontSize: 16),
                            minLines: 5,
                            maxLines: 10,
                            keyboardType: TextInputType.multiline,
                            textAlignVertical: TextAlignVertical.top,
                            decoration: InputDecoration(
                              labelText: "Description",
                              labelStyle: GoogleFonts.inter(
                                color: Colors.purple,
                                fontWeight: FontWeight.w500,
                              ),
                              hintText:
                                  "Describe your case in detail (parties, dates, facts, what help you need)...",
                              hintStyle:
                                  GoogleFonts.inter(color: Colors.grey[400]),
                              alignLabelWithHint: true,
                              filled: true,
                              fillColor: Colors.grey[50],
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide:
                                    BorderSide(color: Colors.grey[300]!),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide:
                                    BorderSide(color: Colors.grey[300]!),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: Colors.purple, width: 1.6),
                              ),
                              errorBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: Colors.red, width: 1.2),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 14),
                            ),
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) {
                                return "Case description is required";
                              }
                              if (v.trim().length < 10) {
                                return "Please write at least 10 characters";
                              }
                              return null;
                            },
                          ),
                          const SizedBox(height: 6),
                          Text(
                            "Be specific — this helps the advocate understand your case faster.",
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: Colors.grey[500],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Case Type
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: _cardDecoration(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.category,
                                  size: 18, color: Colors.purple),
                              const SizedBox(width: 8),
                              Text(
                                "Case Type",
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.grey[700],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          DropdownButtonFormField<AdvocateSpeciality>(
                            value: selectedType,
                            isExpanded: true,
                            decoration: InputDecoration(
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide:
                                    BorderSide(color: Colors.grey[300]!),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide:
                                    BorderSide(color: Colors.grey[300]!),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: const BorderSide(
                                    color: Colors.purple, width: 1.6),
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                            ),
                            items: AdvocateSpeciality.values.map((type) {
                              return DropdownMenuItem(
                                value: type,
                                child: Row(
                                  children: [
                                    Icon(type.icon,
                                        size: 20, color: Colors.purple),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        type.label,
                                        style: GoogleFonts.inter(fontSize: 14),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                            onChanged: (newValue) {
                              if (newValue != null) {
                                setState(() {
                                  selectedType = newValue;
                                });
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // ================= REQUESTED ADVOCATE (read-only) =================
                    if (_requestedAdvocateId != null &&
                        _requestedAdvocateId!.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: _cardDecoration(),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const Icon(Icons.people,
                                    size: 18, color: Colors.purple),
                                const SizedBox(width: 8),
                                Text(
                                  "Requested Advocate",
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.grey[700],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(14),
                              decoration: BoxDecoration(
                                color: Colors.grey[50],
                                borderRadius: BorderRadius.circular(12),
                                border:
                                    Border.all(color: Colors.grey[300]!),
                              ),
                              child: Row(
                                children: [
                                  CircleAvatar(
                                    radius: 18,
                                    backgroundColor:
                                        Colors.purple.withOpacity(0.12),
                                    child: _advocateNameLoading
                                        ? const SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.purple,
                                            ),
                                          )
                                        : Text(
                                            (_requestedAdvocateName ??
                                                    "A")
                                                .substring(0, 1)
                                                .toUpperCase(),
                                            style: GoogleFonts.inter(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: Colors.purple,
                                            ),
                                          ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(
                                      _advocateNameLoading
                                          ? "Loading..."
                                          : (_requestedAdvocateName ??
                                              "Advocate"),
                                      style: GoogleFonts.inter(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.grey[800],
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Icon(Icons.lock_outline,
                                      size: 18, color: Colors.grey[500]),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Icon(Icons.info_outline,
                                    size: 14, color: Colors.grey[500]),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    "The requested advocate cannot be changed after the case is created.",
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: Colors.grey[500],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    if (_requestedAdvocateId != null &&
                        _requestedAdvocateId!.isNotEmpty)
                      const SizedBox(height: 16),

                    // Existing Attachments
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: _cardDecoration(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.attach_file,
                                  size: 18, color: Colors.purple),
                              const SizedBox(width: 8),
                              Text(
                                "Existing Attachments",
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.grey[700],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (existingAttachments.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(20),
                              child: Center(
                                child: Text(
                                  "No existing attachments",
                                  style: GoogleFonts.inter(
                                    fontSize: 14,
                                    color: Colors.grey[500],
                                  ),
                                ),
                              ),
                            )
                          else
                            ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: existingAttachments.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, index) {
                                final id = existingAttachments[index];
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.grey[50],
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      InkWell(
                                        onTap: () => _viewAttachment(id),
                                        borderRadius:
                                            BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(
                                            color:
                                                Colors.purple.withOpacity(0.1),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: const Icon(
                                            Icons.insert_drive_file,
                                            color: Colors.purple,
                                            size: 18,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: InkWell(
                                          onTap: () => _viewAttachment(id),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                "Attachment ${id.substring(0, id.length > 8 ? 8 : id.length)}...",
                                                style: GoogleFonts.inter(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w500,
                                                  color: Colors.grey[800],
                                                ),
                                              ),
                                              Text(
                                                "Tap to view",
                                                style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  color: Colors.purple,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete,
                                            color: Colors.red, size: 20),
                                        onPressed: () =>
                                            deleteExistingAttachment(id),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // New Files
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: _cardDecoration(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Icon(Icons.add_circle,
                                  size: 18, color: Colors.purple),
                              const SizedBox(width: 8),
                              Text(
                                "Add New Files",
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.grey[700],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ElevatedButton.icon(
                            onPressed: pickFiles,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text("Add Files"),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Colors.purple,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                          if (newFiles.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            ListView.separated(
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              itemCount: newFiles.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, index) {
                                final file = newFiles[index];
                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: Colors.grey[50],
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color:
                                              Colors.green.withOpacity(0.1),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: const Icon(
                                          Icons.insert_drive_file,
                                          color: Colors.green,
                                          size: 18,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          file.name,
                                          style: GoogleFonts.inter(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w500,
                                            color: Colors.grey[800],
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.close,
                                            color: Colors.red, size: 20),
                                        onPressed: () {
                                          setState(() {
                                            newFiles.removeAt(index);
                                          });
                                        },
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Update Button
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: update,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF1A237E),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.update, size: 20),
                            const SizedBox(width: 8),
                            Text(
                              "Update Case Request",
                              style: GoogleFonts.inter(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                ),
              ),
            ),
    );
  }

  BoxDecoration _cardDecoration() {
    return BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: [
        BoxShadow(
          color: Colors.grey.withOpacity(0.08),
          blurRadius: 8,
          offset: const Offset(0, 2),
        ),
      ],
    );
  }
}
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:http/http.dart' as http;
import 'package:advocatechai/Utils/BaseURL.dart' as BASE_URL;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:google_fonts/google_fonts.dart';
import '../AdvocatePages/AdvocateDetailsModel.dart';
import '../Utils/AdvocateSpeciality.dart';
import '../PageTransition.dart';

class AddCaseRequestPage extends StatefulWidget {
  final String userId;
  final String? specialRequestedAdvocate;

  const AddCaseRequestPage({
    super.key,
    required this.userId,
    this.specialRequestedAdvocate,
  });

  @override
  State<AddCaseRequestPage> createState() => _AddCaseRequestPageState();
}

class _AddCaseRequestPageState extends State<AddCaseRequestPage> {
  final TextEditingController caseNameController = TextEditingController();
  List<PlatformFile> selectedFiles = [];
  List<AdvocateDetailsModel> advocates = [];
  List<String> nameOfAdvocates = [];
  bool advocateLoading = false;
  var requestedAdvocateId;
  bool loading = false;
  AdvocateSpeciality? selectedCaseType;

  final List<PageTransitionType> _friendlyAnimations =
      AnimatedRoute.getCompanySafeAnimations();

  PageTransitionType _getRandomAnimation() {
    final random = Random().nextInt(_friendlyAnimations.length);
    return _friendlyAnimations[random];
  }

  Future<void> pickFiles() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
    );

    if (result != null && mounted) {
      setState(() {
        selectedFiles = result.files;
      });
    }
  }

  void removeFile(int index) {
    setState(() {
      selectedFiles.removeAt(index);
    });
  }

  Future<String> getNameFromUser(String? userId) async {
    SharedPreferences prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token') ?? '';

    final url = "${BASE_URL.Urls().baseURL}user/search?userId=$userId";

    final response = await http.get(
      Uri.parse(url),
      headers: {
        "content-type": "application/json",
        "Authorization": "Bearer $token",
      },
    );

    if (response.statusCode == 200) {
      final body = jsonDecode(response.body);
      return body["name"] ?? "";
    }
    return "";
  }

  @override
  void initState() {
    super.initState();
    requestedAdvocateId = widget.specialRequestedAdvocate;
    // No case type selected yet → do not fetch advocates.
  }

  @override
  void dispose() {
    caseNameController.dispose();
    super.dispose();
  }

  // ============================================================
  // Load advocates filtered by the selected case type.
  // Calls: GET /api/advocate/search/speciality/{speciality}
  // ============================================================
  Future<void> getAdvocatesBySpeciality(AdvocateSpeciality type) async {
    if (!mounted) return;
    setState(() {
      advocateLoading = true;
      advocates = [];
      nameOfAdvocates = [];
    });

    try {
      final uri = Uri.parse(
          "${BASE_URL.Urls().baseURL}advocate/search/speciality/${type.apiValue}");

      SharedPreferences prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token') ?? '';

      final response = await http.get(
        uri,
        headers: {
          "content-type": "application/json",
          "Authorization": "Bearer $token",
        },
      );

      debugPrint("search/speciality/${type.apiValue} -> ${response.statusCode}");
      debugPrint("body=${response.body}");

      if (response.statusCode != 200) {
        if (mounted) setState(() => advocateLoading = false);
        return;
      }

      final decoded = jsonDecode(response.body);
      final List<dynamic> list = decoded is List
          ? decoded
          : (decoded["advocates"] ??
              decoded["content"] ??
              decoded["data"] ??
              []) as List<dynamic>;

      final List<AdvocateDetailsModel> loadedAdvocates = [];
      final List<String> loadedNames = [];

      for (final item in list) {
        try {
          final map = Map<String, dynamic>.from(item as Map);
          map['gender'] = null; // model expects Gender?, JSON gives String

          final advocate = AdvocateDetailsModel.fromJson(map);
          loadedAdvocates.add(advocate);

          String name = (advocate.fullName ?? advocate.name ?? "").trim();
          if (name.isEmpty && advocate.userId != null) {
            name = await getNameFromUser(advocate.userId);
          }
          loadedNames.add(name.isEmpty ? "Advocate" : name);
        } catch (e, st) {
          debugPrint("Skipping malformed advocate item: $e\n$st\nitem=$item");
        }
      }

      if (!mounted) return;

      // If the previously selected advocate is not in the new filtered list,
      // clear the selection.
      final stillExists =
          loadedAdvocates.any((a) => a.id == requestedAdvocateId);
      setState(() {
        advocates = loadedAdvocates;
        nameOfAdvocates = loadedNames;
        advocateLoading = false;
        if (!stillExists) {
          requestedAdvocateId = null;
        }
      });
    } catch (e, st) {
      debugPrint("Error loading advocates by speciality: $e\n$st");
      if (mounted) {
        setState(() {
          advocates = [];
          nameOfAdvocates = [];
          advocateLoading = false;
        });
      }
    }
  }

  Future<void> submitCaseRequest() async {
    if (caseNameController.text.trim().isEmpty || selectedCaseType == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            "Please fill all required fields",
            style: GoogleFonts.inter(),
          ),
          backgroundColor: Colors.red,
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => loading = true);

    try {
      final uri = Uri.parse("${BASE_URL.Urls().baseURL}case-request/add");
      final request = http.MultipartRequest("POST", uri);

      request.fields["caseName"] = caseNameController.text.trim();
      request.fields["caseType"] = selectedCaseType!.apiValue;
      request.fields["userId"] = widget.userId;

      if (requestedAdvocateId != null) {
        request.fields["requestedAdvocateId"] = requestedAdvocateId;
      }

      for (var file in selectedFiles) {
        if (file.bytes != null) {
          request.files.add(
            http.MultipartFile.fromBytes(
              "files",
              file.bytes!,
              filename: file.name,
            ),
          );
        } else if (file.path != null) {
          request.files.add(
            await http.MultipartFile.fromPath("files", file.path!),
          );
        }
      }

      SharedPreferences prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('jwt_token') ?? '';
      request.headers["Authorization"] = "Bearer $token";

      final response = await request.send();
      final responseBody = await response.stream.bytesToString();

      if (response.statusCode == 200) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                "Case request submitted successfully",
                style: GoogleFonts.inter(),
              ),
              backgroundColor: Colors.green,
              behavior: SnackBarBehavior.floating,
            ),
          );
          Navigator.pop(context, true);
        }
      } else {
        throw Exception(responseBody);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Error: ${e.toString()}", style: GoogleFonts.inter()),
            backgroundColor: Colors.red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => loading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey[50],
      appBar: AppBar(
        title: Text(
          "Add Case Request",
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
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Banner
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
                    child: const Icon(
                      Icons.add_circle_outline,
                      color: Colors.white,
                      size: 28,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    "New Case Request",
                    style: GoogleFonts.inter(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    "Submit your case details",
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
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.purple.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.description,
                            size: 18, color: Colors.purple),
                      ),
                      const SizedBox(width: 10),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            "Case Description",
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: Colors.grey[800],
                            ),
                          ),
                          Text(
                            "Describe your case clearly",
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: Colors.grey[500],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  TextFormField(
                    controller: caseNameController,
                    style: GoogleFonts.inter(fontSize: 16, height: 1.5),
                    minLines: 6,
                    maxLines: 12,
                    keyboardType: TextInputType.multiline,
                    textAlignVertical: TextAlignVertical.top,
                    decoration: InputDecoration(
                      labelText: "Description",
                      labelStyle: GoogleFonts.inter(
                        color: Colors.purple,
                        fontWeight: FontWeight.w500,
                      ),
                      alignLabelWithHint: true,
                      hintText:
                          "Example:\n• Parties involved\n• Key dates and events\n• What outcome you want\n• Any court or case number",
                      hintStyle: GoogleFonts.inter(
                        color: Colors.grey[400],
                        height: 1.5,
                      ),
                      filled: true,
                      fillColor: Colors.grey[50],
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide: const BorderSide(
                            color: Colors.purple, width: 1.6),
                      ),
                      errorBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                        borderSide:
                            const BorderSide(color: Colors.red, width: 1.2),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 16),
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
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Icon(Icons.info_outline,
                          size: 14, color: Colors.grey[500]),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          "Be specific — this helps the advocate understand your case faster.",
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
            const SizedBox(height: 16),

            // Case Type — triggers speciality-filtered advocate fetch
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
                    value: selectedCaseType,
                    isExpanded: true,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.grey[300]!),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Colors.purple),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    items: AdvocateSpeciality.values.map((type) {
                      return DropdownMenuItem(
                        value: type,
                        child: Row(
                          children: [
                            Icon(type.icon, size: 20, color: Colors.purple),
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
                    onChanged: (value) {
                      if (value == null) return;
                      setState(() {
                        selectedCaseType = value;
                      });
                      // Fetch specialists for the selected case type
                      getAdvocatesBySpeciality(value);
                    },
                    validator: (v) =>
                        v == null ? "Please select case type" : null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Select Advocate Card — only shown when no pre-requested advocate
            if (widget.specialRequestedAdvocate == null)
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
                          "Select Advocate",
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.grey[700],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (selectedCaseType == null)
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Center(
                          child: Text(
                            "Select a case type first to see matching advocates",
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: Colors.grey[500],
                            ),
                          ),
                        ),
                      )
                    else if (advocateLoading)
                      const Center(
                        child: Padding(
                          padding: EdgeInsets.all(20),
                          child: CircularProgressIndicator(),
                        ),
                      )
                    else if (advocates.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Center(
                          child: Text(
                            "No specialists available for ${selectedCaseType!.label}",
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              color: Colors.grey[500],
                            ),
                          ),
                        ),
                      )
                    else
                      DropdownButtonFormField<String?>(
                        value: advocates.any((a) => a.id == requestedAdvocateId)
                            ? requestedAdvocateId
                            : null,
                        isExpanded: true,
                        decoration: InputDecoration(
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: Colors.grey[300]!),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: Colors.grey[300]!),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(color: Colors.purple),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                        ),
                        items: advocates.asMap().entries.map((e) {
                          final advocate = e.value;
                          final rawName = nameOfAdvocates[e.key];
                          final displayName =
                              rawName.isEmpty ? "Advocate" : rawName;
                          final initial =
                              displayName.substring(0, 1).toUpperCase();

                          return DropdownMenuItem<String?>(
                            value: advocate.id,
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 14,
                                  backgroundColor:
                                      Colors.purple.withOpacity(0.1),
                                  child: Text(
                                    initial,
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.purple,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    displayName,
                                    style: GoogleFonts.inter(fontSize: 14),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (v) {
                          setState(() => requestedAdvocateId = v);
                        },
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 16),

            // Attachments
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
                        "Attachments",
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
                  if (selectedFiles.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    ListView.separated(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: selectedFiles.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, index) {
                        final file = selectedFiles[index];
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
                                  color: Colors.green.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(8),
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
                                onPressed: () => removeFile(index),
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

            // Submit Button
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: loading ? null : submitCaseRequest,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF1A237E),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: loading
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          color: Colors.white,
                          strokeWidth: 2,
                        ),
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.send, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            "Submit Case Request",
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
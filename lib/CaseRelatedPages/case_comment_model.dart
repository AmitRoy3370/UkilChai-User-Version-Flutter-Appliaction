class CaseComment {
  final String? id;
  final String caseId;
  final String comment;
  final String userId;
  final DateTime sendingTime;

  CaseComment({
    this.id,
    required this.caseId,
    required this.comment,
    required this.userId,
    required this.sendingTime,
  });

  factory CaseComment.fromJson(Map<String, dynamic> json) {
    return CaseComment(
      id: json['id']?.toString(),
      caseId: json['caseId'] ?? '',
      comment: json['comment'] ?? '',
      userId: json['userId'] ?? '',
      sendingTime: json['sendingTime'] != null
          ? DateTime.parse(json['sendingTime'])
          : DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() => {
        if (id != null) 'id': id,
        'caseId': caseId,
        'comment': comment,
        'userId': userId,
        'sendingTime': sendingTime.toIso8601String(),
      };
}
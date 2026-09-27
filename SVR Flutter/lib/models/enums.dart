/// String-literal unions from `src/types/database.ts`. `UserRole` lives in `profile.dart`.
/// Plain enums serialise with `.name`; enums whose TS literal contains `_` carry an explicit `value`.
library;

enum AttendanceStatus {
  present,
  absent,
  late;

  static AttendanceStatus? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

enum ExamCategory {
  tuition,
  school;

  static ExamCategory? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

enum TestPaperType {
  hometest,
  tuition;

  static TestPaperType? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

enum SubmissionStatus {
  pending,
  submitted,
  reviewed,
  late;

  static SubmissionStatus? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

enum PaymentStatus {
  pending,
  paid,
  failed,
  refunded;

  static PaymentStatus? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

enum ExportStatus {
  pending,
  processing,
  completed,
  failed;

  static ExportStatus? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

/// `homework.homework_type`
enum HomeworkType {
  study,
  write;

  static HomeworkType? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

/// `doubts.status`
enum DoubtStatus {
  open,
  resolved;

  static DoubtStatus? parse(String? s) {
    for (final v in values) {
      if (v.name == s) return v;
    }
    return null;
  }
}

enum PaymentEventType {
  created('created'),
  paid('paid'),
  overdue('overdue'),
  waived('waived'),
  refunded('refunded'),
  graceExtended('grace_extended');

  const PaymentEventType(this.value);
  final String value;

  static PaymentEventType? parse(String? s) {
    for (final v in values) {
      if (v.value == s) return v;
    }
    return null;
  }
}

enum FileEntityType {
  homework('homework'),
  homeworkSubmission('homework_submission'),
  testPaper('test_paper'),
  testSubmission('test_submission'),
  chatAttachment('chat_attachment'),
  avatar('avatar');

  const FileEntityType(this.value);
  final String value;

  static FileEntityType? parse(String? s) {
    for (final v in values) {
      if (v.value == s) return v;
    }
    return null;
  }
}

/// `FILE_SIZE_LIMITS` (bytes)
const Map<FileEntityType, int> fileSizeLimits = {
  FileEntityType.homework: 10 * 1024 * 1024,
  FileEntityType.homeworkSubmission: 10 * 1024 * 1024,
  FileEntityType.testPaper: 20 * 1024 * 1024,
  FileEntityType.testSubmission: 15 * 1024 * 1024,
  FileEntityType.chatAttachment: 5 * 1024 * 1024,
  FileEntityType.avatar: 2 * 1024 * 1024,
};

/// `ALLOWED_EXTENSIONS`
const Map<FileEntityType, List<String>> allowedExtensions = {
  FileEntityType.homework: ['pdf', 'doc', 'docx'],
  FileEntityType.homeworkSubmission: ['pdf', 'doc', 'docx', 'jpg', 'jpeg', 'png'],
  FileEntityType.testPaper: ['pdf'],
  FileEntityType.testSubmission: ['pdf', 'jpg', 'jpeg', 'png'],
  FileEntityType.chatAttachment: ['pdf', 'jpg', 'jpeg', 'png', 'doc', 'docx'],
  FileEntityType.avatar: ['jpg', 'jpeg', 'png', 'webp'],
};

/// `MAX_FILES_PER_ENTITY`
const Map<FileEntityType, int> maxFilesPerEntity = {
  FileEntityType.homework: 1,
  FileEntityType.homeworkSubmission: 3,
  FileEntityType.testPaper: 1,
  FileEntityType.testSubmission: 5,
  FileEntityType.chatAttachment: 1,
  FileEntityType.avatar: 1,
};

import '../core/storage.dart';

/// Non-sensitive hint for quick sibling/account switching on a shared family device.
/// Never stores passwords, tokens, or session secrets (PR-004).
class SavedAccountHint {
  final String email;
  final String label;
  const SavedAccountHint({required this.email, required this.label});

  factory SavedAccountHint.fromJson(Map<String, dynamic> j) => SavedAccountHint(
        email: (j['email'] ?? '').toString().trim().toLowerCase(),
        label: (j['label'] ?? '').toString().trim(),
      );

  Map<String, dynamic> toJson() => {'email': email, 'label': label};
}

const _savedAccountsKey = 'svr:saved-account-emails';
const maxSavedAccounts = 5;

/// Pure list helper: dedupes by lowercase email, puts the newest first, caps at [maxSavedAccounts].
List<SavedAccountHint> upsertSavedAccountList(
  List<SavedAccountHint> existing,
  String email, {
  String? label,
}) {
  final cleanEmail = email.trim().toLowerCase();
  if (cleanEmail.isEmpty || !cleanEmail.contains('@')) return existing;
  final cleanLabel = (label ?? '').trim();
  final next = <SavedAccountHint>[
    SavedAccountHint(email: cleanEmail, label: cleanLabel.isNotEmpty ? cleanLabel : cleanEmail),
    for (final item in existing)
      if (item.email.toLowerCase() != cleanEmail) item,
  ];
  return next.length > maxSavedAccounts ? next.sublist(0, maxSavedAccounts) : next;
}

List<SavedAccountHint> removeSavedAccountFromList(List<SavedAccountHint> existing, String email) {
  final target = email.trim().toLowerCase();
  return [for (final item in existing) if (item.email.toLowerCase() != target) item];
}

Future<List<SavedAccountHint>> loadSavedAccounts() async {
  final raw = await Storage.getJSON<List<dynamic>>(_savedAccountsKey, const []);
  final out = <SavedAccountHint>[];
  for (final e in raw) {
    if (e is Map) {
      final hint = SavedAccountHint.fromJson(e.cast<String, dynamic>());
      if (hint.email.isNotEmpty) out.add(hint);
    }
  }
  return out;
}

Future<List<SavedAccountHint>> rememberSavedAccount(String email, {String? label}) async {
  final current = await loadSavedAccounts();
  final next = upsertSavedAccountList(current, email, label: label);
  await Storage.setJSON(_savedAccountsKey, [for (final a in next) a.toJson()]);
  return next;
}

Future<List<SavedAccountHint>> forgetSavedAccount(String email) async {
  final current = await loadSavedAccounts();
  final next = removeSavedAccountFromList(current, email);
  await Storage.setJSON(_savedAccountsKey, [for (final a in next) a.toJson()]);
  return next;
}

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/env.dart';

/// Normalise an Indian mobile number to E.164 digits (no plus). Returns null if unusable.
String? toWhatsAppNumber(String? raw) {
  final digits = (raw ?? '').replaceAll(RegExp(r'\D'), '');
  if (digits.length == 10) return '91$digits';
  if (digits.length == 12 && digits.startsWith('91')) return digits;
  if (digits.length == 11 && digits.startsWith('0')) return '91${digits.substring(1)}';
  return digits.length >= 11 ? digits : null;
}

/// Open WhatsApp chat with a prefilled message. Falls back to wa.me in the browser.
/// Sandboxed in staging unless STAGING_ALLOW_REAL_WHATSAPP=true.
Future<bool> openWhatsApp(String? phone, String text) async {
  if (Env.isWhatsAppSandboxed) {
    debugPrint('[STAGING SANDBOX] Blocked outbound WhatsApp launch');
    return false;
  }
  final num = toWhatsAppNumber(phone);
  if (num == null) return false;
  final q = Uri.encodeComponent(text);
  try {
    if (await launchUrl(Uri.parse('whatsapp://send?phone=$num&text=$q'), mode: LaunchMode.externalApplication)) return true;
  } catch (_) {}
  try {
    return await launchUrl(Uri.parse('https://wa.me/$num?text=$q'), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

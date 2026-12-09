// Per-creator UPI payments.
//
// The money goes to the CREATOR's own UPI ID, not through Codeair. The app
// builds a real upi://pay URI from the creator's UPI ID + the booking
// amount, draws a real QR from that URI, and opens the UPI app by deep
// link. The user pays in their UPI app and Android returns them to Kya Bro.
//
// HONEST LIMIT (do not fake it): plain UPI has no webhook and no callback
// into the app, so there is no automatic success/failure signal. The real
// status path is a small state machine, and every state is shown as what
// it is:
//   initiated -> returned (user came back, result unknown)
//   -> paid (creator confirms receipt in the admin app — a real button)
//   -> failed (creator marks it failed, or the client cancels)
// The Razorpay flow (already integrated) stays the verified-status path:
// only a server-verified Razorpay payment flips a booking to paid
// automatically. A UPI payment is never shown as successful until the
// creator confirms it.

import 'package:url_launcher/url_launcher.dart';

/// UPI payment states. 'returned' means the user came back from the UPI
/// app; the result is genuinely unknown at that point.
enum UpiStatus { initiated, returned, awaitingConfirmation, paid, failed }

String upiStatusLabel(UpiStatus s) {
  switch (s) {
    case UpiStatus.initiated:
      return 'Payment opened in your UPI app';
    case UpiStatus.returned:
      return 'Returned from UPI app. Result not confirmed yet';
    case UpiStatus.awaitingConfirmation:
      return 'Awaiting creator confirmation';
    case UpiStatus.paid:
      return 'Paid. Confirmed by creator';
    case UpiStatus.failed:
      return 'Payment failed';
  }
}

/// A UPI ID is valid when it has a non-empty handle and a non-empty bank
/// handle around one '@'. No regex: split and check the parts.
bool isValidUpiId(String? value) {
  final v = (value ?? '').trim();
  if (v.isEmpty || v.contains(' ')) return false;
  final parts = v.split('@');
  if (parts.length != 2) return false;
  if (parts[0].isEmpty || parts[1].isEmpty) return false;
  if (parts[1].contains('.')) return false;
  return true;
}

/// Builds the real upi://pay URI. Amount is formatted to 2 decimals;
/// UPI apps reject amounts without them. Throws ArgumentError on a bad
/// UPI ID or a non-positive amount — the caller shows that honestly.
String buildUpiUri({
  required String upiId,
  required double amount,
  required String note,
  String? transactionRef,
}) {
  if (!isValidUpiId(upiId)) {
    throw ArgumentError('Invalid UPI ID: $upiId');
  }
  if (amount <= 0) throw ArgumentError('Amount must be positive.');
  final params = <String, String>{
    'pa': upiId.trim(),
    'pn': 'Kya Bro creator',
    'am': amount.toStringAsFixed(2),
    'cu': 'INR',
    'tn': note.length > 80 ? note.substring(0, 80) : note,
  };
  if (transactionRef != null && transactionRef.isNotEmpty) {
    params['tr'] = transactionRef;
  }
  final query = params.entries
      .map((e) =>
          '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value)}')
      .join('&');
  return 'upi://pay?$query';
}

/// Opens the UPI app for the given URI. Returns false when no UPI app
/// can handle it (caller tells the user to install one).
Future<bool> launchUpi(String upiUri) async {
  final uri = Uri.parse(upiUri);
  if (!await canLaunchUrl(uri)) return false;
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

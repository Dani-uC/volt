import 'package:supabase_flutter/supabase_flutter.dart';

/// What kind of failure an auth call ended in. Lets screens pick an icon /
/// colour as well as the text.
enum AuthFailureKind { offline, credentials, unconfirmed, exists, weak, rate, server, cancelled, unknown }

class AuthFailure {
  const AuthFailure(this.kind, this.message);
  final AuthFailureKind kind;
  final String message;
}

/// Standard messages shown to the user. Raw exception text (host names, stack
/// fragments, "AuthApiException(...)") is never displayed.
const String kOfflineMessage =
    'No internet connection. Check your network and try again.';
const String kBadCredentialsMessage = 'Incorrect email or password.';
const String kUnconfirmedMessage =
    'Please confirm your email address first. Check your inbox for the link.';
const String kAccountExistsMessage =
    'An account with this email already exists. Try logging in instead.';
const String kWeakPasswordMessage =
    'That password is too weak. Use at least 8 characters.';
const String kRateLimitMessage =
    'Too many attempts. Please wait a moment and try again.';
const String kServerMessage =
    'Our servers are having trouble right now. Please try again shortly.';
const String kUnknownMessage = 'Something went wrong. Please try again.';
const String kGoogleCancelledMessage = 'Google sign-in was cancelled.';

bool _looksOffline(Object error) {
  final type = error.runtimeType.toString();
  final text = error.toString().toLowerCase();
  return type.contains('SocketException') ||
      type.contains('ClientException') ||
      type.contains('Retryable') ||
      type.contains('TimeoutException') ||
      type.contains('HandshakeException') ||
      text.contains('failed host lookup') ||
      text.contains('network is unreachable') ||
      text.contains('connection refused') ||
      text.contains('connection reset') ||
      text.contains('connection closed') ||
      text.contains('connection failed') ||
      text.contains('no address associated') ||
      text.contains('xmlhttprequest error') ||
      text.contains('timed out') ||
      text.contains('errno = 7') ||
      text.contains('errno = 101') ||
      text.contains('errno = 110');
}

/// Maps any exception thrown by a Supabase auth call to a standard message.
AuthFailure describeAuthError(Object error) {
  if (_looksOffline(error)) {
    return const AuthFailure(AuthFailureKind.offline, kOfflineMessage);
  }

  if (error is AuthException) {
    final message = error.message.toLowerCase();
    final status = int.tryParse(error.statusCode ?? '');

    if (message.contains('invalid login credentials') ||
        message.contains('invalid credentials') ||
        message.contains('invalid_credentials') ||
        message.contains('wrong password') ||
        message.contains('user not found')) {
      return const AuthFailure(
        AuthFailureKind.credentials,
        kBadCredentialsMessage,
      );
    }
    if (message.contains('email not confirmed') ||
        message.contains('not confirmed')) {
      return const AuthFailure(
        AuthFailureKind.unconfirmed,
        kUnconfirmedMessage,
      );
    }
    if (message.contains('already registered') ||
        message.contains('already exists') ||
        message.contains('user_already_exists')) {
      return const AuthFailure(AuthFailureKind.exists, kAccountExistsMessage);
    }
    if (message.contains('password should be') ||
        message.contains('weak password') ||
        message.contains('weak_password')) {
      return const AuthFailure(AuthFailureKind.weak, kWeakPasswordMessage);
    }
    if (status == 429 ||
        message.contains('rate limit') ||
        message.contains('too many requests') ||
        message.contains('security purposes')) {
      return const AuthFailure(AuthFailureKind.rate, kRateLimitMessage);
    }
    if (status != null && status >= 500) {
      return const AuthFailure(AuthFailureKind.server, kServerMessage);
    }
    if (message.contains('cancel')) {
      return const AuthFailure(
        AuthFailureKind.cancelled,
        kGoogleCancelledMessage,
      );
    }
  }

  return const AuthFailure(AuthFailureKind.unknown, kUnknownMessage);
}

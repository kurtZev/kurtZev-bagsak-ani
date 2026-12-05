import '../services/api_service.dart';

/// Words to show a person when something failed.
///
/// The backend's own message wins when there is one (validation errors,
/// "this product is out of stock", the plain-language network messages
/// ApiService already writes). Anything that reads like program output — a
/// Dart exception, a stack trace, an HTML error page — is replaced by
/// [fallback], which should say what failed and what to do next.
String friendlyError(Object? error, String fallback) {
  if (error is ApiException) {
    final message = error.message.trim();
    if (message.isNotEmpty && !_looksTechnical(message)) return message;
  }
  return fallback;
}

final RegExp _technical = RegExp(
  r'Exception|Error:|Traceback|<html|<!doctype|Null check|is not a subtype|'
  r'type \x27|NoSuchMethod|RangeError|StateError|Instance of',
  caseSensitive: false,
);

bool _looksTechnical(String message) => _technical.hasMatch(message);

import '../services/api_service.dart';

/// Resolves a backend image reference into something `Image.network` can load
/// on both Flutter Web and mobile.
///
/// Returns an empty string when there is no usable reference. An empty result
/// always means "this record has no image" — callers must render their own
/// neutral placeholder and must never substitute a stand-in image.
String resolveMediaUrl(String? raw) {
  final trimmed = (raw ?? '').trim();
  if (trimmed.isEmpty) return '';
  // Guard against the JSON literals some payloads carry for an empty field.
  if (trimmed == 'null' || trimmed == 'false') return '';
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    // A scheme alone is not a loadable image: `Image.network` raises
    // "No host specified in URI" on anything without an authority.
    final parsed = Uri.tryParse(trimmed);
    if (parsed == null || parsed.host.isEmpty) return '';
    return trimmed;
  }
  if (trimmed.startsWith('/')) {
    return '${ApiService.baseUrl}$trimmed';
  }
  return '${ApiService.baseUrl}/$trimmed';
}

/// True when [raw] points at an image the app can actually load.
bool hasMedia(String? raw) => resolveMediaUrl(raw).isNotEmpty;

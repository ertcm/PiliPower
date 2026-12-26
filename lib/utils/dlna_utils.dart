import 'package:dlna_dart/dlna.dart';

/// Resolve scheme-like paths once. dlna_dart 0.1.3+ already handles a bare
/// _urn, but appending "./" to it now sends a literal /./ to some renderers.
void normalizeLegacyDlnaControlUrls(DLNADevice device) {
  final rawBase = device.info.URLBase.trim();
  final base = Uri.tryParse(rawBase.endsWith('/') ? rawBase : '$rawBase/');
  if (base == null ||
      base.host.isEmpty ||
      (base.scheme != 'http' && base.scheme != 'https')) {
    return;
  }
  for (final service in device.info.serviceList) {
    final raw = service['controlURL'];
    if (raw is! String) continue;
    final path = raw.trim().replaceFirst(RegExp(r'^\./'), '');
    if (!path.startsWith('_urn:schemas-upnp-org:service:')) continue;
    final relative = Uri.tryParse('./$path');
    if (relative == null) continue;
    service['controlURL'] = base.resolveUri(relative).toString();
  }
}

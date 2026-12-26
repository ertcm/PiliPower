import 'dart:io' show InternetAddress;

/// Both HTTP transports must use the same single host and port. Reject
/// credentials, paths and extra proxy directives in imported settings.
Uri? parseHttpProxy(String rawHost, String rawPort) {
  final host = rawHost.trim();
  final portText = rawPort.trim();
  if (host.isEmpty ||
      host.length > 253 ||
      !RegExp(r'^[0-9]{1,5}$').hasMatch(portText)) {
    return null;
  }
  final port = int.parse(portText);
  if (port < 1 || port > 65535) return null;
  if (InternetAddress.tryParse(host) == null) {
    final label = RegExp(r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$');
    if (host.split('.').any((part) => !label.hasMatch(part)) ||
        RegExp(r'^[0-9.]+$').hasMatch(host)) {
      return null;
    }
  }
  return Uri(scheme: 'http', host: host, port: port);
}

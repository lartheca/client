/// Normalizes what a user types as their server address.
///
/// Accepts `192.168.1.10:7700`, `media.example.com`, `https://example.com/lartheca/`
/// and returns a base URI without a trailing slash. A path prefix is kept so
/// servers behind a reverse proxy sub-path work.
Uri parseServerUrl(String input) {
  var text = input.trim();
  if (text.isEmpty) {
    throw const FormatException('Enter the address of your server.');
  }
  if (!text.contains('://')) {
    text = 'http://$text';
  }

  final Uri uri;
  try {
    uri = Uri.parse(text);
  } on FormatException {
    throw const FormatException('This address is not valid.');
  }

  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw const FormatException('Use an http:// or https:// address.');
  }
  if (uri.host.isEmpty) {
    throw const FormatException('The address has no host name.');
  }
  if (uri.hasQuery || uri.hasFragment || uri.userInfo.isNotEmpty) {
    throw const FormatException(
      'Remove anything after the address (?, # or user:password@).',
    );
  }

  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return uri.replace(path: path);
}

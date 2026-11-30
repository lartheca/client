/// Response of `GET /api/v1/health` (contracts/openapi/lartheca.v1.yaml).
class Health {
  const Health({
    required this.status,
    required this.version,
    required this.engineUp,
  });

  /// `ok` or `degraded`.
  final String status;
  final String version;
  final bool engineUp;

  bool get isOk => status == 'ok' && engineUp;

  factory Health.fromJson(Map<String, dynamic> json) {
    final status = json['status'];
    final version = json['version'];
    final engine = json['engine'];
    if (status is! String || version is! String || engine is! String) {
      throw const FormatException('Unexpected health response.');
    }
    return Health(status: status, version: version, engineUp: engine == 'up');
  }
}

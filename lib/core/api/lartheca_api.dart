import 'package:dio/dio.dart';

import 'health.dart';

/// Result of checking a server address before saving it.
sealed class ServerCheck {
  const ServerCheck();
}

/// A Lartheca server answered.
class ServerReachable extends ServerCheck {
  const ServerReachable(this.health);
  final Health health;
}

/// Something answered, but not a Lartheca server, or nothing answered.
class ServerUnreachable extends ServerCheck {
  const ServerUnreachable(this.reason);
  final String reason;
}

/// Thin API client.
///
/// Interim: the full client will be generated from the OpenAPI contract
/// (ADR-0005, `tool/generate_api.sh`). Hand-written calls here must match
/// `contracts/openapi/lartheca.v1.yaml` in lartheca/server exactly.
class LarthecaApi {
  LarthecaApi(Uri baseUrl, {Dio? dio})
      : _dio = dio ?? Dio() {
    _dio.options
      ..baseUrl = '$baseUrl/api/v1'
      ..connectTimeout = const Duration(seconds: 5)
      ..receiveTimeout = const Duration(seconds: 10)
      // 503 carries a valid health body ("degraded"); don't throw on it.
      ..validateStatus = (code) => code == 200 || code == 503;
  }

  final Dio _dio;

  Future<Health> health() async {
    // Read as Object?: another web server may answer 200 with HTML.
    final res = await _dio.get<Object?>('/health');
    final body = res.data;
    if (body is! Map<String, dynamic>) {
      throw const FormatException('Not a Lartheca health response.');
    }
    return Health.fromJson(body);
  }

  /// Checks that [health] answers like a Lartheca server, translating
  /// failures into a message the user can act on.
  Future<ServerCheck> check() async {
    try {
      return ServerReachable(await health());
    } on DioException catch (e) {
      return ServerUnreachable(_describe(e));
    } on FormatException {
      return const ServerUnreachable(
        'Something answered at this address, but it is not a Lartheca server.',
      );
    }
  }

  static String _describe(DioException e) => switch (e.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout =>
          'The server did not answer in time.',
        DioExceptionType.badCertificate =>
          'The server certificate is not trusted.',
        DioExceptionType.badResponse => e.response?.statusCode == 404
            ? 'No Lartheca server at this address.'
            : 'The server answered with an error '
                '(${e.response?.statusCode}).',
        DioExceptionType.connectionError || DioExceptionType.unknown =>
          'Cannot reach the server. Check the address and your network.',
        DioExceptionType.cancel => 'Cancelled.',
        // transformTimeout and any type added by later Dio versions.
        _ => 'The server did not answer correctly.',
      };
}

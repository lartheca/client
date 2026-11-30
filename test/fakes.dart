import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

/// Answers every request with a fixed status and body, or a connection error.
class FakeAdapter implements HttpClientAdapter {
  FakeAdapter.respond(this.status, this.body, {this.contentType = 'application/json'})
      : fail = false;
  FakeAdapter.unreachable()
      : status = 0,
        body = '',
        contentType = '',
        fail = true;

  final int status;
  final String body;
  final String contentType;
  final bool fail;
  final List<String> requestedPaths = [];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requestedPaths.add(options.uri.toString());
    if (fail) {
      throw DioException.connectionError(
        requestOptions: options,
        reason: 'fake: connection refused',
      );
    }
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: [contentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

String healthJson({String status = 'ok', String engine = 'up'}) =>
    jsonEncode({'status': status, 'version': '0.1.0', 'engine': engine});

Dio fakeDio(FakeAdapter adapter) => Dio()..httpClientAdapter = adapter;

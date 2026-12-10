import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lartheca/core/api/native_transport.dart';
import 'package:lartheca/features/home/media_upload_dialog.dart';

class _UploadTransport extends NativeTransport {
  _UploadTransport(this.file);
  final File file;
  static const id = '11111111-1111-4111-8111-111111111111';
  static const library = '22222222-2222-4222-8222-222222222222';
  int offset = 0;
  bool loseFirstAck = true;
  bool complete = false;
  int initializations = 0;
  int statusReads = 0;
  final List<int> chunkOffsets = [];
  final List<int> chunkSizes = [];

  Map<String, Object?> _status(int code) => {
    'status': code,
    'body': {
      'id': id, 'library_id': library, 'filename': 'Movie.mkv',
      'size': 512 * 1024 + 19, 'offset': offset,
      'state': complete ? 'complete' : 'pending',
    },
  };

  @override
  Future<String?> pickMediaFile() async => file.path;

  @override
  Future<String?> hashMediaFile(String path) async {
    expect(path, file.path);
    return List.filled(64, 'a').join();
  }

  @override
  Future<Map<String, Object?>> request(
    String method, String path, {String body = '', String session = '', String unlock = ''}
  ) async {
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    if (method == 'POST' && path == '/api/v1/admin/libraries/$library/uploads') {
      initializations++;
      expect(jsonDecode(body), {
        'filename': 'Movie.mkv', 'size': 512 * 1024 + 19,
        'sha256': List.filled(64, 'a').join(), 'path_index': 0,
      });
      return _status(201);
    }
    if (method == 'GET' && path == '/api/v1/admin/uploads/$id') {
      statusReads++;
      return _status(200);
    }
    if (method == 'POST' && path == '/api/v1/admin/uploads/$id/complete') {
      expect(offset, 512 * 1024 + 19);
      complete = true;
      return _status(200);
    }
    if (method == 'DELETE' && path == '/api/v1/admin/uploads/$id') {
      return {'status': 204};
    }
    return {'status': 404};
  }

  @override
  Future<Map<String, Object?>> uploadChunk(
    String path, Uint8List body, {required String session, required String unlock}
  ) async {
    expect(session, 'session-test');
    expect(unlock, 'unlock-test');
    final uri = Uri.parse(path);
    expect(uri.path, '/api/v1/admin/uploads/$id/chunks');
    final start = int.parse(uri.queryParameters['offset']!);
    expect(start, offset);
    expect(body.length, lessThanOrEqualTo(512 * 1024));
    expect(body.every((byte) => byte == 173), isTrue);
    chunkOffsets.add(start);
    chunkSizes.add(body.length);
    offset += body.length;
    if (loseFirstAck) {
      loseFirstAck = false;
      return {'error': 'Native request failed'};
    }
    return _status(200);
  }
}

void main() {
  testWidgets('resumes from server offset after a lost binary chunk acknowledgement', (tester) async {
    final directory = Directory.systemTemp.createTempSync('lartheca-upload-test');
    addTearDown(() => directory.deleteSync(recursive: true));
    final file = File('${directory.path}/Movie.mkv')
      ..writeAsBytesSync(Uint8List(512 * 1024 + 19)..fillRange(0, 512 * 1024 + 19, 173));
    final transport = _UploadTransport(file);
    await tester.binding.setSurfaceSize(const Size(1000, 850));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: MediaUploadDialog(transport: transport, session: 'session-test', unlock: 'unlock-test',
        libraryId: _UploadTransport.library, paths: const ['/media/movies'], language: 'fr'),
    )));
    await tester.tap(find.text('Choisir un fichier'));
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 100)); });
    await tester.pumpAndSettle();
    await tester.tap(find.text('Démarrer / reprendre'));
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 200)); });
    await tester.pumpAndSettle();
    expect(transport.initializations, 1);
    expect(transport.offset, 512 * 1024);
    expect(find.text('Reprendre'), findsOneWidget);
    await tester.tap(find.text('Reprendre'));
    await tester.runAsync(() async { await Future<void>.delayed(const Duration(milliseconds: 200)); });
    await tester.pumpAndSettle();
    expect(transport.statusReads, 1);
    expect(transport.initializations, 1);
    expect(transport.chunkOffsets, [0, 512 * 1024]);
    expect(transport.chunkSizes, [512 * 1024, 19]);
    expect(transport.complete, isTrue);
    expect(find.textContaining('Fichier vérifié et enregistré'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}

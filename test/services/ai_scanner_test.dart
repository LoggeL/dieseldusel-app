import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dieseldusel/services/ai_scanner.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;

void main() {
  Future<File> createImage({int width = 8, int height = 8}) async {
    final directory = await Directory.systemTemp.createTemp('dieseldusel_ai_');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/scan.png');
    await file.writeAsBytes(
      image.encodePng(image.Image(width: width, height: height)),
    );
    return file;
  }

  test('compresses large input and checks a valid response structure', () async {
    final file = await createImage(width: 2000, height: 1000);
    final client = MockClient((request) async {
      expect(request.url.host, 'openrouter.ai');
      expect(request.headers['Authorization'], 'Bearer secret');

      final requestBody = jsonDecode(request.body) as Map<String, dynamic>;
      final messages = requestBody['messages'] as List<dynamic>;
      final content =
          (messages.single as Map<String, dynamic>)['content'] as List<dynamic>;
      final imagePart = content.first as Map<String, dynamic>;
      final imageUrl =
          (imagePart['image_url'] as Map<String, dynamic>)['url'] as String;
      expect(imageUrl, startsWith('data:image/jpeg;base64,'));
      final uploaded = image.decodeJpg(
        base64Decode(imageUrl.substring(imageUrl.indexOf(',') + 1)),
      );
      expect(uploaded, isNotNull);
      expect(uploaded!.width, 1600);
      expect(uploaded.height, 800);

      return http.Response(
        jsonEncode({
          'choices': [
            {
              'message': {
                'content':
                    '```json\n{"consumption":7.3,"total_km":155923,"trip_km":768.6}\n```',
              },
            },
          ],
        }),
        200,
      );
    });
    final scanner = AiScanner(apiKey: 'secret', httpClient: client);

    final result = await scanner.scanDashboard(file);
    expect(result['consumption'], 7.3);
    expect(result['total_km'], 155923);
  });

  test(
    'strips EXIF only on the upload copy after applying orientation',
    () async {
      final source = image.Image(width: 8, height: 12);
      source.exif.imageIfd.orientation = 6;
      source.exif.imageIfd.make = 'synthetic camera';
      final original = image.encodeJpg(source);
      final file = await createImage();
      await file.writeAsBytes(original);
      final client = MockClient((request) async {
        final payload = jsonDecode(request.body);
        final String url =
            payload['messages'][0]['content'][0]['image_url']['url'];
        final jpeg = base64Decode(url.split(',').last);
        final uploaded = image.decodeJpg(jpeg)!;
        expect(uploaded.width, 12);
        expect(uploaded.height, 8);
        expect(uploaded.exif.isEmpty, isTrue);
        return http.Response(
          jsonEncode({
            'choices': [
              {
                'message': {'content': '{"liters":40}'},
              },
            ],
          }),
          200,
        );
      });
      final result = await AiScanner(
        apiKey: 'mock',
        httpClient: client,
      ).scanReceipt(file);
      expect(result['liters'], 40);
      expect(await file.readAsBytes(), orderedEquals(original));
    },
  );

  test('rejects structurally invalid success responses', () async {
    final file = await createImage();
    final scanner = AiScanner(
      apiKey: 'secret',
      httpClient: MockClient((_) async => http.Response('{"choices":[]}', 200)),
    );

    await expectLater(
      scanner.scanReceipt(file),
      throwsA(isA<FormatException>()),
    );
  });

  test('stops reading oversized API responses', () async {
    final file = await createImage();
    final scanner = AiScanner(
      apiKey: 'secret',
      httpClient: MockClient(
        (_) async => http.Response('x' * (AiScanner.maxResponseBytes + 1), 200),
      ),
    );

    await expectLater(
      scanner.scanReceipt(file),
      throwsA(isA<FormatException>()),
    );
  });

  test('times out stalled API requests', () async {
    final file = await createImage();
    final scanner = AiScanner(
      apiKey: 'secret',
      requestTimeout: const Duration(milliseconds: 1),
      httpClient: MockClient((_) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        return http.Response('{}', 200);
      }),
    );

    await expectLater(
      scanner.scanReceipt(file),
      throwsA(isA<TimeoutException>()),
    );
  });
}

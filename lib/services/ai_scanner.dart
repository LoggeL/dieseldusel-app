import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;

import '../platform/platform.dart';

class AiScanner {
  static const defaultModel = 'google/gemini-3-flash-preview';
  static const int maxSourceBytes = 25 * 1024 * 1024;
  static const int maxUploadBytes = 8 * 1024 * 1024;
  static const int maxImageDimension = 1600;
  static const int maxSourcePixels = 32 * 1024 * 1024;
  static const int maxResponseBytes = 1024 * 1024;

  final String apiKey;
  final String model;
  final Duration requestTimeout;
  final http.Client? httpClient;

  AiScanner({
    required this.apiKey,
    this.model = defaultModel,
    this.requestTimeout = const Duration(seconds: 30),
    this.httpClient,
  });

  Future<Map<String, dynamic>> scanDashboard(File imageFile) async {
    final preparedImage = await _prepareImage(imageFile);
    return _callApi(
      preparedImage,
      'Analysiere dieses Foto eines Auto-Armaturenbretts. '
      'Extrahiere folgende Werte und gib sie als JSON zurück:\n'
      '- consumption: Durchschnittsverbrauch in L/100 km, keine Reichweite (Zahl)\n'
      '- total_km: Gesamtkilometerstand (Ganzzahl)\n'
      '- trip_km: Tageskilometer/Trip (Zahl)\n\n'
      'Antworte NUR mit einem JSON-Objekt, keine Erklärung. '
      'Lies nur sichtbare Werte ab. Rechne und schätze nicht. Setze fehlende Werte auf null.',
    );
  }

  Future<Map<String, dynamic>> scanReceipt(File imageFile) async {
    final preparedImage = await _prepareImage(imageFile);
    return _callApi(
      preparedImage,
      'Analysiere dieses Foto eines Tankbelegs. '
      'Extrahiere folgende Werte und gib sie als JSON zurück:\n'
      '- price_per_liter: Preis pro Liter in EUR (Zahl)\n'
      '- total_cost: Betrag für den getankten Kraftstoff in EUR, ohne weitere Artikel (Zahl)\n'
      '- liters: Getankte Liter (Zahl)\n'
      '- date: Datum im Format YYYY-MM-DD (String)\n\n'
      'Antworte NUR mit einem JSON-Objekt, keine Erklärung. '
      'Lies nur sichtbare Werte ab. Rechne und schätze nicht. Setze fehlende Werte auf null.',
    );
  }

  Future<_PreparedImage> _prepareImage(File imageFile) async {
    final sourceLength = await imageFile.length();
    if (sourceLength <= 0) {
      throw const FormatException('Das Bild ist leer.');
    }
    if (sourceLength > maxSourceBytes) {
      throw const FormatException('Das Bild ist größer als 25 MB.');
    }

    final sourceBytes = await imageFile.readAsBytes();
    final compressed = await inBackground(
      () => _resizeAndCompressImage(sourceBytes),
    );
    if (compressed.length > maxUploadBytes) {
      throw const FormatException('Das komprimierte Bild ist größer als 8 MB.');
    }
    return _PreparedImage(bytes: compressed, mimeType: 'image/jpeg');
  }

  Future<Map<String, dynamic>> _callApi(
    _PreparedImage preparedImage,
    String prompt,
  ) async {
    final body = jsonEncode({
      'model': model,
      'messages': [
        {
          'role': 'user',
          'content': [
            {
              'type': 'image_url',
              'image_url': {
                'url':
                    'data:${preparedImage.mimeType};base64,${base64Encode(preparedImage.bytes)}',
              },
            },
            {'type': 'text', 'text': prompt},
          ],
        },
      ],
      'max_tokens': 500,
    });

    final uri = Uri.https('openrouter.ai', '/api/v1/chat/completions');
    final headers = {
      'Authorization': 'Bearer $apiKey',
      'Content-Type': 'application/json',
    };
    final client = httpClient ?? http.Client();
    final ownsClient = httpClient == null;
    final responseBytes = BytesBuilder(copy: false);
    late final int statusCode;
    try {
      final request = http.Request('POST', uri)
        ..headers.addAll(headers)
        ..body = body;
      final response = await client.send(request).timeout(requestTimeout);
      statusCode = response.statusCode;
      await for (final chunk in response.stream.timeout(requestTimeout)) {
        if (responseBytes.length + chunk.length > maxResponseBytes) {
          throw const FormatException('Die API-Antwort ist unerwartet groß.');
        }
        responseBytes.add(chunk);
      }
    } finally {
      if (ownsClient) client.close();
    }

    if (statusCode != HttpStatus.ok) {
      throw HttpException('OpenRouter antwortet mit $statusCode.', uri: uri);
    }
    final responseBody = responseBytes.takeBytes();

    final Object? decodedResponse;
    try {
      decodedResponse = jsonDecode(utf8.decode(responseBody));
    } on FormatException catch (error) {
      throw FormatException('Die API-Antwort ist kein gültiges JSON.', error);
    }
    if (decodedResponse is! Map<String, dynamic>) {
      throw const FormatException('Die API-Antwort ist kein JSON-Objekt.');
    }

    final choices = decodedResponse['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      throw const FormatException('Die API-Antwort enthält keine Auswahl.');
    }
    final firstChoice = Map<String, dynamic>.from(choices.first as Map);
    final message = firstChoice['message'];
    if (message is! Map) {
      throw const FormatException('Die API-Antwort enthält keine Nachricht.');
    }
    final content = message['content'];
    if (content is! String || content.trim().isEmpty) {
      throw const FormatException('Die API-Nachricht enthält keine Daten.');
    }

    var jsonText = content.trim();
    final fencedJson = RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).firstMatch(jsonText);
    if (fencedJson != null) jsonText = fencedJson.group(1)!.trim();

    final Object? decodedContent;
    try {
      decodedContent = jsonDecode(jsonText);
    } on FormatException catch (error) {
      throw FormatException(
        'Die KI-Antwort enthält kein gültiges Ergebnis-JSON.',
        error,
      );
    }
    if (decodedContent is! Map) {
      throw const FormatException('Das KI-Ergebnis ist kein JSON-Objekt.');
    }

    try {
      return Map<String, dynamic>.from(decodedContent);
    } on TypeError catch (error) {
      throw FormatException(
        'Das KI-Ergebnis enthält ungültige Feldnamen.',
        error,
      );
    }
  }
}

class _PreparedImage {
  final Uint8List bytes;
  final String mimeType;

  const _PreparedImage({required this.bytes, required this.mimeType});
}

Uint8List _resizeAndCompressImage(Uint8List sourceBytes) {
  final decoder = image.findDecoderForData(sourceBytes);
  final info = decoder?.startDecode(sourceBytes);
  if (decoder == null || info == null) {
    throw const FormatException('Das Bildformat wird nicht unterstützt.');
  }
  if (info.width <= 0 ||
      info.height <= 0 ||
      info.width * info.height > AiScanner.maxSourcePixels) {
    throw const FormatException('Das Bild hat eine zu hohe Auflösung.');
  }
  final decoded = decoder.decodeFrame(0);
  if (decoded == null) {
    throw const FormatException('Das Bild konnte nicht gelesen werden.');
  }

  var processed = image.bakeOrientation(decoded);
  if (processed.width > AiScanner.maxImageDimension ||
      processed.height > AiScanner.maxImageDimension) {
    processed = processed.width >= processed.height
        ? image.copyResize(
            processed,
            width: AiScanner.maxImageDimension,
            interpolation: image.Interpolation.average,
          )
        : image.copyResize(
            processed,
            height: AiScanner.maxImageDimension,
            interpolation: image.Interpolation.average,
          );
  }

  // Orientation has been applied to the pixels. Camera and location tags
  // are not needed by the model. The selected original stays untouched.
  processed.exif = image.ExifData();
  return image.encodeJpg(processed, quality: 82);
}

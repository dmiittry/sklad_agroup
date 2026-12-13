import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

class ApiError implements Exception {
  const ApiError(this.status, this.message);
  final int status;
  final String message;
  @override
  String toString() => message;
}

class DependencyPending extends ApiError {
  const DependencyPending(this.commandId)
    : super(409, 'Сначала отправьте связанную карточку товара.');
  final String commandId;
}

/// Адрес сайта постоянный (решение владельца 13.12.2026): кладовщик его не вводит.
/// SERVER_URL — только для локального тестового стенда при сборке (--dart-define).
const siteUrl = String.fromEnvironment(
  'SERVER_URL',
  defaultValue: 'https://agroup14.ru',
);

Uri serverUri(String text) {
  final uri = Uri.tryParse(text.trim());
  if (uri == null ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      uri.hasQuery ||
      uri.hasFragment ||
      (uri.path.isNotEmpty && uri.path != '/')) {
    throw const FormatException('Укажите адрес сайта без пути и параметров.');
  }
  final ip = InternetAddress.tryParse(uri.host)?.rawAddress;
  final local =
      uri.host == 'localhost' ||
      (ip != null &&
          ip.length == 4 &&
          (ip[0] == 127 ||
              ip[0] == 10 ||
              (ip[0] == 192 && ip[1] == 168) ||
              (ip[0] == 172 && ip[1] >= 16 && ip[1] <= 31)));
  if (uri.scheme != 'https' && !(kDebugMode && uri.scheme == 'http' && local)) {
    throw const FormatException(
      'Используйте HTTPS. HTTP доступен только на локальном тестовом стенде.',
    );
  }
  return uri.replace(path: '');
}

abstract interface class WarehouseApi {
  Future<Map<String, dynamic>> json(String path, {Map<String, dynamic>? body});
  Future<Uint8List> photo(String path);
  Future<Map<String, dynamic>> upload(int partId, String version, String path);
  void close();
}

class HttpWarehouseApi implements WarehouseApi {
  HttpWarehouseApi(this.base, {this.token});
  final Uri base;
  final String? token;
  final HttpClient http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8);
  Future<HttpClientRequest> open(String method, String path) async {
    if (path.startsWith('/') || path.contains('..') || path.contains('://')) {
      throw const ApiError(0, 'Некорректный путь запроса.');
    }
    final r = await http
        .openUrl(method, base.resolve('/warehouse/api/v1/$path'))
        .timeout(const Duration(seconds: 10));
    r.followRedirects = false;
    if (token != null) r.headers.set('Authorization', 'Bearer $token');
    return r;
  }

  Future<Uint8List> read(
    HttpClientResponse r, {
    int limit = 12 * 1024 * 1024,
  }) async {
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in r.timeout(const Duration(seconds: 25))) {
      bytes.add(chunk);
      if (bytes.length > limit) {
        throw const ApiError(0, 'Размер ответа превышает допустимый.');
      }
    }
    final result = bytes.takeBytes();
    if (r.statusCode < 200 || r.statusCode >= 300) {
      String message = 'Ошибка сайта (${r.statusCode}).';
      try {
        final data = jsonDecode(utf8.decode(result));
        if (data is Map) {
          message = '${data['detail'] ?? data['errors'] ?? data}';
        }
      } catch (_) {}
      throw ApiError(r.statusCode, message);
    }
    return result;
  }

  Map<String, dynamic> decode(Uint8List bytes) => bytes.isEmpty
      ? {}
      : Map<String, dynamic>.from(jsonDecode(utf8.decode(bytes)) as Map);
  @override
  Future<Map<String, dynamic>> json(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    final r = await open(body == null ? 'GET' : 'POST', path);
    r.headers.contentType = ContentType.json;
    if (body != null) {
      final bytes = utf8.encode(jsonEncode(body));
      r.contentLength = bytes.length;
      r.add(bytes);
    }
    return decode(
      await read(await r.close().timeout(const Duration(seconds: 25))),
    );
  }

  @override
  Future<Uint8List> photo(String path) async => read(
    await (await open(
      'GET',
      path,
    )).close().timeout(const Duration(seconds: 25)),
  );
  @override
  Future<Map<String, dynamic>> upload(
    int partId,
    String version,
    String path,
  ) async {
    final bytes = await File(path).readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) {
      throw const ApiError(400, 'Фотография больше 10 МБ.');
    }
    const boundary = 'agroup-storekeeper-photo-boundary';
    final body = BytesBuilder(copy: false)
      ..add(
        utf8.encode(
          '--$boundary\r\nContent-Disposition: form-data; name="version"\r\n\r\n$version\r\n--$boundary\r\nContent-Disposition: form-data; name="photo"; filename="photo.jpg"\r\nContent-Type: application/octet-stream\r\n\r\n',
        ),
      )
      ..add(bytes)
      ..add(utf8.encode('\r\n--$boundary--\r\n'));
    final r = await open('POST', 'parts/$partId/photo/');
    r.headers.set('Content-Type', 'multipart/form-data; boundary=$boundary');
    final encoded = body.takeBytes();
    r.contentLength = encoded.length;
    r.add(encoded);
    return decode(
      await read(await r.close().timeout(const Duration(seconds: 30))),
    );
  }

  @override
  void close() => http.close(force: true);
}

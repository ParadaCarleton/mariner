//! HTTP client for the Rust backend API (`../backend`). Uses only dart:io.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class ApiException implements Exception {
  final int status;
  final String message;
  ApiException(this.status, this.message);

  @override
  String toString() => message;
}

class BackendClient {
  final String baseUrl;
  final String? token;
  final HttpClient _http;

  BackendClient({required this.baseUrl, this.token})
      : _http = HttpClient()
          ..connectionTimeout = const Duration(seconds: 10);

  /// GET a JSON resource. `query` values are appended URL-encoded.
  Future<Map<String, dynamic>> getJson(String path, [Map<String, String>? query]) async {
    final req = await _open('GET', path, query: query);
    final resp = await req.close();
    final body = await _readBody(resp);
    final json = _decodeJson(body, resp.statusCode);
    return json;
  }

  /// POST a JSON body and parse the JSON response.
  Future<Map<String, dynamic>> postJson(String path, Map<String, dynamic> body) async {
    final req = await _open('POST', path);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final resp = await req.close();
    final text = await _readBody(resp);
    return _decodeJson(text, resp.statusCode);
  }

  /// GET raw bytes (e.g. an image for preview).
  Future<Uint8List> getBytes(String path, [Map<String, String>? query]) async {
    final req = await _open('GET', path, query: query);
    final resp = await req.close();
    if (resp.statusCode != 200) {
      final text = await _readBody(resp);
      throw ApiException(resp.statusCode, text);
    }
    final builder = BytesBuilder(copy: false);
    await resp.listen(builder.add).asFuture();
    return builder.takeBytes();
  }

  /// POST a JSON body and stream the response as UTF-8 lines.
  /// Used by the command runner (the backend streams chunked output).
  Future<List<String>> postCommand(String path, Map<String, dynamic> body) async {
    final req = await _open('POST', path);
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final resp = await req.close();
    if (resp.statusCode != 200) {
      final text = await _readBody(resp);
      throw ApiException(resp.statusCode, text);
    }
    final lines = <String>[];
    await for (final line in resp.transform(utf8.decoder).transform(const LineSplitter())) {
      lines.add(line);
    }
    return lines;
  }

  void close() {
    _http.close(force: true);
  }

  // -- internals ------------------------------------------------------------

  Future<HttpClientRequest> _open(
    String method,
    String path, {
    Map<String, String>? query,
  }) async {
    final uri = _uri(path, query);
    final req = await _http.openUrl(method, uri);
    req.headers.set('Accept', 'application/json');
    if (token != null) {
      req.headers.set('Authorization', 'Bearer $token');
    }
    return req;
  }

  Uri _uri(String path, [Map<String, String>? query]) {
    final q = <String, String>{};
    if (query != null) q.addAll(query);
    if (token != null && !q.containsKey('token')) q['token'] = token!;
    var uri = Uri.parse('$baseUrl$path');
    if (q.isNotEmpty) {
      uri = uri.replace(queryParameters: q);
    }
    return uri;
  }

  Future<String> _readBody(HttpClientResponse resp) async {
    return await resp.transform(utf8.decoder).join();
  }

  Map<String, dynamic> _decodeJson(String text, int status) {
    if (text.isEmpty) {
      if (status == 200) return <String, dynamic>{};
      throw ApiException(status, 'HTTP $status');
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw ApiException(status, 'invalid JSON from backend: ${text.substring(0, text.length.clamp(0, 200) as int)}');
    }
    if (decoded is! Map<String, dynamic>) {
      throw ApiException(status, 'unexpected response shape');
    }
    if (status >= 400) {
      final err = decoded['error'] is String ? decoded['error'] as String : 'HTTP $status';
      throw ApiException(status, err);
    }
    return decoded;
  }
}

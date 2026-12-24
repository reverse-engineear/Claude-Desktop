import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'models.dart';

class ApiException implements Exception {
  final String message;
  final int? status;
  ApiException(this.message, {this.status});

  @override
  String toString() => message;
}

String defaultApiBase() {
  const fromEnv = String.fromEnvironment('API_BASE_URL');
  if (fromEnv.isNotEmpty) return fromEnv.replaceAll(RegExp(r'/+$'), '');
  if (kIsWeb) {
    final origin = Uri.base.origin;
    if (origin.isNotEmpty && origin != 'null') return origin;
    return 'http://127.0.0.1:8787';
  }
  // The Android emulator reaches the host machine's loopback via 10.0.2.2.
  // On Windows and Linux desktop the backend runs on the same machine.
  if (defaultTargetPlatform == TargetPlatform.android) {
    return 'http://10.0.2.2:8787';
  }
  return 'http://127.0.0.1:8787';
}

String _extractError(String body, int status) {
  try {
    final v = jsonDecode(body);
    if (v is Map && v['error'] != null) return '${v['error']}';
  } catch (_) {}
  final text = body.trim();
  if (text.isEmpty) return 'Request failed (HTTP $status)';
  return text.length > 500 ? '${text.substring(0, 500)}…' : text;
}

class ApiClient {
  final String baseUrl;
  final http.Client _client = http.Client();

  ApiClient(this.baseUrl);

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse('$baseUrl$path');
    if (query == null || query.isEmpty) return base;
    return base.replace(queryParameters: {...base.queryParameters, ...query});
  }

  Future<dynamic> _send(String method, String path, {Map<String, String>? query, dynamic body, Duration timeout = const Duration(seconds: 60)}) async {
    try {
      final uri = _uri(path, query);
      final headers = <String, String>{'accept': 'application/json'};
      http.Response resp;
      switch (method) {
        case 'GET':
          resp = await _client.get(uri, headers: headers).timeout(timeout);
          break;
        case 'POST':
          headers['content-type'] = 'application/json';
          resp = await _client.post(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(timeout);
          break;
        case 'PUT':
          headers['content-type'] = 'application/json';
          resp = await _client.put(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(timeout);
          break;
        case 'PATCH':
          headers['content-type'] = 'application/json';
          resp = await _client.patch(uri, headers: headers, body: jsonEncode(body ?? {})).timeout(timeout);
          break;
        case 'DELETE':
          resp = await _client.delete(uri, headers: headers).timeout(timeout);
          break;
        default:
          throw ApiException('Unsupported method $method');
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        if (resp.body.isEmpty) return null;
        return jsonDecode(resp.body);
      }
      throw ApiException(_extractError(resp.body, resp.statusCode), status: resp.statusCode);
    } on ApiException {
      rethrow;
    } on TimeoutException {
      throw ApiException('The backend did not respond in time. Is it running at $baseUrl?');
    } catch (e) {
      throw ApiException('Cannot reach the backend at $baseUrl. Start it with `cargo run` in backend/. ($e)');
    }
  }

  Future<dynamic> get(String path, {Map<String, String>? query}) => _send('GET', path, query: query);
  Future<dynamic> post(String path, [dynamic body]) => _send('POST', path, body: body);
  Future<dynamic> put(String path, dynamic body) => _send('PUT', path, body: body);
  Future<dynamic> patch(String path, dynamic body) => _send('PATCH', path, body: body);
  Future<dynamic> delete(String path) => _send('DELETE', path);

  /// Streams chat events from POST /api/chat/stream (Server-Sent Events).
  Stream<ChatEvent> streamChat(ChatRequest request) async* {
    final http.Request req;
    try {
      req = http.Request('POST', _uri('/api/chat/stream'));
    } catch (e) {
      throw ApiException('Invalid backend URL: $baseUrl');
    }
    req.headers['content-type'] = 'application/json';
    req.headers['accept'] = 'text/event-stream';
    req.body = jsonEncode(request.toJson());

    final http.StreamedResponse resp;
    try {
      resp = await _client.send(req);
    } catch (e) {
      throw ApiException('Cannot reach the backend at $baseUrl. ($e)');
    }
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      final text = await resp.stream.bytesToString();
      throw ApiException(_extractError(text, resp.statusCode), status: resp.statusCode);
    }
    String buffer = '';
    await for (final chunk in resp.stream.transform(utf8.decoder)) {
      buffer += chunk;
      while (true) {
        final idx = buffer.indexOf('\n');
        if (idx < 0) break;
        var line = buffer.substring(0, idx);
        buffer = buffer.substring(idx + 1);
        if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trimLeft();
        if (data.isEmpty) continue;
        try {
          final decoded = jsonDecode(data);
          if (decoded is Map) {
            yield ChatEvent.fromJson(Map<String, dynamic>.from(decoded));
          }
        } catch (_) {
          // Ignore keep-alive or malformed frames.
        }
      }
    }
  }

  Future<dynamic> getConversation(String id) => get('/api/conversations/$id');

  Future<dynamic> cancelConversationTurn(String id) => post('/api/conversations/$id/cancel');

  Future<String> getText(String path) async {
    try {
      final resp = await _client.get(_uri(path), headers: {'accept': 'text/markdown, text/plain, */*'}).timeout(const Duration(seconds: 30));
      if (resp.statusCode >= 200 && resp.statusCode < 300) return resp.body;
      throw ApiException(_extractError(resp.body, resp.statusCode), status: resp.statusCode);
    } on ApiException {
      rethrow;
    } catch (e) {
      throw ApiException('Cannot reach the backend at $baseUrl. ($e)');
    }
  }

  Future<Map<String, dynamic>> health() async {
    final j = await get('/api/health');
    return Map<String, dynamic>.from(j as Map);
  }
}

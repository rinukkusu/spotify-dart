import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:spotify/spotify.dart';
import 'package:http/http.dart' as http;
import 'package:oauth2/oauth2.dart' as oauth2;

typedef InterceptorFunction = Function(String method, String url, Map<String, String>? headers, [String? body]);

/// Mock class for making requests
class SpotifyApiMock extends SpotifyApiBase {
  factory SpotifyApiMock.create() => SpotifyApiMock(SpotifyApiCredentials('clientId', 'clientSecret'));

  SpotifyApiMock(SpotifyApiCredentials credentials) : super.fromClient(MockClient(credentials));

  set mockHttpErrors(Iterator<MockHttpError> errors) => (client as MockClient)._mockHttpErrors = errors;

  set interceptor(InterceptorFunction? interceptor) => (client as MockClient).interceptFunction = interceptor;
}

class MockClient implements oauth2.Client {
  MockClient(
    SpotifyApiCredentials credentials, {
    Iterator<MockHttpError>? mockHttpErrors,
  }) {
    identifier = credentials.clientId;
    secret = credentials.clientSecret;
    _mockHttpErrors = mockHttpErrors;
  }

  InterceptorFunction? interceptFunction;

  void _intercept(
    String method,
    String url,
    Map<String, String>? headers, [
    String? body,
  ]) {
    _recordCall(method, url);
    if (interceptFunction != null) {
      interceptFunction!(method, url, headers, body);
    }
  }

  /// Records every request in the directory `SPOTIFY_API_CALLS` points to, if set.
  /// `tool/api_report.dart` uses it to see which endpoints the library calls.
  /// Every isolate gets its own file, since test suites run concurrently.
  static final File? _callsFile = _createCallsFile();

  static File? _createCallsFile() {
    final directory = Platform.environment['SPOTIFY_API_CALLS'];
    if (directory == null) return null;
    return File('$directory/${pid}_${Isolate.current.hashCode}_${DateTime.now().microsecondsSinceEpoch}.txt');
  }

  void _recordCall(String method, String url) {
    _callsFile?.writeAsStringSync('$method $url\n', mode: FileMode.append, flush: true);
  }

  @override
  String? identifier;

  @override
  String? secret;

  Iterator<MockHttpError>? _mockHttpErrors;

  MockHttpError? _getMockError() {
    if (_mockHttpErrors != null && _mockHttpErrors!.moveNext()) {
      return _mockHttpErrors!.current;
    }
    return null;
  }

  String _readPath(Uri url, {String? method}) {
    final regexString =
        url.host.contains('api.spotify.com') ? r'api.spotify.com\/([A-Za-z0-9/\-]+)\??' : r'api/([A-Za-z0-9/\-]+)\??';

    final regex = RegExp(regexString);
    final urlString = url.toString();
    var partialPath = regex.firstMatch(urlString)!.group(1)!;
    // POST to /v1/me/playlists returns a single Playlist, not a paged list
    if (method == 'POST' && partialPath == 'v1/me/playlists') {
      partialPath = 'v1/me/playlists-create';
    }
    if (['PUT', 'POST', 'DELETE'].contains(method) &&
        partialPath.startsWith('v1/playlists/') &&
        partialPath.endsWith('/items')) {
      partialPath = '$partialPath-update';
    }
    final file = File('test/data/$partialPath.json');
    return file.readAsStringSync();
  }

  @override
  void close() {
    throw 'Not implemented';
  }

  @override
  Future<http.Response> delete(
    url, {
    Object? body,
    Encoding? encoding,
    Map<String, String>? headers,
  }) async {
    _intercept('DELETE', url.toString(), headers);
    final err = _getMockError();
    if (err != null) {
      return createErrorResponse(err);
    }
    return createSuccessResponse(_readPath(url, method: 'DELETE'));
  }

  @override
  Future<http.Response> get(url, {Map<String, String>? headers}) async {
    _intercept('GET', url.toString(), headers);
    final err = _getMockError();
    if (err != null) {
      return createErrorResponse(err);
    }
    return createSuccessResponse(_readPath(url));
  }

  @override
  Future<http.Response> head(url, {Map<String, String>? headers}) async {
    _intercept('HEAD', url.toString(), headers);
    return createSuccessResponse();
  }

  @override
  Future<http.Response> patch(
    url, {
    Map<String, String>? headers,
    body,
    Encoding? encoding,
  }) {
    throw 'Not implemented';
  }

  @override
  Future<http.Response> post(
    url, {
    Map<String, String>? headers,
    body,
    Encoding? encoding,
  }) async {
    _intercept('POST', url.toString(), headers, body.toString());
    final err = _getMockError();
    if (err != null) {
      return createErrorResponse(err);
    }
    return createSuccessResponse(_readPath(url, method: 'POST'));
  }

  @override
  Future<http.Response> put(
    url, {
    Map<String, String>? headers,
    body,
    Encoding? encoding,
  }) async {
    _intercept('PUT', url.toString(), headers, body.toString());
    return createSuccessResponse(_readPath(url, method: 'PUT'));
  }

  @override
  Future<String> read(url, {Map<String, String>? headers}) {
    throw 'Not implemented';
  }

  @override
  Future<Uint8List> readBytes(url, {Map<String, String>? headers}) {
    throw 'Not implemented';
  }

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    _intercept(request.method, request.url.toString(), request.headers);
    final err = _getMockError();
    if (err != null) {
      return http.StreamedResponse(
        Stream.error(err),
        err.statusCode!,
      );
    }
    if (request.method == 'DELETE' &&
        request.url.path.startsWith('/v1/playlists/') &&
        request.url.path.endsWith('/items')) {
      return http.StreamedResponse(
        Stream.value(utf8.encode(_readPath(request.url, method: 'DELETE'))),
        HttpStatus.ok,
      );
    }
    return http.StreamedResponse(const Stream.empty(), HttpStatus.ok);
  }

  @override
  oauth2.Credentials get credentials => oauth2.Credentials(
        'accessToken',
        refreshToken: 'refreshToken',
        tokenEndpoint: Uri.parse('tokenEndpoint.com'),
        scopes: ['scope1', 'scope2'],
        expiration: DateTime.fromMillisecondsSinceEpoch(8000),
      );

  @override
  Future<oauth2.Client> refreshCredentials([List<String>? newScopes]) async {
    throw 'Not implemented';
  }

  http.Response createSuccessResponse([String body = '']) {
    /// necessary due to using Latin-1 encoding per default.
    /// https://stackoverflow.com/questions/52990816/dart-json-encodedata-can-not-accept-other-language
    return http.Response(
      body,
      200,
      headers: {
        HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
      },
    );
  }

  http.Response createErrorResponse(MockHttpError error) {
    return http.Response(
      _wrapMessageToJson(error),
      error.statusCode!,
      headers: {
        HttpHeaders.contentTypeHeader: 'application/json; charset=utf-8',
      }..addAll(error.headers ?? {}),
    );
  }

  String _wrapMessageToJson(MockHttpError error) => jsonEncode({
        'error': {
          'status': error.statusCode,
          'message': error.message,
          if (error.reason != null) 'reason': error.reason,
        },
      });
}

class MockHttpError {
  int? statusCode;
  String? message;
  Map<String, String>? headers;

  String? reason;

  MockHttpError({this.statusCode, this.message, this.headers, this.reason}) {
    headers;
  }
}

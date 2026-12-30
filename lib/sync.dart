/// Profile sync with the Chrome extension on the same Chromebook.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import 'controller.dart';
import 'engine.dart';
import 'profile_transfer.dart';

/// The Android side of the ChromeOS-internal network. Binding only this address
/// keeps the listener off Wi-Fi and Ethernet.
const _address = '100.115.92.2';

/// ChromeOS itself, the only client accepted.
const _host = '100.115.92.1';
const _port = 38471;
const _maxBody = 256 * 1024;
const _maxAttempts = 5;
const pairingLifetime = Duration(minutes: 2);

typedef SyncReply = (int status, Map<String, Object?> body);

SyncReply _error(int status, String message) => (status, {'error': message});

class SyncService extends ChangeNotifier {
  SyncService(this.c);
  final Controller c;

  bool enabled = false;
  String? problem;

  /// The pairing code on offer, if any.
  String? code;
  String? _token;
  bool get paired => _token != null;

  int _attempts = 0;
  Timer? _expiry;
  HttpServer? _server;
  Future<void> _transition = Future.value();
  bool _closed = false;

  Future<void> load() async {
    try {
      enabled = await c.prefs.getString('sync') == 'true';
      final token = await c.prefs.getString('syncToken');
      _token = token == null || token.isEmpty ? null : token;
    } catch (e) {
      c.fail('Could not read sync settings: $e');
    }
    await resume();
  }

  Future<void> setEnabled(bool value) async {
    if (!await c.store('sync', '$value')) return;
    enabled = value;
    if (!value) cancelPairing();
    _update();
    await _apply();
  }

  /// Retries listening, for example after the network was unavailable.
  Future<void> resume() => enabled ? _apply() : Future.value();

  /// Serializes starting and stopping so quick toggles settle on the last one.
  Future<void> _apply() => _transition = _transition.then((_) async {
    if (_closed || !c.chromebook) return;
    if (!enabled) {
      await _server?.close(force: true);
      _server = null;
      problem = null;
      await c.call('sync', {'enabled': false});
    } else {
      // The foreground service keeps the process reachable behind Chrome.
      await c.call('sync', {'enabled': true});
      if (_server == null) {
        try {
          final server = await HttpServer.bind(_address, _port);
          if (_closed) {
            await server.close(force: true);
            return;
          }
          server.idleTimeout = const Duration(seconds: 15);
          server.listen(_handle);
          _server = server;
          problem = null;
        } on SocketException catch (e) {
          problem = 'Cannot listen for Chrome: ${e.message}';
        }
      }
    }
    _update();
  });

  void startPairing() {
    _expiry?.cancel();
    code = '${Random.secure().nextInt(100000000)}'.padLeft(8, '0');
    _attempts = 0;
    _expiry = Timer(pairingLifetime, cancelPairing);
    _update();
  }

  void cancelPairing() {
    _expiry?.cancel();
    if (code == null) return;
    code = null;
    _update();
  }

  Future<void> revoke() async {
    cancelPairing();
    if (!await c.store('syncToken', '')) return;
    _token = null;
    _update();
  }

  void _update() {
    if (!_closed) notifyListeners();
  }

  @override
  void dispose() {
    _closed = true;
    _expiry?.cancel();
    _server?.close(force: true);
    _server = null;
    super.dispose();
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final SyncReply reply;
      final method = request.method;
      if (request.connectionInfo?.remoteAddress.address != _host) {
        reply = _error(403, 'Only this Chromebook can sync.');
      } else if (method != 'POST' && method != 'PUT') {
        reply = await respond(
          method,
          request.uri.path,
          authorization: request.headers.value('authorization'),
        );
      } else if (request.headers.contentType?.mimeType != 'application/json') {
        // Web pages cannot send this type here without a CORS preflight.
        reply = _error(400, 'Expected a JSON body.');
      } else {
        final bytes = BytesBuilder(copy: false);
        await for (final chunk in request.timeout(
          const Duration(seconds: 10),
        )) {
          bytes.add(chunk);
          if (bytes.length > _maxBody) break;
        }
        reply = bytes.length > _maxBody
            ? _error(400, 'The request is too large.')
            : await respond(
                method,
                request.uri.path,
                authorization: request.headers.value('authorization'),
                body: bytes.takeBytes(),
              );
      }
      final (status, body) = reply;
      request.response
        ..statusCode = status
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(body));
      await request.response.close();
    } on IOException {
      // The client went away.
    } on TimeoutException {
      request.response.statusCode = 400;
      unawaited(request.response.close().catchError((_) {}));
    }
  }

  /// Answers one request from an already accepted client.
  Future<SyncReply> respond(
    String method,
    String path, {
    String? authorization,
    List<int>? body,
  }) async {
    try {
      switch ((method, path)) {
        case ('GET', '/v1/status'):
          return (200, {'app': 'thumbctrl', 'version': 1});
        case ('POST', '/v1/pair'):
          return await _pair(_json(body));
        case ('GET' || 'PUT', '/v1/profiles'):
          if (_token == null || authorization != 'Bearer $_token') {
            return _error(401, 'Pair this extension with Android again.');
          }
          if (!c.loaded) {
            return _error(500, 'Android could not read its saved profiles.');
          }
          return method == 'GET'
              ? (200, c.syncSnapshot())
              : await _replace(_json(body));
        default:
          return _error(404, 'Not found.');
      }
    } on FormatException catch (e) {
      return _error(400, e.message);
    }
  }

  Map<String, dynamic> _json(List<int>? body) {
    final dynamic data = jsonDecode(utf8.decode(body ?? const []));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('Expected a JSON object.');
    }
    return data;
  }

  Future<SyncReply> _pair(Map<String, dynamic> data) async {
    final entered = data['code'];
    if (entered is! String) {
      throw const FormatException('Enter the pairing code.');
    }
    if (code == null) {
      return _error(401, 'Create a new pairing code on Android.');
    }
    if (entered != code) {
      if (++_attempts >= _maxAttempts) cancelPairing();
      return _error(401, 'Wrong pairing code.');
    }
    // Single use, even while the token is being saved.
    cancelPairing();
    final token = randomId(32);
    if (!await c.store('syncToken', token)) {
      return _error(500, 'Android could not save the pairing.');
    }
    _token = token;
    _update();
    return (200, {'token': token});
  }

  Future<SyncReply> _replace(Map<String, dynamic> data) async {
    final revision = data['revision'], rows = data['profiles'];
    if (revision is! String || rows is! List || rows.isEmpty) {
      throw const FormatException(
        'Expected a revision and at least one profile.',
      );
    }
    if (revision != c.revision) {
      return _error(409, 'Profiles changed on Android. Sync again.');
    }
    if (c.mode != Mode.live || c.saving) {
      return _error(409, 'Finish editing on Android, then sync again.');
    }
    final ids = <String>{}, names = <String>{};
    final profiles = <SyncProfile>[];
    for (final row in rows) {
      if (row is! Map<String, dynamic>) {
        throw const FormatException('Invalid profile.');
      }
      final id = row['id'], controllers = row['controllers'];
      if (id is! String || id.isEmpty || id.length > 128 || !ids.add(id)) {
        throw const FormatException('Invalid or repeated profile id.');
      }
      final name = decodeName(row['name']);
      if (!names.add(name.toLowerCase())) {
        throw FormatException('Profile name “$name” is used twice.');
      }
      if (controllers is! List || controllers.length > 2) {
        throw FormatException('“$name” needs at most two controllers.');
      }
      profiles.add((
        id: id,
        name: name,
        controllers: [
          for (final config in controllers) decodeConfig(config, c),
        ],
      ));
    }
    final Gestures? gestures = data['gestures'] == null
        ? null
        : _gestures(data['gestures']);
    if (!await c.replaceProfiles(profiles, gestures)) {
      return _error(500, c.error ?? 'Android could not save the profiles.');
    }
    return (200, c.syncSnapshot());
  }

  Gestures _gestures(Object? data) {
    if (data is! Map<String, dynamic> ||
        [
          'threshold',
          'interval',
          'window',
          'comboWindow',
        ].any((k) => data[k] is! int) ||
        ['beep', 'vibrate', 'highlight'].any((k) => data[k] is! bool) ||
        data['volume'] is! num) {
      throw const FormatException('Invalid gesture settings.');
    }
    final gestures = Gestures.fromJson(data);
    if (gestures.error != null) throw FormatException(gestures.error!);
    return gestures;
  }
}

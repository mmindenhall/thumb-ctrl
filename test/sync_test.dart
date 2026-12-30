import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thumbctrl/controller.dart';
import 'package:thumbctrl/engine.dart';
import 'package:thumbctrl/sync.dart';

class _Storage extends Fake implements SharedPreferencesAsync {
  final values = <String, String>{};
  @override
  Future<String?> getString(String key) async => values[key];
  @override
  Future<void> setString(String key, String value) async => values[key] = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Storage storage;

  setUp(() {
    storage = _Storage();
    messenger.setMockMethodCallHandler(Controller.channel, (call) async {
      if (call.method == 'status') {
        return {
          'bluetooth': 'Ready',
          'authorized': false,
          'api': 33,
          'actions': ['left', 'right'],
        };
      }
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(Controller.channel, null));

  Future<Controller> start() async {
    final c = Controller(storage, platform: TargetPlatform.android);
    await c.start();
    return c;
  }

  List<int> body(Object value) => utf8.encode(jsonEncode(value));
  Future<SyncReply> pair(Controller c, String code) =>
      c.sync.respond('POST', '/v1/pair', body: body({'code': code}));
  Future<String> token(Controller c) async {
    c.sync.startPairing();
    final (_, reply) = await pair(c, c.sync.code!);
    return 'Bearer ${reply['token']}';
  }

  Future<Map<String, dynamic>> read(Controller c, String auth) async {
    final (status, reply) = await c.sync.respond(
      'GET',
      '/v1/profiles',
      authorization: auth,
    );
    expect(status, 200);
    return jsonDecode(jsonEncode(reply));
  }

  Future<SyncReply> write(Controller c, String auth, Object value) => c.sync
      .respond('PUT', '/v1/profiles', authorization: auth, body: body(value));

  String wrong(String code) => code == '00000000' ? '00000001' : '00000000';

  testWidgets('profiles stay private until paired; codes and tokens expire', (
    tester,
  ) async {
    var c = await start();
    Future<int> get(String? auth) async =>
        (await c.sync.respond('GET', '/v1/profiles', authorization: auth)).$1;
    expect((await c.sync.respond('GET', '/v1/status')).$2, {
      'app': 'thumbctrl',
      'version': 1,
    });
    expect(await get(null), 401);
    expect(await get('Bearer null'), 401);
    expect((await pair(c, '12345678')).$1, 401);

    c.sync.startPairing();
    final guessed = c.sync.code!;
    for (var i = 0; i < 5; i++) {
      expect((await pair(c, wrong(guessed))).$1, 401);
    }
    expect((await pair(c, guessed)).$1, 401);

    c.sync.startPairing();
    final expired = c.sync.code!;
    await tester.pump(pairingLifetime);
    expect((await pair(c, expired)).$1, 401);

    c.sync.startPairing();
    final used = c.sync.code!;
    final (status, reply) = await pair(c, used);
    expect(status, 200);
    expect((await pair(c, used)).$1, 401);
    final auth = 'Bearer ${reply['token']}';
    c.dispose();
    c = await start();
    addTearDown(c.dispose);
    expect(await get(auth), 200);
    await c.sync.revoke();
    expect(await get(auth), 401);
  });

  testWidgets('profile ids survive renames and restarts', (tester) async {
    storage.values['profiles'] = jsonEncode({
      'active': 'Old',
      'profiles': {'Old': <String, Object>{}},
    });
    var c = await start();
    var auth = await token(c);
    final id = (await read(c, auth))['profiles'][0]['id'];
    c.dispose();
    c = await start();
    addTearDown(c.dispose);
    await c.renameProfile('New');
    await c.createProfile('Other');
    final profiles = (await read(c, auth))['profiles'] as List;
    expect(profiles.first['id'], id);
    expect(profiles.last['id'], isNot(id));
  });

  testWidgets('synced mappings keep local labels, extra slots and selection', (
    tester,
  ) async {
    var c = await start();
    await c.save('A', DeviceConfig.defaults('Local'));
    final auth = await token(c);
    var data = await read(c, auth);
    final activeId = data['profiles'][0]['id'];
    DeviceConfig remote(String action) => DeviceConfig(
      'Chrome',
      Mapping(action: action),
      const Mapping(action: 'left'),
      null,
    );
    final (status, _) = await write(c, auth, {
      'revision': data['revision'],
      'gestures': const Gestures(threshold: 375).toJson(),
      'profiles': [
        {'id': 'from-chrome', 'name': 'First', 'controllers': <Object>[]},
        {
          'id': activeId,
          'name': 'Renamed',
          'controllers': [remote('playPause'), remote('volumeUp')],
        },
      ],
    });
    expect(status, 200);
    expect(c.activeProfile, 'Renamed');
    expect(c.devices['A']!.config.label, 'Local');
    expect(c.devices['A']!.config.plus.action, 'playPause');

    c.dispose();
    c = await start();
    addTearDown(c.dispose);
    data = await read(c, auth);
    expect(data['profiles'][1]['controllers'], hasLength(2));
    expect(c.gestures.threshold, 375);
    await c.save('B', DeviceConfig.defaults('Second'));
    expect(c.devices['B']!.config.label, 'Second');
    expect(c.devices['B']!.config.plus.action, 'volumeUp');
    expect(c.spare, isEmpty);
    await c.selectProfile('First');
    expect(c.devices['A']!.config.plus.action, 'right');
    expect(c.devices['B']!.config.plus.action, 'right');
  });

  testWidgets('stale, busy and invalid writes change nothing', (tester) async {
    final c = await start();
    addTearDown(c.dispose);
    await c.save('A', DeviceConfig.defaults('Local'));
    final auth = await token(c);
    final data = await read(c, auth);
    final before = storage.values['profiles'];
    Map<String, dynamic> row({
      String id = 'x',
      String name = 'X',
      String action = 'right',
      int controllers = 1,
    }) => {
      'id': id,
      'name': name,
      'controllers': [
        for (var i = 0; i < controllers; i++)
          DeviceConfig(
            'Chrome',
            Mapping(action: action),
            const Mapping(action: 'left'),
            null,
          ).toJson(),
      ],
    };
    Future<int> put(
      List<Object> profiles, {
      String? revision,
      Object? gestures,
    }) async => (await write(c, auth, {
      'revision': revision ?? data['revision'],
      'profiles': profiles,
      'gestures': ?gestures,
    })).$1;

    expect(await put([row()], revision: 'old'), 409);
    c.switchMode(Mode.editing);
    expect(await put([row()]), 409);
    c.switchMode(Mode.live);
    for (final profiles in <List<Object>>[
      [],
      [row(action: 'ctrl+k')],
      [row(action: 'up')],
      [row(controllers: 3)],
      [row(), row(name: 'Y')],
      [row(), row(id: 'y', name: 'x')],
    ]) {
      expect(await put(profiles), 400, reason: jsonEncode(profiles));
    }
    expect(
      await put(
        [row()],
        gestures: {...const Gestures().toJson(), 'threshold': 1},
      ),
      400,
    );
    expect(storage.values['profiles'], before);

    // A local edit makes the earlier revision stale.
    await c.saveGestures(const Gestures(threshold: 400));
    expect(await put([row()]), 409);
  });
}

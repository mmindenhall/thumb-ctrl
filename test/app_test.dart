import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:thumbctrl/controller.dart';
import 'package:thumbctrl/engine.dart';
import 'package:thumbctrl/main.dart';
import 'package:thumbctrl/profile_transfer.dart';

import 'engine_test.dart' show capture;

class _Storage extends Fake implements SharedPreferencesAsync {
  final values = <String, String>{};
  final rejectWrites = ValueNotifier(false);
  @override
  Future<String?> getString(String key) async => values[key];
  @override
  Future<void> setString(String key, String value) async {
    if (rejectWrites.value) throw StateError('storage full');
    values[key] = value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final sent = <String>[];
  final connections = <String>[];
  final taps = capture('01-repeated-presses');
  late _Storage storage;
  Future<void> event(String method, Map<String, Object> args) async {
    await messenger.handlePlatformMessage(
      Controller.channel.name,
      const StandardMethodCodec().encodeMethodCall(MethodCall(method, args)),
      (_) {},
    );
  }

  Future<void> connect(String id) =>
      event('state', {'id': id, 'state': 'connected'});
  Future<void> packet(String id, int i) =>
      event('packet', {'id': id, 'data': taps[i]});
  Future<Controller> start(TargetPlatform platform) async {
    final c = Controller(storage, platform: platform);
    await c.start();
    return c;
  }

  setUp(() {
    storage = _Storage();
    sent.clear();
    connections.clear();
    messenger.setMockMethodCallHandler(Controller.channel, (call) async {
      if (call.method == 'connect' || call.method == 'disconnect') {
        connections.add(call.method);
      }
      if (call.method == 'status') {
        return {
          'bluetooth': 'Ready',
          'authorized': false,
          'api': 33,
          'actions': ['left', 'right'],
        };
      }
      if (call.method == 'send') sent.add(call.arguments['action']);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(Controller.channel, null));
  testWidgets(
    'two controllers survive restart, Test and Identify cannot leak held inputs',
    (tester) async {
      var c = await start(TargetPlatform.android);
      await c.save('A', DeviceConfig.defaults('First'));
      await c.save(
        'B',
        DeviceConfig(
          'Second',
          const Mapping(action: 'volumeUp'),
          const Mapping(action: 'volumeDown'),
          null,
        ),
      );
      await c.setTheme(ThemeMode.dark);
      c.dispose();
      c = await start(TargetPlatform.android);
      addTearDown(c.dispose);
      expect(c.theme, ThemeMode.dark);
      await connect('B');
      await connect('A');
      c.switchMode(Mode.identify);
      await packet('B', 0);
      expect(c.identified, 'B');
      await packet('B', 1);
      c.switchMode(
        Mode.test,
        device: c.devices['A'],
        draft: DeviceConfig(
          'Unsaved',
          const Mapping(action: 'stop'),
          const Mapping(action: 'previous'),
          null,
        ),
      );
      await packet('A', 0);
      await packet('B', 2);
      expect(c.events.join(), contains('Unsaved  +  ·  Stop  #1'));
      expect(c.events.join(), contains('Second  +  ·  Volume up  #1'));
      c.switchMode(Mode.live);
      await packet('A', 0);
      await packet('A', 1);
      await packet('B', 3);
      expect(sent, isEmpty);
      await packet('B', 4);
      await packet('A', 2);
      expect(sent, ['volumeUp', 'right']);
      await event('state', {'id': 'A', 'state': 'disconnected'});
      await tester.pump(const Duration(seconds: 1));
      expect(sent, ['volumeUp', 'right']);
    },
  );
  testWidgets(
    'legacy mappings migrate and copies remain independent across restarts',
    (tester) async {
      storage.values['devices'] = jsonEncode({
        'A': {
          'label': 'Left',
          'plus': {'action': 'playPause', 'doubleAction': 'next'},
          'minus': {'action': 'previous'},
          'combo': 'stop',
        },
      });
      var c = await start(TargetPlatform.android);
      expect(c.activeProfile, 'Default');
      await c.saveGestures(const Gestures(threshold: 325));
      await c.createProfile('Netflix', duplicate: true);
      expect(c.devices['A']!.config.plus.doubleAction, 'next');
      expect(c.devices['A']!.config.combo, 'stop');
      await c.save('A', DeviceConfig.defaults('Renamed'));
      await c.save('B', DeviceConfig.defaults('Second'));
      await c.renameProfile('Disney+');
      expect(await c.createProfile('  disney+  '), isFalse);
      expect(await c.renameProfile('  '), isFalse);
      c.dispose();
      c = await start(TargetPlatform.android);
      addTearDown(c.dispose);
      expect(c.activeProfile, 'Disney+');
      expect(c.devices['A']!.config.plus.action, 'right');
      await c.selectProfile('Default');
      expect(c.devices['A']!.config.label, 'Renamed');
      expect(c.devices['A']!.config.plus.action, 'playPause');
      expect(c.devices['A']!.config.combo, 'stop');
      expect(c.devices['B']!.config.minus.action, 'left');
      expect(c.gestures.threshold, 325);
      await c.save('B', null);
      await c.selectProfile('Disney+');
      expect(c.devices.keys, ['A']);
      await c.deleteProfile();
      expect(c.activeProfile, 'Default');
      expect(await c.deleteProfile(), isFalse);
    },
  );

  testWidgets(
    'switch cancels repeats and pending double-clicks without reconnecting',
    (tester) async {
      final c = await start(TargetPlatform.android);
      addTearDown(c.dispose);
      await c.save('A', DeviceConfig.defaults('Left'));
      await c.save(
        'B',
        DeviceConfig(
          'Right',
          const Mapping(action: 'previous', doubleAction: 'stop'),
          const Mapping(action: 'next'),
          null,
        ),
      );
      await c.createProfile('Movie');
      await c.save(
        'A',
        DeviceConfig(
          'Left',
          const Mapping(action: 'playPause'),
          const Mapping(action: 'left'),
          null,
        ),
      );
      await c.selectProfile('Default');
      await connect('B');
      await connect('A');
      connections.clear();
      await packet('A', 0);
      await packet('B', 0);
      await packet('B', 1);
      await c.selectProfile('Movie');
      await packet('A', 0);
      await tester.pump(const Duration(seconds: 1));
      expect(sent, ['right']);
      await packet('A', 1);
      await packet('A', 2);
      await packet('A', 3);
      await packet('B', 2);
      await packet('B', 3);
      expect(sent, ['right', 'playPause', 'right']);
      expect(connections, isEmpty);
      storage.rejectWrites.value = true;
      expect(await c.selectProfile('Default'), isFalse);
      expect(c.activeProfile, 'Movie');
      await packet('A', 4);
      await packet('A', 5);
      expect(sent.last, 'playPause');
      expect(c.error, contains('storage full'));
    },
  );

  testWidgets(
    'manual profile selector and confirmed deletion on a narrow screen',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 720);
      addTearDown(tester.view.reset);
      final c = await start(TargetPlatform.android);
      addTearDown(c.dispose);
      await c.save('A', DeviceConfig.defaults('Controller'));
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      Future<void> tap(String text) async {
        await tester.tap(find.text(text).last);
        await tester.pumpAndSettle();
      }

      Future<void> name(String operation, String name) async {
        await tap('Manage');
        await tap('$operation profile');
        await tester.enterText(find.byType(TextFormField), name);
        await tap(operation);
      }

      await name('Create', 'Netflix');
      expect(c.activeProfile, 'Netflix');
      await name('Duplicate', 'Disney');
      await name('Rename', 'Disney+');
      expect(c.activeProfile, 'Disney+');
      await tap('Disney+');
      await tap('Netflix');
      expect(c.activeProfile, 'Netflix');
      await tap('Manage');
      await tap('Delete profile');
      await tap('Cancel');
      expect(c.activeProfile, 'Netflix');
      await tap('Manage');
      await tap('Delete profile');
      await tap('Delete');
      expect(c.activeProfile, 'Default');
      expect(c.profileNames, ['Default', 'Disney+']);
    },
  );

  testWidgets(
    'portable files preserve gestures but exclude local identity and unsupported actions',
    (tester) async {
      final desktop = await start(TargetPlatform.windows);
      await desktop.save(
        'private-device-id',
        DeviceConfig(
          'Remote',
          const Mapping(
            action: 'ctrl+shift+a',
            hold: Hold.longPress,
            alternate: 'playPause',
            doubleAction: 'volumeUp',
          ),
          const Mapping(action: 'left'),
          'mute',
        ),
      );
      final file = ProfileFile.active(desktop);
      final bytes = file.encode();
      expect(utf8.decode(bytes), isNot(contains('private-device-id')));
      expect(file.filename, endsWith('.thumbctrl'));
      final decoded = ProfileFile.decode(bytes, desktop).controllers.single;
      expect(decoded.plus.alternate, 'playPause');
      expect(decoded.plus.doubleAction, 'volumeUp');
      expect(decoded.combo, 'mute');
      expect(decoded.plus.action, 'ctrl+shift+a');
      desktop.dispose();
      final mobile = await start(TargetPlatform.android);
      addTearDown(mobile.dispose);
      expect(() => ProfileFile.decode(bytes, mobile), throwsFormatException);
      for (final value in [
        'not json',
        '{}',
        '{"format":"thumbctrl","version":2}',
        utf8.decode(bytes).replaceFirst('"longPress"', 'false'),
      ]) {
        expect(
          () => ProfileFile.decode(utf8.encode(value), mobile),
          throwsFormatException,
        );
      }
    },
  );
  testWidgets(
    'cold and warm Android opens review mappings and never overwrite a profile',
    (tester) async {
      final c = await start(TargetPlatform.android);
      addTearDown(c.dispose);
      await c.save('local', DeviceConfig.defaults('Local'));
      final file = ProfileFile('Default', [
        DeviceConfig(
          'Source',
          const Mapping(action: 'volumeUp'),
          const Mapping(action: 'volumeDown'),
          'playPause',
        ),
      ]);
      await event('openProfile', {'bytes': file.encode()});
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      expect(find.textContaining('Volume up'), findsOneWidget);
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already in use'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField), 'Movies');
      await tester.tap(find.text('Import'));
      await tester.pumpAndSettle();
      expect(c.activeProfile, 'Movies');
      expect(c.devices['local']!.config.label, 'Local');
      expect(c.devices['local']!.config.combo, 'playPause');
      await event('openProfile', {'bytes': file.encode()});
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(c.profileNames, ['Default', 'Movies']);
      await c.selectProfile('Default');
      expect(c.devices['local']!.config.plus.action, 'right');
      expect(sent, isEmpty);
    },
  );
  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.android,
  ]) {
    testWidgets('$platform uses platform-specific profile transfer commands', (
      tester,
    ) async {
      final c = await start(platform);
      addTearDown(c.dispose);
      await c.save('local', DeviceConfig.defaults('Local'));
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Manage'));
      await tester.pumpAndSettle();
      expect(find.text('Import profile'), findsOneWidget);
      expect(
        find.text('Export profile'),
        c.android ? findsNothing : findsOneWidget,
      );
      expect(
        find.text('Share profile'),
        c.android ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('media actions work without Accessibility; preview never sends', (
    tester,
  ) async {
    final c = await start(TargetPlatform.android);
    addTearDown(c.dispose);
    for (final key in androidMedia.keys) {
      await c.save(
        'A',
        DeviceConfig(
          'Remote',
          Mapping(action: key),
          const Mapping(action: 'left'),
          null,
        ),
      );
      await connect('A');
      c.switchMode(Mode.test);
      await packet('A', 0);
      await packet('A', 1);
      expect(c.events.join(), contains(actionName(key)));
      c.switchMode(Mode.live);
      await packet('A', 2);
      await packet('A', 3);
    }
    expect(sent, androidMedia.keys.toList());
  });
  testWidgets(
    'shared gesture preview, discard, save across restart and reset',
    (tester) async {
      var c = await start(TargetPlatform.macOS);
      await c.save('A', DeviceConfig.defaults('First'));
      await c.save('B', DeviceConfig.defaults('Second'));
      await connect('A');
      await connect('B');
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Settings');
      await tap('Gestures');
      await tester.enterText(find.byType(TextFormField).first, '400');
      await tester.pump();
      await tap('Test');
      await packet('A', 0);
      await packet('B', 0);
      await tester.pump(const Duration(milliseconds: 350));
      expect(c.counts, {'A:right': 1, 'B:right': 1});
      await tester.pump(const Duration(milliseconds: 60));
      expect(c.counts, {'A:right': 2, 'B:right': 2});
      expect(sent, isEmpty);
      await tap('Adjust settings');
      await tap('Discard');
      expect(c.gestures.threshold, 250);
      await tap('Gestures');
      await tester.enterText(find.byType(TextFormField).first, '400');
      await tester.pump();
      await tap('Save');
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      c = await start(TargetPlatform.macOS);
      addTearDown(c.dispose);
      expect(c.gestures.threshold, 400);
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      await tap('Settings');
      await tap('Gestures');
      await tester.scrollUntilVisible(
        find.text('Reset gestures to defaults'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tap('Reset gestures to defaults');
      await tap('Save');
      expect(c.gestures.threshold, 250);
    },
  );

  testWidgets('a long-press draft replaces repeat and requires an action', (
    tester,
  ) async {
    final c = await start(TargetPlatform.android);
    addTearDown(c.dispose);
    await c.save('A', DeviceConfig.defaults('First'));
    await connect('A');
    await tester.pumpWidget(MainApp(c));
    await tester.pumpAndSettle();
    Future<void> tap(String label) async {
      await tester.ensureVisible(find.text(label));
      await tester.pumpAndSettle();
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }

    await tap('Edit mappings');
    await tap('Long press');
    expect(find.textContaining('Choose a long-press action'), findsOneWidget);
    await tap('Long-press action');
    await tap('Play / pause');
    await tap('Test');
    await packet('A', 0);
    await tester.pump(const Duration(milliseconds: 249));
    expect(c.counts, isEmpty);
    await tester.pump(const Duration(milliseconds: 1));
    expect(c.counts, {'A:playPause': 1});
    await tester.pump(const Duration(milliseconds: 500));
    await packet('A', 1);
    expect(c.counts, {'A:playPause': 1});
    expect(sent, isEmpty);
    await tap('Adjust settings');
    await tap('Save');
    expect(c.devices['A']!.config.plus.hold, Hold.longPress);
    expect(c.devices['A']!.config.minus.hold, Hold.repeat);
  });

  testWidgets('diagnostic delay and cancellation isolate real commands', (
    tester,
  ) async {
    final c = await start(TargetPlatform.android);
    addTearDown(c.dispose);
    c.probe('right');
    await tester.pump(const Duration(seconds: 4));
    expect(sent, isEmpty);
    c.cancelProbe();
    await tester.pump(const Duration(seconds: 2));
    expect(sent, isEmpty);
    for (final a in ['left', 'right']) {
      c.probe(a);
      await tester.pump(const Duration(seconds: 5));
    }
    expect(sent, ['left', 'right']);
    expect(c.mode, Mode.live);
  });
  for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
    testWidgets('$platform: desktop media taps and volume repeats', (
      tester,
    ) async {
      final c = await start(platform);
      addTearDown(c.dispose);
      await c.save('A', DeviceConfig.defaults('Remote'));
      await connect('A');
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      for (final (label, id) in [
        ('Previous track', 'previous'),
        ('Play / pause', 'playPause'),
        ('Next track', 'next'),
        ('Mute', 'mute'),
        ('Volume down', 'volumeDown'),
        ('Volume up', 'volumeUp'),
      ]) {
        await tap('Edit mappings');
        await tap('Single press');
        await tap(label);
        final volume = id.startsWith('volume');
        expect(find.text('Repeat'), volume ? findsOneWidget : findsNothing);
        if (volume) await tap('Repeat');
        await tap('Save');
        expect(
          c.devices['A']!.config.plus.hold,
          volume ? Hold.repeat : Hold.single,
        );
        await packet('A', 0);
        await tester.pump(const Duration(milliseconds: 260));
        await packet('A', 1);
        await tester.pumpAndSettle();
        expect(sent, volume ? [id, id] : [id]);
        sent.clear();
      }
    });
  }
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('$platform: edit, preview, discard and save in both themes', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = platform == TargetPlatform.android
          ? const Size(380, 740)
          : const Size(900, 700);
      addTearDown(tester.view.reset);
      final c = await start(platform);
      addTearDown(c.dispose);
      await c.save('A', DeviceConfig.defaults('Controller A'));
      await connect('A');
      await tester.pumpWidget(MainApp(c));
      await tester.pumpAndSettle();
      Future<void> tap(String label) async {
        await tester.ensureVisible(find.text(label));
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
      }

      await tap('Settings');
      await tap('Dark');
      expect(c.theme, ThemeMode.dark);
      await tap('Controllers');
      await tap('Edit mappings');
      await tester.enterText(find.byType(TextFormField).first, 'Preview');
      await tap('Test');
      await packet('A', 0);
      await packet('A', 1);
      await tester.pump();
      expect(sent, isEmpty);
      expect(find.textContaining('Right  #1'), findsOneWidget);
      await tap('Adjust settings');
      await tap('Discard');
      expect(find.text('Controller A'), findsOneWidget);
      await tap('Edit mappings');
      await tap('Single press');
      if (c.android) {
        await tap('Volume up');
      } else {
        expect(find.text('Stop'), findsNothing);
        await tap('Mute');
        expect(find.text('Repeat'), findsNothing);
        await tap('Test');
        await packet('A', 2);
        await packet('A', 3);
        await tester.pump();
        expect(find.textContaining('Mute  #1'), findsOneWidget);
        expect(sent, isEmpty);
        await tap('Adjust settings');
        await tap('Single press');
        await tap('Keyboard shortcut');
        await tap('Record shortcut');
        await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyK);
        await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
        await tester.pumpAndSettle();
        await tap('Use shortcut');
      }
      await tap('Save');
      await packet('A', 2);
      await packet('A', 3);
      await tester.pumpAndSettle();
      expect(sent, [c.android ? 'volumeUp' : 'ctrl+k']);
      await tap('Edit mappings');
      await tester.scrollUntilVisible(
        find.text('Reset both mappings to defaults'),
        240,
        scrollable: find.byType(Scrollable).first,
      );
      await tap('Reset both mappings to defaults');
      await tap('Save');
      expect(c.devices['A']!.config.plus.action, 'right');
    });
  }
}

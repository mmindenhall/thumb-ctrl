import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thumbctrl/engine.dart';

const plus = '+';
const minus = '−';

Uint8List notification(
  int plusState,
  int minusState,
  int plusCounter,
  int minusCounter,
) {
  final bytes = Uint8List.fromList([
    0xFE, 0xEF, 0xFF, 0xEE, 0x02, 0x06, //
    plusState, minusState, plusCounter, minusCounter, 0x5D, 0, 0, 0,
  ]);
  final sum = bytes.sublist(5, 11).reduce((a, b) => a + b);
  bytes[12] = sum >> 8;
  bytes[13] = sum & 0xFF;
  return bytes;
}

List<Uint8List> capture(String name) => [
  for (final line in File('devices/cycplus-bc2/$name.txt').readAsLinesSync())
    if (line.contains(' to: ')) _bytes(line.split(' to: ').last.trim()),
];

Uint8List _bytes(String hex) => Uint8List.fromList([
  for (var i = 0; i < hex.length; i += 2)
    int.parse(hex.substring(i, i + 2), radix: 16),
]);

const right = Mapping(action: 'right');
const left = Mapping(action: 'left');

/// Simulates one BC2 and records what its engine does.
class Rig {
  Rig(
    this.async, {
    Mapping plusMapping = right,
    Mapping minusMapping = left,
    Gestures gestures = const Gestures(),
    String? combo,
    int counter = 0,
  }) {
    counters = {plus: counter, minus: counter};
    engine = Engine(
      plus: plusMapping,
      minus: minusMapping,
      gestures: gestures,
      combo: combo,
      now: () => async.elapsed.inMilliseconds,
      send: (button, action) => sent.add('$time $button $action'),
      feedback: (button, _) => beeps.add(time),
      log: (button, description) => logs.add('$button $description'),
    );
  }

  final FakeAsync async;
  late final Engine engine;
  late final Map<String, int> counters;
  final states = {plus: 0, minus: 0};
  final sent = <String>[];
  final beeps = <int>[];
  final logs = <String>[];
  int start = 0;

  int get time => async.elapsed.inMilliseconds - start;

  void emit(String button, int state) {
    states[button] = state;
    counters[button] = (counters[button]! + 1) & 0xFF;
    engine.packet(current);
  }

  Uint8List get current => notification(
    states[plus]!,
    states[minus]!,
    counters[plus]!,
    counters[minus]!,
  );

  void down([String button = plus]) => emit(button, 1);
  void up([String button = plus, int state = 3]) => emit(button, state);
  void wait(int ms) => async.elapse(Duration(milliseconds: ms));

  void tap([String button = plus, int held = 20]) {
    down(button);
    wait(held);
    up(button, 2);
  }

  /// Holds for [ms] from a clean record, then idles to expose late actions.
  void hold(int ms, {String button = plus}) {
    sent.clear();
    beeps.clear();
    start = async.elapsed.inMilliseconds;
    down(button);
    wait(ms);
    up(button);
    wait(5000);
  }

  List<int> get times => [for (final s in sent) int.parse(s.split(' ').first)];
  List<String> get actions => [for (final s in sent) s.split(' ').last];
}

void check(String name, void Function(FakeAsync async) body) {
  test(name, () {
    fakeAsync((async) {
      body(async);
      async.flushMicrotasks();
    });
  });
}

void main() {
  group('decoder', () {
    test('accepts every captured notification', () {
      final packets = [
        for (final name in [
          '01-repeated-presses',
          '02-long-presses',
          '03-double-clicks',
          '04-quick-taps',
          '05-simultaneous-presses',
          '06-post-reset',
          '09-counter-rollover',
        ])
          ...capture(name),
      ];
      expect(packets, hasLength(358));
      expect(packets.map(Bc2Packet.decode), everyElement(isNotNull));
    });

    test('reads fields', () {
      final packet = Bc2Packet.decode(capture('01-repeated-presses').first)!;
      expect(
        [
          packet.plusState,
          packet.minusState,
          packet.plusCounter,
          packet.minusCounter,
          packet.battery,
        ],
        [1, 3, 3, 2, 93],
      );
    });

    test('rejects malformed data', () {
      final good = notification(1, 3, 3, 2);
      Uint8List changed(int index, int value) =>
          Uint8List.fromList(good)..[index] = value;
      for (final bad in [
        Uint8List(0),
        good.sublist(0, 13),
        Uint8List.fromList([...good, 0]),
        changed(0, 0),
        changed(5, 7),
        changed(13, good[13] + 1),
        notification(6, 0, 1, 1),
      ]) {
        expect(Bc2Packet.decode(bad), isNull);
      }
    });
  });

  group('captures', () {
    const expected = {
      '01-repeated-presses': (5, 5),
      '02-long-presses': (1, 1),
      '03-double-clicks': (2, 2),
      '04-quick-taps': (5, 5),
      '05-simultaneous-presses': (5, 5),
      '06-post-reset': (1, 1),
      '09-counter-rollover': (140, 0),
    };
    for (final MapEntry(key: name, value: (p, m)) in expected.entries) {
      check('$name, including duplicate notifications', (async) {
        final rig = Rig(async);
        for (final data in capture(name)) {
          rig.engine.packet(data);
          rig.engine.packet(data);
        }
        expect(rig.actions.where((a) => a == 'right'), hasLength(p));
        expect(rig.actions.where((a) => a == 'left'), hasLength(m));
      });
    }

    check('simultaneous capture forms five combinations', (async) {
      final rig = Rig(async, combo: 'space');
      capture('05-simultaneous-presses').forEach(rig.engine.packet);
      expect(rig.sent, List.filled(5, '0 Both space'));
    });

    check('two devices replaying the same capture stay independent', (async) {
      final first = Rig(async, combo: 'space');
      final second = Rig(async, plusMapping: const Mapping(action: 'up'));
      for (final data in capture('05-simultaneous-presses')) {
        first.engine.packet(data);
        second.engine.packet(data);
      }
      expect(first.actions, List.filled(5, 'space'));
      expect(second.actions.where((a) => a == 'up'), hasLength(5));
      expect(second.actions.where((a) => a == 'left'), hasLength(5));
    });
  });

  group('presses', () {
    check('nine rapid taps act on button-down across rollover', (async) {
      final rig = Rig(async, counter: 250);
      for (var i = 0; i < 9; i++) {
        rig.down();
        expect(rig.sent, hasLength(i + 1));
        rig.wait(5);
        rig.up(plus, i.isEven ? 2 : 3);
        rig.wait(5);
      }
      rig.wait(5000);
      expect(rig.actions, List.filled(9, 'right'));
    });

    check('hardware hold states add nothing and do not restart', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(action: 'right', hold: Hold.repeat),
      );
      rig.down();
      rig.wait(200);
      rig.emit(plus, 4);
      rig.wait(125);
      rig.up(plus, 5);
      rig.wait(1000);
      expect(rig.times, [0, 250, 300]);
      expect(rig.beeps, isEmpty);
    });

    check('logs presses, gestures and durations', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(
          action: 'right',
          hold: Hold.longPress,
          alternate: 'up',
        ),
      );
      rig.hold(650);
      expect(rig.logs, ['+ down', '+ long press', '+ release (650 ms)']);
    });

    check('a lost release or lost press does not stick or invent', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(action: 'right', hold: Hold.repeat),
      );
      rig.down();
      rig.counters[plus] = rig.counters[plus]! + 2;
      rig.engine.packet(rig.current); // Release and new press were lost.
      rig.wait(100);
      rig.up();
      rig.counters[plus] = rig.counters[plus]! + 1;
      rig.up(); // The press of this release was lost.
      rig.wait(2000);
      expect(rig.sent, hasLength(2));
    });

    check('first packet: only an unambiguous press counts', (async) {
      for (final (data, count) in [
        (notification(1, 3, 9, 9), 1),
        (notification(3, 1, 9, 9), 1),
        (notification(4, 3, 9, 9), 0),
        (notification(3, 2, 9, 9), 0),
        (notification(1, 1, 9, 9), 0),
      ]) {
        final rig = Rig(async);
        rig.engine.packet(data);
        expect(rig.sent, hasLength(count));
      }
    });
  });

  group('repeat and long press', () {
    const repeating = Mapping(action: 'right', hold: Hold.repeat);
    const alternate = Mapping(
      action: 'right',
      hold: Hold.longPress,
      alternate: 'up',
    );

    check('repeat starts at 250 ms and stops immediately on release', (async) {
      final rig = Rig(async, plusMapping: repeating)..hold(249);
      expect(rig.times, [0]);
      rig.hold(375);
      expect(rig.times, [0, 250, 300, 350]);
      expect(rig.beeps, isEmpty);
    });

    check('single only never repeats', (async) {
      final rig = Rig(async)..hold(2000);
      expect(rig.times, [0]);
      expect(rig.beeps, isEmpty);
    });

    check('both buttons use the same custom timing for different holds', (
      async,
    ) {
      final rig = Rig(
        async,
        plusMapping: repeating,
        minusMapping: alternate,
        gestures: const Gestures(threshold: 350, interval: 100),
      );
      rig.down();
      rig.down(minus);
      rig.wait(525);
      rig.up();
      rig.up(minus);
      expect(rig.sent, ['0 + right', '350 + right', '350 − up', '450 + right']);
      expect(rig.beeps, [350]);
    });

    check('alternate action replaces the single action', (async) {
      final rig = Rig(async, plusMapping: alternate);
      rig.hold(249);
      expect(rig.sent, ['249 + right']);
      expect(rig.beeps, isEmpty);
      for (final held in [250, 2000]) {
        rig.hold(held);
        expect(rig.sent, ['250 + up']);
        expect(rig.beeps, [250]);
      }
    });

    check('alternate is inactive without recognition', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(action: 'right', alternate: 'up'),
      )..hold(2000);
      expect(rig.sent, ['0 + right']);
    });
  });

  group('double-click', () {
    const doubled = Mapping(action: 'right', doubleAction: 'up');

    check('single tap waits for the window after release', (async) {
      final rig = Rig(async, plusMapping: doubled)..tap();
      rig.wait(249);
      expect(rig.sent, isEmpty);
      rig.wait(1);
      expect(rig.sent, ['270 + right']);
    });

    check('second press sends only the double action', (async) {
      final rig = Rig(async, plusMapping: doubled)..tap();
      rig.wait(249);
      rig.hold(2000);
      expect(rig.sent, ['0 + up']);
    });

    check('a gap of the window length makes two singles', (async) {
      final rig = Rig(async, plusMapping: doubled)..tap();
      rig.wait(250);
      rig.tap();
      rig.wait(1000);
      expect(rig.actions, ['right', 'right']);
    });

    check('a third tap starts over', (async) {
      final rig = Rig(async, plusMapping: doubled);
      for (var i = 0; i < 3; i++) {
        rig.tap();
        rig.wait(50);
      }
      rig.wait(1000);
      expect(rig.actions, ['up', 'right']);
    });

    check('the other button is not delayed', (async) {
      final rig = Rig(async, plusMapping: doubled)..tap();
      rig.tap(minus);
      expect(rig.actions, ['left']);
    });

    check('a held press sends the single action at the window', (async) {
      final rig = Rig(async, plusMapping: doubled)..hold(1000);
      expect(rig.sent, ['250 + right']);
    });

    check('repeat shorter than the window starts with the single', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(
          action: 'right',
          doubleAction: 'up',
          hold: Hold.repeat,
        ),
        gestures: const Gestures(threshold: 100, comboWindow: 75),
      )..hold(225);
      expect(rig.times, [100, 150, 200]);
    });

    check('repeat and double-click do not send twice at the shared deadline', (
      async,
    ) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(
          action: 'right',
          doubleAction: 'up',
          hold: Hold.repeat,
        ),
      )..hold(375);
      expect(rig.times, [250, 300, 350]);
      expect(rig.beeps, isEmpty);
    });

    check('alternate action with double-click', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(
          action: 'right',
          doubleAction: 'up',
          hold: Hold.longPress,
          alternate: 'down',
        ),
      );
      rig.hold(200);
      expect(rig.sent, ['450 + right']);
      rig.hold(600);
      expect(rig.sent, ['250 + down']);
    });
  });

  group('combination', () {
    Rig rig(FakeAsync async, {Mapping plusMapping = right}) =>
        Rig(async, plusMapping: plusMapping, combo: 'space');

    for (final (first, second) in [(plus, minus), (minus, plus)]) {
      check('$first then $second sends only the combination', (async) {
        const all = Mapping(
          action: 'right',
          hold: Hold.longPress,
          alternate: 'up',
        );
        final r = rig(async, plusMapping: all)..down(first);
        r.wait(149);
        r.down(second);
        r.wait(2000);
        r.up(first);
        r.up(second);
        r.wait(2000);
        expect(r.sent, ['149 Both space']);
        expect(r.beeps, isEmpty);
      });
    }

    check('individual action waits for the window or release', (async) {
      final r = rig(async)..hold(1000);
      expect(r.sent, ['150 + right']);
      r.hold(40);
      expect(r.sent, ['40 + right']);
    });

    check('late or non-overlapping presses stay individual', (async) {
      final r = rig(async)..down();
      r.wait(150);
      r.down(minus);
      r.wait(200);
      r.up();
      r.up(minus);
      r.tap();
      r.tap(minus);
      expect(r.actions, ['right', 'left', 'right', 'left']);
    });

    check('takes precedence over double-click', (async) {
      final r = rig(
        async,
        plusMapping: const Mapping(action: 'right', doubleAction: 'up'),
      )..tap();
      r.wait(50);
      r.down();
      r.wait(20);
      r.down(minus);
      r.up();
      r.up(minus);
      r.wait(1000);
      expect(r.actions, ['right', 'space']);
    });

    check('double-click still works', (async) {
      final r = rig(
        async,
        plusMapping: const Mapping(action: 'right', doubleAction: 'up'),
      )..tap();
      r.wait(50);
      r.hold(1000);
      expect(r.sent, ['150 + up']);
      r.tap();
      r.wait(50);
      r.tap();
      r.wait(1000);
      expect(r.actions, ['up', 'up']);
    });
  });

  group('cancel and configure', () {
    for (final (name, mapping, held) in [
      ('hold', const Mapping(action: 'right', hold: Hold.repeat), 100),
      (
        'pending long press',
        const Mapping(action: 'right', hold: Hold.longPress, alternate: 'up'),
        200,
      ),
      ('repeat', const Mapping(action: 'right', hold: Hold.repeat), 700),
    ]) {
      check('cancel during $name ignores the held button', (async) {
        final rig = Rig(async, plusMapping: mapping)..down();
        rig.wait(held);
        rig.engine.cancel();
        final count = rig.sent.length;
        rig.engine.packet(rig.current);
        rig.emit(plus, 4);
        rig.down(minus);
        rig.up(minus);
        rig.wait(3000);
        rig.up(plus, 5);
        expect(rig.sent.skip(count).single, endsWith('left'));
        rig.tap();
        expect(rig.sent, hasLength(count + 2));
      });
    }

    check('cancel drops a pending double-click', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(action: 'right', doubleAction: 'up'),
      )..tap();
      rig.engine.cancel();
      rig.wait(1000);
      expect(rig.sent, isEmpty);
      rig.tap();
      rig.wait(300);
      expect(rig.actions, ['right']);
    });

    check('configure applies to the next fresh press only', (async) {
      final rig = Rig(async)..down();
      rig.engine.configure(
        plus: const Mapping(action: 'up', hold: Hold.repeat),
        gestures: const Gestures(),
        minus: left,
      );
      rig.down(minus); // Plus is still held with an unchanged counter.
      rig.up(minus);
      rig.up();
      rig.tap();
      expect(rig.actions, ['right', 'left', 'up']);
    });

    check('dispose stops output', (async) {
      final rig = Rig(
        async,
        plusMapping: const Mapping(action: 'right', hold: Hold.repeat),
      )..down();
      rig.engine.dispose();
      rig.wait(1000);
      rig.up();
      rig.down();
      expect(rig.sent, hasLength(1));
    });
  });

  group('Mapping', () {
    test('round-trips through JSON, preserving inactive values', () {
      const mapping = Mapping(
        action: 'right',
        hold: Hold.repeat,
        alternate: 'up',
        doubleAction: 'down',
      );
      final json =
          jsonDecode(jsonEncode(mapping.toJson())) as Map<String, dynamic>;
      expect(Mapping.fromJson(json).toJson(), mapping.toJson());
      expect(Mapping.fromJson({'action': 'right'}).toJson(), right.toJson());
    });

    test(
      'old mappings keep active assignments, not obsolete per-button delays',
      () {
        final legacy = {
          'action': 'right',
          'alternate': 'up',
          'recognize': true,
          'repeat': true,
          'threshold': 800,
        };
        expect(Mapping.fromJson(legacy).hold, Hold.longPress);
        expect(
          Mapping.fromJson({...legacy, 'recognize': false}).hold,
          Hold.repeat,
        );
        expect(
          Mapping.fromJson({...legacy, 'alternate': null}).hold,
          Hold.repeat,
        );
        expect(Mapping.fromJson(legacy).toJson(), isNot(contains('threshold')));
      },
    );

    test('validates ranges', () {
      for (final (key, min, max) in [
        ('threshold', 100, 2000),
        ('interval', 20, 1000),
        ('window', 100, 500),
        ('comboWindow', 50, 500),
        ('volume', 0, 1),
      ]) {
        String? error(num value) => Gestures.fromJson({
          ...const Gestures(threshold: 500, comboWindow: 50).toJson(),
          key: value,
        }).error;
        expect(error(min), isNull, reason: key);
        expect(error(max), isNull, reason: key);
        expect(error(min - 1), isNotNull, reason: key);
        expect(error(max + 1), isNotNull, reason: key);
      }
      expect(const Gestures(comboWindow: 300, threshold: 250).error, isNotNull);
      expect(const Mapping(action: '').error, isNotNull);
      expect(const Mapping(action: 'a', hold: Hold.longPress).error, isNotNull);
      expect(const Mapping(action: 'a', doubleAction: '').error, isNotNull);
    });
  });
}

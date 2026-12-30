/// BC2 packet decoding, button gesture recognition and mapping settings.
library;

import 'dart:async';
import 'dart:typed_data';

const _plus = '+';
const _minus = '−';
const _both = 'Both';

/// One decoded CYCPLUS BC2 TX notification. See devices/cycplus-bc2/PROTOCOL.md.
class Bc2Packet {
  const Bc2Packet._(this._data);

  final Uint8List _data;

  int get plusState => _data[6];
  int get minusState => _data[7];
  int get plusCounter => _data[8];
  int get minusCounter => _data[9];
  int get battery => _data[10];

  /// Returns null unless the length, prefix, states and checksum are valid.
  static Bc2Packet? decode(Uint8List data) {
    if (data.length != 14) return null;
    const prefix = [0xFE, 0xEF, 0xFF, 0xEE, 0x02, 0x06];
    for (var i = 0; i < prefix.length; i++) {
      if (data[i] != prefix[i]) return null;
    }
    if (data[6] > 5 || data[7] > 5) return null;
    var sum = 0;
    for (var i = 5; i <= 10; i++) {
      sum += data[i];
    }
    if (sum != (data[12] << 8 | data[13])) return null;
    return Bc2Packet._(data);
  }
}

enum Hold { single, repeat, longPress }

class Mapping {
  const Mapping({
    required this.action,
    this.hold = Hold.single,
    this.alternate,
    this.doubleAction,
  });

  factory Mapping.fromJson(Map<String, dynamic> json) {
    // Old profiles allowed both switches. An active alternate always won.
    final mode = json['hold'] as String?;
    final hold = mode != null
        ? Hold.values.byName(mode)
        : json['recognize'] == true && json['alternate'] != null
        ? Hold.longPress
        : json['repeat'] == true
        ? Hold.repeat
        : Hold.single;
    return Mapping(
      action: json['action'],
      hold: hold,
      alternate: json['alternate'],
      doubleAction: json['doubleAction'],
    );
  }

  final String action;
  final Hold hold;
  final String? alternate, doubleAction;

  Map<String, dynamic> toJson() => {
    'action': action,
    'hold': hold.name,
    'alternate': alternate,
    'doubleAction': doubleAction,
  };

  String? get error {
    if (action.isEmpty) return 'Choose an action';
    if (hold == Hold.longPress && (alternate == null || alternate!.isEmpty)) {
      return 'Choose a long-press action';
    }
    if (doubleAction?.isEmpty ?? false) return 'Choose a double-click action';
    return null;
  }
}

class Gestures {
  const Gestures({
    this.threshold = 250,
    this.interval = 50,
    this.window = 250,
    this.comboWindow = 150,
    this.beep = true,
    this.volume = 0.5,
    this.vibrate = false,
    this.highlight = true,
  });

  final int threshold, interval, window, comboWindow;
  final bool beep, vibrate, highlight;
  final double volume;

  factory Gestures.fromJson(Map<String, dynamic> json) => Gestures(
    threshold: json['threshold'],
    interval: json['interval'],
    window: json['window'],
    comboWindow: json['comboWindow'],
    beep: json['beep'],
    volume: (json['volume'] as num).toDouble(),
    vibrate: json['vibrate'],
    highlight: json['highlight'],
  );

  Map<String, dynamic> toJson() => {
    'threshold': threshold,
    'interval': interval,
    'window': window,
    'comboWindow': comboWindow,
    'beep': beep,
    'volume': volume,
    'vibrate': vibrate,
    'highlight': highlight,
  };

  String? get error {
    String? range(String name, int value, int min, int max) =>
        value < min || value > max ? '$name must be $min–$max ms' : null;
    return range('Hold threshold', threshold, 100, 2000) ??
        range('Repeat interval', interval, 20, 1000) ??
        range('Double-click window', window, 100, 500) ??
        range('Combination window', comboWindow, 50, 500) ??
        (comboWindow > threshold
            ? 'Combination window cannot exceed the hold threshold'
            : null) ??
        (volume >= 0 && volume <= 1 ? null : 'Volume must be 0–1');
  }
}

/// Turns one controller's notifications into actions.
///
/// Precedence: combination, then double-click, then long press and repeat.
///
/// * Without a combination or double-click, the action is sent on button-down.
/// * With a combination, the other button must go down within [Gestures.comboWindow] ms
///   while this one is still held. Individual actions wait for that window or
///   an earlier release.
/// * With a double-click, a tap is sent once [Gestures.window] passes after its
///   release. The second press sends the double action and nothing else. A press
///   held for the window (or until its first repeat or long press, if sooner)
///   is not a tap and sends its single action then.
class Engine {
  Engine({
    required Mapping plus,
    required Mapping minus,
    this.combo,
    this.gestures = const Gestures(),
    required this.now,
    required this.send,
    required this.feedback,
    required this.log,
  }) : _plusButton = _Button(_plus, plus),
       _minusButton = _Button(_minus, minus);

  Gestures gestures;

  String? combo;

  /// Monotonic milliseconds.
  final int Function() now;
  final void Function(String button, String action) send;
  final void Function(String button, Gestures gestures) feedback;
  final void Function(String button, String description) log;

  final _Button _plusButton;
  final _Button _minusButton;
  bool _disposed = false;

  /// Returns the reported battery level for a valid notification.
  int? packet(Uint8List data) {
    if (_disposed) return null;
    final packet = Bc2Packet.decode(data);
    if (packet == null) return null;

    final plus = _plusButton;
    final minus = _minusButton;
    // Without history, two held buttons cannot say which press is new.
    final ambiguous =
        plus.counter == null &&
        minus.counter == null &&
        packet.plusState == 1 &&
        packet.minusState == 1;
    final plusDown = _update(plus, packet.plusState, packet.plusCounter);
    final minusDown = _update(minus, packet.minusState, packet.minusCounter);
    if (ambiguous) return packet.battery;
    // Presses are handled after both releases.
    if (plusDown) _press(plus, minus);
    if (minusDown) _press(minus, plus);
    return packet.battery;
  }

  /// Drops pending gestures. Held buttons are ignored until pressed again.
  void cancel() {
    _plusButton.reset();
    _minusButton.reset();
  }

  /// Applies new settings, keeping counters so held buttons stay ignored.
  void configure({
    required Mapping plus,
    required Mapping minus,
    String? combo,
    required Gestures gestures,
  }) {
    cancel();
    this.gestures = gestures;
    _plusButton.mapping = plus;
    _minusButton.mapping = minus;
    this.combo = combo;
  }

  void dispose() {
    cancel();
    _disposed = true;
  }

  /// Applies releases and returns true for a new press.
  bool _update(_Button button, int state, int counter) {
    final previous = button.counter;
    if (counter == previous) return false;
    button.counter = counter;
    switch (state) {
      case 1:
        // A new press while down means the release was lost.
        if (button.down) button.reset();
        return true;
      case 2 || 3 || 5:
        if (button.down) _release(button);
      case 4:
        // Only the next transition belongs to this press.
        if (button.down && counter != (previous! + 1) & 0xFF) button.reset();
    }
    return false;
  }

  void _press(_Button button, _Button other) {
    final mapping = button.mapping;
    final time = now();
    var second = false;
    if (button.tap != null) {
      if (time - button.releasedAt < gestures.window) {
        button.tap!.cancel();
        button.tap = null;
        second = true;
      } else {
        _flushTap(button);
      }
    }
    button
      ..down = true
      ..downAt = time
      ..second = second
      ..pending = true
      ..consumed = false
      ..recognized = false;
    log(button.name, 'down');
    if (!button.down) return;

    final combo = this.combo;
    final comboWindow = gestures.comboWindow;
    if (combo != null &&
        other.down &&
        other.pending &&
        time - other.downAt < comboWindow) {
      for (final b in [other, button]) {
        b.stopTimers();
        b
          ..pending = false
          ..consumed = true;
        // An earlier tap turned out not to start a double-click.
        if (b.second) send(b.name, b.mapping.action);
      }
      log(_both, 'combination');
      send(_both, combo);
      return;
    }

    final alternate = mapping.hold == Hold.longPress;
    var commitAfter = 0;
    if (!second && mapping.doubleAction != null) {
      commitAfter = gestures.window;
      if (mapping.hold == Hold.repeat && gestures.threshold < commitAfter) {
        commitAfter = gestures.threshold;
      }
    }
    if (combo != null && commitAfter < comboWindow) commitAfter = comboWindow;
    button.commitAfter = commitAfter;

    // In alternate mode the single action waits for release.
    if (second || !alternate) {
      if (commitAfter == 0) {
        _commit(button);
      } else {
        button.commit = Timer(
          Duration(milliseconds: commitAfter),
          () => _commit(button),
        );
      }
    }
    if (second || !button.down) return;

    if (alternate) {
      button.hold = Timer(
        Duration(milliseconds: gestures.threshold),
        () => _recognize(button),
      );
    } else if (mapping.hold == Hold.repeat) {
      _startRepeat(button, gestures.threshold);
    }
  }

  /// Sends the press's own action once it can no longer be another gesture.
  void _commit(_Button button) {
    if (!button.pending) return;
    button.pending = false;
    button.commit?.cancel();
    if (button.second) {
      button.consumed = true;
      _sendDouble(button);
    } else {
      send(button.name, button.mapping.action);
    }
  }

  void _sendDouble(_Button button) {
    log(button.name, 'double-click');
    send(button.name, button.mapping.doubleAction!);
  }

  void _recognize(_Button button) {
    if (!button.down) return;
    button.recognized = true;
    button.pending = false;
    log(button.name, 'long press');
    feedback(button.name, gestures);
    if (button.down) send(button.name, button.mapping.alternate!);
  }

  /// Schedules the first repeat [after] ms from button-down.
  void _startRepeat(_Button button, int after) {
    // Never repeat before, or together with, a delayed initial action.
    if (button.commitAfter > 0 && after <= button.commitAfter) {
      after = button.commitAfter + gestures.interval;
    }
    _scheduleRepeat(button, button.downAt + after, true);
  }

  void _scheduleRepeat(_Button button, int at, bool first) {
    button.hold = Timer(Duration(milliseconds: at - now()), () {
      final time = now();
      var next = at + gestures.interval;
      // Skip missed repeats instead of sending a burst.
      if (next <= time) next = time + gestures.interval;
      _scheduleRepeat(button, next, false);
      if (first) log(button.name, 'repeat');
      if (button.down) send(button.name, button.mapping.action);
    });
  }

  void _release(_Button button) {
    final mapping = button.mapping;
    final held = now() - button.downAt;
    final alternate = mapping.hold == Hold.longPress;
    // Deadlines that passed before their timers could run still count.
    if (button.pending &&
        !button.second &&
        !alternate &&
        button.commitAfter > 0 &&
        held >= button.commitAfter) {
      _commit(button);
    }
    if (alternate &&
        !button.recognized &&
        !button.consumed &&
        !button.second &&
        held >= gestures.threshold) {
      _recognize(button);
    }
    if (!button.down) return;
    final pending = button.pending;
    button.stopTimers();
    button
      ..down = false
      ..pending = false;
    log(button.name, 'release ($held ms)');
    if (!pending) return;
    if (button.second) {
      _sendDouble(button);
    } else if (mapping.doubleAction != null) {
      button.releasedAt = now();
      button.tap = Timer(
        Duration(milliseconds: gestures.window),
        () => _flushTap(button),
      );
    } else {
      send(button.name, mapping.action);
    }
  }

  void _flushTap(_Button button) {
    button.tap?.cancel();
    button.tap = null;
    send(button.name, button.mapping.action);
  }
}

class _Button {
  _Button(this.name, this.mapping);

  final String name;
  Mapping mapping;
  int? counter;

  bool down = false;
  int downAt = 0;
  int releasedAt = 0;
  int commitAfter = 0;

  /// This press is the second of a double-click.
  bool second = false;

  /// This press has not yet produced its action.
  bool pending = false;

  /// This press was used by a combination or double-click.
  bool consumed = false;
  bool recognized = false;

  Timer? commit;
  Timer? hold;
  Timer? tap;

  void stopTimers() {
    commit?.cancel();
    hold?.cancel();
    tap?.cancel();
    commit = hold = tap = null;
  }

  void reset() {
    stopTimers();
    down = pending = false;
  }
}

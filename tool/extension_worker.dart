import 'dart:convert';
import 'dart:js_interop';

import 'package:thumbctrl/engine.dart';

@JS('postMessage')
external void _post(JSAny? message);

@JS('onmessage')
external set _onMessage(JSFunction handler);

extension type _Event(JSObject _) implements JSObject {
  external JSAny get data;
}

void main() {
  final clock = Stopwatch()..start();
  Engine? engine;
  var generation = 0;
  void report(Map<String, Object?> data) =>
      _post({'generation': generation, ...data}.jsify());
  _onMessage = ((_Event event) {
    final data = event.data;
    if (data.isA<JSString>()) {
      final json = jsonDecode((data as JSString).toDart);
      final config = json['config'];
      generation = json['generation'];
      final plus = Mapping.fromJson(config['plus']);
      final minus = Mapping.fromJson(config['minus']);
      final gestures = Gestures.fromJson(json['gestures']);
      final String? combo = config['combo'];
      if (engine == null) {
        engine = Engine(
          plus: plus,
          minus: minus,
          combo: combo,
          gestures: gestures,
          now: () => clock.elapsedMilliseconds,
          send: (button, action) =>
              report({'button': button, 'action': action}),
          feedback: (button, _) => report({'feedback': button}),
          log: (button, text) => report({'button': button, 'event': text}),
        );
      } else {
        engine!.configure(
          plus: plus,
          minus: minus,
          combo: combo,
          gestures: gestures,
        );
      }
      return;
    }
    final bytes = (data as JSUint8Array).toDart;
    final battery = engine!.packet(bytes);
    report({
      'battery': battery,
      if (battery != null) 'counters': [bytes[8], bytes[9]],
    });
  }).toJS;
}

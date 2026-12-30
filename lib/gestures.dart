import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'engine.dart';
import 'monitor.dart';

Future<void> editGestures(
  BuildContext context,
  Controller c, {
  Remote? device,
  DeviceConfig? draft,
}) async {
  final previous = c.mode;
  c.switchMode(Mode.editing);
  try {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => _GestureEditor(c, device, draft)),
    );
  } finally {
    c.switchMode(previous);
  }
}

class _GestureEditor extends StatefulWidget {
  const _GestureEditor(this.c, this.device, this.draft);
  final Controller c;
  final Remote? device;
  final DeviceConfig? draft;
  @override
  State<_GestureEditor> createState() => _GestureEditorState();
}

class _GestureEditorState extends State<_GestureEditor> {
  late var fields = widget.c.gestures.toJson();
  int revision = 0;
  bool saving = false;
  void update(String key, Object value) => setState(() => fields[key] = value);

  Widget time(String key, String title) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: TextFormField(
      key: ValueKey('$revision:$key'),
      initialValue: fields[key] < 0 ? '' : '${fields[key]}',
      decoration: InputDecoration(labelText: title, suffixText: 'ms'),
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(4),
      ],
      onChanged: (value) => update(key, int.tryParse(value) ?? -1),
    ),
  );

  Widget toggle(String key, String title) => SwitchListTile.adaptive(
    title: Text(title),
    value: fields[key],
    onChanged: (value) => update(key, value),
  );

  Future<void> save(Gestures value) async {
    setState(() => saving = true);
    final ok = await widget.c.saveGestures(value);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final value = Gestures.fromJson(fields);
    final error = value.error;
    return Scaffold(
      appBar: AppBar(title: const Text('Gestures')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (c.error != null) ErrorNotice(c),
              const Text(
                'Applies to every button on all controllers. Output is paused while editing.',
              ),
              const SizedBox(height: 16),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      time('threshold', 'Hold threshold'),
                      const Text(
                        'Starts repeating or triggers the long-press action, depending on the mapping.',
                      ),
                      const SizedBox(height: 8),
                      time('interval', 'Repeat interval'),
                      time('window', 'Double-click window'),
                      time('comboWindow', 'Combination window'),
                    ],
                  ),
                ),
              ),
              Card(
                child: Column(
                  children: [
                    toggle('beep', 'Long-press beep'),
                    if (value.beep)
                      Slider(
                        value: value.volume,
                        divisions: 20,
                        label: '${(100 * value.volume).round()}%',
                        onChanged: (v) => update('volume', v),
                      ),
                    if (c.android || c.mac)
                      toggle('vibrate', 'Vibrate on long press if supported'),
                    toggle('highlight', 'Highlight long press in app'),
                  ],
                ),
              ),
              TextButton(
                onPressed: () => setState(() {
                  fields = const Gestures().toJson();
                  revision++;
                }),
                child: const Text('Reset gestures to defaults'),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (error != null)
                Text(
                  error,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Wrap(
                spacing: 10,
                children: [
                  TextButton(
                    onPressed: saving ? null : () => Navigator.pop(context),
                    child: const Text('Discard'),
                  ),
                  OutlinedButton(
                    onPressed: saving || error != null || c.devices.isEmpty
                        ? null
                        : () => showMonitor(
                            context,
                            c,
                            device: widget.device,
                            draft: widget.draft,
                            preview: value,
                          ),
                    child: const Text('Test'),
                  ),
                  FilledButton(
                    onPressed: saving || error != null
                        ? null
                        : () => save(value),
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

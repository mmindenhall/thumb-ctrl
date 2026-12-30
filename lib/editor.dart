import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'engine.dart';
import 'gestures.dart';
import 'monitor.dart';
import 'shortcut.dart';

class Editor extends StatefulWidget {
  const Editor(this.c, this.device, {super.key});
  final Controller c;
  final Remote device;
  @override
  State<Editor> createState() => _EditorState();
}

class _EditorState extends State<Editor> {
  Controller get c => widget.c;
  late String label = widget.device.config.label;
  late String? combo = widget.device.config.combo;
  late final fields = [
    widget.device.config.plus.toJson(),
    widget.device.config.minus.toJson(),
  ];
  int index = 0;
  Map<String, dynamic> get current => fields[index];
  void update(String key, dynamic value) =>
      setState(() => current[key] = value);
  bool saving = false;
  DeviceConfig get profile => DeviceConfig(
    label.trim(),
    Mapping.fromJson(fields[0]),
    Mapping.fromJson(fields[1]),
    combo,
  );
  String? get error {
    if (label.trim().isEmpty) return 'Name your controller';
    for (final (i, f) in fields.indexed) {
      final message = Mapping.fromJson(f).error;
      if (message != null) return '${i == 0 ? '+' : '−'}  ·  $message';
    }
    return null;
  }

  Future<void> save() async {
    setState(() => saving = true);
    final ok = await c.save(widget.device.id, profile);
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context);
    } else {
      setState(() => saving = false);
    }
  }

  Widget action(
    String title,
    String? value,
    ValueChanged<String?> change, {
    bool optional = true,
  }) => ListTile(
    title: Text(title),
    subtitle: Text(value == null ? 'Off' : actionName(value)),
    trailing: optional && value != null
        ? IconButton(
            tooltip: 'Disable $title',
            icon: const Icon(Icons.close),
            onPressed: () => change(null),
          )
        : const Icon(Icons.chevron_right),
    onTap: () async {
      final selected = await pickAction(context, c, value);
      if (selected != null && mounted) setState(() => change(selected));
    },
  );
  Widget note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
    child: Text(text, style: Theme.of(context).textTheme.bodySmall),
  );

  @override
  Widget build(BuildContext context) {
    final m = Mapping.fromJson(current);
    final timing = c.gestures;
    final repeatable =
        !c.mediaActions.containsKey(m.action) || m.action.startsWith('volume');
    final message = error;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Edit mappings'),
        leading: IconButton(
          onPressed: saving ? null : () => Navigator.pop(context),
          tooltip: 'Discard changes',
          icon: const Icon(Icons.close),
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (message != null)
                Text(
                  message,
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              Wrap(
                spacing: 10,
                alignment: WrapAlignment.center,
                children: [
                  TextButton(
                    onPressed: saving ? null : () => Navigator.pop(context),
                    child: const Text('Discard'),
                  ),
                  OutlinedButton(
                    onPressed: saving || message != null
                        ? null
                        : () => showMonitor(
                            context,
                            c,
                            device: widget.device,
                            draft: profile,
                          ),
                    child: const Text('Test'),
                  ),
                  FilledButton(
                    onPressed: saving || message != null ? null : save,
                    child: const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 660),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (c.error != null) ErrorNotice(c),
              Text(
                'Profile: ${c.activeProfile}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const Text(
                'Output paused while editing. Test uses your unsaved settings.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: label,
                maxLength: 36,
                decoration: const InputDecoration(
                  labelText: 'Controller name (all profiles)',
                ),
                onChanged: (s) => setState(() => label = s),
              ),
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 0, label: Text('+  Plus')),
                  ButtonSegment(value: 1, label: Text('−  Minus')),
                ],
                selected: {index},
                onSelectionChanged: (s) => setState(() => index = s.single),
              ),
              const SizedBox(height: 16),
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    action('Single press', m.action, (v) {
                      current['action'] = v;
                      if (c.mediaActions.containsKey(v) &&
                          v != m.action &&
                          m.hold == Hold.repeat) {
                        current['hold'] = Hold.single.name;
                      }
                    }, optional: false),
                    if (c.android &&
                        !c.mediaActions.containsKey(m.action) &&
                        (!c.authorized || !c.actions.contains(m.action)))
                      note(
                        'Navigation unavailable. Check Accessibility and Diagnostics or choose a media control.',
                      ),
                    const Divider(),
                    const ListTile(title: Text('Hold behavior')),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final option in [
                            (Hold.single, 'Single only'),
                            if (repeatable) (Hold.repeat, 'Repeat'),
                            (Hold.longPress, 'Long press'),
                          ])
                            ChoiceChip(
                              label: Text(option.$2),
                              selected: m.hold == option.$1,
                              onSelected: (_) => update('hold', option.$1.name),
                            ),
                        ],
                      ),
                    ),
                    if (m.hold == Hold.repeat)
                      note(
                        'Hold ${timing.threshold} ms, then repeat every ${timing.interval} ms.',
                      ),
                    if (m.hold == Hold.longPress) ...[
                      action(
                        'Long-press action',
                        m.alternate,
                        (v) => update('alternate', v),
                        optional: false,
                      ),
                      note(
                        'Release before ${timing.threshold} ms for a single press. Holding sends only the long-press action.',
                      ),
                    ],
                    action(
                      'Double-click',
                      m.doubleAction,
                      (v) => update('doubleAction', v),
                    ),
                    if (m.doubleAction != null)
                      note(
                        'Single taps wait ${timing.window} ms after release. Disable for immediate rapid taps.',
                      ),
                  ],
                ),
              ),
              Card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    action(
                      'Both buttons',
                      combo,
                      (v) => setState(() => combo = v),
                    ),
                    if (combo != null)
                      note(
                        'Overlap within ${timing.comboWindow} ms takes priority over double-clicks. Single presses wait for release or the overlap window. Never hold both for 5 seconds: that resets the BC2.',
                      ),
                  ],
                ),
              ),
              TextButton.icon(
                icon: const Icon(Icons.tune),
                label: const Text('Gesture settings'),
                onPressed: message != null
                    ? null
                    : () async {
                        await editGestures(
                          context,
                          c,
                          device: widget.device,
                          draft: profile,
                        );
                        if (mounted) setState(() {});
                      },
              ),
              TextButton(
                onPressed: () => setState(() {
                  final p = DeviceConfig.defaults(label);
                  fields[0] = p.plus.toJson();
                  fields[1] = p.minus.toJson();
                  combo = null;
                }),
                child: const Text('Reset both mappings to defaults'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'controller.dart';

const modifiers = ['ctrl', 'alt', 'shift', 'meta'];
final _keys = [
  'left',
  'right',
  'up',
  'down',
  'space',
  'enter',
  'escape',
  'tab',
  'backspace',
  'delete',
  'home',
  'end',
  'pageUp',
  'pageDown',
  ...'abcdefghijklmnopqrstuvwxyz0123456789'.split(''),
  for (var i = 1; i <= 12; i++) 'f$i',
  'minus',
  'equal',
  'comma',
  'period',
  'slash',
];
bool isDesktopShortcut(String action) {
  final parts = action.split('+');
  if (!_keys.contains(parts.removeLast())) return false;
  return parts.every(modifiers.contains) &&
      parts.toSet().length == parts.length;
}

final _special = {
  LogicalKeyboardKey.arrowRight: 'right',
  LogicalKeyboardKey.arrowLeft: 'left',
  LogicalKeyboardKey.arrowUp: 'up',
  LogicalKeyboardKey.arrowDown: 'down',
  LogicalKeyboardKey.space: 'space',
  LogicalKeyboardKey.pageUp: 'pageUp',
  LogicalKeyboardKey.pageDown: 'pageDown',
  LogicalKeyboardKey.minus: 'minus',
  LogicalKeyboardKey.equal: 'equal',
  LogicalKeyboardKey.comma: 'comma',
  LogicalKeyboardKey.period: 'period',
  LogicalKeyboardKey.slash: 'slash',
};

Future<String?> pickAction(
  BuildContext context,
  Controller c,
  String? current,
) async {
  final selected = await showDialog<String>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Choose action'),
      children: [
        if (!c.android)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'shortcut'),
            child: const Text('Keyboard shortcut'),
          ),
        for (final group in [
          (
            c.android ? 'Media · no Accessibility needed' : 'Media controls',
            c.mediaActions,
          ),
          if (c.android) ('Navigation · requires Accessibility', navigation),
        ]) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 8),
            child: Text(
              group.$1,
              style: Theme.of(context).textTheme.labelMedium,
            ),
          ),
          for (final e in group.$2.entries)
            if (group.$2 == c.mediaActions || c.actions.contains(e.key))
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, e.key),
                child: Text(e.value),
              ),
        ],
      ],
    ),
  );
  if (selected != 'shortcut' || !context.mounted) return selected;
  final initial = current == null || c.mediaActions.containsKey(current)
      ? 'right'
      : current;
  return showDialog<String>(
    context: context,
    builder: (_) => _Shortcut(initial, c.mac),
  );
}

class _Shortcut extends StatefulWidget {
  const _Shortcut(this.initial, this.mac);
  final String initial;
  final bool mac;
  @override
  State<_Shortcut> createState() => _ShortcutState();
}

class _ShortcutState extends State<_Shortcut> {
  late final mods = widget.initial.split('+').toSet()..remove(key);
  late String key = widget.initial.split('+').last;
  bool recording = false;
  String? hint;
  String get value => [...modifiers.where(mods.contains), key].join('+');
  final node = FocusNode();
  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  KeyEventResult _capture(FocusNode _, KeyEvent event) {
    if (!recording) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      final logical = event.logicalKey;
      final name = _special[logical] ?? logical.keyLabel.toLowerCase();
      final keyboard = HardwareKeyboard.instance;
      if (_keys.contains(name)) {
        setState(() {
          key = name;
          mods
            ..clear()
            ..addAll([
              if (keyboard.isControlPressed) 'ctrl',
              if (keyboard.isAltPressed) 'alt',
              if (keyboard.isShiftPressed) 'shift',
              if (keyboard.isMetaPressed) 'meta',
            ]);
          recording = false;
          hint = null;
        });
      } else if (!LogicalKeyboardKey.collapseSynonyms({logical}).any(
        {
          LogicalKeyboardKey.control,
          LogicalKeyboardKey.alt,
          LogicalKeyboardKey.shift,
          LogicalKeyboardKey.meta,
        }.contains,
      )) {
        setState(() => hint = 'Unsupported key. Try another shortcut.');
      }
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Keyboard shortcut'),
    content: SizedBox(
      width: 380,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Focus(
              focusNode: node,
              onKeyEvent: _capture,
              child: OutlinedButton.icon(
                onPressed: () {
                  setState(() {
                    recording = !recording;
                    hint = null;
                  });
                  if (recording) node.requestFocus();
                },
                icon: const Icon(Icons.keyboard),
                label: Text(recording ? 'Press keys now…' : 'Record shortcut'),
              ),
            ),
            if (hint != null) Text(hint!),
            const SizedBox(height: 16),
            Wrap(
              spacing: 6,
              children: [
                for (final m in modifiers)
                  FilterChip(
                    label: Text(
                      m == 'meta'
                          ? (widget.mac ? 'Command' : 'Windows')
                          : m == 'alt' && widget.mac
                          ? 'Option'
                          : actionName(m),
                    ),
                    selected: mods.contains(m),
                    onSelected: recording
                        ? null
                        : (on) => setState(() {
                            if (on) {
                              mods.add(m);
                            } else {
                              mods.remove(m);
                            }
                          }),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(key),
              initialValue: key,
              decoration: const InputDecoration(labelText: 'Key'),
              items: [
                for (final k in _keys)
                  DropdownMenuItem(value: k, child: Text(actionName(k))),
              ],
              onChanged: recording ? null : (k) => setState(() => key = k!),
            ),
            const SizedBox(height: 12),
            Text('Sends ${actionName(value)} to the focused app.'),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: recording ? null : () => Navigator.pop(context, value),
        child: const Text('Use shortcut'),
      ),
    ],
  );
}

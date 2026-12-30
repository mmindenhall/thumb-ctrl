import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import 'controller.dart';
import 'engine.dart';
import 'shortcut.dart';

const _type = XTypeGroup(
  label: 'Thumb Ctrl profile',
  extensions: ['thumbctrl'],
);
const _mime = 'application/vnd.thumbctrl.profile';
const _maxBytes = 64 * 1024;

class ProfileFile {
  ProfileFile(this.name, this.controllers);
  final String name;
  final List<DeviceConfig> controllers;

  factory ProfileFile.active(Controller c) => ProfileFile(c.activeProfile, [
    for (final d in c.devices.values) d.config,
    ...c.spare,
  ]);

  String get filename =>
      'ThumbCtrl-${name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')}.thumbctrl';

  Uint8List encode() => utf8.encode(
    jsonEncode({
      'format': 'thumbctrl',
      'version': 1,
      'name': name,
      'controllers': controllers,
    }),
  );

  static ProfileFile decode(Uint8List bytes, Controller c) {
    if (bytes.length > _maxBytes) {
      throw const FormatException('Profile exceeds 64 KiB.');
    }
    final dynamic data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic> || data['format'] != 'thumbctrl') {
      throw const FormatException('Not a Thumb Ctrl profile.');
    }
    if (data['version'] != 1) {
      throw const FormatException('Unsupported profile version.');
    }
    final rows = data['controllers'];
    if (rows is! List || rows.isEmpty || rows.length > 2) {
      throw const FormatException('Expected one or two controller mappings.');
    }
    final configs = [for (final row in rows) decodeConfig(row, c)];
    return ProfileFile(decodeName(data['name']), configs);
  }
}

/// Validates an untrusted profile or controller name.
String decodeName(dynamic value) {
  if (value is! String ||
      value.trim().isEmpty ||
      value.length > 128 ||
      value.contains(RegExp(r'[\x00-\x1f]'))) {
    throw const FormatException('Invalid profile or controller name.');
  }
  return value.trim();
}

/// Validates one untrusted controller mapping against what [c] can perform.
DeviceConfig decodeConfig(dynamic row, Controller c) {
  String action(dynamic value) {
    if (value is! String || value.isEmpty || value.length > 64) {
      throw const FormatException('Invalid action.');
    }
    if (!c.mediaActions.containsKey(value) &&
        !(c.android
            ? c.actions.contains(value) && navigation.containsKey(value)
            : isDesktopShortcut(value))) {
      throw FormatException('“$value” is not supported on this device.');
    }
    return value;
  }

  Mapping mapping(dynamic value) {
    if (value is! Map<String, dynamic> ||
        !Hold.values.any((h) => h.name == value['hold'])) {
      throw const FormatException('Invalid button mapping.');
    }
    final m = Mapping(
      action: action(value['action']),
      hold: Hold.values.byName(value['hold']),
      alternate: value['alternate'] == null ? null : action(value['alternate']),
      doubleAction: value['doubleAction'] == null
          ? null
          : action(value['doubleAction']),
    );
    if (m.error != null) throw FormatException(m.error!);
    if (m.hold == Hold.repeat &&
        c.mediaActions.containsKey(m.action) &&
        !m.action.startsWith('volume')) {
      throw const FormatException(
        'Only volume controls can repeat among media actions.',
      );
    }
    return m;
  }

  if (row is! Map<String, dynamic>) {
    throw const FormatException('Invalid controller.');
  }
  return DeviceConfig(
    decodeName(row['label']),
    mapping(row['plus']),
    mapping(row['minus']),
    row['combo'] == null ? null : action(row['combo']),
  );
}

Future<void> exportProfileFile(BuildContext context, Controller c) async {
  final profile = ProfileFile.active(c);
  final bytes = profile.encode();
  try {
    if (c.android) {
      await SharePlus.instance.share(
        ShareParams(
          title: 'Share ${profile.name}',
          files: [XFile.fromData(bytes, mimeType: _mime)],
          fileNameOverrides: [profile.filename],
        ),
      );
      return;
    }
    final location = await getSaveLocation(
      suggestedName: profile.filename,
      acceptedTypeGroups: const [_type],
    );
    if (location == null) return;
    if (!location.path.toLowerCase().endsWith('.thumbctrl')) {
      c.fail('Save the profile with the .thumbctrl extension.');
      return;
    }
    await File(location.path).writeAsBytes(bytes, flush: true);
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Profile exported')));
    }
  } on IOException catch (e) {
    c.fail('Could not export profile: $e');
  } on PlatformException catch (e) {
    c.fail('Could not export profile: ${e.message ?? e.code}');
  }
}

Future<void> importProfileFile(
  BuildContext context,
  Controller c, {
  Uint8List? incoming,
}) async {
  try {
    if (incoming == null) {
      if (c.android) {
        incoming = await Controller.channel.invokeMethod<Uint8List>(
          'pickProfile',
          {},
        );
        if (incoming == null) return;
      } else {
        final file = await openFile(acceptedTypeGroups: const [_type]);
        if (file == null) return;
        if (await file.length() > _maxBytes) {
          throw const FormatException('Profile exceeds 64 KiB.');
        }
        incoming = await file.readAsBytes();
      }
    }
    final profile = ProfileFile.decode(incoming, c);
    if (!context.mounted) return;
    final result =
        await showDialog<({String name, Map<String, DeviceConfig> configs})>(
          context: context,
          builder: (_) => _ImportDialog(c, profile),
        );
    if (result != null) {
      await c.createProfile(result.name, imported: result.configs);
    }
  } on FormatException catch (e) {
    c.fail('Cannot import profile: ${e.message}');
  } on IOException catch (e) {
    c.fail('Could not read profile: $e');
  } on PlatformException catch (e) {
    c.fail('Could not read profile: ${e.message ?? e.code}');
  }
}

class _ImportDialog extends StatefulWidget {
  const _ImportDialog(this.c, this.file);
  final Controller c;
  final ProfileFile file;
  @override
  State<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends State<_ImportDialog> {
  final form = GlobalKey<FormState>();
  late String name = widget.file.name;
  late final targets = [
    for (final config in widget.file.controllers) _match(config),
  ];
  String? _match(DeviceConfig config) {
    final devices = widget.c.devices.values;
    if (devices.length == 1 && widget.file.controllers.length == 1) {
      return devices.single.id;
    }
    final matches = devices.where((d) => d.config.label == config.label);
    return matches.length == 1 ? matches.single.id : null;
  }

  String _describe(Mapping m) => [
    actionName(m.action),
    if (m.hold == Hold.repeat) 'repeat',
    if (m.hold == Hold.longPress) 'hold: ${actionName(m.alternate!)}',
    if (m.doubleAction != null) 'double: ${actionName(m.doubleAction!)}',
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final c = widget.c;
    final configs = widget.file.controllers;
    final enough = c.devices.length >= configs.length;
    final assigned =
        !targets.contains(null) && targets.toSet().length == configs.length;
    return AlertDialog(
      title: const Text('Import profile'),
      scrollable: true,
      content: SizedBox(
        width: 420,
        child: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Review these actions before switching to a new profile. Existing profiles will not be replaced.',
              ),
              const SizedBox(height: 16),
              TextFormField(
                initialValue: name,
                maxLength: 36,
                decoration: const InputDecoration(labelText: 'Profile name'),
                onChanged: (v) => name = v,
                validator: (v) => c.profileNameError(v ?? ''),
              ),
              for (final (i, config) in configs.indexed) ...[
                Text(
                  '${i + 1}. ${config.label}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text('+  ${_describe(config.plus)}'),
                Text('−  ${_describe(config.minus)}'),
                if (config.combo != null)
                  Text('Both: ${actionName(config.combo!)}'),
                const SizedBox(height: 12),
                if (enough)
                  DropdownButtonFormField<String>(
                    initialValue: targets[i],
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Apply to controller',
                    ),
                    items: [
                      for (final d in c.devices.values)
                        DropdownMenuItem(
                          value: d.id,
                          child: Text(
                            '${d.config.label} · ${d.id.substring(d.id.length > 6 ? d.id.length - 6 : 0)}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: (id) => setState(() => targets[i] = id),
                  ),
                const SizedBox(height: 12),
              ],
              if (!enough)
                Text(
                  'Add ${configs.length} controller(s) before importing this profile.',
                )
              else if (!assigned)
                const Text(
                  'Choose a different controller for each set of mappings.',
                )
              else if (configs.length < c.devices.length)
                const Text('The other controller will use default mappings.'),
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
          onPressed: !assigned || !enough
              ? null
              : () {
                  if (form.currentState!.validate()) {
                    Navigator.pop(context, (
                      name: name,
                      configs: {
                        for (final (i, config) in configs.indexed)
                          targets[i]!: config,
                      },
                    ));
                  }
                },
          child: const Text('Import'),
        ),
      ],
    );
  }
}

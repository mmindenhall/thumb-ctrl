import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'profile_transfer.dart';

enum _Operation {
  create('Create', Icons.add),
  duplicate('Duplicate', Icons.copy_outlined),
  rename('Rename', Icons.edit_outlined),
  importFile('Import', Icons.file_open_outlined),
  exportFile('Export', Icons.save_alt),
  share('Share', Icons.share_outlined),
  delete('Delete', Icons.delete_outline);

  const _Operation(this.label, this.icon);
  final String label;
  final IconData icon;
}

class ProfileBar extends StatelessWidget {
  const ProfileBar(this.c, {super.key});
  final Controller c;

  Future<void> _manage(BuildContext context, _Operation op) async {
    c.switchMode(Mode.editing);
    try {
      if (op == _Operation.importFile) {
        await importProfileFile(context, c);
        return;
      }
      if (op == _Operation.exportFile || op == _Operation.share) {
        await exportProfileFile(context, c);
        return;
      }
      if (op == _Operation.delete) {
        final fallback = c.profileNames.firstWhere(
          (name) => name != c.activeProfile,
        );
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text('Delete “${c.activeProfile}”?'),
            content: Text(
              'Delete this profile’s mappings for all controllers and switch to “$fallback”? Your controllers will stay connected.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        );
        if (confirmed == true) await c.deleteProfile();
        return;
      }
      final rename = op == _Operation.rename;
      final duplicate = op == _Operation.duplicate;
      final form = GlobalKey<FormState>();
      var name = rename ? c.activeProfile : '';
      final result = await showDialog<String>(
        context: context,
        builder: (context) {
          void submit() {
            if (form.currentState!.validate()) {
              Navigator.pop(context, name.trim());
            }
          }

          return AlertDialog(
            title: Text('${op.label} profile'),
            scrollable: true,
            content: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!rename)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 18),
                      child: Text(
                        duplicate
                            ? 'Copy all mappings from “${c.activeProfile}” and switch to the copy.'
                            : 'Start with the default arrow mappings and switch to the new profile.',
                      ),
                    ),
                  TextFormField(
                    autofocus: true,
                    initialValue: name,
                    maxLength: 36,
                    decoration: const InputDecoration(
                      labelText: 'Profile name',
                    ),
                    onChanged: (value) => name = value,
                    validator: (value) =>
                        c.profileNameError(value ?? '', renaming: rename),
                    onFieldSubmitted: (_) => submit(),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
              FilledButton(onPressed: submit, child: Text(op.label)),
            ],
          );
        },
      );
      if (result == null) return;
      if (rename) {
        await c.renameProfile(result);
      } else {
        await c.createProfile(result, duplicate: duplicate);
      }
    } finally {
      c.switchMode(Mode.live);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = c.mode == Mode.live && !c.saving;
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 18),
      child: Row(
        children: [
          Expanded(
            child: InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Active profile',
                isDense: true,
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<String>(
                  value: c.activeProfile,
                  isDense: true,
                  isExpanded: true,
                  items: [
                    for (final name in c.profileNames)
                      DropdownMenuItem(
                        value: name,
                        child: Text(name, overflow: TextOverflow.ellipsis),
                      ),
                  ],
                  onChanged: enabled
                      ? (name) {
                          if (name != null) c.selectProfile(name);
                        }
                      : null,
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          PopupMenuButton<_Operation>(
            tooltip: 'Manage profiles',
            enabled: enabled,
            onSelected: (op) => _manage(context, op),
            itemBuilder: (_) => [
              for (final op in _Operation.values)
                if (op !=
                    (c.android ? _Operation.exportFile : _Operation.share))
                  PopupMenuItem(
                    value: op,
                    enabled: switch (op) {
                      _Operation.delete => c.profileNames.length > 1,
                      _Operation.exportFile ||
                      _Operation.share => c.devices.isNotEmpty,
                      _ => true,
                    },
                    child: Row(
                      children: [
                        Icon(op.icon, size: 20),
                        const SizedBox(width: 12),
                        Flexible(child: Text('${op.label} profile')),
                      ],
                    ),
                  ),
            ],
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 12, horizontal: 8),
              child: Text('Manage'),
            ),
          ),
        ],
      ),
    );
  }
}

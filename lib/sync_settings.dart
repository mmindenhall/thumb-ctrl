import 'package:material_ui/material_ui.dart';

import 'controller.dart';

class BluetoothSettings extends StatelessWidget {
  const BluetoothSettings(this.c, {super.key});
  final Controller c;

  @override
  Widget build(BuildContext context) => Card(
    child: SwitchListTile.adaptive(
      secondary: const Icon(Icons.bluetooth),
      title: const Text('Auto-connect controllers'),
      subtitle: const Text(
        'Turn off to leave the BC2 free for Chrome or another device. Stays off until you turn it on.',
      ),
      value: !c.paused,
      onChanged: (on) => c.setPaused(!on),
    ),
  );
}

class SyncSettings extends StatelessWidget {
  const SyncSettings(this.c, {super.key});
  final Controller c;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c.sync,
    builder: (context, _) {
      final sync = c.sync;
      return Card(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile.adaptive(
              secondary: const Icon(Icons.sync),
              title: const Text('Chrome profile sync'),
              subtitle: const Text(
                'Lets the Thumb Ctrl extension on this Chromebook sync profiles while this app is running.',
              ),
              value: sync.enabled,
              onChanged: sync.setEnabled,
            ),
            if (sync.enabled)
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (sync.problem != null)
                      Text(
                        sync.problem!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    Text(
                      sync.paired
                          ? 'Paired with Chrome'
                          : 'Not paired with Chrome',
                    ),
                    if (sync.code != null) ...[
                      const SizedBox(height: 12),
                      SelectableText(
                        sync.code!,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                      const Text(
                        'Enter this code in the extension settings within 2 minutes.',
                      ),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        if (sync.code == null)
                          FilledButton.tonal(
                            onPressed: sync.startPairing,
                            child: const Text('Pair with Chrome'),
                          )
                        else
                          TextButton(
                            onPressed: sync.cancelPairing,
                            child: const Text('Cancel pairing'),
                          ),
                        if (sync.paired)
                          TextButton(
                            onPressed: sync.revoke,
                            child: const Text('Revoke access'),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    },
  );
}

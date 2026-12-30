import 'package:material_ui/material_ui.dart';

import 'controller.dart';
import 'engine.dart';

class ErrorNotice extends StatelessWidget {
  const ErrorNotice(this.c, {super.key});
  final Controller c;
  @override
  Widget build(BuildContext context) => Card(
    color: Theme.of(context).colorScheme.errorContainer,
    child: ListTile(
      title: Text(c.error ?? ''),
      trailing: IconButton(
        icon: const Icon(Icons.close),
        tooltip: 'Dismiss',
        onPressed: c.dismiss,
      ),
    ),
  );
}

Future<void> showMonitor(
  BuildContext context,
  Controller c, {
  Remote? device,
  DeviceConfig? draft,
  Gestures? preview,
}) async {
  final previous = c.mode;
  c.switchMode(Mode.test, device: device, draft: draft, preview: preview);
  try {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(
            title: const Text('Test mode'),
            actions: [
              TextButton(onPressed: c.clear, child: const Text('Clear')),
            ],
          ),
          body: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 740),
                child: ListenableBuilder(
                  listenable: c,
                  builder: (context, _) {
                    final colors = Theme.of(context).colorScheme;
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Card(
                            color: colors.secondaryContainer,
                            child: ListTile(
                              leading: const Icon(Icons.shield_outlined),
                              title: const Text('External actions blocked'),
                              subtitle: Text(
                                preview != null
                                    ? 'Testing unsaved gesture settings'
                                    : draft == null
                                    ? 'Testing ${c.activeProfile}'
                                    : 'Using unsaved settings for ${draft.label}',
                              ),
                            ),
                          ),
                          if (c.error != null) ErrorNotice(c),
                          for (final d in c.devices.values)
                            Container(
                              color: d.flash != null
                                  ? colors.tertiaryContainer
                                  : null,
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Text(
                                '${d == device ? draft!.label : d.config.label}  ·  ${d.state}${d.flash == null ? '' : '  ·  ${d.flash} long press'}',
                              ),
                            ),
                          const Divider(),
                          Expanded(
                            child: c.events.isEmpty
                                ? const Center(
                                    child: Text(
                                      'Press a controller button to begin.',
                                    ),
                                  )
                                : ListView.builder(
                                    itemCount: c.events.length,
                                    itemBuilder: (context, i) => Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 5,
                                      ),
                                      child: Text(
                                        c.events.elementAt(i),
                                        style: const TextStyle(
                                          fontFeatures: [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                          ),
                          const Divider(),
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: Text(
                              previous == Mode.editing
                                  ? 'Adjust settings'
                                  : 'End test',
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  } finally {
    c.switchMode(previous);
  }
}

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'controller.dart';
import 'editor.dart';
import 'engine.dart';
import 'gestures.dart';
import 'monitor.dart';
import 'profiles.dart';
import 'profile_transfer.dart';
import 'sync_settings.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = Controller(
    SharedPreferencesAsync(),
    platform: defaultTargetPlatform,
  );
  await controller.start();
  runApp(MainApp(controller));
}

class MainApp extends StatelessWidget {
  const MainApp(this.controller, {super.key});
  final Controller controller;
  ThemeData _theme(Brightness brightness) {
    final mac = controller.mac, mobile = controller.android;
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xff007966),
      brightness: brightness,
    );
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(
        mobile
            ? 22
            : mac
            ? 12
            : 6,
      ),
    );
    return ThemeData(
      colorScheme: scheme,
      platform: controller.platform,
      fontFamily: mac
          ? '.AppleSystemUIFont'
          : mobile
          ? null
          : 'Segoe UI',
      visualDensity: mobile ? VisualDensity.standard : VisualDensity.compact,
      scaffoldBackgroundColor: scheme.surfaceContainerLow,
      appBarTheme: AppBarThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        centerTitle: mac,
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        elevation: 0,
        margin: const EdgeInsets.only(bottom: 14),
        shape: shape,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: mobile ? null : shape),
      ),
      inputDecorationTheme: const InputDecorationThemeData(
        border: OutlineInputBorder(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final light = _theme(Brightness.light), dark = _theme(Brightness.dark);
    return ListenableBuilder(
      listenable: controller,
      child: _Home(controller),
      builder: (context, child) => MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Thumb Ctrl',
        theme: light,
        darkTheme: dark,
        themeMode: controller.theme,
        home: child,
      ),
    );
  }
}

class _Home extends StatefulWidget {
  const _Home(this.c);
  final Controller c;
  @override
  State<_Home> createState() => _HomeState();
}

class _HomeState extends State<_Home> {
  Controller get c => widget.c;
  int page = 0;
  bool _opening = false;

  @override
  void initState() {
    super.initState();
    c.addListener(_handleIncoming);
    _handleIncoming();
  }

  @override
  void dispose() {
    c.removeListener(_handleIncoming);
    super.dispose();
  }

  void _handleIncoming() {
    if (_opening ||
        c.incomingProfiles.isEmpty ||
        c.mode != Mode.live ||
        c.saving) {
      return;
    }
    _opening = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (c.mode == Mode.live && !c.saving) {
        c.switchMode(Mode.editing);
        try {
          await importProfileFile(
            context,
            c,
            incoming: c.incomingProfiles.removeFirst(),
          );
        } finally {
          c.switchMode(Mode.live);
        }
      }
      _opening = false;
      if (mounted) _handleIncoming();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  static const tabs = [
    ('Controllers', Icons.sports_esports_outlined),
    ('Diagnostics', Icons.monitor_heart_outlined),
    ('Settings', Icons.tune),
  ];
  void select(int index) {
    if (c.mode == Mode.probe) c.cancelProbe();
    if (c.mode == Mode.identify) c.switchMode(Mode.live);
    c.stopScan();
    setState(() => page = index);
    c.refresh();
  }

  Future<void> _add() async {
    c.scan();
    await showDialog<void>(
      context: context,
      builder: (context) => ListenableBuilder(
        listenable: c,
        builder: (context, _) => AlertDialog(
          title: const Text('Add controller'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'If the BC2 is asleep, tap a button. If it’s awake but missing, check whether another device is connected to it.',
                  ),
                  const SizedBox(height: 16),
                  if (c.scanning)
                    const LinearProgressIndicator()
                  else if (c.found.isEmpty)
                    const Text('No controllers found.'),
                  if (c.error != null) ErrorNotice(c),
                  for (final e in c.found.entries)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(e.value),
                      subtitle: Text(e.key),
                      trailing: const Icon(Icons.add),
                      onTap: () async {
                        if (await c.save(
                              e.key,
                              DeviceConfig.defaults(e.value),
                            ) &&
                            context.mounted) {
                          Navigator.pop(context);
                        }
                      },
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
            FilledButton(
              onPressed: c.scanning
                  ? null
                  : () {
                      c.dismiss();
                      c.scan();
                    },
              child: const Text('Scan again'),
            ),
          ],
        ),
      ),
    );
    c.stopScan();
  }

  Future<void> _edit(Remote d) async {
    c.switchMode(Mode.editing);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => Editor(c, d)),
    );
    c.switchMode(Mode.live);
  }

  Future<void> _forget(Remote d) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Forget ${d.config.label}?'),
        content: const Text(
          'This disconnects the controller and deletes its mappings from every profile.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Forget'),
          ),
        ],
      ),
    );
    if (ok == true) await c.save(d.id, null);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: c,
    builder: (context, _) {
      final wide = MediaQuery.sizeOf(context).width >= 700;
      final colors = Theme.of(context).colorScheme;
      final nav = wide
          ? Container(
              width: 194,
              color: colors.surfaceContainer,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 26, 12, 28),
                    child: Row(
                      children: [
                        Image.asset('assets/mark.png', width: 34),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Thumb Ctrl',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (final (i, t) in tabs.indexed)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 2,
                      ),
                      child: Material(
                        color: page == i
                            ? colors.secondaryContainer
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                        child: ListTile(
                          dense: true,
                          leading: Icon(t.$2),
                          title: Text(t.$1),
                          onTap: () => select(i),
                        ),
                      ),
                    ),
                ],
              ),
            )
          : null;
      return Scaffold(
        bottomNavigationBar: wide
            ? null
            : NavigationBar(
                selectedIndex: page,
                onDestinationSelected: select,
                destinations: [
                  for (final t in tabs)
                    NavigationDestination(icon: Icon(t.$2), label: t.$1),
                ],
              ),
        body: SafeArea(
          child: Row(
            children: [
              ?nav,
              Expanded(
                child: Align(
                  alignment: Alignment.topCenter,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 800),
                    child: ListView(
                      key: ValueKey(page),
                      padding: EdgeInsets.all(wide ? 30 : 18),
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                tabs[page].$1,
                                style: Theme.of(context).textTheme.headlineSmall
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                            ),
                            IconButton(
                              onPressed: c.refresh,
                              tooltip: 'Refresh status',
                              icon: const Icon(Icons.refresh),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        if (c.error != null) ErrorNotice(c),
                        ...switch (page) {
                          0 => _controllers(context),
                          1 => _diagnostics(),
                          _ => _settings(),
                        },
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
  List<Widget> _controllers(BuildContext context) {
    final identify = c.mode == Mode.identify;
    final colors = Theme.of(context).colorScheme;
    return [
      ProfileBar(c),
      if (c.paused)
        Card(
          child: ListTile(
            leading: const Icon(Icons.bluetooth_disabled),
            title: const Text('Bluetooth auto-connect is off'),
            trailing: TextButton(
              onPressed: () => c.setPaused(false),
              child: const Text('Turn on'),
            ),
          ),
        ),
      if (c.devices.isEmpty)
        Card(
          child: Padding(
            padding: const EdgeInsets.all(28),
            child: Column(
              children: [
                Image.asset('assets/mark.png', width: 78),
                const SizedBox(height: 18),
                Text(
                  'Connect your first controller',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 10),
                const Text(
                  'Assign a shortcut to each button, then try it without sending any commands.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),
                FilledButton.icon(
                  onPressed: c.paused ? null : _add,
                  icon: const Icon(Icons.add),
                  label: const Text('Add controller'),
                ),
              ],
            ),
          ),
        ),
      if (identify)
        Card(
          color: colors.tertiaryContainer,
          child: ListTile(
            title: Text(
              c.identified == null
                  ? 'Tap a button to identify its controller'
                  : 'Identified: ${c.devices[c.identified]?.config.label}',
            ),
            subtitle: const Text('Output paused for both controllers'),
            trailing: TextButton(
              onPressed: () => c.switchMode(Mode.live),
              child: const Text('Done'),
            ),
          ),
        ),
      for (final d in c.devices.values)
        Card(
          color: d.flash != null || d.id == c.identified
              ? colors.primaryContainer
              : null,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.bluetooth,
                      color: d.state == 'connected'
                          ? colors.primary
                          : colors.outline,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        d.config.label,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                    ),
                    if (d.battery != null) Text('${d.battery}%'),
                    IconButton(
                      tooltip: 'Forget controller',
                      onPressed: identify ? null : () => _forget(d),
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
                Text(
                  '${d.state}  ·  ${d.dispatched} sent${d.flash == null ? '' : '  ·  ${d.flash} long press'}',
                ),
                if (d.detail != null) Text(d.detail!),
                const Divider(height: 24),
                for (final row in [('+', d.config.plus), ('−', d.config.minus)])
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(child: Text(row.$1)),
                    title: Text(actionName(row.$2.action)),
                    subtitle: Text(
                      [
                        if (row.$2.hold == Hold.single) 'Single only',
                        if (row.$2.hold == Hold.repeat) 'Repeat',
                        if (row.$2.hold == Hold.longPress)
                          'Long press: ${actionName(row.$2.alternate!)}',
                        if (row.$2.doubleAction != null)
                          'Double-click: ${actionName(row.$2.doubleAction!)}',
                      ].join(' · '),
                    ),
                  ),
                if (d.config.combo != null)
                  Text('Both  ·  ${actionName(d.config.combo!)}'),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: identify || c.saving ? null : () => _edit(d),
                      icon: const Icon(Icons.tune),
                      label: const Text('Edit mappings'),
                    ),
                    if (d.state != 'connected' && !c.paused)
                      TextButton(
                        onPressed: () =>
                            c.call('connect', {'id': d.id, 'retry': true}),
                        child: const Text('Reconnect'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      if (c.devices.isNotEmpty && !identify)
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: () => showMonitor(context, c),
              icon: const Icon(Icons.science_outlined),
              label: const Text('Test'),
            ),
            OutlinedButton(
              onPressed: () => c.switchMode(Mode.identify),
              child: const Text('Identify'),
            ),
            if (c.devices.length < 2)
              TextButton.icon(
                onPressed: c.paused ? null : _add,
                icon: const Icon(Icons.add),
                label: const Text('Add controller'),
              ),
          ],
        ),
      const SizedBox(height: 20),
      Text(c.bluetooth, style: Theme.of(context).textTheme.bodySmall),
      if (!c.authorized ||
          c.android &&
              (!c.actions.contains('right') || !c.actions.contains('left')))
        Padding(padding: const EdgeInsets.only(top: 12), child: _permission()),
    ];
  }

  Widget _permission() => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            c.android
                ? 'Android controls'
                : c.mac
                ? 'Accessibility access'
                : 'Keyboard output',
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 6),
          Text(
            c.android
                ? 'Media controls work without Accessibility. Enable Thumb Ctrl in Accessibility to send navigation commands. D-pad requires Android 13 or newer and system support.'
                : c.mac
                ? 'Allow Thumb Ctrl in Privacy & Security → Accessibility to send shortcuts to the focused app.'
                : 'Shortcuts go to the focused app. Windows blocks input to apps running at a higher privilege level.',
          ),
          if (c.android || c.mac)
            TextButton(
              onPressed: () => c.call('accessibility'),
              child: const Text('Open Accessibility settings'),
            ),
        ],
      ),
    ),
  );
  List<Widget> _diagnostics() => [
    Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.bluetooth),
            title: Text(c.bluetooth),
            subtitle: const Text('Bluetooth'),
            trailing: TextButton(
              onPressed: () async {
                await c.call('permissions');
                await c.refresh();
              },
              child: const Text('Allow'),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.keyboard),
            title: Text(
              c.authorized
                  ? 'Output access enabled'
                  : 'Output access not enabled',
            ),
            subtitle: Text(
              c.android
                  ? 'Android API ${c.api} · ${c.actions.map(actionName).join(', ')}'
                  : 'Shortcuts follow keyboard focus',
            ),
          ),
        ],
      ),
    ),
    _permission(),
    if (c.android)
      Card(
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Background seek check',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 8),
              const Text(
                'No controller required. Start playback, note the time, choose a direction here, then switch back within 5 seconds. This sends a real D-pad command. Check for a 15-second seek, not just a focus change.',
              ),
              const SizedBox(height: 12),
              if (c.mode == Mode.probe)
                OutlinedButton(
                  onPressed: c.cancelProbe,
                  child: const Text('Cancel command'),
                )
              else
                Wrap(
                  spacing: 8,
                  children: [
                    for (final a in ['left', 'right'])
                      FilledButton.tonal(
                        onPressed:
                            c.authorized && c.api >= 33 && c.actions.contains(a)
                            ? () => c.probe(a)
                            : null,
                        child: Text('Send ${actionName(a)}'),
                      ),
                  ],
                ),
              if (c.probeResult != null) Text(c.probeResult!),
            ],
          ),
        ),
      ),
    for (final d in c.devices.values)
      Card(
        child: ListTile(
          title: Text(d.config.label),
          subtitle: SelectableText(
            '${d.id}\n${d.state} · ${d.dispatched} accepted commands',
          ),
        ),
      ),
    if (c.devices.isNotEmpty)
      TextButton(
        onPressed: c.clear,
        child: const Text('Reset dispatch counts'),
      ),
  ];
  List<Widget> _settings() => [
    if (c.android) BluetoothSettings(c),
    if (c.android && c.chromebook) SyncSettings(c),
    Card(
      child: ListTile(
        leading: const Icon(Icons.touch_app_outlined),
        title: const Text('Gestures'),
        subtitle: Text(
          'Hold ${c.gestures.threshold} ms · Double-click ${c.gestures.window} ms',
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => editGestures(context, c),
      ),
    ),
    Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Appearance', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                for (final t in ThemeMode.values)
                  ChoiceChip(
                    label: Text(actionName(t.name)),
                    selected: c.theme == t,
                    onSelected: (_) => c.setTheme(t),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
    const Card(
      child: ListTile(
        leading: Icon(Icons.lock_outline),
        title: Text('Stored on this device'),
        subtitle: Text(
          'Controller assignments and preferences stay local. No account or cloud sync.',
        ),
      ),
    ),
    Card(
      child: ListTile(
        leading: Image.asset('assets/mark.png', width: 32),
        title: const Text('Thumb Ctrl'),
        subtitle: const Text('Open source · MIT license'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () =>
            showLicensePage(context: context, applicationName: 'Thumb Ctrl'),
      ),
    ),
  ];
}

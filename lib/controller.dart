import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'engine.dart';
import 'sync.dart';

const _transport = {
  'previous': 'Previous track',
  'playPause': 'Play / pause',
  'next': 'Next track',
};
const _volume = {'volumeDown': 'Volume down', 'volumeUp': 'Volume up'};
const androidMedia = {..._transport, 'stop': 'Stop', ..._volume};
const desktopMedia = {..._transport, 'mute': 'Mute', ..._volume};
const navigation = {
  'left': 'Left',
  'right': 'Right',
  'up': 'Up',
  'down': 'Down',
  'select': 'Select',
  'back': 'Back',
  'home': 'Home',
  'recents': 'Recents',
};
const keyNames = {
  ...navigation,
  ...androidMedia,
  'mute': 'Mute',
  'meta': 'Meta',
  'pageUp': 'Page up',
  'pageDown': 'Page down',
  'minus': '−',
  'equal': '=',
  'comma': ',',
  'period': '.',
  'slash': '/',
};
String actionName(String action) => action
    .split('+')
    .map((s) => keyNames[s] ?? '${s[0].toUpperCase()}${s.substring(1)}')
    .join(' + ');

class DeviceConfig {
  DeviceConfig(this.label, this.plus, this.minus, this.combo);
  DeviceConfig.defaults(String label)
    : this(
        label,
        const Mapping(action: 'right', hold: Hold.repeat),
        const Mapping(action: 'left', hold: Hold.repeat),
        null,
      );
  DeviceConfig.fromJson(Map<String, dynamic> json)
    : this(
        json['label'],
        Mapping.fromJson(json['plus']),
        Mapping.fromJson(json['minus']),
        json['combo'],
      );
  final String label;
  final Mapping plus, minus;
  final String? combo;
  Map<String, dynamic> toJson() => {
    'label': label,
    'plus': plus.toJson(),
    'minus': minus.toJson(),
    'combo': combo,
  };
  DeviceConfig relabel(String label) => DeviceConfig(label, plus, minus, combo);
}

class Profile {
  Profile(this.id, this.configs, [this.spare = const []]);

  /// Survives renames; shared with the Chrome extension.
  final String id;

  /// Mappings by local controller id.
  final Map<String, DeviceConfig> configs;

  /// Synced mappings for controller slots this device has not filled yet.
  final List<DeviceConfig> spare;
}

typedef SyncProfile = ({
  String id,
  String name,
  List<DeviceConfig> controllers,
});

String randomId([int bytes = 16]) {
  final random = Random.secure();
  return [
    for (var i = 0; i < bytes; i++)
      random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
}

class Remote {
  Remote(this.id, this.config);
  final String id;
  DeviceConfig config;
  Engine? engine;
  String state = 'disconnected';
  String? detail;
  int? battery;
  int dispatched = 0;
  String? flash;
  Timer? fade;
  void close() {
    engine?.dispose();
    engine = null;
    fade?.cancel();
    flash = null;
    battery = null;
  }
}

enum Mode { live, identify, editing, test, probe }

class Controller extends ChangeNotifier with WidgetsBindingObserver {
  Controller(this.prefs, {required this.platform});
  final SharedPreferencesAsync prefs;
  final TargetPlatform platform;
  bool get android => platform == TargetPlatform.android;
  Map<String, String> get mediaActions => android ? androidMedia : desktopMedia;
  bool get mac => platform == TargetPlatform.macOS;
  static const channel = MethodChannel('thumbctrl/native');
  final devices = <String, Remote>{};
  static const _initialProfile = 'Default';
  Map<String, Profile> _profiles = {_initialProfile: Profile(randomId(), {})};
  String _active = _initialProfile;
  String get activeProfile => _active;
  Iterable<String> get profileNames => _profiles.keys;
  List<DeviceConfig> get spare => _profiles[_active]!.spare;

  /// Changes with every saved edit. Fresh after a restart.
  String revision = randomId();

  /// False if saved settings could not be read.
  bool loaded = false;
  late final sync = SyncService(this);
  bool get saving => _saving;
  final found = <String, String>{};
  final incomingProfiles = ListQueue<Uint8List>();
  final clock = Stopwatch()..start();
  ThemeMode theme = ThemeMode.system;
  Mode mode = Mode.live;
  String bluetooth = 'Checking Bluetooth…';
  bool authorized = false, scanning = false;

  /// Running under ChromeOS.
  bool chromebook = false;

  /// Bluetooth auto-connect is suspended. Persisted by the Android service.
  bool paused = false;
  int api = 0;
  Set<String> actions = {};
  String? error, identified, probeResult;
  Timer? _scanTimer, _probe;
  int _start = 0;
  final events = ListQueue<String>();
  final counts = <String, int>{};
  Remote? _edited;
  DeviceConfig? _draft;
  Gestures gestures = const Gestures();
  Gestures? _preview;
  bool _closed = false;

  Future<void> start() async {
    WidgetsBinding.instance.addObserver(this);
    channel.setMethodCallHandler(_receive);
    try {
      theme = ThemeMode.values.byName(
        await prefs.getString('theme') ?? 'system',
      );
      final stored = await prefs.getString('profiles');
      // Earlier builds stored a single set of assignments under "devices".
      final data = stored == null
          ? {
              'active': _initialProfile,
              'profiles': {
                _initialProfile: jsonDecode(
                  await prefs.getString('devices') ?? '{}',
                ),
              },
            }
          : jsonDecode(stored) as Map<String, dynamic>;
      final timing = data['gestures'];
      if (timing != null) {
        gestures = Gestures.fromJson(timing as Map<String, dynamic>);
      } else {
        final legacy = await prefs.getString('gestures');
        if (legacy != null) gestures = Gestures.fromJson(jsonDecode(legacy));
      }
      final ids = data['ids'] as Map<String, dynamic>? ?? const {};
      final spare = data['spare'] as Map<String, dynamic>? ?? const {};
      final profiles = (data['profiles'] as Map<String, dynamic>).map(
        (name, configs) => MapEntry(
          name,
          Profile(
            ids[name] as String? ?? randomId(),
            (configs as Map<String, dynamic>).map(
              (id, config) => MapEntry(id, DeviceConfig.fromJson(config)),
            ),
            [
              for (final config in spare[name] as List? ?? const [])
                DeviceConfig.fromJson(config),
            ],
          ),
        ),
      );
      final String active = data['active'] as String;
      for (final entry in profiles[active]!.configs.entries) {
        devices[entry.key] = Remote(entry.key, entry.value);
      }
      _profiles = profiles;
      _active = active;
      loaded = true;
      // Ids must stay the same from the first launch that assigns them.
      if (profiles.keys.any((name) => !ids.containsKey(name))) {
        await store('profiles', _encode(profiles, active));
      }
    } catch (e) {
      error = 'Could not read settings: $e';
    }
    await refresh();
    for (final id in devices.keys) {
      unawaited(call('connect', {'id': id}));
    }
    if (android) await sync.load();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      refresh();
      if (android) unawaited(sync.resume());
    }
  }

  @override
  void dispose() {
    _closed = true;
    WidgetsBinding.instance.removeObserver(this);
    channel.setMethodCallHandler(null);
    _scanTimer?.cancel();
    _probe?.cancel();
    for (final d in devices.values) {
      d.close();
    }
    sync.dispose();
    super.dispose();
  }

  void _update() {
    if (!_closed) notifyListeners();
  }

  void fail(String message) {
    error = message;
    _update();
  }

  void dismiss() {
    error = null;
    _update();
  }

  Future<bool> call(
    String method, [
    Map<String, Object> args = const {},
  ]) async {
    try {
      await channel.invokeMethod<void>(method, args);
      return true;
    } on PlatformException catch (e) {
      fail(e.message ?? e.code);
      return false;
    }
  }

  Future<void> refresh() async {
    try {
      final s = (await channel.invokeMapMethod<String, dynamic>('status', {}))!;
      bluetooth = s['bluetooth'];
      authorized = s['authorized'];
      api = s['api'] ?? 0;
      actions = Set<String>.from(s['actions']);
      chromebook = s['chromebook'] ?? false;
      paused = s['paused'] ?? false;
      _update();
    } on PlatformException catch (e) {
      fail(e.message ?? e.code);
    }
  }

  Future<void> scan() async {
    if (scanning) return;
    found.clear();
    scanning = true;
    _update();
    if (!await call('permissions') || !scanning || !await call('scan')) {
      stopScan();
      return;
    }
    if (!scanning) {
      await call('stopScan');
      return;
    }
    _scanTimer = Timer(const Duration(seconds: 15), stopScan);
    await refresh();
  }

  void stopScan() {
    if (!scanning) return;
    _scanTimer?.cancel();
    scanning = false;
    unawaited(call('stopScan'));
    _update();
  }

  Future<void> setPaused(bool value) async {
    if (value) stopScan();
    if (await call('pause', {'paused': value})) await refresh();
  }

  Future<bool> store(String key, String value) async {
    try {
      await prefs.setString(key, value);
      return true;
    } catch (e) {
      fail('Could not save settings: $e');
      return false;
    }
  }

  Future<void> setTheme(ThemeMode value) async {
    if (await store('theme', value.name)) {
      theme = value;
      _update();
    }
  }

  bool _saving = false;
  bool _switching = false;

  String _encode(
    Map<String, Profile> profiles,
    String active, [
    Gestures? timing,
  ]) => jsonEncode({
    'gestures': timing ?? gestures,
    'active': active,
    'profiles': {for (final e in profiles.entries) e.key: e.value.configs},
    'ids': {for (final e in profiles.entries) e.key: e.value.id},
    'spare': {
      for (final e in profiles.entries)
        if (e.value.spare.isNotEmpty) e.key: e.value.spare,
    },
  });

  // Store selection and assignments together. Don't expose a partially saved
  // switch, or let a held button produce actions while the write is pending.
  Future<bool> _commitProfiles(
    Map<String, Profile> next,
    String active, {
    Gestures? timing,
  }) async {
    if (_saving) return false;
    _saving = true;
    _switching = active != _active;
    if (_switching) {
      for (final d in devices.values) {
        d.engine?.cancel();
      }
    }
    _update();
    try {
      if (!await store('profiles', _encode(next, active, timing))) return false;
      if (timing != null) gestures = timing;
      _profiles = next;
      _active = active;
      revision = randomId();
      for (final d in devices.values) {
        final config = next[active]!.configs[d.id];
        if (config == null) continue;
        if (_switching || config != d.config || timing != null) {
          d.config = config;
          _configure(d);
          d.fade?.cancel();
          d.flash = null;
          d.dispatched = 0;
        }
      }
      return true;
    } finally {
      _saving = false;
      _switching = false;
      _update();
    }
  }

  String? profileNameError(String input, {bool renaming = false}) {
    final name = input.trim().toLowerCase();
    if (name.isEmpty) return 'Enter a profile name';
    if (profileNames.any(
      (p) => p.toLowerCase() == name && !(renaming && p == _active),
    )) {
      return 'That profile name is already in use';
    }
    return null;
  }

  Future<bool> selectProfile(String name) {
    if (!_profiles.containsKey(name) || name == _active) {
      return Future.value(false);
    }
    return _commitProfiles(_profiles, name);
  }

  Future<bool> createProfile(
    String input, {
    bool duplicate = false,
    Map<String, DeviceConfig> imported = const {},
  }) {
    if (profileNameError(input) != null) return Future.value(false);
    final name = input.trim();
    final configs = <String, DeviceConfig>{};
    for (final d in devices.values) {
      final source = duplicate ? d.config : imported[d.id];
      configs[d.id] =
          source?.relabel(d.config.label) ??
          DeviceConfig.defaults(d.config.label);
    }
    return _commitProfiles({
      ..._profiles,
      name: Profile(randomId(), configs, duplicate ? spare : const []),
    }, name);
  }

  Future<bool> renameProfile(String input) {
    if (profileNameError(input, renaming: true) != null) {
      return Future.value(false);
    }
    final name = input.trim();
    return _commitProfiles({
      for (final e in _profiles.entries)
        (e.key == _active ? name : e.key): e.value,
    }, name);
  }

  Future<bool> deleteProfile() {
    if (_profiles.length == 1) return Future.value(false);
    final next = {..._profiles}..remove(_active);
    return _commitProfiles(next, next.keys.first);
  }

  Future<bool> save(String id, DeviceConfig? config) async {
    final existing = devices[id];
    if (existing == null && devices.length >= 2) return false;
    final next = <String, Profile>{};
    for (final entry in _profiles.entries) {
      final profile = entry.value;
      var configs = profile.configs;
      var spare = profile.spare;
      if (config == null) {
        configs = {...configs}..remove(id);
      } else if (existing == null) {
        // A new controller takes over the next synced slot.
        configs = {
          ...configs,
          id: spare.isNotEmpty
              ? spare.first.relabel(config.label)
              : entry.key == _active
              ? config
              : DeviceConfig.defaults(config.label),
        };
        spare = spare.skip(1).toList();
      } else if (entry.key == _active) {
        configs = {...configs, id: config};
      } else if (config.label != existing.config.label) {
        configs = {...configs, id: configs[id]!.relabel(config.label)};
      }
      next[entry.key] = Profile(profile.id, configs, spare);
    }
    if (!await _commitProfiles(next, _active)) return false;
    if (config == null) {
      devices.remove(id)?.close();
      await call('disconnect', {'id': id});
    } else if (existing == null) {
      devices[id] = Remote(id, next[_active]!.configs[id]!);
      stopScan();
      await call('connect', {'id': id});
    }
    _update();
    return true;
  }

  /// Profiles with controller mappings in slot order, without Bluetooth ids.
  Map<String, Object> syncSnapshot() => {
    'revision': revision,
    'profiles': [
      for (final e in _profiles.entries)
        {
          'id': e.value.id,
          'name': e.key,
          'controllers': [
            for (final d in devices.values)
              e.value.configs[d.id] ?? DeviceConfig.defaults(d.config.label),
            ...e.value.spare,
          ],
        },
    ],
    'gestures': gestures,
  };

  /// Replaces all profiles with validated ones, keeping local labels and, when
  /// it still exists, the active profile.
  Future<bool> replaceProfiles(List<SyncProfile> profiles, Gestures? timing) {
    final activeId = _profiles[_active]!.id;
    final next = {
      for (final p in profiles)
        p.name: Profile(p.id, {
          for (final (i, d) in devices.values.indexed)
            d.id: i < p.controllers.length
                ? p.controllers[i].relabel(d.config.label)
                : DeviceConfig.defaults(d.config.label),
        }, p.controllers.skip(devices.length).toList()),
    };
    final active = profiles.firstWhere(
      (p) => p.id == activeId,
      orElse: () => profiles.first,
    );
    return _commitProfiles(next, active.name, timing: timing);
  }

  Future<bool> saveGestures(Gestures value) {
    if (value.error != null) return Future.value(false);
    return _commitProfiles(_profiles, _active, timing: value);
  }

  void switchMode(
    Mode next, {
    Remote? device,
    DeviceConfig? draft,
    Gestures? preview,
  }) {
    _preview = preview;
    _probe?.cancel();
    mode = next;
    _edited = device;
    _draft = draft;
    identified = null;
    for (final d in devices.values) {
      _configure(d);
    }
    clear();
  }

  void _configure(Remote d) {
    final p = d == _edited && _draft != null ? _draft! : d.config;
    d.engine?.configure(
      plus: p.plus,
      minus: p.minus,
      combo: p.combo,
      gestures: _preview ?? gestures,
    );
  }

  void clear() {
    for (final d in devices.values) {
      d.engine?.cancel();
      d.dispatched = 0;
    }
    events.clear();
    counts.clear();
    _start = clock.elapsedMilliseconds;
    _update();
  }

  void _log(Remote d, String button, String text) {
    if (mode == Mode.identify) {
      identified = d.id;
      _update();
      return;
    }
    if (mode != Mode.test) return;
    final label = d == _edited ? _draft!.label : d.config.label;
    events.addFirst(
      '${clock.elapsedMilliseconds - _start} ms  ·  $label  $button  ·  $text',
    );
    if (events.length > 250) events.removeLast();
    _update();
  }

  Future<void> _send(Remote d, String button, String action) async {
    if (mode == Mode.test) {
      final key = '${d.id}:$action';
      final n = counts.update(key, (n) => n + 1, ifAbsent: () => 1);
      _log(d, button, '${actionName(action)}  #$n');
    } else if (mode == Mode.live && !_switching) {
      final config = d.config;
      final name = _active;
      if (!await call('send', {'action': action}) ||
          name != _active ||
          d.config != config) {
        return;
      }
      d.dispatched++;
      _update();
    }
  }

  void _feedback(Remote d, String button, Gestures m) {
    if (mode != Mode.live && mode != Mode.test) return;
    if (m.beep || m.vibrate) {
      call('feedback', {
        'volume': m.beep ? m.volume : 0.0,
        'vibrate': m.vibrate,
      });
    }
    if (m.highlight) {
      d.flash = button;
      d.fade?.cancel();
      d.fade = Timer(const Duration(milliseconds: 350), () {
        d.flash = null;
        _update();
      });
      _update();
    }
  }

  Engine _engine(Remote d) {
    final p = d == _edited && _draft != null ? _draft! : d.config;
    return Engine(
      plus: p.plus,
      minus: p.minus,
      combo: p.combo,
      gestures: _preview ?? gestures,
      now: () => clock.elapsedMilliseconds,
      send: (b, a) => _send(d, b, a),
      feedback: (b, m) => _feedback(d, b, m),
      log: (b, t) => _log(d, b, t),
    );
  }

  Future<void> _receive(MethodCall event) async {
    if (_closed) return;
    final a = event.arguments as Map;
    final String? id = a['id'];
    if (event.method == 'openProfile') {
      incomingProfiles.add(a['bytes'] as Uint8List);
      _update();
      return;
    }
    if (event.method == 'error') {
      fail(a['message']);
      return;
    }
    if (event.method == 'found') {
      if (scanning && !devices.containsKey(id)) {
        found[id!] = a['name'];
        _update();
      }
      return;
    }
    final d = devices[id];
    if (d == null) return;
    switch (event.method) {
      case 'state':
        d.state = a['state'];
        d.detail = a['detail'];
        if (d.state != 'connected') {
          d.close();
        } else {
          d.engine ??= _engine(d);
        }
        _update();
      case 'battery':
        d.battery = a['level'];
        _update();
      case 'packet':
        final level = d.engine?.packet(a['data']);
        // Track counters during a switch, but require a fresh press afterwards.
        if (_switching) d.engine?.cancel();
        if (level != null && level <= 100 && level != d.battery) {
          d.battery = level;
          _update();
        }
    }
  }

  void probe(String action) {
    switchMode(Mode.probe);
    probeResult =
        'Switch to your player now. Sending ${actionName(action)} in 5 seconds…';
    _update();
    _probe = Timer(const Duration(seconds: 5), () async {
      final ok = await call('send', {'action': action});
      if (_closed || mode != Mode.probe) return;
      probeResult =
          '${actionName(action)}: ${ok ? 'accepted by Android. Check playback separately.' : 'failed. $error'}';
      switchMode(Mode.live);
    });
  }

  void cancelProbe() {
    probeResult = 'Cancelled';
    switchMode(Mode.live);
  }
}

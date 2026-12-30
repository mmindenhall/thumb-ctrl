import AVFoundation
import ApplicationServices
import Carbon.HIToolbox
import Cocoa
import CoreBluetooth
import FlutterMacOS
import IOKit.hidsystem

private let uartService = CBUUID(string: "6E400001-B5A3-F393-E0A9-E50E24DCCA9E")
private let uartTx = CBUUID(string: "6E400003-B5A3-F393-E0A9-E50E24DCCA9E")
private let batteryService = CBUUID(string: "180F")
private let batteryLevel = CBUUID(string: "2A19")
private let rememberedKey = "controllers"

/// Native side of the `thumbctrl/native` channel. Everything runs on the main thread.
final class ThumbCtrlBridge: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
  private let channel: FlutterMethodChannel
  private var central: CBCentralManager?

  private var wanted = Set<UUID>(
    (UserDefaults.standard.stringArray(forKey: rememberedKey) ?? []).compactMap(UUID.init))
  private var peripherals: [UUID: CBPeripheral] = [:]
  private var discovered: [UUID: CBPeripheral] = [:]
  private var ready = Set<UUID>()
  private var deadlines: [UUID: DispatchWorkItem] = [:]
  private var restarting = Set<UUID>()
  private var batteries: [UUID: Int] = [:]
  private var userScan = false
  private var restored = false
  private var pendingStatus: [FlutterResult] = []
  /// Keeps App Nap from delaying notifications and repeat timers in the background.
  private var activity: NSObjectProtocol?

  private lazy var beep = try? AVAudioPlayer(data: beepWav())

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "thumbctrl/native", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [unowned self] call, result in
      self.handle(call, result: result)
    }
  }

  // MARK: - Channel

  private func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
    // Deferred to the first call so that Dart is listening for the resulting events.
    if !restored {
      restored = true
      updateActivity()
      wanted.forEach(attach)
    }

    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "status":
      status(result)
    case "permissions":
      switch CBCentralManager.authorization {
      case .denied, .restricted: openPrivacySettings("Privacy_Bluetooth")
      default: _ = manager()
      }
      result(nil)
    case "accessibility":
      let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
      if !AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary) {
        openPrivacySettings("Privacy_Accessibility")
      }
      result(nil)
    case "scan":
      result(scan())
    case "stopScan":
      userScan = false
      updateScan()
      result(nil)
    case "connect", "disconnect":
      guard let id = (args["id"] as? String).flatMap(UUID.init) else {
        result(FlutterError(code: "argument", message: "Missing or invalid controller id", details: nil))
        return
      }
      if call.method == "connect" {
        result(connect(id, retry: args["retry"] as? Bool == true))
      } else {
        disconnect(id)
        result(nil)
      }
    case "send":
      result(send(args["action"] as? String ?? ""))
    case "feedback":
      feedback(
        volume: (args["volume"] as? NSNumber)?.floatValue ?? 0,
        vibrate: args["vibrate"] as? Bool ?? false)
      result(nil)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func emit(_ method: String, _ arguments: [String: Any]) {
    channel.invokeMethod(method, arguments: arguments)
  }

  private func emitState(_ id: UUID, _ state: String, detail: String? = nil) {
    var event = ["id": id.uuidString, "state": state]
    event["detail"] = detail
    emit("state", event)
  }

  private func emitError(_ message: String) {
    emit("error", ["message": message])
  }

  // MARK: - Status and permissions

  private func status(_ result: @escaping FlutterResult) {
    if CBCentralManager.authorization == .allowedAlways, manager().state == .unknown {
      pendingStatus.append(result)
      return
    }
    result([
      "bluetooth": bluetoothDescription,
      "authorized": AXIsProcessTrusted(),
      "actions": [String](),
    ])
  }

  private var bluetoothDescription: String {
    switch CBCentralManager.authorization {
    case .notDetermined: return "Bluetooth permission not granted yet"
    case .denied: return "Bluetooth access denied"
    case .restricted: return "Bluetooth access restricted"
    default: break
    }
    switch central?.state ?? .unknown {
    case .poweredOn: return "Bluetooth on"
    case .poweredOff: return "Bluetooth is off"
    case .unsupported: return "Bluetooth LE is not supported"
    case .unauthorized: return "Bluetooth access denied"
    case .resetting: return "Bluetooth is resetting"
    default: return "Starting Bluetooth"
    }
  }

  /// A failure that waiting will not fix without user action.
  private var bluetoothError: FlutterError? {
    let denied =
      CBCentralManager.authorization == .denied || CBCentralManager.authorization == .restricted
    guard denied || central?.state == .unsupported else { return nil }
    return FlutterError(code: "bluetooth", message: bluetoothDescription, details: nil)
  }

  private func openPrivacySettings(_ pane: String) {
    let url = "x-apple.systempreferences:com.apple.preference.security?\(pane)"
    NSWorkspace.shared.open(URL(string: url)!)
  }

  // MARK: - Bluetooth

  private func manager() -> CBCentralManager {
    if let central { return central }
    let created = CBCentralManager(delegate: self, queue: nil)
    central = created
    return created
  }

  private func scan() -> FlutterError? {
    let central = manager()
    if let error = bluetoothError { return error }
    if central.state == .poweredOff {
      return FlutterError(code: "bluetooth", message: bluetoothDescription, details: nil)
    }
    userScan = true
    if central.state == .poweredOn { startUserScan() }
    return nil
  }

  private func startUserScan() {
    guard let central else { return }
    // Restart so that previously seen controllers are reported again.
    central.stopScan()
    updateScan()
    for peripheral in central.retrieveConnectedPeripherals(withServices: [uartService]) {
      consider(peripheral, name: peripheral.name)
    }
  }

  /// Scans while the user asks to, or while a remembered controller is unknown to CoreBluetooth.
  private func updateScan() {
    guard let central, central.state == .poweredOn else { return }
    let needed = userScan || wanted.contains { peripherals[$0] == nil }
    if needed, !central.isScanning {
      central.scanForPeripherals(withServices: nil)
    } else if !needed, central.isScanning {
      central.stopScan()
    }
  }

  private func found(_ peripheral: CBPeripheral, name: String?) {
    discovered[peripheral.identifier] = peripheral
    emit("found", ["id": peripheral.identifier.uuidString, "name": name ?? "Controller"])
  }

  private func connect(_ id: UUID, retry: Bool) -> FlutterError? {
    _ = manager()
    if let error = bluetoothError { return error }
    wanted.insert(id)
    remember()
    if ready.contains(id) {
      emitState(id, "connected")
      if let level = batteries[id] { emit("battery", ["id": id.uuidString, "level": level]) }
    } else if retry, let peripheral = peripherals[id], peripheral.state != .disconnected {
      restarting.insert(id)
      emitState(id, "connecting", detail: "Restarting Bluetooth connection…")
      armDeadline(id)
      central?.cancelPeripheralConnection(peripheral)
    } else if retry || deadlines[id] == nil {
      attach(id)
    }
    return nil
  }

  private func disconnect(_ id: UUID) {
    wanted.remove(id)
    deadlines.removeValue(forKey: id)?.cancel()
    restarting.remove(id)
    discovered[id] = nil
    remember()
    ready.remove(id)
    batteries[id] = nil
    if let peripheral = peripherals.removeValue(forKey: id), central?.state == .poweredOn {
      central?.cancelPeripheralConnection(peripheral)
    }
    emitState(id, "disconnected")
    updateScan()
  }

  private func remember() {
    UserDefaults.standard.set(wanted.map(\.uuidString), forKey: rememberedKey)
    updateActivity()
  }

  private func updateActivity() {
    if !wanted.isEmpty, activity == nil {
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep,
        reason: "Listening for controller buttons")
    } else if wanted.isEmpty, let current = activity {
      ProcessInfo.processInfo.endActivity(current)
      activity = nil
    }
  }

  // CoreBluetooth has no connect timeout. After a stalled attempt, wait for
  // fresh advertising rather than repeatedly connecting to a cached object.
  private func armDeadline(_ id: UUID) {
    deadlines.removeValue(forKey: id)?.cancel()
    let timeout = DispatchWorkItem { [weak self] in
      guard let self, let central = self.central, central.state == .poweredOn,
        self.wanted.contains(id), !self.ready.contains(id) else { return }
      self.deadlines[id] = nil
      self.restarting.remove(id)
      self.discovered[id] = nil
      if let peripheral = self.peripherals.removeValue(forKey: id) {
        peripheral.delegate = nil
        central.cancelPeripheralConnection(peripheral)
      }
      self.waitForAdvertisement(id)
    }
    deadlines[id] = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
  }

  private func waitForAdvertisement(_ id: UUID) {
    guard let central, central.state == .poweredOn else { return }
    emitState(id, "disconnected", detail: "Scanning for the saved Bluetooth ID…")
    // CoreBluetooth normally reports each advertiser only once per scan.
    // Restart when this ID joins a scan already running for another controller.
    if central.isScanning { central.stopScan() }
    updateScan()
    // A peripheral connected to another Mac app may not advertise at all.
    for peripheral in central.retrieveConnectedPeripherals(withServices: [uartService]) {
      consider(peripheral, name: peripheral.name)
    }
  }

  private func attach(_ id: UUID) {
    let central = manager()
    guard central.state == .poweredOn else {
      if central.state != .unknown {
        emitState(id, "disconnected", detail: bluetoothDescription)
      }
      return
    }
    guard !ready.contains(id), !restarting.contains(id) else { return }
    guard let peripheral = peripherals[id] ?? discovered[id]
      ?? central.retrievePeripherals(withIdentifiers: [id]).first
    else {
      waitForAdvertisement(id)
      return
    }
    peripherals[id] = peripheral
    peripheral.delegate = self
    if peripheral.state == .connected {
      subscribe(peripheral)
    } else {
      emitState(id, "connecting", detail: "Waiting for the Bluetooth connection…")
      armDeadline(id)
      if peripheral.state == .disconnected { central.connect(peripheral) }
    }
    updateScan()
  }

  private func subscribe(_ peripheral: CBPeripheral) {
    let id = peripheral.identifier
    emitState(id, "connecting", detail: "Setting up button notifications…")
    armDeadline(id)
    peripheral.discoverServices([uartService, batteryService])
  }

  private func isCurrent(_ peripheral: CBPeripheral) -> Bool {
    peripherals[peripheral.identifier] === peripheral
  }

  private func dropped(_ peripheral: CBPeripheral, _ error: Error?) {
    guard isCurrent(peripheral) else { return }
    let id = peripheral.identifier
    deadlines.removeValue(forKey: id)?.cancel()
    ready.remove(id)
    batteries[id] = nil
    peripherals[id] = nil
    discovered[id] = nil
    if restarting.remove(id) != nil {
      attach(id)
      return
    }
    emitState(id, "disconnected", detail: error?.localizedDescription)
    // Delayed so that a persistent setup failure cannot spin.
    DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
      guard let self, self.wanted.contains(id), self.peripherals[id] == nil,
        self.central?.state == .poweredOn
      else { return }
      self.attach(id)
    }
  }

  /// Reports a setup failure and drops the link, which schedules another attempt.
  private func fail(_ peripheral: CBPeripheral, _ message: String, _ error: Error?) {
    emitError(error.map { "\(message): \($0.localizedDescription)" } ?? message)
    central?.cancelPeripheralConnection(peripheral)
  }

  // MARK: CBCentralManagerDelegate

  func centralManagerDidUpdateState(_ central: CBCentralManager) {
    guard central.state != .unknown else { return }
    for result in pendingStatus { status(result) }
    pendingStatus.removeAll()

    if central.state == .poweredOn {
      wanted.forEach(attach)
      if userScan { startUserScan() }
      return
    }
    // CoreBluetooth invalidates peripherals without reporting disconnections.
    ready.removeAll()
    deadlines.values.forEach { $0.cancel() }
    deadlines.removeAll()
    restarting.removeAll()
    batteries.removeAll()
    peripherals.removeAll()
    discovered.removeAll()
    for id in wanted {
      emitState(id, "disconnected", detail: bluetoothDescription)
    }
    if userScan {
      userScan = false
      emitError(bluetoothDescription)
    }
  }

  func centralManager(
    _ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
    advertisementData: [String: Any], rssi RSSI: NSNumber
  ) {
    let id = peripheral.identifier
    let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
    let services = advertisementData[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []
    if wanted.contains(id) || services.contains(uartService)
      || name?.localizedCaseInsensitiveContains("BC2") == true
    {
      consider(peripheral, name: name)
    }
  }

  private func consider(_ peripheral: CBPeripheral, name: String?) {
    let id = peripheral.identifier
    if userScan { found(peripheral, name: name) }
    if wanted.contains(id) {
      guard peripherals[id] == nil else { return }
      discovered[id] = peripheral
      attach(id)
    } else if let name, name.localizedCaseInsensitiveContains("BC2") {
      // A name alone is not a safe basis for transferring button mappings.
      for missing in wanted where peripherals[missing] == nil {
        emitState(missing, "disconnected",
          detail: "Found \(name) with a different Bluetooth ID. Check Add controller.")
      }
    }
  }

  func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
    guard isCurrent(peripheral) else {
      central.cancelPeripheralConnection(peripheral)
      return
    }
    guard !restarting.contains(peripheral.identifier) else { return }
    subscribe(peripheral)
  }

  func centralManager(
    _ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?
  ) {
    dropped(peripheral, error)
  }

  func centralManager(
    _ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?
  ) {
    dropped(peripheral, error)
  }

  // MARK: CBPeripheralDelegate

  func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
    guard isCurrent(peripheral) else { return }
    let services = peripheral.services ?? []
    guard error == nil, services.contains(where: { $0.uuid == uartService }) else {
      fail(peripheral, "Controller button service not found", error)
      return
    }
    for service in services {
      peripheral.discoverCharacteristics(
        [service.uuid == uartService ? uartTx : batteryLevel], for: service)
    }
  }

  func peripheral(_ peripheral: CBPeripheral, didModifyServices invalidatedServices: [CBService]) {
    if isCurrent(peripheral), invalidatedServices.contains(where: { $0.uuid == uartService }) {
      central?.cancelPeripheralConnection(peripheral)
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?
  ) {
    guard isCurrent(peripheral) else { return }
    let characteristics = service.characteristics ?? []
    if service.uuid == uartService {
      guard let tx = characteristics.first(where: { $0.uuid == uartTx }) else {
        fail(peripheral, "Controller button characteristic not found", error)
        return
      }
      peripheral.setNotifyValue(true, for: tx)
    } else if let level = characteristics.first(where: { $0.uuid == batteryLevel }) {
      peripheral.readValue(for: level)
      if level.properties.contains(.notify) { peripheral.setNotifyValue(true, for: level) }
    }
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
    error: Error?
  ) {
    guard isCurrent(peripheral), characteristic.uuid == uartTx else { return }
    guard error == nil, characteristic.isNotifying else {
      fail(peripheral, "Could not subscribe to controller buttons", error)
      return
    }
    guard !restarting.contains(peripheral.identifier) else { return }
    deadlines.removeValue(forKey: peripheral.identifier)?.cancel()
    ready.insert(peripheral.identifier)
    emitState(peripheral.identifier, "connected")
  }

  func peripheral(
    _ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?
  ) {
    guard isCurrent(peripheral), error == nil, let data = characteristic.value else { return }
    let id = peripheral.identifier
    if characteristic.uuid == uartTx {
      emit("packet", ["id": id.uuidString, "data": FlutterStandardTypedData(bytes: data)])
    } else if characteristic.uuid == batteryLevel, let level = data.first {
      batteries[id] = Int(level)
      emit("battery", ["id": id.uuidString, "level": Int(level)])
    }
  }

  // MARK: - Keyboard output

  private func send(_ action: String) -> FlutterError? {
    guard AXIsProcessTrusted() else {
      return FlutterError(
        code: "permission",
        message: "Allow Thumb Ctrl in System Settings > Privacy & Security > Accessibility",
        details: nil)
    }
    if let key = mediaKeys[action] {
      // Auxiliary control events encode the key in the upper word and
      // the down/up phase in both the flags and the low word.
      func event(_ phase: NSEvent.EventType) -> CGEvent? {
        let flags = phase.rawValue << 8
        return NSEvent.otherEvent(
          with: .systemDefined, location: .zero,
          modifierFlags: NSEvent.ModifierFlags(rawValue: flags),
          timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: 0, context: nil,
          subtype: 8, data1: (key << 16) | Int(flags), data2: -1
        )?.cgEvent
      }
      guard let down = event(.keyDown), let up = event(.keyUp) else {
        return FlutterError(code: "action", message: "Could not create media key event", details: nil)
      }
      down.post(tap: .cghidEventTap)
      up.post(tap: .cghidEventTap)
      return nil
    }
    var parts = action.split(separator: "+").map(String.init)
    guard let name = parts.popLast(), let key = keyCodes[name],
      parts.allSatisfy({ modifierKeys[$0] != nil })
    else {
      return FlutterError(code: "action", message: "Unsupported key action: \(action)", details: nil)
    }

    // A private source keeps physically held modifiers out of the generated events.
    let source = CGEventSource(stateID: .privateState)
    var flags: CGEventFlags = []
    var events: [CGEvent] = []
    var releases: [CGEvent] = []
    func append(_ code: Int, down: Bool, to list: inout [CGEvent]) -> Bool {
      guard
        let event = CGEvent(
          keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)
      else { return false }
      // Union keeps the flags intrinsic to arrow and navigation keys.
      event.flags.formUnion(flags)
      list.append(event)
      return true
    }

    var created = true
    for modifier in parts.compactMap({ modifierKeys[$0] }) {
      // Releases run in reverse order, without the flag of the key being released.
      created = append(modifier.code, down: false, to: &releases) && created
      flags.insert(modifier.flag)
      created = append(modifier.code, down: true, to: &events) && created
    }
    created = append(key, down: true, to: &events) && created
    created = append(key, down: false, to: &events) && created
    guard created else {
      return FlutterError(code: "action", message: "Could not create keyboard event", details: nil)
    }
    for event in events + releases.reversed() {
      event.post(tap: .cghidEventTap)
    }
    return nil
  }

  // MARK: - Feedback

  private func feedback(volume: Float, vibrate: Bool) {
    if volume > 0, let beep {
      beep.volume = min(volume, 1)
      beep.currentTime = 0
      beep.play()
    }
    if vibrate {
      NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
    }
  }
}

private let modifierKeys: [String: (code: Int, flag: CGEventFlags)] = [
  "ctrl": (kVK_Control, .maskControl),
  "alt": (kVK_Option, .maskAlternate),
  "shift": (kVK_Shift, .maskShift),
  "meta": (kVK_Command, .maskCommand),
]

// Apple's F7 and F9 media keys are short taps of rewind and fast-forward.
private let mediaKeys: [String: Int] = [
  "previous": Int(NX_KEYTYPE_REWIND), "playPause": Int(NX_KEYTYPE_PLAY),
  "next": Int(NX_KEYTYPE_FAST), "mute": Int(NX_KEYTYPE_MUTE),
  "volumeDown": Int(NX_KEYTYPE_SOUND_DOWN), "volumeUp": Int(NX_KEYTYPE_SOUND_UP),
]

/// Physical (ANSI layout) key positions.
private let keyCodes: [String: Int] = [
  "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
  "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
  "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
  "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
  "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
  "z": kVK_ANSI_Z,
  "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
  "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
  "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
  "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12,
  "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
  "space": kVK_Space, "enter": kVK_Return, "escape": kVK_Escape, "tab": kVK_Tab,
  "backspace": kVK_Delete, "delete": kVK_ForwardDelete,
  "home": kVK_Home, "end": kVK_End, "pageUp": kVK_PageUp, "pageDown": kVK_PageDown,
  "minus": kVK_ANSI_Minus, "equal": kVK_ANSI_Equal, "comma": kVK_ANSI_Comma,
  "period": kVK_ANSI_Period, "slash": kVK_ANSI_Slash,
]

/// A 90 ms, 1 kHz mono tone. Playing it mixes with other audio without interrupting it.
private func beepWav() -> Data {
  let rate = 44_100
  let count = rate * 90 / 1000
  let fade = rate / 200
  var data = Data()
  func append<T: FixedWidthInteger>(_ value: T) {
    withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
  }
  data.append(contentsOf: "RIFF".utf8)
  append(UInt32(36 + count * 2))
  data.append(contentsOf: "WAVEfmt ".utf8)
  append(UInt32(16))
  append(UInt16(1))  // PCM
  append(UInt16(1))  // mono
  append(UInt32(rate))
  append(UInt32(rate * 2))
  append(UInt16(2))
  append(UInt16(16))
  data.append(contentsOf: "data".utf8)
  append(UInt32(count * 2))
  for i in 0..<count {
    let envelope = min(1, Double(min(i, count - 1 - i)) / Double(fade))
    let sample = sin(2 * Double.pi * 1000 * Double(i) / Double(rate)) * envelope
    append(Int16(sample * 0.8 * Double(Int16.max)))
  }
  return data
}

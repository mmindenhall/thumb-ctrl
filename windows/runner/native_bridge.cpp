#include "native_bridge.h"

#include <windows.h>

#include <mmsystem.h>
#include <shellapi.h>

#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <winrt/Windows.Devices.Bluetooth.Advertisement.h>
#include <winrt/Windows.Devices.Bluetooth.GenericAttributeProfile.h>
#include <winrt/Windows.Devices.Bluetooth.h>
#include <winrt/Windows.Devices.Radios.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <deque>
#include <functional>
#include <map>
#include <mutex>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace {

namespace bt = winrt::Windows::Devices::Bluetooth;
namespace adv = winrt::Windows::Devices::Bluetooth::Advertisement;
namespace gatt = winrt::Windows::Devices::Bluetooth::GenericAttributeProfile;
namespace radios = winrt::Windows::Devices::Radios;
namespace streams = winrt::Windows::Storage::Streams;

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Result = flutter::MethodResult<EncodableValue>;
using Clock = std::chrono::steady_clock;

constexpr winrt::guid kUartService{
    0x6E400001, 0xB5A3, 0xF393, {0xE0, 0xA9, 0xE5, 0x0E, 0x24, 0xDC, 0xCA, 0x9E}};
constexpr winrt::guid kUartTx{
    0x6E400003, 0xB5A3, 0xF393, {0xE0, 0xA9, 0xE5, 0x0E, 0x24, 0xDC, 0xCA, 0x9E}};
constexpr uint32_t kBatteryService = 0x180F;
constexpr uint32_t kBatteryLevel = 0x2A19;

constexpr UINT kDrainMessage = WM_APP + 1;
constexpr UINT_PTR kTimerId = 1;
constexpr UINT kTimerMillis = 2000;
// Minimum pause before an advertisement triggers another connection attempt.
constexpr auto kAdvertisementBackoff = std::chrono::seconds(2);
// Direct attempts cover controllers that Windows holds without advertising.
constexpr auto kDirectRetry = std::chrono::seconds(30);

// Runs closures posted from any thread on the thread that created it.
class Dispatcher {
 public:
  explicit Dispatcher(std::function<void()> on_timer)
      : on_timer_(std::move(on_timer)) {
    static const wchar_t kClassName[] = L"THUMBCTRL_DISPATCHER";
    WNDCLASSW window_class{};
    window_class.lpfnWndProc = WndProc;
    window_class.hInstance = GetModuleHandleW(nullptr);
    window_class.lpszClassName = kClassName;
    RegisterClassW(&window_class);
    window_ = CreateWindowExW(0, kClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE,
                              nullptr, window_class.hInstance, nullptr);
    SetWindowLongPtrW(window_, GWLP_USERDATA,
                      reinterpret_cast<LONG_PTR>(this));
    SetTimer(window_, kTimerId, kTimerMillis, nullptr);
  }

  void Post(std::function<void()> task) {
    std::lock_guard<std::mutex> lock(mutex_);
    if (!window_) return;
    tasks_.push_back(std::move(task));
    PostMessageW(window_, kDrainMessage, 0, 0);
  }

  // Discards pending closures. Call on the owning thread.
  void Close() {
    HWND window;
    {
      std::lock_guard<std::mutex> lock(mutex_);
      window = std::exchange(window_, nullptr);
      tasks_.clear();
    }
    if (window) DestroyWindow(window);
  }

 private:
  static LRESULT CALLBACK WndProc(HWND window, UINT message, WPARAM wparam,
                                  LPARAM lparam) noexcept {
    auto* self = reinterpret_cast<Dispatcher*>(
        GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self && message == kDrainMessage) {
      self->Drain();
      return 0;
    }
    if (self && message == WM_TIMER) {
      self->on_timer_();
      return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
  }

  void Drain() {
    for (;;) {
      std::function<void()> task;
      {
        std::lock_guard<std::mutex> lock(mutex_);
        if (tasks_.empty()) return;
        task = std::move(tasks_.front());
        tasks_.pop_front();
      }
      task();
    }
  }

  std::function<void()> on_timer_;
  std::mutex mutex_;
  std::deque<std::function<void()>> tasks_;
  HWND window_ = nullptr;
};

// The WinRT objects of one connection attempt and the connection it produces.
struct Link {
  explicit Link(std::string device_id) : id(std::move(device_id)) {}
  ~Link() { Close(); }
  Link(const Link&) = delete;
  Link& operator=(const Link&) = delete;

  void Close() noexcept {
    // Each step may fail independently once the device is gone.
    auto attempt = [](auto&& step) {
      try {
        step();
      } catch (const winrt::hresult_error&) {
      }
    };
    attempt([&] {
      if (tx && tx_token) tx.ValueChanged(std::exchange(tx_token, {}));
    });
    attempt([&] {
      if (battery && battery_token) {
        battery.ValueChanged(std::exchange(battery_token, {}));
      }
    });
    attempt([&] {
      if (device && status_token) {
        device.ConnectionStatusChanged(std::exchange(status_token, {}));
      }
    });
    tx = nullptr;
    battery = nullptr;
    attempt([&] {
      if (uart_service) std::exchange(uart_service, nullptr).Close();
    });
    attempt([&] {
      if (battery_service) std::exchange(battery_service, nullptr).Close();
    });
    attempt([&] {
      if (session) std::exchange(session, nullptr).Close();
    });
    attempt([&] {
      if (device) std::exchange(device, nullptr).Close();
    });
  }

  const std::string id;
  bool subscribed = false;
  bt::BluetoothLEDevice device{nullptr};
  gatt::GattSession session{nullptr};
  gatt::GattDeviceService uart_service{nullptr};
  gatt::GattDeviceService battery_service{nullptr};
  gatt::GattCharacteristic tx{nullptr};
  gatt::GattCharacteristic battery{nullptr};
  winrt::event_token status_token{};
  winrt::event_token tx_token{};
  winrt::event_token battery_token{};
};

// A remembered controller. |link| is set while connecting or connected.
struct Peripheral {
  std::string id;
  uint64_t address = 0;
  bt::BluetoothAddressType address_type = bt::BluetoothAddressType::Public;
  std::shared_ptr<Link> link;
  Clock::time_point last_attempt{};
};

// Device ids are "<p|r>:<12 hex digits>": the address type and address.
std::string FormatId(uint64_t address, bt::BluetoothAddressType type) {
  char buffer[20];
  snprintf(buffer, sizeof(buffer), "%c:%012llX",
           type == bt::BluetoothAddressType::Random ? 'r' : 'p',
           static_cast<unsigned long long>(address));
  return buffer;
}

bool ParseId(const std::string& id, Peripheral& out) {
  if (id.size() != 14 || (id[0] != 'p' && id[0] != 'r') || id[1] != ':' ||
      id.find_first_not_of("0123456789ABCDEF", 2) != std::string::npos) {
    return false;
  }
  out.id = id;
  out.address = std::stoull(id.substr(2), nullptr, 16);
  out.address_type = id[0] == 'r' ? bt::BluetoothAddressType::Random
                                  : bt::BluetoothAddressType::Public;
  return true;
}

std::vector<uint8_t> ToBytes(const streams::IBuffer& buffer) {
  std::vector<uint8_t> bytes(buffer.Length());
  if (!bytes.empty()) {
    streams::DataReader::FromBuffer(buffer).ReadBytes(bytes);
  }
  return bytes;
}

struct Key {
  WORD code;
  bool extended;
};

std::optional<Key> FindKey(const std::string& name) {
  if (name.size() == 1) {
    const char c = name[0];
    if (c >= 'a' && c <= 'z') return Key{static_cast<WORD>(c - 'a' + 'A'), false};
    if (c >= '0' && c <= '9') return Key{static_cast<WORD>(c), false};
    return std::nullopt;
  }
  static const std::map<std::string, Key> kKeys = {
      {"previous", {VK_MEDIA_PREV_TRACK, true}},
      {"playPause", {VK_MEDIA_PLAY_PAUSE, true}},
      {"next", {VK_MEDIA_NEXT_TRACK, true}},
      {"mute", {VK_VOLUME_MUTE, true}},
      {"volumeDown", {VK_VOLUME_DOWN, true}},
      {"volumeUp", {VK_VOLUME_UP, true}},
      {"f1", {VK_F1, false}},           {"f2", {VK_F2, false}},
      {"f3", {VK_F3, false}},           {"f4", {VK_F4, false}},
      {"f5", {VK_F5, false}},           {"f6", {VK_F6, false}},
      {"f7", {VK_F7, false}},           {"f8", {VK_F8, false}},
      {"f9", {VK_F9, false}},           {"f10", {VK_F10, false}},
      {"f11", {VK_F11, false}},         {"f12", {VK_F12, false}},
      {"left", {VK_LEFT, true}},        {"right", {VK_RIGHT, true}},
      {"up", {VK_UP, true}},            {"down", {VK_DOWN, true}},
      {"space", {VK_SPACE, false}},     {"enter", {VK_RETURN, false}},
      {"escape", {VK_ESCAPE, false}},   {"tab", {VK_TAB, false}},
      {"backspace", {VK_BACK, false}},  {"delete", {VK_DELETE, true}},
      {"home", {VK_HOME, true}},        {"end", {VK_END, true}},
      {"pageUp", {VK_PRIOR, true}},     {"pageDown", {VK_NEXT, true}},
      {"minus", {VK_OEM_MINUS, false}}, {"equal", {VK_OEM_PLUS, false}},
      {"comma", {VK_OEM_COMMA, false}}, {"period", {VK_OEM_PERIOD, false}},
      {"slash", {VK_OEM_2, false}},
  };
  const auto found = kKeys.find(name);
  if (found == kKeys.end()) return std::nullopt;
  return found->second;
}

INPUT KeyInput(Key key, bool up) {
  INPUT input{};
  input.type = INPUT_KEYBOARD;
  input.ki.wVk = key.code;
  input.ki.wScan =
      static_cast<WORD>(MapVirtualKeyW(key.code, MAPVK_VK_TO_VSC));
  input.ki.dwFlags = (key.extended ? KEYEVENTF_EXTENDEDKEY : 0) |
                     (up ? KEYEVENTF_KEYUP : 0);
  return input;
}

// Sends one press and release of "[modifier+...]key".
void SendAction(const std::string& action, Result& result) {
  std::vector<Key> keys;
  size_t start = 0;
  for (size_t plus = action.find('+'); plus != std::string::npos;
       plus = action.find('+', start)) {
    const std::string modifier = action.substr(start, plus - start);
    if (modifier == "ctrl") {
      keys.push_back({VK_CONTROL, false});
    } else if (modifier == "alt") {
      keys.push_back({VK_MENU, false});
    } else if (modifier == "shift") {
      keys.push_back({VK_SHIFT, false});
    } else if (modifier == "meta") {
      keys.push_back({VK_LWIN, true});
    } else {
      result.Error("invalid_action", "Unknown modifier in " + action);
      return;
    }
    start = plus + 1;
  }
  const auto key = FindKey(action.substr(start));
  if (!key) {
    result.Error("invalid_action", "Unknown key in " + action);
    return;
  }
  keys.push_back(*key);

  std::vector<INPUT> inputs;
  inputs.reserve(keys.size() * 2);
  for (const Key& k : keys) inputs.push_back(KeyInput(k, false));
  for (auto k = keys.rbegin(); k != keys.rend(); ++k) {
    inputs.push_back(KeyInput(*k, true));
  }
  const UINT count = static_cast<UINT>(inputs.size());
  const UINT sent = SendInput(count, inputs.data(), sizeof(INPUT));
  if (sent != count) {
    const DWORD error = GetLastError();
    // Only unwind keys whose down event succeeded without a matching up.
    const UINT remaining = (std::min)(sent, count - sent);
    if (remaining != 0) {
      SendInput(remaining, inputs.data() + count - remaining, sizeof(INPUT));
    }
    result.Error("send_failed", "Windows rejected the key press (error " +
                                    std::to_string(error) + ")");
    return;
  }
  result.Success();
}

// A 70 ms, 880 Hz mono PCM WAV at |volume| (0..1).
std::vector<uint8_t> MakeTone(double volume) {
  constexpr uint32_t kRate = 44100;
  constexpr uint32_t kSamples = kRate * 70 / 1000;
  constexpr uint32_t kFade = kRate * 5 / 1000;
  constexpr uint32_t kDataBytes =
      static_cast<uint32_t>(kSamples * sizeof(int16_t));
  std::vector<uint8_t> wav(44 + kDataBytes);
  auto put = [&](size_t offset, const void* data, size_t size) {
    std::memcpy(wav.data() + offset, data, size);
  };
  auto put32 = [&](size_t offset, uint32_t v) { put(offset, &v, sizeof(v)); };
  auto put16 = [&](size_t offset, uint16_t v) { put(offset, &v, sizeof(v)); };
  put(0, "RIFF", 4);
  put32(4, 36 + kDataBytes);
  put(8, "WAVEfmt ", 8);
  put32(16, 16);
  put16(20, 1);  // PCM
  put16(22, 1);  // mono
  put32(24, kRate);
  put32(28, static_cast<uint32_t>(kRate * sizeof(int16_t)));
  put16(32, sizeof(int16_t));
  put16(34, 16);
  put(36, "data", 4);
  put32(40, kDataBytes);
  for (uint32_t i = 0; i < kSamples; ++i) {
    const double envelope = std::min(
        1.0, static_cast<double>(std::min(i, kSamples - 1 - i)) / kFade);
    const auto sample = static_cast<int16_t>(
        std::sin(i * 880.0 * 6.283185307179586 / kRate) * envelope * volume *
        32767.0);
    put(44 + i * sizeof(int16_t), &sample, sizeof(sample));
  }
  return wav;
}

const std::string* StringArgument(const EncodableMap& arguments,
                                  const char* name) {
  const auto found = arguments.find(EncodableValue(name));
  return found == arguments.end() ? nullptr
                                  : std::get_if<std::string>(&found->second);
}

// All members are confined to the platform thread. WinRT event handlers run on
// pool threads and only post to |dispatcher_|; coroutines resume on the
// platform thread and check |closed_| before touching state.
class Bridge : public NativeBridge,
               public std::enable_shared_from_this<Bridge> {
 public:
  void Start(flutter::BinaryMessenger* messenger) {
    dispatcher_ = std::make_shared<Dispatcher>([this] { OnTimer(); });
    channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
        messenger, "thumbctrl/native",
        &flutter::StandardMethodCodec::GetInstance());
    channel_->SetMethodCallHandler(
        [this](const auto& call, auto result) {
          Handle(call, std::move(result));
        });
  }

  ~Bridge() override { Close(); }

  void Close() override {
    if (std::exchange(closed_, true)) return;
    dispatcher_->Close();
    channel_->SetMethodCallHandler(nullptr);
    channel_.reset();
    scanning_ = false;
    peripherals_.clear();
    if (watcher_) {
      try {
        watcher_.Received(received_token_);
        watcher_.Stopped(stopped_token_);
        watcher_.Stop();
      } catch (const winrt::hresult_error&) {
      }
      watcher_ = nullptr;
    }
    PlaySoundW(nullptr, nullptr, 0);
  }

 private:
  void Handle(const flutter::MethodCall<EncodableValue>& call,
              std::unique_ptr<Result> result) {
    static const EncodableMap kEmpty;
    const auto* map = std::get_if<EncodableMap>(call.arguments());
    const EncodableMap& arguments = map ? *map : kEmpty;
    const std::string& method = call.method_name();
    try {
      if (method == "status") {
        ReplyStatus(std::move(result));
      } else if (method == "permissions") {
        RequestBluetooth(std::move(result));
      } else if (method == "accessibility") {
        result->Success();  // SendInput needs no permission.
      } else if (method == "scan") {
        scanning_ = true;
        report_scan_error_ = true;
        seen_.clear();
        UpdateWatcher();
        result->Success();
      } else if (method == "stopScan") {
        scanning_ = false;
        UpdateWatcher();
        result->Success();
      } else if (method == "connect" || method == "disconnect") {
        const std::string* id = StringArgument(arguments, "id");
        Peripheral parsed;
        if (!id || !ParseId(*id, parsed)) {
          result->Error("invalid_id", "Unrecognized controller id");
          return;
        }
        if (method == "connect") {
          Remember(std::move(parsed));
        } else {
          Forget(*id);
        }
        result->Success();
      } else if (method == "send") {
        const std::string* action = StringArgument(arguments, "action");
        if (!action) {
          result->Error("invalid_action", "Missing action");
          return;
        }
        SendAction(*action, *result);
      } else if (method == "feedback") {
        Feedback(arguments, *result);
      } else {
        result->NotImplemented();
      }
    } catch (const winrt::hresult_error& error) {
      // Thrown before replying, unless |result| was handed to a coroutine.
      if (result) {
        result->Error("bluetooth", winrt::to_string(error.message()));
      }
    }
  }

  winrt::fire_and_forget ReplyStatus(std::unique_ptr<Result> result) {
    const auto self = shared_from_this();
    winrt::apartment_context ui;
    std::string bluetooth;
    try {
      const auto adapter = co_await bt::BluetoothAdapter::GetDefaultAsync();
      if (!adapter || !adapter.IsLowEnergySupported()) {
        bluetooth = "No Bluetooth LE adapter";
      } else {
        const auto radio = co_await adapter.GetRadioAsync();
        bluetooth = radio && radio.State() != radios::RadioState::On
                        ? "Bluetooth is off"
                        : "Bluetooth ready";
      }
    } catch (const winrt::hresult_error& error) {
      bluetooth = "Bluetooth unavailable: " + winrt::to_string(error.message());
    }
    co_await ui;
    if (closed_) co_return;
    result->Success(EncodableValue(EncodableMap{
        {EncodableValue("bluetooth"), EncodableValue(bluetooth)},
        {EncodableValue("authorized"), EncodableValue(true)},
        {EncodableValue("actions"), EncodableValue(EncodableList{})},
    }));
  }

  // Desktop apps need no Bluetooth grant; lead the user to the radio switch.
  winrt::fire_and_forget RequestBluetooth(std::unique_ptr<Result> result) {
    const auto self = shared_from_this();
    winrt::apartment_context ui;
    std::string failure;
    bool off = false;
    try {
      const auto adapter = co_await bt::BluetoothAdapter::GetDefaultAsync();
      if (!adapter || !adapter.IsLowEnergySupported()) {
        failure = "No Bluetooth LE adapter";
      } else {
        const auto radio = co_await adapter.GetRadioAsync();
        off = radio && radio.State() != radios::RadioState::On;
      }
    } catch (const winrt::hresult_error& error) {
      failure = winrt::to_string(error.message());
    }
    co_await ui;
    if (closed_) co_return;
    if (!failure.empty()) {
      result->Error("bluetooth", failure);
      co_return;
    }
    if (off) {
      ShellExecuteW(nullptr, L"open", L"ms-settings:bluetooth", nullptr,
                    nullptr, SW_SHOWNORMAL);
    }
    result->Success();
  }

  void Feedback(const EncodableMap& arguments, Result& result) {
    double volume = 0;
    const auto found = arguments.find(EncodableValue("volume"));
    if (found != arguments.end()) {
      if (const auto* value = std::get_if<double>(&found->second)) {
        volume = std::clamp(*value, 0.0, 1.0);
      } else if (const auto* integer = std::get_if<int32_t>(&found->second)) {
        volume = std::clamp(*integer, 0, 1);
      }
    }
    // Vibration is not available on Windows.
    if (volume > 0) {
      // PlaySound reads the buffer asynchronously: stop before replacing it.
      if (volume != tone_volume_) {
        PlaySoundW(nullptr, nullptr, 0);
        tone_ = MakeTone(volume);
        tone_volume_ = volume;
      }
      if (!PlaySoundW(reinterpret_cast<LPCWSTR>(tone_.data()), nullptr,
                      SND_MEMORY | SND_ASYNC | SND_NODEFAULT)) {
        result.Error("audio", "Could not play the feedback tone");
        return;
      }
    }
    result.Success();
  }

  void Emit(const char* method, EncodableMap arguments) {
    channel_->InvokeMethod(
        method, std::make_unique<EncodableValue>(std::move(arguments)));
  }

  void EmitError(const std::string& message) {
    Emit("error", {{EncodableValue("message"), EncodableValue(message)}});
  }

  void EmitState(const std::string& id, const char* state,
                 const std::string& detail = std::string()) {
    EncodableMap arguments{
        {EncodableValue("id"), EncodableValue(id)},
        {EncodableValue("state"), EncodableValue(state)},
    };
    if (!detail.empty()) {
      arguments[EncodableValue("detail")] = EncodableValue(detail);
    }
    Emit("state", std::move(arguments));
  }

  // The watcher serves both user scans and reconnection.
  bool NeedsWatcher() const {
    return scanning_ ||
           std::any_of(peripherals_.begin(), peripherals_.end(),
                       [](const auto& entry) { return !entry.second->link; });
  }

  void UpdateWatcher() {
    using Status = adv::BluetoothLEAdvertisementWatcherStatus;
    if (!NeedsWatcher()) {
      if (watcher_ && watcher_.Status() == Status::Started) watcher_.Stop();
      return;
    }
    if (!watcher_) CreateWatcher();
    const auto status = watcher_.Status();
    // While Stopping, the next timer tick restarts it.
    if (status != Status::Started && status != Status::Stopping) {
      watcher_.Start();
    }
  }

  void CreateWatcher() {
    adv::BluetoothLEAdvertisementWatcher watcher;
    watcher.ScanningMode(adv::BluetoothLEScanningMode::Active);
    received_token_ = watcher.Received(
        [this, dispatcher = dispatcher_](
            const adv::BluetoothLEAdvertisementWatcher&,
            const adv::BluetoothLEAdvertisementReceivedEventArgs& args) {
          const uint64_t address = args.BluetoothAddress();
          const auto type = args.BluetoothAddressType();
          std::string name =
              winrt::to_string(args.Advertisement().LocalName());
          bool uart = false;
          for (const winrt::guid& uuid : args.Advertisement().ServiceUuids()) {
            uart = uart || uuid == kUartService;
          }
          dispatcher->Post([this, address, type, uart,
                            name = std::move(name)] {
            OnAdvertisement(address, type, name, uart);
          });
        });
    stopped_token_ = watcher.Stopped(
        [this, dispatcher = dispatcher_](
            const adv::BluetoothLEAdvertisementWatcher&,
            const adv::BluetoothLEAdvertisementWatcherStoppedEventArgs& args) {
          const auto error = args.Error();
          if (error == bt::BluetoothError::Success) return;
          dispatcher->Post([this, error] {
            // Retries are silent; report once per user-initiated scan.
            if (!scanning_ || !std::exchange(report_scan_error_, false)) return;
            EmitError(error == bt::BluetoothError::RadioNotAvailable
                          ? "Scan stopped: Bluetooth is off or unavailable"
                          : "Scan stopped (Bluetooth error " +
                                std::to_string(static_cast<int>(error)) + ")");
          });
        });
    watcher_ = std::move(watcher);
  }

  void OnAdvertisement(uint64_t address, bt::BluetoothAddressType type,
                       const std::string& name, bool uart) {
    const std::string id = FormatId(address, type);
    const auto known = peripherals_.find(id);
    if (known != peripherals_.end() && !known->second->link &&
        Clock::now() - known->second->last_attempt >= kAdvertisementBackoff) {
      Connect(known->second);
    }
    if (!scanning_) return;
    // The name and service UUID can arrive in separate packets.
    Seen& seen = seen_[id];
    seen.matches = seen.matches || uart || name.rfind("CYCPLUS", 0) == 0;
    const bool renamed = !name.empty() && name != seen.name;
    if (renamed) seen.name = name;
    if (!seen.matches || (seen.reported && !renamed)) return;
    seen.reported = true;
    Emit("found",
         {{EncodableValue("id"), EncodableValue(id)},
          {EncodableValue("name"),
           EncodableValue(seen.name.empty() ? "BLE controller" : seen.name)}});
  }

  void Remember(Peripheral peripheral) {
    auto& slot = peripherals_[peripheral.id];
    if (!slot) slot = std::make_shared<Peripheral>(std::move(peripheral));
    if (!slot->link) {
      Connect(slot);
    } else {
      EmitState(slot->id,
                slot->link->subscribed ? "connected" : "connecting");
    }
  }

  void Forget(const std::string& id) {
    if (peripherals_.erase(id) == 0) return;
    UpdateWatcher();
    EmitState(id, "disconnected");
  }

  bool IsCurrent(const std::shared_ptr<Link>& link) const {
    if (closed_) return false;
    const auto found = peripherals_.find(link->id);
    return found != peripherals_.end() && found->second->link == link;
  }

  // Ends the current attempt or connection, keeping the controller remembered.
  void Drop(const std::shared_ptr<Link>& link, const std::string& detail) {
    if (!IsCurrent(link)) return;
    const auto peripheral = peripherals_[link->id];
    peripheral->last_attempt = Clock::now();
    peripheral->link->Close();
    peripheral->link.reset();
    EmitState(peripheral->id, "disconnected", detail);
    try {
      UpdateWatcher();
    } catch (const winrt::hresult_error&) {
      // The timer retries.
    }
  }

  void OnTimer() {
    const auto now = Clock::now();
    for (const auto& [id, peripheral] : peripherals_) {
      if (!peripheral->link && now - peripheral->last_attempt >= kDirectRetry) {
        Connect(peripheral);
      }
    }
    try {
      UpdateWatcher();
    } catch (const winrt::hresult_error&) {
      // Radio unavailable; retried on the next tick.
    }
  }

  void Connect(const std::shared_ptr<Peripheral>& peripheral) {
    peripheral->last_attempt = Clock::now();
    peripheral->link = std::make_shared<Link>(peripheral->id);
    EmitState(peripheral->id, "connecting");
    Subscribe(peripheral->link, peripheral->address, peripheral->address_type);
  }

  // Every await is followed by IsCurrent: the controller may have been
  // forgotten or dropped meanwhile. A stale |link| closes itself on release.
  winrt::fire_and_forget Subscribe(std::shared_ptr<Link> link,
                                   uint64_t address,
                                   bt::BluetoothAddressType address_type) {
    const auto self = shared_from_this();
    winrt::apartment_context ui;
    std::string failure;
    try {
      auto device = co_await bt::BluetoothLEDevice::FromBluetoothAddressAsync(
          address, address_type);
      co_await ui;
      if (!IsCurrent(link)) {
        if (device) device.Close();
        co_return;
      }
      if (!device) {
        Drop(link, "Controller not found");
        co_return;
      }
      link->device = device;
      link->status_token = device.ConnectionStatusChanged(
          [this, dispatcher = dispatcher_,
           weak = std::weak_ptr<Link>(link)](const bt::BluetoothLEDevice& sender,
                                             const auto&) {
            if (sender.ConnectionStatus() !=
                bt::BluetoothConnectionStatus::Disconnected) {
              return;
            }
            dispatcher->Post([this, weak] {
              if (const auto current = weak.lock()) {
                Drop(current, "Connection lost");
              }
            });
          });

      auto session = co_await gatt::GattSession::FromDeviceIdAsync(
          device.BluetoothDeviceId());
      co_await ui;
      link->session = session;
      if (!IsCurrent(link)) {
        link->Close();
        co_return;
      }
      if (session && session.CanMaintainConnection()) session.MaintainConnection(true);

      const auto services = co_await device.GetGattServicesForUuidAsync(
          kUartService, bt::BluetoothCacheMode::Uncached);
      co_await ui;
      if (!IsCurrent(link)) co_return;
      if (services.Status() != gatt::GattCommunicationStatus::Success ||
          services.Services().Size() == 0) {
        Drop(link, "Controller service unreachable");
        co_return;
      }
      link->uart_service = services.Services().GetAt(0);

      const auto characteristics =
          co_await link->uart_service.GetCharacteristicsForUuidAsync(
              kUartTx, bt::BluetoothCacheMode::Uncached);
      co_await ui;
      if (!IsCurrent(link)) co_return;
      if (characteristics.Status() != gatt::GattCommunicationStatus::Success ||
          characteristics.Characteristics().Size() == 0) {
        Drop(link, "Button characteristic unavailable");
        co_return;
      }
      link->tx = characteristics.Characteristics().GetAt(0);
      link->tx_token = link->tx.ValueChanged(
          [this, dispatcher = dispatcher_, weak = std::weak_ptr<Link>(link)](
              const gatt::GattCharacteristic&,
              const gatt::GattValueChangedEventArgs& args) {
            dispatcher->Post([this, weak,
                              data = ToBytes(args.CharacteristicValue())] {
              const auto current = weak.lock();
              if (!current || !IsCurrent(current)) return;
              Emit("packet", {{EncodableValue("id"),
                               EncodableValue(current->id)},
                              {EncodableValue("data"), EncodableValue(data)}});
            });
          });

      const auto written =
          co_await link->tx
              .WriteClientCharacteristicConfigurationDescriptorAsync(
                  gatt::GattClientCharacteristicConfigurationDescriptorValue::
                      Notify);
      co_await ui;
      if (!IsCurrent(link)) co_return;
      if (written != gatt::GattCommunicationStatus::Success) {
        Drop(link, "Could not subscribe to button notifications");
        co_return;
      }
      link->subscribed = true;
      EmitState(link->id, "connected");
      UpdateWatcher();
    } catch (const winrt::hresult_error& error) {
      failure = winrt::to_string(error.message());
      if (failure.empty()) failure = "Bluetooth error";
    }
    co_await ui;
    if (!failure.empty()) {
      Drop(link, failure);
    } else if (IsCurrent(link)) {
      ReadBattery(link);
    }
  }

  void EmitBattery(const std::string& id, const std::vector<uint8_t>& data) {
    if (data.empty()) return;
    Emit("battery",
         {{EncodableValue("id"), EncodableValue(id)},
          {EncodableValue("level"),
           EncodableValue(static_cast<int32_t>(data[0]))}});
  }

  // Battery is optional: failures leave the button connection intact.
  winrt::fire_and_forget ReadBattery(std::shared_ptr<Link> link) {
    const auto self = shared_from_this();
    winrt::apartment_context ui;
    try {
      const auto services = co_await link->device.GetGattServicesForUuidAsync(
          bt::BluetoothUuidHelper::FromShortId(kBatteryService));
      co_await ui;
      if (!IsCurrent(link) ||
          services.Status() != gatt::GattCommunicationStatus::Success ||
          services.Services().Size() == 0) {
        co_return;
      }
      link->battery_service = services.Services().GetAt(0);

      const auto characteristics =
          co_await link->battery_service.GetCharacteristicsForUuidAsync(
              bt::BluetoothUuidHelper::FromShortId(kBatteryLevel));
      co_await ui;
      if (!IsCurrent(link) ||
          characteristics.Status() != gatt::GattCommunicationStatus::Success ||
          characteristics.Characteristics().Size() == 0) {
        co_return;
      }
      link->battery = characteristics.Characteristics().GetAt(0);

      const auto read = co_await link->battery.ReadValueAsync(
          bt::BluetoothCacheMode::Uncached);
      co_await ui;
      if (!IsCurrent(link)) co_return;
      if (read.Status() == gatt::GattCommunicationStatus::Success) {
        EmitBattery(link->id, ToBytes(read.Value()));
      }

      if ((link->battery.CharacteristicProperties() &
           gatt::GattCharacteristicProperties::Notify) ==
          gatt::GattCharacteristicProperties::None) {
        co_return;
      }
      link->battery_token = link->battery.ValueChanged(
          [this, dispatcher = dispatcher_, weak = std::weak_ptr<Link>(link)](
              const gatt::GattCharacteristic&,
              const gatt::GattValueChangedEventArgs& args) {
            dispatcher->Post([this, weak,
                              data = ToBytes(args.CharacteristicValue())] {
              const auto current = weak.lock();
              if (current && IsCurrent(current)) {
                EmitBattery(current->id, data);
              }
            });
          });
      co_await link->battery
          .WriteClientCharacteristicConfigurationDescriptorAsync(
              gatt::GattClientCharacteristicConfigurationDescriptorValue::
                  Notify);
    } catch (const winrt::hresult_error&) {
    }
    // Release |link| and |self| on the platform thread.
    co_await ui;
  }

  struct Seen {
    std::string name;
    bool matches = false;
    bool reported = false;
  };

  bool closed_ = false;
  std::shared_ptr<Dispatcher> dispatcher_;
  std::unique_ptr<flutter::MethodChannel<EncodableValue>> channel_;
  std::map<std::string, std::shared_ptr<Peripheral>> peripherals_;
  std::map<std::string, Seen> seen_;
  bool scanning_ = false;
  bool report_scan_error_ = false;
  adv::BluetoothLEAdvertisementWatcher watcher_{nullptr};
  winrt::event_token received_token_{};
  winrt::event_token stopped_token_{};
  std::vector<uint8_t> tone_;
  double tone_volume_ = -1;
};

}  // namespace

std::shared_ptr<NativeBridge> NativeBridge::Create(
    flutter::BinaryMessenger* messenger) {
  auto bridge = std::make_shared<Bridge>();
  bridge->Start(messenger);
  return bridge;
}

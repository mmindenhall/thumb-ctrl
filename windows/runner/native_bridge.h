#ifndef RUNNER_NATIVE_BRIDGE_H_
#define RUNNER_NATIVE_BRIDGE_H_

#include <flutter/binary_messenger.h>

#include <memory>

// Implements the 'thumbctrl/native' method channel: BLE controllers, keyboard
// output and audible feedback. Create, use and Close() on the platform thread.
class NativeBridge {
 public:
  static std::shared_ptr<NativeBridge> Create(
      flutter::BinaryMessenger* messenger);

  virtual ~NativeBridge() = default;

  // Drops all connections and detaches from the engine. Must be called before
  // the engine is destroyed.
  virtual void Close() = 0;
};

#endif  // RUNNER_NATIVE_BRIDGE_H_

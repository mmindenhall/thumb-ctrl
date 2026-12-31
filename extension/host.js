import { actionLabel, activeProfile } from "./model.js";
const service = "6e400001-b5a3-f393-e0a9-e50e24dcca9e",
  tx = "6e400003-b5a3-f393-e0a9-e50e24dcca9e";
const bt = navigator.bluetooth;
const lookup = typeof bt?.getDevices === "function";
const remotes = new Map(),
  log = [];
let settings, preview, audio;
function record(text) {
  log.unshift(new Date().toLocaleTimeString() + "  " + text);
  log.length = Math.min(60, log.length);
}
function background(op, data) {
  return chrome.runtime
    .sendMessage({ target: "background", op, ...data })
    .then((response) => {
      if (response.error) throw Error(response.error);
      return response.value;
    });
}
function badge() {
  const count = [...remotes.values()].filter(
    (r) => r.status === "Connected",
  ).length;
  background("badge", {
    text: preview ? "Test" : count ? String(count) : "",
  }).catch((e) => record(e.message));
}
function feedback(g) {
  if (!g.beep || !g.volume) return;
  audio ??= new AudioContext();
  if (audio.state === "suspended")
    audio.resume().catch((e) => record(e.message));
  const tone = audio.createOscillator(),
    gain = audio.createGain(),
    now = audio.currentTime;
  gain.gain.setValueAtTime(g.volume * 0.12, now);
  gain.gain.exponentialRampToValueAtTime(0.0001, now + 0.085);
  tone.frequency.value = 880;
  tone.connect(gain).connect(audio.destination);
  tone.start();
  tone.stop(now + 0.09);
}
class Remote {
  // Reconfiguring gestures invalidates queued worker messages, not the BLE subscription.
  connection = 0;
  generation = 0;
  status = "Disconnected";
  attempts = 0;
  constructor(id) {
    this.id = id;
    this.reset();
  }
  reset() {
    this.packets = this.invalid = this.gaps = this.sent = this.tested = 0;
    this.last = "";
  }
  get index() {
    return settings.devices.findIndex((d) => d.id === this.id);
  }
  get slot() {
    return settings.devices[this.index];
  }
  get label() {
    return this.slot.label;
  }
  get gestures() {
    return preview?.gestures ?? settings.gestures;
  }
  summary() {
    const {
      status,
      battery,
      packets,
      invalid,
      gaps,
      sent,
      tested,
      last,
      flash,
      flashUntil,
    } = this;
    return {
      status,
      battery,
      packets,
      invalid,
      gaps,
      sent,
      tested,
      last,
      flash: Date.now() < flashUntil ? flash : null,
    };
  }
  configure() {
    if (!this.worker) return;
    const config = (preview?.controllers ??
      activeProfile(settings).controllers)[this.index];
    this.worker.postMessage(
      JSON.stringify({
        generation: ++this.generation,
        config,
        gestures: this.gestures,
      }),
    );
  }
  receive = ({ target: { value: v } }) =>
    this.worker.postMessage(
      new Uint8Array(v.buffer, v.byteOffset, v.byteLength),
    );
  lost = () => this.retry("Bluetooth disconnected");
  event = ({ data: r }) => {
    if (r.generation !== this.generation) return;
    if ("battery" in r) {
      if (r.battery === null) {
        this.invalid++;
        return;
      }
      if (r.battery <= 100) this.battery = r.battery;
      if (this.counters)
        r.counters.forEach((n, i) => {
          this.gaps += Math.max(0, ((n - this.counters[i] + 256) % 256) - 1);
        });
      this.counters = r.counters;
      this.packets++;
      return;
    }
    if (r.feedback) {
      feedback(this.gestures);
      return;
    }
    const prefix = `${this.label} ${r.button}`;
    if (r.event) {
      if (this.gestures.highlight && r.event === "down") {
        this.flash = r.button;
        this.flashUntil = Date.now() + 350;
      }
      record(`${prefix} · ${r.event}`);
      return;
    }
    this.last = `${r.button} · ${actionLabel(r.action)}`;
    if (preview) {
      this.tested++;
      record(`Test ${prefix} → ${actionLabel(r.action)} #${this.tested}`);
      return;
    }
    this.sent++;
    background("play", { command: r.action }).then(
      (result) => record(`${prefix} → ${result}`),
      (e) => record(`${prefix}: ${e.message}`),
    );
  };
  close() {
    this.generation++;
    this.connection++;
    clearTimeout(this.timer);
    this.ch?.removeEventListener("characteristicvaluechanged", this.receive);
    this.device?.removeEventListener("gattserverdisconnected", this.lost);
    if (this.device?.gatt.connected) this.device.gatt.disconnect();
    this.worker?.terminate();
    this.worker = this.ch = this.device = this.counters = this.battery = null;
    this.status = "Disconnected";
    badge();
  }
  retry(message) {
    this.close();
    const delay = Math.min(30, 2 ** Math.min(5, ++this.attempts));
    this.status = `${message} · retry in ${delay}s`;
    record(`${this.label}: ${this.status}`);
    this.timer = setTimeout(() => this.connect(), delay * 1000);
  }
  async connect() {
    this.close();
    if (!this.slot.enabled || !lookup) return;
    const connection = this.connection;
    this.status = "Connecting…";
    try {
      const devices = await bt.getDevices();
      if (connection !== this.connection) return;
      const device = devices.find((d) => d.id === this.id);
      if (!device) {
        this.status = "Permission missing · pair again";
        return;
      }
      this.device = device;
      const server = await device.gatt.connect();
      if (connection !== this.connection) {
        if (this.device !== device) server.disconnect();
        return;
      }
      device.addEventListener("gattserverdisconnected", this.lost);
      const uart = await server.getPrimaryService(service);
      const ch = await uart.getCharacteristic(tx);
      if (connection !== this.connection) return;
      this.ch = ch;
      this.worker = new Worker("engine.js");
      this.worker.onerror = (e) => {
        this.close();
        this.status = `Gesture engine: ${e.message}`;
        record(this.status);
      };
      this.worker.onmessage = this.event;
      this.configure();
      ch.addEventListener("characteristicvaluechanged", this.receive);
      await ch.startNotifications();
      if (connection !== this.connection) return;
      if (!server.connected) throw Error("Lost connection during setup");
      this.status = "Connected";
      this.attempts = 0;
      record(`${this.label} connected`);
      badge();
    } catch (e) {
      if (connection === this.connection) this.retry(e.message);
    }
  }
}
function apply(next) {
  if (settings?.revision === next.revision) return;
  settings = next;
  for (const [id, r] of remotes)
    if (!r.slot) {
      r.close();
      remotes.delete(id);
    }
  for (const d of settings.devices) {
    let r = remotes.get(d.id);
    if (!r) {
      r = new Remote(d.id);
      remotes.set(d.id, r);
    }
    if (!d.enabled) r.close();
    else if (r.status === "Disconnected") r.connect();
    else r.configure();
  }
  badge();
}
function test(value) {
  preview = value;
  for (const r of remotes.values()) r.configure();
  badge();
  record(value ? "Test mode · playback suspended" : "Live playback enabled");
}
// A port ties muted test mode to the settings page even when that page is closed unexpectedly.
let testing;
chrome.runtime.onConnect.addListener((port) => {
  if (port.name !== "test") return;
  port.onMessage.addListener((data) => {
    testing = port;
    test(data);
    port.postMessage("ready");
  });
  port.onDisconnect.addListener(() => {
    if (testing === port) {
      testing = null;
      test(null);
    }
  });
});
chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if (msg.target !== "host") return;
  if (msg.op === "configure") apply(msg.settings);
  if (msg.op === "retry") remotes.get(msg.id)?.connect();
  if (msg.op === "reset") {
    log.length = 0;
    for (const r of remotes.values()) r.reset();
  }
  reply({
    lookup,
    testing: !!preview,
    devices: settings?.devices.map((d) => remotes.get(d.id).summary()) ?? [],
    log,
  });
});

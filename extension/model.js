import { isShortcut, shortcutLabel } from "./keys.js";

export const actions = {
  right: "Forward 15 seconds",
  left: "Back 15 seconds",
  playPause: "Play / pause",
  volumeUp: "Volume up",
  volumeDown: "Volume down",
  mute: "Mute / unmute",
  next: "Next track",
  previous: "Previous track",
  stop: "Stop",
  up: "Up (volume up)",
  down: "Down (volume down)",
};
const repeatable = new Set([
  "right",
  "left",
  "volumeUp",
  "volumeDown",
  "up",
  "down",
]);
export const isAction = (a) => Object.hasOwn(actions, a) || isShortcut(a);
export const actionLabel = (a) => actions[a] ?? shortcutLabel(a);
export const canRepeat = (a) => repeatable.has(a) || isShortcut(a);
export const timings = {
  threshold: ["Hold threshold", 100, 2000],
  interval: ["Repeat interval", 20, 1000],
  window: ["Double-click window", 100, 500],
  comboWindow: ["Combination window", 50, 500],
};
export const defaults = {
  threshold: 250,
  interval: 50,
  window: 250,
  comboWindow: 150,
  beep: true,
  volume: 0.5,
  highlight: true,
  vibrate: false,
};
export function defaultConfig(label = "Controller 1", hold = "longPress") {
  const mapping = (action) => ({
    action,
    hold,
    alternate: hold === "longPress" ? "playPause" : null,
    doubleAction: null,
  });
  return { label, plus: mapping("right"), minus: mapping("left"), combo: null };
}
export function initialSettings() {
  const id = crypto.randomUUID();
  return {
    active: id,
    profiles: [{ id, name: "YouTube TV", controllers: [defaultConfig()] }],
    gestures: { ...defaults },
    devices: [],
    theme: "system",
  };
}
export function activeProfile(settings) {
  return settings.profiles.find((p) => p.id === settings.active);
}
export function nameKey(value) {
  return value.trim().toLowerCase();
}
function check(ok, message) {
  if (!ok) throw Error(message);
}
function validText(value) {
  return (
    typeof value === "string" &&
    value.trim() &&
    value.length <= 128 &&
    !/[\x00-\x1f]/.test(value)
  );
}
function checkAction(a) {
  check(
    typeof a === "string" && isAction(a),
    `Unsupported action: ${String(a).slice(0, 64)}`,
  );
}
function checkMapping(m) {
  check(
    m && ["single", "repeat", "longPress"].includes(m.hold),
    "Invalid hold behavior",
  );
  checkAction(m.action);
  if (m.hold === "longPress" || m.alternate != null) checkAction(m.alternate);
  if (m.doubleAction != null) checkAction(m.doubleAction);
  if (m.hold === "repeat")
    check(canRepeat(m.action), "Only seek, volume and keys can repeat");
}
export function checkProfile(p) {
  check(validText(p?.name), "Choose a profile name");
  check(
    Array.isArray(p.controllers) &&
      p.controllers.length >= 1 &&
      p.controllers.length <= 2,
    "A profile needs one or two controllers",
  );
  for (const c of p.controllers) {
    check(validText(c?.label), "Choose a controller label");
    checkMapping(c.plus);
    checkMapping(c.minus);
    if (c.combo != null) checkAction(c.combo);
  }
}
export function validate(s) {
  check(["system", "light", "dark"].includes(s.theme), "Unknown appearance");
  check(
    s.devices.length <= 2 &&
      new Set(s.devices.map((d) => d.id)).size === s.devices.length,
    "Use at most two distinct controllers",
  );
  for (const d of s.devices)
    check(
      validText(d.label) && d.id && typeof d.enabled === "boolean",
      "Invalid controller",
    );
  for (const [key, [label, min, max]] of Object.entries(timings)) {
    const n = s.gestures[key];
    check(
      Number.isInteger(n) && n >= min && n <= max,
      `${label}: enter ${min}–${max} ms`,
    );
  }
  check(
    s.gestures.comboWindow <= s.gestures.threshold,
    "Combination window cannot exceed the hold threshold",
  );
  check(
    Number.isFinite(s.gestures.volume) &&
      s.gestures.volume >= 0 &&
      s.gestures.volume <= 1 &&
      ["beep", "highlight", "vibrate"].every(
        (k) => typeof s.gestures[k] === "boolean",
      ),
    "Invalid feedback preferences",
  );
  check(activeProfile(s), "Keep at least one active profile");
  const ids = new Set(),
    names = new Set();
  for (const p of s.profiles) {
    checkProfile(p);
    check(validText(p.id) && !ids.has(p.id), "Invalid or duplicate profile ID");
    ids.add(p.id);
    const key = nameKey(p.name);
    check(!names.has(key), "That profile name is already in use");
    names.add(key);
  }
}
// Only export known mapping fields, never browser device IDs or sync credentials.
export function portable(profile) {
  checkProfile(profile);
  const button = (m) => ({
    action: m.action,
    hold: m.hold,
    alternate: m.alternate ?? null,
    doubleAction: m.doubleAction ?? null,
  });
  return {
    format: "thumbctrl",
    version: 1,
    name: profile.name.trim(),
    controllers: profile.controllers.map((c) => ({
      label: c.label,
      plus: button(c.plus),
      minus: button(c.minus),
      combo: c.combo ?? null,
    })),
  };
}
export function parseFile(raw) {
  const file = JSON.parse(raw);
  check(
    file?.format === "thumbctrl" && file.version === 1,
    "Choose a version 1 .thumbctrl file",
  );
  const { name, controllers } = portable(file);
  return { id: crypto.randomUUID(), name, controllers };
}

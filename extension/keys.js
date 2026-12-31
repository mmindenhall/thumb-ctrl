// Keyboard shortcuts use the desktop apps' names, such as "ctrl+shift+k".
// Some bare names already mean something else in a profile: "left" seeks and
// "home" is Android's Home button. Those keys are written as "key:left".

const modifiers = ["ctrl", "alt", "shift", "meta"];
const ambiguous = new Set(["left", "right", "up", "down", "home"]);

// name: [key, code, keyCode, key with Shift, label]. Assumes a US layout.
const keys = {
  left: ["ArrowLeft", "ArrowLeft", 37],
  right: ["ArrowRight", "ArrowRight", 39],
  up: ["ArrowUp", "ArrowUp", 38],
  down: ["ArrowDown", "ArrowDown", 40],
  space: [" ", "Space", 32],
  enter: ["Enter", "Enter", 13],
  escape: ["Escape", "Escape", 27],
  tab: ["Tab", "Tab", 9],
  backspace: ["Backspace", "Backspace", 8],
  delete: ["Delete", "Delete", 46],
  home: ["Home", "Home", 36],
  end: ["End", "End", 35],
  pageUp: ["PageUp", "PageUp", 33],
  pageDown: ["PageDown", "PageDown", 34],
  minus: ["-", "Minus", 189, "_"],
  equal: ["=", "Equal", 187, "+"],
  comma: [",", "Comma", 188, "<"],
  period: [".", "Period", 190, ">"],
  slash: ["/", "Slash", 191, "?"],
};
for (const c of "abcdefghijklmnopqrstuvwxyz") {
  const upper = c.toUpperCase();
  keys[c] = [c, `Key${upper}`, upper.charCodeAt(0), upper];
}
[...")!@#$%^&*("].forEach((shifted, n) => {
  keys[n] = [String(n), `Digit${n}`, 48 + n, shifted];
});
for (let n = 1; n <= 12; n++) keys[`f${n}`] = [`F${n}`, `F${n}`, 111 + n];

const names = new Map(Object.entries(keys).map(([name, k]) => [k[1], name]));

function parse(action) {
  const prefixed = action.startsWith("key:");
  const mods = (prefixed ? action.slice(4) : action).split("+");
  const name = mods.pop();
  const bare = !mods.length && ambiguous.has(name);
  if (
    !Object.hasOwn(keys, name) ||
    prefixed !== bare ||
    new Set(mods).size !== mods.length ||
    !mods.every((m) => modifiers.includes(m))
  )
    return null;
  return { name, mods };
}

export const isShortcut = (action) => parse(action) !== null;

export function shortcutLabel(action) {
  const { name, mods } = parse(action);
  const title = (s) => s[0].toUpperCase() + s.slice(1);
  const [key] = keys[name];
  const label =
    name === "space"
      ? "Space"
      : key.replace(/^Arrow/, "").replace(/^Page/, "Page ");
  return `Key: ${[...mods.map(title), title(label)].join(" + ")}`;
}

/** The shortcut for a real key press, or null for a key that isn't supported. */
export function recordShortcut(event) {
  const name = names.get(event.code);
  if (!name) return null;
  const mods = modifiers.filter((m) => event[`${m}Key`]);
  if (!mods.length && ambiguous.has(name)) return `key:${name}`;
  return [...mods, name].join("+");
}

/** Properties for the KeyboardEvents that simulate a shortcut. */
export function keyEvent(action) {
  const { name, mods } = parse(action);
  const [key, code, keyCode, shifted = key] = keys[name];
  return {
    key: mods.includes("shift") ? shifted : key,
    code,
    keyCode,
    ...Object.fromEntries(modifiers.map((m) => [`${m}Key`, mods.includes(m)])),
  };
}

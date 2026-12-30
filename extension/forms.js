import { actions, repeatable, timings, defaults } from "./model.js";
export const escapeText = (v) =>
  String(v)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;");
export function options(entries, current) {
  return entries
    .map(
      ([value, label]) =>
        `<option value="${escapeText(value)}" ${value === current ? "selected" : ""}>${escapeText(label)}</option>`,
    )
    .join("");
}
export function summary(c) {
  const button = (sign, m) =>
    `<div class="mapping"><span class="key" data-key="${sign}">${sign}</span><div>${actions[m.action]}<small>${[m.hold === "longPress" ? `Hold: ${actions[m.alternate]}` : m.hold === "repeat" ? "Repeat" : "Single", m.doubleAction ? "Double: " + actions[m.doubleAction] : ""].filter(Boolean).join(" · ")}</small></div></div>`;
  return (
    button("+", c.plus) +
    button("−", c.minus) +
    (c.combo ? `<div>Both · ${actions[c.combo]}</div>` : "")
  );
}
const entries = Object.entries(actions);
const optional = [["", "None"], ...entries];
const select = (label, name, list, current) =>
  `<label class="field">${label}<select name="${name}">${options(list, current)}</select></label>`;
export function mappings(form, config) {
  function button(key, label, m) {
    return `<fieldset><legend>${label}</legend><div class="grid">${select("Tap", key, entries, m.action)}${select(
      "Hold behavior",
      key + "Hold",
      [
        ["single", "Single only"],
        ["repeat", "Repeat"],
        ["longPress", "Long press"],
      ],
      m.hold,
    )}${select("Double-click", key + "Double", optional, m.doubleAction ?? "")}${select("Long-press action", key + "Alt", entries, m.alternate ?? "playPause")}</div></fieldset>`;
  }
  form.insertAdjacentHTML(
    "beforeend",
    button("plus", "+ Plus", config.plus) +
      button("minus", "− Minus", config.minus) +
      select("Both buttons together", "combo", optional, config.combo ?? "") +
      "<small>Double-click and combination detection delay individual taps. Never hold both buttons for five seconds: this resets the BC2.</small>",
  );
  const f = form.elements;
  function refresh() {
    for (const key of ["plus", "minus"]) {
      const hold = f[key + "Hold"];
      const blocked = !repeatable.has(f[key].value);
      hold.querySelector('[value="repeat"]').disabled = blocked;
      if (blocked && hold.value === "repeat") hold.value = "single";
      f[key + "Alt"].disabled = hold.value !== "longPress";
    }
  }
  form.onchange = refresh;
  refresh();
  function read(key) {
    return {
      action: f[key].value,
      hold: f[key + "Hold"].value,
      alternate:
        f[key + "Hold"].value === "longPress" ? f[key + "Alt"].value : null,
      doubleAction: f[key + "Double"].value || null,
    };
  }
  return () => ({
    label: config.label,
    plus: read("plus"),
    minus: read("minus"),
    combo: f.combo.value || null,
  });
}
const help = {
  threshold:
    "How long to hold a button before it starts repeating or triggers its long-press action. Single only ignores this setting.",
  interval:
    "Time between repeats after the hold threshold. At 50 ms, a held button repeats up to 20 times per second.",
  window:
    "After releasing a tap, press the same button again within this time for a double-click. If a double-click is assigned, the single tap waits for this window.",
  comboWindow:
    "While holding + or −, press the other button within this time to trigger Both buttons together. Only applies when that action is assigned. Release promptly: holding both for five seconds resets the BC2.",
};
export function timingForm(g) {
  return `<form id="timing" class="card stack"><div class="grid">${Object.entries(
    timings,
  )
    .map(
      ([key, [label, min, max]]) =>
        `<div class="field"><div class="row"><label for="${key}">${label} (ms)</label><span class="hint"><button type="button" aria-label="About ${label}" aria-describedby="${key}-help">?</button><span role="tooltip" id="${key}-help">${help[key]}</span></span></div><input id="${key}" type="number" name="${key}" value="${g[key]}" min="${min}" max="${max}" required aria-describedby="${key}-help"><small>${min}–${max} ms</small></div>`,
    )
    .join("")}</div>
  <label><input type="checkbox" name="highlight" ${g.highlight ? "checked" : ""}> Highlight button presses</label>
  <label><input type="checkbox" name="beep" ${g.beep ? "checked" : ""}> Beep on long press</label>
  <label class="row">Beep volume<input type="range" name="volume" min="0" max="100" value="${Math.round(g.volume * 100)}"><output>${Math.round(g.volume * 100)}%</output></label>
  <div class="row"><button class="primary">Save gestures</button><button type="button" id="preview">Test before saving</button><button type="button" id="defaults">Reset values</button></div></form>`;
}
export function readTiming(form) {
  const g = { ...defaults };
  for (const [k, v] of Object.entries(g)) {
    const input = form.elements[k];
    if (input)
      g[k] = typeof v === "boolean" ? input.checked : input.valueAsNumber;
  }
  g.volume /= 100;
  return g;
}

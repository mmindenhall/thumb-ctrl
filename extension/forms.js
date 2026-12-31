import { actions, actionLabel, canRepeat, timings, defaults } from "./model.js";
import { recordShortcut } from "./keys.js";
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
    `<div class="mapping"><span class="key" data-key="${sign}">${sign}</span><div>${actionLabel(m.action)}<small>${[m.hold === "longPress" ? `Hold: ${actionLabel(m.alternate)}` : m.hold === "repeat" ? "Repeat" : "Single", m.doubleAction ? "Double: " + actionLabel(m.doubleAction) : ""].filter(Boolean).join(" · ")}</small></div></div>`;
  return (
    button("+", c.plus) +
    button("−", c.minus) +
    (c.combo ? `<div>Both · ${actionLabel(c.combo)}</div>` : "")
  );
}
const RECORD = "record";
const entries = Object.entries(actions);
const optional = [["", "None"], ...entries];
const select = (label, name, list, current) =>
  `<label class="field">${label}<select name="${name}">${options(list, current)}</select></label>`;
const actionSelect = (label, name, list, current) =>
  select(
    label,
    name,
    [
      ...list,
      ...(list.some(([value]) => value === current)
        ? []
        : [[current, actionLabel(current)]]),
      [RECORD, "Keyboard shortcut…"],
    ],
    current,
  );

// Swaps the select for a button that captures the next key press.
function record(select, previous, done) {
  const button = document.createElement("button");
  button.type = "button";
  button.className = "primary";
  button.textContent = "Press the keys now…";
  function finish(value) {
    button.onblur = null;
    button.remove();
    select.hidden = false;
    if (![...select.options].some((o) => o.value === value))
      select.options.add(
        new Option(actionLabel(value), value),
        select.options.length - 1,
      );
    select.value = value;
    done();
  }
  button.onkeydown = (e) => {
    e.preventDefault();
    e.stopPropagation();
    if (["Control", "Alt", "Shift", "Meta"].includes(e.key) || e.repeat) return;
    const value = recordShortcut(e);
    if (value) finish(value);
    else button.textContent = "That key isn’t supported. Try another…";
  };
  button.onblur = () => finish(previous);
  select.hidden = true;
  select.after(button);
  button.focus();
}
export function mappings(form, config) {
  function button(key, label, m) {
    return `<fieldset><legend>${label}</legend><div class="grid">${actionSelect("Tap", key, entries, m.action)}${select(
      "Hold behavior",
      key + "Hold",
      [
        ["single", "Single only"],
        ["repeat", "Repeat"],
        ["longPress", "Long press"],
      ],
      m.hold,
    )}${actionSelect("Double-click", key + "Double", optional, m.doubleAction ?? "")}${actionSelect("Long-press action", key + "Alt", entries, m.alternate ?? "playPause")}</div></fieldset>`;
  }
  form.insertAdjacentHTML(
    "beforeend",
    button("plus", "+ Plus", config.plus) +
      button("minus", "− Minus", config.minus) +
      actionSelect(
        "Both buttons together",
        "combo",
        optional,
        config.combo ?? "",
      ) +
      "<small>Keyboard shortcuts are simulated. They trigger a site’s own shortcuts, but some sites ignore them, and they can’t type text or control Chrome itself.</small>" +
      "<small>Double-click and combination detection delay individual taps. Never hold both buttons for five seconds: this resets the BC2.</small>",
  );
  const f = form.elements;
  function refresh() {
    for (const key of ["plus", "minus"]) {
      const hold = f[key + "Hold"];
      const blocked = !canRepeat(f[key].value);
      hold.querySelector('[value="repeat"]').disabled = blocked;
      if (blocked && hold.value === "repeat") hold.value = "single";
      f[key + "Alt"].disabled = hold.value !== "longPress";
    }
  }
  const saved = new Map(
    [...form.querySelectorAll("select")].map((s) => [s, s.value]),
  );
  form.onchange = ({ target }) => {
    if (target.value === RECORD) {
      record(target, saved.get(target), () => {
        saved.set(target, target.value);
        refresh();
      });
      return;
    }
    saved.set(target, target.value);
    refresh();
  };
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

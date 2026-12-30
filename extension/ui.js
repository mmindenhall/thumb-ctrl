import {
  activeProfile,
  defaultConfig,
  defaults,
  parseFile,
  portable,
  validate,
} from "./model.js";
import {
  escapeText as esc,
  options,
  summary,
  mappings,
  timingForm,
  readTiming,
} from "./forms.js";
import { mountSync } from "./sync.js";

const $ = (id) => document.getElementById(id);
const root = $("content"),
  popup = document.body.classList.contains("popup");
const tabs = {
  controllers: "Controllers",
  profiles: "Profiles",
  gestures: "Gestures",
  test: "Test buttons",
  sync: "Android sync",
  diagnostics: "Diagnostics",
  appearance: "Appearance",
};
let settings,
  status,
  page,
  cleanup,
  draft,
  timer,
  saving = false;
const current = () => activeProfile(settings);
const profileOptions = () =>
  options(
    settings.profiles.map((p) => [p.id, p.name]),
    settings.active,
  );
function notice(text = "") {
  $("notice").hidden = !text;
  $("notice").textContent = text;
}
function fail(e) {
  notice(e.message || String(e));
}
function on(id, fn, event = "click") {
  const el = $(id);
  if (!el) return;
  el.addEventListener(event, async (e) => {
    e.preventDefault();
    notice();
    try {
      await fn(e);
    } catch (error) {
      fail(error);
    }
  });
}
function button(id, text, style = "", disabled = false) {
  return `<button type="button" class="${style}" id="${id}" ${disabled ? "disabled" : ""}>${text}</button>`;
}
async function configure(next) {
  const response = await chrome.runtime.sendMessage({
    target: "background",
    op: "settings",
    next,
  });
  if (response.error) throw Error(response.error);
  return response.value;
}
function normalize(next) {
  for (const p of next.profiles) {
    for (const [i, d] of next.devices.entries()) {
      p.controllers[i] ??= defaultConfig(d.label, "repeat");
      p.controllers[i].label = d.label;
    }
  }
  validate(next);
}
async function save(next) {
  if (saving) throw Error("Another change is being saved.");
  saving = true;
  try {
    const copy = structuredClone(next);
    normalize(copy);
    settings = await configure(copy);
    document.documentElement.dataset.theme = settings.theme;
  } finally {
    saving = false;
  }
}
async function change(fn) {
  const next = structuredClone(settings);
  fn(next, activeProfile(next));
  await save(next);
  await refresh();
  render();
}
function modal(title, body, action, submit, setup) {
  const form = $("editor"),
    dlg = form.parentNode;
  form.onchange = null;
  form.innerHTML = `<h2>${esc(title)}</h2>${body}`;
  const read = setup?.(form);
  form.insertAdjacentHTML(
    "beforeend",
    `<div class="error" role="alert"></div><footer class="row">${button("cancel", "Cancel")}<button class="primary">${action}</button></footer>`,
  );
  $("cancel").onclick = () => dlg.close();
  form.onsubmit = async (e) => {
    e.preventDefault();
    const btn = form.querySelector(".primary");
    btn.disabled = true;
    try {
      await submit(new FormData(form), read?.());
      dlg.close();
    } catch (error) {
      form.querySelector(".error").textContent = error.message;
    } finally {
      btn.disabled = false;
    }
  };
  dlg.showModal();
}
function nameField(label, value = "") {
  return `<label class="field">${label}<input name="title" maxlength="36" value="${esc(value)}" required autofocus></label>`;
}
function profileDialog(kind, imported) {
  const p = current(),
    rename = kind === "Rename";
  const preview = imported
    ? imported.controllers
        .map(
          (c, i) =>
            `<section class="card stack"><h3>${esc(c.label)} → ${esc(settings.devices[i]?.label ?? `Controller ${i + 1}`)}</h3>${summary(c)}</section>`,
        )
        .join("")
    : "";
  modal(
    kind + " profile",
    nameField("Profile name", imported?.name ?? (rename ? p.name : "")) +
      preview +
      (kind === "Import" &&
      Math.max(settings.devices.length, imported.controllers.length) === 2
        ? '<label><input type="checkbox" name="swap"> Swap controller assignments</label>'
        : "") +
      `<small>${rename ? "The linked profile keeps its identity." : "Switches to the new profile. Existing profiles are not overwritten."}</small>`,
    kind,
    (data) =>
      change((s, active) => {
        const name = data.get("title").trim();
        if (rename) {
          active.name = name;
          return;
        }
        let controllers = structuredClone(
          imported?.controllers ??
            (kind === "Duplicate" ? active.controllers : [defaultConfig()]),
        );
        if (data.has("swap")) {
          controllers[1] ??= defaultConfig();
          controllers.reverse();
        }
        s.active = crypto.randomUUID();
        s.profiles.push({ id: s.active, name, controllers });
      }),
  );
}
function editMapping(index) {
  const c = current().controllers[index];
  modal(
    `${current().name} · ${c.label}`,
    "",
    "Save mappings",
    (_, config) =>
      change((s, p) => {
        p.controllers[index] = config;
      }),
    (form) => mappings(form, c),
  );
}
function controllerCard(c, i) {
  const d = settings.devices[i];
  const tools = d
    ? button(`toggle${i}`, d.enabled ? "Disconnect" : "Connect") +
      (!popup
        ? button(`retry${i}`, "Retry", "", !d.enabled) +
          button(`label${i}`, "Rename") +
          button(`forget${i}`, "Forget", "danger")
        : "")
    : "";
  return `<section class="card stack" id="device${i}"><div class="row spread"><h2>${esc(c.label)}</h2><strong id="battery${i}"></strong></div><small id="state${i}">${d ? "Checking…" : "No controller assigned"}</small>${summary(c)}<div class="row">${!popup ? button(`edit${i}`, "Edit mappings", "primary") : ""}${tools}</div></section>`;
}
function controllerActions(c, i) {
  const d = settings.devices[i];
  on(`edit${i}`, () => editMapping(i));
  if (!d) return;
  on(`toggle${i}`, () =>
    change((s) => {
      s.devices[i].enabled = !d.enabled;
    }),
  );
  on(`retry${i}`, () => refresh("retry", d.id));
  on(`label${i}`, () =>
    modal(
      "Rename controller",
      nameField("Label for all profiles", d.label),
      "Save",
      (data) =>
        change((s) => {
          s.devices[i].label = data.get("title").trim();
        }),
    ),
  );
  on(`forget${i}`, () =>
    modal(
      "Forget controller?",
      `<p>Disconnect ${esc(d.label)} and remove its mappings from every profile. Chrome’s device permission is separate.</p>`,
      "Forget",
      () =>
        change((s) => {
          s.devices.splice(i, 1);
          for (const profile of s.profiles) {
            profile.controllers.splice(i, 1);
            if (!profile.controllers.length)
              profile.controllers.push(defaultConfig());
          }
        }),
    ),
  );
}
async function pair() {
  const device = await navigator.bluetooth.requestDevice({
    filters: [
      { namePrefix: "CYCPLUS BC2" },
      { services: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"] },
    ],
    optionalServices: ["6e400001-b5a3-f393-e0a9-e50e24dcca9e"],
  });
  const index = settings.devices.findIndex((d) => d.id === device.id);
  if (index !== -1 && settings.devices[index].enabled) {
    await refresh("retry", device.id);
    return;
  }
  await change((s) => {
    if (index !== -1) s.devices[index].enabled = true;
    else
      s.devices.push({
        id: device.id,
        label: device.name || `Controller ${s.devices.length + 1}`,
        enabled: true,
      });
  });
}
function controllers() {
  const profiles = page === "profiles";
  root.insertAdjacentHTML(
    "beforeend",
    `<div class="row"><label class="field grow">Active profile<select id="active">${profileOptions()}</select></label>${popup ? "" : profiles ? button("new", "Create", "primary") + button("copy", "Duplicate") + button("rename", "Rename") + button("delete", "Delete", "danger", settings.profiles.length === 1) : button("manage", "Manage profiles")}</div>
  ${profiles ? `<div class="row">${button("import", "Import profile")}${button("export", "Export profile")}<input type="file" id="file" accept=".thumbctrl" hidden></div>` : ""}
  ${status.testing ? "<strong>Test mode · playback suspended</strong>" : ""}
  ${current().controllers.map(controllerCard).join("")}
  ${!popup && settings.devices.length < 2 ? `<div class="row">${button("add", "Add controller", "primary", !status.lookup)}${settings.devices.length ? button("test", "Test buttons") : ""}</div>` : ""}
  ${popup && !settings.devices.length ? "<small>Open Settings to add a BC2.</small>" : ""}
  ${!popup && !profiles ? '<p class="muted">Close this page and focus YouTube TV, YouTube or YouTube Music to control playback. Disconnect here before using the BC2 in another app.</p>' : ""}`,
  );
  current().controllers.forEach(controllerActions);
  on(
    "active",
    () =>
      change((s) => {
        s.active = $("active").value;
      }),
    "change",
  );
  on("manage", () => (location.hash = "profiles"));
  on("test", () => (location.hash = "test"));
  on("add", pair);
  on("new", () => profileDialog("Create"));
  on("copy", () => profileDialog("Duplicate"));
  on("rename", () => profileDialog("Rename"));
  on("delete", () =>
    modal(
      "Delete profile?",
      `<p>Remove “${esc(current().name)}” and switch to another profile? This does not forget your controllers.</p>`,
      "Delete",
      () =>
        change((s) => {
          s.profiles = s.profiles.filter((p) => p.id !== s.active);
          s.active = s.profiles[0].id;
        }),
    ),
  );
  on("import", () => $("file").click());
  on(
    "file",
    async () => {
      const file = $("file").files[0];
      if (!file) return;
      $("file").value = "";
      if (file.size > 65536) throw Error("Profile exceeds 64 KiB");
      profileDialog("Import", parseFile(await file.text()));
    },
    "change",
  );
  on("export", () => {
    const link = document.createElement("a");
    link.download = `ThumbCtrl-${current().name.replace(/[\\/:*?"<>|]/g, "_")}.thumbctrl`;
    link.href = URL.createObjectURL(
      new Blob([JSON.stringify(portable(current()))], {
        type: "application/vnd.thumbctrl.profile",
      }),
    );
    link.click();
    setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  });
}
function gestures(g) {
  root.insertAdjacentHTML(
    "beforeend",
    "<p>Timing applies to every profile. Repeat and long press are mutually exclusive for each button.</p>" +
      timingForm(g),
  );
  const form = $("timing");
  form.elements.volume.oninput = (e) =>
    (form.querySelector("output").textContent = e.target.value + "%");
  on(
    "timing",
    async () => {
      await change((s) => {
        s.gestures = readTiming(form);
      });
      draft = null;
    },
    "submit",
  );
  on("defaults", () => {
    draft = { ...defaults };
    render();
  });
  on("preview", () => {
    if (!form.reportValidity()) return;
    const g = readTiming(form);
    validate({ ...settings, gestures: g });
    draft = g;
    location.hash = "test";
  });
}
function diagnostics(test) {
  if (test) {
    root.insertAdjacentHTML(
      "beforeend",
      `<div class="card stack"><strong id="testState">Starting test…</strong><p>${esc(current().name)} · ${draft ? "Unsaved gesture preview" : "Saved mappings"}. Tap or hold the buttons and check the log below. Never hold both buttons for five seconds: this resets the BC2.</p><div class="row">${button("leave", draft ? "Back to gestures" : "Finish test", "primary")}${draft ? button("discard", "Discard preview") : ""}</div></div>`,
    );
    const port = chrome.runtime.connect({ name: "test" });
    port.onMessage.addListener(() => {
      $("testState").textContent = "Test mode · playback suspended";
    });
    port.onDisconnect.addListener(() => {
      if ($("testState"))
        $("testState").textContent =
          "Test stopped. Leave and reopen this page.";
    });
    port.postMessage({
      gestures: draft ?? settings.gestures,
      controllers: current().controllers,
    });
    cleanup = () => port.disconnect();
    on("leave", () => (location.hash = draft ? "gestures" : "controllers"));
    on("discard", () => {
      draft = null;
      location.hash = "gestures";
    });
  }
  root.insertAdjacentHTML(
    "beforeend",
    `${settings.devices.map((d, i) => `<div class="card stack" id="device${i}"><div class="row"><h2 class="grow">${esc(d.label)}</h2><strong id="battery${i}"></strong><span class="key" data-key="+">+</span><span class="key" data-key="−">−</span></div><small id="state${i}"></small><div id="metrics${i}"></div><strong id="last${i}"></strong></div>`).join("") || '<a href="#controllers">Add a controller first</a>'}<section class="card stack"><div class="row spread"><h2>Recent events</h2>${button("reset", "Clear counters")}</div><pre id="events"></pre></section>`,
  );
  on("reset", () => refresh("reset"));
}
function paint() {
  for (const [i, d] of status.devices.entries()) {
    if (!$(`device${i}`)) continue;
    $(`state${i}`).textContent = d.status;
    $(`battery${i}`).textContent = d.battery == null ? "" : `${d.battery}%`;
    for (const key of $(`device${i}`).querySelectorAll(".key"))
      key.classList.toggle("on", key.dataset.key === d.flash);
    if ($(`metrics${i}`)) {
      $(`metrics${i}`).textContent =
        `${d.packets} packets · ${d.sent} dispatched · ${d.tested} tested · ${d.gaps} missing transitions · ${d.invalid} invalid`;
      $(`last${i}`).textContent = d.last;
    }
  }
  if ($("events"))
    $("events").textContent = status.log.join("\n") || "No events yet";
}
async function refresh(op = "status", id) {
  status = await chrome.runtime.sendMessage({ target: "host", op, id });
  paint();
}
function render() {
  cleanup?.();
  cleanup = null;
  clearInterval(timer);
  notice();
  const hash = location.hash.slice(1);
  page = !popup && Object.hasOwn(tabs, hash) ? hash : "controllers";
  if (!["test", "gestures"].includes(page)) draft = null;
  for (const a of document.querySelectorAll("nav a"))
    a.toggleAttribute("aria-current", a.hash === "#" + page);
  root.innerHTML = popup ? "" : `<h1>${tabs[page]}</h1>`;
  if (!status.lookup)
    $("setup").innerHTML =
      `<details open class="card"><summary>Enable background Bluetooth</summary><p>Open <code>chrome://flags/#enable-web-bluetooth-new-permissions-backend</code> in a new tab. Set <b>Use the new permissions backend for Web Bluetooth</b> to Enabled. Save your work, restart when prompted and reopen Thumb Ctrl. This experimental setting affects Chrome globally. Restore Default and restart to undo.</p></details>`;
  if (["profiles", "controllers"].includes(page)) controllers();
  if (page === "gestures") gestures(draft ?? settings.gestures);
  if (page === "test" || page === "diagnostics") diagnostics(page === "test");
  if (page === "sync") {
    const panel = document.createElement("section");
    panel.className = "card";
    root.append(panel);
    cleanup = mountSync(panel, {
      get: () => settings,
      save,
      validate: (next) => normalize(structuredClone(next)),
    });
  }
  if (page === "appearance") {
    root.insertAdjacentHTML(
      "beforeend",
      `<section class="card"><label class="field">Theme<select id="theme">${options(
        [
          ["system", "System"],
          ["light", "Light"],
          ["dark", "Dark"],
        ],
        settings.theme,
      )}</select></label></section>`,
    );
    on(
      "theme",
      () =>
        change((s) => {
          s.theme = $("theme").value;
        }),
      "change",
    );
  }
  paint();
  if (["controllers", "profiles", "diagnostics", "test"].includes(page))
    timer = setInterval(
      () => refresh().catch(fail),
      page === "test" ? 150 : 600,
    );
}
async function init() {
  if (popup) on("settings", () => chrome.runtime.openOptionsPage());
  else
    $("version").textContent =
      `Thumb Ctrl ${chrome.runtime.getManifest().version}`;
  settings = await configure();
  document.documentElement.dataset.theme = settings.theme;
  await refresh();
  render();
  window.addEventListener("hashchange", render);
  chrome.storage.onChanged.addListener((changes, area) => {
    const fresh = changes.settings?.newValue;
    if (
      area !== "local" ||
      !fresh ||
      fresh.revision <= settings.revision ||
      saving
    )
      return;
    settings = fresh;
    document.documentElement.dataset.theme = settings.theme;
    if ($("editor")?.parentNode.open) {
      $("editor").parentNode.close();
      render();
      notice("Settings changed elsewhere. Reopen the editor to continue.");
    } else if (page !== "sync") render();
  });
}
init().catch(fail);

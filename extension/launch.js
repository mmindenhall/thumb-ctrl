import { actions, initialSettings, validate } from "./model.js";
import { dispatch } from "./playback.js";

let creating;
async function createHost() {
  const hosts = await chrome.runtime.getContexts({
    contextTypes: ["OFFSCREEN_DOCUMENT"],
  });
  if (!hosts.length)
    await chrome.offscreen.createDocument({
      url: "host.html",
      reasons: ["WORKERS"],
      justification:
        "Run independent BC2 gesture workers to process Bluetooth notifications while settings are closed.",
    });
}
async function ensureHost() {
  if (!creating)
    creating = createHost().finally(() => {
      creating = null;
    });
  await creating;
}
function host(op, data = {}) {
  return chrome.runtime.sendMessage({ target: "host", op, ...data });
}
async function load() {
  const { settings } = await chrome.storage.local.get("settings");
  if (settings) return settings;
  const next = { ...initialSettings(), revision: 0 };
  await chrome.storage.local.set({ settings: next });
  return next;
}
// Serialize popup, options and sync writes. An older editor cannot undo a newer change.
function configure(next) {
  return navigator.locks.request("settings", async () => {
    let settings = await load();
    if (next) {
      if (next.revision !== settings.revision)
        throw Error(
          "Settings changed in another window. Reload before saving.",
        );
      validate(next);
      settings = { ...next, revision: settings.revision + 1 };
      await chrome.storage.local.set({ settings });
    }
    await ensureHost();
    await host("configure", { settings });
    return settings;
  });
}
chrome.runtime.onInstalled.addListener(async ({ reason }) => {
  await chrome.storage.local.setAccessLevel({
    accessLevel: "TRUSTED_CONTEXTS",
  });
  if (reason === "install") await chrome.runtime.openOptionsPage();
  await configure();
});
chrome.runtime.onStartup.addListener(() => configure());
chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  if (msg.target !== "background") return;
  const fromHost = sender.url === chrome.runtime.getURL("host.html");
  async function handle() {
    if (fromHost) {
      if (msg.op === "play" && Object.hasOwn(actions, msg.command))
        return dispatch(msg.command);
      if (msg.op === "badge")
        return chrome.action.setBadgeText({ text: msg.text });
    } else if (msg.op === "settings") return configure(msg.next);
    throw Error("Unknown extension request");
  }
  handle().then(
    (value) => reply({ value }),
    (err) => reply({ error: err.message }),
  );
  return true;
});

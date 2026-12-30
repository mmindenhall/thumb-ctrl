// Sync section: direct sync with the Android app on the same Chromebook.
import {
  compare,
  merge,
  pickTiming,
  signature,
  timingSignature,
  updateBase,
} from "./merge.js";

// Android's ChromeOS container address; never a LAN address.
const ORIGIN = "http://100.115.92.2:38471";
const AUTH = "syncAuth";
const LEDGER = "syncLedger";
const TIMING = "timing";

const describe = {
  same: "In sync",
  link: "Same profile created separately on each side",
  chromeChanged: "Changed in Chrome",
  androidChanged: "Changed on Android",
  conflict: "Changed differently on both sides",
  sameName: "Separate profiles with the same name but different mappings",
  chromeNew: "Only in Chrome",
  androidNew: "Only on Android",
  androidDeleted: "Deleted on Android",
  chromeDeleted: "Deleted in Chrome",
  editedAndroidDeleted: "Changed in Chrome, deleted on Android",
  editedChromeDeleted: "Changed on Android, deleted in Chrome",
};

function choiceLabel({ local, remote }, choice) {
  if (choice === "link") return "Link them";
  if (choice === "both") return "Keep both (Android’s gets a new name)";
  if (choice === "push")
    return local ? "Copy Chrome → Android" : "Delete from Android";
  return remote ? "Copy Android → Chrome" : "Delete from Chrome";
}

function el(tag, props = {}, ...children) {
  const node = Object.assign(document.createElement(tag), props);
  node.append(...children.filter(Boolean));
  return node;
}

class HttpError extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

async function request(path, { token, method = "GET", body } = {}) {
  let response;
  try {
    response = await fetch(ORIGIN + path, {
      method,
      headers: {
        ...(token && { Authorization: `Bearer ${token}` }),
        ...(body && { "Content-Type": "application/json" }),
      },
      body: body && JSON.stringify(body),
      cache: "no-store",
      credentials: "omit",
      redirect: "error",
      signal: AbortSignal.timeout(5000),
    });
  } catch {
    throw new HttpError(
      0,
      "Can’t reach Thumb Ctrl for Android. Open the app on this Chromebook, keep it open, then try again.",
    );
  }
  const data = await response.json().catch(() => null);
  if (!response.ok || !data)
    throw new HttpError(
      response.status,
      data?.error ?? `The Android app returned HTTP ${response.status}.`,
    );
  return data;
}

const snapshot = (settings) =>
  JSON.stringify([
    settings.profiles.map((p) => [p.id, signature(p)]),
    timingSignature(settings.gestures),
  ]);

export function mountSync(root, api) {
  let disposed = false;
  let busy = false;
  let token;
  let ledger = { profiles: {}, timing: null };
  let remote; // Last GET /v1/profiles response shown to the user.
  let shown; // Chrome snapshot the displayed rows were built from.
  let rows = [];
  let choices = {};
  let syncTiming = false;
  let pending; // Merge awaiting confirmation of destructive changes.
  let error = "";
  let notice = "";

  const storage = chrome.storage.local;

  async function load() {
    await storage.setAccessLevel({ accessLevel: "TRUSTED_CONTEXTS" });
    const stored = await storage.get([AUTH, LEDGER]);
    token = stored[AUTH]?.token;
    if (stored[LEDGER]) ledger = stored[LEDGER];
    await refresh();
  }

  async function forget() {
    await storage.remove([AUTH, LEDGER]);
    token = remote = pending = undefined;
    ledger = { profiles: {}, timing: null };
    rows = [];
    choices = {};
  }

  async function saveLedger(settings) {
    const gestures = timingSignature(settings.gestures);
    ledger = {
      profiles: updateBase(settings.profiles, remote.profiles, ledger.profiles),
      timing:
        gestures === timingSignature(remote.gestures)
          ? gestures
          : ledger.timing,
    };
    await storage.set({ [LEDGER]: ledger });
  }

  /** Show `next` as the current Android state. */
  async function show(next) {
    remote = next;
    const settings = api.get();
    rows = compare(settings.profiles, remote.profiles, ledger.profiles);
    shown = snapshot(settings);
    choices = {};
    pending = undefined;
    await saveLedger(settings);
  }

  async function refresh() {
    remote = undefined;
    const status = await request("/v1/status");
    if (status.app !== "thumbctrl" || status.version !== 1)
      throw Error(
        "The Android app speaks a different sync version. Update the app and extension.",
      );
    if (token) await show(await request("/v1/profiles", { token }));
    else notice = "Android app detected. Enter your pairing code.";
  }

  async function run(task) {
    if (busy) return;
    busy = true;
    error = notice = "";
    render();
    try {
      await task();
    } catch (e) {
      if (e.status === 401 && token) {
        await forget();
        error = "Android no longer accepts this pairing. Pair again.";
      } else if (e.status === 409) {
        try {
          await refresh();
          error =
            "Settings changed on Android, so nothing was applied there. Review the new differences and try again.";
        } catch (again) {
          error = again.message;
        }
      } else error = e.message;
    } finally {
      busy = false;
      render();
    }
  }

  async function pair(code) {
    if (!/^\d{8}$/.test(code))
      throw Error("Enter the 8-digit code shown in the Android app.");
    let result;
    try {
      result = await request("/v1/pair", { method: "POST", body: { code } });
    } catch (e) {
      if (e.status === 401 || e.status === 400)
        throw Error(
          `${e.message} Generate a new code in the Android app and try again.`,
        );
      throw e;
    }
    await forget();
    token = result.token;
    await storage.set({ [AUTH]: { token } });
    notice = "Paired. Review the differences below.";
    await refresh();
  }

  function timingRow() {
    const mine = timingSignature(api.get().gestures);
    const theirs = timingSignature(remote.gestures);
    if (mine === theirs) return { status: "same", options: [] };
    if (ledger.timing === theirs)
      return { status: "chromeChanged", suggested: "push" };
    if (ledger.timing === mine)
      return { status: "androidChanged", suggested: "pull" };
    return { status: "conflict", suggested: null };
  }

  /** Build the merge for the given choices and ask before destroying data. */
  async function prepare(selected) {
    if (snapshot(api.get()) !== shown) {
      await show(remote);
      throw Error("Chrome settings changed. Review the differences again.");
    }
    // Replaying the ids lets apply() rebuild the same merge on newer settings.
    const ids = [];
    const build = () => {
      const settings = api.get();
      let used = 0;
      const result = merge({
        local: settings.profiles,
        remote: remote.profiles,
        rows,
        choices: selected,
        active: settings.active,
        newId: () => (ids[used++] ??= crypto.randomUUID()),
      });
      return { ...result, settings };
    };
    const { chromeChanged, androidChanged, losses } = build();
    const timing =
      syncTiming && ["push", "pull"].includes(selected[TIMING])
        ? selected[TIMING]
        : undefined;
    if (!chromeChanged && !androidChanged && !timing)
      throw Error("Choose what to do with at least one difference.");
    const plan = { build, timing, losses };
    if (losses.length) pending = plan;
    else await apply(plan);
  }

  function syncAll() {
    const items = rows.map((r) => [r.key, r.suggested, r.options.length]);
    if (syncTiming) {
      const timing = timingRow();
      items.push([TIMING, timing.suggested, timing.status !== "same"]);
    }
    const selected = {};
    let unresolved = 0;
    for (const [key, suggested, differs] of items) {
      if (!differs) continue;
      const choice = choices[key] || suggested;
      if (!choice || choice === "skip") unresolved++;
      else selected[key] = choice;
    }
    if (unresolved)
      throw Error(
        `Choose how to resolve ${unresolved} highlighted item(s), then Sync all again. Or use Apply chosen to leave them as they are.`,
      );
    if (!Object.keys(selected).length) {
      notice = "Everything is already in sync.";
      return;
    }
    return prepare(selected);
  }

  async function apply(plan) {
    pending = undefined;
    // Fresh revision check, so pull-only syncs never copy stale data.
    const latest = await request("/v1/profiles", { token });
    if (latest.revision !== remote.revision) {
      await show(latest);
      throw Error("Settings changed on Android. Review the differences again.");
    }
    // Build on the current Chrome settings so unrelated edits survive.
    const rebuild = () => {
      const merged = plan.build();
      const { settings } = merged;
      if (snapshot(settings) !== shown)
        throw Error("Chrome settings changed. Refresh and review again.");
      const next = {
        ...settings,
        profiles: merged.local,
        active: merged.active,
        gestures:
          plan.timing === "pull"
            ? { ...settings.gestures, ...pickTiming(remote.gestures) }
            : settings.gestures,
      };
      return { ...merged, next };
    };
    const before = rebuild();
    const saveChrome = before.chromeChanged || plan.timing === "pull";
    const pushTiming = plan.timing === "push";
    if (saveChrome) api.validate(before.next);
    let updated = latest;
    if (before.androidChanged || pushTiming)
      updated = await request("/v1/profiles", {
        token,
        method: "PUT",
        body: {
          revision: latest.revision,
          profiles: before.remote,
          ...(pushTiming && {
            gestures: {
              ...latest.gestures,
              ...pickTiming(before.next.gestures),
            },
          }),
        },
      });
    if (saveChrome) {
      try {
        await api.save(rebuild().next);
      } catch (e) {
        await show(updated);
        throw Error(
          `${updated === latest ? "Nothing was changed" : "Android was updated, but Chrome was not"}: ${e.message}`,
        );
      }
    }
    await show(updated);
    notice = "Sync complete.";
  }

  function button(text, onclick, className = "") {
    return el("button", {
      type: "button",
      textContent: text,
      className,
      disabled: busy,
      onclick,
    });
  }

  function itemView(key, title, item, labels) {
    const select = el(
      "select",
      { disabled: busy, ariaLabel: `Action for ${title}` },
      el("option", { value: "skip", textContent: "Leave unchanged" }),
      ...labels.map(([value, label]) =>
        el("option", {
          value,
          textContent:
            value === item.suggested ? `${label} (suggested)` : label,
        }),
      ),
    );
    select.value = choices[key] ?? "skip";
    select.onchange = () => {
      choices[key] = select.value;
      pending = undefined;
      render();
    };
    return el(
      "div",
      { className: "card stack" },
      el("strong", { textContent: title }),
      el("span", {
        className: item.suggested ? "muted" : "error",
        textContent: describe[item.status],
      }),
      select,
    );
  }

  function title({ local, remote: r }) {
    if (local && r && local.name !== r.name)
      return `Chrome “${local.name}” · Android “${r.name}”`;
    return (local ?? r).name;
  }

  function differences() {
    const changed = rows.filter((r) => r.status !== "same");
    const same = rows.length - changed.length;
    const timing = syncTiming ? timingRow() : undefined;
    const checkbox = el("input", {
      type: "checkbox",
      checked: syncTiming,
      disabled: busy,
    });
    checkbox.onchange = () => {
      syncTiming = checkbox.checked;
      delete choices[TIMING];
      pending = undefined;
      render();
    };
    const timingText = (g) =>
      `hold ${g.threshold}, repeat ${g.interval}, double-click ${g.window}, combination ${g.comboWindow} ms`;
    return [
      el("p", {
        className: "muted",
        textContent: `${changed.length} profile difference(s) · ${same} in sync. Controller names and Bluetooth devices stay local; controllers match by order.`,
      }),
      ...rows
        .filter((r) => r.status === "same")
        .map((r) => el("p", { textContent: `${title(r)} · In sync` })),
      ...changed.map((item) =>
        itemView(
          item.key,
          title(item),
          item,
          item.options.map((c) => [c, choiceLabel(item, c)]),
        ),
      ),
      el(
        "label",
        { className: "row" },
        checkbox,
        "Also sync timing settings (applies to all profiles)",
      ),
      timing &&
        (timing.status === "same"
          ? el("p", { className: "muted", textContent: "Timing is in sync." })
          : el(
              "div",
              { className: "stack" },
              el("span", {
                className: "muted",
                textContent: `Chrome: ${timingText(api.get().gestures)}. Android: ${timingText(remote.gestures)}.`,
              }),
              itemView(TIMING, "Timing", timing, [
                ["push", "Copy Chrome → Android"],
                ["pull", "Copy Android → Chrome"],
              ]),
            )),
      pending
        ? el(
            "div",
            { className: "card stack", role: "alert" },
            el("strong", { textContent: "Confirm these changes" }),
            el(
              "ul",
              {},
              ...pending.losses.map((t) => el("li", { textContent: t })),
            ),
            el(
              "div",
              { className: "row" },
              button(
                "Confirm and sync",
                () => run(() => apply(pending)),
                "danger",
              ),
              button("Cancel", () => {
                pending = undefined;
                render();
              }),
            ),
          )
        : el(
            "div",
            { className: "row" },
            button("Sync all", () => run(syncAll), "primary"),
            button("Apply chosen", () => run(() => prepare({ ...choices }))),
          ),
    ];
  }

  function pairing() {
    const input = el("input", {
      inputMode: "numeric",
      autocomplete: "one-time-code",
      maxLength: 9,
      placeholder: "12345678",
      ariaLabel: "8-digit pairing code",
      disabled: busy,
    });
    const form = el(
      "form",
      { className: "row" },
      input,
      el("button", {
        textContent: "Pair",
        className: "primary",
        disabled: busy,
      }),
    );
    form.onsubmit = (event) => {
      event.preventDefault();
      const code = input.value.replace(/\s/g, "");
      run(() => pair(code));
    };
    return form;
  }

  function render() {
    if (disposed) return;
    root.replaceChildren(
      el(
        "div",
        { className: "stack" },
        el("p", {
          textContent:
            "Open Thumb Ctrl for Android on this Chromebook and keep it open while syncing.",
        }),
        !token &&
          el("p", {
            className: "muted",
            textContent:
              "In Android Settings, turn off Auto-connect controllers to leave the BC2 connected to Chrome. Enable Chrome profile sync, select Pair with Chrome and enter the code within two minutes.",
          }),
        error &&
          el("p", { className: "error", role: "alert", textContent: error }),
        el("p", {
          className: "muted",
          role: "status",
          textContent: busy ? "Working…" : notice,
        }),
        ...(token && remote ? differences() : []),
        !token && pairing(),
        el(
          "div",
          { className: "row" },
          button(token ? "Refresh" : "Check again", () => run(refresh)),
          token &&
            button("Forget pairing", () =>
              run(async () => {
                await forget();
                notice =
                  "Pairing forgotten here. You can also revoke it in the Android app.";
              }),
            ),
        ),
      ),
    );
  }

  run(load);

  return () => {
    disposed = true;
    root.replaceChildren();
  };
}

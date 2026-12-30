// Pure three-way comparison and merge of Chrome ("local") and Android
// ("remote") profile lists. Nothing here mutates its arguments.

export const TIMING_KEYS = ["threshold", "interval", "window", "comboWindow"];

const media = [
  "previous",
  "playPause",
  "next",
  "stop",
  "volumeUp",
  "volumeDown",
];
const actions = {
  chrome: new Set([...media, "mute", "left", "right", "up", "down"]),
  android: new Set([
    ...media,
    "left",
    "right",
    "up",
    "down",
    "select",
    "back",
    "home",
    "recents",
  ]),
};
const sideName = { chrome: "Chrome", android: "Android" };
const maxName = 36;

const defaultMapping = (action) => ({
  action,
  hold: "repeat",
  alternate: null,
  doubleAction: null,
});
const defaultController = () => ({
  plus: defaultMapping("right"),
  minus: defaultMapping("left"),
  combo: null,
});

// An alternate is only meaningful for long press.
const mapping = (m) => ({
  action: m.action,
  hold: m.hold,
  alternate: m.hold === "longPress" ? m.alternate : null,
  doubleAction: m.doubleAction ?? null,
});
const content = (c) => ({
  plus: mapping(c.plus),
  minus: mapping(c.minus),
  combo: c.combo ?? null,
});
const defaults = JSON.stringify(content(defaultController()));

/** Comparable content: name and slot mappings. Labels are local, and trailing
 * default slots are the same as absent ones. */
export function signature(profile) {
  const slots = profile.controllers.map((c) => JSON.stringify(content(c)));
  // Android has no slots until a controller is added; Chrome always has one.
  while (slots.length && slots.at(-1) === defaults) slots.pop();
  return JSON.stringify([profile.name, slots]);
}

export const timingSignature = (gestures) =>
  JSON.stringify(TIMING_KEYS.map((key) => gestures[key]));

export const pickTiming = (gestures) =>
  Object.fromEntries(TIMING_KEYS.map((key) => [key, gestures[key]]));

const fold = (name) => name.trim().toLowerCase();

function row(local, remote, status, suggested, options) {
  return {
    key: local?.id ?? remote.id,
    local,
    remote,
    status,
    suggested,
    options,
  };
}

/** `base` maps profile id to the signature both sides had at the last sync. */
export function compare(local, remote, base = {}) {
  const remoteById = new Map(remote.map((p) => [p.id, p]));
  const localIds = new Set(local.map((p) => p.id));
  const unpaired = new Map(
    remote.filter((p) => !localIds.has(p.id)).map((p) => [fold(p.name), p]),
  );
  const rows = [];
  for (const l of local) {
    const r = remoteById.get(l.id);
    const mine = signature(l);
    const last = base[l.id];
    if (r) {
      const theirs = signature(r);
      if (mine === theirs) rows.push(row(l, r, "same", null, []));
      else if (last === theirs)
        rows.push(row(l, r, "chromeChanged", "push", ["push", "pull"]));
      else if (last === mine)
        rows.push(row(l, r, "androidChanged", "pull", ["pull", "push"]));
      else rows.push(row(l, r, "conflict", null, ["push", "pull", "both"]));
      continue;
    }
    const twin = unpaired.get(fold(l.name));
    if (twin) {
      unpaired.delete(fold(l.name));
      rows.push(
        mine === signature(twin)
          ? row(l, twin, "link", "link", ["link"])
          : row(l, twin, "sameName", null, ["push", "pull", "both"]),
      );
    } else if (last === undefined)
      rows.push(row(l, undefined, "chromeNew", "push", ["push"]));
    else if (last === mine)
      rows.push(row(l, undefined, "androidDeleted", "pull", ["pull", "push"]));
    else
      rows.push(
        row(l, undefined, "editedAndroidDeleted", null, ["push", "pull"]),
      );
  }
  for (const r of unpaired.values()) {
    const last = base[r.id];
    if (last === undefined)
      rows.push(row(undefined, r, "androidNew", "pull", ["pull"]));
    else if (last === signature(r))
      rows.push(row(undefined, r, "chromeDeleted", "push", ["push", "pull"]));
    else
      rows.push(
        row(undefined, r, "editedChromeDeleted", null, ["pull", "push"]),
      );
  }
  return rows;
}

function assertSlots(profile, side) {
  if (profile.controllers.length > 2)
    throw Error(
      `“${profile.name}” has ${profile.controllers.length} controllers on ${sideName[side]}; only two can be synced. Remove the extra controller there first.`,
    );
}

/** `source` as it should be stored on `side`, keeping that side's labels. */
function convert(source, target, side, losses) {
  assertSlots(source, side === "chrome" ? "android" : "chrome");
  if (target) assertSlots(target, side);
  const length = Math.max(
    source.controllers.length,
    target?.controllers.length ?? 0,
    side === "chrome" ? 1 : 0,
  );
  const controllers = Array.from({ length }, (_, i) => {
    const from = source.controllers[i];
    const old = target?.controllers[i];
    if (!from && old && JSON.stringify(content(old)) !== defaults)
      losses.push(
        `Reset controller ${i + 1} of “${target.name}” on ${sideName[side]} to default mappings`,
      );
    const next = content(from ?? defaultController());
    const unsupported = [next.plus, next.minus, { action: next.combo }]
      .flatMap((m) => [m.action, m.alternate, m.doubleAction])
      .filter((a) => a != null && !actions[side].has(a));
    if (unsupported.length)
      throw Error(
        `“${source.name}” uses ${[...new Set(unsupported)].join(", ")}, which ${sideName[side]} does not support. Change that mapping or skip this profile.`,
      );
    return { label: old?.label ?? `Controller ${i + 1}`, ...next };
  });
  return { id: source.id, name: source.name, controllers };
}

function freeName(name, suffix, lists) {
  const taken = new Set(lists.flat().map((p) => fold(p.name)));
  for (let n = 1; ; n++) {
    const tail = n === 1 ? ` (${suffix})` : ` (${suffix} ${n})`;
    const candidate = name.slice(0, maxName - tail.length).trimEnd() + tail;
    if (!taken.has(fold(candidate))) return candidate;
  }
}

function put(list, id, profile) {
  const at = list.findIndex((p) => p.id === id);
  if (at < 0) list.push(profile);
  else if (profile) list[at] = profile;
  else list.splice(at, 1);
}

function assertList(list, side) {
  if (!list.length)
    throw Error(`${sideName[side]} must keep at least one profile.`);
  const names = new Set();
  for (const { name } of list) {
    if (names.has(fold(name)))
      throw Error(
        `Two profiles would be named “${name}” on ${sideName[side]}. Rename one first, or resolve both together.`,
      );
    names.add(fold(name));
  }
}

/** Apply `choices` (row key → push | pull | both | link) to both lists.
 * Rows without a choice are left alone. `losses` lists destructive effects
 * that need the user's confirmation. Throws if a result would be invalid. */
export function merge({
  local,
  remote,
  rows,
  choices,
  active,
  newId = () => crypto.randomUUID(),
}) {
  const chrome = [...local];
  const android = [...remote];
  const losses = [];
  let chromeChanged = false;
  let androidChanged = false;
  let nextActive = active;
  for (const { key, local: l, remote: r, options } of rows) {
    const choice = choices[key];
    if (!options.includes(choice)) continue;
    // Independently created twins take Android's id, which keeps its active
    // profile and pairs them from now on.
    const id = r?.id ?? l.id;
    if (l && choice !== "both" && l.id !== id && l.id === active)
      nextActive = id;
    if (choice === "link") {
      put(chrome, l.id, { ...l, id });
      chromeChanged = true;
    } else if (choice === "push") {
      if (l) {
        put(android, id, { ...convert(l, r, "android", losses), id });
        if (l.id !== id) {
          put(chrome, l.id, { ...l, id });
          chromeChanged = true;
        }
      } else {
        put(android, id);
        losses.push(`Delete “${r.name}” from Android`);
      }
      androidChanged = true;
    } else if (choice === "pull") {
      if (r) put(chrome, l?.id ?? id, convert(r, l, "chrome", losses));
      else {
        put(chrome, l.id);
        losses.push(`Delete “${l.name}” from Chrome`);
      }
      chromeChanged = true;
    } else {
      const copy = {
        ...r,
        id: l.id === r.id ? newId() : r.id,
        name: freeName(r.name, "Android", [chrome, android]),
      };
      const mine = convert(l, undefined, "android", losses);
      // A shared id stays with Chrome's version. Otherwise Android's version
      // keeps its own id under the new name.
      if (l.id === r.id) {
        put(android, r.id, convert(l, r, "android", losses));
        android.push(copy);
      } else {
        put(android, r.id, copy);
        android.push(mine);
      }
      chrome.push(convert(copy, undefined, "chrome", losses));
      chromeChanged = androidChanged = true;
    }
  }
  if (chromeChanged) assertList(chrome, "chrome");
  if (androidChanged) assertList(android, "android");
  if (!chrome.some((p) => p.id === nextActive)) nextActive = chrome[0].id;
  return {
    local: chrome,
    remote: android,
    active: nextActive,
    chromeChanged,
    androidChanged,
    losses,
  };
}

/** Record every id that now matches and forget ids gone from both sides. */
export function updateBase(local, remote, base = {}) {
  const theirs = new Map(remote.map((p) => [p.id, signature(p)]));
  const next = {};
  for (const id of theirs.keys())
    if (base[id] !== undefined) next[id] = base[id];
  for (const p of local) {
    if (base[p.id] !== undefined) next[p.id] = base[p.id];
    if (theirs.get(p.id) === signature(p)) next[p.id] = theirs.get(p.id);
  }
  return next;
}

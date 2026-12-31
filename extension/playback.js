import { isShortcut, keyEvent } from "./keys.js";

const SEEK_SECONDS = 15;

// The functions below are injected into the page, so each must be self-contained.
// The first two share globalThis.thumbCtrl in the extension's isolated world.

// Finds the best media element in one frame and scores it against other frames.
function findMedia() {
  const media = [];
  (function search(root) {
    for (const el of root.querySelectorAll("*")) {
      if (el instanceof HTMLMediaElement) media.push(el);
      const shadow =
        el.shadowRoot ??
        (el instanceof HTMLElement && el.localName.includes("-")
          ? chrome.dom.openOrClosedShadowRoot(el)
          : null);
      if (shadow) search(shadow);
    }
  })(document);
  const state = (globalThis.thumbCtrl ??= {});
  // Prefer what the user hears, then what they last controlled. Muted autoplay
  // previews must not take over from a paused main player.
  const score = (el) => {
    const visible = el.checkVisibility({
      opacityProperty: true,
      visibilityProperty: true,
    });
    const audible = !el.paused && !el.muted && el.volume > 0;
    const rank = audible
      ? 4
      : el === state.last
        ? 3
        : el.readyState === 0
          ? 0
          : visible
            ? 2
            : 1;
    return [rank, visible ? el.clientWidth * el.clientHeight : 0];
  };
  const [best] = media
    .map((el) => ({ el, score: score(el) }))
    .sort((a, b) => b.score[0] - a.score[0] || b.score[1] - a.score[1]);
  state.found = best?.el;
  return {
    focused: !document.hidden && document.hasFocus(),
    score: best?.score,
  };
}

async function controlMedia(command, seconds, canSetTime) {
  const state = globalThis.thumbCtrl;
  const media = state.found;
  state.last = media;
  switch (command) {
    case "playPause":
      if (!media.paused) {
        media.pause();
        return "Paused";
      }
      // play() stays pending while a slow player loads.
      return Promise.race([
        media.play().then(
          () => "Playing",
          (e) =>
            e.name === "NotAllowedError"
              ? "Chrome blocked playback. Click the page once, then try again"
              : `Play failed: ${e.message}`,
        ),
        new Promise((done) =>
          setTimeout(() => done("Play requested, still loading"), 1000),
        ),
      ]);
    case "stop":
      media.pause();
      if (canSetTime && media.seekable.length)
        media.currentTime = media.seekable.start(0);
      return "Stopped";
    case "mute":
      media.muted = !media.muted;
      return media.muted ? "Muted" : "Unmuted";
    case "volumeUp":
    case "volumeDown":
    case "up":
    case "down": {
      const louder = command === "up" || command === "volumeUp";
      media.volume = Math.max(
        0,
        Math.min(1, Math.round(media.volume * 100 + (louder ? 5 : -5)) / 100),
      );
      if (louder) media.muted = false;
      return `Player volume ${Math.round(media.volume * 100)}%`;
    }
    case "next":
    case "previous": {
      const selector =
        command === "next"
          ? ".ytp-next-button,ytmusic-player-bar .next-button"
          : ".ytp-prev-button,ytmusic-player-bar .previous-button";
      const button = [...document.querySelectorAll(selector)].find(
        (b) =>
          !b.disabled &&
          b.getAttribute("aria-disabled") !== "true" &&
          b.getClientRects().length,
      );
      if (!button) return "Track control unavailable in this player";
      button.click();
      return "Track change requested";
    }
    case "left":
    case "right": {
      const ranges = media.seekable,
        now = media.currentTime;
      for (let i = 0; i < ranges.length; i++) {
        if (now < ranges.start(i) || now > ranges.end(i) + 0.5) continue;
        const target = Math.max(
          ranges.start(i),
          Math.min(
            ranges.end(i),
            now + (command === "right" ? seconds : -seconds),
          ),
        );
        if (Math.abs(target - now) < 0.1) return "At seek limit";
        media.currentTime = target;
        return `Seek requested: ${Math.round(target - now)} s`;
      }
      return "Not seekable here";
    }
  }
}

// Netflix stops with an error if anything but its own player changes the time.
// Runs in the page's world, where that player is reachable.
function seekNetflix(seconds) {
  const api = window.netflix?.appContext?.state?.playerApp?.getAPI?.();
  const players = api?.videoPlayer;
  const ids = players?.getAllPlayerSessionIds() ?? [];
  const id = ids.find((id) => id.startsWith("watch")) ?? ids[0];
  if (!id) return "No Netflix player found";
  const player = players.getVideoPlayerBySessionId(id);
  // The clock lags behind a seek, so add rapid taps to the previous target.
  const last = window.thumbCtrlSeek;
  const recent = last?.id === id && performance.now() - last.at < 1500;
  const now = recent ? last.target : player.getCurrentTime();
  const target = Math.max(
    0,
    Math.min(player.getDuration(), now + seconds * 1000),
  );
  window.thumbCtrlSeek = { id, target, at: performance.now() };
  player.seek(target);
  return `Seek requested: ${Math.round((target - now) / 1000)} s`;
}

function findFocus() {
  const active = document.activeElement;
  return {
    focused: !document.hidden && document.hasFocus(),
    // The focus is in a nested frame, which reports itself.
    nested:
      active instanceof HTMLIFrameElement || active instanceof HTMLFrameElement,
  };
}

// Dispatches where a real key press would go. Pages can tell it's simulated.
function pressKey(init) {
  let target = document.activeElement ?? document.body ?? document;
  for (;;) {
    const root =
      target.shadowRoot ??
      (target instanceof HTMLElement
        ? chrome.dom.openOrClosedShadowRoot(target)
        : null);
    if (!root?.activeElement) break;
    target = root.activeElement;
  }
  const fire = (type, extra) =>
    target.dispatchEvent(
      new KeyboardEvent(type, {
        ...init,
        which: init.keyCode,
        ...extra,
        bubbles: true,
        cancelable: true,
        composed: true,
        view: window,
      }),
    );
  let handled = !fire("keydown");
  const types = init.key.length === 1 || init.key === "Enter";
  if (!handled && types && !init.ctrlKey && !init.altKey && !init.metaKey) {
    const charCode = init.key === "Enter" ? 13 : init.key.charCodeAt(0);
    handled = !fire("keypress", {
      charCode,
      keyCode: charCode,
      which: charCode,
    });
  }
  handled = !fire("keyup") || handled;
  return handled
    ? "Key handled by the page"
    : "Key sent, but the page may have ignored it";
}

export async function dispatch(command) {
  const [tab] = await chrome.tabs.query({
    active: true,
    lastFocusedWindow: true,
  });
  if (!/^(https?|file):/.test(tab?.url))
    return "Focus a tab or web app that’s playing something";
  const run = async (target, func, args = [], world = "ISOLATED") =>
    chrome.scripting.executeScript({
      target: { tabId: tab.id, ...target },
      func,
      args,
      world,
      // Don't wait for slow embedded frames to finish loading.
      injectImmediately: true,
    });
  if (isShortcut(command)) {
    const frames = await run({ allFrames: true }, findFocus);
    const frame = frames.find((f) => f.result?.focused && !f.result.nested);
    if (!frame) return "Page is not focused";
    const [reply] = await run({ frameIds: [frame.frameId] }, pressKey, [
      keyEvent(command),
    ]);
    return reply?.result ?? "No response from the page";
  }
  const frames = await run({ allFrames: true }, findMedia);
  if (!frames.find((f) => f.frameId === 0)?.result?.focused)
    return "Player window is not focused";
  const [best] = frames
    .filter((f) => f.result?.score)
    .sort(
      ({ result: a }, { result: b }) =>
        b.score[0] - a.score[0] || b.score[1] - a.score[1],
    );
  if (!best) return "No player found in this tab";
  const netflix = new URL(tab.url).hostname === "www.netflix.com";
  const seek = { left: -SEEK_SECONDS, right: SEEK_SECONDS }[command];
  const [reply] =
    netflix && seek
      ? await run({ frameIds: [0] }, seekNetflix, [seek], "MAIN")
      : await run({ frameIds: [best.frameId] }, controlMedia, [
          command,
          SEEK_SECONDS,
          !netflix,
        ]);
  return reply?.result ?? "No player response";
}

// Injected in Chrome's isolated world, including installed web app windows.
async function controlVideo(command) {
  if (document.hidden || !document.hasFocus())
    return "Player window is not focused";
  const videos = [...document.querySelectorAll("video")].filter(
    (v) =>
      v.readyState >= 1 &&
      v.checkVisibility({ opacityProperty: true, visibilityProperty: true }),
  );
  const area = (v) => v.clientWidth * v.clientHeight;
  const video = videos.sort((a, b) => area(b) - area(a))[0];
  if (!video) return "No visible player found";
  switch (command) {
    case "playPause":
      if (!video.paused) {
        video.pause();
        return "Paused";
      }
      try {
        await video.play();
        return "Playing";
      } catch (e) {
        return `Play failed: ${e.message}`;
      }
    case "stop":
      video.pause();
      if (video.seekable.length) video.currentTime = video.seekable.start(0);
      return "Stopped";
    case "mute":
      video.muted = !video.muted;
      return video.muted ? "Muted" : "Unmuted";
    case "volumeUp":
    case "volumeDown":
    case "up":
    case "down": {
      const louder = command === "up" || command === "volumeUp";
      video.volume = Math.max(
        0,
        Math.min(1, Math.round(video.volume * 100 + (louder ? 5 : -5)) / 100),
      );
      if (louder) video.muted = false;
      return `Player volume ${Math.round(video.volume * 100)}%`;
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
      const ranges = video.seekable,
        now = video.currentTime;
      for (let i = 0; i < ranges.length; i++) {
        if (now < ranges.start(i) || now > ranges.end(i) + 0.5) continue;
        const target = Math.max(
          ranges.start(i),
          Math.min(ranges.end(i), now + (command === "right" ? 15 : -15)),
        );
        if (Math.abs(target - now) < 0.1) return "At seek limit";
        video.currentTime = target;
        return `Seek requested: ${Math.round(target - now)} s`;
      }
      return "Not seekable here";
    }
  }
}
export async function dispatch(command) {
  const [tab] = await chrome.tabs.query({
    active: true,
    lastFocusedWindow: true,
  });
  if (!/^https:\/\/(tv|www|music)\.youtube\.com\//.test(tab?.url))
    return "Focus YouTube TV, YouTube or YouTube Music first";
  const [frame] = await chrome.scripting.executeScript({
    target: { tabId: tab.id },
    func: controlVideo,
    args: [command],
  });
  return frame?.result ?? "No player response";
}

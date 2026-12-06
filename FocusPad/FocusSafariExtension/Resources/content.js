// Tracks true foreground visibility OR actively playing media (<video>/<audio>).
// Stops the instant the tab backgrounds without playing media, eliminating Screen Time ghost tabs.
(() => {
  if (window.top !== window) return;
  const proto = window.location.protocol;
  if (proto !== 'http:' && proto !== 'https:') return;

  let activeStart = null;
  let sawAudio = false;

  function isMediaPlaying() {
    const els = document.querySelectorAll('video, audio');
    for (const el of els) {
      if (!el.paused && !el.ended && el.readyState >= 2) return true;
    }
    return false;
  }

  function flushSegment(now) {
    if (activeStart == null) return;
    const dur = now - activeStart;
    const startMs = activeStart;
    const audio = sawAudio;
    activeStart = null;
    sawAudio = false;
    if (dur < 30000) return;
    const url = window.location.href;
    const title = (document.title || '').trim();
    const host = (window.location.hostname || '').replace(/^www\./, '');
    browser.runtime.sendMessage({
      type: 'webSegment',
      entry: {
        id: `${Math.floor(startMs / 1000)}-${host}`,
        url,
        title,
        host,
        startMs,
        endMs: now,
        audio,
      },
    }).catch(() => {});
  }

  function tick() {
    const now = Date.now();
    const visible = document.visibilityState === 'visible';
    const playing = isMediaPlaying();
    if (visible || playing) {
      if (activeStart == null) activeStart = now;
      if (playing) sawAudio = true;
      // Checkpoint every 5 minutes so long YouTube/reading stretches are never lost on suspension.
      if (now - activeStart >= 5 * 60 * 1000) {
        flushSegment(now);
        activeStart = now;
        sawAudio = playing;
      }
    } else {
      flushSegment(now);
    }
  }

  tick();
  setInterval(tick, 10000);
  document.addEventListener('visibilitychange', tick);
  window.addEventListener('pagehide', () => flushSegment(Date.now()));
})();

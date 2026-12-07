importScripts('dark-fixes.js');

// Talks to Focus.app's BrowserBridge on 127.0.0.1:47821.
// MV3 workers are killed after ~30s idle, so every bit of state lives in
// chrome.storage (session = until Chrome quits, local = durable event queue).

const API = 'http://127.0.0.1:47821';
const BLOCK_PAGE = chrome.runtime.getURL('blocked.html');
const STATE_TTL_MS = 5_000;
// Keep the last known state through brief app restarts (e.g. ./deploy.sh).
const STALE_MS = 3 * 60_000;
const IDLE_SECS = 120;
const CHECKPOINT_MS = 60_000;
const BYPASS_MS = 5 * 60_000;
const RULE_ID = 1;
const YOUTUBE_DEFAULT = {
  mode: 'focus',
  hideHome: true,
  hideRelated: true,
  hideShorts: true,
  hideEndScreens: true,
  disableAutoplay: true,
  hideComments: false,
  filter: 'manual',
  blockRecommendations: 'off',
};

const local = chrome.storage.local;
const session = chrome.storage.session;

let chain = Promise.resolve();
function serial(fn) {
  const run = chain.then(fn);
  chain = run.catch(() => {});
  return run;
}

function domainOf(url) {
  try {
    const u = new URL(url);
    if (u.protocol !== 'http:' && u.protocol !== 'https:') return null;
    if (u.hostname === '127.0.0.1' || u.hostname === 'localhost') return null;
    return u.hostname.replace(/^www\./, '');
  } catch {
    return null;
  }
}

const matches = (host, d) => host === d || host.endsWith('.' + d);

// MARK: - State from the app

async function refreshState(force = false) {
  const { state, fetchedAt = 0, lastOk = 0 } = await session.get(['state', 'fetchedAt', 'lastOk']);
  if (!force && state && Date.now() - fetchedAt < STATE_TTL_MS) return state;

  let next;
  let ok = lastOk;
  const asked = Date.now();
  try {
    const r = await fetch(API + '/state', { cache: 'no-store', signal: AbortSignal.timeout(3000) });
    next = { ...(await r.json()), connected: true };
    ok = Date.now();
    if (next.darkPages && !darkWatching) await takeAppDark(next.darkPages, asked);
  } catch {
    next = state && Date.now() - lastOk < STALE_MS
      ? { ...state, connected: false }
      : { blocking: false, domains: [], label: '', bypassAllowed: true, connected: false };
  }
  await session.set({ state: next, fetchedAt: Date.now(), lastOk: ok });
  await applyRules(next);
  await syncYouTube(next);
  await syncDark();
  return next;
}

async function applyRules(state) {
  return serial(async () => {
    const now = Date.now();
    let { bypass = {}, ruleSig = null } = await session.get(['bypass', 'ruleSig']);
    if (!state.blocking || !state.bypassAllowed) bypass = {};
    for (const d of Object.keys(bypass)) if (bypass[d] <= now) delete bypass[d];
    await session.set({ bypass });

    const domains = state.blocking ? (state.domains || []).filter((d) => !bypass[d]) : [];
    const sig = [...domains].sort().join(',');
    if (sig === ruleSig) return;

    const existing = await chrome.declarativeNetRequest.getDynamicRules();
    await chrome.declarativeNetRequest.updateDynamicRules({
      removeRuleIds: existing.map((r) => r.id),
      addRules: domains.length
        ? [{
            id: RULE_ID,
            priority: 1,
            action: { type: 'redirect', redirect: { regexSubstitution: BLOCK_PAGE + '#\\0' } },
            condition: { regexFilter: '^.*$', requestDomains: domains, resourceTypes: ['main_frame'] },
          }]
        : [],
    });
    await session.set({ ruleSig: sig });

    const before = new Set(ruleSig ? ruleSig.split(',') : []);
    const added = domains.filter((d) => !before.has(d));
    if (added.length) await sweep(added);
  });
}

// Tabs already open on a newly blocked site get covered too, but that isn't
// an attempt, so the block page is told not to count it.
async function sweep(domains) {
  for (const tab of await chrome.tabs.query({})) {
    const host = tab.url && domainOf(tab.url);
    if (host && domains.some((d) => matches(host, d))) {
      chrome.tabs.update(tab.id, { url: BLOCK_PAGE + '?auto=1#' + tab.url }).catch(() => {});
    }
  }
}

function isBlocked(url, state) {
  const host = domainOf(url);
  return !!(host && state.blocking && (state.domains || []).some((d) => matches(host, d)));
}

// MARK: - YouTube focus

function normalizeYouTube(value = {}) {
  const mode = ['off', 'focus', 'always'].includes(value.mode) ? value.mode : YOUTUBE_DEFAULT.mode;
  const filter = ['off', 'manual', 'focus', 'always'].includes(value.filter) ? value.filter : YOUTUBE_DEFAULT.filter;
  const block = value.blockRecommendations;
  const blockRecommendations = block === 'focus' || block === 'always' || (Number.isSafeInteger(block) && block > Date.now()) ? block : 'off';
  const result = { ...YOUTUBE_DEFAULT, mode, filter, blockRecommendations };
  for (const key of Object.keys(YOUTUBE_DEFAULT)) {
    if (typeof YOUTUBE_DEFAULT[key] === 'boolean' && typeof value[key] === 'boolean') result[key] = value[key];
  }
  return result;
}

function isYouTubeActive(settings, state) {
  if (settings.mode === 'always') return true;
  if (settings.mode !== 'focus') return false;
  return !!(state?.isFocus ?? state?.blocking);
}

function isYouTubeFilterActive(settings, state) {
  if (settings.filter === 'always' || settings.filter === 'manual') return true;
  if (settings.filter !== 'focus') return false;
  return !!(state?.isFocus ?? state?.blocking);
}

async function syncYouTube(state, force = false) {
  const stored = await local.get('youtubeFocus');
  const settings = normalizeYouTube(stored.youtubeFocus);
  const active = isYouTubeActive(settings, state);
  const block = settings.blockRecommendations;
  const blocked = typeof block === 'number' || isYouTubeActive({ mode: block }, state);
  const filter = !blocked && isYouTubeFilterActive(settings, state);
  const old = await session.get(['youtubeFocusActive', 'youtubeFilterActive', 'youtubeRecommendationsBlocked']);
  const changed = old.youtubeFocusActive !== active || old.youtubeFilterActive !== filter || old.youtubeRecommendationsBlocked !== blocked;
  if (changed) await session.set({ youtubeFocusActive: active, youtubeFilterActive: filter, youtubeRecommendationsBlocked: blocked });
  const result = { settings, active, filter, blocked };
  if (force || changed) {
    const tabs = await chrome.tabs.query({ url: ['*://www.youtube.com/*', '*://m.youtube.com/*'] });
    await Promise.all(tabs.map((tab) => chrome.tabs.sendMessage(tab.id, {
      type: 'youtubeFocusChanged', ...result,
    }).catch(() => {})));
  }
  return result;
}

// The app labels each video (its cache, the user's channel rules, then the
// on-device model); content scripts can't reach it because the bridge only
// accepts the extension's origin.
async function classifyVideos(videos, page, judge) {
  try {
    const r = await fetch(API + '/youtube', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ videos: (videos || []).slice(0, 60), page, judge }),
      signal: AbortSignal.timeout(60_000),
    });
    if (!r.ok) return null;
    return (await r.json()).verdicts || {};
  } catch { return null; }
}

async function setYouTubeChannel(channel, allow) {
  try {
    const r = await fetch(API + '/youtube/channel', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ channel, allow }), signal: AbortSignal.timeout(5_000),
    });
    return { ok: r.ok };
  } catch { return { ok: false }; }
}

async function setYouTubeVideo(video, keep) {
  try {
    const r = await fetch(API + '/youtube/video', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ id: String(video.id || ''), title: String(video.title || ''), channel: String(video.channel || ''), keep }),
      signal: AbortSignal.timeout(5_000),
    });
    return { ok: r.ok };
  } catch { return { ok: false }; }
}

async function logYouTube(events) {
  try {
    const r = await fetch(API + '/youtube/log', {
      method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ events: (events || []).slice(0, 500) }), signal: AbortSignal.timeout(5_000),
    });
    return { ok: r.ok };
  } catch { return { ok: false }; }
}

// 11/10: the user paused the AI filter to hide videos by hand for a few days, so a model can
// learn from what they hid. Moves an existing setting over once; later choices stick.
async function switchToHidingByHand() {
  const { youtubeFocus, ytByHandSince } = await local.get(['youtubeFocus', 'ytByHandSince']);
  if (ytByHandSince) return;
  await local.set({ ytByHandSince: Date.now() });
  if (youtubeFocus && youtubeFocus.filter !== 'off') await setYouTube({ ...youtubeFocus, filter: 'manual' });
}
switchToHidingByHand().catch(() => {});

async function setYouTube(value) {
  const settings = normalizeYouTube(value);
  await local.set({ youtubeFocus: settings });
  if (typeof settings.blockRecommendations === 'number') {
    await chrome.alarms.create('youtubeBlockEnd', { when: settings.blockRecommendations });
  } else {
    await chrome.alarms.clear('youtubeBlockEnd');
  }
  const stored = await session.get('state');
  return syncYouTube(stored.state, true);
}

// MARK: - Dark pages

// The app's setting is kept in local storage and the schedule runs here, so
// pages keep following it while Focus is quit. dark.js reads `dark`/`darkNight`.
const DARK_SCRIPT = {
  id: 'dark',
  js: ['dark-pre.js', 'vendor/darkreader.js', 'dark.js'],
  matches: ['<all_urls>'],
  allFrames: true,
  runAt: 'document_start',
};

const sameDark = (a, b) => !!a && !!b && ['mode', 'from', 'to', 'brightness', 'contrast'].every((key) => a[key] === b[key]);

// The popup and Focus's Settings both edit it. A popup edit wins until the app
// has it (`darkPending`), so a /state read that raced the edit can't undo it.
async function takeAppDark(dark, asked) {
  await writeDark(async () => {
    const { dark: old, darkPending = false, darkEditedAt = 0 } = await local.get(['dark', 'darkPending', 'darkEditedAt']);
    if (darkPending || asked < darkEditedAt) return;
    if (!sameDark(old, dark)) await local.set({ dark, darkNight: inHours(dark.from, dark.to) });
  });
  void pushDark();
}

let darkWrites = Promise.resolve();
function writeDark(fn) {
  const next = darkWrites.then(fn);
  darkWrites = next.catch(() => {});
  return next;
}

async function setDark(dark) {
  const d = {
    mode: ['off', 'night', 'system', 'always'].includes(dark.mode) ? dark.mode : 'night',
    from: clampInt(dark.from, 0, 1439),
    to: clampInt(dark.to, 0, 1439),
    brightness: clampInt(dark.brightness, 50, 150),
    contrast: clampInt(dark.contrast, 50, 150),
  };
  await writeDark(async () => {
    const { darkAppRevision = null } = await local.get('darkAppRevision');
    await local.set({ dark: d, darkNight: inHours(d.from, d.to), darkPending: true, darkBaseRevision: darkAppRevision, darkEditID: crypto.randomUUID(), darkEditedAt: Date.now() });
  });
  await syncDark();
  void pushDark();
}

const clampInt = (v, lo, hi) => Math.min(hi, Math.max(lo, Math.round(Number(v) || 0)));

let pushingDark = null;
function pushDark() {
  if (pushingDark) return pushingDark;
  pushingDark = (async () => {
    while (true) {
      const { dark, darkPending, darkEditID, darkBaseRevision } = await local.get(['dark', 'darkPending', 'darkEditID', 'darkBaseRevision']);
      if (!dark || !darkPending) return;
      try {
        const r = await fetch(API + '/dark', {
          method: 'POST', headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({ ...dark, baseRevision: darkBaseRevision }),
          signal: AbortSignal.timeout(3000),
        });
        if (!r.ok && r.status !== 409) return;
        const update = await r.json();
        await writeDark(async () => {
          const current = await local.get('darkEditID');
          if (current.darkEditID !== darkEditID) {
            if (r.ok && update.revision) await local.set({ darkBaseRevision: update.revision, darkAppRevision: update.revision });
            return;
          }
          await local.set({ dark: update.dark || dark, darkNight: inHours((update.dark || dark).from, (update.dark || dark).to), darkPending: false,
            darkBaseRevision: update.revision || null, darkAppRevision: update.revision || null, darkEditedAt: Date.now() });
        });
      } catch { return; }
    }
  })().finally(() => { pushingDark = null; });
  return pushingDark;
}

let darkWatching = false;
let darkWatchRetry;
async function watchDark() {
  if (darkWatching) return;
  clearTimeout(darkWatchRetry);
  darkWatching = true;
  try {
    let revision = '';
    while (true) {
      const r = await fetch(API + '/dark?since=' + encodeURIComponent(revision), {
        cache: 'no-store', signal: AbortSignal.timeout(25000),
      });
      if (!r.ok) throw new Error('Dark settings unavailable');
      const update = await r.json();
      if (!update.dark || !update.revision) throw new Error('Missing dark settings');
      revision = update.revision;
      await writeDark(async () => {
        const { darkPending, darkEditedAt = 0, dark: old } = await local.get(['darkPending', 'darkEditedAt', 'dark']);
        if (darkPending) return;
        if (!sameDark(old, update.dark)) {
          await local.set({ dark: update.dark, darkNight: inHours(update.dark.from, update.dark.to), darkAppRevision: revision, darkEditedAt: Math.max(Date.now(), darkEditedAt) });
        } else await local.set({ darkAppRevision: revision });
      });
      await syncDark();
      void pushDark();
    }
  } catch {
    darkWatching = false;
    darkWatchRetry = setTimeout(watchDark, 5000);
  }
}

function inHours(from, to) {
  const d = new Date();
  const m = d.getHours() * 60 + d.getMinutes();
  return from <= to ? m >= from && m < to : m >= from || m < to;
}

let darkChain = Promise.resolve();
function syncDark(ensureOpen = false) {
  const next = darkChain.then(async () => {
    const { dark = null, darkNight = null } = await local.get(['dark', 'darkNight']);
    const night = !!dark && inHours(dark.from, dark.to);
    if (night !== darkNight) await local.set({ darkNight: night });
    if (dark?.mode === 'night') {
      const nextTime = (minutes) => {
        const date = new Date();
        date.setHours(Math.floor(minutes / 60), minutes % 60, 0, 0);
        if (date.getTime() <= Date.now()) date.setDate(date.getDate() + 1);
        return date.getTime();
      };
      const when = Math.min(nextTime(dark.from), nextTime(dark.to));
      const alarm = await chrome.alarms.get('darkBoundary');
      if (!alarm || alarm.scheduledTime !== when) await chrome.alarms.create('darkBoundary', { when });
    } else await chrome.alarms.clear('darkBoundary');

    const want = !!dark && dark.mode !== 'off';
    const have = (await chrome.scripting.getRegisteredContentScripts({ ids: [DARK_SCRIPT.id] })).length > 0;
    if (want && (!have || ensureOpen)) {
      if (!have) await chrome.scripting.registerContentScripts([DARK_SCRIPT]);
      const tabs = await chrome.tabs.query({ url: ['http://*/*', 'https://*/*'] });
      await Promise.all(tabs.filter((t) => t.active).map((t) => injectDark(t.id)));
      for (const tab of tabs.filter((t) => !t.active)) void injectDark(tab.id);
    } else if (!want && have) {
      await chrome.scripting.unregisterContentScripts({ ids: [DARK_SCRIPT.id] });
    }
  });
  darkChain = next.catch(() => {});
  return darkChain;
}

// Open tabs only; a second copy of darkreader.js would orphan the first.
async function injectDark(tabId) {
  try {
    const found = await chrome.scripting.executeScript({
      target: { tabId, allFrames: true },
      func: () => !!globalThis.focusDarkLoaded,
    });
    const frameIds = found.filter((f) => !f.result).map((f) => f.frameId);
    if (frameIds.length) {
      await chrome.scripting.executeScript({ target: { tabId, frameIds }, world: 'MAIN', files: ['vendor/darkreader-proxy.js'] });
      await chrome.scripting.executeScript({ target: { tabId, frameIds }, files: DARK_SCRIPT.js });
    }
  } catch {}
}

// Dark Reader reads cross-origin stylesheets and images to recolor them; a
// content script can't (page CORS), the worker can.
const failedDarkFetches = new Map();
const activeDarkFetches = new Map();
async function darkFetch(url) {
  if ((failedDarkFetches.get(url) || 0) > Date.now()) return { ok: false };
  if (activeDarkFetches.has(url)) return activeDarkFetches.get(url);
  const request = fetchDarkResource(url).then((result) => {
    if (!result.ok) {
      if (failedDarkFetches.size >= 128) failedDarkFetches.delete(failedDarkFetches.keys().next().value);
      failedDarkFetches.set(url, Date.now() + 60_000);
    } else failedDarkFetches.delete(url);
    return result;
  }).finally(() => activeDarkFetches.delete(url));
  activeDarkFetches.set(url, request);
  return request;
}

async function fetchDarkResource(url) {
  if (!/^https?:/.test(url)) return { ok: false };
  try {
    const r = await fetch(url, { cache: 'force-cache', credentials: 'omit', signal: AbortSignal.timeout(15000) });
    if (!r.ok) return { ok: false };
    const type = r.headers.get('content-type') || '';
    const buf = new Uint8Array(await r.arrayBuffer());
    if (buf.length > 8 << 20) return { ok: false };
    if (/^text\/|css|svg|xml|json|javascript/.test(type)) return { ok: true, type, text: new TextDecoder().decode(buf) };
    let bin = '';
    for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
    return { ok: true, type, b64: btoa(bin) };
  } catch {
    return { ok: false };
  }
}

// MARK: - Event queue

async function enqueue(event) {
  await serial(async () => {
    const { queue = [] } = await local.get('queue');
    queue.push({ eid: crypto.randomUUID(), ...event });
    if (queue.length > 5000) queue.splice(0, queue.length - 5000);
    await local.set({ queue });
  });
  return flush();
}

function flush() {
  return serial(async () => {
    const { queue = [] } = await local.get('queue');
    if (!queue.length) return;
    const batch = queue.slice(0, 500);
    try {
      const r = await fetch(API + '/events', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ events: batch }),
        signal: AbortSignal.timeout(5000),
      });
      if (!r.ok) return;
    } catch {
      return;
    }
    const sent = new Set(batch.map((e) => e.eid));
    const { queue: latest = [] } = await local.get('queue');
    await local.set({ queue: latest.filter((e) => !sent.has(e.eid)) });
  });
}

// MARK: - Read later

// Pages go to Focus's own reading list (Sources/ReaderStore.swift); if the app is
// down the save waits here and goes on the next tick.
async function postReadLater(item) {
  const r = await fetch(API + '/reader', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(item),
    signal: AbortSignal.timeout(25000),
  });
  if (!r.ok) throw new Error('reader ' + r.status);
  return r.json();
}

function metaContent(html, names) {
  for (const n of names) {
    const tag = html.match(new RegExp(`<meta[^>]+(?:name|property)=["']${n}["'][^>]*>`, 'i'));
    const c = tag && tag[0].match(/content=["']([^"']+)["']/i);
    if (c) return c[1].trim();
  }
  return '';
}

function decodeEntities(s) {
  return s.replace(/&amp;/g, '&').replace(/&quot;/g, '"').replace(/&#0?39;|&apos;/g, "'")
    .replace(/&lt;/g, '<').replace(/&gt;/g, '>');
}

// The blocked page never loaded, so fetch it here with the user's cookies (the
// block rule only covers main_frame), so paywalled sites come with their text.
async function pageForReader(url) {
  try {
    const r = await fetch(url, { credentials: 'include', signal: AbortSignal.timeout(10000) });
    if (!r.ok || !/html/.test(r.headers.get('content-type') || '')) return {};
    const html = await r.text();
    if (html.length > 2_000_000) return {};
    let author = metaContent(html, ['author', 'article:author', 'parsely-author', 'sailthru.author', 'dc.creator']);
    if (!author || /^https?:/.test(author)) {
      const ld = html.match(/"author"\s*:\s*(?:\[\s*)?\{[^}]*?"name"\s*:\s*"([^"]+)"/);
      author = ld ? ld[1] : '';
    }
    const title = metaContent(html, ['og:title', 'twitter:title']) || (html.match(/<title[^>]*>([^<]*)/i) || [])[1] || '';
    return { html, author: decodeEntities(author), title: decodeEntities(title.trim()) };
  } catch {
    return {};
  }
}

async function readLater(url, source = 'blocked', live = null) {
  const page = live || await pageForReader(url);
  const item = { url, title: page.title || '', author: page.author || '', html: page.html || '', source,
    selection: page.selection || '' };
  try {
    return await postReadLater(item);
  } catch {
    await serial(async () => {
      const { readerQueue = [] } = await local.get('readerQueue');
      if (!readerQueue.some((q) => q.url === url)) readerQueue.push({ ...item, html: '' });
      await local.set({ readerQueue: readerQueue.slice(-500) });
    });
    return { status: 'queued', reason: 'Focus isn\'t running; it goes to your reading list when Focus is back.' };
  }
}

// The open tab's DOM as the user sees it (signed in, scripts already run).
async function livePage(tab) {
  try {
    const [res] = await chrome.scripting.executeScript({
      target: { tabId: tab.id },
      func: () => {
        const m = (n) => document.querySelector(`meta[name="${n}"], meta[property="${n}"]`)?.content || '';
        return { html: document.documentElement.outerHTML, title: m('og:title') || document.title, author: m('author') || m('article:author'),
          selection: String(getSelection() || '').trim().slice(0, 4000) };
      },
    });
    const page = res && res.result;
    if (page && page.html && page.html.length < 4_000_000) return page;
  } catch {}
  return null;
}

async function saveTab(tab, selection = '') {
  if (!tab || !/^https?:/.test(tab.url || '')) return { status: 'error', error: 'Only web pages can be saved.' };
  const live = await livePage(tab) || { title: tab.title || '' };
  if (selection) live.selection = selection.trim().slice(0, 4000);
  const res = await readLater(tab.url, 'extension', live);
  announceSave(tab.id, res);
  return res;
}

async function saveLink(url, tabId) {
  const res = await readLater(url, 'extension');
  announceSave(tabId, res, 'Link saved');
  return res;
}

function saveMessage(res, saved = 'Saved') {
  if (!res || res.status === 'error') return (res && res.error) || 'Couldn\'t save this page';
  if (res.status === 'queued') return 'Focus isn\'t running. Saved once it\'s back.';
  if (res.highlighted) return res.already ? 'Highlight added' : saved + ' with your highlight';
  return res.already ? 'Already in your reading list' : saved + ' to your reading list';
}

// The toolbar badge is invisible unless the extension is pinned, so every save
// also says so on the page itself.
function announceSave(tabId, res, saved) {
  const ok = !!res && res.status !== 'error';
  flashBadge(tabId, ok);
  if (tabId == null) return;
  chrome.scripting.executeScript({
    target: { tabId },
    args: [saveMessage(res, saved), ok, ok && res.status !== 'queued'],
    func: (text, ok, canOpen) => {
      document.getElementById('focus-save-toast')?.remove();
      const host = document.createElement('div');
      host.id = 'focus-save-toast';
      host.style.cssText = 'all: initial; position: fixed; top: 16px; right: 16px; z-index: 2147483647;';
      const root = host.attachShadow({ mode: 'closed' });
      const box = document.createElement('div');
      box.style.cssText = 'display: flex; align-items: center; gap: 10px; padding: 10px 14px; border-radius: 12px;'
        + 'background: #1d1d1f; color: #f5f5f7; font: 500 13px/1.3 -apple-system, BlinkMacSystemFont, sans-serif;'
        + 'box-shadow: 0 6px 24px rgba(0,0,0,.28); transition: opacity .25s, transform .25s; opacity: 0; transform: translateY(-6px);';
      const dot = document.createElement('span');
      dot.textContent = ok ? '✓' : '!';
      dot.style.cssText = `color: ${ok ? '#34c759' : '#ff9f0a'}; font-weight: 700;`;
      const label = document.createElement('span');
      label.textContent = text;
      box.append(dot, label);
      if (canOpen) {
        const open = document.createElement('button');
        open.textContent = 'Open';
        open.style.cssText = 'all: unset; cursor: pointer; padding: 3px 9px; border-radius: 7px; background: rgba(255,255,255,.14); font: 600 12px -apple-system, sans-serif; color: #f5f5f7;';
        open.addEventListener('click', () => {
          const message = { type: 'readerOpen', url: location.href };
          if (globalThis.focusRuntime) globalThis.focusRuntime.send(message); else chrome.runtime.sendMessage(message);
          host.remove();
        });
        box.append(open);
      }
      root.append(box);
      (document.body || document.documentElement).append(host);
      requestAnimationFrame(() => { box.style.opacity = '1'; box.style.transform = 'none'; });
      setTimeout(() => { box.style.opacity = '0'; setTimeout(() => host.remove(), 300); }, 3500);
    },
  }).catch(() => {});
}

async function readerCall(path, url = '') {
  try {
    const r = await fetch(API + '/reader/' + path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ url }),
      signal: AbortSignal.timeout(4000),
    });
    return r.ok ? { connected: true, ...(await r.json()) } : { connected: false };
  } catch {
    return { connected: false };
  }
}

function flashBadge(tabId, ok) {
  if (tabId == null) return;
  chrome.action.setBadgeBackgroundColor({ color: ok ? '#34c759' : '#ff3b30', tabId }).catch(() => {});
  chrome.action.setBadgeText({ text: ok ? '✓' : '!', tabId }).catch(() => {});
  setTimeout(() => chrome.action.setBadgeText({ text: '', tabId }).catch(() => {}), 2500);
}

function ensureMenus() {
  chrome.contextMenus?.removeAll(() => {
    chrome.contextMenus.create({ id: 'save-page', title: 'Save page to reading list', contexts: ['page'] });
    chrome.contextMenus.create({ id: 'save-link', title: 'Save link to reading list', contexts: ['link'] });
    chrome.contextMenus.create({ id: 'save-selection', title: 'Save page with this highlight', contexts: ['selection'] });
    chrome.contextMenus.create({ id: 'archive-page', title: 'Save page via archive.today (no ads, no paywall)', contexts: ['page'] });
    chrome.contextMenus.create({ id: 'archive-link', title: 'Save link via archive.today', contexts: ['link'] });
  });
}

chrome.contextMenus?.onClicked.addListener((info, tab) => {
  if (info.menuItemId === 'save-link' && info.linkUrl) saveLink(info.linkUrl, tab && tab.id);
  else if (info.menuItemId === 'save-selection' && tab) saveTab(tab, info.selectionText || '');
  else if (info.menuItemId === 'save-page' && tab) saveTab(tab);
  else if (info.menuItemId === 'archive-page' && tab) saveViaArchive(tab.url, tab);
  else if (info.menuItemId === 'archive-link' && info.linkUrl) saveViaArchive(info.linkUrl, tab);
});

chrome.commands?.onCommand.addListener(async (command, tab) => {
  if (command !== 'save-page') return;
  const t = tab || (await chrome.tabs.query({ active: true, currentWindow: true }))[0];
  saveTab(t);
});

// MARK: - Save via archive.today

// archive.today serves a static copy without scripts, ads or most paywalls. Its
// pages can't be fetched from here (it answers automated requests with a
// CAPTCHA), so the copy opens in a real tab next to the page: if archive.today
// asks for a CAPTCHA the user solves it there, and once the snapshot page loads
// its article is saved under the original URL and the tab closes.
const ARCHIVE = 'https://archive.ph';
const ARCHIVE_HOST = /^https:\/\/archive\.(ph|is|today|li|md|vn|fo)\//;
const ARCHIVE_TIMEOUT_MS = 10 * 60 * 1000;

async function archiveJobs() {
  const { archiveJobs: jobs = {} } = await session.get('archiveJobs');
  return jobs;
}

async function setArchiveJob(tabId, job) {
  await serial(async () => {
    const jobs = await archiveJobs();
    if (job) jobs[tabId] = job; else delete jobs[tabId];
    await session.set({ archiveJobs: jobs });
  });
}

async function saveViaArchive(url, fromTab) {
  if (!/^https?:/.test(url || '') || ARCHIVE_HOST.test(url)) {
    announceSave(fromTab && fromTab.id, { status: 'error', error: 'Only web pages can go through archive.today.' });
    return { status: 'error', error: 'Only web pages can go through archive.today.' };
  }
  const tab = await chrome.tabs.create({
    url: `${ARCHIVE}/newest/${url}`,
    active: true,
    ...(fromTab ? { index: fromTab.index + 1, openerTabId: fromTab.id, windowId: fromTab.windowId } : {}),
  });
  await setArchiveJob(tab.id, { url, from: fromTab ? fromTab.id : null, phase: 'newest', started: Date.now() });
  return { status: 'started' };
}

async function archivePageInfo(tabId) {
  try {
    const [res] = await chrome.scripting.executeScript({
      target: { tabId },
      func: () => {
        const captcha = !!document.querySelector('.g-recaptcha, .h-captcha, .cf-turnstile, [data-sitekey], iframe[src*="captcha"], iframe[src*="challenges.cloudflare"], #captcha, form[action*="captcha"]')
          || /just a moment|verify you are human|captcha/i.test(document.title);
        const content = document.getElementById('CONTENT');
        if (!content) return { captcha };
        // The snapshot's own header (archive.today's toolbar) sits outside #CONTENT.
        // Links and images become absolute so they still work under the original URL.
        const copy = content.cloneNode(true);
        const live = content.querySelectorAll('img, a, source');
        copy.querySelectorAll('img, a, source').forEach((el, i) => {
          const src = live[i];
          if (el.hasAttribute('src')) el.setAttribute('src', src.src);
          if (el.hasAttribute('href')) el.setAttribute('href', src.href);
          el.removeAttribute('srcset');
        });
        copy.querySelectorAll('script, iframe, noscript').forEach((el) => el.remove());
        const title = (document.title || '').replace(/\s*[|–-]\s*archive\.\w+\s*$/i, '').trim();
        return { captcha, title, html: `<!doctype html><html><head><title>${title.replace(/</g, '&lt;')}</title></head><body>${copy.innerHTML}</body></html>` };
      },
    });
    return (res && res.result) || {};
  } catch {
    return {};
  }
}

async function finishArchive(tabId, job, res) {
  await setArchiveJob(tabId, null);
  const target = job.from != null && await chrome.tabs.get(job.from).catch(() => null);
  if (res && res.status !== 'error') {
    await chrome.tabs.remove(tabId).catch(() => {});
    if (target) await chrome.tabs.update(target.id, { active: true }).catch(() => {});
  }
  announceSave(target ? target.id : tabId, res, 'Saved from archive.today');
}

async function stepArchive(tabId, tab) {
  const jobs = await archiveJobs();
  const job = jobs[tabId];
  if (!job || job.busy) return;
  if (Date.now() - job.started > ARCHIVE_TIMEOUT_MS) {
    await finishArchive(tabId, job, { status: 'error', error: 'archive.today didn\'t finish; the tab is still open' });
    return;
  }
  const url = tab.url || '';
  // Snapshots live at archive.ph/<id> or archive.ph/<timestamp>/<url> (where
  // /newest/ redirects); both carry the archived page in #CONTENT.
  await setArchiveJob(tabId, { ...job, busy: true });
  const page = await archivePageInfo(tabId);
  if (page.html && !/\/wip\//.test(url)) {
    const res = await readLater(job.url, 'archive', { html: page.html, title: page.title || '', author: '' });
    await finishArchive(tabId, job, res);
    return;
  }
  await setArchiveJob(tabId, { ...job, busy: false });
  // No snapshot yet: ask archive.today to make one, unless it's showing a CAPTCHA
  // first, which the user answers in the tab (we wait for the next load).
  if (job.phase !== 'newest' || !/\/newest\//.test(url) || page.captcha) return;
  await setArchiveJob(tabId, { ...job, phase: 'run' });
  await chrome.tabs.update(tabId, { url: `${ARCHIVE}/?run=1&url=${encodeURIComponent(job.url)}` }).catch(() => {});
}

chrome.tabs.onUpdated.addListener((tabId, info, tab) => {
  if (info.status === 'complete' && ARCHIVE_HOST.test(tab.url || '')) stepArchive(tabId, tab);
});
chrome.tabs.onRemoved?.addListener((tabId) => {
  archiveJobs().then((jobs) => { if (jobs[tabId]) setArchiveJob(tabId, null); });
});

async function flushReadLater() {
  const { readerQueue = [] } = await local.get('readerQueue');
  if (!readerQueue.length) return;
  const sent = new Set();
  for (const item of readerQueue) {
    try { await postReadLater(item); sent.add(item.url); } catch { break; }
  }
  if (!sent.size) return;
  await serial(async () => {
    const { readerQueue: latest = [] } = await local.get('readerQueue');
    await local.set({ readerQueue: latest.filter((q) => !sent.has(q.url)) });
  });
}

// MARK: - Time on sites

// MARK: - LeetCode history

// The public profile only lists the last 20 accepts, so once a day (and on Sync now
// in Focus) ask LeetCode with the user's login for everything. Only slugs, titles
// and times go to the app, never the submitted code.
const LEETCODE_EVERY_MS = 24 * 3600_000;
const wait = (ms) => new Promise((ok) => setTimeout(ok, ms));

async function leetCodeJSON(path) {
  for (let tries = 0; ; tries++) {
    const r = await fetch('https://leetcode.com' + path, { credentials: 'include', cache: 'no-store', signal: AbortSignal.timeout(20000) });
    if (r.status === 429 && tries < 2) { await wait(5000 * (tries + 1)); continue; }
    if (!r.ok) throw new Error('LeetCode answered ' + r.status);
    return r.json();
  }
}

async function leetCodeHistory() {
  const all = await leetCodeJSON('/api/problems/all/');
  if (!all.user_name) return { signedIn: false };
  const solved = (all.stat_status_pairs || []).filter((p) => p.status === 'ac')
    .map((p) => ({ slug: p.stat.question__title_slug, title: p.stat.question__title }));
  const accepted = [];
  let complete = false;
  let error = null;
  let lastkey = '';
  try {
    for (let offset = 0; offset < 4000; offset += 20) {
      const page = await leetCodeJSON(`/api/submissions/?offset=${offset}&limit=20&lastkey=${encodeURIComponent(lastkey)}`);
      for (const s of page.submissions_dump || []) {
        if (s.status_display === 'Accepted') accepted.push({ slug: s.title_slug || '', title: s.title || '', timestamp: Number(s.timestamp) || 0 });
      }
      if (!page.has_next) { complete = true; break; }
      lastkey = page.last_key || '';
      await session.set({ leetCodeRunning: Date.now() });
      await wait(1000);
    }
  } catch (e) {
    error = String(e.message || e);
  }
  return { signedIn: true, username: all.user_name, solved, accepted, complete, error };
}

async function syncLeetCode(state) {
  if (!state.connected || state.leetCodeSyncEnabled === false) return;
  const ask = state.leetCodeAsk || 0;
  const { leetCodeAt = 0, leetCodeAsk = 0 } = await local.get(['leetCodeAt', 'leetCodeAsk']);
  if (ask <= leetCodeAsk && Date.now() - leetCodeAt < LEETCODE_EVERY_MS) return;
  const { leetCodeRunning = 0 } = await session.get('leetCodeRunning');
  if (Date.now() - leetCodeRunning < 5 * 60_000) return;
  await session.set({ leetCodeRunning: Date.now() });
  try {
    let history;
    try { history = await leetCodeHistory(); } catch (e) { history = { signedIn: true, solved: [], accepted: [], complete: false, error: String(e.message || e) }; }
    const r = await fetch(API + '/leetcode', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify(history),
      signal: AbortSignal.timeout(10000),
    });
    // A partial or failed read tries again in an hour rather than a day.
    const at = history.complete ? Date.now() : Date.now() - LEETCODE_EVERY_MS + 3600_000;
    if (r.ok) await local.set({ leetCodeAt: at, leetCodeAsk: ask });
  } catch {
    // Focus is down; the next tick asks again.
  } finally {
    await session.set({ leetCodeRunning: 0 });
  }
}

// MARK: - Passive mobile YouTube watch history

// Syncs recent YouTube watch history (including native iPhone/iPad YouTube app
// watches) using the user's already-signed-in Chrome session. Focus deduplicates
// against Mac screen spans so only non-Mac watches become mobile/ambient items.
const MOBILE_YT_EVERY_MS = 15 * 60_000;

function parseClockDurationSeconds(text) {
  if (!text || typeof text !== 'string') return null;
  const parts = text.trim().split(':').map((n) => Number(n));
  if (parts.some((n) => !Number.isFinite(n) || n < 0)) return null;
  if (parts.length === 2) return parts[0] * 60 + parts[1];
  if (parts.length === 3) return parts[0] * 3600 + parts[1] * 60 + parts[2];
  return null;
}

function parseRelativeTimeMs(label, nowMs = Date.now()) {
  if (!label || typeof label !== 'string') return null;
  const clean = label.replace(/\u202f|\u00a0/g, ' ').trim();
  const m = clean.match(/^(?:(Today|Yesterday|[A-Z][a-z]{2}\s+\d{1,2}(?:,\s*\d{4})?)\s*,?\s*)?(\d{1,2}):(\d{2})\s*(AM|PM)$/i);
  if (!m) return null;
  const dayToken = (m[1] || 'Today').trim();
  let hour = Number(m[2]);
  const minute = Number(m[3]);
  const ampm = m[4].toUpperCase();
  if (ampm === 'PM' && hour < 12) hour += 12;
  if (ampm === 'AM' && hour === 12) hour = 0;

  const d = new Date(nowMs);
  d.setSeconds(0, 0);
  if (/^today$/i.test(dayToken)) {
    d.setHours(hour, minute, 0, 0);
    if (d.getTime() > nowMs + 5 * 60_000) d.setDate(d.getDate() - 1);
    return d.getTime();
  }
  if (/^yesterday$/i.test(dayToken)) {
    d.setDate(d.getDate() - 1);
    d.setHours(hour, minute, 0, 0);
    return d.getTime();
  }
  const parsed = Date.parse(`${dayToken}, ${d.getFullYear()} ${hour}:${String(minute).padStart(2, '0')}`);
  return Number.isFinite(parsed) ? parsed : null;
}

function collectYouTubeFeedMetadata(node, out) {
  if (!node || typeof node !== 'object') return;
  if (Array.isArray(node)) {
    for (const child of node) collectYouTubeFeedMetadata(child, out);
    return;
  }
  const vr = node.videoRenderer;
  if (vr && typeof vr.videoId === 'string') {
    const title = vr.title?.runs?.map((r) => r.text).join('') || vr.title?.simpleText || '';
    const channel = vr.ownerText?.runs?.map((r) => r.text).join('')
      || vr.longBylineText?.runs?.map((r) => r.text).join('') || '';
    const durText = vr.lengthText?.simpleText || vr.lengthText?.runs?.map((r) => r.text).join('') || '';
    const durationSeconds = parseClockDurationSeconds(durText);
    if (!out.has(vr.videoId)) {
      out.set(vr.videoId, { title, channel, durationSeconds });
    }
    return;
  }
  for (const val of Object.values(node)) collectYouTubeFeedMetadata(val, out);
}

async function fetchYouTubeFeedDurations() {
  const map = new Map();
  try {
    const r = await fetch('https://www.youtube.com/feed/history', {
      credentials: 'include', cache: 'no-store', signal: AbortSignal.timeout(15000),
    });
    if (!r.ok) return map;
    const html = await r.text();
    const match = html.match(/var\s+ytInitialData\s*=\s*(\{[\s\S]*?\});\s*<\/script>/);
    if (!match) return map;
    collectYouTubeFeedMetadata(JSON.parse(match[1]), map);
  } catch {
    // Non-fatal: timestamps from My Activity still work with default duration caps.
  }
  return map;
}

function extractMyActivityYouTubeItems(html, metaById, nowMs = Date.now()) {
  const items = [];
  const seen = new Set();

  // Strategy 1: Parse structured AF_initDataCallback JSON arrays (carry exact UTC microseconds).
  const cbRegex = /AF_initDataCallback\(\{[\s\S]*?data\s*:\s*(\[[\s\S]*?\])\s*,\s*sideChannel/g;
  let m;
  while ((m = cbRegex.exec(html)) !== null) {
    let parsed;
    try { parsed = JSON.parse(m[1]); } catch { continue; }
    const walk = (node) => {
      if (!Array.isArray(node)) return;
      const flatStrings = node.filter((x) => typeof x === 'string');
      const ytUrl = flatStrings.find((s) => /https?:\/\/(?:www\.|m\.)?(?:youtube\.com\/watch\?v=|youtu\.be\/)[\w-]{6,}/.test(s));
      if (ytUrl) {
        const idMatch = ytUrl.match(/(?:v=|youtu\.be\/)([\w-]{6,15})/);
        if (idMatch) {
          const vid = idMatch[1];
          // Look for 16-digit UTC microseconds or 13-digit ms timestamps inside this entry or immediate children.
          let watchedAt = null;
          const scanTs = (arr, depth = 0) => {
            if (!Array.isArray(arr) || depth > 3 || watchedAt) return;
            for (const x of arr) {
              if (typeof x === 'number' && x > 1_600_000_000_000_000 && x < 2_200_000_000_000_000) {
                watchedAt = Math.floor(x / 1000);
                return;
              }
              if (typeof x === 'string' && /^\d{16}$/.test(x)) {
                watchedAt = Math.floor(Number(x) / 1000);
                return;
              }
              if (Array.isArray(x)) scanTs(x, depth + 1);
            }
          };
          scanTs(node);
          if (!watchedAt) {
            for (const s of flatStrings) {
              const t = parseRelativeTimeMs(s, nowMs);
              if (t) { watchedAt = t; break; }
            }
          }
          if (watchedAt && nowMs - watchedAt <= 48 * 3600_000) {
            const meta = metaById.get(vid);
            const rawTitle = flatStrings.find((s) => s !== ytUrl && s.length > 3 && !/^https?:\/\//.test(s) && !/^Watched\s*$/i.test(s)) || '';
            const title = (meta?.title || rawTitle.replace(/^Watched\s+/i, '')).trim();
            const key = `${vid}:${Math.floor(watchedAt / 300_000)}`;
            if (title && !seen.has(key)) {
              seen.add(key);
              items.push({
                id: vid,
                title,
                channel: meta?.channel || null,
                url: `https://www.youtube.com/watch?v=${vid}`,
                watchedAt,
                durationSeconds: meta?.durationSeconds ?? null,
              });
            }
          }
        }
      }
      for (const child of node) if (Array.isArray(child)) walk(child);
    };
    walk(parsed);
  }

  // Strategy 2: Fallback HTML link + nearby clock time parsing.
  if (!items.length) {
    const linkRe = /href="(https:\/\/www\.youtube\.com\/watch\?v=([\w-]{6,15})[^"]*)"[^>]*>([^<]{3,200})<\/a>[\s\S]{0,600}?(\b(?:Today|Yesterday)?\s*,?\s*\d{1,2}:\d{2}\s*(?:AM|PM)\b)/gi;
    let lm;
    while ((lm = linkRe.exec(html)) !== null) {
      const vid = lm[2];
      const watchedAt = parseRelativeTimeMs(lm[4], nowMs);
      if (!watchedAt || nowMs - watchedAt > 48 * 3600_000) continue;
      const meta = metaById.get(vid);
      const title = (meta?.title || lm[3]).replace(/&amp;/g, '&').replace(/&#39;/g, "'").replace(/&quot;/g, '"').trim();
      const key = `${vid}:${Math.floor(watchedAt / 300_000)}`;
      if (title && !seen.has(key)) {
        seen.add(key);
        items.push({
          id: vid,
          title,
          channel: meta?.channel || null,
          url: `https://www.youtube.com/watch?v=${vid}`,
          watchedAt,
          durationSeconds: meta?.durationSeconds ?? null,
        });
      }
    }
  }
  return items.slice(0, 40);
}

async function syncMobileYouTubeHistory(state) {
  if (!state?.connected || state.mobileYouTubeSyncEnabled !== true) return;
  const { mobileYtAt = 0, mobileYtSent = [] } = await local.get(['mobileYtAt', 'mobileYtSent']);
  if (Date.now() - mobileYtAt < MOBILE_YT_EVERY_MS) return;
  const { mobileYtRunning = 0 } = await session.get('mobileYtRunning');
  if (Date.now() - mobileYtRunning < 3 * 60_000) return;
  await session.set({ mobileYtRunning: Date.now() });
  try {
    const [actRes, metaById] = await Promise.all([
      fetch('https://myactivity.google.com/product/youtube?hl=en', {
        credentials: 'include', cache: 'no-store', signal: AbortSignal.timeout(15000),
      }),
      fetchYouTubeFeedDurations(),
    ]);
    await local.set({ mobileYtAt: Date.now() });
    if (!actRes.ok) return;
    const html = await actRes.text();
    const extracted = extractMyActivityYouTubeItems(html, metaById, Date.now());
    const sentSet = new Set(mobileYtSent);
    const fresh = extracted.filter((it) => !sentSet.has(`${it.id}:${Math.floor(it.watchedAt / 300_000)}`));
    if (!fresh.length) return;
    const r = await fetch(API + '/mobile/youtube', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ items: fresh }),
      signal: AbortSignal.timeout(10000),
    });
    if (r.ok) {
      const nextSent = [...mobileYtSent, ...fresh.map((it) => `${it.id}:${Math.floor(it.watchedAt / 300_000)}`)].slice(-250);
      await local.set({ mobileYtSent: nextSent });
    }
  } catch {
    // Non-fatal; retries on next 15-min interval.
  } finally {
    await session.set({ mobileYtRunning: 0 });
  }
}

async function currentDomain() {
  const win = await chrome.windows.getLastFocused().catch(() => null);
  if (!win || !win.focused) return null;
  const [tab] = await chrome.tabs.query({ active: true, windowId: win.id });
  if (!tab) return null;
  const idle = await chrome.idle.queryState(IDLE_SECS);
  // Watching a video produces no input; don't count that as idle.
  if (idle !== 'active' && !(idle === 'idle' && tab.audible)) return { idle: true };
  return { domain: domainOf(tab.url || '') };
}

function track() {
  return serial(async () => {
    const now = Date.now();
    const { cur = null } = await session.get('cur');
    const seen = await currentDomain();
    const domain = seen && !seen.idle ? seen.domain : null;

    if (cur && cur.domain !== domain) {
      const end = seen && seen.idle ? Math.max(cur.start, now - IDLE_SECS * 1000) : now;
      if (end - cur.start >= 2000) await pushSpan(cur.domain, cur.start, end);
    }

    let next = null;
    if (domain) {
      next = cur && cur.domain === domain ? cur : { domain, start: now };
      // Checkpoint long visits so a Chrome quit loses at most a minute; the app stitches them.
      if (now - next.start >= CHECKPOINT_MS) {
        await pushSpan(domain, next.start, now);
        next = { domain, start: now };
      }
    }
    await session.set({ cur: next });
  });
}

// The focused tab's address for the app's screen watcher (a screenshot can't
// tell godbolt.org from a math PDF). Private/unavailable focus clears the tab;
// a fresh normal-window report is also required before coach uploads.
async function postTab(focusHint) {
  const started = Date.now();
  let payload = { focusedWindowId: chrome.windows.WINDOW_ID_NONE, incognito: false, url: '', title: '', ts: started };
  if (focusHint !== chrome.windows.WINDOW_ID_NONE) {
    const win = await chrome.windows.getLastFocused().catch(() => null);
    if (win && win.focused && !win.incognito) {
      const [tab] = await chrome.tabs.query({ active: true, windowId: win.id }).catch(() => []);
      const check = await chrome.windows.getLastFocused().catch(() => null);
      if (tab && tab.url && /^https?:/.test(tab.url) && check && check.id === win.id && check.focused && !check.incognito) {
        payload = { focusedWindowId: win.id, incognito: false, url: tab.url, title: tab.title || '', ts: started };
      }
    }
  }
  fetch(API + '/tab', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(payload),
    signal: AbortSignal.timeout(2000),
  }).catch(() => {});
}

async function pushSpan(domain, start, end) {
  const { queue = [] } = await local.get('queue');
  queue.push({ eid: crypto.randomUUID(), kind: 'span', domain, start, end });
  await local.set({ queue });
}

// MARK: - Block page messages

async function recordBlock(url, auto) {
  const state = await refreshState();
  const domain = domainOf(url) || '';
  let id = null;
  if (!auto && domain) {
    const { lastBlock } = await session.get('lastBlock');
    if (lastBlock && lastBlock.domain === domain && Date.now() - lastBlock.at < 4000) {
      id = lastBlock.id;
    } else {
      id = crypto.randomUUID();
      await session.set({ lastBlock: { domain, at: Date.now(), id } });
      await enqueue({ kind: 'block', id, date: Date.now(), domain, label: state.label || '', isFocus: !!state.isFocus });
    }
  }
  const fresh = await refreshState(true);
  return { id, domain, state: fresh, blocked: isBlocked(url, fresh) };
}

chrome.runtime.onMessage.addListener((msg, sender, reply) => {
  (async () => {
    switch (msg.type) {
      case 'blocked':
        return recordBlock(msg.url, msg.auto);
      case 'status': {
        const state = await refreshState();
        return { state, blocked: isBlocked(msg.url, state) };
      }
      case 'reason':
        if (msg.id) await enqueue({ kind: 'reason', id: msg.id, reason: msg.reason });
        return { ok: true };
      case 'bypass': {
        const state = await refreshState(true);
        if (!state.bypassAllowed) return { ok: false };
        const domain = (state.domains || []).find((d) => matches(msg.domain, d)) || msg.domain;
        await serial(async () => {
          const { bypass = {} } = await session.get('bypass');
          bypass[domain] = Date.now() + BYPASS_MS;
          await session.set({ bypass });
        });
        if (msg.id) await enqueue({ kind: 'bypass', id: msg.id, reason: msg.reason || '' });
        await applyRules(state);
        return { ok: true };
      }
      case 'readLater':
        return readLater(msg.url);
      case 'saveTab': {
        const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
        const res = await saveTab(tab);
        return { ...res, message: saveMessage(res) };
      }
      case 'saveArchive': {
        const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
        return saveViaArchive(tab && tab.url, tab);
      }
      case 'readerStatus':
        return readerCall('status', msg.url || '');
      case 'readerOpen':
        return readerCall('open', msg.url || '');
      case 'readerRemove':
        return readerCall('remove', msg.url || '');
      case 'leave': {
        const tab = sender.tab;
        if (!tab) return { ok: false };
        const siblings = await chrome.tabs.query({ windowId: tab.windowId });
        if (siblings.length > 1) await chrome.tabs.remove(tab.id);
        else await chrome.tabs.update(tab.id, { url: 'chrome://newtab' });
        return { ok: true };
      }
      case 'setDark':
        await setDark(msg.dark || {});
        return { ok: true };
      case 'darkConfig':
        return darkFixesFor(sender.url || sender.tab?.url || '');
      case 'darkFetch':
        return darkFetch(msg.url);
      case 'youtubeState': {
        const state = await refreshState();
        return syncYouTube(state);
      }
      case 'setYouTube':
        return setYouTube(msg.settings || {});
      case 'ytClassify':
        return classifyVideos(msg.videos, undefined, msg.judge === 'manual' ? 'manual' : undefined);
      case 'ytLog':
        return logYouTube(msg.events);
      case 'ytReport':
        return classifyVideos([], msg.page);
      case 'ytChannel':
        return setYouTubeChannel(String(msg.channel || ''), typeof msg.allow === 'boolean' ? msg.allow : null);
      case 'ytVideo':
        return setYouTubeVideo(msg.video || {}, typeof msg.keep === 'boolean' ? msg.keep : null);
      case 'popup': {
        const state = await refreshState(true);
        const { queue = [] } = await local.get('queue');
        return { state, pending: queue.length };
      }
    }
  })().then(reply, () => reply(null));
  return true;
});

// MARK: - Wiring

// DNR rules can lag a just-started session; catch the navigation directly.
chrome.webNavigation.onBeforeNavigate.addListener(async (d) => {
  if (d.frameId !== 0 || !domainOf(d.url)) return;
  const state = await refreshState();
  if (!isBlocked(d.url, state)) return;
  setTimeout(async () => {
    const tab = await chrome.tabs.get(d.tabId).catch(() => null);
    const pending = tab && (tab.pendingUrl || tab.url);
    if (pending && !pending.startsWith(BLOCK_PAGE) && isBlocked(pending, state)) {
      chrome.tabs.update(d.tabId, { url: BLOCK_PAGE + '#' + pending }).catch(() => {});
    }
  }, 400);
});

chrome.tabs.onActivated.addListener(() => { track(); refreshState(); postTab(); watchDark(); });
chrome.tabs.onUpdated.addListener((_id, info, tab) => {
  if (tab.active && (info.url || info.audible !== undefined)) track();
  if (tab.active && (info.url || info.title)) postTab();
  if (info.url) chrome.tabs.sendMessage(_id, { type: 'darkRecheck' }).catch(() => {});
});
chrome.windows.onFocusChanged.addListener((id) => { track(); postTab(id); });
chrome.idle.onStateChanged.addListener(() => track());

function ensureAlarm() {
  chrome.idle.setDetectionInterval(IDLE_SECS);
  chrome.alarms.get('tick', (a) => { if (!a) chrome.alarms.create('tick', { periodInMinutes: 0.5 }); });
}
chrome.runtime.onInstalled.addListener(() => { ensureAlarm(); ensureMenus(); refreshState(true); });
chrome.runtime.onStartup.addListener(() => { ensureAlarm(); refreshState(true); });
chrome.alarms.onAlarm.addListener(async (a) => {
  if (a.name === 'youtubeBlockEnd') {
    const { state } = await session.get('state');
    await syncYouTube(state);
    return;
  }
  if (a.name === 'darkBoundary') { await syncDark(); return; }
  if (a.name !== 'tick') return;
  watchDark();
  const state = await refreshState(true);
  await track();
  postTab();
  await flush();
  await flushReadLater();
  await syncLeetCode(state);
  await syncMobileYouTubeHistory(state);
});
ensureAlarm();

watchDark();
syncDark(true);

chrome.runtime.sendMessage({ type: 'popup' }).then((res) => {
  if (!res) return;
  const { state, pending } = res;
  const $ = (id) => document.getElementById(id);
  $('dot').classList.add(state.connected ? 'ok' : 'bad');
  $('conn').textContent = state.connected ? 'Connected to Focus' : 'Focus app not running';
  $('status').textContent = state.blocking
    ? `Blocking · ${state.label || 'Focus'}${state.isFocus ? ' (no unlocks)' : ''}`
    : state.label ? `Tracking ${state.label} · not blocking` : 'Idle · not blocking';
  if (state.connected) $('today').textContent = `${state.todayBlocked || 0} blocked today`;
  const domains = [...new Set(state.domains || [])];
  $('sites').hidden = !domains.length;
  $('sitesSummary').textContent = `${domains.length} distracting ${domains.length === 1 ? 'site' : 'sites'}`;
  $('siteList').replaceChildren(...domains.map((domain) => {
    const item = document.createElement('li');
    item.textContent = domain;
    return item;
  }));
  if (pending) $('pending').textContent = `${pending} ${pending === 1 ? 'event' : 'events'} waiting to sync`;
});

const clock = (m) => new Date(2000, 0, 1, Math.floor(m / 60), m % 60)
  .toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
const toInput = (m) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
const fromInput = (v) => { const [h, m] = v.split(':').map(Number); return h * 60 + m; };
const DARK_DEFAULT = { mode: 'night', from: 19 * 60, to: 7 * 60, brightness: 100, contrast: 100 };
const YOUTUBE_DEFAULT = { mode: 'focus', hideHome: true, hideRelated: true, hideShorts: true,
  hideEndScreens: true, disableAutoplay: true, hideComments: false, filter: 'off', blockRecommendations: 'off' };
const $ = (id) => document.getElementById(id);
let dark = DARK_DEFAULT;
let youtube = YOUTUBE_DEFAULT;
let youtubeRequest = 0;

async function saveDark(patch) {
  dark = { ...dark, ...patch };
  renderDark();
  await chrome.runtime.sendMessage({ type: 'setDark', dark });
  await showDark();
}

function renderDark(darkNight) {
  if (darkNight === undefined) {
    const now = new Date();
    const minutes = now.getHours() * 60 + now.getMinutes();
    darkNight = dark.from <= dark.to ? minutes >= dark.from && minutes < dark.to : minutes >= dark.from || minutes < dark.to;
  }
  for (const b of $('darkMode').children) {
    const selected = b.dataset.mode === dark.mode;
    b.classList.toggle('on', selected);
    b.setAttribute('aria-pressed', String(selected));
  }
  $('darkHours').hidden = dark.mode !== 'night';
  $('darkTune').hidden = dark.mode === 'off';
  if (document.activeElement !== $('darkFrom')) $('darkFrom').value = toInput(dark.from);
  if (document.activeElement !== $('darkTo')) $('darkTo').value = toInput(dark.to);
  $('darkBrightness').value = dark.brightness;
  $('darkContrast').value = dark.contrast;
  $('darkBrightnessOut').textContent = dark.brightness;
  $('darkContrastOut').textContent = dark.contrast;
  if (darkNight !== undefined) {
    $('darkWhen').textContent = {
      off: 'Bright pages stay bright',
      always: 'On all the time',
      system: 'On while the Mac is in dark mode',
      night: darkNight ? `On now, until ${clock(dark.to)}` : `Off now, starts at ${clock(dark.from)}`,
    }[dark.mode] || '';
  }
}

for (const b of $('darkMode').children) b.onclick = () => saveDark({ mode: b.dataset.mode });
for (const id of ['darkFrom', 'darkTo']) {
  $(id).onchange = () => { if ($(id).value) saveDark({ [id === 'darkFrom' ? 'from' : 'to']: fromInput($(id).value) }); };
}
for (const [id, key] of [['darkBrightness', 'brightness'], ['darkContrast', 'contrast']]) {
  let t;
  $(id).oninput = () => {
    $(id + 'Out').textContent = $(id).value;
    clearTimeout(t);
    t = setTimeout(() => saveDark({ [key]: Number($(id).value) }), 150);
  };
}

let darkRender = 0;
async function showDark() {
  const id = ++darkRender;
  const s = await chrome.storage.local.get(['dark', 'darkNight', 'darkSites']);
  if (id !== darkRender) return;
  const darkSites = s.darkSites || {};
  dark = { ...DARK_DEFAULT, ...s.dark };
  renderDark(!!s.darkNight);

  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  const res = tab && await chrome.tabs.sendMessage(tab.id, { type: 'darkStatus' }, { frameId: 0 }).catch(() => null);
  if (id !== darkRender) return;
  $('darkToggle').hidden = true;
  $('darkSite').textContent = '';
  if (dark.mode === 'off' || !res || !res.host) return;
  const label = {
    on: 'Darkened',
    native: 'Already dark, left alone',
    excluded: 'Off for this site',
    off: darkSites[res.host] === 'on' ? 'Always darkened here' : 'Not darkened right now',
  }[res.status];
  const action = {
    on: ['Turn off here', 'off'],
    native: ['Darken anyway', 'on'],
    excluded: ['Turn back on', null],
  }[res.status];
  $('darkSite').textContent = `${res.host}: ${label}`;
  if (!action) return;
  const button = $('darkToggle');
  button.hidden = false;
  button.textContent = action[0];
  button.onclick = async () => {
    if (action[1]) darkSites[res.host] = action[1];
    else delete darkSites[res.host];
    await chrome.storage.local.set({ darkSites });
    await showDark();
  };
}
showDark();

async function saveYouTube(patch) {
  const request = ++youtubeRequest;
  youtube = { ...youtube, ...patch };
  const result = await chrome.runtime.sendMessage({ type: 'setYouTube', settings: youtube });
  if (request === youtubeRequest) renderYouTube(result?.active, result?.blocked);
}

function renderYouTube(active = false, blocked = false) {
  const block = youtube.blockRecommendations;
  const timed = typeof block === 'number' && block > Date.now();
  const quickLock = $('youtubeQuickLock');
  quickLock.classList.toggle('on', blocked);
  if (timed) {
    const until = new Date(block).toLocaleTimeString([], { hour: 'numeric', minute: '2-digit' });
    $('youtubeBlockWhen').textContent = `Home & Related hidden until ${until}`;
  } else if (block === 'always' || block === 'focus') {
    $('youtubeBlockWhen').textContent = block === 'always' ? 'Home & Related forced hidden' : 'Home & Related forced during focus';
  } else {
    $('youtubeBlockWhen').textContent = 'Hide Home & Related right now';
  }
  const hasQuickLock = timed || block === 'always' || block === 'focus';
  for (const btn of $('youtubeBlockActions').querySelectorAll('[data-quick-block]')) {
    const k = btn.dataset.quickBlock;
    if (k === 'off') btn.hidden = !hasQuickLock;
    else btn.hidden = hasQuickLock;
  }

  for (const button of $('youtubeMode').children) {
    const selected = button.dataset.mode === youtube.mode;
    button.classList.toggle('on', selected);
    button.setAttribute('aria-pressed', String(selected));
  }
  const summary = blocked ? 'Main feed hidden'
    : youtube.mode === 'off' ? 'Off'
    : youtube.mode === 'always' ? 'Always on'
    : active ? 'Active now' : 'During focus';
  $('youtubeSummary').textContent = summary;
  $('youtubeWhen').textContent = youtube.mode === 'off' ? 'YouTube protections are off'
    : youtube.mode === 'always' ? 'Checked protections stay on all the time'
      : active ? 'Active right now during your focus block' : 'Turns on automatically when a focus block starts';

  for (const button of $('youtubeFilter').children) {
    const selected = button.dataset.filter === youtube.filter;
    button.classList.toggle('on', selected);
    button.setAttribute('aria-pressed', String(selected));
  }
  const bothBlanked = blocked || (active && youtube.hideHome && youtube.hideRelated);
  $('youtubeFilterWhen').textContent = bothBlanked
    ? 'Home & Related are currently blanked above. Uncheck either to use Normal, Hover hide, or AI filtering there.'
    : youtube.filter === 'off' ? 'Shows YouTube’s normal recommendations where unhidden'
    : youtube.filter === 'manual' ? 'Hover any video tile to hide it or its channel'
      : 'AI hides politics, news & drama' + (youtube.filter === 'focus' ? ' during focus' : ' all the time');

  $('youtubeSettings').classList.toggle('disabled', youtube.mode === 'off' && !blocked);
  for (const input of document.querySelectorAll('[data-youtube]')) {
    input.checked = !!youtube[input.dataset.youtube];
    input.disabled = youtube.mode === 'off' && !blocked;
  }
}

async function showYouTube() {
  const request = ++youtubeRequest;
  const [stored, state] = await Promise.all([
    chrome.storage.local.get('youtubeFocus'),
    chrome.runtime.sendMessage({ type: 'youtubeState' }).catch(() => null),
  ]);
  if (request !== youtubeRequest) return;
  youtube = { ...YOUTUBE_DEFAULT, ...(state?.settings || stored.youtubeFocus) };
  renderYouTube(!!state?.active, !!state?.blocked);
}

for (const button of $('youtubeBlockActions').querySelectorAll('[data-quick-block]')) {
  button.onclick = () => {
    const value = button.dataset.quickBlock;
    const blockRecommendations = value === '30' || value === '60' ? Date.now() + Number(value) * 60_000 : 'off';
    saveYouTube({ blockRecommendations });
  };
}
for (const button of $('youtubeMode').children) button.onclick = () => saveYouTube({ mode: button.dataset.mode });
for (const button of $('youtubeFilter').children) button.onclick = () => saveYouTube({ filter: button.dataset.filter });
for (const input of document.querySelectorAll('[data-youtube]')) {
  input.onchange = () => saveYouTube({ [input.dataset.youtube]: input.checked });
}
showYouTube();

chrome.storage.onChanged.addListener((changes, area) => {
  if (area === 'local' && (changes.dark || changes.darkNight || changes.darkSites)) showDark();
  if (area === 'local' && changes.youtubeFocus) showYouTube();
  if (area === 'session' && (changes.youtubeRecommendationsBlocked || changes.youtubeFocusActive)) showYouTube();
});
chrome.runtime.onMessage.addListener((message) => {
  if (message?.type === 'darkStatusChanged') showDark();
  if (message?.type === 'youtubeFocusChanged') {
    youtube = { ...YOUTUBE_DEFAULT, ...message.settings };
    ++youtubeRequest;
    renderYouTube(!!message.active, !!message.blocked);
  }
});

async function showSave() {
  const [tab] = await chrome.tabs.query({ active: true, currentWindow: true });
  const url = tab && /^https?:/.test(tab.url || '') ? tab.url : '';
  const [status, commands] = await Promise.all([
    chrome.runtime.sendMessage({ type: 'readerStatus', url }).catch(() => null),
    chrome.commands.getAll().catch(() => []),
  ]);
  const shortcut = (commands.find((c) => c.name === 'save-page') || {}).shortcut || '';
  const button = $('saveBtn');
  const render = (s, note) => {
    const saved = !!(s && s.saved && s.location !== 'archive');
    button.disabled = !url;
    button.classList.toggle('done', saved);
    button.textContent = !url ? 'This page can\u2019t be saved' : saved ? '\u2713 In your reading list' : 'Save this page';
    $('removeSaved').hidden = !saved;
    const count = s && s.connected ? s.inbox : null;
    $('openList').textContent = count ? `Open reading list \u00b7 ${count}` : 'Open reading list';
    $('openList').disabled = !(s && s.connected);
    $('saveNote').replaceChildren();
    if (note) $('saveNote').textContent = note;
    else if (s && !s.connected) $('saveNote').textContent = 'Focus isn\u2019t running. Saves wait here until it\u2019s back.';
    else if (saved && s.progress > 0.02) $('saveNote').textContent = `${Math.round(s.progress * 100)}% read`;
    else if (shortcut) $('saveNote').textContent = `Shortcut: ${shortcut}. Select text first to keep it as a highlight.`;
    else {
      const link = document.createElement('a');
      link.href = '#';
      link.textContent = 'Set a keyboard shortcut';
      link.onclick = (e) => { e.preventDefault(); chrome.tabs.create({ url: 'chrome://extensions/shortcuts' }); };
      $('saveNote').append('Or right-click a page or link. ', link);
    }
  };
  render(status);
  $('archiveBtn').disabled = !url || /^https:\/\/archive\.(ph|is|today|li|md|vn|fo)\//.test(url);
  $('archiveBtn').onclick = async () => {
    await chrome.runtime.sendMessage({ type: 'saveArchive' }).catch(() => null);
    window.close();
  };
  button.onclick = async () => {
    button.disabled = true;
    button.textContent = 'Saving\u2026';
    const res = await chrome.runtime.sendMessage({ type: 'saveTab' }).catch(() => null);
    const next = await chrome.runtime.sendMessage({ type: 'readerStatus', url }).catch(() => null);
    render(next || status, res && res.status === 'saved' ? '' : (res && res.message) || 'Couldn\u2019t save this page');
  };
  $('openList').onclick = async () => {
    await chrome.runtime.sendMessage({ type: 'readerOpen', url });
    window.close();
  };
  $('removeSaved').onclick = async () => {
    render(await chrome.runtime.sendMessage({ type: 'readerRemove', url }).catch(() => status));
  };
}
showSave();

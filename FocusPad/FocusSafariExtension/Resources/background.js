browser.runtime.onMessage.addListener((msg) => {
  if (!msg || msg.type !== 'webSegment' || !msg.entry) return;
  return browser.runtime.sendNativeMessage('com.magnus.focus.iPad', {
    entries: [msg.entry],
  }).catch(() => {});
});

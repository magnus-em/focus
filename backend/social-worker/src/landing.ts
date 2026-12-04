export interface LandingOptions {
  downloadURL: string;
  inviteCode?: string;
  podName?: string;
}

function escapeHTML(raw: string): string {
  return raw
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&#39;");
}

/**
 * Serves a sleek Apple-native 1-page download & Pod invite landing page directly
 * from the Cloudflare Worker so sharing Focus with brothers and friends takes
 * a single link — no GitHub UI, no server URLs, no terminal commands.
 */
export function renderLandingHTML(opts: LandingOptions): string {
  const safeDownload = escapeHTML(opts.downloadURL);
  const code = opts.inviteCode ? escapeHTML(opts.inviteCode.toUpperCase()) : "";
  const podTitle = opts.podName ? escapeHTML(opts.podName) : (code ? `Pod ${code}` : "");
  const deepLink = code ? `focus://pod/join?code=${encodeURIComponent(code)}` : "";

  const headline = code
    ? `Join ${podTitle} on Focus`
    : "Focus for Mac";

  const subheadline = code
    ? "See live verified Focus and Deep rings side by side, lock in together with shared flames, and keep each other honest — raw screen content never leaves your Mac."
    : "A native macOS deep-work workspace with automatic screen verification, honest 24-hour day stories, and invite-only Circle Pods.";

  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1" />
  <title>${headline}</title>
  <style>
    :root {
      color-scheme: light dark;
      --bg: #f6f6f8;
      --card: #ffffff;
      --border: rgba(20, 24, 40, 0.09);
      --text: #1b1c21;
      --muted: #5e606b;
      --accent: #1f5cff;
      --accent-soft: rgba(31, 92, 255, 0.10);
      --good: #1f8f55;
    }
    @media (prefers-color-scheme: dark) {
      :root {
        --bg: #111216;
        --card: #1a1c22;
        --border: rgba(255, 255, 255, 0.10);
        --text: #f4f4f6;
        --muted: #a9aab4;
        --accent: #6e85ff;
        --accent-soft: rgba(110, 133, 255, 0.14);
        --good: #4cd38a;
      }
    }
    * { box-sizing: border-box; }
    body {
      margin: 0;
      min-height: 100vh;
      font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "SF Pro Text", sans-serif;
      background: var(--bg);
      color: var(--text);
      display: grid;
      place-items: center;
      padding: 24px;
      -webkit-font-smoothing: antialiased;
    }
    .card {
      width: 100%;
      max-width: 520px;
      background: var(--card);
      border: 1px solid var(--border);
      border-radius: 26px;
      padding: 36px 32px;
      box-shadow: 0 24px 60px rgba(0, 0, 0, 0.08);
    }
    .badge {
      display: inline-flex;
      align-items: center;
      gap: 7px;
      font-size: 12px;
      font-weight: 600;
      color: var(--accent);
      background: var(--accent-soft);
      padding: 6px 12px;
      border-radius: 999px;
      margin-bottom: 18px;
    }
    .dot {
      width: 7px;
      height: 7px;
      border-radius: 50%;
      background: var(--good);
    }
    h1 {
      margin: 0 0 10px;
      font-size: 30px;
      line-height: 1.15;
      letter-spacing: -0.02em;
    }
    p.sub {
      margin: 0 0 26px;
      font-size: 15px;
      line-height: 1.5;
      color: var(--muted);
    }
    .actions {
      display: flex;
      flex-direction: column;
      gap: 10px;
    }
    .btn {
      display: inline-flex;
      align-items: center;
      justify-content: center;
      gap: 8px;
      height: 48px;
      border-radius: 14px;
      font-size: 15px;
      font-weight: 600;
      text-decoration: none;
      cursor: pointer;
      border: none;
      transition: transform 0.12s ease, opacity 0.12s ease;
    }
    .btn:active { transform: scale(0.99); }
    .btn-primary {
      background: var(--accent);
      color: #ffffff;
    }
    .btn-secondary {
      background: var(--accent-soft);
      color: var(--accent);
    }
    .code-box {
      margin-top: 18px;
      padding: 14px 16px;
      border-radius: 14px;
      border: 1px solid var(--border);
      display: flex;
      align-items: center;
      justify-content: space-between;
      gap: 12px;
    }
    .code-label {
      font-size: 12px;
      color: var(--muted);
      margin-bottom: 2px;
    }
    .code-val {
      font-family: ui-monospace, SFMono-Regular, Menlo, monospace;
      font-size: 17px;
      font-weight: 700;
      letter-spacing: 0.04em;
    }
    .copy-btn {
      height: 34px;
      padding: 0 12px;
      border-radius: 10px;
      border: 1px solid var(--border);
      background: transparent;
      color: var(--text);
      font-size: 12px;
      font-weight: 600;
      cursor: pointer;
    }
    .steps {
      margin: 24px 0 0;
      padding: 18px 0 0;
      border-top: 1px solid var(--border);
      display: grid;
      gap: 10px;
      font-size: 13px;
      color: var(--muted);
    }
    .step { display: flex; gap: 10px; align-items: baseline; }
    .num {
      font-weight: 700;
      color: var(--text);
      font-variant-numeric: tabular-nums;
    }
    .meta {
      margin-top: 20px;
      font-size: 12px;
      color: var(--muted);
      text-align: center;
    }
  </style>
</head>
<body>
  <main class="card">
    <div class="badge"><span class="dot"></span>macOS 14+ · Native Apple Silicon &amp; Intel</div>
    <h1>${headline}</h1>
    <p class="sub">${subheadline}</p>

    <div class="actions">
      <a class="btn btn-primary" href="${safeDownload}">Download Focus for Mac</a>
      ${code ? `<a class="btn btn-secondary" href="${deepLink}">Already installed? Open in Focus</a>` : ""}
    </div>

    ${code ? `
    <div class="code-box">
      <div>
        <div class="code-label">Pod invite code</div>
        <div class="code-val" id="code">${code}</div>
      </div>
      <button class="copy-btn" onclick="navigator.clipboard.writeText('${code}'); this.textContent='Copied';">Copy code</button>
    </div>` : ""}

    <div class="steps">
      <div class="step"><span class="num">1.</span><span>Open <strong>Focus.dmg</strong> and drag <strong>Focus</strong> into Applications.</span></div>
      <div class="step"><span class="num">2.</span><span>Launch Focus, pick your workflow preset, and enter your name.</span></div>
      <div class="step"><span class="num">3.</span><span>${code ? `Paste <strong>${code}</strong> (or click “Open in Focus” above) to join ${podTitle} live.` : "Create a Pod or enter a friend's invite code inside Circle."}</span></div>
    </div>

    <div class="meta">Screen verification runs on your Mac only. Raw titles, URLs, and screenshots never leave your device.</div>
  </main>
</body>
</html>`;
}

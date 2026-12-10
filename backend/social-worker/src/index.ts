import { PodRoom } from "./podRoom";
import { renderLandingHTML } from "./landing";
import {
  computeDailyPoints,
  computeWeeklyHistory,
  computeWeeklyPodGoal,
  mergeRemoteConfig,
  redactRibbonPayload,
  type RemoteConfigJSON,
} from "./protocol";

export { PodRoom };

export interface Env {
  POD_ROOM: DurableObjectNamespace;
  DB?: D1Database;
  ALLOW_DEV_AUTH?: string;
  AUTH_SECRET?: string;
  ADMIN_SECRET?: string;
  DOWNLOAD_URL?: string;
}

async function verifyAdminKey(request: Request, env: Env): Promise<boolean> {
  const expected = (env.ADMIN_SECRET || env.AUTH_SECRET || "").trim();
  const provided = (request.headers.get("X-Focus-Admin-Key") ?? "").trim();
  if (!expected || !provided) return false;
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([
    crypto.subtle.digest("SHA-256", enc.encode(expected)),
    crypto.subtle.digest("SHA-256", enc.encode(provided)),
  ]);
  const ba = new Uint8Array(a);
  const bb = new Uint8Array(b);
  let diff = 0;
  for (let i = 0; i < ba.length; i++) diff |= ba[i] ^ bb[i];
  return diff === 0;
}

async function ensureOpsTables(db: D1Database): Promise<void> {
  await db.batch([
    db.prepare(
      `CREATE TABLE IF NOT EXISTS remote_config (
        scope TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )`
    ),
    db.prepare(
      `CREATE TABLE IF NOT EXISTS diagnostics_reports (
        report_id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        display_name TEXT NOT NULL DEFAULT '',
        app_version TEXT NOT NULL DEFAULT '',
        note TEXT NOT NULL DEFAULT '',
        payload_json TEXT NOT NULL,
        created_at TEXT NOT NULL
      )`
    ),
  ]);
}

const DEFAULT_DOWNLOAD_URL = "https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg";

interface AuthIdentity {
  userId: string;
  displayName: string;
}

function generateInviteCode(): string {
  const alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
  const bytes = new Uint8Array(7);
  crypto.getRandomValues(bytes);
  const chars = Array.from(bytes, (b) => alphabet[b % alphabet.length]);
  return `${chars.slice(0, 4).join("")}-${chars.slice(4, 7).join("")}`;
}

function toBase64Url(bytes: Uint8Array): string {
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

function fromBase64Url(input: string): Uint8Array {
  const padded = input.replace(/-/g, "+").replace(/_/g, "/") + "===".slice((input.length + 3) % 4);
  return Uint8Array.from(atob(padded), (c) => c.charCodeAt(0));
}

export async function signHmacSessionToken(identity: AuthIdentity, secret: string, ttlSeconds = 90 * 86400): Promise<string> {
  const payload = {
    sub: identity.userId,
    name: identity.displayName,
    exp: Math.floor(Date.now() / 1000) + ttlSeconds,
  };
  const payloadB64 = toBase64Url(new TextEncoder().encode(JSON.stringify(payload)));
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"]
  );
  const sig = await crypto.subtle.sign("HMAC", key, new TextEncoder().encode(payloadB64));
  return `${payloadB64}.${toBase64Url(new Uint8Array(sig))}`;
}

export async function verifyHmacSessionToken(token: string, secret: string): Promise<AuthIdentity | null> {
  const parts = token.split(".");
  if (parts.length !== 2) return null;
  const [payloadB64, sigB64] = parts;
  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(secret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["verify"]
  );
  let sigBytes: Uint8Array;
  try {
    sigBytes = fromBase64Url(sigB64);
  } catch {
    return null;
  }
  const ok = await crypto.subtle.verify("HMAC", key, sigBytes, new TextEncoder().encode(payloadB64));
  if (!ok) return null;
  try {
    const json = JSON.parse(new TextDecoder().decode(fromBase64Url(payloadB64))) as {
      sub?: string;
      name?: string;
      exp?: number;
    };
    if (!json.sub || (json.exp && Date.now() / 1000 > json.exp)) return null;
    return { userId: json.sub, displayName: json.name ?? "Member" };
  } catch {
    return null;
  }
}

async function authenticate(request: Request, env: Env): Promise<AuthIdentity | null> {
  const authHeader = request.headers.get("Authorization") ?? "";
  if (authHeader.startsWith("Bearer ") && env.AUTH_SECRET) {
    const token = authHeader.slice(7).trim();
    const verified = await verifyHmacSessionToken(token, env.AUTH_SECRET);
    if (verified) return verified;
  }

  if (env.ALLOW_DEV_AUTH === "true") {
    const userId = request.headers.get("X-Focus-User-Id")?.trim();
    const displayName = request.headers.get("X-Focus-Display-Name")?.trim() || "Member";
    if (userId) return { userId, displayName };
  }
  return null;
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const downloadURL = env.DOWNLOAD_URL || DEFAULT_DOWNLOAD_URL;

    if (url.pathname === "/health") {
      return Response.json({ ok: true, service: "focus-social-worker", now: new Date().toISOString() });
    }

    // Public 1-click download & invite landing pages (no auth required)
    if (request.method === "GET" && (url.pathname === "/" || url.pathname === "/download")) {
      return new Response(renderLandingHTML({ downloadURL }), {
        headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "public, max-age=300" },
      });
    }

    const joinPageMatch = url.pathname.match(/^\/join\/([A-Za-z0-9-]+)$/);
    if (request.method === "GET" && joinPageMatch) {
      const code = joinPageMatch[1].toUpperCase();
      let podName: string | undefined;
      if (env.DB) {
        const row = await env.DB.prepare("SELECT name FROM pods WHERE invite_code = ?")
          .bind(code)
          .first<{ name: string }>();
        podName = row?.name;
      }
      return new Response(renderLandingHTML({ downloadURL, inviteCode: code, podName }), {
        headers: { "Content-Type": "text/html; charset=utf-8", "Cache-Control": "no-store" },
      });
    }

    // POST /v1/auth/register — Zero-config device onboarding issuing a signed 90-day session token
    if (request.method === "POST" && url.pathname === "/v1/auth/register") {
      const body = (await request.json().catch(() => ({}))) as { userId?: string; displayName?: string };
      const userId = (body.userId ?? "").trim() || `u_${crypto.randomUUID().replace(/-/g, "").slice(0, 12)}`;
      const displayName = ((body.displayName ?? "").trim() || "Member").slice(0, 40);
      const monogram = displayName.slice(0, 2).toUpperCase();
      const now = new Date().toISOString();

      if (env.DB) {
        await env.DB.batch([
          env.DB.prepare(
            `INSERT INTO users (user_id, display_name, monogram, created_at, updated_at)
             VALUES (?, ?, ?, ?, ?)
             ON CONFLICT(user_id) DO UPDATE SET display_name = excluded.display_name, monogram = excluded.monogram, updated_at = excluded.updated_at`
          ).bind(userId, displayName, monogram, now, now),
          env.DB.prepare(
            "UPDATE pod_members SET display_name = ? WHERE user_id = ?"
          ).bind(displayName, userId),
        ]);
      }

      const token = env.AUTH_SECRET
        ? await signHmacSessionToken({ userId, displayName }, env.AUTH_SECRET)
        : "";
      return Response.json({ userId, displayName, token });
    }

    // GET /v1/config — Over-the-air hot-fix rules & drift thresholds (merges global + optional ?userId=)
    if (request.method === "GET" && url.pathname === "/v1/config") {
      const requestedUserId = (url.searchParams.get("userId") ?? "").trim();
      let globalCfg: RemoteConfigJSON | null = null;
      let userCfg: RemoteConfigJSON | null = null;
      if (env.DB) {
        try {
          await ensureOpsTables(env.DB);
          const gRow = await env.DB.prepare("SELECT payload_json, updated_at FROM remote_config WHERE scope = 'global'")
            .first<{ payload_json: string; updated_at: string }>();
          if (gRow) {
            globalCfg = { ...(JSON.parse(gRow.payload_json) as RemoteConfigJSON), updatedAt: gRow.updated_at };
          }
          if (requestedUserId) {
            const uRow = await env.DB.prepare("SELECT payload_json, updated_at FROM remote_config WHERE scope = ?")
              .bind(requestedUserId)
              .first<{ payload_json: string; updated_at: string }>();
            if (uRow) {
              userCfg = { ...(JSON.parse(uRow.payload_json) as RemoteConfigJSON), updatedAt: uRow.updated_at };
            }
          }
        } catch {
          // Return clean default config rather than breaking clients.
        }
      }
      const merged = mergeRemoteConfig(globalCfg, userCfg);
      return Response.json(merged, {
        headers: { "Cache-Control": "public, max-age=60" },
      });
    }

    // PUT /v1/admin/config — Push OTA rules/thresholds globally or for a specific userId (admin key required)
    if (request.method === "PUT" && url.pathname === "/v1/admin/config") {
      if (!(await verifyAdminKey(request, env))) {
        return Response.json({ error: "Forbidden" }, { status: 403 });
      }
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      await ensureOpsTables(env.DB);
      const scope = (url.searchParams.get("scope") ?? "global").trim() || "global";
      const raw = await request.text();
      if (raw.length > 65_536) return Response.json({ error: "Config payload too large" }, { status: 413 });
      let parsed: RemoteConfigJSON;
      try {
        parsed = JSON.parse(raw) as RemoteConfigJSON;
      } catch {
        return Response.json({ error: "Invalid JSON" }, { status: 400 });
      }
      const now = new Date().toISOString();
      parsed.updatedAt = now;
      await env.DB.prepare(
        `INSERT INTO remote_config (scope, payload_json, updated_at)
         VALUES (?, ?, ?)
         ON CONFLICT(scope) DO UPDATE SET payload_json = excluded.payload_json, updated_at = excluded.updated_at`
      )
        .bind(scope, JSON.stringify(parsed), now)
        .run();
      return Response.json({ ok: true, scope, updatedAt: now });
    }

    // GET /v1/admin/diagnostics — Pull recent user-submitted privacy-safe diagnostic bundles (admin key required)
    if (request.method === "GET" && url.pathname === "/v1/admin/diagnostics") {
      if (!(await verifyAdminKey(request, env))) {
        return Response.json({ error: "Forbidden" }, { status: 403 });
      }
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      await ensureOpsTables(env.DB);
      const reportId = (url.searchParams.get("id") ?? "").trim();
      if (reportId) {
        const row = await env.DB.prepare(
          "SELECT report_id, user_id, display_name, app_version, note, payload_json, created_at FROM diagnostics_reports WHERE report_id = ?"
        )
          .bind(reportId)
          .first<{
            report_id: string;
            user_id: string;
            display_name: string;
            app_version: string;
            note: string;
            payload_json: string;
            created_at: string;
          }>();
        if (!row) return Response.json({ error: "Report not found" }, { status: 404 });
        return Response.json({
          reportId: row.report_id,
          userId: row.user_id,
          displayName: row.display_name,
          appVersion: row.app_version,
          note: row.note,
          createdAt: row.created_at,
          payload: JSON.parse(row.payload_json),
        });
      }
      const limit = Math.max(1, Math.min(50, Number(url.searchParams.get("limit") ?? 15)));
      const rows = await env.DB.prepare(
        "SELECT report_id, user_id, display_name, app_version, note, created_at FROM diagnostics_reports ORDER BY created_at DESC LIMIT ?"
      )
        .bind(limit)
        .all<{
          report_id: string;
          user_id: string;
          display_name: string;
          app_version: string;
          note: string;
          created_at: string;
        }>();
      return Response.json({
        reports: rows.results.map((r) => ({
          reportId: r.report_id,
          userId: r.user_id,
          displayName: r.display_name,
          appVersion: r.app_version,
          note: r.note,
          createdAt: r.created_at,
        })),
      });
    }

    const identity = await authenticate(request, env);
    if (!identity) {
      return Response.json({ error: "Unauthorized" }, { status: 401 });
    }

    // POST /v1/diagnostics — 1-click user-submitted privacy-safe troubleshooting report
    if (request.method === "POST" && url.pathname === "/v1/diagnostics") {
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      await ensureOpsTables(env.DB);
      const raw = await request.text();
      if (raw.length > 131_072) return Response.json({ error: "Diagnostics payload too large" }, { status: 413 });
      let parsed: { appVersion?: string; note?: string };
      try {
        parsed = JSON.parse(raw) as { appVersion?: string; note?: string };
      } catch {
        return Response.json({ error: "Invalid JSON" }, { status: 400 });
      }
      const reportId = `diag_${crypto.randomUUID().replace(/-/g, "").slice(0, 12)}`;
      const now = new Date().toISOString();
      await env.DB.prepare(
        `INSERT INTO diagnostics_reports (report_id, user_id, display_name, app_version, note, payload_json, created_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)`
      )
        .bind(
          reportId,
          identity.userId,
          identity.displayName,
          String(parsed.appVersion ?? "").slice(0, 32),
          String(parsed.note ?? "").slice(0, 500),
          raw,
          now
        )
        .run();
      return Response.json({ ok: true, reportId, createdAt: now }, { status: 201 });
    }

    // POST /v1/pods — Create a new invite-only Pod
    if (request.method === "POST" && url.pathname === "/v1/pods") {
      const body = (await request.json().catch(() => ({}))) as { name?: string; style?: string };
      const name = (body.name ?? "").trim();
      if (!name) return Response.json({ error: "Pod name required" }, { status: 400 });
      const podId = crypto.randomUUID();
      const inviteCode = generateInviteCode();
      const style = body.style ?? "Brother Pact";
      const now = new Date().toISOString();

      if (env.DB) {
        await env.DB.batch([
          env.DB.prepare(
            "INSERT INTO pods (pod_id, name, invite_code, style, creator_id, created_at) VALUES (?, ?, ?, ?, ?, ?)"
          ).bind(podId, name, inviteCode, style, identity.userId, now),
          env.DB.prepare(
            "INSERT INTO pod_members (pod_id, user_id, display_name, role, privacy_tier, pact_opt_in, joined_at) VALUES (?, ?, ?, 'owner', ?, ?, ?)"
          ).bind(podId, identity.userId, identity.displayName, style === "Brother Pact" ? 3 : 2, style === "Brother Pact" ? 1 : 0, now),
        ]);
      }
      return Response.json({ podId, name, inviteCode, style }, { status: 201 });
    }

    // POST /v1/pods/join — Join an existing Pod via rotating 6-char invite code
    if (request.method === "POST" && url.pathname === "/v1/pods/join") {
      const body = (await request.json().catch(() => ({}))) as { inviteCode?: string };
      const code = (body.inviteCode ?? "").trim().toUpperCase();
      if (!code) return Response.json({ error: "inviteCode required" }, { status: 400 });
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });

      const pod = await env.DB.prepare(
        "SELECT pod_id, name, invite_code, style, max_members, created_at FROM pods WHERE invite_code = ?"
      )
        .bind(code)
        .first<{ pod_id: string; name: string; invite_code: string; style: string; max_members: number; created_at: string }>();
      if (!pod) return Response.json({ error: "Invite code not found" }, { status: 404 });

      const countRow = await env.DB.prepare("SELECT COUNT(*) as c FROM pod_members WHERE pod_id = ?")
        .bind(pod.pod_id)
        .first<{ c: number }>();
      if ((countRow?.c ?? 0) >= pod.max_members) {
        return Response.json({ error: "Pod is full" }, { status: 409 });
      }

      const now = new Date().toISOString();
      await env.DB.prepare(
        `INSERT INTO pod_members (pod_id, user_id, display_name, role, privacy_tier, pact_opt_in, joined_at)
         VALUES (?, ?, ?, 'member', 2, 0, ?)
         ON CONFLICT(pod_id, user_id) DO UPDATE SET display_name = excluded.display_name`
      )
        .bind(pod.pod_id, identity.userId, identity.displayName, now)
        .run();

      return Response.json({
        id: pod.pod_id,
        name: pod.name,
        inviteCode: pod.invite_code,
        style: pod.style,
        myPrivacyTier: 2,
        myPactOptIn: false,
        members: [],
        todayRibbons: [],
        wagers: [],
        isLocalPreview: false,
        createdAt: pod.created_at,
      });
    }

    // PATCH /v1/pods/:podId/member — Persist per-Pod privacy tier & Accountability Pact opt-in
    const memberPatchMatch = url.pathname.match(/^\/v1\/pods\/([^/]+)\/member$/);
    if (memberPatchMatch && request.method === "PATCH") {
      const podId = memberPatchMatch[1];
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      const body = (await request.json().catch(() => ({}))) as { privacyTier?: number; pactOptIn?: boolean };
      const tier = Math.max(0, Math.min(3, Math.round(Number(body.privacyTier ?? 2))));
      const pact = body.pactOptIn && tier >= 3 ? 1 : 0;
      await env.DB.prepare(
        "UPDATE pod_members SET privacy_tier = ?, pact_opt_in = ? WHERE pod_id = ? AND user_id = ?"
      )
        .bind(tier, pact, podId, identity.userId)
        .run();
      return Response.json({ ok: true, privacyTier: tier, pactOptIn: pact === 1 });
    }

    // GET/POST /v1/pods/:podId/wagers — Synced 7-day locked-goal 1v1 wagers
    const wagerMatch = url.pathname.match(/^\/v1\/pods\/([^/]+)\/wagers$/);
    if (wagerMatch) {
      const podId = wagerMatch[1];
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      const membership = await env.DB.prepare("SELECT 1 FROM pod_members WHERE pod_id = ? AND user_id = ?")
        .bind(podId, identity.userId)
        .first();
      if (!membership) return Response.json({ error: "Not a member of this Pod" }, { status: 403 });

      if (request.method === "POST") {
        const raw = await request.text();
        if (raw.length > 16_384) return Response.json({ error: "Payload too large" }, { status: 413 });
        const w = JSON.parse(raw) as {
          id?: string;
          title?: string;
          metric?: string;
          stakeText?: string;
          startsAt?: string;
          endsAt?: string;
        };
        const wagerId = w.id || crypto.randomUUID();
        const nowIso = new Date().toISOString();
        await env.DB.prepare(
          `INSERT INTO wagers (wager_id, pod_id, title, metric, stake_text, starts_at, ends_at, payload_json)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(wager_id) DO UPDATE SET payload_json = excluded.payload_json`
        )
          .bind(
            wagerId,
            podId,
            w.title ?? "Weekly Wager",
            w.metric ?? "Weekly Points",
            w.stakeText ?? "Bragging rights",
            w.startsAt ?? nowIso,
            w.endsAt ?? nowIso,
            raw
          )
          .run();
        return Response.json({ ok: true, id: wagerId }, { status: 201 });
      }
      if (request.method === "GET") {
        const rows = await env.DB.prepare(
          "SELECT payload_json FROM wagers WHERE pod_id = ? ORDER BY starts_at DESC LIMIT 10"
        )
          .bind(podId)
          .all<{ payload_json: string }>();
        return Response.json({ wagers: rows.results.map((r) => JSON.parse(r.payload_json)) });
      }
    }

    // GET /v1/pods/:podId/state?day=YYYY-MM-DD — Aggregated Pod ribbons, live-scored wagers & cooperative weekly goal
    const stateMatch = url.pathname.match(/^\/v1\/pods\/([^/]+)\/state$/);
    if (stateMatch && request.method === "GET") {
      const podId = stateMatch[1];
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      const membership = await env.DB.prepare("SELECT 1 FROM pod_members WHERE pod_id = ? AND user_id = ?")
        .bind(podId, identity.userId)
        .first();
      if (!membership) return Response.json({ error: "Not a member of this Pod" }, { status: 403 });

      const dayKey = url.searchParams.get("day") || new Date().toISOString().slice(0, 10);
      const dayMs = Date.parse(dayKey + "T00:00:00Z");
      const weekStartDate = new Date(dayMs - 6 * 86400 * 1000);
      const weekStartKey = Number.isNaN(weekStartDate.getTime()) ? dayKey : weekStartDate.toISOString().slice(0, 10);
      const yesterdayDate = new Date(dayMs - 86400 * 1000);
      const yesterdayKey = Number.isNaN(yesterdayDate.getTime()) ? dayKey : yesterdayDate.toISOString().slice(0, 10);

      const [memberRows, todayRibbonRows, weekRibbonRows, wagerRows] = await Promise.all([
        env.DB.prepare("SELECT user_id, display_name, privacy_tier, pact_opt_in, joined_at FROM pod_members WHERE pod_id = ?")
          .bind(podId)
          .all<{ user_id: string; display_name: string; privacy_tier: number; pact_opt_in: number; joined_at: string }>(),
        env.DB.prepare("SELECT user_id, payload_json FROM day_ribbons WHERE pod_id = ? AND local_day_key = ?")
          .bind(podId, dayKey)
          .all<{ user_id: string; payload_json: string }>(),
        env.DB.prepare(
          "SELECT user_id, local_day_key, payload_json, verified_focus_minutes, longest_unbroken_minutes FROM day_ribbons WHERE pod_id = ? AND local_day_key >= ? AND local_day_key <= ?"
        )
          .bind(podId, weekStartKey, dayKey)
          .all<{ user_id: string; local_day_key: string; payload_json: string; verified_focus_minutes: number; longest_unbroken_minutes: number }>(),
        env.DB.prepare("SELECT payload_json FROM wagers WHERE pod_id = ? ORDER BY starts_at DESC LIMIT 6")
          .bind(podId)
          .all<{ payload_json: string }>(),
      ]);

      const tierByUser = new Map(memberRows.results.map((m) => [m.user_id, m.privacy_tier]));
      const todayRibbons = todayRibbonRows.results.map((r) => {
        const parsed = JSON.parse(r.payload_json) as Record<string, unknown>;
        return redactRibbonPayload(parsed, tierByUser.get(r.user_id) ?? 2);
      });
      const yesterdayRibbons = weekRibbonRows.results
        .filter((r) => r.local_day_key === yesterdayKey)
        .map((r) => {
          const parsed = JSON.parse(r.payload_json) as Record<string, unknown>;
          return redactRibbonPayload(parsed, tierByUser.get(r.user_id) ?? 2);
        });

      const weeklyVerifiedByUser: Record<string, number> = {};
      const dailyGoalByUser: Record<string, number> = {};
      for (const m of memberRows.results) {
        weeklyVerifiedByUser[m.user_id] = 0;
        dailyGoalByUser[m.user_id] = 240;
      }
      for (const row of weekRibbonRows.results) {
        weeklyVerifiedByUser[row.user_id] = (weeklyVerifiedByUser[row.user_id] ?? 0) + (row.verified_focus_minutes ?? 0);
        try {
          const p = JSON.parse(row.payload_json) as { dailyGoalMinutes?: number };
          if (p.dailyGoalMinutes && p.dailyGoalMinutes >= 60) dailyGoalByUser[row.user_id] = p.dailyGoalMinutes;
        } catch {
          // ignore malformed goal
        }
      }

      const wagers = wagerRows.results.map((wr) => {
        const w = JSON.parse(wr.payload_json) as {
          participantIds?: string[];
          lockedGoalMinutesByUser?: Record<string, number>;
          scoresByUser?: Record<string, number>;
          startsAt?: string;
          endsAt?: string;
        };
        const startDay = (w.startsAt ?? weekStartKey).slice(0, 10);
        const endDay = (w.endsAt ?? dayKey).slice(0, 10);
        const computedScores: Record<string, number> = {};
        for (const uid of w.participantIds ?? []) computedScores[uid] = 0;
        for (const row of weekRibbonRows.results) {
          if (row.local_day_key < startDay || row.local_day_key > endDay) continue;
          if (!(row.user_id in computedScores)) continue;
          const lockedGoal = w.lockedGoalMinutesByUser?.[row.user_id] ?? dailyGoalByUser[row.user_id] ?? 240;
          let deepTarget = 45;
          let coopMins = 0;
          try {
            const p = JSON.parse(row.payload_json) as { deepTargetMinutes?: number; coopVerifiedMinutes?: number };
            if (p.deepTargetMinutes) deepTarget = p.deepTargetMinutes;
            if (p.coopVerifiedMinutes) coopMins = p.coopVerifiedMinutes;
          } catch {
            // ignore
          }
          computedScores[row.user_id] += computeDailyPoints(
            row.verified_focus_minutes ?? 0,
            lockedGoal,
            row.longest_unbroken_minutes ?? 0,
            deepTarget,
            coopMins
          );
        }
        w.scoresByUser = computedScores;
        return w;
      });

      const weeklyGoal = computeWeeklyPodGoal("Last 7 days", weeklyVerifiedByUser, dailyGoalByUser);
      const weeklyHistoryByUser = computeWeeklyHistory(
        dayKey,
        memberRows.results.map((m) => m.user_id),
        weekRibbonRows.results,
        dailyGoalByUser
      );
      const todayByUser = new Map<string, Record<string, unknown>>();
      for (const r of todayRibbons) {
        const uid = String(r.userId ?? "");
        if (uid) todayByUser.set(uid, r);
      }
      const nowIso = new Date().toISOString();
      const members = memberRows.results.map((m) => {
        const r = todayByUser.get(m.user_id) as {
          verifiedFocusMinutes?: number;
          totalFocusMinutes?: number;
          dailyGoalMinutes?: number;
          longestUnbrokenMinutes?: number;
          deepTargetMinutes?: number;
          headline?: string | null;
        } | undefined;
        const name = (m.display_name || "Member").trim() || "Member";
        const parts = name.split(/\s+/).filter(Boolean);
        const monogram = parts.length >= 2
          ? `${parts[0][0]}${parts[parts.length - 1][0]}`.toUpperCase()
          : name.slice(0, 2).toUpperCase();
        return {
          userId: m.user_id,
          displayName: name,
          monogram: monogram || "FO",
          status: "offline",
          verification: "verifiedDesk",
          colorToken: "blue",
          headline: r?.headline ?? null,
          todayVerifiedMinutes: Math.max(0, Number(r?.verifiedFocusMinutes ?? 0)),
          todayTotalFocusMinutes: Math.max(0, Number(r?.totalFocusMinutes ?? r?.verifiedFocusMinutes ?? 0)),
          dailyGoalMinutes: Math.max(60, Number(r?.dailyGoalMinutes ?? 240)),
          longestStretchMinutes: Math.max(0, Number(r?.longestUnbrokenMinutes ?? 0)),
          deepTargetMinutes: Math.max(15, Number(r?.deepTargetMinutes ?? 45)),
          friendStreakDays: 0,
          pactEnabled: m.pact_opt_in === 1,
          seq: 0,
          sentAt: m.joined_at || nowIso,
        };
      });

      return Response.json({ members, ribbons: todayRibbons, yesterdayRibbons, weeklyHistoryByUser, wagers, weeklyGoal });
    }

    // PUT/GET /v1/pods/:podId/ribbons/:dayKey — Compressed 24h Day Ribbon sync
    const ribbonMatch = url.pathname.match(/^\/v1\/pods\/([^/]+)\/ribbons\/(\d{4}-\d{2}-\d{2})$/);
    if (ribbonMatch) {
      const [, podId, dayKey] = ribbonMatch;
      if (!env.DB) return Response.json({ error: "Database binding not configured" }, { status: 503 });
      if (request.method === "PUT") {
        const raw = await request.text();
        if (raw.length > 32_768) return Response.json({ error: "Ribbon payload too large" }, { status: 413 });
        const parsed = JSON.parse(raw) as { verifiedFocusMinutes?: number; longestUnbrokenMinutes?: number };
        await env.DB.prepare(
          `INSERT INTO day_ribbons (pod_id, user_id, local_day_key, payload_json, verified_focus_minutes, longest_unbroken_minutes, updated_at)
           VALUES (?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(pod_id, user_id, local_day_key) DO UPDATE SET
             payload_json = excluded.payload_json,
             verified_focus_minutes = excluded.verified_focus_minutes,
             longest_unbroken_minutes = excluded.longest_unbroken_minutes,
             updated_at = excluded.updated_at`
        )
          .bind(
            podId,
            identity.userId,
            dayKey,
            raw,
            Math.max(0, Number(parsed.verifiedFocusMinutes ?? 0)),
            Math.max(0, Number(parsed.longestUnbrokenMinutes ?? 0)),
            new Date().toISOString()
          )
          .run();
        return Response.json({ ok: true });
      }
      if (request.method === "GET") {
        const rows = await env.DB.prepare(
          "SELECT payload_json FROM day_ribbons WHERE pod_id = ? AND local_day_key = ?"
        )
          .bind(podId, dayKey)
          .all<{ payload_json: string }>();
        return Response.json({ ribbons: rows.results.map((r) => JSON.parse(r.payload_json)) });
      }
    }

    // GET /v1/pods/:podId/ws — Upgrade to single-writer PodRoom Durable Object
    const wsMatch = url.pathname.match(/^\/v1\/pods\/([^/]+)\/ws$/);
    if (wsMatch) {
      const podId = wsMatch[1];
      let privacyTier = 2;
      let pactOptIn = false;
      let validMemberIds: string[] = [];
      if (env.DB) {
        const [member, allMembers] = await Promise.all([
          env.DB.prepare("SELECT privacy_tier, pact_opt_in FROM pod_members WHERE pod_id = ? AND user_id = ?")
            .bind(podId, identity.userId)
            .first<{ privacy_tier: number; pact_opt_in: number }>(),
          env.DB.prepare("SELECT user_id FROM pod_members WHERE pod_id = ?")
            .bind(podId)
            .all<{ user_id: string }>(),
        ]);
        if (!member) return Response.json({ error: "Not a member of this Pod" }, { status: 403 });
        privacyTier = member.privacy_tier;
        pactOptIn = member.pact_opt_in === 1;
        validMemberIds = allMembers.results.map((m) => m.user_id).filter(Boolean);
      }

      const id = env.POD_ROOM.idFromName(`pod:${podId}`);
      const stub = env.POD_ROOM.get(id);
      const forwardHeaders = new Headers(request.headers);
      forwardHeaders.set("X-Focus-User-Id", identity.userId);
      forwardHeaders.set("X-Focus-Display-Name", identity.displayName);
      forwardHeaders.set("X-Focus-Pod-Id", podId);
      forwardHeaders.set("X-Focus-Privacy-Tier", String(privacyTier));
      forwardHeaders.set("X-Focus-Pact-Opt-In", pactOptIn ? "1" : "0");
      if (validMemberIds.length > 0) {
        forwardHeaders.set("X-Focus-Valid-Member-Ids", validMemberIds.join(","));
      }
      return stub.fetch(new Request(request.url, { headers: forwardHeaders }));
    }

    return Response.json({ error: "Not found" }, { status: 404 });
  },
};

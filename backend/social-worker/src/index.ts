import { PodRoom } from "./podRoom";

export { PodRoom };

export interface Env {
  POD_ROOM: DurableObjectNamespace;
  DB?: D1Database;
  ALLOW_DEV_AUTH?: string;
  AUTH_SECRET?: string;
}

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

async function verifyHmacSessionToken(token: string, secret: string): Promise<AuthIdentity | null> {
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
  const sigBytes = Uint8Array.from(atob(sigB64.replace(/-/g, "+").replace(/_/g, "/")), (c) => c.charCodeAt(0));
  const ok = await crypto.subtle.verify("HMAC", key, sigBytes, new TextEncoder().encode(payloadB64));
  if (!ok) return null;
  try {
    const json = JSON.parse(atob(payloadB64.replace(/-/g, "+").replace(/_/g, "/"))) as {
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

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname === "/health") {
      return Response.json({ ok: true, service: "focus-social-worker", now: new Date().toISOString() });
    }

    const identity = await authenticate(request, env);
    if (!identity) {
      return Response.json({ error: "Unauthorized" }, { status: 401 });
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
        "INSERT OR IGNORE INTO pod_members (pod_id, user_id, display_name, role, privacy_tier, pact_opt_in, joined_at) VALUES (?, ?, ?, 'member', 2, 0, ?)"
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
      if (env.DB) {
        const member = await env.DB.prepare(
          "SELECT privacy_tier, pact_opt_in FROM pod_members WHERE pod_id = ? AND user_id = ?"
        )
          .bind(podId, identity.userId)
          .first<{ privacy_tier: number; pact_opt_in: number }>();
        if (!member) return Response.json({ error: "Not a member of this Pod" }, { status: 403 });
        privacyTier = member.privacy_tier;
        pactOptIn = member.pact_opt_in === 1;
      }

      const id = env.POD_ROOM.idFromName(`pod:${podId}`);
      const stub = env.POD_ROOM.get(id);
      const forwardHeaders = new Headers(request.headers);
      forwardHeaders.set("X-Focus-User-Id", identity.userId);
      forwardHeaders.set("X-Focus-Display-Name", identity.displayName);
      forwardHeaders.set("X-Focus-Pod-Id", podId);
      forwardHeaders.set("X-Focus-Privacy-Tier", String(privacyTier));
      forwardHeaders.set("X-Focus-Pact-Opt-In", pactOptIn ? "1" : "0");
      return stub.fetch(new Request(request.url, { headers: forwardHeaders }));
    }

    return Response.json({ error: "Not found" }, { status: 404 });
  },
};

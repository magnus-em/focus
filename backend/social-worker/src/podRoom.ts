import {
  CoopSession,
  LEASE_TTL_MS,
  PresenceSnapshot,
  RewardEvent,
  WireEnvelope,
  canSendDeskTap,
  canSendEyesBack,
  isVelocityPlausible,
  redactPresence,
  shouldFireOvertake,
} from "./protocol";

interface MemberRecord {
  presence: PresenceSnapshot;
  privacyTier: number;
  pactOptIn: boolean;
  leaseExpiresAtMs: number;
  lastVerifiedAnchor: { verifiedMinutes: number; atMs: number };
}

interface SocketAttachment {
  userId: string;
  displayName: string;
  podId: string;
  privacyTier: number;
  pactOptIn: boolean;
}

/**
 * Single-writer Cloudflare Durable Object actor owning one Focus Social Pod.
 * Uses WebSocket Hibernation + DO Alarms so idle menu-bar sockets cost ~$0
 * while co-op joins, shared flame breaks, 150s sleep leases, and rate limits
 * execute serially with zero distributed lock contention.
 */
export class PodRoom {
  private members = new Map<string, MemberRecord>();
  private activeCoop: CoopSession | null = null;
  private lastTapAt = new Map<string, number>();
  private lastEyesBackAt = new Map<string, number>();
  private lastOvertakeAt = new Map<string, number>();
  private lastLead = new Map<string, number>();
  private hydrated = false;

  constructor(private readonly ctx: DurableObjectState) {}

  private async ensureHydrated(): Promise<void> {
    if (this.hydrated) return;
    const savedMembers = await this.ctx.storage.get<[string, MemberRecord][]>("members");
    if (savedMembers) this.members = new Map(savedMembers);
    const savedCoop = await this.ctx.storage.get<CoopSession | null>("activeCoop");
    if (savedCoop !== undefined) this.activeCoop = savedCoop;
    this.hydrated = true;
  }

  private async persist(): Promise<void> {
    await this.ctx.storage.put("members", Array.from(this.members.entries()));
    await this.ctx.storage.put("activeCoop", this.activeCoop);
  }

  async fetch(request: Request): Promise<Response> {
    await this.ensureHydrated();
    const url = new URL(request.url);
    if (request.headers.get("Upgrade") !== "websocket") {
      if (url.pathname.endsWith("/snapshot")) {
        return Response.json({
          members: Array.from(this.members.values()).map((m) => m.presence),
          activeCoop: this.activeCoop,
        });
      }
      return new Response("Expected WebSocket upgrade", { status: 426 });
    }

    const userId = request.headers.get("X-Focus-User-Id") ?? "";
    const displayName = request.headers.get("X-Focus-Display-Name") ?? "Member";
    const podId = request.headers.get("X-Focus-Pod-Id") ?? "default";
    const privacyTier = Number(request.headers.get("X-Focus-Privacy-Tier") ?? "2");
    const pactOptIn = request.headers.get("X-Focus-Pact-Opt-In") === "1";
    const validIdsHeader = request.headers.get("X-Focus-Valid-Member-Ids");
    if (!userId) return new Response("Missing user identity", { status: 401 });

    if (validIdsHeader) {
      const validIds = new Set(validIdsHeader.split(",").map((s) => s.trim()).filter(Boolean));
      if (validIds.size > 0) {
        let pruned = false;
        for (const existingId of Array.from(this.members.keys())) {
          if (!validIds.has(existingId)) {
            this.members.delete(existingId);
            pruned = true;
          }
        }
        if (pruned) {
          await this.persist();
        }
      }
    }

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    const attachment: SocketAttachment = { userId, displayName, podId, privacyTier, pactOptIn };
    server.serializeAttachment(attachment);
    this.ctx.acceptWebSocket(server, [userId]);

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws: WebSocket, raw: string | ArrayBuffer): Promise<void> {
    await this.ensureHydrated();
    const att = ws.deserializeAttachment() as SocketAttachment | null;
    if (!att) return;

    const text = typeof raw === "string" ? raw : new TextDecoder().decode(raw);
    let env: WireEnvelope;
    try {
      env = JSON.parse(text) as WireEnvelope;
    } catch {
      this.send(ws, { type: "ERROR", error: "Malformed JSON frame" });
      return;
    }

    const nowMs = Date.now();
    switch (env.type) {
      case "HELLO": {
        if (env.presence) {
          await this.applyPresence(att, env.presence, nowMs, true);
        }
        this.send(ws, {
          type: "WELCOME",
          podId: att.podId,
          serverNowMs: nowMs,
          members: Array.from(this.members.values()).map((m) => m.presence),
          coop: this.activeCoop,
        });
        break;
      }

      case "PRESENCE_EDGE":
      case "HEARTBEAT": {
        if (!env.presence) return;
        await this.applyPresence(att, env.presence, nowMs, env.type === "PRESENCE_EDGE");
        break;
      }

      case "PRIVACY_UPDATE": {
        if (typeof env.privacyTier === "number") {
          att.privacyTier = Math.max(0, Math.min(3, Math.round(env.privacyTier)));
        }
        if (typeof env.pactOptIn === "boolean") {
          att.pactOptIn = env.pactOptIn && att.privacyTier >= 3;
        }
        ws.serializeAttachment(att);
        const existing = this.members.get(att.userId);
        if (existing) {
          existing.privacyTier = att.privacyTier;
          existing.pactOptIn = att.pactOptIn;
          existing.presence = redactPresence(existing.presence, att.privacyTier, att.pactOptIn);
          this.members.set(att.userId, existing);
          await this.persist();
          this.broadcast({ type: "MEMBER_UPDATED", podId: att.podId, presence: existing.presence });
        }
        break;
      }

      case "COOP_JOIN": {
        await this.handleCoopJoin(att, env, nowMs);
        break;
      }

      case "COOP_LEAVE": {
        await this.handleCoopLeave(att, nowMs);
        break;
      }

      case "COOP_DRIFT_BREACH": {
        await this.handleCoopDriftBreach(att, nowMs);
        break;
      }

      case "SEND_CHEER": {
        if (!env.targetUserId) return;
        const emoji = env.emoji ?? "🔥";
        const event: RewardEvent = {
          id: crypto.randomUUID(),
          kind: "cheer",
          fromUserId: att.userId,
          fromName: att.displayName,
          emoji,
          message: `${att.displayName} sent ${emoji}`,
          createdAt: new Date(nowMs).toISOString(),
          read: false,
        };
        this.sendToUser(env.targetUserId, { type: "REWARD_EVENT", podId: att.podId, event });
        break;
      }

      case "DESK_TAP": {
        if (!env.targetUserId) return;
        const sender = this.members.get(att.userId)?.presence;
        const recipient = this.members.get(env.targetUserId)?.presence;
        const key = `${att.userId}->${env.targetUserId}`;
        if (!canSendDeskTap(sender, recipient, this.lastTapAt.get(key), nowMs)) {
          this.send(ws, { type: "ERROR", error: "Desk tap requires 10m verified focus and obeys 2h cooldown" });
          return;
        }
        this.lastTapAt.set(key, nowMs);
        const mins = sender?.unbrokenStreakStartedAt
          ? Math.max(10, Math.floor((nowMs - Date.parse(sender.unbrokenStreakStartedAt)) / 60_000))
          : 10;
        const event: RewardEvent = {
          id: crypto.randomUUID(),
          kind: "deskTap",
          fromUserId: att.userId,
          fromName: att.displayName,
          emoji: "👋",
          message: `${att.displayName} (${mins}m deep) tapped your desk — Join?`,
          createdAt: new Date(nowMs).toISOString(),
          read: false,
        };
        this.sendToUser(env.targetUserId, { type: "REWARD_EVENT", podId: att.podId, event });
        break;
      }

      case "EYES_BACK": {
        if (!env.targetUserId) return;
        const senderRec = this.members.get(att.userId);
        const recipient = this.members.get(env.targetUserId)?.presence;
        const key = `${att.userId}->${env.targetUserId}`;
        if (!canSendEyesBack(Boolean(senderRec?.pactOptIn), recipient, this.lastEyesBackAt.get(key), nowMs)) {
          this.send(ws, { type: "ERROR", error: "Eyes back requires mutual Accountability Pact while drifting" });
          return;
        }
        this.lastEyesBackAt.set(key, nowMs);
        const event: RewardEvent = {
          id: crypto.randomUUID(),
          kind: "eyesBack",
          fromUserId: att.userId,
          fromName: att.displayName,
          emoji: "👀",
          message: `${att.displayName}: Eyes back on your block`,
          createdAt: new Date(nowMs).toISOString(),
          read: false,
        };
        this.sendToUser(env.targetUserId, { type: "REWARD_EVENT", podId: att.podId, event });
        break;
      }
    }
  }

  async webSocketClose(_ws: WebSocket): Promise<void> {
    // Wait for lease TTL instead of immediately marking offline so brief Wi-Fi blips stay smooth.
    await this.scheduleNextAlarm(Date.now());
  }

  async alarm(): Promise<void> {
    await this.ensureHydrated();
    const nowMs = Date.now();
    let dirty = false;

    for (const [uid, rec] of this.members.entries()) {
      if (rec.presence.status !== "offline" && rec.leaseExpiresAtMs <= nowMs) {
        rec.presence = { ...rec.presence, status: "offline", activeCoopID: null, sentAt: new Date(nowMs).toISOString() };
        this.members.set(uid, rec);
        this.broadcast({ type: "MEMBER_UPDATED", presence: rec.presence });
        dirty = true;
      }
    }

    if (this.activeCoop && this.activeCoop.status === "active") {
      const endsMs = Date.parse(this.activeCoop.endsAt);
      if (!Number.isNaN(endsMs) && nowMs >= endsMs) {
        const finished: CoopSession = { ...this.activeCoop, status: "completed" };
        this.activeCoop = null;
        this.broadcast({ type: "COOP_UPDATED", podId: finished.podId, coop: null });
        const mins = Math.max(1, Math.round((endsMs - Date.parse(finished.startedAt)) / 60_000));
        const clean = !finished.flameBrokenAt;
        for (const uid of finished.participantIds) {
          this.sendToUser(uid, {
            type: "REWARD_EVENT",
            podId: finished.podId,
            event: {
              id: crypto.randomUUID(),
              kind: "coopCompleted",
              fromUserId: finished.creatorId,
              fromName: "Focus Together",
              emoji: clean ? "🔥" : "✓",
              message: clean ? `Clean Duo complete (${mins}m unbroken)` : `Focus Together finished (${mins}m)`,
              createdAt: new Date(nowMs).toISOString(),
              read: false,
            },
          });
        }
        dirty = true;
      }
    }

    if (dirty) await this.persist();
    await this.scheduleNextAlarm(nowMs);
  }

  private async applyPresence(
    att: SocketAttachment,
    incoming: PresenceSnapshot,
    nowMs: number,
    fanout: boolean
  ): Promise<void> {
    const existing = this.members.get(att.userId);
    if (existing && incoming.seq > 0 && incoming.seq < existing.presence.seq) {
      return; // drop stale out-of-order frame
    }
    const plausible = isVelocityPlausible(existing?.lastVerifiedAnchor, incoming.todayVerifiedMinutes, nowMs);
    const safeVerified = plausible
      ? incoming.todayVerifiedMinutes
      : (existing?.presence.todayVerifiedMinutes ?? 0);

    const redacted = redactPresence(
      { ...incoming, userId: att.userId, displayName: att.displayName, todayVerifiedMinutes: safeVerified },
      att.privacyTier,
      att.pactOptIn
    );

    const nextRec: MemberRecord = {
      presence: redacted,
      privacyTier: att.privacyTier,
      pactOptIn: att.pactOptIn,
      leaseExpiresAtMs: nowMs + LEASE_TTL_MS,
      lastVerifiedAnchor: { verifiedMinutes: redacted.todayVerifiedMinutes, atMs: nowMs },
    };
    this.members.set(att.userId, nextRec);

    // Overtake detection against each peer in the Pod.
    for (const [peerId, peerRec] of this.members.entries()) {
      if (peerId === att.userId || peerRec.presence.status === "ghost") continue;
      const key = `${att.userId}>${peerId}`;
      const newLead = redacted.todayVerifiedMinutes - peerRec.presence.todayVerifiedMinutes;
      const prevLead = this.lastLead.get(key);
      this.lastLead.set(key, newLead);
      if (shouldFireOvertake(prevLead, newLead, this.lastOvertakeAt.get(key), nowMs)) {
        this.lastOvertakeAt.set(key, nowMs);
        this.sendToUser(peerId, {
          type: "REWARD_EVENT",
          podId: att.podId,
          event: {
            id: crypto.randomUUID(),
            kind: "overtake",
            fromUserId: att.userId,
            fromName: att.displayName,
            emoji: "⚡️",
            message: `${att.displayName} passed your verified total (+${newLead}m ahead)`,
            createdAt: new Date(nowMs).toISOString(),
            read: false,
          },
        });
      }
    }

    await this.persist();
    await this.scheduleNextAlarm(nowMs);
    if (fanout || !existing || existing.presence.status !== redacted.status) {
      this.broadcast({ type: "MEMBER_UPDATED", podId: att.podId, presence: redacted });
    }
  }

  private async handleCoopJoin(att: SocketAttachment, env: WireEnvelope, nowMs: number): Promise<void> {
    const targetId = env.targetUserId ?? att.userId;
    const defaultEnds = nowMs + 25 * 60_000;
    const endsMs = env.proposedEndsAtMs && env.proposedEndsAtMs > nowMs + 60_000
      ? Math.min(env.proposedEndsAtMs, nowMs + 4 * 3600_000)
      : defaultEnds;

    if (this.activeCoop && this.activeCoop.status === "active") {
      if (!this.activeCoop.participantIds.includes(att.userId)) {
        this.activeCoop.participantIds.push(att.userId);
      }
    } else {
      const participants = Array.from(new Set([targetId, att.userId]));
      this.activeCoop = {
        id: crypto.randomUUID(),
        podId: att.podId,
        creatorId: targetId,
        participantIds: participants,
        startedAt: new Date(nowMs).toISOString(),
        endsAt: new Date(endsMs).toISOString(),
        sharedFlameStartedAt: new Date(nowMs).toISOString(),
        flameBrokenAt: null,
        flameBrokenBy: null,
        status: "active",
      };
    }

    await this.persist();
    await this.scheduleNextAlarm(nowMs);
    this.broadcast({ type: "COOP_STARTED", podId: att.podId, coop: this.activeCoop });
  }

  private async handleCoopLeave(att: SocketAttachment, nowMs: number): Promise<void> {
    if (!this.activeCoop) return;
    this.activeCoop.participantIds = this.activeCoop.participantIds.filter((id) => id !== att.userId);
    if (this.activeCoop.participantIds.length < 2) {
      this.activeCoop = null;
    }
    await this.persist();
    await this.scheduleNextAlarm(nowMs);
    this.broadcast({ type: "COOP_UPDATED", podId: att.podId, coop: this.activeCoop });
  }

  private async handleCoopDriftBreach(att: SocketAttachment, nowMs: number): Promise<void> {
    if (!this.activeCoop || this.activeCoop.status !== "active") return;
    if (!this.activeCoop.participantIds.includes(att.userId)) return;
    if (this.activeCoop.flameBrokenAt) return;
    this.activeCoop.flameBrokenAt = new Date(nowMs).toISOString();
    this.activeCoop.flameBrokenBy = att.userId;
    await this.persist();
    this.broadcast({ type: "COOP_FLAME_BROKE", podId: att.podId, coop: this.activeCoop });
  }

  private async scheduleNextAlarm(nowMs: number): Promise<void> {
    let nextAt: number | null = null;
    for (const rec of this.members.values()) {
      if (rec.presence.status !== "offline") {
        nextAt = nextAt === null ? rec.leaseExpiresAtMs : Math.min(nextAt, rec.leaseExpiresAtMs);
      }
    }
    if (this.activeCoop && this.activeCoop.status === "active") {
      const endsMs = Date.parse(this.activeCoop.endsAt);
      if (!Number.isNaN(endsMs)) {
        nextAt = nextAt === null ? endsMs : Math.min(nextAt, endsMs);
      }
    }
    if (nextAt !== null) {
      await this.ctx.storage.setAlarm(Math.max(nowMs + 1000, nextAt));
    }
  }

  private send(ws: WebSocket, env: WireEnvelope): void {
    try {
      ws.send(JSON.stringify(env));
    } catch {
      // socket closed
    }
  }

  private sendToUser(userId: string, env: WireEnvelope): void {
    const payload = JSON.stringify(env);
    for (const ws of this.ctx.getWebSockets(userId)) {
      try {
        ws.send(payload);
      } catch {
        // socket closed
      }
    }
  }

  private broadcast(env: WireEnvelope): void {
    const payload = JSON.stringify(env);
    for (const ws of this.ctx.getWebSockets()) {
      try {
        ws.send(payload);
      } catch {
        // socket closed
      }
    }
  }
}

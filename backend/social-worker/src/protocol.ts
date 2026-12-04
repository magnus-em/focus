export type PresenceStatus =
  | "focusing"
  | "onBreak"
  | "scheduled"
  | "wellbeing"
  | "drifting"
  | "idle"
  | "restDay"
  | "ghost"
  | "offline";

export type VerificationKind = "verifiedDesk" | "offScreen" | "manualTimer";

export interface PresenceSnapshot {
  userId: string;
  displayName: string;
  monogram: string;
  status: PresenceStatus;
  verification: VerificationKind;
  colorToken: string;
  categoryLabel?: string | null;
  headline?: string | null;
  blockStartedAt?: string | null;
  blockTargetEndAt?: string | null;
  unbrokenStreakStartedAt?: string | null;
  todayVerifiedMinutes: number;
  todayTotalFocusMinutes: number;
  dailyGoalMinutes: number;
  longestStretchMinutes: number;
  deepTargetMinutes: number;
  activeCoopID?: string | null;
  friendStreakDays: number;
  pactEnabled: boolean;
  seq: number;
  sentAt: string;
}

export interface CoopSession {
  id: string;
  podId: string;
  creatorId: string;
  participantIds: string[];
  startedAt: string;
  endsAt: string;
  sharedFlameStartedAt: string;
  flameBrokenAt?: string | null;
  flameBrokenBy?: string | null;
  status: "active" | "completed" | "cancelled";
}

export interface RewardEvent {
  id: string;
  kind: "cheer" | "overtake" | "ringClosed" | "coopCompleted" | "deskTap" | "eyesBack" | "wagerResult";
  fromUserId: string;
  fromName: string;
  emoji?: string | null;
  message: string;
  createdAt: string;
  read: boolean;
}

export interface WireEnvelope {
  type: string;
  podId?: string;
  clientNowMs?: number;
  serverNowMs?: number;
  presence?: PresenceSnapshot;
  members?: PresenceSnapshot[];
  coop?: CoopSession | null;
  targetUserId?: string;
  proposedEndsAtMs?: number;
  emoji?: string;
  privacyTier?: number;
  pactOptIn?: boolean;
  event?: RewardEvent;
  error?: string;
}

export interface WeeklyPodGoal {
  weekLabel: string;
  targetMinutes: number;
  completedMinutes: number;
  minutesByUser: Record<string, number>;
}

export function computeWeeklyPodGoal(
  weekLabel: string,
  weeklyVerifiedByUser: Record<string, number>,
  dailyGoalByUser: Record<string, number>
): WeeklyPodGoal {
  const userIds = new Set([...Object.keys(weeklyVerifiedByUser), ...Object.keys(dailyGoalByUser)]);
  let targetMinutes = 0;
  let completedMinutes = 0;
  const minutesByUser: Record<string, number> = {};
  for (const uid of userIds) {
    const daily = Math.max(60, dailyGoalByUser[uid] ?? 240);
    targetMinutes += daily * 5; // 5 goal-days per member = realistic cooperative weekly target
    const done = Math.max(0, Math.round(weeklyVerifiedByUser[uid] ?? 0));
    minutesByUser[uid] = done;
    completedMinutes += done;
  }
  return {
    weekLabel,
    targetMinutes: Math.max(300, targetMinutes),
    completedMinutes,
    minutesByUser,
  };
}

export const LEASE_TTL_MS = 150_000;
export const DESK_TAP_COOLDOWN_MS = 2 * 3600 * 1000;
export const DESK_TAP_MIN_STREAK_MS = 10 * 60 * 1000;
export const EYES_BACK_COOLDOWN_MS = 15 * 60 * 1000;
export const OVERTAKE_COOLDOWN_MS = 3600 * 1000;
export const OVERTAKE_HYSTERESIS_MINUTES = 15;

export function sanitizeHeadline(raw?: string | null): string | null {
  if (!raw) return null;
  let s = raw.trim();
  if (!s) return null;
  s = s
    .replace(/https?:\/\/\S+/g, "")
    .replace(/\b[\w.-]+@[\w.-]+\.\w+\b/g, "")
    .replace(/\/Users\/\S+/g, "")
    .replace(/~\/\S+/g, "")
    .replace(/\s+/g, " ")
    .trim();
  if (!s) return null;
  return s.length > 60 ? s.slice(0, 59) + "…" : s;
}

/**
 * Server-side defense-in-depth redaction matching FocusCore's SocialPrivacyTier (0..3).
 */
export function redactPresence(
  p: PresenceSnapshot,
  tier: number,
  pactOptIn: boolean
): PresenceSnapshot {
  if (p.status === "ghost") {
    return {
      ...p,
      status: "ghost",
      verification: "manualTimer",
      colorToken: "soft",
      categoryLabel: null,
      headline: null,
      blockStartedAt: null,
      blockTargetEndAt: null,
      unbrokenStreakStartedAt: null,
      todayVerifiedMinutes: 0,
      todayTotalFocusMinutes: 0,
      longestStretchMinutes: 0,
      activeCoopID: null,
      pactEnabled: false,
    };
  }
  const allowDrift = tier >= 3 && pactOptIn && p.pactEnabled;
  return {
    ...p,
    status: p.status === "drifting" && !allowDrift ? "focusing" : p.status,
    verification: tier >= 1 ? p.verification : "manualTimer",
    colorToken: tier >= 1 ? p.colorToken : "blue",
    categoryLabel: tier >= 1 ? (p.categoryLabel ?? null) : null,
    unbrokenStreakStartedAt: tier >= 1 ? (p.unbrokenStreakStartedAt ?? null) : null,
    headline: tier >= 2 ? sanitizeHeadline(p.headline) : null,
    pactEnabled: allowDrift,
  };
}

/**
 * Anti-gaming velocity check: verified focus minutes cannot grow faster than wall clock.
 */
export function isVelocityPlausible(
  prev: { verifiedMinutes: number; atMs: number } | undefined,
  nextVerifiedMinutes: number,
  nowMs: number
): boolean {
  if (nextVerifiedMinutes < 0 || nextVerifiedMinutes > 1440) return false;
  if (!prev) return true;
  if (nextVerifiedMinutes <= prev.verifiedMinutes) return true;
  const elapsedMinutes = Math.max(0, (nowMs - prev.atMs) / 60_000);
  const delta = nextVerifiedMinutes - prev.verifiedMinutes;
  return delta <= elapsedMinutes * 1.05 + 3;
}

export function canSendDeskTap(
  sender: PresenceSnapshot | undefined,
  recipient: PresenceSnapshot | undefined,
  lastTapAtMs: number | undefined,
  nowMs: number
): boolean {
  if (!sender || !recipient || sender.userId === recipient.userId) return false;
  if (sender.status !== "focusing" || sender.verification === "manualTimer") return false;
  if (!sender.unbrokenStreakStartedAt) return false;
  const streakMs = nowMs - Date.parse(sender.unbrokenStreakStartedAt);
  if (Number.isNaN(streakMs) || streakMs < DESK_TAP_MIN_STREAK_MS) return false;
  if (recipient.status !== "idle" && recipient.status !== "onBreak") return false;
  if (lastTapAtMs !== undefined && nowMs - lastTapAtMs < DESK_TAP_COOLDOWN_MS) return false;
  return true;
}

export function canSendEyesBack(
  senderPact: boolean,
  recipient: PresenceSnapshot | undefined,
  lastNudgeAtMs: number | undefined,
  nowMs: number
): boolean {
  if (!senderPact || !recipient || !recipient.pactEnabled) return false;
  if (recipient.status !== "drifting") return false;
  if (lastNudgeAtMs !== undefined && nowMs - lastNudgeAtMs < EYES_BACK_COOLDOWN_MS) return false;
  return true;
}

export function shouldFireOvertake(
  previousLead: number | undefined,
  newLead: number,
  lastAlertAtMs: number | undefined,
  nowMs: number
): boolean {
  if (previousLead === undefined) return false;
  if (!(previousLead <= 0 && newLead >= OVERTAKE_HYSTERESIS_MINUTES)) return false;
  if (lastAlertAtMs !== undefined && nowMs - lastAlertAtMs < OVERTAKE_COOLDOWN_MS) return false;
  return true;
}

export function computeDailyPoints(
  verifiedMinutes: number,
  lockedGoalMinutes: number,
  longestStretchMinutes: number,
  deepTargetMinutes = 45,
  coopVerifiedMinutes = 0
): number {
  const goal = Math.max(60, lockedGoalMinutes);
  const deepTarget = Math.max(20, deepTargetMinutes);
  const bonus = Math.min(Math.max(0, verifiedMinutes), Math.max(0, coopVerifiedMinutes)) * 0.5;
  const focusPts = Math.min(200, (100 * (Math.max(0, verifiedMinutes) + bonus)) / goal);
  const deepPts = Math.min(100, (100 * Math.max(0, longestStretchMinutes)) / deepTarget);
  return Math.round(focusPts + deepPts);
}

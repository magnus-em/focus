import test from "node:test";
import assert from "node:assert/strict";
import {
  redactPresence,
  isVelocityPlausible,
  canSendDeskTap,
  canSendEyesBack,
  shouldFireOvertake,
  computeDailyPoints,
  computeWeeklyPodGoal,
  sanitizeHeadline,
} from "../src/protocol.ts";
import { renderLandingHTML } from "../src/landing.ts";

const basePresence = (overrides = {}) => ({
  userId: "u_magnus",
  displayName: "Magnus",
  monogram: "MA",
  status: "focusing",
  verification: "verifiedDesk",
  colorToken: "blue",
  categoryLabel: "SWE",
  headline: "Working on https://github.com/org/repo with me@yale.edu",
  blockStartedAt: new Date(1_796_000_000_000).toISOString(),
  blockTargetEndAt: null,
  unbrokenStreakStartedAt: new Date(1_796_000_000_000).toISOString(),
  todayVerifiedMinutes: 120,
  todayTotalFocusMinutes: 130,
  dailyGoalMinutes: 240,
  longestStretchMinutes: 50,
  deepTargetMinutes: 45,
  activeCoopID: null,
  friendStreakDays: 7,
  pactEnabled: true,
  seq: 1,
  sentAt: new Date(1_796_001_000_000).toISOString(),
  ...overrides,
});

test("sanitizeHeadline strips URLs, emails, and user paths", () => {
  const clean = sanitizeHeadline("Check https://secret.dev /Users/magnus/file.swift mail me@yale.edu");
  assert.equal(clean, "Check mail");
});

test("redactPresence enforces all 4 privacy tiers and Ghost Mode", () => {
  const drifting = basePresence({ status: "drifting" });

  const t0 = redactPresence(drifting, 0, true);
  assert.equal(t0.status, "focusing");
  assert.equal(t0.categoryLabel, null);
  assert.equal(t0.headline, null);
  assert.equal(t0.unbrokenStreakStartedAt, null);

  const t1 = redactPresence(drifting, 1, true);
  assert.equal(t1.status, "focusing");
  assert.equal(t1.categoryLabel, "SWE");
  assert.equal(t1.headline, null);

  const t2 = redactPresence(drifting, 2, true);
  assert.equal(t2.status, "focusing");
  assert.ok(t2.headline && !t2.headline.includes("https://") && !t2.headline.includes("me@yale.edu"));

  const t3 = redactPresence(drifting, 3, true);
  assert.equal(t3.status, "drifting");
  assert.equal(t3.pactEnabled, true);

  const ghost = redactPresence(basePresence({ status: "ghost" }), 3, true);
  assert.equal(ghost.status, "ghost");
  assert.equal(ghost.todayVerifiedMinutes, 0);
  assert.equal(ghost.categoryLabel, null);
});

test("isVelocityPlausible blocks impossible verified-minute jumps", () => {
  const t0 = 1_796_000_000_000;
  assert.equal(isVelocityPlausible({ verifiedMinutes: 60, atMs: t0 }, 70, t0 + 10 * 60_000), true);
  assert.equal(isVelocityPlausible({ verifiedMinutes: 60, atMs: t0 }, 200, t0 + 5 * 60_000), false);
  assert.equal(isVelocityPlausible(undefined, -5, t0), false);
  assert.equal(isVelocityPlausible(undefined, 2000, t0), false);
});

test("Desk Tap, Eyes Back, and Overtake obey cooldown and hysteresis guards", () => {
  const now = 1_796_001_000_000;
  const senderDeep = basePresence({ unbrokenStreakStartedAt: new Date(now - 15 * 60_000).toISOString() });
  const senderShallow = basePresence({ unbrokenStreakStartedAt: new Date(now - 3 * 60_000).toISOString() });
  const idlePeer = basePresence({ userId: "u_brother", status: "idle" });
  const driftingPeer = basePresence({ userId: "u_brother", status: "drifting", pactEnabled: true });

  assert.equal(canSendDeskTap(senderDeep, idlePeer, undefined, now), true);
  assert.equal(canSendDeskTap(senderShallow, idlePeer, undefined, now), false);
  assert.equal(canSendDeskTap(senderDeep, idlePeer, now - 60_000, now), false);

  assert.equal(canSendEyesBack(true, driftingPeer, undefined, now), true);
  assert.equal(canSendEyesBack(false, driftingPeer, undefined, now), false);
  assert.equal(canSendEyesBack(true, driftingPeer, now - 60_000, now), false);

  assert.equal(shouldFireOvertake(-1, 10, undefined, now), false);
  assert.equal(shouldFireOvertake(-1, 16, undefined, now), true);
  assert.equal(shouldFireOvertake(-1, 20, now - 60_000, now), false);
});

test("computeDailyPoints enforces 60m goal floor, 1.5x Co-Op bonus, and 300-pt cap", () => {
  assert.equal(computeDailyPoints(30, 5, 30, 45, 0), 117);
  assert.equal(computeDailyPoints(120, 240, 45, 45, 0), 150);
  assert.equal(computeDailyPoints(120, 240, 45, 45, 120), 175);
  assert.equal(computeDailyPoints(999, 60, 200, 45, 500), 300);
});

test("renderLandingHTML renders 1-click download and escaped Pod invite deep link", () => {
  const html = renderLandingHTML({
    downloadURL: "https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg",
    inviteCode: "BROS-42K",
    podName: "Brothers <HQ>",
  });
  assert.match(html, /Join Brothers &lt;HQ&gt; on Focus/);
  assert.match(html, /Focus\.dmg/);
  assert.match(html, /focus:\/\/pod\/join\?code=BROS-42K/);
  assert.match(html, /BROS-42K/);
});

test("computeWeeklyPodGoal aggregates cooperative verified minutes fairly", () => {
  const goal = computeWeeklyPodGoal(
    "This week",
    { u1: 900, u2: 780 },
    { u1: 240, u2: 180 }
  );
  assert.equal(goal.targetMinutes, 240 * 5 + 180 * 5);
  assert.equal(goal.completedMinutes, 1680);
  assert.equal(goal.minutesByUser.u1, 900);
});

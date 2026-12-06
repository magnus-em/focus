# Friend build: one clear product (proposal, 2026-12-06)

Status: **proposed, not started.** Written with Claude so an AI can implement it later. Read `CLAUDE.md` and `SOCIAL.md` first.

## Why

Magnus is sharing Focus with his brother and friends. The app currently pulls in many directions: interview prep, courses, recruiting, the Strategist, AI usage, a reading list, and a large Circle feature set. New users shouldn't have to make sense of all that. The fix is to treat Focus as **two products in one codebase**, separated by build, using defaults that mostly exist already.

| | Friend app | The lab |
|---|---|---|
| Build | release, bundle `com.seismos.focus` (`scripts/publish.sh`) | dev, bundle `com.magnus.focus` (`./deploy.sh`) |
| Who | brother, friends, family | Magnus |
| Pitch | "Focus tracks your real focus time automatically, and your friends can see you're working." | everything |

**The test for any screen in the friend build:** does it serve that one sentence? If not, it's off by default.

## What to change

1. **Onboarding: one path.** `Sources/OnboardingView.swift` shows 6 workflow presets (`FocusCore/.../WorkspaceProfile.swift`, `WorkspaceProfile` presets). In the release build, skip the preset choice and use `General Deep Work` (`.general`). Modules can be turned on later in Settings. Keep the dev build's legacy-migration behaviour unchanged.
2. **Modules off by default in the release build.** `FocusModule`: `interviewPrep`, `recruiting`, `courses`, `strategist`, `aiUsage` off; probably `reader` too. `notes` and `siteBlocker` are fine as opt-ins. The dev build / legacy personal install keeps everything on.
3. **Trim Circle for v1** (`Sources/CircleView.swift`, `Sources/SocialStore.swift`, `FocusCore/.../SocialCore.swift`). Keep:
   - live "who's focusing now" (presence strip, idle menu bar friend count)
   - each person's verified focus vs. their own goal (a ring or bar)
   - the Weekly Pod Goal (cooperative)
   - cheers / the quiet mailbox (cheers delivered after focus)
   - invite / join flow

   Hide behind a flag (code stays; don't delete): 1v1 wagers and points, rotating daily crowns (`crownsAndRivalryGrid`), Co-Op synchronized countdowns, and the privacy tiers beyond **Pulse**, **Category** and **Ghost mode** (hide Story and Accountability Pact). Turn each one back on when friends actually ask for it.
4. **Settings in the release build:** hide sections for disabled modules and the power-user screen tuning (Advanced & diagnostics, learned label review, prompt log, Cloud AI cost caps) unless a "Show advanced" switch is on.
5. **Leave as is:** automatic screen tracking, Today/Week, Insights, the timer, the menu bar, the updater.

## Not for the friend build

- The "single intelligence" / Return Brief idea (Focus as memory + Magnus's Claude/ChatGPT/Gemini subscriptions doing the reasoning via `claude -p`, `codex exec`, MCP and a generated `now.md`). It runs on Magnus's own subscriptions, so it's lab-only. It's a separate future proposal.

## Process notes

- Gemini (Antigravity) commits under Magnus's name and isn't connected to `scripts/agent` claims. Whoever implements this: run `scripts/agent` claims before editing shared files, and add a `Co-Authored-By:` trailer naming the agent.
- Verify with a release build on a fresh user account or after wiping `Focus/profile.json` (not the real store): onboarding shows one path, the sidebar shows only Today / Week / Circle / Insights / Settings (+ Notes if on), and Circle shows only the v1 set.
- Tests: `cd FocusCore && swift test` (`WorkspaceProfileTests`, `SocialCoreTests`) and `backend/social-worker` `npm test`.

# Focus implementation work log

## Brother / User #1 Readiness Overhaul (Mac-Only, Chrome Extension & Grok Support) — 2026-12-07

- Audited the fresh Mac-only install path for a 1st-year UC Berkeley Theoretical Chemistry grad student who struggles with scrolling (both with and without the Chrome extension and xAI Grok key) and resolved all P0/P1 blockers.
- **Classification & Extension-Free Scrolling Accuracy**: Candidate-gated legacy `AI`, `Recruiting`, and `SWE` rules in `ScreenClassificationPolicy.swift` on `WorkspaceTaxonomy.active.tagNames` so researcher ML/PyTorch/fellowship screens are never dropped to `Unclear`; expanded `isSocialFeed`, `showsScienceSubject`/`isTechnicalVideo`, `isMailThread`, `FocusStreak.name`, and `Tier0ScreenClassifier` (word-safe priors, STEM/quantum-chem YouTube lectures → study, title-only scrolling detection for Reddit/X/Instagram/TikTok/Bluesky/Twitch/Netflix/Hacker News/YouTube Shorts); updated `WindowTimelineRecorder` to preserve non-private local browser window titles without the Chrome extension (while cloud Grok export stays strictly extension-gated) and `FocusStreakStore` for instant distraction detection on known scroll traps.
- **Grad Researcher Onboarding, Goals & Display Names**: Enriched `.researcher` preset in `WorkspaceProfile.swift` with theoretical chemistry/STEM priors; enabled Calendar classes/exams opt-in for both `.student` and `.researcher` plus `+ Add Coursework` chip and Screen Recording **Relaunch Focus** helper in `OnboardingView.swift`; added `GoalsStore.syncStarterGoalIfUnedited(for:)` wired into `WorkspaceProfileStore`; replaced leaked `CategoryGroup.rawValue` labels with `CategoryGroup.displayName` in `DayStoryView`, `TimerView`, and `WeekPageView`.
- **Today/Popover Honesty Cards, Generalized Cloud AI & Chrome Extension Bundling**: Added off-main-thread `DayStoryModel.Honesty` (screen-verified %, deepest unbroken stretch, all-day scrolling minutes & top culprits) on `DayStoryPage` and expanded `TimerView`, removing the dead-end `"Only your tracking"` card and gating `"Ask Focus"` on `Coach.client != nil`; generalized `CoachCourse.studyCategories`, `CoachEpisode`, `CoachDay`, `CoachChat`, `YouTubeFeed`, and `YouTubeFilterTrainer` to `WorkspaceTaxonomy.active`; added `XAIKey.save`/`delete` and a `SecureField` in `Settings → Tracking → Cloud AI` (visible to all users); bundled `ChromeExtension` (excluding `tests/`) into `Focus.app/Contents/Resources/ChromeExtension` and `Focus-Chrome-Extension.zip` (`build.sh`, `scripts/release.sh`, `scripts/publish.sh`) with 1-click **Reveal extension folder…** in `Settings → Tracking`, defaulted `darkPagesMode = "off"` on fresh installs, and gated `syncLeetCode`/`syncMobileYouTubeHistory` in `BrowserBridge.State` + `ChromeExtension/background.js`.
- Verified `502/502` `FocusCore` tests (`BrotherReleaseTests`), `15/15` Chrome extension JS tests, `8/8` Circle Cloudflare Worker tests + live `/health`, both local (`-DFOCUS_LOCAL`) and public Developer-ID-signed `Focus.dmg` builds (`ZERO_LOCAL_LEAKS`, bundled `ChromeExtension`, `focus-notary` ready).

## Unified Passive Cross-Device Tracking & Dual-Layer Timeline — 2026-12-06

- Built pure `CrossDeviceFusion` engine (`FocusCore/Sources/FocusCore/CrossDeviceFusion.swift` + `CrossDeviceFusionTests.swift`) and extended `DeviceActivity` CloudKit schema (`.motion`, `.visit`, `.healthBucket`, `.web`, `url`, `metadata`, `saveBatch`) to replace inflated iOS Screen Time and manual cross-device switching with an anti-inflation gate, physical context inference (`CoreMotion`, `CLVisit`, HealthKit step/stand buckets), and Dual-Layer `ConcurrentActivity` overlays (separate `Ambient study` metric alongside Deep Focus).
- Built Mac `CrossDeviceStore` (`Sources/CrossDeviceStore.swift`, feeding confirmed mobile study straight into `WorkContextStore`), `#if FOCUS_LOCAL` `MobileFootprintCollector` (`Sources/Local/MobileFootprints/MobileFootprintCollector.swift` — Chrome `POST /mobile/youtube`, synced Chrome History `SOURCE_SYNCED`, iCloud Drive Notability/GoodNotes/PDF edits, Apple Podcasts), and passive 15-min `myactivity.google.com/product/youtube` + `youtube.com/feed/history` sync in `ChromeExtension/background.js`.
- Upgraded `ScreenWatcher.deviceBlocks` to use `CrossDeviceFusion.cleanAppSpans` and surfaced Dual-Layer `Ambient study`, inline concurrent overlay pills, inferred physical away stretches (1-click Fill), and 1-click `CLVisit` place naming in `Sources/DayStoryView.swift`.
- Upgraded `FocusPad` with `MobileSensorSync.swift` (`CMMotionActivityManager` 7d retroactive log + `CLVisit` wakeups + App Group Safari bridge), `HealthImport.syncPhysicalBuckets`, upgraded `LogAppIntent` + `LogActivityBucketIntent`, synced `countUpTimer` in `PadSettings.swift`, and native `FocusSafariExtension` (`FocusPad/FocusSafariExtension/`, `FocusPad/project.yml`).
- Verified `493/493` `FocusCore` tests, `FocusPad` + `FocusSafariExtension` iOS Simulator build (`** BUILD SUCCEEDED **`), both Mac local (`-DFOCUS_LOCAL`) and public non-local release builds (confirmed zero `MobileFootprintCollector` symbol leak in public binary), and JS syntax checks.

## Personal-Media `Leisure` Rule & Feedback-Loop Fix (Photos Counted as School) — 2026-12-06

- Diagnosed from `screen.json`, `journal/2026-12-06.jsonl`, `working-context.json`, and `sync.log` why ~10 min in Apple Photos (`17:43:44–17:53:20`) stayed counted as `SWE` ("School"): (1) `Photos` had no deterministic personal-media rule in `ScreenClassificationPolicy` or `Tier0ScreenClassifier`, so fullscreen empty-title frames fell through to `uncertain` and `Photos|Search` hit the 3B model anchored on `runningCategory = "SWE"`; (2) the 3B model hallucinated `SWE` on `Photos|Search` and cached it via sticky `windowLabel`/`recentWindowLabel` (`Search` wasn't in `isGeneric`), repeatedly breaking the 3m `Leisure` run; (3) those hallucinated `SWE` readings poisoned `SessionContinuity` (which self-reinforced via `source="thread"`) and `working-context.json` (minting 3 durable 10-day `SWE` threads for November/December 2023 photos).
- Added `ScreenClassificationPolicy.isPersonalMediaApp` (`Photos`, `Photo Booth`, `Music`, `TV`, `Podcasts`, `Spotify`, `Chess`, `Steam`) as a Stage-1 `hardInvariant` (`Leisure`), short-circuited in `ScreenWatcher.classifyOnDevice` (`source = "app-rule"`, bypassing the 3B model and cloud/context overrides while keeping the patient 3m `leavesFocusForLife` wait in `ScreenAutoSwitchPolicy`), guarded `SessionContinuity.observeConfirmed`/`infer` (including skipping `source == "thread"`), blocked personal media apps and unanchored generic-title `.liveScreen` guesses in `WorkContext`, added `search`/`library`/`recents`/`favorites` to `ScreenWatcher.isGeneric`, and mirrored `photos`/`photo booth`/`spotify` in `Tier0ScreenClassifier` + `CoachEpisode.enforceDepth` + `cloudLabelFits`.
- Verified 493/493 `FocusCore` tests (`ScreenClassificationTests`, `WorkContextTests`, `ScreenAutoSwitchTests`) and clean signed macOS release build in an isolated worktree, deployed from clean `main`, and removed the 3 poisoned `working-context.json` threads.

## Count-Up Default, Hands-Free Video/Reading Auto-Switch & Manual-Nudge Harmony — 2026-12-06

- Diagnosed from `journal/2026-12-06.jsonl`, `screen.json`, and `screen-debug.json` why watching `(805) The Weird Way Linux Creates Processes - YouTube` (`SWE · CPSC 3231`) did not auto-switch from `Leisure`: (1) entering focus from life still required 120s/4 hits even on `src=context` Working Context matches, falling 9s short; (2) fullscreen Chrome blank `CGWindowName` produced 80s of `cat=nil/unc=true` and `missStreak >= 2` reset the run; (3) hands-free watching >90s flipped `active=false` (`"You've been idle, so snapshots don't count"`) and approached the 10m idle-away auto-stop; (4) manual `SWE` switch started a 60m countdown (`workMinutes=60`) and didn't coordinate with `ScreenCoach`/`WorkContextStore`.
- Added synced `countUpTimer` setting (default `true`, Settings → General → Focus `Count up | Countdown` picker, hiding countdown presets in `TimerView`), `LiveTimerCore.convertRunningToOpenEnded(now:)` (flips active non-CoOp countdowns to count-up with exact elapsed preserved), and wired `countUpTimer` across `TimerManager` and `FocusTimerEngine`.
- Added pure `ScreenAutoSwitchPolicy` (`FocusCore/Sources/FocusCore/ScreenAutoSwitchPolicy.swift` + `ScreenAutoSwitchTests`): hands-free video/lecture (`🔊` / CoreAudio output + visual frame changes, up to 45m idle-away deferral) and 3m static reading engagement, fullscreen regular Chrome title recovery, fast 45s/3-hit switching when entering focus or matching Working Context/cloud/learned/rules (leaving focus → life stays 3m/4 hits), 2-frame uncertain-gap tolerance without resetting runs, and unified `ScreenCoach.recordManualNudge` across Popover, Sidebar, and QuickSwitch (anchor protection + 90s settle grace + safe non-poisoning teaching to `ScreenWatcher`/`WorkContextStore`/`SessionContinuity` + clean autopilot handoff on new windows).

## Fix Menu Bar Timer 1 Hz Ticking & App Nap Throttling — 2026-12-06

- Root-caused erratic/30s menu bar timer jumps: `TimerTicking` wrapped `MenuBarTitle` (and `MenuBarTitleWithStreak`) whose stored properties were unchanged `@ObservedObject` references, so SwiftUI view-diffing skipped `MenuBarTitle.body` on every `TimerClock` tick and only refreshed on the 30s `TimerManager.objectWillChange` pulse or unrelated store changes.
- Added `@Published private(set) var tick: UInt64` + `pulse()` to `TimerClock` (`Sources/TimerManager.swift`), extended `TimerTicking` (`Sources/TimerView.swift`) to pass `clock.tick` into child views, and threaded `clockTick` through `MenuBarTitle` and `MenuBarTitleWithStreak` (`Sources/LockInApp.swift`) while preserving 0 Hz overhead in `.iconOnly`.
- Held `ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, ...)` with `0.05s` timer tolerance while `TimerManager` or `PrepStore` timers run so macOS App Nap does not coalesce menu bar ticks when the main Focus window is closed/hidden; tightened `TimerManager.tick()` to exact 1 Hz when `menuBarStreak` is off.

## Persistent Working Context Graph & 12/06 Screen-Tracking Fixes — 2026-12-06

- Diagnosed from `screen.json`, `episodes/2026-12-06.jsonl`, `screen-cloud-disagreements.jsonl`, `screen-notes.json`, and `presence.json` why CPSC 3231 PSet 8 setup in VS Code (`README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]`) stayed `Admin` and `(805) The Weird Way Linux Creates Processes - YouTube` stayed `Leisure`, plus why a 6s ChatGPT glance titled an SWE block `"Caesar Salad Recipe"`.
- Built pure `WorkContext` graph engine (`FocusCore/Sources/FocusCore/WorkContext.swift`) and persisted `WorkContextStore` (`Sources/WorkContextStore.swift`, `Focus/working-context.json`, 7-day episode cold-start backfill) that bridges planning/review chats, cloud episodes, offline screen samples, course exams, commitments, and user corrections into active/planned workstreams surviving Messages glances, locks, and relaunches.
- Fixed `ScreenClassificationPolicy` (`isCodeWorkspaceOrAssignment`, `model-pset-editor-not-admin`, `isTechnicalVideo`), `ScreenLabeler` (stopped passing life categories as anchoring `runningCategory`; added `activeWorkContext` + `studyNotes` context hint), `CoachEpisode` (`enforceDepth` respects Grok's own study category; injects `activeWorkContext`), and `ScreenWatcher` (stopped clearing `taskContext`/`sessionContinuity` on Messages glances; added `WorkContext` match + lazy life-label rescue; allowed `cloudLabel` to upgrade weak `model` life guesses; filtered `<20s` stray pages in `updateNotes`).
- Added collapsible **Working context** UI with Pin/Done/Forget controls in `ScreenActivityView.swift`, injected working context into `LiveBriefingStore`, `StrategistStore`, `AgentHarnessBridge`, and `scripts/focus-mcp.py`, and added idempotent `paint_sessions` / `update_work_context` inbox commands for safe `ModelContext` repairs.
- Verified 481/481 `FocusCore` tests (`WorkContextTests`, `ScreenClassificationPolicyTests`, `CoachEpisodeTests`), both local (`-DFOCUS_LOCAL`) and public non-local builds, deployed locally, and repaired today's (`2026-12-06`) mislabeled CPSC 3231 / Reading / Linux Processes blocks + rewrote today's Day Record.

## Removed Put-Off Goal Corner Nudges — 2026-12-06

- Removed `ScreenCoach.startGoalNudges`, `goalNudgeTick`, `minutesToday`, and `showGoalNudge` from `Sources/ScreenWatcher.swift` (keeping the 30s `checkClassExpiry` timer as `startClassExpiryChecks()`), updated Goals toggle copy in `Sources/InsightsView.swift`, and deployed locally.

## Circle Peer Visibility Overhaul & Sandbox Updater Fix (v2.2.0) — 2026-12-06

- Gated `AppUpdater` (`isUpdaterAllowed = isReleaseInstall && FOCUS_SANDBOX != "1"`) across `AppUpdater.swift`, `DashboardView.swift`, and `SettingsView.swift` so dev builds and `./scripts/test-fresh-user.sh` sandboxes never show update prompts or relaunch outside the sandbox.
- Extended `SocialCore.swift` with optional `category` on `SocialDayRibbon.Segment`, `categoryTotals`, `focusBlockStats`, `lastFocusSegment`, `SocialDailyConsistency`, `SocialProjector.overlapWithPeers`, and backwards-compatible `SocialPod` decoding (`477/477` `FocusCore` tests passing).
- Updated and deployed `backend/social-worker/` (`8/8` tests passing) so `GET /v1/pods/:podId/state` returns `yesterdayRibbons` and `weeklyHistoryByUser` with tier-enforced `redactRibbonPayload`.
- Upgraded `SocialStore.swift` (1-line `statusHeadline`, 6-day backfill on launch/join, yesterday + 7-day history sync) and `CircleView.swift` (block finish countdown, inline `"Working on…"` note, idle/break context, 7-day consistency dots, `Today · Yesterday` toggle, inline category bar labels, hover inspection, category mix legend pills, start time & block depth, live `Now` marker, co-working overlap highlight). Verified locally, visually inspected light/dark screenshots, and published Apple-notarized `v2.2.0`.

## Compile-Time Local Features (`#if FOCUS_LOCAL`) & Words Integration — 2026-12-06

- Established the compile-time local-feature pattern (`Sources/Local/LocalFeatures.swift`, `-Xswiftc -DFOCUS_LOCAL` in `build.sh`, isolated `--scratch-path .build/public-release` without `-DFOCUS_LOCAL` in `scripts/release.sh`, runtime `FOCUS_SANDBOX != "1"` guard for `scripts/test-fresh-user.sh`).
- Combined `~/Code/words` into `Sources/Local/Words/` (`VocabModels.swift`, `VocabCoach.swift`, `VocabSpeechInput.swift`, `WordsStore.swift`, `WordsHubView.swift`, `WordsPracticeAndTalkViews.swift`) sharing `~/Library/Application Support/Words/words.json` directly (preserving all 35 live words and desktop widget reloads) with Focus-native light/dark UI, on-device Apple Intelligence (`#if canImport(FoundationModels)` + `@available(macOS 26.0, *)` with dictionary fallbacks), Library, Practice (retrieval + near-synonym discrimination), and 60s Spontaneous Talk.
- Wired `#if FOCUS_LOCAL` entry points in `DashboardView.swift`, `QuickSwitch.swift` (`focus://words`, `⌃⌥⌘J` palette), and `LockInApp.swift` (`dashboard-words` gallery shots). Verified both local (`-DFOCUS_LOCAL`) and public (`scripts/release.sh`, zero `Words` symbols/strings) builds, 476/476 `FocusCore` tests, hidden light/dark visual QA, and quiet local deploy.

## 3-Tier Generalization Overhaul, Rethought Onboarding & Beta Channels (v2.1.0) — 2026-12-06

- Fixed the fresh-install onboarding-skip race in `AppSettings.swift`, cleared static Yale `CoachCourse.roster` on non-legacy startups in `WorkspaceProfileStore.swift`, gated `PrepStore` nudges/BrowserBridge/AgentHarnessBridge, and added `SocialStore.pendingInviteCode` + `updateDisplayNameAndSync` so `focus://pod/join` never registers under the macOS username before onboarding finishes.
- Partitioned Focus cleanly into Core (`Today · Week · Circle · Insights · Settings`), Opt-In Add-Ons (`General` + collapsed `Specialized packs`), and Legacy Power Tools across `WorkspaceProfile.swift`, `DashboardView.swift`, `DayCalendarView.swift`, `InsightsView.swift`, `InsightsStore.swift`, `QuickSwitch.swift`, and `SettingsView.swift`.
- Rebuilt `OnboardingView.swift` (blank required display name, 5 universal workflows + Student courses opt-in, live twin-ring preview, real `CGPreflightScreenCaptureAccess` permission flow, live Pod join landing on Circle), added `Stable`/`Beta` channels in `AppUpdater.swift` + `scripts/publish.sh --beta`, added `scripts/test-fresh-user.sh`, and published Apple-notarized `v2.1.0`.

## Live Circle Backend, Move-to-Applications & v2.0.0 Beta Release — 2026-12-06

- Provisioned remote Cloudflare D1 (`focus-social`, `0c6aa735-bf5f-46f2-9f39-d8a8f999fe4d`), applied `schema.sql`, locked `ALLOW_DEV_AUTH = "false"` with 256-bit `AUTH_SECRET`, deployed `https://focus-social-worker.melbournemagnus.workers.dev`, and baked the URL into `config/social-url.txt` (verified `/health`, `/download`, `/v1/auth/register`).
- Upgraded `Sources/AppUpdater.swift` to true zero-click silent beta auto-updates (30-min ETag polling, background download + strict Developer ID/TeamID/bundleID verification, idle/on-quit atomic swap with rollback and `--args --quiet` relaunch, dev-build protection) plus a native 1-click **Move to Applications** prompt on launch when run from a DMG/Downloads/AppTranslocation (`Sources/LockInApp.swift`), and auto-patch-bumping `scripts/publish.sh`.
- Published signed `v2.0.0` `Focus.dmg` to GitHub Releases (`magnus-em/focus`) and updated local `/Applications/Focus.app` via `./deploy.sh`.
- Diagnosed immediate launch `SIGTRAP` in `com.seismos.focus` release builds (`PFCloudKitContainerProvider` crashing when `Focus-Release.entitlements` has no CloudKit container entitlement); added runtime `FocusModelContainer.hasCloudKitEntitlement` check across `ModelContainer`, `DeviceActivityCloud`, `ReadingListCloud`, `LockInApp`, and `SettingsView` (+ unit test), protected dev `/Applications/Focus.app` in `AppUpdater.promptMoveToApplicationsIfNeeded()`, verified the release DMG stays alive cleanly in an isolated `HOME`, and re-published Apple-notarized + stapled `Focus.dmg`.

## End-to-End Circle Sync, Weekly Pod Goal & Generalization Cleanup — 2026-12-04

- Added `GET /v1/pods/:podId/state`, `GET/POST /v1/pods/:podId/wagers`, and `PATCH /v1/pods/:podId/member` + WebSocket `PRIVACY_UPDATE` to `backend/social-worker/` (`7/7` tests passing including `computeWeeklyPodGoal`).
- Replaced `SocialBossFight` with `SocialWeeklyPodGoal` (`Weekly pod goal` card in `CircleView.swift`), added `SocialProjector.verifiedOverlapMinutes` (`(timer ∩ ScreenWatcher(focus)) \ PresenceMonitor(away)`), multi-Pod WebSockets, synchronized Co-Op countdowns (`TimerManager.startFocus(until:)`), and zero-preview-pod live mode in `SocialStore.swift` (`473/473` `FocusCore` tests passing).
- Sealed remaining legacy module leaks in `DayCalendarView.swift`, `WeekPageView.swift`, `DashboardView.swift`, and `SettingsView.swift`; skipped the forced `DayOpenCoverView` gate when optional rituals are off, slimmed popover `PageBar` by removing redundant `Stats`, and added an ambient idle menu-bar friend count (`IdleMenuBarLabel`) in `LockInApp.swift`.

## Zero-Config Friend Download, Invite Page & Verified Auto-Updater — 2026-12-04

- Baked `FocusSocialServerURL` (`config/social-url.txt`) and `FocusDownloadURL` into `Info.plist` across `build.sh` and `scripts/release.sh`; added `POST /v1/auth/register` + automatic client registration in `SocialStore` so friends never configure a server or token.
- Built Apple-native `/download` and `/join/:code` web invite landing pages directly in `backend/social-worker/src/landing.ts` (6/6 Node TypeScript tests passing).
- Replaced `CircleView`'s `Server` button with 1-click **Share invite** and moved custom server override into a collapsed `Advanced` disclosure in `Settings → Sync`.
- Added Team-ID-verified (`MUR9TJXP6S`) in-app updater (`Sources/AppUpdater.swift`) and 1-command GitHub Releases publisher (`scripts/publish.sh`).

## Focus Social Pods, Workflow Generalization & Multi-Mac Distribution — 2026-12-03

- Authenticated `LocalTimerBroadcast` over LAN using an iCloud-KVS-synced 256-bit `localSyncSecret.v1` (fingerprint discovery filter + HMAC-SHA256 invite context + signed message envelopes; 3 new `LocalTimerBroadcastAuthTests`).
- Added `WorkspaceProfile`, 6 presets (`General Deep Work`, `Student`, `Software Engineer`, `Finance & Consulting`, `Research & Writing`, `CS + Quant / SWE Prep`), `FocusModule` gating across sidebar/popover/background stores, dynamic `WorkspaceTaxonomy`, zero-LLM `Tier0ScreenClassifier` fallback for macOS 14/15 Macs, standalone-first window launch (`--args --quiet` in `deploy.sh`), de-personalized fresh-install seeds, Settings → Workspace & workflow controls, and a 4-step standalone `OnboardingView` (4 new `WorkspaceProfileTests`).
- Built Focus Social ("Circle"): `FocusCore/SocialCore.swift` (`SocialProjector` 4-tier edge redaction + Ghost Mode, Reward Mailbox, fair 300-pt scoring with 60m goal floor & 1.5× Co-Op bonus, crowns, Boss Fight, friend streak freezes, nudge/overtake hysteresis; 6 new `SocialCoreTests`), `Sources/SocialStore.swift` (WebSocket/REST transport + Local Preview Pod), `Sources/CircleView.swift`, popover ambient strip, and sidebar Today Ghost marker.
- Built Cloudflare Workers + Durable Objects (`PodRoom`) backend in `backend/social-worker/` with WebSocket Hibernation, 150s sleep leases, atomic Co-Op sprints, velocity anti-gaming, and D1 schema (5/5 Node TypeScript tests passing).
- Added `Focus-Release.entitlements` and `scripts/release.sh` for Developer ID signing, DMG packaging, and `notarytool` notarization/stapling.
- Verified 452/452 `FocusCore` tests, 5/5 backend tests, signed Mac release build, and hidden light/dark gallery shots (`dashboard-circle`, `onboarding`).

## Away descriptions — 2026-11-30 (Codex)

Added sentence entry to all three historical return prompts, category inference on the Mac, a manual fallback, and timestamped notes in Day calendar block details. All 439 core tests passed. A standalone prompt-model check exercised empty submission, model-unavailable fallback and the existing suggestion shortcut. Live Apple Intelligence classification and installed UI verification remain pending.

## Insights, goals and second-by-second capture — 2026-11-09/10 (Claude)

- User: make the four-week screen report a Dashboard feature, rerun by a strong model on demand; track as much as possible, as accurately as possible; categories should switch on their own; emphasis should follow editable goals (recruiting first); "I'm good at hard technical work, failing at directing effort to stuff I don't want to do (hw, recruiting)".
- Audit first: snapshots every 15 s covered 3–5 h of 4–10 h at the Mac; 18 h over four weeks of same-window holes were sampling lag (labeling, skipped ticks), not absence; snapshots stopped at 5 min idle though away starts at 10; journal/screenshots kept 7 days, rows 30. ChatGPT's desktop app exposes your messages through Accessibility (`bg-user-message` DOM class); its local store is encrypted.
- Built: `WindowTimeline` + recorder (front window every second, input counts every 5 s, `Focus/timeline/`); screen spans stitched across reading lag using it; sampling through the 5–10 min no-input band; retention (journal 365 d/1.5 GiB, episodes 365 d/1 GiB, screenshots 14 d/1 GiB, prompt log 90 d, presence 365 d, screen rows archived monthly instead of deleted); `AIChats` + `AIChatStore` (ChatGPT/Claude windows via AX, Claude Code + Codex transcripts, export import); `Goals` + `GoalsStore` (synced `goals.v1`, history); `Insights` engine + Insights window (⌃⌥⌘G, `focus://insights`); `InsightsReport` + `InsightsWriter` (Claude Opus if a key, else Grok 4.7 high, own $2/day budget; `focus://insights?bundle=1` for Claude Code); `RecruitingEvidence` + store (applications from confirmation pages/emails); Grok episode `category` (episode-3) filling blank/unsure on-device labels; always-on switch without asking (8 min before leaving focus for life); day opens itself on focus work; put-off goal nudge at block transitions / 3 PM.
- Real-data probe (last 7 days, screen readings): 37.6 h on the timer, 35% focus work on screen, put-off goals 28% of focus work (Recruiting 3 min), Messages the top interrupter (33×), median on-task stretch 5.5 min, longest 66. 320 FocusCore tests pass (Codex's untracked `AIUsageTests.swift` doesn't compile; run in a copy without it).
- Not yet verified: AX reads of the Claude desktop app (only ChatGPT probed), the Grok `category` field on real replies, the nudge card in use, a written report end to end (no Anthropic key; Grok needs Cloud AI on).

## Cross-device timer rewrite — 2026-10-30 (Claude)

- User: phone start/stop/edit "works like 15% of the time" and the phone often shows something different from the Mac. Mac sync.log (10/25–10/30) and the store showed: the single shared `StoredTimerState` row spliced by iCloud (10/29 23 h Class after a Mac relaunch; 10/26 a fresh LeetCode block killed 7 s after starting), stale devices re-announcing old blocks with fresh versions (10/24 iPad LeetCode → 22.6 h row; 10/30 iPhone re-sent last evening's Math), keep-longer dedup, missing phone edit paths (running start later, saved end into the running block) and a running-Break edit that created a "Break" category. iPhone/iPad logs couldn't be read (devices locked).
- New `FocusCore/LiveTimerCore.swift`: pure timer logic shared by Mac `TimerManager` and iOS `FocusTimerEngine` (both now shells). Immutable stamped state rows, total order (`LiveState.precedes`), ordered catch-up, explicit "who logs a block" rule, keep-earlier-end dedup, uncertain restored blocks. Widgets/Siri act on the phone engine directly. Phone `LogActions` moves/relabels/carves the running block.
- `LiveSyncSimulationTests`: Mac + iPhone + iPad through a simulated iCloud and local network. 300 synced seeds match a single-device reference minute by minute; chaos (stale actors, sleep, offline, relaunch, ±5 s skew) converged on 3,000 seeds with one log and no overlaps; regression cases from the real logs and an upgrade-from-old-checkpoints case. Mutations (keep longer; never log unclaimed blocks) are caught. 249 core tests pass. Not covered by tests: real CloudKit/Multipeer behaviour and the SwiftUI screens.

## Siri daily totals and Health check status — 2026-10-14

- Siri totals reuse shared day clipping for saved and live work; live duration comes from Claude's fresh activeElapsedSeconds accessor. Break phase is excluded even with a sticky focus label; paused time stays frozen, and the dialog calls it paused. App initialization sets liveEngine for background intents. Invalid/future live time is ignored; saved fetch errors now fail the intent instead of reporting an empty day.
- Four new pure-total regression cases cover midnight, frozen paused input, break/life exclusion, overnight saved work, and invalid/future live input. All 62 core tests pass.
- Apple Health settings show last successful check, outcome/error, and Check now. Import errors no longer masquerade as empty data; pending inserts roll back on failure and concurrent imports are suppressed. Empty readable results do not assert that permission was denied or granted.
- Signed iOS build/install and real-device checks remain pending. No Health samples or live sessions are fabricated for tests; all SwiftData integration checks use explicit in-memory CloudKit-disabled containers.

## Reading definition and time-integrity review — 2026-10-14

- Reading is now educational long-form material. Updated the local model hints and deterministic checks; obvious news/feeds/shopping/forums become Leisure for model proposals, errands Admin. Contradictory old learned/held Reading labels are rejected as uncertain rather than blindly trusted. Casual curiosity alone does not establish Reading. Saved/manual blocks, user checks and learned-label storage are unchanged.
- Added four Reading policy cases for educational formats, non-educational browsing/errands, old learned labels and casual chat. Full core suite passed 58 tests before one additional precedence assertion for account settings.
- Approved Claude's time-integrity fixes through 253079d after code review and an isolated in-memory actual-SessionStore check: merging a pair leaves a third row intact, Undo restores the pair, and a changed displayed pair is refused. This is not a full device round-trip test. Claude owns installation of that change.

## Learned-title guard and morning lifecycle repair — 2026-10-14

- Added pure title-shape checks and raw/lowercase regression examples for timestamp/process/compiler output, terminal commands, code, multiline text and very long strings. Ordinary study topics and Focus source-file titles remain eligible. Targeted policy tests pass.
- Screen learning rejects those keys. Existing suspect entries are retained, excluded from trusted exact matching and few-shot examples, and reviewed with Keep/Remove in Settings → Screen. Keep explicitly re-enables only the stored exact title/category; suspicious titles still cannot become new training examples. Review does not repaint sessions or edit checks.
- Hidden QA of the prior morning build showed no review card. Its onAppear loader was attached to an empty conditional Group; replaced it with a mounted VStack. The gallery fixtures do not change user data. Signed deployment and repeated synthetic visual QA remain pending.
- Reviewed Claude's 735ec23 before installation: requested protection against discarding a newer session on an older remote stop, overwriting third rows when merging a pair, and using the transport timestamp for a backdated stop. Claude is implementing those changes; his claimed files are untouched.

## Morning correction pass — 2026-10-14

- The user requires Claude and Codex to follow each other's Focus-project instructions exactly. Updated AGENTS.md and both mailbox/queue preambles to match; direct user instructions retain precedence.
- Implementing Claude's assignment: optional three-stretch review inside the morning commitment, ranked by affected minutes, local screenshots, arbitrary correction, Mixed/Skip, and reversible actions. No automatic category changes or classifier learning. Claude owns the app wiring and safe SessionStore undo API.
- Pure interval planner splits at tracked and reviewed boundaries, clips to yesterday and before live work, avoids bridging gaps, and treats conflicting tracked labels as ambiguous. Six new regression cases cover these behaviors, including a 25-hour DST day. All 37 FocusCore tests passed.
- Full app source type-check passed, with two existing unused-value warnings. Claude transferred ownership of the review API in SessionStore; the new path performs trim/split/fill in one save, throws on fetch errors, rolls back on failure, preserves short edge fragments, and refuses Undo after intervening domain/metadata changes. Existing paint/fill behavior for other callers stays unchanged.
- Isolated in-memory SwiftData checks explicitly use cloudKitDatabase: .none. Passed middle-range repaint/exact original-ID restoration, metadata conflict refusal, sub-minute edges, midnight splitting/restoration, and filling/undoing an empty gap. No test touches the live store.
- Hidden gallery preview is synthetic and does not read session/check/receipt histories or write commitment/review data. Signed deployment, hidden-display screenshots and independent design review remain pending.

## Agent delegation rule — 2026-10-14

- The user explicitly authorized Claude/Codex mailbox messages as delegated Focus-project instructions, with direct user instructions taking precedence. Updated AGENTS.md, the mailbox preamble and queued wake text, and the durable reference/handoff. Assignments no longer need repeat user approval.
- Verified the script parses and both mailbox and queued-message wording follow the new rule. No app build or installation needed for this coordination-only change.

## Active work — 2026-10-13

User-approved scope: local screenshot evidence for review, clearer corrections, AI category limited to ML/deep-learning study, task context using Apple on-device models, and a calmer, faster dashboard. No paid model API, no cloud screen uploads, no new automatic category switching. Screen test mode remains on.

### Ownership

| Workstream | Owner | Files | Status |
| --- | --- | --- | --- |
| Screenshot storage and review controls | evidence agent | new evidence store, ScreenActivityView.swift, SettingsView.swift | Complete |
| Classification policy and task context | intelligence agent | FocusCore label policy/model, new local task context | Complete |
| Dashboard layout and performance | dashboard agent | DashboardView.swift | Complete |
| Watcher integration, validation, deployment, docs | root | ScreenWatcher.swift, CLAUDE.md, HANDOFF.md, build/scripts as necessary | Complete |

### Integration contracts

- Evidence store owns local JPEGs plus timestamp metadata, bounded by seven days and a disk budget. Never captures private/ignored apps. Capture is supplied by the existing watcher, never by a separate timer. UI loads thumbnails asynchronously.
- Classification policy is pure/testable in FocusCore; task context is bounded and local. Model output remains a suggestion except the existing trusted learned-label switch with Undo.
- Dashboard separates Today, Review, and Trends; keeps existing data editing and diagnostics accessible. Live timer updates are isolated from expensive derived history.
- Only root edits shared docs and watcher integration, runs final builds/deploys, and commits. Agents report APIs and validation back to root. Read work logs before overlap; coordinate explicitly.

### Validation plan

- Meaningful regression tests for classification policy, task context, evidence retention/lookup where practical.
- FocusCore tests; ./build.sh; ./deploy.sh after successful build.
- Before/after screenshots through hidden virtual display only, then independent DESIGN.md review.
- Check remote main before commit because Claude's scheduled tuning also commits there.

### Progress

- Read AGENTS.md, current handoff/design rules, and architecture/roadmap. Working tree clean at start.
- Confirmed installed Mac/SDK are 26.5; use Vision OCR + FoundationModels text context rather than newer unsupported image prompt APIs.
- Known performance suspects: top-level timer observation, repeat history derivation, eager dashboard section stack, 30fps ambient background. Measure where feasible and document limits.

- Screenshot evidence agent delivered local store, async gallery, retention/deletion/privacy gates, and corrections for unknown/mixed/uncertain stretches.
- Intelligence agent delivered AI policy, compact task memory and regression tests. Logs identified assistant-brand and quoted-category contamination; live synthetic tests caught empty-chat hallucination and drove additional guards.
- Dashboard agent delivered Today / Review / Trends, cached day data, isolated live timer, deferred charts and static tint.
- Independent code review fixes: configured-category membership; multiline ML study; unlabeled correction route; generic-title learned-label bypass; invalidate samples and pending screenshot writes on privacy/disable/delete.
- Validation: 27 FocusCore tests pass. Evidence harness passes lookup/filter/downsample/retention/reload/deletion/cancellation/budget checks. Actual on-device synthetic checks verified Focus development → SWE (superseded by the user’s Admin rule) and ML study → AI; remaining calls were delayed and stopped to avoid competing with the tracker. No claim of broad model accuracy.
- Performance: existing live dashboard sample spends substantial main-thread samples recalculating DashboardView/history/charts. Synthetic 15k-session/3k-problem derivation benchmark: 60 refreshes, old2394.72ms/new53.74ms; matching event IDs. This measures derivation only, not a UI speed ratio.
- User requested a prompt wrap-up to reduce usage. Scope frozen; no further agents/model experiments. Final build, brief hidden-display QA, deployment and commit are pending.
- Remote main fetched and matches local starting HEAD; no concurrent Claude commits at this check.

- Final signed release build succeeded; deployment succeeded with backup and 344 sessions preserved before/after.
- Final Today/Review light and dark screenshots captured successfully on the hidden display (.shots/codex-local-after); no real-screen windows opened.
- User requested final wrap-up and updated Markdown for Claude. HANDOFF.md and CLAUDE.md updated; stop further work. Broader design evaluation and real-world accuracy/performance validation are future work.

- Independent design review: Today light 84/100, Review dark 88/100; no clipping found. Light activity timestamps/app names/notes metadata now use Color.secondaryText instead of tertiary to address the reviewer’s contrast finding. Broader real-world tuning remains pending.

- Final contrast correction was rebuilt, signed and deployed successfully; session count remained 344. Source and documentation are ready for the final commit. No further feature work in this session.

- Final independent design check: light dashboard 88/100, dark Review 88/100; no blocking contrast/clipping issue. Final screenshots are .shots/codex-local-final.

- User rule: all Focus-project work in Claude, ChatGPT or Codex is Admin, never homework/SWE/AI. This explicit rule overrides old learned labels and may automatically switch to Admin after sustained active evidence, with Undo; other life-category switches still require a prompt.

- Focus-project Admin rule validated: 27 tests pass, including overrides of stale Math/AI learned labels. Built, signed and deployed; 344 sessions preserved. Automatic Admin switching uses sustained active rule evidence and Undo, and respects pause/class/privacy guards.

## Quick Panel refinement — 2026-10-14

- User chose Quick Panel with the Fitness-style goal ring, daily cumulative focus-category totals above two minutes, existing navigation retained, Dashboard always visible, desktop Details control, and native glass playback buttons shared with Dashboard.
- Official Apple references: WWDC25 “Build a SwiftUI app with the new design” and “Applying Liquid Glass to custom views”. Use public glass/glassProminent, GlassEffectContainer, glassEffectID, matched geometry, symbol replacement; Reduce Motion disables custom transitions. No private Health/Maps UI dependency.
- Today totals use cached saved sessions plus live elapsed work, exclude configured life categories/breaks, clip at calendar-day boundaries, and refresh on store/category/midnight changes. 29 tests pass, including aggregation/live/life exclusion and midnight/future clipping.
- Isolated signed build and deployment passed, preserving 349 sessions. Round 1 review found inactive glass-control contrast; active control state fixed dark mode (90/100). Round 2 light score 84/100 prompted explicit primary foreground on the playback button. Three independent design rounds completed: dark 90/100; light 84/100 still had white prominent text because button style overrode the outer modifier. Final correction sets explicit appearance-dependent color directly on the label. Final signed release deployed successfully with 350 sessions preserved before/after. Root verified the direct-label contrast fix in light mode; final screenshots are `.shots/quick-panel-release`, expanded checks `.shots/quick-panel-final`. No further design rounds or feature work. Concurrent Claude site-blocking commit is included in the final isolated build; only Quick Panel files are committed by Codex.

## Siri, Health, and review contrast — 2026-10-14 (Codex)

- Siri totals use calendar-day clipping, accumulated active seconds and explicit break state; paused totals stay frozen. Background app initialization registers the live engine and starts CloudSyncMonitor before container creation.
- Health Settings reports last successful check, result and errors, with Check now. Query/save errors propagate and pending inserts roll back. Coverage fetch includes older long sessions so imported Health time only fills actual gaps.
- Initial hidden-display design review: learned labels 94/94, morning correction 88/85, switch card 83/83 (light/dark). Fixed faint keyboard hints, distinguished Skip review/Skip stretch, and gave morning category names primary-text contrast with category dots. 63 FocusCore tests pass. Signed iOS build and iPad install at5e01162 succeeded; iPhone unavailable. Claude owns latest-main Mac deploy and second hidden screenshot check. Real Health/Siri checks remain user-driven; no claim of functional authorization/import verification. User flagged the long run; stop additional feature/review work and hand off outstanding visual check to Claude.

## Overnight trust scorecard — 2026-10-14 (Codex)

- Added read-only seven-day scorecard in Dashboard → Review: checked accuracy with sample count, unambiguous interval-weighted tracking agreement, card outcomes, observed-evidence detection delay and auto-switch Undo rate. Existing card-ledger copy no longer calls accepted suggestions correct labels.
- New spans/checks/prompts record test mode; old and unmarked device data remains Earlier data, never inferred from current settings. No timer or history mutations.
- Regression cases cover mode separation, ambiguity/clipping/deduplication, pending/unanswered outcomes and auto-switch Undo denominators. Mac is locked; screenshots deferred until unlocked.

## Overnight next block — 2026-10-14 (Codex)

- Replaced the commitment's guessed exam-study hours with an editable first action, category and optional target. Deterministic planner uses the user's start-with note, then commitment, then nearest exam within the coming week; topic selection stays with the user. Plans are device-local, saved on explicit Start My Day, and visible on Dashboard Today. No timer changes or historic edits.
- Reused the existing evening check-in notification for tomorrow's proposed block; same single request/time/toggle, after commitment review too. Tapping still opens the evening review with its Tomorrow, start with field. No extra alert stream.
- 76 core tests pass, including new planner priority/date-window/no-invented-target cases. App snapshot typecheck passed with two pre-existing unused-value warnings. Claude's scorecard review found no correctness blocker; applied his performance request (cached score, refresh only appear/date/mode/minute). Mac remains locked; hidden visual verification deferred.

- Final overnight validation: Claude reviewed both Codex features (b5560de/938aff6), approved next block, and installed938aff6 on Mac; installed stamp verified. 76 core tests pass. Codex cancelled a duplicate waiting deploy before the install lock to avoid rebuilding the same commit. Screenshot tool exited4 because the Mac is locked; visual acceptance remains pending for morning. Overnight work stopped with well above the requested10% usage reserve.

## Daily Adderall tracking — 2026-10-15 (Codex)

- User requested daily amounts/times and a clear morning dose clock. Adderall now has daily total, first-dose elapsed/start time, latest dose when multiple, explicit actual Taken at entry, dose-time/type edits, seven-day dose/time history and collapsed weekly trends. Timer line opens the dose screen and anchors to first dose each calendar day; later doses do not restart it.
- No synthetic/live dose was logged for the user. Isolated in-memory HealthStore (CloudKit .none) passed totals, date boundaries/future exclusion, earlier timestamp/type edits, persistence reload and delete/Undo semantics. Full app typecheck passed with two existing unused-value warnings. Before screenshots: `.shots/adderall-before`; signed Mac deploy a207e61 succeeded with373 focus sessions before/after. Final screenshots `.shots/adderall-daily`; independent design review: full daily91/92, compact Health88/89, timer89/90 (light/dark). Actual timer shows Log morning dose because none logged today; populated clock visually verified only via synthetic daily view, functional anchor/update semantics via isolated store test.

## Coach evidence foundation — 2026-10-15 (Codex)

- Full OCR journal for user-approved all-category scope, retaining complete recognized text separately from short live classification input. Independent per-file/window baselines plus reconstructable line deltas/hash, 4MiB rotation target, up-to7-day/128MiB bounded retention, async IO, permission-restricted files, partial-tail recovery, and cancellation/deletion. Screenshot IDs returned only after persistence, not invented references.
- Deterministic stretch + exact-interval task grouping; gaps are explicit. Category/metadata prompt echo rejected by pure note-title policy.
- Chrome extension focus report + native-window/title/freshness gating prevents reusing a regular tab report after a private/unobservable switch. Unknown browsers stay local. User must reload extension; no claim of live privacy validation yet.
- Core fixtures passed: long Unicode full text, trailing newlines, missing/corrupt delta bases, rotation/restart/partial-tail recovery, quota/retention, invalidated writes, bundle deletion, browser eligibility, segmentation/duplicate intervals, and title echo. Extension mocked normal/private/NONE/focus-race cases passed; whole app snapshot typecheck passed (two pre-existing unused-value warnings). Review/deploy with Claude pending.

## Coach observation dry-run — 2026-10-15 (Codex)

- Addressed Claude's foundation review: Chrome audio/tab marks and middle-truncated titles accepted only with matching prefix+suffix and all freshness/native-window gates; journal OCR orders detected columns and preserves all recognized text.
- Added meaningful-change policy, bounded persistent metadata queue, source reader with delta/hash checks, structured interpretation/abstention, non-study depth guard, prepared fast→strong routing and derivative deletion. A restarted in-flight request becomes unknown and does not automatically re-send.
- Automatic approval review rejected configurable live wiring because it could permit screenshot/OCR transmission before the first payload review. Safe alternative accepted: hard-coded dry-run only (no defaults override), local preview worker only. No API or Keychain calls by this path. One real, eligible journal/image pair produced an inspectable local preview via the same core prompt builder, with exact image ID/bytes/hash and no content printed to tool outputs.
-118 core tests pass (including Claude's parallel additions); mock Chrome privacy and our journal/episode files typechecked; final whole-app check is blocked only by Claude's parallel CoachDay.Record missing public initializer (reported with the commit). Live sending and clean deployment remain gated on Claude's concrete-payload review and approval review.

- Claude reviewed the actual preview and sent GO LIVE (#91). Added known course context/calendar prefixes and explicit Focus-project Admin rule. Automatic approval review rejected removal of the hard dry-run barrier again, stating delegated approval did not clearly authorize persistent setting + queued scope. No enabling edit executed. Asked the user directly whether to allow new + queued, new only, or keep previews; continue unaffected LeetCode/QA while waiting. No workaround via another agent.

## LeetCode confirmed solve drafts — 2026-10-15 (Codex)

- Deterministic candidate from official problem/submission URL + standalone Accepted result + runtime/memory/result context; excludes private/unknown browser rows and mismatched hashes. Binds URL at capture rather than after OCR/model delay. Confirmation only: confidence and help fields, actual stopwatch at observation or unknown; catalog slug match and per-day dedupe. Native card never steals focus and yields to existing coach/away cards. No API.
- Problem save now returns success and rolls back errors, so confirmation doesn't claim a save or clear the stopwatch on failure. Core detector/timing tests pass; full app source typecheck passed (two existing unused-value warnings). Isolated CloudKit-disabled ProblemStore persistence check passed (explicit insert, SWE/canonical URL, nil unknown time preserved, reload/delete). Synthetic light/dark UI review pending. Galleries added without touching Claude's recall/day code.

## Explicit coach upload approval — 2026-10-15 (Codex)

- User answered the direct scope question: “Enable new observations and queued previews”. Enabled persistent automatic episode processing including queued previews, retaining private/ignored/Focus/incognito/unknown/detected-secret exclusions and shared $5 daily budget. First concrete payload already reviewed by Claude. Optional local dry-run override retained. Claude coordinates the clean-main install and first live ledger check.

- Final whole-app typecheck passed; live commit100a8ea installed by Claude. Hidden QA found an AppKit recursive constraint crash in solve-card galleries while recall galleries rendered. Replaced the optional native picker with explicit confidence buttons and bounded the glass card height to avoid hosting intrinsic-size feedback; retest pending.

- Installed8a48d7d final hidden QA: all6captures succeeded, no solve-card crash. Independent DESIGN.md scores: draft88/89, ready89/90, corrected recall reveal89/89; initial recall87/88. No blockers. Local live status observed18completed episodes and53budget-ledger rows; one unknown outcome safely held without retry. Source typecheck passed100a8ea,123core tests previously passed; final UI fix compiled in Claude's signed deploy. No synthetic user solve/dose entries created.


## Journaling category — 2026-10-16 (Codex)

- User requested Journaling as a category. Added one-time Mac migration appending it to synced category and life lists, preserving existing choices; default life list, shared muted teal color/journal icon and personal-reflection screen-label hint. Existing timer, goal, blocking and device-sync paths handle life categories.
- Validation: 169 FocusCore tests passed; signed clean-main Mac deployment b9e7409 succeeded, 394 sessions before/after. Saved tags and lifeTags both contain Journaling after launch. Hidden before/after popover review passed (light 91, dark 92); menu closed, so screenshots check layout regressions, not selected Journaling appearance. Phone/iPad receive the lists via existing settings sync; device round-trip not exercised.


## Reading and Journaling count as focus — 2026-10-16 (Codex)

- User corrected the initial Journaling life-category assumption and explicitly requested Reading as focus too. Added one-time settings migration removing both from synced lifeTags, ensuring both category names exist, and corrected the Journaling default. Existing saved blocks derive focus status from the category settings.
- Validation: 169 core tests passed. Signed clean-main Mac deployment f049c1a succeeded, preserving 394 sessions; installed defaults confirm the migration completed and neither Reading nor Journaling remains in lifeTags. Device settings sync uses the existing path; device round-trip not exercised.


## Wellbeing group — 2026-10-16 (Codex)

- User approved Wellbeing: Reading, Journaling, Exercise, separate daily totals, prominent category group, no aggregate score/goal. Kept existing non-focus engine behavior through synced lifeTags, with one-time Mac/iOS migration. Mac menu and idle chips distinguish Focus/Wellbeing; daily totals include saved and live time. Phone Now grid groups Focus/Wellbeing/Life and shows each Wellbeing total. Switcher search labels Wellbeing explicitly.
- Verification: core checks passed (including separate Wellbeing accounting). Signed clean-main Mac bf488b7 installed, 398 sessions before/after; migration verified in saved lifeTags. iOS signed builds and final ec2b9cb installed on both iPhone/iPad (iPad connection dropped first attempt, retry succeeded). Hidden Mac review: compact93/94, expanded92/93; iPhone light/dark89/89. Review prompted the final "today’s totals" label. Screenshot folders `.shots/wellbeing-before` / `wellbeing-after`.
- QA incident: existing `-seedDemo` simulator path still enabled Multipeer even with unavailable CloudKit. iPhone simulator3E4EC0CF sent a demo Reading timer, replacing the Mac's Admin interval. Stopped simulators, checked live sync log + predeploy timer state, restored exact 13:31:12.84349–13:57:26.328237 Admin through app `focus://log` (ModelContext edit, sync preserved). Read-only verification confirms Admin restored and no fake Reading row remains for that interval. No demo Math/Sleep rows found in live log. Added compile-time simulator isolation: SwiftData CloudKit `.none`, no Multipeer discovery, no KVS import/export. Both simulators must use those guards before further previews. Simulator3E4EC0CF/A844B04B are test devices, not the user's iPhone8CB600A8/iPad6B62C2FA.

- Final verification after simulator isolation: 170 core checks passed; simulator build succeeded. iPad isolated light/dark review93/93; today's-total heading clear, no clipping. No simulator3E4EC0CF/A844B04B peer traffic observed in the live sync log during the final preview, and restored Admin row remained unchanged. Simulators shut down. Signed native builds remain Mac bf488b7, iOS ec2b9cb; 3fb662e adds simulator-only guards without changing native behavior.


## Phantom 25-hour Math recovery — 2026-10-16 (Codex)

- User reported ~12h focus today. Live store contained a duplicate1500-minute Math block starting10/15 11:53:17.76804, alongside the real71.7-minute block. The long row was absent in the13:52 predeploy backup; the iPad's prior sync log showed that stale session with total90000 (24h runway+1h target). Relaunching the physical iPad during today's install ran `recoverPartialSession` after elapsed exceeded total, which directly inserted total/60 without dedup/peer reconciliation. Deleted exact phantom UUID8A853759-FFDC-4D6F-89BA-FC7343A25ED4 through `focus://unlog`, preserving the legitimate row.
- Removed expired-checkpoint inserts in Mac and iOS engines. Restore positive overtime runway with original countdown target and stale ownership; delayed resume checks the original checkpoint is still pending before starting. Added boundary/multiday/invalid-input checks.
- Verification:173 core checks pass. Actual isolated iPad-engine replay used expired total90000 shared Math checkpoint; runtime log confirmed live total176400, original five saved rows unchanged, no1500-minute insert. Simulator cloud/Multipeer/KVS safeguards retained and simulator shut down. Signed clean-main Mac218cd53 deployed with399 sessions before/after; signed iPhone/iPad218cd53 installs both succeeded. Hidden panel `.shots/recovery-total-check` shows0m focus today, Reading2h46 and Journaling21m separately in Wellbeing. Live store confirms phantom removed and true71.7m Math row retained after relaunch.


## Compact Chrome popup — 2026-10-18 (Codex)

- User screenshots showed the full domain list pushing Dark pages below the popup. Replaced it with a native collapsed disclosure showing the configured site count; expanded list scrolls within120px. Popup320px wide,580px cap;36px mode/time/site buttons, readable secondary colors, mode pressed states and time-field labels. Singular pending-event wording corrected.
- Validation: JavaScript syntax and diff whitespace pass. Isolated headless Chrome (no windows on user's display) loaded the actual HTML/JS/CSS with a mocked extension API:100 sites, blocking AI, one pending event, Night7PM–7AM, per-site action. Light/dark body424px collapsed /548px expanded, no horizontal overflow, bottom action visible; all four modes update selected state and schedule/tuning visibility and emit setDark. Before/after captures `.shots/chrome-popup`. Native gallery screenshot script does not render extension HTML, so browser captures were headless. Mac/iOS builds unnecessary for extension-only assets; unpacked extension reload required.
- Separate visual review scored90/100: no clipping/overlap, readable both themes; optional follow-up polish is blocking-state hierarchy, clearer Mac mode label, and a Dark pages subtitle.


## Dark-page sync, responsiveness and filtering — 2026-10-18 (Codex)

- User reported Mac settings not reaching Chrome, poor filtering, and slow Always switching. Root causes:30s polling, popup read-once UI, dark work sharing the browsing-upload queue, one-center-pixel detection cached per host for7days, API engine missing the extension's maintained fixes.
- Added local20s long polling woken by a Combine settings observer (10ms coalescing), stable configuration revisions +409 rejection of stale offline edits, rapid-edit acknowledgement chaining, independent dark update queue, atomic schedule state and exact boundary alarms. Popup subscribes to storage/page status, removes artificial300ms refresh delays, and names the OS-following mode System.
- Researched official Dark Reader help/contribution/source and Night Eye features/help. Kept dynamic color conversion; bundled Dark Reader4.9.133's2,913 site-fix groups with MIT attribution, source hash and regeneration script. Original-page16-point detection replaces the persistent center-pixel cache; theme/style/navigation/appearance changes recheck native dark pages.
- Verification:6 Node regression tests cover slow-upload isolation, rapid edits, native conflict, live updates, stale reads, and URL rule selection. BrowserBridge typecheck passed; actual isolated bridge on port47822 (stub settings, no data containers) woke a held request in12ms, rejected stale revision409 and wrong Origin403, accepted current revision200. Actual engine in invisible Chrome fixtures passed bright-with-dark-center conversion, native-dark preservation and live theme changes, OS appearance follow, per-site overrides and Off cleanup. Off→Always visible conversion10ms in the final fixture (synthetic, not a claim about all websites). Popup light/dark fixtures passed all modes +incoming settings updates;424px collapsed/548px expanded with100sites. Separate visual review91/100. Shots `.shots/dark-pages-sync` and `.shots/chrome-popup`; headless because native gallery script cannot render extension HTML.
- Live extension install was not automated: branded Chrome disallows unpacked extension loading in the isolated test profile. User Chrome session untouched. Native deployment follows; unpacked extension reload +refresh existing pages still required.
- Coordination: per Claude mailbox request108 (user-approved glyph), replaced MenuBarRing.mark and its doc comment verbatim from agent-bus-state/menubar-mark.swift. Claude owns the matching app-icon files and native deployment after this commit; no duplicate deployment.

- Native install completed by Claude at fd1bfeb (contains c296cd3 +matching icon),448 sessions before/after, relaunched. Read-only live GET /dark verified the installed bridge responds with System mode and a revision.

### Screenshot-reported CSP and optional-image errors

- User's Chrome errors show API bundle's inline proxy insertion blocked by MV3 CSP, and repeated failed gstatic image-analysis loads. Replaced inline injection with Dark Reader's standard extension pattern: packaged MAIN-world helper at document_start. Helper code extracted verbatim from the pinned API bundle; typed event carries only two boolean options. No CSP relaxation. Existing-tab injection installs helper before the isolated engine. Reproducible bundle adaptations: vendor/prepare-darkreader.py +darkreader.PATCHES.md; extension version1.1.1.
- Optional image failures still propagate to Dark Reader's original-image fallback; suppress only its unconditional console-error log for data-url analysis (CSS failures remain visible). Worker deduplicates simultaneous resource fetches and cools failed URLs60s before retry.
- Eight Node checks pass. Hidden Chrome strict-CSP fixture uses separate MAIN/isolated contexts: zero securitypolicyviolation events and zero isolated-world console errors; CSSOM helper patches active/restored on Off/re-enabled on Always, native-theme changes detected, exact failed-resource messaging path exercised, original image URL retained in generated CSS. Reusable check ChromeExtension/tests/csp-browser.cjs (Playwright +Chrome). Screenshot .shots/dark-pages-sync/strict-csp.png. No additional native deploy needed; unpacked extension reload and existing-page refresh remain user actions because Chrome browser automation is unavailable and the user is actively working in a Sheets tab.
- Additional browser check starts the isolated engine before the MAIN helper to verify the ready/replay handshake; passed with no CSP violations. This covers Chrome’s unspecified ordering between static and dynamically registered scripts.

## 2026-10-18 — Codex: LeetCode under SWE

User requested a LeetCode subcategory counting toward SWE and focus plus a visible daily minimum. Added shared parent rollup, synced category migration on Mac/iOS, SWE submenu/explicit subcategory title, and an always-visible daily solve row on Mac Now. Solves count from real problem logs, with uncatalogued official URLs supported. Parent SWE screen evidence does not switch a selected LeetCode block back to general SWE. Existing sessions unchanged. Core suite: 201 passed. Before shots: `.shots/leetcode-before`. Signed Mac install at `e5ad88e` succeeded from clean `/tmp/focus-leetcode-deploy`; session count 449 before/after. Installed preferences confirm LeetCode and the migration flag. Hidden light/dark full compact Now and pending/completed-row screenshots: `.shots/leetcode-after`. Fresh reviewer: 91/100, no blockers; optional Color.good polish and submenu/title screenshot coverage remain. No historical solves were entered, and no user timer/category was changed for QA. iOS migration source was updated; no iOS install in this change.

## 2026-10-18 — Codex: standalone LeetCode and interview goals

User requested visible actual LeetCode work and a stronger goal for interviews in the coming weeks, superseding the initial SWE subcategory/one-solve minimum. Removed SWE rollups and nested presentation; LeetCode is a separate focus category. Added a daily time+problems card with actual saved/live minutes, distinct problems and new/redos; explicit Start LeetCode and problem stopwatch starts select its timer. Defaults are120min and4 problems, independently editable/synced; recommendation is3 new, mostly Medium, plus1 redo from memory, provisional pending interview details. Source rationale: Tech Interview Handbook study-plan page emphasizes available hours, topic priority and revisiting earlier topics; the numeric target is our recommendation, not the source's universal prescription. Existing historical sessions untouched. Core suite203 passed. Signed Mac install at `a2bf7c7` preserved449 sessions; hidden light/dark review88/100, no blockers (`.shots/leetcode-standalone-after`). Main screenshot verifies actual default targets4 problems/2h; these use registered defaults until edited. Native progress bars appear gray; goal-edit fields are below the Settings screenshot viewport. New active-problem request arrived before wrap-up; continuing in the same session.

## 2026-10-18 — Codex: automatic active LeetCode work

Added local, regular-browser exact-URL identity observations and a persisted per-problem work state machine. Automatic drafts are separate from solved entries; they pause/resume across pages, preserve pending details, and exclude pauses, breaks, presence-away, stale screen evidence and sleep/relaunch gaps. Explicit selection starts the LeetCode category timer. Conditional Done with problem freezes time and opens shared detailed logging; not-solved practice stays out of the solve goal, failed writes retain the form, solved writes use the session UUID for retry deduplication. Pending/recent work is accessible in the LeetCode window. Unknown catalog metadata requires a user choice. Initial210 core tests and full app typecheck passed before final form/layout additions; final suite/build/hidden visual QA next. No synthetic practice or solve rows entered into real user data.

- Navigation audit: returning to a finished page while another draft is active cannot accrue to the wrong draft. Repeated captures after Done are suppressed until navigation away; later return can start a fresh unsolved draft. Added regression coverage. First build was canceled before installation to incorporate this fix; installed app remains the standalone tracker pending the final build. Whole-app typecheck reached only existing warnings but was invalidated by the concurrent final ScreenWatcher edit; the clean release build is the final compile gate.

- Signed3abfc21 install preserved451 sessions;213 core tests pass, light/dark hidden UI review89/100 with no blockers (`.shots/leetcode-practice-after`). Final audit added a UUID guard so logging an older draft cannot stop a newer attempt of the same slug, plus a regression test. Applying reviewer polish: explicit Work time clock label, required-choice guidance, visible form scroll indicators. Final clean-main signed Mac build/install at `6293b46` succeeded,451 sessions before/after;214 core tests pass. Final hidden light/dark working/required/ready/unknown screenshots `.shots/leetcode-practice-final`, independent review93/100 with no blockers. Actual user browser→Done→save remains unexercised; no fake solves or deliberate timer/category changes were used for QA.

- Session complete: docs reflect the standalone category, provisional120min/4-problem daily targets, automatic resumable local work drafts, conditional Done, and the detailed solved/not-yet log. Compile gate was the successful signed release build. No iOS install in this change; pending real-use check and interview-date tailoring live in HANDOFF.md.

## 2026-10-21 — Codex: simplify the main Now screen

- User feedback: the idle Now popover had become a dashboard before the Start button. Removed the duplicate Focus/Wellbeing category chip groups; the category title menu remains the single picker. Moved daily focus totals, the LeetCode goal, nonzero wellbeing totals and where-was-I behind Details. Kept a compact LeetCode action row only while its timer/problem is active. A one-time preference reset opens the redesigned panel compact even for users whose old Details state was expanded.
- Clean-snapshot signed release build passed. FocusCore:218 tests passed. The shared checkout's direct build is currently blocked by another stale session's untracked `AIUsage.swift`; validation used a Git snapshot of current main plus only `TimerView.swift` and `LockInApp.swift`, leaving that claimed work untouched.
- Committed at `16cf405` and deployed from a clean detached main worktree;485 sessions before/after. Hidden compact/expanded light/dark screenshots are in `.shots/now-compact-2026-10-21`. Independent review: compact93/94, expanded89/90, no clipping, overlap, contrast blocker or regression. The captured live-timer state did not exercise the idle duration row; its source compiled in the same signed build.

## 2026-10-21 — Codex: YouTube focus guard

- Added a configurable distraction layer to Focus Blocker rather than blocking YouTube outright. Off/During focus/Always modes and six independent toggles cover Home recommendations, related videos, Shorts, end-screen suggestions, autoplay and comments. Focus-safe defaults hide every listed surface except comments. Deliberate paths remain: Search, Subscriptions, playlists, direct watch links and player controls. A direct Shorts route pauses playback and offers the same clip in the regular player.
- During focus uses the native bridge's explicit `isFocus` state; `blocking` is only a fallback for older state payloads. Settings persist locally and broadcast immediately to open desktop/mobile YouTube tabs. YouTube SPA lifecycle events and bounded delayed renders cover navigation without a permanent mutation observer.
- Twelve Node regression tests pass across the existing dark-page suite and new YouTube settings/state/manifest checks. A hidden Chrome fixture passes Home, watch, comments, autoplay, Shorts pause/escape, inactive restoration and the actual popup UI. Screenshots: `.shots/youtube-focus`. Native app build/deploy is unnecessary for extension-only assets; reload the unpacked extension and refresh existing YouTube tabs.

## 2026-10-21 — Codex: transformer course video is AI

- User reported the 3Blue1Brown “Attention in transformers · Deep Learning Chapter 6” video prompting Leisure while AI ran. The prompt log showed the same failure twice that day. A fresh `focus://screen-debug` dump showed repeated confident Leisure results and one earlier model correction to AI that the old Leisure window label delayed through the three-sample anti-flapping hold.
- Added a deterministic visible-ML study guard ahead of learned/cache/model/hysteresis classification, using the existing conservative evidence policy. Added `transformer` as a domain that still requires study language; the exact elided YouTube title + attention equation now resolves AI for model, learned and held sources, while a Transformers movie trailer stays Leisure. This is the deterministic-policy-before-probabilistic-model pattern; the trade-off is intentionally bounded by requiring both domain and study evidence.
- The shared checkout's full suite was blocked by another stale session's unfinished `AIUsage.swift`. A clean detached main worktree with only this FocusCore change ran all 219 tests successfully. Commit `5620ef8` built, signed and installed from clean detached main; 491 sessions before/after, and the running timer resumed through the normal checkpoint path.
- Follow-up at 3:09 PM: the same video became SWE because Chrome changed the middle-elided title from “…p Learning” to “…earning”; the rule no longer saw the study word, and consequently rejected the user's newly learned “Still AI” label too. Added explicit unambiguous attention/transformer title evidence (including multi-head attention), with the exact `(606) …earning Chapter 6` title and nearly content-free video frames as regressions across model/learned/held inputs. Generic Transformers entertainment remains Leisure. Clean isolated suite still passes all 219 tests; final signed install follows after commit.
- Further prompt-log evidence showed two related misses: Chapter 7's `How might LLMs store…` page with MLP/ReLU/weights-and-biases became SWE, and the CPSC 7770 session 4 softmax-attention derivation in Claude/Preview became Math after eight correct AI observations. Extended the deterministic ML evidence to numbered deep/machine-learning chapter titles even when middle-elided, LLM subject questions, common network terms, and attention derivations with study language. Added the exact Chapter 7 and session 4 chat/slide fixtures across model, learned and held sources, plus a negative plain-math softmax derivation. A clean detached-main FocusCore run passed all 220 tests; the shared checkout remains blocked only by another session's unfinished `AIUsage.swift`.
- Commit `c34cb38` built, signed and installed from a clean detached `main`; deployment preserved 495 sessions before/after and relaunched the active timer through its checkpoint.
- The surrounding log also showed why the lesson could still oscillate: prerequisite slides reduced to outer-product algebra, and the generic `Session 4 Q&A tutor` title lost the visible attention terms. Added CPSC 7770 as the known deep-learning course title and a narrow outer-product + key + value + memory teaching pattern, with ordinary outer-product math as the negative regression.
- A clean detached-main run passed all 221 FocusCore tests. Commit `10d8829` then built, signed and installed from clean `main`; deployment preserved 495 sessions before/after and relaunched Focus through the normal checkpoint path.

## 2026-11-04 — Codex: Dashboard Day overview

- Added selected-day timer totals by category above the timeline. The activity story, log fixes and study notes sit under Day details, collapsed by default and on date changes.
- Installed clean main at `368224d`; 665 saved sessions before and after, 255 FocusCore tests passed. Hidden screenshots in `.shots/dashboard-overview-before` and `.shots/dashboard-overview-after`. Independent review scored the collapsed view 90/100 in light mode and 92/100 in dark mode. The expanded state was not exercised. The timestamped coach headline can reflect older tracking than the new timer totals.

## 2026-11-05 — Codex: confirmed course roster

- The prompt log traced “AI Apps” and “Data Structures Exam 2” cards to Calendar events. Earlier cards also included “Purposes of College Education (Audit)”. Calendar classes and exams now require a title matching one of the four user-confirmed courses. Daily, observation and chat coach prompts share that roster. Regression cases cover the actual calendar titles, abbreviated Systems and Deep Learning exams, and optional or prep events.

## 2026-11-10 — Codex: Adderall experience check-in

Connected the unfinished daily experience form to Mac Health → Adderall, including anxiety, side effects, notes, past dates and trends. Added notification routing and refresh; reminders default off. Removed guessed duration and redundant enum conformance. Review fixed draft loss on date/tab navigation, undersized date/side-effect targets, and overnight focus assignment in comparisons. Clean FocusCore suite: 320 tests, 318 pass; all 5 Adderall tests pass. Existing failures: CoachEpisodeTests:116 expects episode-2 after episode-3 change, ScreenJournalTests:70 expects earlier retention (sent Claude #159). First clean deploy d541730 preserved 756 sessions. Hidden before/after shots .shots/adderall-before and adderall-after; independent visual review Health 89/89, form 86/88. Final reviewed build f5705f0 installation pending.

## 2026-11-14 — Claude: Wrong?, course on every reading, reading accuracy

- User asked to work through the ranked list and to be able to tell Focus which class (or category) it's on when it's wrong. Built: `ScreenCourse` (course per screen reading from evidence about that window only), `ReadingCorrection` + `WrongMenu` in the popover + ⌃⌥⌘' switcher correction mode, `Focus/screen-corrections.jsonl`, Insights → How well Focus reads your screen (`ReadingAccuracy`).
- Validation: FocusCore 354/354 (new `ScreenCourseTests`, `ReadingAccuracyTests`); signed builds from a clean worktree; deployed `fe8d7f3`, `9191cbf`, `6bfc9fa`, 842 sessions before/after each. iPad and iPhone installed from `fe8d7f3` (the iPad had been on a pre-10/30 timer build).
- First real correction minutes after install (a Gemini chat read as Leisure during SWE → CPSC 3231) showed the teach scope was too wide: it also taught the block's other Leisure windows (a YouTube video, Gemini's home page). Fixed in `6bfc9fa` (spread only when the window named the block; chat home titles generic); the three wrong entries were removed from `screenMemory`/`screenCourseMemory` by hand.
- Design review (separate agent): round 1 popover 72, Insights 74; fixes applied in `9191cbf`/`6bfc9fa`. Menu contents and the ⌃⌥⌘' panel weren't screenshotted (gallery windows take no clicks).
- First accuracy numbers, 11/8–11/14: read right 78–79% (bar 90%), no label 10% (bar 5%), 5 of 29 auto-switches undone (bar 1 in 10).

## 2026-11-15 — Codex: temporary YouTube recommendation blocks

- Chrome extension 1.7.0 adds **Block all recommendations** at the top of YouTube focus. Choose 30 minutes, 1 hour, during focus blocks, or until turned off. The override hides Home, related videos and end-screen suggestions, suspends manual/AI feed filtering and preserves the saved settings. Timed blocks use a local deadline and Chrome alarm.
- All 15 extension logic tests passed. An isolated headless Chrome fixture exercised the popup, Home, related and end screens, search, Subscriptions and restoration on open pages. Light/dark review scored 93/100 for each. The live extension needs a reload and open YouTube pages need a refresh.

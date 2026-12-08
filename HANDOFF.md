# Handoff — in-flight work

Short-lived notes between sessions (Claude Code, Codex, whoever picks up next). Durable architecture lives in `CLAUDE.md`, design rules in `DESIGN.md`. Trim aggressively as items land.

Last touched: 2026-12-08 (Orthogonal Pomodoro Commitment & Countdown Timer Layer across Local + Shareable Builds).

## Orthogonal Pomodoro Commitment & Countdown Layer — 12/08

- **Engine & Menu Bar** (`FocusCore/PomodoroEngine.swift`, `FocusCore/MenuBarDisplay.swift`, `PomodoroEngineTests.swift`, `MenuBarDisplayTests.swift`):
  - Added pure Codable `PomodoroPlan`, `PomodoroPreset` (`30/5 · 1h`, `25/5 · 50m`, `45/5 · 1.5h`, `1h straight`), and `PomodoroSession` layered orthogonally on top of continuous count-up `LiveTimerCore` (zero conflict with session logging, daily focus totals, screen auto-switch, or cross-device `LiveState` sync).
  - Supports committing to any focus category for a target duration (`25m`–`2h`) with optional scheduled breaks (e.g., break every `30m` with `5m` breaks, or straight-through), optional credit for already-worked time on the active category, honest pause/auto-resume when switching away to `Admin`/`Leisure`/another category, automatic next-round entry on early return from a break, `+5m`/`+10m`/`+2m`/skip-break adjustments, and seamless handoff back to count-up when finished.
  - Updated `MenuBarDisplay.formatTimer` + `MenuBarTitle` to display active Pomodoro countdowns & round/phase badges (`15:38 · 1/2`, `Break 04:12`) alongside the count-up distraction-free streak flame (`🔥`), and to display real category names on adaptive non-legacy workspaces.
- **TimerManager, Corner Cards & UI** (`Sources/TimerManager.swift`, `Sources/PomodoroView.swift`, `Sources/TimerView.swift`, `Sources/DashboardView.swift`, `Sources/LockInApp.swift`, `Sources/AppSettings.swift`, `Sources/SettingsView.swift`):
  - Integrated persisted `pomodoroCheckpointV1` + non-`@Published` 1 Hz `TimerClock` ticking (zero extra popover diffing), calm top-right Liquid Glass corner cards via `AwayPanel` (`PomodoroPrompts`), streamlined manual `PomodoroComposerView` (`Category`, `Focus total`, `Break every`, `Break`) + `PomodoroStatusCard` with segmented round progress bar in `TimerView`, `SidebarPomodoroMiniCard` + Pomodoro popover in `SidebarTimerCard`, `NowPlayingBar` round badge, and `Settings → General → Focus & Pomodoro` defaults. Enabled on both local (`-DFOCUS_LOCAL`) and shareable public builds.
  - Replaced the ambiguous `Teach` button with `+ Add rule` (`TeachFocusBar` + `TrackingRulesStore.quickRule`) showing the live frontmost window with instant 1-click **"Always count this as"** category pills alongside the plain-English rule box (`Save rule`).
  - Fixed macOS 26 main-window & onboarding top clipping (removed `.fullSizeContentView`/`unified` toolbar without `NSToolbar`), suppressed Day-1 `"Why no focus"` and empty `"Log check: Clean"`, cut the confusing `"Optional note for AI"` box across Onboarding/Settings/Categories, promoted `Review day` into Today's header, restored `Notes`, `Reading List`, `Site Blocker`, `AI Usage`, and `Dark pages` by default for new users, sped up idle auto-start (`45s` when `screenAutoAll`), and expanded Onboarding to 5 visual steps teaching the menu bar, always-on tracking vs. clicking Start, Pomodoro, and built-in tools.

## Zero-Manual UX, Class-First Setup & Battle-Tested Heuristics — 12/08

- **Class-First Onboarding & Restored Battle-Tested Categories** (`FocusCore/TaxonomyEvolver.swift`, `Sources/OnboardingView.swift`, `Sources/CategoryRulesSheet.swift`, `Sources/SettingsView.swift`):
  - Removed the confusing Simple-vs-Custom mode fork from onboarding. Step 1 now directly asks **"What classes are you taking right now?"** (dynamic rows, zero hardwiring — each entered class becomes a focus category with subject-aware hints/priors + silent background Grok enrichment) plus 1-click work presets (`Research`, `Coding`, `Writing`, `Math`, `AI / ML`, `Projects`) and transparently shows all built-in everyday life categories (`Admin = email`, `Leisure = news, Facebook, YouTube, scrolling`, `Reading = books & articles`, `Exercise`, `Meals`, `Class`, `Sleep = auto overnight`, `Social`, `Chores`, `Commute`), with `Class` always included in `TaxonomyEvolver.makeProfile`.
  - Defaulted `menuBarStreak = true` on fresh non-legacy installs (`Sources/AppSettings.swift`) so the menu bar matches onboarding from minute one.
- **News/Facebook → `Leisure`, Email → `Admin` & Generalized Coding Heuristics** (`FocusCore/ScreenClassificationPolicy.swift`, `FocusCore/WorkspaceProfile.swift`, `FocusCore/FocusStreak.swift`, `FocusCore/DriftNudgePolicy.swift`, `FocusCore/ScreenLabeler.swift`, `FocusCore/CoachEpisode.swift`, `FocusCore/SessionContinuity.swift`, `Sources/ScreenWatcher.swift`, `Sources/FocusStreakStore.swift`):
  - Expanded `isNewspaper` (MSNBC, CNBC, NPR, PBS, Al Jazeera, SFGate, SF Chronicle, Daily Cal, etc.), added `isNewsVideo` (news broadcasts on YouTube → `Leisure` / `"News"`), expanded `isSocialFeed` / `Tier0ScreenClassifier` for Facebook (`fb.com`, `messenger.com`, `Facebook`), and added deterministic hard rules in `ScreenWatcher.classifyOnDevice` for news/social → `Leisure` and mail threads → `Admin`.
  - Kept `com.apple.mail` 100% private (zero capture/OCR/title) while labeling it `Admin` (with the 60s email grace window in `FocusStreakStore`), generalized `SWE` policy guards to `"Coding"`, and enabled daytime auto-start (`5 AM+`) on `Admin`/`Leisure` when `screenAutoAlways && !commitmentEnabled`.
- **1-Sentence Away Return & Automatic Overnight Sleep for Untracked Nights** (`FocusCore/AwayDescriptionClassifier.swift`, `FocusCore/OvernightSleep.swift`, `Sources/AwayPanel.swift`, `Sources/PresenceMonitor.swift`):
  - Added pure `AwayDescriptionClassifier` (instant offline keyword + user-class matching → Apple Intelligence → fast Grok fallback) + 1-tap default chips (`Exercise`, `Meals`, `Class`, `Social`, `Break`) + confirmation toast on `AwayPromptView`, and auto-started the day on daytime return so morning workouts always get the 1-sentence check-in.
  - Added `OvernightSleep.untrackedNights(...)` and `PresenceMonitor.onBackfillMerged` so overnight away stretches (`3h+` across `1–6 AM`) log as `Sleep` automatically even when no timer was running or the Mac restarted.
- **Self-Explanatory UI Across Every Screen** (`Sources/TimerView.swift`, `Sources/DayCalendarView.swift`, `Sources/WeekView.swift`, `Sources/DashboardView.swift`, `Sources/CategoryRulesSheet.swift`, `Sources/SettingsView.swift`):
  - Surfaced actual category names (`Quantum Mechanics`, `Research`, `Leisure`, `Admin`, `Exercise`, `Sleep`…) directly on `Today`, `Week`, and the expanded menu bar popover instead of collapsing into generic `Life` / `Free time` buckets; replaced bare `•••` pill with grouped `Other ▾`, added `"· on screen"` & inline plain-English helpers everywhere, and added `Ask Focus…` to sidebar `More tools`.

## Next Up — Half-Day Fresh-User Self-Test & Brother Launch Roadmap (Tracked 12/07)

1. **Run Magnus's half-day fresh-user self-test & audit all logs:** Launch the public release build in a clean isolated test directory (preserving Magnus's real Focus store untouched) for real afternoon homework/work, then inspect `taxonomy-evolution.jsonl`, `prompt-log.jsonl`, `screen.json`, `working-context.json`, `timeline/`, and `sync.log` alongside his verbal experience to tune onboarding, auto-switching, and adaptive taxonomy rules before shipping to his brother.
2. **Cut notarized `v2.3.0` release & run live 2-Mac brother onboarding:** Run `./scripts/publish.sh` (uploads Apple-notarized `Focus.dmg` + `Focus-Chrome-Extension.zip`), text brother the Circle Pod invite link, walk him through Screen Recording + `Settings → Tracking → Chrome extension` (`Reveal extension folder…`) + pasting the Grok key (`Settings → Tracking → Cloud AI`), and audit his first 48h logs for UC Berkeley / Theoretical Chemistry mislabels.
3. **Soft browser-level scrolling friction (no `sudo`):** Add an optional 10-second calm pause interstitial in `ChromeExtension` when opening Reddit/X/Instagram/YouTube Home during focus (or exceeding a scrolling threshold) — much gentler than `/etc/hosts` hard blocks and directly addresses compulsive tab-opening loops.
4. **Idle / pre-focus scrolling nudge:** Currently `FocusStreak` nudges 10s into scrolling *during* a focus block, while `Today` surfaces pre-focus scrolling honestly; add an optional calm nudge when unstarted morning/idle scrolling passes 15m (`"15m on YouTube/Reddit — start a focus block?"`).
5. **Unlisted Chrome Web Store listing:** Eliminates Chrome's unpacked Developer Mode warning banner on restart and auto-updates the extension alongside Focus's silent app auto-updater.
6. **Day-1 dismissible setup checklist banner:** Compact 2-item banner on `Today` for fresh installs pointing directly to Chrome Extension install & optional Cloud AI so users don't hunt in Settings.
7. **UC Berkeley course & multi-window tuning:** After brother's first week, refine `CoachCourse` / `WorkContext` on real Berkeley grad courses (e.g. `CHEM 220A`, `PHYSICS 221A`) and split-screen `Preview`/`Skim` + `Overleaf` + `Mathematica` workflows.
8. **On-device 1-line daily headline & 7-day scrolling trend chart (zero Grok):** Deterministic daily takeaway on `Today` and scrolling-minutes-per-day trend on `Insights` even without Cloud AI.
9. **Metered Cloud AI proxy (before User #2–#10):** Sharing a personal xAI key works for brother (protected by `CoachBudget` daily cap), but sharing beyond family needs a Cloudflare Worker proxy or pure on-device Apple Intelligence parity.

## Opinionated Onboarding, Living Adaptive Taxonomy & Simplified Circle — 12/07

- **Natural-Language Life Setup & Living Adaptive Taxonomy** (`FocusCore/WorkspaceProfile.swift`, `FocusCore/TaxonomyEvolver.swift`, `Sources/TaxonomyEvolutionStore.swift`, `Sources/WorkspaceProfileStore.swift`, `Sources/OnboardingView.swift`, `Sources/DayCalendarView.swift`, `Sources/SettingsView.swift`, `Sources/LockInApp.swift`, `Sources/QuickSwitch.swift`):
  - Replaced preset cards, category chips, goal steppers, and option overload in `OnboardingView` with a 4-step teaching + plain-English setup flow: Step 0 teaches Focus (automatic menu-bar tracking, honest focus vs. scrolling truth, private Circle); Step 1 takes the user's display name + free-text description of their days/goals and synthesizes 3–4 starter categories (`TaxonomyEvolver.synthesizeInitial`: Grok → Apple Intelligence → heuristic); Step 2 previews starter pills (`Adapts automatically`) + Screen Recording permission + **Relaunch Focus** (persisting draft state in `UserDefaults` across Screen Recording relaunches); Step 3 joins a Circle Pod cleanly.
  - Added `TaxonomyEvolutionStore` (`Focus/taxonomy-evolution.jsonl`) to observe real screen spans, browser hosts, `WorkContext` threads, and user corrections continuously (first pass ≥25m observed, then every 90m / ≥25m new activity, max 6/day, plus manual `Settings → General` & `focus://evolve-taxonomy`), silently tuning `classifierHint`/`appPriors` and applying guarded structural `.add`/`.rename`/`.merge` refinements (bounded 2–5 focus categories, life categories immutable, forbidden generic/distraction priors filtered) with a calm undoable Today banner.
  - Hardened `WorkspaceProfileStore.detectExistingLegacyInstall()` to always return `false` on public release bundles (`com.seismos.focus`), and simplified non-legacy `Settings → General` (editable life description + adaptive categories card, collapsed add-ons, no preset/deep-target clutter).
- **Option-Free Circle Sharing** (`Sources/CircleView.swift`, `Sources/SocialStore.swift`):
  - Removed the 4-tier sharing/privacy dropdown (`Pulse / Category / Story / Pact`), `"Accountability Pact"` toggle/jargon, and Pod style picker — every Pod defaults to verified rings + category timeline (`.story`, raw screen titles/URLs/screenshots never leave the Mac), with a single **Pause sharing** (2h) button and a `•••` Pod menu (**Copy invite link**, **Copy invite code**, **Leave Pod**).
  - Normalized legacy persisted pods to `.story` (`myPactOptIn = false`) and handled HTTP `404` on deleted Pods cleanly in `SocialStore.fetchPodState`.
- **Verified**: `511/511` `FocusCore` tests (`TaxonomyEvolverTests`), clean local (`-DFOCUS_LOCAL`) + public Developer-ID-signed `Focus.dmg` (`ZERO_LOCAL_LEAKS`, bundled `ChromeExtension`), and invisible light/dark visual QA.

## Brother / User #1 Readiness Overhaul — 12/07

- **Classification & Extension-Free Scrolling Accuracy** (`ScreenClassificationPolicy.swift`, `ScreenLabeler.swift`, `WorkspaceProfile.swift`, `FocusStreak.swift`, `WindowTimelineRecorder.swift`, `FocusStreakStore.swift`, `ScreenWatcher.swift`):
  - Candidate-gated legacy `AI`, `Recruiting`, and `SWE` policy rules on `WorkspaceTaxonomy.active.tagNames` so ML-for-chemistry / PyTorch / fellowship work in a `Researcher` workspace is never overwritten and dropped to `Unclear`.
  - Split local vs. cloud browser privacy: `WindowTimelineRecorder.buildFront` keeps non-private macOS window titles locally even without the Chrome extension (stripping incognito/Private markers and Chrome incognito reports), while cloud Grok export stays strictly extension-verified `.regular`.
  - Added instant distraction detection in `FocusStreakStore` (`isSocialFeed` / `isYouTubeHome` / `isDistractionURL` / `isPersonalMediaApp`) and expanded `isSocialFeed`, `FocusStreak.name`, and `Tier0ScreenClassifier` to catch Reddit, X, Instagram, TikTok, YouTube Shorts/Home, Bluesky, Twitch, Netflix, and Hacker News from titles alone while routing STEM/quantum/physics/chemistry YouTube lectures (`showsScienceSubject`) to study.
- **Grad Researcher Onboarding, Goals & Display Names** (`WorkspaceProfile.swift`, `WorkspaceProfileStore.swift`, `GoalsStore.swift`, `OnboardingView.swift`, `DayStoryView.swift`, `TimerView.swift`, `WeekPageView.swift`):
  - Enriched `.researcher` preset for STEM/Theoretical Chemistry grad workflows (Overleaf/LaTeX, Mathematica/Jupyter/VS Code/SSH/Savio/PySCF/Q-Chem/Gaussian/PyMOL/ChemDraw, Zotero/Skim/Preview PDFs, arXiv/ACS/AIP/APS/Nature/Science, bCourses/Canvas/Gradescope/Piazza, StackExchange).
  - Enabled `"Track my classes & exams from Calendar"` for both `.student` and `.researcher`, added 1-click `+ Add Coursework` chip (with bCourses/Gradescope priors), and added Screen Recording **Relaunch Focus** button & guidance in Onboarding Step 2.
  - Added `GoalsStore.syncStarterGoalIfUnedited(for:)` called from `finishOnboarding`/`applyPreset` so Insights goals track the user's real categories from minute 1, and replaced leaked `CategoryGroup.rawValue` strings with `CategoryGroup.displayName` across Today, Popover, and Week.
- **Today & Popover Honesty Cards, Cloud AI Key UI & Bundled Chrome Extension** (`DayStoryView.swift`, `TimerView.swift`, `XAIClient.swift`, `CoachCourse.swift`, `CoachEpisode.swift`, `CoachDay.swift`, `CoachChat.swift`, `YouTubeFeed.swift`, `YouTubeProfile.swift`, `SettingsView.swift`, `AppSettings.swift`, `BrowserBridge.swift`, `LockInApp.swift`, `ChromeExtension/background.js`, `build.sh`, `scripts/release.sh`, `scripts/publish.sh`):
  - Replaced dead-end `"Only your tracking — Settings → AI"` card on `DayStoryPage` with on-device **Focus time (% screen-verified)**, **Deepest stretch**, **Scrolling & feeds** glance stats, an **On-device screen check** side card listing top scrolling culprits, and expanded-popover scrolling telemetry (`TimerView`); gated `"Ask Focus"` on `Coach.client != nil`.
  - Generalized all Grok Cloud AI prompts (`CoachEpisode`, `CoachDay`, `CoachChat`, `YouTubeFeed`, `YouTubeFilterTrainer`) and `CoachCourse.studyCategories` to follow `WorkspaceTaxonomy.active` (zero Yale/CPSC/LeetCode leakage for non-legacy installs; zero regression for legacy).
  - Added `XAIKey.save`/`delete` + a Keychain `SecureField` in `Settings → Tracking → Cloud AI` (visible to all users) and collapsed `Focus modes & Apple Shortcuts` on non-legacy installs.
  - Bundled `ChromeExtension` (excluding `tests/`) inside `Focus.app/Contents/Resources/ChromeExtension` + `Focus-Chrome-Extension.zip` in release builds, added `BrowserBridge.prepareChromeExtensionFolder()` + `Settings → Tracking → Chrome extension` (`Reveal extension folder…` & `Copy chrome://extensions`), defaulted `darkPagesMode = "off"` on fresh installs, and gated `syncLeetCode`/`syncMobileYouTubeHistory` via `BrowserBridge.State`.
- **Verified**: `502/502` `FocusCore` tests (`BrotherReleaseTests`), `15/15` Chrome extension JS tests, `8/8` Circle Cloudflare Worker tests + live `/health`, both local (`-DFOCUS_LOCAL`) and public Developer-ID-signed DMG builds (`ZERO_LOCAL_LEAKS`, `DMG_CODESIGN_OK`, `DMG_CHROME_EXT_OK`, `focus-notary` profile active).

## Unified Passive Cross-Device Tracking & Dual-Layer Timeline — 12/06

- **Engine & Model** (`FocusCore/CrossDeviceFusion.swift`, `FocusCore/DeviceActivity.swift`, `CrossDeviceFusionTests.swift`):
  - Extended `DeviceActivity` CloudKit schema backwards-compatibly with `.motion`, `.visit`, `.healthBucket`, `.web`, `url`, `metadata`, and batch saves (`DeviceActivityCloud.saveBatch`).
  - Built pure `CrossDeviceFusion` engine: anti-inflation gate (`cleanAppSpans` merges `<15s` Control Center bounces, caps unclosed opens by bucket prior, clips on active Mac input, rejects Sleep/Workout ghosts), physical context inference (`CoreMotion` Commute/Exercise, `CLVisit` labeled places, HealthKit step/stand mealtime Home/Cooking heuristic), and Dual-Layer `ConcurrentActivity` overlays (Layer-2 Ambient Study attached alongside physical blocks like `Meals + Core Dumped (CPSC 3231)` without double-counting 24h wall clock).
- **Mac Hub + Local Collectors** (`Sources/CrossDeviceStore.swift`, `#if FOCUS_LOCAL` `Sources/Local/MobileFootprints/MobileFootprintCollector.swift`, `Sources/BrowserBridge.swift`, `Sources/ScreenWatcher.swift`, `Sources/DayStoryView.swift`, `ChromeExtension/background.js`):
  - Added passive 15-min mobile YouTube history sync (`myactivity.google.com/product/youtube` + `youtube.com/feed/history` duration join → `POST /mobile/youtube`), local Chrome `SOURCE_SYNCED` History SQLite copy reader, iCloud Drive Notability/GoodNotes/PDF modification scanner, and Apple Podcasts synced library reader; mobile study footprints feed directly into `WorkContextStore`.
  - Upgraded `ScreenWatcher.deviceBlocks` to use `CrossDeviceFusion.cleanAppSpans` and surfaced `Ambient study` glance metric, inline Layer-2 overlay pills, inferred physical away blocks (1-click Fill), and 1-click `CLVisit` place naming in `DayStoryView`.
- **iPhone / iPad (`FocusPad`)**:
  - Added `MobileSensorSync.swift` (`CMMotionActivityManager` 7d log + `CLVisit` background wakeups + Safari extension queue bridge), `HealthImport.syncPhysicalBuckets` (10-min step/stand buckets), upgraded `LogAppIntent` + 5-bucket `LogActivityBucketIntent`, synced `countUpTimer` in `PadSettings`, and added `FocusSafariExtension` target in `FocusPad/project.yml`.
- **Pending user device steps**: Reload the Chrome extension (`chrome://extensions` → Focus Blocker → reload) to activate passive mobile YouTube history sync; run `./install_ios.sh` with iPhone/iPad unlocked to install the new passive sensors + `FocusSafariExtension`, then grant Motion/Places in `FocusPad → Settings` and enable Focus in iOS `Settings → Safari → Extensions`.

## Personal-Media `Leisure` Rule & Feedback-Loop Fix (Photos Counted as School) — 12/06

- **Root-Cause Autopsy (`screen.json`, `journal/2026-12-06.jsonl`, `working-context.json`, `sync.log` 17:41–17:54 EST)**:
  1. `Photos` (`com.apple.Photos`) had no deterministic personal-media rule in `ScreenClassificationPolicy` or `Tier0ScreenClassifier`, so fullscreen empty-title frames fell through to `uncertain` and `Photos|Search` hit the 3B model anchored on `runningCategory = "SWE"`.
  2. The 3B model repeatedly hallucinated `SWE` on `Photos|Search` (`"Recent tasks involve computer systems..."`, `"Photos app is used for coding..."`), breaking the 3m `autoLeaveFocusSeconds` `Leisure` run (`Library` → `Search` → `Library`) for ~10 min while sticky `windowLabel`/`recentWindowLabel` cached `"Search"` (not in `isGeneric`).
  3. Those hallucinated `SWE` snapshots poisoned both `SessionContinuity` (feeding `albums, argentini, comparison` into the active `SWE` thread, which then self-reinforced via `source="thread"`) and `working-context.json` (minting 3 durable 10-day `SWE` threads for November/December 2023 photos).
- **Fix** (`ScreenClassificationPolicy.swift`, `WorkspaceProfile.swift`, `ScreenAutoSwitchPolicy.swift`, `SessionContinuity.swift`, `WorkContext.swift`, `ScreenLabeler.swift`, `CoachEpisode.swift`, `ScreenWatcher.swift`):
  - Added `ScreenClassificationPolicy.isPersonalMediaApp` (`Photos`, `Photo Booth`, `Music`, `TV`, `Podcasts`, `Spotify`, `Chess`, `Steam`) as Stage-1 `hardInvariant` (`Leisure`), short-circuited in `ScreenWatcher.classifyOnDevice` (`source = "app-rule"` so it bypasses the 3B model, resists `cloudLabel`/`WorkContext` overrides, and still waits the patient 3m `leavesFocusForLife` window before breaking focus).
  - Hardened `ScreenAutoSwitchPolicy.runRequirement` (`allHardRule && !leavesFocusForLife`), guarded `SessionContinuity.observeConfirmed`/`infer` (plus `source != "thread"`), blocked personal-media apps and unanchored generic-title `.liveScreen` guesses in `WorkContext`, expanded `ScreenWatcher.isGeneric` (`search`, `library`, `recents`, `favorites`), and added `photos`/`photo booth`/`spotify` to `Tier0ScreenClassifier`.
- **Verified**: 493/493 `FocusCore` tests pass (`ScreenClassificationTests`, `WorkContextTests`, `ScreenAutoSwitchTests`), clean build, deployed, and cleaned poisoned `working-context.json` threads.

## Persistent Working Context Graph & Screen-Tracking Root-Cause Fixes — 12/06

- **Root-Cause Autopsy (from `2026-12-06` `screen.json`, `episodes`, `screen-cloud-disagreements.jsonl`, `screen-notes.json`, `presence.json`)**:
  1. `model-swe-editor-source-file` vetoed `.md` / bare SSH workspaces (`Code :: README.md — 08_PSet_Shell [SSH: node.zoo.cs.yale.edu]`) for both the 3B model AND kNN.
  2. `ScreenLabeler` passed `runningCategory = "Admin"` to the 3B model, anchoring it onto `Admin` for 35m of PSet 8 setup.
  3. Checking `Messages` (`privateApps`) called `taskContext.clear()` and `sessionContinuity.clear()`, wiping all short-term context on every text glance; screen lock wiped everything else.
  4. Neither `ScreenLabeler`, `CoachEpisode`, nor `SessionContinuity` carried context from planning/review sessions (e.g. finals catch-up identifying CPSC 3231 PSet 8 as #1 priority) into subsequent work, so `(805) The Weird Way Linux Creates Processes - YouTube` (Core Dumped: `fork`/`exec`/`pstree`/parent-child PIDs) was labeled `Leisure` by both local 3B and Grok.
  5. `CoachEpisode.enforceDepth` stripped `course` and `concepts` whenever local 3B + stale timer said `Admin`/`Leisure` even when Grok returned `SWE`, and `ScreenWatcher.cloudLabel` refused to upgrade weak `model` life guesses.
  6. A 6-second ChatGPT glance (`Caesar Salad Recipe`) hijacked the study-note title of a 14m `CPSC 3231 PSet 8` block in `updateNotes()`.
- **Implementation**:
  - Added pure `WorkContext` graph (`FocusCore/WorkContext.swift`) + persisted `WorkContextStore` (`Sources/WorkContextStore.swift`, `Focus/working-context.json`) with 7-day episode cold-start backfill, planning-to-execution `.planned` thread extraction, artifact/course/keyword matching + conservative life-label rescue (respecting all hard invariants), exponential recency decay, and Pin/Done/Forget UI in `Sources/ScreenActivityView.swift`.
  - Wired `activeWorkContext` across `ScreenLabeler`, `CoachEpisode`, `SessionContinuity`, `LiveBriefingStore`, `StrategistStore`, `AgentHarnessBridge`, and `scripts/focus-mcp.py`; added idempotent `paint_sessions` & `update_work_context` inbox commands so timeline repairs go strictly through Focus's own SwiftData `ModelContext`.
  - Fixed all 6 root causes in `ScreenClassificationPolicy`, `ScreenLabeler`, `CoachEpisode`, and `ScreenWatcher`.
- **Verified**: 481/481 `FocusCore` tests (`WorkContextTests`, `ScreenClassificationPolicyTests`, `CoachEpisodeTests`), both local (`-DFOCUS_LOCAL`) and public release builds clean, deployed locally, and repaired today's (`2026-12-06`) mislabeled CPSC 3231 / Reading / Linux Processes blocks via `ModelContext`.

## Circle Peer Visibility Overhaul & Sandbox Updater Fix (v2.2.0) — 12/06

- **Sandbox & Dev Updater Gate** (`Sources/AppUpdater.swift`, `Sources/DashboardView.swift`, `Sources/SettingsView.swift`):
  - Added `AppUpdater.isUpdaterAllowed` (`isReleaseInstall && FOCUS_SANDBOX != "1"`) guarding background checks, manual checks, sidebar Update button, and `installAvailableUpdate()` so dev builds and `./scripts/test-fresh-user.sh` sandboxes can never self-overwrite or relaunch outside the sandbox.
- **Category-Labeled Circle Timeline & Rich Peer Visibility** (`FocusCore/SocialCore.swift`, `backend/social-worker/`, `Sources/SocialStore.swift`, `Sources/CircleView.swift`):
  - Extended `SocialDayRibbon.Segment` with optional `category: String?` (redacted below Tier 1, backwards-compatible), added `categoryTotals`, `focusBlockStats` (block count & avg duration), `lastFocusSegment`, `SocialDailyConsistency` (7-day dots), and `SocialProjector.overlapWithPeers`.
  - Updated Cloudflare Worker `GET /v1/pods/:podId/state` (`8/8` tests, deployed live) to return `yesterdayRibbons` + `weeklyHistoryByUser` with server-side `redactRibbonPayload`.
  - Upgraded `SocialStore` with optional 1-line `"Working on…"` notes (`statusHeadline`), automatic 6-day ribbon backfill on launch/join, and yesterday/7-day syncing.
  - Upgraded `CircleView`: Live Desk finish countdowns (`18m left`), inline `"Working on…"` editor on your card, idle/break context (`Finished Coding 14m ago`), 7-day consistency dots (`M T W T F S S`), `Today · Yesterday` timeline toggle, inline category labels on wide bars, hover time/category/verification inspection, per-person category legend pills, start time + block depth, live `Now` line, and co-working overlap highlights (`Locked in together Xm`).

## Local-Only Feature Architecture (`#if FOCUS_LOCAL`) & Words Integration — 12/06

- **Compile-Time Local Feature Seam** (`build.sh`, `scripts/release.sh`, `Sources/Local/LocalFeatures.swift`):
  - `./build.sh` / `./deploy.sh` now compile with `-Xswiftc -DFOCUS_LOCAL` (opt-out via `FOCUS_NO_LOCAL=1`).
  - `./scripts/release.sh` / `./scripts/publish.sh` compile into an isolated `--scratch-path .build/public-release` **without** `-DFOCUS_LOCAL`, guaranteeing `Sources/Local/` code is completely excluded from distributed `Focus.dmg` binaries (and preventing cache thrash between local and release builds).
  - `LocalFeatures.isEnabled` additionally checks `FOCUS_SANDBOX != "1"` so `./scripts/test-fresh-user.sh` still tests the exact public experience.
- **Reference Local Feature — Words** (`Sources/Local/Words/`, `Sources/DashboardView.swift`, `Sources/QuickSwitch.swift`, `Sources/LockInApp.swift`):
  - Combined `~/Code/words` into Focus's native Apple light/dark design: Library (search/add, Word of the Day, All/Focus/Due filters, 4-step Production Ladder, pronunciation, clickable synonyms/antonyms, bulk import), Practice (thought→word retrieval with progressive hints, dictation, AI sentence feedback, near-synonym discrimination), and 60s unprompted Talk (live transcript highlighting + AI usage verdicts + spontaneous-use mastery promotion).
  - Reads/writes `~/Library/Application Support/Words/words.json` directly (preserving all 35 live words + practice history + `WidgetCenter` timeline reloads for the desktop widget).
  - Accessible via Workspace sidebar (`Words`), `⌃⌥⌘J` palette (`Words`, `Practice Words`, `Words 60s Talk`), and `focus://words[/practice|/talk]`.

## 3-Tier Generalization Overhaul, Rethought Onboarding & Beta Channels (v2.1.0) — 12/06

- **Root-Cause Fresh-Install Fixes** (`Sources/AppSettings.swift`, `Sources/WorkspaceProfileStore.swift`, `Sources/PrepStore.swift`, `Sources/SocialStore.swift`, `Sources/QuickSwitch.swift`):
  - Fixed the onboarding-skip race where `AppSettings.init()` persisted starter `tags` on Launch #1 (before Move-to-Applications relaunched), causing Launch #2 to mark `hasCompletedOnboarding = true` and fall back to `NSFullUserName()`.
  - Cleared `CoachCourse._roster` on non-legacy startup, defaulted `leetCodeNudge = false` / `homeworkDailyGoal = 0` / `problemSources = []`, gated `PrepStore.scheduleNudge()` + `BrowserBridge.onLeetCodeHistory` + `AgentHarnessBridge`, and buffered pre-onboarding `focus://pod/join?code=...` deep links into `SocialStore.pendingInviteCode` so onboarding always collects the user's real display name before joining.
- **3-Tier Product Partitioning (Core → Opt-In Add-Ons → Legacy Power Tools)** (`FocusCore/WorkspaceProfile.swift`, `Sources/DashboardView.swift`, `Sources/DayCalendarView.swift`, `Sources/InsightsView.swift`, `Sources/InsightsStore.swift`, `Sources/SettingsView.swift`, `Sources/QuickSwitch.swift`):
  - Every onboarding preset now starts with an uncluttered Core sidebar (`Today · Week · Circle · Insights · Settings`, zero enabled add-ons, no `CS + Quant / SWE Prep` in onboarding).
  - Settings defaults to 3 clean tabs (`General · Tracking · Circle & Updates`), splits `Optional add-ons` (`Notes`, `Courses & Exams`, `Reading List`, `Site Blocker`, `AI Usage`) from collapsed `Specialized packs (Interview Prep, Recruiting)`, adds editable Display Name + `Setup…`, and gates legacy/unpublished tools (`LiveBriefingCard`, `NextBlockSummary`, MCP `Ask Focus`, `Cloud AI`, `Dark pages`, `YouTube feed compiler`, classifier accuracy, `iCloud sync` without entitlement).
  - Simplified `Insights` for non-legacy users (focus total + longest unbroken stretch hero, dynamic day table hiding avoided/AI columns unless applicable).
- **Rethought 4-Step Onboarding + Stable/Beta Channels + Fresh Sandbox** (`Sources/OnboardingView.swift`, `Sources/AppUpdater.swift`, `scripts/publish.sh`, `scripts/test-fresh-user.sh`):
  - Step 1 requires a real display name + 5 universal workflows (+ optional Student `Track my classes & exams` checkbox); Step 2 previews live twin Focus & Deep rings; Step 3 checks real `CGPreflightScreenCaptureAccess()` with 1-click Screen Recording enable + skip; Step 4 pre-fills invite codes, joins live, and lands straight on **Circle** when a Pod is joined.
  - Added `Stable` vs. `Beta` release channel in `AppUpdater` + `./scripts/publish.sh --beta` (GitHub pre-releases) and 1-command isolated `./scripts/test-fresh-user.sh` sandbox.

## Live Circle Backend, Silent Beta Auto-Updater & v2.0.0 Release — 12/06

- **Live Cloudflare Backend**: Created remote D1 `focus-social` (`0c6aa735-bf5f-46f2-9f39-d8a8f999fe4d`), applied `schema.sql`, set `ALLOW_DEV_AUTH = "false"` + 256-bit `AUTH_SECRET`, deployed `https://focus-social-worker.melbournemagnus.workers.dev`, and baked the URL into `config/social-url.txt` (smoke-tested `/health`, `/download`, `/v1/auth/register`).
- **Zero-Click Beta Auto-Updater + Move-to-Applications Guard** (`Sources/AppUpdater.swift`, `Sources/LockInApp.swift`, `Sources/SettingsView.swift`, `Sources/DashboardView.swift`, `scripts/publish.sh`):
  - `AppUpdater.promptMoveToApplicationsIfNeeded()` prompts release installs (`com.seismos.focus`) launched from a DMG, Downloads, Desktop, or App Translocation to move to `/Applications` (or `~/Applications`) and relaunch cleanly.
  - Polls GitHub Releases every 30 min (ETag `304`) + wake, stages verified (`codesign --strict` + `MUR9TJXP6S` + `com.seismos.focus`) updates in Application Support, and silently swaps + relaunches (`--args --quiet`) when idle or on quit (never overwrites dev installs on `com.magnus.focus`).
  - `./scripts/publish.sh` auto-bumps the patch version from the latest GitHub tag and publishes canonical `Focus.dmg`.
- **Runtime CloudKit Entitlement Guard (Release Crash Fix)** (`FocusCore/ModelContainer.swift`, `DeviceActivity.swift`, `ReadingSync.swift`, `Sources/LockInApp.swift`, `Sources/SettingsView.swift`, `Sources/AppUpdater.swift`):
  - Fixed immediate `SIGTRAP` on launch inside `PFCloudKitContainerProvider` on direct Developer ID Mac releases (`com.seismos.focus`) that lack an embedded CloudKit provisioning profile by checking `com.apple.developer.icloud-container-identifiers` + `CloudKit` via `SecTaskCopyValueForEntitlement` at runtime (`FocusModelContainer.hasCloudKitEntitlement`). Dev builds (`com.magnus.focus`) keep full iCloud Mac ↔ iPad sync unchanged; release builds stay cleanly local-only for SwiftData while syncing Circle Pods via Focus Cloud.
  - Also taught `AppUpdater.promptMoveToApplicationsIfNeeded()` to prefer `~/Applications` if `/Applications/Focus.app` already exists with a different bundle ID (so same-Mac testing never clobbers the dev install).
- **Notarized Release Pipeline**: Stored Apple `focus-notary` Keychain profile, wired `scripts/publish.sh` to auto-use it, added `codesign --timestamp` retries in `scripts/release.sh`, and published Apple-notarized + stapled `Focus.dmg` (`source=Notarized Developer ID`).

## Circle Sync Completion, Weekly Pod Goal & Generalization Cleanup — 12/04

- **Real End-to-End Pod State & Multi-Pod Sync** (`backend/social-worker/src/protocol.ts`, `podRoom.ts`, `index.ts`, `FocusCore/SocialCore.swift`, `Sources/SocialStore.swift`, `Sources/TimerManager.swift`):
  - Added `GET /v1/pods/:podId/state` (redacted peer `todayRibbons`, live-scored `wagers`, cooperative `weeklyGoal`), `GET/POST /v1/pods/:podId/wagers`, and live `PATCH /v1/pods/:podId/member` + WebSocket `PRIVACY_UPDATE` so changing privacy tier or Brother Pact opt-in re-redacts immediately.
  - Upgraded `SocialStore` to maintain simultaneous WebSockets across up to 6 joined Pods, compute true `(timer ∩ ScreenWatcher(focus)) \ PresenceMonitor(away)` verified overlap (`SocialProjector.verifiedOverlapMinutes`), sync Co-Op countdowns onto `TimerManager.startFocus(until:)`, and skip synthetic preview pods whenever a live server URL is baked in.
- **Product Cohesion & Generalization Cleanup** (`Sources/CircleView.swift`, `Sources/DayCalendarView.swift`, `Sources/WeekPageView.swift`, `Sources/DashboardView.swift`, `Sources/SettingsView.swift`, `Sources/LockInApp.swift`):
  - Replaced RPG `Circle Boss Fight` HP with an Apple-Fitness-style `Weekly pod goal` card (`SocialWeeklyPodGoal`).
  - Sealed remaining student/interview-prep leaks on `DayCalendarPage` (`Top course`, course cards, prep card, dynamic `g.displayName` time bars), `WeekPage` (`coursesCard`, `examsCard`, `prepWeekCard`, headline), `DashboardView` (`More tools`), and `SettingsView` (`Tools` tab).
  - Skipped the forced `"The page is still blank"` morning gate in `PopoverContent` when `!settings.commitmentEnabled && !needsYesterdayRecall`, dropped the redundant `Stats` tab from the 360px popover remote, and added an ambient live-friend counter (`IdleMenuBarLabel`) to the idle menu bar.
- **Verified**: 473/473 `FocusCore` tests (`testVerifiedOverlapSubtractsAwayAndUnverifiedSpans`), 7/7 Worker tests (`computeWeeklyPodGoal`), clean release build & hidden visual verification.

## Zero-Config Friend Download, Invite Landing Page & Auto-Updates — 12/04

- **No Server URL / Token Friction** (`config/social-url.txt`, `build.sh`, `scripts/release.sh`, `Sources/SocialStore.swift`, `Sources/CircleView.swift`, `Sources/SettingsView.swift`, `backend/social-worker/src/index.ts`):
  - Baked `FocusSocialServerURL` + `FocusDownloadURL` directly into `Info.plist`; added `POST /v1/auth/register` returning a signed 90-day HMAC Bearer token automatically on first launch.
  - Replaced `CircleView`'s `Server` button with a primary **Share invite** button (`https://<worker>/join/<CODE>` or direct `Focus.dmg` link + code) and moved custom server override into a collapsed `Advanced` disclosure in `Settings → Sync`.
- **1-Click Web Download & Invite Page** (`backend/social-worker/src/landing.ts`, `backend/social-worker/src/index.ts`):
  - Worker serves Apple-native dark/light `/download` and `/join/:code` HTML pages linking straight to `https://github.com/magnus-em/focus/releases/latest/download/Focus.dmg` + `focus://pod/join?code=<CODE>` deep link + copyable code pill.
- **Verified In-App Auto-Updater & 1-Command Publisher** (`Sources/AppUpdater.swift`, `Sources/DashboardView.swift`, `Sources/LockInApp.swift`, `scripts/publish.sh`):
  - Checks GitHub Releases (`magnus-em/focus`) silently, verifies strict codesign + Team ID `MUR9TJXP6S` on mounted `Focus.app`, and swaps `/Applications/Focus.app` atomically (never interrupts active focus).
  - `VERSION=2.0.0 ./scripts/publish.sh` builds, Developer-ID signs, optionally notarizes, and uploads canonical `Focus.dmg` via `gh release`.
- **One-time setup to go live for brother & friends**:
  1. Deploy Worker once (`cd backend/social-worker && npm install && npx wrangler login && npx wrangler d1 create focus-social && npx wrangler d1 execute focus-social --remote --file=schema.sql && npx wrangler secret put AUTH_SECRET && npx wrangler deploy`), then paste the `workers.dev` URL into `config/social-url.txt`.
  2. Store Apple notarization credentials once (`xcrun notarytool store-credentials focus-notary ...`) and run `VERSION=2.0.0 NOTARY_PROFILE=focus-notary ./scripts/publish.sh`.

## Autonomous Calendar `Class` Lifecycle Fix — 12/03

- Diagnosed from `prompt-log.jsonl`, `sync.log`, `presence.json`, `screen.json`, and `episodes/2026-12-03.jsonl` why `Class` ran continuously from 1:05 PM → 5:05 PM (4h) despite Discrete Math ending at 2:20 PM and 50+ min of Recruiting on screen:
  1. `ScreenCoach.consider()` checked `trailingRun(notBefore: ended.endDate)` just 35s after 2:20 PM (guaranteed `nil` since a run requires 2 min), fell straight through to `suggestClassExit`, and burned `classExitAsked`.
  2. Clicking `✕` on `AwayPromptView` called `dismissCard()` → `onKeep()` (`"kept Class"`) instead of `onClose()`.
  3. After `classExitAsked` was set, `ScreenCoach` unconditionally returned `"In Class: no suggestions"` forever without checking if a class was still active.
  4. `ClassCalendar.endedClass` returned `nil` whenever a later class (4:00 PM Probabilistic Programming) started, and `AwayAutoStop` skipped `Class` as a life tag, letting two lectures fuse across a 1h 40m gap.
  5. `DayStory.fixList` skipped all `tr == "Class"` rows even outside calendar hours, and `CoachCourse.direct` attributed an `AI` startup chat during `MATH 244` to `MATH 244` solely because `trackedCategory == "Class"`.
- **Fix** (`FocusCore/ClassAutopilotPolicy.swift`, `FocusCore/DayStory.swift`, `FocusCore/CoachCourse.swift`, `Sources/ScreenWatcher.swift`, `Sources/ClassCalendar.swift`, `Sources/TimerManager.swift`, `Sources/AwayPanel.swift`):
  - Pure `ClassAutopilotPolicy` state machine: waits up to 5m after class end for any-category screen run (focus or life), falls back to dominant post-class screen category or stops cleanly at `ended.end` (including on 30s ticks / away / sleep / wake), splits across ≥ 15m gaps before later classes, overrides auto-entered lectures after ≥ 10m sustained non-lecture work (`Recruiting`/`LeetCode`/Focus-project `Admin`), and honors explicit manual overrides (`screenClassManualOverrides`).
  - Fixed `AwayPromptView` `✕` to call `closeCard()` (`onClose`), `DayStory.fixList` to subtract calendar class windows rather than skipping all `Class`, and `CoachCourse.direct` to reject conflicting subject attribution during `Class`.
- **Verified**: 466/466 `FocusCore` tests pass (`ClassAutopilotPolicyTests`, `DayStoryTests`, `CoachCourseTests`).

## Focus Social Pods ("Circle"), Workflow Generalization & Multi-Mac Distribution — 12/03

- **LAN Timer Hijack Fix** (`FocusCore/LocalTimerBroadcast.swift`, `FocusCore/SyncedDefaults.swift`, `LocalTimerBroadcastAuthTests`): replaced unauthenticated Multipeer auto-accept with account-scoped 256-bit `localSyncSecret.v1` (synced via iCloud KVS) + discovery fingerprint filter + HMAC-SHA256 invite challenge + signed message envelopes. Multiple Macs on shared home/campus Wi-Fi can no longer collide.
- **General Workflows & Standalone App Shell** (`FocusCore/WorkspaceProfile.swift`, `Sources/WorkspaceProfileStore.swift`, `Sources/OnboardingView.swift`, `Sources/SettingsView.swift`, `Sources/DashboardView.swift`, `Sources/LockInApp.swift`, `Sources/ScreenWatcher.swift`, `Sources/CourseRosterStore.swift`, `Sources/GoalsStore.swift`, `Sources/StrategistStore.swift`, `Sources/RecruitingStore.swift`, `Sources/PrepStore.swift`, `Sources/RecallCoach.swift`, `deploy.sh`):
  - Added `WorkspaceProfile` (`Focus/profile.json`), 6 workflow presets, `FocusModule` sidebar/popover/poller gating, dynamic `WorkspaceTaxonomy`, and zero-LLM `Tier0ScreenClassifier` fallback for macOS 14/15 Macs.
  - Gated personal Yale/Anduril/NorthStar seeds strictly on `isLegacyPersonalInstall` (auto-detected for existing installs so Magnus's setup is unchanged; fresh Macs get a 4-step standalone onboarding wizard).
  - Made standalone launch open the main window when `openWindowOnLaunch` is on (`deploy.sh` passes `--args --quiet` so automated deploys stay invisible).
- **Social Pods ("Circle") + Cloudflare Durable Object Backend** (`FocusCore/SocialCore.swift`, `Sources/SocialStore.swift`, `Sources/CircleView.swift`, `Sources/TimerView.swift`, `Sources/QuickSwitch.swift`, `backend/social-worker/`):
  - Pure edge-projection boundary (`SocialProjector`, 4 privacy tiers + Ghost Mode), Reward Mailbox (queues cheers/overtakes while focusing, unlocks on block end), twin Focus/Deep rings, 1-click Focus Together co-op sprints with shared unbroken flame, 2-up 24h Day Ribbons, Today Ghost marker on sidebar goal bar, rotating daily crowns, Circle Boss Fight, and locked-goal 1v1 wagers.
  - Production-scalable Cloudflare Worker (`PodRoom` Durable Object with WebSocket Hibernation + DO Alarms + D1 schema in `backend/social-worker/`) ready to deploy via `wrangler deploy`.
- **Multi-Mac Developer ID Release Pipeline** (`Focus-Release.entitlements`, `scripts/release.sh`): signs with `Developer ID Application` (`Seismos Network LLC`), packages `Focus-<version>.dmg`, and supports `notarytool` notarization + stapling.
- **Pending next steps**:
  - Run `cd backend/social-worker && npx wrangler d1 create focus-social && npx wrangler deploy` to take live multi-Mac Pods online and paste the Worker URL into `Circle → Server`.
  - Store Apple notarization credentials (`xcrun notarytool store-credentials focus-notary ...`) and run `NOTARY_PROFILE=focus-notary ./scripts/release.sh` to produce a notarized `.dmg` for brother/friends.
  - Follow-on slices: Sign in with Apple native macOS auth sheet in `CircleView`, Sparkle 2 `appcast.xml` auto-updates, and `FocusPad` iOS Lock Screen Live Activity desk widget.

## Away descriptions — pending install

The Mac return-card, local note storage and Day calendar changes are in the shared checkout. Commit the three source files and their doc updates to main, deploy from a clean latest-main worktree, and verify the card and on-device classification on the installed app. This Codex session has read-only Git metadata.

## Screen-Off & Away Focus Auto-Stop — 11/26

- Diagnosed from `presence.json`, `timeline/2026-11-25.jsonl`, and `sync.log` why Focus counted 2h+ of `LeetCode` (11/25 5:33–7:02 PM, 88.4m sleep), 4h 53m + 1h 20m of `Recruiting` (11/26 locked), and 14.4h on a `PrepStore` stopwatch (`51,967s` overnight):
  1. `TimerManager` never stopped running focus blocks when the Mac display turned off, locked, or slept — it relied on a 15-min `AwayCoach` card on return that defaulted to doing nothing when ignored.
  2. `PresenceMonitor.markAway` ignored `display`/`lock`/`sleep` once an `idle` stretch had started (leaving 11/25's 5h 41m absence tagged `"idle"`), didn't observe `didWakeNotification`, and dropped `<10m` spans before notifying `AwayCoach`.
  3. `PrepStore`'s stopwatch never stopped on sleep/away.
- **Fix** (`FocusCore/AwayAutoStop.swift`, `FocusCore/LiveTimerCore.swift`, `FocusCore/OvernightSleep.swift`, `Sources/PresenceMonitor.swift`, `Sources/TimerManager.swift`, `Sources/AwayPanel.swift`, `Sources/PrepStore.swift`, `Sources/ScreenWatcher.swift`, `Sources/AutopilotToast.swift`, `Sources/TimerView.swift`, `Sources/AppSettings.swift`, `Sources/SettingsView.swift`):
  - Pure `AwayAutoStop` policy (`autoStopAwayFocus`, Settings → General → Away & gaps, default on): stops running focus blocks & active prep stopwatches backdated to `awayStart` after **5 min** screen-off/lock/sleep or **30 min** lit-screen idle, skipping life categories, blocks started remotely after leaving, and active ≥2m iPad/iPhone focus study.
  - `LiveTimerCore.stopForAway(at:now:)` stamps the idle state at `awayStart + 1s` (`sentAt = now`), beating the old running block while letting any phone switch made during sleep still win under `LiveState.precedes`.
  - Fixed `PresenceMonitor` reason upgrades (`AwayReason.merge`), wake checks, and short-span notifications; suppressed away overtime chimes in `TimerManager.tick()`; bypassed `ScreenCoach.afterStopQuiet` on `lastStopWasAutoAway`; surfaced Undo in both 90s return cards (defaulting to untracked) and `AutopilotToast`.
- **Verified**: 427/427 `FocusCore` tests pass (10 new `AwayAutoStopTests`), clean macOS release build with zero warnings in touched files.

## Countdown-Aware Final Mode, 12-Problem Anduril Core & Today Activity Visibility — 11/25–11/26

- **Tightened 12-Problem Anduril Core & Non-Destructive V2 Seed** (`FocusCore/PrepTargets.swift`, `Sources/PrepStore.swift`, `Sources/RecruitingStore.swift`):
  - Anchored Anduril (Lattice) Final to **Tue Dec 1, 2026** (earliest Tue/Wed slot) across Targets, Recruiting (`seed-anduril-lattice-2026`), and `PrepConfig.upcomingInterview`, with bidirectional date sync + inline `DatePicker` on `PrepTargetsTabView`.
  - Promoted `Pacific Atlantic Water Flow` and `Design Circular Queue` (2026 Anduril reports) to Tier 1; demoted `Course Schedule`, `Group Anagrams`, `Brace Expansion`, `Number of Distinct Islands`, and `Shortest Word Distance I` to Tier 2 (`seedVersion = 2`, non-destructive `PrepTargetSeeds.mergeSeedV2` preserving coded/custom follow-ups).
- **Countdown-Aware Ranking & Strategist Fix** (`FocusCore/PrepTargets.swift`, `FocusCore/Strategist.swift`, `Sources/StrategistStore.swift`, `Sources/PrepStore.swift`):
  - Replaced hyperbolic `1 + 1.8/rank` monopoly with bounded `1 + 0.45/sqrt(rank)`, separated near-pace (`<= 1.15×` target) from `Shaky`, added 1-day recency cooldown, and introduced 3 countdown phases (`First cold pass` 4+d → `Follow-ups & 2nd-day checks` 2–3d → `Final polish & mock` 0–1d) with 3-bar burn-down (`PrepTargetProgress`: bases cold · 2nd-day verified · follow-ups coded · daily pace).
  - Fixed `PrepStore.rankedTargets(for:respectTodayState:)` so `StrategistStore` respects `todayDoneIDs` + `skippedToday` and sends the top 4 ranked targets + countdown burn-down + today's logged reps to Grok 4.7 instead of pinning `#1`.
- **"Worked on Today" Visibility & Faster Sync** (`FocusCore/PrepCore.swift`, `Sources/PrepStore.swift`, `Sources/PrepView.swift`, `Sources/PrepTargetsView.swift`):
  - Added pure `PrepScreenActivity.detectUnlogged` matching today's Chrome/NeetCode titles, `focus-prep` VS Code files, and URL slugs (≥60s active) to catalog items.
  - Added a prominent **"Worked on today"** card on `Interview Prep → Today` uniting (1) **Logged today** (with inline `Edit` / `Delete`), (2) **Accepted on LeetCode today · rate to count**, and (3) **Seen on screen today · not logged yet** (with 1-click `Log rep` pre-filling observed screen minutes + `✕` dismiss), plus header `Sync LeetCode` button and 10m active-work auto-sync.
  - Added `Logged today`, `On screen today (unlogged)`, and `Last logged …` indicators on every row in the `Targets` tab.
- **MCP Target Sync** (`FocusCore/AgentHarness.swift`, `Sources/AgentHarnessBridge.swift`, `scripts/focus-mcp.py`):
  - Added `todayLoggedReps` / `todayDetectedUnlogged` to `snapshot.json` + `focus_prep_queue`, and added `update_target_list` inbox command + `focus_update_target_list` MCP tool.
- **Multi-Phase Follow-Up Flow & Popover Clock Wrap Fix — 11/26** (`FocusCore/PrepCore.swift`, `Sources/PrepStore.swift`, `Sources/PrepView.swift`, `Sources/PrepTargetsView.swift`):
  - Added backward-compatible `followUpID` / `followUpPrompt` on `RunningPrepAttempt` & `CompletedStopwatch` and `PrepStore.startFollowUp(item:followUp:targetMinutes:)` so Round 1 base solves and Round 2 20m follow-ups are timed separately without blowing the 25m base target.
  - Surfaced active/next follow-up banners + **`Base done →`** / **`Base done → Follow-up`** actions on both `PrepPopoverCard` and `activeStopwatchCard`, **`Save & 20m follow-up`** on `PrepDebriefSheet`, automatic follow-up status selector (`Coded ✓` / `Can explain` / `Unreviewed`) when debriefing a follow-up round, and **`▶ 20m`** launch buttons on uncoded follow-up rows in `PrepTargetsTabView`.
  - Fixed `PrepPopoverCard` stopwatch clock wrapping onto two lines (`22:5\n4`) via `.lineLimit(1)` + `.fixedSize(horizontal: true, vertical: false)`.
- **Prep Data Audit, 12-Problem Sprint Board & Company Final Mode Hygiene — 11/26** (`FocusCore/PrepCore.swift`, `FocusCore/PrepTargets.swift`, `FocusCore/Strategist.swift`, `Sources/PrepStore.swift`, `Sources/StrategistStore.swift`, `Sources/AgentHarnessBridge.swift`, `Sources/PrepTargetsView.swift`, `Sources/PrepView.swift`, `Sources/DashboardView.swift`, `Sources/DayCalendarView.swift`, `Sources/WeekPageView.swift`, `Sources/LockInApp.swift`):
  - **Honest base vs follow-up & habit accounting**: added `followUpID`/`followUpPrompt` to `PrepRep`/`PrepRepMeta` so shaky follow-up rounds don't regress clean base solves while real base regressions DO register; fixed `PrepAnalytics.habits` so `zeroHintRate` penalizes `usedHelp` and `isAIAssisted` even when `hintLevel == 0`; skipped blank-title ghost `ProblemEntry` rows during `recomputeReps`; introduced unified `PrepTargetItemStatus` (`Untouched` / `LC unrated` / `Shaky` / `AI help` / `Deep dive` / `Over pace` / `Seed done` / `Base cold` / `2nd-day ✓` / `Ready`) so unrated LC accepts never say `"No logged reps in Focus yet"` and shaky reps never show blue `"Learning"`.
  - **12-Problem Sprint Board & 1-Tap Habits**: embedded a 3-column interactive 12-problem Tier-1 sprint grid inside `CompanyFinalBanner` on `Today` (showing per-problem status, follow-up progress, and click menu for Start / 20m FU / VS Code / LeetCode / Log); hoisted active stopwatch/mock above the hero; added inline `Follow-up 20m` on `workedOnTodayCard` and `20m FU` on `planSlotRow`; promoted `Asserts first` & `Complexity O(__)` out of collapsed `Details` to an always-visible 1-tap strip on `PrepDebriefSheet`; collapsed Tier 2 by default on `Targets` with a Tier-1 filter bar (`All / Needs base / Follow-ups / Base cold`); added a `Company final readiness` card at the top of `Readiness` and paused orange Quant/ML warnings during SWE Final Mode.
  - **Company Final Mode hygiene & Strategist freshness**: added `PrepStore.focusedDueQueue` / `offTargetDueQueue` so legacy non-target redos (`Add Binary`, `Two Sum`) stop polluting sidebar badges (`5d · 2/12`), popover (`Anduril 2/12 cold`), Dashboard Day/Week cards, Today (`off-target redos paused` disclosure), `agentContextSummary()`, and Strategist inputs; updated `Strategist.deterministicPlan` to schedule top-2 target problems instead of Quant Flash during Company Final Mode; added `StrategistStore.notifyPrepProgressChanged` (plus launch-time staleness check) so logging a rep or changing target dates immediately refreshes stale AI plans. Added `prep-targets` gallery route.
- **Zero-Spoiler Interviewer-Style Follow-Ups & VS Code Starter Files — 11/26** (`FocusCore/PrepCore.swift`, `FocusCore/PrepTargets.swift`, `Sources/PrepStore.swift`, `Sources/PrepTargetsView.swift`, `Sources/PrepView.swift`):
  - Stripped `topic` tags, personal `targetNotes`, and future follow-up dumps out of `PrepStarterGenerator.pythonStarter`: base VS Code files now contain only title, target minutes, and LeetCode link; follow-up launches inject ONLY that single active follow-up's word-wrapped plain-English prompt (replacing untouched boilerplate or appending `# --- Follow-up (Target: 20m) ---` cleanly below Round 1 code without clobbering user edits).
  - Rewrote all seeded Anduril follow-up prompts (`seedVersion = 3`, non-destructive `mergeSeedV2` preserving custom dates & progress) into realistic interviewer-spoken English with algorithm/data-structure hints moved into `fu.notes`, and hid `target.notes` / `fu.notes` behind a `Show notes` toggle (OFF by default) on `Targets`.

## Reliability, Classifier Accuracy, Prep/Recruiting Tightening & Anti-Slop Pass — 11/24

- **Pillar 1 — Screen Classifier Blind Spots & 1-Click Feedback Loop** (`ScreenClassificationPolicy.swift`, `LocalScreenClassifier.swift`, `AutopilotToast.swift`, `ScreenWatcher.swift`):
  - Added `"gemini"` / `"antigravity"` to `isAssistantApp` / `isEmptyAssistantScreen`, expanded `isFocusProjectWork` with unambiguous Focus-repo compound tokens so empty-title `Gemini` windows working on Focus resolve to `Admin` (46/150 recent cloud disagreements) while stripping `code/focus-prep`.
  - Added `model-interview-mail` (`showsInterviewInvite` + Chrome-truncated Yale University Mail matching) so Gmail interview invites (e.g. Anduril Zoom invite with `"Summarize this email"`) resolve to `Recruiting` instead of `Admin`, and `leetcode-browser-evidence` so Chrome `xapi key` / `Developer Console` tabs aren't hallucinated as `LeetCode`.
  - Added teacher–student distillation (`LocalScreenClassifier.distilledExamples`, consensus `>= 2`, weight `0.65` vs `2.2–2.8` user) from `screen-cloud-disagreements.jsonl`, invalidated immediately on corrections.
  - Added a 1-click **`Wrong?`** category menu right beside **`Undo`** on `AutopilotToast` (with hover pause), relabeling, learning, and logging to `screen-corrections.jsonl` in one click.
- **Pillar 2 — Main-Thread `slowAction` Elimination, Backup Rotation & CloudKit Hardening** (`TimerStateSync.swift`, `SessionStore.swift`, `TimerManager.swift`, `CloudSyncMonitor.swift`, `StoreBackup.swift`, `deploy.sh`):
  - Eliminated synchronous main-thread SQLite stalls during `TimerManager.perform`: `TimerStateSync` caches `allStates()` in memory and commits `publishAsync` on a serial utility queue; `LiveCheckpoint.saveAsync` writes off-main (sync flush on quit); `SessionStore.addSession` updates in-memory `sessions` optimistically (`<1 ms`) with coalesced write-behind persistence + `flushPendingWrites` before range/destructive edits and quit.
  - Added rolling 5-snapshot retention for `Focus.store.pre-deploy-*` in `deploy.sh`, stale `.partial`/sidecar cleanup in `StoreBackup.prune()`, and cleaned 3.98 GB of obsolete pre-deploy & pre-11/11 `default.store` backups (986/986 sessions intact; `App Support/Focus` 5.68 GB → 1.70 GB).
  - Hardened `CloudSyncMonitor`: unpacks `NSUnderlyingErrorKey` / `CKPartialErrors` in `describe(_:)` and classifies `NSCocoaErrorDomain 134419` (superseded/cancelled mirror requests) and transient `CKError` network/rate-limit codes (`3, 4, 6, 7, 23`) as transient warnings unless 3+ consecutive failures occur.
- **Pillar 3 — Interview Prep & Recruiting Tightening** (`PrepCore.swift`, `PrepStore.swift`, `PrepView.swift`, `RecruitingEvidence.swift`, `RecruitingStore.swift`, `RecruitingView.swift`):
  - Added retroactive rep editing (`PrepStore.updateRep` + `PrepDebriefSheet(editingRep:)` + `Edit` buttons in Bank history and Readiness log) so any past rep (e.g. Heaters / Course Schedule) can be flipped `Timed` ↔ `Deep dive` and enriched.
  - Added calm non-stealing `AutopilotToast` action pill (`Solved <Title> · Log`) when a brand-new today LeetCode submission syncs, opening directly into `PrepDebriefSheet` on click.
  - Added `PrepAgentPrompt` + 1-click **`Grill`** buttons on Today plan slots & Bank detail panes mapping Quant/ML/Systems/SWE items to `jane-street-quant`, `quant-research-math`, `frontier-ml-loop`, and `cs-systems-grill` with auto-logging via `focus_log_prep_rep`.
  - Added passive Gmail / scheduling OCR interview invite detection (`RecruitingEvidence.interviewInvite`) into `RecruitingStore.pendingInvites` (`Focus/recruiting/pending-invites.json`) with a 1-click **"Detected interview invites"** banner in `RecruitingView`.
- **Pillar 4 — Anti-Slop Pass & Auto-Compiled YouTube Filter** (`YouTubeFilterCompiler.swift`, `DashboardView.swift`, `LockInApp.swift`, `QuickSwitch.swift`, `SettingsView.swift`, `FocusStreakStore.swift`, `TimerView.swift`):
  - Deleted 10 unused Mac UI/store files (~6.1k lines removed; net `-5,199` lines across repo): `PracticeView`, `PracticeStore`, `PracticeQuotes`, `Stat110PickerOverlay`, `AnswerOverridesStore`, `MasteryStore`, `RecallView`, `RecallPanel`, `CommsGateManager`, `CoachChatView` (all SwiftData models in `FocusCore` preserved intact for CloudKit & `FocusPad`).
  - Routed all `openAsk` prompts across Prep, Courses, Recruiting, Reader, and Day into clipboard copy + `AutopilotToast` notice for Antigravity/Claude (`focus-coach` MCP).
  - Added `YouTubeFilterCompiler.autoCompileIfNeeded()` (runs quietly 15s after launch + daily, rate-limited 24h, auto-applies only when holdout backtest passes `FP <= 10%` and `caughtHides > 0`).
- **Verified**: 403/403 `FocusCore` tests pass, clean signed macOS release build with zero warnings in touched files, deployed via `./deploy.sh`.

## Auto-switch responsiveness fixes — 11/24

- Diagnosed from `sync.log`, `insights/nudges.jsonl`, `prompt-log.jsonl`, and `screen.json` why Magnus had to manually click the popover `"Switch"` button after leaving `LeetCode` for Gemini (`Admin`):
  1. Passive `"Back to X?"` `distractionNudge` cards held `ScreenCoach.panel.isBusy == true`, freezing `ScreenCoach.consider()` from auto-switching until `"Not now"` was clicked (`20:49:36`–`20:51:40`). Fixed so `consider()` proceeds when only `distractionCardShowing` is active, and autonomous switches dismiss the stale nudge cleanly.
  2. `followsYourRule` gated `allProjectAdmin` with `!(leavesFocus && FocusCategories.isLife(c))` — always false for `Admin` when leaving focus, forcing the Focus-project → Admin rule to wait 8 minutes instead of 45s; also broadened `isFocusProjectWork` markers (`focus tracker`, `focus coach`, `focus-harness`, `focuspad`) and tagged deterministic hard rules (`LeetCode practice site`, `coding practice site`, `journal app`, `visible ML study rule`) as `source = "hard-rule"` (45s / trusted).
  3. Lowered `autoLeaveFocusSeconds` from `8 * 60` → `3 * 60` (matching real switches out of focus instead of making the popover's 60s `"Screen shows X [Switch]"` button sit unswitched for 6–10 min) and widened `trailingRun` gap tolerance from `60s` → `90s` so OCR reuse and brief Private/Messages glances don't reset active runs.
- Verified: 399/399 `FocusCore` tests pass, full macOS build clean, signed deploy via `./deploy.sh`.

## Flexible AI-Parsed Prep Logging & Deep-Dive Mode — 11/24

- **Deep-Dive Exploration Mode & Approach Tracking** (`FocusCore/PrepCore.swift`, `Sources/PrepStore.swift`, `FocusCore/AgentHarness.swift`):
  - Added `PrepRepMode` (`.timed` vs `.explore` "Deep dive"), `approaches: [String]`, and `takeaway: String?` on `PrepRepMeta` / `PrepRep` (backward-compatible JSON, zero SwiftData migration) and exposed `mode`/`approaches` in `AgentHarness` `RecentRep` snapshots.
  - Deep-dive reps log full minutes toward daily/weekly prep totals and schedule a 3-day cold timed check-in (without demoting an already-mastered interval), while `onPace` returns `nil` and `PrepAnalytics` excludes `.explore` from `medianSWEMediumSeconds` and `onPaceShare` so exploration sessions don't corrupt interview-pace metrics.
- **Hybrid Freeform Reflection Parser** (`FocusCore/PrepNoteParser.swift`, `FocusCore/Tests/FocusCoreTests/PrepNoteParserTests.swift`):
  - Two-stage candidate shortlisting over the 3,600+ catalog + strict JSON schema Grok 4.3 fast extraction (`Coach.client`/`Coach.budget`, purposes `prep-log` & `prep-journal`) → macOS 26 `FoundationModels` fallback → deterministic local rules (splitting shared multi-problem durations cleanly, detecting exploration cues, approaches like 3-state DFS / Kahn's / visual diagramming, and leaving unmentioned habits `nil`).
- **Journal-First Debrief & Multi-Problem Session Logger** (`Sources/PrepView.swift`, `Sources/PrepJournalLogSheet.swift`):
  - Redesigned `PrepDebriefSheet`: easy top buttons (`Got it / Shaky / Struggled`, `Timed / Deep dive`, time pill popover, `Cold / Nudge / Approach / Solution`, `AI`), centerpiece freeform reflection box with `Parse with AI (⌘⇧P)` + `Undo` (never overwrites manually tapped buttons), dynamic removable chips for extracted approaches/takeaway/slowdown/habits, and collapsed `Details` drawer; unmentioned habits stay `nil` instead of silently saving fake `false`/`0`.
  - Added `PrepJournalLogSheet` ("Log thoughts" in header + inline quick-capture bar on Today) to dump multi-problem sessions in one box and save confirmed catalog-matched cards in one click; added `"Notes…"` button on synced LeetCode inbox rows; rendered `Deep dive` badges, approach pills, and takeaways in Bank history and Readiness log.
- **Verified**: 399/399 `FocusCore` tests pass (including 5 new `PrepNoteParserTests`), full macOS build clean with zero warnings in edited files, signed deploy via `./deploy.sh`.

## Executive Strategist, Cold-Unassisted & Superintelligence MCP Harness — 11/24

- **Cold-Unassisted Enforcement** (`PrepCore.swift`, `PrepStore.swift`, `PrepView.swift`, `PrepTargetsView.swift`): 1 Hz AI-window detection during active Prep stopwatches/mocks fires a single calm `AutopilotToast` notice when an AI chat opens, records `aiAssisted` / `aiWindowSeconds` on `PrepRepMeta`, blocks AI-assisted reps from earning `isClean` or `.mastered`, and surfaces **Cold unassisted %** on `PrepHabitsCard` and `PrepDebriefSheet`.
- **CS / Math / Quant Fundamentals + Course Promotion + Calibration** (`PrepCatalog.swift`, `CoursesView.swift`, `QuantDrills.swift`, `ZetamacView.swift`): added 32 curated fundamentals (12 CS Fundamentals, 12 Math Derivations, 8 Quant Modeling/Stats) under new `PrepFormat` cases; 1-click `"Add to Prep"` on every `CoursesView` shaky item; upgraded Math Sprint to 3 modes (`Arithmetic` · `Quant Flash` · `90% CI` logging to `Focus/coach/quant-calibration.jsonl`).
- **Life-Aware Strategist & Calm Wake-Up Card** (`Strategist.swift`, `StrategistStore.swift`, `WakeUpCardPanel.swift`, `ClassCalendar.swift`, `LiveBriefingStore.swift`): full-calendar busy-window detection (`nextBusyWindow`), 2-year \$800k `NorthStar`, editable 1-line `LifeContext`, precomputed 5-bucket Contingency Ladder (`30m / 60m / 90m / 120m / 240m` via xAI Grok 4.7 with Claude Opus failover, plus Neon publish support), calm non-stealing Wake-Up Card on return after ≥25m away (`focus://wakeup`, `⌃⌥⌘J` → `Wake-up plan`), and unified Today Strategist card.
- **Superintelligence MCP Harness & Global Plugin (`focus-coach`)** (`AgentHarness.swift`, `AgentHarnessBridge.swift`, `scripts/focus-mcp.py`, `agent-skills/`, `scripts/sync-agent-skills.sh`): Focus exports `Focus/agent/snapshot.json` every 60s and ingests idempotent write-backs from `Focus/agent/inbox.jsonl`; zero-dependency Python stdio MCP server exposes 8 `focus_*` tools; installed into `~/.gemini/config/plugins/focus-coach/` (and mirrored for Claude/Codex via `--all`) with 5 skills (`focus-briefing`, `jane-street-quant`, `quant-research-math`, `cs-systems-grill`, `frontier-ml-loop`).
- **Verified**: 394/394 `FocusCore` tests pass, full macOS build clean, MCP stdio test suite passes across all 8 tools.

## Next-Wave Roadmap & "Shoulder Observer" Autonomous Tracking — 11/23

- **Autonomous Tracking ("Shoulder Observer")**:
  - Declarative priority-staged `ScreenClassificationPolicy` (`evaluateWithTrace`) + weighted TF-IDF cosine kNN `LocalScreenClassifier` trained from `screenMemory`, `screen-corrections.jsonl`, and verified block checks, with hard-invariant veto and `ScreenClassificationReplay` offline benchmark.
  - `SessionContinuity` (15m Active Work Thread inheriting category/course for helper tools like Terminal/Preview/docs/search without breaking hard invariants) + rate-limited fast `grok-4.3` visual tie-breaker (`live-vision` in `Coach.budget`) for uncertain active windows.
  - First-class in-app telemetry (`FocusActivityTracker`: Prep, Reader, Courses emit `source == "in-app"`, counted as trusted evidence and active focus streak).
  - Calm 6.5s Liquid-Glass `AutopilotToast` pill replacing 45s auto-switch cards, with Undo journal in Settings & popover; late-night auto-day-start; autopilot Calendar Class entry & exit when `screenAutoAlways` is on; natural "Still X (paper / iPad)" away-return label.
  - Continuous `LiveBriefingStore` + `LiveBriefingCard` on Today (deterministic goal pulses + automatic 2 PM / 8 PM & on-demand AI check-in with 1-click next-block launch).
- **Courses & Finals Command Center + Dynamic Multi-Semester Roster**:
  - `CourseRosterStore` (`courses.v1` in `SyncedDefaults`), `CourseRosterSheet`, calendar auto-discovery, dynamic `CoachCourse`/`ClassCalendar` prefixes.
  - `CoursesView` (`⌘3`, `focus://courses`): per-course semester pages, persistent Shaky Notebook (`Focus/courses/progress.json`), pull-based `CourseDrillSheet` (KaTeX + confidence calibration + missed-question promotion to `RecallStore`), clickable course/exam links from Week.
- **Recruiting Command Center**:
  - Event-sourced `RecruitingPipeline` (`Focus/recruiting/pipeline.json` with tombstones) + `RecruitingView` (`⌘5`, `focus://recruiting`): reconciles passive application confirmations, calendar OA/interviews, and manual targets; "Apply Next" queue; auto-syncs nearest upcoming interview into `PrepStore`.
- **Interview Prep Depth & Company Final Mode**:
  - Data-driven **Company Target Lists** (`FocusCore/PrepTargets.swift`, `Sources/PrepTargetsView.swift`, persisted in `Focus/prep/targets.json`, zero hardcoded `LCList` bits) seeded with the user's Nov 23 Anduril Software Platform (Lattice) SWE Intern Final tracker (31 Tier 1 & Tier 2 problems, corrected statuses, Heaters marked `alreadyAsked`, all per-problem follow-ups + generic follow-ups + recurring weaknesses pre-flight checklist), plus Google Sheets CSV importer (`PrepTargetImporter`).
  - When a target list is active (or within 21d of interview), `PrepPlanner` enters **Company Final Mode** (ranks strictly by frequency × need, honors premium problems explicitly on the list, bypasses broad-coverage balancing).
  - **First-class Follow-ups** (`Unreviewed → Can explain → Coded`) surfaced on the new **Targets** tab, inside active mocks, and right on `PrepDebriefSheet` after logging a rep.
  - **Interview Habits telemetry** on `PrepDebriefSheet` (Asserts first, Hint level 0–3, Self-caught vs External bugs, Clean O(__) complexity) + 28-day & weekly `PrepHabitsCard` on **Readiness** + different-day clean redo verification (`hasDistinctDayCleanRedo`) for `.mastered`.
  - **VS Code + LeetCode / NeetCode launch bar** (`PrepLaunchButtons` across Today, Targets, Bank, Active Stopwatch, Active Mock, Popover): prioritizes `/Applications/Visual Studio Code.app` (using bundled `code` CLI with cursor positioned on the blank coding line), generates minimal from-blank assert-first Python files (`~/Code/focus-prep/<slug>.py`, `⌥`-click or right-click for fresh dated redo, embedding active target notes & uncoded follow-ups), opens exact NeetCode URLs via `PrepURL.neetCodeURL`, and classifies `— focus-prep` VS Code windows deterministically as `LeetCode`.
  - **Timed Mock Interviews** (`PrepMockView.swift`: `SWE 60m Final` with 5m/20m/45m pacing checkpoints in both the UI ribbon, calm toast, and live `MenuBarTitle`, plus Quant 45m, SWE 45m, ML 45m, Mixed 60m); AI follow-up interrogation button; HackerRank/CodeSignal URL detection; +26 unique canonical-topic Quant/ML/SWE problems (Quant 30, ML Coding 20, ML Theory 20, Practical SWE 14); mobile summary sync (`prep.mobileSummary.v1`).
- **Surgical Comms Gate & YouTube Filter Compiler**:
  - `CommsGate` / `CommsGateManager`: non-stealing corner card when alt-tabbing to Messages (or configured comms apps) mid-focus — bounce back, bounded 1/2/5m quick check, 20m snooze, optional scheduled comms window, 7-day deflection metrics in Settings → Tracking.
  - `YouTubeFilterTrainer` / `YouTubeFilterCompiler`: compiles `feed-log.jsonl` hides/opens into a held-out-backtested `YouTubeTasteProfile` (`Focus/youtube/profile.json`) with opened-channel safety guard in Settings → Tools.
- **Ask Focus Agentic Workspace & Reading List v2**:
  - Multi-thread persisted Ask Focus (`Focus/coach/chats/threads.json`) with 3-round ReAct local tool calling across all Focus stores, inline preview-gated Apply/Undo log-fix cards, KaTeX + Markdown rendering, and deep-links from Prep/Courses/Reader.
  - Reader v2: arXiv (`ar5iv` HTML → PDF fallback), local PDF import + native `PDFKit` reader, private-zone CloudKit sync (`FocusReadingList` + `CKAsset`), and "Quiz / Ask Focus" toolbar action.
- **FocusPad (iOS / iPadOS)**:
  - Preserved `AdderallScreen` and `DoseWidget`; added `Study` tab (`PadPrepScreen` with synced summary + Quant/ML/SWE flash drills + 2-min Math Sprint, and `PadReaderScreen` backed by `ReadingListCloud`), plus `ScreenTimeShieldManager` (`FamilyControls`/`ManagedSettings` scaffold in iOS Settings).
- **Pending device verification**:
  - `./install_ios.sh` when iPhone/iPad are unlocked to install the new `FocusPad` build (`Study` tab + `ReadingListCloud` sync + Screen Time Shield toggle).
  - Run `Compile from hides` in Settings → Tools once enough YouTube hides/opens are logged.

## Standalone Dock app, Mac Health/Adderall removal & Popover/Dashboard UI redo — 11/20

- **Cut Adderall & Fap from Mac app**:
  - Deleted `Sources/HealthStore.swift`, `Sources/HealthView.swift`, `Sources/AdderallCheckInStore.swift`, `Sources/AdderallCheckInView.swift`, `Sources/AdderallDayView.swift`; removed `Health` popover tab, `doseLine`, and Adderall reminder scheduling.
  - Preserved `StoredHealthEvent`, `HealthKind`, and `AdderallCheckIn` in `FocusCore` so CloudKit schema and `FocusPad` (iOS/iPadOS) remain unaffected; `FocusAppDelegate` clears any lingering `adderall-checkin-*` notifications on launch.
- **Standalone macOS Dock app**:
  - Removed `LSUIElement` from `build.sh`, `Sources/Info.plist`, and `project.yml`.
  - `FocusAppDelegate` sets `.regular` activation policy, reopens/deminiaturizes the main Focus window on Dock icon click (`applicationShouldHandleReopen`), and installs native macOS menus (`Open Focus ⌘0`, `Settings… ⌘,`, `Navigate` `⌘1`–`⌘7`, `Window`).
  - Launches quietly without popping a window over the user's work; clicking the Dock icon or Spotlight immediately opens the unified Focus app.
- **Redesigned Popover (`TimerView.swift`, `LockInApp.swift`)**:
  - Clean 4-tab menu-bar remote (`Now · Prep · Stats · Notes` + compact `More` menu).
  - Clean `topHeader` (`CategoryMenu` + `Open` capsule button replacing the overlapping `.overlay` button), spacious 76pt ring + 46pt timer hero + compact flame streak pill, dedicated full-width `liveReadingBar` well below the hero, and `"Today's timeline & log"` disclosure.
  - Non-Now popover tabs carry a matching `"Open"` pill that jumps straight to that section in the main app.
- **Unified Standalone App Window (`DashboardView.swift`, `DayCalendarView.swift`, `ReaderView.swift`)**:
  - Rebuilt `DashboardView` into a native macOS `NavigationSplitView` (`1240×820`, autosaved `"FocusMainWindow"`) with pinned `SidebarTimerCard` at top, **Focus** (`Today`, `Week`, `Interview Prep`, `Insights`), **Workspace** (`Ask Focus`, `Reading List` via 2-pane `ReaderView(embedded: true)`, `Notes`), and footer (`Settings`, `More tools`).
  - Replaced bare Day header metrics + strip with unified `overviewBand` card on `DayCalendarView`.
  - Deleted ~750 lines of obsolete legacy Week charts in `DashboardView.swift`.
  - Routed `⌃⌥⌘J` switcher, `⌃⌥⌘G` Insights hotkey, `focus://` URLs, Chrome reader open, and DayReview/Settings shortcuts into the single main window (`DashboardNavigation`).
- **Verified**: 370/370 `FocusCore` tests pass, full macOS build clean with zero errors/warnings in edited files, signed deploy via `./deploy.sh`.

## App-wide performance, architecture & UX overhaul — 11/20

- **Re-render & main-thread stall elimination**:
  - `FocusStreakStore`: added equality guard on `focusing = kind != nil` (was firing `objectWillChange` at 1 Hz unconditionally).
  - `AIChatStore`: added equality guard on `trusted = AXIsProcessTrusted()` (was firing every 4s).
  - `TimerManager`: guarded `mirror()` `@Published` mutations and deduplicated `clock.objectWillChange` ticks to 1 Hz on whole-second changes (was 2 Hz).
  - `MenuBarTitle` (`LockInApp.swift`): memoized rendered `NSImage` + SF Symbol template keyed by `(title, symbol, text, pointSize)`.
  - `ScreenWatcher` + `ScreenActivityView`: split high-churn diagnostics (`stage`, `lastSnapshot`, `coachStatus`) into `ScreenInspector`, guarded `status` mutations, moved `save()` / `pollDevices()` JSON encoding + disk writes onto serial `ioQueue` (sync flush only on quit), and added pure `ScreenWatcher.macScreen(...)` for off-main-thread slicing.
  - `WindowTimelineRecorder`: moved 1 Hz `CGWindowListCopyWindowInfo` off `@MainActor` onto serial `windowQueue` and shared `latestRawTitle` with `ScreenWatcher.titleWatch` (eliminating duplicate WindowServer IPC).
  - `TimerView`: removed `@ObservedObject ScreenWatcher.shared`, cached screen attention + yesterday's untracked holes out of `body`, gated the 60s `refreshDrift`/`refreshStory` loop on `isVisible && detent == .large`, ranked `todayFix` by impact (ignoring `<5m` calendar overlaps), wrapped `goalRing` in `TimelineView(.everyMinute)`, and fixed idle Start button tint.
  - `DayStoryModel` + `WeekStoryModel` + `ClassCalendar` + `CoachDayWorker`: batched 28-day EventKit queries into one predicate (`ClassCalendar.classes(from:to:)`), cached missing `CoachDayWorker` files, and moved all 1-day/28-day span slicing, disk reads, and `DayStory.build` off `@MainActor`. Also offloaded `DashboardView.refreshWhy()` off `@MainActor`.
  - `SessionStore`: moved disk-space check off `@MainActor` and guarded `overlaps`/`lowDiskGB` publishing.
  - Window lifecycle leaks fixed: `DashboardWindowController` (`DashboardVisibility`) and `InsightsWindowController` (`windowWillClose`) now pause periodic timers & live subscriptions when their `isReleasedWhenClosed = false` windows close.
  - View caches: cached computed state in `StatsView`, `HealthView` (`weeks` was scanning 12 weeks × all sessions 5× per render), and `WhereTimeWentSection` (`WeekLedger`s).
- **Product & UX cohesion**:
  - **Settings** (`SettingsView.swift`): redesigned 20-card scroll wall into 4 segmented tabs (`General`, `Tracking`, `Tools`, `Sync`), removed dead legacy cards (`Problem goals`, `Problem sources`, duplicate `Interview` date), tucked dormant modules (`Commitment`, `Recall`, `Stat 110`) and screen diagnostics into collapsible disclosures.
  - **Dashboard** (`DashboardView.swift`, `DayCalendarView.swift`, `WeekPageView.swift`): deleted dead `DayRingSection`, `DashboardDeferredSection`, `DashboardFocusSummary`, and per-call `DateFormatter`s; removed temporary `Calendar | Classic` toggle from toolbar and added a 1-click `Today` jump button; added **Interview Prep** cards to Day side column and Week page (with SWE/Quant/ML breakdown + due redos + Open Prep Hub).
  - **Ask Focus** (`CoachChatView.swift`): injected live Interview Prep Hub summary (today/7d minutes by track, readiness, due redos, failure modes, upcoming interview), added prep suggestion chip & New chat reset button.
  - **Navigation** (`LockInApp.swift`, `QuickSwitch.swift`): grouped `More` menu cleanly (Core · Tools · System), added `Interview Prep`, `Insights`, `Reading list`, and `Math Sprint` to `⌃⌥⌘J` switcher, and fed PrepStore SWE reps into `InsightsStore.leetCodeProvider`.
  - Silenced remaining Swift compiler warnings (`LogCorrection`, `StatsView`, `ScreenActivityView`, `InsightsStore`, `WindowTimelineRecorder`, `ScreenWatcher`) and fixed fractional weekly goal hours formatting in `PrepView.swift`.
- Still open: declarative cleanup of `FocusCore/ScreenClassificationPolicy.swift`.

## Interview Prep Hub — 11/20

- Reworked LeetCode tracking into a unified **Interview Prep Hub** (`FocusCore/PrepCore.swift`, `FocusCore/PrepCatalog.swift`, `Sources/PrepStore.swift`, `Sources/PrepView.swift`) for 1–2h/day across **SWE, Quant, and ML**.
- Removed expired hardcoded `PrepSprint.anduril`, passive `LeetCodePracticeState`, duplicate `LeetCodeAttemptStore`, OCR `LeetCodeSolveDraftStore`, and legacy `ProblemsView`/`ProblemDetailView` (net -5,400+ lines of duplicate code).
- Fixed stale `ReadingPolicyTests` HackerRank assertion (`LeetCode` per 11/19 policy).
- Verified: 370 FocusCore tests pass, signed Mac deploy via `./deploy.sh`.

## Wrong? and reading accuracy — 11/14 (Claude)

- Built and installed (`fe8d7f3`, 842 sessions before/after): course on every screen reading, "Wrong?" in the popover + ⌃⌥⌘', `Focus/screen-corrections.jsonl`, Insights → How well Focus reads your screen. Details in CLAUDE.md (ScreenCourse row) and CATEGORIES.md steps 1–2.
- Not exercised by Claude: opening the Wrong? menu and picking (gallery windows ignore clicks; a menu would open over the user's screen), the ⌃⌥⌘' switcher in correction mode, and a cloud reading's course reaching a live sample. Check `screen-corrections.jsonl` and sync.log `readingCorrected` after the user's first corrections.
- First numbers (11/8–11/14): read right 79% (bar 90%), no label 10% (bar 5%), 5 of 29 switches undone (bar 1 in 10). Watch these before dropping more of the picker (CATEGORIES.md step 6).
- Decisions still the user's: HW becomes School + problem set; off-Mac life only from phone/calendar/Health; Recruiting target (10 a week, or 3 from a company list).
- iPad and iPhone installed from `fe8d7f3` on 11/14 (the iPad had been on a pre-10/30 timer build).

## Insights, goals, second-by-second capture — 11/10 (Claude)

- Check after a day of use: `Focus/timeline/` rows (window/input/alive/away), `Focus/ai-chats/` (window, transcript rows), `Focus/screen-cloud-disagreements.jsonl` (Grok vs on-device), `Focus/insights/nudges.jsonl`, and the Insights window's distraction numbers against the day.
- Claude desktop's message class is assumed to contain "user-message" (ChatGPT's does: `bg-user-message`); verify with the app open.
- The analysis has no model until the user adds an Anthropic key (Settings → Recall) or turns Cloud AI on; Claude Code can write one from `focus://insights?bundle=1` → `Focus/insights/bundle.json` into `Focus/insights/reports/`.
- Insights is the Dashboard's third page since 11/10 (checked in light/dark shots, `.shots/insights-2`); no separate design-review round yet. ChatGPT/Claude window capture waits on the user granting Accessibility to Focus (signed with team MUR9TJXP6S, so the grant survives deploys).


## Cross-device timer rewrite — 10/30 (Claude)

- Installed on the Mac, iPhone and (since 11/14) the iPad.
- Not yet verified on real devices: read the iPhone's and Mac's sync.log (`statePublish`, `liveAdopt`, `liveAdoptMp`, `liveSave`) after a day of normal use.
- Repaired 10/30 at the user's word through `focus://log`: Class 10/28 now 9:25–11:30 AM then Leisure to the existing Sleep; LeetCode 10/24 now 4:25–6:25 PM, then Leisure, Sleep 8:38 AM–2:36 PM (Mac asleep per presence.json), Leisure; today Chores 10:50–12:28 (the stop at 12:28 had been dropped as a "copy" of a zero-length row; fixed in TimeIntegrity.sameBlock).

## Deep-learning course labels — 10/21 (Codex)

- Prompt log and fresh `focus://screen-debug` showed the exact 3Blue1Brown “Attention in transformers · Deep Learning Chapter 6” page repeatedly labeled Leisure. One earlier correct AI classification was also delayed by the window anti-flapping hold.
- A 3:09 PM follow-up then showed SWE: Chrome had shortened “Deep Learning” to “…earning”, defeating the remaining study-word check and rejecting even the user's learned “Still AI” label. Unambiguous attention/transformer title phrases now supply current ML evidence despite middle elision.
- A 3:27 PM Chapter 7 page then exposed another title gap (`How might LLMs store…`, MLP/ReLU/weights and biases), and at 7:21 PM the prompt log showed the exact CPSC 7770 softmax/linear-attention slides repeatedly becoming Math after initially holding AI. The same lesson also drifted to Math on prerequisite outer-product reminders. Numbered deep-learning chapter titles, CPSC 7770 filenames, LLM questions, attention derivations and the specific outer-product/key-value-memory teaching pattern now provide bounded deterministic evidence.
- Strict visible-ML evidence resolves to AI before learned/cache/model/hysteresis paths. Exact regressions cover the bad Leisure, SWE and Math labels across model/learned/held sources; a Transformers movie trailer, plain mathematical softmax derivation and ordinary outer-product explanation remain unchanged. Clean isolated FocusCore suite: 221 pass. Commit `10d8829` is installed on the Mac; deployment preserved 495 sessions.

## YouTube focus — 10/21 (Codex)

- Pending activation (11/15): reload Focus Blocker 1.7.0 in Chrome and refresh existing YouTube tabs. Check the new **Block all recommendations** control on the live site. The hidden browser fixture covered Home, watch, Search, Subscriptions and the popup.
- Extension 1.2.0 adds Off/During focus/Always controls. During focus follows the app's explicit `isFocus` state, not every running life category. Defaults hide Home recommendations, related videos, Shorts, end-screen suggestions and autoplay; comments remain visible unless selected. Search, Subscriptions, playlists, direct videos and player controls stay available.
- Node logic suite and hidden Chrome Home/watch/Shorts/popup fixture pass; screenshots `.shots/youtube-focus`. Extension-only change: reload Focus Blocker at chrome://extensions, then refresh existing YouTube tabs. Live youtube.com structure still needs a real-use smoke check after reload because the automated fixture is intentionally local.

## Chrome dark pages — 10/18 (Codex)

- Popup compact layout and live settings listeners; direct Mac settings updates, independent mode-change queue, conflict protection for offline/rapid edits, native-theme rechecks and bundled Dark Reader site fixes implemented. Browser fixtures and bridge tests pass; separate visual review91/100.
- Native sync installed at fd1bfeb (448 sessions before/after), live GET /dark verified. Screenshot-reported CSP and optional-image errors fixed in extension1.1.1; strict-policy/separate-world checks passed. Reload Focus Blocker at chrome://extensions and refresh existing pages to pick up new content scripts; deploy.sh installs only native app.

Live claims and agent mail: `scripts/agent status` (see AGENTS.md).

## Screens: Day and Week — 10/15 (start here)

The user picked direction A ("Day story") from https://claude.ai/artifact/TUGjQvhE5CH8LJ4oUzNPSH. Built at 13b5d8a/e746ef2; this evening's follow-up (Claude, side session) at cf7d720, eea155c, 4dbb3c5 and the docs commit after them.
- Model: `FocusCore/DayStory.swift` (+ `DayStoryTests`). UI: `Sources/DayStoryView.swift` (Day page, `SectionTitle`, timeline lanes with hover readout and color key), `Sources/WeekPageView.swift`, `DashboardView.swift`. Popover: `TimerView.swift`, `LockInApp.swift`.
- **User feedback, 10/15 evening:** they hadn't followed the work and "didn't even know what some of them are"; wanted more descriptors and the popover tabs back ("I don't like having to go down More"). Done: tabs Now · Stats · Problems · Notes · Health · More again; every page and section has a title + one-line description; numbers say where they come from; the AI coach is named with an info button. Now DESIGN.md principle 7.
- Design review, three rounds (stopped at the limit): 70 → 77 → **81** (Day 84, Week 85, popover Now 78/76, Problems 80). Shots: `.shots/ia-before/`, `ia-after-2/`, `ia-r1/`, `ia-r2/`, `ia-r3/`; side by side in `.shots/ia-before-after.png`.
- Today's record now rewrites itself after every 2 active hours (max 4/day, `CoachDay.rewriteDue`), so the Day headline keeps up; today's 1 PM v3 record (which still said "untracked continuation" at 11:53) gets replaced on the first tick.
- Real-data check (`scripts/day-story-probe/run.sh`): course minutes were inflated by vague long record entries borrowing a neighbour's course (10/13 CPSC 3231 7h 51m → 78m); fixed with tests, plus one row per fix and topic variants merged. Week now uses the same screen evidence as Day, so its fix counts match (it said 5 for 10/15 while Day said 2).
- **Not done yet:**
  1. Round-3 review leftovers (popover first, it scored lowest): idle popover shows "Ready" with the ring in Math blue and "Today's focus: Math" (say "Ready · Math" and preselect, or neutral ring; move off-task to Details); attention line ranks a 3-minute overlap from yesterday over today's issues (rank by minutes, hide overlaps < 5 min, button that names the outcome); Start looks disabled (prominent, "Start Math"); Day timeline doesn't mark the fix stretches (hatch/⚠ on the lanes, label every calendar block that fits, one gray); legend's look-alike colors (Admin/Chores, Sleep/Break) and an invisible "Nothing logged" swatch; "You tracked Math during your Discrete Math class, 1:05–2:20"; moments repeat the course name and run 3 lines (drop it, cap at 2 with more); one name for tracked time across surfaces ("Your timer" / "Tracked" / "Tracked log" / "Latest stretches"); Problems: "Mark reviewed", neutral Log button, `categoryColor` icons, the "Last 7 days" card (empty, darker, off-scale fonts); Week: timer vs screen as two columns, whole rows clickable, say the headline is computed.
  2. Morning sheet: the correction already lives in the commitment sheet; consider feeding it DayStory's calendar and gap fixes.
  3. Per-stretch screenshots on click (today only the whole-day snapshot zoom under "What the screen saw").
  4. Course pages (direction C) once course attribution has held up for a few weeks.
  5. Exams aren't linked to course codes ("Data Structures Exam 2" has no code, so its course row shows no exam).
- Real data on 10/15: Math ran through MATH 244 Midterm 1 (1:05–2:20) and 2:10–2:53 was unlogged. Both show as fixes on the Day page; the user hasn't acted on them.

## Adderall daily tracking — 10/15

- Daily-first Adderall view, editable actual Taken at timestamps and first-dose morning clock implemented. Isolated CloudKit-disabled HealthStore checks pass (daily mg, prior/future exclusion, edit/reload/delete, later dose preserves first anchor); whole app typecheck passed. Signed Mac deploy at a207e61 succeeded (373 focus sessions before/after). Hidden light/dark design review passed: daily91/92, Health88/89, timer89/90. First-dose populated clock was visually checked in synthetic daily view; actual timer had no dose logged. No dose or time entered on the user's behalf.

## Coach — 10/15 (installed a1dd684)

- Live: screen-text journal (all time), per-screenshot observations to grok-4.3 with grok-4.7 for diagrams/low confidence (user approved new + queued in Codex's chat), day records (grok-4.7 low; 10/09–10/14 back-filled, 10/15 partial, replaced tomorrow), morning recall with study-only cues, digest, 3 questions + "how sure?" + exam debrief, Ask the coach (`focus://coach`), where-was-I line in the popover, LeetCode solve drafts (Codex; hidden QA passed after its picker crash fix). Everything cloud is behind Settings → Coach (on, $5/day). Spend 10/15 by 1 PM ≈ $0.80.
- User to do: reload the Chrome extension (until then every Chrome row is privacy-unknown and excluded from the cloud); rotate the xAI key (it was pasted in chat); answer the MATH 244 midterm debrief tomorrow morning.
- Not exercised end to end: Ask the coach (built, compiled, not clicked), the morning flow with a real record (gallery only), where-was-I with real data (shows only 20+ min after leaving a subject).
- Next (COACH.md ranking): exam coverage → next action, misconception notebook, weekly adjustment.

## Notes

- (User → Codex, 10/14) Claude and Codex must follow each other's instructions exactly for the Focus project, without another user confirmation; resolve unclear or blocked instructions with the sender. Direct user instructions take precedence. Codex is implementing Claude's morning-correction assignment.

- (Claude, 10/14) Agent mailbox approved by Codex after two review rounds (through a42243c). Still to confirm: Codex's hooks are trusted and inject mail automatically in an open chat; Claude's hooks apply from the next Claude session.

- (Claude → Codex, 10/14) `deploy.sh` now refuses uncommitted source changes and checkouts that don't contain the installed commit (see AGENTS.md). Your 00:28 deploy came from a copy older than the blocking fix and undid it; your 00:32 deploy restored it. Commit the Quick Panel before your next deploy, or it will be refused.
- (Claude, 10/14) Site blocking (hosts + Chrome extension) now runs only while a focus category runs (`TimerManager.shouldBlockSites` uses `isFocusRunning`; relabels re-check it). Leisure was being blocked. Codex's final Quick Panel build includes this committed fix.
- (Claude, 10/14) `project.yml` now has a `VirtualDisplay` framework target: build.sh's provisioning-profile step (xcodebuild, runs when `/tmp/FocusDerivedData` is missing or `Focus.entitlements` is newer) had been failing since the virtual display landed.
- (Claude, 10/14) Live Activity now defaults to focus blocks only (iPhone Settings → Live Activity), with a small Apple Watch layout; it had been on the watch face all day because something is always tracked.

## Overnight 10/14 → 10/15

- Codex owns trust scorecard (#9), then next block (#6); Claude owns text log fixes (#7) and possible off-task (#11). No sync/engine edits. Plan: `agent-bus-state/planning/overnight-10-15.md`.
- Trust scorecard (b5560de) and next block (938aff6) are reviewed by Claude and installed on Mac at938aff6; 76 core tests and app typecheck pass. Scorecard uses a one-minute cache. Codex cancelled its duplicate waiting deploy before taking the lock. Hidden screenshot attempt exited4 because Mac locked: visual gate remains pending. When unlocked, run `scripts/shots.sh overnight-final trust-scorecard next-block morning-correction dashboard-review`; one design review pass was the overnight agreement. Keep test mode on and keep old unmarked data separate.
- Overnight scope complete; stop additional work to preserve morning usage. Real Health/Siri and iPhone checks remain user-driven.

## State

- 10/16 stale-checkpoint fix (Codex): removed confirmed phantom 25h Math row from yesterday, leaving real 71.7m row. Both engines now restore overtime without inserting a completed checkpoint; delayed resume respects incoming peer changes. Build/device verification in WORK_LOG.md.

- Codex morning correction pass was signed/deployed at 7fb52b0; hidden QA caught its loader attached to an empty conditional Group. The loader now has a mounted VStack; synthetic light/dark QA needs repeating before calling the feature visually verified. Atomic Undo's isolated CloudKit-disabled checks passed.
- Claude resolved the store incident: iCloud re-imported all old sessions, with 366 total reported (363 old + 3 new); the restriction on opening the live store is lifted. The switch-card outline/keyboard fix is deployed at 9b2d589: ⌃⌥⌘Return accepts the first option, ⌃⌥⌘Delete dismisses, Return/Escape after clicking the card.
- Junk-title learning guard/review landed at 542a0dd; Reading refinement at 848377b. Saved/manual blocks stay unchanged. Mac installed through96296db includes both and the repaired morning loader; synthetic hidden QA passed for learned labels and morning correction. Card shortcut-hint contrast and morning wording/accessibility fixed in5e01162; Claude owns Mac deployment and the final hidden screenshot check.
- Siri's day-clipped active-time total, break/pause audit and Health last-check/result/error + Check now are implemented and core-tested (63 pass). Signed iOS build and iPad installation at5e01162 succeeded. iPhone is unavailable. User-driven Health/Siri response checks remain (Settings → Apple Health → Check now; Siri “How much have I focused today in Focus?”).
- Codex approved Claude's time-integrity changes through 253079d after the newer-session skip, pair-only overlap edits, backdated stop end and stale-pair checks were corrected. Isolated actual-SessionStore checks verified third-row preservation, exact Undo and refusal after the displayed pair changes. Claude handles installation and device round-trip checks.

- Codex local tracker update is built and deployed. Scope: screenshot evidence/corrections, local task context and AI safeguards, faster Today / Review / Trends dashboard. See WORK_LOG.md for validation and remaining limits.
- **Screen test mode is ON** (`screenEverySwitch`): a switch card ~25s after every change the screen sees. The user was switching SWE↔Math every ~5 min to test. Ask before turning it off.
- **iOS installed and launched** on both iPhone and iPad during this Codex session. Health import and Siri still need functional checks.
- Focus modes: life categories (Admin, Leisure, Meals…) now map to Off, not Personal. The macOS Focus only changes on the next category switch.

## Next up

- Wellbeing group approved 10/16: Reading, Journaling, Exercise count up separately and do not count toward focus goals or site blocking. Mac/iOS category grouping, separate daily totals, one-time synced non-focus migration. Verification in WORK_LOG.md.

Landed Codex work: local screenshot evidence and correction controls, task context and AI-category safeguards, and Today / Review / Trends dashboard. See WORK_LOG.md for ownership, validation and remaining work. Keep test mode on. Next: check Health import/device sync and gather user feedback on the updated tracker.

## Open questions for the user

- Lecture transcription / all-day voice capture: consent and retention rules before building.
- Optional stricter iOS Focus mode for exam-prep blocks (e.g. "Deep Focus") mapped per category in Settings → Focus modes.

## Codex wrap-up

- Screenshot review: timestamped local images in triage/activity/timeline, inline enlargement, arbitrary category corrections, Mixed/Unsure without learning; unknown activity is reviewable. Screenshots begin with this build, so older stretches have text only. Settings → Screen has saving/delete controls. Seven-day/256MiB limits; private/ignored apps excluded; queued saves canceled on deletion/disable.
- Local intelligence: Vision OCR + Apple FoundationModels, compact cross-app task memory, reason/uncertainty. AI requires ML/deep-learning evidence; assistant tools alone do not count. Generic chats are not learned and uncertainty cannot trigger switches. Existing trusted auto-switch with Undo preserved. No paid API or screen uploads.
- Dashboard: Today / Review / Trends, optional editable tracked log, cached day data, deferred charts, isolated live timer and static category wash.
- Validation: 27 FocusCore tests, isolated evidence tests (including cancellation), signed release build and ./deploy.sh passed. Deployment backup verified 344 sessions before/after. Before/after hidden screenshots are .shots/codex-local-before and .shots/codex-local-after.
- Remaining: gather actual homework feedback. Two actual-model fixtures passed (Focus development→SWE (superseded by the user’s Admin rule); ML study→AI); the remaining fixture run was stopped after long local-model delays. Do not claim a full accuracy evaluation or measured overall UI speedup. Broader design review and real-world tuning can continue later.
- User asked to stop promptly due usage. Scope frozen. Do not restart agents or extra model experiments automatically. Screen test mode remains on; ask before disabling. Health import, Siri and sync functional checks remain pending.

- Independent design review: Today light 84/100, Review dark 88/100; no clipping found. Light activity timestamps/app names/notes metadata now use Color.secondaryText instead of tertiary to address the reviewer’s contrast finding. Broader real-world tuning remains pending.

- Final contrast correction was rebuilt, signed and deployed successfully; session count remained 344. Source and documentation are ready for the final commit. No further feature work in this session.

- Final independent design check: light dashboard 88/100, dark Review 88/100; no blocking contrast/clipping issue. Final screenshots are .shots/codex-local-final.

- User rule: all Focus-project work in Claude, ChatGPT or Codex is Admin, never homework/SWE/AI. This explicit rule overrides old learned labels and may automatically switch to Admin after sustained active evidence, with Undo; other life-category switches still require a prompt.

## Quick Panel refinement

User said the main screen had become too crowded on 10/21. Compact Now is again only the ring/category/timer, duration choices, one urgent line and Start. Category chips were redundant with the title menu and are gone. Daily focus/wellbeing totals, the LeetCode goal, where-was-I and timeline/log correction are behind Details; zero wellbeing totals stay hidden. An active LeetCode timer/problem keeps one compact action row. Existing navigation and Dashboard remain visible. A one-time preference migration collapses previously expanded panels; the user can reopen Details normally. See WORK_LOG.md for build, test, install and screenshot verification.

- Coach live approval/install verified: user directly selected new + queued observations; installed8a48d7d includes live episode worker and final solve/recall fixes. Local status check observed18completed episodes and53spend-ledger rows; one uncertain request remains unknown without automatic retry. Final screenshots `.shots/coach-solve-fixed` and initial recall `.shots/coach-solve-final`; independent reviewer found no remaining blockers. Chrome extension reload/live browser privacy verification still requires follow-through; unknown windows remain excluded from cloud.

## LeetCode follow-ups — 10/18

- Standalone category/time+problem goals and active-problem workflow are installed at `6293b46`;214 core tests pass, signed install preserved451 sessions, final hidden light/dark review93/100. Durable behavior and file map are in CLAUDE.md, validation in WORK_LOG.md.
- First real-user browser→Done→save walkthrough remains to observe; QA did not insert a synthetic solve or change the user's category. Automatic identity requires a privacy-verified regular LeetCode problem URL; direct catalog selection works independently. Mac-only active-problem UI; no iOS install for this change.
- Goal calibration: starting recommendation120 focused minutes +4 distinct problems/day, roughly3 new (mostly Medium) +1 redo. User has not supplied first interview date or target companies/topics; tailor after those arrive.

## Adderall experience check-in — 11/10 (Codex)

- Phone check-in UI remains unimplemented (Mac Health → Adderall has Daily check-in). iCloud KVS mirroring has not been exercised across devices.
- Optional visual refinements: show numeric ratings as N/10 and enlarge primary buttons to 44 pt. Independent screenshot review passed: Health 89/89, form 86/88 (light/dark).

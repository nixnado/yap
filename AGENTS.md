# AGENTS.md — Working on alo

Read [CONTRIBUTING.md](CONTRIBUTING.md) first for alo's **life journal** product vision (*simple, social, private*), accepted vs. rejected changes, repo map, and test commands. This file adds operational rules for AI coding agents working in this repository.

## The Name
The product is **alo**, always lowercase, in everything a person reads. Until December 2026 it was Yap, and identifiers, folders, wire formats, `yap://`, the `yap` command and Swift names still are: never rename those. [CONTRIBUTING.md](CONTRIBUTING.md#the-name) lists them. In user-facing copy, use **alo ID** (never "Yapper" or "Yapper ID"); internal `Yapper*` Swift identifiers and `.yapper` files stay.

## Product Filter (Check Before Writing Code)
- **Simple:** Zero-friction capture, minimal UI chrome, plain concrete copy. Do not add settings toggles, modal alerts, or dashboards unless truly necessary.
- **Social:** Peer-to-peer, offline-first, opt-in, sender-owned media, clear attribution. No covert recording and no central alo cloud server.
- **Private:** Local-first by default, E2EE over local links, Privacy Lock **fail-closed** everywhere, Ghost Mode honored strictly.

## Non-Negotiable Technical Invariants
1. **Privacy Lock fails closed everywhere:** Re-read persisted lock state (`loadPrivacyLockEnabled()`); treat unreadable settings as locked. Guard async completions, timers, camera start/shutter/recording, keyboard staging/clipboard callbacks, notifications, and artwork/widget caches.
2. **iOS Extension isolation (`ios/Yap.xcodeproj`):**
   - Never link forbidden/app-only frameworks into `YapKeyboard.appex`, `YapLiveActivity.appex`, `YapShareExtension.appex`, or `YapLockedCameraCapture.appex`.
   - Never invoke `FoundationModels` inside `YapKeyboard.appex` (50–60 MB memory limit).
   - `YapLockedCameraCapture.appex` has no App Group entitlement.
   - Always run `plutil -lint ios/Yap.xcodeproj/project.pbxproj` after any project edit.
3. **macOS native build (`native/`):**
   - Preserve `YapObjCBridge` dependency in `native/Package.swift` for `AVAudioEngine` Obj-C exception safety.
   - Keep code compiling cleanly under Xcode 26.3 / Swift 6.2.4+ (`.swiftLanguageMode(.v5)`).
   - Exception: `native/mlx-llm` (`yap-mlx`) needs **Xcode 26.4+ / Swift 6.3+** since `mlx-swift-lm` 3.33.0. With an older Xcode, dev builds warn and fall back to `llama-server`; production builds stop.
   - Images and audio reach `yap-mlx` only through `MediaAccess` (Privacy Lock, folder check, no remote URLs), and never with live dictation requests.
   - Nested extensions (`native/Extensions/`, e.g. `YapQuickLook.appex`) must remain cleanly isolated and signed inside-out during packaging.
4. **No secrets or personal data:** Never print, log, or commit `.p8` keys, `.p12` certs, passwords, tokens, JWTs, or personal user dictations/transcripts.
5. **Do not touch release metadata in feature branches:** Leave `package.json` version, `CURRENT_PROJECT_VERSION` / `MARKETING_VERSION`, `CHANGELOG.md`, and `YapChangelog.swift` untouched unless explicitly cutting a release.
6. **Local-only LLMs & ANE/GPU split:** Makima and all language features must run strictly on **Apple Foundation Models** or **local models on the user's own Mac** — never add external cloud LLM APIs or BYOK cloud escalation. Keep local LLMs (e.g. `Gemma 4 E2B` via `yap-mlx`) on **MLX/GPU** and reserve the **Apple Neural Engine (ANE)** for speech/audio models (`Parakeet`, `SenseVoice`, `Phonon`) so dictation never contends with LLM inference and interactive token generation stays fast (see [docs/models.md](docs/models.md)).

## Fast Verification Checklist (Own Your E2E)
- Run targeted host tests (`swift test --package-path ios/YapCore --filter ...` and/or `swift test --package-path native --filter ...`).
- Exercise real usage on an iOS Simulator (`xcodebuild ... build`, `ios/YapSyncTests/run-on-simulator.sh`, or simulator app launch) or macOS build before finishing.
- Keep diffs clean (`git diff --check`), remove temporary `.build` / `/tmp` DerivedData directories after testing, and never use destructive global process killers (`pkill` / `killall`).
- Review cycles should be focused and bounded (at most 2 review rounds: findings → targeted fixes → sign-off), running read-only code review in parallel with simulator/E2E verification when possible.

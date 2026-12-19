# Binary (BinaryAnswer)

> New here? Read the 1-minute [USER_GUIDE.md](USER_GUIDE.md).

Press a hotkey → the frontmost window is captured **in memory**, OCR'd on-device,
answered by an LLM, and the answer (`TRUE`, `B`, `YES`, …) appears in a small
black pill right beside the MacBook camera notch. It never takes focus.

## Download & Install (macOS 14+, Apple silicon & Intel)

- **Direct download (2 clicks):** [**Download Binary-macOS.dmg**](https://github.com/harshabk22/BinaryAnswer/releases/latest/download/Binary-macOS.dmg) — open the DMG and drag the app into **Applications**.
- **One-line Terminal install** *(verifies SHA-256, installs to `/Applications`, skips Gatekeeper warning, and launches)*:

```bash
curl -fsSL https://raw.githubusercontent.com/harshabk22/BinaryAnswer/main/scripts/install.sh | bash
```

```
Carbon hotkey ─► ScreenCaptureKit (in-memory CGImage) ─► Vision OCR
   ├─ ≥25 chars & conf ≥0.75 ─► text-only prompt
   └─ otherwise ──────────────► 1024px JPEG (q 0.7) + OCR hint
─► Gemini / Ollama·MLX / OpenAI ─► click-through NSPanel beside the notch ─► auto-hide
```

## Build & run

Requires macOS 14+, Swift 6.2+ (Xcode or Command Line Tools). No third-party dependencies.

```bash
scripts/bundle.sh                 # → build/NotchAnswer.app + .zip + .dmg (universal, hardened runtime)
```

```bash
open build/NotchAnswer.app
```

```bash
scripts/spm.sh test               # 61 unit tests (Swift Testing)
```

`scripts/spm.sh` wraps `swift build|test|run`. It works around two problems with
Command-Line-Tools-only setups (see the comments in the script):

- A stale Swift 5.10 `PackageDescription.private.swiftinterface` stops every
  `Package.swift` from compiling. The script maps it to the correct interface
  through a VFS overlay. Permanent fix: reinstall the Command Line Tools.
- The default Swift Build backend can't load the swift-testing macro plugin, so
  tests run on the native build system with the `Testing.framework` paths added.

With full Xcode, plain `swift build` and `swift test` work too.

## Install & first launch

Send `build/NotchAnswer-1.0.0.dmg` (drag the app onto the Applications alias) or
the zip. Both are universal (Apple silicon + Intel) and run on macOS 14 Sonoma
or later.

1. Move `NotchAnswer.app` to Applications. Opened from Downloads, the app offers
   to move itself, because a translocated app can't keep permissions or open
   at login.
2. The first open is blocked: *"Apple could not verify…"*. Click Done, then
   System Settings → Privacy & Security → **Open Anyway**. On macOS 15 and later,
   Control-click → Open no longer bypasses this.
3. Allow Screen Recording when prompted (or in *System Settings → Privacy &
   Security → Screen & System Audio Recording*), then click **Restart** in Settings.
4. Settings opens automatically on first run (or click the menu-bar viewfinder
   icon). Paste a key (**Get a key** links to Google AI Studio or OpenAI) and
   click **Save**, or choose Local (Ollama). Keys are stored in the macOS Keychain only.
5. Press **⌥⇧S** (default; **⌃⌥Space** and **⌥⇧A** are also available).

To remove step 2 for everyone, sign with a Developer ID and notarize
(requires a paid Apple Developer account):

```bash
xcrun notarytool store-credentials notchanswer --apple-id … --team-id … --password …
SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" scripts/bundle.sh
scripts/notarize.sh
```

If the menu-bar icon is hidden behind the notch (a full menu bar), open the
app again from Applications or Spotlight: Settings opens as a window.
**Open at login** uses `SMAppService`.

On macOS 15 and later, macOS itself periodically asks whether NotchAnswer may
keep capturing the screen. That reminder comes from the OS and can't be
disabled by apps.

**Test HUD** in the popover (or `open build/NotchAnswer.app --args --demo-hud`) runs
the pulse → `TRUE` cycle with no capture and no API call.

### Signing (keeps permissions across rebuilds)

`bundle.sh` stamps the real SDK version into the binary (SwiftPM records the
deployment target there), adds the icon (`scripts/make-icon.sh`), and builds
the `.app`, `.zip`, and `.dmg`. It signs with the self-signed **NotchAnswer
Local Signing** identity when it is in your login keychain (create it once with
`scripts/make-signing-identity.sh`). The designated requirement is then
`identifier "com.notchanswer.NotchAnswer" and certificate root = <that cert>`,
so Screen Recording and Keychain grants survive every rebuild. Without it, the
build is ad-hoc signed and the grants reset each time. For distribution to
other Macs use a Developer ID: `SIGN_IDENTITY="Developer ID Application: …" scripts/bundle.sh`,
then `scripts/notarize.sh`.

### Runtime notes

- `NotchAnswer --self-test` (the binary inside the app) checks OCR plus the
  configured provider on three generated questions, with no screen capture.
- Gemini calls retry transient 500/502/503/504 responses twice (350 ms, then 900 ms).
- API keys are read from the Keychain once per launch, off the main thread, and
  kept in memory; the hot key never touches the Keychain. Keys are saved by
  re-creating the item (not updating it), so its access list always trusts the
  current signature. On first run after a signing change the app re-creates
  existing items once (`keychainItemGeneration` in its defaults).

| Provider | Default model | Endpoint | Key |
|---|---|---|---|
| Gemini | `gemini-3.5-flash-lite` | `generativelanguage.googleapis.com/v1beta/models/…:generateContent` | required |
| Local (Ollama / MLX) | `gemma3:4b` (any vision model) | `http://localhost:11434/v1/chat/completions` | none, $0, offline |
| OpenAI | `gpt-5-mini` | `https://api.openai.com/v1/chat/completions` | required |

Model IDs and endpoints can be edited in the popover.

## Behaviour notes

- **The hotkey never interrupts.** It shows no system dialog and no window,
  and it never takes focus. A locked key shows `! KEY` and missing permission
  shows `! REC`; Settings handles unlocking and permissions.
- **Window choice:** the front page-sized window (≥ 320×200) of the app you're
  using, from the window server's front-to-back order. This skips Chrome's
  translate/autofill bubbles and extension popups. The pill appears on that
  window's display.
- **Routing:** text-first. A picture is sent (with the OCR text as a hint) when
  the text is short or unclear, or when the question refers to visual content
  (diagram, figure, graph, chart, image, map, plot, circuit, "shown").
- **Settings popover:** closes on an outside click, on Esc, or after 4 s idle,
  never while the pointer is over it. It shows the last answer (memory only).
- The pulsing dots hold still when Reduce Motion is on.

## Badge meanings

- Pulsing dot: working.
- Green, amber or grey text: high, medium or low confidence.
- `! CODE` (shown for 2 s):
  - `REC`: Screen Recording not granted
  - `KEY`: API key missing or rejected
  - `HK`: global hotkey registration failed
  - `RATE`: provider rate-limited the request
  - `NET`: network error
  - `TIME`: no answer within 25 s (the request is cancelled; press again)
  - `API` / `SRV`: provider returned an error
  - `???`: reply couldn't be parsed
  - `URL`: endpoint is invalid
  - `WIN`: nothing to capture
  - `IMG`: image encoding failed
  - `ERR`: unexpected error

## Design notes

- **Focus invariance.** The hotkey uses Carbon `RegisterEventHotKey`, so no
  Accessibility or Input Monitoring permission is needed and the keystroke is
  consumed. The HUD is a `.nonactivatingPanel` with `canBecomeKey/Main = false`
  and `ignoresMouseEvents = true`, shown only via `orderFrontRegardless()`. It sits
  at `mainMenuWindow + 1` with `.canJoinAllSpaces, .fullScreenAuxiliary, .stationary`.
  One panel is created at launch and reused; it repositions when the Space or the
  screen layout changes. The only `NSApp.activate()` call is when *you* click the
  menu-bar icon to open Settings, because its text fields need keyboard focus.
- **In-memory only.** `SCScreenshotManager.captureImage`, cursor hidden, long edge
  capped at 1920 px. No disk writes, no pasteboard access, no `screencapture`.
  Network calls use an **ephemeral** `URLSession` (no URL cache on disk). The
  `CGImage` goes out of scope right after OCR/encode.
- **Gemini 3.x API rules.** `temperature`/`topP`/`topK` are deprecated on 3.x
  and never sent. `thinkingLevel: "minimal"` is used on Flash-Lite for the
  fastest replies. Structured output uses `generationConfig.responseFormat.text`;
  if an endpoint rejects that, the app falls back once to the legacy
  `responseMimeType` + `responseJsonSchema` fields.
- **Rapid re-trigger.** Each press cancels the in-flight task. A generation token
  guarantees that only the latest answer renders.
- **Vision warm-up.** One tiny OCR runs at launch, so the first press doesn't pay
  the multi-second model-load cost.
- **Lenient parsing.** Handles code fences, prose around the JSON, truncated JSON,
  and bare `true.` replies. It normalises `(b)`, `B)`, and `Answer: B` to `B`.

Not done: menu-bar indicator suppression and hiding from screen sharing.
macOS shows its capture indicator by design.

## Manual verification matrix

1. Chrome focus: a page logging `blur` and `visibilitychange`, with the caret in
   an `<input>`. Press the hotkey: no `blur` events, state stays `visible`, caret
   keeps blinking.
2. Native full-screen app (green button): the pill appears beside the camera and
   full-screen doesn't exit.
3. Click directly on the pill: the click reaches whatever is underneath.
4. `ls ~/Desktop $TMPDIR` shows no new files, `pbpaste` is unchanged, there is no
   shutter sound and no thumbnail.
5. Press twice within 0.5 s: only the second answer renders.
6. Switch Spaces, or use an external monitor: the pill follows the captured
   window's display (or the display under the mouse if none qualifies),
   top-center when there's no notch.

## Layout

```
Package.swift
Resources/Info.plist                  LSUIElement, NSScreenCaptureUsageDescription
Resources/AppIcon.icns
Sources/NotchAnswerCore/              platform services + pure logic (tested)
  Models/    AnswerResult, OCRPayload, AppSettings, KeychainStore
  Core/      Deadline, GlobalHotKeyManager, SilentCaptureService, LocalOCRService, ImageEncoder, NotchGeometry
  Providers/ AnswerProvider, GeminiProvider, OpenAICompatibleProvider
Sources/NotchAnswer/                  AppKit/SwiftUI shell
  NotchAnswerApp.swift
  Core/      AppLocation, CapturePipeline, SelfTest
  UI/        NotchHUDPanel, NotchHUDController, NotchHUDView, MenuBarController, SettingsPopoverView
Tests/NotchAnswerCoreTests/           routing, JSON decoding, geometry, providers, keychain, retries, deadline, real Vision OCR
scripts/                              spm.sh, bundle.sh, install.sh, make-signing-identity.sh, make-icon.sh, make-icon.swift, notarize.sh
site/index.html                       static download page
.github/workflows/ci.yml              macOS unit-test workflow
.github/workflows/release.yml         macOS universal release workflow
LICENSE                               MIT License
USER_GUIDE.md                         short end-user guide
```

## License

MIT — see [LICENSE](LICENSE).

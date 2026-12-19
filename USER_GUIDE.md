# Binary — Quick User Guide

**Binary** (`0/1` in your menu bar) answers questions on your screen in a small black pill beside the MacBook notch without taking focus.

## 1. Install (macOS 14+, Apple silicon & Intel)

**Option A — Direct download (2 clicks):**
1. [**Download Binary-macOS.dmg**](https://github.com/harshabk22/BinaryAnswer/releases/latest/download/Binary-macOS.dmg)
2. Open the DMG and drag the app into **Applications**.
3. First launch: if macOS blocks it, click **Done**, then open **System Settings → Privacy & Security → Open Anyway**.

**Option B — One-line Terminal install** *(skips the macOS warning)*:
```bash
curl -fsSL https://raw.githubusercontent.com/harshabk22/BinaryAnswer/main/scripts/install.sh | bash
```

Then allow **Screen Recording** when prompted, and click **Restart** in Settings.

## 2. Set up
- Settings opens automatically on first run (or click the **`0/1`** menu-bar icon).
- Pick a provider (**Gemini**, **OpenAI**, or **Local / Ollama**).
- For Gemini or OpenAI, paste your API key and click **Save** (stored only in macOS Keychain).
- Optional: turn on **Open at login** and pick a hotkey.

## 3. Use
1. Put the question window in front.
2. Press **`⌥⇧S`** (alternatives in Settings: **`⌃⌥Space`**, **`⌥⇧A`**).
3. Read the answer in the pill beside the notch. It auto-hides and clicks pass right through it.

*Can't see the **`0/1`** icon behind the notch?* Reopen the app from **Applications** or **Spotlight** to open Settings as a window.

## 4. What the pill means
- **1 white dot**: capturing the front window.
- **2 white dots**: reading text and asking the model.
- **Green / amber / grey text**: high / medium / low confidence answer.
- **`! CODE`** (2 s):
  - `REC` — Screen Recording off (click **Fix…** → enable → **Restart** in Settings)
  - `KEY` — API key missing or invalid
  - `HK` — hotkey already taken by another app (pick another in Settings)
  - `RATE` — rate limit hit
  - `NET` — no internet / local server not running
  - `TIME` — timed out after 25 s (press again)
  - `API` / `SRV` — provider error
  - `???` — reply could not be parsed
  - `URL` — invalid endpoint
  - `WIN` — no window to capture

## Privacy
Captures stay in memory only — no files saved, no clipboard access, no shutter sound. Text is read on-device first; a screenshot is sent only for visual questions or unclear text.

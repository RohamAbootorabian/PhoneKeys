# PhoneKeys — Changelog & Plan History

Step-by-step record of what was built, and how the plan changed (what was added, removed, or decided).
Newest entries on top. The current plan lives in [ROADMAP.md](ROADMAP.md).

Entry format:

```
## YYYY-MM-DD — short title
### Built        (code that was written or changed)
### Plan added   (new items in the roadmap)
### Plan removed (items dropped, with reason)
### Decisions    (choices made and why)
### Next         (what we do next)
```

---

## 2026-11-17 — Git repository

### Built
- Initialized local git repository (branch `main`)
- Added `.gitignore` (macOS, Xcode, SwiftPM) and `README.md`
- Created private GitHub repository `PhoneKeys` and pushed the initial commit

### Decisions
- Repository is **private** for now
- Workflow: one branch per phase, merged into `main` when the phase's "done when" criteria pass

### Next
- Finish the pre-project checklist, then Phase 0

---

## 2026-11-17 — Project kickoff

### Built
- Created project folder `~/Projects/PhoneKeys`
- Added `ROADMAP.md` and `CHANGELOG.md`

### Plan added
- Phases 0–4 (setup → Mac text injection → Mac networking → iPhone live typing → polish & reliability)
- Draft wire protocol v1 (`edit`, `key`, `caret`, `hello`, `ping`)
- "Later" list: trackpad, clipboard sync, voice dictation, AI features

### Plan removed
- **Bluetooth HID keyboard:** iOS does not let an iPhone act as a Bluetooth keyboard (only Android supports this).
- **Web page client (browser + QR code):** dropped in favor of a native iOS app, because the native text view gives exact edit ranges and better speed.
- **Python Mac agent:** dropped in favor of Swift, so both sides use one language and native APIs.

### Decisions
- Swift + SwiftUI on both iPhone and Mac
- Network.framework TCP with Bonjour discovery and peer-to-peer Wi-Fi enabled
- Capture text via the `UITextView` delegate (range + replacement), not keystrokes, so autocorrect and swipe typing work
- Inject text on the Mac with `CGEventKeyboardSetUnicodeString`, so Persian and English work without switching the Mac's keyboard layout
- Live mode only (every change sent immediately)
- Scope: keyboard only for now
- Install with a free Apple ID through Xcode for now

### Next
- Discuss and start **Phase 0** (Xcode project setup)

# PhoneKeys — Roadmap

Type on the iPhone, text appears live on the Mac — as if the iPhone keyboard were plugged into the laptop.

- **Devices:** iPhone 16 Pro Max (iOS) → MacBook Pro M3 Pro Max (macOS)
- **Languages:** Persian (RTL, incl. ZWNJ) and English, mixed freely
- **Current scope:** keyboard only (no mouse, clipboard, voice, or AI yet)
- **Change history:** see [CHANGELOG.md](CHANGELOG.md)

---

## Architecture

```
┌──────────── iPhone app (SwiftUI) ────────────┐        ┌────────── Mac agent (SwiftUI menu bar) ──────────┐
│ Full-screen text view + native iOS keyboard  │        │ Bonjour advertise  (_phonekeys._tcp)             │
│ UITextView delegate → {range, replacement}   │  TCP   │ Network.framework listener                       │
│ Accessory bar: Enter Tab Esc ←↑↓→ ⌘A ⌘C ⌘V ⌘Z│ ─────▶ │ Decode message → CGEvent                         │
│ Bonjour browse + auto-reconnect              │ LAN /  │   • text  → CGEventKeyboardSetUnicodeString      │
└──────────────────────────────────────────────┘ P2P    │   • keys  → virtual key codes + modifiers        │
                                                 Wi-Fi  │ Requires Accessibility permission                │
                                                        └──────────────────────────────────────────────────┘
```

### Key technical decisions

| Topic | Decision | Why |
|---|---|---|
| Language | Swift on both sides | Native Apple APIs, lowest latency, one language |
| Transport | Network.framework TCP, `noDelay`, peer-to-peer enabled | Sub-10 ms on LAN; works without shared router via AWDL |
| Discovery | Bonjour (`_phonekeys._tcp`) | No IPs or QR codes |
| Text capture | `textView(_:shouldChangeTextIn:replacementText:)` | Gives exact range + replacement, so autocorrect, predictions, and swipe typing map correctly |
| Text injection | `CGEventKeyboardSetUnicodeString` | Any Unicode (Persian, ZWNJ, emoji) regardless of Mac's input source |
| Wire format | Length-prefixed JSON messages (switch to binary only if needed) | Easy to debug |
| Distribution | Xcode direct install (free Apple ID, re-sign every 7 days) | Paid account optional later |
| Mac app sandbox | Non-sandboxed | Posting CGEvents requires it; personal use, not App Store |

### Protocol (v1 draft)

```jsonc
{ "type": "edit",  "delete": 3, "insert": "سلام" }   // N backspaces, then insert text
{ "type": "key",   "key": "enter", "mods": [] }       // special keys
{ "type": "key",   "key": "c",     "mods": ["cmd"] }  // shortcuts
{ "type": "caret", "dx": -2 }                         // caret moved on phone → arrow keys on Mac
{ "type": "hello", "version": 1, "device": "iPhone" } // handshake
{ "type": "ping" }                                    // keep-alive / latency check
```

---

## Phases

Status legend: ⬜ not started · 🟨 in progress · ✅ done · ❌ dropped

### Phase 0 — Project setup ⬜
- [ ] Xcode workspace with two targets: `MacAgent` (macOS) and `PhoneKeysApp` (iOS)
- [ ] `Shared` Swift package for protocol types
- [ ] Git repository + `.gitignore`

**Done when:** both targets build and run (empty UIs).

### Phase 1 — Mac agent: text injection ⬜
- [ ] Inject Unicode text via CGEvent (chunked, ≤ 20 UTF-16 units per event)
- [ ] Backspace, Enter, Tab, Esc, arrows, ⌘ shortcuts
- [ ] Accessibility permission check + prompt
- [ ] Debug harness: type a hard-coded Persian/English string into TextEdit

**Done when:** `"سلام hello نیم‌فاصله 👋"` appears correctly in TextEdit, Notes, VS Code, and Chrome.

### Phase 2 — Mac agent: networking ⬜
- [ ] Network.framework listener, `noDelay`, peer-to-peer enabled
- [ ] Bonjour advertising
- [ ] Message framing + decoding → injector
- [ ] Menu bar UI: status (listening / connected), device name, quit

**Done when:** a test client (e.g. `nc` or a small Swift script) can send messages and text appears on the Mac.

### Phase 3 — iPhone app: live typing ⬜
- [ ] Full-screen text view, keyboard auto-shown
- [ ] Bonjour browse + connect to Mac
- [ ] Map every text change to an `edit` message
- [ ] Caret movement → `caret` messages
- [ ] "Clear phone buffer" button (clears phone only, not Mac)

**Done when:** typing on the iPhone in Persian and English, including autocorrect and swipe typing, mirrors exactly on the Mac with no noticeable lag.

### Phase 4 — Polish & reliability ⬜
- [ ] Accessory bar: Enter, Tab, Esc, arrows, ⌘A/C/V/Z
- [ ] Auto-reconnect (Wi-Fi drops, app backgrounded, Mac sleeps)
- [ ] Pairing: one-time code shown on Mac, entered on iPhone; reject unpaired devices
- [ ] Encrypted connection (TLS-PSK from the pairing code)
- [ ] Latency indicator (ping/pong)
- [ ] Mac agent launches at login

**Done when:** a full day of normal use with no manual reconnects and no stray/missing characters.

### Later (out of current scope)
- Trackpad / mouse control
- Clipboard sync
- Voice dictation → Mac
- AI assistant features (rewrite, translate before sending)

---

## Risks & open questions

| Risk | Mitigation |
|---|---|
| Some apps handle injected Unicode oddly (e.g. Electron, terminals) | Test matrix in Phase 1; fallback to per-character events |
| Caret desync between phone buffer and Mac field (e.g. user clicks elsewhere on Mac) | Keep phone buffer short; "clear buffer" button; caret sync via arrows only |
| iOS kills the connection when app backgrounds | Reconnect on foreground; keep app foreground while typing |
| Free Apple ID: app expires every 7 days | Re-run from Xcode, or buy developer account |
| Anyone on the same Wi-Fi could type on the Mac | Pairing + encryption in Phase 4; until then, use only on trusted networks |

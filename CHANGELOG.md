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

## 2026-11-17 — Phase 4c complete

### Built
- All four modes confirmed in real apps: Chatbot ✅, Messenger ✅, Search ✅, General ✅ (user-reported)
- Merged `phase-4-modes` into `main`

### Next
- Phase 4d: accessory bar

---

## 2026-11-17 — Phase 4c: typing modes (branch `phase-4-modes`)

### Built
- Shared `TypingMode` with four modes and its behavior table; `adapt()` rewrites outgoing messages per mode (newlines → Shift+Enter for messenger/chatbot, → space for search, unchanged for general)
- 9 new tests (51 total, all passing)
- iPhone: segmented mode picker under the status bar (stored with `@AppStorage`)
- iPhone: return key intercepted in send modes (Messenger, Search); keyboard return key label changes per mode (`send`, `search`); auto-capitalization off in Search
- iPhone: action bar above the keyboard: "New line" (Messenger), "Send" (Chatbot), plus a one-line hint
- Send = commit any marked text, flush pending edits, press Enter on the Mac, then clear the phone box (all modes except General)
- Verified in Simulator: Messenger and Chatbot layouts (screenshots)

### Plan added
- New sub-phase 4c "Typing modes" (requested by the user before the accessory bar); accessory bar moves to 4d, small things to 4e
- Later idea: auto-select the mode from the Mac's frontmost app

### Decisions
- Newlines inside messages use Shift+Enter: Telegram, WhatsApp, ChatGPT, and Claude all send on Enter
- Search replaces newlines with spaces (same length, so the phone/Mac mirror stays aligned)
- No protocol change: the Mac already supports Enter with modifiers

### Next
- User tests each mode in its real app

---

## 2026-11-17 — Phase 4b complete

### Built
- iPhone network off/on (user-reported): typing kept working. Mac log shows the connection closed and re-established over peer-to-peer Wi-Fi (`awdl0`) about 50 ms later, triggered by the path-change reconnect
- All 4b manual checks passed: lock/unlock, switch apps, lid close/open (after fix), network off/on
- Merged `phase-4-reliability` into `main`

### Next
- Phase 4c: accessory bar

---

## 2026-11-17 — Fix: no reconnect after closing the Mac lid

### Problem (user-reported)
- After closing and opening the lid, the iPhone never reconnected.
- Mac log: `woke from sleep; restarting server` → `listener failed: Address already in use`. The wake handler cancelled the listener and immediately bound a new one; the old socket still held port 47800, the new listener failed, and nothing retried. Nothing listened until "Start Server" was clicked by hand.

### Built
- Wake handler no longer restarts a healthy listener (it survives sleep); it only re-opens one that is gone (`ensureListening`)
- Listener failures now retry every 1 s for as long as the server should be running
- `allowLocalEndpointReuse` (SO_REUSEADDR) on the listener
- Verified: with the port held by another process, the agent retried every second and was listening 1 s after the port was released

### Decisions
- My original wake-restart (Phase 4b) was unnecessary and caused this bug; removed rather than patched

### Also confirmed (user-reported)
- Lock/unlock iPhone ✅, switch apps and come back ✅

### Retest
- Lid close/open after the fix: iPhone reconnected on its own ✅ (user-reported)

### Next
- User tests Wi-Fi off/on

---

## 2026-11-17 — Phase 4b: connection reliability (branch `phase-4-reliability`)

### Built
- Protocol v2: `pong` message (Mac → iPhone) answering `ping`
- iPhone: heartbeat every 2 s; no pong for 5 s → reconnect; latency shown in the status bar (yellow above 100 ms)
- iPhone: retry backoff 0.3/0.6/1.2/2/3 s, reset on success and when the Mac reappears on Bonjour
- iPhone: disconnect in background, reconnect on foreground; reconnect on network path change or non-viable connection
- iPhone: red "Not connected: typing isn't sent to the Mac" banner; new `unreachable` state ("Can't reach Mac. Is it awake?") separate from `rejected`
- Mac: idle watchdog closes connections silent for 8 s; restarts the server after wake from sleep
- Mac: a connection becomes the active phone only after TLS **and** its `hello`. Before this, the phone's parallel IPv4/IPv6 attempts both authenticated and the second replaced the one the phone kept, causing an extra disconnect
- Verified (Mac app + Simulator, logs): crash → reconnect ~1 s after restart; freeze → detected in 5 s, reconnect 0.5 s after resume; long freeze → "Can't reach", not "rejected"; background/foreground → reconnect in 34 ms; no duplicate-connection kick

### Plan added
- Phase 4 split into 4b (reliability), 4c (accessory bar), 4d (latency, launch at login)
- Latency indicator (4d) done early, since it falls out of ping/pong

### Decisions
- Text typed while disconnected is not queued (it could land in the wrong window after reconnecting); a red banner makes this visible
- Handshake timeout no longer means "rejected": a sleeping Mac also times out. Only an explicit TLS error shows the prominent "Pair again"

### Next
- Real-world use for a day; then 4c accessory bar

---

## 2026-11-17 — Phase 4a complete

### Built
- Real iPhone paired by scanning the QR code; encrypted typing works (user-reported)
- Merged `phase-4-security` into `main`

### Next
- Phase 4b: connection reliability

---

## 2026-11-17 — Phase 4a: pairing + encryption (branch `phase-4-security`)

### Built
- Shared: `PairingPayload` (QR URL `phonekeys://pair?v=1&mac=…&k=…`, random 256-bit key), `SecureTransport` (TLS 1.2 PSK, AES-256/128-GCM), `PairingKeyStore` (Keychain)
- 8 new tests (42 total, all passing), including real loopback TLS tests: right key connects and delivers data; wrong key rejected; plaintext client's bytes never delivered
- Mac: no listener until paired; menu "Pair iPhone…" shows a QR window (hidden once the phone connects); "Forget iPhone"; status shows 🔒
- Mac: connections must finish the TLS handshake before they replace the active phone (closes a kick-off hole in the Phase 2 "newest wins" rule)
- iPhone: pairing screen with VisionKit QR scanner; connects only to the paired Mac by name; "Unpair" in the status menu; "Pair again" button when rejected
- iPhone: 5 s handshake timeout. On a key mismatch Network.framework silently retries other addresses instead of failing, so the app never saw an error and stayed on "Connecting…"
- DEBUG-only `--test-psk` launch argument (both apps) for automated tests; never touches the Keychain
- Verified end to end (Mac app + Simulator): right key → `authenticated` + `hello`; `nc` attacker → rejected (`bad protocol version`) while the phone stayed connected; wrong key → rejected (`bad MAC`) and the UI shows "Pair again"

### Plan added
- Phase 4 split into 4a (security), then reliability, accessory bar, latency + launch at login

### Plan removed
- **6-digit pairing code:** replaced by QR. A short code used directly as a key can be brute-forced offline by anyone who records the handshake; doing it safely needs a PAKE protocol.

### Decisions
- TLS 1.2 PSK cipher suites (PSK suites don't exist in TLS 1.3 in Network.framework)
- Pairing a new phone rotates the key, which unpairs the old phone
- Pairing state on iPhone: key in Keychain (`AfterFirstUnlockThisDeviceOnly`), Mac name in UserDefaults

### Next
- Pair the real iPhone, then Phase 4b (connection reliability)

---

## 2026-11-17 — Phase 3 complete

### Built
- Real iPhone typing verified in VS Code, Chrome, Notes, and Telegram (user-reported)
- Test matrix updated; Terminal still untested
- Merged `phase-3-iphone` into `main`

### Next
- Plan and start Phase 4 (polish & reliability)

---

## 2026-11-17 — Phase 3: iPhone live typing (branch `phase-3-iphone`)

### Built
- `TextMirror` in the shared package: tracks the Mac's text and caret (in Characters); on each phone change computes a minimal common-prefix/suffix diff, using the text view's replaced range only to disambiguate (e.g. typing "a" inside "aa")
- 13 new tests (34 total, all passing), including a randomized test of 200 × 30 edits with Persian, emoji, ZWNJ, and newlines checked against a simulated Mac text field
- iOS `MacLink`: NWBrowser (Bonjour, peer-to-peer) + NWConnection (`noDelay`), hello on connect, 1 s retry, detects Mac closing the connection, remembers the selected Mac
- iOS `MirrorTextView`: UITextView wrapper; sends caret + edit messages; ignores marked text until committed; phone selections are not mirrored
- iOS UI: status bar (green/orange/red dot, Mac name, Mac picker menu), Clear button
- Verified in Simulator (headless): app discovers the Mac, connects, Mac logs `hello from iPhone 17 Pro`
- Installed on the iPhone with `devicectl`

### Decisions
- Units are Characters (grapheme clusters), matching one Backspace / one arrow key on the Mac
- On every new connection the phone buffer is cleared, since the Mac's state is unknown
- Simulator end-to-end typing is avoided: the Mac would inject keys into the Simulator and loop back

### Next
- Manual typing test on the iPhone, then fill in the Phase 1 test matrix with real phone typing

---

## 2026-11-17 — Phase 2 complete

### Built
- Manual network test passed: `nc` → Mac agent → TextEdit (`سلام from the network 👋`)
- Merged `phase-2-networking` into `main`

### Next
- Phase 3: iPhone app with live typing

---

## 2026-11-17 — Phase 2: Mac networking (branch `phase-2-networking`)

### Built
- `LineFraming` / `LineDecoder` in the shared package: NDJSON framing, handles split chunks (even mid-UTF-8), CRLF, blank lines, invalid lines, and oversized lines (1 MB cap)
- 6 new unit tests (21 total, all passing)
- `AgentServer` (Mac): NWListener on TCP 47800, `noDelay`, peer-to-peer, Bonjour `_phonekeys._tcp` named after the Mac
  - `hello` handshake with protocol version check
  - one connection at a time; a new connection replaces the old one
  - logs connection events via OSLog (`com.rohamabootorabian.phonekeys.mac`); typed text is never logged
- Menu: connection status, start/stop server, icon fills when a phone is connected
- Mac Info.plist: Local Network usage text + Bonjour service
- Verified: Bonjour advertisement seen with `dns-sd`, port listening, hello accepted, invalid line rejected, disconnect handled

### Plan removed
- **Length-prefixed framing:** replaced by NDJSON (one JSON per line). JSON escapes newlines inside strings, so it's equally safe, and it can be tested with plain `nc`.

### Decisions
- Fixed port 47800 (in addition to Bonjour) for easy manual testing
- Security note: until Phase 4 pairing, any device on the same network can type on the Mac. Use "Stop Server" on untrusted networks.

### Next
- Manual `nc` test into TextEdit, then merge and start Phase 3 (iPhone app)

---

## 2026-11-17 — Phase 1 complete

### Built
- Fixed invisible menu bar icon (`keyboard.badge.exclamationmark` is not a real SF Symbol; now `exclamationmark.triangle` until Accessibility is granted)
- All four typing tests passed (user-reported)
- Merged `phase-1-injection` into `main`

### Plan added
- Remaining rows of the test matrix (Notes, VS Code, Chrome, Telegram, Terminal) stay open; re-check them during Phase 3 with real phone typing

### Next
- Phase 2: Mac networking

---

## 2026-11-17 — Phase 1: Mac text injection (branch `phase-1-injection`)

### Built
- `KeystrokePlanner` in the shared package: turns `edit` / `key` / `caret` messages into keystrokes
  - newline → Enter key, tab → Tab key (many apps ignore them as Unicode text)
  - text chunks never split a grapheme (emoji, Persian with diacritics); chunk size configurable
- 11 new unit tests (15 total, all passing)
- Mac `TextInjector`: CGEvent Unicode injection (independent of active input source), virtual key codes for special keys and ⌘ shortcuts, modifiers cleared on text events
- Accessibility permission check (polled) with "Grant Accessibility…" menu item
- "Typing tests" menu with a 3 s countdown: mixed text (chunked / per-char), simulated phone typing with autocorrect, multiline
- `project.yml`: schemes declared explicitly (the MacAgent scheme went missing after Xcode regenerated user schemes)

### Plan added
- Phase 1 test matrix (TextEdit, Notes, VS Code, Chrome, Telegram/WhatsApp, Terminal)

### Decisions
- Keystroke planning is pure Swift in the shared package, so it is unit-tested without the Mac
- Keep both chunked and per-character modes until the test matrix shows which apps need per-character

### Next
- Grant Accessibility, run the test matrix, fix any app-specific issues

---

## 2026-11-17 — Phase 0 complete

### Built
- iOS app confirmed running on the iPhone 16 Pro Max
- Merged `phase-0-setup` into `main`

### Next
- Phase 1: Mac text injection

---

## 2026-11-17 — Phase 0: project setup (branch `phase-0-setup`)

### Built
- `project.yml` (XcodeGen) defining two targets:
  - `MacAgent`: macOS menu bar app (`LSUIElement`, non-sandboxed, hardened runtime)
  - `PhoneKeysApp`: iPhone-only app with Local Network usage text and `_phonekeys._tcp` Bonjour service declared
- `Packages/PhoneKeysShared`: `Message` enum (`hello`, `edit`, `key`, `caret`, `ping`) encoded as JSON with a `type` field, matching the roadmap protocol
- Tests (Swift Testing): round-trip for every message, Persian text, ZWNJ preserved, unknown type rejected (all passing)
- Placeholder UIs: menu bar menu on Mac, status screen on iPhone
- Verified: both apps build; Mac app launches; iOS build signed with Personal Team

### Plan added
- Phase 0 checklist item: "iOS app runs on the iPhone" (pending: phone was not connected)

### Decisions
- XcodeGen generates the Xcode project; `.xcodeproj` is not committed
- Minimum OS: iOS 26 / macOS 26; Swift 6 language mode
- Bundle IDs: `com.rohamabootorabian.phonekeys.mac` and `com.rohamabootorabian.phonekeys.ios`
- Signing: automatic, Personal Team `FMFYU33WPC`

### Next
- Run the iOS app on the iPhone, then merge `phase-0-setup` into `main`
- Start Phase 1 (Mac text injection)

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

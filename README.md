# PhoneKeys

Use your iPhone as a live keyboard for your Mac. Type on the phone, and the text appears instantly on the laptop. Persian and English are both supported.

- **iPhone app** (SwiftUI): captures text edits from the native iOS keyboard
- **Mac agent** (SwiftUI menu bar app): receives edits over the local network and types them with CGEvent

## Build

Requirements: Xcode 27+, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen                     # generates PhoneKeys.xcodeproj from project.yml
open PhoneKeys.xcodeproj
```

- Scheme **MacAgent**: runs the Mac menu bar app
- Scheme **PhoneKeysApp**: select your iPhone as the destination and run

Run `xcodegen` again after adding or removing files, or after editing `project.yml`.

Shared package tests: `cd Packages/PhoneKeysShared && swift test`

## Layout

```
project.yml                  XcodeGen spec (targets, settings, bundle IDs)
MacAgent/                    macOS menu bar app
iOSApp/                      iPhone app
Packages/PhoneKeysShared/    wire protocol types shared by both apps
```

Status: Phase 0 (setup). See [ROADMAP.md](ROADMAP.md) for the plan and [CHANGELOG.md](CHANGELOG.md) for history.

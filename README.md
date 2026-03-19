# Aspect

A macOS menu bar app that tracks your application usage and syncs activity sessions to your calendar. Built as a companion to [Tense](https://tense.app) time tracking.

## Features

- **Activity Tracking** — Monitors active applications and window titles in real-time with automatic idle detection
- **Smart Labeling** — Categorize activities automatically using bundle ID and regex-based rules
- **Calendar Sync** — Sync tracked sessions to Google Calendar and Microsoft Outlook via OAuth2
- **Menu Bar Widget** — Quick glance at today's activity summary and top categories
- **Daily Summaries** — Aggregated daily breakdowns of how you spent your time
- **Sync Rules** — Configure which activities sync, how they appear (full details, busy blocks, or suppressed), and to which calendar

## Requirements

- macOS 14.0 (Sonoma) or later
- Accessibility permission (for window title tracking)
- Calendar permission (for calendar sync)

## Building

Open `Aspect.xcodeproj` in Xcode and build the `Aspect` target.

Alternatively, if you have [XcodeGen](https://github.com/yonaskolb/XcodeGen) installed:

```bash
xcodegen generate
open Aspect.xcodeproj
```

## Setup

1. Launch Aspect — it will appear in your menu bar
2. Grant Accessibility and Calendar permissions when prompted
3. Configure label rules to categorize your activities
4. Connect your Google or Microsoft calendar account
5. Set up sync rules to control what gets synced

## Tech Stack

- Swift 6 with strict concurrency
- SwiftUI + SwiftData
- OAuth2 authentication with Keychain storage

## License

[MIT](LICENSE)

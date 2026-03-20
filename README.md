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

### Building a DMG

Before your first build, set up the signing certificate (one-time):

```bash
./scripts/setup-signing.sh
```

Then build the distributable DMG:

```bash
./scripts/create-dmg.sh
```

The output DMG will be at `build/Aspect.dmg`.

## Configuration

### Google OAuth

> **Note:** The Google OAuth app is currently in Testing publishing status. Only explicitly added test users (up to 100) can authenticate. Add users under **OAuth consent screen > Test users** in Google Cloud Console.

1. Go to [Google Cloud Console](https://console.cloud.google.com/) and create a project.
2. Enable the Google Calendar API.
3. Create an OAuth 2.0 client ID — choose **Desktop app** as the application type. No callback URI registration is needed; Google handles the loopback redirect automatically for desktop apps.
4. Create `scripts/.env` with your credentials:

```bash
GOOGLE_CLIENT_ID=your-client-id.apps.googleusercontent.com
GOOGLE_CLIENT_SECRET=your-client-secret
```

5. The script runs automatically before each build. To regenerate manually without rebuilding:

```bash
./scripts/generate-xcconfig.sh
```

### Microsoft OAuth

Microsoft credentials are not currently wired through the xcconfig pipeline. To enable Microsoft calendar sync, fill in `microsoftClientID`, `microsoftTenantID`, and `microsoftClientSecret` directly in `MacDesktopHelper/CalendarSync/OAuthConfig.swift`. Microsoft OAuth uses the custom URI scheme `aspect://oauth/callback`. This is optional — Google Calendar works without it.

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

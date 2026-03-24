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

1. Go to [Azure Portal](https://portal.azure.com/) → **App registrations** → **New registration**.
2. Set a name (e.g. "Aspect") and choose **Accounts in this organizational directory only** (single tenant) or **any organizational directory** depending on your needs.
3. Under **Authentication** → **Add a platform** → **Mobile and desktop applications**, add the redirect URI: `aspect://oauth/callback`
4. Copy the **Application (client) ID** from the app's **Overview** page — this is your `MICROSOFT_CLIENT_ID`.
5. Copy the **Directory (tenant) ID** from the same page — this is your `MICROSOFT_TENANT_ID`.
6. Under **API permissions**, add **Microsoft Graph** → **Delegated permissions**: `Calendars.ReadWrite` and `User.Read`.
7. Add your credentials to `scripts/.env`:

```bash
MICROSOFT_CLIENT_ID=your-application-client-id
MICROSOFT_TENANT_ID=your-directory-tenant-id
```

8. The build script picks these up automatically alongside the Google credentials.

This is optional — Google Calendar works without it.

## Testing

Run the full test suite with `Cmd+U` in Xcode, or from the command line:

```bash
xcodebuild test -scheme Aspect -destination 'platform=macOS'
```

The test suite covers:

- **Models** — `ActivitySession`, `LabelRule`, `DailySummary`, `SyncRule`, `CalendarAccount`, `SyncedEventRecord`, `SyncAuditEntry`
- **Activity Tracking** — `LabelManager`, `WindowObserver`, `IdleDetector`, `DailySummaryGenerator`
- **Calendar Sync** — `EventFingerprinter`, `OAuthCoordinator`
- **Services** — `NetworkService`, `KeychainService`
- **Extensions** — `Date+Display`
- **UI Tests** — Basic app launch and navigation

Tests use an in-memory SwiftData container (`TestContainer`) and mock networking (`MockURLProtocol`) — no real API calls or credentials required.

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

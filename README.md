# Mumchit Mumchit

An iOS app that makes you pause for 90 seconds before placing a stock order and look back at your trading impulse and your original plan. The name is Korean for "hesitating", and the app's interface is in Korean.

<p>
  <img src="docs/screenshots/home-start-button.png" width="240" alt="Home screen: a large round red button that starts a break, with buttons for market status and past breaks below it">
  <img src="docs/screenshots/break-timer.png" width="240" alt="Break screen: 49 seconds left on the timer, with buttons to add 30 seconds, record your state of mind, or end the break">
  <img src="docs/screenshots/checkout-decision.png" width="240" alt="Checkout screen: impulse score going from 8 to 3, a question about the pre-market plan, and buttons to proceed with the order or hold off for today">
</p>

Screenshots were taken in the iOS simulator with sample answers.

## Status

In preparation for release and not on the App Store yet. Family Controls, which the app blocking feature uses, requires Apple's approval of the distribution entitlement before the app can be distributed through the App Store and TestFlight. Built with AI coding agents.

## The problem

Right after seeing a sharp rise or fall, it is easy to place an order you had not planned. This app does not prohibit orders or recommend stocks. It makes you pause first, then asks about the reason for the impulse, how strong it is, the order you were about to place, and whether it was in your pre-market plan. You then choose either "Proceed with the order" or "Hold off for today" yourself.

## How it works

- **90-second break**: tapping the button on the home screen starts the break immediately, with no questions. You can extend it by 30 seconds at a time while it runs. You can record your state of mind while the timer runs, but the checkout screen, where you review your plan and decide, opens only after the timer ends. You can also end the break partway through.
- **Clock-based timer**: the app stores the scheduled end time and calculates the time remaining. The timer carries on if you leave or quit the app and come back, and a Live Activity shows the time remaining on the Lock Screen and Dynamic Island.
- **Only time actually viewed is recorded**: the app separates whether the timer finished from how long you had the app on screen. Time in the background is not added, and the session is marked as a partial record.
- **Stored on the device**: answers and decisions are stored on the device with SwiftData, and the in-progress state and the selection of apps to block with UserDefaults. The only request the app sends to a server is a market information lookup (GET), which does not contain your answers.
- **App blocking (optional)**: if you grant Screen Time permission, the apps, categories, and websites you choose are blocked during the break.
- **Quick access**: start a break from a widget, a Control Center control (iOS 18 or later), Siri, or Shortcuts.
- **Market board**: a Python server organizes responses from the Toss Securities Open API and delivers market session status, indices, exchange rates, investor flows, top stocks by trading value, and more. API keys are kept only in server environment variables. The server caches responses and, if authentication is rejected, does not retry for at least 5 minutes.

## Folder structure

```text
MumchitMumchit/              iOS app (App, Core, Data, Features, Resources)
MumchitMumchitLiveActivity/  Widget, Control Center control, Live Activity
MumchitMumchitTests/, MumchitMumchitUITests/  App unit tests and UI tests
Config/, project.yml         Market server address settings, XcodeGen project definition
server.py                    Market information server (local runs use only the standard library)
market_events.json           US CPI and FOMC schedule (public schedules from the US Bureau of Labor Statistics and the Federal Reserve)
tests/                       Server tests
Dockerfile, fly.toml         Example production container and deployment configuration
```

## Running it

### App

You need a version of Xcode that includes the iOS 26.4 SDK or later. The app's minimum supported version is iOS 17.

1. Open `MumchitMumchit.xcodeproj` and run the `MumchitMumchit` scheme in an iPhone simulator. If you edited `project.yml`, regenerate the project with `xcodegen generate`.
2. On a physical iPhone, change the development team and bundle ID to your own. To connect to a local server, copy `Config/Local.xcconfig.example` to `Config/Local.xcconfig` and enter your Mac's host name. Run the server with `MUMCHIT_HOST=0.0.0.0` only on a network you trust.
3. To use the market board in a Release build, replace the example address in `Config/Release.xcconfig` with the address of your deployed server.

Breaks and records work without the server.

### Server

You need Python 3.11 or later and your own `TOSS_CLIENT_ID` and `TOSS_CLIENT_SECRET` issued for the Toss Securities Open API.

```bash
cp .env.example .env        # enter the two values you were issued
set -a; source .env; set +a
python3 server.py           # http://127.0.0.1:4173/api/market-monitor
```

Run the server tests with `python3 -m unittest discover -s tests -v`. They use fake responses, so no keys are needed. The app name in `fly.toml` is an example value.

## Limitations

- This is not investment advice and does not guarantee profits or protection from losses. The market board is for reference only, and its data may be delayed or partly missing.
- Article 5 of the [Toss Securities Open API terms](https://home.tossinvest.com/ko/terms/v2?id=752) (in Korean; amended August 12, 2026) stipulates that market data may be used only for your own trading and may not be provided to third parties. To offer the market board to multiple users, you must separately secure the right to provide market data.
- The server code in this repository has no user authentication, only request rate limiting. You must add authentication before exposing it to the internet.
- 7 of 46 server tests currently fail. They are the tests that check request counts and responses for optional items.
- App blocking has to be checked on a physical iPhone. If the timer ends while the app is in the background, blocking is lifted when you reopen the app.
- The economic calendar is not collected automatically and only runs through December 2026.

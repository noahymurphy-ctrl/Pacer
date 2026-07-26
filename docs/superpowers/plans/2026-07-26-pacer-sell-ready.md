# Pacer Sell-Ready Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Take Pacer from a personal, single-user Mac app to a polished, legally compliant, directly-sold product for data-driven runners, per `docs/superpowers/specs/2026-07-26-sell-ready-design.md`.

**Architecture:** No platform change — stays a native SwiftUI/AppKit macOS app (Swift Package Manager, `Package.swift`). Phase 1 fixes concrete bugs and does a polish pass on the existing single-user app. Phase 2 replaces the BeamBoard-borrowed Strava token with Pacer's own OAuth app (loopback-server redirect flow, since Strava requires a registered callback domain and a Mac app has no https endpoint of its own), adds a first-launch onboarding flow, gates full functionality behind a Gumroad-verified one-time-purchase license key, and adds the legal/compliance surface needed to sell direct.

**Tech Stack:** Swift 6 / SwiftUI / AppKit, Swift Package Manager, Strava API v3 (OAuth2), Gumroad License Verification API, Network framework (`NWListener`) for the local OAuth redirect.

## Global Constraints

- macOS 15 minimum (`Package.swift` platforms) — do not use APIs newer than macOS 15.
- Swift language mode `.v5` on both targets (`Package.swift` swiftSettings) — do not introduce Swift 6 strict-concurrency-only syntax that breaks this mode.
- Follow the existing "Carbide" design system in `Theme.swift` (monochrome, `Theme.track`/`Theme.gold`/`Theme.chalk` color roles, `TrackCard`/`CarbideScrollView`/`.reveal()`/`.hoverLift()` components) — new UI must reuse these, not introduce new styling primitives.
- No new external package dependencies — everything in this plan (OAuth loopback server, license check, JSON) is achievable with Foundation/Network/AppKit already available. Do not add a Package.swift dependency without flagging it back to the user first.
- All Strava/Health data continues to live only in `~/Library/Application Support/Pacer/` (or app-group container for widgets) and never leaves the machine except for the direct calls to the Strava API itself — this is already promised in Settings' "About" copy and must remain true.
- This project has no existing test target (`Package.swift` defines only two `executableTarget`s, no `testTarget`, and `find` for `*Test*` returns nothing). Follow that established pattern for Phase 1's UI/visual fixes: verification is "build, run, observe" using the exact commands given in each task, not XCTest. Phase 2 introduces one new `testTarget` (Task 6 sets it up) specifically for the new non-UI logic (OAuth token parsing, license verification) — do not add SwiftUI view tests to it.

---

## Phase 1 — Bug fixes & polish

### Task 1: Fix Records tab content clipping

**Files:**
- Modify: `Sources/Pacer/RecordsView.swift:18-25`

**Interfaces:**
- No new public interfaces — internal layout fix only.

The year/highlights row is pinned to a hardcoded `height: 240` and then `.clipped()`, so `yearCard`/`highlightsCard` content taller than 240pt (long highlight labels, larger system text size, a narrower window forcing more line wraps) gets visibly cut off. The `careerCard` directly above it already solves the same "don't let a GeometryReader sibling squeeze me" problem correctly via `.fixedSize(horizontal: false, vertical: true)` (see line 19) instead of a hard clip — apply the same fix here instead of the height cap.

- [ ] **Step 1: Reproduce the bug**

Run: `cd ~/Developer/Pacer && swift build && open Pacer.app` (or run `.build/debug/Pacer` directly), navigate to the Records tab, and resize the window shorter/narrower, or use System Settings → Accessibility → Display → larger text, to confirm the year/highlights row visibly truncates content instead of showing it in full.

- [ ] **Step 2: Fix the layout**

Replace in `Sources/Pacer/RecordsView.swift`:

```swift
            HStack(alignment: .top, spacing: Theme.gap) {
                yearCard(a).hoverLift().reveal(2).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                highlightsCard(a).hoverLift().reveal(2).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 240)
            .clipped()
```

with:

```swift
            HStack(alignment: .top, spacing: Theme.gap) {
                yearCard(a).hoverLift().reveal(2).frame(maxWidth: .infinity, alignment: .topLeading)
                highlightsCard(a).hoverLift().reveal(2).frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .fixedSize(horizontal: false, vertical: true)
```

- [ ] **Step 3: Rebuild and verify**

Run: `swift build`
Expected: builds clean. Re-open the Records tab at the same shrunk window size / larger text setting from Step 1 and confirm the year/highlights row now shows its full content with no visible truncation, and the rest of the page (monthly chart, record board) still lays out without overlap.

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer/RecordsView.swift
git commit -m "fix: stop clipping Records year/highlights row, size to content instead"
```

---

### Task 2: Remove the share function

**Files:**
- Delete: `Sources/Pacer/ShareCard.swift`
- Modify: `Sources/Pacer/DashboardView.swift:20-39`
- Modify: `Sources/Pacer/ActivitiesView.swift:175-189`

**Interfaces:**
- Removes `ShareButton`, `ShareCard`, `RunCardContent`, `WeekCardContent`, `RouteSilhouette`, `CardScaffold` — confirm no other file references them before deleting (Step 1).

- [ ] **Step 1: Confirm nothing else depends on ShareCard.swift**

Run: `cd ~/Developer/Pacer && grep -rn "ShareButton\|ShareCard\b" Sources/`
Expected: only the three call sites already known — `DashboardView.swift` (This Week card `trailing:`), `ActivitiesView.swift` (per-activity row), and the declarations inside `ShareCard.swift` itself. If anything else turns up, note it and adjust Steps 2-3 to remove that reference too before deleting the file.

- [ ] **Step 2: Remove the Dashboard share button**

In `Sources/Pacer/DashboardView.swift`, the "This Week" card currently uses the `TrackCard(title:accessory:content:trailing:)` initializer solely to place a `ShareButton` in `trailing:`. Replace:

```swift
                TrackCard(title: "This Week", accessory: weekRange) {
                    OvalGauge(miles: week.runMiles, goal: store.weeklyGoalMiles,
                              ghostMiles: lastWeekMilesToDate)
                    HStack(spacing: 0) {
                        StatBlock(value: "\(week.runCount)", label: "Runs")
                        StatBlock(value: Fmt.duration(week.seconds), label: "Time")
                        StatBlock(value: "\(week.elevationFeet)", label: "Climb · ft")
                        StatBlock(value: "\(a.weekStreak)", label: "Week Streak", color: Theme.gold)
                    }
                    .padding(.top, 4)
                } trailing: {
                    ShareButton(filename: "Pacer - Week of \(Fmt.shortDay.string(from: week.weekStart))",
                                previewTitle: "This Week",
                                makeImage: { ShareCard.image(forWeek: week, goalMiles: store.weeklyGoalMiles, weekStreak: a.weekStreak) })
                        .id(week.weekStart)
                        .padding(.leading, 10)
                }
```

with:

```swift
                TrackCard(title: "This Week", accessory: weekRange) {
                    OvalGauge(miles: week.runMiles, goal: store.weeklyGoalMiles,
                              ghostMiles: lastWeekMilesToDate)
                    HStack(spacing: 0) {
                        StatBlock(value: "\(week.runCount)", label: "Runs")
                        StatBlock(value: Fmt.duration(week.seconds), label: "Time")
                        StatBlock(value: "\(week.elevationFeet)", label: "Climb · ft")
                        StatBlock(value: "\(a.weekStreak)", label: "Week Streak", color: Theme.gold)
                    }
                    .padding(.top, 4)
                }
```

(This now uses `TrackCard`'s other initializer, `init(title:accessory:content:)` where `Trailing == EmptyView`, already defined in `Theme.swift:321-327` — no changes needed there.)

- [ ] **Step 3: Remove the Activities row share button**

In `Sources/Pacer/ActivitiesView.swift`, delete lines 184-187:

```swift
                        ShareButton(filename: "Pacer - \(activity.name)",
                                    previewTitle: activity.name,
                                    makeImage: { ShareCard.image(for: activity) })
                            .id(activity.id)
```

Leave the surrounding `VStack(alignment: .trailing, spacing: 8) { if activity.prCount > 0 { ... } }` in place — it degrades gracefully to showing just the PR badge (or nothing, for a run with no PRs), which is already how it behaves today when `prCount == 0`.

- [ ] **Step 4: Delete the ShareCard file**

Run: `rm Sources/Pacer/ShareCard.swift`

- [ ] **Step 5: Rebuild and verify**

Run: `swift build`
Expected: builds clean with no unresolved references to `ShareButton`/`ShareCard`. Run the app, confirm the Dashboard "This Week" card and every row on the Activities tab no longer show a Share button, and nothing else in that region of either page looks misaligned now that the trailing/trailing-column space is gone.

- [ ] **Step 6: Commit**

```bash
git add -A Sources/Pacer/ShareCard.swift Sources/Pacer/DashboardView.swift Sources/Pacer/ActivitiesView.swift
git commit -m "remove: delete share-to-image feature (ShareCard, ShareButton, all call sites)"
```

---

### Task 3: Remove "shares BeamBoard's link" wording from Settings

**Files:**
- Modify: `Sources/Pacer/PacerApp.swift:279`

**Interfaces:**
- No interface change — copy-only fix. (Task 6 in Phase 2 replaces the underlying Strava connection mechanism and will touch this same area again; this task is a quick, independently-shippable copy fix so the visible BeamBoard mention is gone immediately rather than waiting on the larger OAuth rewrite.)

- [ ] **Step 1: Fix the copy**

In `Sources/Pacer/PacerApp.swift`, replace:

```swift
                            Text(StravaSync.isConnected ? "Connected — shares BeamBoard's link" : "Not connected")
```

with:

```swift
                            Text(StravaSync.isConnected ? "Connected" : "Not connected")
```

- [ ] **Step 2: Rebuild and verify**

Run: `swift build`
Expected: builds clean. Open Settings and confirm the Strava card now reads simply "Connected" (or "Not connected"), with no mention of BeamBoard anywhere on screen.

- [ ] **Step 3: Commit**

```bash
git add Sources/Pacer/PacerApp.swift
git commit -m "fix: remove BeamBoard mention from Settings Strava status text"
```

---

### Task 4: Fix the oval gauge lap-tracker animation

**Files:**
- Modify: `Sources/Pacer/OvalGauge.swift`

**Interfaces:**
- Adds internal `private struct RunnerDotView: View, Animatable` inside `OvalGauge.swift` — not exposed outside the file.

**Root cause:** `runnerDot(in:)` computes a `CGPoint` from the `animated` state and applies it via `.position(p)`. `.position()`'s `animatableData` is just the raw `(x, y)` pair — when SwiftUI animates a change to `animated`, it interpolates that *position* linearly between its old and new value (a straight line cutting across the infield), rather than re-deriving `p` from `StadiumShape.point(at:)` at each intermediate frame. That's why the dot visually "flies in from the middle" instead of tracing the oval: the *fill* (`trimmedPath`) animates correctly because `Shape.trimmedPath` is itself `Animatable` and gets re-rasterized at each interpolated trim value, but the dot's `.position()` does not get that same re-derivation.

The fix: make the dot a small `Animatable` view whose `animatableData` is the same `Double` driving the lap math, so SwiftUI calls its `body` fresh — recomputing the real point on the path — at every interpolated frame, exactly like it already does for the trimmed arc.

- [ ] **Step 1: Reproduce the bug**

Run: `swift build && open Pacer.app`, go to the Dashboard tab (or reload it, e.g. by switching to another tab and back), and watch the runner dot on first appearance: it currently visibly cuts a straight diagonal line across the track's infield toward its resting position instead of tracing the oval's edge.

- [ ] **Step 2: Extract the runner dot into an `Animatable` view**

In `Sources/Pacer/OvalGauge.swift`, replace the `runnerDot(in:)` method:

```swift
    @ViewBuilder
    private func runnerDot(in rect: CGRect) -> some View {
        let t = animated.truncatingRemainder(dividingBy: 1)
        let effectiveT = (animated > 0 && t == 0) ? 1.0 : t
        let p = StadiumShape.point(at: effectiveT, in: currentLaneRect(in: rect))
        ZStack {
            Circle().fill(Theme.track.opacity(0.35)).frame(width: 18, height: 18)
            Circle().fill(Theme.chalk).frame(width: 9, height: 9)
        }
        .position(p)
        .shadow(color: Theme.track, radius: 5)
    }
```

with a call to a new `Animatable` view, replacing every call site of `runnerDot(in: rect)` (there is exactly one, in `body`) with `RunnerDotView(animated: animated, rect: rect)`, and adding this new type at the bottom of the file (outside `OvalGauge`, alongside `StadiumShape`):

```swift
/// The runner dot, split out as its own `Animatable` view so SwiftUI
/// recomputes `StadiumShape.point(at:)` at every interpolated animation
/// frame instead of linearly interpolating the dot's raw (x, y) position
/// (which would cut a straight line across the infield instead of tracing
/// the oval — the bug this view exists to avoid).
private struct RunnerDotView: View, Animatable {
    var animated: Double
    var rect: CGRect

    var animatableData: Double {
        get { animated }
        set { animated = newValue }
    }

    var body: some View {
        ZStack {
            Circle().fill(Theme.track.opacity(0.35)).frame(width: 18, height: 18)
            Circle().fill(Theme.chalk).frame(width: 9, height: 9)
        }
        .position(point)
        .shadow(color: Theme.track, radius: 5)
    }

    private var lapsCompleted: Int {
        guard animated > 0 else { return 0 }
        return Int(animated)
    }

    private var laneRect: CGRect {
        let lane = min(3, lapsCompleted)
        return rect.insetBy(dx: CGFloat(lane) * 11, dy: CGFloat(lane) * 11)
    }

    private var point: CGPoint {
        let t = animated.truncatingRemainder(dividingBy: 1)
        let effectiveT = (animated > 0 && t == 0) ? 1.0 : t
        return StadiumShape.point(at: effectiveT, in: laneRect)
    }
}
```

- [ ] **Step 3: Update the call site**

In `OvalGauge.body`, replace:

```swift
                    // Runner dot, on that same lane.
                    runnerDot(in: rect)
```

with:

```swift
                    // Runner dot, on that same lane.
                    RunnerDotView(animated: animated, rect: rect)
```

- [ ] **Step 4: Rebuild and verify**

Run: `swift build`
Expected: builds clean. Reload the Dashboard and confirm the runner dot now visibly traces along the oval's edge (following the same curve as the gold trimmed-arc fill) from the start line, rather than cutting a straight line across the middle. Also check a multi-lap goal (temporarily lower Settings → Weekly Goal so `miles > goal`, e.g. set the goal below current week's mileage) to confirm the dot still transitions cleanly at each lap boundary.

- [ ] **Step 5: Commit**

```bash
git add Sources/Pacer/OvalGauge.swift
git commit -m "fix: runner dot traces the oval path during animation instead of jumping in a straight line"
```

---

### Task 5: General polish pass

**Files:**
- Modify: any file identified by the checklist below (list actual findings and file:line references as you go; do not batch unrelated fixes into other tasks' commits).

**Interfaces:** N/A — review-and-fix task, no new interfaces.

This is a bounded review pass, not open-ended: work through each item below on every one of the 8 pages (`Dashboard`, `Activities`, `Trends`, `Records`, `PR Wall`, `Health`, `Deep Dive`, `Settings`), fix anything found, and note what you fixed (or confirm nothing was found) for each item.

- [ ] **Step 1: Build and launch**

Run: `swift build && open Pacer.app`

- [ ] **Step 2: Spacing/sizing consistency pass**

Visit every page listed above at the app's default launch size (maximized to visible screen frame, per `PacerAppDelegate`) and again resized to roughly 1100×760 (near `WindowGroup`'s `minWidth: 1060, minHeight: 720` floor). On each: confirm card spacing matches `Theme.gap` throughout, no card touches the window edge without the standard 20pt page padding from `.pacerPage`, and no text or control visibly overlaps another. Fix any violations found using the existing `Theme` constants (do not introduce new spacing values).

- [ ] **Step 3: Animation/hover glitch pass**

On each page, hover over every card (`.hoverLift()` should lift smoothly) and reload each page (switch tabs away and back) to confirm `.reveal()` staggers play cleanly with no flicker, no card appearing before its predecessor, and no permanently-invisible content (a `.reveal()` that never resolves to full opacity). Fix any found.

- [ ] **Step 4: Dead-end / unstyled state pass**

For each page, find and trigger its empty/loading/error states where possible: Records with zero PRs (`prs.isEmpty` in `RecordsView.recordBoard`), Health tab before any import, Activities/Trends before any Strava sync, Deep Dive with no chip-strip selection, Settings while a sync is in progress and immediately after a failed sync. Confirm each shows a styled message consistent with the Carbide system (matching the existing "Records appear once runs are synced." pattern) rather than a blank area, raw system-default text, or a stuck spinner. Fix any that show unstyled or blank content instead of a real empty-state message.

- [ ] **Step 5: Record findings in the commit message**

Because this task's changes vary by what's found, do not write a single generic commit — for each concrete fix made in Steps 2-4, stage and commit it individually with a message describing exactly what was wrong and fixed (e.g. `fix: add styled empty state to Deep Dive when no chip selected`). If a step finds nothing to fix, note that in the plan checklist comment (no commit needed for that step).

---

## Phase 2 — Multi-user architecture, compliance, sell-readiness

### Task 6: Pacer's own Strava OAuth connect flow

**Manual prerequisite (cannot be done by an engineer without Noah's Strava account):** Noah must create a new Strava API application at https://www.strava.com/settings/api (separate from BeamBoard's), with "Authorization Callback Domain" set to `localhost` (Strava's OAuth requires this to match the redirect URI's host — a loopback HTTP redirect, described below, is the standard way a native Mac app completes OAuth without owning a public HTTPS domain). Noah supplies the resulting `client_id`/`client_secret` before this task's UI can be used end-to-end; implementation and build can proceed without them by using placeholder values in a local, gitignored config during development.

**Files:**
- Create: `Sources/Pacer/StravaOAuth.swift` (new OAuth connect flow: authorize-URL construction, ephemeral loopback listener, code-for-token exchange)
- Modify: `Sources/Pacer/StravaSync.swift` (read the token from Pacer's own storage instead of BeamBoard's file; keep all existing sync/parsing logic unchanged)
- Modify: `Sources/Pacer/PacerApp.swift:276-295` (Settings "Strava" card gets a real "Connect with Strava" button when disconnected)
- Modify: `Package.swift` (add a `testTarget` for the new non-UI OAuth logic, per this plan's Global Constraints)
- Test: `Tests/PacerTests/StravaOAuthTests.swift`

**Interfaces:**
- Produces: `StravaOAuth.authorizeURL(clientID:redirectPort:) -> URL`, `StravaOAuth.parseCallback(url: URL, expectedState: String) -> String?` (returns the `code` param or nil if state doesn't match/missing), `StravaOAuth.exchangeCodeForToken(code:clientID:clientSecret:) async throws -> StravaSync.Auth` (reuses the existing `StravaSync.Auth` Codable struct — same shape as BeamBoard's file, so `StravaSync`'s existing `accessToken()`/refresh logic needs no changes beyond where it reads the file from).
- Consumes (from Task 3 / existing code): `StravaSync.Auth` struct (`StravaSync.swift:7-11`).

- [ ] **Step 1: Add the test target**

In `Package.swift`, add a `testTarget` alongside the two existing `executableTarget`s:

```swift
        .testTarget(
            name: "PacerTests",
            dependencies: ["Pacer"],
            path: "Tests/PacerTests"
        ),
```

- [ ] **Step 2: Write the failing test for callback parsing**

Create `Tests/PacerTests/StravaOAuthTests.swift`:

```swift
import XCTest
@testable import Pacer

final class StravaOAuthTests: XCTestCase {
    func testParseCallbackExtractsCodeWhenStateMatches() {
        let url = URL(string: "http://localhost:51826/callback?state=abc123&code=xyz")!
        XCTAssertEqual(StravaOAuth.parseCallback(url: url, expectedState: "abc123"), "xyz")
    }

    func testParseCallbackRejectsMismatchedState() {
        let url = URL(string: "http://localhost:51826/callback?state=wrong&code=xyz")!
        XCTAssertNil(StravaOAuth.parseCallback(url: url, expectedState: "abc123"))
    }

    func testParseCallbackHandlesUserDeniedAccess() {
        let url = URL(string: "http://localhost:51826/callback?state=abc123&error=access_denied")!
        XCTAssertNil(StravaOAuth.parseCallback(url: url, expectedState: "abc123"))
    }

    func testAuthorizeURLIncludesRequiredScopesAndRedirect() {
        let url = StravaOAuth.authorizeURL(clientID: "999", redirectPort: 51826, state: "abc123")
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        let query = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(query["client_id"], "999")
        XCTAssertEqual(query["redirect_uri"], "http://localhost:51826/callback")
        XCTAssertEqual(query["response_type"], "code")
        XCTAssertEqual(query["scope"], "read,activity:read_all")
        XCTAssertEqual(query["state"], "abc123")
    }
}
```

- [ ] **Step 3: Run the tests to verify they fail**

Run: `swift test --filter StravaOAuthTests`
Expected: FAIL — `StravaOAuth` does not exist yet.

- [ ] **Step 4: Implement `StravaOAuth`**

Create `Sources/Pacer/StravaOAuth.swift`:

```swift
import Foundation
import Network
import AppKit

/// Pacer's own Strava connection flow — replaces the old approach of
/// reusing BeamBoard's saved refresh token. Strava's OAuth requires the
/// redirect URI's host to match a registered "Authorization Callback
/// Domain"; since Pacer is a Mac app with no HTTPS endpoint of its own,
/// it stands up a short-lived loopback HTTP listener on localhost, opens
/// the system browser to Strava's authorize page, and captures the
/// resulting `code` when Strava redirects back to that local listener.
enum StravaOAuth {
    static func authorizeURL(clientID: String, redirectPort: UInt16, state: String) -> URL {
        var comps = URLComponents(string: "https://www.strava.com/oauth/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: "http://localhost:\(redirectPort)/callback"),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "read,activity:read_all"),
            URLQueryItem(name: "state", value: state),
        ]
        return comps.url!
    }

    /// Returns the `code` if the callback URL's `state` matches what we
    /// sent, and there's no `error` param (e.g. the user denied access).
    static func parseCallback(url: URL, expectedState: String) -> String? {
        guard let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = comps.queryItems else { return nil }
        let params = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
        guard params["error"] == nil,
              params["state"] == expectedState,
              let code = params["code"] else { return nil }
        return code
    }

    static func exchangeCodeForToken(code: String, clientID: String, clientSecret: String) async throws -> StravaSync.Auth {
        var req = URLRequest(url: URL(string: "https://www.strava.com/oauth/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = [
            "client_id=\(clientID)",
            "client_secret=\(clientSecret)",
            "code=\(code)",
            "grant_type=authorization_code",
        ].joined(separator: "&").data(using: .utf8)

        let (body, resp) = try await URLSession.shared.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
              let refreshToken = json["refresh_token"] as? String else {
            throw StravaSync.SyncError.tokenRefreshFailed
        }
        return StravaSync.Auth(client_id: clientID, client_secret: clientSecret, refresh_token: refreshToken)
    }

    /// Runs the full connect flow: opens the browser, listens on localhost
    /// for the redirect, exchanges the code, and returns the resulting
    /// Auth to be saved by the caller. Throws if the user cancels/denies
    /// or if anything on the network side fails.
    @MainActor
    static func connect(clientID: String, clientSecret: String) async throws -> StravaSync.Auth {
        let port: UInt16 = 51826
        let state = UUID().uuidString
        let listener = try NWListener(using: .tcp, on: NWEndpoint.Port(rawValue: port)!)

        NSWorkspace.shared.open(authorizeURL(clientID: clientID, redirectPort: port, state: state))

        let code: String = try await withCheckedThrowingContinuation { continuation in
            var resumed = false
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                    defer {
                        let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\n\r\n<html><body>Connected to Pacer — you can close this tab.</body></html>"
                        connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                            connection.cancel()
                        })
                    }
                    guard !resumed, let data, let requestLine = String(data: data, encoding: .utf8)?.split(separator: "\r\n").first,
                          let path = requestLine.split(separator: " ").dropFirst().first,
                          let url = URL(string: "http://localhost:\(port)" + path) else { return }
                    resumed = true
                    if let code = parseCallback(url: url, expectedState: state) {
                        continuation.resume(returning: code)
                    } else {
                        continuation.resume(throwing: StravaSync.SyncError.tokenRefreshFailed)
                    }
                }
            }
            listener.start(queue: .main)
        }
        listener.cancel()
        return try await exchangeCodeForToken(code: code, clientID: clientID, clientSecret: clientSecret)
    }
}
```

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter StravaOAuthTests`
Expected: PASS on all four tests (`authorizeURL`/`parseCallback` are pure functions and don't need the network/listener path exercised).

- [ ] **Step 6: Point `StravaSync` at Pacer's own token file**

In `Sources/Pacer/StravaSync.swift`, replace:

```swift
    static let authURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/BeamBoard/strava_auth.json")
```

with:

```swift
    static let authURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pacer/strava_auth.json")
```

and update the two user-facing error strings (`SyncError.noAuth`/`.tokenRefreshFailed`) to no longer mention BeamBoard:

```swift
            case .noAuth:
                return "No Strava connection found. Connect Strava from Settings, then sync again."
            case .tokenRefreshFailed:
                return "Strava sign-in expired. Reconnect Strava from Settings."
```

Also update the doc comment at the top of the file (lines 3-5) to describe the new source instead of BeamBoard's file.

- [ ] **Step 7: Wire a "Connect with Strava" button into Settings**

In `Sources/Pacer/PacerApp.swift`, replace the `TrackCard(title: "Strava") { ... }` block (lines 276-295) with a version that shows a Connect button when disconnected, and keeps the existing Sync button when connected:

```swift
                TrackCard(title: "Strava") {
                    if StravaSync.isConnected {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Connected")
                                    .font(Theme.body(13, weight: .medium))
                                    .foregroundStyle(Theme.infield)
                                Text(store.syncStatus.isEmpty
                                     ? "Pacer refreshes automatically when data is more than 3 hours old."
                                     : store.syncStatus)
                                    .font(Theme.body(11)).foregroundStyle(Theme.chalkDim)
                            }
                            Spacer()
                            Button(store.syncing ? "Syncing…" : "Sync Now") {
                                Task { await store.sync() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.track)
                            .disabled(store.syncing)
                        }
                    } else {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Not connected")
                                    .font(Theme.body(13, weight: .medium))
                                    .foregroundStyle(Theme.track)
                                Text("Connect your Strava account to sync activities.")
                                    .font(Theme.body(11)).foregroundStyle(Theme.chalkDim)
                            }
                            Spacer()
                            Button("Connect with Strava") {
                                Task { await store.connectStrava() }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.track)
                        }
                    }
                }
```

This calls a new `store.connectStrava()` — add it to `Sources/Pacer/Store.swift` alongside the existing `sync()` method, using the app's registered `client_id`/`client_secret` (supplied by Noah per this task's manual prerequisite; store them as `PacerSecrets.stravaClientID`/`stravaClientSecret` constants in a new gitignored `Sources/Pacer/Secrets.swift` — add `Sources/Pacer/Secrets.swift` to `.gitignore` so real credentials never get committed, and check in a `Secrets.swift.example` template instead):

```swift
    func connectStrava() async {
        do {
            let auth = try await StravaOAuth.connect(clientID: PacerSecrets.stravaClientID, clientSecret: PacerSecrets.stravaClientSecret)
            try JSONEncoder().encode(auth).write(to: StravaSync.authURL)
            await sync()
        } catch {
            syncStatus = "Strava connection failed: \(error.localizedDescription)"
        }
    }
```

- [ ] **Step 8: Rebuild and verify**

Run: `swift build && swift test`
Expected: both succeed. With Noah's real `client_id`/`client_secret` filled into `Secrets.swift` (or a placeholder pair for a dry run of the UI, accepting the token exchange will fail), launch the app on a fresh (or renamed-aside) `~/Library/Application Support/Pacer/` directory, confirm Settings shows "Not connected" with a "Connect with Strava" button, clicking it opens the system browser to Strava's authorize page, and after approving, the app receives the callback and Settings flips to "Connected".

- [ ] **Step 9: Commit**

```bash
git add Sources/Pacer/StravaOAuth.swift Sources/Pacer/StravaSync.swift Sources/Pacer/PacerApp.swift Sources/Pacer/Store.swift Sources/Pacer/Secrets.swift.example Package.swift Tests/ .gitignore
git commit -m "feat: Pacer's own Strava OAuth connect flow, replacing BeamBoard's shared token"
```

---

### Task 7: First-launch onboarding flow

**Files:**
- Create: `Sources/Pacer/OnboardingView.swift`
- Modify: `Sources/Pacer/PacerApp.swift` (`RootView` shows onboarding instead of the normal page rail on first launch)
- Modify: `Sources/Pacer/Store.swift` (add a persisted `hasCompletedOnboarding` flag)

**Interfaces:**
- Consumes: `store.connectStrava()` (Task 6), `store.weeklyGoalMiles` (existing `Store` property, already bound to a `CarbideSlider` in `SettingsView`).
- Produces: `store.hasCompletedOnboarding: Bool` (persisted), `store.completeOnboarding()`.

- [ ] **Step 1: Add the persisted flag to `Store`**

In `Sources/Pacer/Store.swift`, add a `@Published var hasCompletedOnboarding: Bool` backed by `UserDefaults` (matching whatever persistence pattern `weeklyGoalMiles` already uses in that file — read it first to match the exact pattern before adding this), and a method:

```swift
    func completeOnboarding() {
        hasCompletedOnboarding = true
    }
```

- [ ] **Step 2: Build the onboarding view**

Create `Sources/Pacer/OnboardingView.swift` — a 3-step wizard reusing existing Carbide components (`Theme`, `TrackCard`, `CarbideSlider`) rather than introducing new visual styling:

```swift
import SwiftUI

/// First-launch wizard: connect Strava, explain the Health-import drop
/// step, and set a weekly mileage goal — replaces the assumption (true
/// only for Noah's own install) that Strava data and a goal already exist.
struct OnboardingView: View {
    @EnvironmentObject var store: Store
    @State private var step = 0

    var body: some View {
        VStack(spacing: Theme.gap) {
            Text("WELCOME TO PACER")
                .font(Theme.display(28)).tracking(2).foregroundStyle(Theme.chalk)

            Group {
                switch step {
                case 0: connectStep
                case 1: healthImportStep
                default: goalStep
                }
            }
            .frame(maxWidth: 460)

            HStack {
                if step > 0 {
                    Button("Back") { step -= 1 }.buttonStyle(.plain).foregroundStyle(Theme.chalkDim)
                }
                Spacer()
                Button(step < 2 ? "Continue" : "Finish") {
                    if step < 2 { step += 1 } else { store.completeOnboarding() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.track)
            }
            .frame(maxWidth: 460)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.asphalt)
    }

    private var connectStep: some View {
        TrackCard(title: "Connect Strava") {
            Text("Pacer syncs your run and ride history from Strava to build every chart in the app.")
                .font(Theme.body(13)).foregroundStyle(Theme.chalkDim)
            Button(StravaSync.isConnected ? "Connected" : "Connect with Strava") {
                Task { await store.connectStrava() }
            }
            .buttonStyle(.borderedProminent).tint(Theme.track)
            .disabled(StravaSync.isConnected)
        }
    }

    private var healthImportStep: some View {
        TrackCard(title: "Import Health Data") {
            Text("Each morning, drag a Health export (from your iPhone Health-export app) onto the Health tab's drop zone to bring in sleep, HRV, and resting heart rate. You can skip this for now and do it later.")
                .font(Theme.body(13)).foregroundStyle(Theme.chalkDim)
        }
    }

    private var goalStep: some View {
        TrackCard(title: "Weekly Goal") {
            HStack(spacing: 14) {
                CarbideSlider(value: $store.weeklyGoalMiles, range: 5...80, step: 1).frame(maxWidth: 300)
                Text("\(Int(store.weeklyGoalMiles)) mi / week").font(Theme.mono(14)).foregroundStyle(Theme.chalk)
            }
        }
    }
}
```

- [ ] **Step 3: Show onboarding on first launch**

In `Sources/Pacer/PacerApp.swift`, in `RootView.body`, wrap the existing `GeometryReader { ... }` content so onboarding shows instead when `!store.hasCompletedOnboarding`:

```swift
    var body: some View {
        if !store.hasCompletedOnboarding {
            OnboardingView()
                .environmentObject(coach)
        } else {
            GeometryReader { geo in
                // ... existing body unchanged ...
            }
            .environmentObject(coach)
            .onAppear { ... }
            .onOpenURL { ... }
        }
    }
```

(Move the existing `.environmentObject(coach)`, `.onAppear`, and `.onOpenURL` modifiers to only apply to the post-onboarding branch, since the onboarding screen doesn't need the coach or URL-open handling.)

- [ ] **Step 4: Rebuild and verify**

Run: `swift build`
Expected: builds clean. Delete or rename aside `~/Library/Application Support/Pacer/` (simulating a fresh install — back up first if it holds real data you want to keep), launch the app, confirm the onboarding wizard appears instead of the normal dashboard, walk through all 3 steps, click Finish, and confirm the normal app UI now appears and stays that way on subsequent launches.

- [ ] **Step 5: Commit**

```bash
git add Sources/Pacer/OnboardingView.swift Sources/Pacer/PacerApp.swift Sources/Pacer/Store.swift
git commit -m "feat: add first-launch onboarding (connect Strava, health import explainer, weekly goal)"
```

---

### Task 8: License key gate via Gumroad

**Manual prerequisite:** Noah creates the Pacer product on Gumroad and enables license key generation for it (Gumroad → product → Settings → "Generate a unique license key per sale"), and supplies the product's `product_permalink` for use in the verification call.

**Files:**
- Create: `Sources/Pacer/LicenseManager.swift`
- Modify: `Sources/Pacer/PacerApp.swift` (`RootView` gates on license the same way it gates on onboarding)
- Modify: `Sources/Pacer/Secrets.swift` / `Secrets.swift.example` (add `gumroadProductPermalink`)
- Test: `Tests/PacerTests/LicenseManagerTests.swift`

**Interfaces:**
- Produces: `LicenseManager.verify(key: String, permalink: String) async throws -> Bool` (calls Gumroad's `POST https://api.gumroad.com/v2/licenses/verify`), `LicenseManager.isLicensed: Bool` (persisted, `@AppStorage`-backed), `LicenseManager.activate(key: String) async -> Result<Void, LicenseManager.LicenseError>`.

- [ ] **Step 1: Write the failing tests**

Create `Tests/PacerTests/LicenseManagerTests.swift`:

```swift
import XCTest
@testable import Pacer

final class LicenseManagerTests: XCTestCase {
    func testParseVerifyResponseSucceedsWhenSuccessTrue() {
        let json = #"{"success": true, "uses": 1}"#.data(using: .utf8)!
        XCTAssertTrue(try LicenseManager.parseVerifyResponse(json))
    }

    func testParseVerifyResponseFailsWhenSuccessFalse() {
        let json = #"{"success": false, "message": "That license key does not exist"}"#.data(using: .utf8)!
        XCTAssertFalse(try LicenseManager.parseVerifyResponse(json))
    }

    func testParseVerifyResponseThrowsOnGarbage() {
        let json = "not json".data(using: .utf8)!
        XCTAssertThrowsError(try LicenseManager.parseVerifyResponse(json))
    }
}
```

- [ ] **Step 2: Run to verify failure**

Run: `swift test --filter LicenseManagerTests`
Expected: FAIL — `LicenseManager` doesn't exist yet.

- [ ] **Step 3: Implement `LicenseManager`**

Create `Sources/Pacer/LicenseManager.swift`:

```swift
import Foundation
import SwiftUI

/// One-time-purchase license gate, verified against Gumroad's License
/// Verification API. Verified state is cached locally after first success
/// so the app works offline afterward — only activation itself needs
/// network access.
enum LicenseManager {
    enum LicenseError: LocalizedError {
        case invalidKey, networkError

        var errorDescription: String? {
            switch self {
            case .invalidKey: return "That license key wasn't recognized. Check it and try again."
            case .networkError: return "Couldn't reach the license server. Check your connection and try again."
            }
        }
    }

    private static let defaults = UserDefaults.standard
    private static let licensedKey = "PacerLicenseVerified"

    static var isLicensed: Bool {
        get { defaults.bool(forKey: licensedKey) }
        set { defaults.set(newValue, forKey: licensedKey) }
    }

    static func parseVerifyResponse(_ data: Data) throws -> Bool {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LicenseError.networkError
        }
        return (json["success"] as? Bool) ?? false
    }

    @MainActor
    static func activate(key: String, permalink: String) async -> Result<Void, LicenseError> {
        var req = URLRequest(url: URL(string: "https://api.gumroad.com/v2/licenses/verify")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = [
            "product_permalink=\(permalink)",
            "license_key=\(key)",
        ].joined(separator: "&").data(using: .utf8)

        guard let (body, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return .failure(.networkError)
        }
        guard let ok = try? parseVerifyResponse(body), ok else {
            return .failure(.invalidKey)
        }
        isLicensed = true
        return .success(())
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter LicenseManagerTests`
Expected: PASS on all three.

- [ ] **Step 5: Add a license entry screen and gate `RootView`**

In `Sources/Pacer/PacerApp.swift`, add a small view (styled with the same Carbide components as `OnboardingView`) that prompts for a license key and calls `LicenseManager.activate(key:permalink:)`, then gate `RootView.body` on `LicenseManager.isLicensed` the same way Task 7 gated it on `store.hasCompletedOnboarding` — license check first, then onboarding, then the normal app:

```swift
struct LicenseGateView: View {
    @State private var key = ""
    @State private var error: String?
    @State private var verifying = false
    var onLicensed: () -> Void

    var body: some View {
        VStack(spacing: Theme.gap) {
            Text("ENTER YOUR LICENSE KEY").font(Theme.display(22)).tracking(2).foregroundStyle(Theme.chalk)
            TextField("License key", text: $key)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 360)
            if let error {
                Text(error).font(Theme.body(12)).foregroundStyle(Theme.track)
            }
            Button(verifying ? "Verifying…" : "Activate") {
                Task {
                    verifying = true
                    let result = await LicenseManager.activate(key: key, permalink: PacerSecrets.gumroadProductPermalink)
                    verifying = false
                    switch result {
                    case .success: onLicensed()
                    case .failure(let e): error = e.localizedDescription
                    }
                }
            }
            .buttonStyle(.borderedProminent).tint(Theme.track)
            .disabled(verifying || key.isEmpty)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.asphalt)
    }
}
```

and in `RootView.body`:

```swift
    @State private var licensed = LicenseManager.isLicensed

    var body: some View {
        if !licensed {
            LicenseGateView(onLicensed: { licensed = true })
        } else if !store.hasCompletedOnboarding {
            OnboardingView().environmentObject(coach)
        } else {
            GeometryReader { geo in
                // ... existing body unchanged ...
            }
            .environmentObject(coach)
            .onAppear { ... }
            .onOpenURL { ... }
        }
    }
```

- [ ] **Step 6: Rebuild and verify**

Run: `swift build && swift test`
Expected: both succeed. With a real Gumroad test-mode license key (or by temporarily calling `LicenseManager.isLicensed = true` in a debug build to bypass while Noah sets up the real Gumroad product), confirm the license gate appears before onboarding on a fresh install, rejects a garbage key with the "wasn't recognized" message, and accepting a valid key moves on to onboarding and persists across relaunch.

- [ ] **Step 7: Commit**

```bash
git add Sources/Pacer/LicenseManager.swift Sources/Pacer/PacerApp.swift Sources/Pacer/Secrets.swift.example Tests/PacerTests/LicenseManagerTests.swift
git commit -m "feat: gate full app behind a Gumroad-verified one-time-purchase license key"
```

---

### Task 9: Compliance — privacy policy, terms, Strava attribution

**Files:**
- Create: `docs/legal/privacy.md`
- Create: `docs/legal/terms.md`
- Modify: `Sources/Pacer/PacerApp.swift` (`SettingsView`'s "About" card gets links to both, plus required Strava attribution)

**Interfaces:** N/A — content and static UI only.

- [ ] **Step 1: Write the privacy policy**

Create `docs/legal/privacy.md`:

```markdown
# Pacer Privacy Policy

Last updated: 2026-07-26

Pacer is a Mac app that runs entirely on your own computer. This policy
covers the three kinds of data Pacer touches:

**Strava data.** When you connect your Strava account, Pacer requests
read-only access to your activity history (runs, rides, splits, heart
rate) via Strava's official API. This data is downloaded to your Mac and
stored locally at `~/Library/Application Support/Pacer/`. It is never
uploaded anywhere else, and Pacer's developer never sees it — the
connection is directly between your Mac and Strava's servers.

**Apple Health data.** Pacer has no access to HealthKit. Instead, you
manually drag a Health-export file onto Pacer's Health tab. That file is
parsed and stored locally, in the same folder as your Strava data. It
never leaves your machine.

**License and purchase data.** If you buy Pacer, Gumroad (our payment
processor) collects your email and payment details to process the sale
and issue a license key, under Gumroad's own privacy policy. Pacer sends
your license key to Gumroad's servers to verify it's valid; no other
data is sent as part of that check.

**What we don't do.** Pacer has no analytics, no crash reporting service,
and no account system of its own. We don't know who's using the app or
what data is in it.

Questions: contact Noah at the support email listed on the Pacer product
page.
```

- [ ] **Step 2: Write the terms of use**

Create `docs/legal/terms.md`:

```markdown
# Pacer Terms of Use

Last updated: 2026-07-26

By purchasing or using Pacer, you agree to the following:

**Not medical or coaching advice.** Pacer's training load, recovery, and
"Coach" features are generated from formulas and an on-device language
model applied to your Strava/Health data. They are informational only,
are not reviewed by a coach or medical professional, and are not a
substitute for professional medical or athletic advice. Consult a doctor
before beginning or changing a training program, especially if you have
a pre-existing health condition.

**License.** Your purchase grants a personal, non-transferable license
to run Pacer on Macs you own. You may not redistribute, resell, or
reverse-engineer the app.

**No warranty.** Pacer is provided "as is," without warranty of any
kind. Strava's API, Apple's on-device models, and third-party data
sources it depends on may change or become unavailable; the developer
is not liable for resulting loss of functionality or data.

**Limitation of liability.** To the maximum extent permitted by law, the
developer is not liable for any indirect, incidental, or consequential
damages arising from use of Pacer.

**Strava.** Pacer is not endorsed or certified by Strava, Inc. Use of
Strava data is subject to Strava's own API Agreement and Brand
Guidelines in addition to these terms.

**Changes.** These terms may be updated; continued use after an update
means you accept the revised terms.

Questions: contact Noah at the support email listed on the Pacer product
page.
```

- [ ] **Step 3: Add required Strava attribution**

Per Strava's Brand Guidelines, apps built on the Strava API must display
"Powered by Strava" attribution. In `Sources/Pacer/PacerApp.swift`, update the `SettingsView`'s "About" `TrackCard` (lines 297-300) to include it:

```swift
                TrackCard(title: "About") {
                    Text("Pacer — your training buddy. Runs entirely on this Mac: Strava data and Health imports are stored in ~/Library/Application Support/Pacer and never leave the machine.")
                        .font(Theme.body(12)).foregroundStyle(Theme.chalkDim)
                    Text("Powered by Strava")
                        .font(Theme.body(11, weight: .medium)).foregroundStyle(Theme.chalkDim)
                        .padding(.top, 4)
                    HStack(spacing: 16) {
                        Link("Privacy Policy", destination: URL(string: "https://YOUR-PACER-SITE/privacy")!)
                        Link("Terms of Use", destination: URL(string: "https://YOUR-PACER-SITE/terms")!)
                    }
                    .font(Theme.body(11, weight: .medium)).foregroundStyle(Theme.track)
                    .padding(.top, 4)
                }
```

(Replace `YOUR-PACER-SITE` with the real hosted URL once Noah picks where `docs/legal/privacy.md` and `terms.md` are published — e.g. rendered on the same site/Gumroad page used for the direct sale. This is a placeholder specifically because the destination doesn't exist yet outside this repo; flag it back to Noah before shipping rather than resolving it unilaterally.)

- [ ] **Step 4: Rebuild and verify**

Run: `swift build`
Expected: builds clean. Open Settings, confirm the About card shows the Strava attribution line and both legal links (clicking them opens the browser — will 404 until Noah publishes the pages, which is expected at this stage).

- [ ] **Step 5: Commit**

```bash
git add docs/legal/privacy.md docs/legal/terms.md Sources/Pacer/PacerApp.swift
git commit -m "docs: add privacy policy and terms of use, required Strava attribution in About"
```

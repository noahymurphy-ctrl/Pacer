# Habits Tab Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A gamified monthly habit tracker as a new top-level Pacer tab — habit rows × day columns grid, daily completion ring, XP/levels, streaks, perfect-day chain, satisfying stamp animations with procedural audio.

**Architecture:** Pure game/derivation logic lives in a new SwiftPM library target `HabitKit` (fully unit-tested; streaks/chains/XP always derived, never stored except per-completion XP grants). The Pacer executable gets a thin `HabitStore` (persistence + wiring to Strava sync / health import via NotificationCenter) and the UI (`HabitsView` + editor sheet + procedural sound). Steps data is added to the existing health import pipeline.

**Tech Stack:** Swift 6 toolchain (language mode v5), SwiftUI, SwiftPM, AVFoundation (procedural audio), XCTest.

**Spec:** `docs/superpowers/specs/2026-08-10-habits-tab-design.md` — read it first.

## Global Constraints

- Work in a git worktree on branch `habits-tab` (create via superpowers:using-git-worktrees at execution start). `/Applications/Pacer.app` must never be touched.
- Platform: macOS 15 minimum (`platforms: [.macOS(.v15)]`), `swiftLanguageMode(.v5)`.
- No new package dependencies. AVFoundation/AVAudioEngine only for sound — no audio asset files.
- Carbide theme: monochrome + ONE accent `Theme.ember` (amber), used only for streak flames, perfect-day moments, level-ups, and the stale-health nudge.
- Weeks start Monday everywhere: use `Theme.mondayCalendar` (UI) / an injected `Calendar` with `firstWeekday = 2` (HabitKit).
- Keep every file under 500 lines.
- Habit data file: `~/Library/Application Support/Pacer/habits.json` — new file, existing files (`activities.json`, `health.json`) keep their formats backward-compatible (new fields optional).
- Tests run with `swift test`. App build check: `swift build`. Full app bundle: `zsh scripts/build_app.sh` (produces `Pacer.app` in the worktree).
- Commit message format: `<type>: <description>` (feat/fix/refactor/docs/test/chore). No Co-Authored-By trailer.

---

### Task 1: HabitKit target + DayKey

**Files:**
- Modify: `Package.swift`
- Create: `Sources/HabitKit/HabitModels.swift`
- Test: `Tests/HabitKitTests/DayKeyTests.swift`

**Interfaces:**
- Produces: library `HabitKit`; `DayKey` (Codable/Hashable/Comparable calendar-day key) with `init(date:calendar:)`, `date(_:)`, `advanced(by:_:)`, `daysBetween(_:_:)`.

- [ ] **Step 1: Add HabitKit library target and test target to Package.swift**

In `Package.swift`, add to `targets:` (before the existing entries is fine):

```swift
        .target(
            name: "HabitKit",
            path: "Sources/HabitKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "HabitKitTests",
            dependencies: ["HabitKit"],
            path: "Tests/HabitKitTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
```

and add `dependencies: ["HabitKit"],` to the `Pacer` executable target.

- [ ] **Step 2: Write the failing test**

`Tests/HabitKitTests/DayKeyTests.swift`:

```swift
import XCTest
@testable import HabitKit

final class DayKeyTests: XCTestCase {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }

    func testInitFromDateStripsTime() {
        let comps = DateComponents(year: 2026, month: 8, day: 10, hour: 23, minute: 59)
        let date = cal.date(from: comps)!
        let key = DayKey(date: date, calendar: cal)
        XCTAssertEqual(key, DayKey(year: 2026, month: 8, day: 10))
    }

    func testAdvanceAcrossMonthBoundary() {
        let key = DayKey(year: 2026, month: 1, day: 31)
        XCTAssertEqual(key.advanced(by: 1, cal), DayKey(year: 2026, month: 2, day: 1))
        XCTAssertEqual(key.advanced(by: -31, cal), DayKey(year: 2025, month: 12, day: 31))
    }

    func testComparable() {
        XCTAssertLessThan(DayKey(year: 2026, month: 2, day: 28), DayKey(year: 2026, month: 3, day: 1))
        XCTAssertLessThan(DayKey(year: 2025, month: 12, day: 31), DayKey(year: 2026, month: 1, day: 1))
    }

    func testDaysBetweenAcrossDSTTransition() {
        // US DST spring-forward: 2026-03-08. Day math must not drift.
        let before = DayKey(year: 2026, month: 3, day: 7)
        let after = DayKey(year: 2026, month: 3, day: 9)
        XCTAssertEqual(DayKey.daysBetween(before, after, cal), 2)
        XCTAssertEqual(before.advanced(by: 2, cal), after)
    }
}
```

- [ ] **Step 3: Run test to verify it fails**

Run: `swift test --filter DayKeyTests`
Expected: FAIL (module HabitKit / DayKey not found — compile error counts as the red step)

- [ ] **Step 4: Implement DayKey**

`Sources/HabitKit/HabitModels.swift`:

```swift
import Foundation

/// A calendar day with no time component — the unit every habit completion,
/// streak, and grid cell is keyed by. Day math goes through Calendar so DST
/// transitions can never shift a day.
public struct DayKey: Codable, Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year; self.month = month; self.day = day
    }

    public init(date: Date, calendar: Calendar) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year!, month: c.month!, day: c.day!)
    }

    /// Noon, so the round-trip through Date is immune to DST edges.
    public func date(_ calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    public func advanced(by days: Int, _ calendar: Calendar) -> DayKey {
        DayKey(date: calendar.date(byAdding: .day, value: days, to: date(calendar))!, calendar: calendar)
    }

    public static func daysBetween(_ a: DayKey, _ b: DayKey, _ calendar: Calendar) -> Int {
        calendar.dateComponents([.day], from: a.date(calendar), to: b.date(calendar)).day!
    }

    public static func < (lhs: DayKey, rhs: DayKey) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }
}
```

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --filter DayKeyTests`
Expected: PASS (4 tests)

- [ ] **Step 6: Verify the app still builds**

Run: `swift build`
Expected: success (Pacer target now depends on HabitKit)

- [ ] **Step 7: Commit**

```bash
git add Package.swift Sources/HabitKit Tests/HabitKitTests
git commit -m "feat: add HabitKit library target with DayKey day math"
```

---

### Task 2: Habit + Completion models, XP formula, level curve

**Files:**
- Modify: `Sources/HabitKit/HabitModels.swift`
- Create: `Sources/HabitKit/HabitMath.swift`
- Test: `Tests/HabitKitTests/XPTests.swift`

**Interfaces:**
- Consumes: `DayKey` from Task 1.
- Produces:
  - `Habit { id: UUID, name: String, glyph: String, monthlyGoal: Int, sortOrder: Int, archived: Bool, link: HabitLink }`
  - `HabitLink: Codable, Hashable` — `.manual`, `.stravaRun`, `.healthSteps(threshold: Int)`
  - `HabitCompletion { habitID: UUID, day: DayKey, source: CompletionSource, xpAwarded: Int }` (`CompletionSource`: `.manual` / `.auto`)
  - `HabitMath.checkXP(streakIncludingToday:) -> Int`
  - `HabitMath.xpToReach(level:) -> Int`, `HabitMath.level(forXP:) -> Int`, `HabitMath.levelProgress(forXP:) -> Double`
  - `HabitMath.totalXP(completions:perfectDayCount:) -> Int`

- [ ] **Step 1: Write the failing test**

`Tests/HabitKitTests/XPTests.swift`:

```swift
import XCTest
@testable import HabitKit

final class XPTests: XCTestCase {
    func testCheckXPBaseAndStreakBonus() {
        XCTAssertEqual(HabitMath.checkXP(streakIncludingToday: 1), 11)   // 10 + 1
        XCTAssertEqual(HabitMath.checkXP(streakIncludingToday: 5), 15)   // 10 + 5
        XCTAssertEqual(HabitMath.checkXP(streakIncludingToday: 20), 30)  // cap reached
        XCTAssertEqual(HabitMath.checkXP(streakIncludingToday: 99), 30)  // 10 + 20 cap
    }

    func testLevelCurve() {
        // Level 1 at 0 XP; reaching level n (n >= 2) needs ceil(100 * (n-1)^1.5).
        XCTAssertEqual(HabitMath.xpToReach(level: 1), 0)
        XCTAssertEqual(HabitMath.xpToReach(level: 2), 100)
        XCTAssertEqual(HabitMath.xpToReach(level: 3), 283)   // ceil(282.84)
        XCTAssertEqual(HabitMath.xpToReach(level: 5), 800)   // 100 * 8
        XCTAssertEqual(HabitMath.level(forXP: 0), 1)
        XCTAssertEqual(HabitMath.level(forXP: 99), 1)
        XCTAssertEqual(HabitMath.level(forXP: 100), 2)
        XCTAssertEqual(HabitMath.level(forXP: 282), 2)
        XCTAssertEqual(HabitMath.level(forXP: 283), 3)
    }

    func testLevelProgressFraction() {
        XCTAssertEqual(HabitMath.levelProgress(forXP: 0), 0, accuracy: 0.001)
        XCTAssertEqual(HabitMath.levelProgress(forXP: 50), 0.5, accuracy: 0.001)
        XCTAssertEqual(HabitMath.levelProgress(forXP: 100), 0, accuracy: 0.001) // just leveled
    }

    func testTotalXPSumsGrantsPlusPerfectDayBonus() {
        let h = UUID()
        let completions = [
            HabitCompletion(habitID: h, day: DayKey(year: 2026, month: 8, day: 1), source: .manual, xpAwarded: 11),
            HabitCompletion(habitID: h, day: DayKey(year: 2026, month: 8, day: 2), source: .auto, xpAwarded: 12),
        ]
        XCTAssertEqual(HabitMath.totalXP(completions: completions, perfectDayCount: 2), 11 + 12 + 100)
    }

    func testHabitLinkCodableRoundTrip() throws {
        let links: [HabitLink] = [.manual, .stravaRun, .healthSteps(threshold: 10_000)]
        let data = try JSONEncoder().encode(links)
        let back = try JSONDecoder().decode([HabitLink].self, from: data)
        XCTAssertEqual(links, back)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter XPTests`
Expected: FAIL (types not defined)

- [ ] **Step 3: Implement models and math**

Append to `Sources/HabitKit/HabitModels.swift`:

```swift
// MARK: - Habits

public enum HabitLink: Codable, Hashable, Sendable {
    case manual
    case stravaRun
    case healthSteps(threshold: Int)
}

public struct Habit: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var glyph: String          // SF Symbol name
    public var monthlyGoal: Int       // completions per month
    public var sortOrder: Int
    public var archived: Bool
    public var link: HabitLink

    public init(id: UUID = UUID(), name: String, glyph: String, monthlyGoal: Int,
                sortOrder: Int, archived: Bool = false, link: HabitLink = .manual) {
        self.id = id; self.name = name; self.glyph = glyph
        self.monthlyGoal = monthlyGoal; self.sortOrder = sortOrder
        self.archived = archived; self.link = link
    }
}

public enum CompletionSource: String, Codable, Sendable { case manual, auto }

/// One checked cell. `xpAwarded` is the exact grant recorded at check time
/// (base + streak bonus), so unchecking removes precisely what was given.
public struct HabitCompletion: Codable, Hashable, Sendable {
    public var habitID: UUID
    public var day: DayKey
    public var source: CompletionSource
    public var xpAwarded: Int

    public init(habitID: UUID, day: DayKey, source: CompletionSource, xpAwarded: Int) {
        self.habitID = habitID; self.day = day; self.source = source; self.xpAwarded = xpAwarded
    }
}
```

Create `Sources/HabitKit/HabitMath.swift`:

```swift
import Foundation

/// Pure XP / level arithmetic. Everything here is deterministic and derived —
/// the only stored XP is the per-completion grant.
public enum HabitMath {
    public static let baseXP = 10
    public static let streakBonusCap = 20
    public static let perfectDayXP = 50

    /// XP granted for checking a habit whose streak, counting today, is `streakIncludingToday`.
    public static func checkXP(streakIncludingToday: Int) -> Int {
        baseXP + min(streakBonusCap, max(0, streakIncludingToday))
    }

    /// Total XP needed to reach `level`. Level 1 is the floor.
    public static func xpToReach(level: Int) -> Int {
        guard level > 1 else { return 0 }
        return Int(ceil(100 * pow(Double(level - 1), 1.5)))
    }

    public static func level(forXP xp: Int) -> Int {
        var level = 1
        while xpToReach(level: level + 1) <= xp { level += 1 }
        return level
    }

    /// Fraction of the way from the current level to the next (0..<1).
    public static func levelProgress(forXP xp: Int) -> Double {
        let l = level(forXP: xp)
        let lo = xpToReach(level: l), hi = xpToReach(level: l + 1)
        return Double(xp - lo) / Double(hi - lo)
    }

    /// Perfect-day bonus is derived (50 × count), never stored — breaking a
    /// perfect day by unchecking automatically takes its bonus with it.
    public static func totalXP(completions: [HabitCompletion], perfectDayCount: Int) -> Int {
        completions.reduce(0) { $0 + $1.xpAwarded } + perfectDayCount * perfectDayXP
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter XPTests`
Expected: PASS (5 tests)

- [ ] **Step 5: Commit**

```bash
git add Sources/HabitKit Tests/HabitKitTests
git commit -m "feat: habit models, XP formula, level curve"
```

---

### Task 3: Streaks + perfect-day chain derivations

**Files:**
- Create: `Sources/HabitKit/HabitDerive.swift`
- Test: `Tests/HabitKitTests/DeriveTests.swift`

**Interfaces:**
- Consumes: `DayKey`, `Habit`, `HabitCompletion` (Tasks 1–2).
- Produces (all in `enum HabitDerive`):
  - `completedDays(for habitID: UUID, in completions: [HabitCompletion]) -> Set<DayKey>`
  - `streak(for habitID: UUID, completions: [HabitCompletion], asOf: DayKey, _ cal: Calendar) -> Int`
  - `longestStreak(for habitID: UUID, completions: [HabitCompletion], _ cal: Calendar) -> Int`
  - `perfectDays(habits: [Habit], completions: [HabitCompletion]) -> Set<DayKey>`
  - `chain(perfectDays: Set<DayKey>, asOf: DayKey, _ cal: Calendar) -> Int`
  - `bestChain(perfectDays: Set<DayKey>, _ cal: Calendar) -> Int`

- [ ] **Step 1: Write the failing test**

`Tests/HabitKitTests/DeriveTests.swift`:

```swift
import XCTest
@testable import HabitKit

final class DeriveTests: XCTestCase {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }
    let h1 = UUID(), h2 = UUID()

    func comp(_ id: UUID, _ m: Int, _ d: Int) -> HabitCompletion {
        HabitCompletion(habitID: id, day: DayKey(year: 2026, month: m, day: d), source: .manual, xpAwarded: 10)
    }

    func testStreakCountsBackFromAsOfDay() {
        let comps = [comp(h1, 8, 8), comp(h1, 8, 9), comp(h1, 8, 10), comp(h1, 8, 5)]
        XCTAssertEqual(HabitDerive.streak(for: h1, completions: comps, asOf: DayKey(year: 2026, month: 8, day: 10), cal), 3)
    }

    func testStreakSurvivesYesterdayNotDoneToday() {
        // Today unchecked but yesterday done: streak counts from yesterday.
        let comps = [comp(h1, 8, 8), comp(h1, 8, 9)]
        XCTAssertEqual(HabitDerive.streak(for: h1, completions: comps, asOf: DayKey(year: 2026, month: 8, day: 10), cal), 2)
    }

    func testStreakZeroAfterGap() {
        let comps = [comp(h1, 8, 5)]
        XCTAssertEqual(HabitDerive.streak(for: h1, completions: comps, asOf: DayKey(year: 2026, month: 8, day: 10), cal), 0)
    }

    func testStreakCrossesMonthBoundary() {
        let comps = [comp(h1, 7, 30), comp(h1, 7, 31), comp(h1, 8, 1)]
        XCTAssertEqual(HabitDerive.streak(for: h1, completions: comps, asOf: DayKey(year: 2026, month: 8, day: 1), cal), 3)
    }

    func testLongestStreak() {
        let comps = [comp(h1, 8, 1), comp(h1, 8, 2), comp(h1, 8, 3), comp(h1, 8, 7), comp(h1, 8, 8)]
        XCTAssertEqual(HabitDerive.longestStreak(for: h1, completions: comps, cal), 3)
    }

    func testPerfectDaysRequireEveryActiveHabit() {
        let habits = [
            Habit(name: "A", glyph: "star", monthlyGoal: 10, sortOrder: 0),
            Habit(name: "B", glyph: "star", monthlyGoal: 10, sortOrder: 1),
            Habit(name: "old", glyph: "star", monthlyGoal: 10, sortOrder: 2, archived: true),
        ]
        let a = habits[0].id, b = habits[1].id
        let comps = [comp(a, 8, 1), comp(b, 8, 1), comp(a, 8, 2)]  // day 2 misses B
        let perfect = HabitDerive.perfectDays(habits: habits, completions: comps)
        XCTAssertEqual(perfect, [DayKey(year: 2026, month: 8, day: 1)])
    }

    func testPerfectDaysEmptyWhenNoActiveHabits() {
        XCTAssertTrue(HabitDerive.perfectDays(habits: [], completions: []).isEmpty)
    }

    func testChainAndBestChain() {
        let days: Set<DayKey> = [
            DayKey(year: 2026, month: 8, day: 3), DayKey(year: 2026, month: 8, day: 4),
            DayKey(year: 2026, month: 8, day: 9), DayKey(year: 2026, month: 8, day: 10),
            DayKey(year: 2026, month: 8, day: 8),
        ]
        XCTAssertEqual(HabitDerive.chain(perfectDays: days, asOf: DayKey(year: 2026, month: 8, day: 10), cal), 3)
        XCTAssertEqual(HabitDerive.bestChain(perfectDays: days, cal), 3)
        XCTAssertEqual(HabitDerive.chain(perfectDays: days, asOf: DayKey(year: 2026, month: 8, day: 6), cal), 0)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter DeriveTests`
Expected: FAIL (HabitDerive not defined)

- [ ] **Step 3: Implement**

`Sources/HabitKit/HabitDerive.swift`:

```swift
import Foundation

/// Streaks and perfect-day chains, always recomputed from completion records.
/// Nothing here is persisted, so drift/corruption is impossible.
public enum HabitDerive {
    public static func completedDays(for habitID: UUID, in completions: [HabitCompletion]) -> Set<DayKey> {
        Set(completions.filter { $0.habitID == habitID }.map(\.day))
    }

    /// Consecutive completed days ending at `asOf` — or, if `asOf` itself
    /// isn't done yet, ending at the day before (today being unchecked at
    /// 9 AM shouldn't read as a broken streak).
    public static func streak(for habitID: UUID, completions: [HabitCompletion],
                              asOf: DayKey, _ cal: Calendar) -> Int {
        let done = completedDays(for: habitID, in: completions)
        var cursor = done.contains(asOf) ? asOf : asOf.advanced(by: -1, cal)
        var count = 0
        while done.contains(cursor) {
            count += 1
            cursor = cursor.advanced(by: -1, cal)
        }
        return count
    }

    public static func longestStreak(for habitID: UUID, completions: [HabitCompletion],
                                     _ cal: Calendar) -> Int {
        longestRun(in: completedDays(for: habitID, in: completions), cal)
    }

    /// Days on which every non-archived habit was completed.
    public static func perfectDays(habits: [Habit], completions: [HabitCompletion]) -> Set<DayKey> {
        let active = habits.filter { !$0.archived }.map(\.id)
        guard !active.isEmpty else { return [] }
        var byDay: [DayKey: Set<UUID>] = [:]
        for c in completions { byDay[c.day, default: []].insert(c.habitID) }
        return Set(byDay.filter { day in active.allSatisfy(day.value.contains) }.keys)
    }

    public static func chain(perfectDays: Set<DayKey>, asOf: DayKey, _ cal: Calendar) -> Int {
        var cursor = perfectDays.contains(asOf) ? asOf : asOf.advanced(by: -1, cal)
        var count = 0
        while perfectDays.contains(cursor) {
            count += 1
            cursor = cursor.advanced(by: -1, cal)
        }
        return count
    }

    public static func bestChain(perfectDays: Set<DayKey>, _ cal: Calendar) -> Int {
        longestRun(in: perfectDays, cal)
    }

    private static func longestRun(in days: Set<DayKey>, _ cal: Calendar) -> Int {
        var best = 0
        for day in days where !days.contains(day.advanced(by: -1, cal)) {  // run starts only
            var cursor = day, len = 0
            while days.contains(cursor) {
                len += 1
                cursor = cursor.advanced(by: 1, cal)
            }
            best = max(best, len)
        }
        return best
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter DeriveTests`
Expected: PASS (8 tests)

- [ ] **Step 5: Commit**

```bash
git add Sources/HabitKit Tests/HabitKitTests
git commit -m "feat: streak and perfect-day chain derivations"
```

---

### Task 4: Month grid math + editability window + success rate

**Files:**
- Create: `Sources/HabitKit/HabitMonth.swift`
- Test: `Tests/HabitKitTests/MonthTests.swift`

**Interfaces:**
- Consumes: `DayKey`, `Habit`, `HabitCompletion`, `HabitDerive`.
- Produces:
  - `MonthKey { year: Int, month: Int }` (Hashable, Comparable) with `days(_ cal:) -> [DayKey]`, `previous`, `next`, `init(containing: DayKey)`, `title` ("August 2026")
  - `HabitMonth.weekdayLetter(for: DayKey, _ cal: Calendar) -> String` ("M","T","W","T","F","S","S")
  - `HabitMonth.isEditable(_ day: DayKey, today: DayKey, _ cal: Calendar) -> Bool` (0...7 days back)
  - `HabitMonth.successRate(habits: [Habit], completions: [HabitCompletion], month: MonthKey) -> Double` (Σ min(count, goal) ÷ Σ goals over non-archived habits; 0 when no goals)
  - `HabitMonth.dailyCounts(completions: [HabitCompletion], month: MonthKey, _ cal: Calendar) -> [Int]` (one per day of month)

- [ ] **Step 1: Write the failing test**

`Tests/HabitKitTests/MonthTests.swift`:

```swift
import XCTest
@testable import HabitKit

final class MonthTests: XCTestCase {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }

    func testDaysInMonthHandlesFebruaryAndLeapYear() {
        XCTAssertEqual(MonthKey(year: 2026, month: 2).days(cal).count, 28)
        XCTAssertEqual(MonthKey(year: 2028, month: 2).days(cal).count, 29)
        XCTAssertEqual(MonthKey(year: 2026, month: 8).days(cal).count, 31)
        XCTAssertEqual(MonthKey(year: 2026, month: 8).days(cal).first, DayKey(year: 2026, month: 8, day: 1))
    }

    func testPreviousNextAcrossYearBoundary() {
        XCTAssertEqual(MonthKey(year: 2026, month: 1).previous, MonthKey(year: 2025, month: 12))
        XCTAssertEqual(MonthKey(year: 2025, month: 12).next, MonthKey(year: 2026, month: 1))
    }

    func testWeekdayLetters() {
        // 2026-08-10 is a Monday.
        XCTAssertEqual(HabitMonth.weekdayLetter(for: DayKey(year: 2026, month: 8, day: 10), cal), "M")
        XCTAssertEqual(HabitMonth.weekdayLetter(for: DayKey(year: 2026, month: 8, day: 15), cal), "S")
        XCTAssertEqual(HabitMonth.weekdayLetter(for: DayKey(year: 2026, month: 8, day: 16), cal), "S")
    }

    func testEditabilityWindow() {
        let today = DayKey(year: 2026, month: 8, day: 10)
        XCTAssertTrue(HabitMonth.isEditable(today, today: today, cal))
        XCTAssertTrue(HabitMonth.isEditable(DayKey(year: 2026, month: 8, day: 3), today: today, cal))   // 7 back
        XCTAssertFalse(HabitMonth.isEditable(DayKey(year: 2026, month: 8, day: 2), today: today, cal))  // 8 back
        XCTAssertFalse(HabitMonth.isEditable(DayKey(year: 2026, month: 8, day: 11), today: today, cal)) // future
    }

    func testSuccessRateCapsPerHabitAtGoal() {
        let a = Habit(name: "A", glyph: "star", monthlyGoal: 2, sortOrder: 0)
        let b = Habit(name: "B", glyph: "star", monthlyGoal: 4, sortOrder: 1)
        var comps: [HabitCompletion] = []
        for d in 1...3 {  // A done 3× (caps at 2), B done 0×
            comps.append(HabitCompletion(habitID: a.id, day: DayKey(year: 2026, month: 8, day: d), source: .manual, xpAwarded: 10))
        }
        let rate = HabitMonth.successRate(habits: [a, b], completions: comps, month: MonthKey(year: 2026, month: 8))
        XCTAssertEqual(rate, 2.0 / 6.0, accuracy: 0.001)
        XCTAssertEqual(HabitMonth.successRate(habits: [], completions: [], month: MonthKey(year: 2026, month: 8)), 0)
    }

    func testDailyCounts() {
        let a = UUID(), b = UUID()
        let comps = [
            HabitCompletion(habitID: a, day: DayKey(year: 2026, month: 8, day: 1), source: .manual, xpAwarded: 10),
            HabitCompletion(habitID: b, day: DayKey(year: 2026, month: 8, day: 1), source: .manual, xpAwarded: 10),
            HabitCompletion(habitID: a, day: DayKey(year: 2026, month: 8, day: 3), source: .manual, xpAwarded: 10),
            HabitCompletion(habitID: a, day: DayKey(year: 2026, month: 7, day: 31), source: .manual, xpAwarded: 10),
        ]
        let counts = HabitMonth.dailyCounts(completions: comps, month: MonthKey(year: 2026, month: 8), cal)
        XCTAssertEqual(counts.count, 31)
        XCTAssertEqual(counts[0], 2)
        XCTAssertEqual(counts[1], 0)
        XCTAssertEqual(counts[2], 1)
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter MonthTests`
Expected: FAIL

- [ ] **Step 3: Implement**

`Sources/HabitKit/HabitMonth.swift`:

```swift
import Foundation

public struct MonthKey: Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int

    public init(year: Int, month: Int) { self.year = year; self.month = month }
    public init(containing day: DayKey) { self.init(year: day.year, month: day.month) }

    public var previous: MonthKey {
        month == 1 ? MonthKey(year: year - 1, month: 12) : MonthKey(year: year, month: month - 1)
    }
    public var next: MonthKey {
        month == 12 ? MonthKey(year: year + 1, month: 1) : MonthKey(year: year, month: month + 1)
    }

    public func days(_ calendar: Calendar) -> [DayKey] {
        let first = DayKey(year: year, month: month, day: 1)
        let count = calendar.range(of: .day, in: .month, for: first.date(calendar))!.count
        return (1...count).map { DayKey(year: year, month: month, day: $0) }
    }

    public func title(_ calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.dateFormat = "MMMM yyyy"
        return f.string(from: DayKey(year: year, month: month, day: 1).date(calendar))
    }

    public static func < (lhs: MonthKey, rhs: MonthKey) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }
}

public enum HabitMonth {
    public static func weekdayLetter(for day: DayKey, _ calendar: Calendar) -> String {
        let letters = ["S", "M", "T", "W", "T", "F", "S"]  // 1 = Sunday in Calendar's weekday
        return letters[calendar.component(.weekday, from: day.date(calendar)) - 1]
    }

    /// Today and up to 7 days back are click-editable; older cells are locked
    /// (anti streak-cheating) behind a right-click "amend".
    public static func isEditable(_ day: DayKey, today: DayKey, _ calendar: Calendar) -> Bool {
        let back = DayKey.daysBetween(day, today, calendar)
        return back >= 0 && back <= 7
    }

    /// Σ min(count, goal) ÷ Σ goals over non-archived habits.
    public static func successRate(habits: [Habit], completions: [HabitCompletion], month: MonthKey) -> Double {
        let active = habits.filter { !$0.archived && $0.monthlyGoal > 0 }
        let goalTotal = active.reduce(0) { $0 + $1.monthlyGoal }
        guard goalTotal > 0 else { return 0 }
        let inMonth = completions.filter { MonthKey(containing: $0.day) == month }
        let done = active.reduce(0) { sum, habit in
            sum + min(habit.monthlyGoal, inMonth.filter { $0.habitID == habit.id }.count)
        }
        return Double(done) / Double(goalTotal)
    }

    public static func dailyCounts(completions: [HabitCompletion], month: MonthKey, _ calendar: Calendar) -> [Int] {
        let days = month.days(calendar)
        var byDay: [DayKey: Int] = [:]
        for c in completions where MonthKey(containing: c.day) == month {
            byDay[c.day, default: 0] += 1
        }
        return days.map { byDay[$0] ?? 0 }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter MonthTests`
Expected: PASS (6 tests)

- [ ] **Step 5: Commit**

```bash
git add Sources/HabitKit Tests/HabitKitTests
git commit -m "feat: month grid math, edit window, success rate"
```

---

### Task 5: Auto-linker

**Files:**
- Create: `Sources/HabitKit/HabitLinker.swift`
- Test: `Tests/HabitKitTests/LinkerTests.swift`

**Interfaces:**
- Consumes: everything above.
- Produces:
  - `HabitLinker.autoCompletions(habits: [Habit], existing: [HabitCompletion], runDays: Set<DayKey>, stepTotals: [DayKey: Double], today: DayKey, _ cal: Calendar) -> [HabitCompletion]` — returns ONLY new completions to append, sorted by day ascending, XP computed sequentially so streak bonuses account for earlier auto-stamps in the same batch. Never returns a day already in `existing` for that habit, never a day after `today`, and skips archived habits.

- [ ] **Step 1: Write the failing test**

`Tests/HabitKitTests/LinkerTests.swift`:

```swift
import XCTest
@testable import HabitKit

final class LinkerTests: XCTestCase {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.firstWeekday = 2
        return c
    }
    let today = DayKey(year: 2026, month: 8, day: 10)

    func testStravaRunHabitStampsRunDays() {
        let habit = Habit(name: "Run", glyph: "figure.run", monthlyGoal: 12, sortOrder: 0, link: .stravaRun)
        let runs: Set<DayKey> = [DayKey(year: 2026, month: 8, day: 8), DayKey(year: 2026, month: 8, day: 9)]
        let out = HabitLinker.autoCompletions(habits: [habit], existing: [], runDays: runs,
                                              stepTotals: [:], today: today, cal)
        XCTAssertEqual(out.map(\.day), [DayKey(year: 2026, month: 8, day: 8), DayKey(year: 2026, month: 8, day: 9)])
        XCTAssertTrue(out.allSatisfy { $0.source == .auto && $0.habitID == habit.id })
        // Sequential streak XP: day 8 starts a streak (11), day 9 continues it (12).
        XCTAssertEqual(out.map(\.xpAwarded), [11, 12])
    }

    func testStepsHabitRespectsThreshold() {
        let habit = Habit(name: "Steps", glyph: "shoeprints.fill", monthlyGoal: 20, sortOrder: 0,
                          link: .healthSteps(threshold: 10_000))
        let steps: [DayKey: Double] = [
            DayKey(year: 2026, month: 8, day: 8): 12_000,
            DayKey(year: 2026, month: 8, day: 9): 9_999,
        ]
        let out = HabitLinker.autoCompletions(habits: [habit], existing: [], runDays: [],
                                              stepTotals: steps, today: today, cal)
        XCTAssertEqual(out.map(\.day), [DayKey(year: 2026, month: 8, day: 8)])
    }

    func testSkipsExistingFutureArchivedAndManual() {
        let run = Habit(name: "Run", glyph: "figure.run", monthlyGoal: 12, sortOrder: 0, link: .stravaRun)
        let dead = Habit(name: "Old", glyph: "star", monthlyGoal: 5, sortOrder: 1, archived: true, link: .stravaRun)
        let manual = Habit(name: "Floss", glyph: "mouth", monthlyGoal: 20, sortOrder: 2)
        let existing = [HabitCompletion(habitID: run.id, day: DayKey(year: 2026, month: 8, day: 8),
                                        source: .manual, xpAwarded: 11)]
        let runs: Set<DayKey> = [
            DayKey(year: 2026, month: 8, day: 8),   // already checked
            DayKey(year: 2026, month: 8, day: 11),  // future
            DayKey(year: 2026, month: 8, day: 6),
        ]
        let out = HabitLinker.autoCompletions(habits: [run, dead, manual], existing: existing,
                                              runDays: runs, stepTotals: [:], today: today, cal)
        XCTAssertEqual(out.map(\.day), [DayKey(year: 2026, month: 8, day: 6)])
        XCTAssertEqual(out.map(\.habitID), [run.id])
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter LinkerTests`
Expected: FAIL

- [ ] **Step 3: Implement**

`Sources/HabitKit/HabitLinker.swift`:

```swift
import Foundation

/// Matches synced/imported data to data-linked habits and produces the
/// auto-completions to stamp. Pure — the caller supplies day-keyed facts.
public enum HabitLinker {
    /// Matching rules (spec): a `.stravaRun` habit completes on any day with
    /// at least one Strava run; a `.healthSteps(threshold:)` habit completes
    /// on any day whose imported step total meets the threshold.
    public static func autoCompletions(habits: [Habit], existing: [HabitCompletion],
                                       runDays: Set<DayKey>, stepTotals: [DayKey: Double],
                                       today: DayKey, _ cal: Calendar) -> [HabitCompletion] {
        var accumulated = existing
        var fresh: [HabitCompletion] = []
        for habit in habits where !habit.archived {
            let candidates: [DayKey]
            switch habit.link {
            case .manual:
                continue
            case .stravaRun:
                candidates = runDays.filter { $0 <= today }.sorted()
            case .healthSteps(let threshold):
                candidates = stepTotals.filter { $0.key <= today && $0.value >= Double(threshold) }
                    .map(\.key).sorted()
            }
            let done = HabitDerive.completedDays(for: habit.id, in: accumulated)
            for day in candidates where !done.contains(day) {
                // XP against everything stamped so far, so a batch of
                // consecutive run days earns growing streak bonuses.
                let streak = HabitDerive.streak(for: habit.id,
                                                completions: accumulated + [placeholder(habit.id, day)],
                                                asOf: day, cal)
                let completion = HabitCompletion(habitID: habit.id, day: day, source: .auto,
                                                 xpAwarded: HabitMath.checkXP(streakIncludingToday: streak))
                accumulated.append(completion)
                fresh.append(completion)
            }
        }
        return fresh.sorted { $0.day < $1.day }
    }

    private static func placeholder(_ id: UUID, _ day: DayKey) -> HabitCompletion {
        HabitCompletion(habitID: id, day: day, source: .auto, xpAwarded: 0)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter LinkerTests`
Expected: PASS (3 tests)

- [ ] **Step 5: Run the whole suite**

Run: `swift test`
Expected: PASS, all tests

- [ ] **Step 6: Commit**

```bash
git add Sources/HabitKit Tests/HabitKitTests
git commit -m "feat: auto-linker stamping run and step days"
```

---

### Task 6: Daily steps through the health import pipeline

**Files:**
- Modify: `Sources/Pacer/Models.swift` (HealthData)
- Modify: `Sources/Pacer/HealthImport.swift` (`parseDailyTable`, `merge`)

**Interfaces:**
- Produces: `HealthData.dailySteps: [HealthSample]?` (optional so old `health.json` decodes) + convenience `var steps: [HealthSample] { dailySteps ?? [] }`. Import recognizes a `steps` column in daily CSV tables; merge dedups by calendar day keeping the larger value.
- Consumed by: Task 7's `stepTotals` feed.

- [ ] **Step 1: Add the field to HealthData**

In `Sources/Pacer/Models.swift`, inside `struct HealthData`, after `var respiratoryRate: [HealthSample]? = nil`:

```swift
    /// Daily step totals from the export's daily tables. Optional so
    /// health.json files from before steps support still decode.
    var dailySteps: [HealthSample]? = nil
```

and next to the other conveniences (`var nights…`):

```swift
    var steps: [HealthSample] { dailySteps ?? [] }
```

- [ ] **Step 2: Recognize the steps column in parseDailyTable**

In `Sources/Pacer/HealthImport.swift` (~line 158), the column mapper currently reads:

```swift
            if name.contains("restinghr") || name == "restingheartrate" { columnMetric[idx] = "restingHeartRate" }
            else if name.contains("vo2") || name.contains("cardiofitness") { columnMetric[idx] = "vo2Max" }
            else if name.contains("bodymass") || name == "weight" { columnMetric[idx] = "bodyMassPounds" }
```

Add one more branch:

```swift
            else if name.contains("step") { columnMetric[idx] = "dailySteps" }
```

Note the surrounding comment ("tables with no known columns (steps, flights, …) fall through harmlessly") is now stale — update it to say flights/other unknown columns fall through.

- [ ] **Step 3: Merge steps samples deduped by day**

In `HealthImport.merge` (~line 316), after the daily-scalar loop, add (following the optional-array pattern used for hrv/respiratoryRate but deduping by DAY and keeping the max):

```swift
        // Daily step totals, deduped by calendar day; re-imports keep the
        // larger reading (a later export of the same day can only add steps).
        for (metric, sample) in scanned.samples where metric == "dailySteps" {
            let day = cal.startOfDay(for: sample.date)
            var arr = health.dailySteps ?? []
            if let i = arr.firstIndex(where: { cal.startOfDay(for: $0.date) == day }) {
                arr[i].value = max(arr[i].value, sample.value)
            } else {
                arr.append(sample)
                added += 1
            }
            health.dailySteps = arr
        }
```

- [ ] **Step 4: Verify it builds**

Run: `swift build`
Expected: success

- [ ] **Step 5: Commit**

```bash
git add Sources/Pacer/Models.swift Sources/Pacer/HealthImport.swift
git commit -m "feat: parse and merge daily step totals from health exports"
```

---

### Task 7: HabitStore + data-change notifications from Store

**Files:**
- Create: `Sources/Pacer/HabitStore.swift`
- Modify: `Sources/Pacer/Store.swift` (post notification after sync/import), `Sources/Pacer/PacerApp.swift` (own the HabitStore)

**Interfaces:**
- Consumes: HabitKit (all), `Store.activities` / `Store.health`.
- Produces (`@MainActor final class HabitStore: ObservableObject`):
  - `@Published var habits: [Habit]`, `@Published var completions: [HabitCompletion]`, `@Published var soundOn: Bool` (AppStorage-backed), `@Published var autoStampQueue: [HabitCompletion]` (drained by the view for staggered animations)
  - `func load()`, `func toggle(_ habit: Habit, on day: DayKey)`, `func addHabit(name:glyph:monthlyGoal:link:)`, `func update(_ habit: Habit)`, `func archive(_ habit: Habit)`, `func move(from:to:)`
  - `func runLinker(store: Store)` — builds `runDays` (days of `activities` where `isRun`) and `stepTotals` (from `health.steps`), appends `HabitLinker.autoCompletions`, pushes fresh ones onto `autoStampQueue`, saves
  - Derived helpers the view reads: `totalXP`, `level`, `levelProgress`, `streak(for:)`, `perfectDaySet`, `currentChain`, `bestChain`, `isDone(_:on:)`, `healthDataStale: Bool` (last import > 3 days ago)
  - `static let dataDidChange = Notification.Name("pacerDataDidChange")` — posted by `Store` after successful sync and successful health import
- Persistence: `~/Library/Application Support/Pacer/habits.json`, JSON `{ habits: [Habit], completions: [HabitCompletion] }`, ISO8601 irrelevant (no Dates). Corrupt/missing file: rename to `habits.json.bak`, start empty, never crash.

- [ ] **Step 1: Write HabitStore**

`Sources/Pacer/HabitStore.swift`:

```swift
import SwiftUI
import HabitKit

/// Habit state: catalog, completions, XP — persisted to its own JSON file so
/// the previously installed Pacer build never sees (or breaks on) it.
@MainActor
final class HabitStore: ObservableObject {
    @Published var habits: [Habit] = []
    @Published var completions: [HabitCompletion] = []
    /// Auto-stamps waiting for the view to animate in, one by one.
    @Published var autoStampQueue: [HabitCompletion] = []
    @AppStorage("habitSoundOn") var soundOn: Bool = true

    static let dataDidChange = Notification.Name("pacerDataDidChange")

    private let cal = Theme.mondayCalendar
    private let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Pacer/habits.json")

    private struct FileShape: Codable {
        var habits: [Habit]
        var completions: [HabitCompletion]
    }

    var today: DayKey { DayKey(date: Date(), calendar: cal) }
    var activeHabits: [Habit] { habits.filter { !$0.archived }.sorted { $0.sortOrder < $1.sortOrder } }
    var perfectDaySet: Set<DayKey> { HabitDerive.perfectDays(habits: habits, completions: completions) }
    var totalXP: Int { HabitMath.totalXP(completions: completions, perfectDayCount: perfectDaySet.count) }
    var level: Int { HabitMath.level(forXP: totalXP) }
    var levelProgress: Double { HabitMath.levelProgress(forXP: totalXP) }
    var currentChain: Int { HabitDerive.chain(perfectDays: perfectDaySet, asOf: today, cal) }
    var bestChain: Int { HabitDerive.bestChain(perfectDays: perfectDaySet, cal) }

    func streak(for habit: Habit) -> Int {
        HabitDerive.streak(for: habit.id, completions: completions, asOf: today, cal)
    }
    func isDone(_ habit: Habit, on day: DayKey) -> Bool {
        completions.contains { $0.habitID == habit.id && $0.day == day }
    }
    func completion(_ habit: Habit, on day: DayKey) -> HabitCompletion? {
        completions.first { $0.habitID == habit.id && $0.day == day }
    }

    // MARK: - Load & save

    func load(store: Store) {
        if let data = try? Data(contentsOf: url) {
            if let file = try? JSONDecoder().decode(FileShape.self, from: data) {
                habits = file.habits
                completions = file.completions
            } else {
                // Corrupt file: keep the evidence, start clean, never crash.
                try? FileManager.default.moveItem(at: url, to: url.appendingPathExtension("bak"))
            }
        }
        runLinker(store: store)
        NotificationCenter.default.addObserver(forName: Self.dataDidChange, object: nil,
                                               queue: .main) { [weak self] _ in
            Task { @MainActor in self?.runLinker(store: store) }
        }
    }

    private func save() {
        let file = FileShape(habits: habits, completions: completions)
        if let data = try? JSONEncoder().encode(file) { try? data.write(to: url) }
    }

    // MARK: - Mutations

    /// Manual cells only — auto cells reflect synced data and aren't toggleable.
    func toggle(_ habit: Habit, on day: DayKey) {
        if let existing = completion(habit, on: day) {
            guard existing.source == .manual else { return }
            completions.removeAll { $0.habitID == habit.id && $0.day == day }
        } else {
            let streak = HabitDerive.streak(
                for: habit.id,
                completions: completions + [HabitCompletion(habitID: habit.id, day: day, source: .manual, xpAwarded: 0)],
                asOf: day, cal)
            completions.append(HabitCompletion(habitID: habit.id, day: day, source: .manual,
                                               xpAwarded: HabitMath.checkXP(streakIncludingToday: streak)))
        }
        save()
    }

    func addHabit(name: String, glyph: String, monthlyGoal: Int, link: HabitLink) {
        let order = (habits.map(\.sortOrder).max() ?? -1) + 1
        habits.append(Habit(name: name, glyph: glyph, monthlyGoal: monthlyGoal,
                            sortOrder: order, link: link))
        save()
    }

    func update(_ habit: Habit) {
        if let i = habits.firstIndex(where: { $0.id == habit.id }) { habits[i] = habit }
        save()
    }

    func archive(_ habit: Habit) {
        if let i = habits.firstIndex(where: { $0.id == habit.id }) { habits[i].archived = true }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        var ordered = activeHabits
        ordered.move(fromOffsets: source, toOffset: destination)
        for (i, h) in ordered.enumerated() {
            if let idx = habits.firstIndex(where: { $0.id == h.id }) { habits[idx].sortOrder = i }
        }
        save()
    }

    // MARK: - Auto-check

    var lastHealthImport: Date?
    var healthDataStale: Bool {
        guard habits.contains(where: { if case .healthSteps = $0.link { return true }; return false }),
              !$0Archived() else { return false }
        guard let last = lastHealthImport else { return true }
        return Date().timeIntervalSince(last) > 3 * 86400
    }
    private func $0Archived() -> Bool {
        !habits.contains { if case .healthSteps = $0.link { return !$0.archived }; return false }
    }

    func runLinker(store: Store) {
        lastHealthImport = store.health.lastImport
        let runDays = Set(store.activities.filter(\.isRun)
            .map { DayKey(date: $0.startLocal, calendar: cal) })
        let stepTotals = Dictionary(store.health.steps.map {
            (DayKey(date: $0.date, calendar: cal), $0.value)
        }, uniquingKeysWith: max)
        let fresh = HabitLinker.autoCompletions(habits: habits, existing: completions,
                                                runDays: runDays, stepTotals: stepTotals,
                                                today: today, cal)
        guard !fresh.isEmpty else { return }
        completions.append(contentsOf: fresh)
        autoStampQueue.append(contentsOf: fresh)
        save()
    }
}
```

**NOTE for implementer:** the `healthDataStale` / `$0Archived` pair above is intentionally shown as smelly pseudocode to be cleaned up — implement it as ONE clear computed property:

```swift
    var healthDataStale: Bool {
        let hasStepsHabit = habits.contains {
            if case .healthSteps = $0.link { return !$0.archived } else { return false }
        }
        guard hasStepsHabit else { return false }
        guard let last = lastHealthImport else { return true }
        return Date().timeIntervalSince(last) > 3 * 86400
    }
```

- [ ] **Step 2: Post dataDidChange from Store**

In `Sources/Pacer/Store.swift`:
- In `sync()`, right after the `save()` line (`lastSync = Date(); save()`), add:

```swift
            NotificationCenter.default.post(name: HabitStore.dataDidChange, object: nil)
```

- In `importHealthMarkdown(from:)`, right after its `save()` line, add the same post.

- [ ] **Step 3: Own HabitStore in PacerApp**

In `Sources/Pacer/PacerApp.swift`, in `struct PacerApp`:

```swift
    @StateObject private var habitStore = HabitStore()
```

add `.environmentObject(habitStore)` after the existing `.environmentObject(store)`, and extend `.onAppear`:

```swift
                .onAppear {
                    store.load()
                    habitStore.load(store: store)
                }
```

- [ ] **Step 4: Verify it builds**

Run: `swift build`
Expected: success

- [ ] **Step 5: Commit**

```bash
git add Sources/Pacer/HabitStore.swift Sources/Pacer/Store.swift Sources/Pacer/PacerApp.swift
git commit -m "feat: HabitStore with persistence, toggling, and auto-check wiring"
```

---

### Task 8: Ember accent + procedural sound

**Files:**
- Modify: `Sources/Pacer/Theme.swift`
- Create: `Sources/Pacer/HabitSound.swift`

**Interfaces:**
- Produces: `Theme.ember` (the one earned accent) and `HabitSound.playThunk()`, `HabitSound.playChime()` — procedural, no asset files. Both respect nothing themselves; callers gate on `habitStore.soundOn`.

- [ ] **Step 1: Add ember to Theme**

In `Sources/Pacer/Theme.swift`, after the `gold` line:

```swift
    /// The single earned accent — only streak flames, perfect days,
    /// level-ups, and the stale-health nudge may use it.
    static let ember = Color(red: 1.000, green: 0.620, blue: 0.212)  // #FF9E36
```

- [ ] **Step 2: Write HabitSound**

`Sources/Pacer/HabitSound.swift`:

```swift
import AVFoundation

/// Procedural completion sounds — synthesized into PCM buffers at first use,
/// no audio assets. "Thunk" for a perfect day, two-tone chime for a level-up.
@MainActor
enum HabitSound {
    private static let engine = AVAudioEngine()
    private static let player = AVAudioPlayerNode()
    private static var started = false
    private static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    private static func startIfNeeded() {
        guard !started else { return }
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.5
        try? engine.start()
        started = engine.isRunning
    }

    /// Deep stamp: 40 ms noise click over a 220 ms decaying 70 Hz sine.
    static func playThunk() {
        play(buffer: render(duration: 0.24) { t in
            let sine = sin(2 * .pi * 70 * t) * exp(-t * 18)
            let click = t < 0.04 ? Float.random(in: -1...1) * Float(exp(-t * 90)) * 0.35 : 0
            return Float(sine) * 0.8 + click
        })
    }

    /// Level-up: C5 then G5, each a short decaying sine.
    static func playChime() {
        play(buffer: render(duration: 0.5) { t in
            let first = t < 0.22 ? sin(2 * .pi * 523.25 * t) * exp(-t * 10) : 0
            let t2 = t - 0.16
            let second = t2 > 0 ? sin(2 * .pi * 783.99 * t2) * exp(-t2 * 8) : 0
            return Float(first * 0.5 + second * 0.5)
        })
    }

    private static func render(duration: Double, _ sample: (Double) -> Float) -> AVAudioPCMBuffer {
        let frames = AVAudioFrameCount(duration * format.sampleRate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let data = buffer.floatChannelData![0]
        for i in 0..<Int(frames) {
            data[i] = sample(Double(i) / format.sampleRate)
        }
        return buffer
    }

    private static func play(buffer: AVAudioPCMBuffer) {
        startIfNeeded()
        guard started else { return }
        player.scheduleBuffer(buffer, at: nil)
        player.play()
    }
}
```

- [ ] **Step 3: Verify it builds**

Run: `swift build`
Expected: success

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer/Theme.swift Sources/Pacer/HabitSound.swift
git commit -m "feat: ember accent color and procedural completion sounds"
```

---

### Task 9: Habits page wired into navigation

**Files:**
- Modify: `Sources/Pacer/PacerApp.swift` (Page enum, RootView switch)
- Create: `Sources/Pacer/HabitsView.swift` (skeleton)

**Interfaces:**
- Produces: `Page.habits` at rail position 2 (right after dashboard — hierarchy: Dash, then Habits, per Noah); `HabitsView` placeholder that later tasks fill in.

- [ ] **Step 1: Renumber Page and add habits**

In `Sources/Pacer/PacerApp.swift`, replace the `Page` enum cases/title/icon:

```swift
enum Page: Int, CaseIterable, Identifiable {
    case dashboard = 1, habits, activities, trends, records, prWall, health, deepDive, settings
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .dashboard: "Dashboard"
        case .habits: "Habits"
        case .activities: "Activities"
        case .trends: "Trends"
        case .records: "Records"
        case .prWall: "PR Wall"
        case .health: "Health"
        case .deepDive: "Deep Dive"
        case .settings: "Settings"
        }
    }
    var icon: String {
        switch self {
        case .dashboard: "gauge.with.needle"
        case .habits: "flame"
        case .activities: "figure.run"
        case .trends: "chart.xyaxis.line"
        case .records: "list.star"
        case .prWall: "medal"
        case .health: "heart"
        case .deepDive: "magnifyingglass"
        case .settings: "gearshape"
        }
    }
}
```

In `RootView`'s `switch page`, add after the dashboard case:

```swift
                        case .habits: HabitsView()
```

Also add to `RootView.body` (alongside `.onOpenURL`) a listener so the future Dashboard tile can navigate here:

```swift
        .onReceive(NotificationCenter.default.publisher(for: .init("pacerShowHabits"))) { _ in
            page = .habits
        }
```

- [ ] **Step 2: Skeleton HabitsView**

`Sources/Pacer/HabitsView.swift`:

```swift
import SwiftUI
import HabitKit

/// The Habits tab: gamified monthly grid. Carbide monochrome; ember amber is
/// reserved for streaks, perfect days, and level-ups (spec: "earned accent").
struct HabitsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var habits: HabitStore
    @State private var month = MonthKey(containing: DayKey(date: Date(), calendar: Theme.mondayCalendar))

    var body: some View {
        Text("Habits")
            .font(Theme.display(28))
            .foregroundStyle(Theme.chalk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.asphalt)
    }
}
```

- [ ] **Step 3: Build and launch to verify the tab appears**

Run: `swift build && .build/debug/Pacer` (quit after checking)
Expected: "Habits" appears in the rail at position 2 with a flame icon; clicking shows the placeholder.

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer/PacerApp.swift Sources/Pacer/HabitsView.swift
git commit -m "feat: Habits page in navigation rail at position 2"
```

---

### Task 10: The monthly grid

**Files:**
- Modify: `Sources/Pacer/HabitsView.swift`
- Create: `Sources/Pacer/HabitGridView.swift`

**Interfaces:**
- Consumes: `HabitStore` (Task 7), `MonthKey`/`HabitMonth` (Task 4), `Theme.ember`.
- Produces: `HabitGridView(month: MonthKey)` — reads stores from environment. HabitsView composes: top strip placeholder / grid / bottom strip placeholder.

Layout (spec): habit rows × days-in-month columns; row label = glyph + name + streak flame (ember at streak ≥ 3, brighter at 7/14/30); cells dotted when empty, solid white stamp when done, tiny `link` glyph corner overlay when auto; today's column gets a brighter background lane; future days dimmed; right rail per-habit progress bar + `n/goal` in mono digits.

Interaction: click toggles manual cells within the edit window (today back 7 days); older manual cells locked, but right-click menu offers "Amend" which calls the same `toggle`; auto cells not clickable (tooltip "checked automatically from Strava/Health"); future cells inert.

- [ ] **Step 1: Implement HabitGridView**

`Sources/Pacer/HabitGridView.swift` — the core structure (implementer fills exact paddings to match Carbide feel; follow TrackCard/hairline idioms from `DashboardView.swift`):

```swift
import SwiftUI
import HabitKit

struct HabitGridView: View {
    @EnvironmentObject var habits: HabitStore
    let month: MonthKey

    private let cal = Theme.mondayCalendar
    private var days: [DayKey] { month.days(cal) }
    private var today: DayKey { habits.today }

    var body: some View {
        VStack(spacing: 0) {
            headerRow
            Rectangle().fill(Theme.hairline).frame(height: 1)
            ForEach(habits.activeHabits) { habit in
                habitRow(habit)
                Rectangle().fill(Theme.hairline).frame(height: 1)
            }
        }
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 6))
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            Text("HABIT").font(Theme.condensed(11)).foregroundStyle(Theme.chalkDim)
                .frame(width: 168, alignment: .leading).padding(.leading, 12)
            ForEach(days, id: \.self) { day in
                VStack(spacing: 1) {
                    Text("\(day.day)").font(Theme.mono(9))
                    Text(HabitMonth.weekdayLetter(for: day, cal)).font(Theme.mono(8))
                }
                .foregroundStyle(day == today ? Theme.chalk : Theme.chalkDim.opacity(0.7))
                .frame(maxWidth: .infinity)
            }
            Text("PROGRESS").font(Theme.condensed(11)).foregroundStyle(Theme.chalkDim)
                .frame(width: 118, alignment: .leading).padding(.leading, 10)
        }
        .padding(.vertical, 6)
    }

    private func habitRow(_ habit: Habit) -> some View {
        let streak = habits.streak(for: habit)
        let monthCount = habits.completions.filter {
            $0.habitID == habit.id && MonthKey(containing: $0.day) == month
        }.count
        return HStack(spacing: 0) {
            // Label + streak flame
            HStack(spacing: 6) {
                Image(systemName: habit.glyph).font(.system(size: 11)).foregroundStyle(Theme.chalkDim)
                    .frame(width: 16)
                Text(habit.name).font(Theme.body(12, weight: .medium)).foregroundStyle(Theme.chalk)
                    .lineLimit(1)
                if streak >= 3 {
                    HStack(spacing: 2) {
                        Image(systemName: "flame.fill").font(.system(size: 9))
                        Text("\(streak)").font(Theme.mono(9))
                    }
                    .foregroundStyle(Theme.ember.opacity(flameOpacity(streak)))
                }
                Spacer(minLength: 0)
            }
            .frame(width: 168, alignment: .leading).padding(.leading, 12)

            ForEach(days, id: \.self) { day in
                HabitCell(habit: habit, day: day, today: today, month: month)
                    .frame(maxWidth: .infinity)
            }

            // Right rail: month progress
            HStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.lane)
                        Capsule().fill(monthCount >= habit.monthlyGoal ? Theme.track : Theme.trackDeep)
                            .frame(width: geo.size.width * min(1, Double(monthCount) / Double(max(1, habit.monthlyGoal))))
                    }
                }
                .frame(height: 5)
                Text("\(monthCount)/\(habit.monthlyGoal)").font(Theme.mono(9.5))
                    .foregroundStyle(Theme.chalkDim)
            }
            .frame(width: 118).padding(.horizontal, 10)
        }
        .padding(.vertical, 5)
    }

    /// Flame brightens at the spec's thresholds: 3 / 7 / 14 / 30.
    private func flameOpacity(_ streak: Int) -> Double {
        switch streak {
        case ..<7: 0.55
        case ..<14: 0.7
        case ..<30: 0.85
        default: 1.0
        }
    }
}

private struct HabitCell: View {
    @EnvironmentObject var habits: HabitStore
    let habit: Habit
    let day: DayKey
    let today: DayKey
    let month: MonthKey

    private let cal = Theme.mondayCalendar

    var body: some View {
        let completion = habits.completion(habit, on: day)
        let isFuture = day > today
        let editable = HabitMonth.isEditable(day, today: today, cal)
        ZStack {
            if day == today {
                Rectangle().fill(Theme.lane.opacity(0.7))  // today's brighter lane
            }
            if let completion {
                RoundedRectangle(cornerRadius: 2)
                    .fill(Theme.track)
                    .frame(width: 13, height: 13)
                    .overlay(alignment: .bottomTrailing) {
                        if completion.source == .auto {
                            Image(systemName: "link").font(.system(size: 5, weight: .bold))
                                .foregroundStyle(Theme.asphalt)
                                .padding(1)
                        }
                    }
                    .transition(.scale(scale: 1.3).combined(with: .opacity))
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .strokeBorder(Theme.chalkDim.opacity(isFuture ? 0.15 : 0.35),
                                  style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                    .frame(width: 13, height: 13)
            }
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .onTapGesture {
            guard !isFuture, editable, completion?.source != .auto else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) {
                habits.toggle(habit, on: day)
            }
        }
        .contextMenu {
            if !isFuture && !editable && completion?.source != .auto {
                Button(habits.isDone(habit, on: day) ? "Amend: uncheck" : "Amend: check") {
                    habits.toggle(habit, on: day)
                }
            }
        }
        .help(completion?.source == .auto ? "Checked automatically from Strava/Health" : "")
    }
}
```

- [ ] **Step 2: Compose in HabitsView**

Replace `HabitsView.body`:

```swift
    var body: some View {
        VStack(spacing: Theme.gap) {
            Text("top strip placeholder").font(Theme.mono(10)).foregroundStyle(Theme.chalkDim)
            HabitGridView(month: month)
            Text("bottom strip placeholder").font(Theme.mono(10)).foregroundStyle(Theme.chalkDim)
        }
        .padding(Theme.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.asphalt)
    }
```

- [ ] **Step 3: Build and manually verify**

Run: `swift build && .build/debug/Pacer`
Check: with no habits yet the grid shows only the header (empty state comes in Task 12); temporarily add a habit in code if needed to see rows — or wait for Task 12's editor. Cells toggle with a spring stamp; today's lane brighter; future cells inert.

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer/HabitsView.swift Sources/Pacer/HabitGridView.swift
git commit -m "feat: monthly habit grid with toggle, streak flames, progress rail"
```

---

### Task 11: Top strip (ring, XP, rate, chain) + bottom strip (sparkline, month picker)

**Files:**
- Modify: `Sources/Pacer/HabitsView.swift`
- Create: `Sources/Pacer/HabitStripViews.swift`

**Interfaces:**
- Consumes: HabitStore derived props, `HabitMonth.successRate` / `dailyCounts`.
- Produces: `HabitTopStrip()` and `HabitBottomStrip(month: Binding<MonthKey>)` used by HabitsView.

- [ ] **Step 1: Implement the strips**

`Sources/Pacer/HabitStripViews.swift`:

```swift
import SwiftUI
import HabitKit

/// Today's ring, XP/level, success rate, perfect-day chain — one row.
struct HabitTopStrip: View {
    @EnvironmentObject var habits: HabitStore
    let month: MonthKey

    private var todaysDone: Int {
        habits.activeHabits.filter { habits.isDone($0, on: habits.today) }.count
    }
    private var todaysTotal: Int { habits.activeHabits.count }
    private var isPerfectToday: Bool { todaysTotal > 0 && todaysDone == todaysTotal }

    var body: some View {
        HStack(spacing: Theme.gap) {
            // Segmented daily ring
            ZStack {
                ForEach(0..<max(1, todaysTotal), id: \.self) { i in
                    let gap = 0.03
                    let span = 1.0 / Double(max(1, todaysTotal))
                    Circle()
                        .trim(from: span * Double(i) + gap / 2, to: span * Double(i + 1) - gap / 2)
                        .stroke(i < todaysDone ? (isPerfectToday ? Theme.ember : Theme.track) : Theme.lane,
                                style: StrokeStyle(lineWidth: 5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: todaysDone)
                }
                VStack(spacing: 0) {
                    Text("\(todaysDone)/\(todaysTotal)").font(Theme.stat(15)).foregroundStyle(Theme.chalk)
                    Text("TODAY").font(Theme.condensed(8)).foregroundStyle(Theme.chalkDim).tracking(1)
                }
            }
            .frame(width: 64, height: 64)

            // XP + level
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("LVL \(habits.level)").font(Theme.stat(16)).foregroundStyle(Theme.chalk)
                    Text("\(habits.totalXP) XP").font(Theme.mono(10)).foregroundStyle(Theme.chalkDim)
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.lane)
                        Capsule().fill(Theme.track)
                            .frame(width: geo.size.width * habits.levelProgress)
                    }
                }
                .frame(height: 4)
                .animation(.easeOut(duration: 0.4), value: habits.levelProgress)
            }
            .frame(maxWidth: 200)

            Spacer()

            stat(label: "SUCCESS RATE",
                 value: String(format: "%.0f%%",
                               HabitMonth.successRate(habits: habits.habits,
                                                      completions: habits.completions,
                                                      month: month) * 100))

            // Perfect-day chain
            HStack(spacing: 5) {
                Image(systemName: "flame.fill").font(.system(size: 13))
                    .foregroundStyle(habits.currentChain > 0 ? Theme.ember : Theme.chalkDim.opacity(0.4))
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(habits.currentChain)").font(Theme.stat(16)).foregroundStyle(Theme.chalk)
                    Text("CHAIN · BEST \(habits.bestChain)").font(Theme.condensed(8))
                        .foregroundStyle(Theme.chalkDim).tracking(0.5)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 6))
    }

    private func stat(label: String, value: String) -> some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(value).font(Theme.stat(16)).foregroundStyle(Theme.chalk)
            Text(label).font(Theme.condensed(8)).foregroundStyle(Theme.chalkDim).tracking(1)
        }
    }
}

/// Daily-completions sparkline + month browsing.
struct HabitBottomStrip: View {
    @EnvironmentObject var habits: HabitStore
    @Binding var month: MonthKey

    private let cal = Theme.mondayCalendar

    var body: some View {
        HStack(spacing: Theme.gap) {
            Button { month = month.previous } label: {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.chalkDim)

            Text(month.title(cal)).font(Theme.condensed(13)).foregroundStyle(Theme.chalk)
                .frame(width: 120)

            Button { month = month.next } label: {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain).foregroundStyle(Theme.chalkDim)
            .disabled(month.next > MonthKey(containing: habits.today))
            .opacity(month.next > MonthKey(containing: habits.today) ? 0.3 : 1)

            // Sparkline
            let counts = HabitMonth.dailyCounts(completions: habits.completions, month: month, cal)
            let peak = max(1, counts.max() ?? 1)
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(counts.enumerated()), id: \.offset) { _, c in
                    RoundedRectangle(cornerRadius: 1)
                        .fill(c > 0 ? Theme.trackDeep : Theme.lane)
                        .frame(maxWidth: .infinity)
                        .frame(height: max(2, 22 * CGFloat(c) / CGFloat(peak)))
                }
            }
            .frame(height: 24)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(Theme.sublayer, in: RoundedRectangle(cornerRadius: 6))
    }
}
```

- [ ] **Step 2: Compose in HabitsView**

Replace the placeholders:

```swift
    var body: some View {
        VStack(spacing: Theme.gap) {
            HabitTopStrip(month: month)
            HabitGridView(month: month)
            Spacer(minLength: 0)
            HabitBottomStrip(month: $month)
        }
        .padding(Theme.gap)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.asphalt)
    }
```

- [ ] **Step 3: Build and manually verify**

Run: `swift build && .build/debug/Pacer`
Check: ring segments fill as you check today's cells; XP rolls; success rate updates; ‹ › browses months and future browsing is blocked; sparkline mirrors daily totals; everything fits a 14" window without scrolling.

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer/HabitsView.swift Sources/Pacer/HabitStripViews.swift
git commit -m "feat: habits top strip ring/XP/chain and bottom sparkline strip"
```

---

### Task 12: Habit editor sheet, reorder, archive, empty state

**Files:**
- Create: `Sources/Pacer/HabitEditorSheet.swift`
- Modify: `Sources/Pacer/HabitsView.swift`, `Sources/Pacer/HabitGridView.swift`

**Interfaces:**
- Consumes: `HabitStore.addHabit/update/archive/move`, `HabitLink`.
- Produces: `HabitEditorSheet(editing: Habit?)` — nil means create. Fields: name (TextField), glyph (picker over a fixed SF Symbol set), monthly goal (stepper 1–31), link (Picker: Manual / Strava run / Steps ≥ threshold with a threshold field shown only for steps). Sheet follows the Carbide styling of `SettingsView`'s TrackCards.

- [ ] **Step 1: Implement the sheet**

`Sources/Pacer/HabitEditorSheet.swift`:

```swift
import SwiftUI
import HabitKit

struct HabitEditorSheet: View {
    @EnvironmentObject var habits: HabitStore
    @Environment(\.dismiss) private var dismiss

    let editing: Habit?

    @State private var name = ""
    @State private var glyph = "star"
    @State private var goal = 15
    @State private var linkKind = 0        // 0 manual, 1 strava, 2 steps
    @State private var stepThreshold = 10_000

    static let glyphs = ["star", "book", "figure.run", "shoeprints.fill", "drop", "moon.zzz",
                         "fork.knife", "dumbbell", "brain.head.profile", "phone", "banknote",
                         "paintbrush", "music.note", "leaf", "mouth", "pencil"]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editing == nil ? "NEW HABIT" : "EDIT HABIT")
                .font(Theme.condensed(14)).foregroundStyle(Theme.chalk).tracking(2)

            TextField("Name", text: $name).textFieldStyle(.roundedBorder)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 6) {
                ForEach(Self.glyphs, id: \.self) { g in
                    Image(systemName: g)
                        .font(.system(size: 13))
                        .foregroundStyle(g == glyph ? Theme.asphalt : Theme.chalkDim)
                        .frame(width: 30, height: 26)
                        .background(g == glyph ? Theme.track : Theme.lane,
                                    in: RoundedRectangle(cornerRadius: 4))
                        .onTapGesture { glyph = g }
                }
            }

            Stepper("Goal: \(goal)× per month", value: $goal, in: 1...31)
                .font(Theme.body(12))

            Picker("Auto-check", selection: $linkKind) {
                Text("Manual").tag(0)
                Text("Strava run").tag(1)
                Text("Daily steps").tag(2)
            }
            .pickerStyle(.segmented)
            if linkKind == 2 {
                Stepper("At least \(stepThreshold.formatted()) steps", value: $stepThreshold,
                        in: 1_000...30_000, step: 1_000)
                    .font(Theme.body(12))
            }

            HStack {
                if let editing {
                    Button("Archive", role: .destructive) {
                        habits.archive(editing)
                        dismiss()
                    }
                }
                Spacer()
                Button("Cancel") { dismiss() }
                Button(editing == nil ? "Add" : "Save") {
                    let link: HabitLink = linkKind == 1 ? .stravaRun
                        : linkKind == 2 ? .healthSteps(threshold: stepThreshold) : .manual
                    if var h = editing {
                        h.name = name; h.glyph = glyph; h.monthlyGoal = goal; h.link = link
                        habits.update(h)
                    } else {
                        habits.addHabit(name: name, glyph: glyph, monthlyGoal: goal, link: link)
                    }
                    dismiss()
                }
                .buttonStyle(.borderedProminent).tint(Theme.track)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(Theme.sublayer)
        .onAppear {
            if let e = editing {
                name = e.name; glyph = e.glyph; goal = e.monthlyGoal
                switch e.link {
                case .manual: linkKind = 0
                case .stravaRun: linkKind = 1
                case .healthSteps(let t): linkKind = 2; stepThreshold = t
                }
            }
        }
    }
}
```

- [ ] **Step 2: Wire into HabitsView**

Add state + sheet to `HabitsView`:

```swift
    @State private var editorTarget: Habit?
    @State private var showNewSheet = false
```

Add a `+` button into `HabitBottomStrip`'s trailing edge OR as an overlay button in HabitsView (implementer's call, styled like the rail's Sync button), setting `showNewSheet = true`. Attach:

```swift
        .sheet(isPresented: $showNewSheet) { HabitEditorSheet(editing: nil) }
        .sheet(item: $editorTarget) { HabitEditorSheet(editing: $0) }
```

In `HabitGridView.habitRow`, make the label area double-clickable to edit: add `.onTapGesture(count: 2) { editorTarget = habit }` via a closure/binding passed from HabitsView (`HabitGridView(month:onEdit:)` — add the parameter). Add drag-reorder with `.onMove` semantics only if trivially achievable in the non-List layout; otherwise expose ↑/↓ in the row's context menu calling `habits.move` — spec requires reordering, not drag specifically:

```swift
        .contextMenu {
            Button("Edit") { onEdit(habit) }
            Button("Move up") { habits.moveUp(habit) }
            Button("Move down") { habits.moveDown(habit) }
        }
```

Add `moveUp`/`moveDown` to HabitStore (swap sortOrder with neighbor, save).

Empty state: when `habits.activeHabits.isEmpty`, HabitsView shows a centered prompt ("No habits yet — add your first") with the `+` button, instead of grid + strips.

- [ ] **Step 3: Build and manually verify**

Run: `swift build && .build/debug/Pacer`
Check: create a few habits (one manual, one Strava-linked, one steps-linked); rows appear; edit and archive work; reordering works; steps-linked habit shows the ember "import health data" nudge when `habits.healthDataStale` (verify by having no import or an old one). Add the nudge now if not yet present: in `habitRow`, when the habit's link is `.healthSteps` and `habits.healthDataStale`, show `Image(systemName: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")` (or `arrow.down.circle`) in `Theme.ember` with `.help("Import health data for accurate results — drop an export on the Health tab")`.

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer
git commit -m "feat: habit editor sheet, reorder, archive, empty state, stale-health nudge"
```

---

### Task 13: The juice — animations, sounds, auto-stamp stagger

**Files:**
- Modify: `Sources/Pacer/HabitsView.swift`, `Sources/Pacer/HabitGridView.swift`, `Sources/Pacer/HabitStripViews.swift`, `Sources/Pacer/HabitStore.swift`

**Interfaces:**
- Consumes: `HabitSound`, `HabitStore.autoStampQueue`, `soundOn`.
- Produces: the spec's feedback moments.

Behavior to implement:

1. **Manual check** — already springs from Task 10. Add a brief white flash: overlay a `Theme.track` rounded rect on the cell that fades from opacity 0.8→0 over 0.35 s on completion insert (drive with a `@State` flash toggle in `HabitCell` set inside the tap handler).
2. **XP roll-up** — in `HabitTopStrip`, animate the XP number with `.contentTransition(.numericText())` and `.animation(.easeOut(duration: 0.4), value: habits.totalXP)`.
3. **Perfect-day moment** — in `HabitsView`, watch `habits.perfectDaySet.contains(habits.today)` via `.onChange`; when it flips true: play `HabitSound.playThunk()` (if `soundOn`), and set a `@State perfectPulse` that HabitTopStrip uses to scale the ring 1.0→1.12→1.0 with an ember glow (`.shadow(color: Theme.ember.opacity(0.6), radius: pulse ? 14 : 0)`).
4. **Level-up** — `.onChange(of: habits.level)`: when it increases, `HabitSound.playChime()` (if `soundOn`) and flip the level numeral with `.contentTransition(.numericText())` plus a one-shot ember tint on the "LVL n" text fading back to chalk over 0.8 s.
5. **Streak ignition** — in `HabitGridView.habitRow`, `.onChange` of the habit's streak crossing 3 from below: scale-pop the flame (spring, 1.4→1.0). (Track previous value with `@State` in a small wrapper view around the flame.)
6. **Auto-stamp stagger** — in `HabitsView`, `.onChange(of: habits.autoStampQueue)`: drain the queue with a `Task` that removes one completion at a time every 150 ms; each drain step triggers the cell's insert transition naturally (cells animate on `completions` change — ensure `HabitStore.runLinker` appends to `completions` WITHOUT animation, and instead HabitsView re-inserts them animated: simplest correct approach — runLinker appends to completions immediately (data truth), and the stagger drives only the flash overlays: for each queued completion, flash the matching cell at its turn, 150 ms apart, then clear the queue).
7. **Sound toggle** — small `speaker.wave.2` / `speaker.slash` button in `HabitBottomStrip` toggling `habits.soundOn`.

- [ ] **Step 1: Implement all seven behaviors above**

Flash-plumbing hint for #6: give `HabitStore` a `@Published var flashing: Set<HabitCompletion> = []`; the drain task inserts each completion into `flashing`, waits 400 ms, removes it; `HabitCell` renders the flash overlay whenever its completion is in `habits.flashing`. Manual taps can reuse the same mechanism (#1) instead of local state — one code path for both.

- [ ] **Step 2: Build and manually verify each moment**

Run: `swift build && .build/debug/Pacer`
Check each: manual stamp flash; XP roll; complete all habits today → thunk + ring pulse; add XP until a level-up → chime + flip (temporarily lower the curve if needed to see it, then revert); streak crossing 3 pops the flame; press Sync Strava (or import a health file) with a linked habit unchecked → cells stamp one by one; sound toggle silences everything.

- [ ] **Step 3: Commit**

```bash
git add Sources/Pacer
git commit -m "feat: completion juice — flashes, ring pulse, level-up chime, auto-stamp stagger"
```

---

### Task 14: Dashboard today-ring tile

**Files:**
- Modify: `Sources/Pacer/DashboardView.swift`, `Sources/Pacer/HabitStripViews.swift`

**Interfaces:**
- Consumes: `HabitStore`, the `pacerShowHabits` notification (RootView listens since Task 9).
- Produces: `HabitMiniRing` view — compact ring + "n/m today" placed in DashboardView's right-hand column (the `VStack(spacing: Theme.gap)` around line 45), as its first element. Clicking posts the navigation notification.

- [ ] **Step 1: Implement HabitMiniRing**

Append to `Sources/Pacer/HabitStripViews.swift`:

```swift
/// Compact today-ring for the Dashboard — tap to open the Habits tab.
struct HabitMiniRing: View {
    @EnvironmentObject var habits: HabitStore

    var body: some View {
        let done = habits.activeHabits.filter { habits.isDone($0, on: habits.today) }.count
        let total = habits.activeHabits.count
        let perfect = total > 0 && done == total
        return TrackCard(title: "Habits") {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Theme.lane, lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: total == 0 ? 0 : Double(done) / Double(total))
                        .stroke(perfect ? Theme.ember : Theme.track,
                                style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(done)/\(total) today").font(Theme.stat(13)).foregroundStyle(Theme.chalk)
                    Text(perfect ? "Perfect day" : "Keep going")
                        .font(Theme.body(10.5)).foregroundStyle(perfect ? Theme.ember : Theme.chalkDim)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 10)).foregroundStyle(Theme.chalkDim)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                NotificationCenter.default.post(name: .init("pacerShowHabits"), object: nil)
            }
        }
    }
}
```

(Match `TrackCard`'s actual initializer — check its definition in the codebase; if `TrackCard(title:)` takes a `@ViewBuilder` trailing closure as used in SettingsView, the above is right. If the Dashboard is space-tight, it's acceptable to shrink paddings; do not push the page into scrolling.)

- [ ] **Step 2: Place it in DashboardView**

In `Sources/Pacer/DashboardView.swift`, insert `HabitMiniRing()` as the first element of the right-hand `VStack(spacing: Theme.gap)` (~line 45). If it doesn't fit without scrolling, place it instead at the top of the left column — fitting without scroll wins.

- [ ] **Step 3: Build and manually verify**

Run: `swift build && .build/debug/Pacer`
Check: tile shows correct count, click lands on Habits tab, dashboard still fits without scrolling.

- [ ] **Step 4: Commit**

```bash
git add Sources/Pacer
git commit -m "feat: dashboard habits mini-ring tile with tab navigation"
```

---

### Task 15: Full verification pass

**Files:** none new.

- [ ] **Step 1: Run the whole test suite**

Run: `swift test`
Expected: ALL tests pass.

- [ ] **Step 2: Build the full app bundle**

Run: `zsh scripts/build_app.sh`
Expected: `Pacer.app` produced in the worktree root. Do NOT copy it to /Applications.

- [ ] **Step 3: Manual pass (launch the worktree Pacer.app)**

- [ ] Habits tab at rail position 2; grid, strips render; fits 14" window, no scroll
- [ ] Create manual + Strava-linked + steps-linked habits
- [ ] Check/uncheck today and a past day (≤7 back); locked older cell offers right-click Amend
- [ ] XP/level/success-rate/chain numbers all react correctly
- [ ] Complete everything today → perfect-day pulse + thunk
- [ ] Sync Strava → run-linked habit auto-stamps with stagger
- [ ] Month browsing: previous months render, future blocked
- [ ] Sound toggle works; quit + relaunch → all state persists
- [ ] Corrupt-file drill: replace `~/Library/Application Support/Pacer/habits.json` with garbage, relaunch → app opens empty-state, `habits.json.bak` exists
- [ ] Old installed `/Applications/Pacer.app` still launches and is unaffected

- [ ] **Step 4: Commit any fixes found, then final commit**

```bash
git add -A
git commit -m "chore: habits tab verification pass fixes"
```

Then request code review (superpowers:requesting-code-review) and, on approval, hand the decision to Noah: keep both builds, or replace `/Applications/Pacer.app`.

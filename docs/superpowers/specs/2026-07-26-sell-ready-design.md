# Pacer: Sell-Ready Design

## Goal

Take Pacer from a personal, single-user Mac app to a polished, legally compliant, directly-sold
product for data-driven runners — Mac only (no Windows port). Sequenced in three phases:

1. Bug fixes & polish
2. Multi-user architecture + compliance + sell-readiness
3. Feature completeness for the target audience (future spec, out of scope here)

This spec covers phases 1 and 2. Phase 3 (new analytics/features for serious runners) is
deliberately deferred to its own future design.

## Target customer & distribution

- **Audience**: serious, data-driven runners already using Strava who want deeper analytics
  (CTL/ATL/ACWR, race prediction) than Strava shows natively.
- **Distribution**: direct sale from Noah's own site/Gumroad — not the Mac App Store. Notarized
  DMG, one-time purchase, license key.
- **Pricing model**: one-time purchase, gated by a license key checked via Gumroad's license
  API (no custom backend/server to build or maintain).

## Phase 1 — Bug fixes & polish

Concrete known issues to fix:

1. **Records tab clipping** in the dashboard — content is cut off. Root-cause the layout
   (likely a fixed-height container or missing `ScrollView`) and fix so all records are
   visible/scrollable.
2. **Remove the share function** — delete the feature and all its UI entry points
   (buttons, menu items, sheets) entirely, not just hide it.
3. **Remove "syncs via BeamBoard" language/links** — any in-app copy or link referencing
   BeamBoard as the Strava auth source. This should disappear naturally once Phase 2's
   Strava OAuth work lands, but grep the codebase for leftover strings/links to be sure
   nothing stale remains.
4. **Oval gauge lap-tracker animation bug** — the ball/tracker currently animates in from the
   middle of the track instead of starting at the start line. Fix the animation's origin point
   so laps visibly start from the start line.
5. **General polish pass** — after the above are fixed, a focused review of the whole app
   against the existing "Carbide" design system (see project memory) for: inconsistent
   spacing/sizing, animation glitches, dead-end or unstyled states, anything reading as
   unfinished. This is a review-and-fix pass, not new feature work.

## Phase 2 — Multi-user architecture, compliance, sell-readiness

### Multi-user Strava auth

- Register Pacer's own Strava API application (separate from BeamBoard's).
- Implement a standard "Connect with Strava" OAuth flow inside Pacer; each customer
  authorizes their own account. Store the resulting token in Pacer's own sandboxed storage
  (not BeamBoard's shared token file).
- Remove the BeamBoard token dependency entirely once this is live (ties into Phase 1, item 3).

### Onboarding flow

First-launch experience for a new customer with no seeded data:
1. Connect with Strava (OAuth).
2. Explainer for the Health-tab drag-and-drop import step (what export format is expected,
   where to get it).
3. Set weekly mileage goal (no more hardcoded default carried over from Noah's own usage).

### Licensing

- Integrate Gumroad's license key verification: on first launch (or via a "Enter License"
  screen), the app validates a key against Gumroad's API and stores verified state locally.
- Decide and implement a gate for unlicensed use — either a time-limited trial or a
  feature-limited free mode (open question, see below).

### Compliance

- **Privacy policy** (static hosted page): covers Strava data usage, Apple Health import data
  handling (state clearly that imported health data stays on-device/local, per current
  architecture), and any data collected for licensing (e.g. email from Gumroad purchase).
- **Terms of use**: standard indie-app terms, including a no-medical-advice / not a licensed
  training or medical professional disclaimer, given the app surfaces training-load and
  recovery guidance.
- **Strava API Agreement compliance**: review Pacer's current data usage and branding against
  Strava's Developer Terms/Brand Guidelines now that it's a public product (e.g. required
  "Powered by Strava" attribution, restrictions on data use/display, rate limits under a
  real per-user OAuth app instead of shared personal token).

## Out of scope for this spec

- Windows support (explicitly dropped).
- New analytics/features beyond what exists today (deferred to a future "feature
  completeness" spec).
- Mac App Store submission (not the chosen distribution channel).
- Subscription billing (pricing model is one-time purchase).

## Open questions

- Exact license gate behavior for unlicensed launches (trial length vs. feature-limited free
  mode) — to be decided during implementation planning if not resolved before.
- Whether Gumroad license checks require network access at every launch or can cache
  verification locally after first success (affects offline usability).

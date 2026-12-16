# Tally Book 1.4.0 · Mac (11) and iPhone (9) · December 16, 2026

Mac build 11 puts navigation, actions and the book switcher in a vertical left sidebar. ⌘3 opens Overview.

Mac build 10 removes Weekly Review. Flagged statement files remain on Home. Type **bills** in ⌘K to open Recurring items.

Home now links posted spending to its purchases. A category opens its share of the list. When matching statements and rates cover comparable periods, select the change beneath the total and then either period’s category amount. Otherwise check the named account or missing rate. Choose a category before deciding whether to remember the merchant. Undo reverses both changes together.

The optional Everyday budget tracks one group of expense categories for a single month. The remaining amount appears once coverage, categories and exchange rates are complete. Detailed budgets, cash balances and forecasts are unchanged. Earlier books start with no everyday targets.

On iPhone, saving one account leads to **Add purchase** and **Import statement**. The preview shows the account and entries, with CSV settings available when needed. Only a separate import confirmation writes transactions. Mac and iPhone books remain independent. The phone still accepts read-only copies of Mac backups.

For Mac build 10, the debug suite passed 388 tests with two optional live checks skipped. Native checks covered Home, statement warnings, Recurring items, spending totals, lock, categorization and the budget.

For build 9, the debug and optimized Mac suites each ran 390 tests with 388 passing and the same two optional live Maple checks skipped. All 17 packaged helper checks and 42 Mac interaction assertions passed. The full 22-test iPhone SE simulator suite passed in light mode. All 10 selected checks passed with the optimized build on an iPhone 17 simulator in dark mode. The locally signed Apple Silicon Mac download passed strict signature verification after extraction and opened an on-screen window using an empty test directory. Tests used fictional data.

This is a local review build. Distribution requires Apple signing and provisioning for iPhone and Developer ID signing and notarization for Mac. Real-vault access, physical-device authentication, VoiceOver and live online services were outside this verification.

## Tally Book for Mac 1.3.0 (6) · December 12, 2026

Open a date and click a day, start typing or use the arrow keys. Return chooses a date and Escape closes the calendar without discarding the rest of an edit. Select the month heading to jump farther. Transaction filters highlight the full range and offer one-click periods. The purchase planner marks payments and income on the days they occur. Hover over a marked day or move to it with the keyboard for the details.

The app now uses the local calendar day for today and preserves the day recorded in the book across time zones. Imports flag invalid dates for correction. Month selectors, statement periods, goals and recurring days use controls tailored to those tasks. The iPhone companion now has a native opening balance calendar that adapts to large text.

The release suite ran 370 tests against the packaged helper with 368 passes, two optional live Maple checks skipped and no failures. All 17 installed helper checks and 54 native Mac interaction checks passed. The iPhone 17 Pro simulator passed nine UI tests. Both date tests also passed on an iPhone SE simulator.

This locally signed build is for feedback. Tests used fictional books. The installed app launched and macOS reported a window, but the window was off screen and accessibility inspection was unavailable. The iPhone changes were tested in simulators only. Public distribution still needs Developer ID signing, notarization, stapling and testing on a clean Mac.

## Tally Book for Mac 1.2.0 (5) · December 12, 2026

The new cash outlook on Overview shares a purchase planner with Weekly Review. It projects the lowest combined cash balance over the next 30 days, shows the date and supporting entries, and compares the result with goal reservations. A scenario never posts a transaction. Check individual account balances, pending entries and unrecorded obligations before acting.

The release suite ran 357 tests with 355 passes, two optional live Maple checks skipped and no failures. This includes dated cash flows, incomplete valuations, selected import totals, report and budget filters, stale edits, vault selection, statement connection undo and 100,000-row fixtures. On a fictional account, native checks showed the low moving from $300 to $800 when a $500 purchase was moved past payday. The goal reserve was $500. The planner closed on lock without writing a purchase.

This is a locally signed Apple Silicon build for feedback. Native checks used fictional data. They do not establish the usability of personal sign-in, live bank sync, the optional AI runtime or the iPhone companion. The public release path still requires Developer ID signing, notarization, stapling and testing on a clean Mac.

## Tally Book for Mac 1.1.0 (4) · December 12, 2026


The local release suite executed 327 tests with 325 passing, two optional live Maple checks skipped and no failures. It used the signed MCP helper for the Unix broker integration test. ReleaseSafetyTests covers amount syntax, position identity, lock cleanup and posted evidence. The fixture with 100,000 rows and the import fixture with another 100,000 existing rows both passed.

Native synthetic checks covered creating the first account, rejecting an ambiguous amount and saving the correction, updating a holding without creating another position, clearing search on lock, inspecting merchant evidence and drilling into a report month. The last changes after that UI pass use today's date for newly created demos and suppress an irrelevant Plan hint when no allocations exist.

This evidence applies to local Mac use. It does not certify a live bank connection, live model responses, personal-vault authentication, the iPhone companion or public distribution. Distribution still requires Developer ID signing, notarization, stapling and clean-Mac testing.

## Historical local release record

Release acceptance completed on 2026-10-30.

Appearance update on 2026-10-30: prominent System / Light / Dark controls are available in Settings, including before onboarding or while locked. ⌘, opens Settings. The preference persists locally and applies across the application, sheets, and native file panels. Release build, native appearance checks, restart persistence, and strict signature verification passed; the distribution ZIP has been refreshed. See artifacts/appearance-verification.json.

Native application and bundled MCP helper: `dist/Tally Book.app`. Standalone helper: `dist/tallybook-mcp`. Source, fictional fixtures, reproducible build scripts, and documentation are complete.

## Verified
- Optimized release suite: **115 tests, zero failures**, including local Vision OCR, exact financial math, SQLCipher, portable backup restoration, permissions, safe undo, and concurrency.
- Final packaged MCP helper: **14/14 protocol probes** plus repeated real Unix IPC integration across three helper processes and two encrypted stores.
- Strict deep signature verification passed. Both executables are arm64. Dynamic dependencies are system frameworks/libraries; SQLCipher is compiled in.
- 100k existing +100k incoming transaction stress: CSV preview0.905s, reviewed in-memory atomic import1.765s (excludes encrypted persistence and UI rendering). Encrypted durable single edit at100k:1.154–1.155s. Conditions and limits in docs/PERFORMANCE.md.
- Native app exercised with fictional data: environment switching/isolation/locks, exact42.17 transaction editing, tags, CSV import, generated/editable budget, house-goal recalculation/save, keyboard search, saved views, quit/restart, compact/light/dark layouts.

## Repairs completed
Decimal serialization corruption; quadratic audit/import paths; schema defaults; historical snapshots; stale import conflicts; malformed/locale-ambiguous amounts; duplicate institution-ID integrity; scope and undo checks; compact sidebar/table layout; goal accessibility; editing-profile sheet initialization; source attachment fingerprint check; unlock cancellation race.

## Final acceptance
Post-package native UI checks passed after the Mac was unlocked: editing connections start with editing selected; opening a read-only connection afterward resets the mode correctly; goal cards expose a single button with funding and target details and open the correct editor; ⇧⌘N opens the new-environment form. Package signatures, ZIP integrity, and executable hashes match the tested release. The normal application launches to a clean Welcome screen.

## Handoff
See docs/QUICKSTART.md, docs/IMPORTS.md, docs/MCP.md, and ACCEPTANCE.md. No real financial data was used. Reporting currency is USD; cross-currency transfers, live feeds, direct bank-login sync, cloud sync, trading, tax filing, and automatic cross-environment consolidation are outside this release. The binary is locally signed and not notarized for public distribution.

The isolated temporary-data QA process was stopped before handoff. The updated packaged app is open normally at Settings, using the permanent local Application Support/Tally Book directory, with the original Light preference restored after appearance testing. Create the first personal environment from Overview or the environment switcher; no fictional QA records or agent credentials were added to that store.

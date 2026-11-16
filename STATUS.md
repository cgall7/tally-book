# Tally Book — current readiness pending QA

The sections below preserve historical release evidence from 2026-10-29/30. They do not certify the current source or packaged artifacts.

Current source includes optional SimpleFIN bank access and local AI workflows beyond that acceptance scope. Fresh automated, network-boundary, and native workflow checks are required before a current local-use verdict. Public distribution also requires Developer ID signing, notarization/stapling, and clean-Mac Gatekeeper verification; the supplied build remains locally signed.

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

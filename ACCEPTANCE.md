# Historical release acceptance — Tally Book 1.0

This record preserves October evidence. It is not fresh acceptance of current source, optional SimpleFIN/local AI workflows, or current distribution artifacts. Re-run the complete package suite and packaged/native workflows against an identified commit and artifact hashes before issuing a current verdict. Public distribution requires separate signing/notarization and clean-Mac Gatekeeper acceptance.

Verified on Apple Silicon, Xcode 26.6 / Swift 6.3.3, macOS user session. Automated release verification completed on 2026-10-29; final native UI acceptance completed on 2026-10-30. Tests use fictional data in isolated temporary stores. No personal financial records were imported or altered.

## Automated evidence

The complete optimized release suite passed **115 XCTest cases, zero failures**, in 5.649 seconds of test execution. The suite includes a real official-SDK MCP helper subprocess, Unix broker, router, and two encrypted fixture vaults; it does not substitute a mock persistence layer for that integration. The freshly packaged helper also passed **14/14 stdio protocol probes** and a repeated live three-helper/two-vault IPC integration. `codesign --verify --deep --strict dist/Tally Book.app` passed. Logs are retained in `artifacts/`.

| Area | Evidence | Result |
| --- | --- | --- |
| Native build | SwiftUI app and official MCP SDK helper compile for arm64; packaged `.app` launches | Passed |
| Environment isolation | Separate encrypted stores, immutable IDs, wrong-environment refusal; native switch/lock check | Passed |
| Encryption | SQLCipher runtime version, roundtrip, wrong-key and ordinary SQLite rejection | Passed |
| Exact money | Ordinary cents and high-precision fractional values across create, edit, audit, undo, reopen | Passed |
| Daily finance | Card purchase/payment, transfers, mortgage principal/interest, split/refund, pending state, balanced postings | Passed |
| Imports | CSV mapping/quoting/locale/signs, OFX/QFX, native text-PDF and scanned-PDF OCR, provenance, dedup, conflicts, atomic failure | Passed |
| Import identity | Exact duplicate IDs dedup; conflicting IDs and ambiguous pending matches blocked; incoming transfers dedup in originating account | Passed |
| Budget | Completed-month medians, observed zero months, missing-income semantics, transfer exclusion; native proposal adjustment/save | Passed |
| Portfolio | Snapshot replacement/history, same-day anchors, buys/splits, cash linkage, dates and FX, explicit valuation method | Passed |
| Goals | Restricted-account eligibility, no double allocation, zero-growth projection, house assumptions; native recalculation/save | Passed |
| MCP controls | Read-only/scopes/accounts, strict decimal/revision parsing, dry runs, stale conflicts, concurrent retries, lock/revoke, safe undo | Passed |
| Recovery | Encrypted backup, wrong password/corruption, restore-as-new identity, stripping credentials, saved views/mappings/attachments/reopen | Passed |
| Performance | 100k ledger + 100k incoming CSV; encrypted 100k edit/reopen benchmark | Measured; see PERFORMANCE.md |

## Native UI evidence

The actual packaged application was operated through macOS accessibility controls, not only SwiftUI previews:

- Created a second fictional environment; switching locked the original; a new tagged transaction in the second environment did not appear in the first (318 versus 317 records).
- Entered `$42.17`, saved it, reopened the editor, and verified the exact field remained `42.17`. Fixed the decimal defect discovered in the first build.
- Selected the supplied checking CSV through a native file chooser, reviewed seven rows, and committed them. The ledger increased from 317 to 324 transactions.
- Generated the budget proposal, changed groceries to `$500`, accepted it, and verified planned and remaining amounts changed.
- Changed the house goal contribution from `$2,400` to `$3,300`; projected funds changed to `$180,800` and persisted.
- Inspected Overview, Transactions, Budget, Portfolio, Goals, Reports, Settings, and account-style environment switching in light/dark appearances.
- Resized the app from a 1440×900 desktop window to approximately 1000×732. Fixed sidebar clipping and transaction column retention; the release displays all amount columns and the lock control at compact size.
- Used ⌘N and ⌘F; saved a filtered view; quit and restarted the same signed release; verified locked startup, successful fictional-vault unlock, and restoration of the saved query (24 matching transactions).
- Inspected agent scopes/account limits and goal accessibility descriptions. Verified the final packaged editing-connection form starts with editing selected and a subsequently opened read-only form resets to read-only. Cancelled both forms without creating credentials.
- Verified each goal card exposes one button with funding, progress, target date, and an editing hint. Activating the house goal opens its correct editor and saved assumptions.
- Used ⇧⌘N to open the new-environment form; confirmed creation is disabled while the name is blank, then cancelled.
- Stopped the isolated QA app, launched the package normally, and verified the clean Welcome screen using permanent local storage. Left this normal app open for first use.

Screenshots: `artifacts/screenshots/overview-dark-compact.png`, `artifacts/screenshots/transactions-dark-compact.png`, `artifacts/screenshots/agent-editing-profile-final.png`, and `artifacts/screenshots/welcome-final.png`.

The final package integrity review confirmed strict app/helper signatures, executable hashes, ZIP checksum/CRC and executable modes, matching bundle contents, and absence of QA vaults or credentials in the bundle. No source or binary changes were needed after these final UI checks.

## Boundaries of this evidence

### Appearance update — 2026-10-30

The later appearance update passed a release build and direct native UI checks: first-run Settings access through the sidebar and ⌘,; immediate Light/Dark switching; System resetting Light to the current macOS dark appearance; Dark persisting after quit/relaunch; and matching Dark appearance in a SwiftUI environment sheet and native restore-file panel. Panels were cancelled without creating environments or importing records. The original Light preference was restored and Settings left open. Screenshots are `artifacts/screenshots/appearance-light.png` and `artifacts/screenshots/appearance-dark.png`.

The app and ZIP were repackaged and strict signature verification passed. The unchanged MCP helper retains its previously tested hash. Earlier full-suite results describe the release baseline; this UI-only update was verified with the focused native checks above. Current app hash and evidence are in `artifacts/appearance-verification.json`. Automatic macOS day/night switching was not simulated; System clears the app override to use native live inheritance.

### General boundaries

The final post-package visual spot checks passed after the user unlocked macOS. Accessibility roles and descriptions were inspected, but this is not a complete VoiceOver usability audit. Native backup password/file panels were not used to create a real user's backup; the full encryption/restore path was exercised with temporary fixture data.

Automated tests do not prove universal bank PDF compatibility, compatibility with every MCP host, notarization, or performance on every Mac. The supplied binary is Apple Silicon and locally signed. Runtime financial workflows require no network service; the historical source inspection reported no telemetry or runtime HTTP calls in the then-reviewed source, but no network packet-capture audit was performed.

See `docs/QUICKSTART.md` for operational limits and `docs/PERFORMANCE.md` for measured conditions. Reporting currency is USD; cross-currency transfers are rejected; quotes are manual/imported; available goal funds do not subtract future bills. A 100k-record durable edit takes about 1.15 seconds in the measured release build and can briefly pause the UI.

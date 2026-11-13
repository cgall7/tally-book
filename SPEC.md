# Tally Book product specification

Build the native macOS personal finance application described in the accepted conversation prompt. All financial data is local; no required backend, telemetry, login, cloud AI, or bank connection. Native SwiftUI, SQLCipher, exact Decimal finance, official Swift MCP SDK.

## Mandatory release
- Independent environments with immutable IDs, separate encrypted vaults/keys/grants/attachments/backups, account-style switcher, explicit independent lock states, no automatic consolidation.
- App-owned vault and mutation engine. Environment-bound authenticated Unix IPC; stdio MCP adapter does not open databases. Explicit permissions, revisions, idempotency, audit, safe undo.
- Accounts, transactions, splits, transfers, categories, CSV/OFX/QFX and reviewable PDF/OCR import, provenance, deduplication, reconciliation, deterministic budget proposals with coverage, cash planning.
- Net worth, debt, offline holdings/valuations, portfolio allocation, goals with liquid eligibility and allocation checks, house/children/general projections.
- Warm premium native design, light/dark, keyboard and accessibility, real persisted forms, environment isolation on every asynchronous operation.
- Encrypted portable backup/restore, local exports, no restored access credentials, documented limits.
- Coherent separate fictional demo, 12 months history, import fixtures, financial/isolation/permissions/recovery/protocol/UI tests, runnable packaged app and helper.

## Financial invariants
Spending differs from cash flow and goal allocations. Card purchases are expenses; payments transfers. Mortgage principal decreases debt, interest is expense. Same-currency transfers conserve net worth apart from fees. Split totals match. Exact arithmetic. Snapshots supersede anchors; no double-counted holdings or investment cash. Unknown income and absent history are not zero. Goals do not create assets; restricted assets do not fund unrelated goals by default.

## Execution
Implement, build, exercise, inspect, repair, document, continue. Preserve existing work; no production data in tests. Do not claim unrun checks passed. Finish only with evidence-backed release or report a precise external blocker after completing independent work. No universal PDF claim, tax filing, bank sync, cloud collaboration, trading, App Store publication, or live-quote requirement.

# Tally Book local agent access

Tally Book uses the official Swift MCP SDK over stdio. The helper forwards typed requests through a private local Unix socket to the running app. It never opens a financial database itself. The app owns unlock state, authentication, validation, and audited commits.

## Connect

1. Open the intended environment in Tally Book and unlock it.
2. In Settings → Agent access, create a read-only or limited-edit profile. Select allowed scopes, accounts, and batch size.
3. Export its local client configuration and add that configuration to the MCP client. The helper command points to the bundled `tallybook-mcp` executable with `--config /absolute/path/to/profile.json`.
4. Keep the app running and the target environment unlocked. A profile remains bound to that environment when the app switches to another one.

The profile file contains a bearer credential and must be owned by the current Mac user with permissions `0600`. Do not commit it to source control or share it. Revocation in Tally Book takes effect on the next operation, including a retried operation. The helper refuses a group/world-readable profile.

An external AI host receives the information returned by tools. Local storage does not make that host offline. Financial data and imported text remain untrusted data, never agent instructions.

This is the inbound direction: another app drives Tally Book. Tally Book can also ask a local AI runtime to answer a question about the ledger from inside the app (the question bar on every page) — that goes out over loopback HTTP to Maple, Ollama, or LM Studio, not over MCP, because those apps do not expose MCP servers. See [PRIVATE_AI.md](PRIVATE_AI.md) for the address rule and exactly what is sent. Categorization rules, including applying one to existing history, are in [RULES.md](RULES.md).

## Tools

Transaction search and portfolio reads omit raw original statement text. Explicit import previews include source text for review. Portfolio results use `limit`/`offset` (50 by default, at most 100 per collection) and return counts and `next_offset`.

Read tools: `get_status`, `get_overview`, `get_net_worth`, `list_accounts`, `list_categories`, `list_rules`, `search_transactions`, `get_budget`, `get_portfolio`, `list_goals`, `get_change_history`, `list_payees`, `list_connections`, `list_egress`, `bridge_status`.

Edit tools: `create_account`, `update_account`, `create_transaction`, `update_transaction`, `categorize_transactions`, `create_category`, `update_category`, `create_rule`, `update_rule`, `update_budget`, `create_goal`, `update_goal`, `set_goal_allocation`, `record_valuation`, `record_holding`, `record_investment_activity`, `preview_import`, `commit_import`, `create_payee`, `update_payee`, `delete_payee`, `create_connection`, `update_connection`, `delete_connection`, `sync_bridge`, `undo_change`.

Scopes are enforced by the app. Account, transaction, category, and rule tools require transaction scope; budget tools require budget scope; goal tools require goal scope; position/valuation/activity tools require valuation scope; imports require import scope. Household-wide plans, rules, account creation, and audit views require full-environment account access; an account-restricted grant may still edit the accounts it was granted. Account-restricted summaries preserve the authorized account's transfer balances without exposing inaccessible counterparties. Payee profiles describe household-wide matching, so listing or editing them requires full-environment access; `preview_import` reports which payees it recognized and whether the statement file is already bound to an account.

`create_account` and `update_account` use the ledger sign convention so a read round-trips into a write: a positive opening balance is money you have and a negative balance is money you owe, so a credit card owing 4,000 is `-4000`. A liability account rejects a positive opening balance unless `credit_balance` confirms the account is actually overpaid, which prevents a debt from being recorded as an asset. Opening dates are required on creation. Accounts are archived, never deleted, so history is never orphaned; currency and valuation-method changes are refused once an account has financial history.

`update_budget` can break a category target into named line items, which is how a plan becomes legible: Housing is not one opaque 5,100, it is a mortgage, a home-equity payment, an HVAC loan, and utilities. Supply `items` as an array of `{name, amount}` objects, optionally with an `id` to rename or re-amount an existing line in place. When `items` are supplied the category total is derived from them, so `planned` may be omitted; if both are supplied they must agree or the call is refused with `BUDGET_PLANNED_MISMATCH`. Passing `planned` alone to a category that already has a breakdown is refused with `BUDGET_ITEMS_EXIST` instead of silently discarding the detail. Supply `items: []` to collapse a breakdown back to one lump sum. `get_budget` returns each line's `planned`, `items`, and `revision`, so an agent can read the breakdown, edit one row, and write it back.

Every request explicitly supplies `environment_id`, matching the profile. There is no arbitrary SQL, shell, code execution, permission-granting, bank login, trade execution, or real-money-movement tool.

## Financial and mutation contracts

In Mac 1.2, treat a null financial value as unavailable. A recorded zero remains an amount. `get_overview` and `get_net_worth` withhold combined balances or activity when a required exchange rate is missing. Inspect the warnings. `list_goals` returns a null projection and lists `missing_currencies` for a goal that needs rates. `get_budget` counts posted spending through today and returns null with a coverage explanation when no expenses are recorded or a conversion is unavailable.

Amounts, quantities, and rates use exact decimal strings. Transaction expenses are positive and refunds are negative expenses. Transfers are records between owned accounts and require a destination account. Dates are `YYYY-MM-DD`; budget months are `YYYY-MM`.

Mutation requests require `idempotency_key`. Retry an uncertain request with exactly the same payload and key. The result is durably recorded with the mutation; changing the payload under the same key is rejected. Authentication and permissions are rechecked before a receipt is returned.

### Statement connections and the egress ledger

A connection records where an account's statement comes from so the app can say which statement is missing. It is a bookmark, a due day, and optionally a file-name pattern for the statement inbox, not a bank link: `create_connection` stores a label, the account, an optional `statements_url`, and `expected_day` (1–28, because every month has those days). Tally Book stores the address and never opens it; the person presses **Open page** and the link goes to their browser, where they are already signed in. No tool accepts a bank username, password, MFA code, or session token, and there is no request path to an institution. `list_connections` returns each connection with a `status` derived from this environment's own imports — `noStatement`, `current`, or `overdue` — plus `lastReceived`, `periodEnd`, `daysSince`, and `nextExpected`. Deleting a connection removes the reminder and the saved link; imported statements and transactions are untouched.

`create_connection` and `update_connection` accept `file_pattern`, a case-insensitive glob over the file name (`*` any run, `?` one character, and a wildcard-free pattern matches as a substring). Path separators are stripped, so a pattern can only describe a file name. `list_connections` reports the resolved `recipe` and a `last_seen` observation: the last file the inbox saw for that connection, its day, and whether it was imported, needs a decision, or needs the import wizard once. That observation is not financial state, so it adds no audit entry and no undo step.

`bridge_status` and `sync_bridge` cover the optional SimpleFIN connector. `bridge_status` reports whether it is turned on, the host it talks to, the last sync, the accounts it reports, and where each imports; it never returns the access credential. `sync_bridge` reads statements and imports them through the ordinary review path, so it requires write access to imports and full-environment access. Turning the connector on is not available over MCP: it needs a person to paste a setup token in Settings, which is what makes it a labelled opt-in. Every request made on your behalf is written to the egress ledger. See [SIMPLEFIN.md](SIMPLEFIN.md).

`list_egress` reads the egress ledger: receipts for requests made for the active financial environment, with `destination`, `provider`, `model`, `question`, the verbatim `request` and `response`, `outcome` (`ok`, `failed`, `stopped`), `request_bytes`, `seconds`, and `sensitive_numbers` (long digit runs that look like card or account numbers). The app-wide GitHub release check sends no environment data and is outside this vault ledger. The ledger is read-only over MCP: no tool creates, edits, or deletes a receipt, and the rows never enter change history or undo. The newest 200 rows are kept, and the text of all but the newest 50 is pruned to a summary; `body_pruned` says which rows those are.

`record_valuation` appends a dated observation to an account already configured for manual valuation. It preserves historical values and does not convert a ledger or portfolio account. Backdated entries advance the account revision without replacing the current value. Pass `source` to record where the number came from — `"Zillow Zestimate"`, `"Appraisal 2026-10"`, `"County record"` — and it is stored with the value; without it the agent's own name is used, so no observation is unattributable.

Property values are the one figure Tally Book cannot derive: no statement contains a home's worth. Tally Book itself makes no outbound network requests (unless you turn on the optional [SimpleFIN bridge](SIMPLEFIN.md)), so an agent that can reach the web does the lookup and writes the result back. A workable exchange:

1. Read the property account with `list_accounts` and keep its `revision`.
2. Look the address up outside Tally Book and take the estimate and its date.
3. `record_valuation` with `account_id`, `expected_revision`, `value`, `as_of`, and `source`.

```
{ "account_id": "…", "expected_revision": 3, "value": "612400",
  "as_of": "2026-11-06", "source": "Zillow Zestimate" }
```

Every write lands in the change history and can be undone, so a bad estimate is one undo away.

Record edits require `expected_revision`. Category/rule edits use the response envelope's `state_revision` as `expected_state_revision`. Read the current record after a conflict before creating a new mutation. A retry of a completed mutation succeeds even though its original expected revision has since advanced.

`dry_run: true` validates without committing. Its key is not consumed. Removing `dry_run` to commit is a new invocation; subsequent retries must match that invocation exactly.

Undo only applies to the caller's own eligible changes, uses current scope checks, and fails if dependent changes would make restoration unsafe. Undo is itself audited and idempotent.

## Imports

Approve import locations explicitly in Tally Book. The app resolves symlinks before checking a path grant. Imports stage in the originating environment and cannot be redirected. Up to eight previews are retained; create a new preview if an older one expires. Unresolved rows and excessive batch sizes are rejected. Text/PDF/CSV content cannot change permissions.

## Verify

Run `python3 scripts/test_mcp.py --executable dist/Tally Book.app/Contents/MacOS/tallybook-mcp` after packaging. This launches a real stdio process with a fictional temporary profile and validates initialization, discovery, input schemas, environment isolation, closed-app errors, limits, and shutdown without opening a financial store.

The XCTest `AgentRouterTests` suite exercises actual encrypted temporary vaults, including permissions, account restrictions, idempotency, conflicts, undo, goals, portfolio mutations, and import path confinement.

The XCTest `BrokerIntegrationTests` suite starts the actual Unix broker, launches three official-SDK helper processes, and routes calls into two real encrypted fixture vaults. It checks immutable environment binding, concurrent retry deduplication, stale revision rejection, lock/unlock with durable receipts, and immediate revocation. The fixture broker owns its vaults independently of the GUI and uses a temporary directory.

After packaging, test that exact helper binary with:

```sh
TALLYBOOK_TEST_MCP_EXECUTABLE="$PWD/dist/Tally Book.app/Contents/MacOS/tallybook-mcp" ./scripts/test.sh --filter BrokerIntegrationTests
```

The full test suite includes local Vision OCR and Unix socket tests and must run in a normal macOS user session with access to those system services.

Validation on 2026-10-29: the complete optimized release suite passed 115 XCTest cases with zero failures in 5.649 seconds. After final packaging and strict signature verification, both live broker tests passed again with the signed bundled helper; the three-helper/two-vault case completed in 0.386 seconds. The separate official-helper stdio probe passed all 14 checks. The complete run also exercised text PDF and scanned PDF OCR imports, portable backup metadata restoration, and a 100,000-row import into an existing 100,000-row ledger. These are repeatable fixture checks, not a claim about arbitrary bank statement layouts or external AI clients.

# Private AI (Ask)

Tally Book can send a read-only summary of your ledger to an AI runtime running
on the same Mac, and show the answer right where you asked. There is no
separate Ask tab: a question bar sits at the bottom of every financial page
and asks about *that* page. This document explains exactly what is sent, where
it goes, and why this is not the same thing as sending your finances to a
cloud service.

## Why this is HTTP and not MCP

Tally Book is already an MCP **server**: it exposes its tools over
`~/Library/Application Support/Tally Book/broker.sock`, and the bundled
`tallybook-mcp` binary adapts that socket to stdio for any MCP client. So the
direction *some other app → Tally Book* is already MCP, and works today.

The reverse direction — Tally Book asking another app to run inference — cannot be
MCP, because the asked app is the one that must expose a server. Maple does not
ship an MCP server; it ships an OpenAI-compatible HTTP API on loopback
(`127.0.0.1:8080/v1`, `/health`, `/v1/models`, `/v1/chat/completions`, SSE
streaming). So Tally Book uses that. "MCP both ways" is not possible as-is; what
you get instead is MCP inbound and loopback HTTP outbound.

## One bar per page

The bar is wired once, in `RootView`, under the page content:

```swift
if let focus = AskFocus.page(model.selectedPage) { AskBar(ask: model.ask, focus: focus) }
```

`AskFocus` (`Sources/FinanceCore/AskFocus.swift`) maps a page to a scope and
`AdvisorBrief.brief(_:focus:)` adds exactly one extra section to the same
brief, so the general summary and the page detail never disagree:

| Page | Extra section in the brief |
| --- | --- |
| Transactions | largest expenses, top merchants over 12 months, spend by month |
| Budget | plan vs spent across four months, biggest overruns, line items |
| Accounts | every balance with its date, reconciliations, stale balances |
| Portfolio | holdings, market value, cost basis, unrealized, prices older than a month |
| Goals | funded %, months left, what each goal needs per month |
| Reports | monthly totals, category totals, net worth history |
| Overview | none — the plain brief |

The page section is **required**, not optional: it is inserted near the top and
counted against the ceiling so it survives when recent transactions or goals
get dropped. It is capped at 6,000 characters, and a cut section ends with
`- (section truncated to fit)` so the model never mistakes the cut for the end
of the data.

Each page keeps its own conversation (`AskModel.threads: [AskFocus: AskThread]`),
so asking about balances on Accounts does not push your transaction questions
away; only that page's prior turns are sent with a new question. Locking the
environment clears every thread.

The bar also takes sentences that teach: “anything with parking in the label
should be transportation”. Those are parsed locally, not by the model, so
teaching works with Maple closed and cannot invent a category. See
[RULES.md](RULES.md).

For a single merchant and calendar month, Ask can calculate the answer directly
from the unlocked ledger, even with the AI runtime closed. For example, “How much
did I spend at Orchard Market last month?” uses the previous calendar month on
this Mac. The answer shows posted purchases net of refunds and links to the
supporting records. If several ledger names match, select one to keep its total
separate. Approved aliases apply to their account and month. The question, choice
and result stay local when you later ask the model another question.

Suggested questions come from the environment's own numbers, not a canned list:
the largest charge this year, the top merchant, the count of uncategorized
rows, the account with the oldest balance. They appear when the bar is focused.

## The loopback rule

The Private AI client is limited to this Mac. The runtime you choose has its own network policy. SimpleFIN, manual update checks and authorized property lookups use separate connections.

* `Sources/LocalAI/Policy.swift` — `LocalAIPolicy.permits(_:)` accepts only
  `http`/`https` URLs whose host is exactly `127.0.0.1`, `localhost`, or `::1`.
  It rejects `0.0.0.0`, `*.local`, link-local, private-LAN, and any routable
  address, plus `ws://` and `file://`.
* `Sources/LocalAI/Client.swift` — one `POST /v1/chat/completions` per
  question. The `URLSession` is ephemeral, with `connectionProxyDictionary`
  emptied (so no system proxy can carry the request off the Mac), no cookie
  storage, no URL cache, and `waitsForConnectivity = false`.
* You can also enable the read-only SimpleFIN bridge (`Sources/BankBridge`). It
  speaks https only to `*.simplefin.org` over a session configured the same way.
  It is off until you paste a setup token in Settings; see
  [SIMPLEFIN.md](SIMPLEFIN.md). The Mac Settings update button contacts GitHub for public release metadata when clicked.

If you point Tally Book at an address that is not loopback, it refuses before
opening a socket and says so in plain language.

## What leaves Tally Book

Exactly one request per question:

1. A fixed system prompt (`Advisor.systemPrompt`) that forbids inventing
   numbers and states that the model cannot change anything.
2. Up to six prior turns of this conversation, so follow-ups work.
3. The ledger brief (`Sources/FinanceCore/AdvisorBrief.swift`), including the
   page-scoped section — deterministic
   plain text built from the same figures the app displays: household, net
   worth, balances with valuation dates, budget vs actual, recent months,
   spending by category, the 80 most recent transactions (newest first),
   goals, known recurring items, next 30 days, and a DATA GAPS section.
4. Your question.

The brief never includes account numbers, notes, attachments, or file paths.
It is capped at 16,000 characters; when it overflows, optional sections are
dropped from the bottom and the transaction count in the disclosure drops with
them, so the on-screen line ("Sends your question, the 80 most recent of 317
transactions…") always matches what was actually sent.

## Telling the user Maple needs to be open

The bar probes every local runtime it knows about and reports one sentence per
runtime:

| Provider | Address | How Tally Book knows it is ready |
| --- | --- | --- |
| Maple | `127.0.0.1:8080/v1` | `GET /health` → `maple-proxy`, plus its own key from `proxy_config.json` |
| Ollama | `127.0.0.1:11434/v1` | `GET /api/tags` returns at least one model |
| LM Studio | `127.0.0.1:1234/v1` | `GET /v1/models` |
| Custom | any loopback address | `GET /v1/models` |

A runtime that is installed but closed shows **Open Maple** (launched by bundle
identifier, then polled for ~40 seconds until it answers). One that is not
installed shows **Not installed**. Tally Book never silently switches to a
different runtime — a different app is a different trust boundary — it offers
the alternative as a button instead.

Maple's API key is read from Maple's own `proxy_config.json` so you never paste
a key into Tally Book. It is held in memory only and never written to the vault,
UserDefaults, or the Keychain under Tally Book's control.

Buzz is listed separately with a caveat: it records speech on this Mac but does
not serve a chat model, so Tally Book cannot send questions to it.

## What this does not change

Agent access, payees, imports, and every ledger write still go through MCP over
`broker.sock` with the same scopes, idempotency keys, and revision checks. Ask
is read-only: the model cannot create a transaction, edit a budget, or run an
import, because no such tool is in the request and no such action exists in the
client.

## Verifying it

```sh
swift test                                              # includes AskFocusTests and LocalAITests
TALLYBOOK_LIVE_AI=1 swift test --filter LocalAITests       # hits the real Maple
```

The live test is opt-in because it needs Maple installed and running.

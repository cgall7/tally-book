# Private AI (Ask)

Hearth can send a read-only summary of your ledger to an AI runtime running
on the same Mac, and show the answer in the Ask page. This document explains
exactly what is sent, where it goes, and why this is not the same thing as
sending your finances to a cloud service.

## Why this is HTTP and not MCP

Hearth is already an MCP **server**: it exposes 35 tools over
`~/Library/Application Support/Hearth/broker.sock`, and the bundled
`hearth-mcp` binary adapts that socket to stdio for any MCP client. So the
direction *some other app → Hearth* is already MCP, and works today.

The reverse direction — Hearth asking another app to run inference — cannot be
MCP, because the asked app is the one that must expose a server. Maple does not
ship an MCP server; it ships an OpenAI-compatible HTTP API on loopback
(`127.0.0.1:8080/v1`, `/health`, `/v1/models`, `/v1/chat/completions`, SSE
streaming). So Hearth uses that. "MCP both ways" is not possible as-is; what
you get instead is MCP inbound and loopback HTTP outbound.

## The loopback rule

This is the only networking code in Hearth. It is deliberately narrow:

* `Sources/LocalAI/Policy.swift` — `LocalAIPolicy.permits(_:)` accepts only
  `http`/`https` URLs whose host is exactly `127.0.0.1`, `localhost`, or `::1`.
  It rejects `0.0.0.0`, `*.local`, link-local, private-LAN, and any routable
  address, plus `ws://` and `file://`.
* `Sources/LocalAI/Client.swift` — one `POST /v1/chat/completions` per
  question. The `URLSession` is ephemeral, with `connectionProxyDictionary`
  emptied (so no system proxy can carry the request off the Mac), no cookie
  storage, no URL cache, and `waitsForConnectivity = false`.
* Nothing else in the app has networking code. There is no telemetry, no
  crash reporting, no update check.

If you point Hearth at an address that is not loopback, it refuses before
opening a socket and says so in plain language.

## What leaves Hearth

Exactly one request per question:

1. A fixed system prompt (`Advisor.systemPrompt`) that forbids inventing
   numbers and states that the model cannot change anything.
2. Up to six prior turns of this conversation, so follow-ups work.
3. The ledger brief (`Sources/FinanceCore/AdvisorBrief.swift`) — deterministic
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

The Ask page probes every local runtime it knows about and reports one
sentence per runtime:

| Provider | Address | How Hearth knows it is ready |
| --- | --- | --- |
| Maple | `127.0.0.1:8080/v1` | `GET /health` → `maple-proxy`, plus its own key from `proxy_config.json` |
| Ollama | `127.0.0.1:11434/v1` | `GET /api/tags` returns at least one model |
| LM Studio | `127.0.0.1:1234/v1` | `GET /v1/models` |
| Custom | any loopback address | `GET /v1/models` |

A runtime that is installed but closed shows **Open Maple** (launched by bundle
identifier, then polled for ~40 seconds until it answers). One that is not
installed shows **Not installed**. Hearth never silently switches to a
different runtime — a different app is a different trust boundary — it offers
the alternative as a button instead.

Maple's API key is read from Maple's own `proxy_config.json` so you never paste
a key into Hearth. It is held in memory only and never written to the vault,
UserDefaults, or the Keychain under Hearth's control.

Buzz is listed separately with a caveat: it records speech on this Mac but does
not serve a chat model, so Hearth cannot send questions to it.

## What this does not change

Agent access, payees, imports, and every ledger write still go through MCP over
`broker.sock` with the same scopes, idempotency keys, and revision checks. Ask
is read-only: the model cannot create a transaction, edit a budget, or run an
import, because no such tool is in the request and no such action exists in the
client.

## Verifying it

```sh
swift test                                        # includes LocalAITests
HEARTH_LIVE_AI=1 swift test --filter LocalAILiveTests   # hits the real Maple
```

The live test is opt-in because it needs Maple installed and running.

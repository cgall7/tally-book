# The SimpleFIN bridge (optional)

Tally Book's promise is that your finances stay on this Mac. There is exactly one
exception you can turn on yourself: a read-only connection to a
[SimpleFIN](https://bridge.simplefin.org) bridge, a paid service that answers
for your bank in OFX-shaped data. This document covers what it does, what it
sends, and what happens when you turn it off.

If you never press the button, nothing changes. Statement download recipes, the
statement inbox, and manual imports all work without it.

## Why it is a bridge and not a bank login

Tally Book never asks for a bank username, password, or MFA code, and has no code
path to an institution. SimpleFIN's own setup page is where you choose your
bank and authorize access; it hands back a one-time **setup token**. Tally Book
redeems that token once, gets an access URL with a username and password
embedded, and keeps only that. The token can be revoked at SimpleFIN at any
time, and the access Tally Book holds is read-only.

## Turning it on

Settings → **SimpleFIN bridge** → **Paste a setup token**. Tally Book then:

1. sends the token to `https://bridge.simplefin.org/simplefin/create` (a fixed
   address, so a typed token cannot point Tally Book anywhere else);
2. reads the account list once, so you can say where each account imports.

Both requests appear in the egress ledger. Then, per account, choose the Tally Book
account it should import into, or leave it as **Skip this account**. Tally Book
suggests a match only when the names are identical after normalization; anything
less certain is left for you, so a sync cannot post one bank's transactions into
another account.

## What a sync does

**Sync now** makes one `GET /accounts?start-date=…` request. The response is
converted into an OFX statement per account and handed to the ordinary import
engine, so it goes through the same preview, review, validation, provenance, and
duplicate detection as a file you downloaded yourself:

- each transaction keeps the bridge's identifier as its `FITID`, so running the
  same sync twice updates rather than duplicates;
- the import is recorded in change history as `Import <account> <start> to <end>.ofx`
  and can be undone like any other import;
- the statement text is retained as an attachment, exactly like a downloaded
  file;
- a row the import engine cannot fully resolve is left out of the auto-import
  and reported as **needs review** instead of being committed quietly.

A sync re-reads from a week before the previous one, so a transaction that
posted late is not missed. Repeats are harmless.

## What leaves the Mac

| Request | When | Contains |
| --- | --- | --- |
| `POST https://bridge.simplefin.org/simplefin/create` | turning it on | the setup token, once |
| `GET https://<bridge>/accounts?start-date=…` | turning it on, and each sync | the read-only credentials in an `Authorization` header |
| anything else | never | — |

The host rule is https plus a `simplefin.org` suffix, so a lookalike such as
`bridge.simplefin.org.evil.test` is refused. The session is forgetful: no
cookies, no cache, no proxy, no connectivity waiting. Redirects are not
followed to another host by policy.

Every request writes one egress receipt with the host, the request line, a
summary of what came back, and the outcome. The receipt never contains the
access URL's credentials, the setup token, or account numbers.

## Where the credential lives

In a protected local file per environment, owner-only (`0600`) inside an
owner-only directory:

```
~/Library/Application Support/Tally Book/Bridges/<environment-id>.json
```

It is deliberately **not** in the vault. A backup, a CSV or JSON export, and the
encrypted history that undo replays therefore never carry a bank credential.
**Turn off and delete the token** removes the file. Imported transactions, their
statements, and their change-history entries stay exactly where they are.

## From an agent

`bridge_status` reports whether the bridge is on, the host, the last sync, the
accounts it reports, and where each imports. `sync_bridge` performs a sync and
requires write access to imports plus full-environment access. Turning the
bridge on is not an agent action: it requires a person to paste a token in
Settings. That is the point of a labelled opt-in.

## Costs

SimpleFIN Bridge is about $1.50 a month or $15 a year, paid to SimpleFIN.
Tally Book charges nothing and talks to no other server.

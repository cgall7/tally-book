# Tally Book

A native, local macOS personal finance workspace. Independent encrypted environments keep personal and household finances separate. The companion MCP server lets a deliberately authorized agent work with one environment at a time.

Start on **Home** for this month’s recorded spending. Open the total to see the entries behind it. Choose a category to see its share, or select the change from last month to compare both periods. The optional **Everyday budget** tracks a single monthly target for categories you select. **Transactions** searches the whole book. **More** keeps accounts, budgets, goals, investments, reports, rules and settings close at hand. The [iPhone app](iOS/README.md) keeps an independent local book.

Use **More → Financial overview → Can I afford this?** to compare a purchase today and after payday with the next 30 days of recorded bills and income. The scenario is read-only. The [quickstart](docs/QUICKSTART.md) explains how to check the balances and fill in missing payments.

## Build and run

Requires macOS 15+ and Xcode with Swift 6.1 or newer. The initial dependency resolution requires internet access; financial workflows do not.

```sh
./scripts/build.sh
open dist/Tally Book.app
TALLYBOOK_TEST_MCP_EXECUTABLE="$PWD/dist/tallybook-mcp" ./scripts/test.sh -c release
```

The supplied bundle targets Apple Silicon and is locally signed, not notarized for public distribution. Run `./scripts/signing-setup.sh` once before building: it creates a stable self-signed identity (and trusts that one certificate locally) so macOS stops asking for your login password to unlock the vault after each rebuild. Without a usable stable local signing identity, `build.sh` exits without replacing the existing app. The source can be rebuilt with the available Mac toolchain. No Apple developer membership, bank account integration, Python runtime, Node runtime, or Homebrew installation is required to use the packaged app. The native bundle includes its helper at `Tally Book.app/Contents/MacOS/tallybook-mcp`.

The default store is `~/Library/Application Support/TallyBook`. `TALLYBOOK_DATA_DIR` can select a separate directory for development/tests. Do not point tests at a real store.

Start with [the quick-start walkthrough](docs/QUICKSTART.md), [import format notes](docs/IMPORTS.md), [agent setup](docs/MCP.md), and [the optional SimpleFIN bridge](docs/SIMPLEFIN.md).

## First use

Choose **Explore fictional demo** on the welcome screen or open the book menu at the upper right and choose **Create a book**. Under **Starting data**, choose **Fictional demo** to try Home with sample purchases. Choose **Empty book** for your own records. Add an account before importing statements. Each book has its own records, categories, rules, goals, import history, key and agent grants.

Switching locks the previous environment by default. Keeping it unlocked for agent work is an explicit setting. The selected environment is remembered after restart but remains locked. Real environments unlock through macOS device authentication; fictional demos can be unlocked directly.

Use Settings for backups, exports, categorization rules, recurring plans, dated exchange rates, and agent access. See `docs/IMPORTS.md` for supported import formats and review rules.

## Agent connection

In the desired environment, open Settings and create a read-only or editing connection. The generated client configuration is copied to the clipboard; it points to a mode-0600 credential file. Paste that configuration into your MCP client’s settings. Keep Tally Book open and the target environment unlocked.

Profiles are bound to immutable environment IDs. Switching the visible app does not redirect a profile. A tool request naming a different environment is rejected. Connections can be revoked immediately in Settings. Agent import access additionally requires approving a local directory for that app session.

A cloud AI client can send tool results to its provider. Local storage in Tally Book does not make the external host local. No MCP tool moves money, executes trades, accesses bank credentials, runs arbitrary SQL, or executes shell commands.

## Privacy and recovery

The app-owned databases use source-vendored SQLCipher Community with CommonCrypto. Environment keys are in non-synchronizing macOS Keychain items. SQLCipher protects records, retained statement attachments, audit changes, and grants within each vault. Diagnostic logs do not contain financial payloads.

Portable backups use AES-GCM and PBKDF2-HMAC-SHA256 (600,000 iterations). A backup password of at least ten characters is required. The password restores the backup without the original Keychain. Pairing secrets and idempotency receipts are stripped from portable backups. Restore creates a new isolated environment; existing data remains intact. There is no automatic backup/upload or rotation; the user chooses where to keep and when to remove backups.

CSV/JSON exports are explicit plaintext exports. Original imported source files remain where the user put them; only retained app copies are inside encrypted storage.

Separate vaults protect against accidental mixing and enforce app/agent permissions. They are not separate macOS accounts and do not protect against all malicious software already running as the Mac’s owner.

## Scope and evidence

Tally Book has no required backend, telemetry, cloud AI, or live quote feed. Valuations can be imported or entered manually with dates. Universal PDF parsing, direct bank-login synchronization, tax filing, trading, multi-device sync, and cross-environment consolidation are outside this release. Settings → About Tally Book shows the installed version and build. **Check for Updates** looks up the latest stable GitHub Release on demand. It sends no vault data. The optional read-only [SimpleFIN bridge](docs/SIMPLEFIN.md) is off until you paste a setup token, talks only to `*.simplefin.org`, and every request it makes appears in the egress ledger.

Reporting currency is USD; foreign account valuations use dated stored exchange rates. Cross-currency transfers are rejected. Budget income comes from recorded transactions; confirmed recurring plans support forecasts.

Optional local AI connects to a user-selected loopback runtime; it requires a separately running compatible local service. The optional SimpleFIN bridge adds external network access. These features need current workflow and network-boundary verification; October acceptance does not certify them.

Public distribution additionally requires Developer ID signing, notarization/stapling, and clean-Mac Gatekeeper verification. The current local build script does not provide that distribution pipeline.

`ACCEPTANCE.md` records historical validation status. `STATUS.md` records active implementation and limitations; do not infer completion from the presence of a screen or a test file.

## Dependencies

- SQLCipher Community v4.6.1, source commit `c5bd336ece77922433aaf6d6fe8cf203b0c299d5`, compiled into the app. License: `docs/SQLCipher-LICENSE.md`.
- Official Model Context Protocol Swift SDK, pinned in `Package.swift` and `Package.resolved`.
- Apple SwiftUI, Charts, AppKit, PDFKit, Vision, CryptoKit, Security, and CommonCrypto frameworks.

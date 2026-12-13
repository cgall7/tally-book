# Your first hour with Tally Book

## Make your spaces

Open `dist/Tally Book.app`. Choose **Create an environment** for your own records, or **Explore the fictional demo** to try the entire app safely. Create separate environments such as Latrell and Latrell’s wife through the sidebar switcher. Each one has a separate encrypted database and agent access. A Household environment is another independent ledger; it does not automatically combine the other two.

Switching locks the previous environment by default. Returning to a real environment uses macOS device authentication. The optional “keep previous environment unlocked” setting is useful only when you deliberately want an agent to keep working there.

## Choose your appearance

Open **Settings** in the sidebar or press **⌘,**. The Appearance section offers **System**, **Light**, and **Dark**. System follows your Mac’s appearance automatically. Your choice updates the app immediately, is saved on this Mac, and applies to every environment, including before you create or unlock one.

## Establish accurate balances

In Accounts, enter each account’s opening balance and date. The opening balance means the balance **before transactions on that date**. Transactions from that date onward affect the balance; earlier imports remain in history but are already represented by the opening balance. For money owed, select **Amount owed** and enter a positive figure. Choose **Overpaid credit** for a credit balance. Use a decimal point and optional comma grouping, such as 1,234.56.

For brokerage accounts, choose **Investment cash + holdings** and enter only the uninvested cash as the opening balance. Import holdings separately. For a house or other manually valued asset, record dated valuations. Do not enter the same asset in two different accounts.

A property is one dated value, not shares. Choose **Real estate** when adding or editing a holding and the form asks only for the address or name, the estimated value, the date that value applies to, and an optional purchase price; ticker, quantity, and price per unit disappear. Tally Book keeps every earlier value in history. It also never contacts Zillow, Redfin, or a county record, so a Zestimate has to be brought in from outside: **Copy a Zillow request for your agent** in the property form puts a ready prompt on the clipboard, and an agent connected over MCP records the answer with `record_valuation` and `source: "Zillow Zestimate"`. See [MCP.md](MCP.md).

## Import and reconcile

Use **Import** or ⌘I. Select the destination account, choose a local CSV, OFX, QFX, or PDF, and review the rows. Adjust column mappings and amount signs when your institution uses different conventions. Correct or exclude uncertain rows; PDF/OCR candidates always need review. Importing the same file again does not create duplicate transactions.

Use the account’s reconciliation action to compare its calculated balance with the statement’s closing balance. Later edits can mark an earlier reconciliation stale. Retained source files can be exported from the statement library in Settings.

## Know which statement is missing

In Settings, **Statements** lists every institution you import from. A connection holds a name, the account it belongs to, the page you download from, and the day of the month the statement usually arrives. Add a **file pattern** if the bank renames its export each month — `chase-sapphire-*.pdf` covers every statement. Once a file matches, the row says whether it imported or is waiting for you, instead of only ever saying a statement is missing. Tally Book never contacts the bank: **Open page** hands the saved link to your browser, where you are already signed in. The status comes from imports already in this environment, so a connection reads **Current** once a statement for that account has been imported since its due day, and **Expected** when the day has passed with nothing new. An agent connected over MCP can do the same work with `create_connection`, `update_connection`, `delete_connection`, and `list_connections`.

Under **What left this Mac** in Settings, Tally Book keeps a receipt for every request it has sent off the Mac. Each row shows the destination, the provider and model, the size of the request, and how it ended; opening a row shows the exact text Tally Book sent and what came back. Without the optional SimpleFIN bridge, the only network path in Tally Book is the local AI app on this Mac, so the destination count staying at one is the point. The newest 200 receipts are kept and the text of all but the newest 50 is pruned to a summary. Nothing in the ledger is editable, and it never enters change history or undo.

## Let Tally Book fetch statements for you (optional)

If you would rather not download files at all, SimpleFIN is a small paid service that answers for your bank with read-only access. Turn it on in Settings → **SimpleFIN bridge**, paste the setup token from SimpleFIN's setup page, and choose which Tally Book account each bank account imports into. **Sync now** pulls transactions through the same review, duplicate detection, and provenance path as a downloaded statement, and every request it makes is listed in the egress ledger.

The bridge is off until you turn it on. Its credential lives in a protected local file rather than in your vault, so backups and exports never carry it, and turning it off deletes it. Imported transactions stay. See [SIMPLEFIN.md](SIMPLEFIN.md).

## Check the last six months

Reports uses posted activity through today. Choose a month to open its posted transactions. A dash marks missing information, including missing dated rates. A fully refunded expense can show a real zero. Difference appears only when each month has recorded income and expenses with usable exchange rates. These totals do not establish that all statements were imported.

To update a position, open it in Portfolio and record a dated value. Its account and symbol stay fixed. Add a different position separately.

## Shape your plan

In Budget, start with **Create monthly plan** or choose **Build from my spending** after recording expenses. The proposal explains its observed history and uses completed months. Adjust the category amounts and accept the plan. Missing income is displayed as unknown; it is never inferred from credit-card spending. Add or confirm recurring items in Settings to support the cash forecast.

The month control above the plan moves one month at a time and defaults to the current month; **This month** returns to it. When a month has no imported activity yet, the page offers the most recent month that does. Select any category row to open it: the sheet opens on the month you were viewing, lets you step through months, and lists every posted transaction behind the amount, newest first, with the count and total. Spending in categories that have no plan line appears under **Spent without a plan** and opens the same sheet.

Use Transactions to search, sort, filter, tag, split, edit, or bulk-categorize your history. Saved views belong to the current environment. A credit-card payment is a transfer between your accounts. A refund is negative spending. For a mortgage payment, record principal as a transfer to the mortgage account and interest as an expense.

## Plan for your family

In Goals, create a house, education, emergency, or custom goal. Assign money already held in accounts, a target date, and a monthly contribution. The house planner combines the down payment, closing costs, moving costs, and reserves and estimates housing costs from your entered assumptions. Growth and inflation assumptions are editable; zero growth is the baseline.

Earmarking money does not move it or create wealth. Unreserved liquid funds reflect current balances and goal reservations, not a guarantee that future bills are covered. Compare the budget and upcoming recurring payments before increasing contributions.

## Connect your agent

In the intended environment’s Settings, create a read-only or editing connection. Choose the allowed accounts, scopes, and maximum batch size. Copy the generated MCP configuration into your agent’s client. Keep Tally Book open and that environment unlocked. Each connection remains bound to the same environment even while you switch the visible app. See [MCP.md](MCP.md) for the exact contract.

## Keep a recovery copy

Create an encrypted backup in Settings and keep its password separately. Restore always creates a new environment and does not restore agent credentials. CSV and JSON exports, and exported statement copies, are plaintext. Choose a private local destination.

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘N | Add a transaction |
| ⇧⌘N | Create an environment |
| ⌘I | Import statements |
| ⌘K | Go to a page or search Transactions |
| ⌘F | Focus search on Transactions |
| ⌘, | Open Settings |
| ⌘Z | Undo the last eligible financial change |
| ⇧⌘L | Lock the current environment |

## Release boundaries

The supplied app is an Apple Silicon build for macOS 15 or newer, signed locally and not notarized for public distribution. Rebuilding an ad-hoc-signed app can cause macOS to request Keychain approval for existing vault keys; the user must handle that protected system dialog. Keep an encrypted backup before rebuilding or moving development installations.

Reporting currency is USD in this release. Foreign-currency accounts use explicitly recorded dated exchange rates. Cross-currency transfers are rejected; use separately reconciled adjustments with documented rates. There is no separate expected-income override: recorded income and confirmed recurring plans supply the current budget and forecast. Quotes are dated manual/imported values. Bank synchronization, cloud sync, tax filing, trading, and automatic household consolidation are outside this release.

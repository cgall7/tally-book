# Your first hour with Tally Book

## Make your spaces

Open `dist/Tally Book.app`. Choose **Create a book** for your own records, or **Explore the fictional demo** to try the entire app safely. Create separate environments such as Latrell and Latrell’s wife through the book switcher at the top right. Each one has a separate encrypted database and agent access. A Household environment is another independent ledger; it does not automatically combine the other two.

Switching locks the previous environment by default. Returning to a real environment uses macOS device authentication. The optional “keep previous environment unlocked” setting is useful only when you deliberately want an agent to keep working there.

## Read Home

Use ⌘1 for Home, ⌘2 for Transactions and ⌘3 for Overview in the left sidebar. Choose the month heading or its arrows. The large amount includes posted purchases less refunds through the displayed day. Open it to see the matching entries. Pending purchases have a separate link. Record card payments between accounts as transfers to keep them out of spending.

Point to a segment or focus a category row to highlight its share. Select it to see the transactions. For a split purchase, the category total includes only the matching part. The row also shows the whole purchase. Use **Filters** to change the dates, account or category and to save a view. ⌘F searches the filtered entries. Returning to Transactions from another tab keeps your filters, sort order and place in the list until you lock or switch books. Opening another amount from Home starts a new view. **Clear filters** returns to all transactions. ⌘J opens Ask when you need it.

Select **Needs a category**, choose a category and save. The purchase already counts toward spending. **Remember for future imports** starts off and applies to future purchases with the same full merchant name and no recognized category. It ignores case and extra spaces. Existing entries keep their previous categories. **Undo** or ⌘Z immediately after saving reverses the edit and rule together. Choose **Category rules** in the sidebar to manage them.

### Understand a change

When both periods have matching statements and exchange rates, select the amount marked **less** or **more** to see what changed. Choose either month’s amount beside a category to see the corresponding purchases. During the month, the comparison uses the same days last month. Completed months compare whole months. A shorter prior month may prevent a like-for-like comparison.

If the records are partial, select the account prompt or the information icon beside the dates. Match the opening date, closing date and closing balance on the statement and confirm that every entry is present. Enter money owed as a negative closing balance. A match records the period without changing the balance. Importing a file alone never verifies the period. Missing exchange rates can hide the total. A month with no recorded spending and incomplete evidence has no known total.

Check statement gaps on Home. Expand **Statement files needing attention** to inspect flagged files. The **Statement inbox** in Settings → Imports can process files you download. In ⌘K, type **bills** for Recurring items or **import** to start a statement import.

### Set an everyday budget

Choose **Set an everyday budget**, enter the month’s target and select the expense categories to include. Save it, then open the card to change or remove the target. Each month starts without a target. This number measures spending against your own limit. It leaves cash, reserves, the detailed Budget and affordability calculations unchanged.

A remainder appears only for a verified period with usable rates and all posted purchases categorized. A refund reduces net spending. Pending entries stay separate. To try the interaction without touching personal data, create a new fictional Mac demo. It includes two periods of simulated statement evidence and a market purchase to categorize once this month’s first grocery purchase is present.

## Find a setting

Use **General** for appearance and environments, **Planning** for recurring items and exchange rates, **Imports** for statements and payees, **Access** for connected services and request history, and **Backup & history** for recovery and undo. Locking a book hides its financial settings.

## Choose your appearance

Open **Settings** or press **⌘,**. The Appearance section offers **System**, **Light**, and **Dark**. System follows your Mac’s appearance automatically. Your choice updates the app immediately, is saved on this Mac, and applies to every environment, including before you create or unlock one.

## Choose dates

Click a date to open its calendar. Choose a day or use a shortcut such as **Yesterday**. Click the month heading to jump to another month, then the year to jump further. Budget opens directly on the months. **This month** brings you back.

With the calendar open, start typing or click the keyboard button. Try **Feb 29, 2028** or **2028-02-29**. A month field accepts **Feb 2028** or **2028-02**. The highlighted date previews your choice. Arrow keys move the highlight, Page Up and Page Down turn the page, Return selects and Escape closes the calendar. Save the form separately.

In Transactions, choose **Filters** for a range. Both ends count. **Last 30 days** includes today. Clear either end to leave it open or choose **All dates**. The historical spending calculator has shortcuts for 1, 3, 6 and 12 calendar months ending in the current month.

## Establish accurate balances

In Accounts, enter each account’s opening balance and date. The opening balance means the balance **before transactions on that date**. Transactions from that date onward affect the balance; earlier imports remain in history but are already represented by the opening balance. For money owed, select **Amount owed** and enter a positive figure. Choose **Overpaid credit** for a credit balance. Use a decimal point and optional comma grouping, such as 1,234.56.

For brokerage accounts, choose **Investment cash + holdings** and enter only the uninvested cash as the opening balance. Import holdings separately. For a house or other manually valued asset, record dated valuations. Do not enter the same asset in two different accounts.

A property is one dated value, not shares. Choose **Real estate** when adding or editing a holding and the form asks only for the address or name, the estimated value, the date that value applies to, and an optional purchase price; ticker, quantity, and price per unit disappear. Tally Book keeps every earlier value in history. It also never contacts Zillow, Redfin, or a county record, so a Zestimate has to be brought in from outside: **Copy a Zillow request for your agent** in the property form puts a ready prompt on the clipboard, and an agent connected over MCP records the answer with `record_valuation` and `source: "Zillow Zestimate"`. See [MCP.md](MCP.md).

## Import and reconcile

Use **Import** or ⌘I. Select the destination account, choose a local CSV, OFX, QFX, or PDF, and review the rows. Adjust column mappings and amount signs when your institution uses different conventions. Choose **Review next** to inspect uncertain rows, including possible duplicates and amounts read from a scan. A shared payee classification leaves individual warnings unresolved. For transfers choose the other active account in the same currency. The amount sign determines which account receives the money. Importing the same file again does not create duplicate transactions.

Use the account’s reconciliation action to compare its calculated balance with the statement’s closing balance. Later edits can mark an earlier reconciliation stale. Retained source files can be exported from the statement library in Settings.

## Know which statement is missing

In **Settings → Imports**, **Statements** lists every institution you import from. A connection holds a name, the account it belongs to, the page you download from, and the day of the month the statement usually arrives. Add a **file pattern** if the bank renames its export each month — `chase-sapphire-*.pdf` covers every statement. Once a file matches, the row says whether it imported or is waiting for you, instead of only ever saying a statement is missing. **Open page** opens the saved link in your browser. You handle sign-in there. The status comes from imports already in this environment, so a connection reads **Current** once a statement for that account has been imported since its due day, and **Expected** when the day has passed with nothing new. An agent connected over MCP can do the same work with `create_connection`, `update_connection`, `delete_connection`, and `list_connections`.

Open **Settings → Access → Request history** to inspect receipts for this book. Private AI contacts the local runtime you choose. That runtime manages its own connections. SimpleFIN and authorized property lookups use separate services. Bank receipts use summaries. The app keeps up to 200 receipts and retains available request details for the newest 50. **Check for Updates** contacts GitHub separately and sends no financial data.

## Let Tally Book fetch statements for you (optional)

If you would rather not download files at all, SimpleFIN is a small paid service that answers for your bank with read-only access. Turn it on in Settings → **SimpleFIN bridge**, paste the setup token from SimpleFIN's setup page, and choose which Tally Book account each bank account imports into. **Sync now** pulls transactions through the same review, duplicate detection, and provenance path as a downloaded statement, and every request it makes is listed in the egress ledger.

The bridge is off until you turn it on. Its credential lives in a protected local file rather than in your vault, so backups and exports never carry it, and turning it off deletes it. Imported transactions stay. See [SIMPLEFIN.md](SIMPLEFIN.md).

## Check the last six months

Reports uses posted activity through today. Choose a month to open its posted transactions. A dash marks missing information, including missing dated rates. A fully refunded expense can show a real zero. Difference appears only when each month has recorded income and expenses with usable exchange rates. These totals do not establish that all statements were imported.

To update a position, open it in Portfolio and record a dated value. Its account and symbol stay fixed. Add a different position separately.

## Check a purchase before payday

Open the purchase date calendar to see when money is due. A circle marks money coming in and a diamond marks money going out. Point at a marked day or move to it with the arrow keys to see the scheduled names and amounts. The markers cover only the records counted in the projection.

Open **Can I afford this?** on Overview. Enter an amount, then try today and the day after payday. Compare the lowest combined cash balance, its date and how much remains above or below your goal reserves. Inspect the payments and income behind the low. No purchase is recorded.

The estimate starts with checking, savings and cash. It includes future posted entries and confirmed monthly plans over the next 30 days. Transfers between included cash accounts have no net effect. Payments come before income on the same day. A posted entry can replace one matching plan in the same month based on its account, type, amount and merchant. A card expense in a monthly plan counts as a cash payment. Review the list for overlaps with card payments.

Compare unverified balances with statements. Pending entries are excluded. Enter an omitted outflow once in **Extra obligations**. That amount comes out today in both scenarios. A buffer raises the minimum you want to keep. Check the individual account you intend to pay from before relying on a combined balance.

Add missing plans or dated exchange rates in **Settings → Planning**. An unconverted amount appears as unavailable. A fully refunded purchase still counts as recorded spending with a net amount of zero.

## Shape your plan

In Budget, start with **Create monthly plan** or choose **Build from my spending** after recording expenses. The proposal explains its observed history and uses completed months. Suggestions fill unplanned categories. Leave a field blank to skip it or enter zero to set an explicit zero target. Review the changes and save. Missing income is displayed as unknown; it is never inferred from credit-card spending. Add or confirm recurring items in Settings to support the cash forecast.

The month control above the plan moves one month at a time and defaults to the current month; **This month** returns to it. When a month has no imported activity yet, the page offers the most recent month that does. Select any category row to open it: the sheet opens on the month you were viewing, lets you step through months, and lists every posted transaction behind the amount, newest first, with the count and total. Spending in categories that have no plan line appears under **Activity without a plan** and opens the same sheet.

Use Transactions to search, sort, filter, tag, split, edit, or bulk-categorize your history. Saved views belong to the current environment. A credit-card payment is a transfer between your accounts. A refund is negative spending. For a mortgage payment, record principal as a transfer to the mortgage account and interest as an expense.

In Reports, select a month or a category to see the matching posted records. **Clear filters** restores all transactions. An income or spending dash means no recorded amount or a missing rate. The six-month difference appears only when both figures are known in every month.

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
| ⌘K | Go to a page |
| ⌘F | Focus search on Transactions |
| ⌘, | Open Settings |
| ⌘Z | Undo the last eligible financial change |
| ⇧⌘L | Lock the current environment |

## Release boundaries

The supplied app is an Apple Silicon build for macOS 15 or newer, signed locally and not notarized for public distribution. Rebuilding an ad-hoc-signed app can cause macOS to request Keychain approval for existing vault keys; the user must handle that protected system dialog. Keep an encrypted backup before rebuilding or moving development installations.

Reporting currency is USD in this release. Foreign-currency accounts use explicitly recorded dated exchange rates. Cross-currency transfers are rejected; use separately reconciled adjustments with documented rates. There is no separate expected-income override: recorded income and confirmed recurring plans supply the current budget and forecast. Quotes are dated manual/imported values. Bank synchronization, cloud sync, tax filing, trading, and automatic household consolidation are outside this release.

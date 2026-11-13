# Importing into Tally Book

Every preview is permanently bound to the environment and financial account chosen when it is created. Switching environments never moves a staged import. Committing runs inside the app's atomic audited mutation.

## Supported formats

- **CSV / TSV:** headers with automatic detection and explicit mappings for date, description, signed amount or separate debit/credit columns, category, institution transaction ID, and status. Supports quoted commas, escaped quotes, embedded newlines, CRLF, UTF-8/BOM, Windows-1252, and UTF-16 BOM. Comma, semicolon, and tab delimiters are detected from the header. Non-ISO dates use the selected format; the initial US format is `MM/dd/yyyy`. Decimal separators and sign inversion are explicit settings.
- **OFX / QFX:** banking and credit-card transaction lists in XML and older SGML forms, including FITID and posted date. Export one account per file; multi-account OFX is rejected to prevent mixing records. Investment OFX requires a CSV export instead.
- **Holdings CSV:** `Symbol,Name,Quantity,Price,Date,Cost Basis` (name/basis optional). Updates listed position anchors in an account explicitly configured as Investment cash + holdings. Importing never changes an account’s valuation method. An explicit complete-snapshot toggle zeroes omitted positions for one common date. Recognized cash labels are excluded by default to prevent duplicate brokerage cash.
- **Investment activity CSV:** `Date,Symbol,Action,Quantity,Price,Amount,Transaction ID`. Supports buy/sell, dividends/reinvestment, fees, splits, and security transfers. Transaction IDs deduplicate repeated exports. Amounts are cash magnitudes; action determines direction. Same-day activity and snapshots require explicit resolution rather than guessed sequencing.
- **PDF:** a bounded, local extraction workflow, not a universal bank-layout parser. Text is extracted through PDFKit. Pages with insufficient text use on-device Vision OCR. Candidates require a date at the start of a line and an amount at the end. The date, amount direction, and OCR content require review. Missing years are never invented. Summary balance rows are excluded. Unknown layouts return an actionable result without creating financial records.

Files are limited to 25 MB; PDFs to 100 pages; tabular imports to 100,000 rows. Processing supports cancellation. Encrypted PDFs must be exported to an unlocked local copy by the user first. Source documents are never altered.

## Signs and classification

Signed import amounts mean account inflows (+) and outflows (−). Credit-card exports frequently use a different convention; review and use the invert-sign setting when needed. A positive credit-card payment cannot silently become income. Choose transfer, refund, or adjustment explicitly. Transfers need the other account. Refunds reduce expenses, and transactions with incomplete financial fields cannot be committed.

## The statement inbox and file recipes

A folder you approve in Settings is scanned on request. Tally Book reads the files it
already knows how to read and leaves anything needing a decision to the import
wizard. A file already recorded, by content hash and account, is skipped rather
than imported twice.

A file reaches the right account in one of two ways. The exact file name you
imported last time is remembered, which handles a bank that names its export the
same way every month. When the name changes, a connection's **file pattern**
decides: `chase-sapphire-*.pdf` claims every month's Sapphire statement, `?`
matches exactly one character, and a pattern with no wildcard matches as a
substring. Matching is case-insensitive and only ever applies to a file name, so
a pattern cannot name a path.

Two connections claiming one file is ambiguous, so neither wins and the wizard
asks. Patterns are also how a first import becomes automatic: after one manual
import of a layout, that account's next statement imports without a visit to the
wizard, because the remembered mapping is applied to the same file kind.

The last file the inbox saw for a connection is remembered as an observation,
not a financial change. It never creates an audit entry, bumps the revision, or
appears in undo. It exists so the app can say a matching file is sitting in the
folder and still needs you, which is more useful than reporting silence.

If you would rather not download a file at all, the optional [SimpleFIN bridge](SIMPLEFIN.md) fetches read-only transactions and converts them into an OFX statement, so they take the same review, deduplication, and provenance path described above.

## Duplicates and provenance

Stable institution IDs are used where available. Otherwise a file-content hash plus source row/page keeps repeat imports stable while preserving two separate identical purchases in the same statement. Potential overlaps across different files are warnings, not automatic deletion. Exact pending records can be upgraded to posted records while preserving manual categories, notes, merchant corrections, and transaction type when no explicit new classification is supplied. Exact repeated institution IDs within one file are excluded. Conflicting rows with one institution ID remain selected with a blocking issue: choose the correct row, exclude the conflicts, or export a corrected file. A review checkbox alone cannot resolve an identity conflict. Ambiguous matches to multiple existing records and changed details under a posted institution ID require correcting the existing records or excluding the incoming row.

Before committing, the current ledger is checked again for new overlapping records and same-date snapshots. Changed review conditions require fresh confirmation. Invalid or locale-mismatched amounts stay unresolved; missing debit and credit values never become zero.

Each accepted record retains original text, source ID, batch ID, and row/page provenance. PDF or merchant text is data only and cannot issue application or agent instructions.

## Fixture corpus

All fixtures are fictional:

- `Fixtures/checking.csv`: payroll, purchases, identical purchases, and a refund.
- `Fixtures/debit-credit.csv`: separate debit and credit columns.
- `Fixtures/credit-card.qfx`: legacy banking SGML and institution identifiers.
- `Fixtures/holdings.csv`: dated fractional holdings and optional total cost basis.
- `Fixtures/investment-activity.csv`: purchases and a dividend with stable activity IDs.
- `Fixtures/review-required.csv`: malformed date and amount requiring correction or exclusion.
- `Fixtures/statement-text.pdf`: one text-based statement with explicit signs.
- `Fixtures/statement-scan.pdf`: a rasterized version for local OCR.

The PDF fixtures define a supported representative layout. Other statement layouts may need manual review or a CSV/OFX export. No claim of universal bank statement recognition is made.

## MCP

The agent can only preview files under directories explicitly approved in the app. Paths are canonicalized and symlinks resolved before checking access. Importing requires the profile's import scope and its configured batch limit. The agent cannot commit unresolved rows simply by submitting a different environment ID.

# Finance and vault performance

Measured 2026-10-29 on the current arm64 Mac with 10 logical CPUs, Swift 6.3.3 / Xcode 26.6. These are local debug and release observations, not universal latency guarantees. All fixtures were fictional and stored in disposable temporary directories. No real Keychain entries or financial stores were used.

## Final audited implementation (debug)

| Operation | Fixture | Observed elapsed time |
| --- | --- | ---: |
| Financial validation | 100,000 posted transactions | 0.867 s |
| Overview (net worth + monthly income/spending) | 100,000 transactions | 0.259 s |
| Exact merchant filter | 100,000 transactions, 1,000 matches | 0.010 s |
| Initial encrypted vault creation | 100,000 transactions | 1.157 s |
| One transaction edit with audit/revision validation and durable encrypted save | 100,000 transactions | 1.686 s |
| Close and reopen encrypted vault, decode, and validate | 100,000 transactions | 1.168 s |

The full frozen core/storage audit suite passed 49 tests, including the write benchmark. The normal project suite is separately run after integration with the application, importers, and MCP helper.

## Release verification

The same 100,000-row fixture passed twice with `-c release` in an isolated package. The finance engine and vault source checksums matched the current project sources. A second run also verified encrypted backup metadata restoration.

| Operation | First run | Second run |
| --- | ---: | ---: |
| Initial encrypted vault creation | 0.960 s | 0.899 s |
| One transaction edit with audit and durable encrypted save | 1.155 s | 1.154 s |
| Close and reopen encrypted vault | 0.873 s | 0.883 s |

At this scale a synchronous edit can still pause the UI for roughly 1.2 seconds on this machine. These results do not establish smooth animation or subsecond end-to-end responsiveness for every operation.

The focused release restore test confirmed that saved transaction filters, custom CSV mappings, and retained binary source attachments survive encryption, decryption, restoration into a fresh environment, and encrypted-vault reopening. Agent grants and idempotency receipts remain stripped. Its reproducible fixture is `docs/performance/BackupMetadataTests.swift`; no production source changes were needed.

## Defect found and repaired

The original whole-state JSON tree audit pipeline took 28.890 seconds to edit one record at this scale. The final store compares typed `Equatable` records, increments revisions directly on typed values, and serializes only changed records for audit patches. The current state is still saved atomically inside SQLCipher. This reduced the audited debug edit to 1.686 seconds while preserving exact Decimal amounts, optimistic revisions, dependency-aware undo, and idempotency receipts.

A separate precision regression exposed `JSONSerialization` converting ordinary decimal cents such as 42.17 through binary floating point. Persisted state, audit patches, and undo now use direct Codable models and Decimal-safe decoding. Tests cover 42.17, 0.1, 12.34, 71.23, and high-precision fractional holdings through create, edit, preview-undo, undo, and reopen.

## Reproduction

`FinanceEngineTests.testHundredThousandTransactionStressFixture` is included in the normal test target. The storage benchmark source is retained in `docs/performance/VaultStressTests.swift`; copy it into `Tests/FinanceCoreTests` and run `swift test -c release --filter VaultStressTests` to repeat the release encrypted-write measurement (omit `-c release` for debug). The metadata restore fixture is also included in the normal test target and can be run with `--filter BackupMetadataTests`. Both create and remove their own temporary fixtures.

These measurements cover the finance engine and storage, not end-to-end visual frame rate. The application should cache derived summaries by vault revision and keep large imports and vault opening away from the main UI thread.

## Statement import verification (release)

The integrated release suite includes `ImportTests.testHundredThousandRowImportIntoExistingLedgerPreservesPendingAndDedup`. It parses a fictional 100,000-row CSV into an account already containing 100,000 transactions, upgrades one pending record while retaining its merchant correction and note, adds 99,999 new records, verifies exact spending, and reimports the same file without duplication.

| Operation | First integrated run | Final integrated run |
| --- | ---: | ---: |
| CSV preview, 100,000 rows | 0.902 s | 0.905 s |
| Current-state review and atomic in-memory commit into 100,000 existing rows | 1.640 s | 1.765 s |

The final run includes blocking checks for conflicting institution IDs and ambiguous pending-record matches. These commit measurements include finance validation but exclude encrypted persistence and UI rendering. Import review, source-identity matching, and transaction replacement use keyed indexes rather than a full-ledger scan for every row. Portfolio import review caches position calculations by snapshot date. Existing tests continue to cover distinct identical purchases, pending upgrades, overlapping statements, reversed incoming transfer provenance, and account-scope enforcement.

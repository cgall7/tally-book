# Tally Book for iPhone

Open `iOS/TallyBook.xcodeproj` and select **TallyBookMobile**. The native app uses FinanceCore and vendored SQLCipher. Its first slice supports a local encrypted ledger, dated USD starting balances, merchant/date search over the full ledger, and explicit CSV/OFX/QFX import review. The editable phone ledger is independent of the Mac. More → Backups can also open a separate, read-only Mac backup. No bank provider, cloud sync or AI runtime is required.

## Daily use

**Home** shows posted spending for the selected month. Refunds reduce the total. Transfers and pending purchases stay outside it. A missing statement can leave coverage incomplete. Expand Account activity for recorded dates. A comparison appears only with sufficient evidence for both periods.

Tap **+** to record a purchase in a USD ledger account. Enter the amount and merchant, check the account and date, and choose a category or review it later. Avoid entering the same purchase manually and by import. Manual entries do not carry a bank identifier.

Select a purchase under **Needs a category** or open a posted, unsplit purchase in **Transactions**. Save applies the category to this entry. **Remember for future imports** optionally applies it to purchases with the same full merchant name across this phone book, ignoring case and extra spaces. A recognized category supplied by the statement takes priority. Existing transactions keep their previous categories. Tap the total, a category or the pending link for matching transactions. Clear the filter to return to the full ledger.

**More** holds accounts, statement imports, encrypted backups and Lock now. The saved backup viewer shows the source and save date when available. Done returns to backup management. Phone recovery requires an unused ledger and a matching phone backup.

In More → Accounts and imports, tap **Balance date** and choose a day or **Today**. Choosing a day closes the calendar. **Cancel** keeps the original selection. The date is recorded when you tap **Add account**. Date searches accept the displayed day or its year-month-day form. For CSVs, choose the date order by example or select **Custom** for another format.

Build for the installed Apple Silicon simulator with ordinary local simulator signing:

```sh
xcodebuild -project iOS/TallyBook.xcodeproj -scheme TallyBookMobile -sdk iphonesimulator -destination 'platform=iOS Simulator,name=iPhone 17 Pro' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build
```

Keep simulator signing enabled: the unsigned bundle failed Keychain access with status -34018 in validation. `scripts/build-ios.sh` remains a standalone compilation helper; its runtime Keychain behavior is not validated. Prefer the Xcode target for running the app.

Run all native interaction tests:

```sh
xcodebuild -project iOS/TallyBook.xcodeproj -scheme MobileUITests -destination 'platform=iOS Simulator,name=iPhone 17 Pro' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- test
```

The XCUITest suite exercises default/accessibility scrolling and row selection, disabled zero-selection, Cancel, saved receipts, system Files CSV/OFX/QFX selection, picker cancellation, duplicate reimport refusal and persistence after process restart. Authentication is bypassed only for an isolated simulator fixture. This does not validate physical-device authentication, VoiceOver, revoked external-provider permissions or system app-switcher snapshots.

For a physical device, select your existing development team in Xcode. No account or subscription is purchased by this project. Provisioning and distribution eligibility depend on the operator's Apple account. Create an unsigned device archive for inspection with:

```sh
xcodebuild -project iOS/TallyBook.xcodeproj -scheme TallyBookMobile -destination 'generic/platform=iOS' -archivePath .build/TallyBook.xcarchive CODE_SIGNING_ALLOWED=NO archive
```

The unsigned archive builds but cannot be installed on a device. Signed device installation/export/distribution remain unverified.

The app exposes its Documents directory to local Files; the encrypted vault remains in Application Support, excluded from automatic backup and protected with complete file protection. Original user-selected statement files remain wherever the user placed them, including cloud-backed Files providers. Source files are not encrypted by this import workflow.

Current limits: one local environment, USD bank-transaction imports, basic mapping controls and eligible-row exclusion. Rich conflict correction, PDF/OCR, and investment import UI are unfinished. More → Backups saves password-encrypted phone backups and recovers them into an unused phone ledger. Open a Mac backup in More → Backups to browse an offline copy of its transactions. The saved copy has a separate encrypted file and never writes to the phone ledger. New backups include their source and save date. Older backups identify unknown metadata. Opening a different environment requires explicitly removing the saved companion copy first. Starting balances are labeled as starting balances.

Use `--mobile-evidence --reset-evidence --spending-evidence` on a simulator for a fictional month with a refund, pending purchase and card payment. Use `--empty-evidence` instead of `--spending-evidence` for onboarding.

On simulator only, `--mobile-evidence` opens an isolated fictional vault and exercises MobileSession stage/cancel/import/reimport/reopen. `--reset-evidence` deletes only that fixture vault/key. `--screen-review`, `--screen-accounts` and `--screen-transactions` select fixture render states. Synthetic CSV/OFX/QFX files are placed in the simulator app's Documents for system Files tests. These flags are unavailable in physical-device builds.

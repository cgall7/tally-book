# Build plan
1. [x] Foundation: toolchain, SQLCipher, shared domain, isolated environment registry/vaults, app/MCP IPC vertical slice.
2. [x] Daily finance: accounts, editable transactions, import staging/review, categories, budgets, reconciliation.
3. [x] Wealth: portfolio snapshots, net worth, debt, goals and cash forecasts.
4. [x] Trust: scoped agent commands, idempotency/conflicts/audit/undo, encrypted backup/restore.
5. [x] Product: complete SwiftUI workflows, keyboard/accessibility, rich demo and empty states.
6. [x] Validation: domain/import/storage/security/protocol tests, packaged app interaction, screenshots, stress fixture.
7. [x] Repair, acceptance matrix, reproducible release and handoff.

## Ownership
Root: storage, crypto, environment registry, IPC broker, app model, import UI, integration, packaging, acceptance.
finance_core_build: domain models, engine, demo, finance tests.
native_ui_build: design system and native views/forms.
imports_mcp_build: import engine/fixtures/tests and official SDK stdio adapter.

Final packaged UI checks and package integrity review passed on 2026-10-30. The normal app is open at Welcome and ready for local use; see ACCEPTANCE.md.

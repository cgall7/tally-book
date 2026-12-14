# Saddle Ledger

Tally Book uses parchment, espresso, saddle leather, and turquoise in light mode, with charcoal and bone in its Midnight Ranch dark counterpart. Settings supports Light, Dark, and System; the existing preference is preserved.

- Page headings and the wordmark use the native serif family. Financial numbers retain native sans-serif, monospaced digits.
- The espresso sidebar stays dark in both modes and uses its own high-contrast text and selection colors.
- The flat TB ranch brand is drawn as a resolution-independent SwiftUI shape. `Resources/Brand/TBRanchBrand.svg` is the equivalent export.
- `Resources/Brand/BrandedBook.png` is the approved leather-book master. `swift scripts/make-icon.swift Resources/TallyBook.iconset` generates all ten Mac representations, packages them with iconutil and renders the opaque 1024px iPhone tile on parchment in `iOS/Assets.xcassets`. Both the Xcode target and the simulator helper compile this catalog. The build copies the 512px representation for the welcome screen and the ICNS for the Dock.
- The app explicitly loads `TallyBook.icns` at launch, matching the bundle resource name.

## Artwork provenance

The leather-book master was generated with the built-in image generation tool for this design. Prompt: a premium modern cowboy ranch ledger, closed espresso leather pocket book on a transparent background, narrow ivory page edge, saddle spine with restrained stitching, and a large ivory TB shared-stem ranch-brand monogram gently pressed into the cover. No scenery, extra text, gold, or yellow glow. The flat logo is editable native vector geometry.

## Validation

Light and Dark were inspected in the running app using a separate fictional demo environment; System was restored afterward. A transaction editor was checked in dark mode without saving any transaction. Previews are in `artifacts/saddle-ledger/`.

Representative contrast ratios: sidebar selection text 4.53:1; light secondary text on parchment 5.16:1; light turquoise on cream 5.95:1; dark secondary text on cards 7.11:1; dark turquoise on cards 7.78:1.

Release build succeeded. Regression suite: 255 tests, 2 skipped, 0 failures. No finance engine, vault, import, connection, or MCP behavior was changed by this theme update.

## Stable local signing

Builds require the existing local signing identity (including the legacy Hearth
certificate). They no longer silently fall back to ad-hoc signatures, and only
replace the app after the staged bundle verifies. Setup preserves existing
identities instead of rotating them. Two consecutive release builds retained
certificate fingerprint `9a429c6ccf49166dcc79dd50ede5a230c88f36d4`.

An older Keychain access approval may still need one-time renewal after the app
rename or an earlier ad-hoc build. This is separate from the intentional Touch ID
or Mac password authentication when unlocking a real financial environment.

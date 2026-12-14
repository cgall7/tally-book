/// Shared sRGB colors. Presentation only, independent of stored ledger data.
public enum LedgerTheme {
    public struct Tone: Hashable, Sendable {
        public let light: UInt32
        public let dark: UInt32

        fileprivate init(_ light: UInt32, _ dark: UInt32) {
            self.light = light
            self.dark = dark
        }
    }

    public static let canvas = Tone(0xF4EBDD, 0x171D21)
    public static let surface = Tone(0xFFFDF8, 0x242A2D)
    public static let raised = Tone(0xEBE1D2, 0x303739)
    public static let ink = Tone(0x292019, 0xEBE5D8)
    public static let secondary = Tone(0x6C6055, 0xB9B5AB)
    public static let forest = Tone(0x326C66, 0x8DC9BF)
    public static let onAccent = Tone(0xFFFFFF, 0x292019)
    public static let mint = Tone(0xDCE9E3, 0x2C4543)
    public static let line = Tone(0xD9CDBB, 0x414748)
    public static let coral = Tone(0xA74332, 0xEF9E89)
    public static let ochre = Tone(0x82611F, 0xDCC08A)
    public static let chart = Tone(0x447F77, 0x8DC9BF)
    public static let saddle = Tone(0x9B6846, 0xD0AA86)
    public static let combined = Tone(0x696A70, 0xBCC1CA)

    // Keep this order fixed for numbered series and custom category assignments.
    private static let marks: [(id: String, tone: Tone)] = [
        ("housing", forest),
        ("groceries", Tone(0x69783D, 0xB6C880)),
        ("dining", Tone(0xB35F39, 0xF3AC80)),
        ("transport", Tone(0x456A93, 0x9DBFE7)),
        ("shopping", Tone(0x805C85, 0xCFB0D6)),
        ("family", Tone(0x955773, 0xEAA8C4)),
        ("health", Tone(0x9D3E41, 0xF6999B)),
        ("travel", Tone(0x327C90, 0x77CBDE)),
        ("subscriptions", Tone(0x565B8D, 0xA6A8ED)),
        ("giving", Tone(0x6E594B, 0xCFAB92))
    ]

    public static func series(_ index: Int) -> Tone {
        marks[Int(index.magnitude % UInt(marks.count))].tone
    }

    public static func category(_ category: Category?) -> Tone {
        guard let category else { return ochre }
        return categoryID(category.id)
    }

    public static func categoryID(_ id: String) -> Tone {
        if let mark = marks.first(where: { $0.id == id }) { return mark.tone }
        // FNV-1a avoids Swift's per-process randomized String.hashValue.
        let hash = id.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
        return marks[Int(hash % UInt64(marks.count))].tone
    }
}

public extension SpendingHome.Slice {
    var tone: LedgerTheme.Tone { LedgerTheme.category(category) }
}

public extension SpendingHome.Band {
    var tone: LedgerTheme.Tone { slices.count == 1 ? slices[0].tone : LedgerTheme.combined }
}

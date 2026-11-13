import Foundation

/// One request Tally Book sent off this Mac, kept so the promise is checkable
/// rather than asserted.
///
/// The ledger is a mirror, not a lock: it proves what was handed over. What
/// happens after the receiver gets it is the receiver's guarantee to make.
public struct EgressRecord: Codable, Sendable, Identifiable, Equatable {
    public var id: String
    /// ISO 8601 timestamp of the request.
    public var date: String
    /// Host and port, for example `127.0.0.1:8080`. Never includes a key.
    public var destination: String
    public var provider: String
    public var model: String
    /// What you asked, in your words.
    public var question: String
    /// The exact text Tally Book sent, verbatim.
    public var request: String
    /// What came back, so the answer is auditable later.
    public var response: String
    /// `ok`, `failed`, or `stopped`.
    public var outcome: String
    /// The failure message, when there was one.
    public var detail: String
    public var requestBytes: Int
    public var seconds: Double
    /// Runs of 12 or more digits, which are the shape of card and account numbers.
    public var sensitiveNumbers: Int

    public init(id: String = UUID().uuidString, date: String = FinanceDate.timestamp(), destination: String, provider: String, model: String, question: String, request: String, response: String = "", outcome: String = "ok", detail: String = "", requestBytes: Int = 0, seconds: Double = 0, sensitiveNumbers: Int = 0) {
        self.id = id
        self.date = date
        self.destination = destination
        self.provider = provider
        self.model = model
        self.question = question
        self.request = request
        self.response = response
        self.outcome = outcome
        self.detail = detail
        self.requestBytes = requestBytes
        self.seconds = seconds
        self.sensitiveNumbers = sensitiveNumbers
    }

    /// True once the body has been pruned by retention, so the UI can say so
    /// instead of showing an empty receipt.
    public var bodyPruned: Bool { request.isEmpty && response.isEmpty }
}

public enum EgressLedger {
    /// Summary rows kept forever. Bodies are pruned beyond `maximumBodies`.
    public static let maximumRecords = 200
    public static let maximumBodies = 50

    /// Appends and applies retention. Oldest records lose their text first.
    public static func appending(_ record: EgressRecord, to records: [EgressRecord]) -> [EgressRecord] {
        var next = records
        next.append(record)
        if next.count > maximumRecords { next.removeFirst(next.count - maximumRecords) }
        let bodyCutoff = next.count - maximumBodies
        if bodyCutoff > 0 {
            for index in 0..<bodyCutoff where !next[index].bodyPruned {
                next[index].request = ""
                next[index].response = ""
            }
        }
        return next
    }

    public struct Summary: Codable, Sendable, Equatable {
        public var destinations: [String]
        public var requestCount: Int
        public var bytes: Int
        public var lastDate: String?
        public init(destinations: [String], requestCount: Int, bytes: Int, lastDate: String?) {
            self.destinations = destinations
            self.requestCount = requestCount
            self.bytes = bytes
            self.lastDate = lastDate
        }
    }

    public static func summary(_ records: [EgressRecord]) -> Summary {
        let destinations = Array(Set(records.map(\.destination))).sorted()
        return Summary(
            destinations: destinations,
            requestCount: records.count,
            bytes: records.reduce(0) { $0 + $1.requestBytes },
            lastDate: records.last?.date
        )
    }

    /// Counts long digit runs, the shape of an account or card number. Tally Book's
    /// brief carries balances and merchant names, not full numbers; a non-zero
    /// count here is worth looking at.
    ///
    /// Two shapes count: twelve or more digits in a row, and the grouped form a
    /// card or account number usually takes, such as `4111 1111 1111 1111` or
    /// `1234-5678-9012-3456`. Ordinary dates and amounts do not match either.
    public static func sensitiveNumberRuns(in text: String) -> Int {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let contiguous = longDigits.numberOfMatches(in: text, range: range)
        let groupedRuns = groupedDigits.numberOfMatches(in: text, range: range)
        return contiguous + groupedRuns
    }

    private static let longDigits = try! NSRegularExpression(pattern: #"\d{12,}"#)
    private static let groupedDigits = try! NSRegularExpression(pattern: #"\b\d{4}([ -]\d{4}){2,}\b"#)
}

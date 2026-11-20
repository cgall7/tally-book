import Foundation

/// Source metadata is evidence, never authority to execute a tool or change an account.
public struct ValuationProvenance: Codable, Sendable, Equatable {
    public var propertyIdentity: String
    public var sourceURL: String
    public var sourceDate: String
    public var retrievedAt: String?
    public var estimateType: String
    public init(propertyIdentity:String, sourceURL:String, sourceDate:String, retrievedAt:String?, estimateType:String) throws {
        guard !propertyIdentity.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty,
              let u=URLComponents(string:sourceURL),u.scheme=="https",u.host != nil,u.user==nil,u.password==nil,
              FinanceDate.date(sourceDate) != nil,(retrievedAt == nil || FinanceDate.timestampDate(retrievedAt) != nil),
              ["zestimate","listing_price","user_provided","appraisal"].contains(estimateType) else {
            throw VaultError.message("INVALID_ARGUMENT: incomplete valuation provenance")
        }
        self.propertyIdentity=propertyIdentity;self.sourceURL=sourceURL;self.sourceDate=sourceDate;self.retrievedAt=retrievedAt;self.estimateType=estimateType
    }
}

import Foundation

public struct SavedTransactionFilter:Codable,Identifiable,Equatable,Sendable {
    public var id:String
    public var name:String
    public var query:String
    public var accountID:String
    public var categoryID:String
    public var kind:String
    public var status:String
    public var startDate:String
    public var endDate:String
    public var owner:String
    public var minimumAmount:String
    public var maximumAmount:String
    public var tag:String
    // Existing saved views predate the Needs a category segment.
    public var reviewOnly: Bool? = nil
    public init(id:String=UUID().uuidString,name:String,query:String="",accountID:String="",categoryID:String="",kind:String="",status:String="",startDate:String="",endDate:String="",owner:String="",minimumAmount:String="",maximumAmount:String="",tag:String=""){
        self.id=id;self.name=name;self.query=query;self.accountID=accountID;self.categoryID=categoryID;self.kind=kind;self.status=status;self.startDate=startDate;self.endDate=endDate;self.owner=owner;self.minimumAmount=minimumAmount;self.maximumAmount=maximumAmount;self.tag=tag
    }
}

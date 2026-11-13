import XCTest
@testable import FinanceCore
final class VaultStressTests: XCTestCase {
 func testHundredThousandRowVaultWrite() throws {
  let directory=FileManager.default.temporaryDirectory.appendingPathComponent("tallybook-stress-vault-"+UUID().uuidString)
  defer {try? FileManager.default.removeItem(at:directory)}
  let url=directory.appendingPathComponent("vault.db"),key=Data(repeating:91,count:32)
  var state=FinanceState(accounts:[.init(id:"a",name:"Checking",openingBalance:100000)],categories:[.init(id:"food",name:"Food")])
  state.transactions=(0..<100000).map{.init(id:"t\($0)",accountID:"a",date:"2026-10-29",merchant:"Merchant \($0%100)",amount:Decimal(string:"0.01")!,categoryID:"food")}
  let start=Date();var store:VaultStore?=try VaultStore(url:url,environmentID:"stress",key:key,initial:state);let initial=Date().timeIntervalSince(start)
  let mutationStart=Date();try store!.mutate(label:"One record edit"){$0.transactions[50000].amount=Decimal(string:"42.17")!};let mutation=Date().timeIntervalSince(mutationStart)
  XCTAssertEqual(store!.document.state.transactions[50000].amount,Decimal(string:"42.17")!)
  store=nil
  let reloadStart=Date();let reopened=try VaultStore(url:url,environmentID:"stress",key:key);let reload=Date().timeIntervalSince(reloadStart)
  XCTAssertEqual(reopened.document.state.transactions[50000].amount,Decimal(string:"42.17")!)
  print(String(format:"TALLYBOOK_VAULT_STRESS 100000 rows: initial %.3fs; mutate one record %.3fs; reopen %.3fs",initial,mutation,reload))
 }
}

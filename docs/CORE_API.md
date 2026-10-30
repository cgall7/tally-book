# FinanceCore contracts
Foundation-only; String UUID identities; Decimal amounts; ISO date strings yyyy-MM-dd / month yyyy-MM. All models public Codable Sendable, properties mutable, default init arguments.

Models: `Account`, `Category`, `Transaction`, `TransactionSplit`, `BudgetLine`, `Holding`, `Goal`, `GoalAllocation`, `RecurringItem`, `CategorizationRule`, `Reconciliation`, `ImportBatch`, `FinanceState`.

- Account(id=UUID, name, institution="", kind:AccountKind=.checking, currency="USD", openingBalance:Decimal=0, openingDate="2000-01-01", includedInNetWorth=true, isArchived=false, owner="Shared", valuationMode:ValuationMode=.ledger, manualValue:Decimal?=nil, valuationDate:String?=nil, color="forest", revision=1). AccountKind cases checking,savings,cash,creditCard,loan,mortgage,brokerage,retirement,education,crypto,asset. Signed balances: debt negative. ValuationMode ledger,manual,holdings. Investment cash uses openingBalance; holdings mode adds position value once.
- Category(id=UUID,name,icon="tag",color="forest",isIncome=false).
- Transaction(id=UUID,accountID,date,merchant,amount:Decimal,kind:TransactionKind=.expense,categoryID:String?=nil,destinationAccountID:String?=nil,notes="",status:TransactionStatus=.posted,splits:[TransactionSplit]=[],sourceID:String?=nil,importBatchID:String?=nil,sourceRow:Int?=nil,sourcePage:Int?=nil,originalDescription:String?=nil,revision=1). Kinds expense,income,transfer,adjustment. Expenses have positive amounts; refunds negative expense amounts. Transfer subtracts source/adds destination. Pending excluded from actuals. Splits(categoryID,amount).
- BudgetLine(id=UUID,month,categoryID,planned:Decimal,revision=1).
- Holding(id=UUID,accountID,symbol,name,assetClass="Equity",quantity:Decimal,price:Decimal,priceDate,snapshotDate:String?=nil,costBasis:Decimal?=nil,revision=1). computed marketValue. Latest position snapshot per account/symbol wins; never add duplicate snapshots.
- Goal(id=UUID,name,kind:GoalKind=.custom,targetAmount:Decimal,targetDate,monthlyContribution:Decimal=0,beneficiary="",priority=1,annualGrowthRate:Decimal=0,inflationRate:Decimal=0,allocations:[GoalAllocation]=[],eligibleAccountIDs:[String]=[],housePlan:HousePlan?=nil,revision=1). GoalKind house,education,emergency,custom. GoalAllocation(id=UUID,accountID,amount:Decimal). computed currentAmount. Growth/inflation rate are annual percent values (e.g. 4 = 4%).
- RecurringItem(id=UUID,name,accountID,amount:Decimal,kind:TransactionKind=.expense,categoryID:String?=nil,dayOfMonth=1,isConfirmed=false,frequency="monthly").
- CategorizationRule(id=UUID,contains,categoryID,priority=0).
- Reconciliation(id=UUID,accountID,date,statementBalance:Decimal,ledgerBalance:Decimal,isStale=false).
- ImportBatch(id=UUID,fileName,fileHash,accountID,createdAt,transactionIDs:[String]=[],startDate:String?=nil,endDate:String?=nil).
- FinanceState(schemaVersion=1,currency="USD",householdName="My household",accounts=[],categories=[],transactions=[],budgets=[],holdings=[],goals=[],recurring=[],rules=[],reconciliations=[],importBatches=[]). Also optional investmentActivities=[] (not needed for basic UI).

Pure API:
- FinanceEngine.validate(state) throws (financial references/splits/amounts/balanced postings)
- FinanceEngine.balance(account,in:state,asOf:String?=nil)->Decimal
- FinanceEngine.overview(state,month:String?=nil,asOf:String?=nil)->FinancialOverview: netWorth,assets,liabilities,cash,income,spending,budgetTotal,budgetRemaining:Decimal; incomeKnown:Bool; savingsRate:Decimal?; month/asOf:String; warnings:[String]
- FinanceEngine.monthlySpending(state,month)->Decimal
- FinanceEngine.monthlyIncome(state,month)->Decimal
- FinanceEngine.categorySpending(state,categoryID,month)->Decimal
- FinanceEngine.netWorthHistory(state,months:Int=12,asOf:String?=nil)->[HistoryPoint] (id/date:String,value:Decimal)
- FinanceEngine.budgetProposal(state,months:Int=3,asOf:String?=nil)->BudgetProposal: lines:[BudgetSuggestion(categoryID,amount,explanation,sampleMonths)], income:Decimal?, warnings:[String]
- FinanceEngine.goalProjection(goal,in:state,asOf:String?=nil)->GoalProjection: funded,monthlyRequired,projectedAmount,shortfall:Decimal; progress:Double; monthsRemaining:Int; warnings:[String]
- FinanceEngine.postings(for:Transaction)->[LedgerPosting(accountID,amount)]
- FinanceEngine.categoryName(id:String?,in:state)->String
- FinanceEngine.availableForGoals(state,asOf:String?=nil)->Decimal
- FinanceEngine.mortgagePayment(principal:Decimal,annualRate:Decimal,years:Int)->Decimal
- DemoData.makeState(asOf:String="2026-10-29")->FinanceState
- FinanceDate.today, .currentMonth, .date(String)->Date?, .string(Date)->String, .month(String)->String, .addingMonths(Int,to:String)->String
- Money.format(Decimal,currency:String="USD")->String; Money.decimal(String)->Decimal; Decimal.doubleValue / .currencyString computed.

## Added financial contracts
- `FinanceState.valuations:[AccountValuation]` and `.exchangeRates:[ExchangeRate]` default empty. AccountValuation(accountID,date,value,source), ExchangeRate(currency,rateToBase,date,source).
- Holdings snapshots contain sourceID, importBatchID, sourceRow, originalDescription, recordedAt (all optional). Latest snapshot by snapshot date and recording order wins. Portfolio views must use FinanceEngine.currentHoldings.
- InvestmentActivity adds source provenance and afterSnapshotID / afterSnapshotRevision. Same-day position-changing activity needs explicit confirmation of the snapshot it follows. A newer snapshot supersedes activity attached to an older snapshot. Reinvestment is a single dividend-reinvested event with no cash leg; use separate dividend + buy events only when entering both cash legs.
- Goal projections use whole monthly periods from the as-of date, end-of-period contributions, a nominal annual percentage divided by 12, and optional similarly compounded inflation. Amounts use Decimal; no price forecasting is inferred.
- `availableForGoals` means unallocated liquid balances only. It is not a safe-to-spend forecast and does not deduct future bills or cash buffers; UI should label it accordingly.
- Missing exchange rates make aggregates partial and emit warnings. Cross-currency transfers are explicitly rejected until both settlement currency legs can be supplied; same-currency transfers and dated FX valuation are supported.
- VaultDocument.importMappings stores environment-local saved CSV mappings. VaultStore.mutate accepts attachment/mapping metadata atomically; failures roll all of these back. PortableBackup.decrypt(expectedEnvironmentID:) validates replacement-target identity; omit that argument for restore-as-new.

## Audit refinements
- `Transaction.tags` defaults to empty when reading earlier schema-1 data. VaultDocument importMappings and savedFilters likewise have explicit compatibility defaults; required financial fields such as transaction amounts never default silently.
- Archiving an account changes list visibility only. `includedInNetWorth` governs accounting inclusion, preserving historical totals when an account is archived.
- Net-worth history omits periods lacking sufficient balance anchors or currency rates. Unknown prior balances are not plotted as zero.
- InvestmentActivity.recordedAt permits a later closing snapshot to absorb an earlier same-day activity. A new activity after an existing snapshot needs an explicit snapshot anchor.
- Account currency changes with monetary history are rejected. Balance-method changes that rewrite history are rejected; ledger-to-holdings is allowed because the cash ledger remains intact.
- Financial metadata cannot bypass the audited mutation path. Reconciliation staleness includes holdings, activities, and manual valuation changes.

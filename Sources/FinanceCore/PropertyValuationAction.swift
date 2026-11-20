import Foundation

public struct PropertyActionTool: Sendable {
    public let name:String
    public let description:String
    public let inputSchema:JSONValue
}

/// Explicit local valuation commands. Web results must be verified separately.
public enum PropertyValuationAction {
    public static let tools:[PropertyActionTool] = {
        let string:JSONValue = .object(["type":.string("string")])
        var fields=Dictionary(uniqueKeysWithValues:["account_id","property_identity","value","source_url","source_date","estimate_type","idempotency_key"].map{($0,string)})
        fields["expected_revision"] = .object(["type":.string("integer")])
        let lookup=PropertyActionTool(name:"lookup_property_value",description:"Check an explicitly supplied Zillow listing for availability and property identity. No supported automatic Zestimate provider is configured; unavailable estimates must be supplied by the user.",inputSchema:.object(["type":.string("object"),"properties":.object(["source_url":string,"property_identity":string]),"required":.array([.string("source_url"),.string("property_identity")]),"additionalProperties":.bool(false)]))
        return [lookup,PropertyActionTool(name:"record_property_valuation",description:"Record a user-supplied sourced property value. Requires explicit write control and a value supplied in the original question; never invent a Zestimate.",inputSchema:.object(["type":.string("object"),"properties":.object(fields),"required":.array(fields.keys.sorted().map{.string($0)}),"additionalProperties":.bool(false)]))]
    }()
    @MainActor public static func record(arguments:[String:JSONValue],store:VaultStore,question:String,allowWrites:Bool)throws->JSONValue {
        try Task.checkCancellation()
        let allowed:Set<String>=["account_id","property_identity","value","source_url","source_date","estimate_type","idempotency_key","expected_revision"]
        guard Set(arguments.keys)==allowed,case .number(let revision)?=arguments["expected_revision"],revision>0,revision==Decimal(arguments["expected_revision"]?.intValue ?? 0) else{throw VaultError.message("INVALID_ARGUMENT: exact fields and integer revision required")}
        guard allowWrites else{throw VaultError.message("WRITE_CONSENT_REQUIRED")}
        func text(_ key:String)throws->String{guard let s=arguments[key]?.stringValue,!s.isEmpty,s.count<=2000 else{throw VaultError.message("INVALID_ARGUMENT: \(key)")};return s}
        let id=try text("account_id"),identity=try text("property_identity"),value=try text("value"),key=try text("idempotency_key")
        let outsideIdentity=question.replacingOccurrences(of:identity,with:" ",options:.caseInsensitive)
        // Parse whole whitespace-delimited tokens, never substrings of dates,
        // identifiers or grouped numbers. Only familiar currency wrappers are stripped.
        let suppliedAmount=Decimal(string:value,locale:Locale(identifier:"en_US_POSIX"))
        let amountPresent=outsideIdentity.split(whereSeparator: { $0.isWhitespace }).contains { raw in
            var token=String(raw)
            if token.hasPrefix("$"){token.removeFirst()}
            if token.hasSuffix(";"){token.removeLast()}
            guard token.range(of:#"^(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]{1,2})?$"#,options:.regularExpression) != nil else{return false}
            return Decimal(string:token.replacingOccurrences(of:",",with:""),locale:Locale(identifier:"en_US_POSIX")) == suppliedAmount
        }
        guard outsideIdentity.range(of:#"(?i)\b(no|not|never|without|don.t)\b"#,options:.regularExpression)==nil else{throw VaultError.message("CLARIFICATION_REQUIRED: Negated or ambiguous write request")}
        let intentPattern=#"(?i)\b(add|record|save|update|set|append)\b"#
        guard question.localizedCaseInsensitiveContains(identity),amountPresent,outsideIdentity.range(of:intentPattern,options:.regularExpression) != nil else{throw VaultError.message("CLARIFICATION_REQUIRED: Original request must identify the property and supplied value")}
        guard value.range(of:#"^\d{1,18}(\.\d{1,2})?$"#,options:.regularExpression) != nil,let amount=Decimal(string:value),key.count<=200 else{throw VaultError.message("INVALID_ARGUMENT")}
        let provenance=try ValuationProvenance(propertyIdentity:identity,sourceURL:text("source_url"),sourceDate:text("source_date"),retrievedAt:nil,estimateType:text("estimate_type"))
        let encoder=JSONEncoder();encoder.outputFormatting=[.sortedKeys]
        let fingerprint=ImportEngine.fingerprint(try encoder.encode(arguments))
        let actor="You:AskProperty"
        if let receipt=store.document.receipts[actor+":"+key]{guard receipt.fingerprint==fingerprint else{throw VaultError.message("IDEMPOTENCY_CONFLICT")};return try .encode(receipt.result)}
        guard let account=store.document.state.accounts.first(where:{$0.id==id}),account.valuationMode == .manual,account.revision==arguments["expected_revision"]?.intValue else{throw VaultError.message("MANUAL_ACCOUNT_OR_REVISION_REQUIRED")}
        guard account.name.trimmingCharacters(in:.whitespacesAndNewlines).caseInsensitiveCompare(identity.trimmingCharacters(in:.whitespacesAndNewlines)) == .orderedSame else{throw VaultError.message("PROPERTY_ACCOUNT_MISMATCH: Name the destination asset with its exact property identity first")}
        try Task.checkCancellation()
        let result=try store.mutate(label:"Record sourced property valuation",actor:actor,idempotencyKey:key,fingerprint:fingerprint){state in
            guard let index=state.accounts.firstIndex(where:{$0.id==id}) else{throw VaultError.message("RECORD_NOT_FOUND")}
            if let previous=account.manualValue,let date=account.valuationDate,!state.valuations.contains(where:{$0.accountID==id && $0.date==date && $0.value==previous}){state.valuations.append(AccountValuation(accountID:id,date:date,value:previous,source:"Previous manual value"))}
            state.accounts[index].revision += 1
            var valuation=AccountValuation(accountID:id,date:provenance.sourceDate,value:amount,source:provenance.estimateType)
            valuation.provenance=provenance;state.valuations.append(valuation)
            if let i=state.accounts.firstIndex(where:{$0.id==id}),state.valuations.filter({$0.accountID==id}).map(\.date).max()==provenance.sourceDate{state.accounts[i].manualValue=amount;state.accounts[i].valuationDate=provenance.sourceDate}
        }
        return try .encode(result)
    }
}

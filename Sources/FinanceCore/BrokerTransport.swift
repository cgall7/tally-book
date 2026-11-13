import Foundation
import Darwin

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String), number(Decimal), bool(Bool), object([String: JSONValue]), array([JSONValue]), null
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode(Decimal.self) { self = .number(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else { self = .array(try c.decode([JSONValue].self)) }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self { case .string(let v): try c.encode(v); case .number(let v): try c.encode(v); case .bool(let v): try c.encode(v); case .object(let v): try c.encode(v); case .array(let v): try c.encode(v); case .null: try c.encodeNil() }
    }
    public var stringValue: String? { if case .string(let v) = self { return v }; return nil }
    public var objectValue: [String: JSONValue]? { if case .object(let v) = self { return v }; return nil }
    public var arrayValue: [JSONValue]? { if case .array(let v) = self { return v }; return nil }
    public var boolValue: Bool? { if case .bool(let v) = self { return v }; return nil }
    public var intValue: Int? {
        if case .number(let value) = self {
            guard !value.isNaN, value >= Decimal(Int.min), value <= Decimal(Int.max) else { return nil }
            var source = value, integral = Decimal()
            NSDecimalRound(&integral, &source, 0, .plain)
            guard integral == value else { return nil }
            return NSDecimalNumber(decimal: value).intValue
        }
        return stringValue.flatMap(Int.init)
    }
    public subscript(key: String) -> JSONValue? { objectValue?[key] }
    public static func encode<T: Encodable>(_ value: T) throws -> JSONValue { try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value)).financialStrings() }
    private func financialStrings(key: String = "") -> JSONValue {
        let monetary = ["amount","signedAmount","openingBalance","manualValue","planned","quantity","price","costBasis","targetAmount","monthlyContribution","annualGrowthRate","inflationRate","value","netWorth","assets","liabilities","cash","income","spending","budgetTotal","budgetRemaining","savingsRate","funded","monthlyRequired","projectedAmount","shortfall","rateToBase","statementBalance","ledgerBalance","annualRate","downPaymentPercent","closingCosts","movingCosts","reserves","purchasePrice","mortgageRate","annualTax","annualInsurance","monthlyHOA","statementOpeningBalance","statementClosingBalance","total","marketValue","unrealizedGain","difference","balance","currentAmount","cashTarget","mortgagePrincipal"]
        switch self {
        case .number(let n) where monetary.contains(key): return .string(NSDecimalNumber(decimal:n).stringValue)
        case .object(let obj): return .object(obj.mapValues { $0 }.reduce(into: [String:JSONValue]()) { $0[$1.key] = $1.value.financialStrings(key:$1.key) })
        case .array(let values): return .array(values.map { $0.financialStrings(key:key) })
        default: return self
        }
    }
    public func decode<T: Decodable>(_ type: T.Type) throws -> T { try JSONDecoder().decode(type, from: JSONEncoder().encode(self)) }
}

public struct BrokerRequest: Codable, Sendable {
    public var token: String
    public var environmentID: String
    public var tool: String
    public var arguments: [String: JSONValue]
    public var requestID: String
    public init(token: String, environmentID: String, tool: String, arguments: [String: JSONValue], requestID: String = UUID().uuidString) { self.token=token; self.environmentID=environmentID; self.tool=tool; self.arguments=arguments; self.requestID=requestID }
}
public struct BrokerResponse: Codable, Sendable {
    public var success: Bool
    public var result: JSONValue?
    public var error: String?
    public var environmentID: String?
    public init(success: Bool, result: JSONValue? = nil, error: String? = nil, environmentID: String? = nil) { self.success=success; self.result=result; self.error=error; self.environmentID=environmentID }
}
public struct AgentConfiguration: Codable, Sendable {
    public var socketPath: String
    public var environmentID: String
    public var token: String
    public init(socketPath: String, environmentID: String, token: String) { self.socketPath=socketPath; self.environmentID=environmentID; self.token=token }
}
public enum BrokerError: Error, LocalizedError { case message(String); public var errorDescription: String? { if case .message(let s)=self { return s }; return nil } }
private func socketAddress(_ path: String) throws -> sockaddr_un {
    guard path.utf8.count < 104 else { throw BrokerError.message("Socket path is too long") }
    var a = sockaddr_un(); a.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &a.sun_path) { bytes in bytes.initializeMemory(as: UInt8.self, repeating: 0); path.utf8CString.withUnsafeBytes { bytes.copyBytes(from: $0) } }
    a.sun_len = UInt8(MemoryLayout<sockaddr_un>.size); return a
}
private func writePacket(_ data: Data, to fd: Int32) throws {
    guard data.count < 8_000_000 else { throw BrokerError.message("RESULT_TOO_LARGE") }
    var packet = data; packet.append(10)
    try packet.withUnsafeBytes { raw in
        var offset=0
        while offset < raw.count { let n=Darwin.write(fd, raw.baseAddress!.advanced(by: offset), raw.count-offset); guard n>0 else { throw BrokerError.message("IPC_WRITE_FAILED") }; offset += n }
    }
}
private func readPacket(from fd: Int32) throws -> Data {
    var output=Data(), buf=[UInt8](repeating:0,count:8192)
    while output.count < 8_000_000 {
        let n=Darwin.read(fd,&buf,buf.count)
        guard n>0 else { throw BrokerError.message("IPC_CONNECTION_CLOSED") }
        if let end=buf.prefix(n).firstIndex(of:10) { output.append(contentsOf:buf.prefix(end)); return output }
        output.append(contentsOf:buf.prefix(n))
    }
    throw BrokerError.message("REQUEST_TOO_LARGE")
}
private func configureSocket(_ fd: Int32) { var noSig:Int32=1; setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&noSig,socklen_t(MemoryLayout<Int32>.size)); var timeout=timeval(tv_sec:30,tv_usec:0); setsockopt(fd,SOL_SOCKET,SO_RCVTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size)); setsockopt(fd,SOL_SOCKET,SO_SNDTIMEO,&timeout,socklen_t(MemoryLayout<timeval>.size)) }

public enum BrokerClient {
    public static func call(_ request: BrokerRequest, socketPath: String) throws -> BrokerResponse {
        let fd=socket(AF_UNIX,SOCK_STREAM,0); guard fd>=0 else { throw BrokerError.message("IPC_UNAVAILABLE") }; defer { close(fd) }; configureSocket(fd)
        var address=try socketAddress(socketPath)
        let connected=withUnsafePointer(to:&address) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.connect(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard connected==0 else { throw BrokerError.message("APP_NOT_RUNNING: Open Tally Book before using financial tools.") }
        try writePacket(JSONEncoder().encode(request),to:fd)
        return try JSONDecoder().decode(BrokerResponse.self,from:readPacket(from:fd))
    }
}

public final class BrokerServer: @unchecked Sendable {
    private var descriptor:Int32 = -1
    public let path:String
    private let queue=DispatchQueue(label:"tallybook.broker",qos:.userInitiated)
    private var source: DispatchSourceRead?
    public init(path:String) { self.path=path }
    public func start(handler:@escaping @Sendable (BrokerRequest) async -> BrokerResponse) throws {
        guard descriptor<0 else { return }
        let parent=URL(fileURLWithPath:path).deletingLastPathComponent(); try FileManager.default.createDirectory(at:parent,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        if FileManager.default.fileExists(atPath:path) {
            let probe=socket(AF_UNIX,SOCK_STREAM,0); var a=try socketAddress(path)
            let alive=withUnsafePointer(to:&a) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.connect(probe,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) } }; close(probe)
            guard alive != 0 else { throw BrokerError.message("Another Tally Book instance owns this data directory.") }
            unlink(path)
        }
        let fd=socket(AF_UNIX,SOCK_STREAM,0); guard fd>=0 else { throw BrokerError.message("IPC_UNAVAILABLE") }; descriptor=fd
        var a=try socketAddress(path)
        let bound=withUnsafePointer(to:&a) { $0.withMemoryRebound(to:sockaddr.self,capacity:1) { Darwin.bind(fd,$0,socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard bound==0, listen(fd,16)==0 else { close(fd); descriptor = -1; throw BrokerError.message("IPC_BIND_FAILED") }
        chmod(path,0o600)
        let src=DispatchSource.makeReadSource(fileDescriptor:fd,queue:queue); source=src
        src.setEventHandler {
            let client=accept(fd,nil,nil); guard client>=0 else { return }; configureSocket(client)
            DispatchQueue.global(qos:.userInitiated).async {
                do {
                    let request=try JSONDecoder().decode(BrokerRequest.self,from:readPacket(from:client))
                    Task { let result=await handler(request); try? writePacket(JSONEncoder().encode(result),to:client); close(client) }
                } catch { try? writePacket(JSONEncoder().encode(BrokerResponse(success:false,error:"INVALID_REQUEST")),to:client); close(client) }
            }
        }; src.resume()
    }
    public func stop() { source?.cancel(); source=nil; if descriptor>=0 { close(descriptor); descriptor = -1; unlink(path) } }
    deinit { stop() }
}

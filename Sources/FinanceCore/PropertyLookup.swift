import Foundation

public enum PropertyLookup {
    public static func validatedURL(_ text:String)throws->URL {
        guard let c=URLComponents(string:text),c.scheme=="https",c.host=="www.zillow.com",c.user==nil,c.password==nil,c.port==nil,c.path.hasPrefix("/homedetails/"),let url=c.url else{throw VaultError.message("SOURCE_URL_DENIED: Use an HTTPS www.zillow.com/homedetails/ listing")}
        return url
    }
    /// Returns source evidence only. A page response never authorizes a financial write.
    public static func fetch(sourceURL:String,propertyIdentity:String) async throws -> JSONValue {
        let url=try validatedURL(sourceURL)
        let delegate=NoRedirects()
        let config=URLSessionConfiguration.ephemeral;config.timeoutIntervalForRequest=15;config.httpCookieStorage=nil;config.urlCache=nil
        let session=URLSession(configuration:config,delegate:delegate,delegateQueue:nil)
        defer{session.invalidateAndCancel()}
        let (bytes,response)=try await session.bytes(from:url)
        guard let response=response as? HTTPURLResponse,response.statusCode==200 else{throw VaultError.message("SOURCE_UNAVAILABLE: Zillow did not return an accessible listing")}
        var data=Data()
        for try await byte in bytes {guard data.count<1_000_000 else{throw VaultError.message("SOURCE_TOO_LARGE")};data.append(byte)}
        try Task.checkCancellation()
        let html=String(decoding:data,as:UTF8.self)
        guard !propertyIdentity.isEmpty,html.localizedCaseInsensitiveContains(propertyIdentity) else{throw VaultError.message("PROPERTY_IDENTITY_UNVERIFIED")}
        // Do not turn arbitrary prices or model-interpreted HTML into a Zestimate.
        return .object(["source_url":.string(url.absoluteString),"property_identity":.string(propertyIdentity),"retrieved_at":.string(FinanceDate.timestamp()),"status":.string("SOURCE_UNAVAILABLE: No supported verified estimate payload. Supply the source value and date explicitly; listing prices are not Zestimates.")])
    }
}
private final class NoRedirects:NSObject,URLSessionTaskDelegate,@unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping(URLRequest?)->Void){completionHandler(nil)}
}

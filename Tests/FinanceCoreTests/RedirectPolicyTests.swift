import XCTest
@testable import LocalAI

final class LocalAIRedirectPolicyTests: XCTestCase {
    func testRejectsRedirectsWithoutForwardingTheRequest() {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let task = session.dataTask(with: URL(string: "http://127.0.0.1/source")!)
        defer { task.cancel() }
        for status in [301, 302, 303, 307, 308] {
            for destination in ["http://127.0.0.1/other", "https://example.invalid/receive"] {
                let response = HTTPURLResponse(url: task.originalRequest!.url!, statusCode: status,
                                               httpVersion: "HTTP/1.1", headerFields: ["Location": destination])!
                var called = false
                LocalAIRedirectPolicy().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                  newRequest: URLRequest(url: URL(string: destination)!)) { request in
                    called = true
                    XCTAssertNil(request)
                }
                XCTAssertTrue(called)
            }
        }
    }

    func testLiveHTTPRedirectDoesNotReachReceiver() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let marker = root.appendingPathComponent("received")
        let script = root.appendingPathComponent("server.py")
        try #"""
import http.server,sys
class H(http.server.BaseHTTPRequestHandler):
 def do_POST(self):
  self.rfile.read(int(self.headers.get('Content-Length','0')))
  self.do_GET()
 def do_GET(self):
  if self.path == '/target':
   open(sys.argv[1],'w').write('received')
   self.send_response(200);self.end_headers();self.wfile.write(b'{}')
  else:
   self.send_response(307);self.send_header('Location',f'http://127.0.0.1:{self.server.server_port}/target');self.end_headers()
 def log_message(self,*args): pass
server=http.server.HTTPServer(('127.0.0.1',0),H)
print(server.server_port,flush=True)
server.serve_forever()
"""#.write(to: script, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/python3")
        process.arguments = [script.path, marker.path]
        let pipe = Pipe(); process.standardOutput = pipe
        try process.run()
        defer { process.terminate(); process.waitUntilExit() }
        let port = String(data: pipe.fileHandleForReading.availableData, encoding: .utf8)!.trimmingCharacters(in: .whitespacesAndNewlines)
        let session = URLSession(configuration: .ephemeral, delegate: LocalAIRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)/source")!)
        request.timeoutInterval = 5
        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 307)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        // Exercise the production session constructors too, so removing their
        // delegate cannot silently leave this boundary test green.
        let discovered = await LocalAIDiscovery.get(request.url!, timeout: 5)
        XCTAssertNil(discovered)
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
        let client = try LocalAIClient(baseURL: request.url!, apiKey: nil,
                                       model: "fictional", appName: "Fixture", timeout: 5)
        do {
            _ = try await client.complete([LocalAIMessage(role: .user, content: "FICTIONAL_PROMPT")])
            XCTFail("A redirect must not produce a completion")
        } catch { /* A refused redirect is surfaced as an HTTP error. */ }
        XCTAssertFalse(FileManager.default.fileExists(atPath: marker.path))
    }
}

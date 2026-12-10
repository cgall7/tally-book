import SwiftUI

private final class ReleaseRequestPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct AppUpdateSettings: View {
    @State private var checking = false
    @State private var message: String?
    @State private var showReleases = false
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    private let releases = URL(string: "https://github.com/cgall7/tally-book/releases")!

    var body: some View {
        TallyBookCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    SectionHeading(title: "About Tally Book", subtitle: version.map { "Version \($0) · Build \(build ?? "unknown")" } ?? "Development build")
                    Spacer()
                    Button(checking ? "Checking…" : "Check for Updates") {
                        Task { await check() }
                    }.buttonStyle(TallyBookButtonStyle()).disabled(checking)
                }
                if let message { Text(message).font(.callout) }
                if showReleases { Link("View releases on GitHub", destination: releases) }
            }
        }
    }

    @MainActor private func check() async {
        guard !checking else { return }
        checking = true
        message = nil
        showReleases = false
        defer { checking = false }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: ReleaseRequestPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let url = URL(string: "https://api.github.com/repos/cgall7/tally-book/releases/latest")!
            var request = URLRequest(url: url, timeoutInterval: 15)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            let result = try GitHubReleaseCheck.evaluate(status: status, data: data, installed: version)
            message = result.message
            showReleases = result.showReleases
        } catch {
            message = "Couldn’t check GitHub. Try again or view releases in your browser."
            showReleases = true
        }
    }
}

struct GitHubReleaseCheck {
    let message: String
    var showReleases = false

    static func evaluate(status: Int?, data: Data, installed: String?) throws -> Self {
        if status == 404 {
            return Self(message: "No published release is available on GitHub.")
        }
        guard status == 200 else { throw URLError(.badServerResponse) }
        struct Release: Decodable { let tag_name: String }
        let tag = try JSONDecoder().decode(Release.self, from: data).tag_name
        let latest = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        let format = #"^[0-9]+\.[0-9]+\.[0-9]+$"#
        guard let installed, [latest, installed].allSatisfy({ $0.range(of: format, options: .regularExpression) != nil }) else {
            return Self(message: "Check the release notes to compare versions.", showReleases: true)
        }
        if latest.compare(installed, options: .numeric) == .orderedDescending {
            return Self(message: "Version \(latest) is available.", showReleases: true)
        }
        return Self(message: "You’re up to date.")
    }
}

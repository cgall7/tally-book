import Foundation

/// Looks for local AI runtimes on this Mac and reports exactly what it found,
/// including the reason a runtime cannot be used. The UI never guesses: it shows
/// `detail` and the name of the app the person needs to open.
public enum LocalAIDiscovery {

    /// Probes every known runtime in parallel. Order is stable so the UI does not
    /// reshuffle between checks.
    public static func probeAll(customEndpoint: URL? = nil, timeout: TimeInterval = 2.0) async -> [LocalAIService] {
        async let maple = probeMaple(timeout: timeout)
        async let ollama = probeOllama(timeout: timeout)
        async let lmStudio = probeLMStudio(timeout: timeout)
        var results = [await maple, await ollama, await lmStudio]
        let custom: LocalAIService? = customEndpoint.map { url in
            LocalAIService(provider: .custom, baseURL: url, models: [], status: .notRunning, detail: "Not checked yet.")
        }
        if let custom { results.append(custom) }
        return results
    }

    /// Re-checks one provider, used by "Check again" and by the provider switcher.
    public static func probe(_ provider: LocalAIProvider, customEndpoint: URL? = nil, timeout: TimeInterval = 2.0) async -> LocalAIService {
        switch provider {
        case .maple: return await probeMaple(timeout: timeout)
        case .ollama: return await probeOllama(timeout: timeout)
        case .lmStudio: return await probeLMStudio(timeout: timeout)
        case .custom:
            guard let customEndpoint else {
                return LocalAIService(provider: .custom, status: .notRunning, detail: "No address set.")
            }
            return await probeOpenAICompatible(provider: .custom, baseURL: customEndpoint, apiKey: nil, timeout: timeout)
        }
    }

    // MARK: Maple

    public static func probeMaple(timeout: TimeInterval = 2.0) async -> LocalAIService {
        let config = MapleConfig.read()
        let base = config?.baseURL ?? MapleConfig.defaultURL
        // Health first: it distinguishes "app closed" from "wrong key".
        guard let health = await get(base.deletingLastPathComponent().appendingPathComponent("health"), timeout: timeout) else {
            return LocalAIService(provider: .maple, baseURL: base, status: .notRunning,
                                  detail: "Maple is not running. Open Maple to answer questions on this Mac.")
        }
        guard let object = try? JSONSerialization.jsonObject(with: health) as? [String: Any],
              (object["service"] as? String) == "maple-proxy" || object["status"] as? String == "ok" else {
            return LocalAIService(provider: .maple, baseURL: base, status: .notRunning,
                                  detail: "Something is listening on \(LocalAIPolicy.label(for: base)) but it is not Maple.")
        }
        guard let config, !config.apiKey.isEmpty else {
            return LocalAIService(provider: .maple, baseURL: base, status: .needsKey,
                                  detail: "Maple is running but has not written its API key yet. Open Maple once to finish setup.")
        }
        return await probeOpenAICompatible(provider: .maple, baseURL: base, apiKey: config.apiKey, timeout: timeout,
                                           runningDetail: "Maple is running and ready.")
    }

    // MARK: Ollama

    public static func probeOllama(timeout: TimeInterval = 2.0) async -> LocalAIService {
        let base = URL(string: "http://127.0.0.1:\(LocalAIProvider.ollama.defaultPort)")!
        guard let data = await get(base.appendingPathComponent("api/tags"), timeout: timeout) else {
            return LocalAIService(provider: .ollama, baseURL: base, models: [], status: .notRunning,
                                  detail: "Ollama is not running. Open Ollama or run `ollama serve`.")
        }
        struct Tags: Decodable { struct Item: Decodable { let name: String }; let models: [Item]? }
        let models = (try? JSONDecoder().decode(Tags.self, from: data))?.models?.map(\.name) ?? []
        guard !models.isEmpty else {
            return LocalAIService(provider: .ollama, baseURL: base.appendingPathComponent("v1"), models: [], status: .noModels,
                                  detail: "Ollama is running but has no models installed. Pull a model first.")
        }
        return LocalAIService(provider: .ollama, baseURL: base.appendingPathComponent("v1"), models: models.sorted(), status: .ready,
                              detail: "Ollama is running with \(models.count) \(models.count == 1 ? "model" : "models").")
    }

    // MARK: LM Studio

    public static func probeLMStudio(timeout: TimeInterval = 2.0) async -> LocalAIService {
        let base = URL(string: "http://127.0.0.1:\(LocalAIProvider.lmStudio.defaultPort)/v1")!
        let result = await probeOpenAICompatible(provider: .lmStudio, baseURL: base, apiKey: nil, timeout: timeout,
                                                 runningDetail: "LM Studio is running.")
        return result
    }

    // MARK: Shared OpenAI-compatible probe

    static func probeOpenAICompatible(provider: LocalAIProvider, baseURL: URL, apiKey: String?, timeout: TimeInterval, runningDetail: String? = nil) async -> LocalAIService {
        guard LocalAIPolicy.permits(baseURL) else {
            return LocalAIService(provider: provider, baseURL: baseURL, status: .notRunning,
                                  detail: "That address is not on this Mac.")
        }
        var request = URLRequest(url: baseURL.appendingPathComponent("models"))
        request.timeoutInterval = timeout
        if let apiKey, !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization") }
        let outcome = await send(request, timeout: timeout)
        switch outcome {
        case .unreachable:
            return LocalAIService(provider: provider, baseURL: baseURL, models: [], status: .notRunning,
                                  detail: "\(provider.appName) is not running. Open \(provider.appName) to answer questions on this Mac.")
        case .failure(let status):
            if status == 401 || status == 403 {
                return LocalAIService(provider: provider, baseURL: baseURL, models: [], status: .needsKey,
                                      detail: "\(provider.appName) is running but rejected the key. Open \(provider.appName) and check its local API is on.")
            }
            return LocalAIService(provider: provider, baseURL: baseURL, models: [], status: .unsupported,
                                  detail: "\(provider.appName) is running but its local API did not answer at \(LocalAIPolicy.label(for: baseURL)).")
        case .success(let data):
            let models = (try? JSONDecoder().decode(ModelList.self, from: data))?.data?.map(\.id).sorted() ?? []
            guard !models.isEmpty else {
                return LocalAIService(provider: provider, baseURL: baseURL, models: [], status: .noModels,
                                      detail: "\(provider.appName) is running but has no model loaded.")
            }
            return LocalAIService(provider: provider, baseURL: baseURL, models: models, status: .ready,
                                  detail: runningDetail ?? "\(provider.appName) is running with \(models.count) \(models.count == 1 ? "model" : "models").")
        }
    }

    // MARK: Small HTTP helpers with hard timeouts

    enum Outcome: Sendable { case success(Data), failure(Int), unreachable }

    static func send(_ request: URLRequest, timeout: TimeInterval) async -> Outcome {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        config.connectionProxyDictionary = [:]
        config.httpCookieStorage = nil
        config.urlCache = nil
        config.waitsForConnectivity = false
        let session = URLSession(configuration: config, delegate: LocalAIRedirectPolicy(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return status == 200 ? .success(data) : .failure(status)
        } catch {
            return .unreachable
        }
    }

    static func get(_ url: URL, timeout: TimeInterval) async -> Data? {
        guard LocalAIPolicy.permits(url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        if case .success(let data) = await send(request, timeout: timeout) { return data }
        return nil
    }
}

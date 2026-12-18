import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// What the server returns (server/src/schema.ts InferenceSchema).
public struct Inference: Decodable, Equatable, Sendable {
    public let show: Bool
    public let intent: String
    public let kind: String
    public let title: String
    public let body: String
    public let suggestions: [String]

    public init(show: Bool, intent: String, kind: String, title: String, body: String, suggestions: [String]) {
        self.show = show; self.intent = intent; self.kind = kind
        self.title = title; self.body = body; self.suggestions = suggestions
    }
}

public struct InferRequest: Encodable, Sendable {
    public struct Page: Encodable, Sendable {
        public let url: String
        public let title: String
        public let lang: String?
    }
    public let page: Page
    public let locale: String
    public let signals: [Signal]

    public init(appName: String, bundleId: String, windowTitle: String, locale: String, signals: [Signal]) {
        let title = Privacy.clean(windowTitle.isEmpty ? appName : "\(appName) — \(windowTitle)", max: 280)
        page = Page(url: "app://\(bundleId)", title: title, lang: nil)
        self.locale = String(locale.prefix(10))
        // Repeated edits are trimmed to the changed region; at most 6 signals are sent.
        self.signals = signals.suffix(6).map {
            if case let .repeatedEdit(versions, label) = $0 {
                return .repeatedEdit(versions: SignalDetector.focusVersions(versions), fieldLabel: label)
            }
            return $0
        }
    }
}

public enum PointerClientError: Error, Equatable {
    case notConfigured
    case http(Int)
}

/// Talks to the Pointer AI backend. The Claude API key lives only on the server.
public struct PointerClient: Sendable {
    public let serverURL: URL
    public let token: String

    public init(serverURL: URL, token: String) {
        self.serverURL = serverURL
        self.token = token
    }

    public func makeRequest(_ body: InferRequest) throws -> URLRequest {
        guard !token.isEmpty else { throw PointerClientError.notConfigured }
        var req = URLRequest(url: serverURL.appendingPathComponent("v1/infer"))
        req.httpMethod = "POST"
        req.timeoutInterval = 35
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("Bearer \(token)", forHTTPHeaderField: "authorization")
        req.httpBody = try JSONEncoder().encode(body)
        return req
    }

    public func infer(_ body: InferRequest) async throws -> Inference {
        let req = try makeRequest(body)
        let (data, resp) = try await URLSession.shared.data(for: req)
        let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw PointerClientError.http(status) }
        return try JSONDecoder().decode(Inference.self, from: data)
    }
}

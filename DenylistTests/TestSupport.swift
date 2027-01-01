import Foundation
import Testing

/// A unique temporary file URL so each test gets its own plist and never touches real app data.
func temporaryFileURL(_ name: String) -> URL {
    FileManager.default.temporaryDirectory
        .appending(path: "DenylistTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        .appending(path: name)
}

/// Parent for every suite that uses MockURLProtocol. Its state is global, and `.serialized` on a
/// parent applies to nested suites too, so these suites never run at the same time.
@Suite(.serialized)
enum MockNetwork {}

/// What a stubbed request looked like when it reached the "network".
nonisolated struct RecordedRequest: Sendable {
    let method: String
    /// Path as sent, including the real profile ID.
    let path: String
    let apiKey: String?
    let contentType: String?
    let body: Data?

    /// Raw query string, e.g. "from=-7d&limit=100" (empty when there is none).
    let query: String

    var bodyString: String? { body.flatMap { String(data: $0, encoding: .utf8) } }
}

/// Intercepts URLSession traffic so tests never touch the real NextDNS API.
/// State is global, so suites that use it must run serialized.
nonisolated final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    typealias Responder = @Sendable (RecordedRequest) -> (status: Int, body: String)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var responder: Responder?
    nonisolated(unsafe) private static var recorded: [RecordedRequest] = []

    /// Installs the stub and clears previously recorded requests.
    static func install(_ responder: @escaping Responder) {
        lock.withLock {
            self.responder = responder
            recorded = []
        }
    }

    static var requests: [RecordedRequest] {
        lock.withLock { recorded }
    }

    /// A session whose only protocol handler is this mock.
    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        let record = RecordedRequest(
            method: request.httpMethod ?? "GET",
            path: url.path,
            apiKey: request.value(forHTTPHeaderField: "X-Api-Key"),
            contentType: request.value(forHTTPHeaderField: "Content-Type"),
            body: Self.body(of: request),
            query: url.query ?? ""
        )

        let responder = Self.lock.withLock { () -> Responder? in
            Self.recorded.append(record)
            return Self.responder
        }
        let result = responder?(record) ?? (status: 500, body: "")

        // A status of -1 stands for "no connection": the request fails before any response arrives.
        if result.status == -1 {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }

        guard let response = HTTPURLResponse(url: url, statusCode: result.status,
                                             httpVersion: nil,
                                             headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(result.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    /// URLSession hands request bodies to protocols as a stream, not `httpBody`.
    private static func body(of request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 1024)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data
    }
}

/// Collects log lines emitted by the client from any thread.
nonisolated final class LogCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String] = []

    var lines: [String] { lock.withLock { storage } }

    func record(_ message: String) {
        lock.withLock { storage.append(message) }
    }
}

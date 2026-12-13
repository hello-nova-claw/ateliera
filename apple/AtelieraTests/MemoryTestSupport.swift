import Foundation

@testable import Ateliera

// Stand-ins for the network, the keychain and the memory. No test here reaches a server.

/// Answers every request from a list, and keeps what was asked.
final class StubServer: URLProtocol {
  struct Reply {
    var status = 200
    var body = "{}"
    var redirect: String?
    var failure: URLError.Code?
  }
  struct Seen {
    let method: String
    let url: URL
    let headers: [String: String]
    let body: Data
  }
  nonisolated(unsafe) static var replies: [Reply] = []
  nonisolated(unsafe) static var seen: [Seen] = []

  static func start(_ replies: [Reply]) -> URLSessionConfiguration {
    self.replies = replies
    seen = []
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubServer.self]
    return configuration
  }

  override static func canInit(with request: URLRequest) -> Bool { true }
  override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    guard let url = request.url else { return }
    Self.seen.append(
      Seen(
        method: request.httpMethod ?? "", url: url, headers: request.allHTTPHeaderFields ?? [:],
        body: request.httpBody ?? Self.read(request.httpBodyStream)))
    let reply = Self.replies.isEmpty ? Reply(status: 500) : Self.replies.removeFirst()
    if let failure = reply.failure {
      client?.urlProtocol(self, didFailWithError: URLError(failure))
      return
    }
    let headers = reply.redirect.map { ["Location": $0] } ?? [:]
    guard
      let response = HTTPURLResponse(
        url: url, statusCode: reply.status, httpVersion: "HTTP/1.1", headerFields: headers)
    else { return }
    if let target = reply.redirect.flatMap({ URL(string: $0) }) {
      client?.urlProtocol(
        self, wasRedirectedTo: URLRequest(url: target), redirectResponse: response)
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  private static func read(_ stream: InputStream?) -> Data {
    guard let stream else { return Data() }
    stream.open()
    defer { stream.close() }
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 {
      data.append(contentsOf: buffer[0..<count])
    }
    return data
  }
}

final class StubVault: ConnectionVault {
  var connection: MemoryConnection?
  var fails = false
  struct Failure: Error {}

  func read() throws -> MemoryConnection? {
    if fails { throw Failure() }
    return connection
  }
  func save(_ connection: MemoryConnection) throws {
    if fails { throw Failure() }
    self.connection = connection
  }
  func delete() throws {
    if fails { throw Failure() }
    connection = nil
  }
}

final class StubMemory: MemoryService {
  var copies: [String: MemoryEntry] = [:]
  var calls = 0
  var shareFailure: ShareFailure?
  /// Runs where the real service has made the session but not yet sent the entry.
  var beforeSending: @MainActor () async -> Void = {}
  /// Runs where the entry has arrived and the app doesn't know yet.
  var afterSending: @MainActor () -> Void = {}
  var deleteError: MemoryError?

  func names(in account: MemoryAccount) async throws -> [String] { [] }
  func share(
    _ entry: MemoryEntry, as session: String, with connection: MemoryConnection,
    lastCheck: @MainActor @Sendable () -> MemoryError?
  ) async throws {
    calls += 1
    await beforeSending()
    if let reason = await lastCheck() {
      throw ShareFailure(reason: reason, remains: .emptySession)
    }
    if let shareFailure { throw shareFailure }
    copies[session] = entry
    await afterSending()
  }
  func delete(_ session: String, from account: MemoryAccount) async throws {
    calls += 1
    if let deleteError { throw deleteError }
    copies[session] = nil
  }
}

enum MemoryFixture {
  static let key = "invented-key-123"
  /// Later than every invented note, whatever this machine's clock says.
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  static func account(
    server: String = "https://memory.example", workspace: String = "garden"
  ) throws -> MemoryAccount {
    guard let account = MemoryAccount(server: server, workspace: workspace, key: key) else {
      throw URLError(.badURL)
    }
    return account
  }

  static func connection(workspace: String = "garden") throws -> MemoryConnection {
    MemoryConnection(
      account: try account(workspace: workspace), person: "Robin", agents: ["Wren", "Finch"])
  }

  static func note(_ body: String = "An invented line.") -> StudioNote {
    StudioNote.capture(
      title: nil, body: body, id: "note-1", created: "2026-01-10T08:00:00.000+11:00")
  }

  static func entry(_ note: StudioNote = note(), access: AiAccessConfig = .open) -> MemoryEntry? {
    MemoryEntry(note: note, access: access, now: now)
  }
}

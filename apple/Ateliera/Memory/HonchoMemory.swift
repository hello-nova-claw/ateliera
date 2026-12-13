import Foundation

// Honcho's REST API, version 3: https://honcho.dev/docs. The only file in the Apple app
// that talks to the network, allowed by name in bin/check-privacy.mjs.
//
// Nothing is kept between requests: no cookies, cache or stored credentials. Redirects
// are refused, because following one would send the entry and the key somewhere the
// person didn't choose.
final class HonchoMemory: MemoryService {
  static let defaultServer = "https://api.honcho.dev"
  private static let pageSize = 100
  /// Far more names than anyone can pick from. Stops a server that never runs out of pages.
  private static let pageLimit = 50
  /// How many messages Honcho takes in one request.
  private static let messageLimit = 100

  private let session: URLSession

  init(configuration: URLSessionConfiguration = .ephemeral) {
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    configuration.urlCache = nil
    configuration.urlCredentialStorage = nil
    configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
    configuration.timeoutIntervalForRequest = 30
    configuration.timeoutIntervalForResource = 60
    session = URLSession(
      configuration: configuration, delegate: RedirectRefuser(), delegateQueue: nil)
  }

  deinit { session.finishTasksAndInvalidate() }

  func names(in account: MemoryAccount) async throws -> [String] {
    var names: [String] = []
    for page in 1...Self.pageLimit {
      let query = [
        URLQueryItem(name: "page", value: String(page)),
        URLQueryItem(name: "size", value: String(Self.pageSize)),
      ]
      let data = try await send("POST", ["peers", "list"], query: query, to: account)
      guard let found = try? JSONDecoder().decode(PeerPage.self, from: data) else {
        throw MemoryError.unexpectedReply
      }
      names += found.items.map(\.id)
      if found.items.count < Self.pageSize {
        return Array(Set(names)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
      }
    }
    throw MemoryError.tooManyNames  // a short list would look like the whole one
  }

  func share(
    _ entry: MemoryEntry, as session: String, with connection: MemoryConnection,
    ifStillAllowed allowed: @MainActor @Sendable () -> Bool
  ) async throws {
    guard entry.parts.count <= Self.messageLimit else {
      throw ShareFailure(reason: .tooLong, remains: .nothing)
    }
    let written = entry.written.map(Self.utc)
    // The agents have to be in the session, watching the person, or they learn nothing.
    var peers = [
      connection.person: WirePeer(observeMe: true, observeOthers: false, joinedAt: written)
    ]
    for agent in connection.agents where agent != connection.person {
      // Joined when the entry was written: an agent can't find messages from before it did.
      peers[agent] = WirePeer(observeMe: false, observeOthers: true, joinedAt: written)
    }
    do {
      try await send(
        "POST", ["sessions"], body: WireSession(id: session, peers: peers), to: connection.account)
    } catch {
      throw Self.failure(error, ifItWorked: .emptySession, ifNot: .nothing)
    }
    // Last look before the entry's text goes.
    guard await allowed() else {
      throw ShareFailure(reason: .keptFromAi, remains: .emptySession)
    }
    let messages = entry.parts.map {
      WireMessage(content: $0, peerId: connection.person, createdAt: written)
    }
    do {
      try await send(
        "POST", ["sessions", session, "messages"], body: WireMessages(messages: messages),
        to: connection.account)
    } catch {
      throw Self.failure(error, ifItWorked: .perhapsTheEntry, ifNot: .emptySession)
    }
  }

  /// A lost reply or a server's own fault doesn't say whether the request worked.
  private static func failure(
    _ error: Error, ifItWorked worked: ShareFailure.Remains, ifNot failed: ShareFailure.Remains
  ) -> ShareFailure {
    let reason = error as? MemoryError ?? .unexpectedReply
    switch reason {
    case .noReply, .unexpectedReply: return ShareFailure(reason: reason, remains: worked)
    case .rejected(let status) where status >= 500:
      return ShareFailure(reason: reason, remains: worked)
    default: return ShareFailure(reason: reason, remains: failed)
    }
  }

  func delete(_ session: String, from account: MemoryAccount) async throws {
    do {
      try await send("DELETE", ["sessions", session], to: account)
    } catch MemoryError.workspaceNotFound {
      return  // already gone
    }
  }

  // MARK: - Requests

  private static func utc(_ date: Date) -> String {
    NoteTime.timestamp(date, timeZone: .gmt)
  }

  @discardableResult
  private func send(
    _ method: String, _ path: [String], query: [URLQueryItem] = [], body: (any Encodable)? = nil,
    to account: MemoryAccount
  ) async throws -> Data {
    // The account's own check, again: this is the last line before the network.
    // A name such as ".." would turn one address into another.
    let parts = ["v3", "workspaces", account.workspace] + path
    guard account.server.scheme?.lowercased() == "https", parts.allSatisfy(Self.isName) else {
      throw MemoryError.unreachable
    }
    var url = account.server
    for part in parts { url.append(component: part) }
    if !query.isEmpty { url.append(queryItems: query) }

    var request = URLRequest(url: url)
    request.httpMethod = method
    request.setValue("Bearer \(account.key)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    // The system's default names the device's OS version, which no one needs.
    request.setValue("Ateliera", forHTTPHeaderField: "User-Agent")
    if let body {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
      request.setValue("application/json", forHTTPHeaderField: "Content-Type")
      request.httpBody = try encoder.encode(body)
    }

    let reply: (data: Data, response: URLResponse)
    do {
      reply = try await session.data(for: request)
    } catch let error as URLError where Self.neverSent.contains(error.code) {
      throw MemoryError.unreachable  // the system's error can quote the address; ours doesn't
    } catch {
      throw MemoryError.noReply
    }
    guard let http = reply.response as? HTTPURLResponse else { throw MemoryError.unexpectedReply }
    if let problem = Self.problem(status: http.statusCode) { throw problem }
    return reply.data
  }

  /// Failures that come before anything is sent. Any other may have lost only the reply.
  private static let neverSent: Set<URLError.Code> = [
    .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive,
    .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .secureConnectionFailed,
    .serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateNotYetValid,
    .serverCertificateHasUnknownRoot, .appTransportSecurityRequiresSecureConnection,
  ]

  private static func isName(_ part: String) -> Bool {
    part.range(of: #"\A[A-Za-z0-9_-]+\z"#, options: .regularExpression) != nil
  }

  private static func problem(status: Int) -> MemoryError? {
    switch status {
    case 200..<300: return nil
    case 300..<400: return .redirected
    case 401, 403: return .keyRefused
    case 404: return .workspaceNotFound
    case 413: return .tooLong
    default: return .rejected(status: status)
    }
  }
}

// What goes over the wire, and nothing else does.

private struct PeerPage: Decodable { let items: [PeerName] }
private struct PeerName: Decodable { let id: String }

private struct WirePeer: Encodable {
  let observeMe: Bool
  let observeOthers: Bool
  let joinedAt: String?
  enum CodingKeys: String, CodingKey {
    case observeMe = "observe_me"
    case observeOthers = "observe_others"
    case joinedAt = "joined_at"
  }
}
private struct WireSession: Encodable {
  let id: String
  let peers: [String: WirePeer]
}
private struct WireMessage: Encodable {
  let content: String
  let peerId: String
  let createdAt: String?
  enum CodingKeys: String, CodingKey {
    case content
    case peerId = "peer_id"
    case createdAt = "created_at"
  }
}
private struct WireMessages: Encodable { let messages: [WireMessage] }

private final class RedirectRefuser: NSObject, URLSessionTaskDelegate {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? { nil }
}

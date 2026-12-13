import Foundation

// A memory the person runs for their own AI agents, and connects themselves. Ateliera
// only ever adds an entry they confirmed, or deletes one they shared. It reads nothing
// back but the list of names to choose from when connecting.

/// Where the person's memory is, and the key that opens it.
struct MemoryAccount: Codable, Equatable {
  var server: URL
  var workspace: String
  var key: String

  /// Nil unless the address is a plain HTTPS one and the workspace is a name Honcho allows.
  init?(server: String, workspace: String, key: String) {
    let trimmed = server.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = workspace.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parts = URLComponents(string: trimmed), parts.scheme?.lowercased() == "https",
      let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
      parts.query == nil, parts.fragment == nil, let url = parts.url,
      name.range(of: "^[A-Za-z0-9_-]{1,512}$", options: .regularExpression) != nil,
      !secret.isEmpty, secret.unicodeScalars.allSatisfy({ $0.isASCII && $0.value > 32 })
    else { return nil }
    self.server = url
    self.workspace = name
    self.key = secret
  }

  var address: String { Self.address(of: server) }

  /// The whole address without its "https://", so what is shown says exactly where.
  static func address(of server: URL) -> String {
    guard let host = server.host else { return server.absoluteString }
    let port = server.port.map { ":\($0)" } ?? ""
    let path = server.path == "/" ? "" : server.path
    return host + port + path
  }
}

// Keeps the key out of anything that prints a connection.
extension MemoryAccount: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  var description: String { "MemoryAccount(\(address))" }
  var debugDescription: String { description }
  var customMirror: Mirror { Mirror(self, children: []) }
}

struct MemoryConnection: Codable, Equatable {
  var account: MemoryAccount
  /// The name that stands for the person in their memory.
  var person: String
  /// The agents that may learn from what the person shares.
  var agents: [String]
}

protocol MemoryService {
  /// Every name in the workspace, so the person can pick rather than type.
  func names(in account: MemoryAccount) async throws -> [String]
  /// Runs `lastCheck` right before the entry's text is sent, because reaching the memory takes
  /// a while, and sends nothing if it gives a reason not to. Throws `ShareFailure`.
  func share(
    _ entry: MemoryEntry, as session: String, with connection: MemoryConnection,
    lastCheck: @MainActor @Sendable () -> MemoryError?
  ) async throws
  /// Succeeds when the session is gone, including when it was already.
  func delete(_ session: String, from account: MemoryAccount) async throws
}

/// A share that didn't work, and what it may have left in the memory.
struct ShareFailure: Error, Equatable {
  enum Remains { case nothing, emptySession, perhapsTheEntry }
  let reason: MemoryError
  let remains: Remains
}

/// Why something didn't work, in words for the person. Never carries the key, the entry
/// or the server's own reply.
enum MemoryError: Error, Equatable {
  case notConnected
  case keyRefused
  case workspaceNotFound
  case unreachable
  /// Sent, and nothing came back, so it may have worked.
  case noReply
  case redirected
  case rejected(status: Int)
  case unexpectedReply
  case tooManyNames
  case tooLong
  case keptFromAi
  case entryMoved
  case stoppedElsewhere
  case mayStillArrive
  case recordUnreadable
  case recordNotSaved
  case mayHaveArrived
  case emptyCopyLeft
  case connectionNotSaved
  case connectionNotRemoved
  case sharedElsewhere(address: String, workspace: String)

  var message: String {
    switch self {
    case .notConnected:
      return String(localized: "Connect your memory in Settings first.")
    case .keyRefused:
      return String(localized: "Your memory didn't accept that key. Check the key and try again.")
    case .workspaceNotFound:
      return String(localized: "There's no workspace with that name on this server.")
    case .unreachable:
      return String(
        localized: "Ateliera couldn't reach your memory. Check your connection and try again.")
    case .noReply:
      return String(
        localized: "Your memory didn't answer. Check your connection and try again.")
    case .redirected:
      return String(
        localized: "That server sent Ateliera to another address, so nothing more was sent.")
    case .rejected(let status):
      return String(
        localized: "Your memory didn't accept that (error \(status)).",
        comment: "The placeholder is the number of the error the server gave, like 422.")
    case .unexpectedReply:
      return String(localized: "That server didn't answer the way Honcho does.")
    case .tooManyNames:
      return String(
        localized: "That workspace has too many names for Ateliera to list.")
    case .tooLong:
      return String(localized: "This entry is too long to share.")
    case .keptFromAi:
      return String(localized: "This entry is kept from AI, so it can't be shared.")
    case .entryMoved:
      return String(
        localized:
          "This entry isn't where it was when you opened it, so it wasn't sent. Open it again.")
    case .stoppedElsewhere:
      return String(
        localized:
          "Sharing was stopped from somewhere else while this was being sent, so it isn't shared.")
    case .mayStillArrive:
      return String(
        localized:
          """
          Ateliera deleted what was there, but this was only just shared, so more of it may still \
          be arriving. Try again in a few minutes to be sure it's gone.
          """)
    case .recordUnreadable:
      return String(
        localized:
          "Ateliera can't read its list of what you've shared, so it won't share anything more.")
    case .recordNotSaved:
      return String(
        localized: "Ateliera couldn't save its list of what you've shared. Try again.")
    case .mayHaveArrived:
      return String(
        localized:
          "Something went wrong on the way. The entry may have arrived, so it's listed as shared.")
    case .emptyCopyLeft:
      return String(
        localized:
          """
          The entry wasn't sent, but an empty copy may be left in your memory, so it's listed \
          as shared. Stop sharing it to remove that copy.
          """)
    case .connectionNotSaved:
      return String(localized: "Ateliera couldn't save the connection on this device.")
    case .connectionNotRemoved:
      return String(
        localized: "Ateliera couldn't remove the connection from this device. Try again.")
    case .sharedElsewhere(let address, let workspace):
      return String(
        localized:
          "This was shared with \(workspace) on \(address). Connect to that workspace to remove it.",
        comment: "1: the name of the workspace it was shared with. 2: the address of its server.")
    }
  }
}

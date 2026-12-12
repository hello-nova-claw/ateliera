import Foundation

/// One entry the person shared, and where it went. Never the entry's text or the key.
struct SharedEntry: Codable, Equatable, Identifiable {
  let noteId: String
  /// The name this copy has in the memory. Random, so it says nothing about the note.
  let session: String
  let server: URL
  let workspace: String
  let sharedAt: String

  var id: String { session }
  var host: String { server.host ?? server.absoluteString }

  func isIn(_ account: MemoryAccount?) -> Bool {
    server == account?.server && workspace == account?.workspace
  }
}

// The list of what was shared, in the vault so it is exported and follows the journal.
enum ShareRecord {
  static let path = ".studio/config/shared-entries.json"

  private struct Stored: Codable {
    var version = 1
    var shared: [SharedEntry]
  }

  /// Nil when the text isn't a list this version can read.
  static func parse(_ text: String) -> [SharedEntry]? {
    guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(text.utf8)),
      stored.version == 1
    else { return nil }
    return stored.shared
  }

  static func serialize(_ shared: [SharedEntry]) -> String? {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    guard let data = try? encoder.encode(Stored(shared: shared)),
      let text = String(bytes: data, encoding: .utf8)
    else { return nil }
    return text + "\n"
  }
}

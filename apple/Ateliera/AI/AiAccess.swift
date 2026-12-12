import Foundation
import Observation

// Which rooms the person keeps from any AI, on the device or off it. Golden-matched to
// packages/domain/src/ai-access.ts; change both together.
struct AiAccessConfig: Equatable {
  static let path = ".studio/config/ai-access.json"
  /// What applies when the vault has no config file: no room is closed.
  static let open = AiAccessConfig(readable: true, neverRooms: [])
  static let unreadable = AiAccessConfig(readable: false, neverRooms: [])

  /// False when the list can't be read, which closes every note.
  var readable: Bool
  var neverRooms: [String]

  /// Whether any AI or memory service may be given this note. The stricter mark wins, and
  /// anything unrecognised counts as closed, so a mistake keeps a note in rather than out.
  ///
  /// True is a ceiling, not consent: `ask` and `selected` notes still need the person to
  /// hand them over each time.
  func mayRead(_ note: StudioNote) -> Bool { closure(of: note) == nil }

  /// What keeps a note from AI: its own mark, a list that can't be read, or a closed room.
  enum Closure { case note, unreadable, room }

  /// Why this note is kept from AI, or nil when nothing keeps it.
  func closure(of note: StudioNote) -> Closure? {
    if note.privacy.keptFromAi { return .note }
    guard readable else { return .unreadable }
    let closed = Set(neverRooms.map(Self.canonicalRoom))
    return closed.isDisjoint(with: Self.roomsShowing(note)) ? nil : .room
  }

  /// Whether this room is closed, whichever of its keys the file uses.
  func closes(_ room: String) -> Bool {
    neverRooms.contains { Self.canonicalRoom($0) == Self.canonicalRoom(room) }
  }

  /// Landscape cards are saved under `life-landscape`; other notes use the room's own key.
  private static func canonicalRoom(_ room: String) -> String {
    room == "life-landscape" ? "landscape" : room
  }

  /// Every room the person sees this note in, which is more than its `rooms` says.
  private static func roomsShowing(_ note: StudioNote) -> Set<String> {
    var rooms = Set(note.rooms.map(canonicalRoom))
    if note.landscapeAnchor != nil, !note.lifeAreas.isEmpty { rooms.insert("landscape") }
    if note.cardType == "identity", rooms.contains("foyer") { rooms.insert("identity-studio") }
    if ReflectionProjection.belongs(note) { rooms.insert("reflection-garden") }
    if UnchartedProjection.belongs(note) { rooms.insert("uncharted") }
    if note.cardType == "season" { rooms.insert("current-season") }
    return rooms
  }

  static func serialize(_ neverRooms: [String]) -> String {
    let rooms =
      neverRooms.isEmpty
      ? "[]" : "[\n" + neverRooms.map { "    \(quoted($0))" }.joined(separator: ",\n") + "\n  ]"
    return "{\n  \"version\": 1,\n  \"neverRooms\": \(rooms)\n}\n"
  }

  static func parse(_ text: String) -> AiAccessConfig {
    struct Stored: Decodable {
      let version: Int
      let neverRooms: [String]
    }
    guard let stored = try? JSONDecoder().decode(Stored.self, from: Data(text.utf8)),
      stored.version == 1
    else { return .unreadable }
    return AiAccessConfig(readable: true, neverRooms: stored.neverRooms)
  }

  private static func quoted(_ room: String) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .withoutEscapingSlashes
    guard let data = try? encoder.encode(room), let text = String(bytes: data, encoding: .utf8)
    else { return "\"\"" }
    return text
  }
}

extension NotePrivacy {
  /// The note's own mark. An unknown value reads as kept, and opening a kept note goes
  /// back to asking each time rather than to anything wider.
  var keptFromAi: Bool {
    get { AiAccess(rawValue: aiAccess).map { $0 == .never } ?? true }
    set {
      guard newValue != keptFromAi else { return }
      aiAccess = (newValue ? AiAccess.never : AiAccess.ask).rawValue
    }
  }
}

// Reads and writes the room list in the vault, where every app that opens it can see it.
@MainActor @Observable final class AiAccessStore {
  private(set) var config: AiAccessConfig = .unreadable
  @ObservationIgnored private let store: VaultStore
  @ObservationIgnored private var revision: String?

  init(store: VaultStore) {
    self.store = store
    load()
  }

  /// The rooms that hold notes, by the key a note carries. The Inbox and the Journal are
  /// two views onto one key, so they open and close together.
  static let rooms: [(key: String, title: String)] = {
    var seen = Set<String>()
    return Room.all.filter { $0.id != "constellation" && seen.insert($0.vaultKey).inserted }
      .map { ($0.vaultKey, $0.vaultKey == "inbox" ? "Inbox and Journal" : $0.title) }
  }()

  func load() {
    revision = nil
    if let raw = store.readRawFile(path: AiAccessConfig.path) {
      revision = raw.hash
      config = AiAccessConfig.parse(raw.text)
    } else {
      // A file that exists but won't read, or a vault that can't say, isn't an empty list.
      config = store.fileExists(path: AiAccessConfig.path) == false ? .open : .unreadable
    }
  }

  /// Closes or opens a room. False, with nothing changed, if the list can't be read or saved.
  @discardableResult
  func setRoom(_ key: String, keptFromAi: Bool) -> Bool {
    load()  // the file may have changed through iCloud or another app
    guard config.readable else { return false }
    guard config.closes(key) != keptFromAi else { return true }
    var rooms = Set(config.neverRooms)
    if keptFromAi {
      rooms.insert(key)
    } else {
      rooms = rooms.filter { !AiAccessConfig(readable: true, neverRooms: [$0]).closes(key) }
    }
    return write(rooms.sorted())
  }

  /// Replaces a list that can't be read with one that closes every room, so nothing opens
  /// without the person choosing it. The old file is copied beside it in the same batch,
  /// byte for byte: revisions don't cover `.studio`, and it may be a newer app's list.
  @discardableResult
  func startAgain() -> Bool {
    load()
    let everyRoom = Self.rooms.map(\.key).sorted()
    guard let bytes = store.readFileBytes(path: AiAccessConfig.path) else {
      return write(everyRoom)
    }
    // It may have arrived whole, through iCloud or another app, since the person looked.
    guard !config.readable else { return true }
    let hash = VaultExporter.sha256Hex(bytes)
    let copyPath = ".studio/config/ai-access-unreadable-\(hash.prefix(12)).json"
    var writes = [
      BatchWrite(
        path: AiAccessConfig.path, bytes: Data(AiAccessConfig.serialize(everyRoom).utf8),
        expectedHash: hash, expectedMissing: false)
    ]
    if store.readFileBytes(path: copyPath) != bytes {
      writes.append(
        BatchWrite(path: copyPath, bytes: bytes, expectedHash: nil, expectedMissing: true))
    }
    let saved = store.writeBatch(expectedRevision: store.currentRevision(), writes: writes)
    load()
    return saved
  }

  private func write(_ rooms: [String]) -> Bool {
    let text = AiAccessConfig.serialize(rooms)
    let saved = store.writeRawFile(
      path: AiAccessConfig.path, text: text, expectedHash: revision, createNew: revision == nil)
    load()
    return saved != nil
  }
}

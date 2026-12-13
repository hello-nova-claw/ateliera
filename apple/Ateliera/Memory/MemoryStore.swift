import Foundation
import Observation

// Shares entries with the memory the person connected, one at a time, and keeps the
// record of what went where.
@MainActor @Observable final class MemoryStore {
  private(set) var connection: MemoryConnection?
  /// Newest first. Nil when the record can't be read, which stops any sharing.
  private(set) var shared: [SharedEntry]? = []

  @ObservationIgnored private let store: VaultStore
  @ObservationIgnored private let service: MemoryService
  @ObservationIgnored private let vault: ConnectionVault
  @ObservationIgnored private let defaults: UserDefaults
  @ObservationIgnored private var revision: String?

  /// Says only that this install made a connection. The keychain outlives the app, so a
  /// connection without this mark was left by an install since deleted.
  static let connectedKey = "memory.connected"

  init(
    store: VaultStore, service: MemoryService, vault: ConnectionVault,
    defaults: UserDefaults = .standard
  ) {
    self.store = store
    self.service = service
    self.vault = vault
    self.defaults = defaults
    if defaults.bool(forKey: Self.connectedKey) {
      connection = try? vault.read()
    } else {
      try? vault.delete()
    }
  }

  // MARK: - Connecting

  func names(in account: MemoryAccount) async throws -> [String] {
    try await service.names(in: account)
  }

  func connect(_ connection: MemoryConnection) throws {
    do { try vault.save(connection) } catch { throw MemoryError.connectionNotSaved }
    defaults.set(true, forKey: Self.connectedKey)
    self.connection = connection
  }

  /// Forgets the key and the settings. What was already shared stays there, and stays on
  /// the record, so it can still be removed after connecting again.
  func disconnect() throws {
    do { try vault.delete() } catch { throw MemoryError.connectionNotRemoved }
    defaults.removeObject(forKey: Self.connectedKey)
    connection = nil
  }

  // MARK: - Sharing

  /// Reads the record, and the connection if the keychain couldn't be read at launch.
  func loadRecord() {
    if connection == nil, defaults.bool(forKey: Self.connectedKey) {
      connection = try? vault.read()
    }
    revision = nil
    guard let raw = store.readRawFile(path: ShareRecord.path) else {
      // A file that exists but won't read isn't an empty list.
      shared = store.fileExists(path: ShareRecord.path) == false ? [] : nil
      return
    }
    revision = raw.hash
    shared = ShareRecord.parse(raw.text)
  }

  /// The copy of this note in the memory connected now.
  func current(_ noteId: String) -> SharedEntry? {
    shared?.first { $0.noteId == noteId && $0.isIn(connection?.account) }
  }

  /// Sends an entry the person has just confirmed, in place of any copy already there.
  func share(_ entry: MemoryEntry, of note: StudioNote, from path: String) async throws {
    guard let connection else { throw MemoryError.notConnected }
    // Checked again on what is saved, whatever the screen was showing: the note or its
    // room may have been closed since.
    guard let saved = openNote(at: path) else { throw MemoryError.keptFromAi }

    loadRecord()
    guard shared != nil else { throw MemoryError.recordUnreadable }
    while let old = current(saved.id) { try await stopSharing(old) }

    // On the record before it is sent, so nothing can be out there unlisted.
    let copy = SharedEntry(
      noteId: saved.id, session: SharedEntry.newSession(),
      server: connection.account.server, workspace: connection.account.workspace,
      sharedAt: NoteFactory.utcTimestamp())
    try updateRecord { [copy] + $0 }

    do {
      try await service.share(entry, as: copy.session, with: connection) {
        self.openNote(at: path) == nil ? .keptFromAi : nil
      }
    } catch {
      let failure =
        error as? ShareFailure
        ?? ShareFailure(reason: .unexpectedReply, remains: .perhapsTheEntry)
      try await takeBack(copy, after: failure)
      throw failure.reason
    }
  }

  /// Removes whatever a failed share left in the memory. If that fails too, the copy stays
  /// on the record, so the person can still delete it later.
  private func takeBack(_ copy: SharedEntry, after failure: ShareFailure) async throws {
    if failure.remains == .nothing { return try forget(copy) }
    do {
      try await stopSharing(copy)
    } catch {
      throw failure.remains == .perhapsTheEntry
        ? MemoryError.mayHaveArrived : MemoryError.emptyCopyLeft
    }
  }

  /// The note as it is saved now, or nil if it is kept from AI or can't be read.
  private func openNote(at path: String) -> StudioNote? {
    guard let saved = store.beginEdit(path: path)?.note,
      AiAccessStore(store: store).config.mayRead(saved)
    else { return nil }
    return saved
  }

  /// Deletes a shared copy from the memory, then from the record. If the memory doesn't
  /// confirm it, the record still says the entry is shared.
  func stopSharing(_ copy: SharedEntry) async throws {
    guard let account = connection?.account, copy.isIn(account) else {
      throw MemoryError.sharedElsewhere(address: copy.address, workspace: copy.workspace)
    }
    try await service.delete(copy.session, from: account)
    try updateRecord { $0.filter { $0.session != copy.session } }
  }

  /// Takes a copy off the record without deleting it, for a memory the person can no
  /// longer reach.
  func forget(_ copy: SharedEntry) throws {
    try updateRecord { $0.filter { $0.session != copy.session } }
  }

  private func updateRecord(_ change: ([SharedEntry]) -> [SharedEntry]) throws {
    loadRecord()  // the file may have changed through iCloud or another app
    guard let shared else { throw MemoryError.recordUnreadable }
    guard let text = ShareRecord.serialize(change(shared)),
      store.writeRawFile(
        path: ShareRecord.path, text: text, expectedHash: revision, createNew: revision == nil)
        != nil
    else { throw MemoryError.recordNotSaved }
    loadRecord()
  }
}

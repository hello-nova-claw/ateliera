import Foundation

// An invented memory for UI tests, chosen by ATELIERA_UITEST_MEMORY, so no test needs a
// server, a key or the keychain. "connected" starts with it already connected, and "slow"
// takes a few seconds to list its names.
final class FakeMemory: MemoryService, ConnectionVault {
  private var connection: MemoryConnection?
  private var delay: Duration = .zero

  static func forUITests(
    _ environment: [String: String] = ProcessInfo.processInfo.environment
  ) -> FakeMemory? {
    guard environment["ATELIERA_UITEST"] == "1", let mode = environment["ATELIERA_UITEST_MEMORY"]
    else { return nil }
    let fake = FakeMemory()
    if mode == "slow" { fake.delay = .seconds(8) }
    if mode == "connected",
      let account = MemoryAccount(
        server: "https://memory.example", workspace: "garden", key: "invented")
    {
      fake.connection = MemoryConnection(
        account: account, person: "Robin", agents: ["Finch", "Wren"])
    }
    return fake
  }

  func names(in account: MemoryAccount) async throws -> [String] {
    try await Task.sleep(for: delay)
    return ["Finch", "Robin", "Wren"]
  }
  func share(
    _ entry: MemoryEntry, as session: String, with connection: MemoryConnection,
    ifStillAllowed allowed: @MainActor @Sendable () -> Bool
  ) async throws {}
  func delete(_ session: String, from account: MemoryAccount) async throws {}

  func read() throws -> MemoryConnection? { connection }
  func save(_ connection: MemoryConnection) throws { self.connection = connection }
  func delete() throws { connection = nil }
}

extension MemoryStore {
  /// The app's own store, or the invented one when a UI test asks for it.
  static func make(for store: VaultStore) -> MemoryStore {
    guard let fake = FakeMemory.forUITests() else {
      return MemoryStore(store: store, service: HonchoMemory(), vault: KeychainConnectionVault())
    }
    // Its own defaults, so a test can't change or inherit the app's.
    let name = "uitest-memory"
    let defaults = UserDefaults(suiteName: name) ?? .standard
    defaults.removePersistentDomain(forName: name)
    defaults.set((try? fake.read()) != nil, forKey: connectedKey)
    return MemoryStore(store: store, service: fake, vault: fake, defaults: defaults)
  }
}

import SwiftUI

// Settings > Your memory. Connects the person's own memory service, lists what they have
// shared with it, and forgets it.
struct MemorySettingsView: View {
  @Environment(\.studioTheme) private var theme
  let memory: MemoryStore
  let store: VaultStore

  var body: some View {
    Form {
      Group {
        if let connection = memory.connection {
          ConnectedMemoryRows(memory: memory, connection: connection)
        } else {
          ConnectMemoryRows(memory: memory)
        }
        SharedEntryRows(memory: memory, store: store)
      }
      .listRowBackground(theme.surface)
    }
    .foregroundStyle(theme.inkStrong)
    .scrollContentBackground(.hidden)
    .background(theme.canvas)
    .navigationTitle("Your memory")
    .navigationBarTitleDisplayMode(.inline)
    .solidNavigationBar(theme.canvas)
    .onAppear { memory.loadRecord() }
  }
}

/// Two steps: where the memory is, then who is who in it.
private struct ConnectMemoryRows: View {
  @Environment(\.studioTheme) private var theme
  let memory: MemoryStore

  @State private var server = HonchoMemory.defaultServer
  @State private var workspace = ""
  @State private var key = ""
  @State private var working = false
  @State private var problem: String?
  @State private var account: MemoryAccount?
  @State private var names: [String] = []
  @State private var person = ""
  @State private var agents: Set<String> = []

  var body: some View {
    if let account {
      chooseNames(in: account)
    } else {
      enterAccount
    }
    if let problem {
      Text(problem).accessibilityIdentifier("memory-problem")
    }
  }

  @ViewBuilder private var enterAccount: some View {
    Section {
      Text(
        """
        If you keep a memory for your own AI agents with Honcho, you can share entries with it, \
        one at a time.
        """)
      Text(
        """
        Nothing is sent until you choose an entry and confirm it. What you share is then held by \
        that server, under its own privacy terms, and your agents there can read it.
        """)
    }
    Section {
      LabeledContent("Server") {
        TextField("Server", text: $server)
          .textContentType(.URL).keyboardType(.URL)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("memory-server")
      }
      LabeledContent("Workspace") {
        TextField("Workspace", text: $workspace)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("memory-workspace")
      }
      LabeledContent("Key") {
        SecureField("Key", text: $key)
          .multilineTextAlignment(.trailing)
          .accessibilityIdentifier("memory-key")
      }
    }
    // What comes back belongs to what was typed when it was asked for.
    .disabled(working)
    Section {
      Text("Your key is kept in this device's keychain. It isn't in your journal or its backups.")
      Button(working ? "Looking…" : "Continue") { Task { await findNames() } }
        .buttonStyle(.bordered).tint(theme.inkStrong)
        .disabled(working || workspace.isEmpty || key.isEmpty)
        .accessibilityIdentifier("memory-continue")
    }
  }

  @ViewBuilder private func chooseNames(in account: MemoryAccount) -> some View {
    Section {
      Picker("You are", selection: $person) {
        Text("Choose").tag("")
        ForEach(names, id: \.self) { Text($0).tag($0) }
      }
      .tint(theme.inkStrong)
      .accessibilityIdentifier("memory-person")
    }
    Section {
      Text(
        """
        Choose the agents that learn from what you share. Others in the same workspace may still \
        be able to find it.
        """)
      ForEach(names.filter { $0 != person }, id: \.self) { name in
        Toggle(
          name,
          isOn: Binding(
            get: { agents.contains(name) },
            set: { if $0 { agents.insert(name) } else { agents.remove(name) } })
        )
        .accessibilityIdentifier("memory-agent-\(name)")
      }
    }
    Section {
      Button("Connect") { connect(account) }
        .buttonStyle(.bordered).tint(theme.inkStrong)
        .disabled(person.isEmpty || agents.subtracting([person]).isEmpty)
        .accessibilityIdentifier("memory-connect")
      Button("Back") { self.account = nil }
        .buttonStyle(.bordered).tint(theme.inkStrong)
    }
  }

  private func findNames() async {
    problem = nil
    guard let entered = MemoryAccount(server: server, workspace: workspace, key: key) else {
      problem = announced(
        String(
          localized:
            "Check the server and the workspace. The server's address has to start with https://"))
      return
    }
    working = true
    defer { working = false }
    do {
      let found = try await memory.names(in: entered)
      guard found.count > 1 else {
        problem = announced(
          String(
            localized:
              "That workspace needs a name for you and one for an agent before you can share with it."
          ))
        return
      }
      names = found
      person = ""
      agents = []
      account = entered
    } catch {
      problem = announced(memoryMessage(error))
    }
  }

  private func connect(_ account: MemoryAccount) {
    do {
      try memory.connect(
        MemoryConnection(
          account: account, person: person, agents: agents.subtracting([person]).sorted()))
      key = ""
    } catch {
      problem = announced(memoryMessage(error))
    }
  }
}

private struct ConnectedMemoryRows: View {
  @Environment(\.studioTheme) private var theme
  let memory: MemoryStore
  let connection: MemoryConnection
  @State private var confirming = false
  @State private var problem: String?

  var body: some View {
    Section {
      LabeledContent("Server", value: connection.account.address)
      LabeledContent("Workspace", value: connection.account.workspace)
      LabeledContent("You are", value: connection.person)
      LabeledContent("Agents", value: connection.agents.formatted(.list(type: .and)))
    }
    Section {
      Text("To share an entry, open it and choose Share with my agents.")
      Button("Disconnect", role: .destructive) { confirming = true }
        .buttonStyle(.bordered).tint(theme.inkStrong)
        .accessibilityIdentifier("memory-disconnect")
        .confirmationDialog(
          "Disconnect your memory?", isPresented: $confirming, titleVisibility: .visible
        ) {
          Button("Disconnect", role: .destructive) {
            do { try memory.disconnect() } catch { problem = announced(memoryMessage(error)) }
          }
          .accessibilityIdentifier("memory-disconnect-confirm")
        } message: {
          Text(
            """
            Ateliera forgets your key. Entries you've shared stay in your memory. To remove them, \
            stop sharing them first.
            """)
        }
      if let problem { Text(problem) }
    }
  }
}

/// Everything on the record, so an entry can be taken back even once its note is gone.
private struct SharedEntryRows: View {
  @Environment(\.studioTheme) private var theme
  let memory: MemoryStore
  let store: VaultStore
  @State private var working = false
  @State private var problem: String?
  @State private var forgetting: SharedEntry?

  var body: some View {
    if let shared = memory.shared {
      ForEach(shared) { copy in
        Section {
          Text(title(copy))
          LabeledContent("Shared", value: memoryDate(copy.sharedAt))
          Button("Stop sharing", role: .destructive) { Task { await stop(copy) } }
            .buttonStyle(.bordered).tint(theme.inkStrong)
            .disabled(working)
            .accessibilityLabel(
              Text(
                "Stop sharing \(title(copy))",
                comment: "Spoken label of a button. The placeholder is the entry's title.")
            )
            .accessibilityIdentifier("memory-stop-sharing")
          if !copy.isIn(memory.connection?.account) { forgetButton(copy) }
        }
      }
    } else {
      Text(MemoryError.recordUnreadable.message)
    }
    if let problem { Text(problem) }
  }

  /// For a memory that may be gone, where stopping can't be confirmed.
  private func forgetButton(_ copy: SharedEntry) -> some View {
    Button("Remove from this list") { forgetting = copy }
      .buttonStyle(.bordered).tint(theme.inkStrong)
      .disabled(working)
      .accessibilityLabel(
        Text(
          "Remove \(title(copy)) from this list",
          comment: "Spoken label of a button. The placeholder is the entry's title.")
      )
      .accessibilityIdentifier("memory-forget")
      .confirmationDialog(
        "Remove it from this list?",
        isPresented: Binding(
          get: { forgetting == copy }, set: { if !$0 { forgetting = nil } }),
        titleVisibility: .visible
      ) {
        Button("Remove from this list", role: .destructive) {
          do { try memory.forget(copy) } catch {
            problem = announced(memoryMessage(error))
          }
        }
      } message: {
        Text(
          """
          This doesn't delete the entry from \(copy.workspace) on \(copy.address). You won't be \
          able to delete it there from Ateliera afterwards.
          """,
          comment: "1: the workspace the entry was shared with. 2: the address of its server.")
      }
  }

  private func title(_ copy: SharedEntry) -> String {
    guard let note = store.notes.first(where: { $0.noteId == copy.noteId }), !note.title.isEmpty
    else { return String(localized: "An entry that isn't here now") }
    return note.title
  }

  private func stop(_ copy: SharedEntry) async {
    working = true
    defer { working = false }
    problem = nil
    do { try await memory.stopSharing(copy) } catch { problem = announced(memoryMessage(error)) }
  }
}

/// Speaks a message as it appears, for someone who can't see it.
@MainActor func announced(_ message: String) -> String {
  AccessibilityNotification.Announcement(message).post()
  return message
}

func memoryMessage(_ error: Error) -> String {
  (error as? MemoryError ?? .unexpectedReply).message
}

func memoryDate(_ timestamp: String) -> String {
  NoteTime.instant(timestamp).map {
    $0.formatted(
      Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: AppClock.timeZone()))
  } ?? timestamp
}

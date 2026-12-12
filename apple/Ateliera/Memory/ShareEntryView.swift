import SwiftUI

/// What the person is about to look at: the entry, or nothing that may be sent.
struct SharePreview: Identifiable {
  let id = UUID()
  let entry: MemoryEntry?
}

// Shows exactly what would be sent and where, and sends it only when the person says so.
struct ShareEntryView: View {
  @Environment(\.studioTheme) private var theme
  let memory: MemoryStore
  let connection: MemoryConnection
  /// Nil when the note is kept from AI or has no text, which leaves only taking it back.
  let entry: MemoryEntry?
  let noteId: String
  let path: String
  let onClose: () -> Void

  @State private var working = false
  @State private var problem: String?
  @State private var done: String?

  var body: some View {
    NavigationStack {
      Form {
        Group {
          if let done {
            Text(done).accessibilityIdentifier("share-done")
          } else {
            if let entry { preview(entry) } else { Text(MemoryError.keptFromAi.message) }
            if let copy = memory.current(noteId) { alreadyShared(copy) }
            if let problem { Text(problem).accessibilityIdentifier("share-problem") }
          }
        }
        .listRowBackground(theme.surface)
      }
      .foregroundStyle(theme.inkStrong)
      .scrollContentBackground(.hidden)
      .background(theme.canvas)
      .navigationTitle("Share with my agents")
      .navigationBarTitleDisplayMode(.inline)
      .solidNavigationBar(theme.canvas)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button(done == nil ? "Cancel" : "Done") { onClose() }
            .disabled(working)
            .accessibilityIdentifier("share-close")
        }
      }
    }
    .interactiveDismissDisabled(working)
    .onAppear { memory.loadRecord() }
  }

  @ViewBuilder private func preview(_ entry: MemoryEntry) -> some View {
    Section {
      Text("This is everything that will be sent.")
      ForEach(Array(entry.parts.enumerated()), id: \.offset) { _, part in
        Text(verbatim: part).textSelection(.enabled)
          .accessibilityIdentifier("share-preview")
      }
      if let written = entry.written {
        LabeledContent(
          "Written",
          value: written.formatted(
            Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: .gmt)
              .timeZone(.specificName(.short))))
      }
    }
    Section {
      LabeledContent("Server", value: connection.account.host)
      LabeledContent("Workspace", value: connection.account.workspace)
      LabeledContent("From", value: connection.person)
      LabeledContent("Agents", value: connection.agents.formatted(.list(type: .and)))
    }
    Section {
      Text(
        """
        You can stop sharing later, and Ateliera will delete this entry there. Anything your \
        memory has already concluded from it may stay.
        """)
      Button(working ? "Sending…" : "Send") {
        run(String(localized: "Shared with your agents.")) {
          try await memory.share(entry, from: path)
        }
      }
      .buttonStyle(.bordered).tint(theme.inkStrong)
      .disabled(working)
      .accessibilityIdentifier("share-send")
    }
  }

  @ViewBuilder private func alreadyShared(_ copy: SharedEntry) -> some View {
    Section {
      LabeledContent("Shared", value: memoryDate(copy.sharedAt))
      if entry != nil { Text("Sending it again replaces that copy.") }
      Button("Stop sharing", role: .destructive) {
        run(String(localized: "Deleted from your memory.")) {
          try await memory.stopSharing(copy)
        }
      }
      .buttonStyle(.bordered).tint(theme.inkStrong)
      .disabled(working)
      .accessibilityIdentifier("share-stop")
    }
  }

  private func run(_ success: String, _ work: @escaping () async throws -> Void) {
    problem = nil
    working = true
    Task {
      do {
        try await work()
        done = success
        AccessibilityNotification.Announcement(success).post()
      } catch {
        let message = memoryMessage(error)
        problem = message
        AccessibilityNotification.Announcement(message).post()
      }
      working = false
    }
  }
}

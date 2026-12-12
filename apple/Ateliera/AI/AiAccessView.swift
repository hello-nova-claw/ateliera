import SwiftUI

// Settings > Keep from AI: which rooms no AI or memory service may be given. A note can
// also be kept out on its own, in its Details.
struct AiAccessView: View {
  @Environment(\.studioTheme) private var theme
  @State private var access: AiAccessStore
  @State private var saveFailed = false

  init(store: VaultStore) {
    _access = State(initialValue: AiAccessStore(store: store))
  }

  var body: some View {
    Form {
      Group {
        if access.config.readable {
          Section {
            Text("Nothing in the rooms you turn on can be given to an AI.")
          }
          Section {
            ForEach(AiAccessStore.rooms, id: \.key) { room in
              Toggle(
                room.title,
                isOn: Binding(
                  get: { access.config.closes(room.key) },
                  set: { report(saved: access.setRoom(room.key, keptFromAi: $0)) })
              )
              .accessibilityIdentifier("keep-from-ai-\(room.key)")
            }
          }
          Section {
            Text("To keep a single note from AI, open it and choose Details.")
          }
        } else {
          Section {
            Text(
              """
              Ateliera can't read this setting, so every note is kept from AI for now. \
              If you use a newer version of Ateliera somewhere else, update this one first.
              """
            )
            .foregroundStyle(theme.inkStrong)
            Button("Start again with every room kept from AI") {
              report(saved: access.startAgain())
            }
            .buttonStyle(.bordered).tint(theme.inkStrong)
            .accessibilityIdentifier("keep-from-ai-start-again")
          }
        }
        if saveFailed {
          Text(Self.saveFailedMessage)
            .foregroundStyle(theme.inkStrong)
            .accessibilityIdentifier("keep-from-ai-error")
        }
      }
      .listRowBackground(theme.surface)
    }
    .foregroundStyle(theme.inkStrong)
    .scrollContentBackground(.hidden)
    .background(theme.canvas)
    .navigationTitle("Keep from AI")
    .navigationBarTitleDisplayMode(.inline)
    .solidNavigationBar(theme.canvas)
    .onAppear { access.load() }
  }

  private static let saveFailedMessage = String(
    localized: "That change wasn't saved. Try again.",
    comment: "Shown and read aloud when a Keep from AI setting couldn't be written")

  // The message appears below the list, so it is also spoken.
  private func report(saved: Bool) {
    saveFailed = !saved
    if !saved { AccessibilityNotification.Announcement(Self.saveFailedMessage).post() }
  }
}

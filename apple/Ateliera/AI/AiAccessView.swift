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
            Text(
              """
              Nothing in these rooms can be given to an AI or a memory service. \
              To keep out a single note, open it and choose Details.
              """)
          }
          Section {
            ForEach(AiAccessStore.rooms, id: \.key) { room in
              Toggle(
                room.title,
                isOn: Binding(
                  get: { access.config.closes(room.key) },
                  set: { saveFailed = !access.setRoom(room.key, keptFromAi: $0) })
              )
              .accessibilityIdentifier("keep-from-ai-\(room.key)")
            }
          } header: {
            Text("Rooms to keep from AI").foregroundStyle(theme.inkMuted)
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
              saveFailed = !access.startAgain()
            }
            .foregroundStyle(theme.link)
            .accessibilityIdentifier("keep-from-ai-start-again")
          }
        }
        if saveFailed {
          Text("That change wasn't saved. Try again.")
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
    // A solid bar, so large text doesn't fade to low contrast as it scrolls underneath.
    .toolbarBackground(theme.canvas, for: .navigationBar)
    .toolbarBackground(.visible, for: .navigationBar)
    .onAppear { access.load() }
  }
}

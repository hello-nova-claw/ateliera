import SwiftUI

extension View {
  /// A navigation bar that text scrolls behind, not through. By default iOS fades text as
  /// it nears the bar, which takes large text below the contrast people need to read it.
  func solidNavigationBar(_ colour: Color) -> some View {
    toolbarBackground(colour, for: .navigationBar)
      .toolbarBackground(.visible, for: .navigationBar)
      .modifier(HiddenTopFade())
  }
}

private struct HiddenTopFade: ViewModifier {
  func body(content: Content) -> some View {
    if #available(iOS 26.0, macOS 26.0, *) {
      content.scrollEdgeEffectHidden(true, for: .top)
    } else {
      content
    }
  }
}

import SwiftUI
import XCTest

@testable import Ateliera

// Measures text colours against what they sit on, in every theme. Xcode's audit can't be
// trusted with contrast on the settings forms, so this covers the one text colour they use (#282).
final class ThemeContrastTests: XCTestCase {
  func testTextOnTheSettingsFormsIsReadableInEveryTheme() throws {
    for theme in StudioTheme.all {
      for (place, behind) in [("surface", theme.surface), ("canvas", theme.canvas)] {
        let ratio = try contrast(theme.inkStrong, behind)
        XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.name): inkStrong on \(place) is \(ratio)")
      }
    }
  }

  // WCAG 2.2's contrast ratio.
  private func contrast(_ one: Color, _ other: Color) throws -> Double {
    let levels = try [luminance(one), luminance(other)].sorted()
    return (levels[1] + 0.05) / (levels[0] + 0.05)
  }

  private func luminance(_ color: Color) throws -> Double {
    let parts = try XCTUnwrap(UIColor(color).cgColor.components)
    XCTAssertEqual(parts.count, 4)
    let linear = parts.prefix(3).map { part in
      part <= 0.04045 ? Double(part) / 12.92 : pow((Double(part) + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
}

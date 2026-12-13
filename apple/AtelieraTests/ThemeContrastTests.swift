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

  // A bordered button tinted inkStrong sits on a wash of that colour, 16% of it in a
  // screenshot. This allows for 25%.
  func testButtonsOnTheSettingsFormsAreReadableInEveryTheme() throws {
    for theme in StudioTheme.all {
      let ink = try parts(theme.inkStrong)
      let behind = try zip(ink, parts(theme.surface)).map { $0 * 0.25 + $1 * 0.75 }
      let ratio = contrast(ink, behind)
      XCTAssertGreaterThanOrEqual(ratio, 4.5, "\(theme.name): a button's label is \(ratio)")
    }
  }

  private func contrast(_ one: Color, _ other: Color) throws -> Double {
    try contrast(parts(one), parts(other))
  }

  // WCAG 2.2's contrast ratio.
  private func contrast(_ one: [CGFloat], _ other: [CGFloat]) -> Double {
    let levels = [luminance(one), luminance(other)].sorted()
    return (levels[1] + 0.05) / (levels[0] + 0.05)
  }

  private func parts(_ color: Color) throws -> [CGFloat] {
    let parts = try XCTUnwrap(UIColor(color).cgColor.components)
    XCTAssertEqual(parts.count, 4)
    return Array(parts.prefix(3))
  }

  private func luminance(_ parts: [CGFloat]) -> Double {
    let linear = parts.map { part in
      part <= 0.04045 ? Double(part) / 12.92 : pow((Double(part) + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear[0] + 0.7152 * linear[1] + 0.0722 * linear[2]
  }
}

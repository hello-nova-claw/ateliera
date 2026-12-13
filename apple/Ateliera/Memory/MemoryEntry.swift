import Foundation

/// Exactly what leaves the device when the person shares an entry: these parts, as these
/// strings, and the time it was written. The preview shows this value and the request
/// sends it, so the two can't differ.
///
/// The only way to make one is from a note that isn't kept from AI.
struct MemoryEntry: Equatable {
  /// One message each. Almost always a single part.
  let parts: [String]
  let written: Date?

  init?(note: StudioNote, access: AiAccessConfig, now: Date = AppClock.now()) {
    guard access.mayRead(note) else { return nil }
    let title = (note.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let body = note.body.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !body.isEmpty else { return nil }
    let text = [Self.kind(of: note), title, body].filter { !$0.isEmpty }
      .joined(separator: "\n\n")
    parts = Self.split(text)
    // A clock set ahead can date a note in the future, which a memory may refuse.
    written = NoteTime.instant(note.created).map { min($0, now) }
  }

  /// Tells an agent how to take the text, so a wish or a dream isn't stored as a fact.
  private static func kind(of note: StudioNote) -> String {
    if note.resurfaceKind == "dream" {
      return String(localized: "A dream, from my Ateliera journal. It didn't happen.")
    }
    switch note.cardType {
    case "possibility", "vision":
      return String(
        localized: "Something I'm imagining, from my Ateliera journal. It hasn't happened.")
    case "identity", "identity-emerging":
      return String(localized: "Who I'm becoming, from my Ateliera journal.")
    case "celebration":
      return String(localized: "Something I'm celebrating, from my Ateliera journal.")
    case "moon-intention":
      return String(localized: "An intention, from my Ateliera journal.")
    default:
      return String(localized: "An entry from my Ateliera journal.")
    }
  }

  /// Honcho's limit for one message, counted in Unicode scalars as its server does.
  static let partLimit = 25_000

  /// Cuts at the last line break that fits, or mid-line when there is none. A character is
  /// only cut when it is longer than a whole part. Joining the parts gives the text back.
  static func split(_ text: String, limit: Int = partLimit) -> [String] {
    var parts: [String] = []
    var part = ""
    var length = 0
    func cut(at end: String.Index) {
      parts.append(String(part[..<end]))
      part = String(part[end...])
      length = part.unicodeScalars.count
    }
    for character in text {
      let size = character.unicodeScalars.count
      if length + size > limit, let line = part.lastIndex(where: \.isNewline) {
        cut(at: part.index(after: line))
      }
      if length + size > limit, !part.isEmpty { cut(at: part.endIndex) }
      for scalar in character.unicodeScalars {
        if length == limit { cut(at: part.endIndex) }
        part.unicodeScalars.append(scalar)
        length += 1
      }
    }
    if !part.isEmpty { parts.append(part) }
    return parts
  }
}

import Foundation

extension AssistantParser {
  /// Whether what was said so far is a whole question or answer by itself, to which nothing is
  /// normally added: a figure, the report, "yes". A new record, a name or a page may still go on.
  public static func isWhole(_ said: String) -> Bool {
    let words = said.split(whereSeparator: \.isWhitespace)
    guard let last = words.last.map({ $0.lowercased() }), !goesOn.contains(last) else { return false }
    switch read(said, names: [], today: ISODates.today(), dinar: "KWD").command {
    case .figure, .report, .next, .help, .control: return true
    default: return false
    }
  }

  /// Words nothing ends with: more is coming.
  private static let goesOn: Set<String> = [
    "a", "an", "the", "of", "for", "from", "to", "and", "or", "in", "on", "by", "with", "my", "our", "is", "are",
    "last", "this", "من", "الى", "إلى", "على", "عن", "في", "مع", "و", "أو", "او", "هذا", "هل", "كم", "شنو", "وش",
  ]
}

import Foundation

/// How the AI service starts something in the iPhone app: it answers with
/// one small block naming what was asked for, in the person's own words. It
/// never sees a record; the app looks names up itself, opens the page or the
/// form filled in, and the person checks and saves.
///
///     ```maham
///     {"do":"create","kind":"invoice","name":"Blue Harbour","amount":250}
///     ```
public enum AssistantReplyBlock {
  static let fence = "```maham"

  /// Added to the system instruction in the app (`AIContext.systemInstruction` stays the website's).
  public static func instruction(today: String) -> String {
    """

    You are inside the iPhone app, which can start things for the person. This replaces the rule that you can't act: when they ask for one of the things below, answer with ONLY one code block marked maham holding one JSON object, with no other words. The app then opens the page or a form filled in, and the person checks and saves it themselves. Names and amounts are only what the person said: never invent them.
    - Start a new record: {"do":"create","kind":K,"name":who it is for,"amount":number,"currency":"USD","note":what it is for,"method":M,"due":"YYYY-MM-DD"} (leave out what wasn't said). currency is its three-letter code, only when they named one other than plain dinars; leave out the amount too when it is unclear which one (riyals of no country). K is one of \(AssistantDraft.kinds.sorted().joined(separator: ", ")). payment_in is money received from a client, payment_out money paid to a vendor; M is one of \(methods.sorted().joined(separator: ", ")); due is for a task. leave (an employee's days off) also takes "leave":\(AssistantStaffDraft.leaveTypes.map { "\"\($0)\"" }.joined(separator: "|")),"start" and "end" (YYYY-MM-DD), or "days":number; loan (a staff loan or salary advance) also takes "monthly":the instalment.
    - Find a record by its name or number: {"do":"find","text":"..."}
    - Send an invoice, or a reminder to pay it: {"do":"send","text":client or invoice number,"how":"email"|"whatsapp"|"reminder"}
    - The day's report: {"do":"report"}. What to do next: {"do":"next"}
    - A figure of the company: {"do":"figure","figure":"\(AssistantFigure.allCases.map(\.rawValue).joined(separator: "\"|\""))"}. What one client owes: {"do":"balance","name":"..."}
    For any other question answer in words as usual. The app has five tabs at the bottom (Today, Sales, People, Tasks, More) and a + at the top of a page; it has no sidebar and no keyboard shortcuts. Today is \(today).
    """
  }

  static let methods: Set<String> = ["bank_transfer", "knet", "cash", "wamd", "cheque", "link", "card", "other"]

  /// The answer without its block; while it is being `written`, nor the start of one.
  public static func visible(_ text: String, written: Bool = false) -> String {
    guard let start = text.range(of: fence) else {
      guard written else { return text }
      // "```mah": the block is being written.
      for length in stride(from: fence.count - 1, through: 1, by: -1) where text.hasSuffix(fence.prefix(length)) {
        return trim(String(text.dropLast(length)))
      }
      return text
    }
    var rest = String(text[..<start.lowerBound])
    if let end = text[start.upperBound...].range(of: "```") { rest += text[end.upperBound...] }
    return trim(rest)
  }

  /// What the answer asks the app to do; nil for an answer in words, or a block that says nothing known.
  public static func command(_ text: String) -> AssistantCommand? {
    guard let start = text.range(of: fence) else { return nil }
    let after = text[start.upperBound...]
    let body = after.range(of: "```").map { String(after[..<$0.lowerBound]) } ?? String(after)
    guard let data = body.data(using: .utf8), let block = try? JSONDecoder().decode(JSONValue.self, from: data),
      case .object = block
    else { return nil }
    func word(_ key: String) -> String {
      String(trim(block[key]?.string ?? "").prefix(300))
    }
    switch word("do") {
    case "report": return .report
    case "next": return .next
    case "find": return word("text").isEmpty ? nil : .find(word("text"))
    case "figure": return AssistantFigure(rawValue: word("figure")).map { .figure($0) }
    case "balance": return word("name").isEmpty ? nil : .balance(name: word("name"))
    case "send":
      guard !word("text").isEmpty else { return nil }
      switch word("how") {
      case "whatsapp": return .record(word("text"), .whatsapp)
      case "reminder": return .record(word("text"), .remind)
      default: return .record(word("text"), .send)
      }
    case "create":
      guard AssistantDraft.kinds.contains(word("kind")) else { return nil }
      var amount: Double?
      if case .number(let value)? = block["amount"] { amount = value }
      if let written = block["amount"]?.string { amount = Double(written) }
      if let value = amount, !(value > 0 && value < 1_000_000_000) { amount = nil }
      let currency = word("currency").uppercased()
      let known = Geo.supportedCurrencies.contains(currency)
      // An amount in a currency that isn't known would be opened in another one.
      if !currency.isEmpty, !known { amount = nil }
      let due = word("due")
      return .create(
        AssistantDraft(
          kind: word("kind"), name: word("name"), amount: amount,
          currency: amount == nil ? nil : known ? currency : nil, note: word("note"),
          method: methods.contains(word("method")) ? word("method") : nil,
          due: ISODates.daysBetween("2000-01-01", due) == nil ? nil : due, staff: staff(block, kind: word("kind"))))
    default: return nil
    }
  }

  /// The days of a leave and the instalment of a loan, each only when it makes sense.
  private static func staff(_ block: JSONValue, kind: String) -> AssistantStaffDraft? {
    func day(_ key: String) -> String? {
      guard let text = block[key]?.string, ISODates.daysBetween("2000-01-01", text) != nil else { return nil }
      return text
    }
    func number(_ key: String) -> Double? {
      guard case .number(let value)? = block[key], value > 0, value < 1_000_000_000 else { return nil }
      return value
    }
    var staff = AssistantStaffDraft()
    switch kind {
    case "leave":
      staff.leave = block["leave"]?.string.flatMap { AssistantStaffDraft.leaveTypes.contains($0) ? $0 : nil }
      staff.start = day("start")
      staff.end = day("end").flatMap { end in staff.start.map { $0 <= end } ?? false ? end : nil }
      staff.days = staff.end == nil ? number("days").flatMap { $0 <= 366 ? Int(exactly: $0) : nil } : nil
    case "loan": staff.monthly = number("monthly")
    default: return nil
    }
    return staff == AssistantStaffDraft() ? nil : staff
  }

  private static func trim(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}

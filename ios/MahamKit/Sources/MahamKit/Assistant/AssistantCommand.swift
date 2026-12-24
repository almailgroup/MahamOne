import Foundation

/// What the person asked the assistant to do, understood on the phone
/// (`AssistantParser`) or by the AI service (`AssistantReplyBlock`). It names
/// things only by the words said: the app looks the records up itself.
public enum AssistantCommand: Equatable, Sendable {
  /// "What do I have today?": the daily report.
  case report
  /// "What should I do next?"
  case next
  /// "How much cash do we have?"
  case figure(AssistantFigure)
  /// "How much does Blue Harbour owe?"
  case balance(name: String)
  /// A page by its address ("/invoices?status=overdue").
  case open(page: String)
  /// Records by a name or a number.
  case find(String)
  /// One record, and what to do with it.
  case record(String, AssistantRecordAction)
  /// A new record, its form filled in for the person to check and save.
  case create(AssistantDraft)
  /// Something else: a question for the AI service.
  case ask
}

public enum AssistantFigure: String, Sendable, CaseIterable {
  case cash, owed, overdue, bills, sales, leave, tasks
}

public enum AssistantRecordAction: String, Sendable, CaseIterable {
  case send, whatsapp, remind
  /// Never done by the assistant: the record opens, and the person does it there.
  case delete
}

/// A new record as it was asked for.
public struct AssistantDraft: Equatable, Sendable {
  /// `CreateAction.id` ("invoice", "payment_in"…), or "task".
  public var kind: String
  /// Who it is for, as said (or a contact's own name when one was recognised).
  public var name: String
  public var amount: Double?
  /// The amount's currency, when it is known ("250 KD"); else that of the form.
  public var currency: String?
  /// What it is for ("fuel"), a task's title.
  public var note: String
  /// A payment's method (`payments.method`).
  public var method: String?
  /// "2026-12-25"
  public var due: String?
  /// The bill or invoice a payment is for, by its id: set by the app, never said.
  public var document: String?

  public init(
    kind: String, name: String = "", amount: Double? = nil, currency: String? = nil, note: String = "",
    method: String? = nil, due: String? = nil, document: String? = nil
  ) {
    self.kind = kind
    self.name = name
    self.amount = amount
    self.currency = currency
    self.note = note
    self.method = method
    self.due = due
    self.document = document
  }

  /// The kinds the assistant can start.
  public static let kinds: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "recurring", "payment_in", "bill",
    "expense", "purchase_order", "payment_out", "vendor_credit", "client", "vendor", "product", "employee", "letter",
    "costing", "journal", "asset", "stock_adjustment", "stock_issue", "task",
  ]
}

/// Someone (or a company) the records know, to be recognised in what was said.
public struct AssistantName: Sendable, Equatable {
  public enum Kind: String, Sendable { case customer, vendor, employee }

  public let id: String
  public let kind: Kind
  /// As written, the one to show first.
  public let name: String
  let tokens: [[String]]
  let sounds: [String]

  public init(id: String, kind: Kind, names: [String]) {
    self.id = id
    self.kind = kind
    let given = names.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
    name = given.first ?? ""
    tokens = given.map { SpokenWords.tokens($0).map(SpokenWords.bare) }
    sounds = given.map { SpokenWords.sound($0) }.filter { $0.utf8.count >= 4 }
  }
}

/// Finds the people and companies meant by what was said.
public enum AssistantNames {
  /// Words too common in company names to recognise one by.
  static let common: Set<String> = Set(
    [
      "company", "co", "group", "trading", "general", "international", "services", "est", "establishment", "for",
      "and", "the", "of", "al", "kuwait", "wll", "llc", "شركة", "مؤسسة", "مجموعة", "محل", "مكتب", "العامة",
      "التجارية", "للتجارة", "خدمات", "الكويت", "الدولية", "و",
    ].map { SpokenWords.bare(SearchNormalize.normalize($0)) })

  /// The best matches for the words said, the closest first: several when
  /// they are equally close. `said` is any text; words that are no one's name are ignored.
  public static func matches(_ said: String, among names: [AssistantName]) -> [AssistantName] {
    let words = SpokenWords.tokens(said).map(SpokenWords.bare).filter { !$0.isEmpty }
    guard !words.isEmpty else { return [] }
    let sound = SpokenWords.sound(said)
    // "لساندلاين": "to" written on the name.
    let attached = SpokenWords.tokens(said).map { SpokenWords.variants($0).last ?? $0 }.joined(separator: " ")
    let sounds = [sound, SpokenWords.sound(attached)]
    var best = 0.0
    var found: [(name: AssistantName, score: Double)] = []
    for name in names {
      let score = Self.score(name, words: words, sounds: sounds)
      guard score >= 0.45 else { continue }
      if score > best { best = score }
      found.append((name, score))
    }
    return found.filter { $0.score >= best - 0.001 }.map(\.name)
  }

  static func score(_ name: AssistantName, words: [String], sounds: [String]) -> Double {
    var best = 0.0
    for tokens in name.tokens where !tokens.isEmpty {
      var said = 0.0
      var all = 0.0
      var telling = false
      for token in tokens {
        // A telling word counts for more than "Company" or "Trading".
        let common = common.contains(token) || token.count < 2
        let weight = common ? 0.25 : 1.0
        all += weight
        if words.contains(where: { SpokenWords.close($0, token) }) {
          said += weight
          if !common { telling = true }
        }
      }
      if telling, all > 0 { best = max(best, said / all) }
    }
    // Heard in the other language's letters: "بلو هاربر" for "Blue Harbour".
    // All of the name, or the start of it when that is long enough to tell ("بلو هاربر" of "Blue Harbour Cafe").
    if best < 0.9 {
      for own in name.sounds {
        for heard in sounds where heard.utf8.count >= 4 {
          if heard.contains(own) {
            best = max(best, 0.9)
          } else if own.hasPrefix(heard) {
            best = max(best, 0.5 + 0.35 * Double(heard.utf8.count) / Double(own.utf8.count))
          }
        }
      }
    }
    return best
  }
}

/// Words as said, folded: no case, no vowel marks, one form of each letter, western digits.
enum SpokenWords {
  static func tokens(_ text: String) -> [String] {
    SearchNormalize.normalize(text).split(separator: " ").map(trim).filter { !$0.isEmpty }
  }

  /// Without the full stops and dashes a sentence leaves on a word.
  static func trim(_ token: Substring) -> String {
    var token = token
    while let last = token.last, ".-+@".contains(last) { token = token.dropLast() }
    while let first = token.first, ".-@".contains(first) { token = token.dropFirst() }
    return String(token)
  }

  /// Without the Arabic article: "العميل" and "عميل" are one word.
  static func bare(_ token: String) -> String {
    if token.count >= 4 {
      for prefix in ["وال", "بال", "لل"] where token.hasPrefix(prefix) && token.count - prefix.count >= 2 {
        return String(token.dropFirst(prefix.count))
      }
      if token.hasPrefix("ال") { return String(token.dropFirst(2)) }
    }
    return token
  }

  /// The word itself, or with "to" or "and" written on it in Arabic ("لمقهى", "ومقهى").
  static func variants(_ token: String) -> [String] {
    let whole = bare(token)
    guard token.count >= 4, let first = token.first, "لوبف".contains(first) else { return [whole] }
    return [whole, bare(String(token.dropFirst()))]
  }

  /// `said` is the name's word, give or take what a microphone or a thumb gets wrong.
  static func close(_ said: String, _ token: String) -> Bool {
    if variants(said).contains(token) { return true }
    let length = token.count
    guard length >= 5 else { return false }
    return variants(said).contains { word in
      abs(word.count - length) <= 2 && distance(word, token) <= (length >= 8 ? 2 : 1)
    }
  }

  static func distance(_ a: String, _ b: String) -> Int {
    let a = Array(a.unicodeScalars)
    let b = Array(b.unicodeScalars)
    if a.isEmpty || b.isEmpty { return max(a.count, b.count) }
    var row = Array(0...b.count)
    for i in 1...a.count {
      var corner = row[0]
      row[0] = i
      for j in 1...b.count {
        let next = min(row[j] + 1, row[j - 1] + 1, corner + (a[i - 1] == b[j - 1] ? 0 : 1))
        corner = row[j]
        row[j] = next
      }
    }
    return row[b.count]
  }

  /// How the consonants sound, the same in Arabic and Latin letters.
  static func sound(_ text: String) -> String {
    var out = ""
    func add(_ letter: Character) { if out.last != letter { out.append(letter) } }
    for token in tokens(text) {
      let latin = token.replacingOccurrences(of: "sh", with: "s").replacingOccurrences(of: "ch", with: "s")
        .replacingOccurrences(of: "th", with: "t").replacingOccurrences(of: "ph", with: "f")
        .replacingOccurrences(of: "kh", with: "h").replacingOccurrences(of: "gh", with: "g")
        .replacingOccurrences(of: "ck", with: "k")
      for character in bare(latin) {
        switch character {
        case "b", "p", "ب": add("b")
        case "t", "ت", "ط", "ث": add("t")
        case "j", "g", "ج", "غ": add("g")
        case "h", "ح", "ه", "خ": add("h")
        case "d", "د", "ض": add("d")
        case "z", "ذ", "ز", "ظ": add("z")
        case "r", "ر": add("r")
        case "s", "س", "ص", "ش": add("s")
        case "f", "v", "ف": add("f")
        case "k", "c", "q", "ك", "ق": add("k")
        case "l", "ل": add("l")
        case "m", "م": add("m")
        case "n", "ن": add("n")
        case "x":
          add("k")
          add("s")
        default: break
        }
      }
    }
    return out
  }
}

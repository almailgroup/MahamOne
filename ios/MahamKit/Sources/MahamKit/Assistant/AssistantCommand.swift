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

  /// The words said, asked about each name's words. Many names have the same ones: looked for once.
  private final class Heard {
    private let forms: Set<String>
    private var known: [String: Bool] = [:]

    init(_ words: [String]) { forms = Set(words.flatMap(SpokenWords.variants)) }

    func says(_ token: String) -> Bool {
      if let said = known[token] { return said }
      let said = forms.contains(token) || forms.contains { SpokenWords.isNear($0, token) }
      known[token] = said
      return said
    }
  }

  /// The best matches for the words said, the closest first: several when
  /// they are equally close. `said` is any text; words that are no one's name are ignored.
  public static func matches(_ said: String, among names: [AssistantName]) -> [AssistantName] {
    best(scored(said, among: names))
  }

  /// Everyone who may be meant, with how close they are.
  static func scored(_ said: String, among names: [AssistantName]) -> [(name: AssistantName, score: Double)] {
    let spoken = SpokenWords.tokens(said)
    let words = spoken.map(SpokenWords.bare).filter { !$0.isEmpty }
    guard !words.isEmpty else { return [] }
    // "لساندلاين": "to" written on the name.
    let attached = spoken.map { SpokenWords.variants($0).last ?? $0 }
    let sounds = [SpokenWords.sound(said), SpokenWords.sound(attached.joined(separator: " "))]
    let runs = self.runs(spoken, attached)
    let heard = Heard(words)
    var found: [(name: AssistantName, score: Double)] = []
    for name in names {
      let score = Self.score(name, heard: heard, sounds: sounds, runs: runs)
      if score >= 0.45 { found.append((name, score)) }
    }
    return found
  }

  /// Those a part of what was said may mean: a word is close to one of theirs, or sounds like their start.
  static func near(_ spoken: [String], among names: [AssistantName]) -> [AssistantName] {
    let heard = Heard(spoken.map(SpokenWords.bare).filter { !$0.isEmpty })
    var sounds: Set<String> = []
    for (index, word) in spoken.enumerated() {
      for form in SpokenWords.variants(word) {
        let sound = SpokenWords.sound(form)
        // "Al", "Bu": one letter tells nothing, with the next word it does.
        let next = sound.utf8.count < 2 && index + 1 < spoken.count ? spoken[index + 1] : ""
        sounds.insert(next.isEmpty ? sound : SpokenWords.sound("\(form) \(next)"))
      }
    }
    sounds = sounds.filter { $0.utf8.count >= 2 }
    return names.filter { name in
      name.tokens.contains { $0.contains { !common.contains($0) && heard.says($0) } }
        || name.sounds.contains { own in sounds.contains { own.hasPrefix($0) || $0.hasPrefix(own) } }
    }
  }

  static func best(_ found: [(name: AssistantName, score: Double)]) -> [AssistantName] {
    let best = found.map(\.score).max() ?? 0
    return found.filter { $0.score >= best - 0.001 }.map(\.name)
  }

  /// How a few words in a row sound: a name said in Arabic letters among other words. Only long
  /// enough ones: "client" sounds like the start of "Clean Time".
  private static func runs(_ spoken: [String], _ attached: [String]) -> [String] {
    var runs: [String] = []
    for start in spoken.indices {
      for end in (start + 1)...min(start + 4, spoken.count) {
        guard spoken[start..<end].allSatisfy({ $0.contains { ("\u{0600}"..."\u{06FF}").contains($0) } }) else { break }
        for words in [spoken, attached] {
          let sound = SpokenWords.sound(words[start..<end].joined(separator: " "))
          if sound.utf8.count >= 5, !runs.contains(sound) { runs.append(sound) }
        }
      }
    }
    return runs
  }

  private static func score(_ name: AssistantName, heard: Heard, sounds: [String], runs: [String]) -> Double {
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
        if heard.says(token) {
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
        for heard in runs where own.hasPrefix(heard) {
          best = max(best, 0.5 + 0.35 * Double(heard.utf8.count) / Double(own.utf8.count))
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
    // "اللي" (who, which) is a word of its own.
    if token.count >= 4, token != "اللي" {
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
    variants(said).contains { $0 == token || isNear($0, token) }
  }

  /// A letter or two apart, in a word long enough to tell.
  static func isNear(_ word: String, _ token: String) -> Bool {
    let length = token.unicodeScalars.count
    guard length >= 5, abs(word.unicodeScalars.count - length) <= 2 else { return false }
    return distance(word, token) <= (length >= 8 ? 2 : 1)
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
        case "r", "ر": add("r")
        // "Desert" is written "ديزرت".
        case "s", "س", "ص", "ش", "z", "ذ", "ز", "ظ": add("s")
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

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
  /// "When does the licence expire?": the papers the words name ("Sami residency"), all of them for "".
  case papers(String)
  /// "What can you do?"
  case help
  /// "Yes", "the second one", "go back": said to what was just answered, and nothing else.
  case control(AssistantControl)
  /// Something else: a question for the AI service.
  case ask
}

public enum AssistantFigure: String, Sendable, CaseIterable {
  case cash, owed, overdue, bills, sales, leave, tasks
  /// This month's profit, and what was spent in it.
  case profit, spent
}

public enum AssistantRecordAction: String, Sendable, CaseIterable {
  case send, whatsapp, remind
  /// Never done by the assistant: the record opens, and the person does it there.
  case delete
  /// A quote into an invoice: its page opens, and the person converts it there.
  case convert
}

/// One word said to the answer before: the app does what it means there.
public enum AssistantControl: Equatable, Sendable {
  case yes, no
  /// The first of the choices is 1.
  case choose(Int)
  case next, later, back, `repeat`, stop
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
  /// The number of that bill or invoice as it was said ("107", "INV-0107"): the app looks it up.
  public var reference: String?
  /// The days of a "leave", or how a "loan" is taken back.
  public var staff: AssistantStaffDraft?

  public init(
    kind: String, name: String = "", amount: Double? = nil, currency: String? = nil, note: String = "",
    method: String? = nil, due: String? = nil, document: String? = nil, reference: String? = nil,
    staff: AssistantStaffDraft? = nil
  ) {
    self.kind = kind
    self.name = name
    self.amount = amount
    self.currency = currency
    self.note = note
    self.method = method
    self.due = due
    self.document = document
    self.reference = reference
    self.staff = staff
  }

  /// The kinds the assistant can start.
  public static let kinds: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "recurring", "payment_in", "bill",
    "expense", "purchase_order", "payment_out", "vendor_credit", "client", "vendor", "product", "employee", "letter",
    "costing", "journal", "asset", "stock_adjustment", "stock_issue", "task", "leave", "loan",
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
    /// The words as they were said.
    let spoken: [String]
    private let forms: Set<String>
    private var known: [String: Bool] = [:]
    private var places: [String: [Int]] = [:]

    /// "Abu", "ام" was said: the name after it is their child's.
    let kunya: Bool
    /// Each word said, as it may be written.
    private let written: [[String]]
    private let every: Set<String>

    init(_ words: [String], spoken: [String] = []) {
      self.spoken = spoken
      forms = Set(words.flatMap(SpokenWords.variants))
      kunya = spoken.contains { AssistantWords.kunya.contains($0) }
      written = spoken.map(SpokenWords.variants)
      every = Set(written.joined())
    }

    /// Which of the words said are a name's word, give or take a letter.
    func places(_ token: String) -> [Int] {
      if let found = places[token] { return found }
      var found: [Int] = []
      // A short word is only itself: most words of thousands of names are looked at no further.
      if every.contains(token) || token.unicodeScalars.count >= 5 {
        found = spoken.indices.filter { index in
          written[index].contains { $0 == token || SpokenWords.isNear($0, token) }
        }
      }
      places[token] = found
      return found
    }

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

  /// The ones of `kinds` a name means, among everyone the person may see: nobody when it is the whole
  /// name of someone else ("Kuwait Paint Factory", a vendor, is not the client Kuwait Paint Company).
  public static func matches(
    _ said: String, kinds: Set<AssistantName.Kind>, among names: [AssistantName]
  ) -> [AssistantName] {
    let all = scored(said, among: names)
    let some = all.filter { kinds.contains($0.name.kind) }
    let found = best(some)
    guard let score = some.map(\.score).max(), score < 0.9 else { return found }
    let ids = Set(found.map(\.id))
    let tokens = found.flatMap { $0.tokens.flatMap { $0 } }
    func says(_ word: String, _ words: [String]) -> Bool { words.contains { SpokenWords.close(word, $0) } }
    let spoken = SpokenWords.tokens(said)
    let mine = spoken.filter { says($0, tokens) }
    let theirs = all.contains { other in
      guard other.score > score + 0.001, !ids.contains(other.name.id) else { return false }
      let own = other.name.tokens.flatMap { $0 }
      // All that was said of these is theirs too, and a word more.
      return mine.allSatisfy { says($0, own) } && spoken.contains { says($0, own) && !says($0, tokens) }
    }
    return theirs ? [] : found
  }

  /// Everyone who may be meant, with how close they are.
  static func scored(_ said: String, among names: [AssistantName]) -> [(name: AssistantName, score: Double)] {
    let spoken = SpokenWords.tokens(said)
    let words = spoken.map(SpokenWords.bare).filter { !$0.isEmpty }
    guard !words.isEmpty else { return [] }
    // "لساندلاين": "to" written on the name.
    let attached = spoken.map { SpokenWords.variants($0).last ?? $0 }
    // "شركة", "مستشفى": the start of many names, and of none by itself.
    let plain = spoken.allSatisfy(isPlain)
    let sounds = plain ? [] : [SpokenWords.sound(said), SpokenWords.sound(attached.joined(separator: " "))]
    let runs = self.runs(spoken, attached)
    let spans = self.spans(spoken, attached)
    let heard = Heard(words, spoken: spoken)
    // "Al" said apart counts as a word of the name; left out, it weighs nothing.
    let article = articles.contains { heard.says($0) }
    var found: [(name: AssistantName, score: Double)] = []
    var starts: [String?] = []
    // A word of theirs was said, too little of the name to find them by.
    var weak: [AssistantName] = []
    for name in names {
      let score = Self.score(name, heard: heard, article: article, sounds: sounds, runs: runs, spans: spans)
      if score.value >= 0.45 {
        found.append((name, score.value))
        starts.append(score.start)
      } else if score.value > 0 {
        weak.append(name)
      }
    }
    return found.isEmpty ? found : level(found, starts: starts, weak: weak, heard: heard)
  }

  /// Two names that fit the same words said are as likely, whichever is the shorter: "Mohammed" of two
  /// Mohammeds, "Blue Harbour" of the cafe and of the marina. A name said in full stays ahead.
  private static func level(
    _ found: [(name: AssistantName, score: Double)], starts: [String?], weak: [AssistantName], heard: Heard
  ) -> [(name: AssistantName, score: Double)] {
    guard let top = found.map(\.score).max(), top < 0.9 else { return found }
    var found = found
    // Heard as the start of each, in the other language's letters.
    var most: [String: Double] = [:]
    for (index, start) in starts.enumerated() {
      if let start { most[start] = max(most[start] ?? 0, found[index].score) }
    }
    for (index, start) in starts.enumerated() {
      if let start, let score = most[start] { found[index].score = score }
    }
    // The same words of each said, and a telling word of each left out.
    func part(_ name: AssistantName) -> Set<Int>? {
      var said: Set<Int> = []
      for tokens in name.tokens {
        var telling = 0
        var left = 0
        for token in tokens where token.unicodeScalars.count >= 2 && !common.contains(token) {
          telling += 1
          let places = heard.places(token)
          if places.isEmpty { left += 1 }
          for place in places { said.insert(place) }
        }
        // All of it was said, in one of its languages.
        if telling > 0, left == 0 { return nil }
      }
      return said.isEmpty ? nil : said
    }
    let best = found.indices.filter { found[$0].score >= top - 0.001 }.compactMap { part(found[$0].name) }
    guard !best.isEmpty else { return found }
    for index in found.indices where found[index].score < top - 0.001 {
      guard let own = part(found[index].name), best.contains(where: { own.isSuperset(of: $0) }) else { continue }
      found[index].score = top
    }
    // "Al Rayan" of "Al Rayan Clinic" is one word of "Al Rayan Real Estate" too, but "Ahmed Sabah" is
    // not "Ahmed Al Mutairi".
    for name in weak {
      guard let own = part(name), best.contains(where: { own.isSuperset(of: $0) }),
        !name.tokens.contains(where: { isLonger($0, heard) })
      else { continue }
      found.append((name, top))
    }
    return found
  }

  /// The Arabic article written apart in Latin letters.
  private static let articles: Set<String> = ["al", "el"]

  /// That it is a company, said before its name.
  private static let openers: Set<String> = Set(
    ["شركة", "مؤسسة", "مجموعة", "محل", "مكتب"].map { SpokenWords.bare(SearchNormalize.normalize($0)) })

  /// What a business is, the first word of many Arabic names: "مستشفى السلام", "مستشفى دار الشفاء".
  static let trades: Set<String> = Set(
    [
      "مستشفى", "متجر", "مطعم", "عيادة", "مقهى", "كافيه", "مركز", "صالون", "مصنع", "مخبز", "صيدلية", "مدرسة", "نادي",
      "فندق", "سوق", "معرض", "مكتبة", "ورشة", "كراج", "بقالة", "جمعية", "مجمع", "مطبعة", "معهد", "مختبر", "مغسلة",
      "حضانة", "دار", "بيت", "اسواق", "مطاعم", "وكالة", "محطة",
    ].map { SpokenWords.bare(SearchNormalize.normalize($0)) })

  /// Part of a name said with a word that is not in it is another name: "City Clinic" is not
  /// "Northwind Clinic", nor "مستشفى دار الشفاء" "مستشفى السلام".
  private static func isAnother(_ tokens: [String], late: Bool, trade: Bool, _ heard: Heard) -> Bool {
    let spoken = heard.spoken
    let mine = Set(tokens.flatMap(heard.places)).sorted()
    func other(_ index: Int) -> Bool {
      spoken.indices.contains(index) && !mine.contains(index) && !AssistantWords.aroundNames(spoken[index])
    }
    guard let first = mine.first, let last = mine.last else { return false }
    // Its last words, after someone else's first.
    if late, other(first - 1) { return true }
    // "Print House", "Print and Copy Center" are not "Kuwait Paint Company": a word only close to
    // theirs names them when no stranger's word is said with it.
    let telling = tokens.filter { !common.contains($0) }
    let exact = mine.contains { index in telling.contains { SpokenWords.variants(spoken[index]).contains($0) } }
    if !exact {
      if other(first - 1) { return true }
      // The words that go on from it, up to an amount or "for".
      for index in spoken.indices.dropFirst(last + 1).prefix(3) {
        if AssistantWords.endsName(spoken[index]) { break }
        if other(index) { return true }
      }
    }
    // "للمستشفى" is the one we know; "لمستشفى دار الشفاء" starts a name of its own.
    return trade && SpokenWords.bare(spoken[last]) == spoken[last] && other(last + 1)
  }

  /// "Ahmed Hassan", "Abu Ahmed": the first name is said with a word of someone else's name.
  private static func isLonger(_ tokens: [String], _ heard: Heard) -> Bool {
    let spoken = heard.spoken
    let mine = Set(tokens.flatMap(heard.places)).sorted()
    guard let last = mine.last else { return false }
    if spoken.indices.contains(last + 1), !AssistantWords.aroundNames(spoken[last + 1]) { return true }
    return isParent(tokens, heard)
  }

  /// "Abu Ahmed", "بو احمد المطيري": Ahmed's father, someone else than Ahmed.
  private static func isParent(_ tokens: [String], _ heard: Heard) -> Bool {
    guard heard.kunya, let first = tokens.flatMap(heard.places).min(), first > 0 else { return false }
    return AssistantWords.kunya.contains(heard.spoken[first - 1])
  }

  /// Those a part of what was said may mean: a word is close to one of theirs, or sounds like their start.
  static func near(_ spoken: [String], among names: [AssistantName]) -> [AssistantName] {
    let heard = Heard(spoken.map(SpokenWords.bare).filter { !$0.isEmpty })
    var sounds: Set<String> = []
    // As they stand, and without the small words a name is looked for without.
    let telling = spoken.filter { !AssistantWords.filler.contains($0) && !AssistantNumbers.isCurrency($0) }
    for words in telling.count < spoken.count ? [spoken, telling] : [spoken] {
      for (index, word) in words.enumerated() {
        for form in SpokenWords.variants(word) {
          // "Al", "Bu", "بلو": a short word tells nothing, with the next ones it does. A name is heard
          // in four sounds or more: fewer start thousands of them.
          for bare in [false, true] {
            var text = form
            var sound = SpokenWords.sound(text)
            var next = index + 1
            while sound.utf8.count < 4, next < words.count, next <= index + 4 {
              text += " " + (bare ? SpokenWords.variants(words[next]).last ?? words[next] : words[next])
              sound = SpokenWords.sound(text)
              next += 1
            }
            if sound.utf8.count >= 4 { sounds.insert(sound) }
          }
        }
      }
    }
    return names.filter { name in
      name.tokens.contains { $0.contains { !common.contains($0) && heard.says($0) } }
        || name.sounds.contains { own in sounds.contains { own.hasPrefix($0) || $0.hasPrefix(own) } }
    }
  }

  static func best(_ found: [(name: AssistantName, score: Double)]) -> [AssistantName] {
    let best = found.map(\.score).max() ?? 0
    return found.filter { $0.score >= best - 0.001 }.map(\.name)
  }

  /// A word many names have, which tells none of them apart.
  private static func isPlain(_ word: String) -> Bool {
    SpokenWords.variants(word).contains { common.contains($0) || trades.contains($0) }
  }

  /// How each few words in a row sound, to hear a whole name in: "sand line" for "Sandline", but
  /// not "book store" for "Cash Store".
  private static func spans(_ spoken: [String], _ attached: [String]) -> Set<String> {
    var spans: Set<String> = []
    for start in spoken.indices {
      for end in (start + 1)...min(start + 5, spoken.count) {
        // As said, and without the "to" written on the first word, or on each ("لكويت بينت").
        let first = [attached[start]] + spoken[(start + 1)..<end]
        for words in [Array(spoken[start..<end]), first, Array(attached[start..<end])] {
          let sound = SpokenWords.sound(words.joined(separator: " "))
          if sound.utf8.count >= 4 { spans.insert(sound) }
        }
      }
    }
    return spans
  }

  /// How a few words in a row sound: a name said in Arabic letters among other words. Only long
  /// enough ones: "client" sounds like the start of "Clean Time".
  private static func runs(_ spoken: [String], _ attached: [String]) -> [String] {
    var runs: [String] = []
    for start in spoken.indices {
      for end in (start + 1)...min(start + 4, spoken.count) {
        guard spoken[start..<end].allSatisfy({ $0.contains { ("\u{0600}"..."\u{06FF}").contains($0) } }) else { break }
        if spoken[start..<end].allSatisfy(isPlain) { continue }
        for words in [spoken, attached] {
          let sound = SpokenWords.sound(words[start..<end].joined(separator: " "))
          if sound.utf8.count >= 5, !runs.contains(sound) { runs.append(sound) }
        }
      }
    }
    return runs
  }

  private static func score(
    _ name: AssistantName, heard: Heard, article saidArticle: Bool, sounds: [String], runs: [String],
    spans: Set<String>
  ) -> (value: Double, start: String?) {
    var best = 0.0
    /// The sounds said that it starts with, when that is how it was found.
    var start: String?
    for tokens in name.tokens where !tokens.isEmpty {
      var said = 0.0
      var all = 0.0
      var telling = false
      var trade = true
      var first: Int?
      var article = 0.0
      // "شركة الفجر للمقاولات" is called "الفجر".
      let opener = tokens.count > 1 && openers.contains(tokens[0]) ? 1 : 0
      for (index, token) in tokens.enumerated() {
        // A telling word counts for more than "Company" or "Trading".
        let common = common.contains(token) || token.count < 2
        let weight = common ? 0.25 : 1.0
        all += weight
        let isArticle = index < opener || (token.count == 2 && articles.contains(token))
        if isArticle { article += weight }
        if heard.says(token) {
          said += weight
          if first == nil, !isArticle { first = index }
          if !common {
            telling = true
            if !trades.contains(token) { trade = false }
          }
        }
      }
      guard telling, all > 0 else { continue }
      let start = tokens.indices.first { $0 >= opener && !articles.contains(tokens[$0]) } ?? 0
      // "Ahmed" of "Ahmed Al Mutairi": said by its first word, "Al" weighs nothing, as "ال" in "أحمد المطيري".
      if first == start, !saidArticle, article > 0, said / all < 0.45, said / (all - article) >= 0.45,
        !isLonger(tokens, heard)
      {
        all -= article
      }
      // "ابو احمد المطيري" is nobody we know, however his son's name sounds.
      if isParent(tokens, heard) { return (0, nil) }
      guard all > 0, said / all > best else { continue }
      // Below 0.45 it is nobody anyway.
      if said / all >= 0.45, said / all < 0.9, isAnother(tokens, late: (first ?? 0) > start, trade: trade, heard) {
        continue
      }
      best = said / all
    }
    // Heard in the other language's letters: "بلو هاربر" for "Blue Harbour".
    // All of the name, or the start of it when that is long enough to tell ("بلو هاربر" of "Blue Harbour Cafe").
    if best < 0.9 {
      for own in name.sounds {
        if spans.contains(own) { best = max(best, 0.9) }
        for heard in sounds where heard.utf8.count >= 4 && heard != own && own.hasPrefix(heard) {
          let score = 0.5 + 0.35 * Double(heard.utf8.count) / Double(own.utf8.count)
          if score > best { (best, start) = (score, heard) }
        }
        for heard in runs where own.hasPrefix(heard) {
          let score = 0.5 + 0.35 * Double(heard.utf8.count) / Double(own.utf8.count)
          if score > best { (best, start) = (score, heard) }
        }
      }
    }
    return (best, best < 0.9 ? start : nil)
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
    var last: Character = " "
    func add(_ letter: Character) {
      if last != letter { out.append(letter) }
      last = letter
    }
    for token in tokens(text) {
      // Read letter by letter: a company has thousands of names, each heard when the assistant is asked.
      let letters = Array(bare(token))
      var index = 0
      while index < letters.count {
        let character = letters[index]
        let next: Character = index + 1 < letters.count ? letters[index + 1] : " "
        index += 1
        // "sh", "ch", "th", "ph", "kh", "gh" and "ck" are one sound.
        if next == "h", let one = pairs[character] {
          add(one)
          index += 1
          continue
        }
        if character == "c", next == "k" {
          add("k")
          index += 1
          continue
        }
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

  /// The letter before an "h", and the sound the two make.
  private static let pairs: [Character: Character] = ["s": "s", "c": "s", "t": "t", "p": "f", "k": "h", "g": "g"]
}

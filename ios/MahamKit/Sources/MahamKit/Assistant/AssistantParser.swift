import Foundation

/// Reads what was said or typed to the assistant, in English or Arabic, on
/// the phone: nothing is sent anywhere for it. What it doesn't know is `ask`.
///
/// Three rules decide: a question is answered only when every word of it is
/// understood; a record is started only by words that ask for one, or tell
/// that money moved; and all else goes to the AI service.
public enum AssistantParser {
  /// What was asked. `names`: the clients, vendors and employees the person may see; `today`:
  /// "2026-12-24"; `dinar`: the currency plain "dinar" means, the company's own.
  public static func parse(
    _ text: String, names: [AssistantName] = [], today: String = ISODates.today(), dinar: String = "KWD"
  ) -> AssistantCommand {
    read(text, names: names, today: today, dinar: dinar).command
  }

  /// What was asked, and whether more was asked after it ("…and then remind Northwind"): one thing
  /// is done at a time, so the person can be told to say the next.
  public static func read(
    _ text: String, names: [AssistantName] = [], today: String = ISODates.today(), dinar: String = "KWD"
  ) -> (command: AssistantCommand, more: Bool) {
    var reading = AssistantReading(text, names: names, today: today, dinar: dinar)
    let command = reading.command()
    return (command, reading.more && command != .ask)
  }

  /// Where something is done, for a question the AI service can't be asked: the thing it is about.
  public static func subject(of text: String) -> (page: String, create: String?)? {
    AssistantSentence(text).thing(creating: true).map { ($0.thing.page, $0.thing.create) }
  }

  /// Whether the words point at what is on the screen ("send it", "ذكرهم", "هالفاتورة"): a command that
  /// came out with no name is then about the record the person is looking at.
  public static func points(_ text: String) -> Bool { AssistantSentence(text).points }

  /// Whether a paper is to be scanned or photographed: its form opens, and its picture is added there.
  public static func scans(_ text: String) -> Bool {
    var reading = AssistantReading(text, names: [], today: ISODates.today(), dinar: "KWD")
    return reading.scans()
  }

  /// Whether the whole sentence asks to take back what was done ("undo", "تراجع").
  public static func undoes(_ text: String) -> Bool {
    AssistantWords.undoSaid.contains(AssistantReading.answer(AssistantSentence(text).words))
  }

  /// 1 for Sunday to 7 for Saturday.
  static func weekday(_ date: String) -> Int? {
    // 4 January 1970 was a Sunday.
    ISODates.daysBetween("1970-01-04", date).map { (($0 % 7) + 7) % 7 + 1 }
  }
}

/// The contacts one sentence may be about, each part of it looked for among them once.
final class AssistantPeople {
  private let said: [String]
  private let all: [AssistantName]
  /// Those any word of the sentence may name: a company has thousands, and they are asked for many times.
  private lazy var names = AssistantNames.near(said, among: all)
  private var found: [String: [(name: AssistantName, score: Double)]] = [:]

  init(_ names: [AssistantName], said: [String]) {
    self.said = said
    all = names
  }

  func matches(_ text: String, _ kinds: Set<AssistantName.Kind>) -> [(name: AssistantName, score: Double)] {
    guard !text.isEmpty, !names.isEmpty else { return [] }
    let all = found[text] ?? AssistantNames.scored(text, among: names)
    found[text] = all
    let some = all.filter { kinds.contains($0.name.kind) }
    let best = Set(AssistantNames.best(some).map(\.id))
    var seen: Set<String> = []
    return some.filter { best.contains($0.name.id) && seen.insert($0.name.id).inserted }
  }
}

/// One sentence being read.
struct AssistantReading {
  typealias W = AssistantWords

  var said: AssistantSentence
  let people: AssistantPeople
  let today: String
  let dinar: String
  /// "I want…": the thing itself may follow.
  var wants = false
  /// "Can you…", "please": a question mark after it asks for nothing.
  var polite = false
  /// "Tell me…": a question follows.
  var asking = false
  /// A second request was said, and left out.
  var more = false

  init(_ text: String, names: [AssistantName], today: String, dinar: String) {
    said = AssistantSentence(text)
    people = AssistantPeople(names, said: said.words)
    self.today = today
    self.dinar = dinar
  }

  // MARK: What was asked

  mutating func command() -> AssistantCommand {
    guard !said.isEmpty else { return .ask }
    if let word = toTheAssistant() { return word }
    let greeted = takeLead()
    takeThanks()
    // "افتح ال payroll": the article said apart before an English word. "آل سالم" is a name.
    for index in said.left where said.words[index] == "ال" {
      let next = said.word(index + 1)
      if !next.isEmpty, next.utf8.allSatisfy({ $0 < 0x80 }) { said.take(index) }
    }
    if said.isEmpty { return greeted ? .report : .ask }
    if isName() { return .find(text(said.trimmed(W.filler))) }
    // A task keeps its own words, whatever they would mean alone.
    if let task = reminder() ?? newTask() { return .create(task) }
    if let day = day() { return day }
    if explains || refuses { return .ask }
    if let papers = papers() { return papers }
    if asks { return answer() }
    takeSecond()
    if said.take(first: W.remindSelf) { return .create(task()) }
    if let staff = staff() { return staff }
    if let answer = contactDetails() { return answer }
    if let reminder = remind() { return reminder }
    if writesText || tellsWish { return .ask }
    if let scanned = scan() { return scanned }
    if let converted = converts() { return converted }
    if let paid = settled() ?? settledHere() { return paid }
    if let other = unable() { return other }
    if let figure = figure() { return figure }
    if let deletion = delete() { return deletion }
    if let page = payroll() { return page }
    if let record = newRecord() { return record }
    if let statement = statement() { return statement }
    if let sending = send() { return sending }
    return look()
  }

  // MARK: Said to the assistant itself

  /// The words without the small ones around an answer: "ok, yes please".
  static func answer(_ words: [String]) -> [String] {
    var words = words[...]
    while let last = words.last, words.count > 1, W.aroundAnswers.contains(last) { words = words.dropLast() }
    while let first = words.first, words.count > 1, W.aroundAnswers.contains(first) { words = words.dropFirst() }
    return Array(words)
  }

  /// "Yes", "the second one", "go back", "what can you do": the whole sentence is said to the assistant.
  private func toTheAssistant() -> AssistantCommand? {
    var words = said.words
    // "Hey Maham, stop."
    while let greeting = W.greetings.first(where: { words.count > $0.count && Array(words.prefix($0.count)) == $0 }) {
      words.removeFirst(greeting.count)
    }
    words = Self.answer(words)
    var found: AssistantCommand?
    if let choice = W.choices[words] {
      found = .control(.choose(choice))
    } else if W.yesSaid.contains(words) {
      found = .control(.yes)
    } else if W.noSaid.contains(words) {
      found = .control(.no)
    } else if W.nextOneSaid.contains(words) {
      found = .control(.next)
    } else if W.laterSaid.contains(words) {
      found = .control(.later)
    } else if W.backSaid.contains(words) {
      found = .control(.back)
    } else if W.repeatSaid.contains(words) {
      found = .control(.repeat)
    } else if W.stopSaid.contains(words) {
      found = .control(.stop)
    } else if W.helpSaid.contains(words) {
      found = .help
    } else if W.startSaid.contains(words) {
      found = .next
    }
    guard let found else { return nil }
    // Someone called just that ("Next", "التالي") is looked for.
    let named = people.matches(words.joined(separator: " "), [.customer, .vendor, .employee])
    return named.contains { $0.score >= 0.9 } ? nil : found
  }

  /// "Can you scan a bill": asked to scan, whatever else was said of the paper.
  mutating func scans() -> Bool {
    _ = takeLead()
    return scan() != nil
  }

  /// Takes the greeting and the politeness before what is asked ("good morning, can you please…").
  /// Whether it wished a good day: said alone, the day is told.
  private mutating func takeLead() -> Bool {
    var greeted = false
    while let first = said.first {
      if let range = said.phrase(W.telling, at: first), said.words.count > range.upperBound {
        // "Remind me to…" is a task, "remind me who…" a question.
        let reminds = said.phrase(W.remindSelf, at: first) != nil
        if reminds, said.phrase(W.questionStarts, at: range.upperBound) == nil { return greeted }
        said.take(range)
        asking = true
      } else if let range = said.phrase(W.thanks, at: first), said.words.count > range.upperBound,
        !isWritten(at: range.upperBound)
      {
        // "Thanks for the invoice", "شكرا على الفاتورة": thanks for what was done, nothing is asked.
        let thanked = ["for", "علي"].contains(said.word(range.upperBound))
        said.take(thanked ? range.lowerBound..<said.words.count : range)
      } else if let range = said.phrase(W.greetings, at: first) {
        greeted = greeted || said.phrase(W.dayGreetings, at: first) != nil
        said.take(range)
      } else if W.agreeing.contains(said.words[first]), goesOn(after: first) {
        // "Great, now show me…", "زين الحين ورني…": in "Perfect Clean" and "زين للورود" the word is a name.
        said.take(first)
      } else if let range = said.phrase(W.mayI, at: first), said.isOne(range.upperBound, of: W.seeing) {
        said.take(range)
        polite = true
      } else if let range = said.phrase(W.polite, at: first) {
        wants = said.phrase(W.wanting, at: first) == range
        polite = true
        said.take(range)
      } else if let range = said.phrase(W.wanting, at: first) {
        wants = true
        said.take(range)
      } else {
        break
      }
    }
    if polite { said.hearAsked(W.commands) }
    return greeted
  }

  /// What is asked comes next: "now", "please", or the verb itself.
  private func goesOn(after index: Int) -> Bool {
    let next = index + 1
    guard next < said.words.count else { return false }
    return ["now", "then", "الحين", "الان"].contains(said.words[next]) || said.isOne(next, of: W.commands)
      || said.phrase(W.polite, at: next) != nil || said.phrase(W.telling, at: next) != nil
  }

  /// "Thank you letter", "thank you message": what is to be written, not thanks to the assistant.
  private func isWritten(at index: Int) -> Bool {
    said.phrase(W.texts, at: index) != nil || said.things().contains { $0.range.lowerBound == index }
      || ["note", "card", "gift"].contains(said.word(index))
  }

  /// "…thank you", "…شكرا", "…الله يعافيك", "…السلام عليكم": said after what is asked, it asks for nothing.
  private mutating func takeThanks() {
    while let last = said.left.last {
      let range = W.closings.lazy.map { (last + 1 - $0.count)..<(last + 1) }.first { range in
        W.closings.contains { $0.count == range.count && said.says($0, at: range.lowerBound) }
      }
      guard let range, said.left.count > range.count else { return }
      // "راتب مشكور": Mashkoor is someone here.
      if let who = someone([.customer, .vendor, .employee], among: Array(range)), who.words.count == range.count {
        return
      }
      said.take(range)
    }
  }

  /// "…and then remind Northwind", "…وسوي له فاتورة": one thing at a time. What is asked first is done, and
  /// the words of the second are no part of its name or note.
  private mutating func takeSecond() {
    guard let lead, said.isOne(lead, of: W.commands.union(W.payVerbs)) else { return }
    let left = said.left
    for (place, index) in left.enumerated() where index > lead {
      let word = said.words[index]
      var verb = index
      if ["and", "then", "و", "ثم", "بعدين", "وبعدين"].contains(word) {
        var next = place + 1
        while next < left.count, ["then", "also", "بعدين"].contains(said.words[left[next]]) { next += 1 }
        guard next < left.count else { return }
        verb = left[next]
      } else if !word.hasPrefix("و") || word.count < 3 {
        continue
      }
      let asked = verb == index ? String(word.dropFirst()) : said.words[verb]
      let rest = left.filter { $0 > verb }
      // "…and send a reminder to Northwind", "…وطرش تذكير": a reminder is no part of what is made.
      let reminds = AssistantSentence.matches(asked, W.sendVerbs)
        && rest.contains { said.phrase(W.reminders, at: $0) != nil }
      guard verb != left.last, reminds || AssistantSentence.matches(asked, W.nextVerbs) else { continue }
      // "…and make it KNET", "…and add 10 percent discount", "رسوم رخصة وسجل تجاري" are words of the first:
      // a second request names a record, someone, or "them".
      let another = said.things().contains { $0.range.lowerBound > verb }
      let pointed = rest.contains { ["them", "all", "ones", "him", "her", "له", "لها", "لهم"].contains(said.words[$0]) }
      let named = W.nextVerbs.contains(asked) || W.nextVerbs.contains(SpokenWords.bare(asked))
      guard
        reminds
          || (said.word(verb + 1) != "it" && named
            && (another || pointed || someone([.customer, .vendor, .employee], among: rest) != nil))
      else { continue }
      if said.isOne(lead, of: W.showVerbs), AssistantSentence.matches(asked, W.showVerbs), !another {
        // "Open invoices and show me the overdue ones": the same list.
        said.take(index..<(verb + 1))
      } else {
        said.take(index..<said.words.count)
        more = true
      }
      return
    }
  }

  // MARK: Kinds of sentences

  /// The first word that says something.
  var lead: Int? { said.left.first { !said.isOnly($0, in: W.filler) } }

  /// "How do I…", "why…": explained by the AI service.
  private var explains: Bool {
    guard let first = said.first, said.phrase(W.figureHow, at: first) == nil,
      let guide = said.phrase(W.guides, at: first)
    else { return false }
    // "What does this client owe?" asks for a figure too.
    if said.says(["what", "does"], at: first), said.has(["owe", "owes"]) { return false }
    // "Show me how much we owe" asks for a figure.
    return said.phrase(W.figureHow, at: guide.upperBound - 1) == nil
  }

  /// "Don't send it", "لا ترسل": nothing is asked for.
  private var refuses: Bool {
    guard let first = said.first else { return false }
    if said.phrase(W.refusing, at: first) != nil || (said.words[first] == "لا" && said.word(first + 1).hasPrefix("ت")) {
      return true
    }
    // "No, don't send it", "wait, don't send invoice 215", "بس لا ترسلها": right before what would be done.
    let verbs = W.commands.union(W.payVerbs)
    return said.left.contains { index in
      // "Make an invoice but don't send it" asks for the invoice.
      guard !said.left.contains(where: { $0 < index && said.isOne($0, of: verbs) }) else { return false }
      if let no = said.phrase(W.refusing, at: index) {
        // "Don't want to send it", "don't need to send it".
        let next = said.phrase(W.wishing, at: no.upperBound)?.upperBound ?? no.upperBound
        return said.isOne(next, of: verbs)
      }
      // "Let's not send it", "can we not send it": only small words stand before.
      if said.words[index] == "not", !said.left.contains(where: { $0 < index && !W.filler.contains(said.words[$0]) }) {
        return said.isOne(index + 1, of: verbs)
      }
      guard said.words[index] == "لا", said.word(index + 1).hasPrefix("ت") else { return false }
      let rest = String(said.word(index + 1).dropFirst())
      return [rest, "ا" + rest].contains { AssistantSentence.matches($0, verbs) }
    }
  }

  /// A question, wherever its question word stands.
  private var asks: Bool {
    guard let first = said.first else { return false }
    if asking { return true }
    if let place = said.phrase(W.whereIs, at: first) {
      // "وين اقدر اجدد الرخصة": where something is done, not where a record is.
      return ["اقدر", "نقدر", "ممكن", "احصل", "اروح", "يمكن", "وصل", "وصلت", "صار", "صارت", "راح", "راحت"].contains(
        said.word(place.upperBound))
    }
    if said.phrase(W.questionStarts, at: first) != nil || said.says(W.questionWords) { return true }
    guard said.marked, !polite, !wants, let lead else { return false }
    return !said.isOne(lead, of: W.createVerbs.union(W.showVerbs).union(W.findVerbs).union(W.sendVerbs))
  }

  /// "Write a message to a customer", "send happy…": words are wanted, not a record.
  private var writesText: Bool {
    guard let lead, said.isOne(lead, of: W.writeVerbs) else { return false }
    if let letter = said.thing(creating: true), letter.thing.create == "letter" {
      // The app's letters are for its employees.
      return said.has(W.clientWords) || someone([.customer, .vendor]) != nil
    }
    // "Send it by email", "طرشها بالايميل": how it is sent, not what is written.
    guard let text = said.place(of: W.texts), document() == nil,
      !["by", "via", "on", "through"].contains(said.word(text.lowerBound - 1)),
      !(said.points(at: lead) && said.words[text.lowerBound].hasPrefix("ب"))
    else { return false }
    // "An invoice for contract work" is an invoice; "a product description" is a description.
    guard let thing = said.things(creating: true).first else { return true }
    return text.lowerBound < thing.range.lowerBound
      || (thing.thing.create == "product" && text.lowerBound == thing.range.upperBound)
  }

  /// "Sandline wants to cancel…": told of someone, not asked for.
  private var tellsWish: Bool {
    guard let wish = said.place(of: W.othersWish) else { return false }
    let verbs = W.createVerbs.union(W.showVerbs).union(W.sendVerbs).union(W.deleteVerbs)
    return !said.left.contains { $0 < wish && said.isOne($0, of: verbs) }
  }

  // MARK: Someone

  /// Someone known, and the words that said so.
  struct Someone {
    let names: [AssistantName]
    let words: [Int]
    /// The one meant; nil when several are as likely.
    var only: AssistantName? { names.count == 1 ? names[0] : nil }
  }

  func someone(_ kinds: Set<AssistantName.Kind>) -> Someone? { someone(kinds, among: said.left) }

  func someone(_ kinds: Set<AssistantName.Kind>, among indices: [Int]) -> Someone? {
    let left = indices.filter { !said.isOnly($0, in: W.filler) && !AssistantNumbers.isCurrency(said.words[$0]) }
    let text = left.map { said.words[$0] }.joined(separator: " ")
    let matched = people.matches(text, kinds)
    let found = matched.map(\.name)
    guard !found.isEmpty else { return nil }
    let tokens = Set(found.flatMap { $0.tokens.flatMap { $0 } })
    let telling = tokens.subtracting(AssistantNames.common)
    let close = left.filter { index in tokens.contains { SpokenWords.close(said.words[index], $0) } }
    var best: [Int] = []
    var group: [Int] = []
    let written = Set(found.flatMap { SpokenWords.tokens($0.name) })
    // "The clinic for Northwind": of two as long, the one its name starts with.
    let openings = Set(found.flatMap { $0.tokens.compactMap(\.first) })
    func opens(_ group: [Int]) -> Bool {
      group.contains { word in openings.contains { SpokenWords.close(said.words[word], $0) } }
    }
    for index in close {
      // The words of one name stand together ("House of Flowers").
      if let last = group.last, !(last + 1..<index).allSatisfy({ written.contains(said.words[$0]) }) { group = [] }
      group.append(index)
      let says = group.contains { word in telling.contains { SpokenWords.close(said.words[word], $0) } }
      if says, group.count > best.count || (group.count == best.count && opens(group) && !opens(best)) { best = group }
    }
    // Someone else's whole name was said, and these are words of it: "Ahmed Hassan" is not "Ahmed Hardware",
    // nor "Kuwait Paint Company" the factory.
    if !best.isEmpty, kinds.count < 3, let score = matched.map(\.score).max(), score < 0.9 {
      let ids = Set(found.map(\.id))
      // Heard in all that was said: "Kuwait Paint Company paid" names the company, whatever "company" is there.
      let all = said.left.filter { !AssistantNumbers.isCurrency(said.words[$0]) }.map { said.words[$0] }
      // More of theirs was said: "Al Noor Trading" is the trading company, not the press.
      let whole = people.matches(all.joined(separator: " "), [.customer, .vendor, .employee]).filter {
        $0.score > score + 0.001 && !ids.contains($0.name.id)
      }
      let theirs = whole.contains { other in
        let own = other.name.tokens.flatMap { $0 }
        func says(_ index: Int, _ words: some Sequence<String>) -> Bool {
          words.contains { SpokenWords.close(said.words[index], $0) }
        }
        // And their name has a word these lack ("Hassan", "Company"): "Sami Example" the employee is all
        // in "Sami Example Trading" the client.
        return best.allSatisfy { says($0, own) } && said.left.contains { says($0, own) && !says($0, tokens) }
      }
      if theirs { return nil }
    }
    if best.isEmpty { best = heard(found, among: left) }
    guard let first = best.first, let last = best.last else { return nil }
    var words = indices.filter { ($0 >= first && $0 <= last) }
    // "شركة ساندلاين", "Sandline Company": the kind of company is part of the name.
    let kind = ["company", "co", "group", "trading", "est", "wll", "llc", "شركه", "موسسه", "مجموعه", "محل", "مكتب"]
    if indices.contains(first - 1),
      kind.contains(said.word(first - 1)) || kind.contains(SpokenWords.variants(said.word(first - 1)).last ?? "")
    {
      words.insert(first - 1, at: 0)
    }
    if indices.contains(last + 1), kind.contains(said.word(last + 1)) { words.append(last + 1) }
    // "Mr Ahmed", "الدكتور سامي": how they are called is no note.
    if let start = words.first, indices.contains(start - 1), W.honorifics.contains(said.word(start - 1)) {
      words.insert(start - 1, at: 0)
    }
    return Someone(names: found, words: words)
  }

  /// Heard in the other language's letters: the words in a row that sound most like the name.
  private func heard(_ names: [AssistantName], among left: [Int]) -> [Int] {
    let sounds = names.flatMap(\.sounds)
    var best: [Int] = []
    var most = 0
    for start in left.indices {
      for end in start..<min(start + 5, left.count) {
        let run = left[start...end]
        var words = run.map { said.words[$0] }
        for _ in 0..<2 {
          let sound = SpokenWords.sound(words.joined(separator: " "))
          for own in sounds where sound.utf8.count >= 4 {
            let score = own.hasPrefix(sound) ? sound.utf8.count : sound.contains(own) ? own.utf8.count : 0
            if score > most || (score == most && score > 0 && run.count < best.count) {
              most = score
              best = Array(run)
            }
          }
          // The "to" written on the first.
          words[0] = SpokenWords.variants(words[0]).last ?? words[0]
        }
      }
    }
    return best
  }

  /// The sentence is a name, and nothing else ("Blue Harbour").
  private func isName() -> Bool {
    let left = said.trimmed(W.filler)
    guard !left.isEmpty, said.left.count <= 5 else { return false }
    let text = left.map { said.words[$0] }.joined(separator: " ")
    let found = people.matches(text, [.customer, .vendor, .employee])
    guard let first = found.first, let who = someone([.customer, .vendor, .employee], among: left),
      Set(left).isSubset(of: who.words)
    else { return false }
    // "Cash" is the cash, even when a client is called Cash Converters.
    let telling = !said.things().isEmpty || said.says(W.cashSaid) || said.says(W.salesSaid) || said.says(W.balanceSaid)
    return first.score >= 0.9 || !telling
  }

  // MARK: Numbers

  var numbers: [AssistantNumbers.Found] {
    AssistantNumbers.find(said.counted).filter { found in !found.range.contains { said.used[$0] } }
  }

  /// A document said with its number ("invoice 107", "INV-0107").
  struct Document {
    /// The number as written.
    let text: String
    /// `CreateAction.id`; "" when only the number was said.
    let kind: String
    let range: Range<Int>
  }

  func document() -> Document? {
    let numbers = self.numbers
    for each in said.things() {
      guard let kind = each.thing.create, W.numbered.contains(kind) else { continue }
      var index = each.range.upperBound
      while W.numberWords.contains(said.word(index)) { index += 1 }
      guard index < said.words.count, !said.used[index] else { continue }
      // "Invoice 250 KD" says its price, "invoices 2025" a year.
      let number = numbers.first { $0.range.contains(index) }
      if number?.money == true || (each.many && number.map(isYear) == true) { continue }
      // "Invoice 3 chairs at 25 KD": how many.
      if numbers.contains(where: \.money), counts(number?.range.upperBound ?? 0) { continue }
      let written = said.words[index].contains(where: \.isNumber)
      if written
        || (number.map { $0.value == $0.value.rounded() && $0.value > 0 && $0.value < 1e12 } == true
          && number?.range.lowerBound == index)
      {
        guard written else {
          let end = number?.range.upperBound ?? index + 1
          return Document(text: String(Int(number?.value ?? 0)), kind: kind, range: each.range.lowerBound..<end)
        }
        // "INV 2026 0107": said in pieces, the last one written with its zeros.
        var end = index + 1
        while said.word(end).hasPrefix("0"), said.word(end).allSatisfy(\.isNumber), !said.used[end] { end += 1 }
        let text = said.raw[index..<end].joined(separator: " ")
        return Document(text: text, kind: kind, range: each.range.lowerBound..<end)
      }
    }
    // Letters and digits: a number of ours, not an amount.
    let code = said.left.first { index in
      let word = said.words[index]
      guard word.count >= 4, word.filter(\.isNumber).count >= 2, AssistantNumbers.digits(word) == nil else {
        return false
      }
      return word.contains("-") || word.first?.isLetter == true
    }
    return code.map { Document(text: said.raw[$0], kind: "", range: $0..<($0 + 1)) }
  }

  /// Whether a word right after a number is what it counts: one that is nothing else here.
  private func counts(_ index: Int) -> Bool {
    let next = said.word(index)
    let known = [
      W.filler, W.forWords, W.fromWords, W.toWords, W.days, W.sendVerbs, W.channels, W.deleteVerbs, W.receivedVerbs,
      W.paidVerbs, W.payVerbs, W.theyPaidVerbs, W.lateSaid, W.stating,
    ]
    guard !next.isEmpty, !next.contains(where: \.isNumber), !AssistantNumbers.isCurrency(next) else { return false }
    // "Invoice 107 cash 250 KD", "الفاتورة ١٠٧ اندفعت ٢٥٠ دينار": how or that it was paid, not what is counted.
    if W.paidBefore.contains(next) || W.theyDid.contains(next) || W.aroundPaid.contains(next) { return false }
    // "…107 cash 250 KD", not "2 cash registers".
    for phrase in W.methods.flatMap(\.words) where phrase.indices.allSatisfy({ said.word(index + $0) == phrase[$0] }) {
      let after = index + phrase.count
      if after >= said.words.count || numbers.contains(where: { $0.range.lowerBound == after }) { return false }
    }
    return !known.contains { AssistantSentence.matches(next, $0) }
      && someone([.customer, .vendor])?.words.contains { said.words[$0] == next } != true
  }

  func isYear(_ number: AssistantNumbers.Found) -> Bool {
    number.digits && !number.money && number.value >= 2000 && number.value < 2100
      && number.value == number.value.rounded()
  }

  // MARK: Time

  enum Time { case none, today, month, ahead, other }

  /// The time asked about, its words taken.
  private func takeTime(_ said: inout AssistantSentence) -> Time {
    var time = Time.none
    for number in AssistantNumbers.find(said.counted)
    where isYear(number) && !number.range.contains(where: { said.used[$0] }) {
      said.take(number.range)
      time = .other
    }
    // "الشهر" alone is this month; "الشهر الماضي" is not.
    if said.says(W.otherTimes) || said.has(W.months) { time = .other }
    if time == .none, said.says(W.ahead) { time = .ahead }
    if time == .none, said.says(W.thisMonth) || said.words.contains("الشهر") { time = .month }
    if time == .none, said.says(W.now) { time = .today }
    // "This week" is ahead, though "week" is in another list.
    if time == .other, said.says(W.ahead), !said.has(W.months) {
      var rest = said
      rest.take(all: W.ahead)
      if !rest.says(W.otherTimes) { time = .ahead }
    }
    for phrases in [W.ahead, W.thisMonth, W.otherTimes, W.now] { said.take(all: phrases) }
    for index in said.left
    where W.months.contains(said.words[index]) || said.words[index] == "الشهر" || said.words[index] == "شهر" {
      said.take(index)
    }
    return time
  }

  // MARK: Questions

  /// Every word left is one of these phrases or things, or says nothing by itself.
  private func covers(
    _ sentence: AssistantSentence, _ phrases: [[[String]]] = [], things: Set<String> = [], anyThing: Bool = false,
    words: Set<String> = []
  ) -> Bool {
    leftovers(sentence, phrases, things: things, anyThing: anyThing, words: words).isEmpty
  }

  private func leftovers(
    _ sentence: AssistantSentence, _ phrases: [[[String]]] = [], things: Set<String> = [], anyThing: Bool = false,
    words: Set<String> = []
  ) -> [Int] {
    var rest = sentence
    for list in phrases { rest.take(all: list) }
    for each in rest.things() where anyThing || things.contains(each.thing.page) { rest.take(each.range) }
    _ = takeTime(&rest)
    return rest.left.filter { index in
      let word = rest.words[index]
      return !W.quiet.contains(word) && !W.quiet.contains(rest.bare[index]) && !words.contains(word)
        && !rest.isOne(index, of: W.showVerbs)
    }
  }

  private mutating func answer() -> AssistantCommand {
    if let document = document() { return .find(document.text) }
    return contactDetails() ?? figure(asked: true) ?? askedList() ?? onHand() ?? .ask
  }

  /// "How many chairs do we have?": the items of that name say, each with what is on hand.
  private func onHand() -> AssistantCommand? {
    guard said.says(W.phrases("how many, number of, كم, شكثر, عدد")), said.says(W.haveSaid), numbers.isEmpty
    else { return nil }
    var rest = said
    rest.take(all: W.much)
    rest.take(all: W.phrases("number of, عدد"))
    rest.take(all: W.haveSaid)
    // "How many invoices do we have": the list says.
    guard rest.things().isEmpty else { return nil }
    let left = rest.left.filter { !W.quiet.contains(rest.words[$0]) && !W.quiet.contains(rest.bare[$0]) }
    guard let first = left.first, let last = left.last, left.count <= 3, last - first == left.count - 1 else {
      return nil
    }
    // "How many days are left", "how many people do we have": no item.
    let others = W.measures.union(W.everyone)
    if left.contains(where: { others.contains(said.words[$0]) || others.contains(said.bare[$0]) }) { return nil }
    if someone([.customer, .vendor, .employee], among: left) != nil { return nil }
    // "How many dinars do we have" is money.
    if left.contains(where: { AssistantNumbers.isCurrency(said.words[$0]) }) { return nil }
    return .find(text(left))
  }

  /// "How many invoices", "كم فاتورة": the list says, not a sum of money.
  private var counts: Bool {
    if said.says(W.phrases("how many, number of, عدد")) { return true }
    guard let how = said.place(of: W.phrases("كم"))?.upperBound, let thing = said.thing() else { return false }
    return thing.range.lowerBound == how && !thing.many && !said.words[how].hasPrefix("ال")
  }

  /// "What is a balance sheet?" asks what it means, "what is our balance?" how much it is.
  private var defines: Bool {
    guard let first = said.first,
      let what = said.phrase(W.phrases("what is, what s, whats, what are, شنو, وش, ايش, ما هو, ما هي"), at: first)
    else { return false }
    if ["a", "an"].contains(said.word(what.upperBound)) { return true }
    let own = W.set(
      "our, my, the, we, i, us, me, waiting, awaiting, عندنا, عندي, لنا, لدينا, علينا, شركتنا, الشركة, رصيدنا, "
        + "مبيعاتنا, موافقتي, ينتظر, تنتظر, بانتظار")
    if said.words.contains(where: { own.contains($0) }) || said.says(W.late) { return false }
    if said.says(W.phrases("bank balance, cash balance, رصيد البنك")) { return false }
    // "What is low on stock" asks for the list.
    if let page = said.thing()?.thing.page, state(for: page) != nil || page.contains("?") { return false }
    var rest = said
    return takeTime(&rest) == .none
  }

  /// A figure of the company or of one client, when all that was said is about it.
  private func figure(asked: Bool = false) -> AssistantCommand? {
    if let lead, said.isOne(lead, of: W.sendVerbs) || W.channels.contains(said.words[lead]) { return nil }
    var sentence = said
    let time = takeTime(&sentence)
    let thing = said.thing()

    // Who is on leave today; one's own days are on the leave page.
    let leave = "/payroll/leave"
    if said.says(W.leaveSaid) || thing?.thing.page == leave {
      let who = someone([.employee])
      var rest = said
      who?.words.forEach { rest.take($0) }
      let people = W.everyone.union(W.set("employee, employees, staff, worker, workers, موظف, موظفين, الموظفين"))
      let words = W.leftSaid.union(people).union(W.createVerbs).union(W.set("days, day, يوم, ايام"))
      let over = leftovers(rest, [W.leaveSaid], things: [leave], words: words)
      if said.says(W.leaveSaid) {
        return over.isEmpty ? time == .none || time == .today ? .figure(.leave) : .open(page: leave) : nil
      }
      if who != nil, over.isEmpty { return .open(page: leave) }
      if said.has(W.leftSaid), let first = over.first, let last = over.last, last - first == over.count - 1,
        over.count <= 3
      {
        return .open(page: leave)
      }
      return over.isEmpty && asked && !defines ? (counts ? .figure(.leave) : .open(page: leave)) : nil
    }

    if let one = oneContact(asked: asked) { return one }
    if let name = whoOwes() { return .balance(name: name) }
    if let theirs = theirBalance(asked: asked) { return theirs }

    let invoices: Set<String> = ["/invoices", "/clients", "/payments"]
    let bills: Set<String> = ["/bills", "/vendors", "/payments-made"]
    if said.says(W.late) {
      let around = [W.late, W.much, W.owedSaid, W.weOweSaid, W.newestFirst]
      let page = thing?.thing.page ?? "/invoices"
      guard covers(said, around, things: invoices.union(bills).union([page]), words: W.everyone.union(W.dueWords))
      else { return nil }
      // Asked for the money, or only for what is late: the sum; else its list.
      let sum = said.says(W.phrases("how much, total, كم, شكثر, مجموع, اجمالي")) && !counts
      let what = thing == nil && said.says(W.phrases("what s, whats, what is, شنو"))
      if page == "tasks" { return asked ? .figure(.tasks) : .open(page: page) }
      if bills.contains(page) { return .open(page: "/bills?status=overdue") }
      if invoices.contains(page) {
        return (sum || what) && time != .other ? .figure(.overdue) : .open(page: "/invoices?status=overdue")
      }
      return asked ? .open(page: page + status("overdue", for: page)) : nil
    }
    if defines { return nil }
    if said.says(W.owedSaid),
      covers(
        said, [W.much, W.owedSaid], things: invoices,
        words: W.clientWords.union(W.everyone).union(["most", "اكثر", "اكثرهم", "شي"]))
    {
      return time == .other ? .open(page: "/invoices?status=unpaid") : .figure(.owed)
    }
    if said.says(W.weOweSaid),
      covers(
        said, [W.much, W.weOweSaid], things: bills.union(["/invoices"]),
        words: W.vendorWords.union(W.everyone).union(["need", "لازم", "المفروض"]))
    {
      return time == .other ? .open(page: "/bills") : .figure(.bills)
    }
    if said.says(W.salesSaid),
      covers(said, [W.much, W.salesSaid, W.summarySaid], things: ["/invoices"], words: W.actions)
    {
      return time == .none || time == .month ? .figure(.sales) : .open(page: "/invoices")
    }
    if said.says(W.cashSaid), thing == nil || thing?.thing.page == "/banking",
      covers(said, [W.much, W.cashSaid], things: ["/banking"])
    {
      return time == .other ? .open(page: "/banking") : .figure(.cash)
    }

    // "How much profit did we make?", "profit this month": this month's is worked out; another time's is
    // on the report.
    let report = "/reports/profit-and-loss"
    let opens = lead.map { said.isOne($0, of: W.opening) } ?? false
    let sum = asked || said.says(W.much) || time == .month || said.says(W.netProfit)
    if said.says(W.profitSaid), sum, !opens,
      thing == nil || thing?.thing.page == report, covers(said, [W.much, W.profitSaid], words: W.earning)
    {
      return time == .none || time == .month ? .figure(.profit) : .open(page: report)
    }
    // "How much did we spend this month?"
    if said.says(W.spentSaid), said.says(W.much), !counts, !opens, thing == nil || thing?.thing.page == "/expenses",
      covers(said, [W.much, W.spentSaid], things: ["/expenses"])
    {
      return time == .none || time == .month ? .figure(.spent) : .open(page: "/expenses")
    }

    // "How much are my invoices", "how many employees do we have".
    guard asked, let thing, said.says(W.phrases("how much, how many, number of, total, كم, شكثر, عدد, مجموع, اجمالي"))
    else { return nil }
    let page = thing.thing.page
    let state = self.state(for: page)
    guard covers(said, [W.much, state?.words ?? [], W.newestFirst], things: [page], words: W.newWords.union(W.actions))
    else { return nil }
    let list = AssistantCommand.open(page: page + (state.map { "?status=\($0.state)" } ?? ""))
    if page == "tasks" { return .figure(.tasks) }
    if counts { return list }
    let unpaid = state == nil || state?.state == "unpaid"
    switch page {
    case "/bills": return unpaid && time != .other ? .figure(.bills) : list
    case "/invoices":
      if state == nil, time == .month { return .figure(.sales) }
      return unpaid && time != .other ? .figure(.owed) : list
    case "/banking": return time == .other ? list : .figure(.cash)
    default: return list
    }
  }

  /// One client or vendor named: what is open with them, or their page.
  private func oneContact(asked: Bool) -> AssistantCommand? {
    // The words that are about the question, not part of a name.
    var words = said
    let groups = [
      W.much, W.balanceSaid, W.owedSaid, W.weOweSaid, W.salesSaid, W.cashSaid, W.summarySaid, W.late, W.paySaid,
      W.phrases("not, no, ما, لا, بعد"),
    ]
    for group in groups { words.take(all: group) }
    words.takeThings()
    _ = takeTime(&words)
    let left = words.left.filter { !W.quiet.contains(words.words[$0]) && !W.lastSaid.contains(words.words[$0]) }
    // "How much do we owe Kuwait Paint": the vendor of that name, not the client.
    // "كم على", "to pay", "company owes" are said of a client too.
    let unsure: Set<[String]> = [["to", "pay"], ["كم", "علي"], ["company", "owe"], ["company", "owes"]]
    let ours = said.says(W.weOweSaid.filter { !unsure.contains($0) })
      || (said.says([["to", "pay"]]) && said.words.contains { W.weWords.contains($0) })
    let first: Set<AssistantName.Kind>? = ours ? [.vendor] : said.says(W.owedSaid) ? [.customer] : nil
    guard let who = first.flatMap({ someone($0, among: left) }) ?? someone([.customer, .vendor], among: left) else {
      // Someone of the staff: their own page has it.
      guard asked, let who = someone([.employee], among: left), let one = who.only else { return nil }
      var rest = said
      who.words.forEach { rest.take($0) }
      return covers(rest, [W.much, W.balanceSaid], anyThing: true) ? .find(one.name) : nil
    }
    var rest = said
    who.words.forEach { rest.take($0) }
    let name = who.only?.name ?? text(who.words)
    // "When did Blue Harbour last pay?", "Sandline's last payment": told with what they still owe.
    let payment = rest.says(W.paySaid) || rest.things().contains { $0.thing.page == "/payments" }
    if said.has(W.lastSaid), numbers.isEmpty, payment,
      covers(rest, [W.much, W.paySaid], things: ["/payments"], words: W.lastSaid.union(W.set("when, time, متى, مرة")))
    {
      return .balance(name: name)
    }
    let sales = said.says(W.salesSaid) || said.has(W.lastSaid)
    if sales {
      return covers(rest, [W.much, W.salesSaid], anyThing: true, words: W.lastSaid.union(W.actions)) ? .find(name) : nil
    }
    if rest.says(W.summarySaid), covers(rest, [W.summarySaid], anyThing: true) { return .find(name) }
    // "Did Sandline pay?": what is still open with them says.
    let paid = asked && rest.says(W.paySaid) && !rest.says(W.much) && numbers.isEmpty
    let owes = rest.says(W.balanceSaid) || rest.says(W.owedSaid) || rest.says(W.weOweSaid) || rest.says(W.late)
    if paid || owes {
      let around =
        [W.much, W.owedSaid, W.weOweSaid, W.balanceSaid, W.late] + (paid ? [W.paySaid, W.questionWords] : [])
      let documents: Set<String> = ["/invoices", "/bills", "/clients", "/vendors", "/payments"]
      if covers(rest, around, things: documents, words: W.set("yet, لا, ولا, بعد, للحين")) {
        return .balance(name: name)
      }
      return nil
    }
    guard asked, !rest.things().isEmpty else { return nil }
    let states = W.states.flatMap(\.words)
    return covers(rest, [W.much, states], anyThing: true, words: W.actions) ? .find(name) : nil
  }

  /// "What do they owe?", "كم عليه", "did this client pay?": said of the client on the screen.
  private func theirBalance(asked: Bool) -> AssistantCommand? {
    let contacts = W.clientWords.union(W.vendorWords)
    let pointed = said.left.contains { index in
      let word = said.words[index]
      if W.pointingSomeone.contains(word) || W.theyDid.contains(word) { return true }
      guard said.points(at: index) else { return false }
      // "This client", "هالعميل".
      return contacts.contains(said.word(index + 1)) || AssistantSentence.pointed(word).map(contacts.contains) == true
    }
    guard pointed else { return nil }
    let paid = asked && (said.says(W.paySaid) || said.has(W.theyDid)) && !said.says(W.much) && numbers.isEmpty
    let owes = said.says(W.balanceSaid) || said.says(W.owedSaid) || said.says(W.weOweSaid)
    guard paid || owes else { return nil }
    let around =
      [W.much, W.owedSaid, W.weOweSaid, W.balanceSaid, W.late] + (paid ? [W.paySaid, W.questionWords] : [])
    let documents: Set<String> = ["/invoices", "/bills", "/clients", "/vendors", "/payments"]
    let words = W.pointing.union(W.theyDid).union(W.set("yet, لا, ولا, بعد, للحين"))
    return covers(said, around, things: documents, words: words) ? .balance(name: "") : nil
  }

  /// "How much does Mark Trading owe us?": the name said, though nobody knows it.
  private func whoOwes() -> String? {
    guard let owe = said.place(of: W.set("owe")),
      let does = said.left.last(where: { $0 < owe && ["does", "do"].contains(said.words[$0]) })
    else { return nil }
    let who = said.left.filter { $0 > does && $0 < owe }
    let nobody = W.clientWords.union(W.vendorWords).union(W.everyone).union(W.quiet)
    guard !who.isEmpty, who.count <= 5, !who.contains(where: { nobody.contains(said.words[$0]) }) else { return nil }
    var rest = said
    who.forEach { rest.take($0) }
    return covers(rest, [W.much, W.balanceSaid, W.owedSaid]) ? text(who) : nil
  }

  /// "Which bills are unpaid?", "do we have cheques this week?": the list says.
  private func askedList() -> AssistantCommand? {
    guard !defines, let thing = said.thing() else { return nil }
    var rest = said
    rest.take(thing.range)
    let page = thing.thing.page
    let state = self.state(for: page)
    let asked = W.phrases("are there, is there, which, what, شنو, هل, منو") + W.anything
    let around = [asked, state?.words ?? [], W.newestFirst]
    guard covers(rest, around, words: W.newWords.union(W.actions).union(W.listWords)) else { return nil }
    if page == "tasks" { return .figure(.tasks) }
    return .open(page: page + (state.map { "?status=\($0.state)" } ?? week(page)))
  }

  /// The state said, of those the page's list can be opened on.
  private func state(for page: String) -> (state: String, words: [[String]])? {
    let allowed = W.listStates[page] ?? []
    return W.states.first { allowed.contains($0.state) && said.says($0.words) }
  }

  private func status(_ state: String, for page: String) -> String {
    W.listStates[page]?.contains(state) == true ? "?status=\(state)" : ""
  }

  private func week(_ page: String) -> String { page == "/cheques" && said.says(W.weekSaid) ? "?filter=week" : "" }

  /// A contact's number or address: it is on their own page.
  private func contactDetails() -> AssistantCommand? {
    guard let detail = said.place(of: W.contactSaid), !said.has(W.sendVerbs), document() == nil else { return nil }
    let word = said.words[detail.lowerBound]
    let of = ["of", "for", "address", "number"].contains(said.word(detail.upperBound))
    // "Email Blue Harbour" and "invoice 107 by email" send.
    if detail.lowerBound == lead, detail.count == 1, W.channels.contains(word), !of { return nil }
    if ["by", "via", "on", "through", "and", "على", "علي", "عبر"].contains(said.word(detail.lowerBound - 1)) {
      return nil
    }
    var rest = said
    rest.take(detail)
    guard let who = someone([.customer, .vendor, .employee], among: rest.left) else {
      // Someone nobody knows: only when they were looked for.
      guard let lead, said.isOne(lead, of: W.findVerbs) else { return nil }
      rest.take(lead)
      let name = rest.trimmed(W.filler)
      return name.isEmpty || name.count > 4 ? nil : .find(text(name))
    }
    who.words.forEach { rest.take($0) }
    return covers(rest, [W.much, W.contactSaid, W.whereIs], words: W.findVerbs)
      ? .find(who.only?.name ?? text(who.words)) : nil
  }

  // MARK: The day

  /// Asked about the day, or what to do, and about nothing else.
  private func day() -> AssistantCommand? {
    for (phrases, answer) in [(W.nextSaid, AssistantCommand.next), (W.reportSaid, .report)] {
      var rest = said
      guard rest.says(phrases) else { continue }
      rest.take(all: phrases)
      if rest.left.allSatisfy({ W.dayFiller.contains(rest.words[$0]) }) { return answer }
    }
    return nil
  }

  // MARK: What is done with a record

  /// Only words understood stand before it: a name, a record, a day.
  func stands(_ index: Int) -> Bool {
    var before = said
    before.takeThings()
    var left = before.left.filter { $0 < index && !said.isOnly($0, in: W.filler) && !W.days.contains(said.words[$0]) }
    let counted = numbers.flatMap { Array($0.range) }
    left.removeAll {
      counted.contains($0) || W.showVerbs.contains(said.words[$0]) || W.sendVerbs.contains(said.words[$0])
    }
    if left.isEmpty { return true }
    guard let who = someone([.customer, .vendor, .employee], among: left) else { return false }
    return Set(left).isSubset(of: who.words)
  }

  /// "Send a reminder to Blue Harbour", "remind late clients to pay".
  private mutating func remind() -> AssistantCommand? {
    var rest = said
    let creates = said.place(of: W.createVerbs)
    if let noun = said.place(of: W.reminders) {
      rest.take(all: W.reminders)
      // "Set a reminder to call the bank" is a task.
      let next = said.word(noun.upperBound)
      let named = next.isEmpty || next.hasPrefix("ل") || W.forWords.contains(next) || W.toWords.contains(next)
      let sets = lead.map { said.isOne($0, of: W.taskVerbs) } == true && !said.words[noun].contains("payment")
      let task = ["to", "ان"].contains(next) || (sets && !named)
      // "Set a reminder to pay the rent": something to do, not someone who is late.
      let does = sets && next == "to" && said.isOne(noun.upperBound + 1, of: W.commands.union(W.payVerbs))
      if task, someone([.customer]) == nil, does || lateWords(after: noun.upperBound) == false {
        rest = said
        rest.take(0..<noun.upperBound)
        said = rest
        return .create(self.task())
      }
    } else {
      guard let verb = said.place(of: W.remindVerbs.union(W.chaseVerbs)), creates.map({ $0 > verb }) ?? true,
        stands(verb)
      else { return nil }
      if W.chaseVerbs.contains(said.words[verb]) {
        let after = said.left.filter { $0 > verb }
        guard someone([.customer], among: after) != nil || document() != nil || lateWords(after: verb + 1) else {
          return nil
        }
      }
      rest.take(verb)
    }
    rest.take(W.sendVerbs)
    rest.take(W.taskVerbs)
    rest.take(W.showVerbs)
    let whatsapp = takeWhatsapp(&rest)
    for each in rest.things() where ["/invoices", "/payments", "/clients"].contains(each.thing.page) {
      rest.take(each.range)
    }
    let around = W.filler.union(W.lateSaid)
    let left = rest.trimmed(around)
    let who = someone([.customer], among: left)
    let others = left.filter { index in
      who?.words.contains(index) != true && !around.contains(said.words[index])
        && !said.words[index].contains(where: \.isNumber)
    }
    // "Remind Sami about the keys": no invoice is waiting for that.
    if who != nil
      ? !others.isEmpty
      : others.count > 4
        || said.left.contains(where: {
          ["about", "to", "that", "عن", "ان"].contains(said.words[$0]) && $0 > (others.first ?? .max)
        })
    {
      return .ask
    }
    return .record(text(left), whatsapp && !left.isEmpty ? .whatsapp : .remind)
  }

  private func lateWords(after index: Int) -> Bool {
    said.left.contains {
      $0 >= index && W.lateSaid.contains(said.words[$0]) && !["who", "them", "their"].contains(said.words[$0])
    }
  }

  private func takeWhatsapp(_ rest: inout AssistantSentence) -> Bool {
    guard let place = rest.place(of: W.whatsapp) else { return false }
    rest.take(place)
    return true
  }

  /// Never done here: the record is found, and the person deletes it there.
  private func delete() -> AssistantCommand? {
    guard let verb = said.place(of: W.deleteVerbs.union(W.cancelVerbs)) else { return nil }
    if let creates = said.place(of: W.createVerbs), creates < verb { return nil }
    guard stands(verb) else { return nil }
    // "Remove the discount from invoice 107" changes it.
    if let change = change() { return change }
    let thing = said.thing()
    var rest = said
    rest.take(verb)
    if let thing { rest.take(thing.range) }
    if W.cancelVerbs.contains(said.words[verb]), thing == nil, document() == nil,
      someone([.customer, .vendor, .employee]) == nil
    {
      return .ask
    }
    takeAmounts(&rest)
    let vague = W.lastSaid.union(W.allOfIt)
    for index in rest.left where vague.contains(rest.words[index]) { rest.take(index) }
    return .record(text(rest.trimmed(W.filler)), .delete)
  }

  private func takeAmounts(_ rest: inout AssistantSentence) {
    for number in numbers where number.money { rest.take(number.range) }
  }

  /// Something done to a record that exists ("add 50 KD to invoice 107"): the person does it there.
  func change() -> AssistantCommand? {
    guard let document = document(), !document.kind.isEmpty else { return nil }
    let into = W.set("to, on, in, into, from, على, في, من, الى")
    let start = document.range.lowerBound
    let before = said.word(start - 1) == "the" ? said.word(start - 2) : said.word(start - 1)
    guard into.contains(before) || (start > 0 && said.words[start].hasPrefix("ل")) else { return nil }
    // A payment, a task or an expense may be for it.
    let own = ["payment_in", "payment_out", "expense", "task", "credit"]
    if let first = said.things(creating: true).first, own.contains(first.thing.create ?? "") { return nil }
    return .find(document.text)
  }

  /// "Print invoice 107", "approve bill 4521": done on its own page.
  private func unable() -> AssistantCommand? {
    guard let lead, said.isOne(lead, of: W.otherVerbs) else { return nil }
    if let who = someone([.customer, .vendor, .employee]), who.words.contains(lead) { return nil }
    guard let document = document() else { return .ask }
    return .find(document.text)
  }

  /// "Convert quote 12 to an invoice", "make an invoice from quote 12", "حول عرض السعر الى فاتورة": done by
  /// the person on the quote's own page, which is found by its number or its client.
  private func converts() -> AssistantCommand? {
    guard let lead else { return nil }
    let turns = said.isOne(lead, of: W.convertVerbs)
    guard turns || said.isOne(lead, of: W.makeFromVerbs) else { return nil }
    let things = said.things(creating: true)
    let invoice = things.first { $0.thing.create == "invoice" }
    let named = things.first { $0.thing.create == "quote" }
    guard invoice?.many != true, named?.many != true,
      things.count == (invoice == nil ? 0 : 1) + (named == nil ? 0 : 1)
    else { return nil }
    // "حول العرض الى فاتورة": a quote is called so for short.
    let short = said.left.first { index in
      said.bare[index] == "عرض" || AssistantSentence.pointed(said.words[index]) == "عرض"
    }
    let quote = named?.range ?? short.map { $0..<($0 + 1) }
    var paper = document()
    // "العرض ١٢": its number.
    var numbered = quote?.upperBound ?? 0
    while W.numberWords.contains(said.word(numbered)) { numbered += 1 }
    if paper == nil, named == nil, quote != nil,
      let number = numbers.first(where: { $0.range.lowerBound == numbered }), number.range.count == 1,
      !number.money
    {
      paper = Document(
        text: said.text(Array(number.range), plain: true), kind: "quote",
        range: (quote?.upperBound ?? number.range.lowerBound)..<number.range.upperBound)
    }
    if let paper, paper.kind == "invoice" || paper.range.lowerBound < (quote?.lowerBound ?? 0) { return nil }
    // Which way: "the quote into an invoice", "an invoice from the quote".
    let into = W.set("to, into, as, الى")
    let from = W.set("from, of, out, من")
    if let invoice {
      let start = invoice.range.lowerBound
      let before = said.left.last { $0 < start && !["a", "an", "the"].contains(said.words[$0]) }
      // "حولها فاتورة": said of the quote on the screen.
      let it = before == lead && said.points(at: lead)
      let to = before.map { into.contains(said.words[$0]) } == true
      // "حول العرض ١٢ فاتورة": the quote or its number, then what it becomes.
      let arabic = !said.words[start].utf8.allSatisfy { $0 < 0x80 }
      let after = before.map { index in paper?.range.contains(index) == true || quote?.contains(index) == true } == true
      let joined = to || said.words[start].hasPrefix("ل") || it || (arabic && after)
      if let quote {
        let between = said.left.filter { $0 >= invoice.range.upperBound && $0 < quote.lowerBound }
        let made = quote.lowerBound > start && between.contains { from.contains(said.words[$0]) }
        let turned = quote.lowerBound < start && joined
        // "Make quote 12 into an invoice", "make this quote an invoice". Not "a quote and an invoice".
        let into = before.map { said.words[$0] == "into" } == true
        let one = ["a", "an"].contains(said.word(start - 1)) && before == start - 2 && after && said.points(at: quote.lowerBound - 1)
        guard turns ? made || turned : made || (turned && into) || one else { return nil }
      } else if turns {
        // "Convert it to an invoice": the quote on the screen.
        guard joined else { return nil }
      } else {
        // "Make it an invoice", "سويها فاتورة": the quote on the screen. "Make them an invoice" is a new one.
        let word = before.map { said.words[$0] } ?? ""
        let thing = before.map { $0 != lead && $0 < start - 1 } == true && ["it", "this", "that"].contains(word)
        let written = before == lead && ["ها", "ه"].contains { ending in
          word.hasSuffix(ending) && W.makeFromVerbs.contains(String(word.dropLast(ending.count)))
        }
        guard thing || written else { return nil }
      }
    } else {
      // "Convert quote 12": into what is chosen on the quote's page. "Change quote 12" edits it.
      guard said.isOne(lead, of: ["convert", "حول"]), quote != nil else { return nil }
    }
    var rest = said
    rest.take(lead)
    if let invoice { rest.take(invoice.range) }
    if let quote { rest.take(quote) }
    if let paper { rest.take(paper.range) }
    let around = W.filler.union(into).union(from).union(W.lastSaid)
    let left = rest.left.filter { !said.isOnly($0, in: around) }
    let who = someone([.customer], among: left)
    guard left.isEmpty || who.map({ Set(left).isSubset(of: $0.words) }) == true else { return nil }
    return .record(paper?.text ?? text(left), .convert)
  }

  /// "Send Blue Harbour their statement", "ارسل كشف حساب مقهى الميناء": what is open with them is told, and
  /// their statement is one tap from there.
  private func statement() -> AssistantCommand? {
    guard let lead, said.isOne(lead, of: W.sendVerbs) || W.channels.contains(said.words[lead]),
      let place = said.place(of: W.statementSaid)
    else { return nil }
    var rest = said
    rest.take(place)
    rest.take(W.sendVerbs)
    rest.take(W.channels)
    _ = takeWhatsapp(&rest)
    let around = W.filler.union(["account", "copy", "pdf", "via", "through", "عبر"])
    let left = rest.left.filter { !said.isOnly($0, in: around) }
    // "Send them their statement": the client on the screen.
    guard !left.isEmpty else { return said.points ? .balance(name: "") : nil }
    guard let who = someone([.customer, .vendor], among: left), Set(left).isSubset(of: who.words) else { return nil }
    return .balance(name: who.only?.name ?? text(who.words))
  }

  // MARK: Papers

  /// "When does the trade licence expire?", "اقامة سامي متى تنتهي", "what is expiring": the papers kept
  /// under Compliance that the words name, or all of them.
  private func papers() -> AssistantCommand? {
    var rest = said
    var expires = false
    // "صلاحية" is a permission too: alone, it is an expiry only when said of a paper.
    var valid = false
    for index in said.left
    where W.expirySaid.contains(said.words[index])
      || SpokenWords.variants(said.words[index]).contains(where: W.expirySaid.contains)
    {
      rest.take(index)
      if SpokenWords.variants(said.words[index]).contains(where: W.validity.contains) {
        valid = true
      } else {
        expires = true
      }
    }
    if rest.says(W.expiryPhrases) {
      rest.take(all: W.expiryPhrases)
      expires = true
    }
    let forms = said.words.indices.map { rest.used[$0] ? [] : AssistantPapers.forms(said.words[$0]) }
    let named = AssistantPapers.places(forms)
    if !named.isEmpty {
      for index in rest.left where W.runsOut.contains(said.words[index]) {
        rest.take(index)
        expires = true
      }
    }
    if valid, !named.isEmpty || rest.things().contains(where: { $0.thing.page.hasPrefix("/compliance") }) { expires = true }
    guard expires || !named.isEmpty else { return nil }
    // Where it is renewed is explained, and "open…" asks for the page.
    if said.says(W.whereIs) { return nil }
    if let lead, said.isOne(lead, of: W.opening.union(["go", "روح"])) { return nil }
    // Another list has its own states: "expired quotes".
    let pages: Set<String> = ["/compliance/documents", "/compliance/vehicles", "/compliance", "/employees"]
    let things = rest.things()
    guard things.allSatisfy({ pages.contains($0.thing.page) }) else { return nil }
    for each in things { rest.take(each.range) }
    for each in named { rest.take(each.range) }
    rest.take(all: W.anything)
    _ = takeTime(&rest)
    // "Within 30 days."
    for number in numbers where W.measures.contains(said.word(number.range.upperBound)) {
      rest.take(number.range.lowerBound..<(number.range.upperBound + 1))
    }
    let quiet = W.quiet.union(W.filler).union(W.aroundPapers)
    let left = rest.left.filter { index in
      if rest.raw[index] == "علي" { return true }
      return !quiet.contains(rest.words[index]) && !quiet.contains(rest.bare[index])
        && !rest.isOne(index, of: W.showVerbs)
    }
    if !left.isEmpty {
      let who = someone(expires ? [.customer, .vendor, .employee] : [.employee], among: left)
      let known = who.map { Set(left).isSubset(of: $0.words) } == true
      guard known || (expires && !named.isEmpty && isOwner(left, of: named.map(\.range))) else { return nil }
    } else if !expires {
      // "Passport", "the licence": said alone, nothing is asked of it.
      return nil
    }
    let kept = (named.flatMap { Array($0.range) } + left).sorted()
    return .papers(said.text(kept, plain: true))
  }

  /// Someone nobody knows, said as whose a paper is: "Ahmed's passport", "passport of Ahmed", "اقامة احمد".
  private func isOwner(_ words: [Int], of papers: [Range<Int>]) -> Bool {
    guard let first = words.first, let last = words.last, words.count <= 3, last - first == words.count - 1,
      !words.contains(where: { W.aroundNames(said.words[$0]) })
    else { return false }
    let possessive = said.word(last + 1) == "s" && said.raw[last + 1].isEmpty
    let after = ["of", "for", "حق", "مال"].contains(said.word(first - 1))
    let arabic = !said.words[first].utf8.allSatisfy { $0 < 0x80 }
    return possessive || after || (arabic && papers.contains { $0.upperBound == first })
  }

  /// "Pay salaries", "run payroll": the page where it is done.
  private func payroll() -> AssistantCommand? {
    guard let lead, said.isOne(lead, of: W.set("pay, run, process, start, do, prepare, ادفع, سو, سوي, جهز, اصرف"))
    else { return nil }
    guard let thing = said.thing(), thing.thing.page == "/payroll" else { return nil }
    var rest = said
    rest.take(lead)
    return covers(rest, things: ["/payroll"], words: W.set("new, جديد, جديدة")) ? .open(page: "/payroll") : nil
  }

  // MARK: Sending

  /// "Send invoice 107", "email Sandline": only an invoice, or a quote by its number, can be sent.
  private func send() -> AssistantCommand? {
    var rest = said
    let sends = said.place(of: W.sendVerbs)
    let channel = said.left.first { index in
      guard
        W.channels.contains(said.words[index]) || W.channels.contains(said.bare[index])
          || W.channels.contains(SpokenWords.bare(said.words[index]))
      else { return false }
      let before = said.word(index - 1)
      // "His email" asks for it; "email him" sends.
      if sends == nil, ["his", "her", "their", "its"].contains(before) { return false }
      return index == lead || sends != nil || ["by", "via", "on", "through", "and", "علي", "عبر", "ب"].contains(before)
        || said.words[index].hasPrefix("بال") || self.document() != nil
    }
    guard sends != nil || channel != nil, stands(sends ?? channel ?? 0) || self.document() != nil else { return nil }
    // Nothing is sent another day.
    if said.says(W.phrases("tomorrow, next week, باجر, بكرة")) || W.weekdays.contains(where: { said.says($0.words) }) {
      return .ask
    }
    let whatsapp = takeWhatsapp(&rest)
    let thing = said.thing()
    let document = self.document()
    rest.take(W.sendVerbs)
    rest.take(W.channels)
    rest.take(W.showVerbs)
    if let thing { rest.take(thing.range) }
    takeAmounts(&rest)
    for index in rest.left where W.lastSaid.contains(rest.words[index]) { rest.take(index) }
    let left = rest.trimmed(W.filler)
    let action: AssistantRecordAction = whatsapp ? .whatsapp : .send
    guard !left.isEmpty else {
      // "Send it", "ارسلها", "send this quote": the one on the screen, which the app knows.
      let sent = thing == nil || ["invoice", "quote"].contains(thing?.thing.create ?? "")
      return sent && said.points ? .record("", action) : .ask
    }
    let who = someone([.customer], among: left)
    switch thing?.thing.create {
    case nil where thing == nil, "invoice":
      break
    case "quote" where document != nil:
      break
    default:
      // Another paper is sent from its own page.
      if let document { return .find(document.text) }
      return (who?.only).map { .find($0.name) } ?? .ask
    }
    let others = left.filter { index in
      who?.words.contains(index) != true && !said.isOnly(index, in: W.filler)
        && !said.words[index].contains(where: \.isNumber)
        && !["copy", "pdf", "نسخه"].contains(said.words[index])
    }
    let known = who != nil || document != nil || left.contains { said.words[$0].contains(where: \.isNumber) }
    if thing == nil ? !known || !others.isEmpty : others.count > 4 { return .ask }
    return .record(text(left), action)
  }

  // MARK: Pages and records

  /// "Show overdue invoices", "open payroll", "find Blue Harbour", "Blue Harbour's invoices".
  private mutating func look() -> AssistantCommand {
    let place = said.place(of: W.whereIs)
    let list = said.place(of: W.phrases("a list of, list of, قائمة"))
    let first = lead
    let finds = place != nil || first.map { said.isOne($0, of: W.findVerbs) } == true
    let gives = first.map { said.isOne($0, of: W.giving) } == true
    let shows = finds || wants || list != nil || first.map { said.isOne($0, of: W.showVerbs) } == true
    if let place { said.take(place) }
    if let list {
      said.take(list)
      said.take(W.createVerbs)
    }
    // The verbs at the start ("go to", "take me to"), and "invoices list".
    while let index = lead, said.isOne(index, of: W.showVerbs.union(W.findVerbs)) { said.take(index) }
    guard !said.isEmpty else { return .ask }
    if let document = document() { return .find(document.text) }

    let ends = W.filler.union(W.days)
    // "تقرير الأرباح": which report.
    let named = said.things()
    if named.count > 1, let report = named.first, report.thing.page == "/reports" { said.take(report.range) }
    guard let thing = said.thing() else {
      let rest = said.trimmed(ends)
      if let state = state(for: "/invoices"), covers(said, [state.words]), shows || said.words.count <= 3 {
        return .open(page: "/invoices?status=\(state.state)")
      }
      guard !rest.isEmpty else { return .ask }
      if finds, rest.count <= 6 { return .find(text(rest)) }
      // "215", "250 KD".
      let numbered = rest.contains { said.words[$0].contains(where: \.isNumber) }
      if numbered,
        rest.allSatisfy({ said.words[$0].contains(where: \.isNumber) || AssistantNumbers.isCurrency(said.words[$0]) })
      {
        return .find(text(rest))
      }
      if let who = someone([.customer, .vendor, .employee], among: rest), Set(rest).isSubset(of: who.words) {
        return .find(text(rest))
      }
      let one = ["a", "an", "some"].contains(said.first.map { said.words[$0] } ?? "")
      return shows && !gives && !one && rest.count <= 4 ? .find(text(rest)) : .ask
    }

    var page = thing.thing.page
    let one = ["a", "an"].contains(said.word(thing.range.lowerBound - 1))
    said.take(thing.range)
    if page.hasPrefix("/reports") { said.take(all: W.phrases("report, reports, تقرير, تقارير")) }
    if let state = state(for: page) {
      said.take(first: state.words)
      page += "?status=\(state.state)"
    } else if page == "/clients", said.says(W.late) {
      page = "/invoices?status=overdue"
      said.take(first: W.late)
    } else if page == "tasks" {
      said.take(all: W.late)
    }
    page += week(page)
    said.take(W.newWords)
    for index in said.left where W.listWords.contains(said.words[index]) { said.take(index) }
    // A list isn't opened on a sum or a day: it is opened as it is.
    let sums = numbers.filter(\.money)
    let compares = said.has(W.comparing)
    if compares { said.take(W.comparing) }
    sums.forEach { said.take($0.range) }
    var rest = said
    _ = takeTime(&rest)
    let left = rest.trimmed(ends)
    if left.isEmpty {
      if let sum = sums.first, !compares { return .find(text(Array(sum.range))) }
      return .open(page: page)
    }
    if let who = someone([.customer, .vendor, .employee], among: left) {
      let others = left.filter { !who.words.contains($0) && !said.isOnly($0, in: W.filler) }
      return shows || others.isEmpty ? .find(text(who.words)) : .ask
    }
    if left.allSatisfy({ said.words[$0].contains(where: \.isNumber) }) { return .find(text(left)) }
    // "Show Alpha's invoices": looked for, though nobody knows them.
    return shows && !gives && !one && left.count <= 4 ? .find(text(left)) : .ask
  }

  /// Words to look for, as they were said.
  func text(_ indices: [Int]) -> String {
    let written = said.text(indices, plain: true)
    guard let first = indices.first, someone([.customer, .vendor, .employee], among: indices) != nil else {
      return written
    }
    // "لبلو هاربر": without the "to" written on it.
    return AssistantReading.withoutTo(written, said.words[first])
  }
}

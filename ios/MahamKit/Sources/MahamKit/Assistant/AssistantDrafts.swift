import Foundation

// New records: asked for in so many words ("make an invoice for…"), named with
// their amount ("invoice for Sandline 250 KD"), or told as it happened ("paid
// 20 KD for fuel"). Each word goes where it is right, or stays in the note.

extension AssistantReading {
  mutating func newRecord() -> AssistantCommand? {
    if let change = change(), said.has(W.createVerbs) { return change }
    return told() ?? asked()
  }

  // MARK: Tasks

  /// "Remind me to call the bank tomorrow": a task.
  mutating func reminder() -> AssistantDraft? {
    guard let place = said.place(of: W.remindSelf) else { return nil }
    let before = said.left.filter { $0 < place.lowerBound }
    guard before.allSatisfy({ W.days.contains(said.words[$0]) || said.isOnly($0, in: W.filler) }) else { return nil }
    said.take(place)
    return task()
  }

  /// "New task: pay the rent", "add call the bank to my tasks".
  mutating func newTask() -> AssistantDraft? {
    guard let named = said.things().first(where: { $0.thing.create == "task" }) else { return nil }
    let before = said.left.filter { $0 < named.range.lowerBound }
    let after = said.left.filter { $0 >= named.range.upperBound }
    let creates = before.first { said.isOne($0, of: W.taskVerbs) }
    // Only what asks for one stands before it: the rest is its title, as said.
    let plain = before.allSatisfy { said.isOne($0, of: W.taskVerbs) || said.isOnly($0, in: W.filler) }
    if plain {
      let states = said.says(W.late) || said.says(W.weekSaid) || said.says(W.now) && after.count <= 1
      if creates == nil {
        // "Task make a new price list", but not "task list" nor "task 12".
        guard !named.many, !wants, let next = after.first, !states, said.words[next] != "list",
          !said.words[next].contains(where: \.isNumber)
        else { return nil }
      } else if named.many, after.isEmpty || states {
        return nil
      }
      said.take(0..<named.range.upperBound)
      if let next = said.first, said.isOne(next, of: W.newWords.union(["list"])) { said.take(next) }
      return task()
    }
    // "Add call the bank to my tasks."
    guard let creates, creates == lead,
      after.allSatisfy({ said.isOnly($0, in: W.filler) || W.days.contains(said.words[$0]) })
    else { return nil }
    let joins = said.left.last {
      $0 < named.range.lowerBound && ["to", "as", "in", "on", "الى", "في"].contains(said.words[$0])
    }
    let between = joins.map { join in said.left.filter { $0 > join && $0 < named.range.lowerBound } } ?? []
    let attached = said.words[named.range.lowerBound].hasPrefix("ل")
    guard joins != nil || attached,
      between.allSatisfy({ said.isOnly($0, in: W.filler) || said.isOne($0, of: W.newWords) })
    else { return nil }
    said.take(creates)
    said.take((joins ?? named.range.lowerBound)..<named.range.upperBound)
    return task()
  }

  mutating func task() -> AssistantDraft {
    var draft = AssistantDraft(kind: "task")
    draft.due = day()
    let around = W.set(
      "to, a, an, the, please, for, called, named, me, about, that, is, ان, اني, باسم, عنوانها, اسمها, من, فضلك, لي, عن"
    )
    draft.note = said.text(said.trimmed(around))
    return draft
  }

  /// The day said, its words taken: "tomorrow", "next week", "on Sunday".
  private mutating func day() -> String? {
    let before = said
    guard let date = date() else { return nil }
    // "By Sunday", "next Monday", "يوم الاحد": the small words before it go with it.
    if var index = said.words.indices.first(where: { said.used[$0] && !before.used[$0] }) {
      while index > 0, !said.used[index - 1], Self.beforeDays.contains(said.words[index - 1]) {
        index -= 1
        said.take(index)
      }
    }
    return date
  }

  private static let beforeDays = W.set("by, on, before, until, till, due, this, next, for, يوم, قبل, في, لين, الى")

  private mutating func date() -> String? {
    if said.take(
      first: W.phrases("the day after tomorrow, day after tomorrow, after tomorrow, بعد غد, بعد باجر, بعد بكرة"))
    {
      return ISODates.addDays(today, 2)
    }
    if said.take(first: W.phrases("tomorrow, باجر, بكرة, غدا")) { return ISODates.addDays(today, 1) }
    if said.take(first: W.phrases("next week, in a week, الاسبوع القادم, الاسبوع الجاي")) {
      return ISODates.addDays(today, 7)
    }
    for weekday in W.weekdays where said.take(first: weekday.words) {
      for ahead in 1...7 {
        let date = ISODates.addDays(today, ahead)
        if AssistantParser.weekday(date) == weekday.day { return date }
      }
    }
    if said.take(first: W.phrases("today, tonight, اليوم, الليلة")) { return today }
    return nil
  }

  // MARK: Money that moved

  private enum Flow { case none, received, paid, unclear }

  private var shows: Bool { lead.map { said.isOne($0, of: W.showVerbs.union(W.findVerbs)) } ?? false }

  /// Who paid whom: said by the verb, and by who stands before it.
  private func flow() -> Flow {
    guard let lead, !shows else { return .none }
    if said.has(["if", "because", "اذا", "لان"]) { return .none }
    if said.says(W.paidUs) { return .received }
    // "They want to pay 100": said of someone else, and nothing was paid.
    let theirs = said.left.contains { $0 < lead && W.theySaid.contains(said.words[$0]) }
    if said.isOne(lead, of: W.payVerbs) { return theirs ? .none : .paid }
    if let verb = said.place(of: W.receivedVerbs), !isNamed(before: verb) {
      let who = subject(before: verb)
      return who.isEmpty ? .received : .unclear
    }
    if let verb = said.place(of: W.paidVerbs), !isNamed(before: verb) { return payer(verb) }
    if let verb = said.place(of: W.theyPaidVerbs), !isNamed(before: verb) {
      let customer = someone([.customer])
      // Said of someone: "موعد دفع" is a date.
      guard
        subject(before: verb).allSatisfy({
          customer?.words.contains($0) == true || W.clientWords.contains(said.words[$0])
        })
      else { return .none }
      // "دفعوا ٢٥٠": they did, whoever is on the screen.
      let they = W.theyDid.contains(said.words[verb]) && someone([.customer, .vendor]) == nil
      return (customer != nil && someone([.vendor]) == nil) || said.has(W.clientWords) || they ? .received : .unclear
    }
    return .none
  }

  /// The verb tells of no payment: it is denied, or part of a name ("new client called Paid Media").
  private func isNamed(before verb: Int) -> Bool {
    // "Has not paid", "ما دفع": nothing moved.
    if W.negations.contains(said.word(verb - 1)) { return true }
    // "رابط دفع": a payment link.
    if ["رابط", "طريقه", "خطه"].contains(said.word(verb - 1)) { return true }
    // "Invoices paid": what they are like.
    let next = said.things().first { $0.range.lowerBound == verb + 1 }
    if next?.many == true, !numbers.contains(where: \.money) { return true }
    guard let thing = said.things(creating: true).first, thing.range.lowerBound < verb else { return false }
    let kind = thing.thing.create ?? ""
    if W.payments.contains(kind) || kind == "expense" { return thing.many && numbers.isEmpty }
    // "The electricity bill paid 50 KD" is paid itself; so is "Bill paid me", when it is a name.
    let between = said.left.filter { $0 >= thing.range.upperBound && $0 < verb && !said.isOnly($0, in: W.filler) }
    let counted = numbers.flatMap { Array($0.range) }
    if !between.allSatisfy({ counted.contains($0) || W.clientWords.contains(said.words[$0]) }) { return true }
    guard W.contacts.contains(kind) else { return false }
    let makes = W.createVerbs.subtracting(W.describing)
    return !W.clientWords.contains(said.words[thing.range.lowerBound])
      || said.left.contains {
        $0 < verb && ($0 < thing.range.lowerBound ? said.isOne($0, of: makes) : W.namers.contains(said.words[$0]))
      }
  }

  /// The words before a verb that may say who did it.
  private func subject(before verb: Int) -> [Int] {
    var rest = said
    for each in said.things(creating: true)
    where W.payments.contains(each.thing.create ?? "") || each.thing.create == "expense" {
      rest.take(each.range)
    }
    for method in W.methods { rest.take(all: method.words) }
    rest.giveBack(namedWords())
    let counted = numbers.flatMap { Array($0.range) }
    return rest.left.filter { index in
      index < verb && !counted.contains(index) && !said.isOnly(index, in: W.filler)
        && !W.days.contains(said.words[index])
        && !said.isOne(index, of: W.createVerbs)
        && !["money", "فلوس", "مبلغ", "company", "الشركه"].contains(said.words[index])
    }
  }

  private func payer(_ verb: Int) -> Flow {
    let bought = said.isOne(verb, of: W.boughtVerbs)
    let before = said.left.filter { $0 < verb }
    // "I think we paid Gulf Paper", "we paid Gulf Paper, I think": not for sure.
    let guessed = said.left.contains {
      W.guessing.contains(said.words[$0]) && ($0 < verb || W.weWords.contains(said.word($0 - 1)))
    }
    if guessed { return .unclear }
    if said.isOne(verb, of: W.paidByUs) { return .paid }
    let mayBeTheirs = said.isOne(verb, of: W.paidBySomeone)
    // "They paid 250": the client on the screen did. "She spent 20 on lunch" is not money in.
    if before.contains(where: { W.theySaid.contains(said.words[$0]) }) {
      return bought || !mayBeTheirs ? .unclear : .received
    }
    if let we = before.last(where: { W.weWords.contains(said.words[$0]) }) {
      // "I paid", "we have paid"; "I think Blue Harbour paid" is said of them, and not for sure.
      return someone([.customer], among: before.filter { $0 > we }) == nil ? .paid : .unclear
    }
    if said.things(creating: true).contains(where: { $0.thing.create == "expense" && $0.range.lowerBound < verb }) {
      return .paid
    }
    let who = subject(before: verb)
    guard !who.isEmpty else {
      let after = said.left.filter { $0 > verb }
      guard let customer = someone([.customer], among: after), someone([.vendor], among: after) == nil,
        let first = customer.words.first
      else { return .paid }
      // "Paid by Sandline 300 KD."
      if said.word(first - 1) == "by" { return .received }
      // "دفعت ساندلاين": Sandline paid, or was paid.
      let attached = SpokenWords.variants(said.words[first]).count > 1 && said.words[first].hasPrefix("ل")
      let arabic = !said.words[verb].utf8.allSatisfy { $0 < 0x80 }
      return arabic && mayBeTheirs && first == verb + 1 && !attached ? .unclear : .paid
    }
    if said.has(W.clientWords), who.contains(where: { W.clientWords.contains(said.words[$0]) }) {
      return bought || !mayBeTheirs ? .unclear : .received
    }
    let vendor = someone([.vendor], among: who)
    let customer = someone([.customer], among: who)
    // One contact may be both: named before "paid", they paid us.
    if let customer, vendor == nil || (customer.only != nil && customer.only?.id == vendor?.only?.id) {
      return bought || !mayBeTheirs ? .unclear : .received
    }
    // A client and a vendor share the words said ("Al Salam paid"): the person says which.
    if vendor != nil { return customer == nil ? .paid : .unclear }
    // "Rent paid 300 KD", "salaries paid": what was paid, not who.
    var rest = said
    rest.takeThings()
    let things = who.filter {
      rest.used[$0] || W.spending.contains(said.words[$0]) || W.spending.contains(said.bare[$0])
    }
    return things.isEmpty ? .unclear : .paid
  }

  /// "Received 400 from Northwind", "paid 20 KD for fuel".
  private mutating func told() -> AssistantCommand? {
    let flow = self.flow()
    switch flow {
    case .none: return nil
    case .unclear: return .ask
    case .received, .paid: break
    }
    let known = someone(flow == .received ? [.customer] : [.vendor])
    let paper = document()
    // "Sandline paid invoices 107 and 108": the second number is a paper too, never the amount, and
    // the payment is for no one of them.
    let papers = paper.flatMap { $0.kind.isEmpty ? nil : rest(of: $0) }
    if let paper, papers != nil, !sums(before: paper) { return .find(paper.text) }
    // "Sandline paid half of invoice 107": how much isn't said, and it is not all that is left.
    let part = said.left.contains { W.inPart.contains(said.words[$0]) && known?.words.contains($0) != true }
    if let paper, !paper.kind.isEmpty, part, !numbers.contains(where: \.money) { return .find(paper.text) }
    // "They paid", "دفعوا": the client on the screen did, whatever the amount.
    let they = said.left.contains { W.theySaid.contains(said.words[$0]) || W.theyDid.contains(said.words[$0]) }
    if let paper, !paper.kind.isEmpty, known == nil, !(they && flow == .received),
      !said.things(creating: true).contains(where: { W.payments.contains($0.thing.create ?? "") })
    {
      // "Pay bill 4521", "we paid invoice 107": ours to pay. "Paid invoice 107": the record says who did.
      if flow == .paid, let ours = paidByUs(paper) { return ours }
      if !numbers.contains(where: \.money) { return .find(paper.text) }
    }
    let kinds = said.things(creating: true)
    let paying = kinds.first { W.payments.contains($0.thing.create ?? "") }
    if flow == .received, let bill = billReceived(kinds) { return .create(draft("bill", bill)) }
    // "Got a new order from Golden Falcon worth 12,000 KD": what came is said, and it is not money.
    if flow == .received, let verb = said.place(of: W.receivedVerbs) {
      let end = said.left.first { index in
        index > verb && (W.fromWords.contains(said.words[index]) || numbers.contains { $0.range.contains(index) })
      }
      let got = said.left.filter { $0 > verb && $0 < (end ?? said.words.count) }
      let what = got.first { W.notMoney.contains(said.words[$0]) || W.notMoney.contains(said.bare[$0]) }
      // "Received payment for the order": money came, the order says what for.
      let money = got.filter { W.moneySaid.contains(said.words[$0]) || W.moneySaid.contains(said.bare[$0]) }
      if let what, !money.contains(where: { $0 < what || $0 == what + 1 }) { return .ask }
    }

    var draft = AssistantDraft(kind: flow == .received ? "payment_in" : "expense")
    let counted = numbers.filter { isCount($0) }
    let spends = said.left.contains { W.spending.contains(said.words[$0]) || W.spending.contains(said.bare[$0]) }
    let received = said.has(W.receivedVerbs)
    // "Pay this bill", "pay them 200", "ادفعها": to whoever is on the screen.
    let pointed = flow == .paid && paysThem
    takeVerbs()
    if let paying { said.take(paying.range) }
    if let paper, let papers { said.take(paper.range.lowerBound..<papers.upperBound) }
    takeDocuments(all: flow == .received || known != nil || pointed)
    let amount = takeAmount(draft.kind)
    draft.amount = amount.value
    draft.currency = amount.currency
    draft.method = takeMethod()
    // Goods or questions, not money.
    if draft.amount == nil, !counted.isEmpty, flow == .received { return .ask }
    if flow == .received {
      let client = said.things().first { $0.thing.page == "/clients" }
      if let client { said.take(client.range) }
      if draft.amount == nil, known == nil, paying == nil, amount.kept.isEmpty, !they { return .ask }
      draft.name = takeParty([.customer]) ?? ""
      // "Got a call from Sandline": no money.
      let nothing = draft.amount == nil && amount.kept.isEmpty && draft.method == nil && paying == nil
      if nothing, received, !said.trimmed(ends).isEmpty { return .ask }
    } else {
      let supplier = said.things().first { $0.thing.page == "/vendors" }
      // "New expense paid to Gulf Paper": called an expense, it is one.
      let spent = kinds.contains { $0.thing.create == "expense" }
      // "Paid 250 for bill 4521": a bill is a vendor's.
      let billed = paper?.kind == "bill"
      if paying?.thing.create == "payment_out" || (!spent && (known != nil || supplier != nil || billed || pointed)) {
        draft.kind = "payment_out"
      }
      if draft.kind == "payment_out", let supplier { said.take(supplier.range) }
      if draft.amount == nil, known == nil, counted.isEmpty, amount.kept.isEmpty, !spends, !pointed { return .ask }
      draft.name = takeParty([.vendor]) ?? ""
      if draft.kind == "expense", let expense = kinds.first(where: { $0.thing.create == "expense" }),
        !said.used[expense.range.lowerBound]
      {
        said.take(expense.range)
      }
    }
    if draft.kind == "expense" || !draft.name.isEmpty {
      draft.note = note(said.trimmed(draft.kind == "expense" ? ends.subtracting(W.meals) : ends))
    } else {
      let parts = split(told: true, buying: flow == .paid, kept: amount.kept)
      // "حول هالمبلغ", "he paid the rent 500": what is said is not who paid or is paid.
      let theirs = they && flow == .received
      if !parts.name.isEmpty, theirs || (pointed && draft.amount == nil) { return .ask }
      draft.name = parts.name
      draft.note = parts.note
    }
    draft.reference = papers != nil ? nil : reference(paper, for: draft.kind)
    return .create(draft)
  }

  /// The number of the invoice or bill a payment is for, as it was said: the app finds the record.
  private func reference(_ paper: Document?, for kind: String) -> String? {
    guard let paper, W.payments.contains(kind) else { return nil }
    switch paper.kind {
    case "invoice": return paper.text
    case "bill": return kind == "payment_out" ? paper.text : nil
    case "":
      // "INV-0107" is a record's number; "iphone15" is what was repaired.
      let letters = paper.text.prefix { $0.isLetter }.count
      return paper.text.contains("-") || letters <= 4 ? paper.text : nil
    default: return nil
    }
  }

  /// "Pay bill 4521", "we paid invoice 107 by cheque": a payment to a vendor, for that paper.
  private mutating func paidByUs(_ paper: Document) -> AssistantCommand? {
    guard let lead, let verb = said.place(of: W.payVerbs.union(W.paidVerbs)) else { return nil }
    let we = said.left.contains { $0 < verb && W.weWords.contains(said.words[$0]) }
    let ours = (verb == lead && said.isOne(verb, of: W.payVerbs)) || said.isOne(verb, of: W.paidByUs) || we
    guard paper.kind == "bill" || (paper.kind == "invoice" && ours), !several(paper) else { return nil }
    var reading = self
    reading.takeVerbs()
    reading.said.take(paper.range)
    var draft = AssistantDraft(kind: "payment_out", reference: paper.text)
    let amount = reading.takeAmount(draft.kind)
    draft.amount = amount.value
    draft.currency = amount.currency
    draft.method = reading.takeMethod()
    let around = W.aroundPaid.union(W.days)
    let left = reading.said.left.filter { index in
      !reading.said.isOnly(index, in: W.filler) && !around.contains(reading.said.words[index])
    }
    guard amount.kept.isEmpty, left.isEmpty else { return nil }
    self = reading
    return .create(draft)
  }

  /// "Invoices 107 and 108", "107 to 110": a second number said with the paper's is a paper too, not an
  /// amount, so the records say.
  private func several(_ paper: Document) -> Bool { rest(of: paper) != nil }

  /// Where the numbers after the first paper's are: "and 108", "108 and invoice 109".
  private func rest(of paper: Document) -> Range<Int>? {
    var end = paper.range.upperBound
    // "Invoices 107 108" are two, "invoice 107 250" says what was paid.
    let many = said.things(creating: true).contains { $0.range.lowerBound == paper.range.lowerBound && $0.many }
    while true {
      var index = end
      if ["and", "or", "to", "till", "و", "او", "الى"].contains(said.word(index)) {
        index += 1
      } else if !many {
        break
      }
      // "…and invoice 108".
      if let again = said.things().first(where: { $0.range.lowerBound == index }) { index = again.range.upperBound }
      guard let next = numbers.first(where: { $0.range.lowerBound == index && !$0.money }) else { break }
      end = next.range.upperBound
    }
    return end > paper.range.upperBound ? paper.range.upperBound..<end : nil
  }

  /// Whether an amount is said beside several papers: "500 KD", or a number before them.
  private func sums(before paper: Document) -> Bool {
    numbers.contains { $0.money || $0.range.upperBound <= paper.range.lowerBound }
  }

  /// Whether what is paid is pointed at, right after the verb: "pay this bill", "pay them", "ادفعها".
  private var paysThem: Bool {
    guard let lead, said.isOne(lead, of: W.payVerbs) else { return false }
    if said.points(at: lead) { return true }
    guard let next = said.next(after: lead) else { return false }
    return said.points(at: next)
  }

  /// "Invoice 107 was paid by transfer", "mark bill 4521 as paid", "الفاتورة ١٠٧ اندفعت": money moved for
  /// the paper named. The payment's form opens on it, for the person to check and save.
  mutating func settled() -> AssistantCommand? {
    guard let paper = document(), ["invoice", "bill"].contains(paper.kind), !several(paper), let lead else {
      return nil
    }
    let paid = said.left.first { index in
      guard !paper.range.contains(index), said.isOne(index, of: W.paidBefore) else { return false }
      // "Paid invoice 107" may be ours or theirs; "اندفعت" is said of the paper alone.
      return index >= paper.range.upperBound || said.words[index] != "paid"
    }
    guard let paid else { return nil }
    // "Not paid", "ما اندفعت", "partly paid": nothing to fill in.
    if said.left.contains(where: { $0 < paid && $0 >= paid - 3 && W.notPaid.contains(said.words[$0]) }) { return nil }
    let marks = said.isOne(lead, of: W.markVerbs)
    guard marks || lead == paper.range.lowerBound || lead == paid else { return nil }
    var reading = self
    reading.said.take(paper.range)
    reading.said.take(paid)
    if marks { reading.said.take(lead) }
    let kind = paper.kind == "invoice" ? "payment_in" : "payment_out"
    var draft = AssistantDraft(kind: kind, reference: paper.text)
    let amount = reading.takeAmount(kind)
    guard amount.kept.isEmpty else { return nil }
    draft.amount = amount.value
    draft.currency = amount.currency
    draft.method = reading.takeMethod()
    draft.name = reading.takeParty(paper.kind == "invoice" ? [.customer] : [.vendor]) ?? ""
    let around = W.aroundPaid.union(W.days)
    let left = reading.said.left.filter { index in
      !reading.said.isOnly(index, in: W.filler) && !around.contains(reading.said.words[index])
    }
    guard left.isEmpty else { return nil }
    self = reading
    return .create(draft)
  }

  /// "It was paid", "this invoice was paid by transfer", "هالفاتورة اندفعت": the paper on the screen.
  mutating func settledHere() -> AssistantCommand? {
    guard document() == nil, said.points, let lead,
      let paid = said.left.first(where: { said.isOne($0, of: W.paidBefore) })
    else { return nil }
    if said.left.contains(where: { $0 < paid && $0 >= paid - 3 && W.notPaid.contains(said.words[$0]) }) { return nil }
    let things = said.things(creating: true)
    let papers = things.filter { ["invoice", "bill"].contains($0.thing.create ?? "") && !$0.many }
    guard things.count <= 1, papers.count == things.count else { return nil }
    let marks = said.isOne(lead, of: W.markVerbs)
    guard marks || said.first.map({ said.points(at: $0) }) == true else { return nil }
    var reading = self
    reading.said.take(paid)
    if marks { reading.said.take(lead) }
    if let paper = papers.first { reading.said.take(paper.range) }
    let kind = papers.first?.thing.create == "bill" ? "payment_out" : "payment_in"
    var draft = AssistantDraft(kind: kind)
    let amount = reading.takeAmount(kind)
    guard amount.kept.isEmpty else { return nil }
    draft.amount = amount.value
    draft.currency = amount.currency
    draft.method = reading.takeMethod()
    let around = W.aroundPaid.union(W.days)
    let left = reading.said.left.filter { index in
      !reading.said.isOnly(index, in: W.filler) && !around.contains(reading.said.words[index])
        && !reading.said.points(at: index)
    }
    guard left.isEmpty else { return nil }
    self = reading
    return .create(draft)
  }

  /// "Scan a bill", "take a photo of a receipt", "صور فاتورة": the paper's form opens with what was said
  /// of it, and its picture is added there.
  mutating func scan() -> AssistantCommand? {
    guard let lead, document() == nil else { return nil }
    let one = said.isOne(lead, of: W.scanVerbs) ? lead..<(lead + 1) : nil
    guard let verb = said.phrase(W.photographing, at: lead) ?? one else { return nil }
    let small = W.filler.union(W.newWords)
    guard let start = said.left.first(where: { $0 >= verb.upperBound && !said.isOnly($0, in: small) }) else {
      return nil
    }
    let receipt = W.receiptWords.contains(said.words[start]) || W.receiptWords.contains(said.bare[start])
    // "…and pay it", "…وادفعها": one thing at a time.
    let second = said.left.first { index in
      guard index > start else { return false }
      let word = said.words[index]
      // "…and save it", "…واحفظها": whatever is to be done with it next.
      if ["and", "then", "ثم"].contains(word) {
        return said.isOne(index + 1, of: W.pointedVerbs) || ["it", "them"].contains(said.word(index + 2))
      }
      guard word.hasPrefix("و") else { return false }
      return AssistantSentence.matches(String(word.dropFirst()), W.pointedVerbs) || (word.count >= 5 && word.hasSuffix("ها"))
    }
    if let second {
      said.take(second..<said.words.count)
      more = true
    }
    if let thing = said.things(creating: true).first(where: { $0.range.lowerBound == start }) {
      guard !thing.many else { return nil }
      let kind = thing.thing.create ?? ""
      // A supplier's paper: their invoice is our bill, a receipt is money spent.
      guard ["bill", "invoice"].contains(kind) || (kind == "payment_in" && receipt) else { return nil }
      said.take(verb)
      return .create(draft(receipt ? "expense" : "bill", thing))
    }
    guard receipt, let expense = W.things.first(where: { $0.create == "expense" }) else { return nil }
    said.take(verb)
    return .create(draft("expense", AssistantSentence.Named(thing: expense, range: start..<(start + 1), many: false)))
  }

  private var ends: Set<String> { W.filler.union(W.days) }

  /// "Received a bill from Gulf Paper": the bill came in, no money did.
  private func billReceived(_ kinds: [AssistantSentence.Named]) -> AssistantSentence.Named? {
    // "Got a bill from Ahmed": a client and a vendor may share the name, the bill is the vendor's.
    guard let verb = said.place(of: W.receivedVerbs), someone([.customer]) == nil || someone([.vendor]) != nil,
      let thing = kinds.first(where: { $0.range.lowerBound > verb }),
      ["bill", "invoice"].contains(thing.thing.create ?? "")
    else { return nil }
    let between = said.left.filter { $0 > verb && $0 < thing.range.lowerBound }
    let small = W.set("a, an, the, new, this")
    return !thing.many && between.allSatisfy { small.contains(said.words[$0]) } ? thing : nil
  }

  private mutating func takeVerbs() {
    said.take(all: W.paidUs)
    for index in said.left where said.isOne(index, of: W.receivedVerbs.union(W.paidVerbs).union(W.theyPaidVerbs)) {
      said.take(index)
    }
    if let lead, said.isOne(lead, of: W.payVerbs.union(W.createVerbs)) { said.take(lead) }
  }

  /// The documents a payment is for, with their numbers.
  private mutating func takeDocuments(all: Bool) {
    if let document = document() { said.take(document.range) }
    guard all else { return }
    for each in said.things(creating: true) where W.numbered.contains(each.thing.create ?? "") {
      // "From Bill" and "Bill paid me" name someone.
      let before = said.word(each.range.lowerBound - 1)
      let after = each.range.upperBound < said.words.count && said.used[each.range.upperBound]
      if each.range.count == 1, said.words[each.range.lowerBound] == "bill",
        W.fromWords.contains(before) || (after && said.isFirst(each.range.lowerBound))
      {
        continue
      }
      said.take(each.range)
    }
  }

  // MARK: Asked for

  /// "Make an invoice for Blue Harbour", "invoice for Sandline 250 KD".
  private mutating func asked() -> AssistantCommand? {
    guard said.place(of: W.phrases("list of, قائمة")) == nil else { return nil }
    guard let thing = said.thing(creating: true) else { return booked() }
    guard asksFor(thing) else { return nil }
    var kind = thing.thing.create ?? ""
    let from = said.left.contains { W.fromWords.contains(said.words[$0]) && $0 >= thing.range.upperBound }
    let supplier = said.things().contains { $0.thing.page == "/vendors" }
    // An invoice from a supplier is a bill.
    // "Invoice from Ahmed": a client may share the name, but what comes from them is the vendor's.
    let vendor = someone([.vendor])
    let sender = vendor?.words.first.map { W.fromWords.contains(said.word($0 - 1)) } ?? false
    let known = someone([.customer]) != nil
    if kind == "invoice", from, sender || (!known && (supplier || vendor != nil)) { kind = "bill" }
    // "Bill Sandline 300 KD": they are sent an invoice.
    if kind == "bill", thing.range.count == 1, thing.range.lowerBound == lead, !said.has(W.newWords),
      someone([.vendor]) == nil, let client = someone([.customer]), client.words.first == thing.range.upperBound
    {
      kind = "invoice"
    }
    // "Record a payment for invoices 107 and 108": the second number is no amount.
    if W.payments.contains(kind), let paper = document(), !paper.kind.isEmpty, several(paper), !sums(before: paper) {
      return .find(paper.text)
    }
    return .create(draft(kind, thing))
  }

  /// "Record 30 KD for fuel", "record a cheque from Sandline 900 KD": clear, though not called by its name.
  private mutating func booked() -> AssistantCommand? {
    guard let lead, said.isOne(lead, of: W.bookVerbs), numbers.contains(where: \.money) else { return nil }
    let from = said.left.contains { W.fromWords.contains(said.words[$0]) }
    let paper = W.methods.contains { said.says($0.words) }
    if from, paper, someone([.customer]) != nil {
      said.take(lead)
      var draft = AssistantDraft(kind: "payment_in")
      let amount = takeAmount("payment_in")
      draft.amount = amount.value
      draft.currency = amount.currency
      draft.method = takeMethod()
      draft.name = takeParty([.customer]) ?? ""
      draft.note = note(said.trimmed(ends))
      return .create(draft)
    }
    let spends = said.left.contains { W.spending.contains(said.words[$0]) || W.spending.contains(said.bare[$0]) }
    guard spends, someone([.customer]) == nil || someone([.vendor]) != nil else { return nil }
    said.take(lead)
    var draft = AssistantDraft(kind: "expense")
    let amount = takeAmount("expense")
    draft.amount = amount.value
    draft.currency = amount.currency
    draft.method = takeMethod()
    draft.name = takeParty([.vendor]) ?? ""
    draft.note = note(said.trimmed(ends.subtracting(W.meals)))
    return .create(draft)
  }

  /// Whether the words clearly ask for a new one.
  private func asksFor(_ thing: AssistantSentence.Named) -> Bool {
    guard let lead else { return false }
    let start = thing.range.lowerBound
    let after = thing.range.upperBound
    let new = said.isOne(start - 1, of: W.newWords) || said.isOne(after, of: W.newWords)
    let money = numbers.contains(where: \.money)
    let before = said.left.filter { $0 < start }
    let verb = before.first { index in
      said.isOne(index, of: W.createVerbs) || (index == lead && said.isOne(index, of: W.createFirst))
    }
    if said.isOne(lead, of: W.findVerbs) { return false }
    let kind = thing.thing.create ?? ""
    if !W.contacts.contains(kind), W.otherHeads.contains(said.word(after)) { return false }
    // "Send Sandline an invoice for 300 KD", "عطني فاتورة لساندلاين ٢٥٠ دينار": one not made yet.
    // "The 250 KD invoice" is.
    if money, W.numbered.contains(kind), !thing.many, document() == nil {
      let gives = said.isOne(lead, of: W.giving)
      let one = ["a", "an"].contains(said.word(start - 1))
      let named = said.words[start].unicodeScalars.contains { $0.value >= 0x0600 } && !said.words[start].hasPrefix("ال")
      if (one && (gives || said.isOne(lead, of: W.sendVerbs.union(W.channels)))) || (named && gives) { return true }
    }
    if said.isOne(lead, of: W.showVerbs) {
      // "Open a new invoice"; "show me new invoices" are those made lately.
      let opens = said.isOne(lead, of: W.opening)
      let creates = before.contains { $0 != lead && said.isOne($0, of: W.createVerbs.subtracting(W.describing)) }
      return !thing.many && (opens && (new || money) || creates)
    }
    if let verb {
      let describes = before.filter { said.isOne($0, of: W.createVerbs) }.allSatisfy {
        W.describing.contains(said.words[$0])
      }
      // "Draft invoices", "new payments today": a list.
      if describes, thing.many { return false }
      return stands(verb) && reaches(thing, from: verb)
    }
    if new, !thing.many { return start == lead || stands(start) }
    // "I need an invoice", "ابي فاتورة لبلو هاربر".
    if wants, !thing.many, start == lead, document() == nil {
      let arabic = !said.words[start].utf8.allSatisfy { $0 < 0x80 }
      if arabic {
        let next = said.word(after)
        if !said.words[start].hasPrefix("ال"), next.isEmpty || next.hasPrefix("ل") || next == "حق" || next == "الي" {
          return true
        }
      } else if ["a", "an"].contains(said.word(start - 1)) {
        return true
      }
    }
    // Named with its amount: nothing unknown stands before it.
    // "Payment from Sandline 300": from someone known, its number is the amount.
    let paid =
      W.payments.contains(kind) && someone([.customer, .vendor]) != nil
      && numbers.contains { isPrice($0, kind, after: thing) }
    guard money || paid, !thing.many, document() == nil || kind == "expense" else { return false }
    // "The client promised to pay 300 KD" tells of one: a contact has no amount to be named by.
    guard !["client", "vendor", "employee"].contains(kind) else { return false }
    // "Sandline's invoice was 500 KD", "the invoice should be 250 KD", "…500 KD was due yesterday": said
    // of one that exists. "Expense 20 KD was for lunch" is money that moved, and "invoice Sandline
    // 500 KD, it was for the kitchen" has its note.
    if W.priced.contains(kind), !said.has(W.commands) {
      let sum = numbers.first(where: \.money)?.range
      let states = said.left.contains { index in
        guard index >= after, W.stating.contains(said.words[index]) else { return false }
        guard let sum else { return true }
        return index < sum.lowerBound || (index == sum.upperBound && W.wasSaid.contains(said.words[index]))
      }
      if states { return false }
    }
    if said.isOne(lead, of: W.sendVerbs) || said.has(W.deleteVerbs) { return false }
    if kind == "expense", before.count <= 6 {
      let counted = numbers.flatMap { Array($0.range) }
      return before.filter { !counted.contains($0) && !said.isOnly($0, in: W.filler) }.count <= 2
    }
    return stands(start)
  }

  /// Nothing between a verb and the thing makes it about something else ("a slogan for our product").
  private func reaches(_ thing: AssistantSentence.Named, from verb: Int) -> Bool {
    let counted = numbers.flatMap { Array($0.range) }
    var between = said.left.filter { $0 > verb && $0 < thing.range.lowerBound && !counted.contains($0) }
    if let who = someone([.customer, .vendor, .employee], among: between) {
      between.removeAll { who.words.contains($0) }
    }
    let joins = W.set("for, to, of, about, with, from, عن, مع, من, الى")
    let telling = between.filter {
      !said.isOnly($0, in: W.filler) && !said.isOne($0, of: W.createVerbs.union(W.sendVerbs))
    }
    guard let first = telling.first else { return true }
    if namedBefore(thing) != nil { return true }
    // "تقرير المصاريف": a report. "سوي لمحمد فاتورة": for someone.
    let arabic = !said.words[first].utf8.allSatisfy { $0 < 0x80 }
    if telling.contains(where: { said.isOne($0, of: W.alike) }) || (arabic && !said.words[first].hasPrefix("ل")) {
      return false
    }
    if telling.count > 3 || between.contains(where: { $0 > first && joins.contains(said.words[$0]) }) { return false }
    return telling.count <= 2 || numbers.contains(where: \.money)
  }

  /// "Add Blue Star as a new client", "add Blue Star to my clients": the name is said first.
  private func namedBefore(_ thing: AssistantSentence.Named) -> [Int]? {
    guard W.contacts.contains(thing.thing.create ?? "") else { return nil }
    let before = said.left.filter { $0 < thing.range.lowerBound }
    guard let join = before.last(where: { ["as", "to", "الى", "كعميل"].contains(said.words[$0]) }),
      before.filter({ $0 > join }).allSatisfy({ said.isOnly($0, in: W.filler) || said.isOne($0, of: W.newWords) })
    else { return nil }
    let name = before.filter { $0 < join && !($0 == lead && said.isOne($0, of: W.createVerbs.union(W.createFirst))) }
    let left = name.drop { ["a", "the"].contains(said.words[$0]) }
    return left.isEmpty ? nil : Array(left)
  }

  // MARK: Filling it in

  private mutating func draft(_ kind: String, _ thing: AssistantSentence.Named) -> AssistantDraft {
    if kind == "task" {
      for index in said.left where index < thing.range.lowerBound && said.isOne(index, of: W.createVerbs) {
        said.take(index)
      }
      said.take(thing.range)
      return task()
    }
    var draft = AssistantDraft(kind: kind)
    let makes = said.words.contains("make") || said.words.contains("made")
    let before = namedBefore(thing)
    // Its verbs, not the same words in a name after it.
    let verbs = W.createVerbs.union(W.createFirst).union(W.showVerbs).union(W.sendVerbs).union(W.channels)
      .union(W.receivedVerbs).union(W.newWords)
    for index in said.left
    where index < thing.range.lowerBound && before?.contains(index) != true && said.isOne(index, of: verbs) {
      said.take(index)
    }
    if kind == "bill" { said.take(W.receivedVerbs) }
    said.take(thing.range)
    if let next = said.next(after: thing.range.upperBound - 1), next == thing.range.upperBound,
      said.isOne(next, of: W.newWords)
    {
      said.take(next)
    }
    takeSending()

    if W.contacts.contains(kind) {
      contact(&draft, after: thing, before: before)
      return draft
    }
    if kind == "letter" {
      let who = takeParty([.employee])
      draft.name = who ?? said.text(said.trimmed(ends))
      return draft
    }
    // Its own number, and that of what it is for.
    let paper = W.payments.contains(kind) ? document() : nil
    let papers = paper.flatMap { $0.kind.isEmpty ? nil : rest(of: $0) }
    if let paper, let papers { said.take(paper.range.lowerBound..<papers.upperBound) }
    if W.numbered.contains(kind) || W.payments.contains(kind) { takeNumber(of: thing) }
    if W.payments.contains(kind) || kind == "expense" { takeDocuments(all: W.payments.contains(kind)) }
    let amount = takeAmount(kind, after: thing)
    draft.amount = amount.value
    draft.currency = amount.currency
    if W.payments.contains(kind) || kind == "expense" { draft.method = takeMethod() }
    if W.payments.contains(kind) { draft.kind = direction(kind, makes: makes) }
    // "Record a payment for bill 4521": a bill is a vendor's.
    if paper?.kind == "bill", draft.kind == "payment_in", someone([.customer]) == nil { draft.kind = "payment_out" }
    draft.reference = papers != nil ? nil : reference(paper, for: draft.kind)
    if draft.kind != "expense" {
      // "From client 300": the kind of contact, not a name.
      for each in said.things()
      where ["/clients", "/vendors"].contains(each.thing.page) && !each.many && each.range.count == 1 {
        said.take(each.range)
      }
    }
    let buying = W.buying.contains(draft.kind)
    if let party = takeParty(buying ? [.vendor] : [.customer]) {
      draft.name = party
      draft.note = note(said.trimmed(ends))
    } else if draft.kind == "expense" {
      draft.note = note(said.trimmed(ends.subtracting(W.meals)))
    } else {
      let parts = split(told: false, buying: buying, kept: amount.kept)
      draft.name = parts.name
      draft.note = parts.note
    }
    return draft
  }

  /// "…and send it to Blue Harbour": sent later, by the person.
  private mutating func takeSending() {
    for index in said.left where said.isOne(index, of: W.sendVerbs) {
      if ["and", "then", "و"].contains(said.word(index - 1)) || said.words[index].hasPrefix("و") {
        said.take(index)
        if ["it", "them"].contains(said.word(index + 1)) { said.take(index + 1) }
      }
    }
  }

  private mutating func takeNumber(of thing: AssistantSentence.Named) {
    guard let document = document(), document.range.lowerBound <= thing.range.upperBound,
      document.range.upperBound > thing.range.upperBound
    else {
      // The thing's own word is taken already: look right after it.
      var index = thing.range.upperBound
      while W.numberWords.contains(said.word(index)) { index += 1 }
      guard W.numbered.contains(thing.thing.create ?? ""), index < said.words.count, !said.used[index],
        said.words[index].contains(where: \.isNumber), let number = numbers.first(where: { $0.range.contains(index) }),
        !number.money, number.range.lowerBound == index
      else { return }
      // "New invoice 3 chairs" counts them, "new bill 4521 from…" is its number.
      let next = said.word(index + 1)
      if next.isEmpty || W.fromWords.contains(next) || W.toWords.contains(next) || W.forWords.contains(next)
        || index > thing.range.upperBound
      {
        said.take(thing.range.upperBound..<(index + 1))
      }
      return
    }
    said.take(document.range)
  }

  private func direction(_ kind: String, makes: Bool) -> String {
    let customer = someone([.customer]) != nil
    let vendor = someone([.vendor]) != nil
    // "Payment to…" goes out, "payment from…" came in.
    let to =
      said.left.contains { index in
        // "A payment to invoice 107", "دفعة حق الفاتورة ١٠٧": what it is for, taken already, not whom it goes to.
        guard index + 1 < said.words.count, !said.used[index + 1] else { return false }
        return ["to", "الي", "حق"].contains(said.words[index])
          && !["me", "us", "my", "our"].contains(said.words[index + 1])
      }
      || said.left.first { !W.pointingSomething.contains(said.words[$0]) }.map {
        said.words[$0].hasPrefix("ل") && SpokenWords.variants(said.words[$0]).count > 1
      } == true
    let from = said.left.contains { ["from", "من"].contains(said.words[$0]) }
    if from { return "payment_in" }
    if vendor, !customer { return "payment_out" }
    if to || (makes && !customer) { return "payment_out" }
    return kind
  }

  /// A new contact's or item's own name: what is left, whoever it sounds like.
  private mutating func contact(_ draft: inout AssistantDraft, after thing: AssistantSentence.Named, before: [Int]?) {
    if draft.kind == "product" {
      let amount = takeAmount("product", after: thing)
      // An item is priced in the company's own currency.
      if amount.currency == nil || amount.currency == dinar {
        draft.amount = amount.value
        draft.currency = amount.currency
      }
      let words = draft.amount == nil ? amount.taken + amount.kept : []
      draft.note = said.text(words)
      for index in amount.kept { said.take(index) }
    }
    if let before {
      draft.name = said.text(before.filter { !said.used[$0] })
      return
    }
    said.take(all: W.phrases("please, لو سمحت, من فضلك"))
    var words = said.left.filter { $0 >= thing.range.upperBound && !said.raw[$0].isEmpty }
    let namer = words.prefix(3).firstIndex { W.namers.contains(said.words[$0]) || said.words[$0] == "name" }
    if let namer, words[..<namer].allSatisfy({ said.isOnly($0, in: W.filler) }) {
      words.removeFirst(namer + 1)
      if let first = words.first, ["is", "as", "called"].contains(said.words[first]) { words.removeFirst() }
    } else if let first = words.first,
      W.toWords.union(W.forWords).union(["in", "into", "on", "في"]).contains(said.words[first])
    {
      // "Add a client to the list" names nobody.
      words = []
    } else {
      while let first = words.first, ["is", "a", "an"].contains(said.words[first]) { words.removeFirst() }
    }
    // The details after a name have their own fields.
    let money = numbers.filter(\.money).flatMap { Array($0.range) }
    if let end = words.firstIndex(where: { index in
      W.details.contains(said.words[index]) || money.contains(index)
        || (said.words[index].count >= 7 && said.words[index].allSatisfy(\.isNumber))
    }) {
      words.removeSubrange(end...)
      while let last = words.last,
        ["with", "and", "at", "his", "her", "the", "for", "مع", "و", "ب"].contains(said.words[last])
      { words.removeLast() }
    }
    draft.name = said.text(words)
  }

  /// The one of `kinds` said, by their own name, the words taken; nil when nobody is, or several are as likely.
  private mutating func takeParty(_ kinds: Set<AssistantName.Kind>) -> String? {
    guard let who = someone(kinds), let one = who.only else { return nil }
    who.words.forEach { said.take($0) }
    return one.name
  }

  /// The words of a client's or vendor's own name, when more than one is said: "Cash" of "Cash Store" is
  /// not how it was paid.
  private func namedWords() -> [Int] {
    // "From Sandline cash" may be Sandline or Cash Store: then the word says how, as it does without them.
    guard let who = someone([.customer, .vendor]), who.only != nil, who.words.count > 1 else { return [] }
    // "كي نت" alone is how it was paid, though a company is called so.
    var plain = said
    for method in W.methods { plain.take(all: method.words) }
    guard who.words.contains(where: { !plain.used[$0] }) else { return [] }
    let own = Set(who.names.flatMap { $0.tokens.flatMap { $0 } })
    return who.words.filter { own.contains(said.bare[$0]) }
  }

  private mutating func takeMethod() -> String? {
    // "متجر كاش", "Cash Store": the word is in the name of who paid, when more of the name is said.
    var free = said
    namedWords().forEach { free.take($0) }
    for method in W.methods {
      guard let place = free.place(of: method.words) else { continue }
      let before = said.word(place.lowerBound - 1)
      let next = said.next(after: place.upperBound - 1)
      // "For employee visa", "a visa": what was paid for. "A cheque of 300" is how.
      let paper = ["cheque", "bank_transfer"].contains(method.method)
      if W.forWords.contains(before) || (!paper && ["a", "an", "the"].contains(before)) { continue }
      if W.looseMethods.contains(said.words[place.lowerBound]),
        place.count == 1 || said.words[place.lowerBound] == "cash"
      {
        let by =
          ["by", "with", "in", "via", "using", "ب"].contains(before) || said.words[place.lowerBound].hasPrefix("ب")
        let who = someone([.customer, .vendor])
        let stands =
          place.lowerBound == 0 || who?.words.contains(place.lowerBound - 1) == true || said.used[place.lowerBound - 1]
          || by || ["a", "the"].contains(before)
        let last = next.map { said.isOnly($0, in: ends) || W.forWords.contains(said.words[$0]) } ?? true
        if !(by || (stands && last)) { continue }
      }
      said.take(place)
      if place.lowerBound > 0, W.paidBefore.contains(before) { said.take(place.lowerBound - 1) }
      return method.method
    }
    return nil
  }

  // MARK: Amounts

  private struct Amount {
    var value: Double?
    var currency: String?
    /// The words that said it.
    var taken: [Int] = []
    /// Said, but not in a way that can be filled in: they stay in the note.
    var kept: [Int] = []
  }

  private mutating func takeAmount(_ kind: String, after thing: AssistantSentence.Named? = nil) -> Amount {
    var amount = Amount()
    let numbers = self.numbers
    let sums = numbers.filter { $0.money && $0.value > 0 }
    let totals = sums.filter { W.totals.contains(said.word($0.range.lowerBound - 1)) }
    if sums.count > 1, totals.count != 1 {
      // "Electricity 40 KD and water 10 KD": not one amount.
      amount.kept = sums.flatMap { Array($0.range) }
      return amount
    }
    guard let found = totals.first ?? sums.first ?? numbers.first(where: { isPrice($0, kind, after: thing) })
    else { return amount }
    let words = Array(found.range)
    // The price of one, not of all of them.
    let around = [found.range.upperBound, found.range.lowerBound - 1, found.range.lowerBound - 2]
    let each =
      !["product", "recurring"].contains(kind)
      && around.contains { index in
        let next = index == found.range.lowerBound - 2
        return W.each.contains(said.word(index)) && (!next || W.priceSaid.contains(said.word(index + 1)))
      }
    switch found.unit {
    case .unclear:
      amount.kept = words
      return amount
    case _ where !found.clear || each:
      amount.kept = words
      return amount
    case .dinar: amount.currency = dinar
    case .code(let code): amount.currency = code
    case nil: break
    }
    amount.value = found.value
    amount.taken = words
    said.take(found.range)
    let before = found.range.lowerBound - 1
    if W.priceSaid.contains(said.word(before)), !said.used[before] { said.take(before) }
    return amount
  }

  /// How many, right after what was bought or received ("3 chairs"), or of what is counted.
  private func isCount(_ found: AssistantNumbers.Found) -> Bool {
    let next = said.word(found.range.upperBound)
    if found.money { return false }
    if let thing = said.things().first(where: { $0.range.lowerBound == found.range.upperBound }), thing.many {
      return true
    }
    let verb = said.word(found.range.lowerBound - 1)
    guard AssistantSentence.matches(verb, W.receivedVerbs.union(W.boughtVerbs)), !next.isEmpty else { return false }
    if ["cheque", "check", "شيك"].contains(next), found.value < 10 { return true }
    let after = found.range.upperBound
    let joins = W.fromWords.union(W.toWords).union(W.forWords).union(W.days).union(W.months).union([
      "on", "in", "as", "و", "and",
    ])
    if joins.contains(next) || W.methods.contains(where: { said.phrase($0.words, at: after) != nil }) { return false }
    return someone([.customer, .vendor])?.words.contains(after) != true
  }

  /// Whether a number said without its currency is an amount: not a quantity ("3 chairs"), a day
  /// ("12 March"), a year or a record's number ("bill 4521").
  private func isPrice(_ found: AssistantNumbers.Found, _ kind: String, after thing: AssistantSentence.Named?) -> Bool {
    let start = found.range.lowerBound
    let before = said.word(start - 1)
    let next = said.word(found.range.upperBound)
    guard found.clear, found.value > 0, !isCount(found) else { return false }
    let dated = isYear(found) || (found.value <= 31 && found.value == found.value.rounded())
    if W.months.contains(next) || (dated && W.months.contains(before)) || W.numberWords.contains(before) {
      return false
    }
    if W.measures.contains(next) || W.clock.contains(before) { return false }
    if isYear(found), W.yearly.contains(before) || next.isEmpty { return false }
    // "Area 51 Trading": part of a name.
    if someone([.customer, .vendor])?.words.contains(start) == true { return false }
    let priced = W.priceWords.contains(before) || said.words[start].hasPrefix("ب")
    // "New one", "for two": hardly a price.
    if !found.digits, !priced, found.value < (W.priced.contains(kind) ? 20 : 2) { return false }
    guard W.priced.contains(kind) else { return true }
    // "3 invoices"
    if let thing, thing.many, thing.range.lowerBound == found.range.upperBound { return false }
    if thing?.range.upperBound == start, found.value == found.value.rounded() { return false }
    // A document's line: only what is said as its price, or last.
    if priced || (before == "of" && thing?.range.upperBound == start - 1) { return true }
    let after = said.left.first { $0 >= found.range.upperBound }
    return after == nil || W.forWords.contains(next) || W.toWords.contains(next) || W.fromWords.contains(next)
  }

  // MARK: Names and notes

  private func note(_ indices: [Int]) -> String {
    let note = said.text(indices)
    // A number alone says nothing of what it is for.
    return note.allSatisfy { $0.isNumber || $0.isPunctuation || $0.isWhitespace } ? "" : note
  }

  /// Someone nobody knows, and what it is for: "Alpha Trading for cleaning".
  private func split(told: Bool, buying: Bool, kept: [Int]) -> (name: String, note: String) {
    enum Join { case none, purpose, from, to }
    var parts: [(join: Join, words: [Int])] = [(.none, [])]
    for index in said.left where !said.raw[index].isEmpty && !kept.contains(index) {
      let word = said.words[index]
      let join: Join? =
        W.forWords.contains(word) ? .purpose : W.fromWords.contains(word) ? .from : W.toWords.contains(word) ? .to : nil
      if let join { parts.append((join, [])) } else { parts[parts.count - 1].words.append(index) }
    }
    let texts = parts.map { (join: $0.join, words: trimmedName($0.words)) }.filter { !$0.words.isEmpty }
    // "For them", "لهم", "سويله": whoever is on the screen, so what else is said is what it is for.
    let theirs =
      !told
      && (parts.contains { part in
        guard let first = part.words.first, self.said.points(at: first) else { return false }
        return trimmedName(part.words).first != first
      } || self.said.words.indices.prefix(while: { self.said.used[$0] }).contains { self.said.points(at: $0) })
    // Whom it is from or to; "for" says who on a document sold, and what for on money or a bill.
    let who = theirs ? nil : texts.firstIndex { part in
      switch part.join {
      case .from, .to: true
      case .none: !starts(part.words)
      case .purpose: !told && !buying && !starts(part.words)
      }
    }
    var name = ""
    var rest = texts
    if let who {
      name = said.text(rest.remove(at: who).words)
      name = AssistantReading.withoutTo(name, said.words[texts[who].words[0]])
      var words = name.split(separator: " ").map(String.init)
      // "لعميل اسمه احمد", "مورد جديد اسمه الريان"; "New Kuwait Company" keeps its "New".
      func isAbout(_ word: String, _ next: String) -> Bool {
        W.clientWords.contains(word) || W.vendorWords.contains(word) || W.namers.contains(word)
          || (W.newWords.contains(word) && W.namers.contains(next))
      }
      while words.count > 1, isAbout(SearchNormalize.normalize(words[0]), SearchNormalize.normalize(words[1])) {
        words.removeFirst()
      }
      name = words.joined(separator: " ")
    }
    let said = [note(kept)] + rest.map { note($0.words) }
    return (name, said.filter { !$0.isEmpty }.joined(separator: " "))
  }

  /// "3 chairs": how many of what, not a name.
  private func starts(_ words: [Int]) -> Bool { numbers.contains { $0.range.lowerBound == words[0] } }

  /// Without the small words around it, but "The Pay Point" as written.
  private func trimmedName(_ words: [Int]) -> [Int] {
    var words = words
    let ends = self.ends
    func isName(_ index: Int, _ next: Int?) -> Bool {
      guard let next else { return false }
      return said.raw[index].first?.isUppercase == true && said.raw[next].first?.isUppercase == true
    }
    while let last = words.last, said.isOnly(last, in: ends) || W.days.contains(said.words[last]) { words.removeLast() }
    while let first = words.first, said.isOnly(first, in: ends), !isName(first, words.dropFirst().first) {
      words.removeFirst()
    }
    return words
  }

  private static let startWithL = W.set(
    "ليلى, لولوة, لطيفة, لمى, لمياء, لبنى, لؤي, لينا, لجين, لؤلؤة, لندن, لبنان, لافندر, لاونج")

  /// "لمحمد": without the "to" written on it; "ليلى" is a name.
  static func withoutTo(_ name: String, _ first: String) -> String {
    guard name.hasPrefix("ل"), first.count >= 4, !startWithL.contains(first) else { return name }
    let rest = String(name.dropFirst())
    if first.hasPrefix("لل"), !startWithL.contains(String(first.dropFirst())) { return "ال" + rest.dropFirst() }
    return rest
  }
}

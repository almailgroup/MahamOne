import Foundation
import MahamKit
import SwiftUI

// What the assistant does with what it is asked: answers from the company's
// records on the phone, opens a page, finds a record, or opens a form filled
// in for the person to check and save. It never saves, sends or deletes.

/// What a page is about, for "this", "it" and "them": an invoice or a quote and whose it is, or a
/// client or a vendor.
struct AssistantSubject {
  var document: JSONValue?
  /// The contact's id.
  var contact: String?
  /// It is a vendor's page.
  var vendor = false
}

/// An answer worked out on the phone: words, figures, and what can be done next.
struct AssistantReply {
  var text: String
  var facts: [AssistantFact] = []
  var steps: [AssistantStep] = []
  /// The whole daily report, under the words.
  var report = false
  /// Done at once, the panel closing: one clear thing was asked for.
  var act: AssistantStep.Act?
  /// Its first step is the one it would start with: "yes" means that one.
  var leads = false
  /// Read aloud whatever the setting: the person asked to hear it again.
  var aloud = false
  /// Its words stay a moment over the page that opens: they say what to do there.
  var stays = false
}

@MainActor
struct AssistantBrain {
  let model: AppModel
  let router: ShellRouter
  let suite: SuiteState
  let chrome: ShellChrome

  private var one: OneData { model.one }
  private var books: Bool { suite.access(.books).canOpen }

  // MARK: Asked

  /// Reads what was said and answers: on the phone when it can, else by the AI service.
  func ask(_ text: String, path: String) async {
    let ai = model.ai
    let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !typed.isEmpty, !ai.answering else { return }
    ai.draft = ""
    let asked = ai.place
    // Nothing else is asked until this is answered, or is known to be the AI service's.
    ai.begin()
    let (said, command, more) = await asking(typed)
    guard case .ask = command else {
      // The phone's own to answer: the question shows at once, while it finds or adds up.
      if ai.place.epoch == asked.epoch { ai.asked(said) }
      var reply = await reply(to: command, said: said, path: path)
      // "…and then remind Northwind": the first is done, the person is told to say the next.
      if more { reply.text += "\n" + t("One thing at a time: say the next when this is done.") }
      ai.end(asked)
      guard ai.place.epoch == asked.epoch else { return }
      guard let act = reply.act else {
        ai.answered(with: reply)
        if ai.place == asked { say(reply) }
        return
      }
      if ai.isOpen, ai.place == asked {
        ai.answered(with: reply)
        finish(act, saying: reply.text, over: reply.stays)
      } else {
        // The panel was closed meanwhile: nothing opens over what the person does now. It waits in
        // the conversation, with its button.
        var kept = reply
        kept.act = nil
        kept.text = t("It is ready. Open it when you want.")
        if kept.steps.isEmpty, case .path(let to) = act { kept.steps = [page(to)] }
        ai.answered(with: kept)
      }
      return
    }
    let sends = AIAssistant.available(model) && Connectivity.online && !AssistantParser.undoes(said)
    let known = sends ? await one.aiKnownValues() : []
    ai.end(asked)
    guard ai.place.epoch == asked.epoch else { return }
    // "Undo" is answered here, in words: the assistant saved nothing it could take back.
    if AssistantParser.undoes(said) {
      let reply = AssistantReply(text: t("I haven’t saved anything. A saved record is undone on its own page."))
      ai.answered(said, with: reply)
      if ai.place == asked { ai.speakIfAsked(reply.text) }
      return
    }
    guard AIAssistant.available(model) else {
      let reply = unknown(said)
      ai.answered(said, with: reply)
      if ai.place == asked { ai.speakIfAsked(reply.text) }
      return
    }
    guard sends else {
      // What the phone does without it, and the page the words name.
      var reply = unknown(said)
      reply.text =
        t("The AI assistant needs an internet connection.") + " "
        + t("Without it I can open pages, find records, tell you the figures and start new records.")
      reply.steps.removeAll { $0.id == "page:/settings/ai" }
      ai.answered(said, with: reply)
      if ai.place == asked { ai.speakIfAsked(reply.text) }
      return
    }
    ai.send(
      said, system: system(path), known: known, language: LanguageStore.shared.isArabic ? .ar : .en,
      auth: model.services?.auth, act: { await act(on: $0, said: said, asked: asked, path: path) })
  }

  /// What the AI service is told: where the person is, and what the app can start. Never a record.
  func system(_ path: String) -> String {
    AIAssistant.context(suite, path: path).system + "\n" + AssistantReplyBlock.instruction(today: ISODates.today())
  }

  /// The AI service named something to do; done only while the panel it was `asked` in is open. Else
  /// it waits in the conversation, with its button. `path` is the page that panel was opened on.
  func act(
    on command: AssistantCommand, said: String, asked: AIAssistantStore.Place, path: String = ""
  ) async -> AssistantReply {
    var reply = await reply(to: command, said: said, path: path)
    guard let act = reply.act else { return reply }
    if model.ai.isOpen, model.ai.place == asked {
      finish(act, saying: reply.text, over: reply.stays)
    } else {
      reply.act = nil
      reply.text = t("It is ready. Open it when you want.")
    }
    return reply
  }

  /// An answer as it is read aloud: the whole report when that is the answer, not its greeting
  /// alone, and what can be chosen after the words ("1: …, 2: …"), so that it can be chosen by voice.
  private func spoken(_ reply: AssistantReply) -> String {
    if reply.report, AssistantDay.ready(model) {
      let steps = AssistantDay.steps(model, suite)
      return AssistantDay.spoken(
        model, facts: AssistantDay.facts(model, suite, cash: nil), steps: steps,
        later: AssistantDay.later(model, suite, shown: steps.count))
    }
    // The step it starts with is in its words already; rows of pages say nothing the words did not.
    guard reply.act == nil, !reply.leads, let only = reply.steps.first,
      reply.steps.contains(where: { !$0.id.hasPrefix("page:") })
    else { return reply.text }
    if reply.steps.count == 1 {
      return reply.text.contains(only.title) ? reply.text : reply.text + "\n" + only.title
    }
    let choices = reply.steps.prefix(3).enumerated().map { "\($0.offset + 1): \($0.element.title)" }
    return reply.text + "\n" + choices.joined(separator: ".\n")
  }

  /// Reads an answer aloud: one asked for again whatever the setting, else only a spoken question's.
  private func say(_ reply: AssistantReply) {
    let words = spoken(reply)
    if reply.aloud { model.ai.speakAgain(words) } else { model.ai.speakIfAsked(words) }
  }

  /// What is asked. "The first one", said of sentences offered to try, asks that sentence.
  private func asking(_ typed: String) async -> (said: String, command: AssistantCommand, more: Bool) {
    let first = await read(typed)
    guard case .control(let control) = first.command else { return (typed, first.command, first.more) }
    let offer = offered
    // "Yes", "the second one", "continue", said to an answer of the AI service: it is the one asked.
    if offer.reply == nil, !offer.words.isEmpty {
      switch control {
      case .yes, .no, .choose, .next, .later: return (typed, .ask, first.more)
      case .back, .repeat, .stop: break
      }
    }
    guard let step = chosen(control, among: offer), case .ask(let sentence) = step.act
    else { return (typed, first.command, first.more) }
    let meant = await read(sentence)
    return (sentence, meant.command, meant.more)
  }

  /// What is asked, read on the phone. With `nobody` known, a name stays as it was said.
  private func understand(_ said: String, nobody: Bool = false) async -> AssistantCommand {
    await read(said, nobody: nobody).command
  }

  /// What is asked, and whether more was asked after it: one thing is done at a time.
  private func read(_ said: String, nobody: Bool = false) async -> (command: AssistantCommand, more: Bool) {
    let names = nobody ? [] : await self.names()
    let today = ISODates.today()
    // "Dinars" are the company's own, when it keeps its books in dinars.
    let own = one.format.currency
    let dinar = Self.dinars.contains(own) ? own : "KWD"
    return await Task.detached(priority: .userInitiated) {
      AssistantParser.read(said, names: names, today: today, dinar: dinar)
    }.value
  }

  private static let dinars: Set<String> = ["KWD", "BHD", "JOD", "IQD", "LYD", "TND", "DZD"]

  // MARK: Names

  private struct Given: Sendable {
    let id: String
    let kind: AssistantName.Kind
    let names: [String]
    /// Archived, or no longer working here: found and answered about, never put on a new record.
    let old: Bool
  }

  /// The clients, vendors and employees this person may see.
  private var namesGiven: [Given] {
    let books = self.books || suite.access(.crm).canOpen
    let people = suite.opensPeople
    return one.memo("assistant.names|\(books)|\(people)|\(LanguageStore.shared.isArabic)") {
      var out: [Given] = []
      if books {
        for contact in one.records(.clients) {
          let names = [localName(contact), contact.str("name"), contact.str("nameAr")]
          let old = contact.flag("archived")
          if CtContacts.isVendor(contact) {
            out.append(Given(id: contact.rid, kind: .vendor, names: names, old: old))
          }
          if CtContacts.isCustomer(contact) {
            out.append(Given(id: contact.rid, kind: .customer, names: names, old: old))
          }
        }
      }
      if people {
        for person in one.records(.employees) {
          out.append(
            Given(
              id: person.rid, kind: .employee, names: [localName(person), person.str("name"), person.str("nameAr")],
              old: person.str("status") == "left"))
        }
      }
      return out
    }
  }

  /// Names likely to be said, for the recognizer on this iPhone (never sent anywhere): this
  /// company's, the clients first.
  var spokenNames: [String] { namesGiven.filter { !$0.old }.prefix(100).compactMap(\.names.first) }

  /// Those names ready to be looked for in what is said: with thousands of them that takes longer
  /// than reading a question, so it is done once while the records stay as they are.
  private func names() async -> [AssistantName] {
    let given = namesGiven
    let books = self.books || suite.access(.crm).canOpen
    let people = suite.opensPeople
    return await one.memo("assistant.ready|\(books)|\(people)|\(LanguageStore.shared.isArabic)") {
      Task.detached(priority: .userInitiated) {
        given.map { AssistantName(id: $0.id, kind: $0.kind, names: $0.names) }
      }
    }.value
  }

  /// Gets everything a first answer needs ready while the person reads or types: the names, the
  /// records to look in, and the way to the AI service.
  func warm() async {
    guard AssistantDay.ready(model) else { return }
    SearchRecordIndex.shared.refresh(model, people: SearchAccess(suite: suite, model: model).people)
    _ = await names()
    guard AIAssistant.available(model), Connectivity.online else { return }
    _ = await one.aiKnownValues()
    model.ai.connect(model.services?.auth)
  }

  /// Those of `kinds` a name may mean, the closest first. Only the `current` ones for a new record:
  /// its form leaves out the archived and those who left.
  private func match(_ name: String, _ kinds: Set<AssistantName.Kind>, current: Bool = false) async
    -> [AssistantName]
  {
    guard !name.isEmpty else { return [] }
    let old = current ? Set(namesGiven.filter(\.old).map { "\($0.kind.rawValue):\($0.id)" }) : []
    let names = await self.names()
    return await Task.detached(priority: .userInitiated) {
      AssistantNames.matches(
        name, kinds: kinds, among: old.isEmpty ? names : names.filter { !old.contains("\($0.kind.rawValue):\($0.id)") })
    }.value
  }

  /// The names someone is written with.
  private func names(of id: String) -> [String] { namesGiven.first(where: { $0.id == id })?.names ?? [] }

  /// Whether all of the name said is theirs. With a word of someone else's in it ("Harbour Lights"
  /// for Blue Harbour) nothing is filled in or sent for them: the person is asked who is meant.
  private func isWhole(_ said: String, _ id: String) -> Bool { SaidName.isWhole(said, of: names(of: id)) }

  /// The name as it was said. The reading puts a known contact's own name in the place of the
  /// words it took for it; read again with nobody known, they are as said.
  private func nameSaid(
    _ name: String, note: String = "", method: String? = nil, of who: AssistantName, in said: String
  ) async -> String {
    let own = names(of: who.id)
    let given = SearchNormalize.compact(name)
    guard own.contains(where: { SearchNormalize.compact($0) == given }) else { return name }
    var heard = ""
    switch await understand(said, nobody: true) {
    case .create(let draft):
      // Read without the names, the word for how it was paid ("…from Blue Harbour cash") lands in
      // the name: it is no part of it.
      if draft.method == method { heard = draft.name }
    case .balance(let whose): heard = whose
    case .record(let text, _): heard = text
    default: break
    }
    // Told as news ("Noor Pharmacy paid 300"), it is a record only for the name known in it: then
    // the words it kept as a note are the ones that may be of the name.
    var others = note
    if !heard.isEmpty, await match(heard, [who.kind]).contains(where: { $0.id == who.id }) { others += " " + heard }
    guard let whole = SaidName.beside(own, with: others, in: said) else { return name }
    // All of their name, then what it is for, is theirs.
    return SaidName.isFull(whole, of: own) ? name : whole
  }

  // MARK: Answers

  /// `path` is the page the panel was opened on: what "this", "it" and "them" mean.
  func reply(to command: AssistantCommand, said: String, path: String = "") async -> AssistantReply {
    // Read before the records are all here, "nobody owes you" and "I don't know them" would be wrong.
    if Self.reads(command), !AssistantDay.ready(model) { return notHere }
    switch command {
    case .report:
      return AssistantReply(text: AssistantDay.greeting(model), report: true)
    case .next:
      let steps = AssistantDay.steps(model, suite)
      let summary = AssistantDay.summary(steps, later: AssistantDay.later(model, suite, shown: steps.count))
      guard let first = steps.first else { return AssistantReply(text: summary) }
      var shown = Array(steps.prefix(4))
      if steps.count > 1 { shown.append(Self.guideStep(steps.count)) }
      return AssistantReply(
        text: "\(summary) \(t("I would start with this: {step}.", ["step": first.title]))", steps: shown,
        leads: true)
    case .figure(let figure): return await self.figure(figure)
    case .balance(let name):
      if name.isEmpty { return whose(said, path: path) }
      return await balance(name, said: said)
    case .open(let page): return open(page)
    case .find(let text): return await find(text)
    case .record(let text, let action): return await record(text, action, said: said, path: path)
    case .create(let draft): return await create(draft, said: said, path: path)
    case .papers(let words): return await papers(words)
    case .help: return help()
    case .control(let control): return await answer(control, said: said, path: path)
    case .ask: return unknown(said)
    }
  }

  /// Whether the answer is read from the company's records. A page, the report (which waits by
  /// itself) and tasks are not.
  private static func reads(_ command: AssistantCommand) -> Bool {
    switch command {
    case .open, .ask, .report, .figure(.tasks), .help, .control: return false
    case .create(let draft): return draft.kind != "task"
    default: return true
    }
  }

  /// The company's records are not all on this iPhone yet.
  private var notHere: AssistantReply {
    if case .failed = one.phase {
      return AssistantReply(
        text: t(
          "Your company’s records could not be brought to this iPhone yet. Check the connection and pull down on Today to try again."
        ))
    }
    return AssistantReply(text: t("This company is still being downloaded. Try again in a moment."))
  }

  static func guideStep(_ count: Int) -> AssistantStep {
    AssistantStep(
      id: "guide", title: t("Take me through them"), detail: t("One at a time"), button: t("Start"),
      icon: .listChecks, tint: .violet, act: .guide)
  }

  private var closed: AssistantReply { AssistantReply(text: t("That part of the company isn’t open to you.")) }

  private func figure(_ figure: AssistantFigure) async -> AssistantReply {
    switch figure {
    case .leave:
      guard suite.opensPeople else { return closed }
      let away = AssistantDay.onLeave(one)
      if away.isEmpty { return AssistantReply(text: t("Nobody is on leave today."), steps: [page("/payroll/leave")]) }
      return AssistantReply(
        text: "\(tp(away.count, "{count} person is on leave today:", "{count} people are on leave today:")) "
          + away.joined(separator: LanguageStore.shared.isArabic ? "، " : ", "),
        steps: [page("/payroll/leave")])
    case .tasks:
      let plan = model.tasks.plan
      let steps = (plan.overdue + plan.today).prefix(5).map { task in
        AssistantStep(
          id: "task:\(task.id)", title: task.title, button: AssistantVerb.open, icon: .listChecks, tint: .teal,
          act: .task(task.id))
      }
      return AssistantReply(
        text: t(
          "Tasks due today: {today}. Late: {late}.", ["today": "\(plan.today.count)", "late": "\(plan.overdue.count)"]),
        steps: steps.isEmpty ? [page("tasks")] : steps)
    default: break
    }
    guard books else { return closed }
    let format = one.format
    switch figure {
    case .cash:
      // The whole ledger, worked out off the screen's thread.
      let cash = await HomeMoney.cashPrepared(one)
      return AssistantReply(
        text: t("You have {amount} in the bank and cash.", ["amount": format.acMoney(cash)]),
        steps: [page("/banking")])
    case .owed:
      let owed = AssistantDay.written(AssistantDay.open("invoice", one), one)
      let late = AssistantDay.written(AssistantDay.open("invoice", one, late: true), one)
      var lines: [String] = []
      if let owed { lines.append(t("Clients owe you {amount}.", ["amount": owed])) }
      if let late { lines.append(t("{amount} of it is late.", ["amount": late])) }
      // Who owes the most, each once with all they owe.
      var most: [String] = []
      for each in AssistantDay.debtors("invoice", one) where !each.id.isEmpty && !most.contains(each.id) {
        most.append(each.id)
        if most.count == 3 { break }
      }
      let clients = most.map { id in
        client(id, detail: AssistantDay.written(AssistantDay.open("invoice", one, of: id), one) ?? "")
      }
      return AssistantReply(
        text: lines.isEmpty ? t("No client owes you anything.") : lines.joined(separator: " "),
        steps: clients + [page("/invoices?status=unpaid")])
    case .overdue:
      let late = AssistantDay.written(AssistantDay.open("invoice", one, late: true), one)
      return AssistantReply(
        text: late.map { t("{amount} is late from your clients.", ["amount": $0]) } ?? t("No invoice is late."),
        steps: [page("/invoices?status=overdue")])
    case .bills:
      let owed = AssistantDay.written(AssistantDay.open("bill", one), one)
      return AssistantReply(
        text: owed.map { t("You have {amount} of bills to pay.", ["amount": $0]) } ?? t("You have no bills to pay."),
        steps: [page("/bills?status=unpaid")])
    case .sales:
      let money = AssistantDay.dayMoney(one)
      let sales = AssistantDay.written(money.sales, one) ?? format.money(0)
      var text = t("You invoiced {amount} this month.", ["amount": sales])
      if let before = AssistantDay.written(money.salesBefore, one) {
        text += " " + t("By this day last month it was {amount}.", ["amount": before])
      }
      return AssistantReply(text: text, steps: [page("/invoices")])
    case .profit, .spent: return await month(figure)
    case .leave, .tasks: return closed
    }
  }

  /// This month's profit, or what was spent in it, as the profit and loss report has them: the
  /// ledger is added up off the screen's thread.
  private func month(_ figure: AssistantFigure) async -> AssistantReply {
    let ledger = await AcBooksCache.prepared(one)
    let range = AcDate.presetRange("this-month", ISODates.today())
    let result = await Task.detached(priority: .userInitiated) {
      let special = AcSpecial(ledger.accounts, template: ledger.settings.template)
      return AcStatements.profitOrLoss(ledger.lines, ledger.accounts, range, special)
    }.value
    let format = one.format
    let income = result.revenue.total + result.otherIncome.total
    // Costs are kept as minus figures: what is left of the income is the profit.
    let costs = income - result.profit
    let report = page("/reports/profit-and-loss")
    // Staff and viewers have no payroll on their phone: said, as the report's own page says it.
    let part = suite.role == .staff || suite.role == .viewer
    let note = part ? " " + t("Payroll isn’t included in what you see.") : ""
    if income == 0, costs == 0 {
      return AssistantReply(text: t("Nothing is in the books for this month yet."), steps: [report])
    }
    if figure == .spent {
      return AssistantReply(
        text: t("This month you spent {amount}.", ["amount": format.acMoney(costs)]) + note,
        steps: [report, page("/expenses")])
    }
    let parts = ["income": format.acMoney(income), "costs": format.acMoney(costs)]
    if result.profit < 0 {
      let loss = parts.merging(["amount": format.acMoney(-result.profit)]) { _, new in new }
      return AssistantReply(
        text: t("This month shows a loss of {amount}: income {income}, costs {costs}.", loss) + note,
        steps: [report])
    }
    let profit = parts.merging(["amount": format.acMoney(result.profit)]) { _, new in new }
    return AssistantReply(
      text: t("This month’s profit is {amount}: income {income}, costs {costs}.", profit) + note, steps: [report])
  }

  /// A contact's row. One archived says so, when the row says nothing else: two of a name are told apart.
  private func client(_ id: String, detail: String, vendor: Bool = false) -> AssistantStep {
    var detail = detail
    if detail.isEmpty, one.record(.clients, id)?.flag("archived") == true { detail = t("Archived") }
    return AssistantStep(
      id: "contact:\(id)", title: one.contactName(id), detail: detail, button: AssistantVerb.open, icon: .users,
      tint: vendor ? .amber : .primary, act: .route(.contact(vendor ? .vendor : .customer, id: id)))
  }

  /// Someone else's name in part: who is known by the words that fit, for the person to say.
  private func unsure(_ said: String, _ name: String) -> String {
    t("I don’t know “{text}”. Did you mean {name}?", ["text": said, "name": name])
  }

  private func balance(_ name: String, said: String) async -> AssistantReply {
    guard books else { return closed }
    let found = await match(name, [.customer, .vendor])
    guard let first = found.first else { return notFound(name) }
    var ids: [(id: String, vendor: Bool)] = []
    for each in found where !ids.contains(where: { $0.id == each.id }) { ids.append((each.id, each.kind == .vendor)) }
    if ids.count > 1 { return which(ids) }
    let shown = one.contactName(first.id)
    // "Noor Pharmacy" is not Noor Clinic: nobody is told what another one owes as if it were theirs.
    let heard = await nameSaid(name, of: first, in: said)
    guard isWhole(heard, first.id) else {
      return AssistantReply(
        text: unsure(heard, shown), steps: [client(first.id, detail: "", vendor: first.kind == .vendor)])
    }
    // Both a client and a vendor: what they owe is the client's side, and so is its statement.
    let vendor = !found.contains { $0.id == first.id && $0.kind == .customer }
    return owes(first.id, vendor: vendor)
  }

  /// "What do they owe?": the client or vendor of the page the panel was opened on.
  private func whose(_ said: String, path: String) -> AssistantReply {
    guard books else { return closed }
    let about = subject(of: path)
    guard AssistantParser.points(said), let id = about.contact else {
      return AssistantReply(text: t("Whose? Say the client’s name."))
    }
    return owes(id, vendor: about.vendor)
  }

  /// What is open with one contact: the totals, how many invoices and how late, the last payment,
  /// then the invoices themselves and their statement.
  private func owes(_ id: String, vendor: Bool) -> AssistantReply {
    let shown = one.contactName(id)
    let format = one.format
    let today = ISODates.today()
    let owed = AssistantDay.debtors("invoice", one).filter { $0.id == id }
    var lines: [String] = []
    if let amount = AssistantDay.written(AssistantDay.open("invoice", one, of: id), one) {
      lines.append(t("{name} owes you {amount}.", ["name": shown, "amount": amount]))
    }
    if let amount = AssistantDay.written(AssistantDay.open("bill", one, of: id), one) {
      lines.append(t("You owe {name} {amount}.", ["name": shown, "amount": amount]))
    }
    if lines.isEmpty { lines.append(t("Nothing is open with {name}.", ["name": shown])) }
    // The oldest due first.
    let open = invoices(of: id)
    if let oldest = open.first {
      lines.append(tp(open.count, "{count} invoice is open.", "{count} invoices are open."))
      let late = Self.daysLate(oldest, today: today)
      if late > 0, open.count == 1 {
        lines.append(tp(late, "It is {count} day late.", "It is {count} days late."))
      } else if late > 0 {
        lines.append(tp(late, "The oldest is {count} day late.", "The oldest is {count} days late."))
      }
    }
    if let last = lastPayment(of: id, out: false) {
      lines.append(
        t(
          "Their last payment was {amount} on {date}.",
          ["amount": format.money(last.num("amount"), last.text("currency")), "date": format.date(last.str("date"))]))
    }
    let paysThem = one.record(.clients, id).map { CtContacts.isVendor($0) } ?? vendor
    if paysThem, let last = lastPayment(of: id, out: true) {
      lines.append(
        t(
          "You last paid them {amount} on {date}.",
          ["amount": format.money(last.num("amount"), last.text("currency")), "date": format.date(last.str("date"))]))
    }
    var steps: [AssistantStep] = []
    for doc in open.prefix(3) {
      let late = Self.daysLate(doc, today: today)
      var when = ""
      if late > 0 {
        when = tp(late, "{count} day late", "{count} days late")
      } else if let due = doc.text("dueDate") {
        when = t("Due {date}", ["date": format.date(due)])
      }
      let left = format.money(doc.obj("totals")?.num("balance") ?? 0, doc.text("currency"))
      steps.append(
        AssistantStep(
          id: "open:\(doc.rid)", title: doc.text("number") ?? t("Draft"),
          detail: [left, when].filter { !$0.isEmpty }.joined(separator: " · "), button: AssistantVerb.open,
          icon: .fileText, tint: late > 0 ? .red : .primary, act: .route(.salesDocument(.invoice, id: doc.rid))))
    }
    let kind: ContactKind = vendor ? .vendor : .customer
    steps.append(
      AssistantStep(
        id: "statement:\(id)", title: t("Statement"), detail: shown, button: AssistantVerb.open, icon: .fileText,
        tint: .gray, act: .path(Route.contact(kind, id: id).path + "?tab=statement")))
    if let most = owed.first, suite.access(.books).canEdit {
      if let doc = open.first {
        steps.append(
          AssistantStep(
            id: "remind:\(id)", title: t("Remind {name} to pay", ["name": shown]), detail: doc.str("number"),
            button: t("Send reminder"), icon: .bellRing, tint: .red,
            act: .send(document: doc.rid, .email(reminder: true))))
      }
      steps.append(
        AssistantStep(
          id: "pay:\(id)", title: t("Record payment received"),
          detail: format.money(most.amount, most.currency), button: AssistantVerb.record, icon: .banknote,
          tint: .green,
          act: .create(
            AssistantDraft(kind: "payment_in", name: shown, amount: most.amount, currency: most.currency),
            contact: id)))
    }
    steps.append(client(id, detail: "", vendor: vendor))
    return AssistantReply(text: lines.joined(separator: " "), steps: steps)
  }

  /// How many days past its due date an invoice is; 0 when it is not late, or has no due date.
  private static func daysLate(_ doc: JSONValue, today: String) -> Int {
    guard let due = doc.text("dueDate"), let days = ISODates.daysBetween(due, today) else { return 0 }
    return max(0, days)
  }

  /// The newest payment a contact made, or one made to them (`out`): not a voided one, nor a credit
  /// note set against an invoice.
  private func lastPayment(of id: String, out: Bool) -> JSONValue? {
    let theirs = one.records(.payments).filter { payment in
      payment.str("clientId") == id && !payment.flag("voided") && payment.str("method") != "credit_note"
        && (payment.str("direction") == "out") == out
    }
    return theirs.max { $0.str("date") < $1.str("date") }
  }

  /// Several are as likely: which one?
  private func which(_ ids: [(id: String, vendor: Bool)]) -> AssistantReply {
    AssistantReply(
      text: t("I found more than one. Which do you mean?"),
      steps: ids.prefix(6).map { client($0.id, detail: "", vendor: $0.vendor) })
  }

  private func notFound(_ name: String) -> AssistantReply {
    AssistantReply(text: t("I couldn’t find “{text}” in this company.", ["text": name]))
  }

  // MARK: The page it was asked on

  /// What the page at `path` is about, of what this person may open: an invoice's or a quote's page,
  /// a client's or a vendor's. Nothing for any other page.
  func subject(of path: String) -> AssistantSubject {
    switch Route(path: path) {
    case .salesDocument(let kind, let id) where kind == .invoice || kind == .quote:
      guard books, let doc = one.record(.documents, id), doc.str("type") == (kind == .quote ? "quote" : "invoice")
      else { return AssistantSubject() }
      return AssistantSubject(document: doc, contact: doc.text("clientId"))
    case .contact(let kind, let id):
      guard books || suite.access(.crm).canOpen, let contact = one.record(.clients, id) else {
        return AssistantSubject()
      }
      return AssistantSubject(contact: contact.rid, vendor: kind == .vendor)
    default: return AssistantSubject()
    }
  }

  // MARK: What can be asked

  /// What it can do, by what this person may open: a line each, asked with a tap.
  private func help() -> AssistantReply {
    var steps: [AssistantStep] = []
    func example(_ area: String, _ sentence: String, _ icon: Icon) {
      steps.append(
        AssistantStep(
          id: "try:\(steps.count)", title: sentence, detail: area, button: t("Try"), icon: icon, tint: .violet,
          act: .ask(sentence)))
    }
    let edits = suite.access(.books).canEdit
    example(t("Your day"), t("What should I do next?"), .sun)
    if books { example(t("Money"), t("How much do clients owe me?"), .banknote) }
    if edits { example(t("Invoices"), t("Make a new invoice"), .fileText) }
    if edits { example(t("Late payers"), t("Remind late clients to pay"), .bellRing) }
    if suite.opensPeople { example(t("People"), t("Who is on leave today?"), .users) }
    if suite.access(.compliance).canOpen { example(t("Papers"), t("What is expiring soon?"), .fileBadge) }
    if books || suite.access(.inventory).canOpen { example(t("Stock"), t("What is low on stock?"), .boxes) }
    if model.tasks.me != nil { example(t("Tasks"), t("What are my tasks today?"), .listChecks) }
    return AssistantReply(
      text: t("I answer from your records, open pages and fill in forms for you to check. Tap one to try it."),
      steps: steps)
  }

  // MARK: Papers that expire

  private static let papersPage = "/compliance/documents"

  /// A paper asked about, with the days left to its expiry (fewer than none once it has expired).
  private struct Paper: Sendable {
    let entry: SuEntry
    let days: Int
    /// Its name, and whose it is when it is not the company's own.
    let name: String
    /// What it may be called by: its title and kind, and whose it is, in each language.
    let names: [String]
  }

  /// When papers expire ("when does the trade licence expire", "what is expiring"): the soonest
  /// first, six at most, each with Renew for those who may renew it. `said` is the kind of paper or
  /// whose it is; with nothing said, those to renew within 60 days. An employee's paper and a
  /// confidential one are only for those who open Maham People, as on Today.
  private func papers(_ said: String) async -> AssistantReply {
    guard suite.access(.compliance).canOpen else { return closed }
    let today = ISODates.today()
    let register = SuRegister(one, today: today)
    let gate = SuPaperGate(model)
    let people = suite.opensPeople
    let hidden: Set<String> =
      people
      ? []
      : Set(
        register.documents
          .filter { !$0.str("employeeId").isEmpty || $0["confidential"]?.bool == true }
          .map(\.rid))
    var staff: [String: JSONValue] = [:]
    for person in register.employees { staff[person.rid] = person }
    var clients: [String: JSONValue] = [:]
    if register.extras {
      for client in one.records(.clients) { clients[client.rid] = client }
    }
    var all: [Paper] = []
    for entry in register.entries {
      guard let expiry = entry.expiryDate, let days = ISODates.daysBetween(today, expiry), gate.shows(entry)
      else { continue }
      if !people {
        if entry.employeeId != nil { continue }
        if let id = entry.recordId, hidden.contains(id) { continue }
      }
      let title = SuCompliance.title(entry)
      var names = [title, SuDocTypes.label(entry.type), entry.ownerName]
      if let id = entry.employeeId, let person = staff[id] { names += [person.str("name"), person.str("nameAr")] }
      if let id = entry.clientId, let client = clients[id] { names += [client.str("name"), client.str("nameAr")] }
      if let vehicle = register.vehicle(entry.vehicleId) { names += [vehicle.str("plate"), vehicle.str("model")] }
      var name = title
      if entry.ownerType == "company" {
        names += [register.company?.str("name") ?? "", register.company?.str("nameAr") ?? ""]
      } else {
        let owner = register.owner(entry, clients: clients)
        if !owner.isEmpty { name += " · " + owner }
      }
      all.append(Paper(entry: entry, days: days, name: name, names: names.filter { !$0.isEmpty }))
    }
    // A company has a few papers for each employee: looked through off the screen's thread.
    let known = all
    let found = await Task.detached(priority: .userInitiated) {
      known.filter { paper in
        said.isEmpty ? paper.days <= 60 : AssistantPapers.fits(said, type: paper.entry.type, names: paper.names)
      }
      .sorted { ($0.days, $0.name) < ($1.days, $1.name) }
    }.value
    guard let first = found.first else {
      var none = t("No paper expires in the next 60 days.")
      if !said.isEmpty { none = t("I found no paper with an expiry date for “{text}”.", ["text": said]) }
      return AssistantReply(text: none, steps: [page(Self.papersPage)])
    }
    var text = expires(first)
    if found.count > 1 {
      var count = tp(found.count, "{count} paper needs renewing soon.", "{count} papers need renewing soon.")
      if !said.isEmpty { count = tp(found.count, "I found {count} paper.", "I found {count} papers.") }
      text = count + " " + t("The soonest: {paper}", ["paper": text])
    }
    var steps = found.prefix(6).map { paperRow($0) }
    if found.count > 6 { steps.append(page(Self.papersPage)) }
    return AssistantReply(text: text, steps: steps)
  }

  /// "Commercial licence expires on 14 Feb 2027, in 52 days."
  private func expires(_ paper: Paper) -> String {
    let vars = ["paper": paper.name, "date": one.format.date(paper.entry.expiryDate ?? "")]
    if paper.days == 0 { return t("{paper} expires today.", vars) }
    if paper.days > 0 {
      return tp(
        paper.days, "{paper} expires on {date}, in {count} day.", "{paper} expires on {date}, in {count} days.", vars)
    }
    return tp(
      -paper.days, "{paper} expired on {date}, {count} day ago.", "{paper} expired on {date}, {count} days ago.", vars)
  }

  /// A paper's row. Renew opens its renewal form on the papers' page, for the person to fill in and
  /// save, when they may renew it there; else the paper opens.
  private func paperRow(_ paper: Paper) -> AssistantStep {
    let entry = paper.entry
    let date = one.format.date(entry.expiryDate ?? "")
    var when = t("Expires on {date}", ["date": date])
    if paper.days < 0 { when = t("Expired on {date}", ["date": date]) }
    func address(_ name: String, _ value: String) -> String {
      "\(Self.papersPage)?\(name)=\(value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? value)"
    }
    let renews = SwAccess(model, app: .compliance).edits && SwComplianceGate.renews(entry)
    var act: AssistantStep.Act = .path(Self.papersPage)
    var button = AssistantVerb.open
    if renews {
      act = .path(address("renew", entry.key))
      button = t("Renew")
    } else if let id = entry.recordId {
      act = .path(address("doc", id))
    } else if let id = entry.employeeId {
      act = .route(.employee(id: id))
    }
    var tint = RowTint.gray
    if paper.days <= 7 {
      tint = .red
    } else if paper.days <= 60 {
      tint = .amber
    }
    return AssistantStep(
      id: "paper:\(entry.key)", title: paper.name, detail: "\(when) · \(suDaysText(paper.days))",
      button: button, icon: .fileBadge, tint: tint, act: act)
  }

  // MARK: A word in answer

  /// What the assistant said last, and what it offered.
  private struct Offer {
    /// Its answer, when the phone worked it out.
    var reply: AssistantReply?
    /// An answer of the AI service, as it is read aloud.
    var words = ""
    var steps: [AssistantStep] = []
    /// The first step is the one it would start with.
    var leads = false
  }

  /// The last answer in the conversation. With none yet, the day's report is what shows.
  private var offered: Offer {
    let ai = model.ai
    let day = AssistantDay.ready(model) ? AssistantDay.steps(model, suite) : []
    let report = AssistantReply(text: AssistantDay.greeting(model), report: true)
    guard let turn = ai.turns.last(where: { $0.role == .model }) else { return Offer(reply: report, steps: day) }
    guard let reply = ai.replies[turn.id] else { return Offer(words: AIMarkdown.spoken(turn.text)) }
    if reply.report { return Offer(reply: reply, steps: day) }
    return Offer(reply: reply, steps: reply.steps, leads: reply.leads)
  }

  /// The step "yes" or "the second one" means, of those just offered: nil when it is not clear which.
  private func chosen(_ control: AssistantControl, among offer: Offer) -> AssistantStep? {
    switch control {
    case .yes: return offer.steps.count == 1 || offer.leads ? offer.steps.first : nil
    case .choose(let number): return offer.steps.indices.contains(number - 1) ? offer.steps[number - 1] : nil
    default: return nil
    }
  }

  /// A word said in answer to the assistant ("yes", "the first one", "later", "go back", "repeat",
  /// "stop"): done here, and never sent anywhere.
  private func answer(_ control: AssistantControl, said: String, path: String) async -> AssistantReply {
    let ai = model.ai
    let offer = offered
    switch control {
    case .yes, .choose:
      // "OK", said after something was opened: it is not opened a second time.
      if control == .yes, offer.reply?.act != nil { return AssistantReply(text: t("OK.")) }
      if let step = chosen(control, among: offer) { return doing(step) }
      if !offer.steps.isEmpty {
        return AssistantReply(text: t("Which one?"), steps: Array(offer.steps.prefix(6)))
      }
      // "OK", with nothing to say yes to.
      if control == .yes { return AssistantReply(text: t("OK.")) }
      return AssistantReply(text: t("There is nothing to choose from here. Say what you need."))
    case .no: return AssistantReply(text: t("OK."))
    case .next, .later:
      // Taken through the day, the step in the bar is put off, as its Later button does. Else "next"
      // and "later" put off the step just suggested.
      let day = AssistantDay.ready(model) ? AssistantDay.steps(model, suite) : []
      if ai.guiding, let first = day.first {
        AssistantLater.shared.putOff(first)
      } else if offer.leads, let first = offer.steps.first {
        AssistantLater.shared.putOff(first)
      }
      return await reply(to: .next, said: said, path: path)
    case .back:
      guard !router.path.isEmpty else { return AssistantReply(text: t("There is no page to go back to here.")) }
      // The panel goes, then the page under it: a form with changes asks first.
      ai.close { [router] in router.guarded { router.back() } }
      return AssistantReply(text: t("Going back."))
    case .repeat:
      if var again = offer.reply {
        // Said again, not done again.
        again.act = nil
        again.aloud = true
        return again
      }
      guard !offer.words.isEmpty else { return AssistantReply(text: t("There is nothing to say again yet.")) }
      return AssistantReply(text: offer.words, aloud: true)
    case .stop:
      ai.speaker.stop()
      ai.guiding = false
      return AssistantReply(text: t("OK."))
    }
  }

  /// A step chosen by a word, done as its button does it.
  private func doing(_ step: AssistantStep) -> AssistantReply {
    var text = t("OK: {step}.", ["step": step.title])
    switch step.act {
    case .send: text = t("Here is the message. Check it, then send it.")
    case .create(let draft, _):
      let form = creatable(draft.kind).map { t($0.command) } ?? step.title
      text = t("I opened {form}. Check it, then tap Save.", ["form": form])
    case .guide: text = t("OK. One step at a time.")
    case .path, .route, .task, .found, .ask: break
    }
    return AssistantReply(text: text, steps: [step], act: step.act)
  }

  // MARK: Pages

  /// A page's row, named as the search names it.
  private func page(_ path: String) -> AssistantStep {
    AssistantStep(
      id: "page:\(path)", title: title(of: path), button: AssistantVerb.open, icon: .arrowRight, tint: .gray, act: .path(path))
  }

  private func title(of path: String) -> String {
    if path == "tasks" { return t("Tasks") }
    let bare = AssistantBrain.bare(path)
    if let entry = catalog.entries.first(where: { AssistantBrain.bare($0.to) == bare && $0.kind != .action }) {
      return entry.title
    }
    return t(Route(path: path).titleKey)
  }

  private static func bare(_ path: String) -> String { String(path.prefix { $0 != "?" }) }

  /// The pages and actions this person may open.
  private var catalog: SearchCatalog {
    SearchCatalog.make(
      SearchAccess(suite: suite, model: model), current: suite.currentApp(path: Route.home.path).id, flags: suite.flags,
      chequePrinting: one.company?["chequePrinting"]?.bool == true)
  }

  private func open(_ path: String) -> AssistantReply {
    if path != "tasks" {
      let route = Route(path: path)
      if case .notFound = route { return AssistantReply(text: t("I don’t know that page.")) }
      // People's pages say nothing to those they are closed to; the page itself has its own gate too.
      if !suite.opensPeople, SearchSources.isPeopleItem(kind: .page, to: path) { return closed }
    }
    return AssistantReply(text: t("Opening {page}.", ["page": title(of: path)]), act: .path(path))
  }

  // MARK: Finding

  private func find(_ text: String) async -> AssistantReply {
    let access = SearchAccess(suite: suite, model: model)
    let index = SearchRecordIndex.shared
    let now = one.revision
    index.refresh(model, people: access.people)
    // The index may still be on its way: after opening the app, or with something just added.
    for _ in 0..<200 where !index.covers(now) { try? await Task.sleep(for: .milliseconds(15)) }
    let (hits, sure) = await search(text, people: access.people)
    guard let first = hits.first else { return notFound(text) }
    let format = one.format
    let shown = Array(hits.prefix(6))
    let stock = onHand(shown)
    let steps = shown.map { entry in
      AssistantStep(
        id: entry.key, title: entry.title,
        detail: [
          entry.subtitle ?? "", entry.amount.map { format.money($0.value, $0.currency) } ?? "",
          stock[entry.key].map { t("{quantity} on hand", ["quantity": $0]) } ?? "",
        ]
        .filter { !$0.isEmpty }.joined(separator: " · "),
        button: AssistantVerb.open, icon: AssistantBrain.icon(entry), tint: .primary, act: .found(entry))
    }
    // "How many chairs do we have?": the one item found, with how many there are.
    var counted: String?
    if hits.count == 1, let left = stock[first.key] {
      counted = t("{item}: {quantity} on hand.", ["item": first.title, "quantity": left])
    }
    if hits.count == 1, sure {
      // The count stays a moment over the item as it opens.
      return AssistantReply(
        text: counted ?? t("Opening {page}.", ["page": first.title]), steps: steps, act: .found(first),
        stays: counted != nil)
    }
    return AssistantReply(
      text: counted ?? t("Here is what I found for “{text}”.", ["text": text]), steps: steps)
  }

  /// How many are on hand of the items kept in stock among what is found, by their keys ("12 pcs"),
  /// for those who may see the stock.
  private func onHand(_ entries: [SearchEntry]) -> [String: String] {
    guard books || suite.access(.inventory).canOpen else { return [:] }
    let ids = entries.filter { $0.kind == .item }.map { String($0.key.dropFirst("item:".count)) }
    let items = ids.compactMap { one.record(.products, $0) }.filter { InvKind($0) == .stock }
    // The levels add up every movement: only when an item kept in stock is found.
    guard !items.isEmpty else { return [:] }
    let inventory = InvInventoryCache.inventory(one)
    var out: [String: String] = [:]
    for item in items {
      let unit = InvText.unit(item, company: one.company)
      out["item:\(item.rid)"] = InvText.quantity(inventory.level(item.rid)?.quantity ?? 0, unit: unit, one.format)
    }
    return out
  }

  /// Words said of many as an item is named: "chairs" is "chair", "boxes" is "box". Nil when
  /// nothing changes.
  private static func singular(_ text: String) -> String? {
    let words = text.split(separator: " ").map { word -> String in
      let low = word.lowercased()
      if low.count > 4, low.hasSuffix("es"), ["x", "s", "h"].contains(where: { low.dropLast(2).hasSuffix($0) }) {
        return String(word.dropLast(2))
      }
      if low.count > 3, low.hasSuffix("s"), !low.hasSuffix("ss") { return String(word.dropLast()) }
      return String(word)
    }
    let made = words.joined(separator: " ")
    return made == text ? nil : made
  }

  /// What the index and the pages have for the words now. Not `sure` when someone is found by a
  /// name that is theirs only in part: shown, never opened by itself.
  private func search(_ text: String, people: Bool) async -> (hits: [SearchEntry], sure: Bool) {
    let index = SearchRecordIndex.shared
    let lists = [index.entries ?? [], catalog.entries]
    let hits = await Task.detached(priority: .userInitiated) {
      SearchRank.search(lists, text).filter { people || !SearchSources.isPeopleItem($0) }
    }.value
    guard hits.isEmpty else { return (hits, true) }
    // "How many chairs do we have?": the item is named "chair". Shown, never opened by itself.
    if let single = Self.singular(text) {
      let items = await Task.detached(priority: .userInitiated) {
        SearchRank.search(lists, single).filter { $0.kind == .item }
      }.value
      if !items.isEmpty { return (items, false) }
    }
    // Said in the other language's letters, or not quite right. A client who is a vendor too is found once.
    var keys: [String] = []
    var sure = true
    for name in await match(text, [.customer, .vendor, .employee]) {
      let key = "\(name.kind == .employee ? "employee" : "contact"):\(name.id)"
      if !keys.contains(key) { keys.append(key) }
      if !isWhole(text, name.id) { sure = false }
    }
    return (keys.prefix(5).compactMap { index.byKey[$0] }, sure)
  }

  private static func icon(_ entry: SearchEntry) -> Icon {
    switch entry.kind {
    case .page, .action: .arrowRight
    case .employee, .elsewhere: .idCard
    case .item: .boxes
    case .file: .fileBadge
    default: entry.key.hasPrefix("contact:") ? .users : .fileText
    }
  }

  // MARK: A record, and what to do with it

  /// An invoice sent and not paid in full, or a bill (`type`) received and not paid in full.
  private func isOpen(_ doc: JSONValue, _ type: String = "invoice") -> Bool {
    let status = doc.str("status")
    return doc.str("type") == type && (status == "sent" || status == "partial")
      && (doc.obj("totals")?.num("balance") ?? 0) > 0
  }

  /// A client's open invoices, or a vendor's open bills (`type`), the oldest due first.
  private func invoices(of clientId: String, _ type: String = "invoice") -> [JSONValue] {
    one.records(.documents).filter { $0.str("clientId") == clientId && isOpen($0, type) }.sorted { ($0.text("dueDate") ?? $0.str("issueDate")) < ($1.text("dueDate") ?? $1.str("issueDate")) }
  }

  /// Invoices and quotes with the number said ("INV-0107", "107"): what can be sent to a client. Or
  /// the documents of other `kinds`: a bill is known by the number on the vendor's own paper too.
  private func numbered(_ said: String, kinds: [String] = ["invoice", "quote"]) -> [JSONValue] {
    let company = one.company ?? .object([:])
    var rules: [String: NumberingRule] = [:]
    for kind in kinds { rules[kind] = DcRules.rule(company, kind) }
    let found = one.records(.documents).filter { doc in
      guard let rule = rules[doc.str("type")] else { return false }
      if doc.str("type") == "bill", SaidNumber.isReference(said, doc.str("vendorReference")) { return true }
      let client = one.record(.clients, doc.str("clientId"))?.str("number") ?? ""
      return SaidNumber.means(said, doc.str("number"), issued: doc.str("issueDate"), client: client, rule: rule)
    }
    let whole = found.filter { SaidNumber.isWhole(said, $0.str("number")) }
    return whole.isEmpty ? found : whole
  }

  /// The letters documents' numbers are written with ("inv", "quo").
  private var numberLetters: Set<String> {
    one.memo("assistant.numberLetters") {
      var letters: Set<String> = []
      for doc in one.records(.documents) where ["invoice", "quote"].contains(doc.str("type")) {
        letters.formUnion(SaidNumber.parts(doc.str("number")).letters)
      }
      return letters
    }
  }

  /// The documents meant by a number, alone or among other words ("Blue Harbour about 107"): the number
  /// says which one, the name whose. Not `sure` when something else said doesn't fit: then the person
  /// chooses, and nothing opens by itself. Nil when no number is said, or it is part of a client's name.
  private func numbered(among text: String, said: String, _ action: AssistantRecordAction) async
    -> (documents: [JSONValue], sure: Bool)?
  {
    // "Payment", "invoice": what is meant, not whose it is.
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
      .filter { $0.contains(where: \.isNumber) || Self.paper(in: $0) == nil }
    guard words.contains(where: { $0.contains(where: \.isNumber) }) else { return nil }
    // "Area 51 Trading" is a client, not a document.
    var inNames: Set<String> = []
    for name in await match(text, [.customer]) {
      guard let client = one.record(.clients, name.id) else { continue }
      inNames.formUnion(SaidNumber.parts("\(client.str("name")) \(client.str("nameAr"))").digits)
    }
    func isName(_ place: Range<Int>) -> Bool {
      SaidNumber.parts(words[place].joined(separator: " ")).digits.allSatisfy { inNames.contains($0) }
    }
    let letters = numberLetters
    var places: [Range<Int>] = []
    for index in words.indices where words[index].contains(where: \.isNumber) {
      if let last = places.last, last.upperBound == index, !isName(last) {
        // "INV 2026 0107"
        places[places.count - 1] = last.lowerBound..<(index + 1)
      } else if index > 0, letters.contains(SearchNormalize.compact(words[index - 1])) {
        places.append((index - 1)..<(index + 1))
      } else {
        places.append(index..<(index + 1))
      }
    }
    guard let place = places.first(where: { $0.count == words.count || !isName($0) }) else { return nil }
    var found = numbered(words[place].joined(separator: " "))
    if place.count == words.count, found.isEmpty, isName(place) { return nil }
    var sure = true
    let others = (words[..<place.lowerBound] + words[place.upperBound...]).joined(separator: " ")
    if !others.isEmpty {
      let theirs = Set(await match(others, [.customer]).map(\.id))
      if theirs.isEmpty { sure = false } else { found = found.filter { theirs.contains($0.str("clientId")) } }
    }
    // "Quote 7" is not invoice 7.
    if let kind = Self.paper(in: said) {
      let same = found.filter { $0.str("type") == kind }
      // A reminder is of a payment, and says so.
      if !same.isEmpty { found = same } else if action != .remind || !kind.hasPrefix("payment") { sure = false }
    }
    return (found, sure)
  }

  /// The kind of document the words name, if any.
  private static func paper(in text: String) -> String? {
    guard let kind = AssistantParser.subject(of: text)?.create, papers.contains(kind) else { return nil }
    return kind
  }

  private static let papers: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "recurring", "bill", "purchase_order",
    "vendor_credit", "payment_in", "payment_out", "expense",
  ]

  private var lookOnly: AssistantReply { AssistantReply(text: t("You can look at this company, not change it.")) }

  /// The records of Maham Books among what is found, by the start of their keys (`SearchSources`).
  private static let booksKeys = ["document:", "payment:", "expense:", "asset:", "security:", "contact:"]

  /// Nothing is deleted here: the record is found, for the person to delete on its page, if they may.
  private func delete(_ text: String) async -> AssistantReply {
    let apps: [SuiteAppID] = [.books, .people, .crm, .compliance, .inventory]
    let nowhere = suite.readOnly || !apps.contains { suite.access($0).canEdit }
    let how = AssistantReply(
      text: t("I don’t delete anything myself. Open the record: Delete is in its “⋯” menu."))
    if text.isEmpty { return nowhere ? lookOnly : how }
    var reply = await find(text)
    reply.act = nil
    // Nothing by that name or number: said as it is.
    guard !reply.steps.isEmpty else { return reply }
    // Books' records, for someone who may only look at them: their menu has no Delete.
    let ofBooks = reply.steps.allSatisfy { step in Self.booksKeys.contains { step.id.hasPrefix($0) } }
    let looks = nowhere || (ofBooks && !suite.access(.books).canEdit)
    reply.text = looks ? lookOnly.text : how.text
    return reply
  }

  private func record(_ text: String, _ action: AssistantRecordAction, said: String, path: String = "") async
    -> AssistantReply
  {
    if action == .delete { return await delete(text) }
    if action == .convert { return await convert(text, path: path) }
    guard books else { return closed }
    guard suite.access(.books).canEdit else { return lookOnly }
    let mode: DcSendState.Mode = action == .whatsapp ? .whatsapp : .email(reminder: action == .remind)
    var documents: [JSONValue] = []
    var sure = true
    // Asked instead of anything else, when a word of the name said is not the client's.
    var doubt: String?
    // "Send it", "remind them": the invoice or quote of the page the panel was opened on, or its client.
    var pointed = ""
    if text.isEmpty, AssistantParser.points(said) {
      let about = subject(of: path)
      if let doc = about.document {
        documents = [doc]
      } else if !about.vendor {
        pointed = about.contact ?? ""
      }
    }
    if let named = await numbered(among: text, said: said, action) {
      // Never another invoice than the one named.
      if named.documents.isEmpty { return notFound(text) }
      documents = named.documents
      sure = named.sure
    }
    if action == .remind, let first = documents.first {
      let invoices = documents.filter { $0.str("type") == "invoice" }
      documents = invoices.filter { isOpen($0) }
      if documents.isEmpty { return noReminder(invoices.first ?? first) }
      // Another client's invoice has the same number: the person says which.
      if Set(invoices.map { $0.str("clientId") }).count > 1 { sure = false }
    }
    if documents.isEmpty {
      var who = pointed
      if who.isEmpty {
        if text.isEmpty {
          guard action == .remind else {
            return AssistantReply(text: t("Which invoice? Say its number or the client."))
          }
          // Those put off too: they are asked for now.
          let late = AssistantDay.steps(model, suite, all: true).filter { $0.id.hasPrefix("remind:") }
          return late.isEmpty
            ? AssistantReply(text: t("No invoice is late."))
            : AssistantReply(text: t("These clients are late. Who should I remind?"), steps: Array(late.prefix(6)))
        }
        // The clients of now first; an archived one may still owe.
        var found = await match(text, [.customer], current: true)
        if found.isEmpty { found = await match(text, [.customer]) }
        if found.isEmpty { return notFound(text) }
        // "Invoice 180" is not another invoice of the client "Cafe 180": the person says if it is meant.
        if SaidNumber.parts(text).letters.isEmpty { sure = false }
        if found.count > 1 { return which(found.map { ($0.id, false) }) }
        who = found[0].id
        // "Harbour Lights" is not Blue Harbour: no message is made ready for another client than the one said.
        if !isWhole(text, who) {
          sure = false
          doubt = unsure(text, one.contactName(who))
        }
      }
      let id = who
      let name = one.contactName(id)
      documents = invoices(of: id)
      if documents.isEmpty, action != .remind {
        // None waits to be paid: the one just made and still a draft is meant, else the newest ones.
        let all = one.records(.documents).filter { doc in
          doc.str("clientId") == id && doc.str("type") == "invoice" && doc.str("status") != "void"
        }.sorted { $0.str("issueDate") > $1.str("issueDate") }
        let drafts = all.filter { $0.str("status") == "draft" }
        documents = drafts.isEmpty ? all : drafts
        sure = false
      }
      if documents.isEmpty {
        var none = t("{name} has no invoice yet.", ["name": name])
        if action == .remind { none = t("{name} has no open invoice.", ["name": name]) }
        return AssistantReply(text: doubt ?? none, steps: [client(id, detail: "")])
      }
      if action == .remind { documents = [documents[0]] }
    }
    let format = one.format
    // Numbered when it is issued: only the person issues it, on its page.
    func waits(_ doc: JSONValue) -> Bool {
      action != .remind && DcRules.waitsForNumber(company: one.company, doc)
    }
    func step(_ doc: JSONValue) -> AssistantStep {
      let quote = doc.str("type") == "quote"
      return AssistantStep(
        id: "send:\(doc.rid)", title: "\(doc.text("number") ?? t("Draft")) · \(one.contactName(doc.text("clientId")))",
        detail: format.money(doc.obj("totals")?.num("total") ?? 0, doc.text("currency")),
        button: waits(doc) ? AssistantVerb.open : action == .remind ? t("Send reminder") : t("Send"), icon: .send,
        tint: .primary,
        act: waits(doc)
          ? .route(.salesDocument(quote ? .quote : .invoice, id: doc.rid)) : .send(document: doc.rid, mode))
    }
    if documents.count == 1 {
      let only = step(documents[0])
      if let doubt { return AssistantReply(text: doubt, steps: [only]) }
      if waits(documents[0]) {
        return AssistantReply(
          text: t("This one is still a draft. Open it, check it, then send it from its page: that issues it."),
          steps: [only])
      }
      if !sure { return AssistantReply(text: t("Is this the one you mean?"), steps: [only]) }
      return AssistantReply(
        text: t("Here is the message for {name}. Check it, then send it.", ["name": only.title]), steps: [only],
        act: only.act)
    }
    return AssistantReply(text: doubt ?? t("Which one should I send?"), steps: documents.prefix(6).map(step))
  }

  /// The quotes that show Convert to invoice on their page.
  private static let accepted: Set<String> = ["sent", "accepted"]

  /// The quotes made into an invoice ("invoiced"), or into a pro forma or an order ("converted"), already.
  private static let settled: Set<String> = ["invoiced", "converted"]

  /// A quote's row, opening its page.
  private func quoteRow(_ doc: JSONValue) -> AssistantStep {
    AssistantStep(
      id: "open:\(doc.rid)", title: "\(doc.text("number") ?? t("Draft")) · \(one.contactName(doc.text("clientId")))",
      detail: one.format.money(doc.obj("totals")?.num("total") ?? 0, doc.text("currency")),
      button: AssistantVerb.open, icon: .fileText, act: .route(.salesDocument(.quote, id: doc.rid)))
  }

  /// A quote is made an invoice by the person, on the quote's own page: the quote named by its
  /// number or its client is opened, and where Convert is is said. With nothing named, the quote of
  /// the page the panel was opened on.
  private func convert(_ text: String, path: String) async -> AssistantReply {
    guard books else { return closed }
    let quotes = one.records(.documents).filter { $0.str("type") == "quote" }
    func newest(_ list: [JSONValue]) -> [JSONValue] { list.sorted { $0.str("issueDate") > $1.str("issueDate") } }
    var found: [JSONValue] = []
    var sure = true
    if text.isEmpty {
      if let doc = subject(of: path).document, doc.str("type") == "quote" {
        found = [doc]
      } else {
        // Those that can be converted now, for the person to say which.
        let ready = newest(quotes.filter { Self.accepted.contains($0.str("status")) })
        return AssistantReply(
          text: t("Which quote? Say its number or the client."),
          steps: ready.isEmpty ? [page("/quotes")] : ready.prefix(6).map { quoteRow($0) })
      }
    } else {
      if text.contains(where: \.isNumber) { found = numbered(text, kinds: ["quote"]) }
      if found.isEmpty {
        // Not a quote's number: the client's quotes. The clients of now first.
        var theirs = await match(text, [.customer], current: true)
        if theirs.isEmpty { theirs = await match(text, [.customer]) }
        guard let first = theirs.first else { return notFound(text) }
        if theirs.count > 1 { return which(theirs.map { ($0.id, false) }) }
        // "Harbour Lights" is not Blue Harbour: their quote is shown, not opened.
        if !isWhole(text, first.id) { sure = false }
        found = quotes.filter { $0.str("clientId") == first.id }
        if found.isEmpty {
          return AssistantReply(
            text: t("{name} has no quote yet.", ["name": one.contactName(first.id)]),
            steps: [client(first.id, detail: "")])
        }
      }
    }
    // The one that can be converted now, before one still to be accepted, before one converted long ago.
    let ready = found.filter { Self.accepted.contains($0.str("status")) }
    let open = found.filter { !Self.settled.contains($0.str("status")) }
    let meant = newest(ready.isEmpty ? (open.isEmpty ? found : open) : ready)
    guard let doc = meant.first else { return notFound(text) }
    if meant.count > 1 {
      return AssistantReply(
        text: t("I found more than one. Which do you mean?"), steps: meant.prefix(6).map { quoteRow($0) })
    }
    let row = quoteRow(doc)
    guard suite.access(.books).canEdit else { return AssistantReply(text: lookOnly.text, steps: [row]) }
    let number = doc.text("number") ?? t("Draft")
    if Self.settled.contains(doc.str("status")) {
      return AssistantReply(text: t("{number} was converted already.", ["number": number]), steps: [row])
    }
    guard Self.accepted.contains(doc.str("status")) else {
      return AssistantReply(
        text: t(
          "{number} is not accepted yet. On its page, choose “Mark as accepted” in the “⋯” menu, then tap “Convert to invoice”.",
          ["number": number]),
        steps: [row])
    }
    if !sure { return AssistantReply(text: t("Is this the one you mean?"), steps: [row]) }
    return AssistantReply(
      text: t("I opened {number}. Tap “Convert to invoice” on its page.", ["number": number]), steps: [row],
      act: row.act, stays: true)
  }

  /// Why no reminder goes out for a document.
  private func noReminder(_ doc: JSONValue) -> AssistantReply {
    let number = doc.text("number") ?? t("Draft")
    let quote = doc.str("type") == "quote"
    guard quote || doc.str("status") == "draft" else {
      return AssistantReply(
        text: t("{number} has nothing left to pay.", ["number": number]),
        steps: doc.text("clientId").map { [client($0, detail: "")] } ?? [])
    }
    let open = AssistantStep(
      id: "open:\(doc.rid)", title: number, detail: one.contactName(doc.text("clientId")),
      button: AssistantVerb.open, icon: .fileText, act: .route(.salesDocument(quote ? .quote : .invoice, id: doc.rid)))
    return AssistantReply(
      text: quote
        ? t("{number} is a quote. Only invoices get reminders to pay.", ["number": number])
        : t("{number} is still a draft. Send it first.", ["number": number]),
      steps: [open])
  }

  // MARK: A new record

  private func create(_ asked: AssistantDraft, said: String, path: String = "") async -> AssistantReply {
    var draft = asked
    if draft.kind == "task" {
      guard model.tasks.me != nil, model.tasks.can.canCreate else {
        return AssistantReply(text: t("You can’t add tasks in Maham Tasks."))
      }
      return AssistantReply(
        text: Self.fills(draft, contact: nil)
          ? t("I filled in the task. Check it, then tap Save.")
          : t("Opening {page}.", ["page": tt("palette.newTask")]),
        steps: [starts(draft, contact: nil, title: tt("palette.newTask"), icon: .listChecks)],
        act: .create(draft, contact: nil))
    }
    if draft.kind == "leave" || draft.kind == "loan" { return await staff(draft, said: said, path: path) }
    // "Scan this bill" is of the paper in the person's hand, not of the page.
    let scans = AssistantParser.scans(said)
    // "Record a payment for this", "new invoice for them": the page the panel was opened on says which.
    let numberless = (draft.reference ?? "").isEmpty
    // "We paid them 300", on a vendor's page: paid to that vendor, as it is when their name is said.
    if draft.kind == "expense", draft.name.isEmpty, draft.note.isEmpty, numberless, !scans,
      AssistantParser.points(said), subject(of: path).vendor
    {
      draft.kind = "payment_out"
    }
    if draft.name.isEmpty, numberless, !scans, Self.pointable.contains(draft.kind), AssistantParser.points(said) {
      // "Pay this bill", on the bill's own page.
      if Self.payments.contains(draft.kind), books, case .purchaseDocument(.bill, let id) = Route(path: path),
        let bill = one.record(.documents, id), bill.str("type") == "bill", let action = creatable("payment_out")
      {
        draft.kind = "payment_out"
        return pays(bill, draft, form: t(action.command), icon: action.icon)
      }
      return create(draft, at: subject(of: path))
    }
    let groups = suite.createGroups(current: suite.currentApp(path: Route.home.path).id)
    guard let action = groups.flatMap(\.actions).first(where: { $0.id == draft.kind }) else {
      return AssistantReply(
        text: suite.readOnly
          ? t("You can look at this company, not change it.") : t("I can’t start that one for you in this company."))
    }
    let name = t(action.command)
    // "Invoice 107 was paid": Record payment for that invoice or bill, and no other.
    if let reference = draft.reference, !reference.isEmpty, Self.payments.contains(draft.kind) {
      return await paid(draft, reference: reference, form: name, icon: action.icon, said: said)
    }
    var contact: String?
    if let kinds = Self.parties[draft.kind], !draft.name.isEmpty {
      let found = await match(draft.name, kinds, current: true)
      if found.count > 1 {
        return AssistantReply(
          text: t("I found more than one. Which do you mean?"),
          steps: found.prefix(6).map { match in
            AssistantStep(
              id: "\(draft.kind):\(match.id)", title: match.name, detail: name, button: t("Choose"), icon: action.icon,
              act: .create(draft, contact: match.id))
          })
      }
      let vendor = kinds == [.vendor]
      // The contact to add first, by the name said.
      func adding(_ named: String) -> AssistantStep {
        var title = t("New client")
        if vendor { title = t("New vendor") }
        return AssistantStep(
          id: "new:\(named)", title: title, detail: named, button: t("Add"), icon: .userPlus, tint: .green,
          act: .create(AssistantDraft(kind: vendor ? "vendor" : "client", name: named), contact: nil))
      }
      // The form without anyone on it.
      func without(_ note: String) -> AssistantStep {
        AssistantStep(
          id: "bare:\(asked.kind)", title: name, button: t("Start"), icon: action.icon,
          act: .create(
            AssistantDraft(
              kind: asked.kind, amount: asked.amount, currency: asked.currency, note: note, method: asked.method),
            contact: nil))
      }
      if let only = found.first {
        // "Noor Pharmacy" is not Noor Clinic: a form is never filled in for another one than was said.
        let heard = await nameSaid(asked.name, note: asked.note, method: asked.method, of: only, in: said)
        guard isWhole(heard, only.id) else {
          var chosen = asked
          chosen.name = only.name
          var steps = [
            AssistantStep(
              id: "\(asked.kind):\(only.id)", title: only.name, detail: name, button: t("Choose"), icon: action.icon,
              act: .create(chosen, contact: only.id))
          ]
          if kinds != [.employee] { steps.append(adding(heard)) }
          // An expense keeps who it was paid to as what it was for.
          steps.append(without(asked.kind == "expense" && asked.note.isEmpty ? heard : asked.note))
          // "Yes" is the one the question names, the first row.
          return AssistantReply(text: unsure(heard, only.name), steps: steps, leads: true)
        }
        contact = only.id
        draft.name = only.name
      } else if draft.kind == "expense" {
        // Not a vendor: what it was for.
        if draft.note.isEmpty { draft.note = draft.name }
        draft.name = ""
      } else if kinds != [.employee] {
        let add = adding(draft.name)
        let bare = without(draft.note)
        // Here already, only not as a client (or a vendor), or archived: the same contact can be both.
        let here = await match(draft.name, [.customer, .vendor])
        if let known = here.first {
          let said = SearchNormalize.compact(draft.name)
          let record = one.record(.clients, known.id)
          let same = ["name", "nameAr"].contains { SearchNormalize.compact(record?.str($0) ?? "") == said }
          let contacts = here.prefix(4).map { client($0.id, detail: "", vendor: $0.kind == .vendor) }
          // Of the kind wanted, so left out above only for being archived: the form doesn't offer them.
          if let gone = here.first(where: { kinds.contains($0.kind) }) {
            return AssistantReply(
              text: t(
                "{name} is archived. Restore them on their page, or start without them.", ["name": gone.name]),
              steps: contacts + [bare])
          }
          return AssistantReply(
            text: vendor
              ? t(
                "{name} is here as a client only. Make them a vendor too on their page, or start without them.",
                ["name": known.name])
              : t(
                "{name} is here as a vendor only. Make them a client too on their page, or start without them.",
                ["name": known.name]),
            steps: contacts + (same ? [bare] : [bare, add]))
        }
        // Nobody by that name yet: start with the contact, or without one.
        return AssistantReply(
          text: t("I don’t know “{text}” yet. Add them first, or start without them?", ["text": draft.name]),
          steps: [add, bare])
      }
    }
    let row = starts(draft, contact: contact, title: name, icon: action.icon)
    // "Scan a bill": its form opens, and where its photo goes is said over it.
    if scans, let words = Self.photoWords(draft.kind, form: name) {
      return AssistantReply(text: words, steps: [row], act: .create(draft, contact: contact), stays: true)
    }
    return AssistantReply(
      text: Self.fills(draft, contact: contact)
        ? t("I opened {form} and filled in what you said. Check it, then tap Save.", ["form": name])
        : t("Opening {page}.", ["page": name]),
      steps: [row], act: .create(draft, contact: contact))
  }

  // MARK: Leave and loans of the staff

  /// "Sami is on sick leave from Sunday", "a loan of 500 for Sami": the dialog of its page, filled in.
  private func staff(_ asked: AssistantDraft, said: String, path: String) async -> AssistantReply {
    let isLeave = asked.kind == "leave"
    guard suite.opensPeople else { return closed }
    guard PwKinds.can(isLeave ? PwKinds.leave : PwKinds.loan) else {
      return suite.readOnly ? lookOnly : AssistantReply(text: t("I can’t start that one for you in this company."))
    }
    guard one.peEmployees.contains(where: \.isCurrent) else {
      return AssistantReply(text: t("No current employees"), steps: [page("/employees")])
    }
    var draft = asked
    let form = isLeave ? t("Record leave") : t("New loan")
    let icon: Icon = isLeave ? .plane : .handCoins
    // The books hold a loan in the company's currency: an amount in another is not put in as if it were.
    if !isLeave, let currency = draft.currency, currency != one.format.currency {
      return AssistantReply(
        text: t("Staff loans are in {currency}. Say the amount in it.", ["currency": one.format.currency]))
    }
    func row(_ id: String?, _ title: String, detail: String, button: String) -> AssistantStep {
      AssistantStep(
        id: "\(draft.kind):\(id ?? "")", title: title, detail: detail, button: button, icon: icon,
        act: .create(draft, contact: id))
    }
    var employee: String?
    if draft.name.isEmpty {
      // "Record leave for him", on his page.
      if AssistantParser.points(said), case .employee(let id) = Route(path: path), one.peEmployee(id)?.isCurrent == true {
        employee = id
      }
    } else {
      let found = await match(draft.name, [.employee], current: true)
      if found.count > 1 {
        return AssistantReply(
          text: t("I found more than one. Which do you mean?"),
          steps: found.prefix(6).map { row($0.id, $0.name, detail: form, button: t("Choose")) })
      }
      guard let only = found.first else {
        let named = draft.name
        draft.name = ""
        return AssistantReply(
          text: t("I couldn’t find “{text}” in this company.", ["text": named]),
          steps: [row(nil, form, detail: "", button: t("Start")), page("/employees")])
      }
      let heard = await nameSaid(asked.name, note: asked.note, of: only, in: said)
      guard isWhole(heard, only.id) else {
        return AssistantReply(
          text: unsure(heard, only.name), steps: [row(only.id, only.name, detail: form, button: t("Choose"))],
          leads: true)
      }
      employee = only.id
    }
    if let employee { draft.name = one.peEmployee(employee)?.displayName ?? draft.name }
    let step = row(employee, form, detail: draft.name, button: AssistantVerb.open)
    guard employee != nil || draft.amount != nil || (draft.staff ?? AssistantStaffDraft()) != AssistantStaffDraft() else {
      return AssistantReply(text: t("Opening {page}.", ["page": form]), steps: [step], act: step.act)
    }
    return AssistantReply(
      text: isLeave
        ? t("I opened {form} and filled in what you said. Check it, then tap Save.", ["form": form])
        : t("I opened {form} and filled in what you said. Check it, then tap Pay the loan.", ["form": form]),
      steps: [step], act: step.act)
  }

  /// Where the photo of a scanned bill or receipt is added on its form. The person adds it: nothing
  /// is read off the paper here.
  private static func photoWords(_ kind: String, form: String) -> String? {
    switch kind {
    case "bill":
      return t("I opened {form}. Add the bill’s photo under Attachments, check it, then tap Save.", ["form": form])
    case "expense":
      return t("I opened {form}. Add the receipt’s photo under Receipt, check it, then tap Save.", ["form": form])
    default: return nil
    }
  }

  // MARK: A payment for one invoice or bill

  private static let payments: Set<String> = ["payment_in", "payment_out"]

  /// A document's number as it is shown: a bill not numbered yet has the vendor's own.
  private static func number(_ doc: JSONValue) -> String {
    doc.text("number") ?? doc.text("vendorReference") ?? t("Draft")
  }

  /// A payment for the invoice or the bill named by its number ("invoice 107 was paid"): Record
  /// payment opens for that one, with what is left on it when no amount was said.
  private func paid(_ asked: AssistantDraft, reference: String, form: String, icon: Icon, said: String) async
    -> AssistantReply
  {
    guard books else { return closed }
    let out = asked.kind == "payment_out"
    let type = out ? "bill" : "invoice"
    var found = numbered(reference, kinds: [type])
    var sure = true
    // Whose it is, when that was said too: the number never picks another client's.
    var theirs: [AssistantName] = []
    if !asked.name.isEmpty {
      theirs = await match(asked.name, [out ? .vendor : .customer])
      let ids = Set(theirs.map(\.id))
      if ids.isEmpty { sure = false } else { found = found.filter { ids.contains($0.str("clientId")) } }
    }
    // One paid long ago may have the same number as the one meant.
    let open = found.filter { isOpen($0, type) }
    if open.count > 1 {
      return AssistantReply(
        text: t("I found more than one. Which do you mean?"),
        steps: open.prefix(6).compactMap { payment(for: $0, asked, icon: icon) })
    }
    if found.count > 1 { sure = false }
    guard let doc = open.first ?? found.first else {
      // None by that number: what is open with whoever was named, for the person to choose.
      var none = notFound(reference)
      let ids = Set(theirs.map(\.id))
      if ids.count == 1, let id = ids.first {
        none.steps = invoices(of: id, type).prefix(6).compactMap { payment(for: $0, asked, icon: icon) }
      }
      return none
    }
    var doubt: String?
    if let who = theirs.first(where: { $0.id == doc.str("clientId") }) {
      // "Harbour Lights" is not Blue Harbour: asked, and nothing opened.
      let heard = await nameSaid(asked.name, note: asked.note, method: asked.method, of: who, in: said)
      if !isWhole(heard, who.id) { doubt = unsure(heard, who.name) }
    }
    return pays(doc, asked, form: form, icon: icon, sure: sure, doubt: doubt)
  }

  /// Record payment for `doc`, opened at once when it is surely the one meant; else its row, to tap.
  /// One with nothing left to pay says so.
  private func pays(
    _ doc: JSONValue, _ asked: AssistantDraft, form: String, icon: Icon, sure: Bool = true, doubt: String? = nil
  ) -> AssistantReply {
    let out = asked.kind == "payment_out"
    let number = Self.number(doc)
    let route: Route = out ? .purchaseDocument(.bill, id: doc.rid) : .salesDocument(.invoice, id: doc.rid)
    let page = AssistantStep(
      id: "open:\(doc.rid)", title: number, detail: one.contactName(doc.text("clientId")),
      button: AssistantVerb.open, icon: .fileText, act: .route(route))
    guard isOpen(doc, out ? "bill" : "invoice") else {
      var text = t("{number} has nothing left to pay.", ["number": number])
      if doc.str("status") == "draft" {
        text = t("{number} is still a draft: nothing can be paid on it yet.", ["number": number])
      }
      return AssistantReply(text: text, steps: [page])
    }
    // No client on it now, or one archived: the payment is recorded on its own page.
    guard var step = payment(for: doc, asked, icon: icon) else {
      return AssistantReply(text: t("Opening {page}.", ["page": number]), steps: [page], act: page.act)
    }
    // More than is left on it: the form would put the rest on the client's other papers. Said, and the
    // row carries what is left.
    var over: String?
    let left = doc.obj("totals")?.num("balance") ?? 0
    if let amount = asked.amount, amount - left > 0.0001 {
      var rest = asked
      rest.amount = nil
      rest.currency = nil
      if let whole = payment(for: doc, rest, icon: icon) { step = whole }
      over = t(
        "{number} only has {amount} left to pay.",
        ["number": number, "amount": one.format.money(left, doc.text("currency"))])
    }
    if let doubt { return AssistantReply(text: doubt, steps: [step]) }
    if !sure { return AssistantReply(text: t("Is this the one you mean?"), steps: [step]) }
    if let over { return AssistantReply(text: over, steps: [step]) }
    return AssistantReply(
      text: t("I opened {form} for {number}. Check the amount, then tap Save.", ["form": form, "number": number]),
      steps: [step], act: step.act)
  }

  /// The row that opens Record payment for one open invoice or bill: its client, itself, and what
  /// is left on it in its own currency when no amount was said. Nil when its client is archived or gone,
  /// or the amount was said in another currency.
  private func payment(for doc: JSONValue, _ asked: AssistantDraft, icon: Icon) -> AssistantStep? {
    let clientId = doc.str("clientId")
    guard let client = one.record(.clients, clientId), !client.flag("archived") else { return nil }
    var draft = asked
    draft.name = one.contactName(clientId)
    draft.document = doc.rid
    let currency = doc.text("currency") ?? one.format.currency
    // An amount said in another currency can't be put on this one by the form: its own page records it.
    if draft.amount != nil, let said = draft.currency, said != currency { return nil }
    let left = doc.obj("totals")?.num("balance") ?? 0
    if draft.amount == nil {
      draft.amount = left
      draft.currency = currency
    } else if draft.currency == nil {
      draft.currency = currency
    }
    var button = AssistantVerb.record
    if draft.kind == "payment_out" { button = AssistantVerb.pay }
    return AssistantStep(
      id: "pay:\(doc.rid)", title: "\(Self.number(doc)) · \(draft.name)",
      detail: one.format.money(draft.amount ?? left, draft.currency), button: button, icon: icon, tint: .green,
      act: .create(draft, contact: clientId))
  }

  // MARK: A new record for the page's client

  /// The new records that are for a client or a vendor, whom "this" or "them" may name.
  private static let pointable: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "payment_in", "bill", "purchase_order",
    "vendor_credit", "payment_out",
  ]

  /// The form of a kind of new record, when this person may start one.
  private func creatable(_ kind: String) -> CreateAction? {
    let groups = suite.createGroups(current: suite.currentApp(path: Route.home.path).id)
    return groups.flatMap(\.actions).first(where: { $0.id == kind })
  }

  /// A new record for "this" or "them": for the invoice, or the client or vendor, of the page the
  /// panel was opened on. With neither there, the person is asked who is meant.
  private func create(_ asked: AssistantDraft, at about: AssistantSubject) -> AssistantReply {
    var draft = asked
    let isPayment = Self.payments.contains(draft.kind)
    // Money for an invoice comes in, whichever way round it was said.
    if isPayment, let doc = about.document, doc.str("type") == "invoice" { draft.kind = "payment_in" }
    let party = about.contact.flatMap { one.record(.clients, $0) }
    let customer = party.map { CtContacts.isCustomer($0) } ?? false
    let vendor = party.map { CtContacts.isVendor($0) } ?? false
    // "Record a payment for them" on a vendor's page is money paid to them. "Pay them" is never
    // made money received: a client who is no vendor gets the sentence for that below.
    if isPayment, about.document == nil, draft.kind == "payment_in", !customer, vendor { draft.kind = "payment_out" }
    guard let action = creatable(draft.kind) else {
      if suite.readOnly { return lookOnly }
      return AssistantReply(text: t("I can’t start that one for you in this company."))
    }
    let form = t(action.command)
    if isPayment, let doc = about.document {
      // A quote has nothing to pay.
      guard doc.str("type") == "invoice" else {
        return AssistantReply(text: t("Which invoice? Say its number or the client."))
      }
      return pays(doc, draft, form: form, icon: action.icon)
    }
    // The form without anyone on it, with the rest of what was said.
    let bare = AssistantStep(
      id: "bare:\(draft.kind)", title: form, button: t("Start"), icon: action.icon,
      act: .create(
        AssistantDraft(
          kind: draft.kind, amount: draft.amount, currency: draft.currency, note: draft.note, method: draft.method),
        contact: nil))
    guard let party else {
      var text = t("Who is it for? Say their name.")
      if isPayment { text = t("Which invoice? Say its number or the client.") }
      if draft.kind == "payment_out" { text = t("Which bill? Say its number or the vendor.") }
      return AssistantReply(text: text, steps: [bare])
    }
    let id = party.rid
    let name = one.contactName(id)
    let row = client(id, detail: "", vendor: about.vendor)
    // The form doesn't offer one archived.
    if party.flag("archived") {
      return AssistantReply(
        text: t("{name} is archived. Restore them on their page, or start without them.", ["name": name]),
        steps: [row, bare])
    }
    let fromVendor = Self.parties[draft.kind]?.contains(.vendor) ?? false
    if fromVendor {
      guard vendor else {
        return AssistantReply(
          text: t(
            "{name} is here as a client only. Make them a vendor too on their page, or start without them.",
            ["name": name]),
          steps: [row, bare])
      }
    } else if !customer {
      return AssistantReply(
        text: t(
          "{name} is here as a vendor only. Make them a client too on their page, or start without them.",
          ["name": name]),
        steps: [row, bare])
    }
    draft.name = name
    return AssistantReply(
      text: t("I opened {form} and filled in what you said. Check it, then tap Save.", ["form": form]),
      steps: [starts(draft, contact: id, title: form, icon: action.icon)], act: .create(draft, contact: id))
  }

  /// The form's own row, to open it again from the conversation.
  private func starts(_ draft: AssistantDraft, contact: String?, title: String, icon: Icon) -> AssistantStep {
    AssistantStep(
      id: "start:\(draft.kind)", title: title, detail: draft.kind == "task" ? draft.note : draft.name,
      button: AssistantVerb.open, icon: icon, act: .create(draft, contact: contact))
  }

  /// Who each new record is for.
  private static let parties: [String: Set<AssistantName.Kind>] = [
    "invoice": [.customer], "quote": [.customer], "proforma": [.customer], "sales_order": [.customer],
    "delivery_note": [.customer], "credit": [.customer], "payment_in": [.customer],
    "bill": [.vendor], "purchase_order": [.vendor], "payment_out": [.vendor], "vendor_credit": [.vendor],
    "expense": [.vendor], "letter": [.employee], "stock_issue": [.employee],
  ]

  /// The forms that take a name, an amount or what it is for (`NewIntent.fill`).
  private static let filled: Set<String> = [
    "invoice", "quote", "proforma", "sales_order", "delivery_note", "credit", "bill", "purchase_order", "vendor_credit",
    "payment_in", "payment_out", "expense", "client", "vendor", "product", "employee",
  ]

  /// The form opens with something in it to check.
  private static func fills(_ draft: AssistantDraft, contact: String?) -> Bool {
    if draft.kind == "task" { return !draft.note.isEmpty }
    return contact != nil
      || (filled.contains(draft.kind) && (!draft.name.isEmpty || draft.amount != nil || !draft.note.isEmpty))
  }

  /// Not understood, and no AI service to ask.
  private func unknown(_ said: String) -> AssistantReply {
    // Only the owner and admins can turn it on.
    let switches = SwAccess(model).switchesApps
    var reply = AssistantReply(
      text: switches
        ? t(
          "I can open pages, find records, tell you the figures and start new records. For other questions, turn on the AI service in Settings."
        )
        : t(
          "I can open pages, find records, tell you the figures and start new records. For other questions, the owner or an admin can turn on the AI service."
        ))
    if let subject = AssistantParser.subject(of: said),
      suite.opensPeople || !SearchSources.isPeopleItem(kind: .page, to: subject.page)
    {
      reply.steps.append(page(subject.page))
    }
    if switches { reply.steps.append(page("/settings/ai")) }
    return reply
  }

  // MARK: Doing it

  /// The panel closes and the page opens; what to check stays a moment over it. Said only once it
  /// has opened: a form with changes asks first, and may be kept.
  private func finish(_ act: AssistantStep.Act, saying text: String, over: Bool = false) {
    let told: @MainActor () -> Void = { [model] in
      model.confirm(text)
      model.ai.speakIfAsked(text)
    }
    // Words that say what to do on the page stay over it too.
    if over {
      perform(act, then: told)
      return
    }
    switch act {
    case .create(let draft, let contact) where Self.fills(draft, contact: contact): perform(act, then: told)
    case .send: perform(act, then: told)
    default:
      perform(act)
      model.ai.speakIfAsked(text)
    }
  }

  /// A step's button. Taken through them one by one, the next one follows once its page has
  /// opened: a step that opened nothing, or was kept from it by a form with changes, stays.
  func perform(_ step: AssistantStep) {
    guard model.ai.guiding, Self.onlyOpens(step.act) else {
      perform(step.act)
      return
    }
    let ids = step.putsOff
    perform(step.act, then: { AssistantLater.shared.putOff(ids) })
  }

  /// Whether a step's button only opens something: such a step is done with once it has opened. A
  /// reminder or a new record may still be cancelled; sent or saved, the records say so themselves.
  private static func onlyOpens(_ act: AssistantStep.Act) -> Bool {
    switch act {
    case .path, .route, .task, .found: true
    case .send, .create, .ask, .guide: false
    }
  }

  func perform(_ act: AssistantStep.Act, then: (@MainActor () -> Void)? = nil) {
    let ai = model.ai
    switch act {
    case .ask(let text):
      // Tapped, not spoken: its answer isn't read aloud.
      ai.said(byVoice: false)
      Task { await ask(text, path: router.currentPath) }
      return
    case .guide:
      ai.guiding = true
      ai.isOpen = false
      return
    default: break
    }
    ai.close { [self] in go(act, then: then) }
  }

  private func go(_ act: AssistantStep.Act, then: (@MainActor () -> Void)?) {
    switch act {
    case .path(let path):
      if path == "tasks" {
        router.guarded { [suite] in
          suite.department = .tasks
          then?()
        }
      } else if path.contains("?tab=") || path.hasPrefix(Self.papersPage + "?"), Route(path: path) == router.current {
        // A tab or a paper of the page already on screen: asked for there, nothing opens over it.
        ListChipRequest.shared.ask(path)
        then?()
      } else {
        router.openHere(path: path) { then?() }
      }
    case .route(let route): router.openHere(path: route.path) { then?() }
    case .send(let id, let mode):
      // A row left in the conversation may be of a record deleted since.
      guard let doc = one.record(.documents, id) else {
        model.confirm(t("That record is no longer here."))
        return
      }
      let path = Route.salesDocument(doc.str("type") == "quote" ? .quote : .invoice, id: id).path
      // Paid since its row was shown: its page, and no reminder to pay.
      if mode == .email(reminder: true), !isOpen(doc) {
        let paid = t("{number} has nothing left to pay.", ["number": doc.text("number") ?? t("Draft")])
        router.openHere(path: path) { [model] in model.confirm(paid) }
        return
      }
      router.openHere(path: path) {
        DcSendRequest.shared.ask(id, mode)
        then?()
      }
    case .create(let draft, let contact): start(draft, contact: contact, then: then)
    case .task(let id):
      router.guarded { [suite] in
        suite.tasksLink = "/tasks?task=\(id)"
        suite.department = .tasks
        then?()
      }
    case .found(let entry):
      if entry.kind == .file {
        if let file = one.record(.attachments, String(entry.key.dropFirst("file:".count))) {
          model.openFile(file)
          then?()
        }
      } else if entry.kind == .item {
        // An item has no page: its dialog, over the list.
        let id = String(entry.key.dropFirst("item:".count))
        router.openHere(path: entry.to) { [chrome] in
          chrome.itemToOpen = id
          then?()
        }
      } else {
        router.openHere(path: entry.to) { then?() }
      }
    case .ask, .guide: break
    }
  }

  /// The form of a new record, with what was said in it.
  private func start(_ draft: AssistantDraft, contact: String?, then: (@MainActor () -> Void)?) {
    if draft.kind == "task" {
      router.guarded { [suite] in
        suite.newTask = draft
        suite.department = .tasks
        then?()
      }
      return
    }
    if draft.kind == "leave" || draft.kind == "loan" {
      router.openHere(path: draft.kind == "leave" ? "/payroll/leave" : "/payroll/loans") {
        PwSaidRequest.shared.ask(draft, employee: contact)
        then?()
      }
      return
    }
    let groups = suite.createGroups(current: suite.currentApp(path: Route.home.path).id)
    // A row left in the conversation, and the person's role has changed since: said, not silence.
    guard let action = groups.flatMap(\.actions).first(where: { $0.id == draft.kind }) else {
      model.confirm(t("I can’t start that one for you in this company."))
      return
    }
    // As a link hands them over (`LinkIntents`): "/invoices/new?client=…", "/expenses?new=1&vendor=…".
    var asked: [String] = []
    if let contact {
      let name =
        switch draft.kind {
        case "expense": "vendor"
        case "letter", "stock_issue": "employee"
        default: "client"
        }
      asked.append("\(name)=\(contact.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? contact)")
    }
    if let method = draft.method { asked.append("method=\(method)") }
    var path = action.to
    if !asked.isEmpty { path += (path.contains("?") ? "&" : "?") + asked.joined(separator: "&") }
    router.guarded { [router] in
      if router.tab == .tasks { router.go(path: path) } else { router.push(path: path) }
      // After the address is read (`LinkIntents` clears what an earlier one left).
      if Self.filled.contains(draft.kind) {
        NewIntent.fill(
          name: draft.name, amount: draft.amount, currency: draft.currency, note: draft.note, document: draft.document)
      }
      then?()
    }
  }
}

/// A document's number as people say it: "7", "0107", "INV 107" or "2026-0107" for INV-2026-0107. Its
/// counter is compared by value, so "7" is never 0107, nor "107" 1107.
enum SaidNumber {
  /// The letters and the digits of a number, each run by itself: "inv" and "2026", "0107".
  static func parts(_ text: String) -> (letters: [String], digits: [String]) {
    var letters: [String] = []
    var digits: [String] = []
    var before: Bool?
    for character in SearchNormalize.normalize(text) {
      let digit = character.isASCII && character.isNumber
      guard digit || character.isLetter else {
        before = nil
        continue
      }
      if digit {
        if before == true { digits[digits.count - 1].append(character) } else { digits.append(String(character)) }
      } else {
        if before == false { letters[letters.count - 1].append(character) } else { letters.append(String(character)) }
      }
      before = digit
    }
    return (letters, digits)
  }

  /// Whether `said` is the number a vendor wrote on their own paper: each of its runs of digits, with
  /// its letters or without ("4521" and "INV 4521" for INV-4521, never "521").
  static func isReference(_ said: String, _ reference: String) -> Bool {
    let asked = parts(said)
    let own = parts(reference)
    guard !asked.digits.isEmpty, asked.digits.map(value) == own.digits.map(value) else { return false }
    return asked.letters.allSatisfy { own.letters.contains($0) }
  }

  /// Said in full, letters and all, as the document has it.
  static func isWhole(_ said: String, _ number: String) -> Bool {
    let said = parts(said)
    let own = parts(number)
    return !said.letters.isEmpty && said.letters == own.letters && said.digits == own.digits
  }

  /// Whether `said` can mean the document numbered `number`, issued on `issued` to the client with the
  /// number `client`. `rule` is how the company numbers these documents now.
  static func means(_ said: String, _ number: String, issued: String, client: String, rule: NumberingRule) -> Bool {
    let asked = parts(said)
    let own = parts(number)
    let values = asked.digits.map(value)
    guard let last = values.last, own.digits.joined().contains(last),
      asked.letters.allSatisfy({ own.letters.contains($0) })
    else { return false }
    // All of its digits in one ("20260107"): long enough not to be a counter said by itself.
    let whole = asked.digits.joined()
    if whole.count >= 6, whole == own.digits.joined() { return true }
    // The company's rule gives this very number to a counter.
    func writes(_ counter: String) -> Bool {
      guard let counter = Int(counter) else { return false }
      let written = Numbering.formatNumber(rule, counter, issued, client)
      return SearchNormalize.compact(written) == SearchNormalize.compact(number)
    }
    // The rule may join the counter to the date: "INV260107".
    if values.count == 1, writes(last) { return true }
    let runs = split(own.digits, year: String(issued.prefix(4)))
    guard values.count <= runs.count,
      let counter = runs.indices.first(where: { writes(runs[$0]) }) ?? counter(in: runs, issued: issued, client: client)
    else { return false }
    // The counter, alone or with what is beside it in the number ("2026-107").
    let held = runs.map(value)
    return (0...(held.count - values.count)).contains { start in
      let place = start..<(start + values.count)
      return place.contains(counter) && Array(held[place]) == values
    }
  }

  /// "INV20260107" has the year and the counter in one run of digits.
  private static func split(_ digits: [String], year: String) -> [String] {
    digits.flatMap { run -> [String] in
      guard year.count == 4, run.count > 6, run.hasPrefix(year) else { return [run] }
      return [year, String(run.dropFirst(4))]
    }
  }

  /// Where the counter is in a number written another way (typed by hand, an older rule, the date
  /// changed since): what is left without the date and the client's number, the longest if several are.
  private static func counter(in runs: [String], issued: String, client: String) -> Int? {
    let date = issued.split(separator: "-").map(String.init)
    let year = date.first ?? ""
    var known = [runs.contains(year) ? year : String(year.suffix(2))]
    known += date.dropFirst()
    known += parts(client).digits
    var left = Array(runs.indices)
    for part in known where left.count > 1 {
      if let place = left.firstIndex(where: { runs[$0] == part }) { left.remove(at: place) }
    }
    return left.max { a, b in (runs[a].count, a) < (runs[b].count, b) }
  }

  /// Without the zeros before it: "0107" is "107".
  private static func value(_ digits: String) -> String { String(digits.drop { $0 == "0" }) }
}

/// A name as it was said, held against a contact's or an employee's own. "Blue" and "Blue Harbour"
/// are Blue Harbour Cafe's; "Harbour Lights" and "Blue Harbour Lights" are someone else's.
enum SaidName {
  /// Said around a name, and no part of it.
  private static let titles: Set<String> = Set(
    [
      "the", "mr", "mrs", "ms", "dr", "company", "co", "again", "via", "شركة", "مؤسسة", "السيد", "السيدة",
      "الاخ", "الاستاذ", "دكتور", "مرة", "ثانية",
    ].map(SearchNormalize.normalize))

  /// The words of a name, folded: "Al-Sabah" is "al" and "sabah", "الصباح" is "صباح".
  static func words(_ text: String) -> [String] {
    SearchNormalize.normalize(text).split { $0 == " " || $0 == "-" }.map { word in
      bare(word.trimmingCharacters(in: CharacterSet(charactersIn: ".+@")))
    }.filter { !$0.isEmpty }
  }

  /// Without the Arabic article.
  private static func bare(_ word: String) -> String {
    guard word.count >= 4 else { return word }
    for article in ["وال", "بال", "لل", "ال"] where word.hasPrefix(article) {
      if word.count - article.count >= 2 { return String(word.dropFirst(article.count)) }
    }
    return word
  }

  /// The word itself, or without the "to" or "and" written on it in Arabic ("لساندلاين").
  private static func forms(_ word: String) -> [String] {
    guard word.count >= 4, let first = word.first, "لوبف".contains(first) else { return [word] }
    return [word, bare(String(word.dropFirst()))]
  }

  /// The same word, give or take a letter a microphone or a thumb gets wrong.
  private static func close(_ said: String, _ own: String) -> Bool {
    forms(said).contains { word in
      if word == own { return true }
      let length = own.unicodeScalars.count
      guard length >= 5, abs(word.unicodeScalars.count - length) <= 2 else { return false }
      return distance(word, own) <= (length >= 8 ? 2 : 1)
    }
  }

  private static func distance(_ a: String, _ b: String) -> Int {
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

  /// How the consonants sound, the same in Arabic and Latin letters: "بلو هاربر" is "Blue Harbour".
  static func sound(_ words: [String]) -> String {
    var out = ""
    func add(_ letter: Character) { if out.last != letter { out.append(letter) } }
    for word in words where word != "al" && word != "el" {
      var latin = word
      for (two, one) in [("sh", "s"), ("ch", "s"), ("th", "t"), ("ph", "f"), ("kh", "h"), ("gh", "g"), ("ck", "k")] {
        latin = latin.replacingOccurrences(of: two, with: one)
      }
      for character in latin {
        switch character {
        case "b", "p", "ب": add("b")
        case "t", "ت", "ط", "ث": add("t")
        case "j", "g", "ج", "غ": add("g")
        case "h", "ح", "ه", "خ": add("h")
        case "d", "د", "ض": add("d")
        case "r", "ر": add("r")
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

  /// Whether all that was said for a name is in one of the `names` someone is written with: each
  /// word is one of its words or sounds like one, or all of it sounds like the name or its start in
  /// the other language's letters. A word that is not theirs makes it someone else.
  static func isWhole(_ said: String, of names: [String]) -> Bool {
    let heard = words(said).filter { !titles.contains($0) }
    guard !heard.isEmpty else { return true }
    let own = names.map(words).filter { !$0.isEmpty }
    // Each word by itself: one with no sound of its own ("Eye"), or lost in the next ("New Noor"),
    // is not theirs.
    func theirs(_ word: String, _ name: [String]) -> Bool {
      if name.contains(where: { close(word, $0) }) { return true }
      let voiced = sound([word])
      return voiced.utf8.count >= 2 && name.contains { sound([$0]) == voiced }
    }
    if own.contains(where: { name in heard.allSatisfy { theirs($0, name) } }) { return true }
    // Written together or apart: "North Wind" is Northwind.
    let joined = heard.joined()
    if own.contains(where: { name in name.indices.contains { name[...$0].joined() == joined } }) { return true }
    // All of it by its sound, only against a name in the other language's letters.
    let arabic = isArabic(heard)
    let others = own.filter { isArabic($0) != arabic }.map { sound($0) }
    return sounds(heard).contains { all in all.utf8.count >= 4 && others.contains { $0.hasPrefix(all) } }
  }

  /// Written in Arabic letters.
  private static func isArabic(_ words: [String]) -> Bool {
    words.contains { word in word.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) } }
  }

  /// How words sound as said, and without the "to" written on the first of them ("لبلو هاربر").
  private static func sounds(_ heard: [String]) -> [String] {
    var out = [sound(heard)]
    if let first = heard.first, let apart = forms(first).last, apart != first {
      out.append(sound([apart] + heard.dropFirst()))
    }
    return out
  }

  /// Whether all of one of the `names` is said, and what else is said comes after it: "Blue Harbour
  /// Cafe website design" is Blue Harbour Cafe, and what the invoice is for.
  static func isFull(_ said: String, of names: [String]) -> Bool {
    let heard = words(said)
    return names.map(words).contains { name in
      guard !name.isEmpty, heard.count >= name.count else { return false }
      return (0...(heard.count - name.count)).contains { start in
        // Their words unbroken ("Noor Dental Clinic" is not Noor Clinic), and before them only a
        // title or a word of what follows ("Ali Mohammed Al-Sabah" is not Mohammed Al-Sabah).
        let after = heard[(start + name.count)...]
        return zip(heard[start...], name).allSatisfy { close($0, $1) }
          && heard[..<start].allSatisfy { titles.contains($0) || after.contains($0) }
      }
    }
  }

  /// The contact's words in a sentence with those of `others` right beside them, as one name:
  /// "Noor Pharmacy" of "Noor Pharmacy paid 300", with "Pharmacy". Nil when none stands beside them:
  /// in "Blue Harbour 250 KD design", the amount keeps the design apart.
  static func beside(_ names: [String], with others: String, in sentence: String) -> String? {
    let noted = Set(words(others))
    let own = Set(names.flatMap(words))
    guard !noted.isEmpty, !own.isEmpty else { return nil }
    let raw = sentence.split(whereSeparator: \.isWhitespace).map(String.init)
    let parts = raw.map(words)
    func isOwn(_ index: Int) -> Bool {
      !parts[index].isEmpty && parts[index].allSatisfy { word in own.contains { close(word, $0) } }
    }
    func isNoted(_ index: Int) -> Bool {
      raw.indices.contains(index) && !parts[index].isEmpty && parts[index].allSatisfy(noted.contains)
    }
    // The longest run of the contact's words: where the name was said.
    var best = 0..<0
    var start: Int?
    for index in 0...raw.count {
      if index < raw.count, isOwn(index) {
        if start == nil { start = index }
      } else if let from = start {
        if index - from > best.count { best = from..<index }
        start = nil
      }
    }
    if best.isEmpty { best = sounded(parts, like: names.map { sound(words($0)) }) }
    guard !best.isEmpty else { return nil }
    var whole = best
    while isNoted(whole.upperBound) { whole = whole.lowerBound..<(whole.upperBound + 1) }
    while isNoted(whole.lowerBound - 1) { whole = (whole.lowerBound - 1)..<whole.upperBound }
    return whole == best ? nil : raw[whole].joined(separator: " ")
  }

  /// Where a name is said in the other language's letters: the words that sound like its start.
  private static func sounded(_ parts: [[String]], like theirs: [String]) -> Range<Int> {
    var best = 0..<0
    var most = 1
    for start in parts.indices {
      var said: [String] = []
      for end in start..<parts.count {
        guard !sound(parts[end]).isEmpty else { break }
        said += parts[end]
        let fits = sounds(said).filter { all in theirs.contains { $0.hasPrefix(all) } }
        guard let length = fits.map(\.utf8.count).max() else { break }
        if length > most { (best, most) = (start..<(end + 1), length) }
      }
    }
    return best
  }
}

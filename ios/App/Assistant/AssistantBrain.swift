import Foundation
import MahamKit
import SwiftUI

// What the assistant does with what it is asked: answers from the company's
// records on the phone, opens a page, finds a record, or opens a form filled
// in for the person to check and save. It never saves, sends or deletes.

/// An answer worked out on the phone: words, figures, and what can be done next.
struct AssistantReply {
  var text: String
  var facts: [AssistantFact] = []
  var steps: [AssistantStep] = []
  /// The whole daily report, under the words.
  var report = false
  /// Done at once, the panel closing: one clear thing was asked for.
  var act: AssistantStep.Act?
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
    let said = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !said.isEmpty, !ai.answering else { return }
    ai.draft = ""
    let asked = ai.place
    // Nothing else is asked until this is answered, or is known to be the AI service's.
    ai.begin()
    let (command, more) = await read(said)
    guard case .ask = command else {
      // The phone's own to answer: the question shows at once, while it finds or adds up.
      if ai.place.epoch == asked.epoch { ai.asked(said) }
      var reply = await reply(to: command, said: said)
      // "…and then remind Northwind": the first is done, the person is told to say the next.
      if more { reply.text += "\n" + t("One thing at a time: say the next when this is done.") }
      ai.end(asked)
      guard ai.place.epoch == asked.epoch else { return }
      guard let act = reply.act else {
        ai.answered(with: reply)
        if ai.place == asked { ai.speakIfAsked(spoken(reply)) }
        return
      }
      if ai.isOpen, ai.place == asked {
        ai.answered(with: reply)
        finish(act, saying: reply.text)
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
    ai.end(asked)
    guard ai.place.epoch == asked.epoch else { return }
    guard AIAssistant.available(model) else {
      let reply = unknown(said)
      ai.answered(said, with: reply)
      if ai.place == asked { ai.speakIfAsked(reply.text) }
      return
    }
    guard Connectivity.online else {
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
      said, system: system(path), known: one.aiKnownValues, language: LanguageStore.shared.isArabic ? .ar : .en,
      auth: model.services?.auth, act: { await act(on: $0, said: said, asked: asked) })
  }

  /// What the AI service is told: where the person is, and what the app can start. Never a record.
  func system(_ path: String) -> String {
    AIAssistant.context(suite, path: path).system + "\n" + AssistantReplyBlock.instruction(today: ISODates.today())
  }

  /// The AI service named something to do; done only while the panel it was `asked` in is open. Else
  /// it waits in the conversation, with its button.
  func act(on command: AssistantCommand, said: String, asked: AIAssistantStore.Place) async -> AssistantReply {
    var reply = await reply(to: command, said: said)
    guard let act = reply.act else { return reply }
    if model.ai.isOpen, model.ai.place == asked {
      finish(act, saying: reply.text)
    } else {
      reply.act = nil
      reply.text = t("It is ready. Open it when you want.")
    }
    return reply
  }

  /// An answer as it is read aloud: the whole report when that is the answer, not its greeting alone.
  private func spoken(_ reply: AssistantReply) -> String {
    guard reply.report, AssistantDay.ready(model) else { return reply.text }
    let steps = AssistantDay.steps(model, suite)
    return AssistantDay.spoken(
      model, facts: AssistantDay.facts(model, suite, cash: nil), steps: steps,
      later: AssistantDay.later(model, suite, shown: steps.count))
  }

  /// What is asked, read on the phone. With `nobody` known, a name stays as it was said.
  private func understand(_ said: String, nobody: Bool = false) async -> AssistantCommand {
    await read(said, nobody: nobody).command
  }

  /// What is asked, and whether more was asked after it: one thing is done at a time.
  private func read(_ said: String, nobody: Bool = false) async -> (command: AssistantCommand, more: Bool) {
    let people = nobody ? [] : namesGiven
    let today = ISODates.today()
    // "Dinars" are the company's own, when it keeps its books in dinars.
    let own = one.format.currency
    let dinar = Self.dinars.contains(own) ? own : "KWD"
    return await Task.detached(priority: .userInitiated) {
      AssistantParser.read(said, names: Self.names(people), today: today, dinar: dinar)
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

  private nonisolated static func names(_ given: [Given]) -> [AssistantName] {
    given.map { AssistantName(id: $0.id, kind: $0.kind, names: $0.names) }
  }

  /// Those of `kinds` a name may mean, the closest first. Only the `current` ones for a new record:
  /// its form leaves out the archived and those who left.
  private func match(_ name: String, _ kinds: Set<AssistantName.Kind>, current: Bool = false) async
    -> [AssistantName]
  {
    guard !name.isEmpty else { return [] }
    let people = namesGiven.filter { !(current && $0.old) }
    return await Task.detached(priority: .userInitiated) {
      AssistantNames.matches(name, kinds: kinds, among: Self.names(people))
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

  func reply(to command: AssistantCommand, said: String) async -> AssistantReply {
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
        text: "\(summary) \(t("I would start with this: {step}.", ["step": first.title]))", steps: shown)
    case .figure(let figure): return await self.figure(figure)
    case .balance(let name): return await balance(name, said: said)
    case .open(let page): return open(page)
    case .find(let text): return await find(text)
    case .record(let text, let action): return await record(text, action, said: said)
    case .create(let draft): return await create(draft, said: said)
    case .ask: return unknown(said)
    }
  }

  /// Whether the answer is read from the company's records. A page, the report (which waits by
  /// itself) and tasks are not.
  private static func reads(_ command: AssistantCommand) -> Bool {
    switch command {
    case .open, .ask, .report, .figure(.tasks): return false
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
    case .leave, .tasks: return closed
    }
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
    let owed = AssistantDay.debtors("invoice", one).filter { $0.id == first.id }
    let shown = one.contactName(first.id)
    // "Noor Pharmacy" is not Noor Clinic: nobody is told what another one owes as if it were theirs.
    let heard = await nameSaid(name, of: first, in: said)
    guard isWhole(heard, first.id) else {
      return AssistantReply(
        text: unsure(heard, shown), steps: [client(first.id, detail: "", vendor: first.kind == .vendor)])
    }
    var lines: [String] = []
    if let amount = AssistantDay.written(AssistantDay.open("invoice", one, of: first.id), one) {
      lines.append(t("{name} owes you {amount}.", ["name": shown, "amount": amount]))
    }
    if let amount = AssistantDay.written(AssistantDay.open("bill", one, of: first.id), one) {
      lines.append(t("You owe {name} {amount}.", ["name": shown, "amount": amount]))
    }
    if lines.isEmpty { lines.append(t("Nothing is open with {name}.", ["name": shown])) }
    var steps: [AssistantStep] = []
    if let most = owed.first, suite.access(.books).canEdit {
      if let doc = invoices(of: first.id).first {
        steps.append(
          AssistantStep(
            id: "remind:\(first.id)", title: t("Remind {name} to pay", ["name": shown]), detail: doc.str("number"),
            button: t("Send reminder"), icon: .bellRing, tint: .red,
            act: .send(document: doc.rid, .email(reminder: true))))
      }
      steps.append(
        AssistantStep(
          id: "pay:\(first.id)", title: t("Record payment received"),
          detail: one.format.money(most.amount, most.currency), button: AssistantVerb.record, icon: .banknote,
          tint: .green,
          act: .create(
            AssistantDraft(kind: "payment_in", name: shown, amount: most.amount, currency: most.currency),
            contact: first.id)))
    }
    steps.append(client(first.id, detail: "", vendor: first.kind == .vendor))
    return AssistantReply(text: lines.joined(separator: " "), steps: steps)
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
    for _ in 0..<30 where !index.covers(now) { try? await Task.sleep(for: .milliseconds(100)) }
    let (hits, sure) = await search(text, people: access.people)
    guard let first = hits.first else { return notFound(text) }
    let format = one.format
    let steps = hits.prefix(6).map { entry in
      AssistantStep(
        id: entry.key, title: entry.title,
        detail: [entry.subtitle ?? "", entry.amount.map { format.money($0.value, $0.currency) } ?? ""]
          .filter { !$0.isEmpty }.joined(separator: " · "),
        button: AssistantVerb.open, icon: AssistantBrain.icon(entry), tint: .primary, act: .found(entry))
    }
    if hits.count == 1, sure {
      return AssistantReply(text: t("Opening {page}.", ["page": first.title]), steps: Array(steps), act: .found(first))
    }
    return AssistantReply(text: t("Here is what I found for “{text}”.", ["text": text]), steps: Array(steps))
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

  /// An invoice sent and not paid in full.
  private func isOpen(_ doc: JSONValue) -> Bool {
    let status = doc.str("status")
    return doc.str("type") == "invoice" && (status == "sent" || status == "partial")
      && (doc.obj("totals")?.num("balance") ?? 0) > 0
  }

  /// A client's open invoices, the oldest due first.
  private func invoices(of clientId: String) -> [JSONValue] {
    one.records(.documents).filter { $0.str("clientId") == clientId && isOpen($0) }.sorted { ($0.text("dueDate") ?? $0.str("issueDate")) < ($1.text("dueDate") ?? $1.str("issueDate")) }
  }

  /// Invoices and quotes with the number said ("INV-0107", "107"): what can be sent to a client.
  private func numbered(_ said: String) -> [JSONValue] {
    let company = one.company ?? .object([:])
    let rules = ["invoice": DcRules.rule(company, "invoice"), "quote": DcRules.rule(company, "quote")]
    let found = one.records(.documents).filter { doc in
      guard let rule = rules[doc.str("type")] else { return false }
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

  private func record(_ text: String, _ action: AssistantRecordAction, said: String) async -> AssistantReply {
    if action == .delete { return await delete(text) }
    guard books else { return closed }
    guard suite.access(.books).canEdit else { return lookOnly }
    let mode: DcSendState.Mode = action == .whatsapp ? .whatsapp : .email(reminder: action == .remind)
    var documents: [JSONValue] = []
    var sure = true
    // Asked instead of anything else, when a word of the name said is not the client's.
    var doubt: String?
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
      if text.isEmpty {
        guard action == .remind else { return AssistantReply(text: t("Which invoice? Say its number or the client.")) }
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
      let id = found[0].id
      let name = one.contactName(id)
      // "Harbour Lights" is not Blue Harbour: no message is made ready for another client than the one said.
      if !isWhole(text, id) {
        sure = false
        doubt = unsure(text, name)
      }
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

  private func create(_ asked: AssistantDraft, said: String) async -> AssistantReply {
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
    let groups = suite.createGroups(current: suite.currentApp(path: Route.home.path).id)
    guard let action = groups.flatMap(\.actions).first(where: { $0.id == draft.kind }) else {
      return AssistantReply(
        text: suite.readOnly
          ? t("You can look at this company, not change it.") : t("I can’t start that one for you in this company."))
    }
    let name = t(action.command)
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
          return AssistantReply(text: unsure(heard, only.name), steps: steps)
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
    return AssistantReply(
      text: Self.fills(draft, contact: contact)
        ? t("I opened {form} and filled in what you said. Check it, then tap Save.", ["form": name])
        : t("Opening {page}.", ["page": name]),
      steps: [starts(draft, contact: contact, title: name, icon: action.icon)],
      act: .create(draft, contact: contact))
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
  private func finish(_ act: AssistantStep.Act, saying text: String) {
    let told: @MainActor () -> Void = { [model] in
      model.confirm(text)
      model.ai.speakIfAsked(text)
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
    guard model.ai.guiding else {
      perform(step.act)
      return
    }
    let ids = step.putsOff
    perform(step.act, then: { AssistantLater.shared.putOff(ids) })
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

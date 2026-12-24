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
    let command = await understand(said)
    guard case .ask = command else {
      let reply = await reply(to: command, said: said)
      guard ai.place.epoch == asked.epoch else { return }
      if let act = reply.act {
        // The panel was closed meanwhile: nothing opens over what the person does now.
        guard ai.place == asked else { return }
        ai.answered(said, with: reply)
        finish(act, saying: reply.text)
      } else {
        ai.answered(said, with: reply)
        if ai.place == asked { ai.speakIfAsked(reply.text) }
      }
      return
    }
    guard ai.place.epoch == asked.epoch else { return }
    guard AIAssistant.available(model) else {
      let reply = unknown(said)
      ai.answered(said, with: reply)
      ai.speakIfAsked(reply.text)
      return
    }
    guard Connectivity.online else {
      ai.answered(said, with: AssistantReply(text: t("The AI assistant needs an internet connection.")))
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

  /// The AI service named something to do; done only while the panel it was `asked` in is open.
  func act(on command: AssistantCommand, said: String, asked: AIAssistantStore.Place) async -> AssistantReply {
    let reply = await reply(to: command, said: said)
    if let act = reply.act, model.ai.place == asked { finish(act, saying: reply.text) }
    return reply
  }

  private func understand(_ said: String) async -> AssistantCommand {
    let people = namesGiven
    let today = ISODates.today()
    return await Task.detached(priority: .userInitiated) {
      AssistantParser.parse(said, names: Self.names(people), today: today)
    }.value
  }

  // MARK: Names

  private struct Given: Sendable {
    let id: String
    let kind: AssistantName.Kind
    let names: [String]
  }

  /// The clients, vendors and employees this person may see.
  private var namesGiven: [Given] {
    let books = self.books || suite.access(.crm).canOpen
    let people = suite.opensPeople
    return one.memo("assistant.names|\(books)|\(people)") {
      var out: [Given] = []
      if books {
        for contact in one.records(.clients) {
          let names = [localName(contact), contact.str("name"), contact.str("nameAr")]
          let vendor = contact["isVendor"]?.bool == true
          if vendor { out.append(Given(id: contact.rid, kind: .vendor, names: names)) }
          if !vendor || contact["isCustomer"]?.bool == true {
            out.append(Given(id: contact.rid, kind: .customer, names: names))
          }
        }
      }
      if people {
        for person in one.records(.employees) {
          out.append(
            Given(
              id: person.rid, kind: .employee, names: [localName(person), person.str("name"), person.str("nameAr")]))
        }
      }
      return out
    }
  }

  /// Names likely to be said, for the recognizer on this iPhone (never sent anywhere): this
  /// company's, the clients first.
  var spokenNames: [String] { namesGiven.prefix(100).compactMap(\.names.first) }

  private nonisolated static func names(_ given: [Given]) -> [AssistantName] {
    given.map { AssistantName(id: $0.id, kind: $0.kind, names: $0.names) }
  }

  private func match(_ name: String, _ kinds: Set<AssistantName.Kind>) async -> [AssistantName] {
    guard !name.isEmpty else { return [] }
    let people = namesGiven.filter { kinds.contains($0.kind) }
    return await Task.detached(priority: .userInitiated) {
      AssistantNames.matches(name, among: Self.names(people))
    }.value
  }

  // MARK: Answers

  func reply(to command: AssistantCommand, said: String) async -> AssistantReply {
    switch command {
    case .report:
      return AssistantReply(text: AssistantDay.greeting(model), report: true)
    case .next:
      let steps = AssistantDay.steps(model, suite)
      guard let first = steps.first else { return AssistantReply(text: AssistantDay.summary(steps)) }
      var shown = Array(steps.prefix(4))
      if steps.count > 1 { shown.append(Self.guideStep(steps.count)) }
      return AssistantReply(
        text: "\(AssistantDay.summary(steps)) \(t("I would start with this: {step}.", ["step": first.title]))",
        steps: shown)
    case .figure(let figure): return await self.figure(figure)
    case .balance(let name): return await balance(name)
    case .open(let page): return open(page)
    case .find(let text): return await find(text)
    case .record(let text, let action): return await record(text, action)
    case .create(let draft): return await create(draft)
    case .ask: return unknown(said)
    }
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
    let money = one.memo("assistant.money|\(one.day)") { AssistantDay.DayMoney(one) }
    switch figure {
    case .cash:
      // The whole ledger, worked out off the screen's thread.
      let cash = await HomeMoney.cashPrepared(one)
      return AssistantReply(
        text: t("You have {amount} in the bank and cash.", ["amount": format.acMoney(cash)]),
        steps: [page("/banking")])
    case .owed:
      let open = debtors("invoice")
      var lines: [String] = []
      if let owed = total(open) { lines.append(t("Clients owe you {amount}.", ["amount": owed])) }
      if let late = total(debtors("invoice", late: true)) {
        lines.append(t("{amount} of it is late.", ["amount": late]))
      }
      return AssistantReply(
        text: lines.isEmpty ? t("No client owes you anything.") : lines.joined(separator: " "),
        steps: open.filter { !$0.id.isEmpty }.prefix(3).map { client($0.id, detail: format.money($0.amount, $0.currency)) }
          + [page("/invoices?status=unpaid")])
    case .overdue:
      let late = total(debtors("invoice", late: true))
      return AssistantReply(
        text: late.map { t("{amount} is late from your clients.", ["amount": $0]) } ?? t("No invoice is late."),
        steps: [page("/invoices?status=overdue")])
    case .bills:
      let owed = total(debtors("bill"))
      return AssistantReply(
        text: owed.map { t("You have {amount} of bills to pay.", ["amount": $0]) } ?? t("You have no bills to pay."),
        steps: [page("/bills?status=unpaid")])
    case .sales:
      var text = t("You invoiced {amount} this month.", ["amount": format.money(money.sales)])
      if money.salesBefore > 0 {
        text += " " + t("By this day last month it was {amount}.", ["amount": format.money(money.salesBefore)])
      }
      return AssistantReply(text: text, steps: [page("/invoices")])
    case .leave, .tasks: return closed
    }
  }

  /// What is open with one contact in one currency.
  private struct Owing: Hashable {
    let id: String
    let currency: String
    var amount = 0.0
  }

  /// Who owes the most: the company's own currency first, then the others.
  private func debtors(_ type: String, late: Bool = false) -> [Owing] {
    let base = one.format.currency
    let today = one.day
    return one.memo("assistant.debtors|\(type)|\(late)|\(today)") {
      var sums: [Owing: [Double]] = [:]
      for doc in one.records(.documents) where doc.str("type") == type {
        let status = doc.str("status")
        let balance = doc.obj("totals")?.num("balance") ?? 0
        guard status == "sent" || status == "partial", balance > 0 else { continue }
        if late, (doc.text("dueDate") ?? "9999") >= today { continue }
        sums[Owing(id: doc.str("clientId"), currency: doc.text("currency") ?? base), default: []].append(balance)
      }
      return sums.map {
        Owing(id: $0.key.id, currency: $0.key.currency, amount: HomeMoney.sum($0.value, currency: $0.key.currency))
      }
      .sorted { a, b in
        if a.currency != b.currency { return a.currency == base || (b.currency != base && a.currency < b.currency) }
        return a.amount == b.amount ? a.id < b.id : a.amount > b.amount
      }
    }
  }

  /// Added up, each currency by itself: "KD 1,250.000 + US$ 300.00"; nil when nothing is open.
  private func total(_ open: [Owing]) -> String? {
    var order: [String] = []
    var sums: [String: [Double]] = [:]
    for each in open {
      if sums[each.currency] == nil { order.append(each.currency) }
      sums[each.currency, default: []].append(each.amount)
    }
    guard !order.isEmpty else { return nil }
    return order.map { one.format.money(HomeMoney.sum(sums[$0] ?? [], currency: $0), $0) }.joined(separator: " + ")
  }

  private func client(_ id: String, detail: String, vendor: Bool = false) -> AssistantStep {
    AssistantStep(
      id: "contact:\(id)", title: one.contactName(id), detail: detail, button: AssistantVerb.open, icon: .users,
      tint: vendor ? .amber : .primary, act: .route(.contact(vendor ? .vendor : .customer, id: id)))
  }

  private func balance(_ name: String) async -> AssistantReply {
    guard books else { return closed }
    let found = await match(name, [.customer, .vendor])
    guard let first = found.first else { return notFound(name) }
    var ids: [(id: String, vendor: Bool)] = []
    for each in found where !ids.contains(where: { $0.id == each.id }) { ids.append((each.id, each.kind == .vendor)) }
    if ids.count > 1 { return which(ids) }
    let owed = debtors("invoice").filter { $0.id == first.id }
    let shown = one.contactName(first.id)
    var lines: [String] = []
    if let amount = total(owed) { lines.append(t("{name} owes you {amount}.", ["name": shown, "amount": amount])) }
    if let amount = total(debtors("bill").filter { $0.id == first.id }) {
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
    index.refresh(model, people: access.people)
    // The first search after opening the app waits a moment for the records.
    for _ in 0..<30 where index.entries == nil { try? await Task.sleep(for: .milliseconds(100)) }
    let lists = [index.entries ?? [], catalog.entries]
    let people = access.people
    var hits = await Task.detached(priority: .userInitiated) {
      SearchRank.search(lists, text).filter { people || !SearchSources.isPeopleItem($0) }
    }.value
    if hits.isEmpty {
      // Said in the other language's letters, or not quite right.
      let found = await match(text, [.customer, .vendor, .employee])
      hits = found.prefix(5).compactMap { name in
        index.byKey["\(name.kind == .employee ? "employee" : "contact"):\(name.id)"]
      }
    }
    guard let first = hits.first else { return notFound(text) }
    let format = one.format
    let steps = hits.prefix(6).map { entry in
      AssistantStep(
        id: entry.key, title: entry.title,
        detail: [entry.subtitle ?? "", entry.amount.map { format.money($0.value, $0.currency) } ?? ""]
          .filter { !$0.isEmpty }.joined(separator: " · "),
        button: AssistantVerb.open, icon: AssistantBrain.icon(entry), tint: .primary, act: .found(entry))
    }
    if hits.count == 1 {
      return AssistantReply(text: t("Opening {page}.", ["page": first.title]), steps: Array(steps), act: .found(first))
    }
    return AssistantReply(text: t("Here is what I found for “{text}”.", ["text": text]), steps: Array(steps))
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

  /// Invoices and quotes with this number ("INV-0107", "107").
  private func numbered(_ text: String) -> [JSONValue] {
    let wanted = SearchNormalize.compact(text)
    guard wanted.contains(where: \.isNumber) else { return [] }
    // What can be sent to a client.
    let documents = one.records(.documents).filter { ["invoice", "quote"].contains($0.str("type")) }
    let exact = documents.filter { SearchNormalize.compact($0.str("number")) == wanted }
    if !exact.isEmpty { return exact }
    return documents.filter { doc in
      let number = SearchNormalize.compact(doc.str("number"))
      guard number.hasSuffix(wanted) else { return false }
      // "107" is INV-0107, not INV-2107.
      let before = number.dropLast(wanted.count).last
      return before == nil || before == "0" || before?.isNumber == false
    }
  }

  /// The documents meant by a number said among other words ("Blue Harbour about 107"): the
  /// number says which one, the name whose. Nil when no number is said, or it is part of a name.
  private func numbered(among text: String) async -> [JSONValue]? {
    let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
    guard let number = words.first(where: { $0.contains(where: \.isNumber) }) else { return nil }
    let compact = SearchNormalize.compact(number)
    // "Area 51 Trading" is a client, not a document.
    if await match(text, [.customer]).contains(where: { SearchNormalize.compact($0.name).contains(compact) }) {
      return nil
    }
    let found = numbered(number)
    let theirs = Set(await match(words.filter { $0 != number }.joined(separator: " "), [.customer]).map(\.id))
    return theirs.isEmpty ? found : found.filter { theirs.contains($0.str("clientId")) }
  }

  private func record(_ text: String, _ action: AssistantRecordAction) async -> AssistantReply {
    if action == .delete {
      if suite.readOnly { return AssistantReply(text: t("You can look at this company, not change it.")) }
      var reply = text.isEmpty ? AssistantReply(text: "") : await find(text)
      reply.act = nil
      reply.text = t("I don’t delete anything myself. Open the record: Delete is in its “⋯” menu.")
      return reply
    }
    guard books else { return closed }
    guard suite.access(.books).canEdit else { return AssistantReply(text: t("You can look at this company, not change it.")) }
    let mode: DcSendState.Mode = action == .whatsapp ? .whatsapp : .email(reminder: action == .remind)
    var documents = numbered(text)
    if documents.isEmpty, let said = await numbered(among: text) {
      // Never another invoice than the one named.
      if said.isEmpty { return notFound(text) }
      documents = said
    }
    if action == .remind, let first = documents.first {
      documents = documents.filter { isOpen($0) }
      if documents.isEmpty {
        return AssistantReply(
          text: t("{number} has nothing left to pay.", ["number": first.text("number") ?? t("Draft")]),
          steps: [client(first.str("clientId"), detail: "")])
      }
    }
    if documents.isEmpty {
      if text.isEmpty {
        guard action == .remind else { return AssistantReply(text: t("Which invoice? Say its number or the client.")) }
        let late = AssistantDay.steps(model, suite).filter { $0.id.hasPrefix("remind:") }
        return late.isEmpty
          ? AssistantReply(text: t("No invoice is late."))
          : AssistantReply(text: t("These clients are late. Who should I remind?"), steps: Array(late.prefix(6)))
      }
      let found = await match(text, [.customer])
      if found.isEmpty { return notFound(text) }
      if found.count > 1 { return which(found.map { ($0.id, false) }) }
      documents = invoices(of: found[0].id)
      if documents.isEmpty {
        return AssistantReply(
          text: t("{name} has no open invoice.", ["name": one.contactName(found[0].id)]),
          steps: [client(found[0].id, detail: "")])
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
      if waits(documents[0]) {
        return AssistantReply(
          text: t("This one is still a draft. Open it, check it, then send it from its page: that issues it."),
          steps: [only])
      }
      return AssistantReply(
        text: t("Here is the message for {name}. Check it, then send it.", ["name": only.title]), steps: [only],
        act: only.act)
    }
    return AssistantReply(text: t("Which one should I send?"), steps: documents.prefix(6).map(step))
  }

  // MARK: A new record

  private func create(_ asked: AssistantDraft) async -> AssistantReply {
    var draft = asked
    if draft.kind == "task" {
      guard model.tasks.me != nil, model.tasks.can.canCreate else {
        return AssistantReply(text: t("You can’t add tasks in Maham Tasks."))
      }
      return AssistantReply(
        text: Self.fills(draft, contact: nil)
          ? t("I filled in the task. Check it, then tap Save.")
          : t("Opening {page}.", ["page": tt("palette.newTask")]), act: .create(draft, contact: nil))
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
      let found = await match(draft.name, kinds)
      if found.count > 1 {
        return AssistantReply(
          text: t("I found more than one. Which do you mean?"),
          steps: found.prefix(6).map { match in
            AssistantStep(
              id: "\(draft.kind):\(match.id)", title: match.name, detail: name, button: t("Choose"), icon: action.icon,
              act: .create(draft, contact: match.id))
          })
      }
      if let only = found.first {
        contact = only.id
        draft.name = only.name
      } else if draft.kind == "expense" {
        // Not a vendor: what it was for.
        if draft.note.isEmpty { draft.note = draft.name }
        draft.name = ""
      } else if kinds != [.employee] {
        // Nobody by that name yet: start with the contact, or without one.
        let vendor = kinds == [.vendor]
        return AssistantReply(
          text: t("I don’t know “{text}” yet. Add them first, or start without them?", ["text": draft.name]),
          steps: [
            AssistantStep(
              id: "new:\(draft.name)", title: vendor ? t("New vendor") : t("New client"), detail: draft.name,
              button: t("Add"), icon: .userPlus, tint: .green,
              act: .create(AssistantDraft(kind: vendor ? "vendor" : "client", name: draft.name), contact: nil)),
            AssistantStep(
              id: "bare:\(draft.kind)", title: t(action.command), button: t("Start"), icon: action.icon,
              act: .create(
                AssistantDraft(
                  kind: draft.kind, amount: draft.amount, currency: draft.currency, note: draft.note,
                  method: draft.method),
                contact: nil)),
          ])
      }
    }
    return AssistantReply(
      text: Self.fills(draft, contact: contact)
        ? t("I opened {form} and filled in what you said. Check it, then tap Save.", ["form": name])
        : t("Opening {page}.", ["page": name]),
      act: .create(draft, contact: contact))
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
    var reply = AssistantReply(
      text: t(
        "I can open pages, find records, tell you the figures and start new records. For other questions, turn on the AI service in Settings."
      ))
    if let subject = AssistantParser.subject(of: said) { reply.steps.append(page(subject.page)) }
    if !suite.readOnly { reply.steps.append(page("/settings/ai")) }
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

  /// A step's button. Taken through them one by one, the next one follows.
  func perform(_ step: AssistantStep) {
    if model.ai.guiding { AssistantLater.shared.putOff(step.id) }
    perform(step.act)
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
        router.guarded { [suite] in suite.department = .tasks }
      } else {
        router.openHere(path: path)
      }
    case .route(let route): router.openHere(path: route.path)
    case .send(let id, let mode):
      guard let doc = one.record(.documents, id) else { return }
      router.openHere(path: Route.salesDocument(doc.str("type") == "quote" ? .quote : .invoice, id: id).path) {
        DcSendRequest.shared.ask(id, mode)
        then?()
      }
    case .create(let draft, let contact): start(draft, contact: contact, then: then)
    case .task(let id):
      router.guarded { [suite] in
        suite.tasksLink = "/tasks?task=\(id)"
        suite.department = .tasks
      }
    case .found(let entry):
      if entry.kind == .file {
        if let file = one.record(.attachments, String(entry.key.dropFirst("file:".count))) { model.openFile(file) }
      } else if entry.kind == .item {
        // An item has no page: its dialog, over the list.
        let id = String(entry.key.dropFirst("item:".count))
        router.openHere(path: entry.to) { [chrome] in chrome.itemToOpen = id }
      } else {
        router.openHere(path: entry.to)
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
    guard let action = groups.flatMap(\.actions).first(where: { $0.id == draft.kind }) else { return }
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

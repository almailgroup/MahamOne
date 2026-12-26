import MahamKit
import SwiftUI

// The cheque register (`src/apps/books/pages/cheques/index.tsx`): cheques
// received and issued (payments by cheque) and security cheques, and the
// cheque layouts (`cheques/layouts.tsx`, `src/lib/cheque-layouts.ts`).

/// Open cheques falling due in a window: how many, and their total in
/// company-currency minor units.
struct CtMaturity {
  var count = 0
  var amount: Int64 = 0
}

/// `/cheques`: Cheques received / Cheques issued / Security cheques.
struct CtChequesPage: View {
  /// This page's own address: a link's query is taken only when it names this page.
  @Environment(\.linkPath) private var linkPath
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var tab = "received"
  @State private var filter = "open"
  @State private var heldOnly = "held"
  /// Cheques waiting for an approver's confirmation, on their own (`?filter=pending`).
  @State private var pending = false
  @State private var query = ""
  @State private var shown = 50
  @State private var securityActions = PmSecurityState()
  /// A row's cheque actions (`ChequeRowMenu`): the payment they are for, and their dialogs.
  @State private var rowPayment: JSONValue?
  @State private var rowActions = PmChequeState()

  init() {}

  var body: some View {
    let one = model.one
    let received = cheques(out: false)
    let issued = cheques(out: true)
    let security = one.records(.securityCheques)
    let held = security.filter { $0.str("status") == "held" }
    WebPage(refresh: { [model] in await model.one.sync() }) {
      PageHeader(
        t("Cheques"), description: t("Post-dated cheques received and issued, and security cheques you hold.")
      ) {
        headerActions
      }
      Segmented(
        selection: $tab,
        options: [
          SegmentOption("received", t("Cheques received"), count: received.filter { isOpen($0) }.count),
          SegmentOption("issued", t("Cheques issued"), count: issued.filter { isOpen($0) }.count),
          SegmentOption("security", t("Security cheques"), count: held.count),
        ]
      )
      .padding(.bottom, 20)
      if tab == "security" {
        securityTab(security, held: held)
      } else {
        register(tab == "issued" ? issued : received, outgoing: tab == "issued")
      }
    }
    // The waiting view stays as the tab changes, as the website keeps `filter=pending`.
    .onChange(of: [tab, filter, query]) { _, _ in shown = 50 }
    // `?tab=issued&filter=week` (search's shortcuts, the dashboards' links).
    .onAppear { takeQuery() }
    .onChange(of: ListChipRequest.shared.serial) { _, _ in takeQuery() }
    .onChange(of: securityActions.cashedTab) { _, cashed in showCashed(cashed) }
    .modifier(PmSecurityDialogs(state: securityActions))
    // A cheque replaced from the register stays on the register (no `onReplaced`).
    .modifier(PmChequeDialogs(payment: rowPayment, state: rowActions, opensReplacement: false))
  }

  @ViewBuilder private var headerActions: some View {
    if tab == "issued", model.one.company?.flag("chequePrinting") == true {
      WebButton(t("Cheque layouts"), icon: .layoutTemplate, variant: .outline) { router.push(.chequeLayouts) }
    }
    // The register as the web prints it (`/cheques/print`).
    PrintPageButton(
      title: t("Print"), size: .md, page: .chequeRegister,
      path: "/cheques/print?tab=\(tab)&filter=\(filter)\(tab == "security" && heldOnly == "all" ? "&all=1" : "")",
      name: "Cheques \(ISODates.today())")
    newAction
  }

  /// Record a cheque received or issued, or add a security cheque, once they can be saved here.
  @ViewBuilder private var newAction: some View {
    if tab == "security" {
      PmAddSecurityButton(state: securityActions)
    } else if PmUI.payments && PmUI.edits(model) {
      if tab == "issued" {
        WebButton(t("Record cheque issued"), icon: .plus, haptic: .press) {
          NewIntent.start(method: "cheque")
          router.push(.newPayment(.made))
        }
      } else {
        WebButton(t("Record cheque received"), icon: .plus, haptic: .press) {
          NewIntent.start(method: "cheque")
          router.push(.newPayment(.received))
        }
      }
    }
  }

  /// Payments with a tracked cheque, received or issued (`chequePayments`).
  private func cheques(out: Bool) -> [JSONValue] {
    model.one.records(.payments).filter { payment in
      payment.str("method") == "cheque" && payment.obj("cheque") != nil && CtPayments.isOut(payment) == out
    }
  }

  private func isOpen(_ payment: JSONValue) -> Bool {
    CtCheques.isOpen(payment.obj("cheque")?.str("status") ?? "")
  }

  private var companyCurrency: String { model.one.format.currency }
  private var precision: Int { Money.precision(companyCurrency) }

  private func companyMoney(_ minor: Int64) -> String {
    model.one.format.money(ctMajor(minor, precision), companyCurrency)
  }

  // MARK: Received and issued

  @ViewBuilder private func register(_ list: [JSONValue], outgoing: Bool) -> some View {
    let today = DocRules.today
    let strip = maturity(list, today: today)
    CtFigureGrid {
      CtFigure(
        label: outgoing ? t("Past date, not cleared") : t("Overdue to deposit"), value: companyMoney(strip[0].amount),
        hint: tp(strip[0].count, "{count} cheque", "{count} cheques"), alert: strip[0].count > 0)
      CtFigure(
        label: t("Due today"), value: companyMoney(strip[1].amount),
        hint: tp(strip[1].count, "{count} cheque", "{count} cheques"))
      CtFigure(
        label: t("Next 7 days"), value: companyMoney(strip[2].amount),
        hint: tp(strip[2].count, "{count} cheque", "{count} cheques"))
      CtFigure(
        label: t("Next 30 days"), value: companyMoney(strip[3].amount),
        hint: tp(strip[3].count, "{count} cheque", "{count} cheques"))
    }
    .padding(.bottom, 20)
    // The empty state, unless the waiting requests were asked for (`!pendingView`).
    if list.isEmpty && !pending {
      Card {
        if suLoading(model, empty: true) {
          DataLoadingRow()
        } else {
          WebEmptyState(
            icon: .banknote, title: outgoing ? t("No cheques issued yet") : t("No cheques received yet"),
            description: outgoing
              ? t("Pay a bill by cheque to follow it here until the vendor presents it.")
              : t(
                "Record a payment by cheque to follow it here until it clears. Post-dated cheques show when they can be deposited."
              )
          ) {
            newAction
            waitingLink(outgoing ? "issued" : "received")
          }
        }
      }
    } else {
      let rows = self.rows(list, today: today)
      ListCard {
        Segmented(selection: filterChoice, options: filters(outgoing: outgoing) + waitingOption(outgoing ? "issued" : "received"), small: true)
        TextInput(text: $query, placeholder: t("Search cheques…"), leadingIcon: .search)
      } rows: {
        if pending {
          waitingList(outgoing ? "issued" : "received")
        } else if rows.isEmpty {
          CtEmptyText(t("No cheques match."), centered: true)
        } else {
          let waitingOn = self.waitingOn
          ForEach(rows.prefix(shown).map(Rec.init)) { record in
            CtChequeRow(payment: record.raw, outgoing: outgoing, today: today, waiting: waitingOn.contains(record.id))
              .rowActions { actions(record.raw) }
          }
          if rows.count > shown {
            ListShowMore(remaining: rows.count - shown) { shown += 50 }
          }
        }
        if pending {
          // Requests aren't cheques yet: no count or total of them.
          Text(t("Not in the books, the invoices and bills or the totals above until confirmed."))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
        } else {
          ListCardFooter {
            Text(tp(rows.count, "{count} cheque", "{count} cheques"))
            HStack(spacing: 4) {
              Text(t("Total"))
              Text(companyMoney(total(rows)))
                .foregroundStyle(palette.slate(900))
                .fontWeight(.semibold)
                .environment(\.layoutDirection, .leftToRight)
            }
          }
        }
      }
    }
  }

  /// `ChequeActionsMenu`: the cheque's actions where the person may change it, then its payment,
  /// Print cheque (when it can be printed) and Print voucher, opened as the payment's page opens them.
  /// Swiped: the next step of its life (Deposit at bank, Mark cleared).
  private func actions(_ payment: JSONValue) -> RowActions {
    let known = PmUI.edits(model) && PmUI.cheques ? PmChequeAction.available(payment) : []
    var steps = known.map { action in
      RowAction(
        label: action.label, icon: action.icon, tint: action == .clear ? .green : .blue,
        danger: action == .returned || action == .cancel
      ) {
        rowPayment = payment
        rowActions.prepare(action, payment: payment)
      }
    }
    var actions = RowActions()
    if let first = steps.first, !first.danger { actions.main = steps.removeFirst() }
    actions.others = [
      RowAction(label: t("Print voucher"), icon: .printer, tint: .gray) { openVoucher(payment) }
    ]
    actions.more = steps
    if PmChequePrintPage.printable(payment, model: model) {
      actions.more.append(
        RowAction(label: t("Print cheque"), icon: .printer) { router.push(.chequePrint(id: payment.rid)) })
    }
    return actions
  }

  /// The payment's voucher in the iPhone's viewer, where it can be printed (the payment page's Voucher).
  private func openVoucher(_ payment: JSONValue) {
    let model = self.model
    let input = CtVoucher.payment(payment, one: model.one)
    Task { @MainActor in
      do {
        let made = try await PDFRenderer.shared.voucher(input)
        FileViewer.show(try AppFiles.write(made.data, name: made.name, type: "application/pdf", key: "voucher"))
      } catch {
        model.toast = Toast(kind: .error, message: DcPdf.message(error))
      }
    }
  }

  // MARK: Waiting for confirmation

  /// The company's cheque requests waiting for an approver, on this tab (`onRegisterTab`).
  private func waiting(_ tab: String) -> [JSONValue] {
    model.one.records(.approvals)
      .filter { $0.str("status") == "pending" && CtChequeRequests.onTab($0, tab) }
      .sorted { $0.str("requestedAt") < $1.str("requestedAt") }
  }

  /// Cheques with a change (or their deletion) waiting for confirmation (`waitingOn`).
  private var waitingOn: Set<String> {
    let companyId = model.one.companyId ?? ""
    return Set(
      model.one.records(.approvals)
        .filter { $0.str("companyId") == companyId && $0.str("status") == "pending" && PmConfirm.isChequeRequest($0) }
        .map { $0.str("subjectId") })
  }

  /// Shown once the owner's rules ask for cheques to be confirmed, or while some wait.
  private func showsWaiting(_ tab: String) -> Bool {
    let rules = DcApprovals.rulesInEffect(model.one.company, model.one.writeLink)?["cheques"]
    let on = ["issued", "received", "securityOut"].contains { rules?[$0]?.bool == true }
    return on || !waiting(tab).isEmpty
  }

  private func waitingOption(_ tab: String) -> [SegmentOption<String>] {
    showsWaiting(tab) ? [SegmentOption("pending", t("Waiting for confirmation"), count: waiting(tab).count)] : []
  }

  /// The tab and filter the address asked for, once, read as the website reads its address: a tab
  /// or filter it doesn't name is Cheques received and Open (`registerTab`, `registerFilter`), and
  /// `?filter=pending` is the waiting view, over Open. `?q=` searches, among the security cheques
  /// held unless `&all=1` (one no longer held is found under All).
  private func takeQuery() {
    guard let asked = ListChipRequest.shared.takeQuery(page: linkPath) else { return }
    let named = asked["tab"] ?? ""
    tab = ["received", "issued", "security"].contains(named) ? named : "received"
    let chosen = asked["filter"] ?? ""
    pending = chosen == "pending"
    filter = filters(outgoing: tab == "issued").contains(where: { $0.value == chosen }) ? chosen : "open"
    if let words = asked["q"] {
      query = words
      heldOnly = asked["all"] == "1" ? "all" : "held"
    } else if asked["all"] == "1" {
      heldOnly = "all"
    }
  }

  /// A security cheque cashed: the tab its payment joined (`onCashed`), the filter as it was.
  private func showCashed(_ cashed: String?) {
    guard let cashed else { return }
    tab = cashed
    securityActions.cashedTab = nil
  }

  /// The waiting view (`?filter=pending`): the filter under it, and the one Print prints, is Open.
  private func showWaiting() {
    pending = true
    filter = "open"
  }

  /// The filter, with "Waiting for confirmation" as one of its choices.
  private var filterChoice: Binding<String> {
    Binding(
      get: { pending ? "pending" : filter },
      set: { value in
        if value == "pending" {
          showWaiting()
        } else {
          pending = false
          filter = value
        }
      })
  }

  /// Held or All, with "Waiting for confirmation"; leaving the waiting view drops the filter (Open).
  private var heldChoice: Binding<String> {
    Binding(
      get: { pending ? "pending" : heldOnly },
      set: { value in
        if value == "pending" {
          showWaiting()
        } else {
          if pending { filter = "open" }
          pending = false
          heldOnly = value
        }
      })
  }

  @ViewBuilder private func waitingLink(_ tab: String) -> some View {
    let count = waiting(tab).count
    if count > 0 {
      WebButton("\(t("Waiting for confirmation")) (\(count))", variant: .outline, size: .sm) { showWaiting() }
    }
  }

  /// `WaitingList`: each request as Approvals shows it, oldest first.
  @ViewBuilder private func waitingList(_ tab: String) -> some View {
    let requests = waiting(tab)
    if requests.isEmpty {
      CtEmptyText(t("Nothing is waiting for confirmation."), centered: true)
    } else {
      ForEach(requests.map(Rec.init)) { record in
        SuRequestCard(request: record.raw)
          .padding(.horizontal, 16)
          .padding(.vertical, 16)
          .overlay(alignment: .top) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
      }
    }
  }

  private func filters(outgoing: Bool) -> [SegmentOption<String>] {
    [
      SegmentOption("open", t("Open")),
      SegmentOption("week", t("Due in 7 days")),
      SegmentOption("overdue", outgoing ? t("Past date") : t("Overdue to deposit")),
      SegmentOption("returned", t("Returned")),
      SegmentOption("all", t("All")),
    ]
  }

  /// The cheques under the filter and search: open ones soonest first, the rest newest first.
  private func rows(_ list: [JSONValue], today: String) -> [JSONValue] {
    let one = model.one
    let matching = list.filter { payment in
      guard let cheque = payment.obj("cheque"), CtCheques.matches(cheque, filter, today: today) else { return false }
      return query.isEmpty || CtChequesPage.searchText(payment, cheque: cheque, one: one).matches(query)
    }
    let ascending = filter == "open" || filter == "week" || filter == "overdue"
    return matching.sorted { a, b in
      let (da, db) = (a.obj("cheque")?.str("date") ?? "", b.obj("cheque")?.str("date") ?? "")
      return ascending ? da < db : da > db
    }
  }

  static func searchText(_ payment: JSONValue, cheque: JSONValue, one: OneData) -> String {
    let contact = one.record(.clients, payment.str("clientId"))
    return [
      cheque.str("number"), cheque.str("drawer"), payment.str("number"), contact?.str("name") ?? "",
      contact?.str("nameAr") ?? "", CtCheques.bankName(cheque.str("bank")), cheque.str("bank"),
    ].joined(separator: " ")
  }

  /// Overdue, due today, the next 7 days and the next 30 (`maturity`).
  private func maturity(_ list: [JSONValue], today: String) -> [CtMaturity] {
    let currency = companyCurrency
    let places = precision
    var result = [CtMaturity(), CtMaturity(), CtMaturity(), CtMaturity()]
    let week = ISODates.addDays(today, 6)
    let month = ISODates.addDays(today, 29)
    for payment in list {
      guard let cheque = payment.obj("cheque") else { continue }
      let status = cheque.str("status")
      guard CtCheques.isOpen(status) else { continue }
      let date = cheque.str("date")
      let amount = CtCheques.minor(payment, companyCurrency: currency, precision: places)
      if status == "held", date < today { add(&result[0], amount) }
      if date == today { add(&result[1], amount) }
      if date >= today, date <= week { add(&result[2], amount) }
      if date >= today, date <= month { add(&result[3], amount) }
    }
    return result
  }

  private func add(_ bucket: inout CtMaturity, _ amount: Int64) {
    bucket.count += 1
    bucket.amount += amount
  }

  /// What the shown cheques add up to, void ones left out.
  private func total(_ rows: [JSONValue]) -> Int64 {
    let currency = companyCurrency
    let places = precision
    return rows.filter { !$0.flag("voided") }.reduce(Int64(0)) { sum, payment in
      sum + CtCheques.minor(payment, companyCurrency: currency, precision: places)
    }
  }

  // MARK: Security cheques

  @ViewBuilder private func securityTab(_ security: [JSONValue], held: [JSONValue]) -> some View {
    let currency = companyCurrency
    let places = precision
    let heldTotal = held.filter { $0.str("currency") == currency }.reduce(Int64(0)) { sum, cheque in
      sum + CtCheques.minor(cheque, companyCurrency: currency, precision: places)
    }
    Card {
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 8) {
          IconView(.shieldCheck, size: 16).foregroundStyle(palette[.amber(500)])
          Text(t("Held as security")).foregroundStyle(palette.slate(600))
        }
        .font(.web(14))
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(companyMoney(heldTotal))
            .font(.web(18, .semibold, tabular: true))
            .foregroundStyle(palette.slate(900))
            .environment(\.layoutDirection, .leftToRight)
          Text(tp(held.count, "{count} cheque", "{count} cheques"))
            .font(.web(14))
            .foregroundStyle(palette.slate(500))
        }
        Text(t("Not in the books until cashed."))
          .font(.web(14))
          .foregroundStyle(palette.slate(500))
      }
      .padding(16)
    }
    .padding(.bottom, 20)
    if security.isEmpty && !pending {
      Card {
        if suLoading(model, empty: true) {
          DataLoadingRow()
        } else {
          WebEmptyState(
            icon: .shieldCheck, title: t("No security cheques"),
            description: t(
              "Keep guarantee cheques here, such as rent deposits. They stay off the books, and only become a payment if you cash them."
            )
          ) {
            PmAddSecurityButton(state: securityActions)
            waitingLink("security")
          }
        }
      }
    } else {
      let rows = securityRows(security)
      ListCard {
        Segmented(
          selection: heldChoice,
          options: [SegmentOption("held", t("Held")), SegmentOption("all", t("All"))] + waitingOption("security"),
          small: true)
        TextInput(text: $query, placeholder: t("Search cheques…"), leadingIcon: .search)
      } rows: {
        if pending {
          waitingList("security")
        } else if rows.isEmpty {
          CtEmptyText(t("No cheques match."), centered: true)
        } else {
          let waitingOn = self.waitingOn
          ForEach(rows.map(Rec.init)) { record in
            CtSecurityChequeRow(cheque: record.raw, state: securityActions, waiting: waitingOn.contains(record.id))
          }
        }
      }
    }
  }

  /// Held ones (or all), newest first.
  private func securityRows(_ security: [JSONValue]) -> [JSONValue] {
    let one = model.one
    return security
      .filter { heldOnly == "all" || $0.str("status") == "held" }
      .filter { query.isEmpty || CtChequesPage.securitySearch($0, one: one).matches(query) }
      .sorted { a, b in
        (a.text("date") ?? a.str("createdAt")) > (b.text("date") ?? b.str("createdAt"))
      }
  }

  static func securitySearch(_ cheque: JSONValue, one: OneData) -> String {
    let contact = cheque.text("clientId").flatMap { one.record(.clients, $0) }
    return [
      cheque.str("number"), cheque.str("drawer"), cheque.str("purpose"), contact?.str("name") ?? "",
      contact?.str("nameAr") ?? "", CtCheques.bankName(cheque.str("bank")),
    ].joined(separator: " ")
  }
}

/// A cheque in the register: its number and status; the drawer (or payee);
/// "date · days to maturity · bank"; the amount. Under its status: replaced,
/// waiting for confirmation, and a printed cheque's leaf: printed, or changed
/// after printing (the leaf no longer matches it). It opens its payment.
struct CtChequeRow: View {
  let payment: JSONValue
  let outgoing: Bool
  let today: String
  /// A change of it (or its deletion) waits for an approver's confirmation.
  var waiting = false
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let cheque = payment.obj("cheque") ?? .object([:])
    let format = model.one.format
    let party = model.one.contactName(payment.text("clientId"))
    let status = cheque.str("status")
    let late = status == "held" && CtCheques.daysToMaturity(cheque.str("date"), today: today) < 0
    CtListRow(
      title: cheque.str("number"), subtitle: cheque.text("drawer") ?? (party.isEmpty ? "—" : party),
      detail: detail(cheque, format: format), detailTone: late ? .red(600) : nil,
      amount: format.money(payment.num("amount"), payment.text("currency")), amountMuted: payment.flag("voided")
    ) {
      Badge(status: StatusMeta.cheque(status, outgoing: outgoing))
      if cheque.text("replacedById") != nil { Badge(t("Replaced"), tone: .gray) }
      if waiting { Badge(t("Waiting for confirmation"), tone: .amber) }
      if cheque.text("printedAt") != nil {
        if status == "held" && PmChequePrint.printedLeafChanged(payment) {
          Badge(t("Changed after printing"), tone: .amber)
        } else {
          Badge(t("Printed"), tone: .gray)
        }
      }
    } action: {
      router.push(.payment(outgoing ? .made : .received, id: payment.rid))
    }
  }

  private func detail(_ cheque: JSONValue, format: CompanyFormat) -> String {
    var parts = [format.date(cheque.text("date")), CtCheques.maturityText(cheque, today: today)]
    if let bank = cheque.text("bank") { parts.append(CtCheques.bankName(bank)) }
    if cheque.str("status") == "returned", let reason = cheque.text("returnReason") { parts.append(reason) }
    return parts.filter { !$0.isEmpty }.joined(separator: " · ")
  }
}

/// A security cheque: its number, status and "Given"; who signed it (or
/// holds it) and what it guarantees; date, bank and when it was given back
/// or cashed; the amount. A cashed one opens its payment.
struct CtSecurityChequeRow: View {
  let cheque: JSONValue
  /// Its actions, once security cheques can be saved here.
  var state: PmSecurityState?
  /// A change of it (or its deletion) waits for an approver's confirmation.
  var waiting = false
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router

  var body: some View {
    let format = model.one.format
    let party = model.one.contactName(cheque.text("clientId"))
    let who = cheque.text("drawer") ?? (party.isEmpty ? "—" : party)
    let subtitle = [who, cheque.str("purpose")].filter { !$0.isEmpty }.joined(separator: " · ")
    CtListRow(
      title: cheque.str("number"), subtitle: subtitle, detail: detail(format),
      amount: format.money(cheque.num("amount"), cheque.text("currency")),
      badges: {
        Badge(status: StatusMeta.securityCheque(cheque.str("status")))
        if cheque.str("direction") == "out" { Badge(t("Given")) }
        if waiting { Badge(t("Waiting for confirmation"), tone: .amber) }
      },
      action: openPayment)
  }

  /// Its actions (where it can be saved), else a cashed cheque opens the payment it became.
  private var openPayment: (() -> Void)? {
    if let state, PmUI.security {
      let picked = cheque
      return { state.selected = picked }
    }
    guard let paymentId = cheque.text("paymentId") else { return nil }
    let direction: PaymentDirection = cheque.str("direction") == "out" ? .made : .received
    return { router.push(.payment(direction, id: paymentId)) }
  }

  private func detail(_ format: CompanyFormat) -> String {
    var parts = [cheque.text("date").map { format.date($0) } ?? t("Undated")]
    if let bank = cheque.text("bank") { parts.append(CtCheques.bankName(bank)) }
    let status = cheque.str("status")
    if status == "returned", let date = cheque.text("returnedOn") {
      parts.append(t("Given back on {date}", ["date": format.date(date)]))
    }
    if status == "cashed", let date = cheque.text("cashedOn") {
      parts.append(t("Cashed on {date}", ["date": format.date(date)]))
    }
    return parts.joined(separator: " · ")
  }
}

/// Which register tab a cheque request shows on (`onRegisterTab`, src/features/approvals/cheque-changes.ts).
enum CtChequeRequests {
  /// `chequeSummary(request).direction`: of the payment proposed, the cheque replacing or cashed, or the one before.
  static func direction(_ request: JSONValue) -> String {
    let out: (JSONValue?) -> String = { $0?["direction"] == .string("out") ? "out" : "in" }
    if let proposal = PmConfirm.proposedPayment(request) { return out(proposal) }
    let kind = request.str("kind")
    if kind == "cheque_replace" || kind == "security_cheque_cash" { return out(request["after"]) }
    return out(request["before"])
  }

  static func onTab(_ request: JSONValue, _ tab: String) -> Bool {
    guard PmConfirm.isChequeRequest(request) else { return false }
    if tab == "security" { return request.str("subjectTbl") == "securityCheques" }
    // Cashing a security cheque records a payment: it shows with those too.
    if request.str("subjectTbl") != "payments" && request.str("kind") != "security_cheque_cash" { return false }
    return direction(request) == (tab == "issued" ? "out" : "in")
  }
}

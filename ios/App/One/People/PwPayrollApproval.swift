import MahamKit
import SwiftUI

// Salary approval by the Super Admin (#10) on the iPhone
// (src/features/payroll/approval-panel.tsx): where a pay run is with its
// approval, on the pay run; and, on Approvals, a pay run's request with its
// totals by department and position and, on this iPhone only, each
// employee's pay.

enum PwPayrollApproval {
  /// `payrollStatusMeta(status)`.
  static func status(_ status: String) -> StatusMeta {
    switch status {
    case "pending": StatusMeta(label: "Waiting for the Super Admin", tone: .amber)
    case "approved": StatusMeta(label: "Approval given", tone: .blue)
    case "rejected": StatusMeta(label: "Not approved", tone: .red)
    case "cancelled": StatusMeta(label: "Taken back", tone: .gray)
    case "applied": StatusMeta(label: "Approval given, pay run approved", tone: .green)
    default: StatusMeta(label: "Approval request", tone: .gray)
    }
  }

  /// The name kept with the request, or "A team member" (the team's names aren't on this iPhone).
  @MainActor
  static func name(_ id: String?, kept: String?, model: AppModel) -> String {
    if let id, id == model.one.userId, let email = model.session?.user.email { return email }
    if let kept, !kept.isEmpty { return kept }
    return t("A team member")
  }
}

/// `PayrollApprovalStrip`: on a pay run with salary approval on.
struct PwPayrollApprovalStrip: View {
  let run: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let one = model.one
    let link = one.pwLink
    let on = PwApprovals.on(one.company, link)
    let requests = one.records(.approvals).filter { $0.str("subjectId") == run.rid && Roles.isPayrollApproval($0) }
    let state = PwApprovals.state(run, requests)
    let draft = run.str("status") == "draft"
    let owner = link?.role == .owner
    if case .request(let status, let request, let current) = state {
      if on && (draft || !(status == "cancelled" || status == "rejected")) {
        strip(text: text(status: status, current: current, draft: draft, owner: owner), request: request, current: current, draft: draft)
      }
    } else if on && draft {
      strip(text: text(status: nil, current: false, draft: true, owner: owner), request: nil, current: false, draft: true)
    }
  }

  private func text(status: String?, current: Bool, draft: Bool, owner: Bool) -> String {
    guard let status, status != "cancelled" else {
      return owner
        ? t("As the owner you approve pay runs: approving it posts it at once.")
        : t("This pay run needs the Super Admin’s approval before it is approved.")
    }
    if status == "applied" {
      return !draft
        ? t("Approved by the Super Admin, and posted.")
        : t("This pay run changed after it was approved. It needs a new approval.")
    }
    if !current { return t("This pay run changed after it was sent for approval. Send it again.") }
    if status == "pending" { return t("Sent for the Super Admin’s approval. It can be approved once approval is given.") }
    if status == "approved" {
      return draft
        ? t("The Super Admin approved it. You can approve (post) the pay run now.") : t("Approved by the Super Admin.")
    }
    return t("The Super Admin didn’t approve this pay run. Change it if needed and send it again.")
  }

  private func strip(text: String, request: JSONValue?, current: Bool, draft: Bool) -> some View {
    let format = model.one.format
    let status = request?.str("status")
    let red = status == "rejected" || (request != nil && !current && draft)
    let green = request != nil && ((current && status == "approved") || (!draft && status == "applied"))
    let tone: Token = red ? .red(200) : green ? .emerald(200) : .amber(200)
    let fill: Token = red ? .red(50) : green ? .emerald(50) : .amber(50)
    return VStack(alignment: .leading, spacing: 6) {
      FlowLayout(spacing: 8, lineSpacing: 6) {
        HStack(spacing: 6) {
          IconView(.shieldCheck, size: 16).foregroundStyle(palette.slate(500))
          Text(t("Salary approval")).font(.web(14, .medium)).foregroundStyle(palette.slate(900))
        }
        if let status { Badge(status: PwPayrollApproval.status(status)) }
      }
      Text(text).font(.web(14)).foregroundStyle(palette.slate(700)).fixedSize(horizontal: false, vertical: true)
      if let request {
        Text(asked(request, format: format)).font(.web(12)).foregroundStyle(palette.slate(500))
        if let reason = request.text("reason"), !reason.isEmpty {
          Text(reason).font(.web(14)).foregroundStyle(palette.slate(600))
        }
        if let note = request.text("decisionNote"), !note.isEmpty, status != "pending" {
          Text(note).font(.web(14)).foregroundStyle(palette.slate(600))
        }
        SuRequestActions(request: request)
      }
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 12)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(palette[fill].opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(palette[tone], lineWidth: 1))
  }

  private func asked(_ request: JSONValue, format: CompanyFormat) -> String {
    var line = t(
      "Asked by {name} · {date}",
      [
        "name": PwPayrollApproval.name(request.text("requestedBy"), kept: request.text("requestedByName"), model: model),
        "date": format.dateTime(request.text("requestedAt")),
      ])
    if let decided = request.text("decidedAt"), request.str("status") != "pending" {
      line +=
        " · "
        + t(
          "{status} by {name} · {date}",
          [
            "status": t(PwPayrollApproval.status(request.str("status")).label),
            "name": PwPayrollApproval.name(request.text("decidedBy"), kept: nil, model: model),
            "date": format.dateTime(decided),
          ])
    }
    return line
  }
}

/// `PayrollTotals`: a pay run's totals and its totals by department and
/// position, as the request keeps them (`request.after`).
struct PwPayrollTotals: View {
  let details: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let format = model.one.format
    let currency = details.text("currency") ?? format.currency
    let totals = details["totals"] ?? .object([:])
    let money = { (key: String, value: JSONValue?) -> String in format.money(value?[key]?.double ?? 0, currency) }
    VStack(alignment: .leading, spacing: 12) {
      VStack(spacing: 0) {
        row(t("Employees"), String(Int(totals["employees"]?.double ?? 0)))
        row(t("Gross pay"), money("gross", totals))
        row(t("Deductions"), money("deductions", totals))
        row(t("Net pay"), money("net", totals))
        row(t("Employer PIFSS"), money("pifssEmployer", totals))
        row(t("Cost to the company"), money("cost", totals))
      }
      let groups = details["groups"]?.array ?? []
      if !groups.isEmpty {
        VStack(alignment: .leading, spacing: 0) {
          HStack {
            Text(t("Department and position")).frame(maxWidth: .infinity, alignment: .leading)
            Text(t("Gross pay")).frame(width: 96, alignment: .trailing)
            Text(t("Net pay")).frame(width: 96, alignment: .trailing)
          }
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .padding(.vertical, 4)
          ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
            line(department(group["department"]), group, bold: true, money: money)
            ForEach(Array((group["positions"]?.array ?? []).enumerated()), id: \.offset) { _, position in
              line(job(position), position, bold: false, money: money).padding(.leading, 16)
            }
          }
        }
      }
    }
  }

  private func row(_ label: String, _ value: String) -> some View {
    HStack {
      Text(label).foregroundStyle(palette.slate(500))
      Spacer(minLength: 8)
      Text(value).font(.web(14, .medium, tabular: true)).foregroundStyle(palette.slate(900))
    }
    .font(.web(14))
    .padding(.vertical, 4)
    .overlay(alignment: .bottom) { Rectangle().fill(palette.slate(100)).frame(height: 1) }
  }

  private func line(
    _ label: String, _ item: JSONValue, bold: Bool, money: (String, JSONValue?) -> String
  ) -> some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label + " · " + String(Int(item["employees"]?.double ?? 0)))
        .frame(maxWidth: .infinity, alignment: .leading)
      Text(money("gross", item)).frame(width: 96, alignment: .trailing)
      Text(money("net", item)).frame(width: 96, alignment: .trailing)
    }
    .font(.web(bold ? 14 : 13, bold ? .medium : .regular, tabular: true))
    .foregroundStyle(bold ? palette.slate(900) : palette.slate(600))
    .lineLimit(2)
    .minimumScaleFactor(0.8)
    .padding(.vertical, 4)
  }

  private func department(_ value: JSONValue?) -> String {
    guard let name = value?.string else { return t("Other departments") }
    if name.isEmpty { return t("No department") }
    return PePeople.departmentLabel(model.one.pePeopleSettings.departments, name)
  }

  private func job(_ position: JSONValue) -> String {
    guard let title = position["jobTitle"]?.string else { return t("Other positions") }
    if title.isEmpty { return t("No job title") }
    if LanguageStore.shared.isArabic, let arabic = position["jobTitleAr"]?.string, !arabic.isEmpty { return arabic }
    return title
  }
}

/// `EmployeesOfRun`: each employee's pay, from the pay run on this iPhone (never emailed).
struct PwPayrollRunEmployees: View {
  let run: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette
  @State private var open = false

  var body: some View {
    let format = model.one.format
    let lines = run.list("lines")
    if !lines.isEmpty {
      VStack(alignment: .leading, spacing: 6) {
        Button {
          Haptics.play(.tap)
          open.toggle()
        } label: {
          HStack(spacing: 4) {
            IconView(open ? .chevronUp : .chevronDown, size: 16)
            Text(open ? t("Hide each employee’s pay") : t("Show each employee’s pay"))
          }
          .font(.web(14, .medium))
          .foregroundStyle(palette.primary(700))
        }
        .buttonStyle(.plain)
        if open {
          ForEach(lines.map(Rec.init)) { record in
            HStack {
              Text(localName(record.raw)).foregroundStyle(palette.slate(900)).frame(maxWidth: .infinity, alignment: .leading)
              Text(format.money(record.raw.num("gross"))).frame(width: 96, alignment: .trailing)
              Text(format.money(record.raw.num("net"))).frame(width: 96, alignment: .trailing)
            }
            .font(.web(13, tabular: true))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
          }
        }
      }
    }
  }
}

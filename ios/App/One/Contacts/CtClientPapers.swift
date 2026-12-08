import MahamKit
import SwiftUI

// A customer's contracts and papers on their page
// (src/features/renewals/client-documents.tsx `ClientDocuments`): the
// register's papers kept with the customer (their clientId), with the
// register's extras. Those who work in Compliance add and edit them in the
// register's own form; everyone else opens them in Compliance's register
// (`/compliance/documents?doc=`), which shows its locked page to those
// Compliance is closed to.

/// "Contracts and papers": each paper with its type, number and expiry,
/// its files and whether it is still valid; Add document for those who
/// change Compliance.
struct CtClientPapers: View {
  let client: JSONValue
  @Environment(AppModel.self) private var model
  @Environment(SuiteState.self) private var suite: SuiteState?
  @Environment(ShellRouter.self) private var router
  @State private var editing: SwDocDraft?

  var body: some View {
    let register = SuRegister(model.one)
    if register.extras {
      let rows = papers(register)
      CtRowsCard(t("Contracts and papers"), description: t("Kept in Compliance, with reminders before each expires.")) {
        if canChange, let companyId = register.company?.rid {
          WebButton(t("Add document"), icon: .plus, variant: .ghost, size: .sm) { add(companyId) }
        }
      } rows: {
        if rows.isEmpty {
          CtEmptyText(t("No contracts or papers for this customer yet."))
        } else {
          ForEach(rows) { row in
            CtClientPaperRow(row: row, canChange: canChange) { open(row, register: register) }
          }
        }
      }
      .swDocumentDialog($editing, model: model)
    }
  }

  /// Those who work in Compliance (`canEdit(appAccess('compliance', …))`),
  /// not view only, where register documents can be saved from this iPhone.
  private var canChange: Bool {
    SwAccess(model).edits && (suite?.access(.compliance).canEdit ?? true) && SwComplianceGate.documents
  }

  /// The customer's papers not archived, the first to expire first;
  /// confidential ones only for someone who opens People (`useSeesPeople`,
  /// as the website's list): never for staff and viewers, nor for an admin or
  /// accountant the owner turned People off for. An employee's paper is
  /// never kept with a customer; should one be, it is kept from them too.
  private func papers(_ register: SuRegister) -> [SuDocumentRow] {
    let peopleHidden = !OwnerLimits.opensPeople(model)
    let companyId = register.company?.rid
    let clients = [client.rid: client]
    let today = DocRules.today
    let docs = register.documents.filter { doc in
      doc.str("clientId") == client.rid && (companyId == nil || doc.str("companyId") == companyId)
        && !doc.flag("archived") && !(peopleHidden && CtClientPapers.isPrivate(doc))
    }
    let rows = docs.map { doc in
      let entry = SuCompliance.recordEntry(doc, days: register.reminderDays, byType: register.reminderDaysByType)
      return SuDocumentRow(
        entry: entry, info: SuCompliance.expiry(entry.expiryDate, entry.reminderDays, on: today),
        owner: register.owner(entry, clients: clients), title: SuCompliance.title(entry),
        purpose: register.purpose(entry.purposeId), files: register.files[doc.rid] ?? 0,
        newCopy: register.newCopies[entry.key])
    }
    return rows.sorted { ($0.entry.expiryDate ?? "9999") < ($1.entry.expiryDate ?? "9999") }
  }

  /// A customer contract of this customer (`createComplianceDocument` with the customer).
  private func add(_ companyId: String) {
    editing = SwDocDraft.new(
      companyId: companyId,
      [
        "ownerType": "other", "clientId": .string(client.rid), "ownerName": .string(client.str("name")),
        "type": "client_contract",
      ])
  }

  /// A confidential paper, or one of an employee's.
  private static func isPrivate(_ doc: JSONValue) -> Bool {
    doc["confidential"]?.bool == true || doc.str("ownerType") == "employee" || !doc.str("employeeId").isEmpty
  }

  /// The register's form for those who change it; otherwise the paper in
  /// Compliance's register, as the website's link.
  private func open(_ row: SuDocumentRow, register: SuRegister) {
    guard let id = row.entry.recordId else { return }
    if canChange, let doc = register.documents.first(where: { $0.rid == id }) {
      editing = SwDocDraft(doc, isNew: false)
    } else {
      router.push(path: "/compliance/documents?doc=\(id)")
    }
  }
}

/// A paper of the customer: its name (and Confidential), its type when it
/// has its own name, its number and expiry; its files and its expiry badge.
private struct CtClientPaperRow: View {
  let row: SuDocumentRow
  let canChange: Bool
  let onOpen: () -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.palette) private var palette

  var body: some View {
    let entry = row.entry
    let files = row.files ?? 0
    SuRow(action: onOpen) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          FlowLayout(spacing: 8, lineSpacing: 4) {
            Text(row.title).font(.web(14, .medium)).foregroundStyle(palette.slate(800))
            if entry.confidential { SuConfidentialBadge() }
          }
          let kind = entry.title.isEmpty ? nil : t(SuDocTypes.label(entry.type))
          let line = suJoin([kind, entry.number, entry.expiryDate.map { model.one.format.date($0) }])
          if !line.isEmpty {
            Text(line).font(.web(12)).foregroundStyle(palette.slate(500))
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if files > 0 {
          HStack(spacing: 2) {
            IconView(.paperclip, size: 14)
            Text(verbatim: "\(files)")
          }
          .font(.web(12))
          .foregroundStyle(palette.slate(500))
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(tp(files, "{count} file", "{count} files")))
        }
        SuExpiryBadge(info: row.info)
        IconView(.pencil, size: 16)
          .foregroundStyle(palette.slate(500))
          .accessibilityHidden(true)
      }
    }
    .accessibilityHint(
      Text(canChange ? t("Edit {document}", ["document": row.title]) : t("Open {document}", ["document": row.title])))
  }
}

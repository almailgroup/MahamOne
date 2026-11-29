import Foundation

/// Retentions (src/db/retention.ts): a contact's clearance certificates, and
/// a document's retention released, in parts, by an entry that moves it from
/// retentions receivable to the receivable (or from retentions payable to the
/// payable), or that release undone.
public enum DcRetention {
  // MARK: Clearance certificates

  /// `newCertificate()`.
  public static func newCertificate(_ ctx: WriteContext) -> JSONValue {
    .object([
      "id": .string(ctx.newId()), "number": "", "issueDate": .string(ctx.today), "expiryDate": .null, "notes": "",
    ])
  }

  /// `saveCertificate(clientId, input, file)`: adds or updates one of a contact's clearance
  /// certificates, newest first. A file (the scanned certificate) replaces the one kept before.
  @discardableResult
  public static func saveCertificate(_ ctx: WriteContext, clientId: String, _ input: JSONValue, file: SwFile? = nil)
    throws -> JSONValue
  {
    var fields = WebJS.spread(input)
    let number = WebJS.trim(input["number"]?.string ?? "")
    fields["number"] = .string(number)
    fields["notes"] = .string(WebJS.trim(input["notes"]?.string ?? ""))
    let certificate = JSONValue.object(fields)
    let issueDate = input["issueDate"]?.string ?? ""
    if number.isEmpty { throw WriteFailure("Enter the certificate number.") }
    if !ISODates.isISODate(issueDate) { throw WriteFailure("Enter the issue date.") }
    if let expiry = input["expiryDate"]?.string, !expiry.isEmpty, expiry < issueDate {
      throw WriteFailure("The expiry date can’t be before the issue date.")
    }
    guard let client = ctx.get("clients", clientId) else { throw WriteFailure("Contact not found.") }
    let list = client.dcList("clearanceCertificates")
    let exists = list.contains { $0["id"] == input["id"] }
    let changed = exists ? list.map { $0["id"] == input["id"] ? certificate : $0 } : list + [certificate]
    // `sort((a, b) => b.issueDate.localeCompare(a.issueDate))`, keeping the order of equal dates.
    let certificates = changed.enumerated().sorted { a, b in
      let (x, y) = (a.element["issueDate"]?.string ?? "", b.element["issueDate"]?.string ?? "")
      return x != y ? x > y : a.offset < b.offset
    }.map(\.element)
    let updated = DcJS.merge(
      client, [("clearanceCertificates", .array(certificates)), ("updatedAt", .string(ctx.stamp))])
    ctx.put("clients", updated)
    let id = input.dcText("id")
    if let file {
      for attachment in ctx.all("attachments", where: { $0["ownerId"] == .string(id) }) {
        ctx.delete("attachments", attachment.dcId)
      }
      SwRenewals.addAttachment(ctx, ownerId: id, file: file)
    }
    ctx.logActivity(
      entity: "client", entityId: client.dcId, action: exists ? "certificate_updated" : "certificate_added",
      message: ActivityMessage(
        exists ? "Clearance certificate {number} updated" : "Clearance certificate {number} added",
        vars: ["number": number]),
      refs: ActivityRefs(clientId: client.dcId))
    return updated
  }

  /// `removeCertificate(clientId, certificateId)`: the certificate and its file.
  /// Releases keep the number they were made with.
  public static func removeCertificate(_ ctx: WriteContext, clientId: String, certificateId: String) {
    guard let client = ctx.get("clients", clientId),
      let certificate = client.dcList("clearanceCertificates").first(where: { $0["id"] == .string(certificateId) })
    else { return }
    ctx.put(
      "clients",
      DcJS.merge(
        client,
        [
          ("clearanceCertificates", .array(client.dcList("clearanceCertificates").filter { $0["id"] != .string(certificateId) })),
          ("updatedAt", .string(ctx.stamp)),
        ]))
    for attachment in ctx.all("attachments", where: { $0["ownerId"] == .string(certificateId) }) {
      ctx.delete("attachments", attachment.dcId)
    }
    ctx.logActivity(
      entity: "client", entityId: client.dcId, action: "certificate_removed",
      message: ActivityMessage(
        "Clearance certificate {number} removed", vars: ["number": certificate.dcText("number")]),
      refs: ActivityRefs(clientId: client.dcId))
  }

  // MARK: Releases

  /// `heldRetention(doc)`: retention still held on a document, in its currency.
  public static func held(_ doc: JSONValue) -> Double {
    let places = DcJS.precision(of: doc)
    return DcJS.round(DcJS.dec(doc["totals"]?["retention"]) - Money.dec(DcCalc.releasedRetention(doc)), places)
  }

  /// `releasedValue`: the company-currency value of releases so far, converted
  /// cumulatively so a retention released in parts adds up to what the invoice posted.
  static func releasedValue(_ doc: JSONValue, _ amount: Double, _ companyCurrency: String) -> Int64 {
    Money.toMinor(Money.dec(amount) * Money.dec(DcBooks.rateOf(doc, companyCurrency)), Money.precision(companyCurrency))
  }

  /// `releaseRetention(documentId, { date, amount, basis, reference })`: (part of) a
  /// document's retention released; its balance due grows by it, so it is paid like any other amount.
  @discardableResult
  public static func release(
    _ ctx: WriteContext, documentId: String, date: String, amount input: Double, basis: String, reference given: String,
    tr: I18n.Translator = .english
  ) throws -> JSONValue {
    guard let doc = ctx.get("documents", documentId), DcCalc.takesRetention(doc["type"]?.string),
      DcRules.isPosted(doc)
    else { throw WriteFailure("Only issued invoices and bills can release a retention.") }
    guard let company = ctx.get("companies", doc.dcText("companyId")) else { throw WriteFailure("Company not found.") }
    if !ISODates.isISODate(date) { throw WriteFailure("Enter the release date.") }
    if date < doc.dcText("issueDate") { throw WriteFailure("The release date can’t be before the document date.") }
    try DcBooks.assertUnlocked(company, date)
    let reference = WebJS.trim(given)
    if basis == "certificate" && reference.isEmpty { throw WriteFailure("Enter the certificate number.") }
    let places = DcJS.precision(of: doc)
    let amount = DcJS.round(input, places)
    let held = held(doc)
    if amount <= 0 { throw WriteFailure("Enter the amount to release.") }
    if Money.dec(amount) > Money.dec(held) { throw WriteFailure("That is more than the retention still held.") }

    let sales = doc.dcText("type") == "invoice"
    let retention = DcBooks.ensureSpecAccount(
      ctx, company, sales ? DcBooks.retentionsReceivable : DcBooks.retentionsPayable)
    let companyId = company.dcId
    let accounts = ctx.all("accounts") { $0["companyId"] == .string(companyId) }
    guard let partner = DcBooks.roleMap(accounts)[sales ? "receivable" : "payable"] else {
      throw WriteFailure("No account is set up for receivables or payables.")
    }

    let currency = company.dcText("currency")
    let before = DcCalc.releasedRetention(doc)
    let minor =
      releasedValue(doc, DcJS.round(Money.dec(before) + Money.dec(amount), places), currency)
      - releasedValue(doc, before, currency)
    let value = JSONValue.number(Money.toNumber(Money.fromMinor(minor, Money.precision(currency))))
    let label = JSONValue.string(tr.t("Retention released on {number}", ["number": doc.dcText("number")]))
    let contactId: JSONValue = doc.dcText("clientId").isEmpty ? .null : .string(doc.dcText("clientId"))
    let line = { (account: String, debit: Bool) in
      AwJournals.newLine(
        ctx,
        [
          "accountId": .string(account), debit ? "debit" : "credit": value, "description": label,
          "contactId": contactId,
        ])
    }
    let journal = try AwJournals.save(
      ctx,
      AwJournals.create(
        ctx, companyId: companyId,
        [
          "date": .string(date), "kind": "retention_release", "sourceId": .string(doc.dcId), "reference": label,
          "notes": .string(reference), "status": "posted",
          "lines": .array(
            sales
              ? [line(partner, true), line(retention.dcId, false)] : [line(retention.dcId, true), line(partner, false)]),
        ]),
      system: true, tr: tr)
    let release: JSONValue = .object([
      "id": .string(ctx.newId()), "date": .string(date), "amount": .number(amount), "basis": .string(basis),
      "reference": .string(reference), "journalId": .string(journal.dcId),
    ])
    let client = doc.dcText("clientId").isEmpty ? nil : ctx.get("clients", doc.dcText("clientId"))
    let next = DcDocuments.applyTotals(
      ctx, DcJS.merge(doc, [("retentionReleases", .array(doc.dcList("retentionReleases") + [release]))]),
      paid: DcDocuments.paidAmount(ctx, doc), client: client)
    ctx.put("documents", DcJS.merge(next, [("updatedAt", .string(ctx.stamp))]))
    ctx.logActivity(
      entity: doc.dcText("type"), entityId: doc.dcId, action: "retention_released",
      message: ActivityMessage("Retention released on {number}", vars: ["number": doc.dcText("number")]),
      refs: ActivityRefs(clientId: contactId.string, documentId: doc.dcId))
    return next
  }

  /// `undoRetentionRelease(documentId, releaseId)`: a reversing entry (the history stays), dated like the
  /// release, or today when that period is locked. A release already paid can't be undone.
  @discardableResult
  public static func undo(_ ctx: WriteContext, documentId: String, releaseId: String, tr: I18n.Translator = .english)
    throws -> JSONValue
  {
    guard let doc = ctx.get("documents", documentId),
      let release = doc.dcList("retentionReleases").first(where: {
        $0["id"] == .string(releaseId) && !WebJS.truthy($0["reversedOn"])
      })
    else { throw WriteFailure("This release was already undone.") }
    guard let company = ctx.get("companies", doc.dcText("companyId")) else { throw WriteFailure("Company not found.") }
    let releaseDate = release.dcText("date")
    let lock = DcBooks.lockDate(company)
    let date = lock.map { releaseDate <= $0 } == true ? ctx.today : releaseDate
    let client = doc.dcText("clientId").isEmpty ? nil : ctx.get("clients", doc.dcText("clientId"))
    let paid = DcDocuments.paidAmount(ctx, doc)
    func marked(_ reversal: String?) -> JSONValue {
      DcJS.merge(
        doc,
        [
          (
            "retentionReleases",
            .array(
              doc.dcList("retentionReleases").map { r in
                r["id"] == .string(releaseId)
                  ? DcJS.merge(
                    r, [("reversedOn", .string(date)), ("reversalJournalId", reversal.map(JSONValue.string) ?? .null)])
                  : r
              })
          )
        ])
    }
    if (DcDocuments.applyTotals(ctx, marked(nil), paid: paid, client: client)["totals"]?["balance"]?.double ?? 0) < 0 {
      throw WriteFailure("This release has been paid. Remove the payment before undoing it.")
    }
    let journal = ctx.get("journals", release.dcText("journalId"))
    let reversal = try journal.map { journal in
      try AwJournals.reverse(
        ctx, journal, date: date,
        reference: tr.t("Retention release on {number} undone", ["number": doc.dcText("number")]), tr: tr)
    }
    let next = DcDocuments.applyTotals(ctx, marked(reversal?.dcId), paid: paid, client: client)
    ctx.put("documents", DcJS.merge(next, [("updatedAt", .string(ctx.stamp))]))
    ctx.logActivity(
      entity: doc.dcText("type"), entityId: doc.dcId, action: "retention_release_undone",
      message: ActivityMessage("Retention release on {number} undone", vars: ["number": doc.dcText("number")]),
      refs: ActivityRefs(clientId: doc.dcText("clientId").isEmpty ? nil : doc.dcText("clientId"), documentId: doc.dcId))
    return next
  }
}

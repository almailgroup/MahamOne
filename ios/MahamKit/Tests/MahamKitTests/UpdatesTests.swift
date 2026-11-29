import Foundation
import Testing

@testable import MahamKit

#if canImport(FoundationNetworking)
  import FoundationNetworking
#endif

// The Updates port: src/alerts/changes.test.ts (describeChange), the change
// feed's calls of src/cloud/supabase-api.ts, changeLink, useChangeTime, the
// Feed of src/pages/notifications.tsx and who gets the feed (hooks.ts).

/// The web test's `change(overrides)`.
private func change(
  kind: String = "document", tbl: String = "documents", op: String = "update", actor: String? = "user-staff",
  actorName: String = "Made-up Staff", subjectName: String = "", count: Int = 1, important: Bool = false,
  isPrivate: Bool = false, summary: [String: JSONValue] = [:], at: String = "2026-10-06T07:00:00.000Z",
  unread: Bool = true, id: Int64? = nil
) -> ChangeFeedEvent {
  ChangeFeedEvent(
    id: id ?? 1, at: at, actor: actor, actorName: actorName, subjectName: subjectName, kind: kind, op: op, tbl: tbl,
    recordId: "doc-1", count: count, important: important, isPrivate: isPrivate, summary: summary, unread: unread)
}

private func money(_ amount: Double, _ currency: String) -> String { String(format: "%.3f", amount) + " " + currency }

/// describeChange with the web test's `money` and `date`, written in English.
private func english(_ event: ChangeFeedEvent, formatted: Bool = true) -> WrittenChangeLine {
  let line =
    formatted
    ? describeChange(event, money: money, date: { $0 }, language: .en) : describeChange(event, language: .en)
  return line.written(.english)
}

private func arabic(_ event: ChangeFeedEvent) throws -> WrittenChangeLine {
  describeChange(event, money: money, date: { $0 }, language: .ar).written(try updatesArabicTranslator())
}

@Suite("Updates: an expiry reminder")
struct UpdatesExpiryTests {
  private func reminder(
    _ summary: [String: JSONValue], tbl: String = "complianceDocuments", isPrivate: Bool = false
  ) -> ChangeFeedEvent {
    change(kind: "document_expiry", tbl: tbl, actor: nil, actorName: "", isPrivate: isPrivate, summary: summary)
  }

  @Test("says what is due, by nobody")
  func due() {
    let licence = reminder(["what": "expiring", "type": "commercial_licence", "date": "2026-12-01", "title": ""])
    #expect(
      english(licence)
        == WrittenChangeLine(
          actor: "Someone in the team", text: "Commercial licence expires on 2026-12-01", detail: "", important: false,
          named: true))
    let vehicle = reminder([
      "what": "expired", "type": "vehicle_registration", "date": "2026-10-01", "name": "18/62417",
    ])
    #expect(english(vehicle).text == "Vehicle registration · 18/62417 expired on 2026-10-01")
    #expect(
      english(reminder(["what": "noscan", "type": "other", "title": "Site lease"])).text
        == "Site lease: the new copy is not uploaded yet")
  }

  @Test("names nobody for an employee's paper or a confidential one")
  func nobody() throws {
    let employee = reminder(
      ["what": "expiring", "type": "residency", "date": "2026-10-31", "employee": true], tbl: "employees",
      isPrivate: true)
    #expect(english(employee).text == "An employee’s residency expires on 2026-10-31")
    let confidential = reminder(["what": "expired", "type": "customer_cost", "date": "2026-10-01"], isPrivate: true)
    #expect(english(confidential).text == "A confidential document expired on 2026-10-01")
    #expect(try arabic(employee).text == "تنتهي صلاحية الإقامة لأحد الموظفين في 2026-10-31")
  }
}

@Suite("Updates: a change in words")
struct UpdatesWordsTests {
  @Test("says what was done to what, with the customer and the amount")
  func done() {
    let voided = change(
      important: true,
      summary: [
        "what": "voided", "type": "invoice", "number": "INV-0042", "total": 120, "currency": "KWD",
        "client": "Made-up Hotel", "clientAr": "فندق تجريبي",
      ])
    #expect(
      english(voided)
        == WrittenChangeLine(
          actor: "Made-up Staff", text: "Voided invoice INV-0042", detail: "Made-up Hotel · 120.000 KWD",
          important: true, named: false))
    let edited = change(summary: ["what": "edited", "type": "credit", "number": "CN-7"])
    #expect(english(edited, formatted: false).text == "Edited credit note CN-7 after it was issued")
    let cheque = change(
      kind: "cheque", tbl: "payments",
      summary: ["what": "returned", "cheque": "100200", "amount": 250, "currency": "KWD"])
    #expect(english(cheque).text == "Marked cheque 100200 as returned")
    #expect(english(cheque).detail == "250.000 KWD")
    // Without the format, as the web writes a number.
    #expect(english(cheque, formatted: false).detail == "250 KWD")
  }

  @Test("counts a fold of ordinary changes")
  func folds() {
    #expect(
      english(change(kind: "contact", tbl: "clients", op: "mixed", count: 12)).text
        == "12 changes to customers and vendors")
    #expect(english(change(count: 3, summary: ["what": "added", "type": "quote"])).text == "3 changes to quotes")
  }

  @Test("names who was changed in the team, and the settings that changed")
  func team() {
    let role = change(
      kind: "member", tbl: "company_members", subjectName: "Made-up Accountant",
      summary: ["reason": "role", "role": "admin", "before": "accountant"])
    #expect(english(role).text == "Made Made-up Accountant admin")
    #expect(english(role).named == false)
    let left = change(
      kind: "member", tbl: "company_members", actor: "user-x", subjectName: "Made-up X",
      summary: ["reason": "left", "user": "user-x"])
    #expect(english(left).text == "Made-up X left the team")
    #expect(english(left).named)
    // Their own role, as they handed the company over: said once.
    let handedOver = change(
      kind: "member", tbl: "company_members", actor: "user-x", subjectName: "Made-up X",
      summary: ["reason": "role", "role": "admin", "before": "owner", "user": "user-x"])
    #expect(english(handedOver).text == "Made-up X became admin")
    #expect(english(handedOver).named)
    let joined = change(
      kind: "member", tbl: "company_members", actor: "user-y", subjectName: "Made-up Y",
      summary: ["reason": "joined", "role": "accountant", "user": "user-y"])
    #expect(english(joined).text == "Made-up Y joined the team as accountant")
    #expect(english(joined).named)
    let settings = change(
      kind: "settings", tbl: "companies",
      summary: ["what": "settings", "changes": ["lockDate", "numbering"], "lockDate": "2026-09-30"])
    #expect(english(settings).text == "Moved the lock date to 2026-09-30 · Changed the numbering")
  }

  @Test("never shows names or amounts of payroll and people data")
  func privateData() {
    let run = change(
      kind: "people", tbl: "payRuns", important: true, isPrivate: true,
      summary: ["what": "approved", "status": "approved", "period": "2026-10"])
    #expect(english(run).text == "Approved the pay run for 2026-10")
    #expect(english(run).detail == "")
    // Even a summary that had them would not show them.
    let employee = change(
      kind: "people", tbl: "employees", isPrivate: true,
      summary: ["what": "added", "name": "Made-up Person", "amount": 900, "currency": "KWD"])
    #expect(english(employee).text == "Added employee")
    #expect(english(employee).detail == "")
  }

  @Test("reads in Arabic, with the Arabic names")
  func inArabic() throws {
    let voided = change(
      actorName: "",
      summary: [
        "what": "voided", "type": "invoice", "number": "INV-1", "client": "Made-up Hotel", "clientAr": "فندق تجريبي",
      ])
    let line = try arabic(voided)
    #expect(line.actor == "أحد أعضاء الفريق")
    #expect(line.text == "إبطال فاتورة INV-1")
    #expect(line.detail == "فندق تجريبي")
    #expect(try arabic(change(kind: "contact", tbl: "clients", count: 2)).text == "تغييران على العملاء والموردون")
    // The month of a pay run reads left to right.
    let run = change(
      kind: "people", tbl: "payRuns", isPrivate: true, summary: ["what": "approved", "period": "2026-10"])
    #expect(try arabic(run).text == "اعتماد مسير رواتب \u{2066}2026-10\u{2069}")
  }

  @Test("keeps the English keys and their variables for the app's t and tp")
  func keys() {
    let fold = describeChange(change(kind: "contact", tbl: "clients", count: 12), language: .en)
    #expect(
      fold.text
        == .plural(
          12, "{count} change to {things}", "{count} changes to {things}",
          ["things": .lowercased(.key("Customers and vendors", [:]))]))
    let voided = describeChange(
      change(summary: ["what": "voided", "type": "invoice", "number": "INV-1"]), language: .ar)
    // Arabic doesn't lowercase.
    #expect(
      voided.text
        == .key("Voided {thing}", ["thing": .joined([.key("Invoice", [:]), .literal("INV-1")], " ")]))
    #expect(voided.actor == .literal("Made-up Staff"))
    // Written with any t and tp.
    let written = fold.text.text(
      t: { key, vars in "[\(key)]" + vars.map { "\($0.key)=\($0.value)" }.joined() },
      tp: { count, one, other, vars in "\(count == 1 ? one : other)|\(vars["things"] ?? "")" })
    #expect(written == "{count} changes to {things}|[customers and vendors]")
  }
}

@Suite("Updates: items issued to employees")
struct UpdatesIssuedTests {
  private func asked(_ what: String) -> ChangeFeedEvent {
    change(
      kind: "approval", tbl: "approvals", actorName: "Made-up Storekeeper", important: true,
      summary: [
        "what": .string(what), "request": "stock_issue", "subject": "stockIssues", "number": "",
        "status": .string(what == "requested" ? "pending" : what), "name": "Made-up Guard", "nameAr": "حارس تجريبي",
        "jobTitle": "Gate Keeper", "jobTitleAr": "بواب",
        "items": [
          ["quantity": 1, "name": "Trouser", "nameAr": "بنطلون"], ["quantity": 1, "name": "T-shirt", "nameAr": "قميص"],
          ["quantity": 1, "name": "Jacket"],
        ],
      ])
  }

  @Test("says who issued what to whom, waiting for approval, and the decision")
  func issued() {
    #expect(
      english(asked("requested"))
        == WrittenChangeLine(
          actor: "Made-up Storekeeper",
          text: "Issued 1 Trouser, 1 T-shirt, 1 Jacket to Made-up Guard (Gate Keeper), waiting for approval",
          detail: "", important: true, named: false))
    #expect(
      english(asked("approved")).text
        == "Confirmed the items issued to Made-up Guard (Gate Keeper): 1 Trouser, 1 T-shirt, 1 Jacket")
    #expect(
      english(asked("rejected")).text
        == "Turned down the items to issue to Made-up Guard (Gate Keeper): 1 Trouser, 1 T-shirt, 1 Jacket")
    let kept = change(
      kind: "item", tbl: "stockIssues",
      summary: [
        "what": "added", "number": "ISS-0001", "name": "Made-up Guard", "items": [["quantity": 2, "name": "Shoes"]],
      ])
    #expect(english(kept).text == "Recorded 2 Shoes issued to Made-up Guard")
  }

  @Test("reads in Arabic, with the Arabic names")
  func inArabic() throws {
    let text = try arabic(asked("requested")).text
    #expect(text.contains("حارس تجريبي (بواب)"))
    #expect(text.contains("1 بنطلون، 1 قميص، 1 Jacket"))
  }
}

@Suite("Updates: where a change opens")
struct UpdatesLinkTests {
  @Test("the record, or its list for a fold or a deleted one")
  func record() {
    #expect(changeLink(change(summary: ["type": "invoice"])) == "/invoices/doc-1")
    #expect(changeLink(change(op: "delete", summary: ["type": "invoice"])) == "/invoices")
    #expect(changeLink(change(op: "mixed", count: 3, summary: ["type": "credit"])) == "/credits")
    #expect(changeLink(change(summary: ["type": "mystery"])) == nil)
    #expect(changeLink(change(tbl: "payments", summary: ["direction": "out"])) == "/payments-made/doc-1")
    #expect(changeLink(change(tbl: "clients", summary: ["vendor": true])) == "/vendors/doc-1")
    #expect(changeLink(change(tbl: "payRuns", count: 2)) == "/payroll")
    #expect(changeLink(change(tbl: "attachments")) == nil)
  }

  @Test("the settings that changed")
  func settings() {
    #expect(
      changeLink(change(tbl: "companies", summary: ["changes": ["lockDate", "approvalRules"]])) == "/settings/approvals"
    )
    #expect(changeLink(change(tbl: "companies", summary: ["changes": ["numbering"]])) == "/settings/numbering")
    #expect(changeLink(change(tbl: "companies")) == "/settings/company")
  }

  @Test("an expiry reminder opens the paper or the employee, the id escaped")
  func expiry() {
    var paper = change(kind: "document_expiry", tbl: "complianceDocuments")
    paper.recordId = "doc 1/é"
    #expect(changeLink(paper) == "/compliance/documents?doc=doc%201%2F%C3%A9")
    paper.recordId = ""
    #expect(changeLink(paper) == "/compliance/documents")
    var employee = change(kind: "document_expiry", tbl: "employees", op: "delete")
    employee.recordId = "emp-1"
    #expect(changeLink(employee) == "/employees/emp-1")
  }
}

@Suite("Updates: the kinds of change")
struct UpdatesKindsTests {
  @Test("in words, also one a newer version records")
  func labels() {
    #expect(changeKindLabel("document") == "Invoices and documents")
    #expect(changeKindLabel("document_expiry") == "Expiry reminders")
    #expect(changeKindLabel("brand_new") == "Other changes")
    #expect(ChangeFeed.kinds.count == 13)
    #expect(ChangeFeed.kindLabels.count == 14)
  }

  @Test("the filter offers the kinds loaded, sorted")
  func filter() {
    let events = ["payment", "contact", "document", "contact", "document_expiry"].map { change(kind: $0) }
    #expect(ChangeFeed.filterKinds(events) == ["contact", "document", "document_expiry", "payment"])
  }
}

@Suite("Updates: the cloud's change feed")
struct UpdatesCloudTests {
  private func api(_ fake: FakeTransport) -> SupabaseCloudAPI {
    let auth = AuthService(config: testConfig, transport: fake, store: MemorySessionStore(signedInSession()))
    return SupabaseCloudAPI(db: DatabaseClient(auth: auth, transport: fake))
  }

  private func body(_ request: URLRequest?) throws -> JSONValue { try SyncJSON.parse(try #require(request).bodyText) }

  @Test("asks notification_status and reads what is unread")
  func status() async throws {
    let fake = FakeTransport { _ in .init(status: 200, body: #"[{"enabled":true,"unread":"7","latest":"123"}]"#) }
    let status = try await api(fake).changeFeedStatus(company: "co-1")
    #expect(status == ChangeFeedStatus(enabled: true, unread: 7, latest: 123))
    #expect(fake.sent.first?.path == "/rest/v1/rpc/notification_status")
    #expect(try body(fake.sent.first) == ["p_company": "co-1"])
    let none = FakeTransport { _ in .init(status: 200, body: "[]") }
    #expect(
      try await api(none).changeFeedStatus(company: "co-1") == ChangeFeedStatus(enabled: false, unread: 0, latest: 0))
  }

  @Test("asks notification_feed for a page, newest first, and reads its rows")
  func feed() async throws {
    let fake = FakeTransport { _ in
      .init(
        status: 200,
        body: #"""
          [{"id":"12","at":"2026-10-06T07:00:00.123456+00:00","actor":"u1","actor_name":"Made-up Staff",
          "subject_name":null,"kind":"document","op":"update","tbl":"documents","record_id":"d1","count":"1",
          "important":true,"private":false,"summary":{"what":"voided","type":"invoice","number":"INV-1"},"unread":true}]
          """#)
    }
    let cloud = api(fake)
    let events = try #require(try await cloud.changeFeed(company: "co-1"))
    #expect(
      events == [
        ChangeFeedEvent(
          id: 12, at: "2026-10-06T07:00:00.123456+00:00", actor: "u1", actorName: "Made-up Staff", subjectName: "",
          kind: "document", op: "update", tbl: "documents", recordId: "d1", count: 1, important: true,
          isPrivate: false, summary: ["what": "voided", "type": "invoice", "number": "INV-1"], unread: true)
      ])
    #expect(fake.sent.first?.path == "/rest/v1/rpc/notification_feed")
    #expect(try body(fake.sent.first) == ["p_company": "co-1", "p_after": 0, "p_before": nil, "p_limit": 50])
    _ = try await cloud.changeFeed(company: "co-1", after: 5, before: 90, limit: 20)
    #expect(try body(fake.sent.last) == ["p_company": "co-1", "p_after": 5, "p_before": 90, "p_limit": 20])
  }

  @Test("marks the changes read with mark_notifications_read")
  func markRead() async throws {
    let fake = FakeTransport { _ in .init(status: 204, body: "") }
    try await api(fake).markChangesRead(company: "co-1", upto: 77)
    #expect(fake.sent.first?.path == "/rest/v1/rpc/mark_notifications_read")
    #expect(try body(fake.sent.first) == ["p_company": "co-1", "p_upto": 77])
  }

  @Test("nil from a server without the feed; marking read there fails")
  func missing() async throws {
    let fake = FakeTransport { _ in
      .init(status: 404, body: #"{"code":"PGRST202","message":"Could not find the function public.notification_feed"}"#)
    }
    let cloud = api(fake)
    #expect(try await cloud.changeFeed(company: "co-1") == nil)
    #expect(try await cloud.changeFeedStatus(company: "co-1") == nil)
    await #expect(throws: CloudError.self) { try await cloud.markChangesRead(company: "co-1", upto: 1) }
  }
}

@Suite("Updates: the page's list")
struct UpdatesListTests {
  private func page(_ ids: ClosedRange<Int64>, unread: Bool = true) -> [ChangeFeedEvent] {
    ids.reversed().map { change(unread: unread, id: $0) }
  }

  @Test("the newest page keeps the older pages already loaded below it")
  func newest() {
    var list = ChangeFeedList()
    #expect(list.events == nil)
    list.receiveNewest(page(51...100))
    #expect(list.more)
    #expect(list.oldest == 51)
    list.receiveOlder(page(1...50) + [change(id: 60)], before: 51)
    #expect(list.events?.map(\.id) == Array((Int64(1)...100).reversed()))
    #expect(list.more == false)
    // Something new: the newest page again, overlapping what is loaded.
    list.receiveNewest(page(81...105))
    #expect(list.events?.map(\.id) == Array((Int64(1)...105).reversed()))
    #expect(list.more == false)
    list.receiveNewest(nil)
    #expect(list.events?.count == 105)
  }

  @Test("filters by unread, important and kind, and marks all read")
  func filters() {
    var list = ChangeFeedList()
    list.receiveNewest([
      change(kind: "payment", important: true, unread: true, id: 3), change(kind: "contact", unread: false, id: 2),
      change(kind: "contact", important: true, unread: true, id: 1),
    ])
    #expect(list.shown(.all, kind: "").map(\.id) == [3, 2, 1])
    #expect(list.shown(.unread, kind: "").map(\.id) == [3, 1])
    #expect(list.shown(.important, kind: "contact").map(\.id) == [1])
    #expect(list.kinds == ["contact", "payment"])
    list.markAllRead()
    #expect(list.shown(.unread, kind: "").isEmpty)
  }

  @Test("by day on the device's calendar, with Today and Yesterday")
  func days() throws {
    let kuwait = try #require(TimeZone(identifier: "Asia/Kuwait"))
    var list = ChangeFeedList()
    list.receiveNewest([
      change(at: "2026-10-06T08:00:00Z", id: 4), change(at: "2026-10-05T21:30:00Z", id: 3),
      change(at: "2026-10-05T20:30:00Z", id: 2), change(at: "not a time", id: 1),
    ])
    let days = list.days(.all, kind: "", zone: kuwait)
    #expect(days.map(\.day) == ["2026-10-06", "2026-10-05", ""])
    #expect(days.map { $0.events.map(\.id) } == [[4, 3], [2], [1]])
    let now = try #require(MahamDates.parseTimestamp("2026-10-06T12:00:00Z"))
    let label = { (day: String) in ChangeFeedList.dayLabel(day, now: now, zone: kuwait) { "on \($0)" } }
    #expect(label("2026-10-06") == .key("Today", [:]))
    #expect(label("2026-10-05") == .key("Yesterday", [:]))
    #expect(label("2026-10-01") == .literal("on 2026-10-01"))
    #expect(label("") == .literal(""))
  }
}

@Suite("Updates: when")
struct UpdatesTimeTests {
  @Test("just now, minutes ago, today, yesterday, or the date")
  func when() throws {
    let kuwait = try #require(TimeZone(identifier: "Asia/Kuwait"))
    let now = try #require(MahamDates.parseTimestamp("2026-10-06T12:00:00Z"))
    let at = { (text: String) in ChangeTime(text, now: now, zone: kuwait) }
    #expect(at("2026-10-06T11:59:31Z") == .justNow)
    #expect(at("2026-10-06T12:05:00Z") == .justNow)
    #expect(at("2026-10-06T11:59:30Z") == .minutesAgo(1))
    #expect(at("2026-10-06T11:01:00Z") == .minutesAgo(59))
    #expect(at("2026-10-05T21:00:00Z") == .today(try #require(MahamDates.parseTimestamp("2026-10-05T21:00:00Z"))))
    #expect(at("2026-10-05T20:59:00Z") == .yesterday(try #require(MahamDates.parseTimestamp("2026-10-05T20:59:00Z"))))
    #expect(at("2026-10-04T20:59:00Z") == .earlier(try #require(MahamDates.parseTimestamp("2026-10-04T20:59:00Z"))))
    #expect(at("") == .unknown)
    #expect(at("soon") == .unknown)
    let format = CompanyFormat(language: .en, companyLocale: nil, currency: "KWD", dateFormat: "dd/MM/yyyy")
    #expect(at("2026-10-06T11:58:30Z").words(format, zone: kuwait).text(.english) == "2 minutes ago")
    #expect(at("2026-10-06T06:40:00Z").words(format, zone: kuwait).text(.english) == "Today at 9:40 AM")
    #expect(
      at("2026-10-06T06:40:00Z").words(format, zone: kuwait)
        == .key("Today at {time}", ["time": .literal("9:40 AM")]))
  }
}

@Suite("Updates: who gets the feed")
struct UpdatesAccessTests {
  private func link(
    role: MemberRole, approver: Bool? = nil, features: [String]? = ["change_feed"], status: SyncState.Status = .ready
  ) -> SyncState {
    var link = SyncState(companyId: "co-1", userId: "user-1", role: role, status: status, name: "Made-up Co")
    link.features = features
    link.approver = approver
    return link
  }

  @Test("the owner and the approvers, of a company in the cloud with the feed")
  func access() {
    #expect(ChangeFeed.hasAccess(link: link(role: .owner), userId: "user-1"))
    #expect(ChangeFeed.hasAccess(link: link(role: .admin, approver: true), userId: "user-1"))
    #expect(ChangeFeed.hasAccess(link: link(role: .accountant, approver: true), userId: "user-1"))
    #expect(!ChangeFeed.hasAccess(link: link(role: .admin), userId: "user-1"))
    #expect(!ChangeFeed.hasAccess(link: link(role: .staff, approver: true), userId: "user-1"))
    #expect(!ChangeFeed.hasAccess(link: link(role: .owner, features: []), userId: "user-1"))
    #expect(!ChangeFeed.hasAccess(link: link(role: .owner, status: .removed), userId: "user-1"))
    #expect(!ChangeFeed.hasAccess(link: link(role: .owner), userId: "user-2"))
    #expect(!ChangeFeed.hasAccess(link: link(role: .owner), userId: nil))
    #expect(!ChangeFeed.hasAccess(link: nil, userId: "user-1"))
  }

  @Test("says why there is no feed")
  func reasons() {
    #expect(
      ChangeFeed.noAccessReason(link: nil)
        == "Updates are for companies kept in the cloud, where a team works together.")
    #expect(
      ChangeFeed.noAccessReason(link: link(role: .owner, features: nil))
        == "The cloud needs the latest database script first. Ask the owner of the company to run it.")
    #expect(
      ChangeFeed.noAccessReason(link: link(role: .viewer))
        == "Only the owner and the members the owner allowed to approve see the changes of the team.")
    #expect(ChangeFeed.noAccessReason(link: link(role: .owner)) == "Sign in to see the changes of the team.")
  }
}

import Foundation

/// The date placeholders of recurring invoices (src/lib/placeholders.ts).
public enum PmPlaceholders {
  /// `placeholderLocale(language, companyLocale)`: Arabic documents get
  /// Arabic months; bilingual and English ones follow the company's English
  /// locale; other languages their own.
  public static func locale(_ language: String?, companyLocale: String = "en-KW") -> String {
    if language == "ar" { return "ar-KW-u-nu-latn" }
    let wanted = language == nil || language == "" || language == "ar-en" ? "en" : language!
    return companyLocale.lowercased().hasPrefix(wanted) ? companyLocale : wanted
  }

  /// The placeholders offered in the editor (`DATE_PLACEHOLDERS`).
  public static let offered = [":MONTH", ":MONTHYEAR", ":QUARTER", ":YEAR", ":MONTH+1"]

  /// Month names as `Intl.DateTimeFormat(locale, { month: 'long' })` writes them.
  static func months(_ locale: String) -> [String] {
    let l = locale.lowercased()
    if l.hasPrefix("ar") {
      return ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"]
    }
    if l.hasPrefix("fr") {
      return ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"]
    }
    if l.hasPrefix("es") {
      return ["enero", "febrero", "marzo", "abril", "mayo", "junio", "julio", "agosto", "septiembre", "octubre", "noviembre", "diciembre"]
    }
    if l.hasPrefix("de") {
      return ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"]
    }
    if l.hasPrefix("pt") {
      return ["janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho", "agosto", "setembro", "outubro", "novembro", "dezembro"]
    }
    if l.hasPrefix("it") {
      return ["gennaio", "febbraio", "marzo", "aprile", "maggio", "giugno", "luglio", "agosto", "settembre", "ottobre", "novembre", "dicembre"]
    }
    if l.hasPrefix("nl") {
      return ["januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september", "oktober", "november", "december"]
    }
    return ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
  }

  /// `{ month: 'long', year: 'numeric' }` in the locale.
  static func monthYear(_ locale: String, month: Int, year: Int) -> String {
    let name = months(locale)[month - 1]
    let l = locale.lowercased()
    if l.hasPrefix("es") || l.hasPrefix("pt") { return "\(name) de \(year)" }
    return "\(name) \(year)"
  }

  /// date-fns `getISOWeek(day)`.
  static func isoWeek(_ day: CivilDay) -> Int {
    let weekday = day.weekday == 0 ? 7 : day.weekday
    let thursday = day.adding(days: 4 - weekday)
    let first = CivilDay(year: thursday.year, month: 1, day: 1)
    return (thursday.dayNumber - first.dayNumber) / 7 + 1
  }

  static let tokens = ["MONTHYEAR", "MONTH", "QUARTER", "YEAR", "WEEK", "DAY"]

  static func isWord(_ unit: UInt16) -> Bool {
    (unit >= 48 && unit <= 57) || (unit >= 65 && unit <= 90) || (unit >= 97 && unit <= 122) || unit == 95
  }

  /// `replaceDatePlaceholders(text, date, locale)`: :DAY, :WEEK, :MONTH,
  /// :MONTHYEAR, :QUARTER and :YEAR, each with an optional offset
  /// (":MONTH+1"), relative to the invoice's date.
  public static func replace(_ text: String, date: String, locale: String = "en-US") -> String {
    if !text.contains(":") { return text }
    guard let base = ISODates.parse(date) else { return text }
    let arabic = locale.lowercased().hasPrefix("ar")
    let units = Array(text.utf16)
    var out: [UInt16] = []
    var i = 0
    func boundary(_ at: Int) -> Bool {
      let before = at > 0 && isWord(units[at - 1])
      let after = at < units.count && isWord(units[at])
      return before != after
    }
    func matches(_ token: String, at start: Int) -> Bool {
      let t = Array(token.utf16)
      guard start + t.count <= units.count else { return false }
      return Array(units[start..<(start + t.count)]) == t
    }
    outer: while i < units.count {
      if units[i] == 58 {
        for token in tokens where matches(token, at: i + 1) {
          let end = i + 1 + token.utf16.count
          var digits = 0
          if end < units.count, units[end] == 43 || units[end] == 45 {
            while end + 1 + digits < units.count, units[end + 1 + digits] >= 48, units[end + 1 + digits] <= 57 { digits += 1 }
          }
          var length = -1
          var count = digits
          while count >= 1 {
            if boundary(end + 1 + count) {
              length = 1 + count
              break
            }
            count -= 1
          }
          if length < 0 && boundary(end) { length = 0 }
          if length < 0 { continue }
          var offset = 0
          if length > 0 {
            let sign = units[end] == 45 ? -1 : 1
            let number = String(decoding: units[(end + 1)..<(end + length)], as: UTF16.self)
            offset = sign * (Int(number) ?? 0)
          }
          out += Array(value(token, offset, base, locale, arabic).utf16)
          i = end + length
          continue outer
        }
      }
      out.append(units[i])
      i += 1
    }
    return String(decoding: out, as: UTF16.self)
  }

  static func value(_ token: String, _ offset: Int, _ base: CivilDay, _ locale: String, _ arabic: Bool) -> String {
    switch token {
    case "DAY":
      return String(base.day + offset)
    case "WEEK":
      return String(isoWeek(base.adding(days: offset * 7)))
    case "MONTH":
      return months(locale)[base.adding(months: offset).month - 1]
    case "MONTHYEAR":
      let d = base.adding(months: offset)
      return monthYear(locale, month: d.month, year: d.year)
    case "QUARTER":
      let d = base.adding(months: offset * 3)
      let quarter = (d.month - 1) / 3 + 1
      return arabic ? "الربع \(quarter)" : "Q\(quarter)"
    default:
      return String(base.adding(months: offset * 12).year)
    }
  }

  /// `datePlaceholderExamples(date, locale)`.
  public static func examples(date: String, locale: String) -> [(token: String, example: String)] {
    offered.map { ($0, replace($0, date: date, locale: locale)) }
  }
}

/// The port of the web's recurring invoices (src/db/recurring.ts, and the
/// profile writes of the recurring pages: saving, pausing, resuming and
/// deleting a profile).
public enum PmRecurring {
  /// `createRecurring(companyId, overrides)`: takes the next id; starts today.
  public static func createRecurring(_ ctx: WriteContext, companyId: String, _ overrides: DcPatch = []) -> JSONValue {
    let stamp = JSONValue.string(ctx.stamp)
    let start = JSONValue.string(ctx.today)
    var fields: [String: JSONValue] = [
      "id": .string(ctx.newId()), "companyId": .string(companyId), "clientId": "", "name": "", "frequency": "monthly",
      "startDate": start, "nextIssueDate": start, "remainingCycles": .null, "dueDays": 30, "markSent": false,
      "status": "active",
      "template": [
        "currency": "KWD", "items": [], "discount": 0, "discountType": "percent", "taxes": [], "charges": [],
        "pricesIncludeTax": false, "poNumber": "", "notes": "", "terms": "", "footer": "", "privateNotes": "",
        "templateId": .null,
      ],
      "issuedCount": 0, "lastIssuedAt": .null, "archived": false, "createdAt": stamp, "updatedAt": stamp,
    ]
    DcJS.apply(&fields, overrides)
    return .object(fields)
  }

  /// The editor's new profile: the company's terms, currency, taxes and wording, one empty line.
  public static func newProfile(_ ctx: WriteContext, company: JSONValue) -> JSONValue {
    let taxes = DcDocuments.defaultTaxes(ctx, company)
    let base = createRecurring(ctx, companyId: company.dcId)
    let d = company["defaults"]
    let line = DcDocuments.newLineItem(ctx, taxes: WebJS.truthy(d?["lineTaxes"]) ? taxes : [])
    let template = DcJS.merge(
      base["template"] ?? .null,
      [
        ("currency", company["currency"]), ("pricesIncludeTax", d?["pricesIncludeTax"]),
        ("taxes", .array(WebJS.truthy(d?["documentTaxes"]) ? taxes : [])), ("items", .array([line])),
        ("notes", d?["invoiceNotes"]), ("terms", d?["invoiceTerms"]), ("footer", d?["footer"]),
      ])
    return DcJS.merge(base, [("dueDays", d?["paymentTermsDays"]), ("template", template)])
  }

  static func frequency(_ profile: JSONValue) -> ISODates.Frequency {
    ISODates.Frequency(rawValue: profile.dcText("frequency")) ?? .monthly
  }

  /// The editor's `reschedule`: the next date worked out from the start, the frequency and how many were issued.
  public static func rescheduled(_ profile: JSONValue) -> JSONValue {
    if profile["status"] == .string("completed") { return DcJS.merge(profile, [("nextIssueDate", .null)]) }
    let count = profile["issuedCount"]?.int ?? 0
    let next = ISODates.occurrenceDate(profile.dcText("startDate"), frequency(profile), count)
    return DcJS.merge(profile, [("nextIssueDate", .string(next))])
  }

  /// `invoiceFromProfile(profile, issueDate, locale, client)`: the invoice a
  /// profile produces for a date (not saved). Takes the lines' ids, then the document's.
  public static func invoiceFromProfile(
    _ ctx: WriteContext, _ profile: JSONValue, issueDate: String, locale: String, client: JSONValue?
  ) -> JSONValue {
    let template = profile["template"] ?? .object([:])
    func fill(_ value: JSONValue?) -> JSONValue {
      guard case .string(let text)? = value else { return value ?? .null }
      return .string(PmPlaceholders.replace(text, date: issueDate, locale: locale))
    }
    let items = template.dcList("items").map { item in
      DcJS.merge(item, [("id", .string(ctx.shortId())), ("name", fill(item["name"])), ("description", fill(item["description"]))])
    }
    let charges = template.dcList("charges").map { charge in
      DcJS.merge(charge, [("id", .string(ctx.shortId())), ("label", fill(charge["label"]))])
    }
    var patch = DcRules.retentionDefaults(client, type: "invoice", issueDate: issueDate)
    patch += [
      ("clientId", profile["clientId"]), ("issueDate", .string(issueDate)),
      ("dueDate", .string(ISODates.addDays(issueDate, DcDocuments.days(profile["dueDays"])))),
      ("currency", template["currency"]),
    ]
    if WebJS.truthy(template["exchangeRate"]) { patch.append(("exchangeRate", template["exchangeRate"])) }
    patch += [
      ("items", .array(items)), ("discount", template["discount"]), ("discountType", template["discountType"]),
      ("taxes", template["taxes"]), ("charges", .array(charges)), ("pricesIncludeTax", template["pricesIncludeTax"]),
      ("poNumber", fill(template["poNumber"])), ("notes", fill(template["notes"])), ("terms", fill(template["terms"])),
      ("footer", template["footer"]), ("privateNotes", template["privateNotes"]), ("templateId", template["templateId"]),
      ("recurringId", profile["id"]), ("totals", Defaults.emptyTotals()),
    ]
    return DcDocuments.createDocument(ctx, companyId: profile.dcText("companyId"), type: "invoice", patch)
  }

  /// `advanceProfile(profile)`: moved forward by one issued invoice.
  public static func advanceProfile(_ ctx: WriteContext, _ profile: JSONValue) -> JSONValue {
    let issuedCount = (profile["issuedCount"]?.double ?? 0) + 1
    var remaining = JSONValue.null
    if let cycles = WebJS.present(profile["remainingCycles"]) {
      remaining = .number(max(0, (cycles.double ?? 0) - 1))
    }
    let done = remaining == .number(0)
    let next: JSONValue =
      done
      ? .null
      : .string(ISODates.occurrenceDate(profile.dcText("startDate"), frequency(profile), Int(issuedCount)))
    return DcJS.merge(
      profile,
      [
        ("issuedCount", .number(issuedCount)), ("remainingCycles", remaining),
        ("status", done ? JSONValue.string("completed") : profile["status"]), ("nextIssueDate", next),
        ("lastIssuedAt", .string(ctx.stamp)), ("updatedAt", .string(ctx.stamp)),
      ])
  }

  /// `issueDateOf(profile, now)`: the next date, or today when it is later.
  static func issueDateOf(_ profile: JSONValue, _ now: String) -> String? {
    guard let next = profile.dcNonEmpty("nextIssueDate") else { return nil }
    return next <= now ? next : now
  }

  /// `lockedOutBy(profile, company, now)`: the lock date when the next
  /// invoice would fall on or before it (nothing is created then).
  public static func lockedOutBy(_ profile: JSONValue, _ company: JSONValue, now: String) -> String? {
    if profile["status"] == .string("completed") { return nil }
    guard let date = issueDateOf(profile, now), let lock = DcBooks.lockDate(company) else { return nil }
    return date <= lock ? lock : nil
  }

  /// `lockedOutText(company, date, lock)`: why the next invoice was not created.
  public static func lockedOut(_ company: JSONValue, date: String, lock: String, tr: I18n.Translator = .english)
    -> WriteFailure
  {
    let format = Format.DateFormat(company["dateFormat"]?.string ?? "dd/MM/yyyy")
    let locale = FormatLocale.interface(tr.language, companyLocale: company["locale"]?.string)
    return WriteFailure(
      "The invoice due on {date} was not created: the books are locked up to {lock}. Change the lock date in Settings → Accounting, or the schedule.",
      [
        "date": Format.date(date, format: format, locale: locale),
        "lock": Format.date(lock, format: format, locale: locale),
      ])
  }

  /// `issueNow(profileId)`: the next invoice right away, saved, marked as
  /// sent when the profile says so, and the profile moved on, together.
  /// Nil when there is nothing to issue. Refused in a locked period.
  @discardableResult
  public static func issueNow(_ ctx: WriteContext, profileId: String, tr: I18n.Translator = .english) throws -> JSONValue? {
    guard let profile = ctx.get("recurring", profileId), profile["status"] != .string("completed"),
      WebJS.truthy(profile["nextIssueDate"])
    else { return nil }
    guard let company = ctx.get("companies", profile.dcText("companyId")) else { return nil }
    let issueDate = issueDateOf(profile, ctx.today) ?? ctx.today
    if let lock = lockedOutBy(profile, company, now: ctx.today) {
      throw lockedOut(company, date: issueDate, lock: lock, tr: tr)
    }
    let client = profile.dcNonEmpty("clientId").flatMap { ctx.get("clients", $0) }
    // The client's document language, else the company's.
    let language = WebJS.present(client?["language"])?.string ?? company["language"]?.string
    let locale = PmPlaceholders.locale(language, companyLocale: company["locale"]?.string ?? "en-KW")
    let draft = invoiceFromProfile(ctx, profile, issueDate: issueDate, locale: locale, client: client)
    let invoice = try DcDocuments.saveDocument(ctx, draft)
    if WebJS.truthy(profile["markSent"]) { try DcDocuments.markSent(ctx, id: invoice.dcId) }
    ctx.put("recurring", advanceProfile(ctx, profile))
    let name = profile.dcText("name")
    let number = invoice.dcText("number")
    ctx.logActivity(
      entity: "recurring", entityId: profile.dcId, action: "issued",
      message: name.isEmpty
        ? ActivityMessage("Recurring invoice {number} created", vars: ["number": number])
        : ActivityMessage("Recurring invoice {number} created from “{name}”", vars: ["number": number, "name": name]),
      refs: ActivityRefs(clientId: profile.dcNonEmpty("clientId"), documentId: invoice.dcId))
    return ctx.get("documents", invoice.dcId) ?? invoice
  }

  /// Whether `generateDueInvoices` issues this profile's next invoice now.
  public static func isDue(_ profile: JSONValue, _ company: JSONValue, asOf: String, today: String) -> Bool {
    if profile["status"] != .string("active") || WebJS.truthy(profile["archived"]) || !WebJS.truthy(profile["clientId"]) {
      return false
    }
    guard let next = profile.dcNonEmpty("nextIssueDate"), next <= asOf else { return false }
    if let cycles = WebJS.present(profile["remainingCycles"]), (cycles.double ?? 0) <= 0 { return false }
    return lockedOutBy(profile, company, now: today) == nil
  }

  /// The company's profiles in the order the web tries them (`where('companyId')`: by id).
  public static func profiles(_ ctx: WriteContext, companyId: String) -> [JSONValue] {
    ctx.all("recurring") { $0["companyId"] == .string(companyId) }
  }

  /// `generateDueInvoices`'s check of one profile as it is stored now: its
  /// next invoice is due on `asOf` (nothing when the profile or its company
  /// is gone). For a device that saves each invoice in a write of its own,
  /// as the web's `issueNow` saves it in a transaction of its own.
  public static func isDue(_ ctx: WriteContext, profileId: String, asOf: String) -> Bool {
    guard let profile = ctx.get("recurring", profileId),
      let company = ctx.get("companies", profile.dcText("companyId"))
    else { return false }
    return isDue(profile, company, asOf: asOf, today: ctx.today)
  }

  /// `generateDueInvoices(companyId, asOf)`: every invoice that is due,
  /// catching up missed periods, each saved on its own as on the web: one
  /// that fails leaves nothing of itself and doesn't stop the others.
  /// Returns the invoices made.
  @discardableResult
  public static func generateDueInvoices(
    _ ctx: WriteContext, companyId: String, asOf: String? = nil, tr: I18n.Translator = .english
  ) -> [JSONValue] {
    var created: [JSONValue] = []
    guard let company = ctx.get("companies", companyId) else { return created }
    let day = asOf ?? ctx.today
    for listed in profiles(ctx, companyId: companyId) {
      var profile: JSONValue? = listed
      var i = 0
      while i < 120, let current = profile {
        i += 1
        if !isDue(current, company, asOf: day, today: ctx.today) { break }
        let id = current.dcId
        guard let invoice = PmWrite.attempt(ctx, { child in try issueNow(child, profileId: id, tr: tr) }) ?? nil else {
          break
        }
        created.append(invoice)
        profile = ctx.get("recurring", id)
      }
    }
    return created
  }

  // MARK: The pages' writes

  /// The editor's checks before saving (its toasts).
  public static func checkProfile(_ profile: JSONValue) throws {
    if !WebJS.truthy(profile["clientId"]) { throw WriteFailure("Choose a client.") }
    let items = profile["template"]?["items"]?.array ?? []
    let any = items.contains { item in
      item["kind"] == .string("item")
        && (!WebJS.trim(item.dcText("name")).isEmpty || (item["unitPrice"]?.double ?? 0) != 0)
    }
    if !any { throw WriteFailure("Add at least one item.") }
  }

  /// The editor's save (`db.recurring.put({ ...profile, updatedAt })`).
  @discardableResult
  public static func saveProfile(_ ctx: WriteContext, _ profile: JSONValue) throws -> JSONValue {
    try checkProfile(profile)
    let saved = DcJS.merge(profile, [("updatedAt", .string(ctx.stamp))])
    ctx.put("recurring", saved)
    return saved
  }

  /// The list's Pause and Resume (`db.recurring.put({ ...p, status, updatedAt })`).
  public static func setStatus(_ ctx: WriteContext, id: String, status: String) {
    guard let profile = ctx.get("recurring", id) else { return }
    ctx.put("recurring", DcJS.merge(profile, [("status", .string(status)), ("updatedAt", .string(ctx.stamp))]))
  }

  /// The list's Delete: invoices already created are kept.
  public static func deleteProfile(_ ctx: WriteContext, id: String) {
    ctx.delete("recurring", id)
  }
}

/// Writes that the web makes as separate transactions inside one action.
public enum PmWrite {
  /// Runs `body` on its own: its changes are kept when it succeeds and
  /// dropped when it throws (nil), as a Dexie transaction of its own is.
  public static func attempt<T>(_ ctx: WriteContext, _ body: (WriteContext) throws -> T) -> T? {
    var tables: [String: [String: JSONValue]] = [:]
    let child = WriteContext(
      companyId: ctx.companyId, userId: ctx.userId, userName: ctx.userName, role: ctx.role, now: ctx.now,
      today: ctx.today, makeId: { ctx.newId() },
      records: { table in
        if let found = tables[table] { return found }
        var byId: [String: JSONValue] = [:]
        for record in ctx.all(table) { byId[record.dcId] = record }
        tables[table] = byId
        return byId
      })
    do {
      let result = try body(child)
      for change in child.changes {
        switch change {
        case .put(let table, let record): ctx.put(table, record)
        case .delete(let table, let id): ctx.delete(table, id)
        }
      }
      return result
    } catch {
      return nil
    }
  }
}

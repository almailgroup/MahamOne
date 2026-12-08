import Foundation

// Employees from another HR system (Zoho People and the like) or a
// spreadsheet (src/db/import-employees.ts). Every row with a name or an
// employee number is imported: what looks wrong (a Civil ID check digit,
// an unknown nationality, a joining date in the future, an expired
// document) is noted for the owner to fix later, never a reason to leave
// someone out. Rows for employees already in the company are skipped
// unless they are to be updated.

extension ImportWrites {
  /// `EXPIRY_NOTICE_DAYS`: days ahead in which an expiring document is pointed out.
  public static let expiryNoticeDays = 60

  /// Employees saved per transaction (`BATCH_SIZE`), with progress after each.
  public static let employeeBatch = 25

  /// A value from the file inside a message, kept in its own direction (`isolate`).
  static func isolate(_ text: String) -> String { "\u{2068}\(text)\u{2069}" }

  private static func hasArabic(_ text: String) -> Bool {
    text.unicodeScalars.contains { $0.value >= 0x0600 && $0.value <= 0x06FF }
  }

  private static func hasLatin(_ text: String) -> Bool {
    text.unicodeScalars.contains { ($0.value >= 0x41 && $0.value <= 0x5A) || ($0.value >= 0x61 && $0.value <= 0x7A) }
  }

  /// `civilIdKey(value)`.
  static func civilIdKey(_ value: String) -> String {
    WebJS.removing(Money.normalizeDigits(value)) { WebJS.isSpace($0) || $0 == "-" }
  }

  /// What exports write for "nothing" (`PLACEHOLDER`): a dash, N/A and the like.
  static func isPlaceholder(_ value: String) -> Bool {
    let lower = value.lowercased()
    if ["—", "–", ".", "n/a", "#n/a", "nil", "null", "none"].contains(lower) { return true }
    return !value.isEmpty && value.unicodeScalars.allSatisfy { $0 == "-" }
  }

  /// The employees `cellsOf(row, mapping)`: placeholders read as empty.
  static func employeeCells(_ row: [String], _ mapping: ColumnMapping) -> [String: String] {
    var cells: [String: String] = [:]
    for column in ImportColumns.columns(.employees) {
      let index = mapping[column.key]
      let value = index.map { $0 >= 0 && $0 < row.count ? WebJS.trim(row[$0]) : "" } ?? ""
      cells[column.key] = isPlaceholder(value) ? "" : value
    }
    return cells
  }

  /// `categoryForNationality(code)` (src/lib/hr/employees.ts).
  static func categoryForNationality(_ code: String) -> String {
    PwEmployees.categoryForNationality(code)
  }

  /// `needsResidency({ category, stateless })`.
  static func needsResidency(category: String, stateless: Bool) -> Bool {
    if stateless && category == "expat" { return false }
    return category == "expat" || category == "domestic"
  }

  /// Documents whose expiry the preview points out (`EXPIRY_DOCUMENTS`).
  private static let expiryDocuments: [(key: String, type: String)] = [
    ("civilIdExpiry", "civil_id"), ("residencyExpiry", "residency"), ("passportExpiry", "passport"),
    ("workPermitExpiry", "work_permit"), ("centralCardExpiry", "central_agency_card"),
    ("drivingLicence", "driving_licence"),
  ]

  /// `planEmployeeRows(plan, body, mapping, options, ctx, headers)`: checks
  /// every row of an employee file and prepares the employees to save.
  static func planEmployees(
    _ plan: inout ImportPlan, _ body: [[String]], _ mapping: ColumnMapping, _ options: ImportOptions,
    _ context: ImportContext, headers: [String], _ words: ImportWords, _ ctx: WriteContext
  ) {
    var summary = EmployeeImportSummary()
    let on = options.today ?? ctx.today
    let soon = ISODates.addDays(on, expiryNoticeDays)
    let places = Money.precision(context.company["currency"]?.string ?? "")
    let labels = Dictionary(
      ImportColumns.columns(.employees).map { ($0.key, $0.label) }, uniquingKeysWith: { first, _ in first })
    var byNumber: [String: JSONValue] = [:]
    var byCivilId: [String: JSONValue] = [:]
    for e in context.employees {
      let number = e["number"]?.string ?? ""
      if !WebJS.trim(number).isEmpty { byNumber[ImportPeople.employeeNumberKey(number)] = e }
      let civilId = e["civilId"]?.string ?? ""
      if !WebJS.trim(civilId).isEmpty { byCivilId[civilIdKey(civilId)] = e }
    }
    var seenNumbers: [String: Int] = [:]
    var seenCivilIds: [String: Int] = [:]
    let residencyHeader = mapping["residencyExpiry"].map { $0 >= 0 && $0 < headers.count ? headers[$0] : "" } ?? ""
    if ImportColumns.normalizeHeader(residencyHeader).contains("document") { summary.documentExpiry = (0, 0) }
    summary.salaries = mapping["basicSalary"] != nil
    summary.leaveBalanceColumn = mapping["leaveBalance"] != nil

    /// A date from a cell (ISO from spreadsheets, else as the file writes
    /// dates); placeholders such as Excel's empty date read as none.
    func readDate(_ field: String, _ value: String, _ issues: inout [RowIssue]) -> String? {
      if value.isEmpty { return nil }
      let v = WebJS.trim(Money.normalizeDigits(value))
      let iso = ImportFile.leadingISODate(v)
      guard let date = (iso.flatMap { ISODates.isISODate($0) ? $0 : nil }) ?? ImportFile.parseDate(v, options.dateFormat)
      else {
        issues.append(
          words.issue(
            .warning, "{field}: “{value}” is not a date.",
            ["field": .label(labels[field] ?? field), "value": .text(isolate(value))]))
        return nil
      }
      return WebJS.less(date, "1901-01-01") ? nil : date
    }

    /// A date of birth: a short year ("02/07/94") in the future is last
    /// century's; one in the future or before 1900 is left empty, with a note.
    func readBirthDate(_ value: String, _ issues: inout [RowIssue]) -> String? {
      if value.isEmpty { return nil }
      let v = WebJS.trim(Money.normalizeDigits(value))
      let iso = ImportFile.leadingISODate(v)
      guard var date = (iso.flatMap { ISODates.isISODate($0) ? $0 : nil }) ?? ImportFile.parseDate(v, options.dateFormat)
      else {
        issues.append(
          words.issue(
            .warning, "{field}: “{value}” is not a date.",
            ["field": .label(labels["birthDate"] ?? "Date of birth"), "value": .text(isolate(value))]))
        return nil
      }
      // A short year: the four-figure year read isn't in the text.
      let year = WebJS.prefix(date, 4)
      if WebJS.less(on, date) && !v.contains(year) {
        date = String((Int(year) ?? 0) - 100) + String(date.dropFirst(4))
      }
      // Excel's empty date (30 December 1899 and thereabouts).
      if !WebJS.less(date, "1899-12-28") && WebJS.less(date, "1900-01-01") { return nil }
      if WebJS.less(on, date) || WebJS.less(date, "1900-01-01") {
        issues.append(
          words.issue(
            .warning,
            WebJS.less(on, date)
              ? "Date of birth “{value}” is in the future, so it was left empty."
              : "Date of birth “{value}” is before 1900, so it was left empty.", ["value": .text(isolate(value))]))
        return nil
      }
      // 1 January 1900 and the like stand for "not known", as in other date columns.
      return WebJS.less(date, "1901-01-01") ? nil : date
    }

    for (i, row) in body.enumerated() {
      let line = i + 2
      let cells = employeeCells(row, mapping)
      let cell = { (key: String) in cells[key] ?? "" }
      var issues: [RowIssue] = []
      func note(_ key: String, _ vars: [String: ImportVar] = [:]) { issues.append(words.issue(.warning, key, vars)) }
      func info(_ key: String, _ vars: [String: ImportVar] = [:]) { issues.append(words.issue(.info, key, vars)) }

      // Who: number and names.
      var number = WebJS.trim(Money.normalizeDigits(cell("number")))
      var english = ImportPeople.collapse(cell("name"))
      if english.isEmpty {
        english = ImportPeople.collapse([cell("firstName"), cell("middleName"), cell("lastName")].joined(separator: " "))
      }
      var nameAr = ImportPeople.collapse(cell("nameAr"))
      if !english.isEmpty && hasArabic(english) && !hasLatin(english) && nameAr.isEmpty {
        // A name column in Arabic only.
        nameAr = english
        english = ""
      }
      var nameFromFile = false
      if nameAr.isEmpty && !cell("nameArFile").isEmpty {
        let found = ImportColumns.arabicNameFromFileName(cell("nameArFile"))
        if let fileNumber = found?.number, !fileNumber.isEmpty, !number.isEmpty,
          ImportPeople.employeeNumberKey(fileNumber) != ImportPeople.employeeNumberKey(number)
        {
          note(
            "The Arabic name was not taken from “{file}”: it has another employee number.",
            ["file": .text(isolate(cell("nameArFile")))])
        } else if let found {
          nameAr = found.name
          nameFromFile = true
        }
      }
      if english.isEmpty && nameAr.isEmpty && number.isEmpty {
        plan.rows.append(
          PlannedRow(
            line: line, status: .skipped, issues: [words.issue(.skip, "No name or employee number.")], cells: cells,
            record: nil))
        summary.empty += 1
        continue
      }

      // Already in the file or in the company.
      let civilId = civilIdKey(cell("civilId"))
      let numberKey = number.isEmpty ? "" : ImportPeople.employeeNumberKey(number)
      let sameNumber = numberKey.isEmpty ? nil : seenNumbers[numberKey]
      if let sameNumber {
        note(
          "Employee number {number} is also on row {line}: this one gets the next free number.",
          ["number": .text(number), "line": .number(Double(sameNumber))])
        number = ""
      } else if !numberKey.isEmpty {
        seenNumbers[numberKey] = line
      }
      let sameCivilId = civilId.isEmpty ? nil : seenCivilIds[civilId]
      if let sameCivilId {
        note("The same Civil ID is also on row {line}.", ["line": .number(Double(sameCivilId))])
      } else if !civilId.isEmpty {
        seenCivilIds[civilId] = line
      }
      let existing =
        (number.isEmpty ? nil : byNumber[ImportPeople.employeeNumberKey(number)])
        ?? (!civilId.isEmpty && sameCivilId == nil ? byCivilId[civilId] : nil)
      if existing != nil { summary.existing += 1 }
      if let existing, !options.updateExisting {
        plan.rows.append(
          PlannedRow(
            line: line, status: .skipped,
            issues: [
              words.issue(
                .skip, "{name} ({number}) is already in your employees.",
                [
                  "name": .text(isolate(existing["name"]?.string ?? "")),
                  "number": .text(existing["number"]?.string ?? ""),
                ])
            ], cells: cells, record: nil))
        continue
      }

      var patch: [String: JSONValue] = [:]
      // The main name is the English one (the bank's salary file,
      // payslips): an Arabic value names only a new employee, never
      // replaces an existing name.
      if !english.isEmpty {
        patch["name"] = .string(english)
      } else if !nameAr.isEmpty && existing == nil {
        patch["name"] = .string(nameAr)
      }
      if !nameAr.isEmpty {
        patch["nameAr"] = .string(nameAr)
        if nameFromFile { summary.arabicNamesFromFiles += 1 }
      }
      if english.isEmpty && nameAr.isEmpty && existing == nil {
        patch["name"] = .string(words.t("Employee {number}", ["number": number]))
        note("No name in the file.")
      }

      // Nationality and category. Stateless staff (Bedoon) are expatriates
      // with the flag, and no country.
      var category = existing?["category"]?.string ?? "expat"
      var stateless = existing.map(PwEmployees.isStateless) ?? false
      if !cell("nationality").isEmpty {
        let nationality = cell("nationality")
        if let code = ImportPeople.nationalityCode(nationality) {
          patch["nationality"] = .string(code)
          summary.nationalities.mapped += 1
          if category != "domestic" { category = categoryForNationality(code) }
          stateless = false
        } else if ImportPeople.isStatelessText(nationality) && existing != nil && !stateless {
          // An employee already here isn't made stateless by an import
          // (their residency would leave the register): it is chosen on their page.
          summary.nationalities.unknown += 1
          note(
            "Stateless (Bedoon) in the file: not changed for an employee already here. Choose it on their page.")
        } else if ImportPeople.isStatelessText(nationality) && category != "domestic" {
          patch["nationality"] = ""
          summary.nationalities.stateless += 1
          category = "expat"
          stateless = true
        } else {
          summary.nationalities.unknown += 1
          note("Nationality “{value}” not recognised.", ["value": .text(isolate(nationality))])
        }
      } else if mapping["nationality"] != nil {
        summary.nationalities.missing += 1
        if existing == nil { note("No nationality in the file.") }
      }
      if existing == nil && (patch["nationality"]?.string ?? "").isEmpty { patch["nationality"] = "" }
      patch["category"] = .string(category)
      if stateless {
        patch["stateless"] = true
      } else if WebJS.truthy(existing?["stateless"]) {
        patch["stateless"] = false
      }
      let residency = needsResidency(category: category, stateless: stateless)

      // Personal details.
      if !cell("gender").isEmpty {
        if let gender = ImportPeople.readGender(cell("gender")) {
          patch["gender"] = .string(gender)
        } else {
          note("Gender “{value}” not recognised.", ["value": .text(isolate(cell("gender")))])
        }
      }
      if let birthDate = readBirthDate(cell("birthDate"), &issues) { patch["birthDate"] = .string(birthDate) }

      // Civil ID and documents.
      if !civilId.isEmpty {
        patch["civilId"] = .string(civilId)
        if !Kuwait.isValidCivilId(civilId) {
          summary.civilIdsToCheck += 1
          note("This does not look like a valid Civil ID. Check the 12 digits.")
        }
      }
      let civilIdExpiry = readDate("civilIdExpiry", cell("civilIdExpiry"), &issues)
      if let civilIdExpiry { patch["civilIdExpiry"] = .string(civilIdExpiry) }
      if !cell("passportNumber").isEmpty {
        patch["passportNumber"] = .string(
          WebJS.removing(Money.normalizeDigits(cell("passportNumber")), where: WebJS.isSpace).uppercased())
      }
      if let passportExpiry = readDate("passportExpiry", cell("passportExpiry"), &issues) {
        patch["passportExpiry"] = .string(passportExpiry)
      }
      let residencyExpiry = readDate("residencyExpiry", cell("residencyExpiry"), &issues)
      if residency {
        if !cell("residencyNumber").isEmpty {
          patch["residencyNumber"] = .string(ImportPeople.collapse(cell("residencyNumber")))
        }
        if let residencyExpiry { patch["residencyExpiry"] = .string(residencyExpiry) }
      }
      if summary.documentExpiry != nil, let residencyExpiry {
        summary.documentExpiry!.total += 1
        let civil = civilIdExpiry ?? existing?["civilIdExpiry"]?.string
        if civil == residencyExpiry { summary.documentExpiry!.sameAsCivilId += 1 }
      }
      if category == "expat" {
        if !cell("workPermitNumber").isEmpty {
          patch["workPermitNumber"] = .string(ImportPeople.collapse(cell("workPermitNumber")))
        }
        if let permit = readDate("workPermitExpiry", cell("workPermitExpiry"), &issues) {
          patch["workPermitExpiry"] = .string(permit)
        }
      }
      if stateless {
        if !cell("centralCardNumber").isEmpty {
          patch["centralCardNumber"] = .string(ImportPeople.collapse(cell("centralCardNumber")))
        }
        let card = readDate("centralCardExpiry", cell("centralCardExpiry"), &issues)
        if let card { patch["centralCardExpiry"] = .string(card) }
        // Stateless staff hold no residency: a residency (or a file's single
        // "Document Expiry") is taken as their review card, never dropped.
        var asCard: [String] = []
        if card == nil, let residencyExpiry {
          patch["centralCardExpiry"] = .string(residencyExpiry)
          asCard.append(options.date(residencyExpiry))
        }
        if cell("centralCardNumber").isEmpty && !cell("residencyNumber").isEmpty {
          let number = ImportPeople.collapse(cell("residencyNumber"))
          patch["centralCardNumber"] = .string(number)
          asCard.append(number)
        }
        if !asCard.isEmpty {
          note(
            "Stateless staff hold a review card, not a residency: {values} kept as the review card.",
            ["values": .text(asCard.joined(separator: ", "))])
        }
      }
      let licenceExpiry = readDate("drivingLicenceExpiry", cell("drivingLicenceExpiry"), &issues)
      let licenceNumber = ImportPeople.collapse(cell("drivingLicenceNumber"))
      let drivingLicence: (number: String, expiryDate: String?)? =
        licenceExpiry != nil || !licenceNumber.isEmpty ? (licenceNumber, licenceExpiry) : nil
      if drivingLicence != nil { summary.drivingLicences += 1 }

      // Job.
      if !cell("department").isEmpty { patch["department"] = .string(ImportPeople.collapse(cell("department"))) }
      let title = ImportPeople.collapse(cell("jobTitle"))
      let titleAr = ImportPeople.collapse(cell("jobTitleAr"))
      if !title.isEmpty && hasArabic(title) && !hasLatin(title) {
        patch["jobTitleAr"] = .string(titleAr.isEmpty ? title : titleAr)
        let englishTitle = ImportPeople.englishJobTitle(title)
        patch["jobTitle"] = .string(englishTitle.isEmpty ? title : englishTitle)
      } else {
        if !title.isEmpty { patch["jobTitle"] = .string(title) }
        let arabic = !titleAr.isEmpty ? titleAr : (title.isEmpty ? "" : ImportPeople.arabicJobTitle(title))
        if !arabic.isEmpty {
          patch["jobTitleAr"] = .string(arabic)
          if titleAr.isEmpty { summary.arabicJobTitles += 1 }
        }
      }
      if let hireDate = readDate("hireDate", cell("hireDate"), &issues) {
        patch["hireDate"] = .string(hireDate)
        if WebJS.less(on, hireDate) {
          summary.futureHireDates += 1
          note("The hire date is in the future ({date}).", ["date": .date(hireDate)])
        }
      } else if !WebJS.truthy(existing?["hireDate"]) {
        if existing == nil { patch["hireDate"] = .null }
        // Noted on each row when the file has the column; a file without it is one remark.
        if mapping["hireDate"] != nil {
          summary.missingHireDates += 1
          if cell("hireDate").isEmpty { note("No hire date in the file.") }
        }
      }

      // Pay.
      if !cell("basicSalary").isEmpty {
        if let amount = ImportFile.parseAmount(cell("basicSalary")), amount >= 0 {
          patch["basicSalary"] = .number(IwMoney.round(amount, places))
        } else {
          note("Basic salary: “{value}” is not an amount.", ["value": .text(isolate(cell("basicSalary")))])
        }
      }
      // Annual leave left on the import date, as the other system has it.
      var leaveOpening: (date: String, days: Double)?
      if !cell("leaveBalance").isEmpty {
        if let days = ImportFile.parseAmount(cell("leaveBalance")), days >= 0 {
          leaveOpening = (on, PwM.jsRound(days * 100) / 100)
          summary.leaveBalances += 1
        } else {
          note(
            "Leave balance: “{value}” is not a number of days.", ["value": .text(isolate(cell("leaveBalance")))])
        }
      }
      var iban = Kuwait.compactIban(Money.normalizeDigits(cell("iban")))
      let account = PwEmployees.compactAccount(cell("accountNumber"))
      if !account.isEmpty && looksLikeIban(account) && iban.isEmpty {
        iban = account
      } else if !account.isEmpty {
        patch["accountNumber"] = .string(account)
        summary.accountNumbers += 1
        if looksLikeCard(account) && !Kuwait.isValidCardNumber(account) {
          note("The salary card number looks wrong. Check it.")
        }
      }
      if !iban.isEmpty {
        patch["iban"] = .string(iban)
        summary.ibans += 1
        if !Kuwait.isValidIban(iban) { note("This IBAN is not valid. Check the number.") }
      }
      let bank =
        Kuwait.bankFromIban(iban)?.code
        ?? (cell("bank").isEmpty ? "" : (Kuwait.findBank(cell("bank"))?.code ?? ImportPeople.collapse(cell("bank"))))
      if !bank.isEmpty { patch["bank"] = .string(bank) }

      // Contact.
      if let phone = ImportPeople.readPhone(cell("phone")) {
        patch["phone"] = .string(phone.phone)
        switch phone.kind {
        case .kuwaiti: summary.phones.kuwaiti += 1
        case .international: summary.phones.international += 1
        case .kept: summary.phones.kept += 1
        }
        if phone.kind == .kept { note("Phone number kept as written.") }
      }
      if !cell("email").isEmpty {
        patch["email"] = .string(WebJS.trim(cell("email")))
        if !isValidEmail(cell("email")) { note("The email address looks wrong.") }
      }
      if !cell("pifssNumber").isEmpty { patch["pifssNumber"] = .string(ImportPeople.collapse(cell("pifssNumber"))) }

      // Notes: the blood group and the file's own notes.
      let existingNotes = existing?["notes"]?.string ?? ""
      let extra = [
        cell("bloodGroup").isEmpty
          ? "" : words.t("Blood group: {group}", ["group": ImportPeople.readBloodGroup(cell("bloodGroup"))]),
        cell("notes"),
      ].filter { !$0.isEmpty && !existingNotes.contains($0) }
      if !extra.isEmpty {
        patch["notes"] = .string(([existingNotes] + extra).filter { !$0.isEmpty }.joined(separator: "\n"))
      }

      // Papers that have expired or expire soon (informational).
      var merged = WebJS.spread(existing)
      for (key, value) in patch { merged[key] = value }
      var expiries: [String: [String]] = [:]
      for doc in expiryDocuments {
        let date =
          doc.key == "drivingLicence" ? drivingLicence?.expiryDate : merged[doc.key]?.string
        guard let date, !date.isEmpty, !WebJS.less(soon, date) else { continue }
        if doc.type == "residency" && !residency { continue }
        if doc.type == "central_agency_card" && !stateless { continue }
        if WebJS.less(date, on) { summary.expired += 1 } else { summary.expiring += 1 }
        expiries[date, default: []].append(SwDocTypes.info(doc.type).label)
      }
      for date in expiries.keys.sorted(by: WebJS.less) {
        let names = expiries[date] ?? []
        let vars: [String: ImportVar] = [
          "document": .label(names[0]), "documents": .labels(names), "date": .date(date),
        ]
        if WebJS.less(date, on) {
          info(names.count == 1 ? "{document} expired on {date}." : "{documents} expired on {date}.", vars)
        } else {
          info(names.count == 1 ? "{document} expires on {date}." : "{documents} expire on {date}.", vars)
        }
      }

      let notes = issues.filter { $0.level == .warning || $0.level == .info }.count
      summary.notes += notes
      if notes > 0 { summary.rowsWithNotes += 1 }
      if let existing {
        info(
          "Updates {name} ({number}).",
          ["name": .text(isolate(existing["name"]?.string ?? "")), "number": .text(existing["number"]?.string ?? "")])
        summary.update += 1
      } else {
        summary.add += 1
      }

      let employee: JSONValue
      if let existing {
        var fields = WebJS.spread(existing)
        for (key, value) in patch { fields[key] = value }
        employee = .object(fields)
      } else {
        var fields = WebJS.spread(PwEmployees.create(companyId: context.company["id"]?.string ?? "", today: ctx.today, now: ctx.now))
        fields["id"] = .string(ctx.newId())
        fields["hireDate"] = .null
        for (key, value) in patch { fields[key] = value }
        fields["number"] = .string(number)
        fields["name"] = patch["name"] ?? ""
        fields["status"] = "active"
        // Their leave history is in the other system: leave counts from the
        // import, with the balance the file gives, or 0 days brought forward
        // until someone confirms it.
        fields["leaveOpening"] =
          leaveOpening.map { ["date": .string($0.date), "days": .number($0.days), "confirmed": true] }
          ?? ["date": .string(on), "days": 0, "confirmed": false]
        employee = .object(fields)
      }
      plan.rows.append(
        PlannedRow(
          line: line, status: .ready, issues: issues, cells: cells,
          record: .employees(
            EmployeeRecord(
              employee: employee, existing: existing, drivingLicence: drivingLicence, leaveOpening: leaveOpening))))
    }
    plan.employees = summary
  }

  /// `/^[A-Z]{2}\d{2}[A-Z0-9]{8,}$/`: an IBAN written in the account column.
  static func looksLikeIban(_ text: String) -> Bool {
    let s = Array(text.unicodeScalars)
    let upper = { (c: Unicode.Scalar) in c.value >= 0x41 && c.value <= 0x5A }
    guard s.count >= 12, upper(s[0]), upper(s[1]), WebJS.isDigit(s[2]), WebJS.isDigit(s[3]) else { return false }
    return s[4...].allSatisfy { upper($0) || WebJS.isDigit($0) }
  }

  /// `/^[45]\d{12,18}$/`: a salary card number.
  static func looksLikeCard(_ text: String) -> Bool {
    let s = Array(text.unicodeScalars)
    guard (13...19).contains(s.count), s[0] == "4" || s[0] == "5" else { return false }
    return s.allSatisfy(WebJS.isDigit)
  }

  // MARK: Saving employees

  /// `mayImportEmployees(companyId)`: owners, admins and accountants (and
  /// anyone in a company kept on this device only).
  public static func mayImportEmployees(link: PwLink?) -> Bool {
    guard let link else { return true }
    return Roles.canSeePeople(link.role) && !link.removed
  }

  /// `importEmployees(companyId, rows, mapping, options, onProgress)`: plans
  /// the file against the company as it is now, then saves the employees
  /// (`commitEmployeeImport`), reporting progress every 25, with one
  /// activity entry for the whole import. Staff and viewers of a company
  /// kept in the cloud can't import employees.
  @discardableResult
  public static func importEmployees(
    _ ctx: WriteContext, rows: [[String]], mapping: ColumnMapping, options: ImportOptions, link: PwLink? = nil,
    progress: ((EmployeeImportProgress) -> Void)? = nil
  ) throws -> ImportResult {
    let plan = try planEmployees(ctx, rows: rows, mapping: mapping, options: options)
    return try commitEmployees(ctx, plan, link: link, progress: progress)
  }

  /// `commitEmployeeImport(companyId, plan, onProgress)`: saves the employees of a plan made just
  /// before, every batch through `ctx` (one transaction for the whole file: the batched import that
  /// keeps what was saved before a refusal is the `save:` one below).
  @discardableResult
  public static func commitEmployees(
    _ ctx: WriteContext, _ plan: ImportPlan, link: PwLink? = nil, progress: ((EmployeeImportProgress) -> Void)? = nil
  ) throws -> ImportResult {
    let records = try employeeRecords(plan, link: link)
    var tally = EmployeeImportTally()
    progress?(EmployeeImportProgress(done: 0, total: records.count))
    for start in stride(from: 0, to: records.count, by: employeeBatch) {
      let batch = records[start..<min(records.count, start + employeeBatch)]
      tally.add(try saveEmployees(ctx, batch, before: tally.updatedIds))
      progress?(EmployeeImportProgress(done: min(records.count, start + batch.count), total: records.count))
    }
    logEmployeeImport(ctx, tally)
    return employeeResult(plan, tally)
  }

  /// `commitEmployeeImport(companyId, plan, onProgress)` as the web runs it: the employees of a plan
  /// made just before saved 25 at a time, each batch in a transaction of its own (`save`: on the
  /// iPhone one write of the company's copy, `OneData.write`), progress after each, then one activity
  /// entry for the whole import, in a transaction of its own. A refused batch stops the import there,
  /// its refusal thrown as it came: the batches before it stay saved (as the web's Dexie
  /// transactions do), nothing after it is saved, and no activity entry is written.
  @discardableResult
  public static func commitEmployees(
    _ plan: ImportPlan, link: PwLink? = nil, isolation: isolated (any Actor)? = #isolation,
    progress: ((EmployeeImportProgress) -> Void)? = nil,
    save: (_ transaction: (WriteContext) throws -> EmployeeImportTally) async throws -> EmployeeImportTally
  ) async throws -> ImportResult {
    let records = try employeeRecords(plan, link: link)
    var tally = EmployeeImportTally()
    progress?(EmployeeImportProgress(done: 0, total: records.count))
    for start in stride(from: 0, to: records.count, by: employeeBatch) {
      let batch = records[start..<min(records.count, start + employeeBatch)]
      let before = tally.updatedIds
      tally.add(try await save { ctx in try saveEmployees(ctx, batch, before: before) })
      progress?(EmployeeImportProgress(done: min(records.count, start + batch.count), total: records.count))
    }
    let saved = tally
    _ = try await save { ctx in
      logEmployeeImport(ctx, saved)
      return saved
    }
    return employeeResult(plan, tally)
  }

  /// The ready rows' employees, as `commitEmployeeImport` takes them: refused for staff and viewers
  /// of a company kept in the cloud, and when there is nothing to import.
  static func employeeRecords(_ plan: ImportPlan, link: PwLink?) throws -> [EmployeeRecord] {
    if !mayImportEmployees(link: link) {
      throw WriteFailure("Only owners, admins and accountants can import employees.")
    }
    let records = plan.rows.compactMap { row -> EmployeeRecord? in
      if case .employees(let record)? = row.record { return record }
      return nil
    }
    if records.isEmpty { throw WriteFailure("There is nothing to import.") }
    return records
  }

  /// One batch's transaction: its employees saved through `ctx`; what it added, updated and recorded.
  static func saveEmployees(
    _ ctx: WriteContext, _ batch: ArraySlice<EmployeeRecord>, before: Set<String> = []
  ) throws -> EmployeeImportTally {
    var tally = EmployeeImportTally()
    for record in batch {
      // An employee that arrived meanwhile (from another device) is not added twice.
      let number = record.employee["number"]?.string ?? ""
      if record.existing == nil && !number.isEmpty {
        let twin = ctx.all("employees").contains {
          $0["companyId"]?.string == ctx.companyId && $0["number"]?.string == number
        }
        if twin { continue }
      }
      // The plan was made before the first batch: an employee deleted since is not brought back,
      // and one changed since (on another device) is not overwritten with the planned copy.
      if let existing = record.existing {
        let id = record.employee["id"]?.string ?? ""
        guard let now = ctx.get("employees", id) else { continue }
        if !before.contains(id) && !tally.updatedIds.contains(id)
          && now["updatedAt"]?.string != existing["updatedAt"]?.string
        {
          throw WriteFailure(
            "{name} was changed somewhere else during the import, so it stopped there. The employees before them are saved; check the file and import it again.",
            ["name": now["name"]?.string ?? ""])
        }
        tally.updatedIds.insert(id)
      }
      var saved = try PwEmployees.save(ctx, record.employee, log: false)
      // The file names them: its leave balance replaces the one they had.
      if record.existing != nil, let opening = record.leaveOpening {
        saved = PwEmployees.putOpening(ctx, saved, date: opening.date, days: opening.days, replace: true)
      }
      if record.existing != nil { tally.updated += 1 } else { tally.added += 1 }
      if let licence = record.drivingLicence {
        try saveDrivingLicence(ctx, saved, licence)
        tally.documents += 1
      }
    }
    return tally
  }

  /// The import's one activity entry, once every batch is saved.
  static func logEmployeeImport(_ ctx: WriteContext, _ tally: EmployeeImportTally) {
    let entity = ctx.newId()
    ctx.logActivity(
      entity: "employee", entityId: entity, action: "imported",
      message: ActivityMessage(
        tally.updated > 0
          ? "{count} employees imported and {updated} updated"
          : tally.added == 1 ? "{count} employee imported" : "{count} employees imported",
        numbers: ["count": Double(tally.added), "updated": Double(tally.updated)]))
  }

  static func employeeResult(_ plan: ImportPlan, _ tally: EmployeeImportTally) -> ImportResult {
    ImportResult(
      kind: .employees, added: tally.added, updated: tally.updated, salaries: plan.employees?.salaries ?? false,
      skipped: plan.rows.count - tally.added - tally.updated, newContacts: 0, documents: tally.documents,
      journalNumber: nil, stockEntries: nil)
  }

  /// `importEmployees` planned against the company as it is now (`loadImportContext`, `planImport`),
  /// before its batches are saved one by one.
  public static func planEmployees(
    _ ctx: WriteContext, rows: [[String]], mapping: ColumnMapping, options: ImportOptions
  ) throws -> ImportPlan {
    let context = try loadContext(ctx, kind: .employees)
    return plan(.employees, rows: rows, mapping: mapping, options: options, context: context, in: ctx)
  }

  /// `saveDrivingLicence(employee, licence)`: the register document for an
  /// employee's driving licence, new or updated, saved without a log entry.
  static func saveDrivingLicence(_ ctx: WriteContext, _ employee: JSONValue, _ licence: (number: String, expiryDate: String?))
    throws
  {
    let id = employee["id"]?.string ?? ""
    let current = ctx.all("complianceDocuments").first {
      $0["employeeId"]?.string == id && $0["type"]?.string == "driving_licence" && !WebJS.truthy($0["archived"])
    }
    let doc: JSONValue
    if let current {
      var fields = WebJS.spread(current)
      if !licence.number.isEmpty { fields["number"] = .string(licence.number) }
      if let expiry = licence.expiryDate { fields["expiryDate"] = .string(expiry) }
      doc = .object(fields)
    } else {
      doc = SwCompliance.newDocument(
        companyId: employee["companyId"]?.string ?? "", id: ctx.newId(), stamp: ctx.stamp,
        [
          "type": "driving_licence", "ownerType": "employee", "employeeId": .string(id),
          "number": .string(licence.number), "expiryDate": licence.expiryDate.map(JSONValue.string) ?? .null,
        ])
    }
    try SwCompliance.saveDocument(ctx, doc, cloud: nil, log: false)
  }
}

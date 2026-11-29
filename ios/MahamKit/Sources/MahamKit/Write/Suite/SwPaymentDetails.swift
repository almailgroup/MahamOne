import Foundation

/// The company's payment details (src/features/company/bank.ts, the Payment
/// details page): its bank account, the text printed on documents from it,
/// the IBAN check and cheque printing on or off.
public enum SwPaymentDetails {
  /// `emptyBankAccount()`.
  public static func emptyAccount() -> JSONValue {
    ["bankCode": "", "bankName": "", "accountName": "", "iban": "", "accountNumber": "", "swift": "", "extra": ""]
  }

  /// `bankAccountOf(company)`: its bank account; details typed as free text before stay in `extra`.
  public static func accountOf(_ company: JSONValue) -> JSONValue {
    var fields = emptyAccount().object ?? [:]
    if let own = WebJS.present(company["bankAccount"]), WebJS.truthy(own) {
      for (key, value) in WebJS.spread(own) { fields[key] = value }
      return .object(fields)
    }
    fields["extra"] = company["payment"]?["bankDetails"] ?? .null
    return .object(fields)
  }

  /// `bankName(account, language)`: the bank's name in a language, or the name typed for another bank.
  public static func bankName(_ account: JSONValue, arabic: Bool) -> String {
    if let bank = Kuwait.banks.first(where: { $0.code == account.dcText("bankCode") }), !account.dcText("bankCode").isEmpty {
      return arabic ? bank.name.ar : bank.name.en
    }
    return WebJS.trim(account.dcText("bankName"))
  }

  /// `composeBankDetails(account, wamdPhone)`: one fact per line, the IBAN grouped in fours.
  public static func compose(_ account: JSONValue, wamd: String = "") -> String {
    let code = account.dcText("bankCode")
    let bank = code.isEmpty ? nil : Kuwait.banks.first { $0.code == code }
    var lines: [String] = []
    let name = bank.map { "\($0.name.en) · \($0.name.ar)" } ?? WebJS.trim(account.dcText("bankName"))
    if !name.isEmpty { lines.append(name) }
    let holder = WebJS.trim(account.dcText("accountName"))
    if !holder.isEmpty { lines.append("Account name: \(holder)") }
    let iban = Kuwait.compactIban(account.dcText("iban"))
    if !iban.isEmpty { lines.append("IBAN: \(Kuwait.formatIban(iban))") }
    let number = WebJS.trim(account.dcText("accountNumber"))
    if !number.isEmpty { lines.append("Account no.: \(number)") }
    let typed = WebJS.trim(account.dcText("swift")).uppercased()
    let swift = !typed.isEmpty ? typed : (!iban.isEmpty ? bank?.swift ?? "" : "")
    if !swift.isEmpty { lines.append("SWIFT: \(swift)") }
    let phone = WebJS.trim(wamd)
    if !phone.isEmpty { lines.append("WAMD: \(phone)") }
    let extra = WebJS.trim(account.dcText("extra"))
    if !extra.isEmpty { lines.append(extra) }
    return lines.joined(separator: "\n")
  }

  /// `withBankAccount(company, account, wamdPhone)`: the new account (IBAN compacted) and the printed text to match.
  public static func withAccount(_ company: JSONValue, _ account: JSONValue, wamd: String? = nil) -> JSONValue {
    let phone = wamd ?? company["kuwait"]?["wamdPhone"]?.string ?? ""
    var clean = WebJS.spread(account)
    clean["iban"] = .string(Kuwait.compactIban(account.dcText("iban")))
    var payment = WebJS.spread(company["payment"])
    payment["bankDetails"] = .string(compose(.object(clean), wamd: phone))
    var fields = WebJS.spread(company)
    fields["bankAccount"] = .object(clean)
    fields["payment"] = .object(payment)
    return .object(fields)
  }

  /// `setWamd`: the WAMD number in the company's Kuwait profile, and the printed text to match.
  public static func withWamd(_ company: JSONValue, _ phone: String) -> JSONValue {
    var profile = WebJS.spread(KuwaitRules.kuwaitProfile(company))
    profile["wamdPhone"] = .string(phone)
    var fields = WebJS.spread(company)
    fields["kuwait"] = .object(profile)
    return withAccount(.object(fields), accountOf(company))
  }

  /// `withChequePrinting(company, on)`: off leaves the setting out, as before.
  public static func withChequePrinting(_ company: JSONValue, _ on: Bool) -> JSONValue {
    var fields = WebJS.spread(company)
    fields.removeValue(forKey: "chequePrinting")
    if on { fields["chequePrinting"] = true }
    return .object(fields)
  }

  /// `ibanProblem(value)`: what is wrong with an IBAN (an English key and its values), or nil.
  public static func ibanProblem(_ value: String) -> (key: String, vars: [String: String])? {
    let iban = Kuwait.compactIban(value)
    if iban.isEmpty { return nil }
    if iban.hasPrefix("KW") && iban.count != 30 {
      return ("A Kuwaiti IBAN has 30 characters. This one has {count}.", ["count": String(iban.count)])
    }
    if !Kuwait.isValidIban(iban) { return ("This IBAN is not valid. Check it for a typing mistake.", [:]) }
    return nil
  }

  /// `linkInvalid`: a payment link that isn't a full http(s) address.
  public static func linkInvalid(_ value: String) -> Bool {
    let text = WebJS.trim(value)
    guard !text.isEmpty else { return false }
    let lower = text.lowercased()
    let rest: Substring
    if lower.hasPrefix("https://") {
      rest = text.dropFirst(8)
    } else if lower.hasPrefix("http://") {
      rest = text.dropFirst(7)
    } else {
      return true
    }
    return rest.isEmpty || rest.unicodeScalars.contains(where: WebJS.isSpace)
  }
}

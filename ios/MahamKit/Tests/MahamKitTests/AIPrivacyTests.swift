import Foundation
import Testing

@testable import MahamKit

/// src/features/ai/scrub.test.ts and privacy.test.ts: what the person types,
/// cleaned before it goes to the AI assistant, and the company's own
/// never-send values read from its records (known-values.ts). The web's
/// answers for many more texts are checked in AIParityTests. Made-up
/// numbers only (the Civil IDs and IBANs are made up to pass their checks).
@Suite("AI privacy")
struct AIPrivacyTests {
  static let civilId = "287041512345"
  static let civilId2 = "295123100125"
  static let iban = "KW81CBKU0000000000001234560101"
  static let ibanSpaced = "KW81 CBKU 0000 0000 0000 1234 5601 01"

  /// Arabic-Indic digits for Western ones.
  static func arabicDigits(_ text: String) -> String {
    String(String.UnicodeScalarView(text.unicodeScalars.map { scalar in
      (0x30...0x39).contains(scalar.value) ? Unicode.Scalar(0x0660 + scalar.value - 0x30)! : scalar
    }))
  }

  func scrub(_ text: String, _ known: [AIKnownValue] = [], language: InterfaceLanguage = .en) -> AIScrubbed {
    AIPrivacy.scrubText(text, known: known, language: language)
  }

  @Test("the made-up numbers are what the checks take them for")
  func madeUp() {
    #expect(Kuwait.isValidCivilId(Self.civilId))
    #expect(Kuwait.isValidCivilId(Self.civilId2))
    #expect(!Kuwait.isValidCivilId("287041512346"))
  }

  @Test("Civil IDs are hidden inside Arabic text with marks and Arabic-Indic digits, the rest as typed")
  func civilIdsInArabic() {
    let before = "رقمُ بطاقتي المدنيّة هو "
    let after = "، فكيفَ أُضيفُ الموظّفَ؟"
    let sent = scrub(before + Self.arabicDigits(Self.civilId) + after)
    #expect(sent == AIScrubbed(text: before + "[رقم هوية مخفي]" + after, hidden: [.id: 1], count: 1))
  }

  @Test("Civil IDs are hidden in Western digits, with spaces, and next to letters")
  func civilIds() {
    #expect(scrub("My Civil ID is \(Self.civilId).").text == "My Civil ID is [ID number hidden].")
    #expect(scrub("Civil ID 2870 4151 2345 here").text == "Civil ID [ID number hidden] here")
    #expect(scrub("رقمه" + Self.arabicDigits(Self.civilId)).text == "رقمه[رقم هوية مخفي]")
    #expect(
      scrub("two: \(Self.civilId) and \(Self.civilId2)")
        == AIScrubbed(text: "two: [ID number hidden] and [ID number hidden]", hidden: [.id: 2], count: 2))
    // One that fails the check is still hidden, as a long number.
    #expect(scrub("ID 287041512346 please") == AIScrubbed(text: "ID [number hidden] please", hidden: [.number: 1], count: 1))
  }

  @Test("IBANs are hidden with or without spaces, in capitals or not, of any country")
  func ibans() {
    #expect(scrub("Pay to \(Self.ibanSpaced) please") == AIScrubbed(text: "Pay to [IBAN hidden] please", hidden: [.iban: 1], count: 1))
    #expect(scrub("iban: \(Self.iban.lowercased())").text == "iban: [IBAN hidden]")
    #expect(
      scrub("UK account GB82 WEST 1234 5698 7654 32 for the supplier").text == "UK account [IBAN hidden] for the supplier")
    #expect(scrub("DE89370400440532013000 and SA0380000000608010167519").text == "[IBAN hidden] and [IBAN hidden]")
    #expect(scrub("KW00 CBKU 0000 0000 0000 1234 5601 01").text == "[IBAN hidden]")
    #expect(
      scrub("حوّل إلى \(Self.arabicDigits(Self.ibanSpaced)) أو \(Self.iban)")
        == AIScrubbed(text: "حوّل إلى [رقم آيبان مخفي] أو [رقم آيبان مخفي]", hidden: [.iban: 2], count: 2))
  }

  @Test("emails and phones are hidden")
  func emailsAndPhones() {
    #expect(
      scrub("Write to made.up-person+ai@example.com or info@example.co.kw today")
        == AIScrubbed(text: "Write to [email address hidden] or [email address hidden] today", hidden: [.email: 2], count: 2))
    #expect(scrub("Call +965 9876 5432 now").text == "Call [phone number hidden] now")
    #expect(scrub("00965 98765432").text == "[phone number hidden]")
    #expect(scrub("My number is 9876 5432.").text == "My number is [phone number hidden].")
    #expect(scrub("mobile: 99887766").text == "mobile: [phone number hidden]")
    #expect(scrub("رقم الجوال: ٦٥٤٣٢١٠٩").text == "رقم الجوال: [رقم هاتف مخفي]")
  }

  @Test("numbers: passports, ID papers and long runs hidden; invoices, amounts and dates left alone")
  func numbers() {
    #expect(scrub("passport K1234567 expires soon").text == "passport [ID number hidden] expires soon")
    #expect(scrub("card 4111 1111 1111 1111 12/27").text == "card [number hidden] 12/27")
    #expect(scrub("passportX98765").text == "passport[ID number hidden]")
    #expect(scrub("الإِقَامَة " + Self.arabicDigits("123456789")).text == "الإِقَامَة [رقم هوية مخفي]")
    for text in [
      "Invoice 123456789 is due", "Order SO-2026-0042 and quote QT-17", "Pay 1234.567 KD on 2026-10-22, or by 22/10/2026",
      "الفاتورة ١٢٣٤٥٦٧٨٩ بمبلغ ١٬٢٣٤٫٥٠٠ د.ك", "passport renewal at 10:30 tomorrow", "civil works tender 20260042",
    ] {
      #expect(scrub(text) == AIScrubbed(text: text, hidden: [:], count: 0), "\(text)")
    }
  }

  @Test("JavaScript's rules: \\s, \\d, \\b and lengths in UTF-16 code units")
  func javaScriptRules() {
    // A vertical tab is a space to JavaScript (not to ICU).
    #expect(scrub("2870\u{000B}4151\u{000B}2345").text == "[ID number hidden]")
    // Devanagari digits are not \d.
    #expect(scrub("Civil ID २८७०४१५१२३४५").count == 0)
    // An Arabic letter before an English word is a word boundary.
    #expect(scrub("رقمpassport 1234567").text == "رقمpassport [ID number hidden]")
    // ſ is not s without the u flag.
    #expect(scrub("paſſport 12345678").count == 0)
    // Up to 20 code units between the word and the number: an emoji counts two.
    #expect(scrub("passport \(String(repeating: "😀", count: 9)) 12345").count == 1)
    #expect(scrub("passport \(String(repeating: "😀", count: 10)) 12345").count == 0)
  }

  @Test("placeholders are in the language of the text, else of the interface")
  func placeholders() {
    #expect(scrub("رقمي \(Self.civilId)").text == "رقمي [رقم هوية مخفي]")
    #expect(scrub("Mine is \(Self.civilId)").text == "Mine is [ID number hidden]")
    #expect(scrub(Self.civilId).text == "[ID number hidden]")
    #expect(scrub(Self.civilId, language: .ar).text == "[رقم هوية مخفي]")
    #expect(scrub("Mine is \(Self.civilId)", language: .ar).text == "Mine is [ID number hidden]")
    #expect(AIPrivacy.hiddenKinds == AIHiddenKind.allCases)
  }

  // MARK: The company's own values

  /// The records of a made-up company on this device, and another company's.
  static let records: [String: [JSONValue]] = [
    "employees": [
      [
        "id": "emp-2", "companyId": "co-1", "civilId": .string(civilId), "passportNumber": "X98765",
        "residencyNumber": "123456789", "workPermitNumber": "WP-55443", "pifssNumber": "7766554",
        "iban": .string(iban), "accountNumber": "0011223344", "centralCardNumber": "  ",
      ],
      ["id": "emp-1", "companyId": "co-1", "civilId": 287041512345, "passportNumber": "P1111111"],
      ["id": "emp-3", "companyId": "co-2", "passportNumber": "Z55555"],
    ],
    "clients": [["id": "cl-1", "companyId": "co-1", "civilId": .string(civilId2)]],
    "companies": [
      ["id": "co-1", "bankAccount": ["iban": "GB82WEST12345698765432", "accountNumber": "55667788990"]],
      ["id": "co-2", "bankAccount": ["iban": "DE89370400440532013000"]],
    ],
    "accounts": [["id": "ac-1", "companyId": "co-1", "bank": ["iban": "SA0380000000608010167519", "accountNumber": ""]]],
    "payRuns": [
      [
        "id": "run-1", "companyId": "co-1",
        "lines": [["civilId": "286022012341", "centralCardNumber": "CC-778899"], .null, "x"],
      ],
      ["id": "run-2", "companyId": "co-1", "lines": "not a list"],
    ],
    "documents": [
      ["id": "note-1", "companyId": "co-1", "type": "delivery_note", "receiverCivilId": "286022012341"],
      ["id": "inv-1", "companyId": "co-1", "type": "invoice", "receiverCivilId": "300010112349"],
    ],
    "payments": [["id": "pay-1", "companyId": "co-1", "cheque": ["drawerCivilId": "279121512340"]]],
    "securityCheques": [["id": "sc-1", "companyId": "co-1", "drawerCivilId": "300010112349"]],
    "complianceDocuments": [
      ["id": "paper-1", "companyId": "co-1", "type": "passport", "number": "Q4455667"],
      ["id": "paper-2", "companyId": "co-1", "type": "driving_licence", "number": "DL-778899"],
      ["id": "paper-4", "companyId": "co-1", "type": "commercial_licence", "number": "CL-2026-1234"],
    ],
  ]

  static let known = AIKnownValues.values(companyId: "co-1") { records[$0] ?? [] }

  @Test("are read for the company only, in the web's order, text only")
  func knownValues() {
    #expect(
      Self.known == [
        AIKnownValue(value: "P1111111", kind: .id),
        AIKnownValue(value: Self.civilId, kind: .id), AIKnownValue(value: "X98765", kind: .id),
        AIKnownValue(value: "123456789", kind: .id), AIKnownValue(value: "WP-55443", kind: .id),
        AIKnownValue(value: "7766554", kind: .id), AIKnownValue(value: Self.iban, kind: .iban),
        AIKnownValue(value: "0011223344", kind: .account), AIKnownValue(value: Self.civilId2, kind: .id),
        AIKnownValue(value: "GB82WEST12345698765432", kind: .iban), AIKnownValue(value: "55667788990", kind: .account),
        AIKnownValue(value: "SA0380000000608010167519", kind: .iban), AIKnownValue(value: "286022012341", kind: .id),
        AIKnownValue(value: "CC-778899", kind: .id), AIKnownValue(value: "286022012341", kind: .id),
        AIKnownValue(value: "279121512340", kind: .id), AIKnownValue(value: "300010112349", kind: .id),
        AIKnownValue(value: "Q4455667", kind: .id), AIKnownValue(value: "DL-778899", kind: .id),
      ])
  }

  @Test("are found however they are written, and only on their own")
  func knownFound() {
    let known = Self.known
    #expect(
      scrub("His passport is X98765, what do I renew?", known)
        == AIScrubbed(text: "His passport is [ID number hidden], what do I renew?", hidden: [.id: 1], count: 1))
    #expect(scrub("Renew X98765 before it runs out").count == 0)
    #expect(scrub("Renew X98765 before it runs out", known).text == "Renew [ID number hidden] before it runs out")
    #expect(scrub("Z55555", known).count == 0)
    #expect(scrub("passport x 98 765", known).text == "passport [ID number hidden]")
    #expect(
      scrub("permit wp55443 and PIFSS 7766-554", known)
        == AIScrubbed(text: "permit [ID number hidden] and PIFSS [ID number hidden]", hidden: [.id: 2], count: 2))
    #expect(
      scrub("account 0011.2233.44 and 0011/2233/44", known)
        == AIScrubbed(
          text: "account [account number hidden] and [account number hidden]", hidden: [.account: 2], count: 2))
    #expect(scrub("Invoice 123456780 and 123456789", known).text == "Invoice 123456780 and [ID number hidden]")
    for text in ["REF123456789X", "REFX98765Q", "Order 77665549", "Total 7766554.5 and 1,7766554", "Due 1.123456789"] {
      #expect(!scrub(text, known).text.contains("hidden]"), "\(text)")
    }
    #expect(scrub("receiver 286022\n012341", known).text == "receiver [ID number hidden]")
    #expect(scrub("Civil ID ２８７０４１５１２３４５ please", known).text == "Civil ID [ID number hidden] please")
    #expect(scrub("Room 1234, floor 2", [AIKnownValue(value: "1234", kind: .id)]).count == 0)
    #expect(AIPrivacy.foldValue(" kw81-cbku ٠٠ ") == "KW81CBKU00")
  }

  @Test("the last check finds the company's values, Civil IDs and IBANs only")
  func lastCheck() {
    let known = Self.known
    #expect(AIPrivacy.holdsPrivate("My Civil ID is \(Self.civilId)"))
    #expect(AIPrivacy.holdsPrivate("رقمي " + Self.arabicDigits(Self.civilId)))
    #expect(AIPrivacy.holdsPrivate("Pay to \(Self.ibanSpaced)"))
    #expect(AIPrivacy.holdsPrivate("Renew X98765", known: known))
    #expect(!AIPrivacy.holdsPrivate("Renew X98765"))
    // What scrubText hides by its shape alone is not the last check's.
    #expect(!AIPrivacy.holdsPrivate("Call +965 9876 5432, mail a@example.com, KW00 CBKU 0000 0000 0000 1234 5601 01"))
    #expect(!AIPrivacy.holdsPrivate("My Civil ID is [ID number hidden], passport 1234 5678", known: known))
    // Whatever scrubText sent passes it.
    for text in ["His Civil ID is \(Self.civilId), passport x98765", "حوّل إلى \(Self.arabicDigits(Self.ibanSpaced))"] {
      #expect(!AIPrivacy.holdsPrivate(scrub(text, known).text, known: known), "\(text)")
    }
  }

  @Test("no request body holds a seeded value, however it was typed")
  func bodies() throws {
    let grouped = { (text: String) in
      text.enumerated().map { $0.offset % 4 == 3 && $0.offset < text.count - 1 ? "\($0.element) " : "\($0.element)" }
        .joined()
    }
    let questions = [
      "His Civil ID is \(Self.civilId), passport x98765 and residency \(grouped("123456789")).",
      "رقم البطاقة المدنية \(Self.arabicDigits(Self.civilId)) والإقامة \(Self.arabicDigits("123456789"))، ما العمل؟",
      "Permit WP 55443, card CC-778899, PIFSS 7766554",
      "Pay to \(grouped(Self.iban)) or account \(grouped("0011223344"))",
      "Customer \(Self.civilId2); our IBAN \(grouped("GB82WEST12345698765432")), account 55667788990",
      "the paper q 4455 667",
    ]
    var messages: [AIMessage] = []
    for question in questions {
      messages.append(AIMessage(role: .user, text: scrub(question, Self.known).text))
      let body = try AIChat.requestBody(messages: messages, system: "System.", known: Self.known)
      let sent = String(decoding: try body.data(), as: UTF8.self)
      for value in Self.known where AIPrivacy.foldValue(value.value).count >= 5 {
        #expect(!AIPrivacy.foldValue(sent).contains(AIPrivacy.foldValue(value.value)), "\(question)")
      }
      messages.append(AIMessage(role: .model, text: "Open Maham People → Employees."))
    }
    #expect(messages.filter { $0.role == .user }.allSatisfy { $0.text.contains("hidden]") || $0.text.contains("مخفي]") })
  }
}

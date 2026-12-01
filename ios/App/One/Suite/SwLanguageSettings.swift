import MahamKit
import SwiftUI

// Settings → Language & wording (src/pages/settings/labels.tsx): the
// document language, and every printed word the company may change, with
// the built-in word as the placeholder. Bilingual documents (Arabic and
// English) change both halves: Arabic words are kept under "ar.<key>" in
// `company.labels`, the others under the plain key (`SwDocumentLabels`).

struct SwLanguageFields: View {
  @Binding var draft: JSONValue
  /// The words being changed (`picked`): those of the language the page
  /// opened with, until Arabic or English is picked for a bilingual document.
  @State private var picked: String?

  init(draft: Binding<JSONValue>) {
    _draft = draft
  }

  /// `DOCUMENT_LANGUAGES`, in the web's order.
  private static let languages = ["ar-en", "ar", "en", "fr", "es", "de", "pt", "it", "nl"]

  /// `HUMAN`: what each printed word is, in the interface language.
  private static let human: [String: String] = [
    "invoice": "Invoice title",
    "quote": "Quote title",
    "credit": "Credit note title",
    "invoiceNumber": "Invoice number",
    "quoteNumber": "Quote number",
    "creditNumber": "Credit note number",
    "issueDate": "Issue date",
    "dueDate": "Due date",
    "validUntil": "Valid until",
    "poNumber": "PO number",
    "hijriDate": "Hijri date",
    "deliveryDate": "Delivery date",
    "deliveryPlace": "Delivery place",
    "from": "From",
    "billTo": "Bill to",
    "quoteTo": "Prepared for",
    "shipTo": "Ship to",
    "description": "Description column",
    "condition": "Condition column",
    "conditionNew": "New (condition)",
    "conditionUsed": "Used (condition)",
    "serialNumber": "Serial number",
    "quantity": "Quantity column",
    "unitPrice": "Unit price column",
    "discount": "Discount",
    "tax": "Tax column",
    "amount": "Amount column",
    "subtotal": "Subtotal",
    "total": "Total",
    "paid": "Amount paid",
    "balanceDue": "Balance due",
    "amountDue": "Amount due",
    "creditRemaining": "Credit remaining",
    "depositDue": "Deposit due",
    "includes": "Includes (tax-inclusive)",
    "reverseCharge": "Reverse charge (tax the client accounts for)",
    "amountInWords": "Amount in words",
    "notes": "Notes",
    "terms": "Terms",
    "paymentDetails": "Payment details",
    "bank": "Bank",
    "iban": "IBAN",
    "accountName": "Account name",
    "accountNumber": "Account number",
    "swift": "SWIFT code",
    "wamd": "WAMD",
    "payOnline": "Pay online",
    "scanToPay": "Scan to pay",
    "crNumber": "CR number",
    "licenceNumber": "Commercial licence number",
    "taxCard": "Tax card number",
    "signature": "Authorised signature",
    "stamp": "Stamp",
    "receivedBy": "Received by",
    "page": "Page",
    "of": "of",
    "paidStamp": "Paid stamp",
    "voidStamp": "Void stamp",
    "overdueStamp": "Overdue stamp",
    "acceptedStamp": "Accepted stamp",
    "proforma": "Proforma invoice title",
    "salesOrder": "Sales order title",
    "purchaseOrder": "Purchase order title",
    "deliveryNote": "Delivery note title",
    "proformaNumber": "Proforma number",
    "salesOrderNumber": "Sales order number",
    "purchaseOrderNumber": "Purchase order number",
    "deliveryNoteNumber": "Delivery note number",
    "supplier": "Supplier",
    "deliveredTo": "Delivered to",
    "deliveredBy": "Delivered by",
    "receiverName": "Name of the person receiving",
    "civilId": "Civil ID number",
    "date": "Date",
    "unit": "Unit column",
    "receivedInGoodOrder": "Receipt wording on delivery notes",
    "deliveredStamp": "Delivered stamp",
    "cancelledStamp": "Cancelled stamp",
    "receiverSignature": "Signature of the person receiving",
    "draftStamp": "Draft watermark",
    "sku": "SKU column",
    "customerAcceptance": "Customer acceptance box",
    "acceptanceStatement": "Acceptance wording on quotes",
    "replaces": "Invoice it replaces",
  ]

  /// `HINTS`.
  private static let hints: [String: String] = [
    "invoice": "For example “Tax invoice”",
    "quote": "For example “Estimate” or “Quotation”",
  ]

  var body: some View {
    let languages = SwDocumentLabels.wordingLanguages(draft.str("language"))
    let editing = picked.flatMap { languages.contains($0) ? $0 : nil } ?? languages[0]
    let defaults = SwDocumentLabels.defaults(editing)
    let arabic = editing == "ar"
    SwSettingsCard(
      t("Document language"), description: t("Language of the words printed on invoices, quotes and credit notes.")
    ) {
      Field(t("Language"), hint: t("Arabic and English prints both, Arabic first. Clients can have their own language.")) {
        Select(
          selection: SwBind.text($draft, ["language"]),
          options: Self.languages.map { SelectOption($0, t(SuSettings.documentLanguage($0))) })
      }
    }
    .onAppear {
      // `useState(languages[0])`: the words of the language the page opened with.
      if picked == nil { picked = languages[0] }
    }
    SwSettingsCard(
      t("Custom wording"),
      description: t(
        "Change any printed word, for example “Tax invoice” instead of “Invoice”. Leave a field empty to use the standard word."
      )
    ) {
      if languages.count > 1 {
        Segmented(
          selection: Binding(get: { editing }, set: { picked = $0 }),
          options: [SegmentOption("ar", t("Arabic")), SegmentOption("en", t("English"))], small: true)
      }
      ForEach(SwDocumentLabels.keys, id: \.self) { key in
        Field(t(Self.human[key] ?? key), hint: Self.hints[key].map { t($0) }) {
          TextInput(text: word(key, language: editing), placeholder: defaults[key] ?? "")
            .environment(\.layoutDirection, arabic ? .rightToLeft : .leftToRight)
        }
      }
    }
  }

  /// A printed word of the language being changed: kept as typed, removed once emptied.
  private func word(_ key: String, language: String) -> Binding<String> {
    Binding(
      get: { SwDocumentLabels.custom(draft, language: language, key: key) },
      set: { draft = SwDocumentLabels.withCustom(draft, language: language, key: key, word: $0) })
  }
}

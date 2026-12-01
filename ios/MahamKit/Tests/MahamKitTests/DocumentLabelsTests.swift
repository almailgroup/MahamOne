import Foundation
import Testing

@testable import MahamKit

/// Settings → Language & wording (`SwDocumentLabels`) as the web's page
/// (src/pages/settings/labels.tsx) and its words (src/pdf/labels.ts).
@Suite("Language & wording: the web's words and its writes")
struct DocumentLabelsTests {
  @Test func everyLanguageHasEveryWord() {
    let keys = SwDocumentLabels.keys
    #expect(keys.count == 84)
    #expect(Set(keys).count == keys.count)
    #expect(keys.first == "invoice")
    #expect(keys.last == "replaces")
    for language in ["ar", "en", "fr", "es", "de", "pt", "it", "nl"] {
      let words = SwLabelWords.words(language)
      #expect(words.map { Set($0.keys) } == Set(keys), "\(language)")
      #expect(words?.values.allSatisfy { !$0.isEmpty } == true, "\(language)")
    }
  }

  @Test func placeholdersAreTheBuiltInWords() {
    #expect(SwDocumentLabels.defaults("en")["invoice"] == "Invoice")
    #expect(SwDocumentLabels.defaults("en")["terms"] == "Terms & conditions")
    #expect(SwDocumentLabels.defaults("ar")["invoice"] == "فاتورة")
    #expect(SwDocumentLabels.defaults("ar")["billTo"] == "فاتورة إلى")
    #expect(SwDocumentLabels.defaults("fr")["issueDate"] == "Date d'émission")
    #expect(SwDocumentLabels.defaults("nl")["replaces"] == "Vervangt")
    // `translations[language] ?? en`.
    #expect(SwDocumentLabels.defaults("") == SwDocumentLabels.defaults("en"))
    #expect(SwDocumentLabels.defaults("xx") == SwDocumentLabels.defaults("en"))
  }

  @Test func bilingualDocumentsEditBothHalves() {
    #expect(SwDocumentLabels.wordingLanguages("ar-en") == ["ar", "en"])
    #expect(SwDocumentLabels.wordingLanguages("ar") == ["ar"])
    #expect(SwDocumentLabels.wordingLanguages("fr") == ["fr"])
    #expect(SwDocumentLabels.wordingLanguages("") == [""])
    #expect(SwDocumentLabels.overrideKey("ar", "invoice") == "ar.invoice")
    #expect(SwDocumentLabels.overrideKey("en", "invoice") == "invoice")
    #expect(SwDocumentLabels.overrideKey("fr", "billTo") == "billTo")
    #expect(SwDocumentLabels.overrideKey("", "billTo") == "billTo")
  }

  @Test func aFieldShowsItsStoredWord() {
    let company: JSONValue = ["labels": ["invoice": "Tax invoice", "ar.invoice": "فاتورة ضريبية", "quote": 5]]
    #expect(SwDocumentLabels.custom(company, language: "en", key: "invoice") == "Tax invoice")
    #expect(SwDocumentLabels.custom(company, language: "ar", key: "invoice") == "فاتورة ضريبية")
    #expect(SwDocumentLabels.custom(company, language: "fr", key: "invoice") == "Tax invoice")
    #expect(SwDocumentLabels.custom(company, language: "en", key: "total") == "")
    #expect(SwDocumentLabels.custom(["name": "Co"], language: "en", key: "total") == "")
  }

  /// `const labels = { ...draft.labels }; if (value) labels[stored] = value; else delete labels[stored]; update({ labels })`.
  @Test func aFieldIsSavedAsTheWebSavesIt() {
    let company: JSONValue = [
      "id": "c1", "name": "Al Waha", "language": "ar-en",
      "labels": ["invoice": "Tax invoice", "ar.total": "المجموع", "quote": 5],
    ]
    // Arabic under "ar.<key>", as typed (spaces kept), the other words and fields untouched.
    let arabic = SwDocumentLabels.withCustom(company, language: "ar", key: "invoice", word: " فاتورة ضريبية ")
    #expect(
      arabic
        == [
          "id": "c1", "name": "Al Waha", "language": "ar-en",
          "labels": ["invoice": "Tax invoice", "ar.total": "المجموع", "quote": 5, "ar.invoice": " فاتورة ضريبية "],
        ])
    // English under the plain key.
    let english = SwDocumentLabels.withCustom(company, language: "en", key: "invoice", word: "Bill")
    #expect(english["labels"] == ["invoice": "Bill", "ar.total": "المجموع", "quote": 5])
    // Emptied: the key goes, the labels stay (even when none is left).
    let emptied = SwDocumentLabels.withCustom(company, language: "ar", key: "total", word: "")
    #expect(emptied["labels"] == ["invoice": "Tax invoice", "quote": 5])
    let none = SwDocumentLabels.withCustom(
      ["labels": ["invoice": "Tax invoice"]], language: "en", key: "invoice", word: "")
    #expect(none == ["labels": .object([:])])
    // A blank typed is kept (only an empty field removes the word).
    let blank = SwDocumentLabels.withCustom(company, language: "en", key: "notes", word: " ")
    #expect(blank["labels"]?["notes"] == " ")
  }

  @Test func aCompanyWithoutWordsGetsThem() {
    // `{ ...undefined }` and `{ ...null }` are `{}`.
    let missing = SwDocumentLabels.withCustom(["id": "c1"], language: "en", key: "invoice", word: "Tax invoice")
    #expect(missing == ["id": "c1", "labels": ["invoice": "Tax invoice"]])
    let null = SwDocumentLabels.withCustom(["id": "c1", "labels": nil], language: "ar", key: "invoice", word: "")
    #expect(null == ["id": "c1", "labels": .object([:])])
  }
}

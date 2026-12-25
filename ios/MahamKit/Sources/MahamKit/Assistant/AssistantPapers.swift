import Foundation

/// The papers kept under Compliance, as they are called when asked about: "the trade licence",
/// "Sami's residency", "اقامة سامي".
public enum AssistantPapers {
  /// Whether a paper is one the words of `AssistantCommand.papers` ask about. `type`: its kind as
  /// stored ("residency", "commercial_licence"); `names`: its title and whose it is, as written in
  /// each language. Words that name no kind and nobody ("") ask about every paper.
  public static func fits(_ said: String, type: String, names: [String]) -> Bool {
    let words = SpokenWords.tokens(said)
    let forms = words.map(self.forms)
    let places = self.places(forms)
    let own = names.flatMap { SpokenWords.tokens($0).map(SpokenWords.bare) }
    let sounds = Set(own.map { SpokenWords.sound($0) }.filter { $0.utf8.count >= 2 })
    // Its own word, or the same name in the other language's letters.
    func has(_ index: Int) -> Bool {
      forms[index].contains { form in own.contains { $0 == form || SpokenWords.isNear(form, $0) } }
        || sounds.contains(SpokenWords.sound(words[index]))
    }
    let kinds = places.flatMap { Array($0.range) }
    // "Car insurance", said as two kinds, is the one kind that is both.
    let all = places.reduce(into: Set<String>()) { $0.formUnion($1.types) }
    let both = places.dropFirst().reduce(places.first?.types ?? []) { $0.intersection($1.types) }
    let types = both.isEmpty ? all : both
    if !types.isEmpty, !types.contains(type) {
      // A paper kept as an other document may still be called so: "Shop licence".
      if typed.contains(type) || !kinds.allSatisfy(has) { return false }
    }
    let others = words.indices.filter { index in
      !kinds.contains(index) && !forms[index].contains(where: quiet.contains)
    }
    return others.allSatisfy(has)
  }

  /// A word as it may be written: with "to" on it, or "his", "her", "their" ("اقامته", "جوازها").
  static func forms(_ word: String) -> [String] {
    var forms = SpokenWords.variants(word) + [word]
    guard let letter = word.unicodeScalars.first, letter.value >= 0x0600 else { return forms }
    for whole in SpokenWords.variants(word) {
      for ending in ["هم", "ها", "ه"] where whole.hasSuffix(ending) && whole.count - ending.count >= 3 {
        let stem = String(whole.dropLast(ending.count))
        forms.append(stem)
        // "اقامة" is written "اقامته" with it.
        if stem.hasSuffix("ت") { forms.append(String(stem.dropLast()) + "ه") }
      }
    }
    return forms
  }

  /// The kinds of paper said, and the words that said each. `forms`: each word as it may be written.
  static func places(_ forms: [[String]]) -> [(range: Range<Int>, types: Set<String>)] {
    var found: [(range: Range<Int>, types: Set<String>)] = []
    var start = 0
    while start < forms.count {
      var best: (range: Range<Int>, types: Set<String>)?
      for form in forms[start] {
        for kind in kinds[form] ?? [] where kind.words.count > (best?.range.count ?? 0) {
          guard start + kind.words.count <= forms.count,
            kind.words.indices.dropFirst().allSatisfy({ forms[start + $0].contains(kind.words[$0]) })
          else { continue }
          best = (start..<(start + kind.words.count), kind.types)
        }
      }
      if let best { found.append(best) }
      start = best?.range.upperBound ?? start + 1
    }
    return found
  }

  /// Words that tell no paper from another: "the", "our", "all the employees' papers".
  private static let quiet: Set<String> = AssistantWords.filler.union(AssistantWords.quiet)
    .union(AssistantWords.anyPaper)
    .union(
      AssistantWords.set(
        "shop, store, office, employee, employees, staff, worker, workers, card, "
          + "المحل, المكتب, موظف, موظفين, عامل, عمال, مال"
      ).map(SpokenWords.bare))

  /// The kinds that have a name of their own here.
  private static let typed: Set<String> = kinds.values.reduce(into: []) { all, named in
    for kind in named { all.formUnion(kind.types) }
  }

  /// The names of each kind of paper, by their first word.
  private static let kinds: [String: [(words: [String], types: Set<String>)]] = {
    let licences = ["commercial_licence", "municipality_licence", "fire_licence", "driving_licence"]
    let contracts = ["employment_contract", "lease_contract", "company_contract", "client_contract"]
    let vehicle = ["vehicle_registration", "vehicle_insurance"]
    let named: [(String, [String])] = [
      ("residency, residencies, residence, residence permit, iqama, iqamas, إقامة, إقامات", ["residency"]),
      (
        "civil id, civil ids, civil id card, civil card, البطاقة المدنية, بطاقة مدنية, المدنية, البطاقات المدنية",
        ["civil_id"]
      ),
      ("passport, passports, جواز, جوازات, جواز السفر, جواز سفر, باسبورت", ["passport"]),
      ("work permit, work permits, إذن العمل, إذن عمل, أذونات العمل", ["work_permit"]),
      ("insurance, insurances, تأمين, تأمينات", ["health_insurance", "vehicle_insurance"]),
      ("health insurance, medical insurance, التأمين الصحي, تأمين صحي", ["health_insurance"]),
      (
        "car insurance, vehicle insurance, تأمين السيارة, تأمين المركبة, تأمين سيارة, تأمين السيارات",
        ["vehicle_insurance"]
      ),
      ("licence, license, licences, licenses, رخصة, رخص, ترخيص, تراخيص", licences),
      (
        "trade licence, trade license, commercial licence, commercial license, business licence, business license, "
          + "company licence, company license, الرخصة التجارية, رخصة تجارية, رخصة الشركة",
        ["commercial_licence"]
      ),
      (
        "driving licence, driving license, driver licence, driver license, drivers licence, drivers license, "
          + "driver s licence, driver s license, رخصة القيادة, رخصة قيادة, رخصة السواقة, رخصة سواقة, ليسن",
        ["driving_licence"]
      ),
      ("municipality licence, municipality license, baladiya licence, رخصة البلدية", ["municipality_licence"]),
      ("fire licence, fire license, fire department licence, رخصة الإطفاء", ["fire_licence"]),
      ("commercial registration, cr, السجل التجاري, سجل تجاري", ["commercial_registration"]),
      (
        "vehicle registration, car registration, registration, vehicle book, car book, daftar, "
          + "دفتر, دفتر السيارة, دفتر المركبة",
        ["vehicle_registration"]
      ),
      ("contract, contracts, عقد, عقود", contracts),
      ("lease, lease contract, rent contract, tenancy contract, عقد الإيجار, عقد إيجار", ["lease_contract"]),
      ("employment contract, work contract, عقد العمل, عقد عمل", ["employment_contract"]),
      ("car, cars, vehicle, vehicles, سيارة, سيارات, مركبة, مركبات", vehicle),
      ("tax card, البطاقة الضريبية", ["mof_tax_card"]), ("tax clearance, براءة الذمة الضريبية", ["tax_clearance"]),
      ("kcci, kcci membership, chamber of commerce, غرفة التجارة, عضوية الغرفة", ["kcci_membership"]),
    ]
    var kinds: [String: [(words: [String], types: Set<String>)]] = [:]
    for (names, types) in named {
      for name in names.split(separator: ",") {
        let words = SpokenWords.tokens(String(name)).map(SpokenWords.bare)
        guard let first = words.first else { continue }
        kinds[first, default: []].append((words, Set(types)))
      }
    }
    return kinds
  }()
}

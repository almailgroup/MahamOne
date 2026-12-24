import Foundation

/// Amounts as they are said or typed: "250", "1,250.500", "٢٥٠", "two
/// hundred and fifty", "مئتين وخمسين دينار ونص".
enum AssistantNumbers {
  struct Found: Equatable {
    /// The words it took.
    let range: Range<Int>
    let value: Double
    /// Said with a currency ("250 KD", "٢٥٠ دينار").
    let money: Bool
  }

  static let currency: Set<String> = [
    "kd", "kwd", "kd.", "dinar", "dinars", "دينار", "دنانير", "د.ك", "دك", "دينارا", "كويتي", "kuwaiti",
  ]
  static let fils: Set<String> = ["fils", "fil", "فلس", "فلوس"]

  private static let english: [String: Double] = [
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
    "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
    "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
  ]

  private static let arabic: [String: Double] = {
    let written: [(String, Double)] = [
      ("واحد", 1), ("اثنين", 2), ("اثنان", 2), ("ثلاثة", 3), ("ثلاث", 3), ("اربعة", 4), ("اربع", 4), ("خمسة", 5),
      ("خمس", 5), ("ستة", 6), ("ست", 6), ("سبعة", 7), ("سبع", 7), ("ثمانية", 8), ("ثمان", 8), ("تسعة", 9),
      ("تسع", 9), ("عشرة", 10), ("عشر", 10), ("خمسطعش", 15), ("خمستعش", 15), ("عشرين", 20), ("عشرون", 20),
      ("ثلاثين", 30), ("ثلاثون", 30), ("اربعين", 40), ("اربعون", 40), ("خمسين", 50), ("خمسون", 50), ("ستين", 60),
      ("ستون", 60), ("سبعين", 70), ("سبعون", 70), ("ثمانين", 80), ("ثمانون", 80), ("تسعين", 90), ("تسعون", 90),
      ("مية", 100), ("مئة", 100), ("مائة", 100), ("ميتين", 200), ("مئتين", 200), ("مائتين", 200), ("مئتان", 200),
      ("ثلاثمية", 300), ("ثلاثمئة", 300), ("ثلاثمائة", 300), ("اربعمية", 400), ("اربعمئة", 400), ("اربعمائة", 400),
      ("خمسمية", 500), ("خمسمئة", 500), ("خمسمائة", 500), ("ستمية", 600), ("ستمئة", 600), ("ستمائة", 600),
      ("سبعمية", 700), ("سبعمئة", 700), ("سبعمائة", 700), ("ثمانمية", 800), ("ثمانمئة", 800), ("ثمانمائة", 800),
      ("تسعمية", 900), ("تسعمئة", 900), ("تسعمائة", 900),
    ]
    return Dictionary(written.map { (SearchNormalize.normalize($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
  }()

  private static let hundred: Set<String> = Set(["hundred", "مية", "مئة", "مائة"].map(SearchNormalize.normalize))
  private static let thousand: [String: Double] = Dictionary(
    [("thousand", 1000), ("الف", 1000), ("الاف", 1000), ("million", 1_000_000), ("مليون", 1_000_000)]
      .map { (SearchNormalize.normalize($0.0), $0.1) }, uniquingKeysWith: { a, _ in a })
  private static let twoThousand = SearchNormalize.normalize("الفين")
  private static let half: Set<String> = Set(["half", "نص", "نصف"].map(SearchNormalize.normalize))
  private static let quarter: Set<String> = Set(["quarter", "ربع"].map(SearchNormalize.normalize))

  /// The digits of a sentence kept together: "1,250.500" and "١٬٢٥٠٫٥" before the words are split.
  static func joinDigits(_ text: String) -> String {
    let characters = Array(text)
    var out = ""
    for (index, character) in characters.enumerated() {
      let before = index > 0 && characters[index - 1].isNumber
      if before, character == "٫" {
        out.append(".")
        continue
      }
      if before, character == "," || character == "٬" || character == "،" {
        let after = characters[(index + 1)...].prefix { $0.isNumber }
        if after.count == 3 { continue }
      }
      out.append(character)
    }
    return out
  }

  /// A plain number ("250", "12.5"), or with its currency on it ("250kd").
  static func digits(_ token: String) -> (value: Double, money: Bool)? {
    var text = token
    var money = false
    for unit in ["kwd", "kd"] where text.count > unit.count {
      if text.hasSuffix(unit) {
        text.removeLast(unit.count)
        money = true
      } else if text.hasPrefix(unit) {
        text.removeFirst(unit.count)
        money = true
      }
    }
    guard !text.isEmpty, text.count <= 12, text.utf8.allSatisfy({ ($0 >= 0x30 && $0 <= 0x39) || $0 == 0x2E }),
      let value = Double(text), value.isFinite
    else { return nil }
    return (value, money)
  }

  /// Every amount among the words, in order.
  static func find(_ words: [String]) -> [Found] {
    var found: [Found] = []
    var index = 0
    while index < words.count {
      guard let read = read(words, from: index) else {
        index += 1
        continue
      }
      found.append(read)
      index = read.range.upperBound
    }
    return found
  }

  private static func isAnd(_ word: String) -> Bool { word == "and" || word == "و" }

  /// An Arabic word with "and" written on it ("وخمسين").
  private static func withoutAnd(_ word: String) -> String {
    word.hasPrefix("و") && word.count > 2 && arabic[word] == nil ? String(word.dropFirst()) : word
  }

  /// An Arabic number with "for" written on it ("بخمسمية", "ب٢٥٠").
  private static func withoutBy(_ word: String) -> String {
    guard word.hasPrefix("ب"), word.count > 2 else { return word }
    let rest = String(word.dropFirst())
    return isNumber(rest) || hundred.contains(rest) || thousand[rest] != nil || rest == twoThousand ? rest : word
  }

  private static func read(_ words: [String], from start: Int) -> Found? {
    var index = start
    var total = 0.0
    var part = 0.0
    var any = false
    var money = false
    while index < words.count {
      let word = index == start ? withoutBy(words[index]) : withoutAnd(words[index])
      if let number = digits(word) {
        // Two numbers side by side are two numbers.
        if any && part != 0 { break }
        part += number.value
        money = money || number.money
      } else if let number = english[word] ?? arabic[word], !(hundred.contains(word) && part > 0) {
        part += number
      } else if hundred.contains(word), any {
        part = max(part, 1) * 100
      } else if word == twoThousand {
        total += 2000
      } else if let times = thousand[word], any || times == 1000 {
        total += max(part, 1) * times
        part = 0
      } else if any, isAnd(word), index + 1 < words.count, isNumber(words[index + 1]) {
        index += 1
        continue
      } else {
        break
      }
      any = true
      index += 1
    }
    guard any else { return nil }
    var value = total + part
    // The currency before ("KD 250") or after ("250 dinars and 500 fils").
    if start > 0, currency.contains(words[start - 1]) { money = true }
    while index < words.count, currency.contains(words[index]) {
      money = true
      index += 1
    }
    var next = index
    if next < words.count, isAnd(words[next]) { next += 1 }
    if next < words.count {
      let word = withoutAnd(words[next])
      if half.contains(word) || (word == "a" && next + 1 < words.count && half.contains(words[next + 1])) {
        value += 0.5
        index = next + (word == "a" ? 2 : 1)
      } else if quarter.contains(word) {
        value += 0.25
        index = next + 1
      } else if let small = digits(word)?.value ?? arabic[word], next + 1 < words.count, fils.contains(words[next + 1]) {
        value += small / 1000
        money = true
        index = next + 2
      }
    }
    if index < words.count, fils.contains(words[index]), !money {
      value /= 1000
      money = true
      index += 1
    }
    while index < words.count, currency.contains(words[index]) {
      money = true
      index += 1
    }
    return Found(range: start..<index, value: value, money: money)
  }

  private static func isNumber(_ word: String) -> Bool {
    digits(word) != nil || english[word] != nil || arabic[word] != nil
  }
}

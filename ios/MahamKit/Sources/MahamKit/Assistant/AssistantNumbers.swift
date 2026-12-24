import Foundation

/// Amounts as they are said or typed: "250", "1,250.500", "٢٥٠", "two
/// hundred and fifty", "مئتين وخمسين دينار ونص", "$100".
enum AssistantNumbers {
  /// What an amount was said in.
  enum Unit: Equatable {
    /// Plain "dinar" (or fils): the company's own.
    case dinar
    /// A currency that is known, whatever the company's.
    case code(String)
    /// "Riyal" without its country: it can be told by nobody but the person.
    case unclear
  }

  struct Found: Equatable {
    /// The words it took, its currency included.
    let range: Range<Int>
    let value: Double
    let unit: Unit?
    /// Written in digits, not in words.
    let digits: Bool
    /// Its words make one number: "twelve fifty" may be 12.50 or 1,250.
    let clear: Bool

    /// Said with a currency ("250 KD", "٢٥٠ دينار").
    var money: Bool { unit != nil }
  }

  // MARK: Currencies

  private static func table<Value>(_ written: [(String, Value)]) -> [String: Value] {
    var out: [String: Value] = [:]
    for (words, value) in written {
      for word in words.split(separator: " ") { out[SearchNormalize.normalize(String(word))] = value }
    }
    return out
  }

  /// Written on the amount too ("250kd", "usd100").
  private static let codes: [String: String] = table([
    ("kd kwd k.d د.ك دك", "KWD"), ("usd", "USD"), ("eur", "EUR"), ("gbp", "GBP"), ("sar", "SAR"), ("qar", "QAR"),
    ("omr", "OMR"), ("aed", "AED"), ("bhd", "BHD"), ("jod", "JOD"), ("egp", "EGP"), ("inr", "INR"),
  ])

  private enum Family { case dinar, riyal, dollar, dirham, euro, pound, rupee, lira }

  private static let families: [String: Family] = table([
    ("dinar dinars دينار دنانير دينارا", .dinar), ("riyal riyals rial rials ريال ريالات", .riyal),
    ("dollar dollars دولار دولارات", .dollar), ("dirham dirhams درهم دراهم", .dirham),
    ("euro euros يورو", .euro), ("pound pounds جنيه جنيهات باوند", .pound), ("rupee rupees روبية روبيات", .rupee),
    ("lira ليرة ليرات", .lira),
  ])

  /// A currency's country, said before it in English and after it in Arabic.
  private static let countries: [String: [Family: String]] = table([
    ("kuwaiti كويتي كويتية", [.dinar: "KWD"]), ("bahraini بحريني", [.dinar: "BHD"]),
    ("jordanian اردني", [.dinar: "JOD"]), ("iraqi عراقي", [.dinar: "IQD"]), ("tunisian تونسي", [.dinar: "TND"]),
    ("libyan ليبي", [.dinar: "LYD"]), ("algerian جزائري", [.dinar: "DZD"]), ("saudi سعودي", [.riyal: "SAR"]),
    ("qatari قطري", [.riyal: "QAR"]), ("omani عماني", [.riyal: "OMR"]), ("yemeni يمني", [.riyal: "YER"]),
    ("emirati uae اماراتي", [.dirham: "AED"]), ("moroccan مغربي", [.dirham: "MAD"]),
    ("us american امريكي", [.dollar: "USD"]), ("canadian كندي", [.dollar: "CAD"]),
    ("australian استرالي", [.dollar: "AUD"]), ("british sterling استرليني بريطاني", [.pound: "GBP"]),
    ("egyptian مصري", [.pound: "EGP"]), ("indian هندي هندية", [.rupee: "INR"]),
    ("pakistani باكستاني باكستانية", [.rupee: "PKR"]), ("turkish تركي تركية", [.lira: "TRY"]),
    ("lebanese لبناني لبنانية", [.lira: "LBP", .pound: "LBP"]),
  ])

  private static let kuwaiti: Set<String> = Set(["kuwaiti", "كويتي"].map(SearchNormalize.normalize))
  private static let fils: Set<String> = ["fils", "fil", "فلس"]

  /// Whether a word is about the money, not about a name or what it is for.
  static func isCurrency(_ word: String) -> Bool {
    codes[word] != nil || families[word] != nil || kuwaiti.contains(word) || fils.contains(word)
  }

  private static func plain(_ family: Family) -> Unit {
    switch family {
    case .dinar: .dinar
    case .dollar: .code("USD")
    case .dirham: .code("AED")
    case .euro: .code("EUR")
    // Of several countries.
    case .riyal, .pound, .rupee, .lira: .unclear
    }
  }

  /// The currency said from a word on, and how many words it takes.
  private static func unit(_ words: [String], at index: Int) -> (unit: Unit, count: Int)? {
    guard words.indices.contains(index) else { return nil }
    let word = words[index]
    let next = index + 1 < words.count ? words[index + 1] : ""
    if let code = codes[word] {
      // "100 د.ك كويتي"
      return (.code(code), kuwaiti.contains(next) && code == "KWD" ? 2 : 1)
    }
    if let family = families[word] {
      if let code = countries[next]?[family] { return (.code(code), 2) }
      return (plain(family), 1)
    }
    if let family = families[next], let code = countries[word]?[family] { return (.code(code), 2) }
    if kuwaiti.contains(word) {
      // "100 Kuwaiti" is money, "3 Kuwaiti employees" are not.
      let ends = ["", "for", "from", "to", "by", "in", "on", "and"].contains(next)
      if ends || word != "kuwaiti" { return (.code("KWD"), 1) }
    }
    return nil
  }

  // MARK: Words

  private static let english: [String: Double] = [
    "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
    "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
    "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50,
    "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90,
  ]

  private static let arabic: [String: Double] = table([
    ("واحد", 1), ("اثنين اثنان", 2), ("ثلاثة ثلاث", 3), ("اربعة اربع", 4), ("خمسة خمس", 5), ("ستة ست", 6),
    ("سبعة سبع", 7), ("ثمانية ثمان ثمنية", 8), ("تسعة تسع", 9), ("عشرة عشر", 10), ("احدعش حدعش", 11),
    ("اثنعش اطنعش", 12), ("ثلاثطعش ثلطعش", 13), ("اربعطعش", 14), ("خمسطعش خمستعش", 15), ("ستطعش سطعش", 16),
    ("سبعطعش", 17), ("ثمنطعش ثمانطعش", 18), ("تسعطعش", 19), ("عشرين عشرون", 20), ("ثلاثين ثلاثون", 30),
    ("اربعين اربعون", 40), ("خمسين خمسون", 50), ("ستين ستون", 60), ("سبعين سبعون", 70), ("ثمانين ثمانون", 80),
    ("تسعين تسعون", 90), ("مية مئة مائة", 100), ("ميتين مئتين مائتين مئتان", 200),
    ("ثلاثمية ثلاثمئة ثلاثمائة", 300), ("اربعمية اربعمئة اربعمائة", 400), ("خمسمية خمسمئة خمسمائة", 500),
    ("ستمية ستمئة ستمائة", 600), ("سبعمية سبعمئة سبعمائة", 700), ("ثمانمية ثمنمية ثمانمئة ثمانمائة", 800),
    ("تسعمية تسعمئة تسعمائة", 900),
  ])

  private static let hundred: Set<String> = Set(["hundred", "مية", "مئة", "مائة"].map(SearchNormalize.normalize))
  private static let thousand: [String: Double] = table([
    ("thousand الف الاف", 1000), ("million مليون", 1_000_000),
  ])
  private static let twoThousand = SearchNormalize.normalize("الفين")
  private static let twoDinars: Set<String> = ["دينارين", "ديناران"]
  private static let parts: [String: Double] = table([("half نص نصف", 0.5), ("quarter ربع", 0.25)])

  /// The digits of a sentence kept together, before its words are split: "1,250.500" and
  /// "١٬٢٥٠٫٥"; a comma before one or two digits is a decimal one ("12,5"). "$" is said as a word.
  static func joinDigits(_ text: String) -> String {
    let characters = Array(text)
    var out = ""
    for (index, character) in characters.enumerated() {
      switch character {
      case "$": out.append(" usd ")
      case "€": out.append(" eur ")
      case "£": out.append(" gbp ")
      case "%", "٪": out.append(" \(character) ")
      case "٫" where index > 0 && characters[index - 1].isNumber: out.append(".")
      case ",", "٬", "،":
        let after = characters[(index + 1)...].prefix { $0.isNumber }.count
        guard index > 0, characters[index - 1].isNumber, (1...3).contains(after) else {
          out.append(character)
          continue
        }
        if after < 3 { out.append(".") }
      default: out.append(character)
      }
    }
    return out
  }

  /// A plain number ("250", "12.5", "5k"), or with its currency on it ("250kd", "usd100").
  static func digits(_ token: String) -> (value: Double, unit: Unit?)? {
    func isDigit(_ character: Character) -> Bool { character.isASCII && (character.isNumber || character == ".") }
    guard token.contains(where: { $0.isASCII && $0.isNumber }) else { return nil }
    var number = Substring(token)
    var on = Substring()
    if let first = token.first, isDigit(first) {
      number = token.prefix(while: isDigit)
      on = token[number.endIndex...]
    } else if let start = token.firstIndex(where: isDigit) {
      on = token[..<start]
      number = token[start...]
      guard codes[String(on)] != nil else { return nil }
    }
    guard number.count <= 12, number.allSatisfy(isDigit), let value = Double(number), value.isFinite else { return nil }
    if on.isEmpty { return (value, nil) }
    if on == "k" { return (value * 1000, nil) }
    if let code = codes[String(on)] { return (value, .code(code)) }
    if let family = families[String(on)] { return (value, plain(family)) }
    return nil
  }

  // MARK: Reading

  /// Every amount among the words, in order.
  static func find(_ words: [String]) -> [Found] {
    var found: [Found] = []
    var index = 0
    while index < words.count {
      guard let read = read(words, from: index, after: found.last?.range.upperBound ?? 0) else {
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
    guard word.hasPrefix("ب"), word.count > 1 else { return word }
    let rest = String(word.dropFirst())
    return isNumber(rest) || rest == twoThousand ? rest : word
  }

  private static func isNumber(_ word: String) -> Bool {
    digits(word) != nil || english[word] != nil || arabic[word] != nil || hundred.contains(word)
      || thousand[word] != nil
  }

  /// A number, without its currency.
  private struct Count {
    var value = 0.0
    var end = 0
    var digits = false
    var clear = true
    var unit: Unit?
    /// What a half after it is a half of: a thousand after "الف".
    var scale = 1.0
  }

  private static func count(_ words: [String], from start: Int) -> Count? {
    var count = Count()
    var index = start
    /// The thousands so far, and what is added up below them.
    var total = 0.0
    var part = 0.0
    var any = false
    while index < words.count {
      let word = index == start ? withoutBy(words[index]) : withoutAnd(words[index])
      if let number = digits(word) {
        // Two numbers side by side are two numbers; "2 thousand 350" is one.
        let adds = part == 0 ? total > 0 : number.value < 100 && hundred.contains(words[index - 1])
        if any, !adds { break }
        part += number.value
        count.unit = number.unit
        count.digits = true
        count.scale = 1
        index += 1
        // "Received 1 200 KD": the thousands written apart. "Invoice 215 300 KD" has a number and a price.
        if !any, number.unit == nil, word.count <= 3, !word.hasPrefix("0"), number.value >= 1,
          start > 0, paying.contains(words[start - 1]), index < words.count, words[index].count == 3,
          words[index].allSatisfy({ $0.isASCII && $0.isNumber }), let below = Double(words[index]),
          unit(words, at: index + 1) != nil
        {
          part = part * 1000 + below
          index += 1
        }
        any = true
        if number.unit != nil { break }
        continue
      }
      if hundred.contains(word), any, part > 0 || total == 0 {
        if part >= 100 { count.clear = false }
        part = max(part, 1) * 100
        count.scale = 1
      } else if let number = english[word] ?? arabic[word] ?? (word == "hundred" ? 100 : nil)
        // "الف ومتين": alone it is "strong".
        ?? (word == "متين" && total > 0 ? 200 : nil)
      {
        let below = part.truncatingRemainder(dividingBy: 100)
        if number >= 100 || below == 0 {
          if number >= 100, part > 0 { count.clear = false }
          part += number
        } else if below < 10, number >= 10, number < 100, english[word] != nil, english[words[index - 1]] != nil,
          part < 10
        {
          // "Two fifty", "one twenty five": the hundreds are left out in English.
          part = part * 100 + number
        } else {
          // "Twenty five", "خمسة وعشرين", "خمسة عشر"; "twelve fifty" is no one number.
          let small = min(below, number)
          let large = max(below, number)
          let adds = small < 10 && large >= 10 && large.truncatingRemainder(dividingBy: 10) == 0
          if !adds || count.digits || (english[word] != nil && number >= 10) { count.clear = false }
          part += number
        }
        count.scale = 1
      } else if word == twoThousand {
        total += 2000
        count.scale = 1000
      } else if let times = thousand[word], any || times == 1000 {
        total += max(part, 1) * times
        part = 0
        count.scale = times
      } else if any, isAnd(word), index + 1 < words.count, isNumber(words[index + 1]) {
        index += 1
        continue
      } else if any, points.contains(word), let after = fraction(words, from: index + 1) {
        // "Twelve point five", "12 point 5", "٣ فاصلة ٧٥": said as it is read.
        part += after.value
        index = after.end
        // "Two point five thousand."
        if index < words.count, let times = thousand[words[index]] {
          total += part * times
          part = 0
          index += 1
        }
        break
      } else {
        break
      }
      any = true
      index += 1
    }
    guard any else { return nil }
    count.value = total + part
    count.end = index
    return count
  }

  private static let points: Set<String> = Set(["point", "فاصلة", "فاصله"].map(SearchNormalize.normalize))

  /// The digits said after "point": "five", "7 5", "75".
  private static func fraction(_ words: [String], from start: Int) -> (value: Double, end: Int)? {
    var written = ""
    var index = start
    while index < words.count, written.count < 3 {
      let word = words[index]
      if word.allSatisfy({ $0.isASCII && $0.isNumber }), !word.isEmpty, written.isEmpty || word.count == 1 {
        written += word
      } else if let digit = english[word] ?? arabic[word] ?? (word == "oh" ? 0 : nil), digit < 10,
        digit == digit.rounded()
      {
        written += String(Int(digit))
      } else {
        break
      }
      index += 1
    }
    guard !written.isEmpty, written.count <= 3, let value = Double("0." + written) else { return nil }
    return (value, index)
  }

  private static func read(_ words: [String], from start: Int, after floor: Int) -> Found? {
    guard var count = count(words, from: start) ?? small(words, from: start) else { return nil }
    var index = count.end
    var unit = count.unit
    // "And a half" of what was said last, before the currency or after it.
    func addPart() {
      var next = index
      guard next < words.count else { return }
      let less = words[next] == "الا"
      let joined = less || isAnd(words[next])
      if joined { next += 1 }
      if next < words.count, words[next] == "a" { next += 1 }
      guard next < words.count else { return }
      let word = withoutAnd(words[next])
      guard joined || word != words[next], let part = parts[word] else { return }
      count.value += (less ? -part : part) * count.scale
      index = next + 1
      // "Two and a half thousand."
      if index < words.count, let times = thousand[words[index]], count.scale == 1 {
        count.value *= times
        index += 1
      }
      count.scale = 0
    }
    func takeUnit() {
      guard let said = Self.unit(words, at: index) else { return }
      if unit == nil { unit = said.unit }
      index += said.count
    }
    if unit == nil {
      addPart()
      takeUnit()
    }
    if unit != nil, count.scale != 0 {
      count.scale = 1
      addPart()
      takeUnit()
    }
    if index < words.count, fils.contains(words[index]), unit == nil {
      count.value /= 1000
      unit = .dinar
      index += 1
    } else if unit != nil {
      // "5 dinars and 250 fils"
      let next = index < words.count && isAnd(words[index]) ? index + 1 : index
      if next < words.count {
        var after = words
        after[next] = withoutAnd(words[next])
        if let small = self.count(after, from: next), small.end < words.count, fils.contains(words[small.end]) {
          count.value += small.value / 1000
          index = small.end + 1
        } else if let small = self.count(after, from: next), after[next] != words[next], !small.digits,
          (100..<1000).contains(small.value), Self.unit(words, at: small.end) == nil
        {
          // "خمسة دنانير وميتين": the fils are understood.
          count.value += small.value / 1000
          index = small.end
        } else if next == index, unit == .dinar || unit == .code("KWD"), count.value == count.value.rounded(),
          words[next].count == 3, words[next].allSatisfy({ $0.isASCII && $0.isNumber }),
          next + 1 == words.count || afterFils.contains(words[next + 1])
        {
          // "3 KD 750 for lunch": "three dinars seven fifty", as it is written down.
          count.value += (Double(words[next]) ?? 0) / 1000
          index = next + 1
        }
      }
    }
    var from = start
    if unit == nil {
      // The currency before the amount ("KD 250", "دينار كويتي ٢٥٠"), when it is not the last one's.
      for length in [2, 1] where from == start && start - length >= floor {
        guard let said = Self.unit(words, at: start - length), said.count == length else { continue }
        unit = said.unit
        from = start - length
      }
    }
    return Found(range: from..<index, value: count.value, unit: unit, digits: count.digits, clear: count.clear)
  }

  /// After fils said without their name: anything else may be counted by the number ("300 KD 150 chairs").
  private static let afterFils: Set<String> = Set(
    ["for", "from", "to", "by", "in", "on", "at", "with", "cash", "عن", "من", "حق", "مقابل", "كاش", "نقدا"]
      .map(SearchNormalize.normalize))

  /// Less than any number said: "نص دينار", "دينارين".
  private static func small(_ words: [String], from start: Int) -> Count? {
    var count = Count()
    if twoDinars.contains(words[start]) {
      count.value = 2
      count.unit = .dinar
      count.end = start + 1
      return count
    }
    // "دينار ونص", "a dinar and a half": one, and the part said after it.
    if let said = unit(words, at: start), said.unit == .dinar || said.unit == .code("KWD"),
      isPart(words, at: start + said.count)
    {
      count.value = 1
      count.unit = said.unit
      count.end = start + said.count
      return count
    }
    // "Paid point five KD": less than one, when money is said after it. "Pay Point" is a name.
    if points.contains(words[start]), start == 0 || beforePoint.contains(words[start - 1]),
      let after = fraction(words, from: start + 1), unit(words, at: after.end) != nil
    {
      count.value = after.value
      count.end = after.end
      return count
    }
    guard let part = parts[words[start]] else { return nil }
    // "Half a dinar", "quarter of a dinar".
    var next = start + 1
    if ["half", "quarter"].contains(words[start]) {
      if next < words.count, words[next] == "of" { next += 1 }
      guard next < words.count, words[next] == "a" else { return nil }
      next += 1
    }
    guard let said = unit(words, at: next), said.unit == .dinar || said.unit == .code("KWD") else { return nil }
    count.value = part
    count.end = next
    count.scale = 0
    return count
  }

  /// Said right before the money that moved.
  private static let paying: Set<String> = Set(
    ["paid", "spent", "received", "got", "دفعت", "دفعنا", "صرفت", "استلمت", "استلمنا", "دفع", "دفعوا"]
      .map(SearchNormalize.normalize))

  /// What an amount follows: after anything else "point" is a word like any other.
  private static let beforePoint: Set<String> = Set(
    ["paid", "spent", "received", "got", "cost", "costs", "expense", "of", "for", "is", "was", "only", "just",
     "دفعت", "صرفت", "استلمت", "مصروف"].map(SearchNormalize.normalize))

  /// "…and a half", "…ونص", "…الا ربع" stand here.
  private static func isPart(_ words: [String], at index: Int) -> Bool {
    guard index < words.count else { return false }
    var next = index
    let joined = words[next] == "الا" || isAnd(words[next])
    if joined { next += 1 }
    if next < words.count, words[next] == "a" { next += 1 }
    guard next < words.count else { return false }
    let word = withoutAnd(words[next])
    return (joined || word != words[next]) && parts[word] != nil
  }
}

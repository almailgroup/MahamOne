import Foundation
import Testing

@testable import MahamKit

/// The auditor pack's ZIP, written as the web's `createZip` writes it.
struct ZipTests {
  @Test func crcOfTheCheckString() {
    #expect(Zip.crc32(Data("123456789".utf8)) == 0xCBF4_3926)
    #expect(Zip.crc32(Data()) == 0)
  }

  @Test func storedEntriesReadBack() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = Date(timeIntervalSince1970: 1_798_761_600)  // 2027-01-01 00:00 UTC
    let files = [
      Zip.Entry(name: "trial-balance.csv", data: Data("\u{FEFF}Code,Description\r\n1000,النقد".utf8)),
      Zip.Entry(name: "chart-of-accounts.csv", data: Data("a,b".utf8)),
    ]
    let zip = Zip.create(files, date: date, calendar: calendar)
    let bytes = [UInt8](zip)
    func u16(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 }
    func u32(_ at: Int) -> Int { u16(at) | u16(at + 2) << 16 }
    // The end of the central directory names both entries and where the directory starts.
    let end = bytes.count - 22
    #expect(u32(end) == 0x0605_4B50)
    #expect(u16(end + 8) == 2)
    let directory = u32(end + 16)
    #expect(u32(end + 12) == end - directory)
    // Each central header points at its local header, which holds the data as given.
    var at = directory
    for file in files {
      #expect(u32(at) == 0x0201_4B50)
      let nameLength = u16(at + 28)
      let name = String(decoding: bytes[(at + 46)..<(at + 46 + nameLength)], as: UTF8.self)
      #expect(name == file.name)
      let local = u32(at + 42)
      #expect(u32(local) == 0x0403_4B50)
      #expect(u16(local + 8) == 0)
      #expect(u32(local + 14) == Int(Zip.crc32(file.data)))
      let size = u32(local + 18)
      let start = local + 30 + u16(local + 26)
      #expect(Data(bytes[start..<(start + size)]) == file.data)
      // 2027-01-01: year 47 since 1980, month 1, day 1; midnight.
      #expect(u16(local + 12) == (47 << 9) | (1 << 5) | 1)
      #expect(u16(local + 10) == 0)
      at += 46 + nameLength
    }
  }
}

/// The pack's file name (`fileSlug`).
struct FileSlugTests {
  @Test func slugs() {
    #expect(FileNames.slug("Acme Trading Co.") == "acme-trading-co")
    #expect(FileNames.slug("  --Gulf  Guards--  ") == "gulf-guards")
    #expect(FileNames.slug("شركة") == "")
    #expect(FileNames.slug("A&B 2026") == "a-b-2026")
  }
}

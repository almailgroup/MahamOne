import Foundation

/// A ZIP file of stored (uncompressed) entries, as the web's
/// `createZip` (src/apps/books/features/reports/zip.ts) writes the auditor
/// pack: UTF-8 names, CRC-32, one central directory.
public enum Zip {
  public struct Entry: Sendable {
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
      self.name = name
      self.data = data
    }
  }

  private static let table: [UInt32] = (0..<256).map { n -> UInt32 in
    var c = UInt32(n)
    for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    return c
  }

  /// `crc32(data)`.
  public static func crc32(_ data: Data) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in data { crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8) }
    return crc ^ 0xFFFF_FFFF
  }

  /// `dosDateTime(date)`: the time and date as a ZIP keeps them, in `calendar`'s time zone.
  static func dosDateTime(_ date: Date, calendar: Calendar) -> (time: UInt16, date: UInt16) {
    let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
    let year = max(1980, c.year ?? 1980)
    let time = ((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | ((c.second ?? 0) / 2)
    let day = ((year - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1)
    return (UInt16(truncatingIfNeeded: time), UInt16(truncatingIfNeeded: day))
  }

  /// `createZip(entries)`: every entry stored, dated `date`.
  public static func create(_ entries: [Entry], date: Date = Date(), calendar: Calendar = .current) -> Data {
    let stamp = dosDateTime(date, calendar: calendar)
    var locals = Data()
    var centrals = Data()
    for entry in entries {
      let name = Data(entry.name.utf8)
      let crc = crc32(entry.data)
      let size = UInt32(truncatingIfNeeded: entry.data.count)
      let offset = UInt32(truncatingIfNeeded: locals.count)

      var local = Data()
      local.le32(0x0403_4B50)  // local file header
      local.le16(20)  // version needed
      local.le16(0x0800)  // UTF-8 names
      local.le16(0)  // stored
      local.le16(stamp.time)
      local.le16(stamp.date)
      local.le32(crc)
      local.le32(size)
      local.le32(size)
      local.le16(UInt16(truncatingIfNeeded: name.count))
      local.le16(0)
      local.append(name)
      local.append(entry.data)
      locals.append(local)

      var central = Data()
      central.le32(0x0201_4B50)  // central directory header
      central.le16(20)  // made by
      central.le16(20)  // version needed
      central.le16(0x0800)
      central.le16(0)
      central.le16(stamp.time)
      central.le16(stamp.date)
      central.le32(crc)
      central.le32(size)
      central.le32(size)
      central.le16(UInt16(truncatingIfNeeded: name.count))
      central.le16(0)  // extra field
      central.le16(0)  // comment
      central.le16(0)  // disk
      central.le16(0)  // internal attributes
      central.le32(0)  // external attributes
      central.le32(offset)  // where the local header starts
      central.append(name)
      centrals.append(central)
    }
    var end = Data()
    end.le32(0x0605_4B50)  // end of central directory
    end.le16(0)
    end.le16(0)
    end.le16(UInt16(truncatingIfNeeded: entries.count))
    end.le16(UInt16(truncatingIfNeeded: entries.count))
    end.le32(UInt32(truncatingIfNeeded: centrals.count))
    end.le32(UInt32(truncatingIfNeeded: locals.count))
    end.le16(0)
    return locals + centrals + end
  }
}

extension Data {
  fileprivate mutating func le16(_ value: UInt16) {
    append(UInt8(value & 0xFF))
    append(UInt8(value >> 8))
  }

  fileprivate mutating func le32(_ value: UInt32) {
    for shift in stride(from: 0, to: 32, by: 8) { append(UInt8((value >> UInt32(shift)) & 0xFF)) }
  }
}

import Foundation

/// Attachment content in the cloud (src/cloud/files.ts, the Storage calls of
/// src/cloud/supabase-api.ts): receipts and scans are kept as data URLs on
/// the device and as files in Storage, at {companyId}/{attachmentId} in the
/// `company-files` bucket; the record in the cloud carries only its path and
/// a SHA-256 of the content.
public enum CloudFiles {
  /// `FILES_BUCKET`.
  public static let bucket = "company-files"

  /// `filePath(companyId, attachmentId)`.
  public static func path(companyId: String, attachmentId: String) -> String { "\(companyId)/\(attachmentId)" }

  /// `contentHash(blob)`: SHA-256 of the content, as hex.
  public static func contentHash(_ data: Data) -> String {
    SHA256Digest.hash(data).map { String(format: "%02x", $0) }.joined()
  }

  /// `dataUrlToBlob(dataUrl)`: the content and its type.
  public static func decode(dataURL: String) -> (data: Data, type: String)? {
    guard let comma = dataURL.firstIndex(of: ",") else { return nil }
    let header = String(dataURL[..<comma])
    let body = String(dataURL[dataURL.index(after: comma)...])
    var type = "application/octet-stream"
    if header.hasPrefix("data:") {
      let rest = header.dropFirst(5)
      let end = rest.firstIndex { $0 == ";" || $0 == "," } ?? rest.endIndex
      if end > rest.startIndex { type = String(rest[..<end]) }
    }
    if header.contains(";base64") {
      guard let data = Data(base64Encoded: body, options: .ignoreUnknownCharacters) else { return nil }
      return (data, type)
    }
    return (Data((body.removingPercentEncoding ?? body).utf8), type)
  }

  /// `blobToDataUrl(blob, type)`.
  public static func dataURL(_ data: Data, type: String) -> String {
    "data:\(type.isEmpty ? "application/octet-stream" : type);base64,\(data.base64EncodedString())"
  }

  /// `uploadContent`: the attachment's content in Storage unless that exact
  /// content is already there; where it is, or nil when this device doesn't
  /// have the content.
  public static func uploadContent(
    companyId: String, attachment: JSONValue, upload: (String, Data, String) async throws -> Void
  ) async throws -> (storagePath: String, contentHash: String)? {
    guard let dataURL = attachment["dataUrl"]?.string, !dataURL.isEmpty, let id = attachment["id"]?.string,
      let content = decode(dataURL: dataURL)
    else { return nil }
    let hash = contentHash(content.data)
    let path = path(companyId: companyId, attachmentId: id)
    if attachment["storagePath"]?.string != path || attachment["contentHash"]?.string != hash {
      // The same path: a new version replaces the old file.
      let given = attachment["type"]?.string ?? ""
      try await upload(path, content.data, given.isEmpty ? content.type : given)
    }
    return (path, hash)
  }

  /// `storageCloudError`: what Storage answered, as the sync's error codes.
  public static func error(status: Int, message: String) -> CloudError {
    let lower = message.lowercased()
    if status == 401 || lower.contains("jwt") || lower.contains("token is expired") || lower.contains("not authenticated")
      || lower.contains("invalid token")
    {
      return CloudError(.auth, message)
    }
    if status == 403 || lower.contains("row-level security") || lower.contains("access denied")
      || lower.contains("unauthorized")
    {
      return CloudError(.permission, message)
    }
    if status == 413 || lower.contains("too large") || lower.contains("exceeded the maximum") {
      return CloudError(.tooLarge, message)
    }
    if status == 429 || status >= 500 { return CloudError(.server, message) }
    return CloudError(.invalid, message)
  }

  /// Storage's message in its answer (`{ "message": … }`), or the body.
  static func message(_ data: Data) -> String {
    if let value = try? JSONValue.parse(data), let text = value["message"]?.string ?? value["error"]?.string {
      return text
    }
    return String(decoding: data.prefix(300), as: UTF8.self)
  }
}

/// Uploads attachment content for the sync engine (`config.uploader`), and
/// downloads it when a file is opened, as the signed-in person.
public struct StorageFiles: AttachmentUploader, Sendable {
  private let db: DatabaseClient
  /// The account this speaks for, when it is tied to one (see `init`).
  private let account: String?

  /// `account`: the account whose copy this serves (a sync engine's): a
  /// request made for it is refused (`auth`) once the device's session is
  /// someone else's or gone, as `SupabaseCloudAPI` refuses it.
  public init(db: DatabaseClient, account: String? = nil) {
    self.db = db
    self.account = account
  }

  /// Refuses a request once the device's session is no longer this account's.
  private func checkAccount() async throws {
    guard let account else { return }
    guard await db.auth.currentSession?.user.id == account else {
      throw CloudError(.auth, "This device is signed in with another account, or with none.")
    }
  }

  /// One request to Storage, for this account only.
  private func storage(
    method: String, path: String, body: Data? = nil, headers: [String: String] = [:]
  ) async throws -> (status: Int, data: Data) {
    try await checkAccount()
    return try await db.storage(method: method, path: path, body: body, headers: headers)
  }

  public func upload(companyId: String, attachment: JSONValue) async throws -> (
    storagePath: String, contentHash: String
  )? {
    try await CloudFiles.uploadContent(companyId: companyId, attachment: attachment) { path, data, type in
      try await put(path, data, type)
    }
  }

  /// `files().upload(path, data, { contentType, upsert: true })`.
  public func put(_ path: String, _ data: Data, _ contentType: String) async throws {
    let answer: (status: Int, data: Data)
    do {
      answer = try await storage(
        method: "POST", path: "object/\(CloudFiles.bucket)/\(path)", body: data,
        headers: ["Content-Type": contentType, "x-upsert": "true", "cache-control": "max-age=3600"])
    } catch {
      throw CloudError.from(error)
    }
    guard (200..<300).contains(answer.status) else {
      throw CloudFiles.error(status: answer.status, message: CloudFiles.message(answer.data))
    }
  }

  /// `files().download(path)`.
  public func download(_ path: String) async throws -> Data {
    let answer: (status: Int, data: Data)
    do {
      answer = try await storage(method: "GET", path: "object/authenticated/\(CloudFiles.bucket)/\(path)")
    } catch {
      throw CloudError.from(error)
    }
    guard (200..<300).contains(answer.status) else {
      throw CloudFiles.error(status: answer.status, message: CloudFiles.message(answer.data))
    }
    return answer.data
  }

  /// `listFiles(companyId)`: every file kept for the company, 1000 at a time.
  public func list(companyId: String) async throws -> [String] {
    var found: [String] = []
    var offset = 0
    while true {
      let body: JSONValue = .object([
        "prefix": .string(companyId), "limit": .number(1000), "offset": .number(Double(offset)),
        "sortBy": .object(["column": .string("name"), "order": .string("asc")]),
      ])
      let answer: (status: Int, data: Data)
      do {
        answer = try await storage(
          method: "POST", path: "object/list/\(CloudFiles.bucket)", body: try body.data(),
          headers: ["Content-Type": "application/json"])
      } catch {
        throw CloudError.from(error)
      }
      guard (200..<300).contains(answer.status) else {
        throw CloudFiles.error(status: answer.status, message: CloudFiles.message(answer.data))
      }
      let rows = (try? JSONValue.parse(answer.data))?.array ?? []
      for row in rows {
        // Folders come back without an id.
        guard let id = row["id"], id != .null, let name = row["name"]?.string else { continue }
        _ = id
        found.append("\(companyId)/\(name)")
      }
      if rows.count < 1000 { return found }
      offset += 1000
    }
  }

  /// `removeFiles(paths)`, 100 at a time.
  public func remove(_ paths: [String]) async throws {
    var start = 0
    while start < paths.count {
      let batch = Array(paths[start..<min(start + 100, paths.count)])
      let body: JSONValue = .object(["prefixes": .array(batch.map(JSONValue.string))])
      let answer: (status: Int, data: Data)
      do {
        answer = try await storage(
          method: "DELETE", path: "object/\(CloudFiles.bucket)", body: try body.data(),
          headers: ["Content-Type": "application/json"])
      } catch {
        throw CloudError.from(error)
      }
      guard (200..<300).contains(answer.status) else {
        throw CloudFiles.error(status: answer.status, message: CloudFiles.message(answer.data))
      }
      start += 100
    }
  }
}

/// The sync engine's file removals (`SyncConfiguration.files`), as the
/// signed-in person.
extension StorageFiles: FileRemover {
  /// `removeFiles(paths)`, 100 at a time: Storage answers with the objects
  /// it removed; what its rules hide is skipped.
  public func removeFiles(_ paths: [String]) async throws -> [String] {
    var removed: [String] = []
    var start = 0
    while start < paths.count {
      let batch = Array(paths[start..<min(start + 100, paths.count)])
      let body: JSONValue = .object(["prefixes": .array(batch.map(JSONValue.string))])
      let answer: (status: Int, data: Data)
      do {
        answer = try await storage(
          method: "DELETE", path: "object/\(CloudFiles.bucket)", body: try body.data(),
          headers: ["Content-Type": "application/json"])
      } catch {
        throw CloudError.from(error)
      }
      guard (200..<300).contains(answer.status) else {
        throw CloudFiles.error(status: answer.status, message: CloudFiles.message(answer.data))
      }
      removed += CloudFiles.removedPaths(answer.data, batch: batch)
      start += 100
    }
    return removed
  }

  /// `storedFiles(companyId, paths)` (stored_files): nil on a server without it.
  public func storedFiles(company: String, paths: [String]) async throws -> [String]? {
    if paths.isEmpty { return [] }
    let body = SyncJSON.data(.object(["p_company": .string(company), "p_names": .array(paths.map(JSONValue.string))]))
    try await checkAccount()
    let data: Data
    do {
      data = try await db.rpcData("stored_files", schema: .maham, body: body, timeout: 120)
    } catch let error as MahamError {
      if case .server(let status, let code, _) = error, status == 404 || code == "PGRST202" { return nil }
      throw CloudError.from(error)
    } catch {
      throw CloudError.from(error)
    }
    guard !data.isEmpty, let value = try? SyncJSON.parse(data) else { return [] }
    return (value.array ?? []).map { item in
      if case .string(let text) = item { return text }
      return SyncJSON.string(item)
    }
  }

  /// `listFiles(companyId)`: every file kept for the company, with when it was made.
  public func listFiles(company: String) async throws -> [StoredFile] {
    var found: [StoredFile] = []
    var offset = 0
    while true {
      let body: JSONValue = .object([
        "prefix": .string(company), "limit": .number(1000), "offset": .number(Double(offset)),
        "sortBy": .object(["column": .string("name"), "order": .string("asc")]),
      ])
      let answer: (status: Int, data: Data)
      do {
        answer = try await storage(
          method: "POST", path: "object/list/\(CloudFiles.bucket)", body: try body.data(),
          headers: ["Content-Type": "application/json"])
      } catch {
        throw CloudError.from(error)
      }
      guard (200..<300).contains(answer.status) else {
        throw CloudFiles.error(status: answer.status, message: CloudFiles.message(answer.data))
      }
      let rows = (try? JSONValue.parse(answer.data))?.array ?? []
      for row in rows {
        // Folders come back without an id.
        guard let id = row["id"], id != .null, let name = row["name"]?.string else { continue }
        found.append(StoredFile(path: "\(company)/\(name)", createdAt: row["created_at"]?.string))
      }
      if rows.count < 1000 { return found }
      offset += 1000
    }
  }
}

extension CloudFiles {
  /// The paths of `batch` Storage says it removed (each object by its name:
  /// the whole path, or its last part).
  static func removedPaths(_ answer: Data, batch: [String]) -> [String] {
    let items = (try? JSONValue.parse(answer))?.array ?? []
    return items.compactMap { item -> String? in
      let name = item["name"]?.string ?? ""
      if batch.contains(name) { return name }
      return batch.first { $0.hasSuffix("/\(name)") }
    }
  }
}

/// SHA-256 (FIPS 180-4), in Swift so that it runs wherever MahamKit does.
enum SHA256Digest {
  private static let k: [UInt32] = [
    0x428a_2f98, 0x7137_4491, 0xb5c0_fbcf, 0xe9b5_dba5, 0x3956_c25b, 0x59f1_11f1, 0x923f_82a4, 0xab1c_5ed5,
    0xd807_aa98, 0x1283_5b01, 0x2431_85be, 0x550c_7dc3, 0x72be_5d74, 0x80de_b1fe, 0x9bdc_06a7, 0xc19b_f174,
    0xe49b_69c1, 0xefbe_4786, 0x0fc1_9dc6, 0x240c_a1cc, 0x2de9_2c6f, 0x4a74_84aa, 0x5cb0_a9dc, 0x76f9_88da,
    0x983e_5152, 0xa831_c66d, 0xb003_27c8, 0xbf59_7fc7, 0xc6e0_0bf3, 0xd5a7_9147, 0x06ca_6351, 0x1429_2967,
    0x27b7_0a85, 0x2e1b_2138, 0x4d2c_6dfc, 0x5338_0d13, 0x650a_7354, 0x766a_0abb, 0x81c2_c92e, 0x9272_2c85,
    0xa2bf_e8a1, 0xa81a_664b, 0xc24b_8b70, 0xc76c_51a3, 0xd192_e819, 0xd699_0624, 0xf40e_3585, 0x106a_a070,
    0x19a4_c116, 0x1e37_6c08, 0x2748_774c, 0x34b0_bcb5, 0x391c_0cb3, 0x4ed8_aa4a, 0x5b9c_ca4f, 0x682e_6ff3,
    0x748f_82ee, 0x78a5_636f, 0x84c8_7814, 0x8cc7_0208, 0x90be_fffa, 0xa450_6ceb, 0xbef9_a3f7, 0xc671_78f2,
  ]

  static func hash(_ data: Data) -> [UInt8] {
    var h: [UInt32] = [
      0x6a09_e667, 0xbb67_ae85, 0x3c6e_f372, 0xa54f_f53a, 0x510e_527f, 0x9b05_688c, 0x1f83_d9ab, 0x5be0_cd19,
    ]
    var message = [UInt8](data)
    let bitLength = UInt64(message.count) &* 8
    message.append(0x80)
    while message.count % 64 != 56 { message.append(0) }
    for shift in stride(from: 56, through: 0, by: -8) { message.append(UInt8(truncatingIfNeeded: bitLength >> UInt64(shift))) }
    var w = [UInt32](repeating: 0, count: 64)
    for chunk in stride(from: 0, to: message.count, by: 64) {
      for i in 0..<16 {
        let j = chunk + i * 4
        w[i] = UInt32(message[j]) << 24 | UInt32(message[j + 1]) << 16 | UInt32(message[j + 2]) << 8 | UInt32(message[j + 3])
      }
      for i in 16..<64 {
        let s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >> 3)
        let s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >> 10)
        w[i] = w[i - 16] &+ s0 &+ w[i - 7] &+ s1
      }
      var a = h[0], b = h[1], c = h[2], d = h[3], e = h[4], f = h[5], g = h[6], hh = h[7]
      for i in 0..<64 {
        let s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25)
        let ch = (e & f) ^ (~e & g)
        let t1 = hh &+ s1 &+ ch &+ k[i] &+ w[i]
        let s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22)
        let maj = (a & b) ^ (a & c) ^ (b & c)
        let t2 = s0 &+ maj
        hh = g
        g = f
        f = e
        e = d &+ t1
        d = c
        c = b
        b = a
        a = t1 &+ t2
      }
      h[0] = h[0] &+ a
      h[1] = h[1] &+ b
      h[2] = h[2] &+ c
      h[3] = h[3] &+ d
      h[4] = h[4] &+ e
      h[5] = h[5] &+ f
      h[6] = h[6] &+ g
      h[7] = h[7] &+ hh
    }
    return h.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> UInt32(24 - $0 * 8)) } }
  }

  private static func rotr(_ x: UInt32, _ n: UInt32) -> UInt32 { (x >> n) | (x << (32 - n)) }
}

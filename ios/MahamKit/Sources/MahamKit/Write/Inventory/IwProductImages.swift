import Foundation

// Pictures of items: the port of src/db/product-images.ts. Attachments owned
// by the item, listed in `Product.imageIds` with the main one first, so they
// sync, stay in backups and reach staff like the item. A changed picture is a
// new file, so devices and thumbnails never keep the old one.

public enum IwProductImages {
  /// `MAX_PRODUCT_IMAGES`: a main picture and four more.
  public static let maxImages = 5

  /// A picture to store (`NewProductImage`): its name and a data URL.
  public struct NewImage: Sendable, Equatable {
    public var name: String
    public var dataUrl: String

    public init(name: String, dataUrl: String) {
      self.name = name
      self.dataUrl = dataUrl
    }
  }

  /// `productImageIds(product)`.
  public static func imageIds(_ product: JSONValue?) -> [String] {
    product?["imageIds"]?.array?.compactMap(\.string) ?? []
  }

  /// `itemImageIds(product)`: the item's pictures, then its picture files
  /// that dropped out of its list, oldest first.
  public static func itemImageIds(_ ctx: WriteContext, _ product: JSONValue) -> [String] {
    let listed = imageIds(product)
    let id = product.dcText("id")
    // Dexie's `where('ownerId')` gives them in id order; the sort keeps it for equal times.
    let strays = ctx.all("attachments", where: { $0["ownerId"]?.string == id })
      .filter { file in !listed.contains(file.dcText("id")) && file.dcText("type").hasPrefix("image/") }
      .sorted { a, b in
        let (x, y) = (a.dcText("createdAt"), b.dcText("createdAt"))
        return x != y ? x < y : a.dcText("id") < b.dcText("id")
      }
      .map { $0.dcText("id") }
    return listed + strays
  }

  /// `withImages(product, all)`: past the limit, the rest stay files of the item; none leaves the field out.
  static func withImages(_ ctx: WriteContext, _ product: JSONValue, _ all: [String]) -> JSONValue {
    var fields = product.object ?? [:]
    fields.removeValue(forKey: "imageIds")
    let ids = Array(all.prefix(maxImages))
    if !ids.isEmpty { fields["imageIds"] = .array(ids.map { .string($0) }) }
    fields["updatedAt"] = .string(ctx.stamp)
    return .object(fields)
  }

  static let extensions = ["image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp"]

  /// `imageFile(product, image)`.
  static func imageFile(_ ctx: WriteContext, _ product: JSONValue, _ image: NewImage) -> JSONValue {
    let type = mediaType(image.dataUrl) ?? "image/jpeg"
    var base = WebJS.trim(image.name)
    if let range = base.range(of: "\\.[a-zA-Z0-9]{1,5}$", options: .regularExpression) {
      base.removeSubrange(range)
    }
    if base.isEmpty { base = "picture" }
    return .object([
      "id": .string(ctx.newId()), "companyId": product["companyId"] ?? .null, "ownerId": .string(product.dcText("id")),
      "name": .string(base + (extensions[type] ?? "")), "type": .string(type),
      "size": .number((Double(image.dataUrl.utf16.count) * 3 / 4).rounded()), "dataUrl": .string(image.dataUrl),
      "createdAt": .string(ctx.stamp),
    ])
  }

  /// `/^data:([^;,]+)/`.
  static func mediaType(_ dataUrl: String) -> String? {
    guard dataUrl.hasPrefix("data:") else { return nil }
    let rest = dataUrl.dropFirst(5)
    let type = rest.prefix { $0 != ";" && $0 != "," }
    return type.isEmpty ? nil : String(type)
  }

  static func itemOf(_ ctx: WriteContext, _ productId: String) throws -> JSONValue {
    guard let product = ctx.get("products", productId) else { throw WriteFailure("This item could not be found.") }
    return product
  }

  static func position(_ ids: [String], _ imageId: String) throws -> Int {
    guard let at = ids.firstIndex(of: imageId) else { throw WriteFailure("This picture is no longer on the item.") }
    return at
  }

  static func log(_ ctx: WriteContext, _ product: JSONValue, _ action: String, _ text: String, count: Int? = nil) {
    ctx.logActivity(
      entity: "product", entityId: product.dcText("id"), action: action,
      message: ActivityMessage(
        text, vars: ["name": product["name"]?.string ?? ""], arabic: ["name": product["nameAr"]?.string],
        numbers: count.map { ["count": Double($0)] } ?? [:]))
  }

  /// `addProductImages(productId, images)`: after the item's own; an item's first picture is its main one.
  @discardableResult
  public static func add(_ ctx: WriteContext, productId: String, images: [NewImage]) throws -> JSONValue {
    let product = try itemOf(ctx, productId)
    if images.isEmpty { return product }
    let ids = itemImageIds(ctx, product)
    if ids.count + images.count > maxImages {
      throw WriteFailure("An item can have up to {count} pictures.", ["count": String(maxImages)])
    }
    let files = images.map { imageFile(ctx, product, $0) }
    for file in files { ctx.put("attachments", file) }
    let updated = withImages(ctx, product, ids + files.map { $0.dcText("id") })
    ctx.put("products", updated)
    log(
      ctx, product, "image_added",
      files.count == 1 ? "Picture added to item {name}" : "{count} pictures added to item {name}", count: files.count)
    return updated
  }

  /// `replaceProductImage(productId, imageId, image, how)`: another picture in
  /// its place (a rotated one too, keeping its name), the old file removed.
  @discardableResult
  public static func replace(
    _ ctx: WriteContext, productId: String, imageId: String, name: String?, dataUrl: String, how: String = "replaced"
  ) throws -> JSONValue {
    let product = try itemOf(ctx, productId)
    var ids = itemImageIds(ctx, product)
    let at = try position(ids, imageId)
    let old = ctx.get("attachments", imageId)
    let file = imageFile(ctx, product, NewImage(name: name ?? old?["name"]?.string ?? "", dataUrl: dataUrl))
    ctx.put("attachments", file)
    ctx.delete("attachments", imageId)
    ids[at] = file.dcText("id")
    let updated = withImages(ctx, product, ids)
    ctx.put("products", updated)
    if how == "replaced" { log(ctx, product, "image_replaced", "Picture of item {name} replaced") }
    return updated
  }

  /// `removeProductImage(productId, imageId)`: the next one becomes the main one.
  @discardableResult
  public static func remove(_ ctx: WriteContext, productId: String, imageId: String) throws -> JSONValue {
    let product = try itemOf(ctx, productId)
    if let file = ctx.get("attachments", imageId), file["ownerId"]?.string == product.dcText("id") {
      ctx.delete("attachments", imageId)
    }
    let ids = itemImageIds(ctx, product)
    if !ids.contains(imageId) { return product }
    let updated = withImages(ctx, product, ids.filter { $0 != imageId })
    ctx.put("products", updated)
    log(ctx, product, "image_removed", "Picture removed from item {name}")
    return updated
  }

  /// `setMainProductImage(productId, imageId)`: shown in lists and printed on documents.
  @discardableResult
  public static func setMain(_ ctx: WriteContext, productId: String, imageId: String) throws -> JSONValue {
    let product = try itemOf(ctx, productId)
    let ids = itemImageIds(ctx, product)
    let at = try position(ids, imageId)
    if at == 0 { return product }
    let updated = withImages(ctx, product, [imageId] + ids.filter { $0 != imageId })
    ctx.put("products", updated)
    log(ctx, product, "image_main", "Main picture of item {name} changed")
    return updated
  }
}

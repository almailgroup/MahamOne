import Foundation

/// An invoice's online payment link as it is sent (`isLinkExpired` of
/// src/lib/whatsapp.ts, `documentPaymentLink` of
/// src/apps/books/features/documents/send-values.ts).
public enum DcPaymentLinks {
  /// `isLinkExpired(link, today)`: its last day is behind.
  public static func isExpired(_ link: JSONValue?, today: String) -> Bool {
    guard case .string(let expires)? = link?["expiresAt"], !expires.isEmpty else { return false }
    return expires < today
  }

  /// `documentPaymentLink(doc, company)`: the invoice's own link while it
  /// lasts, else the company's (Settings → Payment details), else "".
  public static func documentLink(_ doc: JSONValue, company: JSONValue?, today: String) -> String {
    if case .string(let url)? = doc["paymentLink"]?["url"], !url.isEmpty, !isExpired(doc["paymentLink"], today: today) {
      return url
    }
    guard case .string(let link)? = company?["payment"]?["paymentLink"] else { return "" }
    return WebJS.trim(link)
  }
}

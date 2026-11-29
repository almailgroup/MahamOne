import Foundation
import Testing

@testable import MahamKit

/// A new company type gets the id the web gives it (`newCompanyType`), so the same type is one type everywhere.
@Suite struct CompanyTypeTests {
  @Test func idsMatchTheWeb() {
    #expect(SwCompany.newType(name: "Facility management", nameAr: "")["id"] == .string("00001e0e5df768b1460df100e656720e"))
    #expect(SwCompany.newType(name: "", nameAr: "إدارة المرافق")["id"] == .string("00000223c8b3fef45d0bc5ab4f06f822"))
    #expect(
      SwCompany.newType(name: "  Événements  Spéciaux ", nameAr: "")["id"] == .string("00000325f88359836b09315d85ba955b"))
  }
}

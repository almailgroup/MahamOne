import Foundation

/// "Add documents" and "Add photos" on the employees page
/// (src/features/people/bulk-documents-dialog.tsx): the writes for each file,
/// and one activity entry for them all.
public enum PwBulkFiles {
  /// `drivingLicenceToFileOn(documents, employeeId)`: the employee's
  /// licence that expires last (one without an expiry date after every
  /// dated one); archived ones don't count.
  public static func drivingLicenceToFileOn(_ documents: [JSONValue], employeeId: String) -> JSONValue? {
    let held = documents.filter { doc in
      doc.pwStr("type") == "driving_licence" && !doc.pwTruthy("archived") && doc.pwStr("ownerType") == "employee"
        && doc.pwStr("employeeId") == employeeId
    }
    // Stable, the latest expiry first; no expiry counts as 9999.
    return held.enumerated().sorted { a, b in
      let x = a.element.pwText("expiryDate") ?? "9999"
      let y = b.element.pwText("expiryDate") ?? "9999"
      return x == y ? a.offset < b.offset : WebJS.less(y, x)
    }.first?.element
  }

  /// `fileDrivingLicence(employeeId, file)`: the scan on the employee's
  /// current licence in the register, or on a new one waiting for its dates.
  @discardableResult
  public static func fileDrivingLicence(_ ctx: WriteContext, employeeId: String, file: SwFile, cloud: SwCloud?) throws
    -> JSONValue
  {
    guard let employee = ctx.get("employees", employeeId) else {
      throw pwFail("Choose the employee the document belongs to.")
    }
    let held = ctx.all("complianceDocuments").filter { $0.pwStr("employeeId") == employeeId }
    let licence: JSONValue
    if let found = drivingLicenceToFileOn(held, employeeId: employeeId) {
      licence = found
    } else {
      let fresh = SwCompliance.newDocument(
        companyId: employee.pwStr("companyId"), id: ctx.newId(), stamp: ctx.stamp,
        ["type": "driving_licence", "ownerType": "employee", "employeeId": .string(employeeId)])
      licence = try SwCompliance.saveDocument(ctx, fresh, cloud: cloud, log: false)
    }
    SwRenewals.addAttachment(ctx, ownerId: licence.pwId, file: file)
    return licence
  }

  /// `logPersonnelFilesAdded(companyId, files, employees)`.
  public static func logPersonnelFilesAdded(_ ctx: WriteContext, files: Int, employees: Int) {
    guard files > 0 else { return }
    PwLog.add(
      ctx, "employee", ctx.newId(), "files",
      files == 1 ? "{count} file added to a personnel file" : "{count} files added to {employees} personnel files",
      vars: ["count": .number(Double(files)), "employees": .number(Double(employees))])
  }

  /// `logDrivingLicencesFiled(companyId, files, employees)`.
  public static func logDrivingLicencesFiled(_ ctx: WriteContext, files: Int, employees: Int) {
    guard files > 0 else { return }
    PwLog.add(
      ctx, "employee", ctx.newId(), "files",
      files == 1
        ? "{count} scan filed as a driving licence" : "{count} scans filed as the driving licences of {employees} employees",
      vars: ["count": .number(Double(files)), "employees": .number(Double(employees))])
  }

  /// `logEmployeePhotosAdded(companyId, photos)`.
  public static func logEmployeePhotosAdded(_ ctx: WriteContext, photos: Int) {
    guard photos > 0 else { return }
    PwLog.add(
      ctx, "employee", ctx.newId(), "photos",
      photos == 1 ? "{count} employee photo added" : "{count} employee photos added",
      vars: ["count": .number(Double(photos))])
  }
}

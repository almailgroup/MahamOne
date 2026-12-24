import MahamKit
import PhotosUI
import SwiftUI
import UIKit

// "Add company" (`src/pages/setup.tsx`): the business's names, legal form,
// type and activity; its country, currency and tax; more details if wanted.
// Saving makes the company in the cloud and uploads its records
// (OneData.createCompany, MahamKit SwCompanySetup), then opens it.

/// What the setup page collects (`SetupDraft`).
struct SwSetupDraft: Equatable {
  var name = ""
  var nameAr = ""
  var legalForm = "wll"
  var legalFormOther = ""
  /// A built-in or known type's id, "" for none, or `newType` while typing one.
  var companyType = ""
  var typeName = ""
  var typeNameAr = ""
  var activity = "general"
  var registrationNumber = ""
  var licenceNumber = ""
  var email = ""
  var phone = ""
  var address: JSONValue = SwSetupDraft.emptyAddress("KW")
  var currency = Regions.regionDefaults("KW").currency
  var chargesTax = false
  var taxName = "VAT"
  var taxRate: Double = 0
  var logo: String?
  var accent = "#4f46e5"
  var showMore = false
  var showRegion = false

  static let newType = "__new__"

  static func emptyAddress(_ country: String) -> JSONValue {
    ["line1": "", "line2": "", "city": "", "state": "", "postalCode": "", "country": .string(country)]
  }

  var country: String {
    let code = (address["country"]?.string ?? "").uppercased()
    return code.isEmpty ? "KW" : code
  }

  /// `!email.trim() || isValidEmail(email)`.
  var emailValid: Bool {
    let trimmed = SwText.trim(email)
    return trimmed.isEmpty || trimmed.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
  }
}

/// `/setup`: a new company, kept in the cloud and on this iPhone.
struct SwSetupPage: View {
  @Environment(AppModel.self) private var model
  @Environment(ShellRouter.self) private var router
  @Environment(\.palette) private var palette
  @State private var draft = SwSetupDraft()
  @State private var submitted = false
  @State private var busy = false
  @State private var logoItem: PhotosPickerItem?
  /// The account's other companies on this iPhone, whose types are offered too (`db.companies`).
  @State private var others: [JSONValue] = []

  var body: some View {
    WebPage(spacing: 16) {
      PageHeader(
        t("Add a company"), description: t("Each company has its own clients, documents, numbering and branding."))
      Card {
        CardHeader(t("Your business"))
        CardBody {
          business
          region
        }
      }
      Card {
        Button {
          withAnimation(.easeInOut(duration: 0.2)) { draft.showMore.toggle() }
        } label: {
          HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
              Text(t("More details")).font(.web(16, .semibold)).foregroundStyle(palette.slate(900))
              Text(t("CR number, contact details, address and logo. You can add them later."))
                .font(.web(14)).foregroundStyle(palette.slate(500))
            }
            Spacer(minLength: 8)
            IconView(.chevronDown, size: 20)
              .foregroundStyle(palette.slate(400))
              .rotationEffect(.degrees(draft.showMore ? 180 : 0))
          }
          .padding(16)
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // setup.tsx's `aria-expanded`, as the drawer's groups say it.
        .accessibilityValue(Text(draft.showMore ? t("Open") : t("Closed")))
        if draft.showMore {
          CardBody { more }
        }
      }
      Text(t("Only the company name is needed to start."))
        .font(.web(12))
        .foregroundStyle(palette.slate(500))
    }
    .stickyActions {
      WebButton(t("Cancel"), variant: .ghost) { router.back() }
      WebButton(t("Create company"), loading: busy) { Task { await create() } }
    }
    .onChange(of: logoItem) { _, item in
      guard let item else { return }
      Task {
        if let data = try? await item.loadTransferable(type: Data.self), let logo = SwImages.normalized(data) {
          draft.logo = logo
        } else {
          model.toast = Toast(kind: .error, message: t("Could not read that image."))
        }
        logoItem = nil
      }
    }
    .task { others = await SwCompanyTypes.others(model) }
  }

  // MARK: Your business

  @ViewBuilder private var business: some View {
    Field(
      t("Company name"), hint: t("As on your commercial licence, in English."),
      error: submitted && SwText.trim(draft.name).isEmpty ? t("Required") : nil
    ) {
      TextInput(text: $draft.name, placeholder: t("e.g. Al Mail Trading Co."), contentType: .organizationName)
    }
    Field(t("Arabic name"), hint: t("Printed on Arabic invoices."), optional: true) {
      TextInput(text: $draft.nameAr, placeholder: "شركة الميل للتجارة")
        .environment(\.layoutDirection, .rightToLeft)
    }
    Field(t("Legal form")) {
      Select(selection: $draft.legalForm, options: legalForms)
    }
    Field(t("Company type"), hint: t("Your line of business. Taxes and deadlines don’t change with it."), optional: true)
    {
      Select(selection: $draft.companyType, options: companyTypes)
    }
    if draft.companyType == SwSetupDraft.newType {
      VStack(alignment: .leading, spacing: 12) {
        Field(t("Type name in English")) {
          TextInput(text: $draft.typeName, placeholder: t("e.g. Facility management"))
        }
        Field(t("Type name in Arabic"), optional: true) {
          TextInput(text: $draft.typeNameAr, placeholder: "إدارة المرافق")
            .environment(\.layoutDirection, .rightToLeft)
        }
      }
      .padding(16)
      .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
    }
    if draft.legalForm == "other" {
      Field(t("Describe the legal form")) {
        TextInput(text: $draft.legalFormOther)
      }
    }
    Field(t("Business activity"), hint: t("Some activities have limits on cash payments.")) {
      Select(selection: $draft.activity, options: activities)
    }
  }

  // MARK: Country, currency and tax

  private var region: some View {
    let language = LanguageStore.shared.isArabic ? "ar" : "en"
    let summary =
      "\(Geo.countryName(draft.country, locale: language)) · \(Geo.currencyName(draft.currency, locale: language)) (\(draft.currency))"
      + (draft.chargesTax ? "" : " · \(t("No tax"))")
    return VStack(alignment: .leading, spacing: 12) {
      HStack(alignment: .top, spacing: 8) {
        IconView(.mapPin, size: 16).foregroundStyle(palette.slate(400)).padding(.top, 2)
        Text(summary).font(.web(14)).foregroundStyle(palette.slate(700))
      }
      Button {
        withAnimation(.easeInOut(duration: 0.2)) { draft.showRegion.toggle() }
      } label: {
        HStack(spacing: 4) {
          IconView(.globe2, size: 16)
          Text(t("Other country or currency")).font(.web(14, .medium))
        }
        .foregroundStyle(palette.primary(700))
      }
      .buttonStyle(.plain)
      .accessibilityValue(Text(draft.showRegion ? t("Open") : t("Closed")))
      if draft.showRegion {
        Divider()
        Field(t("Country"), hint: t("Sets currency, date format and tax.")) {
          Combobox(
            selection: countryBinding, options: countries, placeholder: t("Select a country"),
            searchPlaceholder: t("Search countries…"))
        }
        Field(t("Currency")) {
          Combobox(
            selection: currencyBinding,
            options: DcOptions.currencies().map { ComboOption(value: $0.value, label: $0.label) },
            searchPlaceholder: t("Search currencies…"))
        }
        Switch(
          t("This business charges tax"),
          description: t("Kuwait has no VAT. Turn this on only if you charge a sales tax."), isOn: $draft.chargesTax)
        if draft.chargesTax {
          Field(t("Tax name")) { TextInput(text: $draft.taxName) }
          Field(t("Rate (%)")) { DcAmountField(value: rateBinding) }
        }
      }
    }
    .padding(16)
    .background(palette.slate(50), in: RoundedRectangle(cornerRadius: 8))
    .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(200), lineWidth: 1))
  }

  // MARK: More details

  @ViewBuilder private var more: some View {
    Field(t("CR No."), hint: t("Commercial registration number"), optional: true) {
      TextInput(text: $draft.registrationNumber, keyboard: .asciiCapable)
        .environment(\.layoutDirection, .leftToRight)
    }
    // In any country, as the web's setup (saved with the company's profile either way).
    Field(t("Commercial licence no."), optional: true) {
      TextInput(text: $draft.licenceNumber, keyboard: .asciiCapable)
        .environment(\.layoutDirection, .leftToRight)
    }
    Field(t("Phone"), optional: true) {
      TextInput(text: $draft.phone, keyboard: .phonePad, contentType: .telephoneNumber)
        .environment(\.layoutDirection, .leftToRight)
    }
    Field(t("Email"), error: draft.emailValid ? nil : t("Enter a valid email address."), optional: true) {
      TextInput(text: $draft.email, keyboard: .emailAddress, contentType: .emailAddress)
        .environment(\.layoutDirection, .leftToRight)
    }
    DcAddressFields(title: t("Address"), address: $draft.address)
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Logo")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      HStack(spacing: 12) {
        if let logo = draft.logo, let image = SwImages.image(logo) {
          Image(uiImage: image)
            .resizable()
            .scaledToFit()
            .frame(width: 64, height: 64)
            .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(200), lineWidth: 1))
            .accessibilityLabel(Text(t("Logo")))
        }
        PhotosPicker(selection: $logoItem, matching: .images) {
          HStack(spacing: 6) {
            IconView(.upload, size: 16)
            Text(draft.logo == nil ? t("Upload logo") : t("Change logo")).font(.web(14, .medium))
          }
          .foregroundStyle(palette.slate(700))
          .padding(.horizontal, 12)
          .frame(height: 36)
          .background(palette.surface, in: RoundedRectangle(cornerRadius: 8))
          .overlay(RoundedRectangle(cornerRadius: 8).stroke(palette.slate(300), lineWidth: 1))
        }
        if draft.logo != nil {
          WebButton(t("Remove"), variant: .ghost, size: .sm) { draft.logo = nil }
        }
      }
    }
    VStack(alignment: .leading, spacing: 8) {
      Text(t("Brand colour")).font(.web(14, .semibold)).foregroundStyle(palette.slate(900))
      ColorPicker(selection: accentBinding, supportsOpacity: false) {
        Text(draft.accent.uppercased())
          .font(.web(14))
          .foregroundStyle(palette.slate(700))
          .environment(\.layoutDirection, .leftToRight)
      }
      .modifier(SwColourAccessibility(hex: draft.accent))
    }
  }

  // MARK: Options

  private var legalForms: [SelectOption<String>] {
    let arabic = LanguageStore.shared.isArabic
    return KuwaitRules.legalForms.map { SelectOption($0.value, arabic ? $0.labelAr : $0.label) }
  }

  /// The activities in the web's order (`Object.keys(CASH_RULES)`).
  private var activities: [SelectOption<String>] {
    SwSetupPage.activityOrder.compactMap { key in
      KuwaitRules.cashRules[key].map { SelectOption(key, t($0.label)) }
    }
  }

  static let activityOrder = [
    "general", "health", "salon", "sports_club", "pest_control", "vehicles", "gold_jewellery", "real_estate",
  ]

  /// The built-in types and those of the companies on this iPhone, then a new one (`CompanyTypeField`).
  private var companyTypes: [SelectOption<String>] {
    let arabic = LanguageStore.shared.isArabic
    let known = SwCompany.typeOptions(SwCompanyTypes.companies(model, others: others), arabic: arabic)
    return [SelectOption("", t("Not set"))]
      + known.map { type in
        let ar = type["nameAr"]?.string ?? ""
        return SelectOption(type["id"]?.string ?? "", arabic && !ar.isEmpty ? ar : (type["name"]?.string ?? ""))
      } + [SelectOption(SwSetupDraft.newType, t("New type…"))]
  }

  /// Kuwait first, then the other GCC countries, then the rest (`CountrySelect`).
  private var countries: [ComboOption] { CountryChoices.options() }

  private var countryBinding: Binding<String?> {
    Binding(get: { draft.country }, set: { code in if let code { applyCountry(code) } })
  }

  private var currencyBinding: Binding<String?> {
    Binding(get: { draft.currency }, set: { code in if let code { draft.currency = code } })
  }

  private var rateBinding: Binding<Double> {
    Binding(get: { draft.taxRate }, set: { draft.taxRate = max(0, $0) })
  }

  private var accentBinding: Binding<Color> {
    Binding(
      get: { Color(uiColor: SwImages.color(draft.accent) ?? .systemIndigo) },
      set: { draft.accent = SwImages.hex(UIColor($0)) })
  }

  /// `applyCountry`: the country's currency and tax.
  private func applyCountry(_ code: String) {
    let region = Regions.regionDefaults(code)
    draft.address.set("country", .string(code))
    draft.currency = region.currency
    draft.chargesTax = region.tax != nil
    draft.taxName = region.tax?.name ?? "VAT"
    draft.taxRate = region.tax?.rate ?? 0
  }

  // MARK: Creating

  private func create() async {
    submitted = true
    guard !busy else { return }
    if SwText.trim(draft.name).isEmpty {
      model.toast = Toast(kind: .error, message: t("Enter the name of your business."))
      return
    }
    if !draft.emailValid {
      draft.showMore = true
      model.toast = Toast(kind: .error, message: t("Check the email address."))
      return
    }
    guard let userId = model.session?.user.id else { return }
    busy = true
    defer { busy = false }
    do {
      let company = try await model.one.createCompany(setup: setup, taxes: taxes, userId: userId)
      model.business.added(company)
      model.confirm(t("{name} is ready.", ["name": localName(company.name, SwText.trim(draft.nameAr))]))
      // A new company starts on Today, with its setup steps; this form goes from the tab it was in.
      router.reset()
    } catch {
      model.toast = Toast(kind: .error, message: SwSetupPage.message(error))
    }
  }

  /// The web's words for why the company couldn't be made (`cloudErrorMessage`).
  static func message(_ error: Error) -> String {
    if let cloud = error as? CloudError {
      switch cloud.code {
      case .offline: return t("No connection. Check your internet and try again.")
      case .auth: return t("Your session has ended. Sign in again to sync.")
      case .limit: return t("You have reached the limit for this account.")
      case .companyTaken: return t("This company is already in the cloud under another account.")
      case .companyExists: return t("This company is already in your cloud account. Download it instead.")
      case .server: return t("The cloud is not answering right now. We will try again.")
      default: return t("Could not create the company.")
      }
    }
    if error is SyncWriteError { return DcWrite.message(error) }
    return t("Could not create the company.")
  }

  /// What the web's setup page passes to `setupCompany`.
  private var setup: JSONValue {
    let region = Regions.regionDefaults(draft.country)
    let inKuwait = draft.country == "KW"
    let phone =
      inKuwait
      ? (Kuwait.normalizeKuwaitPhone(Money.normalizeDigits(draft.phone)) ?? SwText.trim(draft.phone))
      : SwText.trim(draft.phone)
    var kuwait: [String: JSONValue] = [
      "legalForm": .string(draft.legalForm), "activity": .string(draft.activity),
      "licenceNumber": .string(SwText.trim(draft.licenceNumber)),
    ]
    if draft.legalForm == "other" { kuwait["legalFormOther"] = .string(draft.legalFormOther) }
    var fields: [String: JSONValue] = [
      "name": .string(SwText.trim(draft.name)),
      "nameAr": .string(SwText.trim(draft.nameAr)),
      "email": .string(SwText.trim(draft.email)),
      "phone": .string(phone),
      "address": draft.address,
      "currency": .string(draft.currency),
      "locale": .string(region.locale),
      "dateFormat": .string(region.dateFormat),
      "language": .string(region.language),
      "taxIdLabel": .string(region.taxIdLabel),
      "registrationNumber": .string(SwText.trim(draft.registrationNumber)),
      "kuwait": .object(kuwait),
      "branding": .object(["logo": draft.logo.map(JSONValue.string) ?? .null, "accentColor": .string(draft.accent)]),
      "defaults": .object(["pageSize": .string(region.pageSize)]),
      "taxesEnabled": .bool(draft.chargesTax),
    ]
    if let type = companyType { fields["companyType"] = type }
    return .object(fields)
  }

  /// `resolveCompanyType(draft.companyType, companyTypeOptions(companies))`.
  private var companyType: JSONValue? {
    let known = SwCompany.typeOptions(SwCompanyTypes.companies(model, others: others))
    let picked: JSONValue?
    if draft.companyType == SwSetupDraft.newType {
      picked = ["name": .string(draft.typeName), "nameAr": .string(draft.typeNameAr)]
    } else {
      picked = known.first { $0["id"]?.string == draft.companyType }
    }
    return SwCompany.resolveType(picked, known: known)
  }

  private var taxes: [JSONValue] {
    draft.chargesTax ? [["name": .string(draft.taxName), "rate": .number(draft.taxRate)]] : []
  }
}

/// Pictures as the web keeps them: PNG data URLs scaled to fit (`normalizeImage`).
enum SwImages {
  /// A picture re-encoded as PNG, scaled to fit `maxSize` (`normalizeImage(src, 800)`).
  static func normalized(_ data: Data, maxSize: CGFloat = 800) -> String? {
    guard let image = UIImage(data: data) else { return nil }
    let width = image.size.width * image.scale
    let height = image.size.height * image.scale
    guard width > 0, height > 0 else { return nil }
    let scale = min(1, maxSize / max(width, height))
    let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let png = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
      image.draw(in: CGRect(origin: .zero, size: size))
    }
    return "data:image/png;base64,\(png.base64EncodedString())"
  }

  /// The picture of a data URL.
  static func image(_ dataURL: String) -> UIImage? {
    guard let comma = dataURL.firstIndex(of: ","), let data = Data(base64Encoded: String(dataURL[dataURL.index(after: comma)...]))
    else { return nil }
    return UIImage(data: data)
  }

  /// "#4f46e5" as a colour.
  static func color(_ hex: String) -> UIColor? {
    var text = hex.trimmingCharacters(in: .whitespaces)
    if text.hasPrefix("#") { text.removeFirst() }
    guard text.count == 6, let value = UInt32(text, radix: 16) else { return nil }
    return UIColor(
      red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
      blue: CGFloat(value & 0xFF) / 255, alpha: 1)
  }

  /// A colour as "#rrggbb".
  static func hex(_ color: UIColor) -> String {
    var red: CGFloat = 0
    var green: CGFloat = 0
    var blue: CGFloat = 0
    var alpha: CGFloat = 0
    color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
    let channel = { (value: CGFloat) in String(format: "%02x", Int((min(1, max(0, value)) * 255).rounded())) }
    return "#\(channel(red))\(channel(green))\(channel(blue))"
  }
}

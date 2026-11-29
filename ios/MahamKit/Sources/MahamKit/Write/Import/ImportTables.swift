import Foundation

// The import's tables, copied from the web's sources: the columns each kind
// of file understands (IMPORT_COLUMNS of src/features/company/import-columns.ts,
// with their labels as English keys), the example rows of the templates
// (TEMPLATE_ROWS, BILL_TEMPLATE_ROWS), the nationalities and job titles HR
// files are read with (src/lib/hr/nationalities.ts, src/lib/hr/job-titles.ts)
// and the Windows Arabic code page Excel saves plain CSV in. The parity tests
// (WriteImportTests) check the columns and templates against the web's.

extension ImportColumns {
  /// `IMPORT_COLUMNS`: the fields of each kind of file, in the web's order.
  public static let all: [ImportKind: [ImportColumn]] = [
    .contacts: [
      ImportColumn("type", "Type", aliases: ["type", "contact type", "customer or vendor", "النوع"]),
      ImportColumn("name", "Name", required: true,
        aliases: [
          "name", "customer name", "client name", "vendor name", "supplier name", "company name", "display name",
          "business name", "english name", "name english", "name en", "الاسم", "اسم العميل", "اسم المورد",
          "اسم الشركة", "الاسم بالانجليزيه",
        ]),
      ImportColumn("nameAr", "Arabic name",
        aliases: [
          "arabic name", "name arabic", "name ar", "namear", "الاسم بالعربيه", "الاسم العربي",
        ]),
      ImportColumn("contactPerson", "Contact person",
        aliases: [
          "contact person", "contact name", "contact", "attention", "الشخص المسؤول", "اسم المسؤول",
        ]),
      ImportColumn("email", "Email",
        aliases: [
          "email", "e mail", "email address", "البريد الالكتروني", "البريد", "الايميل",
        ]),
      ImportColumn("phone", "Phone",
        aliases: [
          "phone", "telephone", "tel", "mobile", "phone number", "mobile number", "الهاتف", "رقم الهاتف", "النقال",
          "الجوال", "الموبايل",
        ]),
      ImportColumn("civilId", "Civil ID",
        aliases: [
          "civil id", "civil id number", "civilid", "الرقم المدني", "البطاقه المدنيه",
        ]),
      ImportColumn("crNumber", "CR No.",
        aliases: [
          "cr", "cr no", "cr number", "commercial registration", "commercial registration number", "السجل التجاري",
          "رقم السجل التجاري",
        ]),
      ImportColumn("taxId", "Tax number", aliases: ["tax number", "tax id", "vat number", "trn", "الرقم الضريبي"]),
      ImportColumn("governorate", "Governorate", aliases: ["governorate", "state", "region", "province", "المحافظه"]),
      ImportColumn("area", "Area", aliases: ["area", "city", "town", "district", "المنطقه", "المدينه"]),
      ImportColumn("block", "Block", aliases: ["block", "قطعه", "القطعه"]),
      ImportColumn("street", "Street", aliases: ["street", "شارع", "الشارع"]),
      ImportColumn("avenue", "Avenue", aliases: ["avenue", "jadda", "jaddah", "جاده", "الجاده"]),
      ImportColumn("building", "Building",
        aliases: [
          "building", "house", "building number", "مبني", "المبني", "المنزل",
        ]),
      ImportColumn("floor", "Floor", aliases: ["floor", "الدور", "الطابق"]),
      ImportColumn("unit", "Office / flat",
        aliases: [
          "office", "flat", "unit", "apartment", "office flat", "المكتب", "الشقه", "المكتب الشقه",
        ]),
      ImportColumn("paci", "PACI number",
        aliases: [
          "paci", "paci number", "paci no", "الرقم الالي", "الرقم الالي للعنوان",
        ]),
      ImportColumn("line1", "Address", aliases: ["address", "address line 1", "street address", "العنوان"]),
      ImportColumn("postalCode", "Postal code",
        aliases: [
          "postal code", "post code", "postcode", "zip", "zip code", "الرمز البريدي",
        ]),
      ImportColumn("country", "Country", aliases: ["country", "country code", "الدوله", "البلد"]),
      ImportColumn("paymentTerms", "Payment terms (days)",
        aliases: [
          "payment terms", "terms", "credit days", "شروط الدفع", "مده السداد",
        ]),
      ImportColumn("openingBalance", "Opening balance",
        aliases: [
          "opening balance", "balance", "balance due", "outstanding", "الرصيد الافتتاحي", "الرصيد",
        ]),
      ImportColumn("notes", "Notes", aliases: ["notes", "note", "remarks", "comments", "ملاحظات"]),
    ],
    .products: [
      ImportColumn("name", "Name", required: true,
        aliases: [
          "name", "item name", "product name", "service name", "item", "product", "الاسم", "اسم الصنف", "اسم المنتج",
          "الصنف", "المنتج",
        ]),
      ImportColumn("nameAr", "Arabic name",
        aliases: [
          "arabic name", "name arabic", "name ar", "الاسم بالعربيه", "الاسم العربي",
        ]),
      ImportColumn("sku", "SKU",
        aliases: [
          "sku", "code", "item code", "product code", "رمز الصنف", "الكود", "الرمز", "رقم الصنف",
        ]),
      ImportColumn("unit", "Unit", aliases: ["unit", "uom", "unit of measure", "الوحده"]),
      ImportColumn("price", "Unit price",
        aliases: [
          "price", "rate", "unit price", "selling price", "sales price", "سعر الوحده", "السعر", "سعر البيع",
        ]),
      ImportColumn("description", "Description", aliases: ["description", "details", "الوصف"]),
      ImportColumn("descriptionAr", "Arabic description",
        aliases: [
          "arabic description", "description arabic", "الوصف بالعربيه",
        ]),
      ImportColumn("type", "Item type",
        aliases: [
          "item type", "product type", "نوع الصنف", "نوع المنتج",
        ],
        exact: ["type", "kind", "النوع"]),
      ImportColumn("cost", "Cost price",
        aliases: [
          "cost price", "unit cost", "cost", "purchase price", "purchase cost", "buying price", "average cost",
          "سعر التكلفه", "التكلفه", "سعر الشراء",
        ]),
      ImportColumn("quantity", "Quantity",
        aliases: [
          "quantity", "opening stock", "opening quantity", "stock on hand", "quantity on hand", "qty on hand",
          "الكميه", "المخزون الافتتاحي", "الكميه الافتتاحيه",
        ],
        exact: ["qty", "stock", "المخزون"]),
      ImportColumn("warehouse", "Warehouse",
        aliases: [
          "warehouse", "warehouse name", "store", "location", "المستودع", "المخزن", "اسم المستودع",
        ]),
      ImportColumn("reorderLevel", "Reorder level",
        aliases: [
          "reorder level", "reorder point", "minimum stock", "min stock", "حد اعاده الطلب", "الحد الادني",
        ]),
      ImportColumn("barcode", "Barcode",
        aliases: [
          "barcode", "bar code", "ean", "upc", "gtin", "الباركود", "باركود", "الرمز الشريطي",
        ]),
    ],
    .opening: [
      ImportColumn("code", "Account code",
        aliases: [
          "account code", "code", "account number", "account no", "رمز الحساب", "رقم الحساب",
        ]),
      ImportColumn("account", "Account name", aliases: ["account name", "account", "name", "اسم الحساب", "الحساب"]),
      ImportColumn("debit", "Debit", aliases: ["debit", "dr", "مدين"]),
      ImportColumn("credit", "Credit", aliases: ["credit", "cr", "دائن"]),
      ImportColumn("balance", "Balance", aliases: ["balance", "amount", "net", "الرصيد", "المبلغ"]),
    ],
    .documents: [
      ImportColumn("number", "Number", required: true,
        aliases: [
          "number", "invoice number", "bill number", "invoice no", "bill no", "no", "رقم الفاتوره", "الرقم",
        ]),
      ImportColumn("contact", "Customer or vendor", required: true,
        aliases: [
          "customer", "vendor", "supplier", "client", "customer name", "vendor name", "supplier name", "client name",
          "name", "العميل", "المورد", "اسم العميل", "اسم المورد",
        ]),
      ImportColumn("date", "Date", required: true,
        aliases: [
          "date", "invoice date", "bill date", "issue date", "التاريخ", "تاريخ الفاتوره",
        ]),
      ImportColumn("dueDate", "Due date", aliases: ["due date", "due", "تاريخ الاستحقاق"]),
      ImportColumn("amount", "Amount due", required: true,
        aliases: [
          "amount due", "balance due", "balance", "amount", "outstanding", "total", "المبلغ المستحق",
          "الرصيد المستحق", "المبلغ", "الاجمالي",
        ]),
      ImportColumn("reference", "Reference",
        aliases: [
          "reference", "po number", "order number", "vendor reference", "المرجع", "رقم امر الشراء",
        ]),
      ImportColumn("notes", "Notes", aliases: ["notes", "note", "remarks", "ملاحظات"]),
    ],
    .employees: [
      ImportColumn("number", "Employee number",
        aliases: [
          "employee number", "employee no", "employee id", "employee code", "emp no", "emp id", "emp number",
          "emp code", "staff number", "staff no", "staff id", "الرقم الوظيفي", "رقم الموظف", "كود الموظف",
        ]),
      ImportColumn("name", "Name",
        aliases: [
          "name", "full name", "employee name", "english name", "name english", "name en", "full name english",
          "الاسم", "اسم الموظف", "الاسم الكامل", "الاسم بالانجليزي", "الاسم بالانجليزيه", "الاسم الانجليزي",
        ]),
      ImportColumn("firstName", "First name",
        aliases: [
          "first name", "firstname", "given name", "forename", "الاسم الاول",
        ]),
      ImportColumn("middleName", "Middle name", aliases: ["middle name", "middlename", "الاسم الاوسط"]),
      ImportColumn("lastName", "Last name",
        aliases: [
          "last name", "lastname", "surname", "family name", "اسم العائله", "اللقب",
        ]),
      ImportColumn("nameAr", "Arabic name",
        aliases: [
          "arabic name", "name arabic", "name ar", "namear", "full name arabic", "arabic full name", "الاسم بالعربي",
          "الاسم بالعربيه", "الاسم العربي",
        ]),
      ImportColumn("nameArFile", "File names with Arabic names",
        aliases: [
          "docs", "documents", "document", "attachments", "attachment", "files", "file name",
        ]),
      ImportColumn("nationality", "Nationality",
        aliases: [
          "nationality", "citizenship", "country", "country of citizenship", "الجنسيه",
        ]),
      ImportColumn("gender", "Gender", aliases: ["gender", "sex", "الجنس", "النوع"]),
      ImportColumn("birthDate", "Date of birth",
        aliases: [
          "date of birth", "birth date", "birthdate", "dob", "تاريخ الميلاد",
        ]),
      ImportColumn("civilId", "Civil ID number",
        aliases: [
          "civil id", "civil id no", "civil id number", "civilid", "cid", "الرقم المدني", "البطاقه المدنيه",
          "رقم البطاقه المدنيه",
        ]),
      ImportColumn("civilIdExpiry", "Civil ID expiry",
        aliases: [
          "civil id expiry", "civil id expiry date", "civil id expiration", "civil id expiration date", "cid expiry",
          "انتهاء البطاقه المدنيه", "تاريخ انتهاء البطاقه المدنيه", "انتهاء الرقم المدني",
        ]),
      ImportColumn("passportNumber", "Passport number",
        aliases: [
          "passport", "passport no", "passport number", "رقم الجواز", "جواز السفر", "رقم جواز السفر",
        ]),
      ImportColumn("passportExpiry", "Passport expiry",
        aliases: [
          "passport expiry", "passport expiry date", "passport expiration", "passport expiration date",
          "انتهاء الجواز", "تاريخ انتهاء الجواز", "تاريخ انتهاء جواز السفر",
        ]),
      ImportColumn("residencyNumber", "Residency number",
        aliases: [
          "residency number", "residency no", "residence number", "residence no", "iqama number", "visa number",
          "رقم الاقامه",
        ]),
      ImportColumn("residencyExpiry", "Residency expiry",
        aliases: [
          "residency expiry", "residency expiry date", "residence expiry", "visa expiry", "iqama expiry",
          "document expiry", "انتهاء الاقامه", "تاريخ انتهاء الاقامه",
        ]),
      ImportColumn("workPermitNumber", "Work permit number",
        aliases: [
          "work permit", "work permit no", "work permit number", "labour card", "labor card", "اذن العمل",
          "رقم اذن العمل",
        ]),
      ImportColumn("workPermitExpiry", "Work permit expiry",
        aliases: [
          "work permit expiry", "work permit expiry date", "labour card expiry", "labor card expiry",
          "انتهاء اذن العمل", "تاريخ انتهاء اذن العمل",
        ]),
      ImportColumn("centralCardNumber", "Review card number",
        aliases: [
          "review card", "review card number", "review card no", "central agency card", "central agency card number",
          "بطاقه المراجعه", "رقم بطاقه المراجعه",
        ]),
      ImportColumn("centralCardExpiry", "Review card expiry",
        aliases: [
          "review card expiry", "review card expiry date", "central agency card expiry", "انتهاء بطاقه المراجعه",
          "تاريخ انتهاء بطاقه المراجعه",
        ]),
      ImportColumn("drivingLicenceNumber", "Driving licence number",
        aliases: [
          "driving license", "driving licence", "driving license number", "driving licence number",
          "driving license no", "driving licence no", "رخصه القياده", "رقم رخصه القياده",
        ]),
      ImportColumn("drivingLicenceExpiry", "Driving licence expiry",
        aliases: [
          "driving license expiry", "driving licence expiry", "driving license expiry date",
          "driving licence expiry date", "license expiry", "licence expiry", "انتهاء رخصه القياده",
          "تاريخ انتهاء رخصه القياده",
        ]),
      ImportColumn("department", "Department", aliases: ["department", "dept", "division", "القسم", "الاداره"]),
      ImportColumn("jobTitle", "Job title",
        aliases: [
          "job title", "designation", "position", "title", "job", "occupation", "profession", "المسمي الوظيفي",
          "الوظيفه", "المهنه",
        ]),
      ImportColumn("jobTitleAr", "Job title (Arabic)",
        aliases: [
          "arabic job title", "job title arabic", "designation arabic", "المسمي الوظيفي بالعربي",
          "المسمي الوظيفي بالعربيه",
        ]),
      ImportColumn("hireDate", "Hire date",
        aliases: [
          "hire date", "date of joining", "joining date", "date joined", "start date", "employment date", "doj",
          "تاريخ التعيين", "تاريخ الالتحاق", "تاريخ المباشره", "تاريخ بدء العمل",
        ]),
      ImportColumn("leaveBalance", "Leave balance",
        aliases: [
          "leave balance", "annual leave balance", "leave balance days", "vacation balance", "leave brought forward",
          "رصيد الإجازات", "رصيد الإجازة", "رصيد الإجازات السنوية", "رصيد الإجازة السنوية",
        ],
        exact: ["balance", "الرصيد", "leave days", "annual leave days", "أيام الإجازة"]),
      ImportColumn("basicSalary", "Basic salary",
        aliases: [
          "basic salary", "basic", "salary", "basic pay", "monthly salary", "الراتب الاساسي", "الراتب",
        ]),
      ImportColumn("iban", "IBAN", aliases: ["iban", "iban number", "iban no", "رقم الايبان", "الايبان", "ايبان"]),
      ImportColumn("bank", "Bank", aliases: ["bank", "bank name", "البنك", "اسم البنك"]),
      ImportColumn("accountNumber", "Account or salary card number",
        aliases: [
          "bank account number", "account number", "account no", "bank account", "salary card", "salary card number",
          "card number", "رقم الحساب", "رقم الحساب البنكي", "رقم البطاقه", "بطاقه الراتب",
        ]),
      ImportColumn("phone", "Mobile",
        aliases: [
          "mobile", "phone", "mobile number", "phone number", "personal mobile number", "personal mobile",
          "mobile no", "phone no", "contact number", "telephone", "الهاتف", "النقال", "رقم الهاتف", "الجوال",
          "الموبايل", "رقم النقال",
        ]),
      ImportColumn("email", "Email",
        aliases: [
          "email", "e mail", "email address", "email id", "personal email", "work email", "البريد الالكتروني",
          "البريد", "الايميل",
        ]),
      ImportColumn("pifssNumber", "PIFSS number",
        aliases: [
          "pifss", "pifss number", "pifss no", "social security number", "رقم التامينات",
        ]),
      ImportColumn("bloodGroup", "Blood group", aliases: ["blood group", "blood type", "فصيله الدم"]),
      ImportColumn("notes", "Notes", aliases: ["notes", "note", "remarks", "comments", "ملاحظات"]),
    ],
  ]

  /// `TEMPLATE_ROWS`: the example rows of each kind's template, by column key.
  public static let templateRows: [ImportKind: [[String: String]]] = [
    .contacts: [
      [
        "type": "customer", "name": "Al Noor Trading Co. W.L.L.", "nameAr": "شركة النور للتجارة ذ.م.م",
        "contactPerson": "Ahmad Al-Salem", "email": "accounts@alnoor.example", "phone": "22223333",
        "crNumber": "123456", "governorate": "Hawalli", "area": "Salmiya", "block": "10",
        "street": "Salem Al-Mubarak St", "building": "12", "floor": "3", "unit": "31", "country": "KW",
        "paymentTerms": "30", "openingBalance": "1250.750",
      ],
      [
        "type": "vendor", "name": "Gulf Office Supplies", "nameAr": "مستلزمات الخليج المكتبية",
        "email": "sales@gulfoffice.example", "phone": "+965 6555 1234", "governorate": "Capital",
        "area": "Shuwaikh Industrial", "block": "1", "street": "Street 12", "building": "45", "country": "KW",
        "openingBalance": "320.500",
      ],
    ],
    .products: [
      [
        "name": "Office cleaning (monthly)", "nameAr": "تنظيف المكتب (شهري)", "sku": "SRV-001", "unit": "month",
        "price": "85.000", "description": "Four visits a month", "descriptionAr": "أربع زيارات في الشهر",
        "type": "service",
      ],
      [
        "name": "A4 paper box", "nameAr": "كرتون ورق A4", "sku": "PAP-A4", "unit": "box", "price": "4.750",
        "description": "5 reams of 500 sheets", "descriptionAr": "5 رزم في كل رزمة 500 ورقة", "type": "stock",
        "cost": "3.250", "quantity": "40", "warehouse": "Main store", "reorderLevel": "10",
        "barcode": "2000000000015",
      ],
      [
        "name": "Delivery bags", "nameAr": "أكياس التوصيل", "sku": "BAG-01", "unit": "pcs", "price": "0.100",
        "type": "non-stock", "cost": "0.040",
      ],
    ],
    .opening: [
      ["code": "1000", "account": "Bank – current account", "debit": "15250.500"],
      ["code": "1010", "account": "Petty cash", "debit": "150.000"],
      ["code": "1500", "account": "Furniture and fixtures", "debit": "4200.000"],
      ["code": "3000", "account": "Capital", "credit": "10000.000"],
    ],
    .documents: [
      [
        "number": "INV-1001", "contact": "Al Noor Trading Co. W.L.L.", "date": "15/08/2026", "dueDate": "14/09/2026",
        "amount": "1250.750", "reference": "PO-77",
      ],
      [
        "number": "INV-1002", "contact": "Salmiya Dental Clinic", "date": "02/09/2026", "dueDate": "02/10/2026",
        "amount": "480.000",
      ],
    ],
    .employees: [
      [
        "number": "000101", "name": "Fahad Al-Mutairi", "nameAr": "فهد المطيري", "nationality": "Kuwait",
        "gender": "Male", "birthDate": "14/03/1990", "civilId": "290031412348", "civilIdExpiry": "31/12/2028",
        "department": "Head Office", "jobTitle": "Accountant", "jobTitleAr": "محاسب", "hireDate": "01/02/2022",
        "leaveBalance": "12.5", "basicSalary": "1250.000", "iban": "KW81CBKU0000000000001234560101",
        "phone": "+965 5000 1234", "email": "fahad@example.com",
      ],
      [
        "number": "000102", "name": "Ram Bahadur", "nameAr": "رام بهادور", "nationality": "Nepal", "gender": "Male",
        "birthDate": "02/07/1994", "civilIdExpiry": "15/06/2027", "passportNumber": "PA1234567",
        "passportExpiry": "20/08/2030", "residencyExpiry": "15/06/2027", "department": "Security",
        "jobTitle": "Security Guard", "jobTitleAr": "حارس أمن", "hireDate": "10/09/2023", "leaveBalance": "30",
        "basicSalary": "180.000", "accountNumber": "5407000000000008", "phone": "977-9800000000",
      ],
    ],
  ]

  /// `BILL_TEMPLATE_ROWS`: the example rows of an open bills file.
  public static let billTemplateRows: [[String: String]] = [
    [
      "number": "B-2041", "contact": "Gulf Office Supplies", "date": "20/08/2026", "dueDate": "19/09/2026",
      "amount": "320.500", "reference": "GOS-5531",
    ],
    ["number": "B-2042", "contact": "Boubyan Couriers", "date": "01/09/2026", "amount": "45.000"],
  ]
}

extension ImportPeople {
  /// `NATIONALITIES`: adjectives and other names of the nationalities common in
  /// Kuwait, with their codes (country names come from the platform's CLDR data).
  static let nationalities: [(code: String, alpha3: String, names: [String])] = [
    ("KW", "KWT", ["Kuwaiti", "Kuwaitis", "كويتي"]),
    ("SA", "SAU", ["Saudi", "Saudi Arabian", "KSA", "سعودي", "السعوديه"]),
    ("AE", "ARE", ["Emirati", "UAE", "U.A.E.", "Emirates", "اماراتي", "الامارات"]),
    ("BH", "BHR", ["Bahraini", "بحريني"]),
    ("QA", "QAT", ["Qatari", "قطري"]),
    ("OM", "OMN", ["Omani", "عماني", "سلطنه عمان"]),
    ("EG", "EGY", ["Egyptian", "مصري"]),
    ("IN", "IND", ["Indian", "هندي"]),
    ("NP", "NPL", ["Nepali", "Nepalese", "نيبالي"]),
    ("PH", "PHL", ["Filipino", "Filipina", "Philippine", "فلبيني", "فليبيني"]),
    ("PK", "PAK", ["Pakistani", "باكستاني"]),
    ("LK", "LKA", ["Sri Lankan", "Srilankan", "Srilanka", "سريلانكي", "سيريلانكي"]),
    ("BD", "BGD", ["Bangladeshi", "Bengali", "Bangali", "بنغالي", "بنجلاديشي", "بنغلاديشي"]),
    ("SY", "SYR", ["Syrian", "سوري"]),
    ("JO", "JOR", ["Jordanian", "اردني"]),
    ("LB", "LBN", ["Lebanese", "لبناني"]),
    ("PS", "PSE", ["Palestinian", "Palestine", "فلسطيني", "فلسطين"]),
    ("IQ", "IRQ", ["Iraqi", "عراقي"]),
    ("IR", "IRN", ["Iranian", "Persian", "ايراني"]),
    ("YE", "YEM", ["Yemeni", "Yemenite", "يمني"]),
    ("SD", "SDN", ["Sudanese", "سوداني"]),
    ("SS", "SSD", ["South Sudanese", "جنوب سوداني"]),
    ("ET", "ETH", ["Ethiopian", "اثيوبي", "حبشي"]),
    ("ER", "ERI", ["Eritrean", "اريتري"]),
    ("KE", "KEN", ["Kenyan", "كيني"]),
    ("UG", "UGA", ["Ugandan", "اوغندي"]),
    ("TZ", "TZA", ["Tanzanian", "تنزاني"]),
    ("NG", "NGA", ["Nigerian", "نيجيري"]),
    ("GH", "GHA", ["Ghanaian", "غاني"]),
    ("TD", "TCD", ["Chadian", "تشادي"]),
    ("CM", "CMR", ["Cameroonian", "كاميروني"]),
    ("SN", "SEN", ["Senegalese", "سنغالي"]),
    ("SO", "SOM", ["Somali", "Somalian", "صومالي"]),
    ("MA", "MAR", ["Moroccan", "مغربي"]),
    ("TN", "TUN", ["Tunisian", "تونسي"]),
    ("DZ", "DZA", ["Algerian", "جزائري"]),
    ("LY", "LBY", ["Libyan", "ليبي"]),
    ("AF", "AFG", ["Afghan", "Afghani", "افغاني"]),
    ("ID", "IDN", ["Indonesian", "اندونيسي"]),
    ("MM", "MMR", ["Burmese", "Burma", "Myanmarese", "بورمي"]),
    ("TH", "THA", ["Thai", "تايلندي"]),
    ("VN", "VNM", ["Vietnamese", "فيتنامي"]),
    ("CN", "CHN", ["Chinese", "صيني"]),
    ("TR", "TUR", ["Turkish", "Turkey", "Turk", "تركي"]),
    ("GB", "GBR", ["British", "UK", "U.K.", "England", "English", "بريطاني"]),
    ("US", "USA", ["American", "USA", "U.S.A.", "United States of America", "امريكي", "امريكا"]),
    ("CA", "CAN", ["Canadian", "كندي"]),
    ("AU", "AUS", ["Australian", "استرالي"]),
    ("FR", "FRA", ["French", "فرنسي"]),
    ("DE", "DEU", ["German", "الماني"]),
    ("RU", "RUS", ["Russian", "روسي"]),
    ("KR", "KOR", ["Korean", "South Korean", "كوري"]),
    ("BT", "BTN", ["Bhutanese", "بوتاني"]),
    ("MG", "MDG", ["Malagasy", "Madagascan", "مدغشقري"]),
    ("RW", "RWA", ["Rwandan", "رواندي"]),
    ("BI", "BDI", ["Burundian", "بوروندي"]),
    ("ZW", "ZWE", ["Zimbabwean", "زيمبابوي"]),
    ("SL", "SLE", ["Sierra Leonean", "سيراليوني"]),
    ("CI", "CIV", ["Ivorian", "Ivory Coast", "Cote d Ivoire", "ايفواري"]),
    ("BJ", "BEN", ["Beninese", "بنيني"]),
    ("TG", "TGO", ["Togolese", "توغولي"]),
    ("ML", "MLI", ["Malian", "مالي"]),
    ("NE", "NER", ["Nigerien", "النيجر"]),
    ("MR", "MRT", ["Mauritanian", "موريتاني"]),
    ("DJ", "DJI", ["Djiboutian", "جيبوتي"]),
    ("KM", "COM", ["Comorian", "قمري"]),
  ]

  /// `JOB_TITLES`: common job titles in Kuwait (other English spellings after the
  /// first) with their Arabic.
  static let jobTitles: [(en: [String], ar: String)] = [
    (["Security Guard", "Guard", "Security", "Security Gaurd"], "حارس أمن"),
    (["Security Officer"], "مسؤول أمن"),
    (["Security Supervisor"], "مشرف أمن"),
    (["Supervisor"], "مشرف"),
    (["Watchman", "Gatekeeper", "Natoor", "Natour"], "ناطور"),
    (["Cleaner", "Cleaning Worker", "Cleaning Labour", "Janitor"], "عامل نظافة"),
    (["Housekeeper", "Housekeeping"], "عامل تدبير منزلي"),
    (["Valet", "Valet Parking", "Valet Driver", "Valet Parking Attendant"], "عامل صف سيارات"),
    (["Parking Attendant"], "عامل مواقف"),
    (["Driver", "Light Driver"], "سائق"),
    (["Bus Driver"], "سائق حافلة"),
    (["Heavy Driver", "Heavy Vehicle Driver", "Truck Driver"], "سائق مركبة ثقيلة"),
    (["Labourer", "Laborer", "Labour", "Labor", "Worker", "General Worker"], "عامل"),
    (["Helper", "Assistant"], "مساعد"),
    (["Office Boy", "Tea Boy", "Farrash"], "فرّاش"),
    (["Messenger", "Courier"], "مراسل"),
    (["Gardener", "Farmer"], "مزارع"),
    (["Cook", "Chef"], "طباخ"),
    (["Waiter"], "نادل"),
    (["Technician"], "فني"),
    (["Maintenance Technician", "Maintenance"], "فني صيانة"),
    (["AC Technician", "A/C Technician", "Air Conditioning Technician"], "فني تكييف"),
    (["CCTV Technician", "Camera Technician"], "فني كاميرات مراقبة"),
    (["Electrician"], "كهربائي"),
    (["Plumber"], "سبّاك"),
    (["Welder"], "لحّام"),
    (["Carpenter"], "نجّار"),
    (["Painter"], "صبّاغ"),
    (["Mason"], "بنّاء"),
    (["Mechanic"], "ميكانيكي"),
    (["Foreman"], "رئيس عمال"),
    (["Forklift Operator"], "مشغل رافعة شوكية"),
    (["Storekeeper", "Store Keeper", "Warehouse Keeper"], "أمين مخزن"),
    (["Mandoop", "Mandoob", "Mandub", "Mandob", "Representative", "Government Relations Officer", "PRO"], "مندوب"),
    (["Accountant"], "محاسب"),
    (["Senior Accountant"], "محاسب أول"),
    (["Chief Accountant"], "رئيس الحسابات"),
    (["Cashier"], "أمين صندوق"),
    (["Auditor", "Internal Auditor"], "مدقق حسابات"),
    (["HR Officer", "Human Resources Officer"], "مسؤول موارد بشرية"),
    (["HR", "Human Resources"], "الموارد البشرية"),
    (["HR Manager", "Human Resources Manager"], "مدير الموارد البشرية"),
    (["IT", "Information Technology", "IT Officer", "IT Specialist"], "تقنية المعلومات"),
    (["IT Support", "IT Technician"], "دعم فني"),
    (["Programmer", "Developer", "Software Developer"], "مبرمج"),
    (["Sales", "Sales Executive", "Sales Officer"], "مبيعات"),
    (["Salesman", "Sales Representative", "Salesperson"], "مندوب مبيعات"),
    (["Sales Manager"], "مدير المبيعات"),
    (["Marketing", "Marketing Officer"], "تسويق"),
    (["Secretary"], "سكرتير"),
    (["Receptionist"], "موظف استقبال"),
    (["Clerk", "Office Clerk"], "كاتب"),
    (["Data Entry", "Data Entry Operator"], "مدخل بيانات"),
    (["Administrator", "Admin", "Administrative Officer", "Admin Officer"], "إداري"),
    (["Admin Assistant", "Administrative Assistant"], "مساعد إداري"),
    (["Coordinator"], "منسق"),
    (["Purchasing Officer", "Purchaser", "Buyer"], "مسؤول مشتريات"),
    (["Legal Advisor", "Legal Counsel", "Lawyer"], "مستشار قانوني"),
    (["Engineer"], "مهندس"),
    (["Civil Engineer"], "مهندس مدني"),
    (["Nurse"], "ممرض"),
    (["Manager"], "مدير"),
    (["General Manager", "GM"], "المدير العام"),
    (["Operations Manager"], "مدير العمليات"),
    (["Finance Manager", "Financial Manager"], "المدير المالي"),
    (["Project Manager"], "مدير مشروع"),
    (["CEO", "Chief Executive Officer", "Chief Executive"], "الرئيس التنفيذي"),
    (["Chairman"], "رئيس مجلس الإدارة"),
  ]
}

extension ImportFile {
  /// Windows-1256 (Windows Arabic), bytes 0x80 to 0xFF, as `TextDecoder('windows-1256')` reads them.
  static let windows1256: [UInt16] = [
    0x20AC, 0x067E, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, 0x02C6, 0x2030, 0x0679, 0x2039, 0x0152, 0x0686,
    0x0698, 0x0688, 0x06AF, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, 0x06A9, 0x2122, 0x0691, 0x203A,
    0x0153, 0x200C, 0x200D, 0x06BA, 0x00A0, 0x060C, 0x00A2, 0x00A3, 0x00A4, 0x00A5, 0x00A6, 0x00A7, 0x00A8, 0x00A9,
    0x06BE, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x00AF, 0x00B0, 0x00B1, 0x00B2, 0x00B3, 0x00B4, 0x00B5, 0x00B6, 0x00B7,
    0x00B8, 0x00B9, 0x061B, 0x00BB, 0x00BC, 0x00BD, 0x00BE, 0x061F, 0x06C1, 0x0621, 0x0622, 0x0623, 0x0624, 0x0625,
    0x0626, 0x0627, 0x0628, 0x0629, 0x062A, 0x062B, 0x062C, 0x062D, 0x062E, 0x062F, 0x0630, 0x0631, 0x0632, 0x0633,
    0x0634, 0x0635, 0x0636, 0x00D7, 0x0637, 0x0638, 0x0639, 0x063A, 0x0640, 0x0641, 0x0642, 0x0643, 0x00E0, 0x0644,
    0x00E2, 0x0645, 0x0646, 0x0647, 0x0648, 0x00E7, 0x00E8, 0x00E9, 0x00EA, 0x00EB, 0x0649, 0x064A, 0x00EE, 0x00EF,
    0x064B, 0x064C, 0x064D, 0x064E, 0x00F4, 0x064F, 0x0650, 0x00F7, 0x0651, 0x00F9, 0x0652, 0x00FB, 0x00FC, 0x200E,
    0x200F, 0x06D2,
  ]
}

#!/usr/bin/env bash
# Screenshots of the iPhone app, to review its screens without a device.
#
# Installs the app on a booted simulator and, for each case below, launches
# it in preview mode (App/Preview/PreviewMode.swift: a made-up owner and
# company, no account, no network) on a page and an overlay, light or dark,
# in English or Arabic; waits for it to settle; saves a screenshot; quits it.
#
# usage: screenshots.sh <MahamOne.app> [output folder]   (default: screenshots)
#        screenshots.sh --pick-device   the iPhone to use, as "<udid><tab><name, iOS x.y>":
#                                       the iPhone 17 Pro, else the newest iPhone on iOS 26+
#        screenshots.sh --list          the cases
#
# The app is a Debug build for the simulator (preview mode isn't in Release):
#   xcodebuild build -project MahamOne.xcodeproj -scheme MahamOne -configuration Debug \
#     -destination "id=$UDID" -derivedDataPath DerivedData CODE_SIGNING_ALLOWED=NO
#   → DerivedData/Build/Products/Debug-iphonesimulator/MahamOne.app
#
# From the environment:
#   DEVICE   the simulator's UDID (default: the booted one)
#   SETTLE   seconds to wait after each launch (default 5)
#   ONLY     only the cases whose name matches this regular expression
#
# It starts the app afresh on that simulator: the app is reinstalled, the
# status bar set to 9:41, and the simulator's Keychain emptied before the
# sign-in case (which signs every app on it out). Use a simulator kept for this.
#
# Menus and sheets are opened with a tap, which needs AXe
# (brew install cameroncooke/axe/axe). Without it, such a case shows the page
# and is marked "page only".
#
# Writes <case>.png for each case, and cases.tsv: case, result, what it shows.
# Exits 1 if a case failed.
set -uo pipefail

# name | label to tap after launching ("label~seconds" waits that long after; "~seconds" only waits;
#   "seconds~label~seconds" also waits before the tap; ">" between taps made one after another;
#   "#name" taps the control with that accessibility identifier instead of a label;
#   "swipe:x1,y1,x2,y2[,seconds]" drags a finger between two points, in points)
#   | what it shows | launch arguments
P="-MahamPreview 1"
CASES=(
  "home-light-en||Home, light, English|$P -MahamRoute / -MahamScheme light -MahamLanguage en"
  "home-dark-en||Home, dark, English|$P -MahamRoute / -MahamScheme dark -MahamLanguage en"
  "home-light-ar||Home, light, Arabic|$P -MahamRoute / -MahamScheme light -MahamLanguage ar"
  "home-dark-ar||Home, dark, Arabic|$P -MahamRoute / -MahamScheme dark -MahamLanguage ar"
  "today-bottom-light-en||Today, scrolled to the money|$P -MahamRoute / -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "sales-light-en||The Sales tab|$P -MahamRoute /tab/sales -MahamScheme light -MahamLanguage en"
  "sales-light-ar||The Sales tab, Arabic (right to left)|$P -MahamRoute /tab/sales -MahamScheme light -MahamLanguage ar"
  "people-tab-light-en||The People tab|$P -MahamRoute /tab/people -MahamScheme light -MahamLanguage en"
  "more-light-en||The More tab|$P -MahamRoute /tab/more -MahamScheme light -MahamLanguage en"
  "more-dark-ar||The More tab, dark, Arabic|$P -MahamRoute /tab/more -MahamScheme dark -MahamLanguage ar"
  "more-bottom-light-en||The More tab, the end of it|$P -MahamRoute /tab/more -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "purchases-light-en||Purchases, a list from More|$P -MahamRoute /menu/purchases -MahamScheme light -MahamLanguage en"
  "haptics-light-en||Settings, Haptics: how strong, and each kind to feel|$P -MahamRoute /settings/haptics -MahamScheme light -MahamLanguage en"
  "haptics-dark-ar||Settings, Haptics, dark, Arabic|$P -MahamRoute /settings/haptics -MahamScheme dark -MahamLanguage ar"
  "invoices-tip-light-en||The invoices list the first time: the tip about swipes|$P -MahamRoute /invoices -MahamScheme light -MahamLanguage en -hint.swipe NO"
  "invoices-swiped-main-light-en|swipe:60,590,170,590,0.5~2|An invoice's row swiped towards the end: its main action|$P -MahamRoute /invoices -MahamScheme light -MahamLanguage en -hint.swipe YES"
  "invoices-swiped-others-light-en|swipe:340,590,200,590,0.5~2|An invoice's row swiped towards the start: a reminder, WhatsApp|$P -MahamRoute /invoices -MahamScheme light -MahamLanguage en -hint.swipe YES"
  "invoices-swiped-light-ar|swipe:340,590,220,590,0.5~2|An invoice's row swiped towards the end in Arabic (right to left)|$P -MahamRoute /invoices -MahamScheme light -MahamLanguage ar -hint.swipe YES"
  "clients-swiped-light-en|swipe:340,450,200,450,0.5~2|A client's row swiped towards the start: Call, WhatsApp|$P -MahamRoute /clients -MahamScheme light -MahamLanguage en -hint.swipe YES"
  "employees-swiped-light-en|swipe:60,675,170,675,0.5~2|An employee's row swiped towards the end: Record leave|$P -MahamRoute /employees -MahamScheme light -MahamLanguage en -hint.swipe YES"
  "invoice-new-folds-light-en|More details~2|New invoice: its number, reference, delivery and currency opened|$P -MahamRoute /invoices/new -MahamScheme light -MahamLanguage en"
  "invoice-new-recent-light-en|Choose a client…~3|New invoice: the clients invoiced lately first|$P -MahamRoute /invoices/new -MahamScheme light -MahamLanguage en"
  "invoice-new-folds-light-ar||New invoice, Arabic: only what is needed first|$P -MahamRoute /invoices/new -MahamScheme light -MahamLanguage ar"
  "payment-new-folds-light-en||A payment received: only what is needed first|$P -MahamRoute /payments/new -MahamScheme light -MahamLanguage en"
  "item-new-folds-light-en||New item: name, price and type first|$P -MahamRoute /products?new=1 -MahamScheme light -MahamLanguage en"
  "client-new-folds-light-en||New client: name, phone and people first|$P -MahamRoute /clients/new -MahamScheme light -MahamLanguage en"
  "employee-new-folds-light-en||New employee: who, job and pay first|$P -MahamRoute /employees/new -MahamScheme light -MahamLanguage en"
  "settings-team-light-en||Settings, Team: each member's switch for Maham Tasks|$P -MahamRoute /settings/team -MahamScheme light -MahamLanguage en"
  "settings-team-dark-ar||Settings, Team, dark, Arabic|$P -MahamRoute /settings/team -MahamScheme dark -MahamLanguage ar"
  "settings-list-light-en||Settings, its sections in groups|$P -MahamRoute /settings -MahamScheme light -MahamLanguage en"
  "create-light-en|@364,84~2|What Today's + makes|$P -MahamRoute / -MahamScheme light -MahamLanguage en"
  "create-invoice-light-en|@364,84~2>New invoice~3|A new invoice opened from Today's +: no tab bar|$P -MahamRoute / -MahamScheme light -MahamLanguage en"
  "assistant-report-light-en|~3|The assistant: the daily report, English|$P -MahamRoute / -MahamOverlay report -MahamScheme light -MahamLanguage en"
  "assistant-typing-light-en|~6|The assistant's box with the keyboard and its Done button|$P -MahamRoute / -MahamOverlay report -MahamFocus 0 -MahamScheme light -MahamLanguage en"
  "assistant-typing-dark-ar|~6|The assistant's box with the keyboard and its Done button, dark, Arabic|$P -MahamRoute / -MahamOverlay report -MahamFocus 0 -MahamScheme dark -MahamLanguage ar"
  "assistant-writing-light-en|~3|The assistant: an answer half written out, English|$P -MahamRoute / -MahamOverlay chat -MahamWriting 0.55 -MahamScheme light -MahamLanguage en"
  "assistant-writing-light-ar|~3|The assistant: an answer half written out, Arabic|$P -MahamRoute / -MahamOverlay chat -MahamWriting 0.55 -MahamScheme light -MahamLanguage ar"
  "assistant-written-light-en|~3|The assistant: the same answer, all there|$P -MahamRoute / -MahamOverlay chat -MahamScheme light -MahamLanguage en"
  "assistant-voice-light-en|~3|The assistant listening, English|$P -MahamRoute / -MahamOverlay voice -MahamScheme light -MahamLanguage en"
  "assistant-answer-light-en|~3|The assistant: an answer with the company's figures, English|$P -MahamRoute / -MahamOverlay answer -MahamScheme light -MahamLanguage en"
  "assistant-guide-light-en|~3|The assistant: one step at a time, over the tabs, English|$P -MahamRoute / -MahamOverlay guide -MahamScheme light -MahamLanguage en"
  "assistant-help-light-en|~3|The assistant: what it can do, English|$P -MahamRoute / -MahamOverlay answer -MahamAsk help -MahamScheme light -MahamLanguage en"
  "assistant-help-light-ar|~3|The assistant: what it can do, Arabic|$P -MahamRoute / -MahamOverlay answer -MahamAsk ساعدني -MahamScheme light -MahamLanguage ar"
  "assistant-papers-light-en|~3|The assistant: papers expiring soon, English|$P -MahamRoute / -MahamOverlay answer -MahamAsk what_is_expiring_soon -MahamScheme light -MahamLanguage en"
  "assistant-papers-light-ar|~3|The assistant: papers expiring soon, Arabic|$P -MahamRoute / -MahamOverlay answer -MahamAsk ما_الذي_ينتهي_قريباً؟ -MahamScheme light -MahamLanguage ar"
  "assistant-balance-light-en|~3|The assistant: one client's balance, English|$P -MahamRoute / -MahamOverlay answer -MahamAsk how_much_does_blue_harbour_owe -MahamScheme light -MahamLanguage en"
  "assistant-balance-light-ar|~3|The assistant: one client's balance, Arabic|$P -MahamRoute / -MahamOverlay answer -MahamAsk كم_على_مقهى_الميناء_الأزرق -MahamScheme light -MahamLanguage ar"
  "assistant-profit-light-en|~3|The assistant: this month's profit, English|$P -MahamRoute / -MahamOverlay answer -MahamAsk what_is_our_profit -MahamScheme light -MahamLanguage en"
  "assistant-paid-light-en|~4|The assistant: a payment for a named invoice, filled in|$P -MahamRoute / -MahamOverlay answer -MahamAsk blue_harbour_paid_invoice_107_by_transfer -MahamScheme light -MahamLanguage en"
  "assistant-over-light-en|~3|The assistant: more was said than is left on the invoice|$P -MahamRoute / -MahamOverlay answer -MahamAsk blue_harbour_paid_5000_kd_for_invoice_107 -MahamScheme light -MahamLanguage en"
  "assistant-over-light-ar|~3|The assistant: more was said than is left on the invoice, Arabic|$P -MahamRoute / -MahamOverlay answer -MahamAsk دفعوا_فاتورة_107_5000_دينار -MahamScheme light -MahamLanguage ar"
  "assistant-leave-light-en|~5|The assistant: leave filled in on its page|$P -MahamRoute / -MahamOverlay answer -MahamAsk yousef_is_on_sick_leave_from_sunday_for_3_days -MahamScheme light -MahamLanguage en"
  "assistant-loan-light-ar|~5|The assistant: a staff loan filled in on its page, Arabic|$P -MahamRoute / -MahamOverlay answer -MahamAsk سجل_سلفة_600_دينار_ليوسف_على_6_شهور -MahamScheme light -MahamLanguage ar"
  "assistant-stock-light-en|~3|The assistant: how many of an item are on hand|$P -MahamRoute / -MahamOverlay answer -MahamAsk how_many_chairs_do_we_have -MahamScheme light -MahamLanguage en"
  "assistant-convert-light-en|~4|The assistant: a quote to turn into an invoice|$P -MahamRoute / -MahamOverlay answer -MahamAsk convert_the_quote_for_northwind_to_an_invoice -MahamScheme light -MahamLanguage en"
  "assistant-report-light-ar|~3|The assistant: the daily report, Arabic|$P -MahamRoute / -MahamOverlay report -MahamScheme light -MahamLanguage ar"
  "assistant-voice-light-ar|~3|The assistant listening, Arabic|$P -MahamRoute / -MahamOverlay voice -MahamScheme light -MahamLanguage ar"
  "assistant-answer-light-ar|~3|The assistant: an answer with the company's figures, Arabic|$P -MahamRoute / -MahamOverlay answer -MahamScheme light -MahamLanguage ar"
  "assistant-guide-light-ar|~3|The assistant: one step at a time, over the tabs, Arabic|$P -MahamRoute / -MahamOverlay guide -MahamScheme light -MahamLanguage ar"
  "assistant-report-dark-en|~3|The assistant: the daily report, dark|$P -MahamRoute / -MahamOverlay report -MahamScheme dark -MahamLanguage en"
  "assistant-voice-dark-en|~3|The assistant listening, dark|$P -MahamRoute / -MahamOverlay voice -MahamScheme dark -MahamLanguage en"
  "assistant-bar-light-en||The assistant's bar over the tabs, on a list|$P -MahamRoute /clients -MahamScheme light -MahamLanguage en"
  "assistant-bar-dark-ar||The assistant's bar over the tabs, on a list, dark, Arabic|$P -MahamRoute /clients -MahamScheme dark -MahamLanguage ar"
  "search-light-en||Search|$P -MahamOverlay search -MahamScheme light -MahamLanguage en"
  "invoices-light-en||The invoices list|$P -MahamRoute /invoices -MahamScheme light -MahamLanguage en"
  "invoice-light-en||An invoice|$P -MahamRoute /invoices/p-inv-2 -MahamScheme light -MahamLanguage en"
  "bills-light-ar||The bills list, Arabic|$P -MahamRoute /bills -MahamScheme light -MahamLanguage ar"
  "invoices-void-light-en||Invoices on the Void tab: every tab counted, All too, and nothing matches these filters|$P -MahamRoute /invoices?status=void -MahamScheme light -MahamLanguage en"
  "sales-orders-light-en||Sales orders: a confirmed order says Not delivered|$P -MahamRoute /sales-orders -MahamScheme light -MahamLanguage en"
  "bill-summary-light-en||A bill's summary: bill date, due date, the vendor's references, Paid at zero (scrolled)|$P -MahamRoute /bills/p-bl-1 -MahamScheme light -MahamLanguage en -MahamScroll 0.25"
  "sales-order-summary-light-en||A sales order: Not delivered, and Confirmed rather than Sent (scrolled)|$P -MahamRoute /sales-orders/p-so-1 -MahamScheme light -MahamLanguage en -MahamScroll 0.45"
  "products-swiped-light-en|swipe:60,610,170,610,0.5~2|Items: a row swiped to Adjust stock|$P -MahamRoute /products -MahamScheme light -MahamLanguage en -hint.swipe YES"
  "products-light-en||Items|$P -MahamRoute /products -MahamScheme light -MahamLanguage en"
  "inventory-light-en||Inventory|$P -MahamRoute /inventory -MahamScheme light -MahamLanguage en"
  "clients-light-en||Clients|$P -MahamRoute /clients -MahamScheme light -MahamLanguage en"
  "client-light-en||A client|$P -MahamRoute /clients/p-cl-2 -MahamScheme light -MahamLanguage en"
  "payments-light-en||Payments received|$P -MahamRoute /payments -MahamScheme light -MahamLanguage en"
  "cheques-light-en||Cheques|$P -MahamRoute /cheques -MahamScheme light -MahamLanguage en"
  "expenses-light-en||Expenses|$P -MahamRoute /expenses -MahamScheme light -MahamLanguage en"
  "cheques-issued-week-light-en||Cheques: search's 'Issued cheques due this week' (tab and filter from the address)|$P -MahamRoute /cheques?tab=issued&filter=week -MahamScheme light -MahamLanguage en"
  "products-low-light-en||Items: search's 'Low stock' (the filter from the address)|$P -MahamRoute /products?filter=low -MahamScheme light -MahamLanguage en"
  "pipeline-light-en||CRM pipeline|$P -MahamRoute /crm -MahamScheme light -MahamLanguage en"
  "compliance-light-en||Compliance documents|$P -MahamRoute /compliance/documents -MahamScheme light -MahamLanguage en"
  "files-light-en||Files: every file kept with the company's records|$P -MahamRoute /files -MahamScheme light -MahamLanguage en"
  "letters-light-en||Letters: issued and draft, to print|$P -MahamRoute /people/letters -MahamScheme light -MahamLanguage en"
  "letter-draft-light-en|Drafts~2>Mona Farouk · Employment certificate · Made when they joined~3|A draft letter opened: its text filled from the employee's record|$P -MahamRoute /people/letters -MahamScheme light -MahamLanguage en"
  "prospects-light-ar||CRM prospects, Arabic|$P -MahamRoute /crm/prospects -MahamScheme light -MahamLanguage ar"
  "directory-light-ar||People directory, Arabic|$P -MahamRoute /people/directory -MahamScheme light -MahamLanguage ar"
  "compliance-vehicles-light-en||Compliance: vehicles|$P -MahamRoute /compliance/vehicles -MahamScheme light -MahamLanguage en"
  "updates-light-en||Updates|$P -MahamRoute /notifications -MahamScheme light -MahamLanguage en"
  "settings-light-en||Settings|$P -MahamRoute /settings -MahamScheme light -MahamLanguage en"
  "books-light-en||Books dashboard|$P -MahamRoute /books -MahamScheme light -MahamLanguage en"
  "accounts-light-en||Chart of accounts|$P -MahamRoute /accounts -MahamScheme light -MahamLanguage en"
  "reports-light-en||Reports, every report by its group|$P -MahamRoute /reports -MahamScheme light -MahamLanguage en"
  "reports-light-ar||Reports, Arabic|$P -MahamRoute /reports -MahamScheme light -MahamLanguage ar"
  "pnl-light-en||Profit and loss|$P -MahamRoute /reports/profit-and-loss -MahamScheme light -MahamLanguage en"
  "banking-light-en||Banking|$P -MahamRoute /banking -MahamScheme light -MahamLanguage en"
  "employees-light-en||Employees|$P -MahamRoute /employees -MahamScheme light -MahamLanguage en"
  "employee-new-files-light-en||New employee form: the personnel file at its end, saved with the employee (scrolled)|$P -MahamRoute /employees/new -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "employee-new-light-ar||New employee form, Arabic: the nationality picker, Kuwait first|$P -MahamRoute /employees/new -MahamScheme light -MahamLanguage ar"
  "payroll-light-en||Payroll|$P -MahamRoute /payroll -MahamScheme light -MahamLanguage en"
  "leave-light-en||Payroll: leave|$P -MahamRoute /payroll/leave -MahamScheme light -MahamLanguage en"
  "loans-light-ar||Payroll: loans, Arabic|$P -MahamRoute /payroll/loans -MahamScheme light -MahamLanguage ar"
  "calendar-light-en||Compliance: the calendar|$P -MahamRoute /compliance -MahamScheme light -MahamLanguage en"
  "people-light-ar||People overview, Arabic|$P -MahamRoute /people -MahamScheme light -MahamLanguage ar"
  "invoice-new-light-en||New invoice form|$P -MahamRoute /invoices/new -MahamScheme light -MahamLanguage en"
  "invoice-new-more-light-en|@364,84~2|New invoice form: its other ways to save|$P -MahamRoute /invoices/new -MahamScheme light -MahamLanguage en"
  "bill-new-files-light-en||New bill form: its totals and attachments, saved with the bill (scrolled)|$P -MahamRoute /bills/new -MahamScheme light -MahamLanguage en -MahamScroll 0.7"
  "invoice-edit-light-ar||Editing an invoice, Arabic|$P -MahamRoute /invoices/p-inv-4/edit -MahamScheme light -MahamLanguage ar"
  "typing-client-light-en|~5|A form's box with the keyboard and its Done button|$P -MahamRoute /clients/new -MahamFocus 0 -MahamScheme light -MahamLanguage en"
  "typing-chat-light-en|~6|Team chat's box with the keyboard, Done above it|$P -MahamDepartment tasks -MahamRoute /chat -MahamFocus 0 -MahamScheme light -MahamLanguage en"
  "typing-expense-light-ar|~5|A form's number box with the keyboard and its Done button, Arabic|$P -MahamRoute /expenses?new=1 -MahamFocus 0 -MahamScheme light -MahamLanguage ar"
  "client-new-light-en||New client form|$P -MahamRoute /clients/new -MahamScheme light -MahamLanguage en"
  "client-address-light-en||Editing a client: the Kuwaiti address (scrolled)|$P -MahamRoute /clients/p-ct-cl-4/edit -MahamScheme light -MahamLanguage en -MahamScroll 0.33"
  "client-address-light-ar||Editing a client: the Kuwaiti address, Arabic (scrolled)|$P -MahamRoute /clients/p-ct-cl-4/edit -MahamScheme light -MahamLanguage ar -MahamScroll 0.33"
  "item-new-light-en||New item form|$P -MahamRoute /products?new=1 -MahamScheme light -MahamLanguage en"
  "item-new-pictures-light-en||New item form: its pictures, saved with the item (scrolled)|$P -MahamRoute /products?new=1 -MahamScheme light -MahamLanguage en -MahamScroll 0.5"
  "compliance-dark-ar||Compliance documents, dark, Arabic|$P -MahamRoute /compliance/documents -MahamScheme dark -MahamLanguage ar"
  "client-address-dark-en||Editing a client: the Kuwaiti address, dark (scrolled)|$P -MahamRoute /clients/p-ct-cl-4/edit -MahamScheme dark -MahamLanguage en -MahamScroll 0.33"
  "item-new-pictures-dark-ar||New item form: its pictures, dark, Arabic (scrolled)|$P -MahamRoute /products?new=1 -MahamScheme dark -MahamLanguage ar -MahamScroll 0.5"
  "journal-new-light-en||New journal|$P -MahamRoute /journals/new -MahamScheme light -MahamLanguage en"
  "assets-light-en||Fixed assets: the register|$P -MahamRoute /assets -MahamScheme light -MahamLanguage en"
  "asset-new-files-light-en||New asset form: notes and files, saved with the asset (scrolled)|$P -MahamRoute /assets/new -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "adjust-new-light-en||Stock adjustment form|$P -MahamRoute /inventory/adjustments/new -MahamScheme light -MahamLanguage en"
  "payment-new-light-en||Recording a payment received|$P -MahamRoute /payments/new -MahamScheme light -MahamLanguage en"
  "payment-new-files-light-en||Recording a payment received: its attachments and the invoices it pays (scrolled)|$P -MahamRoute /payments/new -MahamScheme light -MahamLanguage en -MahamScroll 0.8"
  "payment-view-light-en||A cheque payment made, with its actions|$P -MahamRoute /payments-made/p-pay-3 -MahamScheme light -MahamLanguage en"
  "recurring-new-light-en||New recurring invoice|$P -MahamRoute /recurring/new -MahamScheme light -MahamLanguage en"
  "expense-new-light-ar||Recording an expense, Arabic|$P -MahamRoute /expenses?new=1 -MahamScheme light -MahamLanguage ar"
  "setup-light-en||Add a company|$P -MahamRoute /setup -MahamScheme light -MahamLanguage en"
  "invoice-pdf-light-en|View PDF~70|An invoice's PDF, made on the iPhone by the web's renderer|$P -MahamRoute /invoices/p-inv-2 -MahamScheme light -MahamLanguage en"
  "invoice-pdf-light-ar|عرض PDF~70|The same PDF from the Arabic app|$P -MahamRoute /invoices/p-inv-2 -MahamScheme light -MahamLanguage ar"
  "payslips-light-en|Payslips~2>A4~70|Payslips printed by the web's print page, on the iPhone|$P -MahamRoute /payroll/runs/p-pe-run-1 -MahamScheme light -MahamLanguage en"
  "payslip-paper-light-en|Payslips~2|Payslips ask for A4 or A5 first, as the web's print page does|$P -MahamRoute /payroll/runs/p-pe-run-1 -MahamScheme light -MahamLanguage en"
  "pnl-print-light-en|@364,84~2>Print~70|Profit and loss printed with the web's report layout|$P -MahamRoute /reports/profit-and-loss -MahamScheme light -MahamLanguage en"
  "backup-light-en||Backup & data|$P -MahamRoute /settings/data -MahamScheme light -MahamLanguage en"
  "settings-accounting-light-en||Settings: Accounting, the current financial year and each posting's account (scrolled)|$P -MahamRoute /settings/accounting -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "settings-emails-light-en||Settings: email templates, their placeholders and Restore default|$P -MahamRoute /settings/emails -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "settings-documents-light-en||Settings: invoice defaults, the default currency and paper size|$P -MahamRoute /settings/documents -MahamScheme light -MahamLanguage en"
  "approvals-light-en||Approval requests, with their decisions|$P -MahamRoute /approvals -MahamScheme light -MahamLanguage en"
  "labels-light-en|~45|Item labels, laid out by the web's labels page|$P -MahamRoute /products/labels -MahamScheme light -MahamLanguage en"
  "labels-print-light-en|40~Print~20|Printing labels at their real size|$P -MahamRoute /products/labels -MahamScheme light -MahamLanguage en"
  "products-print-light-en|@311,84~2>Print~3|The items list's Print menu|$P -MahamRoute /products -MahamScheme light -MahamLanguage en"
  "item-qr-light-en|Mesh office chair~3|An item's QR code, with Print label|$P -MahamRoute /products -MahamScheme light -MahamLanguage en"
  "invoice-send-light-en|Send~2>Send by email~2|An invoice's email: titled with its number, the PDF attached by Mail|$P -MahamRoute /invoices/p-inv-2 -MahamScheme light -MahamLanguage en"
  "invoice-whatsapp-light-en|Send~2>WhatsApp~2|An invoice on WhatsApp: the mobile number and the message's language as the website's|$P -MahamRoute /invoices/p-inv-2 -MahamScheme light -MahamLanguage en"
  "client-more-light-en|@311,84~3|A client's More menu: new records for them, archive, delete|$P -MahamRoute /clients/p-cl-1 -MahamScheme light -MahamLanguage en"
  "cheque-print-light-en|~100|A cheque issued, ready to print on its Burgan Bank leaf|$P -MahamRoute /payments-made/p-ct-pay-9/cheque -MahamScheme light -MahamLanguage en"
  "cheque-print-light-ar|~45|The same, Arabic|$P -MahamRoute /payments-made/p-ct-pay-9/cheque -MahamScheme light -MahamLanguage ar"
  "cheque-printing-light-en|40~Print cheque~20|Printing the cheque at its real size|$P -MahamRoute /payments-made/p-ct-pay-9/cheque -MahamScheme light -MahamLanguage en"
  "inventory-history-link-light-en|~8|Inventory opened by the address /inventory?tab=history, on its History tab|$P -MahamRoute /inventory?tab=history -MahamScheme light -MahamLanguage en"
  "inventory-warehouses-link-light-en|~8|Inventory opened by the address /inventory?tab=warehouses|$P -MahamRoute /inventory?tab=warehouses -MahamScheme light -MahamLanguage en"
  "inventory-stock-link-light-en|~8|Inventory opened by the address /inventory?tab=stock|$P -MahamRoute /inventory?tab=stock -MahamScheme light -MahamLanguage en"
  "letter-template-link-light-en|~3|The address of a new letter template: the templates page with the New template form open|$P -MahamRoute /people/letters/templates/new?kind=salary_certificate -MahamScheme light -MahamLanguage en"
  "cheque-layouts-light-en|~90|Cheque layouts edited: the web's leaf with a sample cheque, then the measurements|$P -MahamRoute /cheques/layouts -MahamScheme light -MahamLanguage en"
  "cheque-test-light-en|~100|The Burgan Bank layout's test print, with this printer's nudges|$P -MahamRoute /cheques/test-print?bank=BRGN -MahamScheme light -MahamLanguage en"
  "import-light-en||Import data: the kinds of spreadsheet, the file, the columns|$P -MahamRoute /settings/import -MahamScheme light -MahamLanguage en"
  "import-light-ar||Import data, Arabic|$P -MahamRoute /settings/import -MahamScheme light -MahamLanguage ar"
  "costings-light-en||Manpower costings|$P -MahamRoute /people/costing -MahamScheme light -MahamLanguage en"
  "costing-light-en||A manpower costing: posts, the cost basis, the quote|$P -MahamRoute /people/costing/p-pe-cs-1 -MahamScheme light -MahamLanguage en"
  "costing-light-ar||The same costing, Arabic|$P -MahamRoute /people/costing/p-pe-cs-1 -MahamScheme light -MahamLanguage ar"
  "auditor-pack-light-en||The auditor pack: the year, the language, Download ZIP|$P -MahamRoute /reports/auditor-pack -MahamScheme light -MahamLanguage en"
  "payrun-light-en||A pay run, with salary approval and its actions|$P -MahamRoute /payroll/runs/p-pe-run-1 -MahamScheme light -MahamLanguage en"
  "employees-light-ar||Employees, Arabic: Import, Add documents, Add photos|$P -MahamRoute /employees -MahamScheme light -MahamLanguage ar"
  "bulk-files-light-en|@311,84~2>Add documents~3|Adding many employees' documents at once|$P -MahamRoute /employees -MahamScheme light -MahamLanguage en"
  "books-light-ar||Books dashboard, Arabic: the overview and the setup checklist|$P -MahamRoute /books -MahamScheme light -MahamLanguage ar"
  "books-dark-en||Books dashboard, dark|$P -MahamRoute /books -MahamScheme dark -MahamLanguage en"
  "updates-light-ar||Updates, Arabic|$P -MahamRoute /notifications -MahamScheme light -MahamLanguage ar"
  "ai-settings-light-en||The AI assistant's settings|$P -MahamRoute /settings/ai -MahamScheme light -MahamLanguage en"
  "stock-count-light-en||A stock count, with Import counts|$P -MahamRoute /inventory/count -MahamScheme light -MahamLanguage en"
  "tasks-light-en||Maham Tasks|$P -MahamDepartment tasks -MahamScheme light -MahamLanguage en"
  "tasks-home-light-en||Maham Tasks: Home, the tiles and workload|$P -MahamDepartment tasks -MahamRoute /dashboard -MahamScheme light -MahamLanguage en"
  "tasks-browser-light-ar||Maham Tasks: Tasks with its filters, Arabic|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage ar"
  "tasks-browser-light-en||Maham Tasks: Tasks, the top|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage en"
  "tasks-today-scrolled-light-en|swipe:200,560,200,160,0.5~2|Maham Tasks: Today scrolled by a finger (no swiping cards: the control)|$P -MahamDepartment tasks -MahamRoute /today -MahamScheme light -MahamLanguage en"
  "tasks-browser-scrolled-edge-light-en|swipe:200,340,200,60,0.5~2|Maham Tasks: Tasks scrolled by a finger from outside the cards|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage en"
  "tasks-browser-scrolled-light-en|swipe:200,650,200,250,0.5~2|Maham Tasks: Tasks scrolled by a finger (the cards' swipe leaves scrolling alone)|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage en"
  "tasks-browser-swiped-light-en|swipe:40,490,380,490,0.6~1.5|Maham Tasks: the first card swiped towards the end (moved on, with Undo)|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage en"
  "tasks-browser-putoff-light-en|swipe:380,490,40,490,0.6~1.5|Maham Tasks: the first card swiped towards the start (put off to the next working day)|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage en"
  "tasks-browser-swiped-light-ar|swipe:380,490,40,490,0.6~1.5|Maham Tasks: the first card swiped towards the end in Arabic (right to left)|$P -MahamDepartment tasks -MahamRoute /tasks?filter=all -MahamScheme light -MahamLanguage ar"
  "tasks-general-dark-en||Maham Tasks: General tasks by status, dark|$P -MahamDepartment tasks -MahamRoute /general -MahamScheme dark -MahamLanguage en"
  "tasks-mylist-light-en|~6|Maham Tasks: My List|$P -MahamDepartment tasks -MahamRoute /my-list -MahamScheme light -MahamLanguage en"
  "tasks-calendar-light-en||Maham Tasks: Calendar|$P -MahamDepartment tasks -MahamRoute /calendar -MahamScheme light -MahamLanguage en"
  "tasks-task-light-en||Maham Tasks: a task, as a manager sees it|$P -MahamDepartment tasks -MahamRoute /today?task=preview-task-1 -MahamScheme light -MahamLanguage en"
  "tasks-team-light-ar||Maham Tasks: Team, Arabic|$P -MahamDepartment tasks -MahamRoute /team -MahamScheme light -MahamLanguage ar"
  "tasks-chat-light-en||Maham Tasks: Team chat|$P -MahamDepartment tasks -MahamRoute /chat -MahamScheme light -MahamLanguage en"
  "tasks-reports-light-en||Maham Tasks: Reports|$P -MahamDepartment tasks -MahamRoute /reports -MahamScheme light -MahamLanguage en"
  "tasks-settings-light-en||Maham Tasks: Settings (holidays, labels, templates)|$P -MahamDepartment tasks -MahamRoute /settings -MahamScheme light -MahamLanguage en"
  "tasks-profile-light-ar||Maham Tasks: Profile, Arabic|$P -MahamDepartment tasks -MahamRoute /profile -MahamScheme light -MahamLanguage ar"
  "tasks-project-light-en||Maham Tasks: a project with its status and members|$P -MahamDepartment tasks -MahamRoute /projects/00000000-0000-4000-8000-00000000b001 -MahamScheme light -MahamLanguage en"
  "tasks-list-light-ar||Maham Tasks: a project's List view and filter bar, Arabic|$P -MahamDepartment tasks -MahamRoute /projects/00000000-0000-4000-8000-00000000b001?view=list -MahamScheme light -MahamLanguage ar -MahamScroll 0.5"
  "tasks-timeline-light-en||Maham Tasks: a project's timeline with its milestones|$P -MahamDepartment tasks -MahamRoute /projects/00000000-0000-4000-8000-00000000b001?view=timeline -MahamScheme light -MahamLanguage en -MahamScroll 0.45"
  "tasks-timeline-dark-ar||Maham Tasks: a project's timeline in Arabic, dark|$P -MahamDepartment tasks -MahamRoute /projects/00000000-0000-4000-8000-00000000b001?view=timeline -MahamScheme dark -MahamLanguage ar -MahamScroll 0.45"
  "tasks-timeline-cards-light-en||Maham Tasks: a project's milestone cards|$P -MahamDepartment tasks -MahamRoute /projects/00000000-0000-4000-8000-00000000b001?view=timeline -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "tasks-tab-light-en||The Tasks tab|$P -MahamDepartment tasks -MahamScheme light -MahamLanguage en"
  "tasks-search-light-en|Search~2|Maham Tasks: search, with the theme switch and Sign out among its actions|$P -MahamDepartment tasks -MahamScheme light -MahamLanguage en"
  "tasks-assistant-light-en|Maham AI, Ask about your tasks~2|Maham Tasks: the Maham AI panel|$P -MahamDepartment tasks -MahamScheme light -MahamLanguage en"
  "tasks-clock-light-en|#tasks-clock~2|Maham Tasks: the clock's date counter|$P -MahamDepartment tasks -MahamScheme light -MahamLanguage en -MahamScroll bottom"
  "tasks-clock-dark-ar|#tasks-clock~2|Maham Tasks: the clock's date counter, dark, Arabic|$P -MahamDepartment tasks -MahamScheme dark -MahamLanguage ar -MahamScroll bottom"
  "signin-light-en||Signing in (preview mode off)|-MahamScheme light -MahamLanguage en"
)

pick_device() {
  xcrun simctl list devices available -j | KIND="${KIND:-iPhone}" python3 -c '
import json, os, re, sys

kind = os.environ.get("KIND", "iPhone")
best = None
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"\.iOS-(\d+)-(\d+)(?:-(\d+))?$", runtime)
    if not match:
        continue
    version = tuple(int(part or 0) for part in match.groups())
    if version[0] < 26:
        continue
    for device in devices:
        name = device.get("name", "")
        if not device.get("isAvailable", True) or not name.startswith(kind):
            continue
        if kind == "iPad":
            # The largest iPad Pro if there is one, else the newest iPad, on the newest iOS.
            key = ("iPad Pro" in name, "13" in name, version)
        else:
            model = re.match(r"iPhone (\d+)\s*(.*)$", name)
            number = int(model.group(1)) if model else 0
            variant = {"Pro": 3, "Pro Max": 2, "": 1}.get(model.group(2) if model else name, 0)
            # The iPhone 17 Pro if there is one; else the newest iPhone, a Pro
            # first; on the newest iOS it has.
            key = (name == "iPhone 17 Pro", number, variant, version)
        if best is None or key > best[0]:
            best = (key, device["udid"], "%s, iOS %d.%d" % (name, version[0], version[1]))
if best is None:
    sys.exit("No %s simulator with iOS 26 or later (xcrun simctl list devices available)." % kind)
print("%s\t%s" % (best[1], best[2]))
'
}

case "${1:-}" in
  --pick-device)
    pick_device
    exit $?
    ;;
  --list)
    for entry in "${CASES[@]}"; do
      IFS='|' read -r name _ description _ <<< "$entry"
      printf '%-20s %s\n' "$name" "$description"
    done
    exit 0
    ;;
esac

APP=${1:-}
OUT=${2:-screenshots}
SETTLE=${SETTLE:-5}
ONLY=${ONLY:-}
if [ -z "$APP" ] || [ ! -d "$APP" ]; then
  echo "usage: $0 <MahamOne.app> [output folder]   (or --pick-device, --list)" >&2
  exit 2
fi

UDID=${DEVICE:-}
if [ -z "$UDID" ] || [ "$UDID" = booted ]; then
  UDID=$(xcrun simctl list devices booted -j | python3 -c '
import json, sys
booted = [d["udid"] for ds in json.load(sys.stdin)["devices"].values() for d in ds if d.get("state") == "Booted"]
print(booted[0] if booted else "")
')
fi
if [ -z "$UDID" ] || ! xcrun simctl getenv "$UDID" HOME > /dev/null 2>&1; then
  echo "No booted simulator. Boot one first: xcrun simctl boot \"\$($0 --pick-device | cut -f1)\"" >&2
  exit 2
fi

BUNDLE_ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Info.plist" 2> /dev/null)
BUNDLE_ID=${BUNDLE_ID:-com.almailgroup.mahamone}
AXE=$(command -v axe || true)

mkdir -p "$OUT"
SHEET="$OUT/cases.tsv"
printf 'case\tresult\tshows\n' > "$SHEET"
failed=0

echo "Simulator $UDID, app $BUNDLE_ID"
xcrun simctl status_bar "$UDID" override --time 9:41 --batteryLevel 100 --cellularBars 4 \
  || echo "::warning::The status bar couldn't be set."
xcrun simctl terminate "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
xcrun simctl uninstall "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
if ! xcrun simctl install "$UDID" "$APP"; then
  echo "::error::The app couldn't be installed on the simulator."
  exit 1
fi

# The first launch is slow (fonts, caches): once, unseen. The first case
# also waits longer: a launch just after the appearance changes can still be
# on the launch screen after $SETTLE seconds.
xcrun simctl ui "$UDID" appearance light > /dev/null 2>&1
xcrun simctl launch "$UDID" "$BUNDLE_ID" -MahamPreview 1 > /dev/null 2>&1 && sleep 6
xcrun simctl terminate "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
first_settle=$((SETTLE + 4))
# The keyboard comes up as after its first use, without the page about sliding to type.
for domain in com.apple.keyboard.preferences com.apple.Preferences; do
  xcrun simctl spawn "$UDID" defaults write "$domain" DidShowContinuousPathIntroduction -bool true > /dev/null 2>&1
  xcrun simctl spawn "$UDID" defaults write "$domain" DidShowGestureKeyboardIntroduction -bool true > /dev/null 2>&1
done

# Taps a control by its label, or by its accessibility identifier for "#name"
# (a control whose label changes, like the Tasks clock).
tap_control() {
  if [[ $1 == swipe:* ]]; then
    local x1 y1 x2 y2 seconds
    IFS=',' read -r x1 y1 x2 y2 seconds <<< "${1#swipe:}"
    "$AXE" swipe --start-x "$x1" --start-y "$y1" --end-x "$x2" --end-y "$y2" \
      ${seconds:+--duration "$seconds"} --udid "$UDID" > /dev/null
  elif [[ $1 == @* ]]; then
    # "@x,y": a place on the screen, in points (the title bar's buttons, which AXe doesn't find by name).
    local x y
    IFS=',' read -r x y <<< "${1#@}"
    "$AXE" tap -x "$x" -y "$y" --udid "$UDID" > /dev/null
  elif [[ $1 == "#"* ]]; then
    "$AXE" tap --id "${1#\#}" --wait-timeout 5 --udid "$UDID" > /dev/null
  else
    "$AXE" tap --label "$1" --wait-timeout 5 --udid "$UDID" > /dev/null
  fi
}

for entry in "${CASES[@]}"; do
  IFS='|' read -r name tap description args <<< "$entry"
  if [ -n "$ONLY" ] && ! [[ $name =~ $ONLY ]]; then continue; fi
  read -r -a argv <<< "$args"
  scheme=light
  [[ " $args " == *" -MahamScheme dark "* ]] && scheme=dark
  # Arabic for the system's own text too (Maham Tasks, alerts).
  [[ " $args " == *" -MahamLanguage ar "* ]] && argv+=(-AppleLanguages "(ar)")
  # Signing in starts signed out.
  [[ " $args " != *" -MahamPreview 1 "* ]] && xcrun simctl keychain "$UDID" reset > /dev/null 2>&1

  echo "• $name: $description"
  result=ok
  xcrun simctl ui "$UDID" appearance "$scheme" > /dev/null 2>&1
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
  if ! launched=$(xcrun simctl launch "$UDID" "$BUNDLE_ID" "${argv[@]}"); then
    result=failed
  else
    sleep "${first_settle:-$SETTLE}"
    first_settle=
    # Taps one after another are separated by ">" ("Payslips~2>A4~70").
    steps=()
    [ -n "$tap" ] && IFS='>' read -r -a steps <<< "$tap"
    # macOS's bash 3.2 calls an empty array unset under `set -u`.
    for step in ${steps[@]+"${steps[@]}"}; do
      if [[ $step =~ ^([0-9]+)~(.+)$ ]]; then
        # "seconds~label~seconds": a wait before the tap too (a button that waits on a PDF the page draws).
        sleep "${BASH_REMATCH[1]}"
        step="${BASH_REMATCH[2]}"
      fi
      if [[ $step == ~* ]]; then
        # "~seconds": no tap, only a wait (a page that draws a PDF as it opens). Not "${step#~}": bash
        # reads that "~" as the home folder, and the wait became "sleep ~100", which fails at once.
        sleep "${step:1}"
      elif [ -n "$step" ]; then
        if [ -z "$AXE" ]; then
          result="page only"
          echo "  AXe isn't installed: no tap on \"$step\"."
          break
        elif tap_control "${step%%~*}" || { sleep 3; tap_control "${step%%~*}"; } || { sleep 6; tap_control "${step%%~*}"; }; then
          # Asked again twice: AXe now and then refuses a tap on a busy Mac.
          # "label~seconds": what the tap opens takes that long (a PDF made on the iPhone).
          if [[ $step == *~* ]]; then sleep "${step##*~}"; else sleep 1.5; fi
        else
          result="page only"
          echo "  The tap on \"$step\" failed. On the screen:"
          "$AXE" describe-ui --udid "$UDID" 2>/dev/null | grep -o '"AXLabel" *: *"[^"]*"' | sort -u | head -40
          break
        fi
      fi
    done
    xcrun simctl io "$UDID" screenshot --type=png "$OUT/$name.png" > /dev/null 2>&1 || result=failed
    if [[ " $args " == *" -MahamFocus "* ]]; then
      xcrun simctl spawn "$UDID" log show --last 30s --style compact --predicate 'process == "MahamOne" AND eventMessage BEGINSWITH "MahamFocus:"' 2>/dev/null \
        | grep -o "MahamFocus: .*" || echo "  MahamFocus said nothing."
    fi
    # Still on the launch screen: its soft colours make a picture of 3 MB, five times any page's.
    stuck=
    if [ "$result" != failed ] && [[ " $args " == *" -MahamPreview 1 "* ]] \
      && [ "$(stat -f %z "$OUT/$name.png")" -gt 2500000 ]; then stuck=1; fi
    # A picture this small is an empty screen: what the app was doing then, and a second look 10 seconds later.
    if [ "$result" != failed ] && { [ -n "$stuck" ] || [ "$(stat -f %z "$OUT/$name.png")" -lt 120000 ]; }; then
      [ -n "$stuck" ] && echo "  Still on the launch screen."
      echo "  The screen is empty: the app's stacks are in $name.sample.txt."
      sample "${launched##* }" 3 -file "$OUT/$name.sample.txt" > /dev/null 2>&1 || echo "  The app (${launched##* }) couldn't be sampled."
      sleep 10
      xcrun simctl io "$UDID" screenshot --type=png "$OUT/$name-later.png" > /dev/null 2>&1
    fi
  fi
  xcrun simctl terminate "$UDID" "$BUNDLE_ID" > /dev/null 2>&1
  if [ "$result" = failed ]; then
    failed=1
    echo "::error::Screenshot $name failed."
  fi
  printf '%s\t%s\t%s\n' "$name" "$result" "$description" >> "$SHEET"
done

xcrun simctl status_bar "$UDID" clear > /dev/null 2>&1
echo "Screenshots in $OUT"
exit $failed

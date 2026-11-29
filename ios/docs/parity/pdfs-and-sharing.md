# PDFs, sending, files and exports: how the app does them natively

The owner's rule: nothing in the app opens the website. Everything below runs inside the app,
offline where it can, with the iPhone's own viewer, share sheet, Mail and print dialog.

## PDFs: the web's own renderer, bundled

A PDF made on the iPhone must be the web's PDF of the same records, so the app does not redraw
the templates in Swift. `ios/pdf-renderer` bundles the web's own PDF code (the render model,
the ten document templates, statements, vouchers and the fonts, from `src/pdf`) into
`ios/App/Resources/PDFRenderer`, and `App/One/Shared/PDFRenderer.swift` runs it in a web view
the person never sees, served from the app itself (`maham-pdf://`, nothing fetched).

`mahamPdf.run(kind, json)` takes:

| kind | input | answers |
|---|---|---|
| `document` | `doc`, `company`, `client`, `title` | the PDF (`generatePdf`) and its file name (`pdfFileName`) |
| `send` | `doc`, `company`, `client`, `kind` (document or reminder) | the email's recipient, subject and body (`emailValues` + the company's template) and the WhatsApp message in each language (`shareMessage`) |
| `statement` | `side`, `documents`, `payments`, `from`, `to`, `currency`, `company`, `client`, `language`, `printedOn` | the statement's PDF (`buildStatement`, `buildStatementModel`), file name and WhatsApp message |
| `voucher` | the web's `VoucherInput` | the voucher's PDF and file name |

When the web's PDF code changes, rebuild the bundle from the repository root and commit it:

```
npx vite build --config ios/pdf-renderer/vite.config.mjs
npx tsc -p ios/pdf-renderer/tsconfig.json
```

The send values live in `src/apps/books/features/documents/send-values.ts` (no React) so that
the web's dialog and the bundle share them.

The web view sits in the app's window, a point wide and unseen: iOS pauses the scripts of a web
view in no window.

## Sending

`App/One/Documents/DcSendSheet.swift`: Send (email) opens Mail with the PDF attached (the web
can only download it for the person to attach), WhatsApp opens the web's message in WhatsApp,
Share PDF opens the share sheet. A draft numbered on issue is issued first; "Mark as sent" marks
it once it went out; the log notes it with the web's words (`emailed`, `reminded`, `shared`).

## Files

Attachment content goes to and comes from the company's Storage folder as the web keeps it
(`{companyId}/{attachmentId}` in `company-files`, a SHA-256 of the content):
`MahamKit/Sync/CloudFiles.swift`. The sync engine uploads before the record
(`SyncConfiguration.uploader`). Files open in Quick Look (`AppFiles.swift`); photos and PDFs are
added as the web adds them (`AttachmentEditor.swift`: photos at most 1600 px as JPEG, PDFs as
they are, 10 MB at most).

## Exports

`MahamKit/Foundation/Exports.swift` ports `src/lib/csv.ts` (formula guard, quoting, byte order
mark) and `src/lib/file-names.ts`, checked against the web's answers. Each list and report
builds the web's columns and shares the file (`CsvExport`).

## Printing the web's print pages

Letters, payslips, the register by department, a final settlement's sheet, the cheque register
and the stock count sheet are pages the web prints from the browser. The app runs those same
pages: `ios/print-renderer` bundles them (with the web's styles and fonts) into
`ios/App/Resources/PrintRenderer`, and `App/One/Shared/PrintRenderer.swift` hands a hidden web
view the records the page reads (into an in-memory copy of the web's database), lets the page
render with its print styles at the printable width of the paper its `@page` rule asks for,
captures it whole (`createPDF`) and cuts it into sheets where the page breaks
(`mahamPrint.sheets`: at forced page breaks, and never through a row). WebKit's own print layout
(`UIPrintPageRenderer`) came out blank for a page drawn by a script, so it isn't used. The PDF opens in the iPhone's viewer, to print, share or save. Printing
letters takes them off Letters to print, as on the web.

Rebuild the bundle when the web's print pages change, from the repository root:

```
npx vite build --config ios/print-renderer/vite.config.mjs
npx tsc -p ios/print-renderer/tsconfig.json
```

Not here yet: printing a cheque on its leaf and item labels, whose pages are adjusted by hand
on the web (layout, offsets, copies) before printing.

## The bank's salary file

A pay run's Salary file (`App/One/People/PwSalaryFile.swift`) builds the file with the web's own
`buildSalaryFile` in the bundled renderer (`mahamPdf.run('salaryFile', …)`): the layout is chosen
here (presets, columns in order, the month's format, the column names), the checks are the web's
(IBANs, salary card numbers, the total against the salaries payable), and the CSV is written as
the web writes it, then shared. "Use this layout next time" saves it with the payroll settings.

## Importing a bank statement

An account's Import statement (`App/One/Accounting/AwStatementImport.swift`) reads an Excel,
CSV, OFX or QFX file with the web's own reader and parser in the bundled renderer
(`mahamPdf.run('statement', …)`: `readStatementFile`, `statementLayout`, `guessLayout`,
`applyPreset`, `csvStatement`, `checkBalances`, `rememberedFormat`). The file's rows stay in the
renderer between steps; the start of the table, the columns, the date format and the way amounts
are shown are chosen here as on the web, and the lines are saved by the ported `importStatement`,
the layout remembered for the account when asked.

Financial reports print the same way: the app hands its report (the web's `ReportModel`) to the
bundle, which lays it out with the web's `ReportDocument` in print mode.

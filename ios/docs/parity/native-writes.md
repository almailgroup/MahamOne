# Saving natively: how every area ports the web's writes

The owner's rule: nothing in the app opens the web. Every action of Maham One works
natively, and a record saved on the iPhone is exactly what the web would have saved (the
web's devices recompute totals, statuses, stock and postings and rewrite whatever differs,
so a different record means conflicts and churn in the company's books).

## The pieces

- **`WriteContext`** (`MahamKit/Sources/MahamKit/Write/WriteContext.swift`): one user
  action's view of the company, as a Dexie transaction is on the web. `get(table, id)` and
  `all(table)` read the records with the action's own changes laid over them (Dexie order:
  by id); `put(table, record)` and `delete(table, id)` write; `newId()`, `shortId()`,
  `stamp` (`new Date().toISOString()`), `today`, `companyId`, `userId`, `role`.
  `logActivity(...)` is the port of `src/db/activity.ts` `logActivity`.
- **Ports** live in `MahamKit/Sources/MahamKit/Write/<Area>/`: each web write function
  (`src/db/*.ts`, and the `src/lib` rules they use) becomes a Swift function taking a
  `WriteContext` (and plain inputs), doing the same reads and writes in the same order,
  throwing the web's errors with the web's English messages (`WriteFailure`).
- **The app saves** with `model.one.write { ctx in try Port.saveX(ctx, …) }`
  (`App/Model/OneData.swift`). The sync engine applies the changes to the mirror and queues
  them for the cloud, all or nothing; its rules refuse what the web's outbox refuses
  (roles, approval rules, warehouses, letters) with the web's words.
- **`OneWritable.kinds`** (`App/Model/OneWritable.swift`) lists the tables the app may save.
  A table goes in only when every port that writes it passes its parity tests. Until then,
  the buttons that would change it stay hidden.

## Parity tests: the web's own outputs

1. A generator `ios/scripts/web-fixtures/writes-<area>.gen.ts` runs the web's real write
   functions on a fake IndexedDB (`writes-harness.ts`: `scenario(...)` with fixed ids from
   `fixedIds()` and a fixed clock, then `writeFixtures(area, scenarios)`). Run it from the
   repository root: `npx vitest run --config ios/scripts/web-fixtures/writes.gen.config.mjs writes-<area>`.
   It writes `ios/MahamKit/Tests/MahamKitTests/Fixtures/writes-<area>.json` (commit it).
2. A Swift test (`Tests/MahamKitTests/Write<Area>Tests.swift`) loads the scenarios
   (`WriteParity.scenarios("<area>")`), starts `scenario.context()` (same ids, same clock,
   on `before`), runs the port with `scenario.input`, and checks
   `WriteParity.assertMatches(scenario.applying(context.changes), scenario.after, scenario: scenario.name)`.
   A scenario where the web threw (`scenario.error`) must throw the same message and write nothing.
3. Cover what the web's own tests cover (`src/db/<area>.test.ts`): every action, the
   rounding edge cases, multi-currency, statuses, refusals.

The Swift tests run on Linux in CI (`swift test` in ios/MahamKit); there is no Swift
toolchain on the development machine, so write code that compiles first time.

## Numbers from the cloud (documents)

The web asks the cloud's `reserve_number` for a document's counter *before* its Dexie
transaction (`reserveDocumentCounter`, `reserveIssueCounter`), so two devices never give the
same number. A `WriteContext` body is synchronous, so the app does the same in two steps:

1. A first `model.one.write` that only reads works out what the web would ask for:
   `DcDocuments.counterRequest(ctx, input)` (saving), `issueCounterRequest(ctx, id:, status:)`
   (mark as sent, a status that issues it), `newDraftCounterRequest(ctx, companyId:, type:)`
   (duplicate, convert, reissue, part of an order). It returns a `DcCounterRequest`
   (`kind` = the document type, `date` = its issue date, `min` = this device's next counter
   − 1) or nil when the web asks nothing (a number typed, a draft that waits for its number on
   issue, a document saved again, a locked period).
2. `await model.one.reserveNumber(request)` (`SyncEngine.reserveNumber`) returns the
   `ReservedCounter`, or nil offline, for a viewer or after 3 s.
3. The real write passes it as `reserved:`; with nil the port numbers on the device, as the
   web's fallback does. Its parity tests check the requests too (`cloudNumbersAreAskedForAsTheWebAsks`).

## What is ported

| Area | Port (`Write/…`) | Generator | Scenarios |
|---|---|---|---|
| Sales and purchases | `Documents/` (Dc…) | `writes-documents.gen.ts` | 104 |
| Items and inventory | `Inventory/` (Iw…) | `writes-inventory.gen.ts` | 157 |
| Accounting | `Accounting/` (Aw…) | `writes-accounting.gen.ts` | 159 |
| Compliance and settings | `Suite/` (Sw…) | `writes-suite.gen.ts` | 91 |
| People and payroll | `People/` (Pw…) | `writes-people.gen.ts` | 126 |
| Payments, cheques, expenses, recurring | `Payments/` (Pm…) | `writes-payments.gen.ts` | 142 |
| Add company (`setupCompany`, chart templates) | `Suite/SwCompanySetup.swift` | `writes-company.gen.ts` | 14 |

The web numbers payments, expenses and recurring invoices on the device (no
`reserve_number`), so their ports do too.

## Add company

`OneData.createCompany` does what the web's setup page and `startUpload` do: `create_company`
in the cloud, then the port of `setupCompany` builds the company, its tax rates, its chart of
accounts (`SwChartTemplates`, generated from `src/lib/accounting/charts.ts` by
`writes-company.gen.ts`) and its first log line into a new copy on the iPhone with the status
`uploading`; opening the company sends every record. Its first log line names nobody, as on
the web (the company isn't among the person's cloud companies yet when it is written).

## Deciding approval requests

`App/One/Suite/SuDecide.swift` decides requests as the web's request cards do
(`src/features/approvals/decide.ts`), with the ported saves in `PmApprovals`:

- **Approve** saves the decision (`decideApproval`), syncs until the cloud has it (at most
  three times), asks the cloud for its copy, and carries it out (`applyApproval`) only while the
  cloud still has it as approved. Offline, it waits ("carried out once this device has synced")
  and **Carry it out again** finishes it.
- **Reject** and **Take back** save the decision; once the cloud has it, a request for a new
  cheque that ended without one leaves its scans, as the web's sync tidies up
  (`settleDecisions`).
- A pay run's request is decided and sent (`decideAndSend`); a member allowed to approve never
  approves one they sent themselves (the owner may).
- **Approve and issue** a letter checks it is the draft that was sent and that the approver
  may issue letters (`assertLetterRequest`), then issues it with the cloud's next letter number
  once the cloud has the decision (`applyLetterRequest`).

Approvers are the owner and the members the owner allowed (`approverOf(link)`).

## Item pictures

`MahamKit/Write/Inventory/IwProductImages.swift` ports `src/db/product-images.ts` (add, replace or
rotate, remove, make main, at most five, files that dropped off the list shown again), checked by
seven scenarios from the web. Log lines keep numbers as numbers (`ActivityMessage.numbers`), as
the web keeps `{ count: 2 }`. `App/One/Inventory/InvItemPictures.swift` shows them in the item's
dialog once the company turns item pictures on, and prepares a picture as the web does (at most
1024 px, on white, JPEG 0.85; a quarter turn clockwise to rotate).

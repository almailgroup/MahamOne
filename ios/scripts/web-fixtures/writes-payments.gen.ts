// The web's own outputs for the payment ports (MahamKit/Write/Payments):
// payments received and made (allocations, unapplied money, fees, accounts,
// numbers, edits in a locked period, deletes, payment links), credit notes
// and vendor credits applied, cheques (deposit, clear, return, cancel,
// replace, printed leaves), security cheques, cheque confirmation by an
// approver, approval requests decided, taken back and expired, expenses,
// recurring invoices, and statement lines recorded as payments or expenses.
// From the repository root:
//   npx vitest run --config ios/scripts/web-fixtures/writes.gen.config.mjs writes-payments
// writes ios/MahamKit/Tests/MahamKitTests/Fixtures/writes-payments.json.
//
// Each scenario's `input` says what the Swift side runs (`action` and its
// arguments, see WritePaymentsTests.swift); `link` is the person's link to a
// company kept in the cloud (db.syncState). Fixed ids and no outbox come
// from writes-setup.ts (the config's setupFiles).
import { scenario, writeFixtures, type Scenario } from './writes-harness';
import { db } from '@/db/db';
import { createClient, createRecurring } from '@/db/defaults';
import { draftDocument, saveDocument, setDocumentStatus } from '@/db/documents';
import { saveClient, saveCompany, setupCompany } from '@/db/records';
import { createPayment, deletePayment, ensurePaymentAccount, newCheque, savePayment, setPaymentLink } from '@/db/payments';
import {
  cancelCheque,
  cashSecurityCheque,
  clearCheque,
  createSecurityCheque,
  deleteSecurityCheque,
  depositCheque,
  replaceCheque,
  returnCheque,
  returnSecurityCheque,
  saveSecurityCheque,
} from '@/db/cheques';
import { ChequeConfirmationRequiredError } from '@/db/cheque-rules';
import { requestChequeConfirmation } from '@/db/cheque-approvals';
import { applyApproval, cancelApproval, carryOutDecided, decideApproval, expirePending, requestApproval } from '@/db/approvals';
import { addAttachment, createExpense, deleteExpense, saveExpense } from '@/db/purchases';
import { generateDueInvoices, issueNow } from '@/db/recurring';
import { createFromTransaction, importStatement } from '@/db/banking';
import {
  archiveChequeLayout,
  recordChequePrintAttempt,
  recordChequePrinted,
  recordSpoiledLeaf,
  saveChequeLayout,
} from '@/db/cheque-print';
import { presetLayout } from '@/lib/cheque-layouts';

const NOW = '2026-11-28T09:00:00.000Z';
const OWNER = { userId: 'u-owner', userName: 'Sample Owner' };
const STAFF = { userId: 'u-staff', userName: 'Sample Staff' };

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Any = any;

const KW = { line1: '', line2: '', city: 'Kuwait City', state: '', postalCode: '', country: 'KW' };
const SCAN = { name: 'cheque.jpg', type: 'image/jpeg', dataUrl: 'data:image/jpeg;base64,AAAA' };

interface World {
  companyId: string;
  clientId: string;
  vendorId: string;
}

/** A Kuwaiti company (KWD, the Kuwait chart), a client (also a vendor) and a vendor. */
async function kuwait(edit?: (company: Any) => void, clientExtra: Any = {}): Promise<World> {
  const company = await setupCompany({ name: 'Al Waha Trading', currency: 'KWD', locale: 'en-KW', address: KW });
  if (edit) {
    const stored: Any = await db.companies.get(company.id);
    edit(stored);
    await db.companies.put(stored);
  }
  const client = await saveClient(
    createClient(company.id, { name: 'Gulf Contracting', nameAr: 'الخليج للمقاولات', isVendor: true, ...clientExtra }),
  );
  const vendor = await saveClient(createClient(company.id, { name: 'Made-up Supplies', isCustomer: false, isVendor: true }));
  return { companyId: company.id, clientId: client.id, vendorId: vendor.id };
}

/** A company on another chart: US (generic, dollars or dinars) or the UK. */
async function elsewhere(country: string, currency: string): Promise<World> {
  const company = await setupCompany({
    name: 'Al Waha',
    currency,
    locale: 'en-KW',
    address: { line1: '', line2: '', city: '', state: '', postalCode: '', country },
  });
  const client = await saveClient(createClient(company.id, { name: 'Salmiya Stores' }));
  const vendor = await saveClient(createClient(company.id, { name: 'Northwind Parts', isCustomer: false, isVendor: true }));
  return { companyId: company.id, clientId: client.id, vendorId: vendor.id };
}

async function company(id: string): Promise<Any> {
  return db.companies.get(id);
}

/** A document of a type for the contact, one line at `price`, dated 2026-10-01, issued unless `status` says otherwise. */
async function issue(w: World, type: Any, price: number, extra: Any = {}, contact?: string): Promise<Any> {
  const c = await company(w.companyId);
  const id = contact ?? (type === 'bill' || type === 'vendor_credit' ? w.vendorId : w.clientId);
  const client = await db.clients.get(id);
  const draft: Any = await draftDocument(c, type, client ?? null);
  draft.items[0] = { ...draft.items[0], name: 'Supplies', quantity: 1, unitPrice: price, taxes: [] };
  return saveDocument({ ...draft, status: 'sent', issueDate: '2026-10-01', ...extra });
}

/** A payment as the forms make one, not saved. */
function paymentFor(w: World, doc: Any, overrides: Any = {}): Any {
  return createPayment(w.companyId, {
    direction: doc.type === 'bill' ? 'out' : 'in',
    clientId: doc.clientId,
    date: '2026-10-05',
    amount: doc.totals.balance,
    currency: doc.currency,
    allocations: [{ documentId: doc.id, amount: doc.totals.balance }],
    ...overrides,
  });
}

/** A cheque payment of a document, not saved. */
function chequeFor(w: World, doc: Any, overrides: Any = {}, cheque: Any = {}): Any {
  return paymentFor(w, doc, {
    method: 'cheque',
    reference: '000123',
    cheque: newCheque({ number: '000123', bank: 'NBOK', date: '2026-11-15', drawer: 'Gulf Contracting', ...cheque }),
    ...overrides,
  });
}

async function lock(w: World, date: string) {
  const c: Any = await company(w.companyId);
  await db.companies.put({ ...c, accounting: { ...c.accounting, lockDate: date } });
}

/** Links the company to the cloud for a person (`db.syncState`). */
async function link(w: World, who: { userId: string }, role: string, approver = false) {
  await db.syncState.put({
    companyId: w.companyId,
    userId: who.userId,
    role,
    status: 'ready',
    cursor: 1,
    name: 'Company',
    linkedAt: NOW,
    lastSyncAt: null,
    lastError: null,
    lastErrorAt: null,
    ...(approver ? { approver: true } : {}),
  } as Any);
  return { userId: who.userId, role, approver };
}

/** The owner's rules for cheques: issued cheques and security cheques given out wait for an approver. */
const RULES = { expireDays: 14, cheques: { issued: true, securityOut: true, received: false } };

async function withRules(w: World, rules: Any = RULES) {
  const c: Any = await company(w.companyId);
  await saveCompany({ ...c, approvalRules: rules });
}

/** Saves as the forms do: a cheque the rules keep for approvers is sent for confirmation instead. */
async function asking(work: () => Promise<unknown>, reason = '', byName = 'Sample Staff') {
  try {
    await work();
  } catch (error) {
    if (!(error instanceof ChequeConfirmationRequiredError)) throw error;
    await requestChequeConfirmation(error.ask, { reason, byName });
  }
}

const out: Scenario[] = [];

/** Runs a scenario; the cloud's bookkeeping tables stay out of the fixtures. */
async function run(name: string, input: Any, seed: () => Promise<void>, action: () => Promise<unknown>, who = OWNER) {
  const s = await scenario(name, { now: NOW, ...who, input, seed }, action);
  for (const tables of [s.before, s.after]) {
    for (const table of ['meta', 'syncState', 'outbox', 'syncRevs', 'fileQueue']) delete tables[table];
  }
  out.push(s);
}

/** The request waiting on (or decided about) a record. */
async function requestOf(subjectId: string): Promise<Any> {
  return (await db.approvals.where('subjectId').equals(subjectId).toArray()).at(-1);
}

it('payments', async () => {
  let w: World = { companyId: '', clientId: '', vendorId: '' };
  let doc: Any = null;
  let other: Any = null;
  let p: Any = null;

  // ------------------------------------------------------------------ methods, accounts and fees

  {
    const input: Any = { action: 'savePayment' };
    await run('a KNET payment goes to the clearing account, less its fee', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 100);
      input.payment = paymentFor(w, doc, { method: 'knet', fee: 1.25 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a KNET payment put straight into the bank the user picks', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 40);
      const bank = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.role === 'bank')!;
      input.payment = paymentFor(w, doc, { method: 'knet', accountId: bank.id });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a fee as large as the payment is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 10);
      input.payment = paymentFor(w, doc, { method: 'link', fee: 10 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a negative fee is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 10);
      input.payment = paymentFor(w, doc, { method: 'card', fee: -1 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('buy now pay later keeps its provider and fee', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 230.5);
      input.payment = paymentFor(w, doc, { method: 'bnpl', provider: 'tabby', fee: 11.525 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a bank transfer drops a provider and a fee', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 5);
      input.payment = paymentFor(w, doc, { method: 'bank_transfer', provider: 'tap', fee: 1 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('WAMD is booked to the bank, with no account chosen', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 12.5);
      input.payment = paymentFor(w, doc, { method: 'wamd' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('cash on delivery is booked to cash', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 7.75);
      input.payment = paymentFor(w, doc, { method: 'cod', notes: 'Paid to the driver' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('another chart gets the clearing and fee accounts, without taking codes in use', input, async () => {
      w = await elsewhere('US', 'KWD');
      doc = await issue(w, 'invoice', 50);
      input.payment = paymentFor(w, doc, { method: 'card', fee: 0.5 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('another chart finds the accounts made before', input, async () => {
      w = await elsewhere('US', 'KWD');
      doc = await issue(w, 'invoice', 50);
      await savePayment(paymentFor(w, doc, { method: 'card', fee: 0.5 }));
      other = await issue(w, 'invoice', 20);
      input.payment = paymentFor(w, other, { method: 'knet', fee: 0.2 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cheque in the UK chart gets a post-dated cheques account', input, async () => {
      w = await elsewhere('GB', 'GBP');
      doc = await issue(w, 'invoice', 120);
      input.payment = paymentFor(w, doc, {
        method: 'cheque',
        cheque: newCheque({ number: '100200', bank: 'Barclays', drawer: 'Salmiya Stores' }),
      });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('an older cheque payment without cheque details stays on the bank', input, async () => {
      w = await elsewhere('GB', 'GBP');
      doc = await issue(w, 'invoice', 30);
      const old = createPayment(w.companyId, {
        clientId: doc.clientId,
        date: '2026-10-03',
        amount: 30,
        currency: 'GBP',
        method: 'cheque',
        number: 'PAY-0001',
        allocations: [{ documentId: doc.id, amount: 30 }],
        documentIds: [doc.id],
      });
      await db.payments.put(old);
      input.payment = { ...old, notes: 'Edited later' };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a payment made to a vendor takes the payments made series', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 310.125);
      input.payment = paymentFor(w, doc, { method: 'bank_transfer', reference: 'TRF-9' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a dollar payment of a dollar invoice, at its rate', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 333.335, { currency: 'USD', exchangeRate: 0.3051 });
      input.payment = paymentFor(w, doc, { exchangeRate: 0.3049 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('the company writes amounts with its code in the log', input, async () => {
      w = await kuwait((c) => {
        c.currencyDisplay = 'code';
      });
      doc = await issue(w, 'invoice', 1234.5);
      input.payment = paymentFor(w, doc, { method: 'cash' });
    }, () => savePayment(input.payment));
  }

  // ------------------------------------------------------------------ allocations

  {
    const input: Any = { action: 'savePayment' };
    await run('allocations are merged per document, empty ones dropped, the rest unapplied', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 60.5);
      other = await issue(w, 'invoice', 39.25);
      input.payment = paymentFor(w, doc, {
        amount: 120,
        allocations: [
          { documentId: doc.id, amount: 20.1 },
          { documentId: other.id, amount: 0 },
          { documentId: doc.id, amount: 40.4 },
          { documentId: '', amount: 5 },
          { documentId: other.id, amount: 39.2504 },
        ],
      });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('more applied than the payment is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 60);
      input.payment = paymentFor(w, doc, { amount: 50, allocations: [{ documentId: doc.id, amount: 60 }] });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('more applied to bills than paid is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 60);
      input.payment = paymentFor(w, doc, { amount: 50, allocations: [{ documentId: doc.id, amount: 60 }] });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a payment against a draft invoice is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 25, { status: 'draft' });
      input.payment = paymentFor(w, doc);
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a payment against a draft bill is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 25, { status: 'draft' });
      input.payment = paymentFor(w, doc);
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a payment kept on an invoice voided since can still be edited', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 80);
      p = await savePayment(paymentFor(w, doc, { date: '2026-10-05' }));
      await setDocumentStatus(doc.id, 'void');
      input.payment = { ...(await db.payments.get(p.id)), notes: 'Customer asked for a receipt' };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('more applied to an invoice voided since is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 80);
      p = await savePayment(paymentFor(w, doc, { amount: 100, allocations: [{ documentId: doc.id, amount: 50 }] }));
      await setDocumentStatus(doc.id, 'void');
      input.payment = { ...p, allocations: [{ documentId: doc.id, amount: 60 }] };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('an advance received before the lock date is applied to a later invoice', input, async () => {
      w = await kuwait();
      p = await savePayment(createPayment(w.companyId, { clientId: w.clientId, date: '2026-10-02', amount: 75, currency: 'KWD' }));
      await lock(w, '2026-10-31');
      doc = await issue(w, 'invoice', 75, { issueDate: '2026-11-10' });
      input.payment = { ...p, allocations: [{ documentId: doc.id, amount: 75 }] };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a change of amount in a locked period is refused', input, async () => {
      w = await kuwait();
      p = await savePayment(createPayment(w.companyId, { clientId: w.clientId, date: '2026-10-02', amount: 75, currency: 'KWD' }));
      await lock(w, '2026-10-31');
      input.payment = { ...p, amount: 80 };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a payment edited moves to the other invoice and keeps its number', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 40);
      other = await issue(w, 'invoice', 55);
      p = await savePayment(paymentFor(w, doc));
      input.payment = { ...p, amount: 55, allocations: [{ documentId: other.id, amount: 55 }], reference: 'Moved' };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a void payment can no longer be changed', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 40);
      p = await savePayment(paymentFor(w, doc));
      await db.payments.update(p.id, { voided: true, voidReason: 'Returned' });
      input.payment = { ...p, notes: 'x' };
    }, () => savePayment(input.payment));
  }

  // ------------------------------------------------------------------ credits applied

  {
    const input: Any = { action: 'savePayment' };
    await run('a credit note applied to an invoice', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 20);
      other = await issue(w, 'credit', 5);
      input.payment = createPayment(w.companyId, {
        direction: 'in',
        clientId: w.clientId,
        date: '2026-11-28',
        amount: 5,
        currency: 'KWD',
        method: 'credit_note',
        creditId: other.id,
        reference: other.number,
        allocations: [{ documentId: doc.id, amount: 5 }],
      });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a vendor credit applied to a bill, in part', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 90);
      other = await issue(w, 'vendor_credit', 30);
      input.payment = createPayment(w.companyId, {
        direction: 'out',
        clientId: w.vendorId,
        date: '2026-11-28',
        amount: 12.5,
        currency: 'KWD',
        method: 'credit_note',
        creditId: other.id,
        reference: other.number,
        allocations: [{ documentId: doc.id, amount: 12.5 }],
      });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a draft credit note is not applied', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 20);
      other = await issue(w, 'credit', 5, { status: 'draft' });
      input.payment = createPayment(w.companyId, {
        clientId: w.clientId,
        amount: 5,
        currency: 'KWD',
        method: 'credit_note',
        creditId: other.id,
        allocations: [{ documentId: doc.id, amount: 5 }],
      });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a dollar credit note applied at another rate', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 1000, { currency: 'USD', exchangeRate: 0.305 });
      other = await issue(w, 'credit', 400, { currency: 'USD', exchangeRate: 0.302 });
      input.payment = createPayment(w.companyId, {
        clientId: w.clientId,
        date: '2026-11-28',
        amount: 400,
        currency: 'USD',
        method: 'credit_note',
        creditId: other.id,
        reference: other.number,
        allocations: [{ documentId: doc.id, amount: 400 }],
      });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('an invoice holding back retention is paid once the amount due is paid', input, async () => {
      w = await kuwait(undefined, { retentionPercent: 5, retentionKind: 'contract' });
      doc = await issue(w, 'invoice', 1234.567);
      input.payment = paymentFor(w, doc, { method: 'bank_transfer' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('the second instalment of a dollar invoice settles it', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 1000, { currency: 'USD', exchangeRate: 0.3051 });
      await savePayment(paymentFor(w, doc, { amount: 333.33, exchangeRate: 0.3049, allocations: [{ documentId: doc.id, amount: 333.33 }] }));
      doc = await db.documents.get(doc.id);
      input.payment = paymentFor(w, doc, { exchangeRate: 0.3052 });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a fee goes to the fee account chosen', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 80);
      const fees = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      input.payment = paymentFor(w, doc, { method: 'link', provider: 'myfatoorah', fee: 2.4, feeAccountId: fees.id });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cheque paid another way leaves the cheques account', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 80);
      p = await savePayment(chequeFor(w, doc));
      input.payment = { ...p, method: 'knet', cheque: null };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a payment number typed by hand in another case is skipped', input, async () => {
      w = await kuwait();
      await savePayment(createPayment(w.companyId, { clientId: w.clientId, number: 'pay-0001', amount: 5, currency: 'KWD' }));
      doc = await issue(w, 'invoice', 80);
      input.payment = paymentFor(w, doc);
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('a credit note taken off an invoice by deleting its application', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 20);
      other = await issue(w, 'credit', 5);
      p = await savePayment(
        createPayment(w.companyId, { clientId: w.clientId, date: '2026-10-02', amount: 5, currency: 'KWD', method: 'credit_note', creditId: other.id, allocations: [{ documentId: doc.id, amount: 5 }] }),
      );
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'cancelApproval', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('an approver cancels a request on an invoice', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await link(w, STAFF, 'staff');
      await requestApproval({ kind: 'invoice_void', subject: doc, reason: 'Wrong client' });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(doc.id)).id;
    }, () => cancelApproval(input.id));
  }

  {
    const input: Any = { action: 'cancelApproval' };
    await run('a cheque request taken back on a device-only company leaves no scans', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 250);
      p = chequeFor(w, doc);
      await db.approvals.put({
        id: 'req-device', companyId: w.companyId, kind: 'cheque_create', subjectTbl: 'payments', subjectId: p.id,
        subjectNumber: '000123', before: null, after: { ...p, number: '' }, reason: '', status: 'pending', requestedBy: '',
        requestedAt: NOW, decidedBy: null, decidedAt: null, decisionNote: '', createdAt: NOW, updatedAt: NOW,
      } as Any);
      await addAttachment(w.companyId, p.id, SCAN);
      input.id = 'req-device';
    }, () => cancelApproval(input.id));
  }

  // ------------------------------------------------------------------ deleting and payment links

  {
    const input: Any = { action: 'deletePayment' };
    await run('a payment is deleted with its files; another payment keeps its own', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 25);
      p = await savePayment(paymentFor(w, doc));
      await addAttachment(w.companyId, p.id, SCAN);
      await addAttachment(w.companyId, p.id, { ...SCAN, name: 'transfer.pdf' });
      other = await savePayment(paymentFor(w, await issue(w, 'invoice', 10)));
      await addAttachment(w.companyId, other.id, SCAN);
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('a void payment stays on record', input, async () => {
      w = await kuwait();
      p = await savePayment(paymentFor(w, await issue(w, 'invoice', 25)));
      await db.payments.update(p.id, { voided: true, voidReason: 'Returned' });
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('a payment of a locked period stays', input, async () => {
      w = await kuwait();
      p = await savePayment(paymentFor(w, await issue(w, 'invoice', 15)));
      await lock(w, '2026-10-31');
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'setPaymentLink' };
    await run('a payment link that is not a full link is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 10);
      input.id = doc.id;
      input.link = { provider: 'tap', url: 'tap.company/pay', expiresAt: null };
    }, () => setPaymentLink(input.id, input.link));
  }

  {
    const input: Any = { action: 'setPaymentLink' };
    await run('a payment link is added to an invoice, trimmed', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 10);
      input.id = doc.id;
      input.link = { provider: 'myfatoorah', url: ' https://pay.myfatoorah.com/abc ', expiresAt: '2026-12-04' };
    }, () => setPaymentLink(input.id, input.link));
  }

  {
    const input: Any = { action: 'setPaymentLink' };
    await run('a payment link is removed', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 10);
      await setPaymentLink(doc.id, { provider: 'tap', url: 'https://tap.company/p/1', expiresAt: '' });
      input.id = doc.id;
      input.link = null;
    }, () => setPaymentLink(input.id, input.link));
  }

  // ------------------------------------------------------------------ cheques received and issued

  {
    const input: Any = { action: 'savePayment' };
    await run('a post-dated cheque received waits in 1150, its Civil ID kept without spaces', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 1250.75);
      input.payment = chequeFor(w, doc, {}, { drawerCivilId: ' 2850 1010 1237 ' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cheque needs its number', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 100);
      input.payment = chequeFor(w, doc, {}, { number: '  ' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cheque with a wrong Civil ID is refused', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 100);
      input.payment = chequeFor(w, doc, {}, { drawerCivilId: '12345' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cheque from the same client is not recorded twice', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 100);
      await savePayment(chequeFor(w, doc));
      input.payment = chequeFor(w, doc, { allocations: [] }, { bank: ' nbok ' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a post-dated cheque issued waits in 2150', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 480);
      input.payment = chequeFor(w, doc, {}, { drawer: '' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'depositCheque' };
    await run('a cheque in hand is deposited', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 300)));
      const bank = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.role === 'bank')!;
      Object.assign(input, { id: p.id, date: '2026-11-15', bankAccountId: bank.id });
    }, () => depositCheque(input.id, { date: input.date, bankAccountId: input.bankAccountId }));
  }

  {
    const input: Any = { action: 'depositCheque' };
    await run('a cheque is not deposited before it arrived', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 300)));
      Object.assign(input, { id: p.id, date: '2026-10-04' });
    }, () => depositCheque(input.id, { date: input.date }));
  }

  {
    const input: Any = { action: 'clearCheque' };
    await run('a deposited cheque clears into the bank', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 1250.75)));
      await depositCheque(p.id, { date: '2026-11-15' });
      Object.assign(input, { id: p.id, date: '2026-11-16' });
    }, () => clearCheque(input.id, { date: input.date }));
  }

  {
    const input: Any = { action: 'clearCheque' };
    await run('a cheque issued clears out of the bank when the vendor presents it', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      Object.assign(input, { id: p.id, date: '2026-11-17' });
    }, () => clearCheque(input.id, { date: input.date }));
  }

  {
    const input: Any = { action: 'clearCheque' };
    await run('a dollar cheque clears at the rate it was booked', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 500, { currency: 'USD', exchangeRate: 0.3051 });
      p = await savePayment(chequeFor(w, doc, { exchangeRate: 0.3049 }));
      Object.assign(input, { id: p.id, date: '2026-11-18' });
    }, () => clearCheque(input.id, { date: input.date }));
  }

  {
    const input: Any = { action: 'clearCheque' };
    await run('clearing respects the lock date', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      await lock(w, '2026-10-31');
      Object.assign(input, { id: p.id, date: '2026-10-20' });
    }, () => clearCheque(input.id, { date: input.date }));
  }

  {
    const input: Any = { action: 'clearCheque' };
    await run('a cheque is not cleared before it was deposited', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      await depositCheque(p.id, { date: '2026-11-15' });
      Object.assign(input, { id: p.id, date: '2026-11-14' });
    }, () => clearCheque(input.id, { date: input.date }));
  }

  {
    const input: Any = { action: 'returnCheque' };
    await run('a cleared cheque returned voids the payment, reverses the clearing and books the charge', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 1250.75)));
      await clearCheque(p.id, { date: '2026-11-16' });
      Object.assign(input, { id: p.id, date: '2026-11-20', reason: 'Insufficient funds', charge: 5 });
    }, () => returnCheque(input.id, { date: input.date, reason: input.reason, charge: input.charge }));
  }

  {
    const input: Any = { action: 'returnCheque' };
    await run('a deposited cheque returned without a reason leaves no entries', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 75.5)));
      await depositCheque(p.id, { date: '2026-11-15' });
      Object.assign(input, { id: p.id, date: '2026-11-17', reason: '  ' });
    }, () => returnCheque(input.id, { date: input.date, reason: input.reason }));
  }

  {
    const input: Any = { action: 'returnCheque' };
    await run('a cheque issued that bounced opens the bill again', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 200)));
      await clearCheque(p.id, { date: '2026-11-16' });
      Object.assign(input, { id: p.id, date: '2026-11-20', reason: 'Account closed' });
    }, () => returnCheque(input.id, { date: input.date, reason: input.reason }));
  }

  {
    const input: Any = { action: 'returnCheque' };
    await run('a return inside a closed period is refused', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      await clearCheque(p.id, { date: '2026-11-16' });
      await lock(w, '2026-11-30');
      Object.assign(input, { id: p.id, date: '2026-11-20', reason: 'Insufficient funds' });
    }, () => returnCheque(input.id, { date: input.date, reason: input.reason }));
  }

  {
    const input: Any = { action: 'returnCheque' };
    await run('a negative bank charge is refused', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      Object.assign(input, { id: p.id, date: '2026-11-20', reason: '', charge: -2 });
    }, () => returnCheque(input.id, { date: input.date, reason: input.reason, charge: input.charge }));
  }

  {
    const input: Any = { action: 'cancelCheque' };
    await run('a cheque never presented is cancelled and the invoice is owed again', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 90)));
      Object.assign(input, { id: p.id, date: '2026-11-10', reason: 'Given back to the client' });
    }, () => cancelCheque(input.id, { date: input.date, reason: input.reason }));
  }

  {
    const input: Any = { action: 'cancelCheque' };
    await run('a cancellation before the payment date is refused', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 90)));
      Object.assign(input, { id: p.id, date: '2026-10-01', reason: '' });
    }, () => cancelCheque(input.id, { date: input.date, reason: input.reason }));
  }

  {
    const input: Any = { action: 'cancelCheque' };
    await run('a cleared cheque is not cancelled', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 90)));
      await clearCheque(p.id, { date: '2026-11-16' });
      Object.assign(input, { id: p.id, date: '2026-11-17', reason: '' });
    }, () => cancelCheque(input.id, { date: input.date, reason: input.reason }));
  }

  {
    const input: Any = { action: 'replaceCheque' };
    await run('a returned cheque is replaced by a new one that pays the invoice again', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 600);
      p = await savePayment(chequeFor(w, doc));
      await returnCheque(p.id, { date: '2026-11-20', reason: 'Signature differs' });
      Object.assign(input, {
        id: p.id,
        input: { date: '2026-11-22', amount: 600, cheque: { number: '000200', bank: 'NBOK', date: '2026-11-30', drawer: 'Gulf Contracting' } },
      });
    }, () => replaceCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'replaceCheque' };
    await run('an open cheque is cancelled before it is replaced, for less', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 250);
      other = await issue(w, 'invoice', 100);
      p = await savePayment(
        chequeFor(w, doc, { amount: 350, allocations: [{ documentId: doc.id, amount: 250 }, { documentId: other.id, amount: 100 }] }),
      );
      Object.assign(input, {
        id: p.id,
        input: { date: '2026-10-10', amount: 300, cheque: { number: ' 000124 ', bank: 'NBOK', date: '2026-12-15', drawer: 'Gulf Contracting' } },
      });
    }, () => replaceCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'replaceCheque' };
    await run('a cheque replaced already is not replaced again', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 600)));
      await returnCheque(p.id, { date: '2026-11-20', reason: 'Signature differs' });
      await replaceCheque(p.id, { date: '2026-11-22', amount: 600, cheque: { number: '000200', bank: 'NBOK', date: '2026-11-30', drawer: 'Gulf Contracting' } });
      Object.assign(input, {
        id: p.id,
        input: { date: '2026-11-23', amount: 600, cheque: { number: '000201', bank: 'NBOK', date: '2026-11-30', drawer: 'Gulf Contracting' } },
      });
    }, () => replaceCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cleared cheque keeps its amount', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      const cleared = await clearCheque(p.id, { date: '2026-11-16' });
      input.payment = { ...cleared, amount: 50, allocations: [{ documentId: cleared.allocations[0].documentId, amount: 50 }] };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a cleared cheque can still change its notes', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      const cleared = await clearCheque(p.id, { date: '2026-11-16' });
      input.payment = { ...cleared, notes: 'Cleared at the counter', cheque: { ...cleared.cheque, status: 'held' } };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('a cleared cheque is not deleted', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 100)));
      await clearCheque(p.id, { date: '2026-11-16' });
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('a replacement deleted no longer replaces the old cheque', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 600)));
      await returnCheque(p.id, { date: '2026-11-20', reason: 'Signature differs' });
      other = await replaceCheque(p.id, { date: '2026-11-22', amount: 600, cheque: { number: '000200', bank: 'NBOK', date: '2026-11-30', drawer: 'Gulf Contracting' } });
      input.id = other.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a printed cheque that changes spoils its leaf', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      const printed = {
        ...p,
        cheque: {
          ...p.cheque,
          printedAt: '2026-11-20T08:00:00.000Z',
          printCount: 1,
          printedLayoutId: 'nbok',
          printedText: { date: '15/11/2026', payee: 'Made-up Supplies', words: ['Four hundred eighty'], figures: '480.000', layoutVersion: 1, number: '000123', bank: 'NBOK' },
          crossed: true,
        },
      };
      await db.payments.put(printed);
      input.payment = { ...printed, amount: 470, allocations: [{ documentId: p.allocations[0].documentId, amount: 470 }], cheque: { ...printed.cheque, number: '000124' } };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a printed cheque is not paid another way', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      const printed = { ...p, cheque: { ...p.cheque, printedAt: '2026-11-20T08:00:00.000Z', printCount: 1 } };
      await db.payments.put(printed);
      input.payment = { ...printed, method: 'bank_transfer' };
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'savePayment' };
    await run('a spoiled leaf is not used again', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await db.payments.put({ ...p, cheque: { ...p.cheque, number: '000130', spoiledLeaves: [{ number: '000129', at: NOW, reason: 'Misprint' }] } });
      input.payment = chequeFor(w, await issue(w, 'bill', 20), {}, { number: '000129' });
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('a printed cheque is cancelled, not deleted', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await db.payments.put({ ...p, cheque: { ...p.cheque, printedAt: '2026-11-20T08:00:00.000Z', printCount: 1 } });
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  // ------------------------------------------------------------------ security cheques

  {
    const input: Any = { action: 'saveSecurityCheque' };
    await run('a security cheque received is recorded off the books', input, async () => {
      w = await kuwait();
      input.cheque = createSecurityCheque(w.companyId, {
        clientId: w.clientId,
        number: ' 555001 ',
        bank: ' KFHO ',
        amount: 2000.0004,
        drawer: ' Gulf Contracting ',
        purpose: ' Rent deposit ',
        drawerCivilId: '2850 1010 1237',
        date: '',
      });
    }, () => saveSecurityCheque(input.cheque));
  }

  {
    const input: Any = { action: 'saveSecurityCheque' };
    await run('a security cheque needs an amount', input, async () => {
      w = await kuwait();
      input.cheque = createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', amount: 0 });
    }, () => saveSecurityCheque(input.cheque));
  }

  {
    const input: Any = { action: 'saveSecurityCheque' };
    await run('a security cheque is updated', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', amount: 2000, bank: 'KFHO' }));
      input.cheque = { ...saved, notes: 'Kept in the safe', date: '2027-01-31' };
    }, () => saveSecurityCheque(input.cheque));
  }

  {
    const input: Any = { action: 'returnSecurityCheque' };
    await run('a security cheque is given back', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', amount: 2000 }));
      Object.assign(input, { id: saved.id, date: '2026-12-31' });
    }, () => returnSecurityCheque(input.id, input.date));
  }

  {
    const input: Any = { action: 'cashSecurityCheque' };
    await run('a security cheque given back is not cashed', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', amount: 2000 }));
      await returnSecurityCheque(saved.id, '2026-12-31');
      Object.assign(input, { id: saved.id, input: { date: '2027-01-01' } });
    }, () => cashSecurityCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'cashSecurityCheque' };
    await run('a security cheque cashed pays the open invoices, oldest first', input, async () => {
      w = await kuwait();
      await issue(w, 'invoice', 700, { issueDate: '2026-10-05', dueDate: '2026-11-05' });
      await issue(w, 'invoice', 1500, { issueDate: '2026-10-01', dueDate: '2026-10-31' });
      await issue(w, 'invoice', 100, { currency: 'USD', exchangeRate: 0.3 });
      const saved = await saveSecurityCheque(
        createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', bank: 'KFHO', amount: 2000, drawer: 'Gulf Contracting', purpose: 'Guarantee', drawerCivilId: '285010101237' }),
      );
      Object.assign(input, { id: saved.id, input: { date: '2026-11-20', applyToOpen: true } });
    }, () => cashSecurityCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'cashSecurityCheque' };
    await run('a security cheque given out is cashed as a cheque issued', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(
        createSecurityCheque(w.companyId, { direction: 'out', number: '900001', bank: 'NBOK', amount: 450.5, date: '2026-11-01' }),
      );
      Object.assign(input, { id: saved.id, input: { date: '2026-11-21', clientId: w.vendorId } });
    }, () => cashSecurityCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'cashSecurityCheque' };
    await run('a security cheque without a contact asks for one', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { direction: 'out', number: '900001', amount: 450.5 }));
      Object.assign(input, { id: saved.id, input: { date: '2026-11-21' } });
    }, () => cashSecurityCheque(input.id, input.input));
  }

  {
    const input: Any = { action: 'deletePayment' };
    await run('the payment of a cashed security cheque deleted holds the cheque again', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', amount: 2000 }));
      p = await cashSecurityCheque(saved.id, { date: '2026-11-20' });
      input.id = p.id;
    }, () => deletePayment(input.id));
  }

  {
    const input: Any = { action: 'deleteSecurityCheque' };
    await run('a security cheque entered by mistake is deleted', input, async () => {
      w = await kuwait();
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { clientId: w.clientId, number: '555001', amount: 2000 }));
      input.id = saved.id;
    }, () => deleteSecurityCheque(input.id));
  }

  // ------------------------------------------------------------------ cheque confirmation

  {
    const input: Any = { action: 'savePayment', link: { userId: STAFF.userId, role: 'staff', approver: false } };
    await run('without cheque rules staff record a cheque at once', input, async () => {
      w = await kuwait();
      await link(w, STAFF, 'staff');
      input.payment = chequeFor(w, await issue(w, 'bill', 250));
    }, () => savePayment(input.payment), STAFF);
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: 'Pay before the 20th', byName: ' Sample Staff ' };
    await run('a cheque issued by staff waits as a request', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      input.call = { action: 'savePayment', payment: chequeFor(w, await issue(w, 'bill', 250)) };
    }, () => asking(() => savePayment(input.call.payment), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'savePayment', link: { userId: STAFF.userId, role: 'staff', approver: false } };
    await run('a cheque received by staff is recorded at once while the rules keep only issued ones', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      input.payment = chequeFor(w, await issue(w, 'invoice', 400));
    }, () => savePayment(input.payment), STAFF);
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: '', byName: '' };
    await run('a cheque asked for is checked as a payment first', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      doc = await issue(w, 'bill', 250);
      input.call = { action: 'savePayment', payment: chequeFor(w, doc, { amount: 200, allocations: [{ documentId: doc.id, amount: 250 }] }) };
    }, () => asking(() => savePayment(input.call.payment), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'savePayment', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a cheque waiting for confirmation is not recorded twice', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      doc = await issue(w, 'bill', 250);
      await asking(() => savePayment(chequeFor(w, doc)));
      await link(w, OWNER, 'owner');
      input.payment = chequeFor(w, doc);
    }, () => savePayment(input.payment));
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: 'OK', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('the owner confirms a cheque: numbered, dated as asked, posted and paying the bill', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      doc = await issue(w, 'bill', 250);
      p = chequeFor(w, doc, { date: '2026-10-05' });
      await asking(() => savePayment(p));
      await addAttachment(w.companyId, p.id, SCAN);
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'decide', decision: 'rejected', note: ' Wrong vendor ', inCloud: false, link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('the owner rejects a cheque: the note is kept and its scans go', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      doc = await issue(w, 'bill', 250);
      p = chequeFor(w, doc);
      await asking(() => savePayment(p));
      await addAttachment(w.companyId, p.id, SCAN);
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'rejected', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => input.inCloud);
    });
  }

  {
    const input: Any = { action: 'cancelApproval', link: { userId: STAFF.userId, role: 'staff', approver: false } };
    await run('whoever asked takes a cheque request back', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      p = chequeFor(w, await issue(w, 'bill', 250));
      await asking(() => savePayment(p));
      input.id = (await requestOf(p.id)).id;
    }, () => cancelApproval(input.id), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a cheque for a bill paid meanwhile fails clearly and stays approved', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      doc = await issue(w, 'bill', 250);
      p = chequeFor(w, doc);
      await asking(() => savePayment(p));
      await link(w, OWNER, 'owner');
      await savePayment(paymentFor(w, doc, { amount: 100, allocations: [{ documentId: doc.id, amount: 100 }] }));
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'applyApproval', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a cheque approved in a period locked meanwhile says why', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      p = chequeFor(w, await issue(w, 'bill', 250));
      await asking(() => savePayment(p));
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(p.id)).id;
      await decideApproval(input.id, 'approved');
      await lock(w, '2026-10-31');
    }, () => applyApproval(input.id));
  }

  {
    const input: Any = { action: 'savePayment', link: { userId: 'u-admin', role: 'admin', approver: true } };
    await run('an approver the owner chose records a cheque at once', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, { userId: 'u-admin' }, 'admin', true);
      input.payment = chequeFor(w, await issue(w, 'bill', 250));
    }, () => savePayment(input.payment), { userId: 'u-admin', userName: 'Sample Admin' });
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: 'Vendor asked for a later date', byName: 'Sample Staff' };
    await run('staff change a confirmed cheque only through confirmation', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      input.call = { action: 'savePayment', payment: { ...p, cheque: { ...p.cheque, date: '2026-12-01' }, notes: 'Later date' } };
    }, () => asking(() => savePayment(input.call.payment), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'requestCheque', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: '', byName: '' };
    await run('a change asked for that changes nothing is refused', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      input.ask = { action: 'save', table: 'payments', record: { ...p } };
    }, () => requestChequeConfirmation(input.ask, { reason: input.reason, byName: input.byName }), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a change confirmed is carried onto the cheque as it is now', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      await asking(() => savePayment({ ...p, cheque: { ...p.cheque, date: '2026-12-01' }, amount: 250 }));
      await link(w, OWNER, 'owner');
      await db.payments.update(p.id, { notes: 'Noted by the owner meanwhile' });
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: 'Entered twice', byName: 'Sample Staff' };
    await run('staff ask to delete a confirmed cheque', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      input.call = { action: 'deletePayment', id: p.id };
    }, () => asking(() => deletePayment(input.call.id), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a deletion confirmed deletes the cheque', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      await asking(() => deletePayment(p.id));
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: '', byName: 'Sample Staff' };
    await run('staff ask for the replacement of a returned cheque issued', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      await returnCheque(p.id, { date: '2026-11-20', reason: 'Insufficient funds' });
      input.call = {
        action: 'replaceCheque',
        id: p.id,
        input: { date: '2026-11-22', amount: 250.0004, cheque: { number: ' 000300 ', bank: ' NBOK ', date: '2026-11-30', drawer: ' Made-up Supplies ' } },
      };
    }, () => asking(() => replaceCheque(input.call.id, input.call.input), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a replacement confirmed is made under the request’s own payment id', input, async () => {
      w = await kuwait();
      await withRules(w);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 250)));
      await link(w, STAFF, 'staff');
      await returnCheque(p.id, { date: '2026-11-20', reason: 'Insufficient funds' });
      await asking(() =>
        replaceCheque(p.id, { date: '2026-11-22', amount: 250, cheque: { number: '000300', bank: 'NBOK', date: '2026-11-30', drawer: 'Made-up Supplies' } }),
      );
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: 'Tender guarantee', byName: 'Sample Staff' };
    await run('a security cheque given out by staff waits for confirmation', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      input.call = {
        action: 'saveSecurityCheque',
        cheque: createSecurityCheque(w.companyId, { direction: 'out', clientId: w.vendorId, number: ' 900001 ', bank: 'NBOK', amount: 1000, purpose: 'Tender' }),
      };
    }, () => asking(() => saveSecurityCheque(input.call.cheque), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a security cheque confirmed is recorded', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      const cheque = createSecurityCheque(w.companyId, { direction: 'out', clientId: w.vendorId, number: '900001', bank: 'NBOK', amount: 1000, purpose: 'Tender' });
      await asking(() => saveSecurityCheque(cheque));
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(cheque.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'ask', link: { userId: STAFF.userId, role: 'staff', approver: false }, reason: '', byName: 'Sample Staff' };
    await run('cashing a security cheque given out is asked for', input, async () => {
      w = await kuwait();
      await withRules(w);
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { direction: 'out', clientId: w.vendorId, number: '900001', bank: 'NBOK', amount: 1000 }));
      await issue(w, 'bill', 600);
      await link(w, STAFF, 'staff');
      input.call = { action: 'cashSecurityCheque', id: saved.id, input: { date: '2026-11-21', applyToOpen: true } };
    }, () => asking(() => cashSecurityCheque(input.call.id, input.call.input), input.reason, input.byName), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('cashing confirmed records a cheque issued paying the open bill', input, async () => {
      w = await kuwait();
      await withRules(w);
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { direction: 'out', clientId: w.vendorId, number: '900001', bank: 'NBOK', amount: 1000 }));
      await issue(w, 'bill', 600);
      await link(w, STAFF, 'staff');
      await asking(() => cashSecurityCheque(saved.id, { date: '2026-11-21', applyToOpen: true }));
      await link(w, OWNER, 'owner');
      await db.securityCheques.put({ ...(await db.securityCheques.get(saved.id))!, notes: 'Only the notes changed' });
      input.id = (await requestOf(saved.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('cashing is never confirmed for a cheque changed since it was asked', input, async () => {
      w = await kuwait();
      await withRules(w);
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { direction: 'out', clientId: w.vendorId, number: '900001', bank: 'NBOK', amount: 1000 }));
      await link(w, STAFF, 'staff');
      await asking(() => cashSecurityCheque(saved.id, { date: '2026-11-21' }));
      // Changed elsewhere all the same (an older app, then synced here).
      await db.securityCheques.put({ ...(await db.securityCheques.get(saved.id))!, number: '900999' });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(saved.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'applyApproval', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('carrying out a cashing again says why it can’t be', input, async () => {
      w = await kuwait();
      await withRules(w);
      const saved = await saveSecurityCheque(createSecurityCheque(w.companyId, { direction: 'out', clientId: w.vendorId, number: '900001', bank: 'NBOK', amount: 1000 }));
      await link(w, STAFF, 'staff');
      await asking(() => cashSecurityCheque(saved.id, { date: '2026-11-21' }));
      await db.securityCheques.put({ ...(await db.securityCheques.get(saved.id))!, amount: 1200 });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(saved.id)).id;
      await decideApproval(input.id, 'approved');
    }, () => applyApproval(input.id));
  }

  {
    const input: Any = { action: 'depositCheque', link: { userId: STAFF.userId, role: 'staff', approver: false } };
    await run('staff deposit a confirmed cheque without asking', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { cheques: { issued: true, received: true, securityOut: true } };
      });
      p = await savePayment(chequeFor(w, await issue(w, 'invoice', 400)));
      await link(w, STAFF, 'staff');
      Object.assign(input, { id: p.id, date: '2026-11-15' });
    }, () => depositCheque(input.id, { date: input.date }), STAFF);
  }

  // ------------------------------------------------------------------ approval requests on documents

  {
    const input: Any = { action: 'decide', decision: 'approved', note: 'Agreed', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a void approved voids with the reason, who and when, and frees the money paid', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'], expireDays: 7 };
      });
      doc = await issue(w, 'invoice', 300);
      await savePayment(paymentFor(w, doc, { amount: 100, allocations: [{ documentId: doc.id, amount: 100 }] }));
      await link(w, STAFF, 'staff');
      await requestApproval({ kind: 'invoice_void', subject: (await db.documents.get(doc.id))!, reason: 'Wrong client', byName: 'Sample Staff' });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(doc.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('an edit approved is carried onto the invoice as it is now', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await link(w, STAFF, 'staff');
      const proposal = { ...doc, notes: 'Delivered in two parts', items: [{ ...doc.items[0], unitPrice: 320 }] };
      await requestApproval({ kind: 'invoice_edit', subject: doc, proposal, reason: 'Price agreed', byName: 'Sample Staff' });
      await link(w, OWNER, 'owner');
      await savePayment(paymentFor(w, doc, { amount: 50, allocations: [{ documentId: doc.id, amount: 50 }] }));
      input.id = (await requestOf(doc.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('an un-void approved restores the invoice', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await setDocumentStatus(doc.id, 'void', undefined, { voidReason: 'By mistake' });
      await link(w, STAFF, 'staff');
      await requestApproval({ kind: 'invoice_unvoid', subject: (await db.documents.get(doc.id))!, reason: 'Voided by mistake' });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(doc.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'approved', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => false);
    });
  }

  {
    const input: Any = { action: 'decide', decision: 'rejected', note: 'Keep it', inCloud: true, link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a request rejected leaves the invoice as it was', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await link(w, STAFF, 'staff');
      await requestApproval({ kind: 'invoice_void', subject: doc, reason: 'Wrong client' });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(doc.id)).id;
      input.companyId = w.companyId;
    }, async () => {
      await decideApproval(input.id, 'rejected', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => input.inCloud);
    });
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: STAFF.userId, role: 'staff', approver: false } };
    await run('only an approver decides requests', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await link(w, STAFF, 'staff');
      await requestApproval({ kind: 'invoice_void', subject: doc, reason: 'Wrong client' });
      input.id = (await requestOf(doc.id)).id;
      input.companyId = w.companyId;
    }, () => decideApproval(input.id, 'approved'), STAFF);
  }

  {
    const input: Any = { action: 'decide', decision: 'approved', note: '', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('a request decided already is not decided again', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await link(w, STAFF, 'staff');
      await requestApproval({ kind: 'invoice_void', subject: doc, reason: 'Wrong client' });
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(doc.id)).id;
      input.companyId = w.companyId;
      await decideApproval(input.id, 'rejected');
    }, () => decideApproval(input.id, 'approved'));
  }

  {
    const input: Any = { action: 'decide', decision: 'rejected', note: 'Could not be done', inCloud: true, link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('an approved request that could not be carried out may still be rejected', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      p = chequeFor(w, await issue(w, 'bill', 250));
      await asking(() => savePayment(p));
      await link(w, OWNER, 'owner');
      input.id = (await requestOf(p.id)).id;
      input.companyId = w.companyId;
      await decideApproval(input.id, 'approved');
    }, async () => {
      await decideApproval(input.id, 'rejected', input.note);
      await carryOutDecided(input.companyId, [input.id], async () => input.inCloud);
    });
  }

  {
    const input: Any = { action: 'decideLocal', decision: 'approved', note: '' };
    await run('on a company kept on this device an approval is carried out at once', input, async () => {
      w = await kuwait((c) => {
        c.approvalRules = { documentTypes: ['invoice'] };
      });
      doc = await issue(w, 'invoice', 300);
      await db.approvals.put({
        id: 'req-local',
        companyId: w.companyId,
        kind: 'invoice_void',
        subjectTbl: 'documents',
        subjectId: doc.id,
        subjectNumber: doc.number,
        before: { status: 'sent' },
        after: { status: 'void', voidReason: 'Duplicate' },
        reason: 'Duplicate',
        status: 'pending',
        requestedBy: '',
        requestedAt: NOW,
        decidedBy: null,
        decidedAt: null,
        decisionNote: '',
        createdAt: NOW,
        updatedAt: NOW,
      } as Any);
      input.id = 'req-local';
    }, () => decideApproval(input.id, 'approved', input.note));
  }

  {
    const input: Any = { action: 'expirePending', on: '2026-11-28', link: { userId: OWNER.userId, role: 'owner', approver: false } };
    await run('requests waiting longer than the rules allow are cancelled on an approver’s device', input, async () => {
      w = await kuwait();
      await withRules(w);
      await link(w, STAFF, 'staff');
      const old = chequeFor(w, await issue(w, 'bill', 250));
      await asking(() => savePayment(old));
      const fresh = chequeFor(w, await issue(w, 'bill', 120), {}, { number: '000124' });
      await asking(() => savePayment(fresh));
      const request = await requestOf(old.id);
      await db.approvals.update(request.id, { requestedAt: '2026-11-10T08:00:00.000Z' });
      await link(w, OWNER, 'owner');
      input.companyId = w.companyId;
    }, () => expirePending(input.companyId, input.on));
  }

  // ------------------------------------------------------------------ expenses

  {
    const input: Any = { action: 'saveExpense' };
    await run('an expense is numbered and keeps who was paid, trimmed', input, async () => {
      w = await kuwait();
      const accounts = await db.accounts.where('companyId').equals(w.companyId).toArray();
      const rent = accounts.find((a) => a.code === '6000') ?? accounts.find((a) => a.type === 'expense')!;
      const bank = accounts.find((a) => a.role === 'bank')!;
      input.expense = createExpense(w.companyId, {
        date: '2026-11-20',
        accountId: rent.id,
        description: 'Office rent, November',
        amount: 450.0006,
        paidFromAccountId: bank.id,
        payee: '  Al Hamra Tower  ',
        reference: 'CHQ 12',
      });
    }, () => saveExpense(input.expense));
  }

  {
    const input: Any = { action: 'saveExpense' };
    await run('an expense paid to a vendor keeps no other name', input, async () => {
      w = await kuwait();
      const accounts = await db.accounts.where('companyId').equals(w.companyId).toArray();
      const category = accounts.find((a) => a.type === 'expense')!;
      input.expense = createExpense(w.companyId, {
        accountId: category.id,
        description: 'Paper',
        amount: 12,
        currency: 'USD',
        vendorId: w.vendorId,
        payee: 'Typed before',
        number: ' EXP-MANUAL ',
      });
    }, () => saveExpense(input.expense));
  }

  {
    const input: Any = { action: 'saveExpense' };
    await run('an expense needs an amount', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      input.expense = createExpense(w.companyId, { accountId: category.id, amount: 0 });
    }, () => saveExpense(input.expense));
  }

  {
    const input: Any = { action: 'saveExpense' };
    await run('an expense needs a category', input, async () => {
      w = await kuwait();
      input.expense = createExpense(w.companyId, { amount: 5 });
    }, () => saveExpense(input.expense));
  }

  {
    const input: Any = { action: 'saveExpense' };
    await run('an expense is updated, a vendor chosen after a name was typed', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      const saved = await saveExpense(createExpense(w.companyId, { accountId: category.id, amount: 30, payee: 'Driver' }));
      input.expense = { ...saved, vendorId: w.vendorId, amount: 31.5 };
    }, () => saveExpense(input.expense));
  }

  {
    const input: Any = { action: 'saveExpense' };
    await run('an expense in a locked period is refused', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      await lock(w, '2026-10-31');
      input.expense = createExpense(w.companyId, { accountId: category.id, amount: 30, date: '2026-10-15' });
    }, () => saveExpense(input.expense));
  }

  {
    const input: Any = { action: 'deleteExpense' };
    await run('an expense is deleted with its receipts', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      const saved = await saveExpense(createExpense(w.companyId, { accountId: category.id, amount: 30 }));
      await addAttachment(w.companyId, saved.id, { ...SCAN, name: 'receipt.jpg' });
      input.id = saved.id;
    }, () => deleteExpense(input.id));
  }

  {
    const input: Any = { action: 'deleteExpense' };
    await run('an expense of a locked period stays', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      const saved = await saveExpense(createExpense(w.companyId, { accountId: category.id, amount: 30, date: '2026-10-15' }));
      await lock(w, '2026-10-31');
      input.id = saved.id;
    }, () => deleteExpense(input.id));
  }

  // ------------------------------------------------------------------ recurring invoices

  const item = (name: string, unitPrice: number, extra: Any = {}) => ({
    id: 'i1', kind: 'item', productId: null, name, description: '', quantity: 1, unit: '', unitPrice, discount: 0, discountType: 'percent', taxes: [], ...extra,
  });

  {
    const input: Any = { action: 'generateDueInvoices', asOf: '2026-04-15' };
    await run('recurring invoices issue every missed period and stop after the last cycle', input, async () => {
      const c = await setupCompany({ name: 'Acme', currency: 'USD', locale: 'en-US' });
      const client = await saveClient(createClient(c.id, { name: 'Client' }));
      await db.recurring.put(
        createRecurring(c.id, {
          id: 'r1', clientId: client.id, name: 'Retainer', frequency: 'monthly', startDate: '2026-01-31', nextIssueDate: '2026-01-31',
          remainingCycles: 3, dueDays: 14, markSent: true,
          template: {
            ...createRecurring(c.id).template,
            currency: 'USD',
            items: [item('Support — :MONTH :YEAR', 500, { description: 'Week :WEEK, :QUARTER, day :DAY+1, :MONTHYEAR-1, :MONTHLY' })],
            charges: [{ id: 'ch1', label: 'Hosting :MONTH+1', amount: 20, taxes: [] }],
            poNumber: 'PO :YEAR-1',
            notes: 'For :MONTHYEAR',
          },
        }),
      );
      input.companyId = c.id;
    }, () => generateDueInvoices(input.companyId, input.asOf));
  }

  {
    const input: Any = { action: 'generateDueInvoices', asOf: '2026-02-10' };
    await run('Arabic month names for a client who gets Arabic documents', input, async () => {
      const c = await setupCompany({ name: 'Acme', currency: 'KWD', locale: 'en-KW' });
      const client = await saveClient(createClient(c.id, { name: 'Client', language: 'ar' }));
      await db.recurring.put(
        createRecurring(c.id, {
          clientId: client.id, startDate: '2026-02-01', nextIssueDate: '2026-02-01', remainingCycles: 1,
          template: { ...createRecurring(c.id).template, items: [item('دعم فني — :MONTH :YEAR (:QUARTER)', 50)], terms: ':MONTHYEAR+1' },
        }),
      );
      input.companyId = c.id;
    }, () => generateDueInvoices(input.companyId, input.asOf));
  }

  {
    const input: Any = { action: 'generateDueInvoices', asOf: '2026-03-10' };
    await run('recurring invoices hold back the client’s retention unless a certificate covers the date', input, async () => {
      const c = await setupCompany({ name: 'Al Waha Contracting', currency: 'KWD', locale: 'en-KW', address: KW });
      const client = await saveClient(
        createClient(c.id, {
          name: 'Ministry', retentionPercent: 5, retentionKind: 'tax',
          clearanceCertificates: [{ id: 'c1', number: 'MOF-1', issueDate: '2026-03-01', expiryDate: '2026-03-31' }],
        }),
      );
      await db.recurring.put(
        createRecurring(c.id, {
          clientId: client.id, frequency: 'monthly', startDate: '2026-02-01', nextIssueDate: '2026-02-01', remainingCycles: 2, markSent: true,
          template: { ...createRecurring(c.id).template, currency: 'KWD', items: [item('Maintenance', 1250.5)] },
        }),
      );
      input.companyId = c.id;
    }, () => generateDueInvoices(input.companyId, input.asOf));
  }

  {
    const input: Any = { action: 'generateDueInvoices', asOf: '2026-05-01' };
    await run('paused profiles and future dates are skipped', input, async () => {
      const c = await setupCompany({ name: 'Acme', currency: 'USD', locale: 'en-US' });
      const client = await saveClient(createClient(c.id, { name: 'Client' }));
      await db.recurring.bulkPut([
        createRecurring(c.id, { clientId: client.id, status: 'paused', startDate: '2026-01-01', nextIssueDate: '2026-01-01' }),
        createRecurring(c.id, { clientId: client.id, startDate: '2026-09-01', nextIssueDate: '2026-09-01' }),
      ]);
      input.companyId = c.id;
    }, () => generateDueInvoices(input.companyId, input.asOf));
  }

  {
    const input: Any = { action: 'generateDueInvoices', asOf: '2026-11-28' };
    await run('a profile due in a locked period creates nothing and does not stop the others', input, async () => {
      w = await kuwait();
      await lock(w, '2026-10-31');
      await db.recurring.bulkPut([
        createRecurring(w.companyId, {
          id: 'r-locked', clientId: w.clientId, name: 'Locked', startDate: '2026-10-15', nextIssueDate: '2026-10-15',
          template: { ...createRecurring(w.companyId).template, items: [item('Service', 10)] },
        }),
        createRecurring(w.companyId, {
          id: 'r-open', clientId: w.clientId, name: 'Open', frequency: 'weekly', startDate: '2026-11-14', nextIssueDate: '2026-11-14', markSent: true,
          template: { ...createRecurring(w.companyId).template, items: [item('Cleaning', 15)] },
        }),
      ]);
      input.companyId = w.companyId;
    }, () => generateDueInvoices(input.companyId, input.asOf));
  }

  {
    const input: Any = { action: 'issueNow' };
    await run('issuing now in a locked period says why', input, async () => {
      w = await kuwait();
      await lock(w, '2026-10-31');
      await db.recurring.put(
        createRecurring(w.companyId, {
          id: 'r-locked', clientId: w.clientId, startDate: '2026-10-15', nextIssueDate: '2026-10-15',
          template: { ...createRecurring(w.companyId).template, items: [item('Service', 10)] },
        }),
      );
      input.id = 'r-locked';
    }, () => issueNow(input.id));
  }

  {
    const input: Any = { action: 'issueNow' };
    await run('issuing a future invoice now dates it today, sends it and moves the profile on', input, async () => {
      w = await kuwait();
      await db.recurring.put(
        createRecurring(w.companyId, {
          id: 'r-next', clientId: w.clientId, name: 'Monthly retainer', frequency: 'quarterly', startDate: '2026-12-15', nextIssueDate: '2026-12-15', markSent: true,
          dueDays: 10.6, remainingCycles: 4,
          template: { ...createRecurring(w.companyId).template, currency: 'USD', exchangeRate: 0.306, items: [item('Retainer :QUARTER', 1000)], discount: 5 },
        }),
      );
      input.id = 'r-next';
    }, () => issueNow(input.id));
  }

  {
    const input: Any = { action: 'issueNow' };
    await run('a completed profile issues nothing', input, async () => {
      w = await kuwait();
      await db.recurring.put(
        createRecurring(w.companyId, { id: 'r-done', clientId: w.clientId, status: 'completed', nextIssueDate: null, remainingCycles: 0 }),
      );
      input.id = 'r-done';
    }, () => issueNow(input.id));
  }

  {
    const input: Any = { action: 'saveRecurring', asOf: '2026-11-28' };
    await run('a profile saved from the editor creates what is due now', input, async () => {
      w = await kuwait();
      input.profile = createRecurring(w.companyId, {
        clientId: w.clientId, name: 'Cleaning', frequency: 'biweekly', startDate: '2026-11-01', nextIssueDate: '2026-11-01',
        template: { ...createRecurring(w.companyId).template, items: [item('Cleaning', 25)] },
      });
      input.companyId = w.companyId;
    }, async () => {
      await db.recurring.put({ ...input.profile, updatedAt: new Date().toISOString() });
      await generateDueInvoices(input.companyId);
    });
  }

  {
    const input: Any = { action: 'setRecurringStatus', status: 'paused' };
    await run('a profile is paused', input, async () => {
      w = await kuwait();
      const profile = createRecurring(w.companyId, { clientId: w.clientId, startDate: '2026-12-01', nextIssueDate: '2026-12-01' });
      await db.recurring.put(profile);
      input.id = profile.id;
    }, async () => {
      const profile = (await db.recurring.get(input.id))!;
      await db.recurring.put({ ...profile, status: input.status, updatedAt: new Date().toISOString() });
    });
  }

  {
    const input: Any = { action: 'deleteRecurring' };
    await run('a profile is deleted, its invoices kept', input, async () => {
      w = await kuwait();
      const profile = createRecurring(w.companyId, {
        clientId: w.clientId, startDate: '2026-11-01', nextIssueDate: '2026-11-01',
        template: { ...createRecurring(w.companyId).template, items: [item('Cleaning', 25)] },
      });
      await db.recurring.put(profile);
      await issueNow(profile.id);
      input.id = profile.id;
    }, () => db.recurring.delete(input.id));
  }

  // ------------------------------------------------------------------ statement lines

  async function statement(w: World, amount: number, extra: Any = {}): Promise<Any> {
    const bank = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.role === 'bank')!;
    const result = await importStatement(w.companyId, bank.id, [{ date: '2026-11-25', description: 'TRANSFER FROM GULF CONTRACTING LTD', reference: '', amount, balance: null, ...extra }], 'statement.csv');
    return result.transactions[0];
  }

  {
    const input: Any = { action: 'createFromTransaction' };
    await run('a statement line becomes a payment of the invoice it pays', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'invoice', 300);
      const line = await statement(w, 320, { reference: 'FT2611250001' });
      Object.assign(input, { id: line.id, create: { kind: 'document', documentId: doc.id } });
    }, () => createFromTransaction(input.id, input.create));
  }

  {
    const input: Any = { action: 'createFromTransaction' };
    await run('a bill is paid with money going out only', input, async () => {
      w = await kuwait();
      doc = await issue(w, 'bill', 300);
      const line = await statement(w, 300);
      Object.assign(input, { id: line.id, create: { kind: 'document', documentId: doc.id } });
    }, () => createFromTransaction(input.id, input.create));
  }

  {
    const input: Any = { action: 'createFromTransaction' };
    await run('a statement line becomes an expense', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      const line = await statement(w, -18.75, { description: 'BANK CHARGES NOVEMBER', reference: 'CHG-11' });
      Object.assign(input, { id: line.id, create: { kind: 'expense', accountId: category.id, taxes: [], vendorId: null } });
    }, () => createFromTransaction(input.id, input.create));
  }

  {
    const input: Any = { action: 'createFromTransaction' };
    await run('an expense is money going out', input, async () => {
      w = await kuwait();
      const category = (await db.accounts.where('companyId').equals(w.companyId).toArray()).find((a) => a.type === 'expense')!;
      const line = await statement(w, 18.75);
      Object.assign(input, { id: line.id, create: { kind: 'expense', accountId: category.id, taxes: [], vendorId: null } });
    }, () => createFromTransaction(input.id, input.create));
  }

  // Unused helpers kept for scenarios to come.
  void ensurePaymentAccount;
  void other;

  // ------------------------------------------------------------------ cheques printed on their leaves

  const printing = (c: Any) => {
    c.chequePrinting = true;
  };
  const TEXT = { date: '15/11/2026', payee: 'Gulf Contracting', words: ['أربعمائة وثمانون دينارا'], figures: '**480.000**', layoutVersion: 1 };

  {
    const input: Any = { action: 'recordChequePrintAttempt' };
    await run('a cheque sent to the printer is logged', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      input.id = p.id;
    }, () => recordChequePrintAttempt(input.id));
  }

  {
    const input: Any = { action: 'recordChequePrinted', layoutId: 'preset-BRGN', crossed: true, text: { ...TEXT, crossing: 'يصرف للمستفيد الأول / A/C Payee Only' } };
    await run('a cheque printed is recorded with its leaf, crossed', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      input.id = p.id;
    }, () => recordChequePrinted(input.id, { layout: { id: input.layoutId }, text: input.text, crossed: input.crossed }));
  }

  {
    const input: Any = { action: 'recordChequePrinted', layoutId: 'layout-own', crossed: false, text: { ...TEXT, payee: 'Made-up Supplies' } };
    await run('a cheque printed to the vendor’s name keeps the vendor, not crossed', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480), {}, { drawer: '', bank: 'brgn ' }));
      await db.payments.put({ ...p, cheque: { ...p.cheque, crossed: true } });
      input.id = p.id;
    }, () => recordChequePrinted(input.id, { layout: { id: input.layoutId }, text: input.text, crossed: input.crossed }));
  }

  {
    const input: Any = { action: 'recordChequePrinted', layoutId: 'preset-BRGN', crossed: false, text: TEXT };
    await run('a print is not recorded while cheque printing is off', input, async () => {
      w = await kuwait();
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      input.id = p.id;
    }, () => recordChequePrinted(input.id, { layout: { id: input.layoutId }, text: input.text, crossed: input.crossed }));
  }

  {
    const input: Any = { action: 'recordChequePrinted', layoutId: 'preset-BRGN', crossed: false, text: TEXT };
    await run('a cheque printed is not recorded twice', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await recordChequePrinted(p.id, { layout: { id: 'preset-BRGN' }, text: TEXT, crossed: false });
      input.id = p.id;
    }, () => recordChequePrinted(input.id, { layout: { id: input.layoutId }, text: input.text, crossed: input.crossed }));
  }

  {
    const input: Any = { action: 'recordChequePrinted', layoutId: 'preset-BRGN', crossed: false, text: TEXT };
    await run('a cheque in dollars is not printed', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await db.payments.put({ ...p, currency: 'USD' });
      input.id = p.id;
    }, () => recordChequePrinted(input.id, { layout: { id: input.layoutId }, text: input.text, crossed: input.crossed }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed wrongly', nextNumber: ' 000124 ', text: TEXT };
    await run('a misprint spoils its leaf and the cheque moves to the next, its reference too', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber, text: input.text }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: '', nextNumber: '000124', text: TEXT };
    await run('a misprint with no reason given is recorded as spoiled', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480), { reference: 'INV-9' }));
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber, text: input.text }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed again', nextNumber: '000124' };
    await run('printing again spoils the printed leaf and takes the print off', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await recordChequePrinted(p.id, { layout: { id: 'preset-BRGN' }, text: TEXT, crossed: true });
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed again', nextNumber: '000122' };
    await run('a spoiled leaf’s number is refused as the next', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await db.payments.put({ ...p, cheque: { ...p.cheque, spoiledLeaves: [{ number: '000122 ', at: NOW, reason: 'Misprint' }] } });
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed wrongly', nextNumber: '000200', text: TEXT };
    await run('the next leaf recorded on another payment is refused', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await savePayment(chequeFor(w, await issue(w, 'bill', 20), { reference: '000200' }, { number: '000200' }));
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber, text: input.text }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed wrongly', nextNumber: '000201', text: TEXT };
    await run('a leaf spoiled on another payment is refused as the next', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      other = await savePayment(chequeFor(w, await issue(w, 'bill', 20), { reference: '000202' }, { number: '000202' }));
      await db.payments.put({ ...other, cheque: { ...other.cheque, spoiledLeaves: [{ number: '000201', at: NOW, reason: 'Misprint' }] } });
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber, text: input.text }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: '', nextNumber: '000131' };
    await run('a cheque on a leaf already spoiled only moves to the next', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480), { reference: '000130' }, { number: '000130' }));
      await db.payments.put({ ...p, cheque: { ...p.cheque, spoiledLeaves: [{ number: '000130', at: NOW, reason: 'Changed on another device after printing' }] } });
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed wrongly', nextNumber: '   ', text: TEXT };
    await run('the next leaf needs a number', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber, text: input.text }));
  }

  {
    const input: Any = { action: 'recordSpoiledLeaf', reason: 'Printed again', nextNumber: '000124' };
    await run('a cheque that cleared has no leaf to spoil', input, async () => {
      w = await kuwait(printing);
      p = await savePayment(chequeFor(w, await issue(w, 'bill', 480)));
      await clearCheque(p.id, { date: '2026-11-16' });
      input.id = p.id;
    }, () => recordSpoiledLeaf(input.id, { reason: input.reason, nextNumber: input.nextNumber }));
  }

  // ------------------------------------------------------------------ cheque layouts

  const moved = (layout: Any, x: number) => ({ ...layout, fields: { ...layout.fields, date: { ...layout.fields.date, x } } });

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a built-in layout saved becomes the company’s own, a version up and checked', input, async () => {
      w = await kuwait(printing);
      input.layout = { ...moved(presetLayout('BRGN', w.companyId), 126), name: ' Burgan Bank ', nameAr: ' بنك برقان ', calibrated: true };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a built-in layout saved unchanged keeps its version', input, async () => {
      w = await kuwait(printing);
      input.layout = { ...presetLayout('KFHO', w.companyId), nameAr: '  ', bank: 'kfho ' };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a checked layout moved again is no longer checked', input, async () => {
      w = await kuwait(printing);
      const own = await saveChequeLayout({ ...moved(presetLayout('BRGN', w.companyId), 126), calibrated: true });
      input.layout = { ...moved(own, 124), calibrated: true };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a layout only renamed keeps its version and its check', input, async () => {
      w = await kuwait(printing);
      const own = await saveChequeLayout({ ...moved(presetLayout('BRGN', w.companyId), 126), calibrated: true });
      input.layout = { ...own, name: 'Burgan (office printer)' };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a layout for a bank without a built-in one starts at version 1', input, async () => {
      w = await kuwait(printing);
      input.layout = { ...presetLayout('BRGN', w.companyId), id: 'layout-nbok', bank: 'NBOK', name: 'National Bank of Kuwait' };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a leaf smaller than a cheque is refused', input, async () => {
      w = await kuwait(printing);
      input.layout = { ...presetLayout('BRGN', w.companyId), size: { width: 90, height: 82 } };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a field outside the leaf is refused', input, async () => {
      w = await kuwait(printing);
      input.layout = moved(presetLayout('BRGN', w.companyId), 150);
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a layout moved more than 15 mm is refused', input, async () => {
      w = await kuwait(printing);
      input.layout = { ...presetLayout('BRGN', w.companyId), offset: { x: 0, y: -16 } };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('a layout without a name is refused', input, async () => {
      w = await kuwait(printing);
      input.layout = { ...presetLayout('BRGN', w.companyId), name: '  ' };
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout' };
    await run('layouts are not saved while cheque printing is off', input, async () => {
      w = await kuwait();
      input.layout = presetLayout('BRGN', w.companyId);
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'saveChequeLayout', cloud: { features: [] } };
    await run('a cloud company’s layout waits for the latest database script', input, async () => {
      w = await kuwait(printing);
      await link(w, OWNER, 'owner');
      input.layout = moved(presetLayout('BRGN', w.companyId), 126);
    }, () => saveChequeLayout(input.layout));
  }

  {
    const input: Any = { action: 'archiveChequeLayout' };
    await run('a company layout put away: the built-in one prints again', input, async () => {
      w = await kuwait(printing);
      const own = await saveChequeLayout(moved(presetLayout('BRGN', w.companyId), 126));
      input.id = own.id;
    }, () => archiveChequeLayout(input.id));
  }

  writeFixtures('payments', out);
});

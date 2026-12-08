import { db } from './db';
import { logActivity } from './activity';
import { createJournal, newJournalLine, saveJournal } from './accounting';
import { createPayment, savePayment } from './payments';
import { createExpense, saveExpense } from './purchases';
import { nowStamp } from './defaults';
import type {
  Account,
  BankMatch,
  BankTransaction,
  ID,
  ISODate,
  ManualJournal,
  StatementFormat,
  TaxLine,
} from './types';
import { fingerprints, type StatementLine } from '@/lib/banking/statement';
import { canWriteRecord, limitBlocksWrite, sameData } from '@/cloud/roles';
import type { CloudLink } from '@/cloud/types';
import { newId } from '@/lib/ids';
import { currencyPrecision, round } from '@/lib/money';
import { msg, t } from '@/i18n';
import { localName } from '@/i18n/names';

export class BankingError extends Error {}

/**
 * Why the person may not change the company's statement lines (import them,
 * match, record, ignore or delete them), or null when they may: the rule the
 * outbox applies to bank transactions (refuseByRole in cloud/outbox.ts), in
 * its words. Owners, admins and accountants, unless the owner made Maham
 * Books view only for them (or gave no access); anyone at all in a company
 * kept on this device only (no link).
 */
export function bankLinesRefusal(link: CloudLink | null): string | null {
  if (!link) return null;
  if (link.status === 'removed') {
    return t(
      'This company is no longer shared with you. Keep it as a company on this device or remove it.',
    );
  }
  if (link.role === 'viewer') return t('You can view this company but not change it.');
  if (limitBlocksWrite(link.role, link.permissions, 'bankTransactions', {})) {
    return t(
      'The owner has made this app view only for you. Ask the owner if you need to change it.',
    );
  }
  if (!canWriteRecord(link.role, 'bankTransactions', {})) {
    return t('Your role can’t make this change. Ask an owner, admin or accountant.');
  }
  return null;
}

/** Whether the person may change statement lines; false while the link is still being read. */
export function canChangeBankLines(link: CloudLink | null | undefined): boolean {
  return link !== undefined && bankLinesRefusal(link) === null;
}

/**
 * Adds statement lines to a bank account, skipping lines already imported
 * (overlapping statements are normal). With `format`, the account remembers
 * the layout the statement was read with (null: it forgets the one it had).
 */
export async function importStatement(
  companyId: ID,
  accountId: ID,
  lines: StatementLine[],
  fileName: string,
  format?: StatementFormat | null,
): Promise<{ added: number; duplicates: number; transactions: BankTransaction[] }> {
  return db.transaction(
    'rw',
    [db.bankTransactions, db.companies, db.accounts, db.activities],
    async () => {
      const company = await db.companies.get(companyId);
      const account = await db.accounts.get(accountId);
      if (!company || !account || account.companyId !== companyId) {
        throw new BankingError(t('Choose the account the statement belongs to.'));
      }
      const precision = currencyPrecision(company.currency);
      const keys = fingerprints(accountId, lines);
      const existing = new Set(
        (await db.bankTransactions.where('accountId').equals(accountId).toArray()).map(
          (t) => t.fingerprint,
        ),
      );
      const importId = newId();
      const stamp = nowStamp();
      const rows: BankTransaction[] = [];
      lines.forEach((line, i) => {
        if (existing.has(keys[i])) return;
        rows.push({
          id: newId(),
          companyId,
          accountId,
          date: line.date,
          description: line.description.trim(),
          reference: line.reference.trim(),
          amount: round(line.amount, precision),
          balance: line.balance === null ? null : round(line.balance, precision),
          ...(line.valueDate ? { valueDate: line.valueDate } : {}),
          fingerprint: keys[i],
          importId,
          position: i,
          match: null,
          ignored: false,
          createdAt: stamp,
          updatedAt: stamp,
        });
      });
      if (rows.length) await db.bankTransactions.bulkAdd(rows);
      if (format !== undefined) await rememberFormat(account, format, stamp);
      const vars = { count: rows.length, account: account.name, file: fileName };
      const arabic = { account: account.nameAr };
      await logActivity(companyId, 'bank', importId, 'imported', {
        text: fileName
          ? rows.length === 1
            ? msg('{count} statement line imported into {account} from {file}')
            : msg('{count} statement lines imported into {account} from {file}')
          : rows.length === 1
            ? msg('{count} statement line imported into {account}')
            : msg('{count} statement lines imported into {account}'),
        vars,
        arabic,
      });
      return { added: rows.length, duplicates: lines.length - rows.length, transactions: rows };
    },
  );
}

async function rememberFormat(account: Account, format: StatementFormat | null, stamp: string) {
  // Whatever the order of its keys (the cloud keeps records as jsonb, which
  // reorders them): an unchanged layout writes nothing.
  if (sameData(account.statementFormat ?? null, format)) return;
  const { statementFormat: _old, ...rest } = account;
  await db.accounts.put({
    ...rest,
    ...(format ? { statementFormat: format } : {}),
    updatedAt: stamp,
  });
}

async function setMatch(id: ID, match: BankMatch | null, ignored = false) {
  const tx = await db.bankTransactions.get(id);
  if (!tx) throw new BankingError(t('Statement line not found.'));
  await db.bankTransactions.put({ ...tx, match, ignored, updatedAt: nowStamp() });
}

export async function matchTransaction(id: ID, match: BankMatch): Promise<void> {
  const taken = await db.bankTransactions
    .filter((t) => t.id !== id && t.match?.source === match.source && t.match.id === match.id)
    .first();
  if (taken) throw new BankingError(t('That transaction is already matched to another line.'));
  await setMatch(id, match);
}

export async function unmatchTransaction(id: ID): Promise<void> {
  await setMatch(id, null);
}

export async function ignoreTransaction(id: ID, ignored: boolean): Promise<void> {
  await setMatch(id, null, ignored);
}

export async function deleteTransaction(id: ID): Promise<void> {
  await db.bankTransactions.delete(id);
}

/** Moves money between two of the company's own accounts. */
export async function saveTransfer(input: {
  companyId: ID;
  from: ID;
  to: ID;
  date: ISODate;
  amount: number;
  reference?: string;
}): Promise<ManualJournal> {
  if (input.from === input.to) throw new BankingError(t('Choose two different accounts.'));
  if (!(input.amount > 0)) throw new BankingError(t('Enter the amount transferred.'));
  const [from, to] = await db.accounts.bulkGet([input.from, input.to]);
  if (!from || !to) throw new BankingError(t('Choose both accounts.'));
  const names = { from: localName(from), to: localName(to) };
  return saveJournal(
    createJournal(input.companyId, {
      date: input.date,
      kind: 'transfer',
      reference: input.reference?.trim() || t('Transfer from {from} to {to}', names),
      status: 'posted',
      lines: [
        newJournalLine({
          accountId: to.id,
          debit: input.amount,
          description: t('From {account}', { account: names.from }),
        }),
        newJournalLine({
          accountId: from.id,
          credit: input.amount,
          description: t('To {account}', { account: names.to }),
        }),
      ],
    }),
  );
}

/** What a statement line can become when the books don't have it yet. */
export type CreateAction =
  | { kind: 'document'; documentId: ID }
  | { kind: 'expense'; accountId: ID; taxes: TaxLine[]; vendorId: ID | null }
  | { kind: 'transfer'; otherAccountId: ID }
  | { kind: 'account'; accountId: ID };

/** Records the statement line in the books and matches it to what was created. */
export async function createFromTransaction(id: ID, action: CreateAction): Promise<BankMatch> {
  const tx = await db.bankTransactions.get(id);
  if (!tx) throw new BankingError(t('Statement line not found.'));
  // The payment, expense or journal is saved before the line is matched, in
  // a transaction of its own: someone who may not match the line is turned
  // away before anything is saved, not left with an entry and no match.
  const refusal = bankLinesRefusal((await db.syncState.get(tx.companyId)) ?? null);
  if (refusal) throw new BankingError(refusal);
  const company = await db.companies.get(tx.companyId);
  if (!company) throw new Error(t('Company not found'));
  const amount = Math.abs(tx.amount);
  const memo = tx.reference || tx.description;
  let match: BankMatch;

  if (action.kind === 'document') {
    const doc = await db.documents.get(action.documentId);
    if (!doc || doc.companyId !== company.id) throw new BankingError(t('Document not found.'));
    const out = doc.type === 'bill';
    if (out !== tx.amount < 0) {
      throw new BankingError(
        out
          ? t('Bills are paid with money going out.')
          : t('Invoices are paid with money coming in.'),
      );
    }
    const payment = await savePayment(
      createPayment(company.id, {
        direction: out ? 'out' : 'in',
        clientId: doc.clientId,
        date: tx.date,
        amount,
        currency: company.currency,
        accountId: tx.accountId,
        method: 'bank_transfer',
        reference: memo.slice(0, 120),
        allocations: [
          { documentId: doc.id, amount: Math.min(amount, Math.max(0, doc.totals.balance)) },
        ],
      }),
    );
    match = { source: 'payment', id: payment.id };
  } else if (action.kind === 'expense') {
    if (tx.amount >= 0) throw new BankingError(t('An expense is money going out.'));
    const expense = await saveExpense(
      createExpense(company.id, {
        date: tx.date,
        accountId: action.accountId,
        description: tx.description.slice(0, 200),
        amount,
        taxes: action.taxes,
        currency: company.currency,
        paidFromAccountId: tx.accountId,
        vendorId: action.vendorId,
        reference: tx.reference,
      }),
    );
    match = { source: 'expense', id: expense.id };
  } else {
    const other = action.kind === 'transfer' ? action.otherAccountId : action.accountId;
    const into = tx.amount > 0;
    const journal =
      action.kind === 'transfer'
        ? await saveTransfer({
            companyId: company.id,
            from: into ? other : tx.accountId,
            to: into ? tx.accountId : other,
            date: tx.date,
            amount,
            reference: memo,
          })
        : await saveJournal(
            createJournal(company.id, {
              date: tx.date,
              reference: memo.slice(0, 120) || t('Bank transaction'),
              status: 'posted',
              lines: [
                newJournalLine({
                  accountId: tx.accountId,
                  debit: into ? amount : 0,
                  credit: into ? 0 : amount,
                  description: tx.description,
                }),
                newJournalLine({
                  accountId: other,
                  debit: into ? 0 : amount,
                  credit: into ? amount : 0,
                  description: tx.description,
                }),
              ],
            }),
          );
    match = { source: 'journal', id: journal.id };
  }
  await setMatch(tx.id, match);
  return match;
}

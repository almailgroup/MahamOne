import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import { cleanup, render, screen, waitFor, within } from '@testing-library/react';
import userEvent from '@testing-library/user-event';
import { createMemoryRouter, RouterProvider } from 'react-router';
import { db } from '@/db/db';
import { setupCompany } from '@/db/records';
import { importStatement, saveTransfer } from '@/db/banking';
import { CompanyProvider } from '@/app/company';
import { ConfirmProvider } from '@/components/ui/overlay';
import { AppGate } from '@/suite/app-gate';
import type { CloudLink } from '@/cloud/types';
import type { MemberPermissions, MemberRole } from '@/cloud/roles';
import BankingPage from './index';

/**
 * Who sees Banking's controls: Transfer for anyone who may change the books,
 * and importing, matching and a line's menu for those who may change
 * statement lines, as the iOS app and the outbox have it. Made-up data only.
 */

beforeEach(async () => {
  await db.delete();
  await db.open();
});
afterEach(cleanup);

/** A bank account with one statement line, and a transfer in the books of the same amount. */
async function companyAs(role: MemberRole | null, permissions?: MemberPermissions) {
  const company = await setupCompany({ name: 'Made-up Trading', currency: 'KWD' });
  const accounts = await db.accounts.where('companyId').equals(company.id).toArray();
  const bank = accounts.find((a) => a.role === 'bank')!;
  const cash = accounts.find((a) => a.role === 'cash')!;
  await saveTransfer({
    companyId: company.id,
    from: bank.id,
    to: cash.id,
    date: '2026-10-04',
    amount: 200,
  });
  await importStatement(
    company.id,
    bank.id,
    [
      {
        date: '2026-10-04',
        description: 'CASH WITHDRAWAL',
        reference: '',
        amount: -200,
        balance: null,
      },
    ],
    '',
  );
  if (role) {
    const link: CloudLink = {
      companyId: company.id,
      userId: 'user-1',
      role,
      status: 'ready',
      cursor: 0,
      name: company.name,
      linkedAt: '2026-12-01T08:00:00.000Z',
      lastSyncAt: null,
      lastError: null,
      lastErrorAt: null,
      permissions,
    };
    await db.syncState.put(link);
  }
  return { company, bank };
}

function renderPage(path: string) {
  const page = (
    <CompanyProvider fallback={<p>Loading</p>} onboarding={<p>Welcome</p>}>
      <AppGate app="books">
        <BankingPage />
      </AppGate>
    </CompanyProvider>
  );
  const router = createMemoryRouter(
    [
      { path: '/banking', element: page },
      { path: '/banking/:accountId', element: page },
    ],
    { initialEntries: [path] },
  );
  render(
    <ConfirmProvider>
      <RouterProvider router={router} />
    </ConfirmProvider>,
  );
}

const button = (name: string) => screen.queryByRole('button', { name });

/** Opens the account's page and the statement line's panel. */
async function openLine(bankId: string) {
  renderPage(`/banking/${bankId}`);
  const line = await screen.findByText('CASH WITHDRAWAL');
  await userEvent.click(line);
  return screen.findByText('Found in your books');
}

describe('Banking for each role', () => {
  it.each([null, 'owner', 'admin', 'accountant'] as const)(
    'lets %s import, match, record and use the line menu',
    async (role) => {
      const { bank } = await companyAs(role);
      await openLine(bank.id);
      await waitFor(() => expect(button('Import statement')).toBeInTheDocument());
      expect(button('Transfer')).toBeInTheDocument();
      expect(button('Actions for CASH WITHDRAWAL')).toBeInTheDocument();
      expect(button('Match')).toBeInTheDocument();
      expect(button('Record and match')).toBeInTheDocument();
    },
  );

  it('lets staff transfer and look at a line, but not import or match', async () => {
    const { bank } = await companyAs('staff');
    const found = await openLine(bank.id);
    await waitFor(() => expect(button('Transfer')).toBeInTheDocument());
    expect(button('Import statement')).toBeNull();
    expect(button('Actions for CASH WITHDRAWAL')).toBeNull();
    // What was found in the books is shown, without anything to do with it.
    const panel = found.parentElement!.parentElement!;
    expect(within(panel).getByText(/200\.000/)).toBeInTheDocument();
    expect(button('Match')).toBeNull();
    expect(button('Record and match')).toBeNull();
    expect(
      screen.getByText('Your role can’t make this change. Ask an owner, admin or accountant.'),
    ).toBeInTheDocument();
  });

  it.each([
    ['a viewer', 'viewer', undefined, 'You can view this company but not change it.'],
    [
      'an accountant the owner made Books view only for',
      'accountant',
      { apps: { books: 'view' } },
      'The owner has made this app view only for you. Ask the owner if you need to change it.',
    ],
  ] as const)('shows %s no Transfer, import or matching', async (_, role, permissions, why) => {
    const { bank } = await companyAs(role, permissions);
    await openLine(bank.id);
    expect(await screen.findByText(why)).toBeInTheDocument();
    expect(button('Transfer')).toBeNull();
    expect(button('Import statement')).toBeNull();
    expect(button('Actions for CASH WITHDRAWAL')).toBeNull();
    expect(button('Match')).toBeNull();
    expect(button('Record and match')).toBeNull();
  });

  it.each([
    ['staff', true, false],
    ['viewer', false, false],
    ['accountant', true, true],
  ] as const)(
    'offers %s the overview’s buttons by the same rules',
    async (role, transfer, lines) => {
      await companyAs(role);
      renderPage('/banking');
      // Once the role is read (staff and viewers are told payroll is left out).
      if (role === 'accountant') await screen.findByRole('button', { name: 'Import statement' });
      else await screen.findByText('Payroll isn’t included in what you see.');
      await waitFor(() => expect(Boolean(button('Transfer money'))).toBe(transfer));
      expect(Boolean(button('Import statement'))).toBe(lines);
    },
  );
});

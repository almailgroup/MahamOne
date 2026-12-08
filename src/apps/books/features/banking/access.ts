import { useCompany } from '@/app/company';
import { useCloudLink } from '@/cloud/hooks';
import { canWriteRecord, limitBlocksWrite } from '@/cloud/roles';
import type { CloudLink } from '@/cloud/types';
import { useReadOnly } from '@/components/ui/read-only';
import { bankLinesRefusal, canChangeBankLines } from '@/db/banking';

/** What the person may do on the Banking pages, as the iOS app has it. */
export interface BankingAccess {
  /**
   * Moves money between accounts (Transfer): anyone who may change the books,
   * not a viewer nor someone the owner made Maham Books view only for.
   */
  transfer: boolean;
  /**
   * Changes statement lines: imports a statement, matches a line or records
   * it, ignores, restores, unmatches or deletes it. The outbox's rule for
   * bank transactions (owners, admins and accountants, within the owner's
   * limits; anyone on a company kept on this device).
   */
  lines: boolean;
  /** Why the statement lines can't be changed, to say in a line's panel. */
  reason: string | null;
}

/** A transfer's journal, as the outbox judges it (staff make transfers too). */
const TRANSFER = { kind: 'transfer' };

/** Whether the outbox takes a transfer from the person; true on a company kept on this device. */
function mayTransfer(link: CloudLink | null): boolean {
  return (
    !link ||
    (link.status !== 'removed' &&
      canWriteRecord(link.role, 'journals', TRANSFER) &&
      !limitBlocksWrite(link.role, link.permissions, 'journals', TRANSFER))
  );
}

/** Nothing is offered until the person's role is known, so it never shows on a guess. */
export function useBankingAccess(): BankingAccess {
  const company = useCompany();
  const link = useCloudLink(company.id);
  // The view-only state the save buttons follow (a viewer, a company no
  // longer shared, Books made view only by the owner), and the link itself,
  // so it holds wherever the page is shown.
  const readOnly = useReadOnly();
  const known = link !== undefined;
  const edits = known && !readOnly.readOnly;
  const lines = edits && canChangeBankLines(link);
  return {
    transfer: edits && mayTransfer(link),
    lines,
    reason:
      !known || lines
        ? null
        : (bankLinesRefusal(link) ?? (readOnly.readOnly ? readOnly.reason : null)),
  };
}

import type { Client, Company, InvoiceDocument } from '@/db/types';
import { formatDate, formatMoney } from '@/lib/format';
import { today } from '@/lib/dates';
import { isLinkExpired } from '@/lib/whatsapp';

// What a document is sent with: the values of the company's email templates,
// the payment link and the client's phone. Kept apart from the dialogs (no
// React), so the iPhone app's PDF bundle (ios/pdf-renderer) words its emails
// and WhatsApp messages with the same code.

/** The online payment link to send: the document's own (unless expired), else the company's. */
export function documentPaymentLink(doc: InvoiceDocument, company: Company): string {
  if (doc.paymentLink?.url && !isLinkExpired(doc.paymentLink, today())) return doc.paymentLink.url;
  return company.payment.paymentLink?.trim() ?? '';
}

export function emailValues(doc: InvoiceDocument, company: Company, client: Client | null) {
  const contact = client?.contacts.find((c) => c.primary) ?? client?.contacts[0];
  const money = (n: number) =>
    formatMoney(n, doc.currency, company.locale, company.currencyDisplay ?? 'local');
  const link = documentPaymentLink(doc, company);
  return {
    client: client?.name ?? '',
    contact: contact?.name || client?.name || 'there',
    number: doc.number,
    amount: money(doc.totals.total),
    balance: money(doc.totals.balance),
    issueDate: formatDate(doc.issueDate, company.dateFormat, company.locale),
    dueDate: formatDate(doc.dueDate, company.dateFormat, company.locale) || '—',
    company: company.name,
    // Email templates are written by the company, in its own words.
    paymentLink: link ? `Pay online: ${link}` : '',
  };
}

/** The phone to send a WhatsApp message to: the main contact's, else the client's. */
export function clientPhone(client: Client | null): string {
  const contact =
    client?.contacts.find((c) => c.primary && c.phone) ?? client?.contacts.find((c) => c.phone);
  return contact?.phone || client?.phone || '';
}

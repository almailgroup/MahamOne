// The web's PDF renderer, bundled into the iPhone app (ios/App/Resources/PDFRenderer)
// and run there offline in a hidden web view (App/One/Shared/PDFRenderer.swift):
// the same model, templates and fonts as the web, so a document printed on the
// iPhone is the web's PDF. Build: npx vite build --config ios/pdf-renderer/vite.config.mjs.
import '@/pdf/buffer-shim';
import { pdf } from '@react-pdf/renderer';
import { registerFonts } from '@/pdf/fonts';
import { createPdfElement } from '@/pdf/element';
import { resolveFontUrl } from '@/pdf/font-urls';
import { buildRenderModel, qrLinkOf, type RenderableDocument } from '@/pdf/model';
import { documentTemplate } from '@/pdf/template-resolve';
import { qrDataUrl } from '@/lib/qr';
import { fileName } from '@/lib/file-names';
import { fillTemplate } from '@/lib/email';
import { shareMessage, type MessageLanguage } from '@/lib/whatsapp';
import { salesType } from '@/lib/document-types';
import {
  clientPhone,
  documentPaymentLink,
  emailValues,
} from '@/apps/books/features/documents/send-values';
import { buildStatement, type StatementSide } from '@/lib/statements';
import { buildVoucherModel, type VoucherInput } from '@/pdf/voucher/model';
import { renderVoucherPdf } from '@/pdf/voucher/render';
import { buildStatementModel } from '@/pdf/statement/model';
import { renderStatementPdf } from '@/pdf/statement/render';
import type { StatementLanguage } from '@/pdf/statement/words';
import {
  statementFileName,
  statementMessage,
} from '@/apps/books/features/statements/export';
import type {
  Client,
  Company,
  DocumentLanguage,
  InvoiceDocument,
  Payment,
  PayRun,
  PayrollSettings,
  SalaryFileLayout,
} from '@/db/types';
import {
  buildSalaryFile,
  formatSalaryPeriod,
  presetLayout,
  salaryFileCivilId,
  SALARY_FILE_COLUMN_ORDER,
  SALARY_FILE_COLUMNS,
  SALARY_FILE_PRESETS,
} from '@/lib/hr/salary-file';
import { payRunTotals } from '@/lib/hr/payroll';
import {
  checkBalances,
  csvStatement,
  DATE_FORMATS,
  detectDateFormats,
  type CsvMapping,
  type StatementLine,
} from '@/lib/banking/statement';
import { guessLayout, rememberedFormat, statementLayout, statementTable } from '@/lib/banking/layout';
import { applyPreset, presetOf, STATEMENT_PRESETS, type StatementPreset } from '@/lib/banking/presets';
import { readStatementFile } from '@/apps/books/features/banking/read-statement';
import type { StatementFormat } from '@/db/types';
import { currencyPrecision, toMinor } from '@/lib/money';
import { sampleClient, sampleCompany, sampleDocument } from '@/pdf/sample';
import { isAddressEmpty } from '@/lib/geo';
import { loadLanguage, type Language } from '@/i18n';
import { priceCosting, type CostingBasis } from '@/lib/hr/costing';
import { buildCostingSheet } from '@/pdf/costing-model';
import { renderCostingPdf } from '@/pdf/costing';
import type { StaffingCosting } from '@/db/types';

interface DocumentInput {
  doc: RenderableDocument & { templateId?: string | null };
  company: Company;
  client: Client | null;
  templateId?: string | null;
  language?: DocumentLanguage;
  accent?: string;
  /** The items' main pictures, by item id (data URLs), when the design prints them. */
  itemImages?: Record<string, string>;
  /** "Invoice INV-0042" in English, for the file's name. */
  title?: string;
}

async function base64(blob: Blob): Promise<string> {
  const bytes = new Uint8Array(await blob.arrayBuffer());
  let binary = '';
  for (let i = 0; i < bytes.length; i += 0x8000) {
    binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  }
  return btoa(binary);
}

/** `generatePdf` (src/components/pdf/use-pdf.ts): the document's PDF, as base64. */
async function renderDocument(input: DocumentInput): Promise<string> {
  const { doc, company, client } = input;
  const link = company.payment?.showQrCode ? qrLinkOf(doc, company) : '';
  const qrCode = link ? await qrDataUrl(link) : null;
  const model = buildRenderModel(doc, company, client, {
    qrCode,
    accent: input.accent,
    language: input.language,
    itemImages: input.itemImages,
  });
  const { element, fonts } = createPdfElement(model, input.templateId ?? documentTemplate(doc, company));
  registerFonts(fonts, resolveFontUrl);
  return base64(await pdf(element).toBlob());
}

interface TemplatePreviewInput {
  company: Company;
  type: 'invoice' | 'quote' | 'credit';
  language: DocumentLanguage;
  templateId: string;
}

/**
 * `PreviewDialog` (src/apps/books/pages/templates.tsx): a template with the
 * company's own details (sample ones where it has none) and sample items.
 */
async function renderTemplatePreview(input: TemplatePreviewInput): Promise<string> {
  const company = input.company;
  const sample = sampleCompany();
  const c: Company = {
    ...company,
    nameAr: company.nameAr || (company.name ? '' : sample.nameAr),
    address: isAddressEmpty(company.address) ? sample.address : company.address,
    email: company.email || sample.email,
    phone: company.phone || sample.phone,
    payment:
      company.payment?.bankDetails || company.payment?.paymentLink ? company.payment : sample.payment,
  };
  const client = sampleClient(c.id);
  // A quote shows the company's introduction, as new quotes get it.
  const intro = input.type === 'quote' ? (c.defaults?.quoteIntro ?? '') : '';
  const doc = sampleDocument(c, client, input.type, { currency: c.currency, intro }, input.language);
  return renderDocument({ doc, company: c, client, templateId: input.templateId, language: input.language });
}

interface CostSheetInput {
  costing: StaffingCosting;
  basis: CostingBasis;
  company: { name: string; nameAr?: string; currency: string; logo: string | null };
  customer: string;
  printedOn: string;
  language: Language;
}

/** The cost sheet of a manpower costing (`costSheet` in the costing editor). */
async function renderCostSheet(input: CostSheetInput): Promise<string> {
  await loadLanguage(input.language);
  const priced = priceCosting(input.costing, input.basis);
  const model = buildCostingSheet({
    costing: input.costing,
    priced,
    company: input.company,
    customer: input.customer,
    printedOn: input.printedOn,
  });
  return base64(await renderCostingPdf(model));
}

interface SendInput {
  doc: InvoiceDocument;
  company: Company;
  client: Client | null;
  kind?: 'document' | 'reminder';
}

/**
 * What the send dialogs start with (src/apps/books/features/documents/send-dialog.tsx):
 * the email's recipient, subject and body from the company's templates, and
 * the WhatsApp message in each language, with the client's phone.
 */
function sendTexts(input: SendInput) {
  const { doc, company, client } = input;
  const template =
    input.kind === 'reminder'
      ? company.emailTemplates.reminder
      : company.emailTemplates[salesType(doc.type)];
  const values = emailValues(doc, company, client);
  const contacts = (client?.contacts ?? []).filter((c) => c.email);
  const link = documentPaymentLink(doc, company);
  const message = (language: MessageLanguage) =>
    shareMessage({
      type: doc.type === 'quote' ? 'quote' : doc.type === 'credit' ? 'credit' : 'invoice',
      number: doc.number,
      total: doc.totals.total,
      balance: doc.status === 'void' ? 0 : doc.totals.balance,
      currency: doc.currency,
      dueDate: doc.dueDate,
      company,
      client,
      paymentLink: link,
      dateFormat: company.dateFormat,
      locale: company.locale,
      currencyDisplay: company.currencyDisplay ?? 'local',
      language,
    });
  return {
    to: contacts.find((c) => c.primary)?.email ?? contacts[0]?.email ?? client?.email ?? '',
    subject: fillTemplate(template.subject, values),
    body: fillTemplate(template.body, values),
    phone: clientPhone(client),
    whatsapp: { both: message('both'), en: message('en'), ar: message('ar') },
  };
}

interface StatementArgs {
  side: StatementSide;
  documents: InvoiceDocument[];
  payments: Payment[];
  from: string;
  to: string;
  currency: string;
  company: Company;
  client: Client;
  language?: StatementLanguage;
  printedOn: string;
}

/** `statementLanguageFor(client, company.language)` (statement-panel.tsx). */
function statementLanguageFor(client: Pick<Client, 'language'>, companyLanguage: string) {
  const pick = client.language ?? companyLanguage;
  return pick === 'ar' || pick === 'en' || pick === 'ar-en' ? pick : 'ar-en';
}

/**
 * A contact's statement (src/apps/books/features/statements/statement-panel.tsx):
 * built from their documents and payments as the web builds it, its PDF, its
 * file name and the WhatsApp message sent with it.
 */
async function renderStatement(input: StatementArgs) {
  const { side, documents, payments, from, to, currency, company, client } = input;
  const statement = buildStatement({ side, documents, payments, from, to, currency });
  const language = input.language ?? statementLanguageFor(client, company.language);
  const blob = await renderStatementPdf([
    buildStatementModel(statement, company, client, { language, printedOn: input.printedOn }),
  ]);
  return {
    base64: await base64(blob),
    name: `${statementFileName(client, statement)}.pdf`,
    message: statementMessage(statement, company, client, language),
  };
}

interface StatementsArgs {
  side: StatementSide;
  from: string;
  to: string;
  language: StatementLanguage;
  printedOn: string;
  company: Company;
  /** Each client's documents and payments, in the report's order. */
  items: { client: Client; documents: InvoiceDocument[]; payments: Payment[]; currency: string }[];
}

/**
 * Statements of account for every customer with a balance, in one PDF
 * (src/apps/books/pages/reports/receivables.tsx, `downloadAll`).
 */
async function renderStatements(input: StatementsArgs) {
  const { side, from, to, language, printedOn, company } = input;
  const models = input.items
    .map(({ client, documents, payments, currency }) => ({
      client,
      statement: buildStatement({ side, documents, payments, from, to, currency }),
    }))
    .filter((r) => r.statement.closing !== 0)
    .map((r) => buildStatementModel(r.statement, company, r.client, { language, printedOn }));
  if (models.length === 0) throw new Error('No statements to print.');
  const blob = await renderStatementPdf(models);
  return { base64: await base64(blob), name: `Statements ${from} to ${to}.pdf` };
}

/**
 * A payment's receipt or payment voucher, or an expense's payment voucher
 * (src/apps/books/pages/payments/voucher.tsx): its PDF and file name.
 */
async function renderVoucher(input: VoucherInput) {
  const model = buildVoucherModel(input);
  const blob = await renderVoucherPdf(model);
  return {
    base64: await base64(blob),
    // `pdfFileName(model.documentTitle, model.partyName)`.
    name: fileName([model.documentTitle, model.partyName], 'pdf', 'document'),
  };
}

/** Called by the app with the input as JSON: `{ ok, base64, name }` or `{ ok: false, error }`. */
interface SalaryFileArgs {
  run: PayRun;
  settings: PayrollSettings;
  /** The layout chosen; the company's saved one when absent. */
  layout?: SalaryFileLayout | null;
  /** A preset picked: its layout. */
  preset?: string | null;
  currency: string;
  /** `t('Salaries {period}')` in the interface language. */
  reference: string;
}

/**
 * The bank's salary transfer file of a pay run, as the web's dialog builds
 * it (features/payroll/salary-file-dialog.tsx), with what the dialog shows.
 */
function salaryFile(input: SalaryFileArgs) {
  const { run, settings } = input;
  const precision = currencyPrecision(input.currency);
  const layout = input.preset
    ? presetLayout(input.preset)
    : (input.layout ?? settings.salaryFile ?? presetLayout('wps'));
  const file = buildSalaryFile(
    run.lines.map((l) => ({
      employeeId: l.employeeId,
      employeeNumber: l.number,
      civilId: salaryFileCivilId(l),
      nameEn: l.name,
      nameAr: l.nameAr,
      iban: l.iban,
      accountNumber: l.accountNumber ?? '',
      amount: l.net,
    })),
    {
      layout,
      period: run.period,
      currency: input.currency,
      precision,
      pamFileNumber: settings.pamFileNumber,
      reference: input.reference,
    },
  );
  const payable = toMinor(payRunTotals(run.lines, precision).net, precision);
  return {
    layout,
    file,
    payable,
    precision,
    presets: SALARY_FILE_PRESETS.map((p) => ({ id: p.id, label: p.label })),
    columns: SALARY_FILE_COLUMN_ORDER.map((c) => ({ id: c, label: SALARY_FILE_COLUMNS[c].label })),
    periods: (['yyyymm', 'yyyy-mm', 'mm/yyyy'] as const).map((f) => ({
      id: f,
      label: formatSalaryPeriod(run.period, f),
    })),
  };
}

/**
 * A bank statement read as the web's import dialog reads it
 * (apps/books/features/banking/import-dialog.tsx): the file's rows stay
 * here between steps; each step answers what the dialog shows.
 */
let statementFile: { kind: StatementFormat['kind']; rows: string[][] } | { kind: 'ofx'; lines: StatementLine[] } | null =
  null;

interface StatementArgsIn {
  op: 'read' | 'start' | 'mapping' | 'preset' | 'remember';
  /** read: the file, as base64. */
  base64?: string;
  /** read: the account's remembered layout. */
  saved?: StatementFormat | null;
  preferDayFirst?: boolean;
  start?: number;
  mapping?: CsvMapping;
  preset?: StatementPreset;
}

function statementView(start: number, mapping: CsvMapping, preferDayFirst: boolean) {
  if (!statementFile || statementFile.kind === 'ofx') return null;
  const rows = statementFile.rows;
  const table = statementTable(rows, start);
  const parsed = csvStatement(table, mapping);
  const body = mapping.header ? table.slice(1) : table;
  return {
    start,
    mapping,
    preset: presetOf(mapping),
    lines: parsed.lines,
    skipped: parsed.skipped,
    balances: checkBalances(parsed.lines),
    // Totals and notes after the last line.
    footer: rows.length - start - table.length,
    width: Math.max(0, ...table.slice(0, 20).map((r) => r.length)),
    first: table[0] ?? [],
    dateFormats: detectDateFormats(
      body.map((r) => r[mapping.date] ?? ''),
      preferDayFirst,
    ),
  };
}

async function statement(input: StatementArgsIn) {
  const preferDayFirst = input.preferDayFirst ?? true;
  if (input.op === 'read') {
    const bytes = Uint8Array.from(atob(input.base64 ?? ''), (c) => c.charCodeAt(0));
    const content = await readStatementFile(bytes);
    const words = {
      formats: DATE_FORMATS.map((f) => ({ value: f.value, label: f.label })),
      presets: STATEMENT_PRESETS,
    };
    if (content.kind === 'ofx') {
      statementFile = { kind: 'ofx', lines: content.lines };
      return { kind: 'ofx', lines: content.lines, balances: checkBalances(content.lines), ...words };
    }
    statementFile = { kind: content.kind, rows: content.rows };
    const layout = statementLayout(content.rows, input.saved ?? undefined, preferDayFirst);
    return {
      kind: content.kind,
      rowCount: content.rows.length,
      // The rows offered as the start of the table.
      head: content.rows.slice(0, 50),
      remembered: layout.remembered,
      ...words,
      ...statementView(layout.start, layout.mapping, preferDayFirst),
    };
  }
  if (!statementFile || statementFile.kind === 'ofx') throw new Error('No statement is open.');
  if (input.op === 'start') {
    const layout = guessLayout(statementFile.rows, input.start ?? 0, preferDayFirst);
    return statementView(layout.start, layout.mapping, preferDayFirst);
  }
  if (input.op === 'preset') {
    const table = statementTable(statementFile.rows, input.start ?? 0);
    const mapping = applyPreset(table, input.mapping!, input.preset ?? 'signed');
    return statementView(input.start ?? 0, mapping, preferDayFirst);
  }
  if (input.op === 'remember') {
    return rememberedFormat(statementFile.kind, statementFile.rows, input.start ?? 0, input.mapping!);
  }
  return statementView(input.start ?? 0, input.mapping!, preferDayFirst);
}

async function run(
  kind: string,
  json: string,
): Promise<{
  ok: boolean;
  base64?: string;
  name?: string;
  texts?: ReturnType<typeof sendTexts>;
  message?: string;
  salaryFile?: ReturnType<typeof salaryFile>;
  statement?: unknown;
  error?: string;
}> {
  try {
    const input = JSON.parse(json) as unknown;
    if (kind === 'send') return { ok: true, texts: sendTexts(input as SendInput) };
    if (kind === 'salaryFile') return { ok: true, salaryFile: salaryFile(input as SalaryFileArgs) };
    if (kind === 'statement') return { ok: true, statement: await statement(input as StatementArgsIn) };
    if (kind === 'contactStatement') return { ok: true, ...(await renderStatement(input as StatementArgs)) };
    if (kind === 'statements') return { ok: true, ...(await renderStatements(input as StatementsArgs)) };
    if (kind === 'voucher') return { ok: true, ...(await renderVoucher(input as VoucherInput)) };
    if (kind === 'costSheet') {
      const sheet = input as CostSheetInput;
      return {
        ok: true,
        base64: await renderCostSheet(sheet),
        name: fileName([`Cost sheet ${sheet.costing.name}`], 'pdf', 'cost-sheet'),
      };
    }
    if (kind === 'templatePreview') {
      const preview = input as TemplatePreviewInput;
      return {
        ok: true,
        base64: await renderTemplatePreview(preview),
        name: fileName([preview.templateId, 'preview'], 'pdf', 'preview'),
      };
    }
    if (kind === 'document') {
      const document = input as DocumentInput;
      // `pdfFileName(title, client name)` (src/pdf/client.ts).
      const name = fileName([document.title ?? '', document.client?.name ?? ''], 'pdf', 'document');
      return { ok: true, base64: await renderDocument(document), name };
    }
    return { ok: false, error: `Unknown PDF: ${kind}` };
  } catch (error) {
    // Kept by the app's diagnostics in test builds.
    console.error(error instanceof Error ? (error.stack ?? error.message) : String(error));
    return { ok: false, error: error instanceof Error ? error.message : String(error) };
  }
}

(globalThis as { mahamPdf?: unknown }).mahamPdf = { run, ready: true };
// Tells the app it is ready (App/One/Shared/RendererDiagnostics.swift).
(
  globalThis as {
    webkit?: { messageHandlers?: { mahamReady?: { postMessage: (message: string) => void } } };
  }
).webkit?.messageHandlers?.mahamReady?.postMessage('ready');

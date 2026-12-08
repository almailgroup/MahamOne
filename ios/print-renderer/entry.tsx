// The web's print pages, bundled into the iPhone app (ios/App/Resources/PrintRenderer)
// and run there offline in a hidden web view (App/One/Shared/PrintRenderer.swift):
// the app hands over the records a page reads, the page renders as it does
// on the web, and the app prints it (or makes its PDF) with the web's print
// styles. Build: npx vite build --config ios/print-renderer/vite.config.mjs.
// An in-memory database, first: the page's records live only while it prints.
import 'fake-indexeddb/auto';
import './print.css';
import { StrictMode, useEffect, useState, type ReactNode } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes, useParams } from 'react-router';
import { db } from '@/db/db';
import { setCurrentCompanyId } from '@/db/records';
import { CompanyProvider, useCompany, useFormat } from '@/app/company';
import type { Product } from '@/db/types';
import { productKind } from '@/db/inventory';
import { useInventory, useUnitAmount } from '@/apps/books/features/inventory/use-inventory';
import { ItemListPrint, type ItemListKind } from '@/apps/books/pages/products/item-list-print';
import { loadLanguage, t, type Language } from '@/i18n';
import LetterPrintPage from '@/apps/people/pages/letters/print';
import PayslipsPage from '@/apps/people/pages/payroll/payslips';
import PayrollSummaryPage from '@/apps/people/pages/payroll/summary';
import SettlementPrintPage from '@/apps/people/pages/payroll/settlement-print';
import ChequePrintPage from '@/apps/books/pages/cheques/cheque-print';
import ChequeRegisterPrintPage from '@/apps/books/pages/cheques/print';
import ChequeTestPrintPage from '@/apps/books/pages/cheques/test-print';
import {
  canvasMeasure,
  ChequeLeaf,
  sampleFace,
  useChequeFit,
} from '@/apps/books/features/cheques/cheque-leaf';
import { MmPageStyle, type MmOffset } from '@/features/print/mm-page';
import type { ChequeLayout } from '@/db/types';
import { deviceChequeOffset } from '@/db/cheque-print';
import { layoutFor } from '@/lib/cheque-layouts';
import {
  chequeFace,
  chequePayee,
  fitFace,
  printedText,
  printRefusal,
  type ChequeFace,
} from '@/lib/cheque-print';
import StockCountPrintPage from '@/apps/books/pages/inventory/count-print';
import ItemLabelsPrintPage from '@/apps/books/pages/products/item-labels-print';
import { ReportDocument } from '@/apps/books/features/reports/report-document';
import {
  ReportLanguageProvider,
  useReportText,
  type ReportLanguage,
} from '@/apps/books/features/reports/report-language';
import type { ReportModel } from '@/apps/books/features/reports/model';

/** What the app hands over for a page that prints what it has worked out (a report). */
let extra: unknown = null;

/** The report's print styles (the web's PRINT_CSS, for a page that is only the report). */
const REPORT_CSS = `
@page { size: A4; margin: 14mm 12mm; }
body { background: #fff !important; }
.report-print { color: #0f172a; }
.report-print .print-page + .print-page { break-before: page; }
.report-print tr { break-inside: avoid; }
.report-print thead { display: table-header-group; }`;

function ReportBody({ models }: { models: ReportModel[] }) {
  const { ready } = useReportText();
  if (!ready) return <div role="status" />;
  return (
    <div className="report-print bg-white">
      {models.map((model, i) => (
        <ReportDocument key={`${model.file}-${i}`} model={model} mode="print" />
      ))}
    </div>
  );
}

/**
 * A report printed as the web prints it (`print(<ReportDocument mode="print" />)`),
 * or several, a page each (the auditor pack's Print financial statements).
 */
function ReportPrintPage() {
  const input = extra as { model?: ReportModel; models?: ReportModel[]; language: ReportLanguage } | null;
  if (!input) return null;
  const models = input.models ?? (input.model ? [input.model] : []);
  return (
    <ReportLanguageProvider initial={input.language}>
      <style>{REPORT_CSS}</style>
      <ReportBody models={models} />
    </ReportLanguageProvider>
  );
}

/**
 * The items list printed as the products page prints it (`printList`): the
 * product list or the price list, of the items the app shows, in its order.
 */
function ItemListPrintPage() {
  const input = extra as { kind: ItemListKind; ids: string[] } | null;
  const company = useCompany();
  const fmt = useFormat();
  const inventory = useInventory();
  const unitAmount = useUnitAmount();
  if (!input) return null;
  if (!inventory) return <div role="status" />;
  const byId = new Map(inventory.products.map((p) => [p.id, p]));
  const products = input.ids.map((id) => byId.get(id)).filter((p): p is Product => Boolean(p));
  return (
    <>
      <style>{REPORT_CSS}</style>
      <div className="report-print bg-white">
        <ItemListPrint
          company={company}
          kind={input.kind}
          products={products}
          onHand={(p) =>
            productKind(p) === 'stock' ? (inventory.levels.get(p.id)?.quantity ?? 0) : null
          }
          formatPrice={unitAmount}
          formatDate={fmt.date}
          formatQuantity={fmt.quantity}
        />
      </div>
    </>
  );
}

/** What the app hands over to preview a cheque layout as it is edited, before it is saved. */
interface LayoutPreviewInput {
  layout: ChequeLayout;
  /** The sample cheque's date (today on the iPhone). */
  date: string;
  crossed: boolean;
}

function LayoutPreview({ layout, date, crossed }: LayoutPreviewInput) {
  const face = sampleFace(layout, date, crossed);
  const fit = useChequeFit(layout, face);
  return (
    <>
      <MmPageStyle width={layout.size.width} height={layout.size.height} />
      {/* The layouts page's preview: the fields' outlines with a sample cheque, at the leaf's real size. */}
      <ChequeLeaf layout={layout} face={face} fit={fit} guides="print" label={t('Preview')} />
    </>
  );
}

/** The cheque layouts page's preview (`LayoutEditor`), of the layout the app is editing. */
function ChequeLayoutPreviewPage() {
  const input = extra as LayoutPreviewInput | null;
  if (!input) return null;
  return <LayoutPreview {...input} />;
}

/** A cheque's leaf as the cheque print page draws it (`PrintView`). */
interface ChequeLeafInput {
  layout: ChequeLayout;
  face: ChequeFace;
  /** The layout's offset with this device's printer's (`deviceChequeOffset`). */
  offset: MmOffset;
  number: string;
}

/**
 * What the cheque print page draws on the leaf, from the records the app
 * handed over, worked out as `chequeInfo` does: the layout, the face
 * (crossed as the cheque says) and where the printer puts it.
 */
async function chequeLeaf(paymentId: string): Promise<ChequeLeafInput | null> {
  const payment = await db.payments.get(paymentId);
  if (!payment?.cheque) return null;
  const vendor = payment.clientId ? ((await db.clients.get(payment.clientId)) ?? null) : null;
  const saved = await db.chequeLayouts.where('companyId').equals(payment.companyId).toArray();
  const layout = layoutFor(payment.cheque.bank, saved, payment.companyId);
  if (!layout) return null;
  const device = await deviceChequeOffset(layout);
  await leafFonts();
  const face = chequeFace(
    {
      amount: payment.amount,
      date: payment.cheque.date,
      payee: chequePayee(payment.cheque, vendor, layout.wordsLanguage),
    },
    layout,
    { crossed: Boolean(payment.cheque.crossed) },
  );
  return {
    layout,
    face,
    offset: { x: layout.offset.x + device.x, y: layout.offset.y + device.y },
    number: payment.cheque.number,
  };
}

function FaceLeaf({ layout, face, offset, number }: ChequeLeafInput) {
  const fit = useChequeFit(layout, face);
  return (
    <>
      <MmPageStyle width={layout.size.width} height={layout.size.height} />
      {/* The print page's leaf as it is: a field that doesn't fit is cut at its box at the smallest size, the outlines on screen only. */}
      <ChequeLeaf
        layout={layout}
        face={face}
        fit={fit}
        offset={offset}
        guides="screen"
        label={t('Cheque {number}', { number })}
      />
    </>
  );
}

/**
 * Only the cheque's leaf, as the cheque print page draws it, whatever
 * `printRefusal` says: the app's preview of a cheque that can't be printed
 * now (the web's page shows its leaf on screen then and leaves it off paper,
 * and the app shows the page's notes saying why).
 */
function ChequeFacePage() {
  const { id = '' } = useParams();
  const [leaf, setLeaf] = useState<ChequeLeafInput | null>();
  useEffect(() => {
    let live = true;
    chequeLeaf(id).then(
      (found) => {
        if (live) setLeaf(found);
      },
      (error: unknown) => {
        console.error(error instanceof Error ? (error.stack ?? error.message) : String(error));
        if (live) setLeaf(null);
      },
    );
    return () => {
      live = false;
    };
  }, [id]);
  if (leaf === undefined) return <div role="status" />;
  if (!leaf) return null;
  return <FaceLeaf {...leaf} />;
}

/** The web's routes of its print pages (apps/people/routes.tsx, apps/books/routes.tsx). */
const PAGES: { path: string; element: ReactNode }[] = [
  { path: '/people/letters/:id/print', element: <LetterPrintPage /> },
  { path: '/people/letters/print', element: <LetterPrintPage /> },
  { path: '/payroll/runs/:id/payslips', element: <PayslipsPage /> },
  { path: '/payroll/runs/:id/summary', element: <PayrollSummaryPage /> },
  { path: '/payroll/settlements/:id/print', element: <SettlementPrintPage /> },
  { path: '/payments-made/:id/cheque', element: <ChequePrintPage /> },
  { path: '/cheques/print', element: <ChequeRegisterPrintPage /> },
  { path: '/cheques/test-print', element: <ChequeTestPrintPage /> },
  { path: '/inventory/count/print', element: <StockCountPrintPage /> },
  { path: '/products/labels', element: <ItemLabelsPrintPage /> },
  { path: '/print/report', element: <ReportPrintPage /> },
  { path: '/print/items', element: <ItemListPrintPage /> },
  { path: '/print/cheque-layout', element: <ChequeLayoutPreviewPage /> },
  { path: '/print/cheque-face/:id', element: <ChequeFacePage /> },
];

interface PrintInput {
  /** The page and its query, as the web links to it. */
  path: string;
  companyId: string;
  /** The records the page reads, by table (`db` table names). */
  tables: Record<string, unknown[]>;
  language: Language;
  /** What a page prints that the app worked out (a report's model). */
  extra?: unknown;
}

let root: Root | null = null;

/** The paper the page asks for (its last `@page` rule), in millimetres. */
function pageRule(): { width: number; height: number; margin: number } {
  const sizes: Record<string, [number, number]> = { A4: [210, 297], A5: [148, 210] };
  let page = { width: 210, height: 297, margin: 10 };
  for (const style of document.querySelectorAll('style')) {
    const rule = /@page\s*{([^}]*)}/.exec(style.textContent ?? '');
    if (!rule) continue;
    const size = /size:\s*([^;]+);/.exec(rule[1])?.[1].trim() ?? '';
    const margin = /margin:\s*([\d.]+)mm/.exec(rule[1]);
    const named = sizes[size.toUpperCase()];
    const mm = /^([\d.]+)mm\s+([\d.]+)mm$/.exec(size);
    page = {
      width: named ? named[0] : mm ? Number(mm[1]) : page.width,
      height: named ? named[1] : mm ? Number(mm[2]) : page.height,
      margin: margin ? Number(margin[1]) : /margin:\s*0/.test(rule[1]) ? 0 : page.margin,
    };
  }
  return page;
}

/** Until the page has drawn what it loads: no spinner left, images decoded, fonts in. */
async function settled(timeout = 15000): Promise<void> {
  const start = Date.now();
  // Let the live queries answer first.
  await new Promise((r) => setTimeout(r, 50));
  while (Date.now() - start < timeout) {
    const busy = document.querySelector('[role="status"], .animate-spin');
    const images = [...document.images].filter((img) => !img.complete);
    if (!busy && images.length === 0) break;
    await new Promise((r) => setTimeout(r, 50));
  }
  await document.fonts.ready;
  await Promise.all([...document.images].map((img) => img.decode().catch(() => undefined)));
  // What a page reads a moment later (a cheque's printer offset, text measured
  // once its fonts are in) changes it again: wait until it holds still.
  await quiet(start, timeout);
}

/** Until nothing on the page has changed for `ms`, or the time is up. */
async function quiet(start: number, timeout: number, ms = 300): Promise<void> {
  const root = document.getElementById('root');
  if (!root) return;
  let last = Date.now();
  const observer = new MutationObserver(() => {
    last = Date.now();
  });
  observer.observe(root, { subtree: true, childList: true, characterData: true, attributes: true });
  try {
    while (Date.now() - last < ms && Date.now() - start < timeout) {
      await new Promise((r) => setTimeout(r, 50));
    }
  } finally {
    observer.disconnect();
  }
  await document.fonts.ready;
}

async function run(
  json: string,
): Promise<{ ok: boolean; error?: string; text?: string; page?: ReturnType<typeof pageRule> }> {
  try {
    const input = JSON.parse(json) as PrintInput;
    root?.unmount();
    root = null;
    await db.delete();
    await db.open();
    await db.transaction('rw', db.tables, async () => {
      for (const [name, rows] of Object.entries(input.tables)) {
        if (rows.length) await db.table(name).bulkPut(rows);
      }
    });
    await setCurrentCompanyId(input.companyId);
    extra = input.extra ?? null;
    await loadLanguage(input.language);
    document.documentElement.lang = input.language;
    document.documentElement.dir = input.language === 'ar' ? 'rtl' : 'ltr';
    const element = document.getElementById('root')!;
    root = createRoot(element);
    root.render(
      <StrictMode>
        <CompanyProvider fallback={null} onboarding={null}>
          <MemoryRouter initialEntries={[input.path]}>
            <Routes>
              {PAGES.map((page) => (
                <Route key={page.path} path={page.path} element={page.element} />
              ))}
            </Routes>
          </MemoryRouter>
        </CompanyProvider>
      </StrictMode>,
    );
    await settled();
    return { ok: true, text: element.innerText.slice(0, 2000), page: pageRule() };
  } catch (error) {
    // Kept by the app's diagnostics in test builds.
    console.error(error instanceof Error ? (error.stack ?? error.message) : String(error));
    return { ok: false, error: error instanceof Error ? error.message : String(error) };
  }
}

/**
 * Where the printed page breaks into sheets, in CSS pixels from the top, for
 * a page laid out with the print styles at the paper's printable width: at
 * every forced break (break-after or break-before: page, .print-page), and
 * within a stretch taller than a sheet, before the row or block the sheet's
 * end would cut through.
 */
function sheets(pageHeight: number): { y: number; height: number }[] {
  const root = document.getElementById('root')!;
  const top = root.getBoundingClientRect().top + window.scrollY;
  // The last thing printed: a wrapper as tall as the screen adds no blank sheet.
  let end = top;
  for (const element of root.querySelectorAll<HTMLElement>('*')) {
    const box = element.getBoundingClientRect();
    if (box.height === 0 || box.width === 0) continue;
    const own = [...element.childNodes].some((n) => n.nodeType === 3 && (n.textContent ?? '').trim() !== '');
    if (own || ['IMG', 'SVG', 'HR', 'svg'].includes(element.tagName)) end = Math.max(end, box.bottom + window.scrollY);
  }
  const forced = new Set<number>([top, end]);
  for (const element of root.querySelectorAll<HTMLElement>('*')) {
    const style = getComputedStyle(element);
    if (style.display === 'none') continue;
    const box = element.getBoundingClientRect();
    if (box.height === 0) continue;
    if (style.breakAfter === 'page' || style.pageBreakAfter === 'always') forced.add(box.bottom + window.scrollY);
    if (style.breakBefore === 'page' || style.pageBreakBefore === 'always') forced.add(box.top + window.scrollY);
  }
  const stops = [...forced].filter((y) => y >= top && y <= end).sort((a, b) => a - b);
  const blocks = [...root.querySelectorAll<HTMLElement>('tr, p, li, h1, h2, h3, h4, img, header, footer, section')]
    .map((element) => element.getBoundingClientRect())
    .filter((box) => box.height > 0 && box.height < pageHeight)
    .map((box) => ({ top: box.top + window.scrollY, bottom: box.bottom + window.scrollY }));
  const out: { y: number; height: number }[] = [];
  for (let i = 0; i + 1 < stops.length; i++) {
    let from = stops[i];
    const to = stops[i + 1];
    if (to - from < 1) continue;
    while (to - from > pageHeight + 0.5) {
      let cut = from + pageHeight;
      // Never through a row or a block that fits on a sheet: the sheet ends above it.
      const straddling = blocks.filter((b) => b.top < cut && b.bottom > cut && b.top > from + 1);
      if (straddling.length) cut = Math.min(...straddling.map((b) => b.top));
      out.push({ y: from, height: cut - from });
      from = cut;
    }
    out.push({ y: from, height: to - from });
  }
  return out;
}

/** The fonts a leaf is measured with (useMeasureText). */
async function leafFonts(): Promise<void> {
  const load = (weight: number, family: string, text?: string) =>
    document.fonts.load(`${weight} 16px ${family}`, text).catch(() => []);
  await Promise.all([
    load(500, "'Inter Variable'"),
    load(700, "'Inter Variable'"),
    load(500, "'IBM Plex Sans Arabic'", 'عربي'),
    load(700, "'IBM Plex Sans Arabic'", 'عربي'),
  ]);
  await document.fonts.ready;
}

/**
 * Whether the layouts page's sample cheque fits a layout being edited
 * (`useChequeFit(draft, sampleFace(draft, today(), crossed))`): the page warns
 * when the amount in words, in figures or the date doesn't.
 */
async function layoutFit(json: string): Promise<unknown> {
  const { layout, date, crossed } = JSON.parse(json) as LayoutPreviewInput;
  await leafFonts();
  const fit = fitFace(sampleFace(layout, date, crossed), layout, canvasMeasure());
  return { words: fit.words.fits, figures: fit.figures.fits, date: fit.date.fits, payee: fit.payee.fits };
}

/**
 * What the cheque print page works out for a cheque, from the records the
 * last `run` handed over: the layout it prints with, why it can't print
 * (`printRefusal`), whether each field fits on the leaf as the page measures
 * it, and the text a print records (`printedText`). The app shows the
 * page's notes and saves the print with it.
 */
async function chequeInfo(paymentId: string): Promise<unknown> {
  const payment = await db.payments.get(paymentId);
  if (!payment?.cheque) return { found: false };
  const refusal = printRefusal(payment);
  const vendor = payment.clientId ? ((await db.clients.get(payment.clientId)) ?? null) : null;
  const saved = await db.chequeLayouts.where('companyId').equals(payment.companyId).toArray();
  const layout = layoutFor(payment.cheque.bank, saved, payment.companyId);
  if (!layout) return { found: true, refusal, layout: null };
  await leafFonts();
  const face = chequeFace(
    {
      amount: payment.amount,
      date: payment.cheque.date,
      payee: chequePayee(payment.cheque, vendor, layout.wordsLanguage),
    },
    layout,
    { crossed: Boolean(payment.cheque.crossed) },
  );
  const fit = fitFace(face, layout, canvasMeasure());
  return {
    found: true,
    refusal,
    layout: {
      id: layout.id,
      bank: layout.bank,
      name: layout.name,
      nameAr: layout.nameAr ?? null,
      version: layout.version,
      calibrated: layout.calibrated,
      crossing: Boolean(layout.fields.crossing),
    },
    payee: face.payee,
    fit: {
      fits: fit.fits,
      words: fit.words.fits,
      payee: fit.payee.fits,
      figures: fit.figures.fits,
      date: fit.date.fits,
    },
    text: printedText(face, fit.words.lines, layout),
  };
}

declare global {
  interface Window {
    mahamPrint: {
      run: typeof run;
      sheets: typeof sheets;
      chequeInfo: typeof chequeInfo;
      layoutFit: typeof layoutFit;
      ready: boolean;
    };
  }
}

window.mahamPrint = { run, sheets, chequeInfo, layoutFit, ready: true };
// Tells the app it is ready (App/One/Shared/RendererDiagnostics.swift).
(
  globalThis as {
    webkit?: { messageHandlers?: { mahamReady?: { postMessage: (message: string) => void } } };
  }
).webkit?.messageHandlers?.mahamReady?.postMessage('ready');

// The web's print pages, bundled into the iPhone app (ios/App/Resources/PrintRenderer)
// and run there offline in a hidden web view (App/One/Shared/PrintRenderer.swift):
// the app hands over the records a page reads, the page renders as it does
// on the web, and the app prints it (or makes its PDF) with the web's print
// styles. Build: npx vite build --config ios/print-renderer/vite.config.mjs.
// An in-memory database, first: the page's records live only while it prints.
import 'fake-indexeddb/auto';
import './print.css';
import { StrictMode, type ReactNode } from 'react';
import { createRoot, type Root } from 'react-dom/client';
import { MemoryRouter, Route, Routes } from 'react-router';
import { db } from '@/db/db';
import { setCurrentCompanyId } from '@/db/records';
import { CompanyProvider } from '@/app/company';
import { loadLanguage, type Language } from '@/i18n';
import LetterPrintPage from '@/apps/people/pages/letters/print';
import PayslipsPage from '@/apps/people/pages/payroll/payslips';
import PayrollSummaryPage from '@/apps/people/pages/payroll/summary';
import SettlementPrintPage from '@/apps/people/pages/payroll/settlement-print';
import ChequePrintPage from '@/apps/books/pages/cheques/cheque-print';
import ChequeRegisterPrintPage from '@/apps/books/pages/cheques/print';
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

function ReportBody({ model }: { model: ReportModel }) {
  const { ready } = useReportText();
  if (!ready) return <div role="status" />;
  return (
    <div className="report-print bg-white">
      <ReportDocument model={model} mode="print" />
    </div>
  );
}

/** A report printed as the web prints it (`print(<ReportDocument mode="print" />)`). */
function ReportPrintPage() {
  const input = extra as { model: ReportModel; language: ReportLanguage } | null;
  if (!input) return null;
  return (
    <ReportLanguageProvider initial={input.language}>
      <style>{REPORT_CSS}</style>
      <ReportBody model={input.model} />
    </ReportLanguageProvider>
  );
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
  { path: '/inventory/count/print', element: <StockCountPrintPage /> },
  { path: '/products/labels', element: <ItemLabelsPrintPage /> },
  { path: '/print/report', element: <ReportPrintPage /> },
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

declare global {
  interface Window {
    mahamPrint: { run: typeof run; ready: boolean };
  }
}

window.mahamPrint = { run, ready: true };
// Tells the app it is ready (App/One/Shared/RendererDiagnostics.swift).
(
  globalThis as {
    webkit?: { messageHandlers?: { mahamReady?: { postMessage: (message: string) => void } } };
  }
).webkit?.messageHandlers?.mahamReady?.postMessage('ready');

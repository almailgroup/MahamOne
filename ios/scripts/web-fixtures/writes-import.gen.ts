// The web's own outputs for the import ports (MahamKit/Write/Import): Settings
// → Import's customers and vendors, products and services (with their stock),
// opening balances, open invoices and bills, and employees, from CSV files and
// Excel workbooks. Every name, number and amount is invented. From the
// repository root:
//   npx vitest run --config ios/scripts/web-fixtures/writes.gen.config.mjs writes-import
// writes ios/MahamKit/Tests/MahamKitTests/Fixtures/writes-import.json.
//
// Each import scenario's `input` holds the file (`csv`, or the `rows` of a
// workbook), the columns `guessColumns` found (`guessed`) and the ones used
// (`mapping`, with changes made by hand), the options, and the plan the web
// made of it before importing (`plan`, made with ids from `planIdStart`).
// The action is `commitImport` (or `importEmployees`), which plans the file
// again inside its transaction; `result` is what it returned. The scenario
// named "reading files and columns" holds the pure functions' cases
// (`input.cases`). Fixed ids and no outbox come from writes-setup.ts.
import { constants as zlibConstants, deflateRawSync } from 'node:zlib';
import { JSDOM } from 'jsdom';
import { scenario, writeFixtures, type Scenario } from './writes-harness';
import { idsUsed } from './writes-ids';
import { db } from '@/db/db';
import { saveClient, saveProduct, setupCompany } from '@/db/records';
import { createClient, createProduct } from '@/db/defaults';
import {
  commitImport,
  importEmployees,
  loadImportContext,
  planImport,
  readFileDate,
  type ImportOptions,
} from '@/db/import';
import { employeeNumberKey, readBloodGroup, readGender, readPhone } from '@/db/import-employees';
import {
  arabicNameFromFileName,
  BILL_TEMPLATE_ROWS,
  decodeCsv,
  guessColumns,
  IMPORT_COLUMNS,
  missingColumns,
  normalizeHeader,
  readImportFile,
  spreadsheetKind,
  STOCK_COLUMNS,
  TEMPLATE_ROWS,
  type ColumnMapping,
  type ImportKind,
} from '@/features/company/import-columns';
import {
  DATE_FORMATS,
  detectDateFormats,
  parseAmount,
  parseCsvRows,
  parseStatementDate,
} from '@/lib/banking/statement';
import { readXlsx } from '@/lib/xlsx';
import { toCsv } from '@/lib/csv';
import { isStatelessText, nationalityCode } from '@/lib/hr/nationalities';
import { arabicJobTitle, englishJobTitle } from '@/lib/hr/job-titles';
import { createEmployee, saveEmployee } from '@/db/people';
import { createLeaveRecord } from '@/db/payroll';
import { createComplianceDocument, saveComplianceDocument } from '@/db/renewals';
import { createWarehouse, ensureDefaultWarehouse, saveItem, saveWarehouse } from '@/db/inventory';
import { t } from '@/i18n';
import { setCounterReserver } from '@/lib/numbering';
import { buildWorkbook, fakeCardNumber, fakeCivilId, zohoWorkbook } from '@/test/workbook';
import { crc32 } from '@/apps/books/features/reports/zip';

// The Excel reader parses its XML with the browser's DOMParser.
(globalThis as { DOMParser?: unknown }).DOMParser = new JSDOM('').window.DOMParser;

const NOW = '2026-11-28T09:00:00.000Z';
const USER = { userId: 'u-owner', userName: 'Sample Owner' };
const KW = { line1: '', line2: '', city: 'Kuwait City', state: '', postalCode: '', country: 'KW' };

// eslint-disable-next-line @typescript-eslint/no-explicit-any
type Any = any;

const BASE: ImportOptions = {
  contactType: 'customer',
  documentType: 'invoice',
  asOf: '2026-09-30',
  dateFormat: 'dd/MM/yyyy',
  fileName: 'old-books.csv',
};

const out: Scenario[] = [];

/** A Kuwaiti company (KWD, the Kuwait chart), changed by `edit` once set up. */
async function kuwait(edit?: (company: Any) => void): Promise<string> {
  const company = await setupCompany({
    name: 'Al Waha Trading',
    currency: 'KWD',
    locale: 'en-KW',
    address: KW,
  });
  if (edit) {
    const stored: Any = await db.companies.get(company.id);
    edit(stored);
    await db.companies.put(stored);
  }
  return company.id;
}

const accountByCode = async (companyId: string, code: string) =>
  (await db.accounts.where('companyId').equals(companyId).toArray()).find((a) => a.code === code)!;

interface Setup {
  seed: () => Promise<string>;
  csv?: string;
  rows?: string[][];
  options?: Partial<ImportOptions>;
  /** Columns matched by hand after the guess. */
  mapping?: ColumnMapping;
  /** The columns a person who may not bring stock gets (STOCK_COLUMNS set aside). */
  noStock?: boolean;
  /** Options that depend on what the seed made (a warehouse's id). */
  optionsFor?: (companyId: string) => Promise<Partial<ImportOptions>>;
  /** Item codes from the cloud's counter: what it hands out (it notes what it is asked for). */
  counter?: number;
}

/**
 * An import: the file read and its columns guessed, the plan made as the
 * preview makes it (in the seed, so its ids come before the action's), then
 * the import itself.
 */
async function importing(name: string, kind: ImportKind, setup: Setup): Promise<void> {
  const input: Any = { action: kind === 'employees' ? 'importEmployees' : 'commitImport', kind };
  let companyId = '';
  let rows: string[][] = [];
  let mapping: ColumnMapping = {};
  let options: ImportOptions = BASE;
  const s = await scenario(
    name,
    {
      now: NOW,
      ...USER,
      input,
      seed: async () => {
        companyId = await setup.seed();
        rows = setup.rows ?? parseCsvRows(setup.csv ?? '');
        if (setup.csv !== undefined) input.csv = setup.csv;
        input.rows = rows;
        const guessed = guessColumns(kind, rows[0] ?? [], rows);
        input.guessed = guessed;
        mapping = { ...guessed, ...(setup.mapping ?? {}) };
        if (setup.noStock) {
          mapping = { ...mapping, ...Object.fromEntries(STOCK_COLUMNS.map((k) => [k, null])) };
        }
        input.mapping = mapping;
        options = {
          ...BASE,
          ...(setup.options ?? {}),
          ...(setup.optionsFor ? await setup.optionsFor(companyId) : {}),
        };
        input.options = options;
        input.missing = missingColumns(kind, mapping).map((c) => c.key);
        const link = await db.syncState.get(companyId);
        input.link = link ? { userId: link.userId, role: link.role, status: link.status } : null;
        input.planIdStart = idsUsed();
        const context = await loadImportContext(companyId, kind);
        input.plan = JSON.parse(JSON.stringify(planImport(kind, rows, mapping, options, context)));
      },
    },
    async () => {
      if (setup.counter !== undefined) {
        input.reserved = { counter: setup.counter, period: '' };
        input.requests = [];
        setCounterReserver(async ({ kind: what, date, min }) => {
          input.requests.push({ kind: what, date, min });
          return { counter: setup.counter!, period: '' };
        });
      }
      try {
        input.result =
          kind === 'employees'
            ? await importEmployees(companyId, rows, mapping, options)
            : await commitImport(companyId, kind, rows, mapping, options);
      } finally {
        setCounterReserver(null);
      }
    },
  );
  for (const tables of [s.before, s.after]) {
    for (const table of ['meta', 'syncState', 'outbox', 'syncRevs', 'fileQueue']) delete tables[table];
  }
  out.push(s);
}

/* -------------------------------------------------------------------------- */
/* Pure cases                                                                 */
/* -------------------------------------------------------------------------- */

const base64 = (bytes: Uint8Array) => Buffer.from(bytes).toString('base64');
const deflate = (data: Uint8Array) => new Uint8Array(deflateRawSync(data));

/** A ZIP archive of XML parts: stored, or deflated with zlib's default, fixed-code or level 0 blocks. */
function zipParts(parts: { name: string; data: string }[], method: 'store' | 'deflate' | 'fixed' | 'level0'): Uint8Array {
  const encoder = new TextEncoder();
  const chunks: Uint8Array[] = [];
  const central: Uint8Array[] = [];
  let offset = 0;
  for (const part of parts) {
    const name = encoder.encode(part.name);
    const data = encoder.encode(part.data);
    const body =
      method === 'store'
        ? data
        : new Uint8Array(
            deflateRawSync(
              data,
              method === 'fixed'
                ? { strategy: zlibConstants.Z_FIXED }
                : method === 'level0'
                  ? { level: 0 }
                  : {},
            ),
          );
    const local = new Uint8Array(30 + name.length);
    const lv = new DataView(local.buffer);
    lv.setUint32(0, 0x04034b50, true);
    lv.setUint16(4, 20, true);
    lv.setUint16(8, method === 'store' ? 0 : 8, true);
    lv.setUint32(14, crc32(data), true);
    lv.setUint32(18, body.length, true);
    lv.setUint32(22, data.length, true);
    lv.setUint16(26, name.length, true);
    local.set(name, 30);
    const entry = new Uint8Array(46 + name.length);
    const cv = new DataView(entry.buffer);
    cv.setUint32(0, 0x02014b50, true);
    cv.setUint16(10, method === 'store' ? 0 : 8, true);
    cv.setUint32(16, crc32(data), true);
    cv.setUint32(20, body.length, true);
    cv.setUint32(24, data.length, true);
    cv.setUint16(28, name.length, true);
    cv.setUint32(42, offset, true);
    entry.set(name, 46);
    chunks.push(local, body);
    central.push(entry);
    offset += local.length + body.length;
  }
  const size = central.reduce((n, c) => n + c.length, 0);
  const end = new Uint8Array(22);
  const ev = new DataView(end.buffer);
  ev.setUint32(0, 0x06054b50, true);
  ev.setUint16(8, parts.length, true);
  ev.setUint16(10, parts.length, true);
  ev.setUint32(12, size, true);
  ev.setUint32(16, offset, true);
  const out = new Uint8Array(offset + size + 22);
  let at = 0;
  for (const chunk of [...chunks, ...central, end]) {
    out.set(chunk, at);
    at += chunk.length;
  }
  return out;
}

const MAIN_NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main';
const REL_NS = 'http://schemas.openxmlformats.org/officeDocument/2006/relationships';

/** A workbook written by hand: prefixed elements, rich text, escapes, every cell type and date formats. */
function handWorkbook(method: 'store' | 'deflate' | 'fixed' | 'level0', bigRows = 0): Uint8Array {
  const big = Array.from(
    { length: bigRows },
    (_, i) =>
      `<x:row r="${i + 10}"><x:c r="A${i + 10}" t="inlineStr"><x:is><x:t>Row ${i % 97} of the sample</x:t></x:is></x:c><x:c r="B${i + 10}"><x:v>${(i * 37) % 1000}.${i % 10}</x:v></x:c><x:c r="C${i + 10}" s="1"><x:v>${45000 + (i % 400)}</x:v></x:c></x:row>`,
  ).join('');
  return zipParts(
    [
      {
        name: '_rels/.rels',
        data: `<?xml version="1.0" encoding="UTF-8" standalone="yes"?>\r\n<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://purl.oclc.org/ooxml/officeDocument/relationships/officeDocument" Target="xl/book.xml"/></Relationships>`,
      },
      {
        name: 'xl/book.xml',
        data: `<?xml version="1.0"?><!-- written by hand --><x:workbook xmlns:x="${MAIN_NS}" xmlns:rel="${REL_NS}"><x:workbookPr date1904="0"/><x:sheets><x:sheet name="Old" sheetId="1" state="veryHidden" rel:id="rId2"/><x:sheet name="Data &amp; more" sheetId="2" rel:id="rId1"/></x:sheets></x:workbook>`,
      },
      {
        name: 'xl/_rels/book.xml.rels',
        data: `<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="${REL_NS}/worksheet" Target="/xl/worksheets/data.xml"/><Relationship Id="rId2" Type="${REL_NS}/worksheet" Target="worksheets/old.xml"/><Relationship Id="rId3" Type="${REL_NS}/sharedStrings" Target="./strings/shared.xml"/><Relationship Id="rId4" Type="${REL_NS}/styles" Target="../xl/styles.xml"/></Relationships>`,
      },
      {
        name: 'xl/strings/shared.xml',
        data: `<sst xmlns="${MAIN_NS}"><si><t>Name</t></si><si><r><rPr><b/></rPr><t>Rich </t></r><r><t xml:space="preserve">text  </t></r><rPh><t>phonetic</t></rPh></si><si><t>Line_x000D__x000A_Two</t></si><si><t>&amp;&lt;&#1575;&#x645;&gt;</t></si><si><t>  padded\r\nline  </t></si></sst>`,
      },
      {
        name: 'xl/styles.xml',
        data: `<styleSheet xmlns="${MAIN_NS}"><numFmts count="4"><numFmt numFmtId="164" formatCode="&quot;Date: &quot;0.00"/><numFmt numFmtId="165" formatCode="[$-409]d-mmm-yy;@"/><numFmt numFmtId="166" formatCode="0.00\d"/><numFmt numFmtId="167" formatCode="[Red]0.00;[Blue]dd"/></numFmts><cellXfs count="7"><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/><xf numFmtId="165"/><xf numFmtId="166"/><xf numFmtId="167"/><xf numFmtId="22"/></cellXfs></styleSheet>`,
      },
      {
        name: 'xl/worksheets/old.xml',
        data: `<worksheet xmlns="${MAIN_NS}"><sheetData><row><c t="inlineStr"><is><t>Hidden</t></is></c></row></sheetData></worksheet>`,
      },
      {
        name: 'xl/worksheets/data.xml',
        data:
          `<x:worksheet xmlns:x="${MAIN_NS}"><x:sheetData>` +
          `<x:row r="1"><x:c r="A1" t="s"><x:v>0</x:v></x:c><x:c r="C1" t="str"><x:v>formula_x0009_text</x:v></x:c><x:c t="b"><x:v>1</x:v></x:c><x:c r="AA1" t="e"><x:v>#DIV/0!</x:v></x:c><x:c r="AB1" t="s"><x:v>1</x:v></x:c></x:row>` +
          `<x:row r="2"><x:c r="B2" s="1"><x:v>45000.75</x:v></x:c><x:c r="C2" s="2"><x:v>45000</x:v></x:c><x:c r="D2" s="3"><x:v>45000.99999</x:v></x:c><x:c r="E2" s="4"><x:v>1.5E-3</x:v></x:c><x:c r="F2" s="5"><x:v>12</x:v></x:c><x:c r="G2" t="d"><x:v>2026-08-15T00:00:00</x:v></x:c><x:c r="H2" t="d"><x:v>bad</x:v></x:c><x:c r="I2" t="inlineStr"><x:is><x:r><x:t>A</x:t></x:r><x:r><x:t>B</x:t></x:r></x:is></x:c><x:c r="J2"><x:v>  7  </x:v></x:c><x:c r="K2" s="6"><x:v>0</x:v></x:c><x:c r="L2" s="1"><x:v>60</x:v></x:c><x:c r="M2"><x:v>123456789012345678</x:v></x:c><x:c r="N2"><x:v>0.1</x:v></x:c><x:c r="O2"><x:v>3.14159265358979323846</x:v></x:c><x:c r="P2"><x:v>-2.5E+30</x:v></x:c><x:c r="Q2" s="1"><x:v>-1</x:v></x:c><x:c r="R2" t="b"><x:v>maybe</x:v></x:c><x:c r="S2" t="s"><x:v>9</x:v></x:c><x:c r="T2" s="1"><x:v>2958466</x:v></x:c></x:row>` +
          `<x:row r="3"><x:c r="A3"/><x:c r="B3" t="s"><x:v>2</x:v></x:c></x:row>` +
          `<x:row r="4"><x:c r="A4"><x:v></x:v></x:c></x:row>` +
          `<x:row r="5"><x:c r="C5" t="s"><x:v>3</x:v></x:c><x:c r="A5" t="s"><x:v>4</x:v></x:c><x:c t="str"><x:v>after A</x:v></x:c><x:c r="C5" t="str"><x:v>again C</x:v></x:c></x:row>` +
          `<x:row r="6"><x:c r="a6" t="str"><x:v>lower</x:v></x:c><x:c r="B" t="str"><x:v>no number</x:v></x:c><x:c r="7C" t="str"><x:v>bad ref</x:v></x:c></x:row>` +
          big +
          `</x:sheetData></x:worksheet>`,
      },
    ],
    method,
  );
}

async function cases(): Promise<Any> {
  const csvTexts = [
    'Name,Amount\r\n"Al Noor, Trading",1250.750\r\n',
    '﻿الاسم;المبلغ\n"شركة ""النور"""; 12,5 \n\n;\n',
    'Item\tSize\nMonitor 27",  "  big  " \nlast\t',
    'a,b\n"multi\nline",2\r"x" y,3',
    '',
    'Name,Notes\n  spaced  ,"quoted, with comma"   \n,\n',
  ];
  const csv = csvTexts.map((text) => ({ text, rows: parseCsvRows(text) }));

  const encoder = new TextEncoder();
  const utf16 = (text: string, little: boolean) => {
    const bytes = [little ? 0xff : 0xfe, little ? 0xfe : 0xff];
    for (const unit of text.split('').map((c) => c.charCodeAt(0))) {
      bytes.push(...(little ? [unit & 0xff, unit >> 8] : [unit >> 8, unit & 0xff]));
    }
    return new Uint8Array(bytes);
  };
  const decodeBytes = [
    encoder.encode('﻿Name,Amount\nالنور,1'),
    encoder.encode('Name\nplain'),
    utf16('Name\tاسم\n1\t2', true),
    utf16('Name,اسم', false),
    // Windows Arabic (1256): "اسم,Ü" and a few others.
    new Uint8Array([0xc7, 0xd3, 0xe3, 0x2c, 0x41, 0x80, 0x8a, 0xe0, 0xff, 0x0a, 0x31]),
  ];
  const decode = decodeBytes.map((bytes) => ({ base64: base64(bytes), text: decodeCsv(bytes) }));

  const books = [
    buildWorkbook([
      ['Name', 'Amount', 'Date', 'Paid', 'Code'],
      ['  Al Noor  Trading ', 1250.75, { date: '2026-08-15' }, true, '000424'],
      [],
      ['شركة النور', 0.1 + 0.2, { date: '1899-12-29' }, false, 289010112345],
      ['Sparse', null, null, null, 'last'],
    ]),
    buildWorkbook(
      [
        ['Name', 'Name'],
        ['Fatima & Co <W.L.L.>', 'Fatima & Co <W.L.L.>'],
        ['1e21 big', 1e21],
        ['tiny', 1.23456789012345e-7],
      ],
      { sharedStrings: true, deflate, hiddenFirstSheet: true, sheetName: 'Staff' },
    ),
    buildWorkbook([['Date'], [{ date: '2026-02-28' }], [{ date: '1904-01-01' }]], { date1904: true }),
    buildWorkbook([['Date', 'Early'], [{ date: '1900-02-28' }, { date: '1900-03-01' }]]),
    zohoWorkbook(undefined, { deflate }),
    handWorkbook('store'),
    handWorkbook('fixed'),
    handWorkbook('level0', 40),
    handWorkbook('deflate', 3000),
    buildWorkbook([['Name']]).slice(0, 40),
    encoder.encode('Name,Amount\nA,1'),
  ];
  const xlsx: Any[] = [];
  for (const bytes of books) {
    try {
      xlsx.push({ base64: base64(bytes), kind: spreadsheetKind(bytes), rows: await readXlsx(bytes) });
    } catch (e) {
      xlsx.push({ base64: base64(bytes), kind: spreadsheetKind(bytes), error: (e as Error).message });
    }
  }
  const files: Any[] = [];
  for (const [bytes, name] of [
    [books[0], 'book.xlsx'],
    [encoder.encode('Name,Amount\nA,1'), 'list.csv'],
    [new Uint8Array([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1, 0, 0]), 'old.xls'],
    [encoder.encode('Name'), 'renamed.XLS'],
  ] as const) {
    try {
      files.push({ base64: base64(bytes), name, rows: await readImportFile(bytes.slice().buffer as ArrayBuffer, name) });
    } catch (e) {
      files.push({ base64: base64(bytes), name, error: (e as Error).message });
    }
  }

  const amountTexts = [
    '1,250.750', '1.250,75', '12,500', '0,250', ',5', '(45.000)', '45.000-', '-12', '+7', 'KWD 1,000',
    'د.ك. 12.500', '12.500 K.D.', '100 DR', '100 CR', '250 مدين', '250 دائن', '١٢٣٫٥', 'abc', '', '1.2.3',
    '1,2,3', '١٬٢٣٤', ' 3 ', '$ 9.99', '12.', '.5', '--5', '1e3', '1.234,5', '1,234.5', '1.234.567,89', '(12)-',
    '-(12)', '12 dr', 'k.d 5', 'دينار كويتي 7', '5 فلس', '1٬250٫750', '0,5', '00,250', ',', '()', '+', '-0',
    '12-', '1 234 567', '\u200e-45.5', '9'.repeat(400),
  ];
  const amounts = amountTexts.map((text) => ({ text, value: parseAmount(text) }));

  const dateTexts = [
    '15/08/2026', '5/8/26', '08/15/2026', '2026-08-15', '2026-8-5', '2026-08-15T10:00:00', '15.08.2026',
    '15-08-2026', '15 Aug 2026', '15-August-2026', '15 أغسطس 2026', '20260815', '31/02/2026', '15/08/2026 10:30',
    '٢٠٢٦-٠٨-١٥', 'next week', '1/1/1', '29/02/2028', '15/08/26 x', '15/08/2026\nlater', '2026-08-15 extra',
    '2026-08-151', '2026-123-01', '5 Aug 26', '05-aug-2026', '5 Augustus 2026', '5 Aug 2026 10:00', '15 ابريل 2026',
    '20261315', '2026081', '1/13/2026', '31.12.99', '0050-01-01', '1899-12-30',
  ];
  const formats = DATE_FORMATS.map((f) => f.value);
  const dates = dateTexts.map((text) => ({
    text,
    values: Object.fromEntries(formats.map((f) => [f, parseStatementDate(text, f)])),
    file: Object.fromEntries(formats.map((f) => [f, readFileDate(text, f)])),
  }));
  const detectSets: [string[], boolean][] = [
    [['15/08/2026', '02/09/2026'], true],
    [['15/08/2026', '02/09/2026'], false],
    [['08/02/2026', '09/03/2026'], false],
    [['2026-08-15'], true],
    [['', '  '], true],
    [['15 Aug 2026'], true],
  ];
  const detect = detectSets.map(([values, dayFirst]) => ({
    values,
    dayFirst,
    formats: detectDateFormats(values, dayFirst),
  }));

  const headerSets: [ImportKind, string[], string[][]?][] = [
    ['contacts', ['الاسم', 'الاسم بالعربية', 'البريد الإلكتروني', 'رقم الهاتف', 'المحافظة', 'المنطقة', 'الرصيد الافتتاحي']],
    ['contacts', ['Customer Name', 'Customer Arabic Name', 'Contact Person', 'E-mail', 'Mobile', 'Balance due']],
    ['opening', ['Account Code', 'Account', 'Dr', 'Cr']],
    ['documents', ['رقم الفاتورة', 'العميل', 'التاريخ', 'تاريخ الاستحقاق', 'المبلغ']],
    ['documents', ['Invoice No', 'Customer', 'Invoice Date', 'Due', 'Balance Due', 'PO Number']],
    ['products', ['Item Name', 'Code', 'Type', 'Stock', 'Stock value', 'Qty', 'Rate']],
    ['products', ['Name', 'SKU', 'On hand', 'Price']],
    ['products', ['الاسم', 'الكمية المتوفرة', 'السعر']],
    ['employees', ['Employee ID', 'First Name', 'Last Name', 'Date of Joining', 'Citizenship', 'Docs', 'Balance', 'Leave days taken']],
    [
      'employees',
      ['Employee ID', 'First Name', 'Docs', 'Attachments'],
      [
        ['Employee ID', 'First Name', 'Docs', 'Attachments'],
        ['101', 'A', 'passport.pdf', 'موظف تجريبي 101.pdf'],
        ['102', 'B', '', 'موظفة تجريبية 102.pdf'],
      ],
    ],
    [
      'employees',
      ['Number', 'Name', 'Files'],
      [
        ['Number', 'Name', 'Files'],
        ['7', 'A', 'موظف تجريبي 7.pdf'],
        ['8', 'B', 'scan.pdf'],
      ],
    ],
    [
      'employees',
      ['Number', 'Name', 'Something'],
      [
        ['Number', 'Name', 'Something'],
        ['7', 'A', 'موظف تجريبي 7.pdf'],
        ['8', 'B', 'موظف آخر 8.png'],
      ],
    ],
    ['employees', ['الرقم الوظيفي', 'اسم الموظف', 'الجنسية', 'تاريخ التعيين', 'رصيد الإجازات', 'الراتب الأساسي', 'رقم الإقامة']],
    ['employees', ['Full Name', 'Arabic Name', 'Docs']],
  ];
  const headers = headerSets.map(([kind, names, rows]) => ({
    kind,
    headers: names,
    rows: rows ?? null,
    mapping: guessColumns(kind, names, rows ?? []),
    normalized: names.map(normalizeHeader),
  }));
  const missing = [
    { kind: 'employees', mapping: { number: null, name: null, firstName: null } },
    { kind: 'employees', mapping: { number: 0 } },
    { kind: 'employees', mapping: { lastName: 2 } },
    { kind: 'documents', mapping: { number: 0, contact: null, date: 2 } },
    { kind: 'contacts', mapping: { name: 1 } },
  ].map((c) => ({ ...c, keys: missingColumns(c.kind as ImportKind, c.mapping).map((col) => col.key) }));

  const fileNames = [
    'موظف تجريبي  واحد 101.pdf', 'موظفة_تجريبية_اثنان-102.PDF', 'اسم بدون رقم.jpg', 'Sample 101.pdf',
    'موظف 7 (1).pdf', 'موظف.toolongext', 'نص', 'موظف ١٢٣.png', 'موظف - 12 (3).pdf', 'موظف_12_.pdf',
    'موظف 12 x.pdf', '(1).pdf', 'موظف.ab', 'موظف.a', ' موظف  ٤٥ .jpeg ', 'موظف 4 5.pdf', 'موظف.tar.gz',
  ].map((text) => ({ text, value: arabicNameFromFileName(text) }));
  const nationalities = [
    'EGYPT', 'Egyptian', 'مصري', 'المصرية', 'EG', 'EGY', 'Kuwaiti', 'non-Kuwaiti', 'Bedoon', 'بدون',
    'غير محدد الجنسية', 'غير محدد', 'Nationality: Indian', 'Filipino', 'ATLANTIS', 'Sri Lankan', 'نيبالي',
    'UAE', 'United Kingdom', 'Myanmar', 'kw', '', 'Stateless', 'هندية', 'الهندي', 'مصرية', 'من الجنسية المصرية',
    'EGYPTIAN NATIONAL', 'Nepalese', 'nepal', 'Bangladesh', 'Philippines', 'Côte d’Ivoire', 'XX', 'غير محددي الجنسية',
    'Non-Kuwaiti', 'Bidoon resident', 'Saudi Arabia', 'السعودية', 'الامارات', 'Burma',
  ].map((text) => ({ text, code: nationalityCode(text), stateless: isStatelessText(text) }));
  const jobTitles = ['Security Guard', 'security gaurd', 'Mandoob', 'Accountant', 'حارس أمن', 'محاسب', 'Astronaut', 'Bus Driver'].map(
    (text) => ({ text, ar: arabicJobTitle(text), en: englishJobTitle(text) }),
  );
  const phones = [
    '22223333', '965-55123456', '+965 9988 7766', '977-9812345678', '+977 981 234 5678', '0097798123456',
    '235-66123456', '12', '٩٩٨٨٧٧٦٦', '', '00 977 9812345678', '+44 20 7946 0958', '965 1234 5678', '00965 1234 5678',
    '+9651234567', '1234-12345678', '91 98765-43210', '+91-98765-43210', '12 345678', '+1 (555) 010-9999',
  ].map(
    (text) => ({ text, value: readPhone(text) }),
  );
  const genders = ['M', 'female', 'ذكر', 'أنثى', 'انثى', 'x', ''].map((text) => ({ text, value: readGender(text) }));
  const bloods = ['A +ve', 'a pos', 'O-', 'AB−', 'B NEGATIVE', 'unknown  group', 'o'].map((text) => ({ text, value: readBloodGroup(text) }));
  const numberKeys = ['000101', ' EMP-7 ', '0', '٠٠٧', 'A001'].map((text) => ({ text, value: employeeNumberKey(text) }));

  const templates: Any[] = [];
  for (const kind of Object.keys(IMPORT_COLUMNS) as ImportKind[]) {
    for (const documentType of kind === 'documents' ? (['invoice', 'bill'] as const) : (['invoice'] as const)) {
      for (const stockAllowed of kind === 'products' ? [true, false] : [true]) {
        const rows = kind === 'documents' && documentType === 'bill' ? BILL_TEMPLATE_ROWS : TEMPLATE_ROWS[kind];
        const columns = IMPORT_COLUMNS[kind].filter(
          (c) => kind !== 'products' || stockAllowed || !STOCK_COLUMNS.includes(c.key),
        );
        const used = kind === 'employees' ? columns.filter((c) => rows.some((r) => r[c.key] !== undefined)) : columns;
        templates.push({
          kind,
          documentType,
          stockAllowed,
          name: `almailbooks-${kind === 'documents' ? `open-${documentType}s` : kind}-template.csv`,
          csv: toCsv(
            used.map((c) => t(c.label)),
            rows.map((r) => used.map((c) => r[c.key] ?? '')),
          ),
        });
      }
    }
  }
  const columns = Object.fromEntries(
    Object.entries(IMPORT_COLUMNS).map(([kind, list]) => [kind, JSON.parse(JSON.stringify(list))]),
  );

  return {
    csv, decode, xlsx, files, amounts, dates, detect, headers, missing, fileNames, nationalities, jobTitles,
    phones, genders, bloods, numberKeys, templates, columns,
  };
}

/* -------------------------------------------------------------------------- */
/* Scenarios                                                                  */
/* -------------------------------------------------------------------------- */

it('import', async () => {
  {
    const input: Any = { action: 'cases' };
    out.push(
      await scenario('reading files and columns', { now: NOW, input }, async () => {
        input.cases = await cases();
      }),
    );
  }

  // ------------------------------------------------------------------ contacts

  const contactsSeed = async () => {
    const companyId = await kuwait();
    await saveClient(createClient(companyId, { name: 'Al Rawda Trading', nameAr: 'الروضة التجارية' }));
    await saveClient(createClient(companyId, { name: 'Gulf Paper', isCustomer: false, isVendor: true }));
    return companyId;
  };

  await importing('customers and vendors, with their opening balances', 'contacts', {
    seed: contactsSeed,
    csv: [
      'Type,Name,Arabic name,Contact person,Email,Phone,Civil ID,CR No.,Governorate,Area,Block,Street,Avenue,Building,Floor,Office,PACI number,Address,Postal code,Country,Payment terms,Opening balance,Notes',
      'customer,Al Noor Trading,شركة النور,Ahmad Sample,accounts@alnoor.example,22223333,,4455,حولي,السالمية,10,Salem Al-Mubarak St,3,12,3,31,12345678,Near the co-op,22001,KW,30,"1,250.750",Key account',
      'vendor,Desert Office Supplies,,,,+965 6555 1234,290031412348,,Capital,Shuwaikh Industrial,1,,,45,,,,,,Kuwait,,-320.500,',
      'supplier,Palm Couriers,,,billing@palm,99887766,123,,,,,,,,,,,,,,abc days,,',
      'both,Marina Traders,مارينا للتجارة,,sales@marina.example,5551234,,,,,,,,,,,,,,Nepal,15,0,',
      ',Al Rawda Trading,,,,,,,,,,,,,,,,,,,,,',
      'partner,Fresh Bakery,,,,123,,,Unknown province,Unknown area,,,,,,,,,,Atlantis,,12.5,Pays late',
      ',,,,,,,,,,,,,,,,,,,,,,Only a note',
      ',Sample Clinic,,,,,,,,,,,,,,,,,,,,abc,',
      'customer,,عيادة الشفاء,,,,,,,,,,,,,,,,,,,"7,5",',
      'customer,Fine Decimals,,,,,,,,,,,,,,,,,,,,1.2345,',
    ].join('\n'),
  });

  await importing('vendors without a Type column, the books locked', 'contacts', {
    seed: async () => {
      const id = await contactsSeed();
      const company: Any = await db.companies.get(id);
      company.accounting = { ...(company.accounting ?? {}), lockDate: '2026-10-31' };
      await db.companies.put(company);
      return id;
    },
    csv: ['Supplier name,Opening balance,Phone', 'Kuwait Packaging Co,150,6555 4321', 'Gulf Paper,10,', 'Salmiya Printing,,22445566'].join('\n'),
    options: { contactType: 'vendor' },
  });

  await importing('a contacts file with nothing new', 'contacts', {
    seed: contactsSeed,
    csv: ['Name', 'Al Rawda Trading', 'الروضة التجارية'].join('\n'),
  });

  // ------------------------------------------------------------------ products

  const productsSeed = (edit?: (company: Any) => void) => async () => {
    const companyId = await kuwait(edit);
    await saveProduct(createProduct(companyId, { name: 'A4 paper box', sku: 'PAP-A4', unit: 'box', unitPrice: 4.75, kind: 'stock', costPrice: 3, reorderLevel: 5 } as Any));
    await saveProduct(createProduct(companyId, { name: 'Delivery', unitPrice: 2 }));
    await saveProduct(createProduct(companyId, { name: 'Cable', sku: 'CAB-1', unitPrice: 1 }));
    await saveProduct(createProduct(companyId, { name: 'Cable', sku: 'CAB-2', unitPrice: 1.5 }));
    await saveProduct(createProduct(companyId, { name: 'Old toner', nameAr: 'حبر قديم', sku: 'TON-OLD', unitPrice: 3, archived: true }));
    await saveProduct(createProduct(companyId, { name: 'Shredding', nameAr: 'إتلاف الورق', sku: 'SHR-1', unitPrice: 10, kind: 'service' } as Any));
    return companyId;
  };

  const productsCsv = [
    'Name,Arabic name,SKU,Unit,Price,Description,Arabic description,Item type,Cost price,Reorder level,Barcode',
    'Office cleaning (monthly),تنظيف المكتب (شهري),SRV-001,month,85.000,Four visits a month,أربع زيارات في الشهر,service,,,',
    'A4 paper box,,PAP-A4,box,5.000,,,,3.250,8,2000000000015',
    'Blue pens,أقلام زرقاء,PEN-B,pcs,0.0375,,,stock,0.020,50,2000000000022',
    'Delivery,,,,2,,,,,,',
    'Cable,,,,1,,,,,,',
    'Old toner,,TON-OLD,,3,,,,,,',
    'Gift wrap,,,,-1,,,,,,',
    'Stapler,,STP-1,,abc,,,gadget,,,',
    'Desk lamp,,LMP-1,Each,12,,,non-stock,4,x,',
    ',مصباح صغير,LMP-2,,3,,,,,,',
    ',إتلاف الورق,,,11,,,,,,',
    'Blue pens,,,,0.04,,,,,,',
    'Paper clips,,CLP-1,,0.1234567,,,,-1,,',
    'Toner cartridge,,PAP-A4,,8,,,,,,',
  ].join('\n');

  await importing('products and services, items already here skipped', 'products', {
    seed: productsSeed(),
    csv: productsCsv,
  });

  await importing('products updating the items already here, with units and item codes', 'products', {
    seed: productsSeed((c) => {
      c.items = { units: true, autoSku: true };
    }),
    csv: productsCsv,
    options: { updateExisting: true },
  });

  const stockSeed = (edit?: (company: Any) => void) => async () => {
    const companyId = await kuwait(edit);
    const main = await ensureDefaultWarehouse(companyId);
    await saveWarehouse(createWarehouse(companyId, { name: 'Salmiya shop', nameAr: 'فرع السالمية' }));
    await saveItem(createProduct(companyId, { name: 'Toner', sku: 'TON-1', kind: 'stock', costPrice: 2 } as Any), {
      opening: { warehouseId: main.id, quantity: 20, unitCost: 2, date: '2026-09-01' },
    });
    await saveItem(createProduct(companyId, { name: 'Stapler', sku: 'STP-1', kind: 'stock', costPrice: 1.5 } as Any));
    await saveItem(createProduct(companyId, { name: 'Ink pad', sku: 'INK-1', kind: 'stock', costPrice: 1 } as Any), {
      opening: { warehouseId: main.id, quantity: 6, unitCost: 1, date: '2026-10-05' },
    });
    await saveItem(createProduct(companyId, { name: 'Repairs', sku: 'REP-1' }));
    return companyId;
  };

  await importing('products with their stock: opening stock and counts', 'products', {
    seed: stockSeed((c) => {
      c.items = { autoSku: true };
    }),
    csv: [
      'Name,SKU,Type,Unit,Price,Cost price,Quantity,Warehouse,Reorder level,Barcode',
      'A4 paper box,PAP-A4,Stock item,box,4.750,3.250,40,,10,2000000000015',
      'Blue pens,PEN-B,stock,pcs,0.250,0.150,"1,000",Salmiya shop,,',
      'A4 paper box,PAP-A4,,,,,10,فرع السالمية,,',
      'Office cleaning,SRV-1,Service,month,85,,,,,',
      'Toner,TON-1,,,,,15,,,',
      'Stapler,STP-1,service,,,,4,,,',
      'Ink pad,INK-1,,,,1.25,3,,,',
      'Glue sticks,,,,0.5,,12,,,',
      'Toner,TON-1,,,,,20,Salmiya shop,,',
      'Repairs,REP-1,,,,,,,,',
    ].join('\n'),
  });

  await importing('a stock file with a wrong row imports nothing', 'products', {
    seed: stockSeed(),
    csv: [
      'Name,SKU,Quantity,Warehouse,Cost',
      'Toner,TON-1,5,,',
      'Repairs,REP-1,2,,',
      'Paper,PAP-9,-3,,1',
      'Glue,GLU-1,4,Fahaheel store,1',
      'Glue,GLU-1,1,,1',
      'Glue,GLU-1,2,,1',
      'Pens,PEN-1,lots,,1',
    ].join('\n'),
  });

  await importing('stock into the main store a company doesn’t have yet', 'products', {
    seed: async () => {
      const companyId = await kuwait();
      await db.accounts.where('companyId').equals(companyId).filter((a) => a.role === 'opening_balance').delete();
      return companyId;
    },
    csv: ['Name,Quantity,Cost price,Warehouse', 'Rice bags,10,4.5,Main store', 'Sugar,2.5,1.2,', 'Salt,0,0.3,'].join('\n'),
  });

  await importing('stock left out for someone who may not post it', 'products', {
    seed: stockSeed(),
    csv: ['Name,SKU,Quantity,Price', 'Toner,TON-1,5,2.5', 'Markers,MRK-1,8,0.75'].join('\n'),
    noStock: true,
    options: { updateExisting: true },
  });

  await importing('stock dated in a locked period', 'products', {
    seed: async () => {
      const id = await stockSeed()();
      const company: Any = await db.companies.get(id);
      company.accounting = { ...(company.accounting ?? {}), lockDate: '2026-09-30' };
      await db.companies.put(company);
      return id;
    },
    csv: ['Name,Quantity,Cost', 'Rice bags,10,4.5', 'Chairs,,20'].join('\n'),
  });

  await importing('stock to the warehouse chosen for rows that name none', 'products', {
    seed: stockSeed(),
    csv: ['Name,SKU,Quantity,Cost price,Warehouse', 'Toner,TON-1,25,,', 'Folders,FLD-1,30,0.2,', 'Folders,FLD-1,5,,Main store'].join(
      '\n',
    ),
    optionsFor: async (companyId) => ({
      warehouseId: (await db.warehouses.where('companyId').equals(companyId).toArray()).find(
        (w) => w.name === 'Salmiya shop',
      )!.id,
      asOf: '2026-10-31',
    }),
  });

  await importing('item codes from the cloud’s counter', 'products', {
    seed: productsSeed((c) => {
      c.items = { autoSku: true };
      c.numbering = { ...c.numbering, product: { pattern: 'SKU-{counter}', next: 3, padding: 5 } };
    }),
    csv: ['Name,Price', 'Binder clips,0.5', 'Sticky notes,0.75', 'Delivery,2', 'Glue,0.3'].join('\n'),
    counter: 40,
  });

  // ------------------------------------------------------------------ opening balances

  await importing('opening balances, the difference on opening balance equity', 'opening', {
    seed: () => kuwait(),
    csv: [
      'Account Code,Account Name,Debit,Credit',
      '1000,Bank – current account,"15,250.500",',
      '1010,,150.000,',
      ',Furniture and fixtures,4200,',
      '3000,Capital,,10000.000',
      '2800,,-500,',
      '1020,,,',
      '6060,,0,0',
    ].join('\n'),
  });

  await importing('opening balances with a wrong row import nothing', 'opening', {
    seed: () => kuwait(),
    csv: [
      'Code,Account,Debit,Credit',
      '1100,,500,',
      '2000,,,200',
      '9999,,5,',
      ',No such account,5,',
      '1000,,10,5',
      '1010,,abc,',
      '1500,,1.2345,',
      ',,7,',
    ].join('\n'),
  });

  await importing('opening balances in Arabic with a signed balance, the equity account added', 'opening', {
    seed: async () => {
      const companyId = await kuwait();
      await db.accounts.where('companyId').equals(companyId).filter((a) => a.role === 'opening_balance').delete();
      const main = await ensureDefaultWarehouse(companyId);
      await saveItem(createProduct(companyId, { name: 'Toner', sku: 'TON-1', kind: 'stock', costPrice: 2 } as Any), {
        opening: { warehouseId: main.id, quantity: 20, unitCost: 2, date: '2026-09-01' },
      });
      // The Opening balance equity account the stock made is taken away again.
      await db.accounts.where('companyId').equals(companyId).filter((a) => a.role === 'opening_balance').delete();
      return companyId;
    },
    csv: ['اسم الحساب,الرصيد', 'البنك – الحساب الجاري,1200', 'رأس المال,-1000', 'المخزون,300', 'العهدة النقدية,(50)'].join('\n'),
  });

  await importing('opening balances on or before the lock date', 'opening', {
    seed: () =>
      kuwait((c) => {
        c.accounting = { ...(c.accounting ?? {}), lockDate: '2026-09-30' };
      }),
    csv: ['Code,Debit,Credit', '1000,100,', '3000,,100'].join('\n'),
  });

  // ------------------------------------------------------------------ open invoices and bills

  const documentsSeed = async () => {
    const companyId = await contactsSeed();
    const rawda = (await db.clients.where('companyId').equals(companyId).toArray()).find((c) => c.name === 'Al Rawda Trading')!;
    await db.clients.update(rawda.id, { paymentTermsDays: 45 } as Any);
    await saveClient(createClient(companyId, { name: 'Boubyan Couriers', number: 'V-77', isCustomer: false, isVendor: true }));
    await db.documents.put({
      ...(await import('@/db/defaults')).createDocument(companyId, 'invoice', { number: 'INV-1003', clientId: rawda.id, status: 'sent' }),
    } as Any);
    return companyId;
  };

  await importing('open invoices, new customers added on the way', 'documents', {
    seed: documentsSeed,
    csv: [
      'Invoice No,Customer,Invoice Date,Due Date,Balance Due,PO Number,Notes',
      'INV-1001,Al Rawda Trading,15/08/2026,14/09/2026,"1,250.750",PO-77,First',
      'INV-1002,Salmiya Dental Clinic,02/09/2026,,480.000,,',
      'INV-1003,Al Rawda Trading,01/09/2026,,10,,',
      'INV-1004,salmiya dental clinic,03/09/2026,01/09/2026,5,,',
      'INV-1005,Gulf Paper,2026-09-04,,75.500,,',
      'INV-1006,,31/02/2026,,0,,',
      'inv-1001,Al Rawda Trading,15/08/2026,,1,,',
      ',Marina Traders,15/08/2026,,abc,,',
      'INV-1007,Boubyan Couriers,20/09/2026,,1.2345,,',
      'INV-1008,Al Rawda Trading,,,5,,',
      'INV-1009,V-77,20/09/2026,next month,5,,',
      'INV-1010,Marina Traders,10/09/2026,,-4,,',
      'INV-1011,Marina Traders,10/09/2026,,40,,',
    ].join('\n'),
  });

  await importing('open bills, written month first, known contacts made vendors', 'documents', {
    seed: documentsSeed,
    csv: [
      'Bill No,Vendor,Bill Date,Due,Amount,Vendor reference',
      'B-2041,Gulf Paper,08/20/2026,09/19/2026,320.500,GOS-5531',
      'B-2042,Al Rawda Trading,09/01/2026,,45.000,',
      'B-2043,New Vendor Co,09/03/2026,,12,',
      'B-2044,new vendor co,09/04/2026,,13,',
    ].join('\n'),
    options: { documentType: 'bill', dateFormat: 'MM/dd/yyyy' },
  });

  await importing('open invoices in a locked period, nothing to import', 'documents', {
    seed: async () => {
      const id = await documentsSeed();
      const company: Any = await db.companies.get(id);
      company.accounting = { ...(company.accounting ?? {}), lockDate: '2026-09-30' };
      await db.companies.put(company);
      return id;
    },
    csv: ['Number,Customer,Date,Amount', 'INV-2001,Al Rawda Trading,15/09/2026,10'].join('\n'),
  });

  // ------------------------------------------------------------------ employees

  const peopleSeed = async () =>
    (
      await setupCompany({ name: 'Sample Guards Co', currency: 'KWD', locale: 'en-KW', address: KW })
    ).id;

  await importing('employees from a Zoho People export', 'employees', {
    seed: peopleSeed,
    rows: await readXlsx(zohoWorkbook()),
    options: { fileName: 'Employee_View.xlsx', today: '2026-10-05' },
  });

  const handSeed = async () => {
    const companyId = await peopleSeed();
    const hand = await saveEmployee(
      createEmployee(companyId, {
        number: '7',
        name: 'Guard Entered By Hand',
        nameAr: 'حارس مدخل يدويا',
        hireDate: '2015-02-01',
        civilId: fakeCivilId('1984-06-02', 7),
        civilIdExpiry: '2027-03-01',
        nationality: 'IN',
        category: 'expat',
        notes: 'Blood group: O+',
      }),
    );
    await db.employees.update(hand.id, { leaveOpening: { date: '2026-09-01', days: 4, confirmed: true } } as Any);
    await db.leaveRecords.add(
      createLeaveRecord(companyId, hand.id, { type: 'annual', kind: 'opening', start: '2026-10-05', end: '2026-10-05', days: 9 }),
    );
    await saveEmployee(createEmployee(companyId, { number: '0008', name: 'Guard Without A Balance', hireDate: '2016-02-01' }));
    const bedoon = await saveEmployee(
      createEmployee(companyId, { number: '12', name: 'Kuwaiti Driver', nationality: 'KW', category: 'kuwaiti', hireDate: '2019-05-01' }),
    );
    await saveComplianceDocument(
      createComplianceDocument(companyId, {
        type: 'driving_licence',
        ownerType: 'employee',
        employeeId: bedoon.id,
        number: 'DL-OLD-1',
        expiryDate: '2026-01-01',
      }),
    );
    return companyId;
  };
  const handRows = [
    ['Employee Number', 'Name', 'Arabic name', 'Civil ID', 'Nationality', 'Leave Balance', 'Basic salary', 'Driving licence number', 'Driving licence expiry', 'Blood group', 'Notes', 'Hire date', 'Mobile', 'IBAN', 'Bank', 'Email', 'Job title'],
    ['7', 'Guard Entered By Hand', '', '', 'Bedoon', '15', '275.5', '', '', 'O+', 'Night shift', '', '', '', 'Burgan', 'guard7@example', 'Security Guard'],
    ['8', 'Guard Without A Balance', '', '', '', '', '-5', '', '', '', '', '01/03/2016', '+965 5000 1234', '', '', '', 'حارس أمن'],
    ['', 'Kuwaiti Driver Renamed', '', '', 'Kuwait', '2.345', '', 'DL-NEW-2', '15/12/2027', '', '', '', '', 'KW81CBKU0000000000001234560101', '', '', 'Driver'],
    ['9', 'New Guard', 'حارس جديد', fakeCivilId('1992-04-05', 9), 'Nepal', '6.25', '180', '', '01/01/2027', 'b pos', '', '10/09/2026', '977 9800000000', '', '', '', 'Watchman'],
    ['10', 'Another New Guard', '', fakeCivilId('1984-06-02', 7), 'بدون', 'lots', '', '', '', '', '', '', '', '', 'KFH', '', ''],
  ];
  // The third row names the Kuwaiti driver by Civil ID only.
  await importing('employees already here skipped', 'employees', {
    seed: handSeed,
    rows: handRows,
    options: { fileName: 'staff.csv', today: '2026-10-05' },
  });

  await importing('employees already here updated, their leave balance replaced', 'employees', {
    seed: async () => {
      const companyId = await handSeed();
      const driver = (await db.employees.where('companyId').equals(companyId).toArray()).find((e) => e.number === '12')!;
      await db.employees.update(driver.id, { civilId: fakeCivilId('1979-01-30', 12) } as Any);
      return companyId;
    },
    rows: handRows.map((row, i) => (i === 3 ? row.map((v, c) => (c === 3 ? fakeCivilId('1979-01-30', 12) : v)) : row)),
    options: { fileName: 'staff.csv', today: '2026-10-05', updateExisting: true },
  });

  await importing('the employees template, as it is downloaded', 'employees', {
    seed: peopleSeed,
    csv: toCsv(
      IMPORT_COLUMNS.employees.filter((c) => TEMPLATE_ROWS.employees.some((r) => r[c.key] !== undefined)).map((c) => c.label),
      TEMPLATE_ROWS.employees.map((r) =>
        IMPORT_COLUMNS.employees.filter((c) => TEMPLATE_ROWS.employees.some((x) => x[c.key] !== undefined)).map((c) => r[c.key] ?? ''),
      ),
    ),
    options: { fileName: 'template.csv', today: '2026-10-05' },
  });

  await importing('stateless staff and short years of birth', 'employees', {
    seed: peopleSeed,
    csv: [
      'Emp No,Full Name,Nationality,Date of birth,Residency number,Residency expiry,Review card number,Review card expiry,Work permit,Work permit expiry,Gender,Department,Designation,Salary,Account Number,Phone,PIFSS,Remarks',
      '201,Stateless Guard,Bedoon,02/07/94,RES-11,15/06/2027,,,WP-1,01/02/2027,F,Ops,حارس أمن,250,KW81CBKU0000000000001234560101,12,P-1,-',
      '202,Second Stateless,غير محدد الجنسية,01/01/1900,,,CARD-9,20/12/2026,,,x,,Natoor,abc,5407 0000 0000 0001,965 5555 1234,,N/A',
      '203,Future Born,Kuwaiti,01/01/2090,,,,,,,,,Chief Accountant,1000.4567,4111111111111112,,,',
      '204,Old Born,UAE,31/12/1899,R-2,,,,,,,,,,,,,',
      '205,Bad Dates,Egyptian,99/99/1990,,not a date,,,,,,,,,,,,',
      ',,,,,,,,,,,,,,,,,',
      '-,N/A,,,,,,,,,,,,,,,,Just a remark',
      ',محمد أحمد,,,,,,,,,,,,,,,,',
      '201,Duplicate Stateless,Bedoon,,,,,,,,,,,,,,,',
    ].join('\n'),
    options: { fileName: 'stateless.csv', today: '2026-10-05' },
  });

  await importing('employees refused to staff', 'employees', {
    seed: async () => {
      const companyId = await peopleSeed();
      await db.syncState.put({
        companyId,
        userId: 'u-staff',
        role: 'staff',
        status: 'ready',
        cursor: 0,
        name: 'Sample Guards Co',
        linkedAt: '2026-10-01T00:00:00Z',
        lastSyncAt: null,
        lastError: null,
        lastErrorAt: null,
      } as Any);
      return companyId;
    },
    rows: [
      ['Number', 'Name'],
      ['1', 'Staff Member'],
    ],
    options: { today: '2026-10-05' },
  });

  await importing('salary cards, and numbers with leading zeros', 'employees', {
    seed: peopleSeed,
    rows: [
      ['Number', 'Name', 'Card number'],
      ['31', 'First Arrival', fakeCardNumber('4111', 31)],
      ['032', 'Second Arrival', '5407000000000009'],
    ],
    options: { today: '2026-10-05' },
  });

  writeFixtures('import', out);
  console.log(`${out.length} scenarios, ${out.filter((s) => s.error).length} refused`);
  for (const s of out) if (s.error) console.log(`  ${s.name}: ${s.error}`);
});

// Maham Tasks' words for the iPhone app: the website's own dictionaries
// (maham-tasks/src/lib/i18n/en.ts and ar.ts) written out as JSON, which the
// app reads (App/Localization/TasksWords.swift; plurals in MahamKit's TasksI18n).
//
// usage (from the repository root, Node 22 or later):
//   node --experimental-strip-types --no-warnings ios/scripts/tasks_dictionaries.mjs
//
// Run it again whenever the website's words change; the files are committed.
import { writeFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const root = join(dirname(fileURLToPath(import.meta.url)), '..', '..');
const { en } = await import(join(root, 'maham-tasks/src/lib/i18n/en.ts'));
const { ar } = await import(join(root, 'maham-tasks/src/lib/i18n/ar.ts'));

function write(name, dictionary) {
  const sorted = Object.fromEntries(Object.entries(dictionary).sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0)));
  writeFileSync(join(root, 'ios/Shared/Resources', name), JSON.stringify(sorted, null, 2) + '\n');
  console.log(`${name}: ${Object.keys(sorted).length} words`);
}

write('tasks-en.json', en);
write('tasks-ar.json', ar);

// Copies the console's documentation catalog (frontend/utils) into src/generated/ before every dev, check and build.
// The website compiles its own copy so that no file under frontend/ is transpiled here: Vite would resolve
// frontend/tsconfig.json for those files, and it extends Nuxt's generated .nuxt/tsconfig.json, which only exists after
// `nuxi prepare` (so a clean checkout, as on Render or CI, failed). The copies are build output and are git-ignored.
import { copyFileSync, mkdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const website = join(dirname(fileURLToPath(import.meta.url)), '..');
const source = join(website, '..', 'frontend', 'utils');
const target = join(website, 'src', 'generated');
mkdirSync(target, { recursive: true });
for (const file of ['documentationCatalog.ts', 'documentation.ts']) copyFileSync(join(source, file), join(target, file));
console.log(`docs catalog: copied ${source} -> ${target}`);

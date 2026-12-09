// node_modules の qpdf (WASM 版) を公開用フォルダ docs/vendor/ にコピーする。
// 使い方: cd web && npm ci && npm run vendor
import { copyFileSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";

const root = dirname(dirname(fileURLToPath(import.meta.url)));
const pkgDir = join(root, "node_modules", "@neslinesli93", "qpdf-wasm");
const outDir = join(root, "..", "docs", "vendor");
mkdirSync(outDir, { recursive: true });

copyFileSync(join(pkgDir, "dist", "qpdf.js"), join(outDir, "qpdf.js"));
copyFileSync(join(pkgDir, "dist", "qpdf.wasm"), join(outDir, "qpdf.wasm"));
copyFileSync(join(pkgDir, "LICENSE"), join(outDir, "LICENSE-qpdf-wasm.txt"));

const { version } = JSON.parse(readFileSync(join(pkgDir, "package.json"), "utf8"));
writeFileSync(
  join(outDir, "NOTICE.txt"),
  [
    `qpdf.js / qpdf.wasm: @neslinesli93/qpdf-wasm ${version} (ISC License, LICENSE-qpdf-wasm.txt)`,
    "https://github.com/neslinesli93/qpdf-wasm",
    "",
    "Contains QPDF (https://qpdf.sourceforge.io/), Apache License 2.0,",
    "https://www.apache.org/licenses/LICENSE-2.0",
    "",
  ].join("\n"),
);
console.log(`copied qpdf-wasm ${version} -> ${outDir}`);

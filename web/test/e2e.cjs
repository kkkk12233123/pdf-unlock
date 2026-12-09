// Web 版の通しテスト（Playwright + Chromium）。
// 使い方: cd web && node test/e2e.cjs [保存先ディレクトリ]
// docs/ をローカルで配信し、テスト用 PDF を実際に画面から処理して、ダウンロードされた PDF を確かめる。
"use strict";

const { chromium } = require("playwright");
const { spawn } = require("node:child_process");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const assert = require("node:assert/strict");

const root = path.resolve(__dirname, "..", "..");
const siteDir = path.join(root, "docs");
const fixtureDir = path.join(root, "PDFUnlockTests", "Fixtures");
const outDir = process.argv[2] || fs.mkdtempSync(path.join(os.tmpdir(), "pdf-unlock-e2e-"));
const port = 8000 + Math.floor(Math.random() * 1000);
const baseURL = `http://127.0.0.1:${port}/`;

const passwords = {
  "open_aes256.pdf": "user-pass",
  "open_aes128.pdf": "user-pass",
  "open_rc4_128.pdf": "owner-pass", // 権限パスワードでも開けること
  "open_aes256_annotated.pdf": "user-pass",
  "open_aes256_japanese.pdf": "日本語パスワード",
};
const restricted = ["restricted_aes256.pdf", "restricted_rc4_40.pdf", "restricted_rotated.pdf"];

async function waitForServer() {
  for (let i = 0; i < 50; i++) {
    try {
      if ((await fetch(baseURL)).ok) return;
    } catch {}
    await new Promise((r) => setTimeout(r, 100));
  }
  throw new Error("server did not start");
}

function jobRow(page, name) {
  return page.locator("li.job").filter({ has: page.locator(".job__name", { hasText: name }) });
}

async function expectState(page, name, state, timeout = 20_000) {
  const row = jobRow(page, name);
  await row.and(page.locator(`.job--${state}`)).waitFor({ timeout });
  return row;
}

async function download(page, row, buttonText, fileName) {
  const [file] = await Promise.all([page.waitForEvent("download"), row.getByRole("button", { name: buttonText }).click()]);
  assert.equal(file.suggestedFilename(), fileName.replace(/\.pdf$/, "_unlocked.pdf"));
  const target = path.join(outDir, file.suggestedFilename());
  await file.saveAs(target);
  const bytes = fs.readFileSync(target);
  assert.ok(bytes.subarray(0, 5).toString() === "%PDF-", `${target}: PDF ではない`);
  assert.ok(!bytes.includes("/Encrypt"), `${target}: /Encrypt が残っている`);
  return target;
}

(async () => {
  const server = spawn("python3", ["-I", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", siteDir], {
    stdio: "ignore",
  });
  const browser = await chromium.launch();
  const problems = [];
  let page;
  try {
    await waitForServer();
    const context = await browser.newContext({ acceptDownloads: true, locale: "ja-JP" });
    page = await context.newPage();
    page.on("console", (msg) => {
      if (msg.type() === "error" || msg.type() === "warning") problems.push(`console.${msg.type()}: ${msg.text()}`);
    });
    page.on("pageerror", (error) => problems.push(`pageerror: ${error.message}`));

    await page.goto(baseURL);
    await page.locator("#offline-status", { hasText: "オフラインでも使えます" }).waitFor({ timeout: 20_000 });

    const garbage = path.join(outDir, "broken.pdf");
    fs.writeFileSync(garbage, "this is not a pdf");
    const inputs = [...Object.keys(passwords), ...restricted, "plain.pdf"].map((name) => path.join(fixtureDir, name));
    await page.setInputFiles("#file-input", [...inputs, garbage]);

    // 保護なし・壊れたファイル
    await expectState(page, "plain.pdf", "notProtected");
    const broken = await expectState(page, "broken.pdf", "failed");
    assert.match(await broken.locator(".job__status").innerText(), /読み込めませんでした/);

    // 権限パスワードのみ: パスワードなしで自動的に解除される
    for (const name of restricted) {
      const row = await expectState(page, name, "done");
      assert.match(await row.locator(".job__status").innerText(), /制限を解除/);
      await download(page, row, "ダウンロード", name);
    }

    // 閲覧パスワード付き: 間違ったパスワード → 再入力 → 解除
    const first = await expectState(page, "open_aes256.pdf", "needsPassword");
    await first.locator(".password-field").fill("wrong");
    await first.getByRole("button", { name: "ロックを解除" }).click();
    const retried = await jobRow(page, "open_aes256.pdf").and(page.locator(".job--needsPassword")).filter({ hasText: "パスワードが違います" });
    await retried.waitFor({ timeout: 20_000 });

    for (const [name, password] of Object.entries(passwords)) {
      const row = await expectState(page, name, "needsPassword");
      await row.locator(".password-field").fill(password);
      await row.locator(".password-field").press("Enter");
      const done = await expectState(page, name, "done");
      assert.match(await done.locator(".job__status").innerText(), /閲覧パスワードを解除/);
      // 「共有・ファイルに保存」は共有に対応しないブラウザではダウンロードになる
      await download(page, done, name === "open_aes256.pdf" ? "共有・ファイルに保存" : "ダウンロード", name);
    }

    // オフラインでも動くこと（Service Worker のキャッシュから起動）
    await context.setOffline(true);
    await page.reload();
    await page.setInputFiles("#file-input", [path.join(fixtureDir, "restricted_aes256.pdf")]);
    await expectState(page, "restricted_aes256.pdf", "done");
    await context.setOffline(false);

    const ignorable = /Failed to load resource: net::ERR_INTERNET_DISCONNECTED/;
    const real = problems.filter((p) => !ignorable.test(p));
    assert.deepEqual(real, [], "コンソールにエラーが出ている");
    console.log(`OK: all checks passed. outputs in ${outDir}`);
  } catch (error) {
    // 失敗時は各行の状態と、それまでのコンソール出力を表示する
    if (page) {
      const rows = await page.locator("li.job").evaluateAll((nodes) =>
        nodes.map((n) => `${n.className} | ${n.querySelector(".job__name").textContent} | ${n.querySelector(".job__status").textContent}`),
      );
      console.error(rows.join("\n"));
    }
    console.error(problems.join("\n"));
    throw error;
  } finally {
    await browser.close();
    server.kill();
  }
})().catch((error) => {
  console.error(error);
  process.exit(1);
});

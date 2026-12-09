// PDF の解析・ロック解除を行う Web Worker。
// qpdf（WASM 版）をこのスレッドで動かすので、大きな PDF でも画面が固まらない。
"use strict";

importScripts("vendor/qpdf.js");
const createQpdf = self.Module;

// qpdf の標準出力・エラー出力は console.log / console.error に流れるので、実行中だけ横取りする
let capture = null;
const originalLog = console.log.bind(console);
const originalError = console.error.bind(console);
console.log = (...args) => (capture ? capture.out.push(args.join(" ")) : originalLog(...args));
console.error = (...args) => (capture ? capture.err.push(args.join(" ")) : originalError(...args));

/** 新しい qpdf インスタンス（処理ごとに作り直してメモリを解放する） */
function newQpdf() {
  return createQpdf({ locateFile: (path) => `vendor/${path}` });
}

/** qpdf をコマンドラインと同じ引数で実行する */
function run(qpdf, args) {
  capture = { out: [], err: [] };
  try {
    const code = qpdf.callMain(args.slice());
    return { code, out: capture.out.join("\n"), err: capture.err.join("\n") };
  } finally {
    capture = null;
  }
}

function passwordArgs(password) {
  return password ? [`--password=${password}`] : [];
}

/**
 * 保護の種類を調べる
 * - "password":    開くのにパスワードが必要
 * - "permissions": 開けるが、印刷・コピー・編集などが制限されている
 * - "none":        保護なし
 * - "error":       PDF として読めない
 */
async function inspect({ bytes }) {
  const qpdf = await newQpdf();
  qpdf.FS.writeFile("/in.pdf", new Uint8Array(bytes));
  const result = run(qpdf, ["--requires-password", "/in.pdf"]);
  // 説明書では「パスワードが必要なら 0」だが、この WASM 版は "invalid password" を出して 2 で終わるため両方を見る
  if (result.code === 0 || /invalid password/i.test(result.err)) return { kind: "password" };
  if (result.code === 3) return { kind: "permissions" };

  // 2 は「暗号化されていない」か「読めない」のどちらか。ページ数が取れれば前者。
  const pages = run(qpdf, ["--show-npages", "/in.pdf"]);
  if ((pages.code === 0 || pages.code === 3) && Number.parseInt(pages.out, 10) > 0) {
    return { kind: "none" };
  }
  return { kind: "error", message: result.err || pages.err || `qpdf exit ${result.code}` };
}

/**
 * 暗号化を外した PDF を作る。書き出した後に読み直して、
 * 「暗号化されていない」「ページ数が元と同じ」ことを確かめてから返す。
 */
async function unlock({ bytes, password }) {
  const qpdf = await newQpdf();
  qpdf.FS.writeFile("/in.pdf", new Uint8Array(bytes));

  const decrypt = run(qpdf, [...passwordArgs(password), "--decrypt", "/in.pdf", "/out.pdf"]);
  if (decrypt.code !== 0 && decrypt.code !== 3) {
    if (/invalid password/i.test(decrypt.err)) return { ok: false, reason: "wrong-password" };
    return { ok: false, reason: "error", message: decrypt.err || `qpdf exit ${decrypt.code}` };
  }

  const stillEncrypted = run(qpdf, ["--is-encrypted", "/out.pdf"]);
  const pagesIn = Number.parseInt(run(qpdf, [...passwordArgs(password), "--show-npages", "/in.pdf"]).out, 10);
  const pagesOut = Number.parseInt(run(qpdf, ["--show-npages", "/out.pdf"]).out, 10);
  if (stillEncrypted.code !== 2 || !(pagesOut > 0) || pagesIn !== pagesOut) {
    return {
      ok: false,
      reason: "error",
      message: `書き出したPDFの確認に失敗しました（暗号化チェック=${stillEncrypted.code}, ページ数 ${pagesIn}→${pagesOut}）`,
    };
  }

  const output = qpdf.FS.readFile("/out.pdf");
  return {
    ok: true,
    bytes: output.buffer,
    pages: pagesOut,
    warnings: decrypt.code === 3 ? decrypt.err : "",
  };
}

const handlers = { inspect, unlock };

// メッセージは 1 つずつ順番に処理する（同時に複数の大きな PDF を展開しないため）
let queue = Promise.resolve();
self.onmessage = (event) => {
  const { id, op, ...payload } = event.data;
  queue = queue.then(async () => {
    try {
      const result = await handlers[op](payload);
      const transfer = result && result.bytes instanceof ArrayBuffer ? [result.bytes] : [];
      self.postMessage({ id, result }, transfer);
    } catch (error) {
      self.postMessage({ id, error: String((error && error.message) || error) });
    }
  });
};

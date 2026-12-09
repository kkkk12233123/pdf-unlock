"use strict";

// ---- Worker との通信 ----------------------------------------------------

let worker = null;
let nextCallId = 1;
const pendingCalls = new Map();

function getWorker() {
  if (worker) return worker;
  worker = new Worker("worker.js");
  worker.onmessage = (event) => {
    const { id, result, error } = event.data;
    const call = pendingCalls.get(id);
    if (!call) return;
    pendingCalls.delete(id);
    if (error) call.reject(new Error(error));
    else call.resolve(result);
  };
  worker.onerror = (event) => {
    // 読み込み失敗やメモリ不足など。待っている処理をすべて失敗にして、次回は作り直す
    const message = event.message || "処理中に問題が発生しました";
    for (const call of pendingCalls.values()) call.reject(new Error(message));
    pendingCalls.clear();
    worker.terminate();
    worker = null;
  };
  return worker;
}

function callWorker(op, payload) {
  return new Promise((resolve, reject) => {
    const id = nextCallId++;
    pendingCalls.set(id, { resolve, reject });
    getWorker().postMessage({ id, op, ...payload });
  });
}

// ---- 状態 ---------------------------------------------------------------

/**
 * job.state:
 *   "checking" | "working" | "needsPassword" | "done" | "notProtected" | "failed"
 */
const jobs = [];
let nextJobId = 1;

const elements = {
  input: document.getElementById("file-input"),
  drop: document.getElementById("drop"),
  results: document.getElementById("results"),
  list: document.getElementById("jobs"),
  clear: document.getElementById("clear"),
  installHint: document.getElementById("install-hint"),
  offlineStatus: document.getElementById("offline-status"),
};

function outputName(fileName) {
  const base = fileName.replace(/\.pdf$/i, "");
  return `${base}_unlocked.pdf`;
}

async function addFiles(fileList) {
  const files = Array.from(fileList).filter((file) => /\.pdf$/i.test(file.name) || file.type === "application/pdf");
  for (const file of files) {
    const job = { id: nextJobId++, name: file.name, state: "checking", wrongAttempt: false, bytes: null };
    jobs.unshift(job);
    render();
    processNewJob(job, file);
  }
}

async function processNewJob(job, file) {
  try {
    job.bytes = await file.arrayBuffer();
    const info = await callWorker("inspect", { bytes: job.bytes.slice(0) });
    switch (info.kind) {
      case "none":
        update(job, { state: "notProtected" });
        break;
      case "error":
        update(job, { state: "failed", message: `PDFとして読み込めませんでした。（${info.message}）` });
        break;
      case "permissions":
        job.protection = "permissions";
        await runUnlock(job, null);
        break;
      case "password":
        job.protection = "password";
        update(job, { state: "needsPassword" });
        focusFirstPasswordField();
        break;
    }
  } catch (error) {
    update(job, { state: "failed", message: error.message });
  }
}

async function runUnlock(job, password) {
  update(job, { state: "working" });
  try {
    const result = await callWorker("unlock", { bytes: job.bytes.slice(0), password });
    if (result.ok) {
      const blob = new Blob([result.bytes], { type: "application/pdf" });
      update(job, { state: "done", blob, pages: result.pages, warnings: result.warnings });
    } else if (result.reason === "wrong-password") {
      update(job, { state: "needsPassword", wrongAttempt: true });
      focusPasswordField(job);
    } else {
      update(job, { state: "failed", message: result.message });
    }
  } catch (error) {
    update(job, { state: "failed", message: error.message });
  }
}

function update(job, changes) {
  Object.assign(job, changes);
  if (job.state === "done" || job.state === "notProtected" || job.state === "failed") {
    job.bytes = null; // パスワード再入力に備えて保持していた元データは、終わったら手放す
  }
  render();
}

// ---- 保存・共有・表示 ---------------------------------------------------

async function shareJob(job) {
  const file = new File([job.blob], outputName(job.name), { type: "application/pdf" });
  if (navigator.canShare && navigator.canShare({ files: [file] })) {
    try {
      await navigator.share({ files: [file] });
    } catch (error) {
      if (error.name !== "AbortError") downloadJob(job);
    }
  } else {
    downloadJob(job);
  }
}

function downloadJob(job) {
  const url = URL.createObjectURL(job.blob);
  const link = document.createElement("a");
  link.href = url;
  link.download = outputName(job.name);
  document.body.appendChild(link);
  link.click();
  link.remove();
  setTimeout(() => URL.revokeObjectURL(url), 60_000);
}

function viewJob(job) {
  const url = URL.createObjectURL(job.blob);
  window.open(url, "_blank");
  setTimeout(() => URL.revokeObjectURL(url), 10 * 60_000);
}

// ---- 描画 ---------------------------------------------------------------

function el(tag, options = {}, children = []) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(options)) {
    if (key === "class") node.className = value;
    else if (key === "text") node.textContent = value;
    else if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else node.setAttribute(key, value);
  }
  for (const child of children) if (child) node.append(child);
  return node;
}

const ICONS = {
  checking: "⏳",
  working: "⏳",
  needsPassword: "🔒",
  done: "🔓",
  notProtected: "📄",
  failed: "⚠️",
};

function statusText(job) {
  switch (job.state) {
    case "checking":
      return "確認中…";
    case "working":
      return "ロックを解除しています…";
    case "needsPassword":
      return job.wrongAttempt ? "パスワードが違います。もう一度入力してください。" : "開くためのパスワードを入力してください";
    case "done": {
      const what = job.protection === "password" ? "閲覧パスワードを解除しました" : "印刷・コピー・編集の制限を解除しました";
      return `${what}（${job.pages}ページ）→ ${outputName(job.name)}`;
    }
    case "notProtected":
      return "このPDFにはロックがかかっていません";
    case "failed":
      return job.message || "処理できませんでした";
    default:
      return "";
  }
}

function renderJob(job) {
  const isError = job.state === "failed" || (job.state === "needsPassword" && job.wrongAttempt);
  const item = el("li", { class: `job job--${job.state}`, "data-job-id": String(job.id) }, [
    el("div", { class: "job__icon", "aria-hidden": "true", text: ICONS[job.state] }),
    el("div", { class: "job__body" }, [
      el("div", { class: "job__name", text: job.name }),
      el("div", { class: `job__status${isError ? " job__status--error" : ""}`, role: "status", text: statusText(job) }),
    ]),
  ]);
  const body = item.querySelector(".job__body");

  if (job.state === "needsPassword") {
    const field = el("input", {
      type: "password",
      class: "password-field",
      placeholder: "パスワード",
      autocomplete: "off",
      autocapitalize: "off",
      autocorrect: "off",
      spellcheck: "false",
      enterkeyhint: "go",
      "aria-label": `${job.name} のパスワード`,
    });
    const reveal = el("button", {
      type: "button",
      class: "button button--quiet",
      text: "表示",
      onclick: () => {
        const hidden = field.type === "password";
        field.type = hidden ? "text" : "password";
        reveal.textContent = hidden ? "隠す" : "表示";
        field.focus();
      },
    });
    const form = el(
      "form",
      {
        class: "password-form",
        onsubmit: (event) => {
          event.preventDefault();
          if (field.value) runUnlock(job, field.value);
        },
      },
      [field, reveal, el("button", { type: "submit", class: "button button--primary", text: "ロックを解除" })],
    );
    body.append(form);
  }

  if (job.state === "done") {
    body.append(
      el("div", { class: "actions" }, [
        el("button", { type: "button", class: "button button--primary", text: "共有・ファイルに保存", onclick: () => shareJob(job) }),
        el("button", { type: "button", class: "button", text: "ダウンロード", onclick: () => downloadJob(job) }),
        el("button", { type: "button", class: "button", text: "表示", onclick: () => viewJob(job) }),
      ]),
    );
  }
  return item;
}

function render() {
  elements.results.hidden = jobs.length === 0;
  const existing = new Map(Array.from(elements.list.children).map((node) => [node.dataset.jobId, node]));
  const fragment = document.createDocumentFragment();
  for (const job of jobs) {
    const key = String(job.id);
    const signature = `${job.state}|${job.wrongAttempt}`;
    const node = existing.get(key);
    // 状態が変わった行だけ作り直す（入力中のパスワード欄を消さないため）
    if (node && node.dataset.signature === signature) {
      fragment.append(node);
    } else {
      const fresh = renderJob(job);
      fresh.dataset.signature = signature;
      fragment.append(fresh);
    }
  }
  elements.list.replaceChildren(fragment);
}

function focusPasswordField(job) {
  const field = elements.list.querySelector(`[data-job-id="${job.id}"] .password-field`);
  if (field) field.focus();
}

function focusFirstPasswordField() {
  if (document.activeElement && document.activeElement.classList.contains("password-field")) return;
  const field = elements.list.querySelector(".password-field");
  if (field) field.focus();
}

// ---- 入力 ---------------------------------------------------------------

elements.input.addEventListener("change", () => {
  addFiles(elements.input.files);
  elements.input.value = "";
});

for (const type of ["dragenter", "dragover"]) {
  document.addEventListener(type, (event) => {
    event.preventDefault();
    elements.drop.classList.add("drop--active");
  });
}
for (const type of ["dragleave", "drop"]) {
  document.addEventListener(type, (event) => {
    event.preventDefault();
    if (type === "drop" || event.target === document.documentElement) elements.drop.classList.remove("drop--active");
  });
}
document.addEventListener("drop", (event) => {
  if (event.dataTransfer && event.dataTransfer.files.length) addFiles(event.dataTransfer.files);
});

elements.clear.addEventListener("click", () => {
  jobs.length = 0;
  render();
});

// ---- ホーム画面への追加・オフライン対応 ---------------------------------

const isStandalone = window.matchMedia("(display-mode: standalone)").matches || navigator.standalone === true;
if (!isStandalone && /iPad|iPhone|Macintosh/.test(navigator.userAgent) && "ontouchend" in document) {
  elements.installHint.hidden = false;
}

if ("serviceWorker" in navigator) {
  navigator.serviceWorker
    .register("sw.js")
    .then(() => navigator.serviceWorker.ready)
    .then(() => {
      elements.offlineStatus.textContent = "オフラインでも使えます";
    })
    .catch(() => {
      elements.offlineStatus.textContent = "";
    });
}

// 起動直後に Worker と qpdf を読み込んでおく（最初の処理を速くするため）
getWorker();

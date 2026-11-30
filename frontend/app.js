"use strict";

// Simulasi SAKSI: antarmuka untuk kontrak SaksiRegistry.
// Konfigurasi (alamat kontrak, RPC, akun uji, ABI) dibuat oleh scripts/deploy.sh di config.js.

const STATUS = ["–", "Disimpan", "Dalam serah-terima", "Ditutup"];
const STATUS_CLASS = ["badge-muted", "badge-ok", "badge-warn", "badge-muted"];
const ACTION = [
  "Bukti didaftarkan",
  "Serah-terima dimulai",
  "Serah-terima diterima",
  "Serah-terima ditolak",
  "Serah-terima dibatalkan",
  "Bukti ditutup",
  "Hash tidak cocok, tercatat",
  "Kustodi dipulihkan Admin",
];
const A_DISCREPANCY = 6;
const A_REASSIGNED = 7;
const S_STORED = 1n;
const S_IN_TRANSFER = 2n;
const S_CLOSED = 3n;

// Peran di kontrak: hash = keccak256(nama), kecuali Admin (bytes32 nol).
const ROLE_DEFS = [
  { name: "INVESTIGATOR_ROLE", label: "Penyidik" },
  { name: "CUSTODIAN_ROLE", label: "Gudang Bukti" },
  { name: "FORENSIC_ROLE", label: "Lab Forensik" },
  { name: "PROSECUTOR_ROLE", label: "Jaksa" },
  { name: "COURT_ROLE", label: "Pengadilan" },
  { name: "DEFAULT_ADMIN_ROLE", label: "Admin" },
];
const CLOSER_ROLES = ["Jaksa", "Pengadilan"];

// Event yang mencatat satu entri riwayat bukti (urutannya sama dengan riwayat di kontrak).
const HISTORY_EVENTS = new Set([
  "EvidenceRegistered", "TransferInitiated", "TransferAccepted", "TransferRejected",
  "TransferCancelled", "EvidenceClosed", "DiscrepancyRecorded", "CustodyReassigned",
]);

const cfg = window.SAKSI_CONFIG;
const $ = (id) => document.getElementById(id);

const state = {
  provider: null,
  reader: null,
  wallets: {},
  current: "investigator",
  evidence: [],
  selectedId: null,
  paused: false,
  busy: false,
  roleNames: {},
  roleHashes: {},
  accountRoles: {},
  logCache: {},
  sample: null,
};

// ---------------------------------------------------------------------------
// Utilitas
// ---------------------------------------------------------------------------

function esc(value) {
  return String(value).replace(/[&<>"']/g, (c) => (
    { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]
  ));
}

function short(addr) {
  return addr ? `${addr.slice(0, 6)}…${addr.slice(-4)}` : "–";
}

function accountByAddress(addr) {
  if (!addr) return null;
  return cfg.accounts.find((a) => a.address.toLowerCase() === addr.toLowerCase()) || null;
}

function labelOf(addr) {
  if (!addr || addr === ethers.ZeroAddress) return "–";
  const acc = accountByAddress(addr);
  return acc ? acc.label : short(addr);
}

function currentAccount() {
  return cfg.accounts.find((a) => a.key === state.current);
}

function currentAddress() {
  return currentAccount().address;
}

// Peran on-chain akun (diperbarui setiap refresh, karena Admin bisa memberi/mencabut peran).
function rolesOf(addr) {
  const acc = accountByAddress(addr);
  return (acc && state.accountRoles[acc.key]) || [];
}

function hasRoleLabel(addr, label) {
  return rolesOf(addr).includes(label);
}

function isAdminSession() {
  return hasRoleLabel(currentAddress(), "Admin") && Boolean(state.wallets[state.current]);
}

function isPersonnelLocal(addr) {
  return rolesOf(addr).some((r) => r !== "Admin");
}

function formatTime(ts) {
  return new Date(Number(ts) * 1000).toLocaleString("id-ID", {
    dateStyle: "medium",
    timeStyle: "medium",
  });
}

async function sha256File(file) {
  if (!window.crypto || !crypto.subtle) {
    throw new Error("Browser tidak mengizinkan perhitungan hash. Buka halaman lewat http://localhost, bukan alamat lain.");
  }
  const digest = await crypto.subtle.digest("SHA-256", await file.arrayBuffer());
  return "0x" + [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function shortHash(hash) {
  return hash ? `${hash.slice(0, 10)}…${hash.slice(-6)}` : "–";
}

// ---------------------------------------------------------------------------
// Data perkara: di rantai hanya hash, teks asli disimpan lokal di browser ini
// ---------------------------------------------------------------------------

// Nomor perkara dinormalisasi (spasi di ujung dibuang, huruf besar) sebelum di-hash,
// sehingga "lp/123/xi/2026 " dan "LP/123/XI/2026" menghasilkan caseRef yang sama.
function normalizeCaseNumber(text) {
  return String(text).trim().toUpperCase();
}

function caseRefOf(caseNumber) {
  return ethers.keccak256(ethers.toUtf8Bytes(normalizeCaseNumber(caseNumber)));
}

function metadataHashOf(description) {
  const text = String(description || "").trim();
  return text ? ethers.keccak256(ethers.toUtf8Bytes(text)) : ethers.ZeroHash;
}

function localMetaKey() {
  return `saksi:meta:${cfg.chainId}:${cfg.contractAddress.toLowerCase()}`;
}

function localCaseKey() {
  return `saksi:case:${cfg.chainId}:${cfg.contractAddress.toLowerCase()}`;
}

// Nomor perkara yang pernah diketik di browser ini, per caseRef (untuk label saja).
function saveLocalCase(caseNumber) {
  try {
    const all = JSON.parse(localStorage.getItem(localCaseKey()) || "{}") || {};
    all[caseRefOf(caseNumber)] = normalizeCaseNumber(caseNumber);
    localStorage.setItem(localCaseKey(), JSON.stringify(all));
  } catch {
    // penyimpanan lokal tidak tersedia
  }
}

function caseLabel(caseRef) {
  try {
    const all = JSON.parse(localStorage.getItem(localCaseKey()) || "{}") || {};
    const text = all[caseRef];
    if (typeof text === "string" && caseRefOf(text) === caseRef) return esc(text);
  } catch {
    // abaikan
  }
  for (const e of state.evidence) {
    if (e.caseRef !== caseRef) continue;
    const local = localTextOf(e.fileHash, e.caseRef, e.metadataHash);
    if (local.caseNumber) return esc(local.caseNumber);
  }
  return `<code>${shortHash(caseRef)}</code>`;
}

// localStorage bisa tidak tersedia (mode privat, diblokir); halaman tetap jalan tanpa itu.
function loadLocalMeta() {
  try {
    const parsed = JSON.parse(localStorage.getItem(localMetaKey()) || "{}");
    return parsed && typeof parsed === "object" ? parsed : {};
  } catch {
    return {};
  }
}

function saveLocalMeta(fileHash, entry) {
  try {
    const all = loadLocalMeta();
    all[fileHash.toLowerCase()] = entry;
    localStorage.setItem(localMetaKey(), JSON.stringify(all));
    return true;
  } catch {
    return false;
  }
}

// Teks lokal hanya ditampilkan jika hash-nya sama dengan yang tercatat di rantai.
function localTextOf(fileHash, caseRef, metadataHash) {
  const m = loadLocalMeta()[String(fileHash).toLowerCase()];
  if (!m) return { caseNumber: null, description: null };
  return {
    caseNumber: typeof m.caseNumber === "string" && caseRefOf(m.caseNumber) === caseRef ? normalizeCaseNumber(m.caseNumber) : null,
    description: typeof m.description === "string" && m.description && metadataHashOf(m.description) === metadataHash ? m.description : null,
  };
}

const LOCAL_TAG = '<span class="local-tag">tersimpan lokal di browser ini</span>';

function caseCell(e) {
  const local = localTextOf(e.fileHash, e.caseRef, e.metadataHash);
  return local.caseNumber
    ? `${esc(local.caseNumber)}${LOCAL_TAG}`
    : `<code title="${esc(e.caseRef)}">${shortHash(e.caseRef)}</code><span class="local-tag">hash on-chain</span>`;
}

function descriptionCell(e) {
  const local = localTextOf(e.fileHash, e.caseRef, e.metadataHash);
  if (local.description) return `${esc(local.description)}${LOCAL_TAG}`;
  if (e.metadataHash === ethers.ZeroHash) return "–";
  return `<code title="${esc(e.metadataHash)}">${shortHash(e.metadataHash)}</code><span class="local-tag">hash on-chain</span>`;
}

function findEvent(receipt, name) {
  for (const entry of receipt.logs || []) {
    if (entry.address.toLowerCase() !== cfg.contractAddress.toLowerCase()) continue;
    try {
      const parsed = state.reader.interface.parseLog(entry);
      if (parsed && parsed.name === name) return parsed;
    } catch {
      // bukan event kontrak ini
    }
  }
  return null;
}

function logItem(message, kind, time) {
  const li = document.createElement("li");
  if (kind) li.className = kind;
  li.innerHTML = `<span class="time">${time}</span>${message}`;
  return li;
}

function log(message, kind = "") {
  $("log").prepend(logItem(message, kind, new Date().toLocaleTimeString("id-ID")));
}

function showFatal(message) {
  const el = $("fatal");
  el.innerHTML = message;
  el.hidden = false;
}

// ---------------------------------------------------------------------------
// Terjemahan error kontrak
// ---------------------------------------------------------------------------

// ethers only decodes custom errors on read calls. When a transaction reverts during gas
// estimation the revert data is on err.data, so decode it with the contract ABI here.
function decodeRevert(err) {
  if (!err) return null;
  if (err.revert) return err.revert;
  const data = err.data || (err.info && err.info.error && err.info.error.data) || (err.error && err.error.data);
  if (typeof data === "string" && data.length >= 10 && state.reader) {
    try {
      const parsed = state.reader.interface.parseError(data);
      if (parsed) return { name: parsed.name, args: parsed.args };
    } catch {
      // not one of our errors
    }
  }
  return null;
}

function explainError(err) {
  const rev = decodeRevert(err);
  if (rev) {
    const a = rev.args || [];
    switch (rev.name) {
      case "NotHolder":
        return "Ditolak: akun ini bukan pemegang bukti tersebut.";
      case "NotPendingRecipient":
        return "Ditolak: akun ini bukan penerima serah-terima tersebut.";
      case "InvalidStatus":
        return `Ditolak: status bukti tidak sesuai untuk aksi ini (status sekarang: ${STATUS[Number(a[1])]}).`;
      case "InvalidRecipient":
        return `Ditolak: ${esc(labelOf(a[0]))} tidak bisa menjadi penerima. Penerima harus personel lain yang punya peran instansi ` +
          "(bukan diri sendiri, bukan pemegang saat ini, bukan Admin, bukan akun tanpa peran).";
      case "DuplicateEvidence":
        return `Ditolak: berkas ini sudah terdaftar sebagai bukti #${a[1]}. Gunakan berkas lain (misalnya unduh berkas contoh baru).`;
      case "EmptyField":
        return "Ditolak: kolom wajib masih kosong (nomor perkara, berkas, atau alasan pemulihan).";
      case "NotAuthorizedToClose":
        return "Ditolak: hanya <strong>Jaksa</strong> atau <strong>Pengadilan</strong> yang memegang bukti yang boleh menutupnya " +
          "(penutupan dilakukan setelah putusan). Serahkan bukti ke Jaksa terlebih dahulu.";
      case "NotAuthorizedToAssign":
        return "Ditolak: hanya Admin, atau Penyidik yang sudah menjadi anggota perkara, yang boleh menambah anggota perkara.";
      case "NotCaseMember":
        return `Ditolak: <strong>${esc(labelOf(a[1]))}</strong> bukan anggota perkara ${caseLabel(a[0])}. ` +
          "Tambahkan dulu sebagai anggota perkara (oleh Penyidik anggota atau Admin).";
      case "AlreadyCaseMember":
        return `Ditolak: <strong>${esc(labelOf(a[1]))}</strong> sudah menjadi anggota perkara ${caseLabel(a[0])}.`;
      case "CaseMemberHasCustody":
        return `Ditolak: <strong>${esc(labelOf(a[1]))}</strong> masih memegang bukti perkara ${caseLabel(a[0])} atau sedang menunggu ` +
          "konfirmasi serah-terima. Selesaikan serah-terima atau pulihkan kustodinya dulu.";
      case "FieldTooLong":
        return `Ditolak: teks terlalu panjang (${a[0]} byte, maksimal ${a[1]} byte).`;
      case "EvidenceNotFound":
        return `Ditolak: bukti #${a[0]} tidak ditemukan.`;
      case "NotPersonnel":
        return `Ditolak: <strong>${esc(labelOf(a[0]))}</strong> bukan personel aktif (tidak punya peran instansi atau perannya telah dicabut).`;
      case "AccessControlUnauthorizedAccount":
        return `Ditolak: akun ini tidak memiliki peran <strong>${esc(state.roleNames[a[1]] || a[1])}</strong> yang dibutuhkan.`;
      case "EnforcedPause":
        return "Ditolak: sistem sedang dijeda oleh Admin.";
      case "ExpectedPause":
        return "Ditolak: sistem tidak sedang dijeda.";
      default:
        return `Ditolak oleh kontrak: ${esc(rev.name)}`;
    }
  }
  if (err && (err.code === "NETWORK_ERROR" || err.code === "SERVER_ERROR" || /fetch|ECONNREFUSED/i.test(err.message || ""))) {
    return "Tidak bisa menghubungi node blockchain. Pastikan jaringan (anvil/Besu) sedang berjalan.";
  }
  // ethers reports node errors it cannot classify as "could not coalesce error"; the real
  // reason is on err.error.
  const rpcMessage = (err && err.code === "UNKNOWN_ERROR" && err.error && err.error.message) || "";
  if ((err && err.code === "NONCE_EXPIRED") || /underpriced|nonce/i.test(rpcMessage)) {
    return "Akun ini sedang dipakai mengirim transaksi lain (misalnya dari tab lain). Tunggu sebentar, lalu coba lagi.";
  }
  if (rpcMessage) return `Node menolak transaksi: ${esc(rpcMessage)}`;
  return esc((err && (err.shortMessage || err.message)) || String(err));
}

// ---------------------------------------------------------------------------
// Transaksi
// ---------------------------------------------------------------------------

// Dua sesi dengan akun yang sama bisa menandatangani transaksi identik (nonce dan data sama).
// Besu menolak salinan kedua dengan "Known transaction", padahal aksinya sedang diproses,
// jadi tunggu transaksi yang sudah ada di antrean itu.
async function submitTx(call, contract, nonce) {
  try {
    return await call(contract, { nonce });
  } catch (err) {
    const payload = err && err.payload;
    const isKnown = payload && payload.method === "eth_sendRawTransaction" &&
      err.error && /known transaction/i.test(err.error.message || "");
    if (!isKnown) throw err;
    const hash = ethers.keccak256(payload.params[0]);
    return {
      hash,
      wait: async () => {
        const receipt = await state.provider.waitForTransaction(hash);
        if (receipt.status !== 1) throw new Error("Transaksi gagal dieksekusi oleh smart contract.");
        return receipt;
      },
    };
  }
}

// onReceipt (opsional) membaca event dari receipt dan mengembalikan { message, kind }
// untuk menggantikan pesan sukses standar.
async function sendTx(description, call, onReceipt) {
  if (state.busy) {
    const message = "Tunggu transaksi sebelumnya selesai.";
    log(message, "err");
    return { ok: false, message };
  }
  const acc = currentAccount();
  const wallet = state.wallets[acc.key];
  if (!wallet) {
    const message = `Akun <strong>${esc(acc.label)}</strong> tidak punya kunci di halaman ini (mode publik). ` +
      "Aksi Admin hanya lewat <code>scripts/admin.sh</code>.";
    log(`✖ ${message}`, "err");
    return { ok: false, message };
  }
  state.busy = true;
  document.body.style.cursor = "progress";
  log(`<strong>${esc(acc.label)}</strong>: ${esc(description)}…`);
  try {
    const contract = state.reader.connect(wallet);
    // Raw RPC call bypasses ethers' short-lived request cache, which can return a stale
    // nonce when blocks are mined instantly (anvil).
    const nonce = Number(await state.provider.send("eth_getTransactionCount", [wallet.address, "pending"]));
    const tx = await submitTx(call, contract, nonce);
    log(`Transaksi dikirim <code>${short(tx.hash)}</code>, menunggu blok…`);
    const receipt = await tx.wait();
    const custom = onReceipt ? onReceipt(receipt) : null;
    if (custom) log(custom.message, custom.kind);
    else log(`✔ ${esc(description)} berhasil (blok ${receipt.blockNumber} · <code>${short(receipt.hash)}</code>).`, "ok");
    return { ok: true, blockNumber: receipt.blockNumber, receipt };
  } catch (err) {
    const message = explainError(err);
    log(`✖ ${message}`, "err");
    console.error(err);
    return { ok: false, message };
  } finally {
    state.busy = false;
    document.body.style.cursor = "";
    await refresh();
  }
}

// ---------------------------------------------------------------------------
// Dialog aksi
// ---------------------------------------------------------------------------

let dialogResolve = null;

function openDialog({ title, desc, fields, submitLabel }) {
  $("action-title").textContent = title;
  $("action-desc").innerHTML = desc || "";
  $("action-submit").textContent = submitLabel || "Kirim";
  const box = $("action-fields");
  box.innerHTML = "";
  for (const f of fields) {
    const label = document.createElement("label");
    label.textContent = f.label;
    let input;
    if (f.type === "select") {
      input = document.createElement("select");
      for (const opt of f.options) {
        const o = document.createElement("option");
        o.value = opt.value;
        o.textContent = opt.label;
        input.append(o);
      }
    } else {
      input = document.createElement("input");
      input.type = f.type || "text";
      if (f.maxlength) input.maxLength = f.maxlength;
      if (f.placeholder) input.placeholder = f.placeholder;
    }
    input.name = f.name;
    if (f.required) input.required = true;
    label.append(input);
    if (f.type === "file") {
      const out = document.createElement("div");
      out.className = "hash-line";
      out.innerHTML = 'SHA-256: <code>–</code>';
      input.addEventListener("change", async () => {
        out.querySelector("code").textContent = input.files[0] ? await sha256File(input.files[0]) : "–";
      });
      label.append(out);
    }
    box.append(label);
  }
  $("action-dialog").showModal();
  return new Promise((resolve) => { dialogResolve = resolve; });
}

$("action-form").addEventListener("submit", async (event) => {
  event.preventDefault();
  const resolve = dialogResolve;
  dialogResolve = null;
  if (event.submitter && event.submitter.value === "cancel") {
    $("action-dialog").close();
    if (resolve) resolve(null);
    return;
  }
  const values = {};
  try {
    for (const el of $("action-fields").querySelectorAll("input, select")) {
      values[el.name] = el.type === "file" ? await sha256File(el.files[0]) : el.value.trim();
    }
  } catch (err) {
    log(`✖ ${esc(err.message)}`, "err");
    $("action-dialog").close();
    if (resolve) resolve(null);
    return;
  }
  $("action-dialog").close();
  if (resolve) resolve(values);
});

$("action-dialog").addEventListener("close", () => {
  // Abaikan event close yang datang terlambat setelah dialog berikutnya sudah dibuka.
  if (dialogResolve && !$("action-dialog").open) {
    dialogResolve(null);
    dialogResolve = null;
  }
});

// ---------------------------------------------------------------------------
// Aksi bukti
// ---------------------------------------------------------------------------

// Akun uji yang saat ini menjadi anggota perkara (dicek langsung ke kontrak).
async function caseMemberAccounts(caseRef) {
  const flags = await Promise.all(cfg.accounts.map((a) => state.reader.isCaseMember(caseRef, a.address)));
  return cfg.accounts.filter((_, i) => flags[i]);
}

function accountOption(a) {
  return { value: a.address, label: `${a.label} (${short(a.address)})` };
}

async function actionInitiate(e) {
  const me = currentAddress().toLowerCase();
  let members;
  try {
    members = (await caseMemberAccounts(e.caseRef)).filter((a) => a.address.toLowerCase() !== me);
  } catch (err) {
    log(`✖ Gagal membaca anggota perkara: ${explainError(err)}`, "err");
    return;
  }
  if (members.length === 0) {
    log(`✖ Belum ada anggota lain di perkara ${caseLabel(e.caseRef)}. Tambahkan anggota dulu lewat detail bukti (tombol <strong>Riwayat</strong>).`, "err");
    return;
  }
  const v = await openDialog({
    title: `Serahkan bukti #${e.id}`,
    desc: "Bukti baru berpindah setelah penerima mengonfirmasi dengan berkas yang sama. " +
      `Daftar penerima hanya berisi <strong>anggota perkara</strong> ${caseLabel(e.caseRef)}.`,
    submitLabel: "Mulai serah-terima",
    fields: [
      { name: "to", label: "Penerima (anggota perkara)", type: "select", options: members.map(accountOption) },
      { name: "note", label: "Catatan (alasan, lokasi, nomor berita acara)", maxlength: 256, placeholder: "Dikirim ke lab forensik" },
    ],
  });
  if (v) await sendTx(`menyerahkan bukti #${e.id} ke ${labelOf(v.to)}`, (c, o) => c.initiateTransfer(e.id, v.to, v.note, o));
}

async function actionAccept(e) {
  const v = await openDialog({
    title: `Terima bukti #${e.id}`,
    desc: "Unggah berkas yang Anda terima. Hash-nya dihitung di browser dan dicocokkan oleh smart contract. " +
      "Jika berbeda, bukti tidak berpindah dan ketidakcocokan <strong>dicatat permanen</strong> di blockchain. " +
      "Untuk demo deteksi perubahan, unggah <strong>versi yang diubah</strong>.",
    submitLabel: "Terima bukti",
    fields: [{ name: "fileHash", label: "Berkas yang diterima", type: "file", required: true }],
  });
  if (!v) return;

  // Pemeriksaan awal hanya untuk memberi tahu pengguna; transaksi tetap dikirim agar
  // ketidakcocokan tercatat di rantai, bukan dibatalkan diam-diam di browser.
  let matches = true;
  try {
    matches = await state.reader.verifyIntegrity(e.id, v.fileHash);
  } catch {
    // biarkan smart contract yang memutuskan
  }
  if (!matches) {
    const confirmed = await openDialog({
      title: "Hash berkas tidak cocok",
      desc: `Hash berkas Anda <code>${shortHash(v.fileHash)}</code> berbeda dari hash terdaftar <code>${shortHash(e.fileHash)}</code>. ` +
        "Jika tetap dikirim, bukti <strong>tidak</strong> berpindah, serah-terima dibatalkan, dan ketidakcocokan ini " +
        "<strong>tercatat permanen</strong> di blockchain atas nama akun Anda.",
      submitLabel: "Kirim & catat",
      fields: [],
    });
    if (!confirmed) {
      log(`Penerimaan bukti #${e.id} dibatalkan sebelum dikirim. Tidak ada yang tercatat di blockchain.`);
      return;
    }
  }

  await sendTx(`menerima bukti #${e.id}`, (c, o) => c.acceptTransfer(e.id, v.fileHash, o), (receipt) => {
    const ev = findEvent(receipt, "DiscrepancyRecorded");
    if (!ev) return null;
    return {
      kind: "warn",
      message: `⚠ <strong>Hash tidak cocok, tercatat di blok ${receipt.blockNumber}</strong> (tx <code>${short(receipt.hash)}</code>). ` +
        `Terdaftar <code>${shortHash(ev.args.expected)}</code>, diserahkan <code>${shortHash(ev.args.provided)}</code>. ` +
        `Bukti #${e.id} tetap dipegang ${esc(labelOf(e.holder))}; serah-terima dibatalkan.`,
    };
  });
}

async function actionReject(e) {
  const v = await openDialog({
    title: `Tolak bukti #${e.id}`,
    desc: "Bukti tetap dipegang pengirim. Alasan penolakan tercatat permanen di riwayat.",
    submitLabel: "Tolak",
    fields: [{ name: "note", label: "Alasan penolakan", maxlength: 256, placeholder: "Segel kemasan rusak", required: true }],
  });
  if (v) await sendTx(`menolak bukti #${e.id}`, (c, o) => c.rejectTransfer(e.id, v.note, o));
}

async function actionCancel(e) {
  await sendTx(`membatalkan serah-terima bukti #${e.id}`, (c, o) => c.cancelTransfer(e.id, o));
}

async function actionClose(e) {
  const v = await openDialog({
    title: `Tutup bukti #${e.id}`,
    desc: "Status <strong>Ditutup</strong> bersifat final (misalnya setelah putusan berkekuatan hukum tetap). Bukti tidak bisa diserahkan lagi.",
    submitLabel: "Tutup bukti",
    fields: [{ name: "note", label: "Catatan penutupan", maxlength: 256, placeholder: "Perkara telah berkekuatan hukum tetap" }],
  });
  if (v) await sendTx(`menutup bukti #${e.id}`, (c, o) => c.closeEvidence(e.id, v.note, o));
}

// ---------------------------------------------------------------------------
// Tampilan
// ---------------------------------------------------------------------------

function setRole(key) {
  if (key === state.current) return;
  state.current = key;
  renderRoles();
  renderEvidence();
  renderAdminPanel();
  if (state.selectedId) renderDetail();
  log(`Sekarang bertindak sebagai <strong>${esc(currentAccount().label)}</strong>.`);
}

// Badge memakai peran on-chain terkini (misalnya tampil "dicabut" setelah Admin mencabut peran).
function liveRoleBadge(acc) {
  const live = state.accountRoles[acc.key];
  if (!live) return `<span class="badge">${esc(acc.role)}</span>`;
  if (live.length === 0) {
    return acc.key === "outsider"
      ? '<span class="badge">Tanpa peran</span>'
      : `<span class="badge badge-err" title="Peran ${esc(acc.role)} sudah dicabut">${esc(acc.role)} · dicabut</span>`;
  }
  return `<span class="badge">${esc(live.join(" + "))}</span>`;
}

let rolesSignature = "";
function renderRoles() {
  const list = $("role-list");
  const signature = state.current + JSON.stringify(state.accountRoles);
  if (signature !== rolesSignature) {
    rolesSignature = signature;
    list.innerHTML = "";
    for (const acc of cfg.accounts) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "role" + (acc.key === state.current ? " active" : "");
      btn.setAttribute("aria-pressed", String(acc.key === state.current));
      const noKey = acc.privateKey ? "" : '<span class="addr">tanpa kunci di halaman ini (mode publik)</span>';
      btn.innerHTML = `<span><strong>${esc(acc.label)}</strong><span class="addr">${esc(acc.address)}</span>${noKey}</span>` +
        liveRoleBadge(acc);
      btn.addEventListener("click", () => setRole(acc.key));
      list.append(btn);
    }
  }
  // Pemilih ringkas di navigasi selalu mengikuti peran aktif.
  const select = $("role-select");
  if (select.options.length !== cfg.accounts.length) {
    select.innerHTML = "";
    for (const acc of cfg.accounts) {
      const o = document.createElement("option");
      o.value = acc.key;
      o.textContent = acc.label;
      select.append(o);
    }
  }
  select.value = state.current;
}

// [label, handler, kelas, nonaktif?, keterangan]
function actionButtons(e) {
  const me = currentAddress().toLowerCase();
  const isHolder = e.holder.toLowerCase() === me;
  const isRecipient = e.pendingRecipient.toLowerCase() === me;
  const buttons = [];
  if (isHolder && e.status === S_STORED) {
    const canClose = CLOSER_ROLES.some((r) => hasRoleLabel(me, r));
    buttons.push(
      ["Serahkan", actionInitiate, "btn-primary"],
      ["Tutup bukti", actionClose, "", !canClose, canClose ? "" : "Hanya Jaksa atau Pengadilan yang boleh menutup bukti"],
    );
  }
  if (isHolder && e.status === S_IN_TRANSFER) buttons.push(["Batalkan", actionCancel, "btn-danger"]);
  if (isRecipient && e.status === S_IN_TRANSFER) {
    buttons.push(["Terima", actionAccept, "btn-primary"], ["Tolak", actionReject, "btn-danger"]);
  }
  return buttons;
}

function renderEvidence() {
  const body = $("evidence-body");
  body.innerHTML = "";
  if (state.evidence.length === 0) {
    body.innerHTML = '<tr><td colspan="6" class="empty">Belum ada bukti. Daftarkan bukti pertama sebagai Penyidik.</td></tr>';
    return;
  }
  for (const e of state.evidence) {
    const tr = document.createElement("tr");
    if (e.id === state.selectedId) tr.className = "selected";
    const statusIdx = Number(e.status);
    const pending = e.status === S_IN_TRANSFER ? `<br><span class="hint">→ ${esc(labelOf(e.pendingRecipient))}</span>` : "";
    const flag = e.discrepancyCount > 0n
      ? `<br><span class="badge badge-err flag" title="Pernah diserahkan dengan berkas yang hash-nya berbeda">⚠ ${e.discrepancyCount}× hash tidak cocok</span>`
      : "";
    // data-label dipakai CSS untuk menampilkan tabel sebagai kartu di layar sempit.
    tr.innerHTML = `<td data-label="#">${e.id}</td>` +
      `<td data-label="Nomor perkara"><span>${caseCell(e)}</span></td>` +
      `<td data-label="Deskripsi"><span>${descriptionCell(e)}</span></td>` +
      `<td data-label="Pemegang">${esc(labelOf(e.holder))}</td>` +
      `<td data-label="Status"><span><span class="badge ${STATUS_CLASS[statusIdx]}">${STATUS[statusIdx]}</span>${pending}${flag}</span></td>` +
      `<td data-label="Aksi"></td>`;
    const cell = tr.lastElementChild;
    const wrap = document.createElement("div");
    wrap.className = "actions";
    for (const [label, handler, cls, disabled, title] of actionButtons(e)) {
      const b = document.createElement("button");
      b.type = "button";
      b.className = `btn btn-small ${cls}`;
      b.textContent = label;
      if (disabled) b.disabled = true;
      if (title) b.title = title;
      b.addEventListener("click", () => handler(e));
      wrap.append(b);
    }
    const detail = document.createElement("button");
    detail.type = "button";
    detail.className = "btn btn-small";
    detail.textContent = "Riwayat";
    detail.addEventListener("click", () => {
      if (state.selectedId !== e.id) {
        $("verify-result").innerHTML = "";
        $("case-check-result").innerHTML = "";
      }
      state.selectedId = e.id;
      renderEvidence();
      renderDetail();
    });
    wrap.append(detail);
    cell.append(wrap);
    body.append(tr);
  }
}

async function renderDetail() {
  const e = state.evidence.find((x) => x.id === state.selectedId);
  if (!e) {
    $("detail").hidden = true;
    return;
  }
  $("detail").hidden = false;
  $("detail-id").textContent = `#${e.id}`;
  const local = localTextOf(e.fileHash, e.caseRef, e.metadataHash);
  const flag = e.discrepancyCount > 0n
    ? `<span class="badge badge-err">⚠ ${e.discrepancyCount}× hash tidak cocok</span>`
    : '<span class="badge badge-ok">Tidak ada</span>';
  $("detail-info").innerHTML =
    `<dt>Nomor perkara</dt><dd>${local.caseNumber ? esc(local.caseNumber) + LOCAL_TAG : '<span class="hint">tidak tersimpan di browser ini</span>'}</dd>` +
    `<dt>Ref. perkara</dt><dd><code>${esc(e.caseRef)}</code><span class="local-tag">keccak256, on-chain</span></dd>` +
    `<dt>Deskripsi</dt><dd>${local.description ? esc(local.description) + LOCAL_TAG : "–"}</dd>` +
    `<dt>Hash deskripsi</dt><dd>${e.metadataHash === ethers.ZeroHash ? "–" : `<code>${esc(e.metadataHash)}</code>`}</dd>` +
    `<dt>Hash SHA-256</dt><dd><code>${esc(e.fileHash)}</code></dd>` +
    `<dt>Pemegang</dt><dd>${esc(labelOf(e.holder))}</dd>` +
    `<dt>Status</dt><dd>${STATUS[Number(e.status)]}</dd>` +
    `<dt>Ketidakcocokan</dt><dd>${flag}</dd>` +
    `<dt>Didaftarkan</dt><dd>${formatTime(e.registeredAt)}</dd>`;

  const [history, meta] = await Promise.all([state.reader.getHistory(e.id), historyMeta(e.id)]);
  if (state.selectedId !== e.id) return;
  const ol = $("timeline");
  ol.innerHTML = "";
  history.forEach((r, i) => {
    const action = Number(r.action);
    const m = meta.length === history.length ? meta[i] : null;
    let who = `<strong>${esc(labelOf(r.actor))}</strong>`;
    if (action === 1) who += ` → ${esc(labelOf(r.counterparty))}`;
    if (action === 2) who += ` (dari ${esc(labelOf(r.counterparty))})`;
    if (action === 3) who += ` (pengirim: ${esc(labelOf(r.counterparty))})`;
    if (action === 4) who += ` (calon penerima: ${esc(labelOf(r.counterparty))})`;
    if (action === A_DISCREPANCY) who += ` (pengirim: ${esc(labelOf(r.counterparty))})`;
    if (action === A_REASSIGNED) {
      who += '<span class="badge badge-warn tag-admin">ADMIN</span>' +
        ` dari ${esc(labelOf(r.counterparty))}${m && m.to ? ` ke <strong>${esc(labelOf(m.to))}</strong>` : ""}`;
    }
    const li = document.createElement("li");
    let note = r.note ? `<div class="note">“${esc(r.note)}”</div>` : "";
    if (action === A_DISCREPANCY) {
      li.className = "discrepancy";
      note = `<div class="note-hash">Hash berkas yang diserahkan: <code>${esc(r.note)}</code><br>` +
        "Bukti tidak berpindah; serah-terima dibatalkan.</div>";
    }
    if (action === A_REASSIGNED) {
      li.className = "reassigned";
      note = `<div class="note-reassign">Alasan pemulihan: “${esc(r.note)}”<br>` +
        "Pemindahan paksa oleh Admin; serah-terima yang tertunda (jika ada) dibatalkan.</div>";
    }
    const where = m ? `<div class="where">blok ${m.blockNumber} · tx ${short(m.txHash)}</div>` : "";
    li.innerHTML = `<div><strong>${ACTION[action] || "Aksi tidak dikenal"}</strong> — ${who}</div>` +
      `<div class="when">${formatTime(r.timestamp)}</div>` + where + note;
    ol.append(li);
  });
  await renderMembers(e);
}

// ---------------------------------------------------------------------------
// Event on-chain dengan pagination eth_getLogs (dipakai untuk anggota perkara dan nomor blok riwayat)
// ---------------------------------------------------------------------------

// Mengambil semua log dengan topik tertentu sejak blok deploy, per potongan LOG_RANGE_BLOCKS.
// Hasil disimpan per kunci sehingga pemanggilan berikutnya hanya memindai blok baru.
// Pemanggilan bersamaan untuk kunci yang sama memakai satu pemindaian (agar log tidak tercatat ganda).
const scanInflight = {};
function scanLogs(key, topics) {
  if (!scanInflight[key]) {
    scanInflight[key] = scanLogsOnce(key, topics).finally(() => { delete scanInflight[key]; });
  }
  return scanInflight[key];
}

async function scanLogsOnce(key, topics) {
  const latest = await state.provider.getBlockNumber();
  const floor = cfg.deployBlock ?? 0;
  const cached = state.logCache[key] || { next: floor, logs: [] };
  let from = cached.next;
  const found = [];
  while (from <= latest) {
    const to = Math.min(latest, from + LOG_RANGE_BLOCKS - 1);
    found.push(...await state.provider.getLogs({ address: cfg.contractAddress, topics, fromBlock: from, toBlock: to }));
    from = to + 1;
  }
  const entry = { next: latest + 1, logs: cached.logs.concat(found) };
  state.logCache[key] = entry;
  return entry.logs;
}

function parseLogs(logs) {
  const out = [];
  for (const entry of logs) {
    try {
      const parsed = state.reader.interface.parseLog(entry);
      if (parsed) out.push({ parsed, entry });
    } catch {
      // bukan event kontrak ini
    }
  }
  return out;
}

// Nomor blok dan tx untuk setiap entri riwayat: setiap entri riwayat dipancarkan bersama satu event.
async function historyMeta(id) {
  try {
    const topic = ethers.zeroPadValue(ethers.toBeHex(id), 32);
    const logs = await scanLogs(`history:${id}`, [null, topic]);
    return parseLogs(logs)
      .filter(({ parsed }) => HISTORY_EVENTS.has(parsed.name))
      .map(({ parsed, entry }) => ({
        name: parsed.name,
        blockNumber: entry.blockNumber,
        txHash: entry.transactionHash,
        to: parsed.name === "CustodyReassigned" ? parsed.args.to : null,
      }));
  } catch {
    return [];
  }
}

// Anggota perkara: kandidat dari event CaseMemberAssigned/Unassigned, lalu dicek ulang ke kontrak.
async function loadCaseMembers(caseRef) {
  const iface = state.reader.interface;
  const topics = [[iface.getEvent("CaseMemberAssigned").topicHash, iface.getEvent("CaseMemberUnassigned").topicHash], caseRef];
  const events = parseLogs(await scanLogs(`members:${caseRef}`, topics));
  const seen = new Map();
  for (const { parsed } of events) seen.set(parsed.args.account.toLowerCase(), parsed.args.account);
  const addresses = [...seen.values()];
  const flags = await Promise.all(addresses.map((a) => state.reader.isCaseMember(caseRef, a)));
  return {
    current: addresses.filter((_, i) => flags[i]),
    former: addresses.filter((_, i) => !flags[i]),
  };
}

function roleBadges(addr) {
  return rolesOf(addr).map((r) => `<span class="badge badge-muted">${esc(r)}</span>`).join("");
}

async function renderMembers(e) {
  const list = $("member-list");
  let members;
  try {
    members = await loadCaseMembers(e.caseRef);
  } catch (err) {
    list.innerHTML = `<li class="hint">Gagal memuat anggota perkara: ${explainError(err)}</li>`;
    return;
  }
  if (state.selectedId !== e.id) return;
  const rows = members.current.map((a) => `<li><strong>${esc(labelOf(a))}</strong>${roleBadges(a)}</li>`);
  for (const a of members.former) rows.push(`<li class="hint">${esc(labelOf(a))} <span class="badge badge-muted">dicabut</span></li>`);
  list.innerHTML = rows.length ? rows.join("") : '<li class="hint">Belum ada anggota.</li>';

  // Penyidik anggota perkara (atau Admin) bisa menambah anggota dari sini.
  const me = currentAddress();
  const isMember = members.current.some((a) => a.toLowerCase() === me.toLowerCase());
  const canAdd = Boolean(state.wallets[state.current]) && (isAdminSession() || (hasRoleLabel(me, "Penyidik") && isMember));
  const memberSet = new Set(members.current.map((a) => a.toLowerCase()));
  const candidates = cfg.accounts.filter((a) => a.key !== "admin" && !memberSet.has(a.address.toLowerCase()));
  const form = $("member-add");
  const select = $("member-add-select");
  const previous = select.value;
  form.hidden = !canAdd || candidates.length === 0;
  select.innerHTML = "";
  for (const a of candidates) {
    const o = document.createElement("option");
    o.value = a.address;
    o.textContent = `${a.label}${isPersonnelLocal(a.address) ? "" : " — tanpa peran"}`;
    select.append(o);
  }
  if (candidates.some((a) => a.address === previous)) select.value = previous;
  $("member-add-hint").innerHTML = canAdd
    ? (candidates.length ? "Anda bisa menambah personel ke perkara ini." : "Semua akun uji sudah menjadi anggota.")
    : "Hanya <strong>Penyidik anggota perkara</strong> atau <strong>Admin</strong> yang bisa menambah anggota.";
}

// ---------------------------------------------------------------------------
// Laporan kustodi siap cetak
// ---------------------------------------------------------------------------

async function printReport() {
  const e = state.evidence.find((x) => x.id === state.selectedId);
  if (!e) return;
  let history;
  let meta;
  try {
    [history, meta] = await Promise.all([state.reader.getHistory(e.id), historyMeta(e.id)]);
  } catch (err) {
    log(`✖ Gagal menyiapkan laporan: ${explainError(err)}`, "err");
    return;
  }
  const local = localTextOf(e.fileHash, e.caseRef, e.metadataHash);
  const rows = history.map((r, i) => {
    const action = Number(r.action);
    const m = meta.length === history.length ? meta[i] : null;
    const cls = action === A_DISCREPANCY ? "discrepancy" : action === A_REASSIGNED ? "reassigned" : "";
    const other = r.counterparty === ethers.ZeroAddress ? "–" : esc(labelOf(r.counterparty));
    const toNew = action === A_REASSIGNED && m && m.to ? ` → ${esc(labelOf(m.to))}` : "";
    return `<tr class="${cls}"><td>${i + 1}</td><td>${m ? m.blockNumber : "–"}</td><td>${formatTime(r.timestamp)}</td>` +
      `<td>${ACTION[action] || action}</td><td>${esc(labelOf(r.actor))}<br><code>${esc(r.actor)}</code></td>` +
      `<td>${other}${toNew}</td><td>${r.note ? esc(r.note) : "–"}${m ? `<br><code>tx ${esc(m.txHash)}</code>` : ""}</td></tr>`;
  });
  $("print-area").innerHTML =
    `<h1>Laporan Kustodi Bukti #${e.id}</h1>` +
    `<p class="sub">SAKSI · kontrak <code>${esc(cfg.contractAddress)}</code> · chain ${cfg.chainId} (${esc(cfg.network)}) · dicetak ${esc(new Date().toLocaleString("id-ID"))}</p>` +
    "<dl>" +
    `<dt>Id bukti</dt><dd>${e.id}</dd>` +
    `<dt>Nomor perkara</dt><dd>${local.caseNumber ? esc(local.caseNumber) + " (teks lokal, cocok dengan hash)" : "–"}</dd>` +
    `<dt>caseRef</dt><dd><code>${esc(e.caseRef)}</code></dd>` +
    `<dt>Hash berkas (SHA-256)</dt><dd><code>${esc(e.fileHash)}</code></dd>` +
    `<dt>Status</dt><dd>${STATUS[Number(e.status)]}</dd>` +
    `<dt>Pemegang</dt><dd>${esc(labelOf(e.holder))} <code>${esc(e.holder)}</code></dd>` +
    `<dt>discrepancyCount</dt><dd>${e.discrepancyCount}</dd>` +
    `<dt>Didaftarkan</dt><dd>${formatTime(e.registeredAt)}</dd>` +
    "</dl>" +
    "<table><thead><tr><th>#</th><th>Blok</th><th>Waktu</th><th>Aksi</th><th>Pelaku</th><th>Pihak lain</th><th>Catatan / tx</th></tr></thead>" +
    `<tbody>${rows.join("")}</tbody></table>` +
    '<p class="foot">Data dibaca langsung dari smart contract (getEvidence, getHistory) dan event on-chain. ' +
    "Hash berkas bersifat publik: penerimaan bukti adalah pernyataan bertanda tangan penerima, bukan bukti kriptografis kepemilikan berkas.</p>";
  window.print();
}

// ---------------------------------------------------------------------------
// Sinkronisasi data
// ---------------------------------------------------------------------------

async function refreshRoles() {
  const defs = ROLE_DEFS.map((d) => ({ ...d, hash: state.roleHashes[d.name] }));
  const results = await Promise.all(cfg.accounts.map((acc) =>
    Promise.all(defs.map((d) => state.reader.hasRole(d.hash, acc.address)))));
  cfg.accounts.forEach((acc, i) => {
    state.accountRoles[acc.key] = defs.filter((_, j) => results[i][j]).map((d) => d.label);
  });
}

async function refresh() {
  try {
    const [count, paused] = await Promise.all([state.reader.evidenceCount(), state.reader.paused(), refreshRoles()]);
    // Konfirmasi lama tidak berlaku lagi kalau status berubah.
    if (paused !== state.paused) $("admin-result").hidden = true;
    state.paused = paused;
    $("pause-badge").hidden = !paused;
    $("system-status").textContent = paused ? "Dijeda" : "Aktif";
    $("system-status").className = `badge ${paused ? "badge-warn" : "badge-ok"}`;
    const ids = Array.from({ length: Number(count) }, (_, i) => i + 1);
    const items = await Promise.all(ids.map((id) => state.reader.getEvidence(id)));
    state.evidence = items.map((e, i) => ({
      id: ids[i],
      caseRef: e.caseRef,
      metadataHash: e.metadataHash,
      fileHash: e.fileHash,
      holder: e.holder,
      pendingRecipient: e.pendingRecipient,
      status: e.status,
      registeredAt: e.registeredAt,
      discrepancyCount: e.discrepancyCount,
    })).reverse();
    renderRoles();
    renderEvidence();
    renderAdminPanel();
    if (state.selectedId) await renderDetail();
  } catch (err) {
    log(`✖ Gagal memuat data: ${explainError(err)}`, "err");
  }
}

async function updateBlock() {
  try {
    $("block-number").textContent = await state.provider.getBlockNumber();
    $("net-badge").className = "badge badge-ok";
  } catch {
    $("net-badge").className = "badge badge-err";
    $("block-number").textContent = "terputus";
  }
}

// ---------------------------------------------------------------------------
// Riwayat aktivitas dari blockchain
// ---------------------------------------------------------------------------

const LOG_HISTORY_LIMIT = 30;
// Besu membatasi rentang eth_getLogs (--rpc-max-logs-range, bawaan 5000 blok).
const LOG_RANGE_BLOCKS = 2000;

function describeEvent({ name, args: a }) {
  const who = (addr) => `<strong>${esc(labelOf(addr))}</strong>`;
  const note = a.note ? ` — “${esc(a.note)}”` : "";
  switch (name) {
    case "EvidenceRegistered": {
      const local = localTextOf(a.fileHash, a.caseRef, a.metadataHash);
      const ref = local.caseNumber ? `perkara ${esc(local.caseNumber)}` : `ref. perkara <code>${shortHash(a.caseRef)}</code>`;
      return `${who(a.holder)} mendaftarkan bukti #${a.id} (${ref}).`;
    }
    case "DiscrepancyRecorded":
      return `⚠ ${who(a.by)} menyerahkan berkas dengan hash TIDAK COCOK untuk bukti #${a.id} ` +
        `(terdaftar <code>${shortHash(a.expected)}</code>, diserahkan <code>${shortHash(a.provided)}</code>). Ketidakcocokan tercatat.`;
    case "TransferInitiated":
      return `${who(a.from)} menyerahkan bukti #${a.id} ke ${who(a.to)}${note}.`;
    case "TransferAccepted":
      return `${who(a.to)} menerima bukti #${a.id} dari ${who(a.from)}.`;
    case "TransferRejected":
      return `${who(a.by)} menolak bukti #${a.id} dari ${who(a.from)}${note}.`;
    case "TransferCancelled":
      return `${who(a.by)} membatalkan serah-terima bukti #${a.id}.`;
    case "EvidenceClosed":
      return `${who(a.by)} menutup bukti #${a.id}${note}.`;
    case "CaseMemberAssigned":
      return `${who(a.by)} menambahkan ${who(a.account)} ke perkara ${caseLabel(a.caseRef)}.`;
    case "CaseMemberUnassigned":
      return `${who(a.by)} mencabut ${who(a.account)} dari perkara ${caseLabel(a.caseRef)}.`;
    case "CustodyReassigned":
      return `${who(a.by)} <strong>memulihkan kustodi</strong> bukti #${a.id} dari ${who(a.from)} ke ${who(a.to)} — “${esc(a.reason)}”.`;
    case "RoleGranted":
      return `${who(a.sender)} memberi peran ${esc(state.roleNames[a.role] || shortHash(a.role))} kepada ${who(a.account)}.`;
    case "RoleRevoked":
      return `${who(a.sender)} mencabut peran ${esc(state.roleNames[a.role] || shortHash(a.role))} dari ${who(a.account)}.`;
    case "Paused":
      return `${who(a.account)} menjeda sistem.`;
    case "Unpaused":
      return `${who(a.account)} melanjutkan sistem.`;
    default:
      return null;
  }
}

// Isi log dengan aktivitas terbaru di rantai, karena pesan sesi hilang saat halaman dimuat ulang.
// Entri ditambahkan di bawah supaya tetap lebih lama daripada pesan sesi yang sudah tampil.
async function loadLogHistory() {
  const placeholder = logItem("Memuat aktivitas terbaru dari blockchain…", "", "");
  $("log").append(placeholder);
  try {
    const floor = cfg.deployBlock ?? 0;
    let to = await state.provider.getBlockNumber();
    const entries = [];
    while (to >= floor && entries.length < LOG_HISTORY_LIMIT) {
      const from = Math.max(floor, to - LOG_RANGE_BLOCKS + 1);
      const logs = await state.provider.getLogs({ address: cfg.contractAddress, fromBlock: from, toBlock: to });
      for (const entry of logs.reverse()) {
        const parsed = state.reader.interface.parseLog(entry);
        const message = parsed && describeEvent(parsed);
        if (message) {
          entries.push({
            message,
            kind: parsed.name === "DiscrepancyRecorded" || parsed.name === "CustodyReassigned" ? "warn" : "",
            blockNumber: entry.blockNumber,
            hash: entry.transactionHash,
          });
        }
      }
      to = from - 1;
    }
    const recent = entries.slice(0, LOG_HISTORY_LIMIT);
    const numbers = [...new Set(recent.map((e) => e.blockNumber))];
    const blocks = await Promise.all(numbers.map((n) => state.provider.getBlock(n)));
    const timeOf = new Map(blocks.map((b) => [b.number, b.timestamp]));
    placeholder.remove();
    for (const e of recent) {
      const detail = ` <span class="hint">blok ${e.blockNumber} · <code>${short(e.hash)}</code></span>`;
      $("log").append(logItem(e.message + detail, e.kind, formatTime(timeOf.get(e.blockNumber))));
    }
    if (recent.length === 0) $("log").append(logItem("Belum ada aktivitas tercatat di blockchain.", "", ""));
  } catch (err) {
    placeholder.remove();
    $("log").append(logItem(`✖ Gagal memuat riwayat aktivitas: ${explainError(err)}`, "err", ""));
  }
}

// ---------------------------------------------------------------------------
// Admin
// ---------------------------------------------------------------------------

async function adminAction(description, call, successText) {
  const result = await sendTx(description, call);
  const box = $("admin-result");
  box.className = `admin-result ${result.ok ? "ok" : "err"}`;
  box.innerHTML = result.ok
    ? `✔ ${successText} (blok ${result.blockNumber} · tx <code>${short(result.receipt.hash)}</code>).`
    : `✖ ${result.message}`;
  box.hidden = false;
  return result;
}

function fillSelect(select, options) {
  const previous = select.value;
  const signature = JSON.stringify(options);
  if (select.dataset.sig === signature) return;
  select.dataset.sig = signature;
  select.innerHTML = "";
  for (const opt of options) {
    const o = document.createElement("option");
    o.value = opt.value;
    o.textContent = opt.label;
    select.append(o);
  }
  if (options.some((o) => o.value === previous)) select.value = previous;
}

function renderAdminPanel() {
  const publicMode = Boolean(cfg.publicMode) || !cfg.accounts.some((a) => a.key === "admin" && a.privateKey);
  $("admin-public-note").hidden = !publicMode;
  for (const b of document.querySelectorAll(".admin-btn")) {
    b.disabled = publicMode;
    b.title = publicMode ? "Mode publik: aksi Admin hanya lewat scripts/admin.sh" : "";
  }
  const accounts = cfg.accounts.filter((a) => a.key !== "admin").map(accountOption);
  for (const sel of document.querySelectorAll(".account-select")) fillSelect(sel, accounts);
  fillSelect($("role-form-role"), ROLE_DEFS.filter((d) => d.name !== "DEFAULT_ADMIN_ROLE")
    .map((d) => ({ value: d.name, label: d.label })));
  fillSelect($("reassign-id"), state.evidence.filter((e) => e.status !== S_CLOSED).map((e) => ({
    value: String(e.id),
    label: `#${e.id} · ${labelOf(e.holder)} · ${STATUS[Number(e.status)]}`,
  })));
  const roleAccount = $("role-form").account.value;
  const live = roleAccount ? rolesOf(roleAccount) : [];
  $("role-form-current").textContent = roleAccount ? `Peran saat ini: ${live.length ? live.join(", ") : "tidak ada"}` : "";
}

function setupAdminForms() {
  $("pause").addEventListener("click", () => adminAction("menjeda sistem", (c, o) => c.pause(o), "Sistem berhasil dijeda"));
  $("unpause").addEventListener("click", () => adminAction("melanjutkan sistem", (c, o) => c.unpause(o), "Sistem aktif kembali"));

  const roleForm = $("role-form");
  roleForm.account.addEventListener("change", renderAdminPanel);
  roleForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const grant = !event.submitter || event.submitter.value !== "revoke";
    const def = ROLE_DEFS.find((d) => d.name === roleForm.roleName.value);
    const account = roleForm.account.value;
    const hash = state.roleHashes[def.name];
    adminAction(
      `${grant ? "memberi" : "mencabut"} peran ${def.label} ${grant ? "kepada" : "dari"} ${labelOf(account)}`,
      (c, o) => (grant ? c.grantRole(hash, account, o) : c.revokeRole(hash, account, o)),
      `Peran ${def.label} ${grant ? "diberikan kepada" : "dicabut dari"} ${esc(labelOf(account))}`,
    );
  });

  const caseForm = $("case-form");
  caseForm.caseNumber.addEventListener("input", () => {
    const value = caseForm.caseNumber.value.trim();
    $("case-form-ref").textContent = value ? caseRefOf(value) : "–";
  });
  caseForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const assign = !event.submitter || event.submitter.value !== "unassign";
    const caseNumber = normalizeCaseNumber(caseForm.caseNumber.value);
    if (!caseNumber) return;
    const caseRef = caseRefOf(caseNumber);
    const account = caseForm.account.value;
    saveLocalCase(caseNumber);
    adminAction(
      `${assign ? "menambahkan" : "mencabut"} ${labelOf(account)} ${assign ? "ke" : "dari"} perkara ${caseNumber}`,
      (c, o) => (assign ? c.assignToCase(caseRef, account, o) : c.unassignFromCase(caseRef, account, o)),
      `${esc(labelOf(account))} ${assign ? "ditambahkan ke" : "dicabut dari"} perkara ${esc(caseNumber)}`,
    );
  });

  const reassignForm = $("reassign-form");
  reassignForm.addEventListener("submit", (event) => {
    event.preventDefault();
    const id = Number(reassignForm.evidenceId.value);
    const to = reassignForm.to.value;
    const reason = reassignForm.reason.value.trim();
    if (!id) {
      log("✖ Belum ada bukti aktif yang bisa dipulihkan.", "err");
      return;
    }
    adminAction(
      `memulihkan kustodi bukti #${id} ke ${labelOf(to)}`,
      (c, o) => c.reassignCustody(id, to, reason, o),
      `Kustodi bukti #${id} dipulihkan ke ${esc(labelOf(to))}`,
    ).then((r) => { if (r.ok) reassignForm.reason.value = ""; });
  });

  $("member-add").addEventListener("submit", async (event) => {
    event.preventDefault();
    const e = state.evidence.find((x) => x.id === state.selectedId);
    const account = $("member-add-select").value;
    if (!e || !account) return;
    await sendTx(
      `menambahkan ${labelOf(account)} ke perkara bukti #${e.id}`,
      (c, o) => c.assignToCase(e.caseRef, account, o),
    );
  });
}

// ---------------------------------------------------------------------------
// Berkas contoh untuk demo
// ---------------------------------------------------------------------------

function download(name, text) {
  const url = URL.createObjectURL(new Blob([text], { type: "text/plain" }));
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  setTimeout(() => URL.revokeObjectURL(url), 1000);
}

function makeSample() {
  const id = Math.random().toString(36).slice(2, 8).toUpperCase();
  const now = new Date().toLocaleString("id-ID");
  const text = [
    "BERITA ACARA PENYITAAN BUKTI DIGITAL (CONTOH SIMULASI)",
    `Nomor bukti   : BD-${id}`,
    `Waktu         : ${now}`,
    "Barang bukti  : 1 (satu) unit laptop, nomor seri SN-4471-0923",
    "Saldo transfer: Rp 25.000.000",
    "Petugas       : Penyidik (simulasi)",
  ].join("\n") + "\n";
  return { id, text, tampered: text.replace("Rp 25.000.000", "Rp 95.000.000") };
}

// ---------------------------------------------------------------------------
// Inisialisasi
// ---------------------------------------------------------------------------

async function init() {
  if (!window.ethers) {
    showFatal("Pustaka ethers.js gagal dimuat (frontend/vendor/ethers.umd.min.js).");
    return;
  }
  if (!cfg) {
    showFatal("Berkas <code>config.js</code> belum ada. Jalankan <code>scripts/deploy.sh anvil</code> atau <code>scripts/deploy.sh besu</code> terlebih dahulu.");
    return;
  }

  state.provider = new ethers.JsonRpcProvider(cfg.rpcUrl, cfg.chainId, { staticNetwork: true });
  state.provider.pollingInterval = 1000;
  state.reader = new ethers.Contract(cfg.contractAddress, cfg.abi, state.provider);
  // Mode publik: akun Admin tidak punya privateKey, jadi tidak ada wallet untuknya.
  for (const acc of cfg.accounts) {
    if (acc.privateKey) state.wallets[acc.key] = new ethers.Wallet(acc.privateKey, state.provider);
  }
  for (const d of ROLE_DEFS) {
    const hash = d.name === "DEFAULT_ADMIN_ROLE" ? ethers.ZeroHash : ethers.id(d.name);
    state.roleHashes[d.name] = hash;
    state.roleNames[hash] = d.label;
  }

  $("net-badge").textContent = `${cfg.network === "besu" ? "Besu QBFT" : "Anvil"} · chain ${cfg.chainId}`;
  // Info top bar mengikuti jaringan yang sebenarnya terhubung.
  if (cfg.network !== "besu") {
    $("topbar-network").textContent = "Jaringan Anvil (pengembangan)";
    $("topbar-validators").textContent = "1 Node lokal";
    $("topbar-blocktime").textContent = "Blok instan";
  }
  $("role-select").addEventListener("change", (event) => setRole(event.target.value));

  try {
    const code = await state.provider.getCode(cfg.contractAddress);
    if (code === "0x") {
      showFatal(`Kontrak tidak ditemukan di <code>${esc(cfg.contractAddress)}</code>. Jaringan mungkin di-reset; jalankan ulang <code>scripts/deploy.sh ${esc(cfg.network)}</code>.`);
      return;
    }
    // Kontrak lama (sebelum RBAC per instansi) tidak punya COURT_ROLE: minta deploy ulang.
    try {
      await state.reader.COURT_ROLE();
    } catch {
      showFatal(`Kontrak di <code>${esc(cfg.contractAddress)}</code> adalah versi lama (tanpa peran Jaksa/Pengadilan). Jalankan ulang <code>scripts/deploy.sh ${esc(cfg.network)}</code>.`);
      return;
    }
  } catch (err) {
    showFatal(`Tidak bisa terhubung ke ${esc(cfg.rpcUrl)}. Pastikan ${cfg.network === "besu" ? "<code>besu-network/start.sh</code>" : "<code>anvil</code>"} sudah berjalan, lalu muat ulang halaman.<br><small>${explainError(err)}</small>`);
    return;
  }

  setupAdminForms();
  renderRoles();
  await updateBlock();
  await refresh();
  setInterval(updateBlock, 2000);
  setInterval(() => { if (!state.busy) refresh(); }, 6000);

  $("refresh").addEventListener("click", refresh);
  $("detail-close").addEventListener("click", () => {
    state.selectedId = null;
    $("detail").hidden = true;
    renderEvidence();
  });
  $("print-report").addEventListener("click", printReport);

  const regForm = $("register-form");
  regForm.caseNumber.addEventListener("input", () => {
    const value = regForm.caseNumber.value.trim();
    $("register-caseref").textContent = value ? caseRefOf(value) : "–";
  });
  regForm.file.addEventListener("change", async () => {
    $("register-hash").textContent = regForm.file.files[0] ? await sha256File(regForm.file.files[0]) : "–";
  });
  regForm.addEventListener("submit", async (event) => {
    event.preventDefault();
    let hash;
    try {
      hash = await sha256File(regForm.file.files[0]);
    } catch (err) {
      log(`✖ ${esc(err.message)}`, "err");
      return;
    }
    // Hanya hash yang dikirim ke rantai; teks asli disimpan di browser ini setelah berhasil.
    const caseNumber = normalizeCaseNumber(regForm.caseNumber.value);
    const description = regForm.description.value.trim();
    const caseRef = caseRefOf(caseNumber);
    const metadataHash = metadataHashOf(description);
    const result = await sendTx(
      `mendaftarkan bukti perkara ${caseNumber}`,
      (c, o) => c.registerEvidence(caseRef, metadataHash, hash, o),
    );
    if (result.ok) {
      saveLocalCase(caseNumber);
      if (findEvent(result.receipt, "CaseMemberAssigned")) {
        log(`Perkara ${esc(caseNumber)} baru: <strong>${esc(currentAccount().label)}</strong> otomatis menjadi anggota pertama. ` +
          "Tambahkan Gudang Bukti, Lab Forensik, dan Jaksa lewat detail bukti (tombol <strong>Riwayat</strong>).", "ok");
      }
      const saved = saveLocalMeta(hash, { caseNumber, description });
      log(saved
        ? `Di blockchain hanya tercatat ref. perkara <code>${shortHash(caseRef)}</code>. Teks nomor perkara dan deskripsi tersimpan lokal di browser ini.`
        : `Di blockchain hanya tercatat ref. perkara <code>${shortHash(caseRef)}</code>. Browser ini tidak mengizinkan penyimpanan lokal, jadi teks asli tidak disimpan.`);
      renderEvidence();
      regForm.reset();
      $("register-hash").textContent = "–";
      $("register-caseref").textContent = "–";
    }
  });

  $("verify-file").addEventListener("change", async (event) => {
    const file = event.target.files[0];
    const out = $("verify-result");
    if (!file || !state.selectedId) return;
    try {
      const hash = await sha256File(file);
      const ok = await state.reader.verifyIntegrity(state.selectedId, hash);
      out.innerHTML = ok
        ? `<span class="badge badge-ok">COCOK</span> Berkas sama persis dengan yang terdaftar.`
        : `<span class="badge badge-err">TIDAK COCOK</span> Berkas berbeda dari yang terdaftar (hash <code>${short(hash)}</code>).`;
    } catch (err) {
      out.innerHTML = explainError(err);
    }
    event.target.value = "";
  });

  $("case-check").addEventListener("submit", (event) => {
    event.preventDefault();
    const out = $("case-check-result");
    const e = state.evidence.find((x) => x.id === state.selectedId);
    const input = $("case-check-input").value;
    if (!e || !input.trim()) {
      out.innerHTML = "";
      return;
    }
    const normalized = normalizeCaseNumber(input);
    const ref = caseRefOf(normalized);
    out.innerHTML = ref === e.caseRef
      ? `<span class="badge badge-ok">COCOK</span> Nomor perkara <strong>${esc(normalized)}</strong> sama dengan ref. perkara on-chain bukti #${e.id}.`
      : `<span class="badge badge-err">TIDAK COCOK</span> <strong>${esc(normalized)}</strong> menghasilkan <code>${shortHash(ref)}</code>, ` +
        `sedangkan on-chain <code>${shortHash(e.caseRef)}</code>.`;
  });

  $("sample-original").addEventListener("click", () => {
    state.sample = makeSample();
    download(`bukti-${state.sample.id}.txt`, state.sample.text);
    $("sample-tampered").disabled = false;
    log(`Berkas contoh <code>bukti-${state.sample.id}.txt</code> diunduh.`);
  });
  $("sample-tampered").addEventListener("click", () => {
    if (!state.sample) return;
    download(`bukti-${state.sample.id}-DIUBAH.txt`, state.sample.tampered);
    log(`Versi yang diubah <code>bukti-${state.sample.id}-DIUBAH.txt</code> diunduh (nominal transfer diganti).`);
  });

  log(`Terhubung ke ${esc(cfg.network)} (${esc(cfg.rpcUrl)}), kontrak <code>${short(cfg.contractAddress)}</code>.`, "ok");
  loadLogHistory();
}

init();

# Catatan Deploy Ulang Deployment Publik

Untuk pengelola <https://saksi.nafhanhs.my.id>. Versi RBAC (PR #4, branch `feat/rbac-perkara`, sudah di-merge ke `main`) **mengubah ABI**, jadi kontrak harus di-deploy ulang dan `config.js` dibuat ulang. Data bukti di kontrak lama tidak ikut pindah.

Dokumen ini hanya berisi langkah. Deployment publik tidak diubah oleh siapa pun selain pengelolanya.

## Ringkasan perubahan yang memengaruhi deployment

| | Sebelumnya (PR #3, deploy 23 Nov) | Sekarang |
|---|---|---|
| Akun di frontend | Admin, Penyidik, Kustodian A, Kustodian B, Tamu | Penyidik, Kustodian A (Gudang Bukti), Kustodian B (Lab Forensik), **Jaksa**, **Pengadilan**, Admin, Tamu |
| Peran Kustodian B | `CUSTODIAN_ROLE` | `FORENSIC_ROLE` |
| Kunci Admin di `config.js` | ada | **tidak ada** jika deploy dengan `--public` |
| Aksi Admin | tombol di frontend | `scripts/admin.sh` dari terminal pengelola |
| Variabel env `Deploy.s.sol` | `INVESTIGATOR`, `CUSTODIAN_A`, `CUSTODIAN_B` | ditambah **`PROSECUTOR`** dan **`COURT`** (wajib) |

### Perubahan ABI

Ditambahkan (lama tetap ada, kecuali yang disebut berubah):

- Konstanta peran: `FORENSIC_ROLE()`, `PROSECUTOR_ROLE()`, `COURT_ROLE()`.
- Fungsi: `assignToCase(bytes32,address)`, `unassignFromCase(bytes32,address)`, `reassignCustody(uint256,address,string)`.
- View: `isCaseMember(bytes32,address)`, `caseMemberCount(bytes32)`, `activeCustodyCount(bytes32,address)`.
- Event: `CaseMemberAssigned(bytes32 indexed caseRef, address indexed account, address indexed by)`, `CaseMemberUnassigned(...)` (sama), `CustodyReassigned(uint256 indexed id, address indexed from, address indexed to, address by, string reason)`.
- Error: `NotAuthorizedToClose(address)`, `NotAuthorizedToAssign(address)`, `NotCaseMember(bytes32,address)`, `AlreadyCaseMember(bytes32,address)`, `CaseMemberHasCustody(bytes32,address)`.
- Enum `Action`: nilai baru `CustodyReassigned = 7`. Nilai 0–6 tidak berubah.

Berubah perilakunya (signature sama):

- `closeEvidence`: hanya pemegang dengan `PROSECUTOR_ROLE` atau `COURT_ROLE`.
- `registerEvidence`: pendaftar pertama sebuah perkara otomatis menjadi anggota; perkara yang sudah punya anggota menolak pendaftar non-anggota.
- `initiateTransfer`, `acceptTransfer`, `rejectTransfer`: penerima harus anggota perkara.
- `isPersonnel`: benar untuk salah satu dari lima peran instansi.

`frontend/app.js`, `index.html`, dan `style.css` juga berubah, jadi frontend harus disalin ulang bersama `config.js` baru.

## Langkah deploy ulang

Di mesin yang menjalankan node dan server deployment publik:

```bash
cd saksi-contracts
git switch main && git pull               # main sudah berisi PR #4 (RBAC) dan PR #5 (UX frontend)
git submodule update --init --recursive
forge build
forge test                                # harus lulus semua

# Jaringan harus sudah berjalan (besu-network/start.sh atau node milik deployment publik).
scripts/deploy.sh besu --public           # atau: PUBLIC=1 scripts/deploy.sh besu
```

Keluaran yang diharapkan diakhiri dengan:

```
frontend/config.js diperbarui TANPA kunci Admin. Aksi Admin: ADMIN_PRIVATE_KEY=... scripts/admin.sh
```

Periksa sebelum mempublikasikan:

```bash
grep -n "publicMode" frontend/config.js          # publicMode: true
grep -n 'key: "admin"' frontend/config.js        # baris Admin tanpa privateKey
```

Lalu salin seluruh isi `frontend/` (termasuk `config.js` baru dan `vendor/`) ke server web deployment publik, seperti saat deploy 23 Nov. Di browser, panel Admin harus menampilkan keterangan mode publik, dengan formulirnya tersembunyi di balik **Lihat formulir Admin (nonaktif di mode publik)**.

### Pembaruan frontend PR #5 (tanpa deploy ulang kontrak)

PR #5 hanya mengubah `frontend/app.js`, `index.html`, dan `style.css` (hasil aksi di dekat tombol, dialog **Tambah anggota perkara** dari **Serahkan**, kolom **Rantai kustodi**). Kontrak, ABI, dan format `config.js` tidak berubah. Jika kontrak versi RBAC sudah di-deploy dengan `--public`, cukup `git pull` lalu salin ketiga berkas itu ke server web; `config.js` yang ada tetap dipakai. Jika belum, jalankan langkah di atas, yang sudah mencakup frontend terbaru.

Catatan:

- `scripts/deploy.sh besu` memakai RPC `http://127.0.0.1:${RPC_BASE}` (dari `besu-network/ports.env`) dan kunci uji tutorial Besu untuk Admin. Jika deployment publik memakai RPC atau URL lain untuk browser pengunjung, sesuaikan `rpcUrl` di `config.js` setelah deploy, sama seperti sebelumnya.
- Akun Jaksa (`0x9965…A4dc`, kunci anvil #5) dan Pengadilan (`0x976E…0aa9`, kunci anvil #6) otomatis diberi saldo 10 ETH di Besu saat deploy.
- Kunci akun personel uji tetap ada di `config.js` agar pengunjung bisa mensimulasikan peran. Hanya kunci Admin yang dihilangkan.

## Memakai `scripts/admin.sh`

Kunci Admin dibaca dari env `ADMIN_PRIVATE_KEY` dan tidak pernah ditulis ke berkas. Alamat kontrak dan RPC dibaca dari `frontend/config.js`, atau dari env `CONTRACT` dan `RPC_URL` jika `config.js` tidak ada di mesin itu.

```bash
export ADMIN_PRIVATE_KEY=0x...        # kunci Admin deployment publik
# opsional jika config.js tidak ada di mesin ini:
# export CONTRACT=0x... RPC_URL=http://127.0.0.1:8545

scripts/admin.sh status                                   # alamat kontrak, RPC, status jeda, jumlah bukti
scripts/admin.sh pause                                    # jeda darurat
scripts/admin.sh unpause
scripts/admin.sh roles  0xAlamat                          # peran akun (baca saja)
scripts/admin.sh grant  jaksa 0xAlamat                    # peran: penyidik|gudang|lab|jaksa|pengadilan|admin
scripts/admin.sh revoke penyidik 0xAlamat
scripts/admin.sh assign   "LP/123/XI/2026" 0xAlamat       # tambah anggota perkara
scripts/admin.sh unassign "LP/123/XI/2026" 0xAlamat       # cabut anggota (ditolak jika masih memegang bukti)
scripts/admin.sh member   "LP/123/XI/2026" 0xAlamat       # cek keanggotaan dan kustodi aktif (baca saja)
scripts/admin.sh reassign 2 0xAlamatTujuan "Penyidik dimutasi"   # pulihkan kustodi bukti #2
```

Nomor perkara dinormalisasi persis seperti di frontend (spasi di ujung dibuang, huruf besar, lalu keccak256), jadi `" lp/123/xi/2026 "` dan `LP/123/XI/2026` menghasilkan `caseRef` yang sama. Setiap aksi yang berhasil mencetak nomor blok dan tx hash. Jika kontrak menolak, skrip berhenti dengan kode keluar 1 dan menampilkan nama error dari kontrak, misalnya `NotCaseMember(...)` atau `CaseMemberHasCustody(...)`.

Skrip ini sudah diuji di Besu lokal pada 30 Nov 2026 (lihat `docs/PERUBAHAN-DARI-UTS.md`, skenario 9).

# Perubahan dari UTS

Dokumen ini mencatat perbedaan antara MVP yang diuji saat UTS (tag `mvp-16nov`, commit `75e4a64`) dan versi Milestone 3. Perubahan dikerjakan dalam dua tahap:

1. **Gap 1 dan Gap 2** (ketidakcocokan hash dicatat, data perkara hanya hash): branch `fix/gap-uts`, sudah di-merge ke `main` lewat PR #3 (commit merge `9c6f869`). Deployment publik sudah di-deploy ulang dengan versi ini pada 23 Nov 2026.
2. **Gap 3 dan pemulihan kustodi** (RBAC per instansi dan per perkara, `reassignCustody`, mode deploy publik): branch `feat/rbac-perkara`, lihat bagian [Gap 3](#gap-3-rbac-per-instansi-dan-per-perkara) dan [Pemulihan kustodi](#pemulihan-kustodi).

## Ringkasan Gap 1 dan Gap 2

| | MVP (`mvp-16nov`) | Milestone 3 (PR #3, `9c6f869`) |
|---|---|---|
| Hash berkas tidak cocok saat serah-terima | `revert HashMismatch`; transaksi gagal, **tidak ada jejak** | Transaksi berhasil, event `DiscrepancyRecorded`, entri riwayat, `discrepancyCount` +1, serah-terima dibatalkan |
| Nilai kembali `acceptTransfer` | tidak ada | `bool accepted` |
| Nomor perkara on-chain | `string caseNumber` (teks biasa, di storage dan event) | `bytes32 caseRef` = keccak256(trim + huruf besar), `indexed` di event |
| Deskripsi on-chain | `string description` (teks biasa) | `bytes32 metadataHash` = keccak256(deskripsi), atau `0x0` jika kosong |
| Teks perkara | di blockchain | hanya di `localStorage` browser pendaftar |
| Jumlah uji | 52 | 58 |

## Gap 1: ketidakcocokan hash harus tercatat on-chain

**Masalah.** `acceptTransfer` dulu me-revert dengan `HashMismatch` jika hash berkas yang diserahkan penerima berbeda dari yang terdaftar. Revert membatalkan seluruh efek transaksi, termasuk event, sehingga upaya serah-terima dengan berkas yang sudah diubah tidak meninggalkan jejak apa pun di blockchain. Padahal desain UTS menuntut ketidakcocokan itu tercatat.

**Perubahan di kontrak.**
- `Action.DiscrepancyRecorded` ditambahkan di akhir enum (nilai 6), sehingga nilai aksi lama tidak bergeser.
- `event DiscrepancyRecorded(uint256 indexed id, address indexed by, bytes32 expected, bytes32 provided)`.
- `Evidence.discrepancyCount` (uint256): hanya bisa bertambah, tidak pernah dikurangi.
- `acceptTransfer(id, fileHash) returns (bool accepted)`:
  - Pemeriksaan yang tetap **revert**: `whenNotPaused`, bukti ada dan berstatus `InTransfer`, pemanggil adalah `pendingRecipient`.
  - Hash cocok: pemegang berpindah, `TransferAccepted`, kembali `true`.
  - Hash tidak cocok: `pendingRecipient = 0`, status kembali `Stored`, pemegang **tetap pengirim**, `discrepancyCount` +1, entri riwayat `DiscrepancyRecorded` (actor = penerima, counterparty = pengirim, note = hash yang diserahkan dalam hex), event `DiscrepancyRecorded`, kembali `false`.
- Error `HashMismatch` dihapus karena tidak dipakai lagi.

**Kenapa tidak menambah status baru.** Status `Disputed`/`Quarantined` sempat dipertimbangkan, tetapi akan mengubah state machine dan semua invariant yang bergantung padanya. Dengan mengembalikan bukti ke `Stored` pada pengirim, invariant lama tetap berlaku, pengirim bisa langsung menyerahkan ulang (ke penerima yang sama atau lain), dan tanda permanennya cukup dibawa oleh `discrepancyCount` serta riwayat.

**Uji baru/diubah.** Mismatch tercatat (event, riwayat, counter), pemegang tidak berpindah, pengirim bisa menyerahkan ulang dan tanda tetap ada, pengirim bisa menyerahkan ke kustodian lain, penerima tidak bisa menerima lagi tanpa serah-terima baru, bukan-penerima tetap revert `NotPendingRecipient`, fuzz semua hash salah tercatat. Invariant baru: `discrepancyCount` selalu sama dengan jumlah entri `DiscrepancyRecorded` di riwayat, dan ketidakcocokan tidak pernah memindahkan pemegang.

## Gap 2: data perkara tidak boleh teks biasa on-chain

**Masalah.** `caseNumber` dan `description` disimpan sebagai string di storage dan di event `EvidenceRegistered`. Siapa pun yang punya akses baca ke node bisa melihat nomor perkara dan deskripsi bukti.

**Perubahan di kontrak.**
- `registerEvidence(bytes32 caseRef, bytes32 metadataHash, bytes32 fileHash)`.
- `event EvidenceRegistered(uint256 indexed id, address indexed holder, bytes32 indexed caseRef, bytes32 fileHash, bytes32 metadataHash)`. `caseRef` di-index agar bukti bisa difilter per perkara; `fileHash` tidak lagi di-index karena batas tiga topik (pencarian per hash berkas tetap tersedia lewat `evidenceIdByHash`).
- Validasi: `caseRef` dan `fileHash` tidak boleh `bytes32(0)` (`EmptyField`). `metadataHash` **boleh** nol, karena deskripsi bersifat opsional sejak MVP; nol berarti "tanpa deskripsi".
- `MAX_CASE_NUMBER_LENGTH` dihapus. `MAX_TEXT_LENGTH` (256 byte) tetap dipakai untuk `note`.

**Perubahan di frontend.**
- Nomor perkara dinormalisasi (`trim()` lalu huruf besar) dan di-hash dengan keccak256 di browser; deskripsi di-hash apa adanya setelah `trim()`.
- Teks asli disimpan di `localStorage` (kunci per chainId + alamat kontrak, dibungkus try/catch) dan hanya ditampilkan jika hash-nya sama dengan yang on-chain, dengan label *tersimpan lokal di browser ini*. Browser lain melihat hash.
- Fitur **Cocokkan nomor perkara** di panel Riwayat.

## Perubahan frontend lain
- Terima serah-terima: pre-check `verifyIntegrity` hanya untuk memberi peringatan. Jika hash beda, pengguna diminta konfirmasi **Kirim & catat**; transaksi tetap dikirim. Event `DiscrepancyRecorded` dibaca dari receipt dan ditampilkan sebagai *Hash tidak cocok, tercatat di blok N*. Jika pengguna membatalkan di dialog, log menyatakan tidak ada yang tercatat.
- Badge **⚠ n× hash tidak cocok** di tabel dan detail, entri merah di riwayat, entri kuning di log aktivitas (memakai pagination `eth_getLogs` yang sudah ada).
- Akun **Tamu (tanpa peran)** ditambahkan (`OUTSIDER` di `Deploy.s.sol`, hanya diberi saldo) untuk mendemokan penolakan akses. Akun ini tidak muncul sebagai pilihan penerima.
- Log transaksi sukses kini menyertakan tx hash.

## Verifikasi (23 Nov 2026)

| Pemeriksaan | Hasil |
|---|---|
| `forge build` | sukses (solc 0.8.28) |
| `forge test` | **58/58 lulus** (sebelumnya 52/52 di `mvp-16nov`) |
| `forge coverage` | `src/SaksiRegistry.sol`: 100% baris (93/93), statement (98/98), cabang (12/12), fungsi (20/20) |
| `slither . --filter-paths "lib\|test"` | **0 temuan** (13 kontrak, 102 detektor). Tanpa filter ada 45 temuan, semuanya di `lib/openzeppelin-contracts` (antara lain `Strings`/`Bytes`/`Math` yang kini ikut ter-import) |

### Hasil uji end-to-end

Bagian ini adalah hasil E2E PR #3 (23 Nov 2026). Hasil E2E RBAC ada di [bagian akhir dokumen](#hasil-uji-end-to-end-rbac-30-nov-2026).

Besu QBFT lokal (4 validator, chainId 1337), kontrak `0x3484b20600854091c166c062facad700123f5f71` (deploy di blok 5305, tx `0x5b3a522c54d798b0de9ce0ca513422260a99fa545bf5c2ce4e4bb9f95dc71322`), lewat frontend di `http://localhost:5180`.

| # | Skenario | Hasil | Blok | Tx hash |
|---|---|---|---|---|
| 1 | Penyidik mendaftarkan bukti #1 (` lp/123/xi/2026 `, dinormalisasi jadi `LP/123/XI/2026`) | ✅ On-chain hanya `caseRef 0x26ea…9e02`; teks tampil dengan label lokal | 5330 | `0xa342b9ec5a7c6ae78cd86fdebfac4cdf510df6689b38e9597eeed483d673d9c7` |
| 2 | Penyidik → Kustodian A | ✅ Status Dalam serah-terima | 5342 | `0xdb872074789e29be28339939be7c05295f22e59f09a954abdae6a81922659fe7` |
| 3 | Kustodian A menerima dengan **berkas diubah** | ✅ Dialog konfirmasi → transaksi sukses, *Hash tidak cocok, tercatat di blok 5356*; pemegang tetap Penyidik; badge 1× | 5356 | `0x8ac2a87213983eefaf4b6c3eace4fa14154b0e4e8cfc192de60b9f93a38038f7` |
| 4 | Penyidik menyerahkan ulang ke Kustodian A | ✅ | 5367 | `0x194eff3f0ca707c89dc28028ad6230026179d79e057136fe4450a7bd4a4ceef2` |
| 5 | Kustodian A menerima dengan **berkas asli** | ✅ Pemegang Kustodian A; `discrepancyCount` tetap 1 | 5373 | `0x72803b7a5ee3d408fc68c42c38488d5d47afa84e96032e88b7db998fdb147d5e` |
| 6 | Tamu (tanpa peran) mendaftarkan bukti | ✅ Ditolak *tidak memiliki peran Penyidik*; nonce akun tetap 0 | – | – (tidak ada transaksi) |
| 7 | Cocokkan nomor perkara `lp/123/xi/2026 ` / `LP/124/XI/2026` | ✅ COCOK / TIDAK COCOK | – | – (hanya baca) |
| 8 | Browser tanpa data lokal (localStorage dikosongkan, muat ulang) | ✅ Perkara dan deskripsi tampil sebagai hash; log aktivitas dari event memuat entri ketidakcocokan | – | – |
| 9 | Tampilan 375px | ✅ Tanpa scroll horizontal | – | – |

Status akhir bukti #1 dari `getEvidence(1)`: pemegang Kustodian A, status Disimpan, `pendingRecipient` nol, `discrepancyCount = 1`.

## Keterbatasan yang tersisa

- **`caseRef` tanpa salt bisa ditebak.** Format nomor perkara terpola, jadi ruang kemungkinannya kecil dan hash bisa dibalik dengan mencoba semua kombinasi. Perbaikan yang mungkin: salt/HMAC per perkara yang disimpan di luar rantai, dengan konsekuensi pencocokan butuh salt tersebut.
- **`note` masih teks biasa** di storage dan event (serah-terima, penolakan, penutupan).
- **Teks asli hanya di satu browser** (`localStorage`); hilang jika data browser dihapus. Belum ada penyimpanan off-chain bersama.
- **Ketidakcocokan bisa dipicu sengaja** oleh calon penerima. `discrepancyCount` menandai adanya upaya dengan berkas berbeda, bukan menentukan siapa yang mengubah berkas.
- **Tidak kompatibel dengan deployment lama.** ABI berubah (`registerEvidence`, `getEvidence`, event), sehingga kontrak harus di-deploy ulang dan data uji lama tidak ikut pindah.

## Gap 3: RBAC per instansi dan per perkara

**Masalah.** Dosen menegaskan sistem harus punya RBAC karena kepentingan tiap pihak berbeda. Versi PR #3 hanya punya Admin, Penyidik, dan Kustodian: Gudang Bukti dan Lab Forensik berbagi `CUSTODIAN_ROLE`, Jaksa dan Pengadilan tidak ada, siapa pun yang punya peran boleh menutup bukti, dan bukti bisa diserahkan ke personel mana saja walaupun tidak menangani perkaranya.

| | PR #3 (`9c6f869`) | `feat/rbac-perkara` |
|---|---|---|
| Peran instansi | `INVESTIGATOR_ROLE`, `CUSTODIAN_ROLE` (Gudang + Lab) | `INVESTIGATOR_ROLE`, `CUSTODIAN_ROLE` (khusus Gudang), `FORENSIC_ROLE` (Lab), `PROSECUTOR_ROLE` (Jaksa), `COURT_ROLE` (Pengadilan) |
| `isPersonnel` | Penyidik atau Kustodian | salah satu dari lima peran instansi |
| Siapa boleh `closeEvidence` | pemegang mana pun | pemegang yang berperan Jaksa atau Pengadilan (`NotAuthorizedToClose`) |
| Penerima serah-terima | personel mana pun | personel yang menjadi **anggota perkara** bukti itu (`NotCaseMember`) |
| Penugasan perkara | tidak ada | `isCaseMember`, `caseMemberCount`, `assignToCase`, `unassignFromCase`, auto-assign pendaftar pertama |
| Bukti macet jika peran pemegang dicabut | ya, permanen | dipulihkan Admin lewat `reassignCustody` |
| Nilai `Action` | 0–6 | 0–7 (`CustodyReassigned` = 7, di akhir enum) |
| Aksi Admin di deployment publik | kunci Admin ada di `config.js` | `deploy.sh --public` tanpa kunci Admin; aksi lewat `scripts/admin.sh` |
| Jumlah uji (unit + fuzz + invariant per properti + asap) | 52 + 5 + 5 = 62 (forge: 58) | 96 + 7 + 5 = **108** (forge: 102) |

**Perubahan di kontrak.**
- Peran baru `FORENSIC_ROLE`, `PROSECUTOR_ROLE`, `COURT_ROLE`. `CUSTODIAN_ROLE` tidak diganti namanya agar ABI lama (`CUSTODIAN_ROLE()`) tetap ada.
- `closeEvidence` memeriksa urutan: status `Stored` → pemanggil pemegang dan personel → peran Jaksa/Pengadilan → panjang catatan.
- `mapping(bytes32 caseRef => mapping(address => bool)) public isCaseMember` dan `mapping(bytes32 => uint256) public caseMemberCount`.
- `assignToCase(caseRef, account)`: Admin, atau Penyidik yang sudah anggota perkara itu. `account` harus personel (`NotPersonnel`), belum anggota (`AlreadyCaseMember`), `caseRef` bukan nol (`EmptyField`). Pemanggil yang bukan Admin dan bukan Penyidik mendapat `NotAuthorizedToAssign`; Penyidik non-anggota mendapat `NotCaseMember`. Event `CaseMemberAssigned(caseRef, account, by)`.
- `unassignFromCase(caseRef, account)`: hanya Admin. Ditolak dengan `CaseMemberHasCustody` jika akun masih memegang bukti perkara itu yang belum ditutup atau sedang menjadi `pendingRecipient`. Event `CaseMemberUnassigned`.
- `mapping(bytes32 => mapping(address => uint256)) public activeCustodyCount`: jumlah bukti perkara yang belum ditutup dan dipegang akun, ditambah serah-terima perkara itu yang menunggu konfirmasi akun. Counter ini diperbarui di setiap jalur (daftar, mulai, terima, hash tidak cocok, tolak, batal, tutup, pulihkan) sehingga `unassignFromCase` cukup memeriksa satu nilai, tanpa loop.
- `registerEvidence`: jika `caseMemberCount[caseRef] == 0`, pendaftar otomatis menjadi anggota pertama (event `CaseMemberAssigned`, `by` = pendaftar). Jika sudah ada anggota, pendaftar harus anggota.
- `initiateTransfer`: penerima harus anggota perkara. `acceptTransfer` dan `rejectTransfer`: penerima harus masih anggota; pengecekan ini **revert**, tidak dicatat sebagai ketidakcocokan.
- Semua fungsi baru yang mengubah state memakai `whenNotPaused`.

**Alasan desain.**
- **Tanpa matriks transisi antar-peran.** Aturan alur (misalnya Gudang → Lab → Jaksa) tidak dikodekan sebagai matriks. Batasan yang ditegakkan cukup tiga: siapa boleh mendaftar (Penyidik), siapa boleh menutup (Jaksa/Pengadilan), dan bukti hanya beredar di antara anggota perkaranya. Ini sesuai arahan "tidak terlalu kompleks" dan tetap memisahkan kepentingan tiap instansi.
- **Penugasan per perkara, bukan per bukti.** Satu perkara biasanya punya banyak bukti dengan pihak yang sama, jadi penugasan sekali per perkara lebih sederhana untuk pengguna dan lebih murah di gas.
- **Auto-assign pendaftar pertama.** Tanpa ini, setiap perkara baru membutuhkan Admin. Dengan auto-assign, Penyidik yang membuka perkara langsung bisa menambah Gudang, Lab, dan Jaksa sendiri.
- **Counter, bukan loop.** `activeCustodyCount` membuat `unassignFromCase` O(1). Konsistensinya dijaga oleh invariant `invariant_CaseCountersMatchState` yang menghitung ulang dari data bukti.
- **Pengecekan anggota di `acceptTransfer`/`rejectTransfer` adalah lapisan pengaman.** Karena `unassignFromCase` sudah menolak calon penerima, keadaan "penerima bukan anggota" tidak bisa dicapai lewat fungsi kontrak. Pengecekan tetap ada agar aturan "bukti hanya beredar di antara anggota" tidak bergantung pada satu tempat; ujinya membuat keadaan itu langsung lewat storage (`stdstore`).

**Perubahan di frontend.**
- Menu peran: Penyidik, Kustodian A (Gudang Bukti), Kustodian B (Lab Forensik), Jaksa, Pengadilan, Admin, Tamu. Badge peran dibaca on-chain setiap refresh, sehingga peran yang dicabut tampil "dicabut".
- Daftar penerima serah-terima hanya berisi anggota perkara bukti itu (dicek `isCaseMember` langsung ke kontrak).
- Detail bukti menampilkan anggota perkara dari event `CaseMemberAssigned/Unassigned` (pagination `eth_getLogs`, dicek ulang ke `isCaseMember`), plus formulir **Tambah ke perkara** untuk Penyidik anggota atau Admin.
- Tombol **Tutup bukti** hanya aktif untuk Jaksa/Pengadilan yang memegang bukti.
- Panel Admin: beri/cabut peran, tambah/cabut anggota perkara (nomor perkara dinormalisasi trim + huruf besar lalu keccak256, sama seperti saat pendaftaran), dan pulihkan kustodi dengan alasan wajib.
- Pesan Bahasa Indonesia untuk `NotAuthorizedToClose`, `NotAuthorizedToAssign`, `NotCaseMember`, `AlreadyCaseMember`, `CaseMemberHasCustody`, dan `NotPersonnel` dengan nama akun.
- **Cetak laporan kustodi**: tampilan siap cetak (`@media print`) berisi id, caseRef, hash berkas, status, `discrepancyCount`, dan seluruh riwayat dengan nomor blok, waktu, dan tx hash.

## Pemulihan kustodi

**Masalah.** Jika peran pemegang bukti dicabut (misalnya Penyidik dimutasi), pemegang itu tidak bisa lagi menyerahkan atau menutup bukti (`NotPersonnel`), dan tidak ada pihak lain yang bisa memindahkannya. Bukti macet permanen.

**Perubahan di kontrak.** `reassignCustody(uint256 id, address to, string reason)`, hanya Admin, `whenNotPaused`:
- Status harus `Stored` atau `InTransfer` (`InvalidStatus` untuk `Closed`). Jika `InTransfer`, serah-terima tertunda dibatalkan (`pendingRecipient = 0`).
- `to` harus personel dan bukan pemegang saat ini (`InvalidRecipient`), serta anggota perkara (`NotCaseMember`).
- `reason` wajib (`EmptyField`) dan maksimal `MAX_TEXT_LENGTH` (`FieldTooLong`).
- Pemegang pindah ke `to`, status `Stored`. Riwayat: `Action.CustodyReassigned` (nilai 7), actor = Admin, counterparty = pemegang lama, note = alasan. Event `CustodyReassigned(id, from, to, by, reason)`.

**Alasan desain.** Pemulihan tidak membutuhkan persetujuan pemegang lama, karena kasus yang ditangani justru saat pemegang tidak tersedia atau tidak berwenang lagi. Sebagai gantinya, alasan wajib dan seluruh pemulihan tercatat sebagai entri tersendiri (kuning di frontend) yang tidak bisa dihapus. Entri `TransferCancelled` terpisah tidak ditambahkan saat membatalkan serah-terima tertunda, agar satu aksi Admin = satu entri riwayat = satu event.

## Uji baru (Gap 3 dan pemulihan kustodi)

| Kelompok | Uji |
|---|---|
| Peran instansi | peran baru berbeda dan bernama benar; `isPersonnel` untuk setiap peran (beri lalu cabut); peran baru dan Admin tidak bisa mendaftar |
| `closeEvidence` | ditolak untuk Penyidik, Gudang, Lab; berhasil untuk Jaksa dan Pengadilan; Jaksa non-pemegang ditolak `NotHolder`; penutupan melepas `activeCustodyCount` |
| Pendaftaran | auto-assign pendaftar pertama (event + counter); bukti kedua tidak menambah anggota; pendaftar non-anggota pada perkara yang sudah punya anggota ditolak; perkara yang anggotanya dibuat Admin juga menolak non-anggota |
| `assignToCase` | oleh Admin; oleh Penyidik anggota (anggota baru bisa langsung menerima); Penyidik non-anggota; anggota non-Penyidik dan Tamu; Penyidik yang perannya dicabut; akun non-personel; sudah anggota; `caseRef` nol; saat dijeda |
| `unassignFromCase` | oleh Admin (lalu tidak bisa dikirimi bukti); pemegang ditolak; calon penerima ditolak lalu boleh setelah penolakan; non-anggota; non-Admin; saat dijeda; `activeCustodyCount` di semua jalur |
| Serah-terima | penerima non-anggota ditolak; accept/reject (cocok dan tidak cocok) oleh penerima yang bukan lagi anggota ditolak tanpa mencatat discrepancy |
| `reassignCustody` | dari `Stored`; dari `InTransfer` (calon penerima lama tidak bisa menerima); ke calon penerima; pemegang yang perannya dicabut dipulihkan lalu alur berlanjut sampai ditutup Jaksa; revert non-Admin, dijeda, bukti tidak ada, `Closed`, ke pemegang sendiri, ke non-personel/Admin, ke non-anggota, alasan kosong, alasan terlalu panjang |
| Fuzz | `testFuzz_AssignThenUnassign` (perkara, akun, peran acak); `testFuzz_RevertWhen_NonMemberIsRecipient`; `testFuzz_ReassignReasonLength` (panjang 0–400, dari `Stored`/`InTransfer`) |
| Invariant | `invariant_CustodyStaysWithinCaseMembers`: pemegang setiap bukti yang belum `Closed` dan `pendingRecipient` (jika ada) selalu anggota perkaranya. `invariant_CaseCountersMatchState`: `activeCustodyCount` dan `caseMemberCount` sama dengan hitungan ulang. Handler kini juga menjalankan `assign`, `unassign`, `reassign`, dan `toggleRole` (cabut/beri ulang peran aktor) di dua perkara |

**Uji lama yang berubah makna.** Tidak ada skenario lama yang dihapus. Yang disesuaikan:
- `setUp`: Kustodian B kini `FORENSIC_ROLE`; ditambah Jaksa, Pengadilan, Penyidik kedua, dan Gudang kedua; lima pihak pertama ditugaskan ke `CASE_REF`.
- `test_Close_IsFinal` dan `test_RevertWhen_CloseNoteTooLong`: bukti diserahkan dulu ke Jaksa, karena Penyidik tidak lagi boleh menutup.
- `test_FullChainOfCustody`: Lab tidak lagi menutup sendiri; kini Lab ditolak (`NotAuthorizedToClose`), lalu Lab → Jaksa dan Jaksa menutup. Riwayat bertambah dari 10 menjadi 12 entri.
- Handler invariant: `close` kini hanya berhasil untuk Jaksa/Pengadilan (aktor baru), dan `register` memakai dua perkara.

## Hasil uji end-to-end RBAC (30 Nov 2026)

Besu QBFT lokal (4 validator, chainId 1337), kontrak `0xa9ecbe3f9600f9bf3ec88a428387316714ac95a0` (deploy di blok 7146, tx `0xcd39bca5c67ccb9b77d5956edf54506d82ecf97e3a967734390ee3c1add5c051`), lewat frontend di `http://localhost:5180` yang dijalankan otomatis dengan Playwright (Microsoft Edge, headless). Perkara uji `LP/635/XI/2026`. Penolakan terjadi saat estimasi gas, sehingga tidak ada transaksi yang masuk blok; kolom blok berisi blok terakhir saat percobaan.

| # | Skenario | Hasil | Blok | Tx hash |
|---|---|---|---|---|
| 1 | Penyidik mendaftarkan bukti #1 perkara baru | ✅ Penyidik otomatis anggota (`isCaseMember = true`), log *otomatis menjadi anggota pertama* | 7195 | `0x4bd78d8918d8b46ae29b223aba02d75768539ec7cae16e22092b5022930cb593` |
| 2 | Serah-terima ke Gudang (belum anggota) | ✅ Ditolak. UI: dialog tidak terbuka, *Belum ada anggota lain di perkara LP/635/XI/2026*. Kontrak: *Kustodian A (Gudang Bukti) bukan anggota perkara* (`NotCaseMember`) | 7195 | – |
| 3 | Penyidik menambahkan Gudang, Lab, Jaksa dari detail bukti | ✅ Daftar anggota: Penyidik, Gudang Bukti, Lab Forensik, Jaksa | 7197, 7198, 7199 | `0x321845947b9eaa6dbdd56c2378e1a4eb62a91717a4f6436a9bade3c24b042eea`, `0xbd2f1dff299d6cb57f27fbfcf879af8b96edb2f62df7633dbaf467aa9a770426`, `0xd2762ed5ae874e71035130a87684de7826beb1bf3205d6c31e7b7e33195ed39b` |
| 4a | Penyidik → Gudang (mulai, terima berkas asli) | ✅ Daftar penerima hanya Gudang, Lab, Jaksa | 7200, 7201 | `0x83cc965aa15c1a657aaa5d75fe75da366302d2afc9c6b95d5a8cea7a9ae4444d`, `0xd26cc261146baf980d92660cf61f67957227dd9590eaae6033fc9ec95b0ceb28` |
| 4b | Gudang → Lab, Lab menerima **berkas diubah** | ✅ Hash tidak cocok tercatat, `discrepancyCount = 1`, pemegang tetap Gudang | 7202, 7203 | `0xa02bda3eb18b5ab3e4784867462240abf07659be132d2cc601c7e307558da0c7`, `0x7bde44fcc0e5890a71911c26881385f774a20251c2386211d57e3ebd8a62a8c3` |
| 4c | Gudang → Lab lagi, Lab menerima berkas asli | ✅ Pemegang Lab | 7204, 7205 | `0x51604e99a4f9760d7c2671901ef3ae00a8551c6b93c56a6a21d33dcfa98eff03`, `0x2133e4ff34f9b5514fbca79d9011793db2e37706e8b95776fe75fc21639bef00` |
| 5 | Lab mencoba menutup bukti | ✅ Ditolak. Tombol *Tutup bukti* nonaktif; kontrak: *hanya Jaksa atau Pengadilan yang memegang bukti yang boleh menutupnya* (`NotAuthorizedToClose`) | 7205 | – |
| 6 | Lab → Jaksa (mulai, terima), Jaksa menutup | ✅ Status akhir Ditutup | 7206, 7207, 7208 | `0x7ae684615a61ab842bbaaaed2710cea68ae4b238d72c886a4a4b5d20d7cc34bb`, `0xb8b03f27448e824673a19e3d3f9df2efab4261a448f80df5ab1d7e5edc44c302`, `0x80352eaa5f2303ec85190b7d4107a17509637bcc8e4d9c171d4e2a94e52aa20e` |
| 7a | Penyidik mendaftarkan bukti #2 (perkara sama) | ✅ | 7209 | `0x9a7f76db311d8b3396bcf0f0d16c34252e59c5d2cc4ab51d2df97663c36e865d` |
| 7b | Admin mencabut `INVESTIGATOR_ROLE` Penyidik (pemegang bukti #2) | ✅ Penyidik lalu ditolak menyerahkan: *bukan personel aktif* (`NotPersonnel`) | 7210 | `0xa90a7fec48f9e4bf15dbf3f6476eedf6ab450091d89fe3d2579596b833b41a90` |
| 7c | Admin memulihkan kustodi bukti #2 ke Gudang, alasan *Penyidik dimutasi; peran dicabut (E2E)* | ✅ Pemegang Gudang, status Disimpan; entri kuning *Kustodi dipulihkan Admin — dari Penyidik ke Kustodian A* di riwayat | 7211 | `0xbcaa1816ab56ceadafb188960d03a85def24f27fe7b84d00cc4fb628742aa803` |
| 8 | Tamu mendaftarkan bukti | ✅ Ditolak: *tidak memiliki peran Penyidik* | 7212 | – |
| 9 | Mode `--public` (kontrak `0xbbceb59101a8399db5e1db03323be7b00feef004`, blok 7227) | ✅ `config.js` tanpa kunci Admin (`publicMode: true`, 6 `privateKey` untuk 7 akun); keterangan mode publik tampil; 7 tombol Admin nonaktif; `sendTx` sebagai Admin ditolak di browser. `scripts/admin.sh`: `pause`/`unpause` berhasil (blok 7254, 7255), `assign`/`unassign`/`grant`/`revoke` berhasil, `unassign` non-anggota ditolak `NotCaseMember` | 7227 | `0xeb30715c57ed1812e97b1c3e53abf3e4be4e3b93568abcdde2fd44df4d127f59` (deploy) |
| 10 | Laporan kustodi bukti #2 | ✅ Tabel cetak berisi 2 entri, semuanya dengan nomor blok dan tx hash | – | – (hanya baca) |
| 11 | Tampilan 375px | ✅ `scrollWidth = clientWidth = 375`, tanpa scroll horizontal | – | – |

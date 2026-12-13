# SAKSI Contracts

Smart contract untuk **SAKSI** (Sistem Audit Kustodi & Serah-Terima Integritas Bukti Digital), proyek kuliah yang mencatat serah-terima (*chain of custody*) bukti digital di blockchain *permissioned*. Setiap perpindahan bukti tercatat permanen, dan setiap upaya serah-terima dengan berkas yang sudah diubah **ikut tercatat** di blockchain.

> **Status:** Milestone 3 selesai: perbaikan gap UTS (ketidakcocokan hash dicatat on-chain, data perkara hanya berupa hash), RBAC per instansi dan per perkara, pemulihan kustodi oleh Admin, mode deploy publik, dan perbaikan UX frontend (PR #5).
>
> **Deployment publik:** <https://saksi.nafhanhs.my.id> (dikelola anggota kelompok, dipakai penguji).

## Quickstart

Kebutuhan: Linux atau WSL2 (diuji di Ubuntu 24.04), git, curl, jq, build-essential, python3-venv.

```bash
git clone --recurse-submodules https://github.com/keshamr77/TUBES-BLOCKCHAIN-ET4133.git saksi-contracts && cd saksi-contracts
git submodule update --init --recursive   # jika clone tanpa --recurse-submodules
curl -L https://foundry.paradigm.xyz | bash && foundryup
forge build && forge test      # 102 kasus menurut forge (108 uji jika invariant dihitung per properti)
besu-network/start.sh          # 4 validator QBFT (kunci validator dibuat dulu, lihat "Jaringan Besu QBFT")
scripts/deploy.sh besu         # deploy kontrak dan tulis frontend/config.js
scripts/serve-frontend.sh      # buka http://localhost:5180
```

## Cara kerja singkat

1. **Penyidik** mendaftarkan bukti. Yang disimpan di blockchain hanya **hash**: SHA-256 berkas, keccak256 nomor perkara (`caseRef`), dan keccak256 deskripsi (`metadataHash`). Pendaftar pertama sebuah perkara otomatis menjadi **anggota perkara**.
2. Penyidik anggota perkara (atau Admin) **menambahkan pihak lain** ke perkara: Gudang Bukti, Lab Forensik, Jaksa, Pengadilan. Pemegang bukti lalu **memulai serah-terima** ke anggota perkara lain; personel di luar perkara tidak bisa dipilih sebagai penerima.
3. Penerima **mengonfirmasi** dengan mengunggah berkas yang ia terima. Hash **cocok**: bukti berpindah. Hash **tidak cocok**: transaksi tetap berhasil, tetapi bukti **tidak** berpindah; ketidakcocokan dicatat di riwayat dan event `DiscrepancyRecorded`, serah-terima dibatalkan, dan `discrepancyCount` bertambah sebagai tanda permanen.
4. Setelah putusan, **Jaksa atau Pengadilan** yang memegang bukti menutupnya (`Ditutup`, final).
5. Jika pemegang dimutasi atau perannya dicabut, **Admin memulihkan kustodi** ke anggota perkara lain dengan alasan wajib. Setiap aksi tercatat di **riwayat** yang tidak bisa diedit atau dihapus.

| Peran (on-chain) | Instansi | Hak |
|---|---|---|
| `DEFAULT_ADMIN_ROLE` | Admin | Memberi/mencabut peran, menjeda sistem, menambah/mencabut anggota perkara, memulihkan kustodi |
| `INVESTIGATOR_ROLE` | Penyidik | Mendaftarkan bukti; menambah anggota ke perkara yang ia ikuti; menerima/menyerahkan bukti |
| `CUSTODIAN_ROLE` | Gudang Bukti (Kustodian A) | Menerima, menyimpan, dan menyerahkan bukti |
| `FORENSIC_ROLE` | Lab Forensik (Kustodian B) | Menerima, menganalisis, dan menyerahkan bukti |
| `PROSECUTOR_ROLE` | Jaksa | Menerima dan menyerahkan bukti; **menutup** bukti yang dipegangnya |
| `COURT_ROLE` | Pengadilan | Menerima dan menyerahkan bukti; **menutup** bukti yang dipegangnya |

Akses diperiksa dua lapis oleh smart contract: **peran instansi** (apa yang boleh dilakukan) dan **keanggotaan perkara** (bukti mana yang boleh disentuh). Nama `CUSTODIAN_ROLE` dipertahankan (kini khusus Gudang Bukti) agar ABI lama tidak berubah. Status bukti: `Disimpan → Dalam serah-terima → Disimpan … → Ditutup` (final); ketidakcocokan hash dan pemulihan kustodi tidak menambah status baru. Desain awal ada di [`docs/DESAIN-MILESTONE-2.md`](docs/DESAIN-MILESTONE-2.md), perubahannya di [`docs/PERUBAHAN-DARI-UTS.md`](docs/PERUBAHAN-DARI-UTS.md).

## Akun uji (jaringan Besu lokal)

Dibuat oleh `scripts/deploy.sh besu` dan bisa dipilih lewat menu peran di frontend. Semuanya **kunci uji publik** (anvil dan tutorial Besu); jangan pernah dipakai di jaringan sungguhan. `frontend/config.js` dibuat otomatis dan tidak di-commit.

| Peran di frontend | Alamat | Peran on-chain |
|---|---|---|
| Admin | `0xFE3B557E8Fb62b89F4916B721be55cEb828dBd73` | `DEFAULT_ADMIN_ROLE` |
| Penyidik | `0x627306090abaB3A6e1400e9345bC60c78a8BEf57` | `INVESTIGATOR_ROLE` |
| Kustodian A (Gudang Bukti) | `0xf17f52151EbEF6C7334FAD080c5704D77216b732` | `CUSTODIAN_ROLE` |
| Kustodian B (Lab Forensik) | `0x90F79bf6EB2c4f870365E785982E1f101E93b906` | `FORENSIC_ROLE` |
| Jaksa | `0x9965507D1a55bcC2695C58ba16FB37d819B0A4dc` | `PROSECUTOR_ROLE` (kunci anvil #5, diberi saldo saat deploy) |
| Pengadilan | `0x976EA74026E726554dB657fA54763abd0C3a0aa9` | `COURT_ROLE` (kunci anvil #6, diberi saldo saat deploy) |
| Tamu (tanpa peran) | `0x15d34AAf54267DB7D7c367839AAf71A00a2C6A65` | tidak ada (hanya diberi saldo) |

Penugasan perkara tidak dilakukan saat deploy: pendaftar pertama sebuah perkara otomatis menjadi anggota, lalu pihak lain ditambahkan saat menekan **Serahkan** (dialog **Tambah anggota perkara**) atau dari panel **Riwayat**. Deployment publik bisa memakai kunci lain; lihat menu peran di halamannya.

## Skenario uji

Ringkasan hasil yang diharapkan; langkah lengkap ada di [`docs/PANDUAN-DEMO.md`](docs/PANDUAN-DEMO.md). Hasil setiap aksi tampil di dekat aksinya (status di bawah formulir, atau notifikasi untuk tombol di tabel dan dialog); log transaksi tetap menyimpan riwayat lengkap. Kolom **Rantai kustodi** di tabel Daftar bukti dibaca dari riwayat on-chain: stasiun Penyidik → Gudang Bukti → Lab Forensik → Jaksa → Pengadilan, pemegang saat ini, penerima yang belum mengonfirmasi, serah-terima yang gagal karena hash tidak cocok, dan pemulihan oleh Admin. Hasil uji end-to-end terakhir (Besu lokal, 30 Nov 2026; dilakukan sebelum perbaikan UX frontend di PR #5) ada di [`docs/PERUBAHAN-DARI-UTS.md`](docs/PERUBAHAN-DARI-UTS.md#hasil-uji-end-to-end-rbac-30-nov-2026).

| # | Skenario | Hasil yang diharapkan |
|---|---|---|
| 1 | Penyidik mendaftarkan bukti | Status "Bukti #N terdaftar" di bawah formulir; Penyidik otomatis anggota perkara; on-chain hanya `caseRef`/`metadataHash` |
| 2 | Halaman dibuka di browser lain | Kolom perkara dan deskripsi menampilkan hash, bukan teks |
| 3 | Cocokkan nomor perkara (panel Riwayat) | `COCOK` jika sama (huruf besar/kecil dan spasi di ujung diabaikan), `TIDAK COCOK` jika beda |
| 4 | Penerima di luar perkara | Daftar penerima Serahkan hanya berisi anggota perkara; jika belum ada, dialog **Tambah anggota perkara** terbuka. Dipaksa lewat kontrak: revert `NotCaseMember` |
| 5 | Tambah anggota perkara | Lewat dialog Serahkan (termasuk opsi **+ Tambah anggota perkara lain…**) atau panel Riwayat: event `CaseMemberAssigned`, lalu lanjut ke dialog serah-terima. Peran yang tidak berhak mendapat penjelasan siapa yang boleh menambah anggota |
| 6 | Gudang → Lab dengan berkas diubah, "Kirim & catat" | Transaksi sukses, notifikasi "Hash tidak cocok, tercatat di blok N", bukti tetap pada Gudang, badge "⚠ 1× hash tidak cocok", Rantai kustodi menandai Lab "hash tidak cocok" |
| 7 | Penutupan | Tombol "Tutup bukti" nonaktif untuk Lab (kontrak: `NotAuthorizedToClose`); Jaksa berhasil, status Ditutup |
| 8 | Pemulihan kustodi | Penyidik yang perannya dicabut ditolak (`NotPersonnel`); Admin memindahkan bukti ke Gudang, entri kuning "Kustodi dipulihkan Admin" di riwayat dan tanda "dipulihkan Admin" di Rantai kustodi |
| 9 | Akun tanpa peran | Tamu ditolak saat mendaftar ("tidak memiliki peran Penyidik"), tidak ada transaksi yang masuk blok |
| 10 | Jeda darurat | Setelah Admin menjeda, pendaftaran dan penambahan anggota ditolak |
| 11 | Mode publik (`--public`) | `config.js` tanpa kunci Admin; panel Admin hanya menampilkan keterangan, formulirnya di balik "Lihat formulir Admin (nonaktif di mode publik)" |
| 12 | Laporan kustodi | **Cetak laporan kustodi** berisi id, caseRef, hash, status, `discrepancyCount`, dan riwayat lengkap dengan nomor blok |

## Pengujian kontrak

Selain `forge test`: `FOUNDRY_PROFILE=ci forge test` (fuzz 10.000 run, invariant lebih dalam), `forge coverage --no-match-coverage "test|script"`, `forge test --gas-report`, dan `source .venv/bin/activate && slither . --filter-paths "lib|test"`. Hasil terakhir (30 Nov 2026): **108 uji lulus**: 90 unit, 6 fuzz (1.000 run; 10.000 di profil `ci`), 7 properti invariant (256 run × kedalaman 64), dan 5 uji asap toolchain. `forge test` menampilkan **102 tests** karena suite invariant dihitung sebagai 1. **Coverage `SaksiRegistry.sol` 100%** (baris 146/146, statement 167/167, cabang 26/26, fungsi 25/25), **Slither 0 temuan**, `forge fmt --check` bersih.

Teknologi: Solidity 0.8.28 (`evm_version = prague`), [Foundry](https://book.getfoundry.sh/) 1.9.0, [OpenZeppelin Contracts](https://github.com/OpenZeppelin/openzeppelin-contracts) v5.7.0 (AccessControl, Pausable, Strings), [Slither](https://github.com/crytic/slither) 0.11.6 (di `.venv`), [Hyperledger Besu](https://github.com/besu-eth/besu) 26.11.0 (QBFT, 4 validator), dan frontend HTML + JavaScript + [ethers.js](https://docs.ethers.org/v6/) 6.17.0 (disertakan di `frontend/vendor`). Struktur: kontrak di `src/SaksiRegistry.sol`; uji di `test/` (`SaksiRegistry.t.sol`, `SaksiRegistry.invariant.t.sol`, `Setup.t.sol`); deploy di `script/Deploy.s.sol`; skrip `scripts/deploy.sh`, `scripts/admin.sh`, `scripts/serve-frontend.sh`; halaman simulasi di `frontend/`; jaringan di `besu-network/`; dokumen di `docs/`.

## Menjalankan simulasi frontend

```bash
anvil                         # Pilihan A (latihan): terminal 1, biarkan berjalan
scripts/deploy.sh anvil       # terminal 2
besu-network/start.sh         # Pilihan B (demo): Besu QBFT, lalu
scripts/deploy.sh besu
scripts/serve-frontend.sh     # untuk kedua pilihan
```

Buka **http://localhost:5180** di browser Windows. Pakai `localhost`, bukan alamat IP, karena browser hanya mengizinkan perhitungan hash di alamat yang aman. Foto latar `frontend/assets/hero-timbangan.webp` tidak disertakan (gambar pihak ketiga); tanpa berkas itu halaman memakai latar gradien.

### Mode publik dan `scripts/admin.sh`

Untuk deployment yang dibuka orang lain, jalankan `scripts/deploy.sh besu --public` (atau `PUBLIC=1 scripts/deploy.sh besu`). `config.js` ditulis **tanpa** kunci privat Admin; panel Admin di frontend hanya menampilkan keterangan, dan formulirnya (nonaktif) disembunyikan di balik **Lihat formulir Admin (nonaktif di mode publik)**. Aksi Admin dijalankan dari terminal; alamat kontrak dan RPC dibaca dari `frontend/config.js`, atau dari env `CONTRACT` dan `RPC_URL` (langkah lengkap: [`docs/CATATAN-DEPLOY-PUBLIK.md`](docs/CATATAN-DEPLOY-PUBLIK.md)).

```bash
export ADMIN_PRIVATE_KEY=0x...            # tidak pernah ditulis ke berkas
scripts/admin.sh status
scripts/admin.sh pause | unpause
scripts/admin.sh grant  jaksa 0xAlamat    # peran: penyidik|gudang|lab|jaksa|pengadilan|admin
scripts/admin.sh revoke penyidik 0xAlamat
scripts/admin.sh assign   "LP/123/XI/2026" 0xAlamat   # nomor perkara dinormalisasi seperti di frontend
scripts/admin.sh unassign "LP/123/XI/2026" 0xAlamat
scripts/admin.sh member   "LP/123/XI/2026" 0xAlamat   # cek keanggotaan (baca saja)
scripts/admin.sh reassign 2 0xAlamatTujuan "Penyidik dimutasi"
```

## Jaringan Besu QBFT

Script membutuhkan Java 25 di `~/.local/opt/jdk-25` dan Besu di `~/.local/opt/besu-26.11.0` (diatur di `besu-network/common.sh`). Kunci validator **tidak** di-commit; setelah clone, buat kunci baru dari folder `besu-network/`:

```bash
cd besu-network
JAVA_HOME=~/.local/opt/jdk-25 ~/.local/opt/besu-26.11.0/bin/besu operator generate-blockchain-config \
  --config-file=qbftConfigFile.json --to=networkFiles --private-key-file-name=key
cp networkFiles/genesis.json genesis.json
i=1; for d in networkFiles/keys/*/; do mkdir -p Node-$i; cp $d/key $d/key.pub Node-$i/; i=$((i+1)); done
rm -rf networkFiles
cd ..
besu-network/start.sh     # jalankan 4 validator (atau: start.sh 3 4)
besu-network/status.sh    # nomor blok dan jumlah peer tiap node
besu-network/stop.sh      # hentikan semua (atau: stop.sh 2), berdasarkan PID
besu-network/reset.sh     # hapus data rantai saja; kunci dan genesis tetap
```

- **Node 1–4:** JSON-RPC `http://127.0.0.1:8545`–`8548`, P2P `30303`–`30306` (node 1 sebagai bootnode).
- **Prague, bukan Osaka:** solc 0.8.28 hanya mendukung EVM sampai Prague, jadi genesis (`pragueTime: 0`) dan `foundry.toml` sama-sama memakai Prague. Gas limit 100.000.000; batas ukuran kode 24 KB (EIP-170) tetap berlaku.
- **Toleransi gangguan:** 4 validator tahan 1 node mati (teruji: blok tetap bertambah dengan 3/4 node, berhenti dengan 2/4, pulih setelah node kembali).
- `BESU_OPTS=-Xmx1g -Djava.net.preferIPv4Stack=true`; opsi IPv4 diperlukan agar browser di Windows bisa menghubungi node di WSL.

## Known Issues

- **`caseRef` bisa ditebak.** keccak256 nomor perkara tanpa salt, dan formatnya terpola, sehingga nomor perkara bisa ditemukan dengan mencoba semua kombinasi. Hash menyembunyikan teks dari pembaca biasa, bukan enkripsi.
- **Catatan serah-terima masih teks biasa.** Field `note` pada `initiateTransfer`, `rejectTransfer`, dan `closeEvidence` disimpan apa adanya; jangan menulis data pribadi di catatan.
- **Teks perkara hanya ada di satu browser.** Nomor perkara dan deskripsi asli disimpan di `localStorage` browser pendaftar; jika dihapus, yang tersisa hanya hash (bisa dicocokkan ulang lewat "Cocokkan nomor perkara").
- **Ketidakcocokan bisa dipicu penerima.** Penerima yang sengaja mengirim hash salah tetap menambah `discrepancyCount`, jadi penanda ini berarti "pernah ada upaya dengan berkas berbeda", bukan bukti siapa yang mengubah berkas.
- **`acceptTransfer` adalah pernyataan, bukan bukti kepemilikan berkas.** `fileHash` bersifat publik, jadi konfirmasi adalah pernyataan bertanda tangan penerima, bukan bukti kriptografis bahwa ia memegang berkas yang sama.
- **Admin masih satu kunci.** `DEFAULT_ADMIN_ROLE` dipegang satu EOA, bukan multisig; semua aksinya tercatat di event, tetapi tanpa persetujuan pihak kedua.
- **Penugasan perkara belum mengikuti surat perintah resmi.** Kontrak tidak memeriksa dasar hukum penugasan anggota perkara.
- **Pemulihan kustodi bergantung pada Admin.** `reassignCustody` memindahkan bukti tanpa persetujuan pemegang lama; alasannya dicatat, tetapi kebenarannya tidak diverifikasi on-chain.
- **Kunci uji publik di frontend.** Transaksi ditandatangani di browser memakai kunci uji, cocok untuk demo, tidak untuk produksi. Mode `--public` hanya menghilangkan kunci Admin; kunci personel uji tetap ada di `config.js`.

## Milestone

- [x] **Milestone 1**: Lingkungan pengembangan dan pengujian
- [x] **Milestone 2**: Kontrak SAKSI, pengujian, dan frontend simulasi (tag `mvp-16nov`)
- [x] **Milestone 3**: Perbaikan gap UTS (PR #3), RBAC per instansi dan per perkara, pemulihan kustodi, mode deploy publik, perbaikan UX frontend (PR #5: hasil aksi di dekat tombol, alur tambah anggota dari Serahkan, kolom Rantai kustodi), demo, dan presentasi akhir

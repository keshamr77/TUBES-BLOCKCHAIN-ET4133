# Panduan Demo SAKSI

Skenario presentasi sekitar 15 menit, dijalankan di terminal **Ubuntu 24.04** dan browser Windows. Alur utama: **Penyidik → Gudang Bukti → Lab Forensik → Jaksa (tutup)**, lalu pemulihan kustodi. Hasil setiap aksi tampil di dekat aksinya: status di bawah formulir, atau notifikasi di pojok kanan bawah untuk tombol di tabel dan dialog. **Log transaksi** di bagian bawah tetap menyimpan riwayat lengkap.

## Persiapan (sebelum presentasi)

```bash
cd ~/saksi-contracts
besu-network/start.sh          # tunggu ±20 detik
besu-network/status.sh         # pastikan 4 node, nomor blok bertambah
scripts/deploy.sh besu         # deploy kontrak baru dan siapkan peran
scripts/serve-frontend.sh      # biarkan terminal ini terbuka
```

- Buka **http://localhost:5180**. Di kanan atas harus ada `Besu QBFT · chain 1337` berwarna hijau dan nomor blok yang terus naik.
- Klik **Unduh berkas contoh**, lalu **Unduh versi yang diubah** (sama, kecuali nominal Rp 25.000.000 menjadi Rp 95.000.000). Klik **Unduh berkas contoh** sekali lagi untuk bagian 7.
- Siapkan **jendela browser kedua** (profil lain atau jendela samaran) di alamat yang sama, untuk bagian 2.

> Latihan tanpa Besu: ganti dua perintah pertama dengan `anvil` (di terminal terpisah) dan `scripts/deploy.sh anvil`.

## Skenario

### 1. Kontrol akses (± 1 menit)
1. Peran **Tamu (tanpa peran)**: isi nomor perkara `LP/123/XI/2026`, deskripsi, berkas contoh, klik **Daftarkan bukti** → di bawah formulir: *✖ Ditolak: akun ini tidak memiliki peran Penyidik yang dibutuhkan.*

**Poin:** hanya penyidik yang boleh mendaftarkan bukti, dan aturan ini ditegakkan smart contract, bukan aplikasi.

### 2. Pendaftaran bukti dan privasi (± 2 menit)
1. Peran **Penyidik**: ketik nomor perkara → baris **Ref. perkara (keccak256)** berubah setiap ketikan; hash SHA-256 berkas muncul sebelum dikirim.
2. Klik **Daftarkan bukti** → *✔ Bukti #1 terdaftar (blok N). Anda otomatis menjadi anggota pertama perkara LP/123/XI/2026.* Di **Rantai kustodi**, Penyidik *memegang*.
3. Di **jendela browser kedua**, muat ulang → kolom perkara dan deskripsi hanya menampilkan **hash on-chain**.

**Poin:** nomor perkara tidak pernah ditulis sebagai teks, dan perkara punya daftar anggota sejak bukti pertama.

### 3. Anggota perkara dan serah-terima Penyidik → Gudang (± 3 menit)
1. Sebagai **Penyidik**, klik **Serahkan** pada bukti #1 → perkara belum punya anggota lain, jadi terbuka dialog **Tambah anggota perkara**. Pilih **Kustodian A (Gudang Bukti)**, klik **Tambah ke perkara** → notifikasi *✔ … ditambahkan ke perkara …*, lalu dialog **Serahkan bukti #1** terbuka.
2. Di **Penerima**, pilih **+ Tambah anggota perkara lain…**, klik **Mulai serah-terima**, tambahkan **Kustodian B (Lab Forensik)**; ulangi untuk **Jaksa**. Keduanya ditambahkan sekarang karena Gudang dan Lab tidak berhak menambah anggota.
3. Pilih **Kustodian A (Gudang Bukti)**, catatan `Dikirim ke gudang bukti`, klik **Mulai serah-terima** → Gudang Bukti di Rantai kustodi bertanda *menunggu konfirmasi*.
4. Peran **Kustodian A**: **Terima** dengan **berkas contoh asli** → Gudang Bukti *memegang*, Penyidik ditandai pernah memegang.

**Poin:** peran menentukan *apa* yang boleh dilakukan, keanggotaan perkara menentukan *bukti mana*; serah-terima butuh persetujuan dua pihak.

### 4. Gudang → Lab dengan berkas diubah: tercatat, bukan ditolak diam-diam (± 2 menit), bagian utama
1. Sebagai **Kustodian A**, klik **Serahkan** → dialog menjelaskan bahwa Pengadilan belum anggota perkara dan siapa yang boleh menambahkannya. Pilih **Kustodian B (Lab Forensik)**.
2. Peran **Kustodian B**: **Terima** dengan **versi yang diubah** → dialog **Hash berkas tidak cocok**, klik **Kirim & catat** → *⚠ Hash tidak cocok, tercatat di blok N*. Bukti tetap pada Gudang, badge **⚠ 1× hash tidak cocok**, dan Lab Forensik di Rantai kustodi bertanda *hash tidak cocok*.
3. Ulangi dengan **berkas asli** → Lab Forensik *memegang*; badge ketidakcocokan **tetap** ada.

**Poin:** di versi MVP transaksi ini di-revert tanpa jejak; sekarang upaya dengan berkas diubah menjadi bagian permanen jejak audit.

### 5. Lab tidak boleh menutup; Jaksa menutup (± 2 menit)
1. Sebagai **Kustodian B**, arahkan kursor ke **Tutup bukti** yang nonaktif → *Hanya Jaksa atau Pengadilan yang boleh menutup bukti* (kontrak juga menolak dengan `NotAuthorizedToClose`).
2. Serahkan ke **Jaksa**; peran **Jaksa**: **Terima** dengan berkas asli, lalu **Tutup bukti** dengan catatan `Putusan berkekuatan hukum tetap` → status **Ditutup**, Jaksa bertanda *ditutup*, tidak ada lagi tombol aksi.

**Poin:** penutupan terjadi setelah putusan, jadi hanya Jaksa atau Pengadilan yang boleh melakukannya.

### 6. Jejak audit dan laporan kustodi (± 1 menit)
1. Klik **Riwayat** pada bukti #1 → lini masa setiap aksi (siapa, kapan, blok, tx hash, catatan) termasuk entri merah ketidakcocokan; **Anggota perkara** berisi Penyidik, Gudang, Lab, Jaksa.
2. **Cetak laporan kustodi** → id, caseRef, hash berkas, status, `discrepancyCount`, dan seluruh riwayat; bisa disimpan sebagai PDF.
3. **Periksa keutuhan berkas**: asli → **COCOK**, versi diubah → **TIDAK COCOK**. (Opsional) **Cocokkan nomor perkara**: `lp/123/xi/2026` → **COCOK**, `LP/124/XI/2026` → **TIDAK COCOK**.

**Poin:** seluruh jejak dibaca langsung dari blockchain dan bisa dicetak sebagai berita acara.

### 7. Pemulihan kustodi (± 2 menit)
1. Sebagai **Penyidik**, daftarkan **berkas contoh kedua** dengan nomor perkara yang sama → bukti #2.
2. Peran **Admin**: **Peran instansi** → akun **Penyidik**, peran **Penyidik**, **Cabut peran** → badge *Penyidik · dicabut*.
3. Peran **Penyidik**: **Serahkan** bukti #2 ke Gudang → *✖ Ditolak: Penyidik bukan personel aktif …*. Bukti macet.
4. Peran **Admin**: **Pulihkan kustodi** → bukti #2, pemegang baru **Kustodian A (Gudang Bukti)**, alasan `Penyidik dimutasi, surat perintah no. 12/2026` → Rantai kustodi: Gudang Bukti *memegang · dipulihkan Admin*; **Riwayat** berisi entri kuning **Kustodi dipulihkan Admin** bertanda *ADMIN*.
5. (Opsional) Admin → **Beri peran** Penyidik ke akun Penyidik.

**Poin:** tanpa fitur ini bukti macet selamanya; pemulihan hanya oleh Admin, hanya ke anggota perkara, dan alasannya tercatat permanen.

### 8. Jeda darurat (± 1 menit)
1. Sebagai **Penyidik**, klik **Jeda sistem** → *✖ Ditolak: akun ini tidak memiliki peran Admin yang dibutuhkan.*
2. Peran **Admin**: **Jeda sistem** → label **SISTEM DIJEDA**. Penyidik yang mendaftar atau menambah anggota mendapat *Ditolak: sistem sedang dijeda oleh Admin.* Akhiri dengan **Lanjutkan sistem**.

**Poin:** hanya Admin yang bisa menghentikan semua perubahan data saat darurat.

### 9. Mode publik (opsional, ± 1 menit)
`scripts/deploy.sh besu --public` menulis `config.js` tanpa kunci Admin: panel Admin hanya menampilkan keterangan (formulirnya di balik **Lihat formulir Admin (nonaktif di mode publik)**), dan aksi Admin dilakukan lewat `scripts/admin.sh` (lihat [`CATATAN-DEPLOY-PUBLIK.md`](CATATAN-DEPLOY-PUBLIK.md)).

### 10. Ketahanan jaringan (opsional, ± 2 menit)
```bash
besu-network/stop.sh 4      # 3 dari 4 validator: blok tetap bertambah, frontend tetap bisa dipakai
besu-network/start.sh 4
```
Jangan mematikan dua node saat demo: jaringan berhenti dan butuh ±1 menit untuk pulih.

## Setelah demo

```bash
# Ctrl+C di terminal serve-frontend
besu-network/stop.sh
besu-network/reset.sh       # opsional: mulai dari blok 0 lagi (deploy ulang setelahnya)
```

## Jika ada masalah

| Gejala | Solusi |
|---|---|
| Kotak merah "Tidak bisa terhubung" | Jaringan belum berjalan. Jalankan `besu-network/start.sh`, tunggu, lalu muat ulang halaman. |
| "Kontrak tidak ditemukan" atau "versi lama" | Jaringan di-reset atau `config.js` menunjuk kontrak lama. Jalankan `scripts/deploy.sh besu` lagi, lalu muat ulang. |
| Halaman tidak terbuka | Port mungkin dipakai program Windows. Jalankan `scripts/serve-frontend.sh 8090` dan buka `http://localhost:8090`. |
| "Browser tidak mengizinkan perhitungan hash" | Buka lewat `http://localhost:…`, bukan alamat IP. |
| "Berkas ini sudah terdaftar" | Setiap berkas hanya boleh didaftarkan sekali. Klik **Unduh berkas contoh** lagi. |
| "Bukti #N belum bisa diserahkan: belum ada anggota lain …" | Peran aktif tidak berhak menambah anggota. Ganti ke Penyidik anggota perkara (atau Admin), lalu tambahkan penerima. |
| Penerima yang dicari tidak ada di dialog Serahkan | Ia belum anggota perkara. Penyidik anggota atau Admin memilih **+ Tambah anggota perkara lain…** atau **Riwayat → Tambah ke perkara**. |
| "… bukan anggota perkara …" saat mendaftar | Perkara itu sudah punya anggota dan akun ini bukan salah satunya. Minta Penyidik anggota atau Admin menambahkannya. |
| "… masih memegang bukti perkara …" saat mencabut anggota | Akun masih memegang bukti atau menunggu konfirmasi. Selesaikan serah-terima atau pulihkan kustodinya dulu. |
| Panel Admin hanya berisi keterangan mode publik | `config.js` dibuat dengan `--public`. Untuk demo lokal, jalankan `scripts/deploy.sh besu` tanpa `--public`. |
| Nomor perkara tampil sebagai hash di browser sendiri | Data lokal browser terhapus, atau bukti didaftarkan dari browser lain. Gunakan **Cocokkan nomor perkara**. |

# Panduan Demo SAKSI

Skenario presentasi sekitar 15 menit. Semua langkah dijalankan di terminal **Ubuntu 24.04** dan browser Windows. Versi ini memakai kontrak Milestone 3 final: ketidakcocokan hash **dicatat** di blockchain, nomor perkara hanya disimpan sebagai hash, setiap instansi punya peran sendiri, bukti hanya beredar di antara **anggota perkara**, dan Admin bisa **memulihkan kustodi** bukti yang macet.

Alur utama: **Penyidik → Gudang Bukti → Lab Forensik → Jaksa (tutup)**, lalu demo pemulihan kustodi.

## Persiapan (sebelum presentasi)

```bash
cd ~/saksi-contracts
besu-network/start.sh          # tunggu ±20 detik
besu-network/status.sh         # pastikan 4 node, nomor blok bertambah
scripts/deploy.sh besu         # deploy kontrak baru dan siapkan peran
scripts/serve-frontend.sh      # biarkan terminal ini terbuka
```

Buka **http://localhost:5180** di browser. Pastikan di kanan atas muncul `Besu QBFT · chain 1337` berwarna hijau dan nomor blok terus naik. Menu peran berisi Penyidik, Kustodian A (Gudang Bukti), Kustodian B (Lab Forensik), Jaksa, Pengadilan, Admin, dan Tamu.

Klik **Unduh berkas contoh**, lalu **Unduh versi yang diubah**. Kedua berkas tersimpan di folder Downloads. Isinya sama, kecuali nominal transfer (Rp 25.000.000 diubah menjadi Rp 95.000.000). Untuk demo pemulihan kustodi, klik **Unduh berkas contoh** sekali lagi agar ada berkas kedua.

Siapkan juga **jendela browser kedua** (profil lain atau jendela samaran) yang membuka alamat yang sama, untuk langkah 2.

> Jika ingin latihan tanpa Besu, ganti dua perintah pertama dengan `anvil` (di terminal terpisah) dan `scripts/deploy.sh anvil`.

## Skenario

### 1. Kontrol akses (± 1 menit)
1. Pilih peran **Tamu (tanpa peran)**.
2. Isi nomor perkara `LP/123/XI/2026`, deskripsi, pilih berkas contoh, klik **Daftarkan bukti**.
3. Log menampilkan: *Ditolak: akun ini tidak memiliki peran Penyidik yang dibutuhkan.* Tidak ada transaksi yang masuk blok.

**Poin:** hanya penyidik yang boleh mendaftarkan bukti, dan aturan ini ditegakkan oleh smart contract, bukan oleh aplikasi.

### 2. Pendaftaran bukti, anggota perkara, dan privasi (± 2 menit)
1. Pilih peran **Penyidik**. Saat mengetik nomor perkara, tunjukkan baris **Ref. perkara (keccak256)** yang berubah setiap ketikan.
2. Pilih berkas contoh. Hash SHA-256 muncul sebelum dikirim; berkasnya tidak dikirim ke mana pun.
3. Klik **Daftarkan bukti**. Log menyebut bahwa Penyidik **otomatis menjadi anggota pertama** perkara ini, dan bahwa di blockchain hanya tercatat ref. perkara.
4. Pindah ke **jendela browser kedua** dan muat ulang. Kolom perkara dan deskripsi hanya menampilkan **hash on-chain**.

**Poin:** nomor perkara tidak pernah ditulis sebagai teks, dan perkara punya daftar anggota sendiri sejak bukti pertama didaftarkan.

### 3. Penerima harus anggota perkara (± 2 menit)
1. Sebagai **Penyidik**, klik **Serahkan** pada bukti #1. Log menampilkan: *Belum ada anggota lain di perkara LP/123/XI/2026*. Gudang Bukti punya peran, tetapi belum ditugaskan ke perkara ini, jadi tidak bisa dipilih.
2. Klik **Riwayat** pada bukti #1. Di kotak **Anggota perkara** hanya ada Penyidik.
3. Lewat **Tambah ke perkara**, tambahkan **Kustodian A (Gudang Bukti)**, **Kustodian B (Lab Forensik)**, dan **Jaksa** satu per satu. Daftar anggota bertambah, dan log aktivitas mencatat *Penyidik menambahkan … ke perkara …*.
4. (Opsional) Tunjukkan **Cocokkan nomor perkara**: ketik `lp/123/xi/2026` → **COCOK**; `LP/124/XI/2026` → **TIDAK COCOK**.

**Poin:** RBAC dua lapis. Peran menentukan *apa* yang boleh dilakukan; keanggotaan perkara menentukan *bukti mana* yang boleh disentuh. Personel yang tidak menangani perkara tidak bisa menerima buktinya.

### 4. Penyidik → Gudang Bukti (± 1 menit)
1. Sebagai **Penyidik**, klik **Serahkan** → daftar penerima kini hanya berisi anggota perkara. Pilih **Kustodian A (Gudang Bukti)**, catatan `Dikirim ke gudang bukti`.
2. Pilih peran **Kustodian A**, klik **Terima**, unggah **berkas contoh asli**. Pemegang berubah menjadi **Gudang Bukti**.

**Poin:** serah-terima butuh persetujuan dua pihak, seperti berita acara yang ditandatangani kedua belah pihak.

### 5. Gudang → Lab dengan berkas diubah: tercatat, bukan ditolak diam-diam (± 2 menit), bagian utama
1. Sebagai **Kustodian A**, serahkan bukti ke **Kustodian B (Lab Forensik)** (`Dikirim ke lab forensik`).
2. Pilih **Kustodian B**, klik **Terima**, unggah **berkas versi yang diubah**.
3. Muncul dialog **Hash berkas tidak cocok**. Jelaskan bahwa transaksi tetap akan dikirim agar upaya ini tercatat. Klik **Kirim & catat**.
4. Log menampilkan: *⚠ Hash tidak cocok, tercatat di blok N*. Bukti tetap dipegang **Gudang Bukti** dan muncul badge **⚠ 1× hash tidak cocok**.
5. Sebagai **Kustodian A**, serahkan lagi ke Lab. Sebagai **Kustodian B**, terima dengan **berkas asli**. Pemegang menjadi **Lab Forensik**; badge ketidakcocokan **tetap** ada.

**Poin:** di versi MVP, transaksi ini di-revert sehingga tidak ada jejak. Sekarang upaya serah-terima dengan berkas yang diubah menjadi bagian permanen dari jejak audit.

### 6. Lab tidak boleh menutup; Lab → Jaksa, Jaksa menutup (± 2 menit)
1. Sebagai **Kustodian B (Lab Forensik)**, tunjukkan tombol **Tutup bukti** yang **nonaktif**. Arahkan kursor: *Hanya Jaksa atau Pengadilan yang boleh menutup bukti*. (Kontrak juga menolaknya dengan `NotAuthorizedToClose`; diuji di uji unit dan E2E.)
2. Serahkan bukti ke **Jaksa** (`Hasil analisis ke Jaksa`). Pilih peran **Jaksa**, klik **Terima**, unggah berkas asli.
3. Sebagai **Jaksa**, tombol **Tutup bukti** kini aktif. Klik, catatan `Putusan berkekuatan hukum tetap`. Status menjadi **Ditutup** dan tidak ada lagi tombol aksi.

**Poin:** penutupan atau eksekusi barang bukti terjadi setelah putusan, jadi hanya Jaksa atau Pengadilan yang boleh melakukannya.

### 7. Jejak audit dan laporan kustodi (± 1 menit)
1. Klik **Riwayat** pada bukti #1. Lini masa menampilkan setiap aksi: siapa, kapan, nomor blok, tx hash, dan catatannya, termasuk entri merah ketidakcocokan.
2. Klik **Cetak laporan kustodi**. Pratinjau cetak berisi id, caseRef, hash berkas, status, `discrepancyCount`, dan seluruh riwayat dengan nomor blok dan waktu. Bisa disimpan sebagai PDF.
3. Pada **Periksa keutuhan berkas**, unggah berkas asli (**COCOK**), lalu versi yang diubah (**TIDAK COCOK**). Pemeriksaan ini hanya membaca.

### 8. Pemulihan kustodi (± 2 menit)
1. Sebagai **Penyidik**, daftarkan **berkas contoh kedua** dengan nomor perkara yang sama (`LP/123/XI/2026`). Bukti #2 dipegang Penyidik.
2. Pilih **Admin**. Di **Panel Admin → Peran instansi**, pilih akun **Penyidik**, peran **Penyidik**, klik **Cabut peran**. Di menu peran, badge Penyidik berubah menjadi *Penyidik · dicabut*.
3. Pilih **Penyidik** lagi. Tombol **Serahkan** masih tampil karena ia pemegang, tetapi saat dicoba kontrak menolak: *Penyidik bukan personel aktif*. Bukti #2 kini macet.
4. Pilih **Admin**. Di **Pulihkan kustodi**, pilih bukti #2, pemegang baru **Kustodian A (Gudang Bukti)**, alasan `Penyidik dimutasi, surat perintah no. 12/2026`. Klik **Pulihkan kustodi**.
5. Pemegang bukti #2 menjadi **Gudang Bukti**. Di **Riwayat**, ada entri kuning **Kustodi dipulihkan Admin**, bertanda *ADMIN*, dari Penyidik ke Gudang Bukti, beserta alasannya.
6. (Opsional) Kembalikan peran: Admin → **Beri peran** Penyidik ke akun Penyidik.

**Poin:** tanpa fitur ini, bukti yang pemegangnya dimutasi akan macet selamanya. Pemulihan hanya oleh Admin, hanya ke anggota perkara, dan alasannya tercatat permanen.

### 9. Jeda darurat (± 1 menit)
1. Sebagai **Penyidik**, klik **Jeda sistem**: ditolak, karena bukan admin.
2. Pilih **Admin**, klik **Jeda sistem**. Muncul label **SISTEM DIJEDA**.
3. Coba daftarkan bukti atau tambah anggota perkara sebagai Penyidik: ditolak karena sistem dijeda.
4. Sebagai **Admin**, klik **Lanjutkan sistem**.

### 10. Mode publik (opsional, ± 1 menit)
Jelaskan bahwa deployment publik dibuat dengan `scripts/deploy.sh besu --public`: `config.js` tidak memuat kunci Admin, panel Admin hanya menampilkan keterangan, dan aksi Admin dilakukan pengelola lewat `scripts/admin.sh` (lihat `docs/CATATAN-DEPLOY-PUBLIK.md`).

### 11. Ketahanan jaringan (opsional, ± 2 menit)
Di terminal lain:
```bash
besu-network/stop.sh 4      # 3 dari 4 validator: blok tetap bertambah, frontend tetap bisa dipakai
besu-network/start.sh 4
```
Jangan mematikan dua node saat demo: jaringan akan berhenti dan butuh ±1 menit untuk pulih setelah node dinyalakan kembali.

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
| "Kontrak tidak ditemukan" atau "versi lama" | Jaringan di-reset atau `config.js` menunjuk kontrak lama. Jalankan `scripts/deploy.sh besu` lagi, lalu muat ulang halaman. |
| Halaman tidak terbuka | Port mungkin dipakai program Windows. Jalankan `scripts/serve-frontend.sh 8090` dan buka `http://localhost:8090`. |
| "Browser tidak mengizinkan perhitungan hash" | Buka lewat `http://localhost:…`, bukan alamat IP. |
| "Berkas ini sudah terdaftar" | Setiap berkas hanya boleh didaftarkan sekali. Klik **Unduh berkas contoh** lagi untuk berkas baru. |
| "Belum ada anggota lain di perkara" saat Serahkan | Tambahkan penerima ke perkara dulu lewat **Riwayat → Tambah ke perkara** (sebagai Penyidik anggota atau Admin). |
| "… bukan anggota perkara …" saat mendaftar | Perkara itu sudah punya anggota dan akun ini bukan salah satunya. Minta Penyidik anggota atau Admin menambahkannya. |
| "… masih memegang bukti perkara …" saat mencabut anggota | Akun masih memegang bukti atau menunggu konfirmasi serah-terima. Selesaikan serah-terima atau pulihkan kustodinya dulu. |
| Panel Admin nonaktif dengan keterangan mode publik | `config.js` dibuat dengan `--public`. Untuk demo lokal, jalankan `scripts/deploy.sh besu` tanpa `--public`. |
| Nomor perkara tampil sebagai hash di browser sendiri | Data lokal browser terhapus, atau bukti didaftarkan dari browser lain. Ini perilaku yang diharapkan; gunakan **Cocokkan nomor perkara**. |

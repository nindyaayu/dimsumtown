# DIMSUMTOWN POS — Android

Aplikasi Flutter Android untuk kasir DIMSUMTOWN. Google Sheets tetap menjadi database pusat; transaksi Android disimpan terlebih dahulu di SQLite.

## Alur transaksi lokal
- Checkout menyimpan snapshot transaksi ke tabel `local_transactions` dan payload ke `sync_outbox` dalam satu transaksi SQLite.
- Nota ditampilkan dari snapshot lokal tanpa menunggu Apps Script.
- Outbox mengirim ulang transaksi tertunda ketika koneksi tersedia (listener konektivitas dan retry berkala).
- Baris lokal tidak dihapus setelah gagal; status pending/sending/failed/synced dapat ditinjau melalui halaman Sinkronisasi.

## Kontrak backend Android
1. Tambahkan `backend/AndroidApi.gs` ke project Apps Script yang sama dengan `backend/Code.gs`.
2. Konfigurasikan Script Property `ANDROID_API_TOKEN`, lalu deploy ulang Web App.
3. Android mengirim `clientTransactionId` dengan format `DT-<epoch-ms>-<6-digit-suffix>`.
4. Handler `saveCashierOrderIdempotent` memeriksa ID tersebut di sheet TRANSAKSI sebelum membuat transaksi. Retry memakai ID yang sama.
5. Untuk pembelian Surprise, backend yang sama tetap membuat transaksi, detail, pembayaran, dan seluruh baris HAK_SURPRISE dalam satu operasi terkunci. Jangan mengganti jalur ini dengan insert transaksi generik.

## Menjalankan
Dari folder `android-pos`:
```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

CI build Android tersedia melalui GitHub Actions pada branch pengembangan ini.

## Catatan sebelum dipakai produksi
- Perubahan backend hanya berada pada branch ini. Salin/deploy Apps Script setelah review dan pengujian staging; jangan langsung mengganti project produksi.
- Build CI atau APK sukses tidak membuktikan integritas data. Uji transaksi reguler, promo Langsung, Surprise, kirim ulang setelah respons timeout, serta pemulihan jaringan dengan spreadsheet uji.
- Snapshot offline untuk harga promo, daftar menu, dan validitas promo bergantung pada master data terakhir yang berhasil diunduh. Validasi harga/masa aktif tetap dilakukan server saat sinkronisasi. Jangan menganggap transaksi promo offline final sampai konfirmasi server diterima.
- Proses sinkronisasi saat aplikasi berjalan sudah tersedia. WorkManager/background sync ketika aplikasi ditutup belum dipasang.
- Transaksi lokal yang sudah synced tetap disimpan untuk riwayat lokal; tidak dihapus otomatis.
- Jangan mengaktifkan aplikasi pada kasir operasional sebelum CI, pengujian Apps Script staging, dan verifikasi data transaksi serta hak Surprise berhasil.

# DIMSUMTOWN POS — Android

Aplikasi Flutter Android untuk kasir DIMSUMTOWN. Aplikasi ini memakai Google Apps Script dan Google Sheets yang sudah digunakan oleh sistem lama; database tidak dibuat ulang.

## Fitur awal
- Katalog menu dan kategori dari master data GAS.
- Keranjang belanja, pemilihan petugas, pembayaran tunai/QRIS/transfer.
- Simpan transaksi melalui fungsi backend `saveCashierOrder`.
- Pengaturan URL GAS dan token API.
- Pairing printer Bluetooth yang sudah dipairing di Android.
- Profil lebar struk 58, 78, 80, dan 88 mm.
- Test print dan cetak otomatis setelah transaksi.

## Menjalankan
1. Pasang Flutter SDK stabil dan Android Studio.
2. Dari folder `android-pos`, jalankan `flutter create --platforms=android .` untuk membuat folder native Android.
3. Tambahkan permission Bluetooth berikut ke `android/app/src/main/AndroidManifest.xml`, di dalam tag `manifest`:
   ```xml
   <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
   <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
   <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
   ```
4. Jalankan `flutter pub get`.
5. Jalankan `flutter run` atau `flutter build apk --release`.

## Konfigurasi backend
1. Tambahkan kode API Android dari `backend/AndroidApi.gs` ke project Apps Script yang sama.
2. Di Apps Script > Project Settings > Script Properties, buat properti `ANDROID_API_TOKEN` dengan token acak panjang yang hanya disimpan di perangkat kasir.
3. Deploy sebagai Web App dengan akses yang sesuai untuk operasional. Jangan membagikan token di repositori publik.
4. Masukkan URL Web App dan token pada menu Pengaturan aplikasi.

## Printer
Paket Bluetooth menggunakan daftar perangkat yang telah dipairing pada pengaturan Bluetooth Android. Aplikasi tidak dapat menjamin semua printer 58/78/80/88 mm kompatibel; printer harus mendukung ESC/POS dan Bluetooth Classic SPP. Ukuran 78/88 mm menggunakan profil jumlah karakter yang dapat disesuaikan, lalu wajib diuji dengan test print pada unit printer sebenarnya.

## Batasan tahap ini
- Belum ada APK siap pasang yang dikompilasi dan diuji pada perangkat fisik.
- Token API harus dikonfigurasi di Apps Script sebelum aplikasi dapat mengakses database.
- Fitur promo Surprise, histori lengkap, login Owner, dan laporan akan disambungkan pada tahap berikutnya setelah alur transaksi dasar tervalidasi.

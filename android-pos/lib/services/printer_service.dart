import 'dart:convert';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

class PrinterService {
  static const widths = <int, int>{58: 32, 78: 42, 80: 48, 88: 52};

  Future<bool> get isConnected => PrintBluetoothThermal.connectionStatus;

  Future<List<BluetoothInfo>> pairedDevices() async {
    if (!await PrintBluetoothThermal.bluetoothEnabled) {
      throw Exception('Bluetooth perangkat sedang mati. Aktifkan Bluetooth tablet.');
    }
    return PrintBluetoothThermal.pairedBluetooths;
  }

  Future<void> connect(String mac) async {
    final connected = await PrintBluetoothThermal.connectionStatus;
    if (connected) return;
    final ok = await PrintBluetoothThermal.connect(macPrinterAddress: mac);
    if (!ok) {
      throw Exception('Gagal membuka koneksi ke printer $mac. Pastikan printer tidak sedang dipakai aplikasi lain.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!await PrintBluetoothThermal.connectionStatus) {
      throw Exception('Printer belum melaporkan koneksi aktif.');
    }
  }

  Future<void> ensureConnected({String? mac}) async {
    if (await PrintBluetoothThermal.connectionStatus) return;
    if (mac == null || mac.trim().isEmpty) {
      throw Exception('Printer belum dipilih. Pilih printer di Pengaturan POS.');
    }
    await connect(mac.trim());
  }

  Future<void> disconnect() async {
    await PrintBluetoothThermal.disconnect;
  }

  List<int> _text(String value) {
    final safe = value
        .replaceAll('₩', 'Rp')
        .replaceAll('—', '-')
        .replaceAll('–', '-')
        .replaceAll('’', "'")
        .replaceAll('“', '"')
        .replaceAll('”', '"');
    return latin1.encode(safe.replaceAll(RegExp(r'[^\x00-\xFF]'), '?'));
  }

  String _line(String left, String right, int columns) {
    final gap = columns - left.length - right.length;
    if (gap < 1) {
      final maxLeft = columns - right.length - 1;
      return '${left.substring(0, left.length.clamp(0, maxLeft).toInt())} $right';
    }
    return left + List.filled(gap, ' ').join() + right;
  }

  Future<void> testPrint({required int paperMm, required String outlet, String? mac}) async {
    await ensureConnected(mac: mac);
    final cols = widths[paperMm] ?? 32;
    final out = <int>[0x1B, 0x40, 0x1B, 0x61, 0x01];
    out.addAll(_text(outlet.toUpperCase()));
    out.addAll([10]);
    out.addAll(_text('TES KONEKSI PRINTER'));
    out.addAll([10, 10, 0x1B, 0x61, 0x00]);
    out.addAll(_text('Kertas: $paperMm mm'));
    out.addAll([10]);
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    out.addAll(_text('Printer siap digunakan.'));
    out.addAll([10, 10, 10, 10]);
    final ok = await PrintBluetoothThermal.writeBytes(out);
    if (!ok) throw Exception('Printer menolak data test print.');
  }

  Future<void> printReceipt({
    required int paperMm,
    required String outlet,
    required String transactionId,
    String customer = 'Pelanggan umum',
    String note = '',
    required List<Map<String, dynamic>> items,
    required num total,
    required num paid,
    required num change,
    required String paymentMethod,
    String paymentStatus = 'SUDAH DIBAYAR',
    String phone = '',
    required String staff,
    String? mac,
  }) async {
    await ensureConnected(mac: mac);
    final cols = widths[paperMm] ?? 32;
    final out = <int>[0x1B, 0x40, 0x1B, 0x61, 0x01];
    out.addAll(_text(outlet.toUpperCase()));
    out.addAll([10]);
    out.addAll(_text('STRUK PEMBELIAN'));
    out.addAll([10, 0x1B, 0x61, 0x00]);
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    out.addAll(_text('No: $transactionId'));
    out.addAll([10]);
    out.addAll(_text('Pelanggan: $customer'));
    out.addAll([10]);
    if (phone.trim().isNotEmpty) { out.addAll(_text('WhatsApp: $phone')); out.addAll([10]); }
    out.addAll(_text('Kasir: $staff'));
    out.addAll([10]);
    if (note.trim().isNotEmpty) {
      out.addAll(_text('Catatan: ${note.trim()}'));
      out.addAll([10]);
    }
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    for (final item in items) {
      final name = (item['name'] ?? item['NAMA_PRODUK'] ?? item['NAMA'] ?? 'Produk').toString();
      final qty = num.tryParse((item['qty'] ?? item['QTY'] ?? 1).toString()) ?? 1;
      final price = num.tryParse((item['price'] ?? item['HARGA'] ?? 0).toString()) ?? 0;
      final rowTotal = num.tryParse((item['lineTotal'] ?? item['TOTAL_BARIS'] ?? qty * price).toString()) ?? qty * price;
      out.addAll(_text(name.length > cols ? name.substring(0, cols) : name));
      out.addAll([10]);
      out.addAll(_text(_line('$qty x ${_rupiah(price)}', _rupiah(rowTotal), cols)));
      out.addAll([10]);
    }
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    out.addAll(_text(_line('TOTAL', _rupiah(total), cols)));
    out.addAll([10]);
    out.addAll(_text('STATUS: $paymentStatus'));
    out.addAll([10]);
    if (paymentStatus == 'SUDAH DIBAYAR') {
      out.addAll(_text(_line('DIBAYAR', _rupiah(paid), cols)));
      out.addAll([10]);
      out.addAll(_text(_line('KEMBALIAN', _rupiah(change), cols)));
      out.addAll([10]);
    }
    out.addAll(_text('Metode: $paymentMethod'));
    out.addAll([10, 10, 0x1B, 0x61, 0x01]);
    out.addAll(_text('Terima kasih'));
    out.addAll([10, 10, 10, 10]);
    final ok = await PrintBluetoothThermal.writeBytes(out);
    if (!ok) throw Exception('Gagal mengirim struk ke printer.');
  }


  Future<void> printPickupReceipt({
    required int paperMm,
    required String outlet,
    required String transactionId,
    required String customer,
    required String phone,
    required List<Map<String, dynamic>> items,
    required String pickupDate,
    required String pickupTime,
    required String staff,
    String? mac,
  }) async {
    await ensureConnected(mac: mac);
    final cols = widths[paperMm] ?? 32;
    final out = <int>[0x1B, 0x40, 0x1B, 0x61, 0x01];
    out.addAll(_text(outlet.toUpperCase()));
    out.addAll([10]);
    out.addAll(_text('BUKTI PENGAMBILAN'));
    out.addAll([10]);
    out.addAll(_text('PAKET SURPRISE'));
    out.addAll([10, 0x1B, 0x61, 0x00]);
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    out.addAll(_text('No: $transactionId'));
    out.addAll([10]);
    out.addAll(_text('Pelanggan: $customer'));
    out.addAll([10]);
    out.addAll(_text('WhatsApp: $phone'));
    out.addAll([10]);
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    for (final item in items) {
      final name = (item['name'] ?? item['NAMA_PRODUK'] ?? item['NAMA_MENU'] ?? 'Menu').toString();
      final qty = num.tryParse((item['qty'] ?? item['QTY'] ?? 1).toString()) ?? 1;
      out.addAll(_text(name.length > cols ? name.substring(0, cols) : name));
      out.addAll([10]);
      out.addAll(_text('Jumlah: ${qty.toStringAsFixed(0)}'));
      out.addAll([10]);
    }
    out.addAll(_text(List.filled(cols, '-').join()));
    out.addAll([10]);
    out.addAll(_text('Jadwal: $pickupDate $pickupTime'));
    out.addAll([10]);
    out.addAll(_text('Status: SUDAH DIAMBIL'));
    out.addAll([10]);
    out.addAll(_text('Diserahkan oleh: $staff'));
    out.addAll([10, 10, 0x1B, 0x61, 0x01]);
    out.addAll(_text('Terima kasih'));
    out.addAll([10, 10, 10, 10]);
    final ok = await PrintBluetoothThermal.writeBytes(out);
    if (!ok) throw Exception('Gagal mengirim bukti pengambilan ke printer.');
  }

  String _rupiah(num value) {
    final s = value.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      b.write(s[i]);
      final remain = s.length - i - 1;
      if (remain > 0 && remain % 3 == 0) b.write('.');
    }
    return 'Rp${b.toString()}';
  }
}

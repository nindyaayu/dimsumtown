import 'dart:async';
import 'dart:ui' as ui;
import 'dart:typed_data';
import 'dart:math' as math;
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';
import 'services/api_service.dart';
import 'services/printer_service.dart';
import 'services/local_store.dart';


final Map<ScaffoldMessengerState, Timer> _topNoticeTimers = {};

const String _soundEnabledKey = 'dimsumtown_sound_enabled';

class PosSound {
  PosSound._();

  static bool enabled = true;
  static bool _busy = false;
  static final AudioPlayer _player = AudioPlayer();

  static Future<void> loadSetting() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      enabled = prefs.getBool(_soundEnabledKey) ?? true;
    } catch (_) {}
  }

  static Future<void> setEnabled(bool value) async {
    enabled = value;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_soundEnabledKey, value);
    } catch (_) {}
    if (value) {
      await play('tap');
    } else {
      try { await _player.stop(); } catch (_) {}
    }
  }

  static Uint8List _makeTone(double frequency, int durationMs) {
    const sampleRate = 44100;
    final samples = (sampleRate * durationMs / 1000).round();
    final data = ByteData(44 + samples * 2);
    void ascii(int offset, String value) {
      for (var i = 0; i < value.length; i++) {
        data.setUint8(offset + i, value.codeUnitAt(i));
      }
    }

    ascii(0, 'RIFF');
    data.setUint32(4, 36 + samples * 2, Endian.little);
    ascii(8, 'WAVE');
    ascii(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 1, Endian.little);
    data.setUint32(24, sampleRate, Endian.little);
    data.setUint32(28, sampleRate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    ascii(36, 'data');
    data.setUint32(40, samples * 2, Endian.little);

    for (var i = 0; i < samples; i++) {
      final t = i / sampleRate;
      final edge = (i / (sampleRate * 0.012)).clamp(0.0, 1.0) *
          ((samples - i) / (sampleRate * 0.018)).clamp(0.0, 1.0);
      final wave = (0.34 * edge * 32767 * math.sin(2 * math.pi * frequency * t)).round();
      data.setInt16(44 + i * 2, wave, Endian.little);
    }
    return data.buffer.asUint8List();
  }

  static Future<void> play(String kind) async {
    if (!enabled || _busy) return;
    _busy = true;
    final patterns = <String, List<double>>{
      'tap': [880],
      'new_order': [880, 880, 1175],
      'success': [660, 990],
      'failed': [330, 260],
      'status': [740],
      'overdue': [330, 880, 330],
    };
    final pattern = patterns[kind] ?? patterns['tap']!;
    try {
      await _player.setVolume(1.0);
      for (final frequency in pattern) {
        if (!enabled) break;
        await _player.play(BytesSource(_makeTone(frequency, 180)));
        await Future<void>.delayed(const Duration(milliseconds: 240));
      }
    } catch (_) {
      // Audio errors must never interrupt cashier or order processing.
    } finally {
      _busy = false;
    }
  }
}

void _showTopNotice(BuildContext context, SnackBar notice) {
  final messenger = ScaffoldMessenger.of(context);
  _topNoticeTimers.remove(messenger)?.cancel();
  messenger.hideCurrentMaterialBanner();
  messenger.showMaterialBanner(
    MaterialBanner(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      leading: const Icon(Icons.notifications_active_outlined),
      content: notice.content,
      actions: [
        if (notice.action != null)
          TextButton(
            onPressed: () {
              messenger.hideCurrentMaterialBanner();
              notice.action!.onPressed();
            },
            child: Text(notice.action!.label),
          ),
        IconButton(
          tooltip: 'Tutup notifikasi',
          onPressed: () {
            _topNoticeTimers.remove(messenger)?.cancel();
            messenger.hideCurrentMaterialBanner();
          },
          icon: const Icon(Icons.close),
        ),
      ],
    ),
  );
  _topNoticeTimers[messenger] = Timer(const Duration(seconds: 4), () {
    messenger.hideCurrentMaterialBanner();
    _topNoticeTimers.remove(messenger);
  });
}

void main() => runApp(const DimsumtownApp());

String formatRupiah(dynamic value) {
  final n = (num.tryParse(value?.toString() ?? '') ?? 0).round();
  final digits = n.abs().toString();
  final formatted = digits.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => '.');
  return 'Rp ${n < 0 ? '-' : ''}$formatted';
}

class DimsumtownApp extends StatelessWidget {
  const DimsumtownApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'DIMSUMTOWN POS',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFB4532A)),
          scaffoldBackgroundColor: const Color(0xFFF7F5F2),
          cardTheme: const CardThemeData(
            elevation: 0,
            color: Colors.white,
            margin: EdgeInsets.zero,
          ),
        ),
        home: const PosHome(),
      );
}

class PosHome extends StatefulWidget {
  const PosHome({super.key});
  @override
  State<PosHome> createState() => _PosHomeState();
}

class _PosHomeState extends State<PosHome> {
  final api = PosApi();
  final printer = PrinterService();
  List<Map<String, dynamic>> products = [];
  List<Map<String, dynamic>> promos = [];
  List<Map<String, dynamic>> cart = [];
  String? selectedPromoId;
  List<String> staff = [];
  String selectedStaff = '';
  String category = 'Semua';
  String menuSearch = '';
  String outlet = 'DIMSUMTOWN';
  bool loading = false;
  String? error;
  int selectedTab = 0;
  Timer? _orderAlarmTimer;
  Timer? _syncRetryTimer;
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
  bool _syncRunning = false;
  Timer? _beepTimer;
  bool _isAlarmRinging = false;
  final Set<String> _knownNewOrderIds = {};
  final Set<String> _warnedOverdue = {};
  bool _firstAlarmSnapshot = true;
  bool _alarmCheckRunning = false;
  String? ownerToken;
  bool get isOwner => ownerToken != null && ownerToken!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    PosSound.loadSetting().then((_) { if (mounted) setState(() {}); });
    _loadLocal();
    _startOrderAlarm();
    _syncRetryTimer = Timer.periodic(const Duration(seconds: 20), (_) => _syncOutbox());
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((states) {
      if (states.any((s) => s != ConnectivityResult.none)) _syncOutbox();
    });
  }

  @override
  void dispose() {
    _orderAlarmTimer?.cancel();
    _syncRetryTimer?.cancel();
    _connectivitySubscription?.cancel();
    _beepTimer?.cancel();
    super.dispose();
  }

  void _startOrderAlarm() {
    _orderAlarmTimer?.cancel();
    _orderAlarmTimer = Timer.periodic(const Duration(seconds: 8), (_) => _checkNewOrders());
  }

  Future<void> _checkNewOrders() async {
    if (_alarmCheckRunning) return;
    _alarmCheckRunning = true;
    try {
      final data = await api.call('getCashierOrders');
      final rows = (data['orders'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      final fresh = rows.where((o) =>
        (o['STATUS_PESANAN'] ?? 'BARU').toString().toUpperCase() == 'BARU' &&
        (o['ID_TRANSAKSI'] ?? '').toString().isNotEmpty &&
        !_knownNewOrderIds.contains(o['ID_TRANSAKSI'].toString())
      ).toList();
      for (final order in rows) {
        if ((order['STATUS_PESANAN'] ?? '').toString().toUpperCase() == 'BARU') {
          _knownNewOrderIds.add(order['ID_TRANSAKSI'].toString());
        }
      }
      final suppressInitialNewOrderAlert = _firstAlarmSnapshot;
      _firstAlarmSnapshot = false;
      final now = DateTime.now();
      final cfg = data['config'] is Map ? Map<String, dynamic>.from(data['config']) : <String, dynamic>{};
      final overdue = <String>[];
      final activeOverdue = <String>[];
      for (final order in rows) {
        final id = (order['ID_TRANSAKSI'] ?? '').toString();
        final status = (order['STATUS_PESANAN'] ?? 'BARU').toString().toUpperCase();
        final stamp = DateTime.tryParse((status == 'BARU' ? order['WAKTU'] : status == 'DIPROSES' ? order['WAKTU_MULAI_PROSES'] : status == 'SIAP DIAMBIL' ? order['WAKTU_SIAP_DIAMBIL'] : '').toString());
        final limit = status == 'BARU' ? (int.tryParse('${cfg['alertBaruMinutes'] ?? 10}') ?? 10) : status == 'DIPROSES' ? (int.tryParse('${cfg['alertProsesMinutes'] ?? 30}') ?? 30) : status == 'SIAP DIAMBIL' ? (int.tryParse('${cfg['alertSiapMinutes'] ?? 15}') ?? 15) : 0;
        if (id.isEmpty || stamp == null || limit == 0) continue;
        final elapsed = now.difference(stamp).inMinutes;
        final key = '$id|$status';
        if (elapsed >= limit) {
          activeOverdue.add('$id ($status ${elapsed} menit)');
          if (!_warnedOverdue.contains(key)) {
            _warnedOverdue.add(key);
            overdue.add('$id ($status ${elapsed} menit)');
          }
        }
      }
      if (activeOverdue.isNotEmpty) {
        if (!_isAlarmRinging) {
          _isAlarmRinging = true;
          PosSound.play('overdue');
          _beepTimer?.cancel();
          _beepTimer = Timer.periodic(const Duration(milliseconds: 1300), (_) {
            if (mounted && _isAlarmRinging) PosSound.play('overdue');
          });
        }
      } else {
        _isAlarmRinging = false;
        _beepTimer?.cancel();
        _beepTimer = null;
        _warnedOverdue.clear();
      }
      if (_warnedOverdue.length > 500) _warnedOverdue.clear();
      if (((!suppressInitialNewOrderAlert && fresh.isNotEmpty) || overdue.isNotEmpty) && mounted) {
        PosSound.play(overdue.isNotEmpty ? 'overdue' : 'new_order');
        final message = [
          if (!suppressInitialNewOrderAlert && fresh.isNotEmpty) '${fresh.length} pesanan baru masuk',
          if (overdue.isNotEmpty) 'Melewati batas: ${overdue.join(', ')}',
        ].join(' · ');
        _showTopNotice(context, 
          SnackBar(content: Text(message), action: SnackBarAction(label: 'Lihat', onPressed: () => setState(() => selectedTab = 1)), duration: const Duration(seconds: 10)),
        );
      }
    } catch (_) {
      // Polling alarm is best-effort; it must not interrupt cashier work.
    } finally {
      _alarmCheckRunning = false;
    }
  }

  Future<void> _loadLocal() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      outlet = p.getString('outlet_name') ?? 'DIMSUMTOWN';
    });
    if ((await api.url).isNotEmpty) await _refresh();
  }

  Future<void> _refresh() async {
    setState(() { loading = true; error = null; });
    try {
      final data = await api.call('getCashierMasterData');
      final menu = (data['menu'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final names = (data['staff'] as List? ?? []).map((e) => e.toString()).toList();
      final promoRows = (data['promos'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      if (!mounted) return;
      setState(() {
        products = menu;
        promos = promoRows;
        if (selectedPromoId != null && !promoRows.any((p) => p['ID_PROMO'].toString() == selectedPromoId)) selectedPromoId = null;
        staff = names;
        if (selectedStaff.isEmpty && names.isNotEmpty) selectedStaff = names.first;
        outlet = (data['config'] is Map ? data['config']['outlet'] : null)?.toString() ?? outlet;
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<String> get categories {
    final values = products.map((e) => (e['KATEGORI'] ?? 'Lainnya').toString()).toSet().toList()..sort();
    return ['Semua', ...values];
  }

  List<Map<String, dynamic>> get visibleProducts => products.where((p) {
      final categoryMatch = category == 'Semua' || (p['KATEGORI'] ?? 'Lainnya').toString() == category;
      final q = menuSearch.trim().toUpperCase();
      final nameMatch = q.isEmpty || (p['NAMA'] ?? '').toString().toUpperCase().contains(q);
      return categoryMatch && nameMatch;
    }).toList();

  Map<String, dynamic>? get selectedPromo {
    for (final p in promos) {
      if (p['ID_PROMO']?.toString() == selectedPromoId) return p;
    }
    return null;
  }

  bool get isSurprisePromo => (selectedPromo?['JENIS_PROMO'] ?? '').toString().toUpperCase() == 'SURPRISE';

  List<Map<String, dynamic>> get promoItems =>
      (selectedPromo?['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

  int get displayedItemCount => cart.length + promoItems.length;

  List<Map<String, dynamic>> get checkoutItems {
    if (isSurprisePromo || selectedPromo == null) {
      return cart.map((e) => {'sku': e['SKU'], 'qty': e['qty']}).toList();
    }
    final quantities = <String, int>{};
    for (final row in promoItems) {
      final sku = row['SKU']?.toString() ?? '';
      quantities[sku] = (quantities[sku] ?? 0) +
          (int.tryParse(row['QTY']?.toString() ?? '') ?? 1);
    }
    for (final row in cart) {
      final sku = row['SKU']?.toString() ?? '';
      quantities[sku] = (quantities[sku] ?? 0) +
          ((row['qty'] as int?) ?? 0);
    }
    return quantities.entries.map((e) => {'sku': e.key, 'qty': e.value}).toList();
  }

  num get total {
    num value = cart.fold<num>(0, (sum, item) =>
        sum + (num.tryParse(item['HARGA']?.toString() ?? '') ?? 0) * (item['qty'] as int));
    final promo = selectedPromo;
    if (promo == null) return value;
    if (isSurprisePromo) return (num.tryParse(promo['HARGA_PAKET']?.toString() ?? '') ?? 0) + value;
    final rows = (promo['items'] as List? ?? []).whereType<Map>();
    for (final row in rows) {
      final qty = num.tryParse(row['QTY']?.toString() ?? '') ?? 0;
      final role = (row['PERAN'] ?? '').toString().toUpperCase();
      final offer = (row['JENIS_PENAWARAN'] ?? '').toString().toUpperCase();
      final normal = num.tryParse(row['HARGA_NORMAL']?.toString() ?? '') ?? 0;
      final special = num.tryParse(row['HARGA_PROMO']?.toString() ?? '') ?? normal;
      value += qty * (role == 'BONUS' ? 0 : offer == 'HARGA_KHUSUS' ? special : normal);
    }
    return value;
  }

  void _add(Map<String, dynamic> product) {
    if (isSurprisePromo) {
      _message('Paket Surprise dibeli sebagai paket tersendiri. Hapus promo Surprise jika ingin menambah menu lain.');
      return;
    }
    setState(() {
      final sku = product['SKU'].toString();
      final i = cart.indexWhere((e) => e['SKU'].toString() == sku);
      if (i >= 0) cart[i]['qty'] = (cart[i]['qty'] as int) + 1;
      else cart.add({...product, 'qty': 1});
    });
  }

  void _qty(int index, int delta) {
    setState(() {
      final next = (cart[index]['qty'] as int) + delta;
      if (next <= 0) cart.removeAt(index); else cart[index]['qty'] = next;
    });
  }


  Future<void> _checkout() async {
    if (cart.isEmpty && selectedPromo == null) return;
    if (selectedStaff.isEmpty) {
      _message('Pilih nama petugas terlebih dahulu.');
      return;
    }
    final customer = TextEditingController();
    final phone = TextEditingController();
    final note = TextEditingController();
    final paid = TextEditingController();
    String method = 'Tunai';
    String paymentStatus = 'SUDAH DIBAYAR';
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, setDialog) => AlertDialog(
        title: const Text('Pembayaran'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: customer, textCapitalization: TextCapitalization.characters, decoration: InputDecoration(labelText: isSurprisePromo ? 'Nama pelanggan *' : 'Nama pelanggan (opsional)', hintText: 'Nama pelanggan')),
          if (isSurprisePromo || selectedPromo != null) ...[
            const SizedBox(height: 10),
            TextField(controller: phone, keyboardType: TextInputType.phone, decoration: InputDecoration(labelText: isSurprisePromo ? 'Nomor WhatsApp *' : 'Nomor WhatsApp (opsional)', hintText: 'Contoh: 081234567890')),
          ], 
          const SizedBox(height: 10),
          TextField(controller: note, maxLines: 2, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Catatan pesanan (opsional)', hintText: 'Contoh: tanpa saus, ambil jam 15.00', helperText: 'Catatan akan tersimpan bersama transaksi')),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: method,
            decoration: const InputDecoration(labelText: 'Metode pembayaran'),
            items: ['Tunai', 'QRIS', 'Transfer'].map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
            onChanged: (v) => setDialog(() { method = v ?? 'Tunai'; paid.clear(); }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: paymentStatus,
            decoration: const InputDecoration(labelText: 'Status pembayaran'),
            items: const [DropdownMenuItem(value: 'SUDAH DIBAYAR', child: Text('Sudah Dibayar')), DropdownMenuItem(value: 'BELUM DIBAYAR', child: Text('Belum Dibayar'))],
            onChanged: (v) => setDialog(() => paymentStatus = v ?? 'SUDAH DIBAYAR'),
          ),
          if (paymentStatus == 'SUDAH DIBAYAR' && method == 'Tunai') TextField(controller: paid, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Uang diterima', hintText: 'Isi nominal uang dari pelanggan')),
          const SizedBox(height: 8),
          Align(alignment: Alignment.centerLeft, child: Text('Total: ${formatRupiah(total)}', style: const TextStyle(fontWeight: FontWeight.bold))),
          if (selectedPromo != null) Align(alignment: Alignment.centerLeft, child: Text('Promo: ${selectedPromo!['NAMA_PROMO']}', style: const TextStyle(color: Color(0xFFB4532A)))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Simpan transaksi')),
        ],
      )),
    );
    if (ok != true) return;
    if (isSurprisePromo && (customer.text.trim().isEmpty || phone.text.replaceAll(RegExp(r'\D'), '').length < 8)) {
      _message('Nama pelanggan dan nomor WhatsApp wajib diisi untuk Paket Surprise.');
      return;
    }
    customer.text = customer.text.trim().toUpperCase();
    note.text = note.text.trim().toUpperCase();
    final amount = num.tryParse(paid.text.replaceAll('.', '').replaceAll(',', '')) ?? 0;
    if (paymentStatus == 'SUDAH DIBAYAR' && method == 'Tunai' && (amount <= 0 || amount < total)) {
      _message('Uang diterima kurang dari total.');
      return;
    }
    setState(() => loading = true);
    try {
      final now = DateTime.now();
      final txId = 'DT-${now.toUtc().millisecondsSinceEpoch}-${now.microsecondsSinceEpoch.remainder(1000000).toString().padLeft(6,'0')}';
      final savedCart = cart.map((e) => {...e}).toList();
      final savedItems = isSurprisePromo
          ? promoItems.map((e) => <String,dynamic>{'NAMA_PRODUK':e['NAMA_MENU'] ?? e['NAMA'] ?? 'Menu Surprise','QTY':e['QTY'] ?? 1,'HARGA':0,'TOTAL_BARIS':0,'CATATAN':'HAK SURPRISE'}).toList()
          : (selectedPromo == null
              ? savedCart.map((e) => <String,dynamic>{'NAMA_PRODUK':e['NAMA'],'QTY':e['qty'],'HARGA':e['HARGA'],'TOTAL_BARIS':(num.tryParse(e['HARGA'].toString()) ?? 0)*(e['qty'] as int)}).toList()
              : checkoutItems.map((e) {
                  final product=products.firstWhere((p)=>p['SKU'].toString()==e['sku'].toString(),orElse:()=>{});
                  final qty=int.tryParse(e['qty'].toString()) ?? 1;
                  final price=num.tryParse(product['HARGA']?.toString() ?? '') ?? 0;
                  return <String,dynamic>{'NAMA_PRODUK':product['NAMA'] ?? e['sku'],'QTY':qty,'HARGA':price,'TOTAL_BARIS':price*qty};
                }).toList());
      final paidAmount = paymentStatus == 'BELUM DIBAYAR' ? 0 : (method == 'Tunai' ? amount : total);
      final changeAmount = paymentStatus == 'BELUM DIBAYAR' ? 0 : (paidAmount > total ? paidAmount-total : 0);
      final customerName=customer.text.trim().isEmpty?'Pelanggan umum':customer.text.trim();
      final localTransaction=<String,dynamic>{
        'ID_TRANSAKSI':txId,'WAKTU':now.toIso8601String(),'JENIS':'OFFLINE','PLATFORM':'KASIR ANDROID','KODE_PESANAN':txId,
        'NAMA_PELANGGAN':customerName,'NO_TELEPON':phone.text.trim(),'SUBTOTAL':total,'DISKON':0,'TOTAL':total,
        'METODE_BAYAR':method,'STATUS_BAYAR':paymentStatus,
        'STATUS_PESANAN':isSurprisePromo?'MENUNGGU_SINKRONISASI_SURPRISE':'MENUNGGU_SINKRONISASI',
        'CATATAN':note.text.trim(),'DIBUAT_OLEH':selectedStaff,'MODE_PENGERJAAN':isSurprisePromo?'KEEP_SURPRISE':'ANTREAN',
        'UANG_DITERIMA':paidAmount,'KEMBALIAN':changeAmount,'KODE_PROMO':selectedPromo == null ? '' : selectedPromo!['KODE_PROMO'] ?? '',
        'NAMA_PROMO':selectedPromo == null ? '' : selectedPromo!['NAMA_PROMO'] ?? '','items':savedItems,
      };
      final payload=<String,dynamic>{
        'clientTransactionId':txId,'transactionId':txId,'customer':customerName,'phone':phone.text.trim(),
        'promoId':selectedPromoId,'note':note.text.trim(),'createdBy':selectedStaff,'method':method,
        'amountReceived':paidAmount,'paymentStatus':paymentStatus,'items':isSurprisePromo?<Map<String,dynamic>>[]:checkoutItems,
      };
      await PosLocalStore.instance.saveSale(id:txId,transaction:localTransaction,action:'saveCashierOrder',payload:payload);
      final prefs=await SharedPreferences.getInstance();
      final auto=prefs.getBool('auto_print') ?? true;
      if(!mounted)return;
      setState(() { cart.clear(); selectedPromoId = null; });
      PosSound.play('success');
      _showReceiptPreview(transactionId:txId,customer:customerName,phone:phone.text.trim(),note:note.text.trim(),items:savedItems,total:total,paid:paidAmount,change:changeAmount,method:method,paymentStatus:paymentStatus,staffName:selectedStaff);
      _message('Transaksi $txId tersimpan di perangkat. Sinkronisasi berjalan otomatis.');
      if(auto){
        _printSavedReceipt(prefs:prefs,transactionId:txId,items:savedItems,total:total,paid:paidAmount,change:changeAmount,method:method,paymentStatus:paymentStatus,phone:phone.text.trim(),staffName:selectedStaff,customerName:customerName,noteText:note.text.trim());
      }
      unawaited(_syncOutbox());
    } catch (e) {
      PosSound.play('failed');
      _message(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _syncOutbox() async {
    if (_syncRunning) return;
    _syncRunning = true;
    try {
    final queued=await PosLocalStore.instance.list();
    for(final item in queued.where((e)=>e.status=='pending'||e.status=='failed')){
      if (item.error?.contains('ID server berbeda') == true) {
        await PosLocalStore.instance.mark(item.id,'blocked',error:item.error);
        continue;
      }
      if (!await PosLocalStore.instance.claim(item.id)) continue;
      try{
        final result=await api.call(item.action,item.payload);
        final serverId=(result['id']??item.id).toString();
        if(serverId!=item.id) {
          await PosLocalStore.instance.mark(item.id,'blocked',error:'ID server berbeda ($serverId). Perbarui/deploy Apps Script sebelum mengirim ulang.');
          continue;
        }
        if(item.payload['promoId'] != null && item.payload['promoId'].toString().isNotEmpty) {
          final promo = promos.where((p)=>p['ID_PROMO'].toString()==item.payload['promoId'].toString()).firstOrNull;
          if(promo != null && (promo['JENIS_PROMO'] ?? '').toString().toUpperCase()=='SURPRISE') {
            await PosLocalStore.instance.mark(item.id,'synced_surprise_rights_created');
            continue;
          }
        }
        await PosLocalStore.instance.mark(item.id,'synced');
      }catch(e){await PosLocalStore.instance.mark(item.id,'failed',error:e.toString());}
    }
    } finally { _syncRunning = false; }
  }

  Future<void> _printSavedReceipt({
    required SharedPreferences prefs,
    required String transactionId,
    required List<Map> items,
    required num total,
    required num paid,
    required num change,
    required String method,
    required String paymentStatus,
    required String phone,
    required String staffName,
    required String customerName,
    required String noteText,
  }) async {
    try {
      final connected = await printer.isConnected;
      if (!connected) {
        final mac = prefs.getString('printer_mac');
        if (mac == null || mac.isEmpty) {
          throw Exception('Printer belum dipilih. Hubungkan printer di Pengaturan POS.');
        }
        await printer.connect(mac);
      }
      await printer.printReceipt(
        mac: prefs.getString('printer_mac'),
        paperMm: prefs.getInt('paper_mm') ?? 58,
        outlet: outlet,
        transactionId: transactionId,
        customer: customerName,
        note: noteText,
        items: items.map((e) => {
          'name': e['NAMA_PRODUK'] ?? e['NAMA'] ?? 'Menu',
          'qty': e['QTY'] ?? e['qty'] ?? 1,
          'price': e['HARGA'] ?? 0,
          'lineTotal': e['TOTAL_BARIS'] ?? 0,
        }).toList(),
        total: total,
        paid: paid,
        change: change,
        paymentMethod: method,
        paymentStatus: paymentStatus,
        phone: phone,
        staff: staffName,
      );
      if (mounted) _message('Struk $transactionId berhasil dicetak.');
    } catch (e) {
      if (mounted) _message('Transaksi tersimpan. Cetak struk gagal: ${e.toString().replaceFirst('Exception: ', '')}');
    }
  }

  void _showReceiptPreview({
    required String transactionId,
    required String customer,
    required String phone,
    required String note,
    required List<Map> items,
    required num total,
    required num paid,
    required num change,
    required String method,
    required String paymentStatus,
    required String staffName,
  }) {
    final receiptKey = GlobalKey();
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Struk transaksi'),
        content: SizedBox(
          width: 380,
          child: RepaintBoundary(
            key: receiptKey,
            child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Center(child: Text(outlet, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18))),
                const Center(child: Text('STRUK PEMBELIAN')),
                const Divider(),
                Text('No: $transactionId'),
                Text('Pelanggan: $customer'),
                if (phone.trim().isNotEmpty) Text('WhatsApp: $phone'),
                Text('Kasir: $staffName'),
                if (note.isNotEmpty) Text('Catatan: $note'),
                const Divider(),
                ...items.map((item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(children: [
                    Expanded(child: Text('${item['NAMA_PRODUK'] ?? item['NAMA'] ?? 'Menu'} x${item['QTY'] ?? item['qty'] ?? 1}')),
                    Text(formatRupiah(item['TOTAL_BARIS'])),
                  ]),
                )),
                const Divider(),
                _receiptLine('TOTAL', total),
                Text('STATUS: $paymentStatus', style: TextStyle(fontWeight: FontWeight.w900, color: paymentStatus == 'BELUM DIBAYAR' ? Colors.red : Colors.green)),
                if (paymentStatus == 'SUDAH DIBAYAR') ...[_receiptLine('DIBAYAR', paid), _receiptLine('KEMBALIAN', change)],
                Text('Metode: $method'),
                const SizedBox(height: 8),
                const Center(child: Text('Terima kasih')),
              ],
            ),
          ),
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              try {
                final boundary = receiptKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
                if (boundary == null) throw Exception('Tampilan struk belum siap.');
                final image = await boundary.toImage(pixelRatio: 3);
                final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
                image.dispose();
                if (bytes == null) throw Exception('Gagal membuat gambar struk.');
                await Share.shareXFiles(
                  [XFile.fromData(bytes.buffer.asUint8List(), mimeType: 'image/png', name: 'Struk-DIMSUMTOWN-$transactionId.png')],
                  subject: 'Struk DIMSUMTOWN $transactionId',
                  text: 'Struk transaksi DIMSUMTOWN $transactionId',
                );
              } catch (e) {
                _message('Gagal membagikan gambar struk: ${e.toString()}');
              }
            },
            icon: const Icon(Icons.share),
            label: const Text('Bagikan PNG'),
          ),
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Tutup')),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(dialogContext);
              final p = await SharedPreferences.getInstance();
              await _printSavedReceipt(
                prefs: p, transactionId: transactionId, items: items,
                total: total, paid: paid, change: change, method: method,
                paymentStatus: paymentStatus, phone: phone,
                staffName: staffName, customerName: customer, noteText: note,
              );
            },
            icon: const Icon(Icons.print),
            label: const Text('Cetak ulang'),
          ),
        ],
      ),
    );
  }

  Widget _receiptLine(String label, num value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      Text(formatRupiah(value), style: const TextStyle(fontWeight: FontWeight.w700)),
    ]),
  );

  void _message(String text) {
    if (!mounted) return;
    _showTopNotice(context, SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 850;
    return Scaffold(
      appBar: AppBar(
        title: Row(children: [
          Container(width: 36, height: 36, decoration: BoxDecoration(color: Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(11)), child: const Icon(Icons.rice_bowl, color: Colors.white)),
          const SizedBox(width: 10),
          const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('DIMSUMTOWN', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
            Text('POINT OF SALE', style: TextStyle(fontSize: 10, letterSpacing: 1.5)),
          ]),
        ]),
        actions: [
          IconButton(
            onPressed: () async {
              await PosSound.setEnabled(!PosSound.enabled);
              if (mounted) setState(() {});
            },
            icon: Icon(PosSound.enabled ? Icons.volume_up_rounded : Icons.volume_off_rounded),
            tooltip: PosSound.enabled ? 'Matikan suara' : 'Aktifkan suara',
          ),
          IconButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SyncQueuePage(api: api))),
            icon: const Icon(Icons.cloud_upload_outlined),
            tooltip: 'Sinkronisasi transaksi',
          ),
          IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh), tooltip: 'Muat ulang'),
          if (isOwner)
            IconButton(
              onPressed: () => setState(() { ownerToken = null; if (selectedTab == 4) selectedTab = 0; }),
              icon: const Icon(Icons.logout),
              tooltip: 'Keluar Owner',
            )
          else
            IconButton(onPressed: _ownerLogin, icon: const Icon(Icons.admin_panel_settings_outlined), tooltip: 'Login Owner'),
          IconButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsPage(api: api, printer: printer))).then((_) => _loadLocal()), icon: const Icon(Icons.settings_outlined), tooltip: 'Pengaturan'),
          const SizedBox(width: 8),
        ],
      ),
      body: selectedTab == 1
          ? OrdersPage(api: api)
          : selectedTab == 2
              ? PromoRightsPage(api: api, staff: selectedStaff)
              : selectedTab == 3 && isOwner
                      ? OwnerDashboardPage(api: api, ownerToken: ownerToken!)
          : loading && products.isEmpty
              ? const Center(child: CircularProgressIndicator())
              : error != null && products.isEmpty
                  ? _connectionError()
                  : wide ? _wideLayout() : _mobileLayout(),
      bottomNavigationBar: SafeArea(
        child: NavigationBar(
              selectedIndex: selectedTab,
              onDestinationSelected: (index) => setState(() => selectedTab = index),
              destinations: [
                const NavigationDestination(icon: Icon(Icons.point_of_sale_outlined), selectedIcon: Icon(Icons.point_of_sale), label: 'Kasir'),
                const NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Pesanan'),
                const NavigationDestination(icon: Icon(Icons.search_outlined), selectedIcon: Icon(Icons.search), label: 'Cari Hak'),
                if (isOwner)
                  const NavigationDestination(icon: Icon(Icons.dashboard_outlined), selectedIcon: Icon(Icons.dashboard), label: 'Owner'),
              ],
        ),
      ),
    );
  }

  Future<void> _ownerLogin() async {
    final pin = TextEditingController();
    final accepted = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Login Owner'),
        content: TextField(
          controller: pin,
          autofocus: true,
          obscureText: true,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: 'PIN Owner', hintText: 'Masukkan PIN Owner'),
          onSubmitted: (_) => Navigator.pop(ctx, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Masuk')),
        ],
      ),
    );
    if (accepted != true) { pin.dispose(); return; }
    try {
      final result = await api.call('ownerLogin', {'pin': pin.text.trim()});
      final token = result['token']?.toString() ?? '';
      if (token.isEmpty) throw Exception('Sesi Owner tidak diterima server.');
      if (!mounted) return;
      setState(() { ownerToken = token; selectedTab = 4; });
      _message('Login Owner berhasil.');
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      pin.dispose();
    }
  }

  Widget _connectionError() => Center(child: ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 420),
    child: Card(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.cloud_off, size: 48),
      const SizedBox(height: 12),
      const Text('Belum terhubung ke database', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      Text(error ?? 'Atur URL Web App dan token API terlebih dahulu.', textAlign: TextAlign.center),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SettingsPage(api: api, printer: printer))), icon: const Icon(Icons.settings), label: const Text('Buka pengaturan')),
    ]))),
  ));

  Widget _wideLayout() => Row(children: [
    Expanded(flex: 7, child: _catalog()),
    SizedBox(width: 380, child: _cartPanel()),
  ]);

  Widget _mobileLayout() => Column(children: [
    Expanded(child: _catalog()),
    SafeArea(top: false, child: _cartPanel(compact: true)),
  ]);

  Widget _catalog() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
    Padding(padding: const EdgeInsets.fromLTRB(18, 16, 18, 8), child: Row(children: [
      const Expanded(child: Text('Pilih menu', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
      if (staff.isNotEmpty) SizedBox(width: 180, child: DropdownButtonFormField<String>(
        value: selectedStaff,
        isDense: true,
        decoration: const InputDecoration(labelText: 'Petugas', border: OutlineInputBorder()),
        items: staff.map((e) => DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))).toList(),
        onChanged: (v) => setState(() => selectedStaff = v ?? ''),
      )),
    ])),
    Padding(padding: const EdgeInsets.symmetric(horizontal: 14), child: TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), labelText: 'Cari nama menu', hintText: 'Ketik nama menu...'), onChanged: (v) => setState(() => menuSearch = v))),
    SizedBox(height: 48, child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 14), children: categories.map((c) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: ChoiceChip(label: Text(c), selected: category == c, onSelected: (_) => setState(() => category = c)),
    )).toList())),
    Expanded(child: GridView.builder(
      padding: const EdgeInsets.all(14),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: MediaQuery.sizeOf(context).width > 1100 ? 4 : MediaQuery.sizeOf(context).width > 700 ? 3 : 2,
        childAspectRatio: 1.38, crossAxisSpacing: 12, mainAxisSpacing: 12,
      ),
      itemCount: visibleProducts.length,
      itemBuilder: (context, i) {
        final p = visibleProducts[i];
        return InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => _add(p),
          child: Card(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Colors.brown.withOpacity(.08))), child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Container(width: 38, height: 38, decoration: BoxDecoration(color: const Color(0xFFFFE8D9), borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.rice_bowl, color: Color(0xFFB4532A))),
            Text((p['NAMA'] ?? 'Menu').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
            Row(children: [
              Expanded(child: Text(formatRupiah(p['HARGA']), style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFFB4532A)))),
              const Icon(Icons.add_circle, color: Color(0xFFB4532A)),
            ]),
          ]))),
        );
      },
    )),
  ]);

  Widget _cartPanel({bool compact = false}) => Container(
    decoration: BoxDecoration(color: Colors.white, border: Border(left: BorderSide(color: Colors.black.withOpacity(.06)), top: compact ? BorderSide(color: Colors.black.withOpacity(.08)) : BorderSide.none)),
    child: Column(mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max, children: [
      Padding(padding: const EdgeInsets.all(16), child: Row(children: [
        const Expanded(child: Text('Pesanan', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        Text('${displayedItemCount} item', style: const TextStyle(color: Colors.black54)),
        IconButton(onPressed: () => setState(() { cart.clear(); selectedPromoId = null; }), icon: const Icon(Icons.delete_outline), tooltip: 'Kosongkan'),
      ])),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: DropdownButtonFormField<String?>(
          value: selectedPromoId,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Promo / Paket Surprise', prefixIcon: Icon(Icons.local_offer_outlined)),
          hint: const Text('Tanpa promo'),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('Tanpa promo')),
            ...promos.map((p) => DropdownMenuItem<String?>(
              value: p['ID_PROMO']?.toString(),
              child: Text('${p['KODE_PROMO'] ?? ''} · ${p['NAMA_PROMO'] ?? 'Promo'}', overflow: TextOverflow.ellipsis),
            )),
          ],
          onChanged: (value) => setState(() {
            selectedPromoId = value;
            if ((promos.firstWhere((p) => p['ID_PROMO']?.toString() == value, orElse: () => {})['JENIS_PROMO'] ?? '').toString().toUpperCase() == 'SURPRISE') cart.clear();
          }),
        ),
      ),
      if (selectedPromo != null)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: const Color(0xFFFFF1E8), borderRadius: BorderRadius.circular(10)),
            child: Text(isSurprisePromo
              ? 'Paket Surprise · Hak menu disimpan untuk dijadwalkan pengambilannya.'
              : 'Promo aktif · ${(selectedPromo!['items'] as List? ?? []).length} komponen menu.',
              style: const TextStyle(fontSize: 12, color: Color(0xFF8C482B))),
          ),
        ),
      if (compact)
        SizedBox(height: 104, child: _cartItems())
      else
        Expanded(child: _cartItems()),
      Padding(padding: const EdgeInsets.fromLTRB(16, 10, 16, 16), child: Column(children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Total pembayaran', style: TextStyle(color: Colors.black54)),
          Text(formatRupiah(total), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
        ]),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity, height: 50, child: FilledButton.icon(
          onPressed: (cart.isEmpty && selectedPromo == null) || loading ? null : _checkout,
          icon: const Icon(Icons.point_of_sale),
          label: Text(loading ? 'Memproses...' : 'Bayar · ${formatRupiah(total)}'),
        )),

      ])),
    ]),
  );

  Widget _cartItems() {
    if (cart.isEmpty && promoItems.isEmpty) {
      return const Center(child: Text('Belum ada menu dipilih', style: TextStyle(color: Colors.black45)));
    }
    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      children: [
        if (selectedPromo != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              isSurprisePromo ? 'ISI PAKET SURPRISE' : 'MENU DALAM PROMO',
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF9A512F)),
            ),
          ),
        ...promoItems.map((item) {
          final qty = int.tryParse(item['QTY']?.toString() ?? '') ?? 1;
          final bonus = (item['PERAN'] ?? '').toString().toUpperCase() == 'BONUS';
          final special = (item['JENIS_PENAWARAN'] ?? '').toString().toUpperCase() == 'HARGA_KHUSUS';
          final normal = num.tryParse(item['HARGA_NORMAL']?.toString() ?? '') ?? 0;
          final price = isSurprisePromo ? 0 : bonus ? 0 : special
              ? (num.tryParse(item['HARGA_PROMO']?.toString() ?? '') ?? normal)
              : normal;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item['NAMA_MENU']?.toString() ?? 'Menu', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(bonus ? 'BONUS PROMO' : 'Qty $qty · ${formatRupiah(price)}',
                    style: const TextStyle(color: Colors.black54, fontSize: 12)),
              ])),
              Text(bonus || isSurprisePromo ? 'GRATIS' : formatRupiah(price * qty),
                  style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          );
        }),
        if (cart.isNotEmpty && selectedPromo != null)
          const Padding(
            padding: EdgeInsets.only(top: 8, bottom: 4),
            child: Text('TAMBAHAN MENU', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.black54)),
          ),
        ...cart.asMap().entries.map((entry) {
          final i = entry.key;
          final item = entry.value;
          final price = num.tryParse(item['HARGA']?.toString() ?? '') ?? 0;
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(children: [
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item['NAMA'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                Text(formatRupiah(price), style: const TextStyle(color: Colors.black54, fontSize: 12)),
              ])),
              IconButton(onPressed: () => _qty(i, -1), icon: const Icon(Icons.remove_circle_outline)),
              Text(item['qty'].toString(), style: const TextStyle(fontWeight: FontWeight.bold)),
              IconButton(onPressed: () => _qty(i, 1), icon: const Icon(Icons.add_circle_outline)),
            ]),
          );
        }),
      ],
    );
  }
}


class OrdersPage extends StatefulWidget {
  final PosApi api;
  const OrdersPage({super.key, required this.api});

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends State<OrdersPage> {
  void _showTopNotice(String message, {bool isError = false}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.hideCurrentMaterialBanner();
    messenger.showMaterialBanner(MaterialBanner(
      backgroundColor: isError ? const Color(0xFF8B2E24) : const Color(0xFF3B302C),
      content: Text(message, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
      leading: Icon(isError ? Icons.error_outline : Icons.check_circle_outline, color: Colors.white),
      actions: [
        TextButton(
          onPressed: messenger.hideCurrentMaterialBanner,
          child: const Text('TUTUP', style: TextStyle(color: Colors.white)),
        ),
      ],
    ));
    Future.delayed(const Duration(seconds: 4), () {
      if (mounted) messenger.hideCurrentMaterialBanner();
    });
  }

  final PrinterService printer = PrinterService();
  List<Map<String, dynamic>> orders = [];
  bool loading = false;
  String filter = 'Semua';
  String? error;

  @override
  void initState() {
    super.initState();
    _load();
    _pollOrders();
  }

  Future<void> _pollOrders() async {
    while (mounted) {
      await Future<void>.delayed(const Duration(seconds: 8));
      if (!mounted) break;
      await _load(silent: true);
    }
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent) setState(() { loading = true; error = null; });
    try {
      final data = await widget.api.call('getCashierOrders');
      final rows = (data['orders'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (!mounted) return;
      setState(() {
        orders = rows.reversed.toList();
      });
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted && !silent) setState(() => loading = false);
    }
  }

  List<Map<String, dynamic>> get visibleOrders => orders.where((o) {
    if (filter == 'Semua') return true;
    return (o['STATUS_PESANAN'] ?? 'BARU').toString().toUpperCase() == filter;
  }).toList();

  String _money(dynamic value) =>
      formatRupiah(value);

  Color _statusColor(String status) {
    switch (status) {
      case 'BARU': return Colors.blue;
      case 'DIPROSES': return Colors.orange;
      case 'SIAP DIAMBIL': return Colors.green;
      case 'SELESAI': return Colors.grey;
      case 'TERJADWAL': return Colors.deepPurple;
      default: return Colors.brown;
    }
  }

  final Set<String> updatingIds = {};

  Future<void> _changeStatus(Map<String, dynamic> order, String status) async {
    final id = (order['ID_TRANSAKSI'] ?? '').toString();
    if (id.isEmpty || updatingIds.contains(id)) return;
    final index = orders.indexWhere((o) => (o['ID_TRANSAKSI'] ?? '').toString() == id);
    if (index < 0) return;
    final oldStatus = (orders[index]['STATUS_PESANAN'] ?? 'BARU').toString();
    // Optimistic UI: change the card immediately; server confirmation follows.
    setState(() {
      updatingIds.add(id);
      orders[index]['STATUS_PESANAN'] = status;
    });
    try {
      await widget.api.call('updateOrderStatus', {'id': id, 'status': status});
      if (!mounted) return;
      setState(() => updatingIds.remove(id));
      PosSound.play('status');
      _showTopNotice('Status $id menjadi $status.');
      // Refresh in background; do not block the visible status change.
      _load(silent: true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        final i = orders.indexWhere((o) => (o['ID_TRANSAKSI'] ?? '').toString() == id);
        if (i >= 0) orders[i]['STATUS_PESANAN'] = oldStatus;
        updatingIds.remove(id);
      });
      PosSound.play('failed');
      _showTopNotice('Status gagal diubah: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
    }
  }

  Future<void> _details(Map<String, dynamic> order) async {
    final id = (order['ID_TRANSAKSI'] ?? '').toString();
    try {
      final data = await widget.api.call('getOrderDetails', {'id': id});
      final items = (data['items'] as List? ?? []).whereType<Map>().toList();
      final detailOrder = data['order'] is Map
          ? Map<String, dynamic>.from(data['order'] as Map)
          : Map<String, dynamic>.from(order);
      final pickup = data['surprisePickup'] is Map
          ? Map<String, dynamic>.from(data['surprisePickup'] as Map)
          : null;
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Detail $id'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text((detailOrder['NAMA_PELANGGAN'] ?? 'Pelanggan').toString(),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  if ((detailOrder['NO_TELEPON'] ?? '').toString().isNotEmpty)
                    Text('WhatsApp: ${detailOrder['NO_TELEPON']}'),
                  if ((detailOrder['TANGGAL_AMBIL'] ?? '').toString().isNotEmpty ||
                      (detailOrder['WAKTU_AMBIL'] ?? '').toString().isNotEmpty)
                    Text('Jadwal pengambilan: ${detailOrder['TANGGAL_AMBIL'] ?? '-'} ${detailOrder['WAKTU_AMBIL'] ?? ''}'),
                  if (pickup != null) ...[
                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF7EE),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(
                          (pickup['status'] ?? detailOrder['STATUS_PESANAN'] ?? '').toString().toUpperCase() == 'SELESAI'
                              ? 'BUKTI DIGITAL PENGAMBILAN'
                              : 'RINGKASAN JADWAL PENGAMBILAN',
                          style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFF246B3B)),
                        ),
                        const SizedBox(height: 4),
                        Text('Status: ${pickup['status'] ?? detailOrder['STATUS_PESANAN'] ?? '-'}'),
                        Text('Jumlah diambil: ${pickup['qty'] ?? 0}'),
                        Text('Hak awal: ${pickup['awal'] ?? 0} · Terpakai: ${pickup['terpakai'] ?? 0} · Sisa: ${pickup['sisa'] ?? 0}'),
                      ]),
                    ),
                  ],
                  const Divider(),
                  ...items.map((item) => Padding(
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(children: [
                      Expanded(child: Text('${item['NAMA_PRODUK'] ?? item['SKU'] ?? 'Menu'}')),
                      Text('x${item['QTY'] ?? 1}'),
                      const SizedBox(width: 12),
                      Text(_money(item['TOTAL_BARIS'])),
                    ]),
                  )),
                  const Divider(),
                  Align(
                    alignment: Alignment.centerRight,
                    child: Text('Total: ${_money(order['TOTAL'])}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            if (pickup != null &&
                (pickup['status'] ?? detailOrder['STATUS_PESANAN'] ?? '').toString().toUpperCase() == 'SELESAI')
              OutlinedButton.icon(
                onPressed: () => _printPickupReceipt(detailOrder, items),
                icon: const Icon(Icons.print_outlined),
                label: const Text('Cetak bukti'),
              ),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Tutup')),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        _showTopNotice(e.toString().replaceFirst('Exception: ', ''));
      }
    }
  }

  Future<void> _printPickupReceipt(
    Map<String, dynamic> order,
    List<Map> items,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = (order['ID_TRANSAKSI'] ?? '').toString();
      final connected = await printer.isConnected;
      final mac = prefs.getString('printer_mac');
      if (!connected) {
        if (mac == null || mac.isEmpty) {
          throw Exception('Printer belum dipilih. Hubungkan printer di Pengaturan POS.');
        }
        await printer.connect(mac);
      }
      await printer.printPickupReceipt(
        mac: mac,
        paperMm: prefs.getInt('paper_mm') ?? 58,
        outlet: prefs.getString('outlet_name') ?? 'DIMSUMTOWN',
        transactionId: id,
        customer: (order['NAMA_PELANGGAN'] ?? 'Pelanggan').toString(),
        phone: (order['NO_TELEPON'] ?? '-').toString(),
        items: items.map((e) => {
          'name': e['NAMA_PRODUK'] ?? e['SKU'] ?? 'Menu Surprise',
          'qty': e['QTY'] ?? 1,
        }).toList(),
        pickupDate: (order['TANGGAL_AMBIL'] ?? '-').toString(),
        pickupTime: (order['WAKTU_AMBIL'] ?? '-').toString(),
        staff: (order['DIBUAT_OLEH'] ?? 'Kasir').toString(),
      );
      if (mounted) {
        _showTopNotice('Bukti pengambilan berhasil dicetak.');
      }
    } catch (e) {
      if (mounted) {
        _showTopNotice('Cetak bukti gagal: ${e.toString().replaceFirst('Exception: ', '')}', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const statuses = ['Semua', 'BARU', 'DIPROSES', 'SIAP DIAMBIL', 'SELESAI', 'TERJADWAL'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Row(children: [
            const Expanded(child: Text('Antrean & pesanan', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800))),
            IconButton(onPressed: loading ? null : _load, icon: const Icon(Icons.refresh), tooltip: 'Muat ulang'),
          ]),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: statuses.map((s) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ChoiceChip(
                label: Text('$s (${s == 'Semua' ? orders.length : orders.where((o) => (o['STATUS_PESANAN'] ?? 'BARU').toString().toUpperCase() == s).length})'),
                selected: filter == s,
                onSelected: (_) => setState(() => filter = s),
              ),
            )).toList(),
          ),
        ),
        if (error != null)
          Expanded(child: Center(child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.cloud_off, size: 42),
              const SizedBox(height: 8),
              Text(error!, textAlign: TextAlign.center),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Coba lagi')),
            ]),
          )))
        else if (loading && orders.isEmpty)
          const Expanded(child: Center(child: CircularProgressIndicator()))
        else if (visibleOrders.isEmpty)
          const Expanded(child: Center(child: Text('Belum ada pesanan pada status ini.')))
        else
          Expanded(
            child: RefreshIndicator(
              onRefresh: _load,
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(14, 8, 14, 16),
                itemCount: visibleOrders.length,
                separatorBuilder: (_, __) => const SizedBox(height: 9),
                itemBuilder: (context, index) {
                  final order = visibleOrders[index];
                  final status = (order['STATUS_PESANAN'] ?? 'BARU').toString().toUpperCase();
                  final id = (order['ID_TRANSAKSI'] ?? '-').toString();
                  final name = (order['NAMA_PELANGGAN'] ?? 'Pelanggan').toString();
                  final date = (order['WAKTU'] ?? '').toString().replaceFirst('T', ' ');
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Expanded(child: Text(id, style: const TextStyle(fontWeight: FontWeight.w800))),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: _statusColor(status).withValues(alpha: .12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(status, style: TextStyle(color: _statusColor(status), fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ]),
                        const SizedBox(height: 7),
                        Text(name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 4),
                        Text('${order['JENIS'] ?? 'OFFLINE'} • $date', style: const TextStyle(color: Colors.black54, fontSize: 12)),
                        const SizedBox(height: 5),
                        Text(_money(order['TOTAL']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                        const SizedBox(height: 10),
                        Wrap(spacing: 8, runSpacing: 6, children: [
                          OutlinedButton.icon(
                            onPressed: () => _details(order),
                            icon: const Icon(Icons.visibility_outlined, size: 17),
                            label: const Text('Detail'),
                          ),
                          if (status == 'BARU')
                            FilledButton.tonal(onPressed: updatingIds.contains(id) ? null : () => _changeStatus(order, 'DIPROSES'), child: updatingIds.contains(id) ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Proses')),
                          if (status == 'DIPROSES')
                            FilledButton.tonal(onPressed: updatingIds.contains(id) ? null : () => _changeStatus(order, 'SIAP DIAMBIL'), child: updatingIds.contains(id) ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Siap diambil')),
                          if (status == 'SIAP DIAMBIL')
                            FilledButton(onPressed: updatingIds.contains(id) ? null : () => _changeStatus(order, 'SELESAI'), child: updatingIds.contains(id) ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Selesaikan')),
                          if (status == 'TERJADWAL')
                            FilledButton.tonal(onPressed: () => _changeStatus(order, 'BARU'), child: const Text('Masukkan antrean')),
                        ]),
                      ]),
                    ),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class SettingsPage extends StatefulWidget {
  final PosApi api;
  final PrinterService printer;
  const SettingsPage({super.key, required this.api, required this.printer});
  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final url = TextEditingController();
  final token = TextEditingController();
  final outlet = TextEditingController(text: 'DIMSUMTOWN');
  List<dynamic> devices = [];
  String? mac;
  String? deviceName;
  int paper = 58;
  bool autoPrint = true;
  bool busy = false;
  String status = 'Printer belum dipilih';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    url.text = await widget.api.url;
    token.text = await widget.api.token;
    outlet.text = p.getString('outlet_name') ?? 'DIMSUMTOWN';
    paper = p.getInt('paper_mm') ?? 58;
    autoPrint = p.getBool('auto_print') ?? true;
    mac = p.getString('printer_mac');
    deviceName = p.getString('printer_name');
    if (mounted) setState(() {});
  }

  Future<void> _save() async {
    setState(() => busy = true);
    try {
      await widget.api.saveConfig(url: url.text, token: token.text);
      final p = await SharedPreferences.getInstance();
      await p.setString('outlet_name', outlet.text.trim());
      await p.setInt('paper_mm', paper);
      await p.setBool('auto_print', autoPrint);
      if (mac != null) await p.setString('printer_mac', mac!);
      if (deviceName != null) await p.setString('printer_name', deviceName!);
      if (mounted) _showTopNotice(context, const SnackBar(content: Text('Pengaturan tersimpan.')));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _scan() async {
    setState(() => busy = true);
    try {
      final found = await widget.printer.pairedDevices();
      setState(() => devices = found);
      if (found.isEmpty) status = 'Belum ada printer yang dipairing. Pairing melalui Bluetooth Android terlebih dahulu.';
    } catch (e) {
      status = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _connect(String address, String name) async {
    setState(() => busy = true);
    try {
      await widget.printer.connect(address);
      mac = address;
      deviceName = name;
      final p = await SharedPreferences.getInstance();
      await p.setString('printer_mac', address);
      await p.setString('printer_name', name);
      status = await widget.printer.isConnected ? 'Terhubung ke $name' : 'Perangkat tersimpan, koneksi belum aktif.';
    } catch (e) {
      status = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _test() async {
    setState(() => busy = true);
    try {
      await widget.printer.testPrint(paperMm: paper, outlet: outlet.text, mac: mac);
      status = 'Test print berhasil dikirim.';
    } catch (e) {
      status = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Pengaturan POS')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Koneksi database', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        const SizedBox(height: 12),
        TextField(controller: url, decoration: const InputDecoration(labelText: 'URL Web App GAS', hintText: 'https://script.google.com/macros/s/.../exec')),
        const SizedBox(height: 10),
        TextField(controller: token, obscureText: true, decoration: const InputDecoration(labelText: 'Token API Android')),
        const SizedBox(height: 10),
        TextField(controller: outlet, decoration: const InputDecoration(labelText: 'Nama outlet')),
      ]))),
      const SizedBox(height: 12),
      Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Printer Bluetooth', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
        const SizedBox(height: 6),
        Text(status, style: const TextStyle(color: Colors.black54)),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: busy ? null : _scan, icon: const Icon(Icons.bluetooth_searching), label: const Text('Tampilkan printer yang sudah dipairing')),
        ...devices.map((d) {
          final name = d.name?.toString() ?? 'Printer Bluetooth';
          final address = d.macAdress?.toString() ?? '';
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.print),
            title: Text(name),
            subtitle: Text(address),
            trailing: FilledButton.tonal(onPressed: busy || address.isEmpty ? null : () => _connect(address, name), child: const Text('Hubungkan')),
          );
        }),
        if (deviceName != null) Text('Printer pilihan: $deviceName', style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 12),
        const Text('Lebar kertas'),
        const SizedBox(height: 8),
        Wrap(spacing: 8, children: [58, 78, 80, 88].map((v) => ChoiceChip(label: Text('$v mm'), selected: paper == v, onSelected: (_) => setState(() => paper = v))).toList()),
        const SizedBox(height: 10),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Cetak otomatis setelah transaksi'), value: autoPrint, onChanged: (v) => setState(() => autoPrint = v)),
        OutlinedButton.icon(onPressed: busy ? null : _test, icon: const Icon(Icons.receipt_long), label: const Text('Test print')),
      ]))),
      const SizedBox(height: 16),
      FilledButton.icon(onPressed: busy ? null : _save, icon: const Icon(Icons.save), label: Text(busy ? 'Memproses...' : 'Simpan pengaturan')),
      const SizedBox(height: 20),
      const Text('Catatan: pairing printer dilakukan satu kali melalui Pengaturan Bluetooth Android. Setelah itu pilih perangkat di sini.', style: TextStyle(color: Colors.black54)),
    ]),
  );
}


class PromoRightsPage extends StatefulWidget {
  final PosApi api; final String staff;
  const PromoRightsPage({super.key, required this.api, required this.staff});
  @override State<PromoRightsPage> createState() => _PromoRightsPageState();
}
class _PromoRightsPageState extends State<PromoRightsPage> {
  final phone=TextEditingController();
  List<Map<String,dynamic>> rights=[];
  bool loading=false; String? error;
  @override void dispose(){phone.dispose();super.dispose();}
  Future<void> search() async {
    if(phone.text.replaceAll(RegExp(r'\\D'),'').length<8){setState(()=>error='Masukkan nomor WhatsApp minimal 8 angka.');return;}
    setState(() { loading=true; error=null; rights=[]; });
    try{
      final r=await widget.api.call('findAllPromoRights',{'phone':phone.text.trim()});
      final list=(r['rights'] as List? ?? []);
      if(!mounted)return;
      setState(()=>rights=list.whereType<Map>().map((x)=>Map<String,dynamic>.from(x)).toList());
      if(rights.isEmpty)setState(()=>error='Hak promo / Surprise aktif tidak ditemukan.');
    }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
    finally{if(mounted)setState(()=>loading=false);}
  }
  Future<void> schedule(Map<String,dynamic> right) async {
    final qty=TextEditingController(text:'1');
    DateTime date=DateTime.now().add(const Duration(days:1)); String time='11:00';
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(
      title:const Text('Jadwalkan pengambilan'),
      content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text((right['namaPromo']??'Promo').toString(),style:const TextStyle(fontWeight:FontWeight.bold)),
        Text((right['namaMenu']??'Menu').toString()),
        Text('Sisa hak: ${right['sisa']??0}'),
        TextField(controller:qty,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Jumlah yang diambil')),
        OutlinedButton.icon(onPressed:()async{final d=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime.now().add(const Duration(days:1)),lastDate:DateTime.now().add(const Duration(days:365)));if(d!=null)refresh(()=>date=d);},icon:const Icon(Icons.calendar_month),label:Text('${date.day.toString().padLeft(2,'0')}/${date.month.toString().padLeft(2,'0')}/${date.year}')),
        DropdownButtonFormField<String>(value:time,decoration:const InputDecoration(labelText:'Jam pengambilan'),items:List.generate(22,(i){final m=660+i*30;final t='${(m~/60).toString().padLeft(2,'0')}:${(m%60).toString().padLeft(2,'0')}';return DropdownMenuItem(value:t,child:Text(t));}),onChanged:(v)=>refresh(()=>time=v??time)),
        const Text('Semua pengambilan wajib dijadwalkan minimal H-1.',style:TextStyle(fontSize:12)),
      ]),
      actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Batal')),FilledButton(onPressed:()=>Navigator.pop(ctx,{'qty':int.tryParse(qty.text)??0,'date':'${date.year}-${date.month.toString().padLeft(2,'0')}-${date.day.toString().padLeft(2,'0')}','time':time}),child:const Text('Simpan jadwal'))],
    )));
    qty.dispose(); if(result==null)return;
    setState(()=>loading=true);
    try{
      final res=await widget.api.call('schedulePromoPickup',{'idHak':right['idHak'],'jenisHak':right['jenisHak'],'qty':result['qty'],'date':result['date'],'time':result['time'],'staff':widget.staff});
      if(mounted)_showTopNotice(context, SnackBar(content:Text(res['message']?.toString()??'Pengambilan dijadwalkan.')));
      await search();
    }catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}
    finally{if(mounted)setState(()=>loading=false);}
  }
  @override Widget build(BuildContext context)=>Padding(padding:const EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    const Text('Cari Hak',style:TextStyle(fontSize:22,fontWeight:FontWeight.w800)),
    const Text('Cari hak KEEP dan Paket Surprise dengan nomor WhatsApp pelanggan. Jadwal pengambilan minimal H-1.'),
    const SizedBox(height:12),
    Row(children:[Expanded(child:TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Nomor telepon / WhatsApp',hintText:'08xxxxxxxxxx'),onSubmitted:(_)=>search())),const SizedBox(width:8),FilledButton(onPressed:loading?null:search,child:const Text('Cari'))]),
    if(loading)const LinearProgressIndicator(),
    if(error!=null)Padding(padding:const EdgeInsets.all(8),child:Text(error!,style:const TextStyle(color:Colors.deepOrange))),
    Expanded(child:ListView(children:rights.map((g)=>Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[Expanded(child:Text((g['namaPromo']??'Promo').toString(),style:const TextStyle(fontWeight:FontWeight.bold))),Chip(label:Text((g['jenisHak']??'KEEP').toString()))]),
      Text('${g['nama']??'-'} · ${g['phone']??'-'}'),
      Text((g['namaMenu']??'Menu').toString()),
      Text('Awal ${g['qtyAwal']??0} · Terpakai ${g['terpakai']??0} · Sisa ${g['sisa']??0}',style:const TextStyle(fontWeight:FontWeight.w600)),
      const SizedBox(height:8),
      SizedBox(width:double.infinity,child:FilledButton.icon(onPressed:loading?null:()=>schedule(g),icon:const Icon(Icons.calendar_month),label:const Text('Jadwalkan pengambilan')))
    ])))).toList()))
  ]));
}

class SurprisePickupPage extends StatefulWidget {
  final PosApi api;
  final String staff;
  const SurprisePickupPage({super.key, required this.api, required this.staff});

  @override
  State<SurprisePickupPage> createState() => _SurprisePickupPageState();
}

class _SurprisePickupPageState extends State<SurprisePickupPage> {
  final phone = TextEditingController();
  List<Map<String, dynamic>> rights = [];
  bool loading = false;
  String? error;

  @override
  void dispose() {
    phone.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final value = phone.text.replaceAll(RegExp(r'\D'), '');
    if (value.length < 8) {
      setState(() => error = 'Masukkan nomor WhatsApp minimal 8 angka.');
      return;
    }
    setState(() { loading = true; error = null; rights = []; });
    try {
      final data = await widget.api.call('findSurpriseRights', {'phone': value});
      final rows = (data['rights'] ?? data['data'] ?? data['items'] ?? data['result'] ?? data['value'])
          as List? ?? [];
      if (!mounted) return;
      setState(() => rights = rows.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList());
      if (rights.isEmpty) setState(() => error = 'Tidak ada hak Paket Surprise aktif untuk nomor tersebut.');
    } catch (e) {
      if (mounted) setState(() => error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> _schedule(Map<String, dynamic> right) async {
    final qty = TextEditingController(text: '1');
    DateTime date = DateTime.now().add(const Duration(days: 1));
    String time = '11:00';
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialog) => AlertDialog(
        title: const Text('Jadwalkan pengambilan'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(right['namaMenu']?.toString() ?? 'Menu Surprise'),
          Text('Sisa hak: ${right['sisa'] ?? 0}'),
          const SizedBox(height: 12),
          TextField(controller: qty, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Jumlah yang diambil')),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: () async {
              final picked = await showDatePicker(
                context: ctx,
                initialDate: date,
                firstDate: DateTime.now().add(const Duration(days: 1)),
                lastDate: DateTime.now().add(const Duration(days: 365)),
              );
              if (picked != null) setDialog(() => date = picked);
            },
            icon: const Icon(Icons.calendar_month),
            label: Text('${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}'),
          ),
          DropdownButtonFormField<String>(
            value: time,
            decoration: const InputDecoration(labelText: 'Jam pengambilan'),
            items: List.generate(22, (i) {
              final minutes = 11 * 60 + i * 30;
              final label = '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
              return DropdownMenuItem(value: label, child: Text(label));
            }),
            onChanged: (v) => setDialog(() => time = v ?? time),
          ),
          const SizedBox(height: 8),
          const Text('Pemesanan wajib dilakukan minimal H-1.', style: TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Batal')),
          FilledButton(onPressed: () => Navigator.pop(ctx, {
            'qty': int.tryParse(qty.text) ?? 0,
            'date': '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
            'time': time,
          }), child: const Text('Simpan jadwal')),
        ],
      )),
    );
    qty.dispose();
    if (result == null) return;
    setState(() => loading = true);
    try {
      final response = await widget.api.call('scheduleSurprisePickup', {
        'idHak': right['idHak'],
        'qty': result['qty'],
        'date': result['date'],
        'time': result['time'],
        'staff': widget.staff,
      });
      if (!mounted) return;
      _showTopNotice(context, 
        SnackBar(content: Text(response['message']?.toString() ?? 'Pengambilan berhasil dijadwalkan.')),
      );
      await _search();
    } catch (e) {
      if (mounted) _showTopNotice(context, 
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(16),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Pengambilan Paket Surprise', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      const Text('Cari hak pelanggan menggunakan nomor WhatsApp. Jadwal pengambilan dibuat minimal H-1.'),
      const SizedBox(height: 16),
      Row(children: [
        Expanded(child: TextField(
          controller: phone,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: 'Nomor WhatsApp pelanggan',
            hintText: 'Contoh: 081234567890',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.phone),
          ),
          onSubmitted: (_) => _search(),
        )),
        const SizedBox(width: 8),
        FilledButton(onPressed: loading ? null : _search, child: const Text('Cari')),
      ]),
      const SizedBox(height: 12),
      if (loading) const LinearProgressIndicator(),
      if (error != null) Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text(error!, style: const TextStyle(color: Colors.deepOrange)),
      ),
      Expanded(
        child: rights.isEmpty
          ? const Center(child: Text('Hak Surprise pelanggan akan tampil di sini.', textAlign: TextAlign.center))
          : ListView.separated(
              itemCount: rights.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, i) {
                final r = rights[i];
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r['namaPromo']?.toString() ?? 'Paket Surprise', style: const TextStyle(fontWeight: FontWeight.w800)),
                      const SizedBox(height: 4),
                      Text(r['namaMenu']?.toString() ?? 'Menu'),
                      Text('Pelanggan: ${r['nama'] ?? '-'}'),
                      Text('Sisa hak: ${r['sisa'] ?? 0}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFFB4532A))),
                      const SizedBox(height: 10),
                      SizedBox(width: double.infinity, child: FilledButton.icon(
                        onPressed: loading ? null : () => _schedule(r),
                        icon: const Icon(Icons.calendar_month),
                        label: const Text('Jadwalkan pengambilan'),
                      )),
                    ]),
                  ),
                );
              },
            ),
      ),
    ]),
  );
}


class PromoRightsHistoryPage extends StatefulWidget {
  final PosApi api; final String ownerToken;
  const PromoRightsHistoryPage({super.key,required this.api,required this.ownerToken});
  @override State<PromoRightsHistoryPage> createState()=>_PromoRightsHistoryPageState();
}
class _PromoRightsHistoryPageState extends State<PromoRightsHistoryPage>{
  bool loading=true; String? error; List<Map> rows=[];
  @override void initState(){super.initState();load();}
  Future<void> load()async{
    setState(()=>loading=true);
    try{final r=await widget.api.call('ownerGetPromoRights',{'ownerToken':widget.ownerToken});
      if(mounted)setState(()=>rows=(r['value'] as List? ?? []).whereType<Map>().toList());
    }catch(e){if(mounted)setState(()=>error=e.toString().replaceFirst('Exception: ',''));}
    finally{if(mounted)setState(()=>loading=false);}
  }
  @override Widget build(BuildContext context)=>Scaffold(
    appBar:AppBar(title:const Text('Riwayat Hak Promo'),actions:[IconButton(onPressed:load,icon:const Icon(Icons.refresh))]),
    body:loading?const Center(child:CircularProgressIndicator()):
      error!=null?Center(child:Text(error!)):
      rows.isEmpty?const Center(child:Text('Belum ada riwayat hak promo.')):
      ListView.separated(padding:const EdgeInsets.all(16),itemCount:rows.length,separatorBuilder:(_,__)=>const SizedBox(height:10),itemBuilder:(context,i){
        final g=rows[i]; final items=(g['items'] as List? ?? []).whereType<Map>().toList();
        return Card(child:Padding(padding:const EdgeInsets.all(14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text((g['namaPromo']??'PROMO').toString().toUpperCase(),style:const TextStyle(fontWeight:FontWeight.w800,fontSize:16)),
          const SizedBox(height:6),
          Text('PELANGGAN: ${(g['nama']??'-').toString().toUpperCase()}'),
          Text('WHATSAPP: ${g['phone']??'-'}'),
          Text('KODE: ${g['kodePromo']??'-'} · ${g['status']??'-'}'),
          const Divider(),
          ...items.map((it)=>Padding(padding:const EdgeInsets.symmetric(vertical:3),child:Text('${(it['namaMenu']??'MENU').toString().toUpperCase()} | AWAL ${it['qtyAwal']} | TERPAKAI ${it['terpakai']} | SISA ${it['sisa']}'))),
          Align(alignment:Alignment.centerRight,child:Text('TOTAL SISA: ${g['sisa']??0}',style:const TextStyle(fontWeight:FontWeight.bold))),
        ])));
      }),
  );
}

class OwnerDashboardPage extends StatefulWidget {
  final PosApi api;
  final String ownerToken;
  const OwnerDashboardPage({super.key, required this.api, required this.ownerToken});
  @override
  State<OwnerDashboardPage> createState() => _OwnerDashboardPageState();
}

class _OwnerDashboardPageState extends State<OwnerDashboardPage> {
  bool loading=true, saving=false;
  String? error;
  Map<String,dynamic> data={};
  int tab=0;
  Map<String,dynamic> report={};
  DateTime from=DateTime.now(), to=DateTime.now();
  @override void initState(){super.initState();load();}
  String key(DateTime d)=>d.year.toString().padLeft(4,'0')+'-'+d.month.toString().padLeft(2,'0')+'-'+d.day.toString().padLeft(2,'0');
  String money(dynamic v)=>formatRupiah(v);
  List<Map> get menus=>(data['menuAll'] as List? ?? []).whereType<Map>().toList();
  List<Map> get promosList=>(data['promos'] as List? ?? []).whereType<Map>().toList();
  Future<void> load()async{setState(()=>loading=true);try{final r=await widget.api.call('getOwnerData',{'ownerToken':widget.ownerToken});if(mounted)setState(()=>data=r);}catch(e){if(mounted)setState(()=>error=e.toString());}finally{if(mounted)setState(()=>loading=false);}}
  Future<void> editMenu([Map? m])async{
    final n=TextEditingController(text:(m?['NAMA']??'').toString()),p=TextEditingController(text:(m?['HARGA']??'').toString()),c=TextEditingController(text:(m?['KATEGORI']??'Dimsum').toString());
    String st=(m?['STATUS']??'AKTIF').toString().toUpperCase();
    final ok=await showDialog<bool>(context:context,builder:(x)=>StatefulBuilder(builder:(x,refresh)=>AlertDialog(title:Text(m==null?'Tambah menu':'Edit menu'),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:n,decoration:const InputDecoration(labelText:'Nama')),TextField(controller:p,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Harga')),TextField(controller:c,decoration:const InputDecoration(labelText:'Kategori')),DropdownButton<String>(value:st,items:const [DropdownMenuItem(value:'AKTIF',child:Text('Aktif')),DropdownMenuItem(value:'NONAKTIF',child:Text('Nonaktif'))],onChanged:(v)=>refresh(()=>st=v??'AKTIF'))]),actions:[TextButton(onPressed:()=>Navigator.pop(x,false),child:const Text('Batal')),FilledButton(onPressed:()=>Navigator.pop(x,true),child:const Text('Simpan'))])));
    if(ok!=true)return;
    try{await widget.api.call('ownerSaveMenu',{'ownerToken':widget.ownerToken,'sku':m?['SKU']??'','name':n.text,'price':num.tryParse(p.text.replaceAll('.',''))??-1,'category':c.text,'status':st});await load();}catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString())));}
  }
  Future<void> createPromo() async {
    final name = TextEditingController();
    final code = TextEditingController();
    final start = TextEditingController();
    final end = TextEditingController();
    final note = TextEditingController();
    final packagePrice = TextEditingController();
    String type = 'LANGSUNG';
    String? sku;
    String role = 'BELI';
    String offer = 'HARGA_NORMAL';
    final qty = TextEditingController(text: '1');
    final promoPrice = TextEditingController();
    final items = <Map<String, dynamic>>[];
    List<Map> menu = [];
    try {
      final data = await widget.api.call('ownerGetPromoData', {'ownerToken': widget.ownerToken});
      menu = (data['menu'] as List? ?? []).whereType<Map>().toList();
    } catch (e) {
      if (mounted) _showTopNotice(context, SnackBar(content: Text(e.toString())));
      return;
    }
    if (menu.isNotEmpty) sku = menu.first['SKU']?.toString();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Tambah promo'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: name, decoration: const InputDecoration(labelText: 'Nama promo *')),
                  TextField(controller: code, textCapitalization: TextCapitalization.characters, decoration: const InputDecoration(labelText: 'Kode promo *')),
                  DropdownButtonFormField<String>(
                    value: type,
                    decoration: const InputDecoration(labelText: 'Jenis promo'),
                    items: const [
                      DropdownMenuItem(value: 'LANGSUNG', child: Text('Promo langsung')),
                      DropdownMenuItem(value: 'SURPRISE', child: Text('Paket Surprise')),
                    ],
                    onChanged: (v) => refresh(() => type = v ?? 'LANGSUNG'),
                  ),
                  if (type == 'SURPRISE')
                    TextField(controller: packagePrice, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Harga paket Surprise')),
                  TextField(controller: start, decoration: const InputDecoration(labelText: 'Tanggal mulai (YYYY-MM-DD)')),
                  TextField(controller: end, decoration: const InputDecoration(labelText: 'Tanggal selesai (YYYY-MM-DD)')),
                  TextField(controller: note, decoration: const InputDecoration(labelText: 'Keterangan')),
                  const Divider(height: 24),
                  const Align(alignment: Alignment.centerLeft, child: Text('Isi promo', style: TextStyle(fontWeight: FontWeight.bold))),
                  DropdownButtonFormField<String>(
                    value: sku,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Pilih menu'),
                    items: menu.map((m) => DropdownMenuItem(
                      value: m['SKU'].toString(),
                      child: Text('${m['NAMA']} · Rp ${m['HARGA']}'),
                    )).toList(),
                    onChanged: (v) => refresh(() => sku = v),
                  ),
                  Row(children: [
                    Expanded(child: TextField(controller: qty, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Jumlah'))),
                    const SizedBox(width: 8),
                    Expanded(child: DropdownButtonFormField<String>(
                      value: role,
                      decoration: const InputDecoration(labelText: 'Peran'),
                      items: const [DropdownMenuItem(value: 'BELI', child: Text('Dibeli')), DropdownMenuItem(value: 'BONUS', child: Text('Bonus'))],
                      onChanged: (v) => refresh(() => role = v ?? 'BELI'),
                    )),
                  ]),
                  if (type == 'LANGSUNG' && role == 'BELI') ...[
                    DropdownButtonFormField<String>(
                      value: offer,
                      decoration: const InputDecoration(labelText: 'Harga'),
                      items: const [
                        DropdownMenuItem(value: 'HARGA_NORMAL', child: Text('Harga normal')),
                        DropdownMenuItem(value: 'HARGA_KHUSUS', child: Text('Harga promo khusus')),
                      ],
                      onChanged: (v) => refresh(() => offer = v ?? 'HARGA_NORMAL'),
                    ),
                    if (offer == 'HARGA_KHUSUS')
                      TextField(controller: promoPrice, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Harga promo per menu')),
                  ],
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: sku == null ? null : () {
                        final q = int.tryParse(qty.text) ?? 0;
                        if (q < 1) return;
                        items.add({
                          'sku': sku, 'qty': q,
                          'role': type == 'SURPRISE' ? 'HAK' : role,
                          'offer': type == 'SURPRISE' ? 'HARGA_NORMAL' : offer,
                          'promoPrice': num.tryParse(promoPrice.text.replaceAll('.', '')) ?? 0,
                        });
                        refresh(() {});
                      },
                      icon: const Icon(Icons.add),
                      label: const Text('Tambahkan menu'),
                    ),
                  ),
                  ...items.asMap().entries.map((entry) {
                    final it = entry.value;
                    final m = menu.firstWhere((x) => x['SKU'].toString() == it['sku']);
                    return ListTile(
                      dense: true,
                      title: Text(m['NAMA'].toString()),
                      subtitle: Text('Jumlah ${it['qty']} · ${it['role']}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => refresh(() => items.removeAt(entry.key)),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Batal')),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Simpan promo'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;
    if (items.isEmpty) {
      if (mounted) _showTopNotice(context, const SnackBar(content: Text('Tambahkan minimal satu menu ke promo.')));
      return;
    }
    try {
      await widget.api.call('ownerSavePromo', {
        'ownerToken': widget.ownerToken,
        'name': name.text.trim(),
        'code': code.text.trim().toUpperCase(),
        'type': type,
        'packagePrice': num.tryParse(packagePrice.text.replaceAll('.', '')) ?? 0,
        'start': start.text.trim(),
        'end': end.text.trim(),
        'note': note.text.trim(),
        'items': items,
      });
      if (mounted) {
        _showTopNotice(context, const SnackBar(content: Text('Promo berhasil dibuat.')));
        await load();
        promos();
      }
    } catch (e) {
      if (mounted) _showTopNotice(context, SnackBar(content: Text(e.toString())));
    }
  }


  Future<void> setPromoActive(Map p,bool active)async{
    try{await widget.api.call('ownerSetPromoStatus',{'ownerToken':widget.ownerToken,'id':p['ID_PROMO'],'status':active?'AKTIF':'NONAKTIF'});await load();}
    catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}
  }
  Future<void> editPromo(Map p)async{
    final name=TextEditingController(text:(p['NAMA_PROMO']??'').toString());
    final code=TextEditingController(text:(p['KODE_PROMO']??'').toString());
    final start=TextEditingController(text:(p['TANGGAL_MULAI']??'').toString().split('T').first);
    final end=TextEditingController(text:(p['TANGGAL_SELESAI']??'').toString().split('T').first);
    final note=TextEditingController(text:(p['KETERANGAN']??'').toString());
    final price=TextEditingController(text:(p['HARGA_PAKET']??'').toString());
    final ok=await showDialog<bool>(context:context,builder:(c)=>AlertDialog(title:const Text('Detail promo'),content:SizedBox(width:460,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:name,decoration:const InputDecoration(labelText:'Nama promo')),TextField(controller:code,decoration:const InputDecoration(labelText:'Kode promo')),TextField(controller:start,decoration:const InputDecoration(labelText:'Tanggal mulai')),TextField(controller:end,decoration:const InputDecoration(labelText:'Tanggal selesai')),if((p['JENIS_PROMO']??'').toString().toUpperCase()=='SURPRISE')TextField(controller:price,decoration:const InputDecoration(labelText:'Harga paket')),TextField(controller:note,decoration:const InputDecoration(labelText:'Keterangan')),const SizedBox(height:8),...(p['items'] as List? ?? []).whereType<Map>().map((it)=>ListTile(dense:true,title:Text((it['NAMA_MENU']??'-').toString()),subtitle:Text('Qty '+(it['QTY']??0).toString()+' · '+(it['PERAN']??'').toString()+' · '+(it['JENIS_PENAWARAN']??'').toString())))]))),actions:[TextButton(onPressed:()=>Navigator.pop(c,false),child:const Text('Batal')),FilledButton(onPressed:()=>Navigator.pop(c,true),child:const Text('Simpan perubahan'))]));
    if(ok==true){try{await widget.api.call('ownerUpdatePromo',{'ownerToken':widget.ownerToken,'id':p['ID_PROMO'],'name':name.text.trim(),'code':code.text.trim().toUpperCase(),'start':start.text.trim(),'end':end.text.trim(),'packagePrice':num.tryParse(price.text.replaceAll('.',''))??0,'note':note.text.trim()});if(mounted)_showTopNotice(context, const SnackBar(content:Text('Promo berhasil diperbarui.')));await load();}catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}}
    name.dispose();code.dispose();start.dispose();end.dispose();note.dispose();price.dispose();
  }
  Future<void> promos()async{try{final r=await widget.api.call('ownerGetPromoData',{'ownerToken':widget.ownerToken});final ps=(r['promos'] as List? ?? []).whereType<Map>().toList();if(!mounted)return;await showDialog<void>(context:context,builder:(x)=>AlertDialog(title:const Text('Promo terdaftar'),content:SizedBox(width:480,child:ps.isEmpty?const Text('Belum ada promo'):ListView(shrinkWrap:true,children:ps.map((p)=>ListTile(title:Text((p['NAMA_PROMO']??'-').toString()),subtitle:Text((p['KODE_PROMO']??'').toString()+' · '+(p['STATUS']??'').toString()),trailing:Switch(value:(p['STATUS']??'').toString().toUpperCase()=='AKTIF',onChanged:(v)async{await widget.api.call('ownerSetPromoStatus',{'ownerToken':widget.ownerToken,'id':p['ID_PROMO'],'status':v?'AKTIF':'NONAKTIF'});if(x.mounted)Navigator.pop(x);promos();}))).toList())),actions:[TextButton(onPressed:()=>Navigator.pop(x),child:const Text('Tutup'))]));}catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString())));}}


  Future<void> keepPromoHistory() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) =>
      PromoRightsHistoryPage(api: widget.api, ownerToken: widget.ownerToken)));
  }

  Future<void> keepPromo() async {
    final name=TextEditingController(),phone=TextEditingController(),paid=TextEditingController();
    List<Map> promos=[];
    try{final r=await widget.api.call('ownerGetPromoData',{'ownerToken':widget.ownerToken});promos=(r['promos'] as List? ?? []).whereType<Map>().where((p)=>['LANGSUNG','SURPRISE'].contains((p['JENIS_PROMO']??'').toString().toUpperCase())&&(p['STATUS']??'').toString().toUpperCase()=='AKTIF').toList();}
    catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString())));return;}
    if(promos.isEmpty){_showTopNotice(context, const SnackBar(content:Text('Belum ada promo aktif untuk KEEP.')));return;}
    String? promoId=promos.first['ID_PROMO'].toString();String method='Tunai';String paymentStatus='SUDAH DIBAYAR';
    num totalFor(String? id){final p=promos.firstWhere((x)=>x['ID_PROMO'].toString()==id);if((p['JENIS_PROMO']??'').toString().toUpperCase()=='SURPRISE')return num.tryParse(p['HARGA_PAKET']?.toString()??'')??0;return (p['items'] as List? ?? []).whereType<Map>().fold<num>(0,(sum,it){final q=num.tryParse(it['QTY']?.toString()??'')??0;final role=(it['PERAN']??'').toString().toUpperCase();final offer=(it['JENIS_PENAWARAN']??'').toString().toUpperCase();final normal=num.tryParse(it['HARGA_NORMAL']?.toString()??'')??0;final special=num.tryParse(it['HARGA_PROMO']?.toString()??'')??normal;return sum+q*(role=='BONUS'?0:offer=='HARGA_KHUSUS'?special:normal);});}
    paid.text=totalFor(promoId).toStringAsFixed(0);
    final ok=await showDialog<bool>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,refresh)=>AlertDialog(title:const Text('KEEP Promo'),content:SizedBox(width:440,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
      DropdownButtonFormField<String>(value:promoId,isExpanded:true,decoration:const InputDecoration(labelText:'Pilih promo untuk KEEP'),items:promos.map((p)=>DropdownMenuItem(value:p['ID_PROMO'].toString(),child:Text(p['KODE_PROMO'].toString()+' · '+p['NAMA_PROMO'].toString()))).toList(),onChanged:(v)=>refresh((){promoId=v;paid.text=totalFor(v).toStringAsFixed(0);})),
      TextField(controller:name,decoration:const InputDecoration(labelText:'Nama pelanggan *')),
      TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'Nomor telepon / WhatsApp *')),
      DropdownButtonFormField<String>(value:method,decoration:const InputDecoration(labelText:'Metode pembayaran'),items:const ['Tunai','QRIS','Transfer'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>refresh(()=>method=v??'Tunai')),
      DropdownButtonFormField<String>(value:paymentStatus,decoration:const InputDecoration(labelText:'Status pembayaran'),items:const [DropdownMenuItem(value:'SUDAH DIBAYAR',child:Text('Sudah Dibayar')),DropdownMenuItem(value:'BELUM DIBAYAR',child:Text('Belum Dibayar'))],onChanged:(v)=>refresh(()=>paymentStatus=v??'SUDAH DIBAYAR')),
      if(paymentStatus=='SUDAH DIBAYAR'&&method=='Tunai')TextField(controller:paid,keyboardType:TextInputType.number,decoration:InputDecoration(labelText:'Uang diterima · total '+formatRupiah(totalFor(promoId)))),
      const Text('Hak promo disimpan dan belum masuk antrean. Pelanggan mengambilnya nanti melalui Kasir > Cari Hak.',style:TextStyle(fontSize:12)),
    ]))),actions:[TextButton(onPressed:()=>Navigator.pop(ctx,false),child:const Text('Batal')),FilledButton(onPressed:()=>Navigator.pop(ctx,true),child:const Text('Simpan KEEP'))])));
    if(ok!=true)return;
    try{final r=await widget.api.call('ownerKeepPromo',{'ownerToken':widget.ownerToken,'promoId':promoId,'customer':name.text.trim(),'phone':phone.text.trim(),'method':method,'paymentStatus':paymentStatus,'amountReceived':paymentStatus=='BELUM DIBAYAR'?0:(num.tryParse(paid.text)??0)});if(mounted){await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('Struk KEEP Promo'),content:SizedBox(width:380,child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[Text('No: ${r['id']}'),Text('Pelanggan: ${name.text.trim().toUpperCase()}'),Text('WhatsApp: ${phone.text.trim()}'),Text('Total: ${formatRupiah(r['total'])}'),Text('STATUS: ${r['paymentStatus']}',style:const TextStyle(fontWeight:FontWeight.bold)),const Text('Hak promo tersimpan dan belum masuk antrean.')])),actions:[FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('Selesai'))]));_showTopNotice(context, SnackBar(content:Text('KEEP tersimpan: '+r['id'].toString())));await load();}}
    catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}
  }
  Future<void> createOnlineOrder() async {
    final customer=TextEditingController(), phone=TextEditingController(), address=TextEditingController(), note=TextEditingController(), qty=TextEditingController(text:'1'), received=TextEditingController(text:'0');
    final activeMenu=menus.where((m)=>(m['STATUS']??'').toString().toUpperCase()=='AKTIF').toList();
    final promoList=(data['promos'] as List? ?? []).whereType<Map>().where((p)=>(p['STATUS']??'').toString().toUpperCase()=='AKTIF').toList();
    if(activeMenu.isEmpty){_showTopNotice(context, const SnackBar(content:Text('Belum ada menu aktif.')));return;}
    String? sku=activeMenu.first['SKU']?.toString(), promoId; String method='Tunai', pickupMode='QUEUE', paymentStatus='BELUM DIBAYAR'; DateTime pickupDate=DateTime.now(); String pickupTime='11:00';
    final cartItems=<Map<String,dynamic>>[];
    Map? selectedPromo(){for(final p in promoList){if(p['ID_PROMO']?.toString()==promoId)return p;}return null;}
    final ok=await showDialog<bool>(context:context,builder:(dc)=>StatefulBuilder(builder:(dc,refresh){
      final promo=selectedPromo();
      final promoItems=(promo?['items'] as List? ?? []).whereType<Map>().toList();
      final isSurprise=(promo?['JENIS_PROMO']??'').toString().toUpperCase()=='SURPRISE';
      final isKeep=pickupMode=='KEEP';
      return AlertDialog(title:const Text('Tambah pesanan online'),content:SizedBox(width:600,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:customer,decoration:const InputDecoration(labelText:'Nama pelanggan *')),
        TextField(controller:phone,keyboardType:TextInputType.phone,decoration:const InputDecoration(labelText:'WhatsApp *')),
        TextField(controller:address,maxLines:2,decoration:const InputDecoration(labelText:'Alamat pengantaran / catatan lokasi')),
        DropdownButtonFormField<String>(value:promoId,decoration:const InputDecoration(labelText:'Promo (opsional)'),items:[const DropdownMenuItem<String>(value:null,child:Text('Tanpa promo')),...promoList.map((p)=>DropdownMenuItem<String>(value:p['ID_PROMO'].toString(),child:Text((p['KODE_PROMO']??'').toString()+' · '+(p['NAMA_PROMO']??'').toString())))],onChanged:(v)=>refresh(()=>promoId=v)),
        if(promo!=null)...[
          const SizedBox(height:8),Align(alignment:Alignment.centerLeft,child:Text('Menu yang termasuk dalam promo Owner',style:TextStyle(fontWeight:FontWeight.bold))),
          ...promoItems.map((it){final role=(it['PERAN']??'BELI').toString().toUpperCase();final offer=(it['JENIS_PENAWARAN']??'').toString().toUpperCase();final price=role=='BONUS'?'GRATIS':offer=='HARGA_KHUSUS'?'Rp ${it['HARGA_PROMO']??0} / menu':'Harga normal';return ListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text((it['NAMA_MENU']??it['SKU']??'Menu').toString()),subtitle:Text('Qty ${it['QTY']??1} · ${role=='BONUS'?'Bonus':price}'));}),
          if(isSurprise)const Text('Paket Surprise tetap mengikuti alur pengambilan Surprise.',style:TextStyle(fontSize:12)),
        ],
        DropdownButtonFormField<String>(value:method,decoration:const InputDecoration(labelText:'Metode pembayaran'),items:const ['Tunai','QRIS','Transfer'].map((v)=>DropdownMenuItem(value:v,child:Text(v))).toList(),onChanged:(v)=>refresh(()=>method=v??'Tunai')),
        DropdownButtonFormField<String>(value:paymentStatus,decoration:const InputDecoration(labelText:'Status pembayaran'),items:const [DropdownMenuItem(value:'BELUM DIBAYAR',child:Text('Belum Dibayar')),DropdownMenuItem(value:'MENUNGGU VERIFIKASI',child:Text('Menunggu Verifikasi'))],onChanged:(v)=>refresh(()=>paymentStatus=v??'BELUM DIBAYAR')),
        if(isKeep&&paymentStatus!='BELUM DIBAYAR'&&method=='Tunai')TextField(controller:received,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Uang diterima (Tunai)')),
        DropdownButtonFormField<String>(value:pickupMode,decoration:const InputDecoration(labelText:'Waktu pengambilan'),items:const [DropdownMenuItem(value:'QUEUE',child:Text('Antrean sekarang')),DropdownMenuItem(value:'MANUAL',child:Text('Tentukan jadwal')),DropdownMenuItem(value:'KEEP',child:Text('KEEP / Simpan hak promo'))],onChanged:(v)=>refresh(()=>pickupMode=v??'QUEUE')),
        if(pickupMode=='MANUAL')Row(children:[Expanded(child:TextButton.icon(onPressed:()async{final d=await showDatePicker(context:dc,initialDate:pickupDate,firstDate:DateTime.now(),lastDate:DateTime.now().add(const Duration(days:90)));if(d!=null)refresh(()=>pickupDate=d);},icon:const Icon(Icons.calendar_month),label:Text(pickupDate.toIso8601String().substring(0,10)))),SizedBox(width:120,child:TextFormField(initialValue:pickupTime,decoration:const InputDecoration(labelText:'Jam HH:mm'),onChanged:(v)=>pickupTime=v))]),
        if(pickupMode!='KEEP' && !isSurprise)...[
          const Divider(),Align(alignment:Alignment.centerLeft,child:Text(promo==null?'Pilih menu':'Menu tambahan di luar promo',style:const TextStyle(fontWeight:FontWeight.bold))),
          DropdownButtonFormField<String>(value:sku,isExpanded:true,decoration:const InputDecoration(labelText:'Pilih menu tambahan'),items:activeMenu.map((m)=>DropdownMenuItem(value:m['SKU'].toString(),child:Text((m['NAMA']??'').toString()+' · Rp '+(m['HARGA']??0).toString()))).toList(),onChanged:(v)=>refresh(()=>sku=v)),
          TextField(controller:qty,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Jumlah menu tambahan')),
          Align(alignment:Alignment.centerRight,child:TextButton.icon(onPressed:sku==null?null:(){final q=int.tryParse(qty.text)??0;if(q<1)return;final i=cartItems.indexWhere((x)=>x['sku']==sku);if(i>=0)cartItems[i]['qty']=(cartItems[i]['qty'] as int)+q;else cartItems.add({'sku':sku,'qty':q});qty.text='1';refresh((){});},icon:const Icon(Icons.add),label:const Text('Tambah menu'))),
          ...cartItems.asMap().entries.map((e){final m=activeMenu.firstWhere((x)=>x['SKU'].toString()==e.value['sku']);return ListTile(dense:true,title:Text((m['NAMA']??'').toString()),subtitle:Text('Jumlah '+e.value['qty'].toString()),trailing:IconButton(icon:const Icon(Icons.delete_outline),onPressed:()=>refresh(()=>cartItems.removeAt(e.key))));}),
        ],
        TextField(controller:note,maxLines:2,decoration:const InputDecoration(labelText:'Catatan pesanan')),
        Text(isKeep?'KEEP menyimpan hak promo dan tidak langsung masuk antrean.':'QRIS/Transfer menunggu verifikasi. Pesanan terjadwal mengikuti kapasitas slot.',style:const TextStyle(fontSize:12,fontWeight:FontWeight.w600))
      ]))),actions:[TextButton(onPressed:()=>Navigator.pop(dc,false),child:const Text('Batal')),FilledButton(onPressed:()=>Navigator.pop(dc,true),child:const Text('Simpan pesanan'))]);
    }));
    if(ok!=true)return;
    if(customer.text.trim().isEmpty||phone.text.trim().isEmpty||(pickupMode!='KEEP'&&address.text.trim().isEmpty)||(pickupMode=='KEEP'&&promoId==null)||((cartItems.isEmpty&&promoId==null))){_showTopNotice(context, const SnackBar(content:Text('Lengkapi nama, WhatsApp, alamat, serta menu atau promo. KEEP wajib memilih promo.')));return;}
    try{
      if(pickupMode=='KEEP'){
        final result=await widget.api.call('ownerKeepPromo',{'ownerToken':widget.ownerToken,'customer':customer.text.trim(),'phone':phone.text.trim(),'promoId':promoId,'method':method,'paymentStatus':paymentStatus,'amountReceived':paymentStatus=='BELUM DIBAYAR'?0:(num.tryParse(received.text)??0)});
        if(!mounted)return;
        await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('Struk KEEP Promo Online'),content:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('No: ${result['id']}'),Text('Pelanggan: ${customer.text.trim()}'),Text('WhatsApp: ${phone.text.trim()}'),Text('Total: ${formatRupiah(result['total'])}'),Text('STATUS: ${result['paymentStatus']}',style:const TextStyle(fontWeight:FontWeight.bold)),const Text('Hak promo tersimpan untuk dijadwalkan melalui Kasir > Cari Hak.')] ),actions:[FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('Selesai'))]));_showTopNotice(context, SnackBar(content:Text('KEEP tersimpan. ID ${result['id']??'-'} · hak promo siap dicari di Kasir.')));
      }else{
        final result=await widget.api.call('ownerCreateOnlineOrder',{'ownerToken':widget.ownerToken,'customer':customer.text.trim(),'customerPhone':phone.text.trim(),'customerAddress':address.text.trim(),'note':note.text.trim(),'items':cartItems,'promoId':promoId,'method':method,'paymentStatus':paymentStatus,'pickupMode':pickupMode,'pickupDate':pickupMode=='MANUAL'?pickupDate.toIso8601String().substring(0,10):'','pickupTime':pickupMode=='MANUAL'?pickupTime:''});
        if(!mounted)return;
        final receiptOrder=result['order'] as Map? ?? {};
        final receiptItems=(result['items'] as List? ?? []).whereType<Map>().toList();
        await showDialog<void>(context:context,builder:(c)=>AlertDialog(title:const Text('Struk Pesanan Online'),content:SizedBox(width:380,child:SingleChildScrollView(child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisSize:MainAxisSize.min,children:[Text('No: ${result['id']??'-'}'),Text('Pelanggan: ${customer.text.trim()}'),Text('WhatsApp: ${phone.text.trim()}'),Text('Alamat: ${address.text.trim()}'),if((receiptOrder['TANGGAL_AMBIL']??'').toString().isNotEmpty)Text('Jadwal: ${receiptOrder['TANGGAL_AMBIL']} ${receiptOrder['WAKTU_AMBIL']??''}'),const Divider(),...receiptItems.map((it)=>Text('${it['NAMA_PRODUK']} x${it['QTY']} · ${formatRupiah(it['TOTAL_BARIS'])}')),const Divider(),Text('TOTAL: ${formatRupiah(result['total'])}'),Text('STATUS: ${result['paymentStatus']??paymentStatus}',style:const TextStyle(fontWeight:FontWeight.bold)),Text('Metode: $method')]))),actions:[FilledButton(onPressed:()=>Navigator.pop(c),child:const Text('Selesai'))]));
        _showTopNotice(context, const SnackBar(content:Text('Pesanan online tersimpan.')));
      }
      await load();
    }catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString().replaceFirst('Exception: ',''))));}
    finally{customer.dispose();phone.dispose();address.dispose();note.dispose();qty.dispose();received.dispose();}
  }
  Future<void> runReport()async{try{final r=await widget.api.call('ownerGetReport',{'ownerToken':widget.ownerToken,'start':key(from),'end':key(to)});if(mounted)setState(()=>report=r);}catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString())));}}
  Future<void> settings()async{
    final cap=TextEditingController(text:(data['config']?['capacity']??5).toString()),slot=TextEditingController(text:(data['config']?['slotMinutes']??30).toString()),a=TextEditingController(text:(data['config']?['alertBaruMinutes']??10).toString()),b=TextEditingController(text:(data['config']?['alertProsesMinutes']??30).toString()),c=TextEditingController(text:(data['config']?['alertSiapMinutes']??15).toString()),staff=TextEditingController(text:((data['staff'] as List? ?? []).join(', ')));
    final ok=await showDialog<bool>(context:context,builder:(x)=>AlertDialog(title:const Text('Pengaturan operasional'),content:SizedBox(width:440,child:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:cap,decoration:const InputDecoration(labelText:'Kapasitas slot')),TextField(controller:slot,decoration:const InputDecoration(labelText:'Durasi slot 15/30/60 menit')),TextField(controller:a,decoration:const InputDecoration(labelText:'Alarm BARU (menit)')),TextField(controller:b,decoration:const InputDecoration(labelText:'Alarm DIPROSES (menit)')),TextField(controller:c,decoration:const InputDecoration(labelText:'Alarm SIAP DIAMBIL (menit)')),TextField(controller:staff,decoration:const InputDecoration(labelText:'Petugas (pisahkan koma)'))]))),actions:[TextButton(onPressed:()=>Navigator.pop(x,false),child:const Text('Batal')),FilledButton(onPressed:()=>Navigator.pop(x,true),child:const Text('Simpan'))]));
    if(ok!=true)return;
    try{await widget.api.call('ownerSaveSettings',{'ownerToken':widget.ownerToken,'capacity':int.tryParse(cap.text),'slotMinutes':int.tryParse(slot.text),'alertBaruMinutes':int.tryParse(a.text),'alertProsesMinutes':int.tryParse(b.text),'alertSiapMinutes':int.tryParse(c.text),'staff':staff.text.split(',').map((x)=>x.trim()).where((x)=>x.isNotEmpty).toList()});await load();}catch(e){if(mounted)_showTopNotice(context, SnackBar(content:Text(e.toString())));}
  }
  @override Widget build(BuildContext context){
    final orders=(data['orders'] as List? ?? []).whereType<Map>().toList();
    final today=DateTime.now();
    final todays=orders.where((o){final d=DateTime.tryParse((o['WAKTU']??'').toString());return d!=null&&d.year==today.year&&d.month==today.month&&d.day==today.day;}).toList();
    final pages=<Widget>[
      ListView(padding:const EdgeInsets.all(16),children:[Text('Dashboard Owner',style:Theme.of(context).textTheme.headlineSmall),Wrap(spacing:8,children:[_metric('Omzet hari ini',money(todays.fold<num>(0,(v,o)=>v+(num.tryParse(o['TOTAL']?.toString()??'')??0))),Icons.payments),_metric('Transaksi hari ini',todays.length.toString(),Icons.receipt),_metric('Menu',menus.length.toString(),Icons.restaurant_menu)]),const Text('Pesanan terbaru',style:TextStyle(fontWeight:FontWeight.bold)),...orders.reversed.take(25).map((o)=>ListTile(title:Text((o['ID_TRANSAKSI']??'-').toString()),subtitle:Text((o['NAMA_PELANGGAN']??'Pelanggan').toString()+' · '+(o['STATUS_PESANAN']??'-').toString()),trailing:Text(money(o['TOTAL']))) )]),
      ListView(padding:const EdgeInsets.all(16),children:[Row(children:[const Expanded(child:Text('Kelola menu',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),FilledButton.icon(onPressed:()=>editMenu(),icon:const Icon(Icons.add),label:const Text('Tambah'))]),...menus.map((m)=>ListTile(title:Text((m['NAMA']??'-').toString()),subtitle:Text((m['SKU']??'').toString()+' · '+(m['KATEGORI']??'').toString()+' · '+(m['STATUS']??'').toString()),trailing:IconButton(onPressed:()=>editMenu(m),icon:const Icon(Icons.edit))))]),
      ListView(padding:const EdgeInsets.all(16),children:[Row(children:[const Expanded(child:Text('Kelola promo',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),FilledButton.icon(onPressed:createPromo,icon:const Icon(Icons.add),label:const Text('Tambah'))]),const Text('Buat paket promo, atur periode, lalu kelola status dan hak pelanggan.'),const SizedBox(height:12),...promosList.map((p) => Card(
        child: ListTile(
          leading: const Icon(Icons.local_offer_outlined),
          title: Text((p['NAMA_PROMO'] ?? '-').toString()),
          subtitle: Text('${p['KODE_PROMO'] ?? ''} · ${p['JENIS_PROMO'] ?? ''} · ${p['STATUS'] ?? ''}'),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(onPressed: () => editPromo(p), icon: const Icon(Icons.edit)),
              Switch(value: (p['STATUS'] ?? '').toString().toUpperCase() == 'AKTIF', onChanged: (v) => setPromoActive(p, v)),
            ],
          ),
        ),
      )),const SizedBox(height:8),FilledButton.icon(onPressed:keepPromo,icon:const Icon(Icons.bookmark_add_outlined),label:const Text('KEEP / Simpan Hak Promo')),const SizedBox(height:8),OutlinedButton.icon(onPressed:keepPromoHistory,icon:const Icon(Icons.history),label:const Text('Riwayat KEEP / Hak Promo')),const SizedBox(height:8),OutlinedButton.icon(onPressed:promos,icon:const Icon(Icons.local_offer_outlined),label:const Text('Daftar promo & status'))]),
      ListView(padding:const EdgeInsets.all(16),children:[
        Row(children:[const Expanded(child:Text('Pesanan Online',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold))),FilledButton.icon(onPressed:createOnlineOrder,icon:const Icon(Icons.add),label:const Text('Tambah pesanan'))]),
        const Text('Pesanan online yang dibuat Owner tercatat di transaksi bersama dan tidak mengganggu kasir.'),
        ...orders.where((o)=>(o['PLATFORM']??'').toString().toUpperCase().contains('OWNER MANUAL')).toList().reversed.map((o)=>ListTile(
          leading:const Icon(Icons.shopping_bag_outlined),
          title:Text((o['NAMA_PELANGGAN']??'Pelanggan').toString()),
          subtitle:Text('${o['ID_TRANSAKSI']} · ${o['STATUS_PESANAN']} · ${o['STATUS_BAYAR']}'),
          trailing:Text(money(o['TOTAL'])),
        )),
      ]),
      ListView(padding:const EdgeInsets.all(16),children:[const Text('Laporan penjualan',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),ListTile(title:const Text('Tanggal mulai'),subtitle:Text(key(from)),onTap:()async{final d=await showDatePicker(context:context,initialDate:from,firstDate:DateTime(2020),lastDate:DateTime(2100));if(d!=null)setState(()=>from=d);}),ListTile(title:const Text('Tanggal akhir'),subtitle:Text(key(to)),onTap:()async{final d=await showDatePicker(context:context,initialDate:to,firstDate:from,lastDate:DateTime(2100));if(d!=null)setState(()=>to=d);}),FilledButton(onPressed:runReport,child:const Text('Tampilkan laporan')),if(report.isNotEmpty)...[_metric('Omzet',money(report['revenue']),Icons.payments),_metric('Jumlah transaksi',(report['transactionCount']??0).toString(),Icons.receipt),_metric('Lunas',(report['paidCount']??0).toString(),Icons.check_circle),Text('Status: '+(report['statusCounts']??{}).toString())]]),
      ListView(padding:const EdgeInsets.all(16),children:[const Text('Pengaturan operasional',style:TextStyle(fontSize:20,fontWeight:FontWeight.bold)),const Text('Kapasitas, durasi slot, batas alarm, dan daftar petugas.'),FilledButton.icon(onPressed:settings,icon:const Icon(Icons.settings),label:const Text('Ubah pengaturan'))]),
    ];
    return Column(children:[if(loading)const LinearProgressIndicator(),if(error!=null)Text(error!),SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children:[_nav('Ringkasan',0),_nav('Menu',1),_nav('Promo',2),_nav('Pesanan Online',3),_nav('Laporan',4),_nav('Pengaturan',5)])),Expanded(child:IndexedStack(index:tab,children:pages))]);
  }
  Widget _nav(String t,int i)=>TextButton(onPressed:()=>setState(()=>tab=i),child:Text(t,style:TextStyle(fontWeight:tab==i?FontWeight.bold:FontWeight.normal)));
  Widget _metric(String t,String v,IconData icon)=>SizedBox(width:160,height:105,child:Card(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Icon(icon),Text(v,style:const TextStyle(fontWeight:FontWeight.bold)),Text(t)]))));
}


class SyncQueuePage extends StatefulWidget {
  final PosApi api;
  const SyncQueuePage({super.key, required this.api});

  @override
  State<SyncQueuePage> createState() => _SyncQueuePageState();
}

class _SyncQueuePageState extends State<SyncQueuePage> {
  List<SyncQueueItem> items = [];
  bool loading = true;
  bool syncing = false;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    final rows = await PosLocalStore.instance.list();
    if (!mounted) return;
    setState(() { items = rows; loading = false; });
  }

  Future<void> retryQueue() async {
    if (syncing) return;
    setState(() => syncing = true);
    try {
      final queued = await PosLocalStore.instance.list();
      for (final item in queued.where((e) => e.status == 'pending' || e.status == 'failed')) {
        if (item.error?.contains('ID server berbeda') == true) {
          await PosLocalStore.instance.mark(item.id,'blocked',error:item.error);
          continue;
        }
        if (!await PosLocalStore.instance.claim(item.id)) continue;
        await load();
        try {
          final result = await widget.api.call(item.action, item.payload);
          final serverId = (result['id'] ?? item.id).toString();
          if (serverId != item.id) {
            await PosLocalStore.instance.mark(item.id,'blocked',error:'ID server berbeda ($serverId). Perbarui/deploy Apps Script sebelum mengirim ulang.');
            continue;
          }
          await PosLocalStore.instance.mark(item.id, 'synced');
        } catch (e) {
          await PosLocalStore.instance.mark(item.id, 'failed', error: e.toString());
        }
      }
    } finally {
      if (mounted) setState(() => syncing = false);
      await load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final pending = items.where((e) => e.status == 'pending' || e.status == 'sending').length;
    final failed = items.where((e) => e.status == 'failed' || e.status == 'blocked').length;
    final synced = items.where((e) => e.status == 'synced').length;
    final Color stateColor = failed > 0 && synced > 0
        ? Colors.orange
        : failed > 0
            ? Colors.red
            : pending > 0
                ? Colors.blue
                : Colors.green;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Sinkronisasi Transaksi'),
        actions: [IconButton(onPressed: load, icon: const Icon(Icons.refresh), tooltip: 'Muat ulang')],
      ),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Icon(Icons.cloud_upload, color: stateColor, size: 30),
                          const SizedBox(width: 10),
                          const Expanded(child: Text('Status sinkronisasi', style: TextStyle(fontWeight: FontWeight.bold))),
                        ]),
                        const SizedBox(height: 14),
                        Wrap(spacing: 8, runSpacing: 8, children: [
                          Chip(label: Text('Menunggu: $pending')),
                          Chip(label: Text('Berhasil: $synced')),
                          Chip(label: Text('Gagal: $failed')),
                        ]),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: syncing || (pending == 0 && failed == 0) ? null : retryQueue,
                            icon: syncing
                                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                                : const Icon(Icons.cloud_upload),
                            label: Text(syncing ? 'Mengirim antrean...' : 'Coba sinkronkan sekarang'),
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text('Pengiriman ulang menggunakan ID antrean yang sama. Data tidak dihapus dari perangkat hanya karena gagal dikirim.',
                          style: TextStyle(fontSize: 12, color: Colors.grey)),
                      ]),
                    ),
                  ),
                  if (items.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 50),
                      child: Center(child: Text('Belum ada transaksi dalam antrean sinkronisasi.')),
                    )
                  else
                    ...items.map((item) => Card(
                      child: ListTile(
                        leading: Icon(
                          item.status == 'synced' ? Icons.check_circle :
                          item.status == 'failed' || item.status == 'blocked' ? Icons.error :
                          Icons.cloud_upload,
                          color: item.status == 'synced' ? Colors.green :
                          item.status == 'failed' || item.status == 'blocked' ? Colors.red : Colors.blue,
                        ),
                        title: Text(item.id),
                        subtitle: Text('${item.action} · ${item.status}${item.error == null ? '' : '\\n${item.error}'}'),
                        trailing: Text(
                          '${item.createdAt.hour.toString().padLeft(2, '0')}:${item.createdAt.minute.toString().padLeft(2, '0')}',
                        ),
                      ),
                    )),
                ],
              ),
            ),
    );
  }
}

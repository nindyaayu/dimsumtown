import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const DimsumtownApp());
}

class DimsumtownApp extends StatelessWidget {
  const DimsumtownApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'DIMSUMTOWN POS',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFFE87524)),
        useMaterial3: true,
        scaffoldBackgroundColor: const Color(0xFFF7F7F7),
      ),
      home: const CashierHomePage(),
    );
  }
}

class CashierHomePage extends StatefulWidget {
  const CashierHomePage({super.key});

  @override
  State<CashierHomePage> createState() => _CashierHomePageState();
}

class _CashierHomePageState extends State<CashierHomePage> {
  static const _printerMacKey = 'printer_mac';
  List<BluetoothInfo> _paired = [];
  String? _printerMac;
  String? _printerName;
  bool _connected = false;
  bool _busy = false;
  String _message = 'Hubungkan printer Bluetooth untuk memulai.';
  final List<_CartLine> _cart = [];

  @override
  void initState() {
    super.initState();
    _loadPrinterPreference();
  }

  Future<void> _loadPrinterPreference() async {
    final prefs = await SharedPreferences.getInstance();
    final mac = prefs.getString(_printerMacKey);
    if (!mounted) return;
    setState(() => _printerMac = mac);
    await _refreshPairedPrinters();
    if (mac != null) {
      final found = _paired.where((p) => p.macAdress == mac).toList();
      if (found.isNotEmpty) {
        await _connectPrinter(found.first, silent: true);
      }
    }
  }

  Future<void> _refreshPairedPrinters() async {
    setState(() => _busy = true);
    try {
      final enabled = await PrintBluetoothThermal.bluetoothEnabled;
      if (!enabled) {
        setState(() => _message = 'Aktifkan Bluetooth Android terlebih dahulu.');
        return;
      }
      final devices = await PrintBluetoothThermal.pairedBluetooths;
      if (!mounted) return;
      setState(() {
        _paired = devices;
        _message = devices.isEmpty
            ? 'Belum ada printer yang dipasangkan di pengaturan Bluetooth Android.'
            : 'Pilih printer yang sudah dipasangkan.';
      });
    } catch (e) {
      if (mounted) setState(() => _message = 'Gagal membaca perangkat: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectPrinter(BluetoothInfo device, {bool silent = false}) async {
    setState(() => _busy = true);
    try {
      final ok = await PrintBluetoothThermal.connect(macPrinterAddress: device.macAdress);
      if (!ok) throw Exception('Printer menolak koneksi.');
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_printerMacKey, device.macAdress);
      if (!mounted) return;
      setState(() {
        _printerMac = device.macAdress;
        _printerName = device.name;
        _connected = true;
        _message = 'Terhubung ke ${device.name}.';
      });
      if (!silent) _notice('Printer berhasil dihubungkan.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _connected = false;
          _message = 'Koneksi gagal: $e';
        });
      }
      if (!silent) _notice('Koneksi printer gagal: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _printTest() async {
    if (!_connected) {
      _notice('Hubungkan printer terlebih dahulu.');
      return;
    }
    setState(() => _busy = true);
    try {
      final bytes = <int>[
        0x1B, 0x40, // initialize
        0x1B, 0x61, 0x01, // center
        ...'DIMSUMTOWN\\n'.codeUnits,
        ...'UJI CETAK BERHASIL\\n'.codeUnits,
        0x1B, 0x61, 0x00, // left
        ...'Printer: ${_printerName ?? 'Bluetooth'}\\n'.codeUnits,
        ...'Kertas: 58 mm\\n\\n\\n'.codeUnits,
        0x1D, 0x56, 0x00, // full cut (ignored by some models)
      ];
      final ok = await PrintBluetoothThermal.writeBytes(bytes);
      if (!ok) throw Exception('Printer tidak menerima data.');
      _notice('Perintah cetak berhasil dikirim.');
    } catch (e) {
      _notice('Gagal mencetak: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _addDemoItem() {
    setState(() => _cart.add(_CartLine('Dimsum Original', 1, 12000)));
  }

  void _notice(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('DIMSUMTOWN POS', style: TextStyle(fontWeight: FontWeight.w800)),
        actions: [
          IconButton(
            tooltip: 'Pengaturan printer',
            onPressed: _busy ? null : _showPrinterSettings,
            icon: const Icon(Icons.print_outlined),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 760;
          final menu = _buildMenuPanel();
          final cart = _buildCartPanel();
          return Padding(
            padding: const EdgeInsets.all(16),
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Expanded(flex: 6, child: menu),
                    const SizedBox(width: 16),
                    Expanded(flex: 4, child: cart),
                  ])
                : Column(children: [
                    Expanded(flex: 5, child: menu),
                    const SizedBox(height: 12),
                    Expanded(flex: 4, child: cart),
                  ]),
          );
        },
      ),
    );
  }

  Widget _buildMenuPanel() => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Menu Kasir', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Kerangka awal. Data menu akan dihubungkan ke backend Dimsumtown setelah API aman disiapkan.'),
            const SizedBox(height: 16),
            Wrap(spacing: 10, runSpacing: 10, children: [
              FilledButton.tonalIcon(
                onPressed: _addDemoItem,
                icon: const Icon(Icons.add_shopping_cart),
                label: const Text('Tambah item uji'),
              ),
            ]),
            const Spacer(),
            const Text('Katalog produk produksi belum diaktifkan pada kerangka ini.',
                style: TextStyle(color: Colors.black54)),
          ]),
        ),
      );

  Widget _buildCartPanel() {
    final total = _cart.fold<int>(0, (sum, line) => sum + line.price * line.qty);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Keranjang', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Expanded(
            child: _cart.isEmpty
                ? const Center(child: Text('Belum ada item'))
                : ListView.builder(
                    itemCount: _cart.length,
                    itemBuilder: (context, index) {
                      final item = _cart[index];
                      return ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.name),
                        subtitle: Text('x${item.qty}'),
                        trailing: Text('Rp ${(item.price * item.qty).toString()}'),
                      );
                    },
                  ),
          ),
          const Divider(),
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            const Text('Total', style: TextStyle(fontWeight: FontWeight.bold)),
            Text('Rp $total', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20)),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _busy ? null : _printTest,
              icon: const Icon(Icons.print),
              label: const Text('UJI CETAK LANGSUNG'),
            ),
          ),
          const SizedBox(height: 8),
          Text(_message, style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ]),
      ),
    );
  }

  Future<void> _showPrinterSettings() async {
    await _refreshPairedPrinters();
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Printer Bluetooth', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            const Text('Pasangkan RPP02N melalui pengaturan Bluetooth Android terlebih dahulu.'),
            const SizedBox(height: 12),
            if (_paired.isEmpty)
              const Text('Tidak ada perangkat yang sudah dipasangkan.')
            else
              ..._paired.map((device) => ListTile(
                    leading: const Icon(Icons.print_outlined),
                    title: Text(device.name),
                    subtitle: Text(device.macAdress),
                    trailing: _printerMac == device.macAdress ? const Icon(Icons.check_circle, color: Colors.green) : null,
                    onTap: _busy ? null : () async {
                      Navigator.pop(context);
                      await _connectPrinter(device);
                    },
                  )),
            TextButton.icon(
              onPressed: _busy ? null : () async {
                Navigator.pop(context);
                await _refreshPairedPrinters();
                if (mounted) _showPrinterSettings();
              },
              icon: const Icon(Icons.refresh),
              label: const Text('Muat ulang perangkat'),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CartLine {
  const _CartLine(this.name, this.qty, this.price);
  final String name;
  final int qty;
  final int price;
}

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/ble_constants.dart';
import '../helpers/database_helper.dart';
import 'wifi_config_screen.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({super.key});

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> with WidgetsBindingObserver {
  List<ScanResult> _scanResults = [];
  bool _isScanning = false;
  String _statusMessage = '';
  BluetoothDevice? _connectedDevice;
  StreamSubscription<List<ScanResult>>? _scanSubscription;
  
  // Keep track of previously connected Jetson devices
  final Map<String, ScanResult> _knownDevices = {};
  List<Map<String, dynamic>> _savedDevices = [];

  @override
  void initState() {
    super.initState();
    // Register lifecycle observer to handle app exit/disconnects
    WidgetsBinding.instance.addObserver(this);
    _checkPermissions();
    _refreshSavedDevices();
  }

  Future<void> _refreshSavedDevices() async {
    final devices = await DatabaseHelper.instance.getSavedDevices();
    if (mounted) {
      setState(() {
        _savedDevices = devices;
      });
    }
  }

  Future<void> _checkPermissions() async {
    if (await Permission.bluetoothScan.request().isGranted &&
        await Permission.bluetoothConnect.request().isGranted &&
        await Permission.location.request().isGranted) {
      setState(() {
        _statusMessage = 'Permissions granted. Tap scan to start.';
      });
    } else {
      setState(() {
        _statusMessage = 'Permissions denied. Please enable them in settings.';
      });
    }
  }

  Future<void> _startScan() async {
    // Cancel any existing scan subscription
    await _scanSubscription?.cancel();
    _scanSubscription = null;

    try {
      await FlutterBluePlus.stopScan();
    } catch (e) {
      print('Stop scan error ignored: $e');
    }

    await Future.delayed(const Duration(milliseconds: 500));

    setState(() {
      _isScanning = true;
      _statusMessage = 'Scanning for devices...';
    });

    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 15),
        androidUsesFineLocation: true,
        // Try LowPower if Balanced fails on this device
        // androidScanMode: AndroidScanMode.lowLatency,
      );

      // Listen to scan results and update UI in real-time
      _scanSubscription = FlutterBluePlus.scanResults.listen(
        (results) {
          if (mounted) {
            // Store newly discovered devices
            for (var result in results) {
              _knownDevices[result.device.remoteId.toString()] = result;
            }
            
            // Combine current scan results with known devices
            _updateScanResults();
          }
        },
        onError: (error) {
          print('Scan error: $error');
          if (mounted) {
            setState(() {
              _statusMessage = 'Scan error: $error';
            });
          }
        },
      );

      // Wait for scan to complete
      await Future.delayed(const Duration(seconds: 15));
      
      // Stop scanning
      await FlutterBluePlus.stopScan();

      if (mounted) {
        setState(() {
          _isScanning = false;
          _statusMessage = _scanResults.isEmpty
              ? 'No devices found'
              : 'Found ${_scanResults.length} device(s)';
        });
      }
    } catch (e) {
      print('Scan exception: $e');
      final errorText = e.toString().toLowerCase();

      // 4. CATCH ERROR CODE 2 SPECIFICALLY
      if (errorText.contains('scan_failed_application_registration_failed') ||
          errorText.contains('android-code: 2')) {
        print('Bluetooth Stack Error Detected. Attempting recovery...');

        if (mounted) {
          setState(() {
            _isScanning = false;
            _statusMessage = 'Bluetooth system error. Resetting adapter...';
          });
        }

        if (Platform.isAndroid) {
          try {
            await FlutterBluePlus.turnOff();
          } catch (toggleError) {
            print('Turn off failed: $toggleError');
          }
          await Future.delayed(const Duration(seconds: 1));
          try {
            await FlutterBluePlus.turnOn();
          } catch (toggleError) {
            print('Turn on failed: $toggleError');
          }
          await Future.delayed(const Duration(seconds: 1));

          // Retry scan once recursively
          await _startScan();
          return;
        }
      }

      // Friendly handling for Bluetooth-off PlatformException
      String friendlyMessage = 'Error: $e';

      if (e is PlatformException ||
          errorText.contains('bluetooth must be turned on') ||
          errorText.contains('bluetooth is off') ||
          errorText.contains('bluetooth off')) {
        friendlyMessage = 'Please turn on bluetooth for scanning.';
      }

      if (mounted) {
        setState(() {
          _isScanning = false;
          _statusMessage = friendlyMessage;
        });

        // Show an unobtrusive SnackBar with instructions
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(friendlyMessage),
            backgroundColor: Colors.orange,
          ),
        );
      }
    }
  }

  void _updateScanResults() {
    setState(() {
      // Use all known devices as the scan results
      _scanResults = _knownDevices.values.toList();
      
      // Sort: Jetson devices first, then by signal strength
      _scanResults.sort((a, b) {
        final aIsJetson = a.device.platformName == BleConstants.deviceName;
        final bIsJetson = b.device.platformName == BleConstants.deviceName;
        
        if (aIsJetson && !bIsJetson) return -1;
        if (!aIsJetson && bIsJetson) return 1;
        
        return b.rssi.compareTo(a.rssi);
      });
    });
  }

  Future<void> _connectToDevice(BluetoothDevice device) async {
    try {
      setState(() {
        _statusMessage = 'Connecting to ${device.platformName}...';
      });

      // Show connecting dialog
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => const AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Text('Connecting...'),
            ],
          ),
        ),
      );

      await device.connect(timeout: const Duration(seconds: 15), autoConnect: false);
      
      setState(() {
        _connectedDevice = device;
        _statusMessage = 'Connected! Discovering services...';
      });

      await DatabaseHelper.instance.insertDevice(device);
      await _refreshSavedDevices();

      // Close connecting dialog
      Navigator.pop(context);

      // Store this device in known devices before navigating
      final deviceId = device.remoteId.toString();
      if (!_knownDevices.containsKey(deviceId)) {
        // Create a scan result for this device if we don't have one
        final scanResult = _scanResults.firstWhere(
          (r) => r.device.remoteId == device.remoteId,
          orElse: () => ScanResult(
            device: device,
            advertisementData: AdvertisementData(
              advName: device.platformName,
              txPowerLevel: 0,
              appearance: null,
              connectable: true,
              manufacturerData: {},
              serviceData: {},
              serviceUuids: [],
            ),
            rssi: -50, // Default RSSI for known devices
            timeStamp: DateTime.now(),
          ),
        );
        _knownDevices[deviceId] = scanResult;
      }

      // Navigate to WiFi config screen
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => WifiConfigScreen(device: device),
        ),
      ).then((_) async {
        // Properly disconnect when returning from config screen
        try {
          await device.disconnect();
          print('Disconnected from ${device.platformName}');
        } catch (e) {
          print('Error disconnecting: $e');
        }
        
        if (mounted) {
          setState(() {
            _connectedDevice = null;
            _statusMessage = 'Disconnected. Device saved for quick reconnect.';
          });
          
          // Update the display to show known devices
          _updateScanResults();
        }
      });
    } catch (e) {
      // Close connecting dialog if it's open
      if (Navigator.canPop(context)) {
        Navigator.pop(context);
      }
      
      setState(() {
        _statusMessage = 'Connection failed: $e';
      });
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to connect: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _forgetDevice(String remoteId) async {
    await DatabaseHelper.instance.removeDevice(remoteId);
    await _refreshSavedDevices();
    _knownDevices.remove(remoteId);
    _updateScanResults();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Jetson Wifi Config'),
        elevation: 2,
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                ElevatedButton.icon(
                  onPressed: _isScanning ? null : _startScan,
                  icon: Icon(_isScanning ? Icons.hourglass_empty : Icons.search),
                  label: Text(_isScanning ? 'Scanning...' : 'Scan for Devices'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _statusMessage,
                  style: TextStyle(
                    color: Colors.grey[600],
                    fontSize: 14,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
          const Divider(),
          Expanded(
            child: _buildDeviceList(),
          ),
        ],
      ),
    );
  }

  Widget _buildDeviceList() {
    final savedIds = _savedDevices.map((d) => d['id'] as String).toSet();
    final discovered = _scanResults.where((result) {
      return !savedIds.contains(result.device.remoteId.toString());
    }).toList();

    if (_savedDevices.isEmpty && discovered.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.bluetooth_searching, size: 64, color: Colors.grey),
            const SizedBox(height: 16),
            const Text(
              'No devices found',
              style: TextStyle(color: Colors.grey, fontSize: 16),
            ),
            const SizedBox(height: 8),
            Text(
              'Tap "Scan for Devices" to start',
              style: TextStyle(color: Colors.grey[400], fontSize: 14),
            ),
          ],
        ),
      );
    }

    return ListView(
      children: [
        if (_savedDevices.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('SAVED DEVICES', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
          ),
          ..._savedDevices.map((deviceMap) {
            final id = deviceMap['id'] as String;
            final name = deviceMap['name'] as String;
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: ListTile(
                leading: const Icon(Icons.bluetooth_connected, color: Colors.blue),
                title: Text(name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(id, style: const TextStyle(fontSize: 12)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.red),
                      onPressed: () => _forgetDevice(id),
                    ),
                    IconButton(
                      icon: const Icon(Icons.arrow_forward_ios, color: Colors.blue),
                      onPressed: () {
                        final device = BluetoothDevice.fromId(id);
                        _connectToDevice(device);
                      },
                    ),
                  ],
                ),
              ),
            );
          }),
          if (discovered.isNotEmpty) const Divider(),
        ],
        if (discovered.isNotEmpty) ...[
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Text('DISCOVERED DEVICES', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey)),
          ),
          ...discovered.map((result) {
            final device = result.device;
            final deviceName = device.platformName.isEmpty ? 'Unknown Device' : device.platformName;
            final isJetson = deviceName == BleConstants.deviceName;
            return Card(
              margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              color: isJetson ? Colors.blue[50] : null,
              child: ListTile(
                leading: Icon(Icons.bluetooth, color: isJetson ? Colors.blue : Colors.grey),
                title: Text(
                  deviceName,
                  style: TextStyle(
                    fontWeight: isJetson ? FontWeight.bold : FontWeight.normal,
                    fontSize: 16,
                  ),
                ),
                subtitle: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const SizedBox(height: 4),
                    Text(device.remoteId.toString(), style: TextStyle(fontSize: 12, color: Colors.grey[600])),
                    const SizedBox(height: 2),
                    Text('Signal: ${result.rssi} dBm', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
                  ],
                ),
                trailing: isJetson
                    ? const Chip(
                        label: Text('Jetson', style: TextStyle(fontSize: 12)),
                        backgroundColor: Colors.blue,
                        labelStyle: TextStyle(color: Colors.white),
                      )
                    : null,
                onTap: () => _connectToDevice(device),
              ),
            );
          }),
        ],
      ],
    );
  }

  @override
  void dispose() {
    // Remove lifecycle observer
    WidgetsBinding.instance.removeObserver(this);

    _scanSubscription?.cancel();
    FlutterBluePlus.stopScan();
    _connectedDevice?.disconnect();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // When the app is being killed/detached, attempt a clean disconnect
    if (state == AppLifecycleState.detached) {
      try {
        _connectedDevice?.disconnect();
      } catch (e) {
        print('Error disconnecting on detach: $e');
      }
    }
  }
}
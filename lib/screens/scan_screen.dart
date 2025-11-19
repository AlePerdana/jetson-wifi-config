import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import '../models/ble_constants.dart';
import 'wifi_config_screen.dart';

class ScanScreen extends StatefulWidget {
  const ScanScreen({Key? key}) : super(key: key);

  @override
  State<ScanScreen> createState() => _ScanScreenState();
}

class _ScanScreenState extends State<ScanScreen> {
  List<ScanResult> _scanResults = [];
  bool _isScanning = false;
  String _statusMessage = '';
  BluetoothDevice? _connectedDevice;
  StreamSubscription<List<ScanResult>>? _scanSubscription;
  
  // Keep track of previously connected Jetson devices
  final Map<String, ScanResult> _knownDevices = {};

  @override
  void initState() {
    super.initState();
    _checkPermissions();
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

    setState(() {
      _isScanning = true;
      _statusMessage = 'Scanning for devices...';
    });

    try {
      // Stop any ongoing scan first
      await FlutterBluePlus.stopScan();
      
      // Small delay to ensure previous scan is fully stopped
      await Future.delayed(Duration(milliseconds: 500));

      // Start scanning with explicit timeout
      await FlutterBluePlus.startScan(
        timeout: Duration(seconds: 15),
        androidUsesFineLocation: true,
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
      await Future.delayed(Duration(seconds: 15));
      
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

      // Friendly handling for Bluetooth-off PlatformException
      final errorText = e.toString().toLowerCase();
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
        builder: (context) => AlertDialog(
          content: Row(
            children: [
              CircularProgressIndicator(),
              SizedBox(width: 20),
              Text('Connecting...'),
            ],
          ),
        ),
      );

      await device.connect(timeout: Duration(seconds: 15), autoConnect: false);
      
      setState(() {
        _connectedDevice = device;
        _statusMessage = 'Connected! Discovering services...';
      });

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Jetson Wifi Config'),
        elevation: 2,
      ),
      body: Column(
        children: [
          Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              children: [
                ElevatedButton.icon(
                  onPressed: _isScanning ? null : _startScan,
                  icon: Icon(_isScanning ? Icons.hourglass_empty : Icons.search),
                  label: Text(_isScanning ? 'Scanning...' : 'Scan for Devices'),
                  style: ElevatedButton.styleFrom(
                    minimumSize: Size(double.infinity, 48),
                  ),
                ),
                SizedBox(height: 12),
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
          Divider(),
          Expanded(
            child: _scanResults.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.bluetooth_searching, size: 64, color: Colors.grey),
                        SizedBox(height: 16),
                        Text(
                          'No devices found',
                          style: TextStyle(color: Colors.grey, fontSize: 16),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'Tap "Scan for Devices" to start',
                          style: TextStyle(color: Colors.grey[400], fontSize: 14),
                        ),
                      ],
                    ),
                  )
                : ListView.builder(
                    itemCount: _scanResults.length,
                    itemBuilder: (context, index) {
                      final result = _scanResults[index];
                      final device = result.device;
                      final deviceName = device.platformName.isEmpty
                          ? 'Unknown Device'
                          : device.platformName;
                      
                      // Highlight Jetson device
                      final isJetson = deviceName == BleConstants.deviceName;
                      
                      // Check if this is a known (previously connected) device
                      final isKnownDevice = _knownDevices.containsKey(device.remoteId.toString());

                      return Card(
                        margin: EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                        color: isJetson ? Colors.blue[50] : null,
                        child: ListTile(
                          leading: Icon(
                            isKnownDevice ? Icons.bluetooth_connected : Icons.bluetooth,
                            color: isJetson ? Colors.blue : Colors.grey,
                            size: 32,
                          ),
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
                              SizedBox(height: 4),
                              Text(
                                device.remoteId.toString(),
                                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                              ),
                              SizedBox(height: 2),
                              Text(
                                'Signal: ${result.rssi} dBm${isKnownDevice ? ' • Known device' : ''}',
                                style: TextStyle(fontSize: 12, color: Colors.grey[600]),
                              ),
                            ],
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (isJetson)
                                Chip(
                                  label: Text('Jetson', style: TextStyle(fontSize: 12)),
                                  backgroundColor: Colors.blue,
                                  labelStyle: TextStyle(color: Colors.white),
                                ),
                              SizedBox(height: 4),
                            ],
                          ),
                          onTap: () => _connectToDevice(device),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _scanSubscription?.cancel();
    FlutterBluePlus.stopScan();
    _connectedDevice?.disconnect();
    super.dispose();
  }
}
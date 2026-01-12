import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'dart:convert';
import '../models/ble_constants.dart';
import '../widgets/password_dialog.dart';

class WifiConfigScreen extends StatefulWidget {
  final BluetoothDevice device;

  const WifiConfigScreen({super.key, required this.device});

  @override
  State<WifiConfigScreen> createState() => _WifiConfigScreenState();
}

class _WifiConfigScreenState extends State<WifiConfigScreen> {
  List<BluetoothService> _services = [];
  List<String> _wifiNetworks = [];
  bool _isDiscovering = true;
  bool _isScanning = false;
  bool _isConnecting = false;
  String _statusMessage = 'Discovering services...';
  
  BluetoothCharacteristic? _wifiScanChar;
  BluetoothCharacteristic? _wifiListChar;
  BluetoothCharacteristic? _ssidChar;
  BluetoothCharacteristic? _passChar;
  BluetoothCharacteristic? _ipAddressChar;  // NEW
  String _jetsonIpAddress = 'Unknown';  // NEW

  @override
  void initState() {
    super.initState();
    _discoverServices();
  }

  Future<void> _discoverServices() async {
    try {
      setState(() {
        _statusMessage = 'Discovering BLE services...';
      });

      // Add a small delay to ensure connection is stable
      await Future.delayed(const Duration(milliseconds: 500));

      List<BluetoothService> services = await widget.device.discoverServices();
      setState(() {
        _services = services;
      });

      print('Found ${services.length} services');
      print('Looking for service UUID: ${BleConstants.serviceUuid}');

      // Find the characteristics we need
      for (var service in services) {
        print('Service UUID: ${service.uuid}');
        print('Service UUID toString: ${service.uuid.toString()}');
        
        // Try different UUID comparison methods
        bool isMatch = service.uuid == BleConstants.serviceUuid ||
                      service.uuid.toString().toLowerCase() == BleConstants.serviceUuid.toString().toLowerCase() ||
                      service.uuid.toString().toLowerCase().replaceAll('-', '') == 
                      BleConstants.serviceUuid.toString().toLowerCase().replaceAll('-', '');
        
        if (isMatch) {
          print('Found WiFi Config Service!');
          print('Characteristics count: ${service.characteristics.length}');
          
          for (var characteristic in service.characteristics) {
            print('Characteristic UUID: ${characteristic.uuid}');
            print('Characteristic properties: write=${characteristic.properties.write}, writeWithoutResponse=${characteristic.properties.writeWithoutResponse}, read=${characteristic.properties.read}');
            
            if (characteristic.uuid == BleConstants.wifiScanCharUuid) {
              _wifiScanChar = characteristic;
              print('Found WiFi Scan Characteristic');
            } else if (characteristic.uuid == BleConstants.wifiListCharUuid) {
              _wifiListChar = characteristic;
              print('Found WiFi List Characteristic');
            } else if (characteristic.uuid == BleConstants.ssidCharUuid) {
              _ssidChar = characteristic;
              print('Found SSID Characteristic');
            } else if (characteristic.uuid == BleConstants.passCharUuid) {
              _passChar = characteristic;
              print('Found Password Characteristic');
            } else if (characteristic.uuid == BleConstants.ipAddressCharUuid) {
              _ipAddressChar = characteristic;
              print('Found IP Address Characteristic');
            }
          }
        }
      }

      if (_wifiScanChar != null && _wifiListChar != null && 
          _ssidChar != null && _passChar != null) {
        setState(() {
          _isDiscovering = false;
          _statusMessage = 'Connected! Tap "Get WiFi Networks" to scan.';
        });
        
        // Automatically read the initial WiFi list (might show "Scanning on boot...")
        await _readWifiList();
        // Try to read Jetson IP if characteristic is available
        await _readJetsonIp();
      } else {
        // Print detailed debug info
        print('\n===== SERVICE DISCOVERY DEBUG =====');
        print('Total services found: ${_services.length}');
        for (var service in _services) {
          print('\nService: ${service.uuid}');
          print('  Characteristics (${service.characteristics.length}):');
          for (var char in service.characteristics) {
            print('    - ${char.uuid} (W:${char.properties.write}, WNR:${char.properties.writeWithoutResponse}, R:${char.properties.read})');
          }
        }
        print('===================================\n');
        
        setState(() {
          _isDiscovering = false;
          _statusMessage = 'Error: Required characteristics not found.\nMissing: ${_getMissingCharacteristics()}\n\nMake sure the Jetson BLE service is running.';
        });
      }
    } catch (e) {
      setState(() {
        _isDiscovering = false;
        _statusMessage = 'Error discovering services: $e';
      });
      print('Error discovering services: $e');
    }
  }

  String _getMissingCharacteristics() {
    List<String> missing = [];
    if (_wifiScanChar == null) missing.add('WiFi Scan');
    if (_wifiListChar == null) missing.add('WiFi List');
    if (_ssidChar == null) missing.add('SSID');
    if (_passChar == null) missing.add('Password');
    return missing.join(', ');
  }

  Future<void> _readWifiList() async {
    if (_wifiListChar == null) return;

    try {
      List<int> value = await _wifiListChar!.read();
      String wifiListStr = utf8.decode(value);
      print('Raw WiFi list: $wifiListStr');
      
      if (wifiListStr.contains('Scanning')) {
        // Still scanning, don't update networks
        return;
      }
      
      // Split by newline
      List<String> networks = wifiListStr
          .split('\n')
          .where((s) => s.trim().isNotEmpty && !s.contains('Error') && !s.contains('No networks'))
          .map((s) => s.trim())
          .toList();

      setState(() {
        _wifiNetworks = networks;
      });
      
      print('Parsed ${networks.length} networks');
    } catch (e) {
      print('Error reading WiFi list: $e');
    }
  }

  Future<void> _readJetsonIp() async {
    if (_ipAddressChar == null) {
      return;
    }

    try {
      if (_ipAddressChar!.properties.read) {
        final bytes = await _ipAddressChar!.read();
        final ip = utf8.decode(bytes).trim();
        if (ip.isNotEmpty) {
          setState(() {
            _jetsonIpAddress = ip;
          });
          print('Jetson IP read: $ip');
        } else {
          print('Jetson IP characteristic returned empty value');
        }
      } else {
        print('Jetson IP characteristic is not readable');
      }
    } catch (e) {
      print('Error reading Jetson IP: $e');
    }
  }

  bool _isValidIp(String ip) {
    final normalized = ip.trim();
    return normalized.isNotEmpty &&
        normalized.toLowerCase() != 'unknown' &&
        normalized.contains('.') &&
        normalized.split('.').length == 4;
  }

  Future<void> _copyJetsonIp() async {
    if (!_isValidIp(_jetsonIpAddress)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Jetson IP not available to copy yet')),
      );
      return;
    }

    await Clipboard.setData(ClipboardData(text: _jetsonIpAddress));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Jetson IP copied: $_jetsonIpAddress')),
    );
  }

  Future<void> _scanForWifi() async {
    if (_wifiScanChar == null || _wifiListChar == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Characteristics not ready')),
      );
      return;
    }

    setState(() {
      _isScanning = true;
      _statusMessage = 'Triggering WiFi scan on Jetson...';
      _wifiNetworks.clear();
    });

    try {
      // Check if characteristic supports write
      print('WiFi Scan Char properties: ${_wifiScanChar!.properties}');
      
      // Send scan command (write '1' to trigger scan)
      // Try with withoutResponse: true if the characteristic supports it
      if (_wifiScanChar!.properties.writeWithoutResponse) {
        await _wifiScanChar!.write([BleConstants.scanCommand], withoutResponse: true);
        print('Scan command sent (without response)');
      } else if (_wifiScanChar!.properties.write) {
        await _wifiScanChar!.write([BleConstants.scanCommand], withoutResponse: false);
        print('Scan command sent (with response)');
      } else {
        throw Exception('Characteristic does not support write operations');
      }
      
      setState(() {
        _statusMessage = 'Scanning for networks... (this may take 10-15 seconds)';
      });
      
      // Wait for scan to complete (Jetson takes time to scan)
      await Future.delayed(const Duration(seconds: 3));
      
      // Poll for results every 2 seconds up to 15 seconds
      for (int i = 0; i < 6; i++) {
        await Future.delayed(const Duration(seconds: 2));
        
        List<int> value = await _wifiListChar!.read();
        String wifiListStr = utf8.decode(value);
        print('Poll $i: $wifiListStr');
        
        if (!wifiListStr.contains('Scanning')) {
          // Scan complete, parse results
          List<String> networks = wifiListStr
              .split('\n')
              .where((s) => s.trim().isNotEmpty && 
                           !s.contains('Error') && 
                           !s.contains('No networks'))
              .map((s) => s.trim())
              .toList();

          setState(() {
            _wifiNetworks = networks;
            _isScanning = false;
            _statusMessage = networks.isEmpty
                ? 'No networks found'
                : 'Found ${networks.length} network(s)';
          });
          return;
        }
      }
      
      // Timeout - read final result
      await _readWifiList();
      
      setState(() {
        _isScanning = false;
        _statusMessage = _wifiNetworks.isEmpty
            ? 'No networks found or scan timed out'
            : 'Found ${_wifiNetworks.length} network(s)';
      });
      
    } catch (e) {
      setState(() {
        _isScanning = false;
        _statusMessage = 'Error scanning: $e';
      });
      print('Error during WiFi scan: $e');
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Scan failed: $e'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> _handleRefresh() async {
    if (_isScanning || _isDiscovering) {
      // Avoid overlapping scans while we're already busy
      return;
    }

    await _scanForWifi();
    await _readJetsonIp();
  }

  Future<void> _connectToWifi(String ssid, String password) async {
    if (_ssidChar == null || _passChar == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Characteristics not ready')),
      );
      return;
    }

    setState(() {
      _isConnecting = true;
      _statusMessage = 'Sending credentials to Jetson...';
    });

    String dialogMessage = 'Connecting to $ssid...';
    StateSetter? dialogSetState;
    bool dialogClosed = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setState) {
            dialogSetState ??= setState;
            return AlertDialog(
              title: Row(
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text('Connecting to $ssid'),
                  ),
                ],
              ),
              content: Text(dialogMessage),
            );
          },
        );
      },
    );

    try {
      if (_ssidChar!.properties.writeWithoutResponse) {
        await _ssidChar!.write(utf8.encode(ssid), withoutResponse: true);
      } else {
        await _ssidChar!.write(utf8.encode(ssid), withoutResponse: false);
      }
      await Future.delayed(const Duration(milliseconds: 500));

      if (_passChar!.properties.writeWithoutResponse) {
        await _passChar!.write(utf8.encode(password), withoutResponse: true);
      } else {
        await _passChar!.write(utf8.encode(password), withoutResponse: false);
      }

      final canCheckIp = _ipAddressChar != null && _ipAddressChar!.properties.read;
      if (!canCheckIp) {
        dialogSetState?.call(() {
          dialogMessage = 'Credentials sent, please check IP status manually.';
        });
        await Future.delayed(const Duration(seconds: 1));
        if (!dialogClosed) {
          Navigator.pop(context);
          dialogClosed = true;
        }
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Credentials sent, please check IP status manually.')),
        );
        setState(() {
          _statusMessage = 'Credentials sent. Check IP status manually.';
        });
        await _handleRefresh();
        return;
      }

      bool connected = false;
      String connectedIp = '';
      for (int attempt = 0; attempt < 15; attempt++) {
        await Future.delayed(const Duration(seconds: 2));
        await _readJetsonIp();
        dialogSetState?.call(() {
          dialogMessage = 'Waiting for IP... (${attempt + 1}/15)';
        });

        if (_isValidIp(_jetsonIpAddress)) {
          connected = true;
          connectedIp = _jetsonIpAddress;
          dialogSetState?.call(() {
            dialogMessage = 'Connected! IP: $connectedIp';
          });
          await Future.delayed(const Duration(seconds: 1));
          break;
        }
      }

      if (!connected) {
        dialogSetState?.call(() {
          dialogMessage = 'Connection Timed Out';
        });
        await Future.delayed(const Duration(seconds: 1));
      }

      if (!dialogClosed) {
        Navigator.pop(context);
        dialogClosed = true;
      }

      if (connected) {
        setState(() {
          _statusMessage = 'Connected! IP: $connectedIp';
        });
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Connection timed out. Please check IP manually.')),
        );
        setState(() {
          _statusMessage = 'Connection timed out. Please refresh IP.';
        });
      }

      await _handleRefresh();
    } catch (e) {
      if (!dialogClosed) {
        Navigator.pop(context);
        dialogClosed = true;
      }
      setState(() {
        _statusMessage = 'Error: $e';
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to send credentials: $e'),
          backgroundColor: Colors.red,
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isConnecting = false;
        });
      }
    }
  }

  void _showPasswordDialog(String ssid) {
    showDialog(
      context: context,
      builder: (context) => PasswordDialog(
        ssid: ssid,
        onSubmit: (password) => _connectToWifi(ssid, password),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('WiFi Configuration'),
        elevation: 2,
        actions: [
          IconButton(
            icon: const Icon(Icons.link_off),
            tooltip: 'Disconnect',
            onPressed: () {
              // This pops the screen, triggering the .then() block in ScanScreen
              // which handles the actual Bluetooth disconnection.
              Navigator.of(context).pop();
            },
          ),
        ],
      ),
      body: _isDiscovering
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(_statusMessage),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _handleRefresh,
              color: Colors.blue,
              child: ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  Card(
                    margin: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                    color: _isValidIp(_jetsonIpAddress) ? Colors.green[50] : Colors.orange[50],
                    child: ListTile(
                      leading: Icon(
                        _isValidIp(_jetsonIpAddress) ? Icons.wifi : Icons.wifi_off,
                        color: _isValidIp(_jetsonIpAddress) ? Colors.green[700] : Colors.orange[700],
                        size: 28,
                      ),
                      title: const Text('Current Connection', style: TextStyle(fontWeight: FontWeight.bold)),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 4),
                          Text('Device: ${widget.device.platformName}'),
                          Text('ID: ${widget.device.remoteId}'),
                          Text('IP: ${_isValidIp(_jetsonIpAddress) ? _jetsonIpAddress : 'Unknown'}'),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(Icons.copy, color: Colors.grey[700]),
                            onPressed: _copyJetsonIp,
                          ),
                          IconButton(
                            icon: Icon(Icons.refresh, color: Colors.grey[700]),
                            onPressed: _readJetsonIp,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        ElevatedButton.icon(
                          onPressed: (_isScanning || _isConnecting) ? null : _scanForWifi,
                          icon: Icon(_isScanning ? Icons.hourglass_empty : Icons.wifi_find),
                          label: Text(_isScanning ? 'Scanning...' : 'Get WiFi Networks'),
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 52),
                            backgroundColor: Colors.blue,
                            foregroundColor: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.grey[100],
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                _isScanning ? Icons.info_outline : Icons.check_circle_outline,
                                size: 20,
                                color: _isScanning ? Colors.orange : Colors.grey[600],
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _statusMessage,
                                  style: TextStyle(
                                    color: Colors.grey[700],
                                    fontSize: 14,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  const Divider(height: 1),

                  // WiFi networks list / empty state
                  if (_wifiNetworks.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 48),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.wifi_off,
                            size: 64,
                            color: Colors.grey[400],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No WiFi networks',
                            style: TextStyle(
                              color: Colors.grey[600],
                              fontSize: 18,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Pull down or tap "Get WiFi Networks" to scan',
                            style: TextStyle(
                              color: Colors.grey[500],
                              fontSize: 14,
                            ),
                          ),
                        ],
                      ),
                    )
                  else
                    ListView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: _wifiNetworks.length,
                      itemBuilder: (context, index) {
                        final ssid = _wifiNetworks[index];
                        return Card(
                          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                          elevation: 1,
                          child: ListTile(
                            leading: Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.blue[50],
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.wifi, color: Colors.blue, size: 24),
                            ),
                            title: Text(
                              ssid,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                                fontSize: 16,
                              ),
                            ),
                            trailing: Icon(
                              Icons.arrow_forward_ios,
                              size: 16,
                              color: Colors.grey[400],
                            ),
                            onTap: _isConnecting ? null : () => _showPasswordDialog(ssid),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
    );
  }
}
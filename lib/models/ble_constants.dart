import 'package:flutter_blue_plus/flutter_blue_plus.dart';

class BleConstants {
  // Device name to look for
  static const String deviceName = "JetsonWiFiConfig";
  
  // Service UUID
  static final Guid serviceUuid = Guid("12345678-1234-5678-1234-56789abcdef0");
  
  // Characteristic UUIDs
  static final Guid ssidCharUuid = Guid("12345678-1234-5678-1234-56789abcdef1");
  static final Guid passCharUuid = Guid("12345678-1234-5678-1234-56789abcdef2");
  static final Guid wifiScanCharUuid = Guid("12345678-1234-5678-1234-56789abcdef3");
  static final Guid wifiListCharUuid = Guid("12345678-1234-5678-1234-56789abcdef4");
  static final Guid ipAddressCharUuid = Guid("12345678-1234-5678-1234-56789abcdef5");  // NEW
  
  // Command bytes
  static const int scanCommand = 0x31; // ASCII '1'
}
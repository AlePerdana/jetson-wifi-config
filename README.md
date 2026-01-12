# Jetson WiFi Config (BLE)

Flutter mobile app + Jetson-side BlueZ GATT service for provisioning WiFi credentials over Bluetooth Low Energy (BLE).

This repo contains:
- A **Flutter client** (Android/iOS/Desktop supported by Flutter; Android is the primary target here) that scans for a Jetson BLE peripheral, connects, discovers GATT services, reads WiFi scan results, and writes SSID/password.
- A **Jetson/BlueZ server script** (`bleservice.txt`) that registers a custom GATT service + LE advertisement via D-Bus and uses `nmcli` to scan and connect to WiFi.

## Contents
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Quick Start](#quick-start)
- [Running the Jetson BLE Service](#running-the-jetson-ble-service)
- [Running the Flutter App](#running-the-flutter-app)
- [BLE/GATT Contract](#blegatt-contract)
- [Troubleshooting](#troubleshooting)
- [Repository Layout](#repository-layout)
- [Security Notes](#security-notes)
- [Contributing](#contributing)

## Architecture

**Client (Flutter)**
- Scans for a BLE peripheral (default local name: `JetsonWiFiConfig`).
- Connects and requests a conservative MTU (23) to reduce negotiation issues on some Android stacks.
- Performs service discovery after a short stabilization delay.
- Reads WiFi scan results from a read characteristic.
- Writes SSID first, then password (with a short delay between writes) to trigger the Jetson to connect.

**Server (Jetson / BlueZ via D-Bus)**
- Registers:
	- `org.bluez.GattManager1` application (`org.freedesktop.DBus.ObjectManager` implementation).
	- `org.bluez.LEAdvertisement1` peripheral advertisement.
- Exposes a custom primary service and characteristics for WiFi provisioning.
- Uses `nmcli` to scan and connect.

## Requirements

### Flutter client
- Flutter SDK (stable recommended)
- Dart (comes with Flutter)
- Android tooling for device builds:
	- Android Studio (or command-line tools)
	- A physical Android device with BLE support

### Jetson server
- Linux on Jetson with BlueZ running (D-Bus system bus required)
- Python 3.8+ recommended
- Packages:
	- `dbus-next`
	- system tools: `nmcli` (NetworkManager)

The repo includes `jetson/requirements.txt` for Python dependencies.

## Quick Start

### 1) Jetson: start the BLE provisioning service
On the Jetson, place the server script somewhere convenient (many users rename `bleservice.txt` to `bleservice.py`).

Install dependencies:

```bash
python3 -m pip install -r jetson/requirements.txt
```

Run the service (must run on the system bus; typically requires sudo):

```bash
sudo python3 bleservice.py
```

### 2) Android: run the Flutter app

From the repo root:

```powershell
flutter pub get
flutter run
```

## Running the Jetson BLE Service

### What it does
The server script (`bleservice.txt`) registers:
- A BLE advertisement with local name `JetsonWiFiConfig`
- A primary GATT service with characteristics for:
	- SSID (write)
	- password (write)
	- trigger scan (write)
	- scan results list (read)
	- IP address (read)

It also runs an “advertising monitor” loop to keep advertising active when no device is connected.

### Best practice: run as a systemd service
This is the most reliable way to keep the GATT service alive.

Example unit (adjust paths):

```ini
[Unit]
Description=Jetson WiFi BLE Provisioning
After=bluetooth.service network.target
Requires=bluetooth.service

[Service]
Type=simple
ExecStart=/usr/bin/python3 /opt/jetson-wifi-config/bleservice.py
Restart=always
RestartSec=2
User=root

[Install]
WantedBy=multi-user.target
```

Enable and start:

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now jetson-wifi-ble.service
sudo journalctl -u jetson-wifi-ble.service -f
```

### Verbose error logging (D-Bus)
This repo includes extra traceback logging in `Application.GetManagedObjects()` to help pinpoint serialization/DBus issues during client discovery. If discovery crashes, check the service logs for a Python traceback.

## Running the Flutter App

### Permissions (Android)
Android BLE requires runtime permissions. The app requests:
- Bluetooth scan/connect
- Location (required on many Android versions for BLE scanning)

If scanning shows no devices, verify permissions in Android settings.

### Connection behavior
The app:
- Connects directly (`autoConnect: false`).
- Requests MTU 23 after connection.
- Waits briefly before service discovery to reduce race conditions.

### Flutter Blue Plus licensing
This project uses `flutter_blue_plus`. Newer versions of the library require passing a `License` argument to `device.connect(...)`.

If your organization requires a commercial license, update the code accordingly.

## BLE/GATT Contract

Defined in:
- Flutter: `lib/models/ble_constants.dart`
- Jetson: constants at the top of `bleservice.txt`

Service/Characteristic UUIDs (default):
- Service UUID: `12345678-1234-5678-1234-56789abcdef0`
- SSID (write): `...f1`
- Password (write): `...f2`
- Trigger scan (write “1”): `...f3`
- WiFi list (read): `...f4`
- IP address (read): `...f5`

### Write sequence
1. Client writes SSID
2. Client waits briefly
3. Client writes password (server immediately attempts `nmcli device wifi connect ...`)

## Troubleshooting

### Android disconnects immediately after MTU request
Symptoms:
- Connection established, then disconnect occurs around `requestMtu(23)`.

What to try:
- Verify the Jetson is not rejecting the connection (check server logs).
- Temporarily disable the MTU request to test if MTU negotiation is the trigger.
- Ensure BlueZ and kernel are up-to-date on the Jetson.

### Service discovery fails / Jetson-side D-Bus errors
Symptoms:
- `discoverServices()` throws.
- Server exits during discovery.

What to check:
- Python traceback output from `GetManagedObjects` (added for exactly this scenario).
- BlueZ logs:
	- `sudo journalctl -u bluetooth -f`
	- `sudo btmon` (advanced)

### Advertising issues: “Failed to register advertisement”
This is often a race in BlueZ/DBus. The server includes short sleeps around start/stop advertising to reduce this. If it persists:
- Ensure only one advertiser is active.
- Restart bluetooth:
	- `sudo systemctl restart bluetooth`

### WiFi scan returns empty or “No networks found”
- Confirm the Jetson has WiFi hardware enabled.
- Verify `nmcli` works on the Jetson:
	- `nmcli device wifi list --rescan yes`

## Repository Layout

Key files/folders:
- `lib/` — Flutter app source
	- `lib/screens/scan_screen.dart` — scanning + connect flow
	- `lib/screens/wifi_config_screen.dart` — discovery + WiFi provisioning UI
	- `lib/models/ble_constants.dart` — UUIDs and BLE constants
- `bleservice.txt` — Jetson-side Python/BlueZ GATT service (often renamed to `.py` when deployed)
- `jetson/requirements.txt` — Python dependencies for Jetson service
- Platform folders: `android/`, `ios/`, `linux/`, `macos/`, `windows/`, `web/`

## Security Notes

This project transmits WiFi credentials over BLE.
- Treat BLE as a local transport, not an encrypted tunnel.
- Consider pairing/bonding and/or application-level encryption if threat model requires it.
- Avoid logging passwords (server logs only `******` by default).

## Contributing

Best practices:
- Keep BLE operations serialized; avoid overlapping connect/discover/write operations.
- Prefer small, testable changes.
- Run:

```powershell
flutter format .
flutter analyze
```

If you change the GATT contract, update both:
- `lib/models/ble_constants.dart`
- `bleservice.txt`

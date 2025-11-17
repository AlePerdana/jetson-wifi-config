# Jetson Wifi Config

A small Flutter app and a companion Bluetooth Low Energy (BLE) helper service for
NVIDIA Jetson devices. Use this app to scan for a Jetson advertising the
"Jetson Wifi Config" BLE service, read the device IP, scan nearby WiFi
networks and send SSID/password credentials to configure the Jetson's
network connection.

This repository contains the Flutter client app (multi-platform) and a
reference Jetson BLE service implementation (Python) used during
development. The reference Jetson server lives in `bleservice.txt`.

## Quick start

1. (Optional) Rename the project folder locally to `jetson-wifi-config` if you
	 want the folder name to match the app name. This workspace edit changes
	 internal metadata and README, but you must rename the folder on your OS or
	 in your editor to update the top-level folder name.

2. Flutter app
	 - Install Flutter and required tooling: https://docs.flutter.dev/get-started
	 - From the project root run:

```powershell
# fetch dependencies
flutter pub get
# run on an attached Android device
flutter run -d <device-id>
```

3. Jetson BLE server (reference)
	 - Copy `bleservice.txt` to the Jetson (for example as `wifi_ble_server.py`),
		 then run it with python3 and appropriate privileges:

```bash
sudo python3 wifi_ble_server.py
```

	 - The service uses BlueZ (via dbus) and `nmcli` to perform WiFi scans and
		 connect to APs. Check the Jetson logs for connection status.

## Notes & maintenance

- The Flutter package name (in `pubspec.yaml`) is `jetson_wifi_config` —
	many Dart imports use that name. After renaming the folder, run
	`flutter pub get`.
- The app display name has already been set to "Jetson Wifi Config" for the
	supported platforms (Android/iOS/web/desktop) but platform-specific bundle
	identifiers and package names may still reference the original template
	identifier `com.example.jetsonconfmobile` — change those only if you know
	what you need for app store publishing.

## .gitignore

This project contains a `.gitignore` with Flutter defaults. The file was
updated to include common IDE and build artifacts; do not commit local
configuration files such as `local.properties`.

---

If you'd like, I can also try renaming more platform-specific identifiers
(applicationId, bundle id, or CMake executable names). Be aware those can
require renaming folders and package paths (for example Android Kotlin/Java
package directories) and may need extra follow-up steps.

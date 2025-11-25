import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class DatabaseHelper {
  DatabaseHelper._init();

  static final DatabaseHelper instance = DatabaseHelper._init();
  static Database? _database;

  Future<Database> get database async {
    if (_database != null) return _database!;
    _database = await _initDB('jetson_devices.db');
    return _database!;
  }

  Future<Database> _initDB(String filePath) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, filePath);

    return await openDatabase(
      path,
      version: 1,
      onCreate: _createDB,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE saved_devices (
        id TEXT PRIMARY KEY,
        name TEXT
      )
    ''');
  }

  Future<void> insertDevice(BluetoothDevice device) async {
    final db = await instance.database;
    final name = device.platformName.isEmpty ? 'Unknown Device' : device.platformName;

    await db.insert(
      'saved_devices',
      {
        'id': device.remoteId.toString(),
        'name': name,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeDevice(String remoteId) async {
    final db = await instance.database;
    await db.delete(
      'saved_devices',
      where: 'id = ?',
      whereArgs: [remoteId],
    );
  }

  Future<List<Map<String, dynamic>>> getSavedDevices() async {
    final db = await instance.database;
    return await db.query('saved_devices');
  }
}

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:share_plus/share_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:workmanager/workmanager.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart'; // WorkManager callback for background backup task

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      if (kDebugMode) {
        print('WorkManager task received: $task');
      }
      if (task == "auto_backup_task") {
        if (kDebugMode) {
          print('Executing auto backup task...');
        }
        final backupService = BackupService._internal();
        final result = await backupService.createBackup(isAutoBackup: true);

        if (kDebugMode) {
          print(
              'Auto backup result: ${result['filePath'].isNotEmpty ? "SUCCESS" : "SKIPPED"}');
        }

        // Always return true for auto backup to keep the periodic task running
        return Future.value(true);
      }
      if (kDebugMode) {
        print('Unknown task: $task');
      }
      return Future.value(false);
    } catch (e) {
      if (kDebugMode) {
        print('Auto backup failed: $e');
      }
      // Return true even on error to keep periodic task running
      return Future.value(true);
    }
  });
}

class BackupService {
  static const String _backupFolderName = 'my_references';

  static const String _autoBackupKey = 'auto_backup_enabled';
  static const String _autoBackupFrequencyKey = 'auto_backup_frequency';
  static const String _lastBackupKey = 'last_backup_timestamp';

  static const String _sqliteHeader = 'SQLite format 3\u0000';
  static const Set<String> _requiredTables = {
    'folders',
    'records',
    'certificates',
    'documents',
    'education',
    'personal_info',
  };

  static BackupService? _instance;
  static BackupService get instance {
    _instance ??= BackupService._internal();
    return _instance!;
  }

  BackupService._internal();

  // Initialize backup service
  Future<void> initialize() async {
    await _initializeWorkManager();
  }

  // Initialize WorkManager for auto-backup
  Future<void> _initializeWorkManager() async {
    await Workmanager().initialize(
      callbackDispatcher,
      isInDebugMode: kDebugMode,
    );
  }

  // Check and request storage permissions
  Future<bool> checkStoragePermission() async {
    if (!Platform.isAndroid) {
      return true; // No permission needed on other platforms
    }

    // Check Android version
    if (await Permission.manageExternalStorage.isGranted) {
      return true;
    }

    // For Android 11+ (API 30+), we need MANAGE_EXTERNAL_STORAGE
    if (await Permission.manageExternalStorage.request().isGranted) {
      return true;
    }

    // Fallback to legacy storage permissions
    if (await Permission.storage.isGranted) {
      return true;
    }

    final status = await Permission.storage.request();
    return status.isGranted;
  }

  // Get Downloads folder path
  Future<Directory> _getDownloadsDirectory() async {
    if (Platform.isAndroid) {
      // Ensure we have storage permission
      await checkStoragePermission();

      // For Android, use the Downloads directory
      final directory = await getExternalStorageDirectory();
      if (directory != null) {
        // Navigate to the Downloads folder
        const downloadsPath = '/storage/emulated/0/Download';
        final downloadsDir = Directory(downloadsPath);
        if (await downloadsDir.exists()) {
          return downloadsDir;
        }
      }
      // Fallback to external storage directory
      return directory ?? await getApplicationDocumentsDirectory();
    } else {
      // For other platforms, use documents directory
      return await getApplicationDocumentsDirectory();
    }
  }

  // Create backup folder in Downloads
  Future<Directory> _createBackupFolder() async {
    final downloadsDir = await _getDownloadsDirectory();
    final backupDir = Directory('${downloadsDir.path}/$_backupFolderName');

    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    return backupDir;
  }

  // Public method to get backup directory for external access
  Future<Directory> getBackupDirectory() async {
    return await _createBackupFolder();
  }

  Future<Map<String, dynamic>> createBackup({bool isAutoBackup = false}) async {
    final dbHelper = DatabaseHelper();
    try {
      final db = await dbHelper.database;
      final counts = await db.rawQuery(
        'SELECT (SELECT COUNT(*) FROM folders) AS folders, '
        '(SELECT COUNT(*) FROM records) AS records',
      );
      final folderCount = (counts.first['folders'] as num).toInt();
      final recordCount = (counts.first['records'] as num).toInt();
      final databaseFile = File(await dbHelper.databasePath);

      final timestamp = DateTime.now();
      final hour12 = timestamp.hour > 12
          ? timestamp.hour - 12
          : (timestamp.hour == 0 ? 12 : timestamp.hour);
      final amPM = timestamp.hour >= 12 ? 'PM' : 'AM';
      final formattedDate =
          "${timestamp.day}${_getMonthName(timestamp.month)}${timestamp.year.toString().substring(2)}_${hour12.toString().padLeft(2, '0')}${timestamp.minute.toString().padLeft(2, '0')}$amPM";
      final filename = 'my_references$formattedDate.db.enc';
      final backupDir = await _createBackupFolder();
      final filePath = await _nextBackupFilePath(backupDir, filename);
      final temporaryFile = File('$filePath.tmp');

      await dbHelper.close();
      try {
        await databaseFile.copy(temporaryFile.path);
        await _validateSqliteDatabase(temporaryFile.path);
        await temporaryFile.rename(filePath);
      } finally {
        if (await temporaryFile.exists()) {
          await temporaryFile.delete();
        }
        await dbHelper.database;
      }

      await _cleanOldBackups(backupDir);

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_lastBackupKey, timestamp.toIso8601String());

      if (kDebugMode && isAutoBackup) {
        debugPrint('Auto backup completed successfully: $filename');
      }

      return {
        'filePath': filePath,
        'stats': {
          'folders': folderCount,
          'records': recordCount,
        }
      };
    } catch (e) {
      if (kDebugMode) {
        print('Backup error: $e');
      }
      throw Exception('Failed to create backup: $e');
    }
  }

  Future<void> restoreFromBackup(String filePath) async {
    final dbHelper = DatabaseHelper();
    try {
      final backupFile = File(filePath);
      if (!await backupFile.exists()) {
        throw Exception('Backup file not found');
      }

      await _validateSqliteDatabase(filePath);

      final databasePath = await dbHelper.databasePath;
      final restoreId = DateTime.now().microsecondsSinceEpoch;
      final temporaryFile = File('$databasePath.restore.$restoreId.tmp');
      final previousFile = File('$databasePath.restore.$restoreId.bak');
      final databaseFile = File(databasePath);
      var previousFileMoved = false;
      var replacementInstalled = false;

      try {
        await backupFile.copy(temporaryFile.path);
        await _validateSqliteDatabase(temporaryFile.path);
        await dbHelper.database;
        await dbHelper.close();
        await _removeDatabaseSidecars(databasePath);

        if (await databaseFile.exists()) {
          await databaseFile.rename(previousFile.path);
          previousFileMoved = true;
        }

        await temporaryFile.rename(databaseFile.path);
        replacementInstalled = true;
        await dbHelper.database;

        if (previousFileMoved) {
          await previousFile.delete();
        }
      } catch (error) {
        try {
          if (replacementInstalled) {
            await dbHelper.close();
            if (await databaseFile.exists()) {
              await databaseFile.delete();
            }
          }
          if (previousFileMoved && await previousFile.exists()) {
            await previousFile.rename(databaseFile.path);
          }
          await dbHelper.database;
        } catch (rollbackError) {
          throw StateError(
            'Restore failed and the previous database could not be reopened. '
            'It is preserved at ${previousFile.path}. Error: $rollbackError',
          );
        }
        rethrow;
      } finally {
        if (await temporaryFile.exists()) {
          await temporaryFile.delete();
        }
      }
    } catch (e) {
      throw Exception('Failed to restore backup: $e');
    }
  }

  Future<String> _nextBackupFilePath(
      Directory backupDir, String filename) async {
    final suffix = '.db.enc';
    final name = filename.substring(0, filename.length - suffix.length);
    var filePath = path.join(backupDir.path, filename);
    var duplicate = 1;
    while (await File(filePath).exists()) {
      filePath = path.join(backupDir.path, '${name}_$duplicate$suffix');
      duplicate++;
    }
    return filePath;
  }

  Future<void> _validateSqliteDatabase(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw const FormatException('The selected backup file does not exist.');
    }

    final handle = await file.open(mode: FileMode.read);
    try {
      final header = await handle.read(16);
      if (String.fromCharCodes(header) != _sqliteHeader) {
        throw const FormatException(
          'This file is not an unencrypted SQLite database backup.',
        );
      }
    } finally {
      await handle.close();
    }

    final Database backupDb;
    try {
      backupDb = await openDatabase(
        filePath,
        readOnly: true,
        singleInstance: false,
      );
    } catch (error) {
      throw FormatException('The SQLite backup cannot be opened: $error');
    }

    try {
      final integrity = await backupDb.rawQuery('PRAGMA integrity_check');
      if (integrity.length != 1 ||
          integrity.first.values.first.toString().toLowerCase() != 'ok') {
        throw const FormatException(
          'The SQLite backup failed its integrity check.',
        );
      }

      final tableRows = await backupDb.rawQuery(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
      );
      final tableNames =
          tableRows.map((row) => row['name']).whereType<String>().toSet();
      final missingTables = _requiredTables.difference(tableNames);
      if (missingTables.isNotEmpty) {
        throw FormatException(
          'The SQLite backup is missing required tables: '
          '${missingTables.join(', ')}.',
        );
      }
    } finally {
      await backupDb.close();
    }
  }

  Future<void> _removeDatabaseSidecars(String databasePath) async {
    for (final suffix in ['-wal', '-shm', '-journal']) {
      final sidecar = File('$databasePath$suffix');
      if (await sidecar.exists()) {
        await sidecar.delete();
      }
    }
  }

  Future<List<String>> getAvailableBackups() async {
    try {
      // Check permissions first
      final hasPermission = await checkStoragePermission();
      if (!hasPermission) {
        if (kDebugMode) {
          debugPrint('Storage permission not granted');
        }
        return [];
      }

      final backupDir = await getBackupDirectory();
      if (kDebugMode) {
        debugPrint('Scanning backup directory: ${backupDir.path}');
      }

      if (!await backupDir.exists()) {
        if (kDebugMode) {
          debugPrint('Backup directory does not exist');
        }
        return [];
      }

      // Scan the new backup directory and the legacy folder for compatibility.
      final List<FileSystemEntity> allEntities = [];
      final directories = <Directory>[
        Directory(backupDir.path),
        Directory('${(await _getDownloadsDirectory()).path}/my_records'),
      ];
      final scannedPaths = <String>{};
      for (final directory in directories) {
        if (!await directory.exists() ||
            scannedPaths.contains(directory.path)) {
          continue;
        }
        scannedPaths.add(directory.path);
        try {
          await for (final entity
              in directory.list(recursive: false, followLinks: false)) {
            allEntities.add(entity);
          }
        } catch (e) {
          if (kDebugMode) {
            debugPrint('Error listing directory ${directory.path}: $e');
          }
        }
      }

      if (kDebugMode) {
        debugPrint('Found ${allEntities.length} entities in backup directory');
        for (var entity in allEntities) {
          debugPrint(
              '  - ${path.basename(entity.path)} (${entity.runtimeType})');
        }
      }

      // Filter for valid backup files
      final List<File> files = [];
      for (var entity in allEntities) {
        if (entity is File) {
          final fileName = path.basename(entity.path);
          if (kDebugMode) {
            debugPrint('Checking file: $fileName');
          }

          // Keep the existing filename prefixes and extension.
          if (fileName.toLowerCase().endsWith('.db.enc') &&
              (fileName.toLowerCase().contains('my_reference') ||
                  fileName.toLowerCase().contains('my_record'))) {
            final freshFile = File(entity.path);
            try {
              final exists = await freshFile.exists();
              if (exists) {
                await _validateSqliteDatabase(freshFile.path);
                final stat = await freshFile.stat();
                if (kDebugMode) {
                  debugPrint(
                      'Valid SQLite backup: $fileName (${stat.size} bytes, modified: ${stat.modified})');
                }
                files.add(freshFile);
              } else {
                if (kDebugMode) {
                  debugPrint('File does not exist: $fileName');
                }
              }
            } catch (e) {
              if (kDebugMode) {
                debugPrint('Skipping invalid backup $fileName: $e');
              }
            }
          }
        }
      }

      if (kDebugMode) {
        debugPrint('Found ${files.length} valid backup files');
      }

      // Sort by modification time (newest first)
      files.sort((a, b) {
        try {
          final aStat = a.statSync();
          final bStat = b.statSync();
          return bStat.modified.compareTo(aStat.modified);
        } catch (e) {
          if (kDebugMode) {
            debugPrint('Error sorting files: $e');
          }
          return 0;
        }
      });

      return files.map((file) => file.path).toList();
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error getting available backups: $e');
        debugPrint('Stack trace: ${StackTrace.current}');
      }
      return [];
    }
  }

  Future<void> shareBackup(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) {
        throw Exception('Backup file not found');
      }

      await Share.shareXFiles(
        [XFile(filePath)],
        text: 'My References Backup',
        subject: 'My References App Backup File',
      );
    } catch (e) {
      throw Exception('Failed to share backup: $e');
    }
  }

  /// Scan the backup directory for manually copied files
  /// This method performs a thorough scan to detect files that may have been
  /// copied to the backup folder from external sources
  Future<void> scanForExternalBackups() async {
    try {
      final backupDir = await getBackupDirectory();
      if (!await backupDir.exists()) {
        if (kDebugMode) {
          debugPrint('Backup directory does not exist, creating...');
        }
        await backupDir.create(recursive: true);
        return;
      }

      if (kDebugMode) {
        debugPrint('Scanning for external backup files...');
      }

      // Force directory refresh by re-checking existence
      final dirExists = await backupDir.exists();
      if (!dirExists) {
        if (kDebugMode) {
          debugPrint('Backup directory not accessible');
        }
        return;
      }

      // List all files directly without filtering
      final allFiles = <FileSystemEntity>[];
      await for (var entity
          in backupDir.list(recursive: false, followLinks: false)) {
        allFiles.add(entity);
      }

      if (kDebugMode) {
        debugPrint(
            'Found ${allFiles.length} total entities in backup directory');
        for (var file in allFiles) {
          if (file is File) {
            final fileName = path.basename(file.path);
            final fileExists = await file.exists();
            if (kDebugMode) {
              debugPrint('  File: $fileName (exists: $fileExists)');
            }
          }
        }
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint('Error scanning for external backups: $e');
      }
    }
  }

  /// Check if there are existing folders in the database
  /// Returns true if folders exist, false otherwise
  Future<bool> hasFoldersToBackup() async {
    try {
      final dbHelper = DatabaseHelper();
      final folders = await dbHelper.query('folders');
      return folders.isNotEmpty;
    } catch (e) {
      return false;
    }
  }

  /// Get backup statistics for display
  Future<Map<String, int>> getBackupStats() async {
    try {
      final dbHelper = DatabaseHelper();
      final folders = await dbHelper.query('folders');
      final records = await dbHelper.query('records');

      return {
        'folders': folders.length,
        'records': records.length,
      };
    } catch (e) {
      return {'folders': 0, 'records': 0};
    }
  }

  String getBackupFileName(String filePath) {
    return path.basename(filePath);
  }

  Future<DateTime?> getBackupDate(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      return await file.lastModified();
    } catch (e) {
      return null;
    }
  }

  // Get backup settings
  Future<Map<String, dynamic>> getBackupSettings() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'auto_backup_enabled': prefs.getBool(_autoBackupKey) ?? false,
      'auto_backup_frequency':
          prefs.getString(_autoBackupFrequencyKey) ?? 'daily',
      'last_backup': prefs.getString(_lastBackupKey),
    };
  }

  // Get last backup info
  Future<String?> getLastBackupInfo() async {
    try {
      final backupFiles = await getAvailableBackups();

      if (backupFiles.isEmpty) {
        return 'No backup created yet';
      }

      // Get the most recent backup file path
      final lastBackupPath = backupFiles.first;
      final lastBackupFile = File(lastBackupPath);
      final lastModified = lastBackupFile.lastModifiedSync();
      final now = DateTime.now();
      final difference = now.difference(lastModified);

      String timeAgo;
      if (difference.inDays > 0) {
        timeAgo =
            '${difference.inDays} day${difference.inDays == 1 ? '' : 's'} ago';
      } else if (difference.inHours > 0) {
        timeAgo =
            '${difference.inHours} hour${difference.inHours == 1 ? '' : 's'} ago';
      } else if (difference.inMinutes > 0) {
        timeAgo =
            '${difference.inMinutes} minute${difference.inMinutes == 1 ? '' : 's'} ago';
      } else {
        timeAgo = 'Just now';
      }

      return 'Last backup: $timeAgo';
    } catch (e) {
      if (kDebugMode) {
        print('Error getting last backup info: $e');
      }
      return 'No backup created yet';
    }
  }

  // Auto-backup settings
  Future<void> setAutoBackup(bool enabled, String frequency) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_autoBackupKey, enabled);
    await prefs.setString(_autoBackupFrequencyKey, frequency);

    // Always cancel existing tasks first
    await Workmanager().cancelByUniqueName('auto_backup');

    if (enabled) {
      await _scheduleAutoBackup(frequency);
    }
  }

  // Schedule auto-backup
  Future<void> _scheduleAutoBackup(String frequency) async {
    if (kDebugMode) {
      print('Scheduling auto backup with frequency: $frequency');
    }

    Duration interval;
    switch (frequency.toLowerCase()) {
      case 'daily':
        interval = const Duration(days: 1);
        break;
      case 'weekly':
        interval = const Duration(days: 7);
        break;
      default:
        interval = const Duration(days: 1);
    }

    if (kDebugMode) {
      print(
          'Registering periodic task with interval: ${interval.inMinutes} minutes');
    }

    await Workmanager().registerPeriodicTask(
      'auto_backup',
      'auto_backup_task',
      frequency: interval,
      constraints: Constraints(
        networkType: NetworkType.not_required,
        requiresBatteryNotLow: false,
        requiresCharging: false,
        requiresDeviceIdle: false,
        requiresStorageNotLow: false,
      ),
    );

    if (kDebugMode) {
      print('Auto backup task registered successfully');
    }
  }

  // Force reset auto backup system
  Future<void> forceResetAutoBackup() async {
    try {
      // Cancel all WorkManager tasks
      await Workmanager().cancelAll();
      await Workmanager().cancelByUniqueName('auto_backup');

      if (kDebugMode) {
        print('All auto backup tasks cancelled and reset');
      }
    } catch (e) {
      if (kDebugMode) {
        print('Error during force reset: $e');
      }
    }
  }

  // Clean old backups (keep only latest 3) - Health app approach
  Future<void> _cleanOldBackups(Directory backupDir) async {
    try {
      final files = await backupDir.list().toList();
      final backupFiles = <File>[];
      for (final entity in files) {
        if (entity is! File || !entity.path.endsWith('.db.enc')) {
          continue;
        }

        try {
          await _validateSqliteDatabase(entity.path);
          backupFiles.add(entity);
        } catch (e) {
          if (kDebugMode) {
            debugPrint('Preserving non-SQLite backup file: ${entity.path}');
          }
        }
      }

      if (backupFiles.length > 3) {
        // Sort by modification time (oldest first)
        backupFiles.sort(
            (a, b) => a.statSync().modified.compareTo(b.statSync().modified));

        // Delete oldest files, keep only latest 3
        final filesToDelete = backupFiles.take(backupFiles.length - 3);
        for (final file in filesToDelete) {
          await file.delete();
        }
      }
    } catch (e) {
      debugPrint('Error cleaning old backups: $e');
    }
  }

  // Public method to manually trigger cleanup for testing
  Future<void> testCleanupOldBackups() async {
    try {
      final backupDir = await getBackupDirectory();
      if (await backupDir.exists()) {
        await _cleanOldBackups(backupDir);
      }
    } catch (e) {
      if (kDebugMode) {
        print('Test cleanup error: $e');
      }
    }
  }

  // Helper method to get month name
  String _getMonthName(int month) {
    const months = [
      '',
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    return months[month];
  }

  /// Get information about a SQLite backup.
  Future<Map<String, dynamic>> getBackupInfo(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) {
      throw Exception('Backup file not found');
    }

    final stat = await file.stat();
    await _validateSqliteDatabase(filePath);
    final backupDb = await openDatabase(
      filePath,
      readOnly: true,
      singleInstance: false,
    );
    try {
      final counts = await backupDb.rawQuery(
        'SELECT (SELECT COUNT(*) FROM folders) AS folders, '
        '(SELECT COUNT(*) FROM records) AS records',
      );
      final version = await backupDb.rawQuery('PRAGMA user_version');
      return {
        'filename': path.basename(filePath),
        'size': stat.size,
        'created': stat.modified,
        'folder_count': (counts.first['folders'] as num).toInt(),
        'record_count': (counts.first['records'] as num).toInt(),
        'version': version.first.values.first,
      };
    } finally {
      await backupDb.close();
    }
  }

  /// Manually force cleanup of old backup files
  /// This method can be called to ensure only the latest 3 backups are kept
  Future<void> forceCleanupOldBackups() async {
    try {
      final backupDir = await getBackupDirectory();
      if (await backupDir.exists()) {
        await _cleanOldBackups(backupDir);
        if (kDebugMode) {
          print('Manual backup cleanup completed successfully');
        }
      } else {
        if (kDebugMode) {
          print('Backup directory does not exist, no cleanup needed');
        }
      }
    } catch (e) {
      if (kDebugMode) {
        print('Error during manual backup cleanup: $e');
      }
      throw Exception('Failed to cleanup old backups: $e');
    }
  }
}

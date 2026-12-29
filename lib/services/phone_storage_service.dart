import 'dart:collection';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';

import 'vault_service.dart';

class PhoneStorageEntry {
  const PhoneStorageEntry({
    required this.path,
    required this.name,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  final String path;
  final String name;
  final bool isDirectory;
  final int size;
  final DateTime modified;
}

class TransferFileItem {
  const TransferFileItem({
    required this.srcPath,
    required this.relativeDestPath,
    required this.size,
  });

  final String srcPath;
  final String relativeDestPath;
  final int size;
}

class TransferPlan {
  const TransferPlan({
    required this.files,
    required this.directoriesToCreate,
    required this.selectedFolderPaths,
    required this.totalBytes,
  });

  final List<TransferFileItem> files;
  final List<String> directoriesToCreate;
  final List<String> selectedFolderPaths;
  final int totalBytes;
}

List<PhoneStorageEntry> _sortEntries(
  List<PhoneStorageEntry> items,
  SortBy sortBy,
  bool ascending,
) {
  items.sort((a, b) {
    if (a.isDirectory && !b.isDirectory) return -1;
    if (!a.isDirectory && b.isDirectory) return 1;
    int cmp;
    switch (sortBy) {
      case SortBy.name:
        cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case SortBy.date:
        cmp = a.modified.compareTo(b.modified);
      case SortBy.size:
        final sizeA = a.isDirectory ? 0 : a.size;
        final sizeB = b.isDirectory ? 0 : b.size;
        cmp = sizeA.compareTo(sizeB);
    }
    return ascending ? cmp : -cmp;
  });
  return items;
}

String _baseName(String path) =>
    path.split(RegExp(r'[/\\]')).lastWhere((p) => p.isNotEmpty, orElse: () => path);

class PhoneStorageService {
  static const _channel = MethodChannel('com.example.fileguard/phone_storage');

  Future<bool> hasAllFilesAccess() async {
    try {
      final granted = await _channel.invokeMethod<bool>('hasAllFilesAccess');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> requestAllFilesAccess() async {
    try {
      final granted = await _channel.invokeMethod<bool>('requestAllFilesAccess');
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String> getInternalStorageRoot() async {
    try {
      final root = await _channel.invokeMethod<String>('getInternalStorageRoot');
      if (root != null && root.isNotEmpty) return root;
    } catch (_) {}
    return '/storage/emulated/0';
  }

  Future<int?> getAvailableSpaceBytes(String path) async {
    try {
      final bytes = await _channel.invokeMethod<int>(
        'getAvailableSpaceBytes',
        {'path': path},
      );
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<TransferPlan> buildTransferPlan(
    List<String> selectedPaths,
    Directory vaultRoot,
  ) {
    final vaultRootPath = vaultRoot.path;
    return Isolate.run(() {
      final usedRootNames = <String>{};
      final files = <TransferFileItem>[];
      final dirsToCreate = <String>[];
      final selectedFolders = <String>[];
      var totalBytes = 0;

      bool rootTaken(String candidate) =>
          usedRootNames.contains(candidate) ||
          FileSystemEntity.typeSync('$vaultRootPath/$candidate') !=
              FileSystemEntityType.notFound;

      for (final selectedPath in selectedPaths) {
        final type = FileSystemEntity.typeSync(selectedPath, followLinks: false);
        final base = _baseName(selectedPath);

        if (type == FileSystemEntityType.file) {
          final destName = uniqueName(base, rootTaken);
          usedRootNames.add(destName);
          var size = 0;
          try {
            size = File(selectedPath).lengthSync();
          } catch (_) {}
          totalBytes += size;
          files.add(
            TransferFileItem(
              srcPath: selectedPath,
              relativeDestPath: destName,
              size: size,
            ),
          );
        } else if (type == FileSystemEntityType.directory) {
          final topFolderName = uniqueName(base, rootTaken);
          usedRootNames.add(topFolderName);
          dirsToCreate.add(topFolderName);
          selectedFolders.add(selectedPath);

          final normRoot = selectedPath.replaceAll('\\', '/');
          final queue = Queue<String>()..add(selectedPath);

          while (queue.isNotEmpty) {
            final current = queue.removeFirst();
            List<FileSystemEntity> children;
            try {
              children = Directory(current).listSync(followLinks: false);
            } catch (_) {
              continue;
            }
            for (final entity in children) {
              try {
                final stat = entity.statSync();
                final normChild = entity.path.replaceAll('\\', '/');
                final rel = normChild.startsWith('$normRoot/')
                    ? normChild.substring(normRoot.length + 1)
                    : _baseName(entity.path);
                final destRel = '$topFolderName/$rel';
                if (stat.type == FileSystemEntityType.directory) {
                  dirsToCreate.add(destRel);
                  queue.add(entity.path);
                } else if (stat.type == FileSystemEntityType.file) {
                  totalBytes += stat.size;
                  files.add(
                    TransferFileItem(
                      srcPath: entity.path,
                      relativeDestPath: destRel,
                      size: stat.size,
                    ),
                  );
                }
              } catch (_) {
                // Skip unreadable entries.
              }
            }
          }
        }
      }

      return TransferPlan(
        files: files,
        directoriesToCreate: dirsToCreate,
        selectedFolderPaths: selectedFolders,
        totalBytes: totalBytes,
      );
    });
  }

  Future<List<PhoneStorageEntry>> listDirectory(
    String path, {
    SortBy sortBy = SortBy.name,
    bool ascending = true,
  }) {
    return Isolate.run(() {
      final dir = Directory(path);
      if (!dir.existsSync()) return <PhoneStorageEntry>[];

      final entries = <PhoneStorageEntry>[];
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          try {
            final stat = entity.statSync();
            final isDir = stat.type == FileSystemEntityType.directory;
            entries.add(
              PhoneStorageEntry(
                path: entity.path,
                name: _baseName(entity.path),
                isDirectory: isDir,
                size: isDir ? 0 : stat.size,
                modified: stat.modified,
              ),
            );
          } catch (_) {
            // Skip unreadable entries.
          }
        }
      } catch (_) {
        return <PhoneStorageEntry>[];
      }
      return _sortEntries(entries, sortBy, ascending);
    });
  }

  Future<List<PhoneStorageEntry>> searchDirectory(
    String rootPath,
    String query, {
    SortBy sortBy = SortBy.name,
    bool ascending = true,
    int maxResults = 300,
  }) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty) return Future.value([]);

    return Isolate.run(() {
      final matches = <PhoneStorageEntry>[];
      final queue = Queue<String>()..add(rootPath);

      while (queue.isNotEmpty && matches.length < maxResults) {
        final current = queue.removeFirst();
        List<FileSystemEntity> children;
        try {
          children = Directory(current).listSync(followLinks: false);
        } catch (_) {
          continue;
        }

        for (final entity in children) {
          if (matches.length >= maxResults) break;
          try {
            final name = _baseName(entity.path);
            final stat = entity.statSync();
            final isDir = stat.type == FileSystemEntityType.directory;

            if (name.toLowerCase().contains(trimmed)) {
              matches.add(
                PhoneStorageEntry(
                  path: entity.path,
                  name: name,
                  isDirectory: isDir,
                  size: isDir ? 0 : stat.size,
                  modified: stat.modified,
                ),
              );
            }

            if (isDir) {
              final norm = entity.path.replaceAll('\\', '/');
              if (!norm.endsWith('/Android/data') &&
                  !norm.endsWith('/Android/obb')) {
                queue.add(entity.path);
              }
            }
          } catch (_) {
            // Skip unreadable entries.
          }
        }
      }

      return _sortEntries(matches, sortBy, ascending);
    });
  }

  Future<String?> openFile(String path) async {
    final result = await OpenFilex.open(path);
    return result.type == ResultType.done ? null : result.message;
  }

  Future<void> copyToRelativePath(
    String srcPath,
    Directory vaultRoot,
    String relativeDestPath,
  ) async {
    final srcFile = File(srcPath);
    if (!await srcFile.exists()) {
      throw const FileSystemException('Source file not found');
    }
    final dest = File('${vaultRoot.path}/$relativeDestPath');
    await dest.parent.create(recursive: true);
    try {
      final sink = dest.openWrite();
      try {
        await sink.addStream(srcFile.openRead());
        await sink.flush();
      } finally {
        await sink.close();
      }
    } catch (e) {
      if (await dest.exists()) {
        try {
          await dest.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<MoveOutcome> moveToRelativePath(
    String srcPath,
    Directory vaultRoot,
    String relativeDestPath,
  ) async {
    final dest = File('${vaultRoot.path}/$relativeDestPath');
    await dest.parent.create(recursive: true);
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'moveLocalFileToVault',
        {'srcPath': srcPath, 'destPath': dest.path},
      );
      final status = res?['status'] as String?;
      if (status == 'moved') {
        return const MoveOutcome(status: MoveOutcomeStatus.moved);
      }
      if (status == 'copied_kept') {
        return MoveOutcome(
          status: MoveOutcomeStatus.copiedKept,
          detail: res?['reason'] as String?,
        );
      }
      return MoveOutcome(
        status: MoveOutcomeStatus.failed,
        detail: res?['error'] as String? ?? 'Move failed',
      );
    } catch (e) {
      return MoveOutcome(status: MoveOutcomeStatus.failed, detail: '$e');
    }
  }

  /// Deletes empty directories bottom-up. Never deletes a folder that still
  /// contains any file or non-empty subfolder.
  Future<void> deleteEmptyDirectoryTree(String rootDirPath) {
    return Isolate.run(() {
      final root = Directory(rootDirPath);
      if (!root.existsSync()) return;
      final dirs = <Directory>[root];
      final queue = Queue<Directory>()..add(root);
      while (queue.isNotEmpty) {
        final current = queue.removeFirst();
        try {
          for (final entity in current.listSync(followLinks: false)) {
            if (entity is Directory) {
              dirs.add(entity);
              queue.add(entity);
            }
          }
        } catch (_) {}
      }
      dirs.sort((a, b) => b.path.length.compareTo(a.path.length));
      for (final dir in dirs) {
        try {
          if (dir.listSync(followLinks: false).isEmpty) {
            dir.deleteSync();
          }
        } catch (_) {}
      }
    });
  }

  Future<void> copyToVault(String srcPath, Directory destFolder) async {
    final srcFile = File(srcPath);
    if (!await srcFile.exists()) {
      throw const FileSystemException('Source file not found');
    }
    final safeName = _baseName(srcPath);
    final name = uniqueName(
      safeName,
      (n) =>
          FileSystemEntity.typeSync('${destFolder.path}/$n') !=
          FileSystemEntityType.notFound,
    );
    final dest = File('${destFolder.path}/$name');
    try {
      final sink = dest.openWrite();
      try {
        await sink.addStream(srcFile.openRead());
        await sink.flush();
      } finally {
        await sink.close();
      }
    } catch (e) {
      if (await dest.exists()) {
        try {
          await dest.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }

  Future<MoveOutcome> moveToVault(String srcPath, Directory destFolder) async {
    final safeName = _baseName(srcPath);
    final name = uniqueName(
      safeName,
      (n) =>
          FileSystemEntity.typeSync('${destFolder.path}/$n') !=
          FileSystemEntityType.notFound,
    );
    final destPath = '${destFolder.path}/$name';
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>(
        'moveLocalFileToVault',
        {'srcPath': srcPath, 'destPath': destPath},
      );
      final status = res?['status'] as String?;
      if (status == 'moved') {
        return const MoveOutcome(status: MoveOutcomeStatus.moved);
      }
      if (status == 'copied_kept') {
        return MoveOutcome(
          status: MoveOutcomeStatus.copiedKept,
          detail: res?['reason'] as String?,
        );
      }
      return MoveOutcome(
        status: MoveOutcomeStatus.failed,
        detail: res?['error'] as String? ?? 'Move failed',
      );
    } catch (e) {
      return MoveOutcome(status: MoveOutcomeStatus.failed, detail: '$e');
    }
  }
}

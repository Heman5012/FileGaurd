import 'dart:io';
import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

enum FileCategory {
  images('Images'),
  videos('Videos'),
  audio('Audio'),
  documents('Documents'),
  others('Others');

  const FileCategory(this.label);
  final String label;
}

enum SortBy {
  name('Name'),
  date('Date'),
  size('Size');

  const SortBy(this.label);
  final String label;
}

String nameOf(FileSystemEntity item) =>
    item.path.split(RegExp(r'[/\\]')).lastWhere((part) => part.isNotEmpty);

bool validName(String name) =>
    name.trim().isNotEmpty &&
    name != '.' &&
    name != '..' &&
    !name.contains('/') &&
    !name.contains('\\');

/// "a.txt" becomes "a (1).txt" if "a.txt" is taken.
String uniqueName(String name, bool Function(String) taken) {
  final dot = name.lastIndexOf('.');
  final stem = dot > 0 ? name.substring(0, dot) : name;
  final end = dot > 0 ? name.substring(dot) : '';
  var result = name;
  for (var i = 1; taken(result); i++) {
    result = '$stem ($i)$end';
  }
  return result;
}

FileCategory categoryForPath(String path) {
  final name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
  final dot = name.lastIndexOf('.');
  if (dot <= 0 || dot == name.length - 1) return FileCategory.others;
  final ext = name.substring(dot + 1);
  if (const {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'heic',
    'heif',
    'svg',
  }.contains(ext)) {
    return FileCategory.images;
  }
  if (const {'mp4', 'mov', 'avi', 'mkv', 'webm', '3gp', 'm4v'}.contains(ext)) {
    return FileCategory.videos;
  }
  if (const {'mp3', 'wav', 'aac', 'flac', 'ogg', 'm4a', 'opus', 'wma'}
      .contains(ext)) {
    return FileCategory.audio;
  }
  if (const {
    'pdf',
    'doc',
    'docx',
    'xls',
    'xlsx',
    'ppt',
    'pptx',
    'txt',
    'csv',
    'md',
    'rtf',
    'odt',
    'ods',
    'odp',
    'json',
    'xml',
  }.contains(ext)) {
    return FileCategory.documents;
  }
  return FileCategory.others;
}

String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
}

String formatShortDate(DateTime dt) {
  const months = [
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
    'Dec',
  ];
  final hour = dt.hour.toString().padLeft(2, '0');
  final minute = dt.minute.toString().padLeft(2, '0');
  return '${months[dt.month - 1]} ${dt.day}, ${dt.year} $hour:$minute';
}

/// Files live in the app's private folder.
class VaultService {
  Future<Directory> root() async {
    final base = await getApplicationDocumentsDirectory();
    return Directory('${base.path}/vault').create(recursive: true);
  }

  Future<List<FileSystemEntity>> list(
    Directory folder, {
    SortBy sortBy = SortBy.name,
    bool ascending = true,
  }) async {
    final items = await folder.list().toList();
    return sortEntities(items, sortBy: sortBy, ascending: ascending);
  }

  List<FileSystemEntity> sortEntities(
    List<FileSystemEntity> items, {
    SortBy sortBy = SortBy.name,
    bool ascending = true,
  }) {
    final stats = <String, FileStat>{};
    if (sortBy != SortBy.name) {
      for (final item in items) {
        stats[item.path] = item.statSync();
      }
    }
    final sorted = List<FileSystemEntity>.from(items);
    sorted.sort((a, b) {
      if (a is Directory && b is! Directory) return -1;
      if (a is! Directory && b is Directory) return 1;
      int cmp;
      switch (sortBy) {
        case SortBy.name:
          cmp = nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase());
        case SortBy.date:
          cmp = stats[a.path]!.modified.compareTo(stats[b.path]!.modified);
        case SortBy.size:
          final sizeA = a is Directory ? 0 : stats[a.path]!.size;
          final sizeB = b is Directory ? 0 : stats[b.path]!.size;
          cmp = sizeA.compareTo(sizeB);
      }
      return ascending ? cmp : -cmp;
    });
    return sorted;
  }

  Future<List<File>> listAllFiles() async {
    final entities = await (await root()).list(recursive: true).toList();
    return entities.whereType<File>().toList();
  }

  Future<int> countFiles() async => (await listAllFiles()).length;

  Future<Map<FileCategory, int>> categoryCounts() async {
    final counts = {for (final c in FileCategory.values) c: 0};
    for (final file in await listAllFiles()) {
      final cat = categoryForPath(file.path);
      counts[cat] = (counts[cat] ?? 0) + 1;
    }
    return counts;
  }

  Future<List<File>> filesByCategory(
    FileCategory category, {
    SortBy sortBy = SortBy.date,
    bool ascending = false,
  }) async {
    final matching = (await listAllFiles())
        .where((f) => categoryForPath(f.path) == category)
        .toList();
    return sortEntities(matching, sortBy: sortBy, ascending: ascending)
        .cast<File>();
  }

  Future<List<File>> recentFiles({int limit = 10}) async {
    final files = await listAllFiles();
    final sorted =
        sortEntities(files, sortBy: SortBy.date, ascending: false).cast<File>();
    if (sorted.length <= limit) return sorted;
    return sorted.sublist(0, limit);
  }

  Future<List<FileSystemEntity>> search(
    String query, {
    SortBy sortBy = SortBy.name,
    bool ascending = true,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return [];
    final all = await (await root()).list(recursive: true).toList();
    final matches =
        all.where((e) => nameOf(e).toLowerCase().contains(q)).toList();
    return sortEntities(matches, sortBy: sortBy, ascending: ascending);
  }

  Future<void> createFolder(Directory parent, String name) async {
    if (!validName(name)) throw const FormatException('Invalid folder name');
    final folder = Directory('${parent.path}/${name.trim()}');
    if (await FileSystemEntity.type(folder.path) !=
        FileSystemEntityType.notFound) {
      throw const FormatException('That name is already used');
    }
    await folder.create();
  }

  Future<void> import(XFile source, Directory folder) async {
    final name = uniqueName(
        source.name,
        (n) =>
            FileSystemEntity.typeSync('${folder.path}/$n') !=
            FileSystemEntityType.notFound);
    await source.saveTo('${folder.path}/$name');
    // Remove the picker's temporary copy, never the user's original.
    final temp = await getTemporaryDirectory();
    if (source.path.startsWith(temp.path)) {
      final copy = File(source.path);
      if (await copy.exists()) await copy.delete();
    }
  }

  /// Opens a temporary copy so other apps cannot change the original.
  Future<String?> open(File file) async {
    final temp = await getTemporaryDirectory();
    final id = Random.secure().nextInt(1 << 30);
    final folder =
        await Directory('${temp.path}/view/$id').create(recursive: true);
    final copy = await file.copy('${folder.path}/${nameOf(file)}');
    final result = await OpenFilex.open(copy.path);
    return result.type == ResultType.done ? null : result.message;
  }

  Future<void> clearTemp() async {
    final temp = await getTemporaryDirectory();
    final folder = Directory('${temp.path}/view');
    if (await folder.exists()) await folder.delete(recursive: true);
  }

  /// Overwrites file contents before deleting. Flash storage may still
  /// keep old blocks, so this cannot guarantee the data is unrecoverable.
  Future<void> delete(FileSystemEntity item) async {
    if (item is Directory) {
      for (final child in await item.list().toList()) {
        await delete(child);
      }
    } else if (item is File) {
      final handle = await item.open(mode: FileMode.writeOnlyAppend);
      var left = await handle.length();
      await handle.setPosition(0);
      final zeros = List<int>.filled(65536, 0);
      while (left > 0) {
        final size = min(left, zeros.length);
        await handle.writeFrom(zeros, 0, size);
        left -= size;
      }
      await handle.close();
    }
    await item.delete();
  }
}

import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../services/face_service.dart';
import '../services/history_service.dart';
import '../services/vault_service.dart';
import '../theme.dart';
import 'phone_storage_screen.dart';
import 'security_screens.dart';

final vault = VaultService();
final history = HistoryService();

Future<void> push(BuildContext context, Widget screen) =>
    Navigator.push(context, MaterialPageRoute(builder: (_) => screen));

void say(BuildContext context, String text) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

IconData iconForEntity(FileSystemEntity item) {
  if (item is Directory) return Icons.folder_rounded;
  switch (categoryForPath(item.path)) {
    case FileCategory.images:
      return Icons.image_rounded;
    case FileCategory.videos:
      return Icons.videocam_rounded;
    case FileCategory.audio:
      return Icons.audiotrack_rounded;
    case FileCategory.documents:
      return Icons.description_rounded;
    case FileCategory.others:
      return Icons.insert_drive_file_rounded;
  }
}

IconData iconForCategory(FileCategory category) {
  switch (category) {
    case FileCategory.images:
      return Icons.image_outlined;
    case FileCategory.videos:
      return Icons.videocam_outlined;
    case FileCategory.audio:
      return Icons.audiotrack_outlined;
    case FileCategory.documents:
      return Icons.description_outlined;
    case FileCategory.others:
      return Icons.inventory_2_outlined;
  }
}

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final searchController = TextEditingController();
  Map<FileCategory, int> counts = {
    for (final c in FileCategory.values) c: 0,
  };
  List<File> recent = [];
  List<FileSystemEntity> searchResults = [];
  int totalFiles = 0;
  String query = '';
  bool hasDeleteFace = true;
  bool needsDeleteReenroll = false;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  Future<void> refresh() async {
    final c = await vault.categoryCounts();
    final r = await vault.recentFiles(limit: 5);
    final total = c.values.fold<int>(0, (sum, v) => sum + v);
    final delFace = await FaceService().hasDeleteFace();
    final reenroll = await FaceService().needsDeleteFaceReenroll();
    List<FileSystemEntity> results = [];
    if (query.trim().isNotEmpty) {
      results = await vault.search(query);
    }
    if (!mounted) return;
    setState(() {
      counts = c;
      recent = r;
      totalFiles = total;
      searchResults = results;
      hasDeleteFace = delFace;
      needsDeleteReenroll = reenroll;
    });
  }

  Future<void> onSearchChanged(String value) async {
    query = value;
    if (value.trim().isEmpty) {
      setState(() => searchResults = []);
      return;
    }
    final results = await vault.search(value);
    if (mounted && query == value) {
      setState(() => searchResults = results);
    }
  }

  Future<void> openEntity(FileSystemEntity item) async {
    await push(
      context,
      item is Directory
          ? FolderScreen(folder: item)
          : DetailsScreen(file: item as File),
    );
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final searching = query.trim().isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            FileGuardLogo(size: 32),
            SizedBox(width: 10),
            Text('FileGuard'),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () => push(context, const HistoryScreen()),
            icon: const Icon(Icons.history_rounded),
            tooltip: 'Activity history',
          ),
          IconButton(
            onPressed: () => push(context, const SettingsScreen()),
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
          ),
          const IconButton(
            onPressed: lockApp,
            icon: Icon(Icons.lock_outline_rounded),
            tooltip: 'Lock',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () async {
          final rootDir = await vault.root();
          if (!context.mounted) return;
          await push(context, ImportScreen(folder: rootDir));
          await refresh();
        },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add files'),
      ),
      body: RefreshIndicator(
        onRefresh: refresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
          children: [
            TextField(
              controller: searchController,
              onChanged: onSearchChanged,
              decoration: InputDecoration(
                hintText: 'Search files and folders...',
                prefixIcon: const Icon(Icons.search_rounded),
                suffixIcon: searching
                    ? IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () {
                          searchController.clear();
                          onSearchChanged('');
                        },
                      )
                    : null,
              ),
            ),
            const SizedBox(height: 24),
            if (!hasDeleteFace || needsDeleteReenroll) ...[
              Card(
                color: scheme.primary.withValues(alpha: 0.12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(Icons.face_retouching_natural_rounded,
                          color: scheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          !hasDeleteFace
                              ? 'Add a 2-person delete confirmation image in Settings before deleting files.'
                              : 'Face alignment was updated. Please select your 2-person delete image again in Settings.',
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          await push(context, const SettingsScreen());
                          await refresh();
                        },
                        child: Text(!hasDeleteFace ? 'Add' : 'Update'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (searching) ...[
              Text(
                'Search results (${searchResults.length})',
                style: textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              if (searchResults.isEmpty)
                const Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(
                      child: Text('No matching files or folders.'),
                    ),
                  ),
                )
              else
                for (final item in searchResults) ...[
                  _EntityRowCard(
                    item: item,
                    onTap: () => openEntity(item),
                  ),
                  const SizedBox(height: 10),
                ],
            ] else ...[
              Text(
                'Categories',
                style: textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 14),
              GridView.count(
                crossAxisCount: 2,
                mainAxisSpacing: 12,
                crossAxisSpacing: 12,
                childAspectRatio: 1.55,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (final cat in FileCategory.values)
                    _CategoryCard(
                      category: cat,
                      count: counts[cat] ?? 0,
                      onTap: () async {
                        await push(context, CategoryScreen(category: cat));
                        await refresh();
                      },
                    ),
                ],
              ),
              const SizedBox(height: 28),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Recent files',
                    style: textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '$totalFiles total',
                    style: textTheme.bodyMedium
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (recent.isEmpty)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      children: [
                        Icon(Icons.folder_open_rounded,
                            color: scheme.onSurfaceVariant),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'No files yet. Tap "Add files" to store files privately.',
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              else
                for (final file in recent) ...[
                  _EntityRowCard(
                    item: file,
                    onTap: () => openEntity(file),
                  ),
                  const SizedBox(height: 10),
                ],
              const SizedBox(height: 24),
            if (!hasDeleteFace || needsDeleteReenroll) ...[
              Card(
                color: scheme.primary.withValues(alpha: 0.12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    children: [
                      Icon(Icons.face_retouching_natural_rounded,
                          color: scheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          !hasDeleteFace
                              ? 'Add a 2-person delete confirmation image in Settings before deleting files.'
                              : 'Face alignment was updated. Please select your 2-person delete image again in Settings.',
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () async {
                          await push(context, const SettingsScreen());
                          await refresh();
                        },
                        child: Text(!hasDeleteFace ? 'Add' : 'Update'),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
              Text(
                'Storage',
                style: textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () async {
                    await push(context, const FolderScreen());
                    await refresh();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(Icons.folder_copy_outlined,
                              size: 28, color: scheme.primary),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'My folders',
                                style: textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$totalFiles protected files in private storage',
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Card(
                child: InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: () async {
                    await push(context, const PhoneStorageScreen());
                    await refresh();
                  },
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: scheme.secondary.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Icon(Icons.smartphone_rounded,
                              size: 28, color: scheme.secondary),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Phone storage',
                                style: textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.w700),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Browse internal storage to copy or move files',
                                style: textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({
    required this.category,
    required this.count,
    required this.onTap,
  });

  final FileCategory category;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: scheme.secondary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  iconForCategory(category),
                  size: 22,
                  color: scheme.primary,
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    category.label,
                    style: textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.w700),
                  ),
                  Text(
                    '$count ${count == 1 ? 'file' : 'files'}',
                    style: textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntityRowCard extends StatelessWidget {
  const _EntityRowCard({
    required this.item,
    required this.onTap,
    this.onDelete,
  });

  final FileSystemEntity item;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stat = item.statSync();
    final isDir = item is Directory;
    final subtitle = isDir
        ? 'Folder • ${formatShortDate(stat.modified)}'
        : '${formatFileSize(stat.size)} • ${formatShortDate(stat.modified)}';

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: (isDir ? scheme.secondary : scheme.primary)
                      .withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  iconForEntity(item),
                  color: isDir ? scheme.secondary : scheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      nameOf(item),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                    ),
                  ],
                ),
              ),
              if (onDelete != null)
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded),
                  tooltip: 'Delete',
                  onPressed: onDelete,
                )
              else
                const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class _EntityGridCard extends StatelessWidget {
  const _EntityGridCard({
    required this.item,
    required this.onTap,
    this.onDelete,
  });

  final FileSystemEntity item;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stat = item.statSync();
    final isDir = item is Directory;
    final meta = isDir ? 'Folder' : formatFileSize(stat.size);

    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: (isDir ? scheme.secondary : scheme.primary)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      iconForEntity(item),
                      color: isDir ? scheme.secondary : scheme.primary,
                    ),
                  ),
                  if (onDelete != null)
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 20),
                      onPressed: onDelete,
                      visualDensity: VisualDensity.compact,
                    ),
                ],
              ),
              const Spacer(),
              Text(
                nameOf(item),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                '$meta • ${formatShortDate(stat.modified)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrowserToolbar extends StatelessWidget {
  const _BrowserToolbar({
    required this.sortBy,
    required this.ascending,
    required this.isGrid,
    required this.onSortChanged,
    required this.onToggleOrder,
    required this.onToggleGrid,
  });

  final SortBy sortBy;
  final bool ascending;
  final bool isGrid;
  final ValueChanged<SortBy> onSortChanged;
  final VoidCallback onToggleOrder;
  final VoidCallback onToggleGrid;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 16, 8),
      child: Row(
        children: [
          PopupMenuButton<SortBy>(
            initialValue: sortBy,
            onSelected: onSortChanged,
            itemBuilder: (_) => [
              for (final s in SortBy.values)
                PopupMenuItem(
                  value: s,
                  child: Text('Sort by ${s.label.toLowerCase()}'),
                ),
            ],
            child: Chip(
              avatar: const Icon(Icons.sort_rounded, size: 18),
              label: Text('Sort: ${sortBy.label}'),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            onPressed: onToggleOrder,
            tooltip: ascending ? 'Ascending' : 'Descending',
            icon: Icon(
              ascending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
            ),
          ),
          const Spacer(),
          IconButton(
            onPressed: onToggleGrid,
            tooltip: isGrid ? 'List view' : 'Grid view',
            icon: Icon(
              isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded,
            ),
          ),
        ],
      ),
    );
  }
}

class CategoryScreen extends StatefulWidget {
  const CategoryScreen({super.key, required this.category});
  final FileCategory category;

  @override
  State<CategoryScreen> createState() => _CategoryScreenState();
}

class _CategoryScreenState extends State<CategoryScreen> {
  List<File> items = [];
  SortBy sortBy = SortBy.date;
  bool ascending = false;
  bool isGrid = false;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final found = await vault.filesByCategory(
      widget.category,
      sortBy: sortBy,
      ascending: ascending,
    );
    if (mounted) setState(() => items = found);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.category.label)),
      body: Column(
        children: [
          _BrowserToolbar(
            sortBy: sortBy,
            ascending: ascending,
            isGrid: isGrid,
            onSortChanged: (s) {
              sortBy = s;
              refresh();
            },
            onToggleOrder: () {
              ascending = !ascending;
              refresh();
            },
            onToggleGrid: () => setState(() => isGrid = !isGrid),
          ),
          Expanded(
            child: items.isEmpty
                ? Center(
                    child: Text(
                      'No ${widget.category.label.toLowerCase()} yet.',
                    ),
                  )
                : isGrid
                    ? GridView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.95,
                        ),
                        itemCount: items.length,
                        itemBuilder: (context, i) => _EntityGridCard(
                          item: items[i],
                          onTap: () async {
                            await push(
                                context, DetailsScreen(file: items[i]));
                            await refresh();
                          },
                          onDelete: () async {
                            await push(
                                context, DeleteScreen(item: items[i]));
                            await refresh();
                          },
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, i) => _EntityRowCard(
                          item: items[i],
                          onTap: () async {
                            await push(
                                context, DetailsScreen(file: items[i]));
                            await refresh();
                          },
                          onDelete: () async {
                            await push(
                                context, DeleteScreen(item: items[i]));
                            await refresh();
                          },
                        ),
                      ),
          ),
        ],
      ),
    );
  }
}

class FolderScreen extends StatefulWidget {
  const FolderScreen({super.key, this.folder});

  /// Null means the top folder.
  final Directory? folder;

  @override
  State<FolderScreen> createState() => _FolderScreenState();
}

class _FolderScreenState extends State<FolderScreen> {
  Directory? folder;
  List<FileSystemEntity> items = [];
  SortBy sortBy = SortBy.name;
  bool ascending = true;
  bool isGrid = false;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final current = widget.folder ?? await vault.root();
    final found = await vault.list(
      current,
      sortBy: sortBy,
      ascending: ascending,
    );
    if (mounted) {
      setState(() {
        folder = current;
        items = found;
      });
    }
  }

  Future<void> newFolder() async {
    var name = '';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('New folder'),
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Folder name'),
          onChanged: (v) => name = v,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (ok != true || folder == null) return;
    try {
      await vault.createFolder(folder!, name);
      await history.add('Created folder ${name.trim()}');
    } on FormatException catch (e) {
      if (mounted) say(context, e.message);
    }
    await refresh();
  }

  Future<void> openItem(FileSystemEntity item) async {
    await push(
      context,
      item is Directory
          ? FolderScreen(folder: item)
          : DetailsScreen(file: item as File),
    );
    await refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.folder == null ? 'My folders' : nameOf(widget.folder!),
        ),
        actions: [
          IconButton(
            onPressed: newFolder,
            icon: const Icon(Icons.create_new_folder_outlined),
            tooltip: 'New folder',
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: folder == null
            ? null
            : () async {
                await push(context, ImportScreen(folder: folder!));
                await refresh();
              },
        icon: const Icon(Icons.add_rounded),
        label: const Text('Import'),
      ),
      body: Column(
        children: [
          _BrowserToolbar(
            sortBy: sortBy,
            ascending: ascending,
            isGrid: isGrid,
            onSortChanged: (s) {
              sortBy = s;
              refresh();
            },
            onToggleOrder: () {
              ascending = !ascending;
              refresh();
            },
            onToggleGrid: () => setState(() => isGrid = !isGrid),
          ),
          Expanded(
            child: items.isEmpty
                ? const Center(child: Text('This folder is empty.'))
                : isGrid
                    ? GridView.builder(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 2,
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          childAspectRatio: 0.95,
                        ),
                        itemCount: items.length,
                        itemBuilder: (context, i) {
                          final item = items[i];
                          return _EntityGridCard(
                            item: item,
                            onTap: () => openItem(item),
                            onDelete: () async {
                              await push(context, DeleteScreen(item: item));
                              await refresh();
                            },
                          );
                        },
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 96),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 10),
                        itemBuilder: (context, i) {
                          final item = items[i];
                          return _EntityRowCard(
                            item: item,
                            onTap: () => openItem(item),
                            onDelete: () async {
                              await push(context, DeleteScreen(item: item));
                              await refresh();
                            },
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class DetailsScreen extends StatelessWidget {
  const DetailsScreen({super.key, required this.file});
  final File file;

  @override
  Widget build(BuildContext context) {
    final info = file.statSync();
    final textTheme = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('File details')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(
                      iconForEntity(file),
                      size: 36,
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          nameOf(file),
                          style: textTheme.titleLarge
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'Size: ${formatFileSize(info.size)}',
                          style: textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                        Text(
                          'Added: ${formatShortDate(info.modified)}',
                          style: textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            icon: const Icon(Icons.open_in_new_rounded),
            label: const Text('Open'),
            onPressed: () async {
              await history.add('Opened ${nameOf(file)}');
              final error = await vault.open(file);
              if (error != null && context.mounted) say(context, error);
            },
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Delete'),
            onPressed: () async {
              await push(context, DeleteScreen(item: file));
              if (!await file.exists() && context.mounted) {
                Navigator.pop(context);
              }
            },
          ),
        ],
      ),
    );
  }
}

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key, required this.folder});
  final Directory folder;

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  bool busy = false;
  int current = 0;
  int total = 0;
  String? currentFileName;
  List<String> keptOriginalFiles = [];
  List<String> failedFiles = [];
  String message = 'Choose files to copy into FileGuard. Originals stay '
      'where they are, so delete them yourself after checking the copies.';

  Future<void> pick() async {
    setState(() {
      busy = true;
      current = 0;
      total = 0;
      currentFileName = null;
      keptOriginalFiles = [];
      failedFiles = [];
      message = 'Preparing file picker...';
    });
    final started = DateTime.now();
    var done = 0;
    final failures = <String>[];
    try {
      pickingFiles = true;
      final List<PlatformFile> picked;
      try {
        picked = await FilePicker.pickFiles(
          onFileLoading: (status) {
            if (!mounted) return;
            if (status == FilePickerStatus.picking) {
              setState(() => message = 'Preparing selected files...');
            }
          },
        );
      } finally {
        pickingFiles = false;
      }
      // Lock again if the picker was left open for a long time.
      if (DateTime.now().difference(started).inMinutes >= 2) {
        lockApp();
        return;
      }
      if (picked.isEmpty) {
        message = 'No files selected.';
        return;
      }
      for (var i = 0; i < picked.length; i++) {
        final item = picked[i];
        if (mounted) {
          setState(() {
            current = i + 1;
            total = picked.length;
            currentFileName = item.name;
            message = 'Importing ${i + 1} of ${picked.length}';
          });
        }
        try {
          await vault.import(item, widget.folder);
          await history.add('Imported ${item.name}');
          done++;
        } catch (e) {
          failures.add('${item.name}: $e');
          await history.add('Import failed: ${item.name}');
        }
      }
      failedFiles = failures;
      if (failures.isEmpty) {
        message = '$done of ${picked.length} file(s) imported.';
      } else {
        message =
            '$done of ${picked.length} file(s) imported. ${failures.length} failed:';
      }
    } catch (e) {
      failedFiles = failures;
      message = '$done file(s) imported, then an error: $e';
    } finally {
      await vault.clearTemporaryPickerFiles();
    }
    if (mounted) {
      setState(() {
        busy = false;
        currentFileName = null;
      });
    }
  }

  Future<void> confirmAndMove() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Move files into FileGuard?'),
        content: const Text(
          'Each selected file will be copied into FileGuard, verified by '
          'size and SHA-256 checksum, and then the original file will be '
          'permanently deleted from your device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      busy = true;
      current = 0;
      total = 0;
      currentFileName = null;
      keptOriginalFiles = [];
      failedFiles = [];
      message = 'Opening system file picker...';
    });

    final started = DateTime.now();
    var movedCount = 0;
    final keptOriginals = <String>[];
    final failures = <String>[];

    try {
      pickingFiles = true;
      final List<PickedSafDocument> picked;
      try {
        picked = await vault.pickDocumentsForMove();
      } finally {
        pickingFiles = false;
      }
      if (DateTime.now().difference(started).inMinutes >= 2) {
        lockApp();
        return;
      }
      if (picked.isEmpty) {
        message = 'No files selected.';
        return;
      }

      for (var i = 0; i < picked.length; i++) {
        final item = picked[i];
        if (mounted) {
          setState(() {
            current = i + 1;
            total = picked.length;
            currentFileName = item.name;
            message = 'Moving ${i + 1} of ${picked.length}';
          });
        }
        final outcome = await vault.moveDocument(item, widget.folder);
        switch (outcome.status) {
          case MoveOutcomeStatus.moved:
            movedCount++;
            await history.add('Moved ${item.name}');
          case MoveOutcomeStatus.copiedKept:
            keptOriginals.add(item.name);
            await history.add('Copied (original kept): ${item.name}');
          case MoveOutcomeStatus.failed:
            failures.add('${item.name}: ${outcome.detail ?? 'Unknown error'}');
            await history.add('Move failed: ${item.name}');
        }
      }

      keptOriginalFiles = keptOriginals;
      failedFiles = failures;
      message =
          'Moved: $movedCount • Copied (original kept): ${keptOriginals.length} • Failed: ${failures.length}';
    } catch (e) {
      keptOriginalFiles = keptOriginals;
      failedFiles = failures;
      message =
          'Moved: $movedCount • Copied (original kept): ${keptOriginals.length} • Error: $e';
    }

    if (mounted) {
      setState(() {
        busy = false;
        currentFileName = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import files')),
      body: Padding(
        padding: const EdgeInsets.all(20),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.file_upload_outlined,
                  size: 56,
                  color: Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(message, textAlign: TextAlign.center),
                if (busy && currentFileName != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    currentFileName!,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (keptOriginalFiles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Copied, original kept (source did not allow deletion):',
                      style: Theme.of(context).textTheme.labelMedium,
                    ),
                  ),
                  const SizedBox(height: 4),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 120),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: keptOriginalFiles
                            .map(
                              (f) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '• $f',
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                ],
                if (failedFiles.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 160),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: failedFiles
                            .map(
                              (f) => Padding(
                                padding: const EdgeInsets.only(bottom: 4),
                                child: Text(
                                  '• $f',
                                  style: TextStyle(
                                    color: Theme.of(context).colorScheme.error,
                                    fontSize: 13,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                if (busy)
                  total > 0
                      ? LinearProgressIndicator(value: current / total)
                      : const CircularProgressIndicator()
                else ...[
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: pick,
                      icon: const Icon(Icons.folder_open_rounded),
                      label: const Text('Choose files'),
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: confirmAndMove,
                      icon: const Icon(Icons.drive_file_move_outlined),
                      label: const Text('Move into FileGuard'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:io';

import 'package:flutter/material.dart';

import '../main.dart';
import '../services/history_service.dart';
import '../services/phone_storage_service.dart';
import '../services/vault_service.dart';
import 'browse_screens.dart';

class PhoneStorageScreen extends StatefulWidget {
  const PhoneStorageScreen({super.key});

  @override
  State<PhoneStorageScreen> createState() => _PhoneStorageScreenState();
}

class _PhoneStorageScreenState extends State<PhoneStorageScreen>
    with WidgetsBindingObserver {
  final _storage = PhoneStorageService();
  final _vault = VaultService();
  final _history = HistoryService();
  final _searchController = TextEditingController();

  bool _checkingPermission = true;
  bool _hasAccess = false;
  bool _permissionRefused = false;
  bool _loading = false;
  bool _busyTransfer = false;

  String _rootPath = '/storage/emulated/0';
  String _currentPath = '/storage/emulated/0';
  String _query = '';
  int _searchSeq = 0;

  SortBy _sortBy = SortBy.name;
  bool _ascending = true;

  List<PhoneStorageEntry> _entries = [];
  final Set<String> _selectedPaths = {};

  int _transferCurrent = 0;
  int _transferTotal = 0;
  String _transferLabel = '';
  String? _transferFileName;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_hasAccess && !_checkingPermission) {
      _recheckAccess();
    }
  }

  Future<void> _init() async {
    final root = await _storage.getInternalStorageRoot();
    final granted = await _storage.hasAllFilesAccess();
    if (!mounted) return;
    setState(() {
      _rootPath = root;
      _currentPath = root;
      _hasAccess = granted;
      _checkingPermission = false;
    });
    if (granted) {
      await _loadDirectory();
    }
  }

  Future<void> _recheckAccess() async {
    final granted = await _storage.hasAllFilesAccess();
    if (!mounted) return;
    if (granted && !_hasAccess) {
      setState(() {
        _hasAccess = true;
        _permissionRefused = false;
      });
      await _loadDirectory();
    }
  }

  Future<void> _requestAccess() async {
    pickingFiles = true;
    bool granted = false;
    try {
      granted = await _storage.requestAllFilesAccess();
    } finally {
      pickingFiles = false;
    }
    // Re-check directly in case the system returned without a result code.
    granted = granted || await _storage.hasAllFilesAccess();
    if (!mounted) return;
    setState(() {
      _hasAccess = granted;
      _permissionRefused = !granted;
    });
    if (granted) {
      await _loadDirectory();
    }
  }

  Future<void> _loadDirectory() async {
    setState(() {
      _loading = true;
      _selectedPaths.clear();
    });
    final items = _query.trim().isEmpty
        ? await _storage.listDirectory(
            _currentPath,
            sortBy: _sortBy,
            ascending: _ascending,
          )
        : await _storage.searchDirectory(
            _currentPath,
            _query,
            sortBy: _sortBy,
            ascending: _ascending,
          );
    if (!mounted) return;
    setState(() {
      _entries = items;
      _loading = false;
    });
  }

  Future<void> _onSearchChanged(String value) async {
    _query = value;
    final seq = ++_searchSeq;
    if (value.trim().isEmpty) {
      await _loadDirectory();
      return;
    }
    setState(() => _loading = true);
    final results = await _storage.searchDirectory(
      _currentPath,
      value,
      sortBy: _sortBy,
      ascending: _ascending,
    );
    if (!mounted || seq != _searchSeq) return;
    setState(() {
      _entries = results;
      _loading = false;
      _selectedPaths.clear();
    });
  }

  Future<void> _openDirectory(String path) async {
    _searchController.clear();
    _query = '';
    _searchSeq++;
    setState(() {
      _currentPath = path;
    });
    await _loadDirectory();
  }

  bool get _atRoot =>
      _currentPath.replaceAll('\\', '/') == _rootPath.replaceAll('\\', '/');

  Future<bool> _handleBack() async {
    if (_busyTransfer) return false;
    if (_selectedPaths.isNotEmpty) {
      setState(() => _selectedPaths.clear());
      return false;
    }
    if (_query.trim().isNotEmpty) {
      _searchController.clear();
      await _onSearchChanged('');
      return false;
    }
    if (!_atRoot) {
      final parent = Directory(_currentPath).parent.path;
      await _openDirectory(parent);
      return false;
    }
    return true;
  }

  String _titleText() {
    if (_atRoot) return 'Phone storage';
    final parts = _currentPath.split(RegExp(r'[/\\]')).where((p) => p.isNotEmpty);
    return parts.isEmpty ? 'Phone storage' : parts.last;
  }

  String _relativePath() {
    final normRoot = _rootPath.replaceAll('\\', '/');
    final normCur = _currentPath.replaceAll('\\', '/');
    if (normCur == normRoot) return 'Internal storage';
    if (normCur.startsWith('$normRoot/')) {
      return 'Internal storage/${normCur.substring(normRoot.length + 1)}';
    }
    return normCur;
  }

  void _toggleSelection(PhoneStorageEntry entry) {
    setState(() {
      if (_selectedPaths.contains(entry.path)) {
        _selectedPaths.remove(entry.path);
      } else {
        _selectedPaths.add(entry.path);
      }
    });
  }

  bool get _allVisibleSelected =>
      _entries.isNotEmpty &&
      _entries.every((entry) => _selectedPaths.contains(entry.path));

  void _toggleSelectAll() {
    setState(() {
      if (_allVisibleSelected) {
        _selectedPaths.clear();
      } else {
        _selectedPaths
          ..clear()
          ..addAll(_entries.map((e) => e.path));
      }
    });
  }

  Future<TransferPlan?> _prepareAndConfirmTransfer({required bool isMove}) async {
    final paths = _selectedPaths.toList();
    if (paths.isEmpty) return null;

    setState(() {
      _busyTransfer = true;
      _transferCurrent = 0;
      _transferTotal = 0;
      _transferLabel = 'Calculating size...';
      _transferFileName = null;
    });

    final destRoot = await _vault.root();
    final plan = await _storage.buildTransferPlan(paths, destRoot);
    final freeBytes = await _storage.getAvailableSpaceBytes(destRoot.path);

    if (!mounted) return null;
    setState(() => _busyTransfer = false);

    if (freeBytes != null && plan.totalBytes > freeBytes) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Not enough free space'),
          content: Text(
            'Selected: ${plan.files.length} file(s) '
            '(${formatFileSize(plan.totalBytes)})\n'
            'Available space: ${formatFileSize(freeBytes)}',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return null;
    }

    final folderNote = plan.selectedFolderPaths.isNotEmpty
        ? ' across ${plan.selectedFolderPaths.length} folder(s)'
        : '';
    final sizeText = formatFileSize(plan.totalBytes);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isMove ? 'Move into FileGuard?' : 'Copy into FileGuard?'),
        content: Text(
          isMove
              ? 'Total: ${plan.files.length} file(s)$folderNote ($sizeText).\n\n'
                  'Each file will be copied into FileGuard, verified by size and '
                  'SHA-256 checksum, and then the original will be permanently '
                  'deleted from your phone.'
              : 'Total: ${plan.files.length} file(s)$folderNote ($sizeText).\n\n'
                  'Files will be copied into FileGuard while keeping the '
                  'originals on your phone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(isMove ? 'Move & Delete Originals' : 'Copy'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return null;
    return plan;
  }

  Future<void> _copySelectedToVault() async {
    final plan = await _prepareAndConfirmTransfer(isMove: false);
    if (plan == null || !mounted) return;

    final destRoot = await _vault.root();
    setState(() {
      _busyTransfer = true;
      _transferCurrent = 0;
      _transferTotal = plan.files.length;
      _transferLabel = plan.files.isEmpty
          ? 'Creating folders...'
          : 'Copying 1 of ${plan.files.length}';
      _transferFileName = null;
    });

    for (final relDir in plan.directoriesToCreate) {
      try {
        await Directory('${destRoot.path}/$relDir').create(recursive: true);
      } catch (_) {}
    }

    var copiedCount = 0;
    final failures = <String>[];

    for (var i = 0; i < plan.files.length; i++) {
      final item = plan.files[i];
      final fileName = item.srcPath.split(RegExp(r'[/\\]')).last;
      if (mounted) {
        setState(() {
          _transferCurrent = i + 1;
          _transferLabel = 'Copying ${i + 1} of ${plan.files.length}';
          _transferFileName = fileName;
        });
      }
      try {
        await _storage.copyToRelativePath(
          item.srcPath,
          destRoot,
          item.relativeDestPath,
        );
        await _history.add('Copied from phone: $fileName');
        copiedCount++;
      } catch (e) {
        failures.add('$fileName: $e');
        await _history.add('Copy from phone failed: $fileName');
      }
    }

    if (!mounted) return;
    setState(() {
      _busyTransfer = false;
      _transferFileName = null;
      _selectedPaths.clear();
    });

    await _showSummaryDialog(
      title: 'Copy complete',
      summaryLines: [
        'Copied into FileGuard: $copiedCount',
        'Failed: ${failures.length}',
      ],
      failedItems: failures,
    );
  }

  Future<void> _moveSelectedToVault() async {
    final plan = await _prepareAndConfirmTransfer(isMove: true);
    if (plan == null || !mounted) return;

    final destRoot = await _vault.root();
    setState(() {
      _busyTransfer = true;
      _transferCurrent = 0;
      _transferTotal = plan.files.length;
      _transferLabel = plan.files.isEmpty
          ? 'Moving folders...'
          : 'Moving 1 of ${plan.files.length}';
      _transferFileName = null;
    });

    for (final relDir in plan.directoriesToCreate) {
      try {
        await Directory('${destRoot.path}/$relDir').create(recursive: true);
      } catch (_) {}
    }

    var movedCount = 0;
    final keptOriginals = <String>[];
    final failures = <String>[];

    for (var i = 0; i < plan.files.length; i++) {
      final item = plan.files[i];
      final fileName = item.srcPath.split(RegExp(r'[/\\]')).last;
      if (mounted) {
        setState(() {
          _transferCurrent = i + 1;
          _transferLabel = 'Moving ${i + 1} of ${plan.files.length}';
          _transferFileName = fileName;
        });
      }
      final outcome = await _storage.moveToRelativePath(
        item.srcPath,
        destRoot,
        item.relativeDestPath,
      );
      switch (outcome.status) {
        case MoveOutcomeStatus.moved:
          movedCount++;
          await _history.add('Moved from phone: $fileName');
        case MoveOutcomeStatus.copiedKept:
          keptOriginals.add(fileName);
          await _history.add('Copied from phone (original kept): $fileName');
        case MoveOutcomeStatus.failed:
          failures.add('$fileName: ${outcome.detail ?? 'Unknown error'}');
          await _history.add('Move from phone failed: $fileName');
      }
    }

    // Delete only empty source directories bottom-up.
    for (final folderPath in plan.selectedFolderPaths) {
      await _storage.deleteEmptyDirectoryTree(folderPath);
    }

    if (!mounted) return;
    setState(() {
      _busyTransfer = false;
      _transferFileName = null;
      _selectedPaths.clear();
    });

    await _loadDirectory();
    if (!mounted) return;

    await _showSummaryDialog(
      title: 'Move complete',
      summaryLines: [
        'Moved (original deleted): $movedCount',
        'Copied (original kept): ${keptOriginals.length}',
        'Failed: ${failures.length}',
      ],
      keptItems: keptOriginals,
      failedItems: failures,
    );
  }

  Future<void> _showSummaryDialog({
    required String title,
    required List<String> summaryLines,
    List<String> keptItems = const [],
    List<String> failedItems = const [],
  }) {
    return showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final line in summaryLines)
                Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(line),
                ),
              if (keptItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Originals kept:',
                  style: Theme.of(ctx).textTheme.labelLarge,
                ),
                const SizedBox(height: 4),
                for (final name in keptItems) Text('• $name'),
              ],
              if (failedItems.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  'Failed:',
                  style: Theme.of(ctx).textTheme.labelLarge?.copyWith(
                        color: Theme.of(ctx).colorScheme.error,
                      ),
                ),
                const SizedBox(height: 4),
                for (final err in failedItems)
                  Text(
                    '• $err',
                    style: TextStyle(color: Theme.of(ctx).colorScheme.error),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final shouldPop = await _handleBack();
        if (shouldPop && context.mounted) {
          Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () async {
              final shouldPop = await _handleBack();
              if (shouldPop && context.mounted) {
                Navigator.pop(context);
              }
            },
          ),
          title: Text(
            _selectedPaths.isNotEmpty
                ? '${_selectedPaths.length} selected'
                : _titleText(),
          ),
          actions: [
            if (_selectedPaths.isNotEmpty)
              IconButton(
                onPressed: () => setState(() => _selectedPaths.clear()),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Clear selection',
              )
            else if (_hasAccess)
              PopupMenuButton<SortBy>(
                icon: const Icon(Icons.sort_rounded),
                tooltip: 'Sort',
                onSelected: (value) async {
                  if (_sortBy == value) {
                    _ascending = !_ascending;
                  } else {
                    _sortBy = value;
                    _ascending = true;
                  }
                  await _loadDirectory();
                },
                itemBuilder: (_) => [
                  for (final s in SortBy.values)
                    PopupMenuItem(
                      value: s,
                      child: Row(
                        children: [
                          Icon(
                            _sortBy == s
                                ? (_ascending
                                    ? Icons.arrow_upward_rounded
                                    : Icons.arrow_downward_rounded)
                                : Icons.circle_outlined,
                            size: 18,
                          ),
                          const SizedBox(width: 10),
                          Text(s.label),
                        ],
                      ),
                    ),
                ],
              ),
          ],
        ),
        body: _checkingPermission
            ? const Center(child: CircularProgressIndicator())
            : !_hasAccess
                ? _buildPermissionGate(context, scheme, textTheme)
                : _buildBrowser(context, scheme, textTheme),
        bottomNavigationBar: _selectedPaths.isNotEmpty && !_busyTransfer
            ? SafeArea(
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    border: Border(
                      top: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _copySelectedToVault,
                          icon: const Icon(Icons.copy_rounded),
                          label: const Text('Copy to vault'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _moveSelectedToVault,
                          icon: const Icon(Icons.drive_file_move_outlined),
                          label: const Text('Move'),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            : null,
      ),
    );
  }

  Widget _buildPermissionGate(
    BuildContext context,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: scheme.primary.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Icon(
                    Icons.smartphone_rounded,
                    size: 40,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  'All files access needed',
                  style: textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  'FileGuard needs "All files access" so you can browse folders '
                  'on your phone, open files, and copy or move them directly '
                  'into your private vault without extra cache copies.',
                  textAlign: TextAlign.center,
                  style: textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                if (_permissionRefused) ...[
                  const SizedBox(height: 12),
                  Text(
                    'Permission was not granted. Your FileGuard vault and normal '
                    'import still work without it.',
                    textAlign: TextAlign.center,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.secondary,
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _requestAccess,
                    icon: const Icon(Icons.settings_outlined),
                    label: Text(_permissionRefused ? 'Try again' : 'Allow in Settings'),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Back to vault'),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBrowser(
    BuildContext context,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    return Stack(
      children: [
        Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _relativePath(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _searchController,
                    onChanged: _onSearchChanged,
                    decoration: InputDecoration(
                      hintText: 'Search in this folder...',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _query.trim().isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () {
                                _searchController.clear();
                                _onSearchChanged('');
                              },
                            )
                          : null,
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _entries.isEmpty
                      ? Center(
                          child: Text(
                            _query.trim().isNotEmpty
                                ? 'No matching files or folders.'
                                : 'This folder is empty.',
                            style: textTheme.bodyMedium?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : Column(
                          children: [
                            if (_selectedPaths.isNotEmpty)
                              Container(
                                margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.surface,
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: scheme.primary.withValues(alpha: 0.4),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    TextButton(
                                      onPressed: () =>
                                          setState(() => _selectedPaths.clear()),
                                      child: const Text('Cancel'),
                                    ),
                                    Expanded(
                                      child: Text(
                                        '${_selectedPaths.length} selected',
                                        textAlign: TextAlign.center,
                                        style: textTheme.titleSmall?.copyWith(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    InkWell(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: _toggleSelectAll,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Checkbox(
                                            value: _allVisibleSelected,
                                            onChanged: (_) => _toggleSelectAll(),
                                          ),
                                          const Text('Select all'),
                                          const SizedBox(width: 4),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            Expanded(
                              child: RefreshIndicator(
                                onRefresh: _loadDirectory,
                                child: ListView.separated(
                                  padding:
                                      const EdgeInsets.fromLTRB(16, 8, 16, 24),
                                  itemCount: _entries.length,
                                  separatorBuilder: (_, __) =>
                                      const SizedBox(height: 10),
                                  itemBuilder: (_, index) {
                                    final entry = _entries[index];
                                    final selected =
                                        _selectedPaths.contains(entry.path);
                                    final entity = entry.isDirectory
                                        ? Directory(entry.path)
                                        : File(entry.path);
                                    return Card(
                                      color: selected
                                          ? scheme.primary
                                              .withValues(alpha: 0.14)
                                          : null,
                                      child: ListTile(
                                        leading: Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: scheme.primary
                                                .withValues(alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(12),
                                          ),
                                          child: Icon(
                                            iconForEntity(entity),
                                            color: scheme.primary,
                                          ),
                                        ),
                                        title: Text(
                                          entry.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        subtitle: Text(
                                          entry.isDirectory
                                              ? formatShortDate(entry.modified)
                                              : '${formatFileSize(entry.size)} • ${formatShortDate(entry.modified)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                        trailing: (_selectedPaths.isNotEmpty ||
                                                !entry.isDirectory)
                                            ? IconButton(
                                                icon: Icon(
                                                  selected
                                                      ? Icons.check_circle_rounded
                                                      : Icons
                                                          .radio_button_unchecked_rounded,
                                                  color: selected
                                                      ? scheme.primary
                                                      : scheme.onSurfaceVariant,
                                                ),
                                                onPressed: () =>
                                                    _toggleSelection(entry),
                                              )
                                            : const Icon(
                                                Icons.chevron_right_rounded,
                                              ),
                                        onLongPress: () =>
                                            _toggleSelection(entry),
                                        onTap: () async {
                                          if (_selectedPaths.isNotEmpty) {
                                            _toggleSelection(entry);
                                            return;
                                          }
                                          if (entry.isDirectory) {
                                            await _openDirectory(entry.path);
                                            return;
                                          }
                                          final err = await _storage
                                              .openFile(entry.path);
                                          if (err != null && context.mounted) {
                                            say(context, err);
                                          }
                                        },
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ],
                        ),
            ),
          ],
        ),
        if (_busyTransfer)
          Container(
            color: Colors.black54,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _transferLabel,
                          style: textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (_transferFileName != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            _transferFileName!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.bodySmall,
                          ),
                        ],
                        const SizedBox(height: 16),
                        LinearProgressIndicator(
                          value: _transferTotal > 0
                              ? _transferCurrent / _transferTotal
                              : null,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

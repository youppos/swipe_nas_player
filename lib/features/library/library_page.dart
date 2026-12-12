import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../core/cache/network_cache_policy.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/layout/responsive_layout.dart';
import '../../core/models/media_item.dart';
import '../../core/models/source_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/sources/media_source.dart';
import '../../core/theme/app_themes.dart';
import '../../core/thumbnails/local_thumbnail_image.dart';
import '../../core/thumbnails/thumbnail_service.dart';
import '../../core/ui/quick_snackbar.dart';
import '../feed/feed_controller.dart';
import 'cache_tasks_page.dart';
import 'widgets/add_source_dialog.dart';
import 'widgets/cold_cleanup_sheet.dart';
import 'widgets/folder_browser_view.dart';
import 'widgets/poster_placeholder_cover.dart';

enum LibraryScope { local, network }

enum _BrowseMode { folder, waterfall }

enum _LibraryFilter { all, favorites, cached, disliked, trashed }

/// Responsive waterfall & folder-hierarchy media library with a compact
/// collapsible header, lazy hardware/keyframe thumbnails, multi-tag & disliked
/// filtering, batch selection/deletion, source editing, and Cold Data Cleanup.
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({
    super.key,
    this.scope = LibraryScope.local,
  });

  final LibraryScope scope;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> {
  List<SourceConfig> _sources = const [];
  List<MediaItem> _items = const [];
  List<String> _availableTags = const [];
  String? _selectedSourceId;
  _LibraryFilter _filter = _LibraryFilter.all;
  LibrarySort _sort = LibrarySort.coldLargeFirst;
  late _BrowseMode _browseMode;
  String _currentFolderPath = '';
  final Set<String> _selectedTags = {};
  TagMatchMode _tagMatchMode = TagMatchMode.any;
  String _searchQuery = '';
  bool _searchExpanded = false;
  bool _loading = false;
  bool _selectionMode = false;
  bool _batchBusy = false;
  final Set<String> _selectedItemIds = {};
  final TextEditingController _searchCtrl = TextEditingController();

  MediaSourceType get _scopedSourceType =>
      widget.scope == LibraryScope.local
          ? MediaSourceType.local
          : MediaSourceType.smb;

  bool _matchesScope(SourceConfig s) => widget.scope == LibraryScope.local
      ? s.type == MediaSourceType.local
      : s.type != MediaSourceType.local;

  @override
  void initState() {
    super.initState();
    _browseMode = widget.scope == LibraryScope.local
        ? _BrowseMode.folder
        : _BrowseMode.waterfall;
    _currentFolderPath =
        ref.read(libraryFolderPathsProvider)[widget.scope.name] ?? '';
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadData());
  }

  void _setFolderPath(String nextPath) {
    setState(() => _currentFolderPath = nextPath);
    ref
        .read(libraryFolderPathsProvider.notifier)
        .setPath(widget.scope.name, nextPath);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<MediaItem> get _selectedItems => _items
      .where((item) => _selectedItemIds.contains(item.id))
      .toList(growable: false);

  int get _selectedTotalBytes =>
      _selectedItems.fold<int>(0, (sum, item) => sum + item.sizeBytes);

  bool get _allVisibleSelected =>
      _items.isNotEmpty &&
      _items.every((item) => _selectedItemIds.contains(item.id));

  Future<void> _loadData() async {
    setState(() => _loading = true);
    final repo = ref.read(mediaStatsRepositoryProvider);
    var allSources = await repo.getSources();

    if (widget.scope == LibraryScope.local) {
      if (kIsWeb && allSources.isEmpty) {
        final demoConfig = SourceConfig(
          id: 'web_demo_source',
          name: 'Web 演示媒体库',
          type: MediaSourceType.local,
          rootPath: '/demo',
          createdAt: DateTime.now(),
        );
        await repo.upsertSource(demoConfig);
        final source =
            await ref.read(mediaSourceRegistryProvider).getOrCreate(demoConfig);
        final discovered = await source.scanMedia();
        await repo.upsertDiscoveredItems(discovered);
        allSources = await repo.getSources();
      } else if (!kIsWeb && allSources.isEmpty) {
        await ref.read(feedControllerProvider.notifier).scanDefaultLocalMedia();
        allSources = await repo.getSources();
      }
    }

    final scopedSources =
        allSources.where(_matchesScope).toList(growable: false);
    if (_selectedSourceId != null &&
        !scopedSources.any((s) => s.id == _selectedSourceId)) {
      _selectedSourceId = null;
    }

    final availableTags = await repo.getAllTags(
      sourceId: _selectedSourceId,
      sourceType: _scopedSourceType,
    );
    var items = await repo.queryLibrary(
      sourceId: _selectedSourceId,
      sourceType: _scopedSourceType,
      sort: _sort,
      favoritesOnly: _filter == _LibraryFilter.favorites,
      trashedOnly: _filter == _LibraryFilter.trashed,
      dislikedOnly: _filter == _LibraryFilter.disliked,
      excludeDisliked: _filter == _LibraryFilter.all,
      filterTags: _selectedTags.toList(growable: false),
      tagMatchMode: _tagMatchMode,
      searchQuery: _searchQuery,
    );

    if (widget.scope == LibraryScope.network &&
        _filter == _LibraryFilter.cached) {
      final prefs = ref.read(appPreferencesProvider);
      final cachedIds = await ref
          .read(networkVideoCacheProvider)
          .filterCachedIds(
            items.map((e) => e.id),
            maxAge: prefs.networkCacheRetention.maxAge,
          );
      items = items
          .where((e) => cachedIds.contains(e.id))
          .toList(growable: false);
    }

    if (!mounted) return;
    final visibleIds = items.map((e) => e.id).toSet();
    setState(() {
      _sources = scopedSources;
      _availableTags = availableTags;
      _items = items;
      _selectedItemIds.retainAll(visibleIds);
      _loading = false;
    });
  }

  void _toggleSelectionMode() {
    setState(() {
      _selectionMode = !_selectionMode;
      if (!_selectionMode) {
        _selectedItemIds.clear();
      }
    });
  }

  void _enterSelectionWith(MediaItem item) {
    setState(() {
      _selectionMode = true;
      _selectedItemIds.add(item.id);
    });
  }

  void _toggleItemSelection(MediaItem item) {
    setState(() {
      if (_selectedItemIds.contains(item.id)) {
        _selectedItemIds.remove(item.id);
      } else {
        _selectedItemIds.add(item.id);
      }
    });
  }

  void _toggleSelectAllVisible() {
    setState(() {
      if (_allVisibleSelected) {
        _selectedItemIds.clear();
      } else {
        _selectedItemIds
          ..clear()
          ..addAll(_items.map((e) => e.id));
      }
    });
  }

  Future<void> _batchCacheSelected() async {
    final targets = _selectedItems
        .where((e) => e.sourceType == MediaSourceType.smb)
        .toList(growable: false);
    if (targets.isEmpty || _batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      final prefs = ref.read(appPreferencesProvider);
      final cache = ref.read(networkVideoCacheProvider);
      final registry = ref.read(mediaSourceRegistryProvider);
      var cachedCount = 0;
      for (final item in targets) {
        final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
        if (cfg == null) continue;
        final ext = p.extension(item.relativePath);
        await cache.cacheFromStream(
          itemId: item.id,
          title: item.title,
          expectedTotalBytes: item.sizeBytes,
          extensionHint: ext.isEmpty ? '.mp4' : ext,
          triggerSource: CacheTriggerSource.manual,
          openStream: () => registry.openDownloadStream(cfg, item),
          maxAge: prefs.networkCacheRetention.maxAge,
          maxBytes: prefs.networkCacheMaxSize.maxBytes,
        );
        cachedCount++;
      }
      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await _loadData();
      _showSnack('已缓存 $cachedCount 个网络视频到本地');
    } catch (e) {
      _showSnack('缓存失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchClearCachedSelected() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      final cache = ref.read(networkVideoCacheProvider);
      var removed = 0;
      for (final item in targets) {
        if (await cache.removeCachedItem(item.id)) {
          removed++;
        }
      }
      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await _loadData();
      _showSnack('已清除 $removed 个本地缓存');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchRestoreInterested() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      final repo = ref.read(mediaStatsRepositoryProvider);
      for (final item in targets) {
        await repo.setDisliked(itemId: item.id, isDisliked: false);
      }
      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack('已恢复 ${targets.length} 个视频');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  void _showSnack(
    String text, {
    Duration duration = kDefaultFeedbackDuration,
  }) {
    if (!mounted) return;
    showQuickFeedbackSnackBar(
      ScaffoldMessenger.of(context),
      message: text,
      duration: duration,
      maxLines: 2,
    );
  }

  Map<String, List<MediaItem>> _groupBySource(List<MediaItem> items) {
    final grouped = <String, List<MediaItem>>{};
    for (final item in items) {
      grouped.putIfAbsent(item.sourceId, () => []).add(item);
    }
    return grouped;
  }

  Future<void> _batchRestoreTrashed() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;
    setState(() => _batchBusy = true);
    try {
      final repo = ref.read(mediaStatsRepositoryProvider);
      final registry = ref.read(mediaSourceRegistryProvider);
      var restoredCount = 0;
      for (final entry in _groupBySource(targets).entries) {
        final cfg = _sources.where((s) => s.id == entry.key).firstOrNull;
        Map<String, String> restoredMap = {
          for (final item in entry.value) item.id: item.uri,
        };
        if (cfg != null) {
          final src = await registry.getOrCreate(cfg);
          restoredMap = await src.restoreManyFromTrash(entry.value);
        }
        for (final item in entry.value) {
          final nextUri = restoredMap[item.id];
          if (nextUri == null) continue;
          await repo.setTrashed(
            itemId: item.id,
            isTrashed: false,
            trashedUri: nextUri,
          );
          restoredCount++;
        }
      }
      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack('已从待清理箱恢复 $restoredCount 个视频');
    } on MediaTrashCancelledException {
      _showSnack('已取消恢复');
    } catch (e) {
      _showSnack('恢复失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _batchDeleteSelected() async {
    final targets = _selectedItems;
    if (targets.isEmpty || _batchBusy) return;

    final deleteBehavior = ref.read(appPreferencesProvider).deleteBehavior;
    final permanent = _filter == _LibraryFilter.trashed ||
        deleteBehavior == DeleteBehavior.permanentWithConfirm;

    if (permanent) {
      final totalBytes =
          targets.fold<int>(0, (sum, item) => sum + item.sizeBytes);
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认永久删除'),
          content: Text(
            '确定要永久删除选中的 ${targets.length} 个视频（共 ${_formatSize(totalBytes)}）吗？此操作无法撤销。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.onError,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('永久删除'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted) return;
    }

    setState(() => _batchBusy = true);
    try {
      final repo = ref.read(mediaStatsRepositoryProvider);
      final registry = ref.read(mediaSourceRegistryProvider);
      var processed = 0;

      for (final entry in _groupBySource(targets).entries) {
        final cfg = _sources.where((s) => s.id == entry.key).firstOrNull;
        if (permanent) {
          Set<String> removedIds = {for (final item in entry.value) item.id};
          if (cfg != null) {
            final src = await registry.getOrCreate(cfg);
            removedIds = await src.deleteManyPermanently(entry.value);
          }
          for (final id in removedIds) {
            await repo.removeItem(id);
            processed++;
          }
        } else {
          Map<String, String> movedMap = {
            for (final item in entry.value) item.id: item.uri,
          };
          if (cfg != null) {
            final src = await registry.getOrCreate(cfg);
            movedMap = await src.moveManyToTrash(entry.value);
          }
          for (final item in entry.value) {
            final trashedUri = movedMap[item.id];
            if (trashedUri == null) continue;
            await repo.setTrashed(
              itemId: item.id,
              isTrashed: true,
              trashedUri: trashedUri,
            );
            processed++;
          }
        }
      }

      if (mounted) {
        setState(() {
          _selectedItemIds.clear();
          _selectionMode = false;
        });
      }
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack(
        permanent ? '已永久删除 $processed 个视频' : '已移入待清理箱：$processed 个视频',
      );
    } on MediaTrashCancelledException {
      _showSnack('已取消清理');
    } catch (e) {
      _showSnack('操作失败：$e');
    } finally {
      if (mounted) setState(() => _batchBusy = false);
    }
  }

  Future<void> _addSource() async {
    final result = await showDialog<AddSourceResult>(
      context: context,
      builder: (_) => AddSourceDialog(
        defaultType: _scopedSourceType,
        lockType: true,
      ),
    );
    if (result == null) return;

    final repo = ref.read(mediaStatsRepositoryProvider);
    final vault = ref.read(credentialVaultProvider);
    await repo.upsertSource(result.config);
    if (result.password != null && result.password!.isNotEmpty) {
      await vault.saveSourcePassword(result.config.id, result.password!);
    }

    await _scanSource(result.config);
  }

  Future<void> _editSource(SourceConfig config) async {
    final result = await showDialog<AddSourceResult>(
      context: context,
      builder: (_) => AddSourceDialog(initialConfig: config),
    );
    if (result == null) return;

    final repo = ref.read(mediaStatsRepositoryProvider);
    final vault = ref.read(credentialVaultProvider);
    await repo.upsertSource(result.config);
    if (result.password != null) {
      if (result.password!.isEmpty) {
        await vault.deleteSourcePassword(result.config.id);
      } else {
        await vault.saveSourcePassword(result.config.id, result.password!);
      }
    }
    await ref.read(mediaSourceRegistryProvider).remove(result.config.id);
    await _scanSource(result.config);
  }

  Future<void> _deleteSource(SourceConfig config) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除数据源'),
        content: Text(
          '确定要移除数据源「${config.name}」吗？\n'
          '这将清除该源在媒体库中的索引记录，不会删除设备或 NAS 上的原始视频文件。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    final repo = ref.read(mediaStatsRepositoryProvider);
    final vault = ref.read(credentialVaultProvider);
    await ref.read(mediaSourceRegistryProvider).remove(config.id);
    await vault.deleteSourcePassword(config.id);
    await repo.deleteSource(config.id);
    if (_selectedSourceId == config.id) {
      _selectedSourceId = null;
    }
    _setFolderPath('');
    await ref.read(feedControllerProvider.notifier).reloadFromRepository();
    await _loadData();
    _showSnack('已移除数据源「${config.name}」');
  }

  Future<void> _showSourceActions(SourceConfig config) async {
    final tokens = AppThemeTokens.of(context);
    final scheme = Theme.of(context).colorScheme;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: tokens.cardBackground,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: tokens.hairlineSeparator,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          ListTile(
            leading: Icon(
              config.type == MediaSourceType.smb
                  ? Icons.dns_outlined
                  : Icons.folder_outlined,
              color: scheme.primary,
            ),
            title: Text(
              config.name,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              config.type == MediaSourceType.smb
                  ? '${config.host}:${config.port}/${config.shareName}'
                  : config.rootPath,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.edit_outlined),
            title: const Text('修改配置'),
            onTap: () {
              Navigator.of(sheetCtx).pop();
              _editSource(config);
            },
          ),
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: const Text('重新扫描'),
            onTap: () {
              Navigator.of(sheetCtx).pop();
              _scanSource(config);
            },
          ),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: scheme.error),
            title: Text('删除数据源', style: TextStyle(color: scheme.error)),
            onTap: () {
              Navigator.of(sheetCtx).pop();
              _deleteSource(config);
            },
          ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Future<void> _scanSource(SourceConfig config) async {
    setState(() => _loading = true);
    try {
      final source =
          await ref.read(mediaSourceRegistryProvider).getOrCreate(config);
      final discovered = await source.scanMedia();
      await ref
          .read(mediaStatsRepositoryProvider)
          .upsertDiscoveredItems(discovered);
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      _showSnack('扫描完成：在「${config.name}」发现 ${discovered.length} 个视频');
    } catch (e) {
      _showSnack('扫描失败：$e');
    } finally {
      await _loadData();
    }
  }

  Future<void> _openColdCleanupAssistant() async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final cutoff = DateTime.now().subtract(const Duration(days: 90));
    final coldItems = await repo.findColdItems(cutoff: cutoff, maxPlayCount: 0);
    if (!mounted) return;

    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => ColdCleanupSheet(
        coldItems: coldItems,
        onMoveSelectedToTrash: (selected) async {
          final registry = ref.read(mediaSourceRegistryProvider);
          try {
            for (final entry in _groupBySource(selected).entries) {
              final cfg = _sources.where((s) => s.id == entry.key).firstOrNull;
              Map<String, String> movedMap = {
                for (final item in entry.value) item.id: item.uri,
              };
              if (cfg != null) {
                final src = await registry.getOrCreate(cfg);
                movedMap = await src.moveManyToTrash(entry.value);
              }
              for (final item in entry.value) {
                final trashedUri = movedMap[item.id];
                if (trashedUri == null) continue;
                await repo.setTrashed(
                  itemId: item.id,
                  isTrashed: true,
                  trashedUri: trashedUri,
                );
              }
            }
            await ref
                .read(feedControllerProvider.notifier)
                .reloadFromRepository();
            await _loadData();
          } on MediaTrashCancelledException {
            _showSnack('已取消清理');
          } catch (e) {
            _showSnack('清理失败：$e');
          }
        },
        onEmptyAllTrash: _emptyAllTrash,
      ),
    );
  }

  Future<void> _emptyAllTrash() async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final registry = ref.read(mediaSourceRegistryProvider);
    var totalRemoved = 0;
    for (final cfg in _sources) {
      final src = await registry.getOrCreate(cfg);
      totalRemoved += await src.emptyTrash();
    }
    final trashed = await repo.queryLibrary(trashedOnly: true);
    for (final item in trashed) {
      await repo.removeItem(item.id);
    }
    await _loadData();
    _showSnack('已清空 .swipe_trash，共释放 $totalRemoved 个文件');
  }

  Future<void> _restoreTrashedItem(MediaItem item) async {
    final repo = ref.read(mediaStatsRepositoryProvider);
    final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
    try {
      var restoredUri = item.uri;
      if (cfg != null) {
        final src = await ref.read(mediaSourceRegistryProvider).getOrCreate(cfg);
        restoredUri = await src.restoreFromTrash(item);
      }
      await repo.setTrashed(
        itemId: item.id,
        isTrashed: false,
        trashedUri: restoredUri,
      );
      await ref.read(feedControllerProvider.notifier).reloadFromRepository();
      await _loadData();
      _showSnack('已恢复：${item.title}');
    } on MediaTrashCancelledException {
      _showSnack('已取消恢复');
    } catch (e) {
      _showSnack('恢复失败：$e');
    }
  }

  Future<Uri?> _resolveThumbUri(MediaItem item) async {
    final cfg = _sources.where((s) => s.id == item.sourceId).firstOrNull;
    if (cfg == null) return Uri.tryParse(item.uri);
    final src = await ref.read(mediaSourceRegistryProvider).getOrCreate(cfg);
    return src.resolvePlayableUri(item);
  }

  void _openInFeed(int index) {
    _openQueueInFeed(_items, index);
  }

  void _openQueueInFeed(List<MediaItem> queue, int index) {
    if (_filter == _LibraryFilter.trashed || queue.isEmpty) return;
    ref
        .read(feedControllerProvider.notifier)
        .setQueue(queue, initialIndex: index.clamp(0, queue.length - 1));
    ref
        .read(navigationTabProvider.notifier)
        .openFeedFromTab(widget.scope == LibraryScope.local ? 1 : 2);
  }

  void _navigateUpFolder() {
    if (_currentFolderPath.isEmpty) return;
    final parts = _currentFolderPath
        .split('/')
        .where((e) => e.isNotEmpty)
        .toList();
    _setFolderPath(
      parts.length <= 1 ? '' : parts.sublist(0, parts.length - 1).join('/'),
    );
  }

  String _formatSize(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    }
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _sortLabel(LibrarySort sort) {
    switch (sort) {
      case LibrarySort.coldLargeFirst:
        return '冷门大文件';
      case LibrarySort.sizeDesc:
        return '体积最大';
      case LibrarySort.playCountAsc:
        return '浏览最少';
      case LibrarySort.playCountDesc:
        return '浏览最多';
      case LibrarySort.newestAdded:
        return '最近更新';
      case LibrarySort.nameAsc:
        return '名称 A-Z';
      case LibrarySort.lastPlayedDesc:
        return '最近观看';
    }
  }

  int _columnsForWidth(double width) {
    if (width >= ResponsiveLayout.desktopBreakpoint) return 5;
    if (width >= 800) return 4;
    if (width >= ResponsiveLayout.tabletBreakpoint) return 3;
    return 2;
  }

  String _emptyMessage() {
    if (_filter == _LibraryFilter.trashed) {
      return '待清理箱（.swipe_trash）为空';
    }
    if (_filter == _LibraryFilter.disliked) {
      return '暂无「不感兴趣」的视频';
    }
    if (_filter == _LibraryFilter.cached) {
      return '暂无已缓存的网络视频';
    }
    if (_selectedTags.isNotEmpty) {
      return '没有匹配当前标签筛选的视频';
    }
    if (widget.scope == LibraryScope.network) {
      return '暂无网络视频，点击右上角 + 添加 SMB / NAS 共享';
    }
    return '暂无本地视频，点击右上角扫描或添加本地文件夹';
  }

  Future<void> _openTagFilterDropdown(
    BuildContext context,
    AppLocalizations l10n,
    AppThemeTokens tokens,
  ) async {
    final allTags = <String>{..._availableTags, ..._selectedTags}.toList();
    if (allTags.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        var searchQuery = '';
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final scheme = Theme.of(ctx).colorScheme;
            final q = searchQuery.trim().toLowerCase();
            final visibleTags = q.isEmpty
                ? allTags
                : allTags
                    .where((t) => t.toLowerCase().contains(q))
                    .toList(growable: false);

            return ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.65,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: tokens.hairlineSeparator,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
                    child: Row(
                      children: [
                        Icon(
                          Icons.label_outline_rounded,
                          size: 20,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            l10n.tagFilterLabel,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        if (_selectedTags.length >= 2)
                          TextButton(
                            onPressed: () {
                              setModalState(() {
                                _tagMatchMode = _tagMatchMode == TagMatchMode.any
                                    ? TagMatchMode.all
                                    : TagMatchMode.any;
                              });
                              _loadData();
                            },
                            child: Text(
                              _tagMatchMode == TagMatchMode.any
                                  ? l10n.tagMatchAny
                                  : l10n.tagMatchAll,
                            ),
                          ),
                        if (_selectedTags.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              setModalState(() {
                                _selectedTags.clear();
                                _tagMatchMode = TagMatchMode.any;
                              });
                              _loadData();
                            },
                            child: Text(l10n.clearTagFilter),
                          ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          onPressed: () => Navigator.of(sheetCtx).pop(),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                  ),
                  if (allTags.length >= 6)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: TextField(
                        onChanged: (v) => setModalState(() => searchQuery = v),
                        decoration: InputDecoration(
                          hintText: l10n.searchLibraryHint,
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        ),
                      ),
                    ),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
                      itemCount: visibleTags.length,
                      separatorBuilder: (_, _) => const Divider(indent: 16),
                      itemBuilder: (_, idx) {
                        final tag = visibleTags[idx];
                        final checked = _selectedTags.contains(tag);
                        return CheckboxListTile(
                          value: checked,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.trailing,
                          title: Text('#$tag'),
                          onChanged: (_) {
                            setModalState(() {
                              if (checked) {
                                _selectedTags.remove(tag);
                              } else {
                                _selectedTags.add(tag);
                              }
                            });
                            _loadData();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildTagFilterRow(
    BuildContext context,
    AppLocalizations l10n,
    AppThemeTokens tokens,
  ) {
    final accent = Theme.of(context).colorScheme.primary;
    final selectedSorted = _selectedTags.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final unselected = _availableTags
        .where((t) => !_selectedTags.contains(t))
        .toList(growable: false);
    final orderedTags = [...selectedSorted, ...unselected];

    return SizedBox(
      key: const Key('library_tag_filter_row'),
      height: 38,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
        child: Row(
          children: [
            InkWell(
              key: const Key('library_tag_filter_button'),
              borderRadius: BorderRadius.circular(14),
              onTap: () => _openTagFilterDropdown(context, l10n, tokens),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: _selectedTags.isNotEmpty
                      ? accent.withValues(alpha: 0.18)
                      : tokens.secondaryFill.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.label_outline_rounded,
                      size: 14,
                      color:
                          _selectedTags.isNotEmpty ? accent : tokens.mutedText,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      _selectedTags.isEmpty
                          ? l10n.tagFilterLabel
                          : '${l10n.tagFilterLabel}(${_selectedTags.length})',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: _selectedTags.isNotEmpty
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: _selectedTags.isNotEmpty
                            ? accent
                            : tokens.mutedText,
                      ),
                    ),
                    Icon(
                      Icons.arrow_drop_down_rounded,
                      size: 16,
                      color:
                          _selectedTags.isNotEmpty ? accent : tokens.mutedText,
                    ),
                  ],
                ),
              ),
            ),
            if (_selectedTags.isNotEmpty) ...[
              const SizedBox(width: 4),
              Tooltip(
                message: l10n.clearTagFilter,
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () {
                    _selectedTags.clear();
                    _tagMatchMode = TagMatchMode.any;
                    _loadData();
                  },
                  child: Container(
                    padding: const EdgeInsets.all(5),
                    decoration: BoxDecoration(
                      color: tokens.secondaryFill.withValues(alpha: 0.72),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.close_rounded,
                      size: 14,
                      color: tokens.mutedText,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 6),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    if (_selectedTags.length >= 2) ...[
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () {
                          _tagMatchMode = _tagMatchMode == TagMatchMode.any
                              ? TagMatchMode.all
                              : TagMatchMode.any;
                          _loadData();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _tagMatchMode == TagMatchMode.any
                                ? l10n.tagMatchAny
                                : l10n.tagMatchAll,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                    for (var i = 0; i < orderedTags.length; i++) ...[
                      if (i > 0) const SizedBox(width: 6),
                      _FilterPill(
                        label: '#${orderedTags[i]}',
                        selected: _selectedTags.contains(orderedTags[i]),
                        onTap: () {
                          final tag = orderedTags[i];
                          if (_selectedTags.contains(tag)) {
                            _selectedTags.remove(tag);
                          } else {
                            _selectedTags.add(tag);
                          }
                          _loadData();
                        },
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBatchActionBar(
    BuildContext context,
    AppLocalizations l10n,
    AppThemeTokens tokens,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final selectedCount = _selectedItems.length;
    final totalBytes = _selectedTotalBytes;
    final hasSelection = selectedCount > 0 && !_batchBusy;

    return Container(
      decoration: BoxDecoration(
        color: tokens.cardBackground,
        border: Border(
          top: BorderSide(color: tokens.hairlineSeparator, width: 0.6),
        ),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  TextButton.icon(
                    onPressed:
                        _items.isEmpty || _batchBusy ? null : _toggleSelectAllVisible,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: Icon(
                      _allVisibleSelected
                          ? Icons.deselect_rounded
                          : Icons.select_all_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _allVisibleSelected ? l10n.deselectAll : l10n.selectAll,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '$selectedCount / ${_items.length} · ${_formatSize(totalBytes)}',
                      textAlign: TextAlign.end,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens.mutedText,
                            fontWeight: FontWeight.w500,
                          ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  if (_filter == _LibraryFilter.disliked) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: hasSelection ? _batchRestoreInterested : null,
                        icon: const Icon(Icons.thumb_up_alt_outlined, size: 17),
                        label: Text(
                          l10n.restoreInterested,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else if (_filter == _LibraryFilter.trashed) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: hasSelection ? _batchRestoreTrashed : null,
                        icon: const Icon(Icons.restore_rounded, size: 17),
                        label: const Text(
                          '恢复',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else if (widget.scope == LibraryScope.network &&
                      _filter == _LibraryFilter.cached) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('library_batch_clear_cache_button'),
                        onPressed:
                            hasSelection ? _batchClearCachedSelected : null,
                        icon: const Icon(
                          Icons.cleaning_services_outlined,
                          size: 17,
                        ),
                        label: const Text(
                          '清除缓存',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ] else if (widget.scope == LibraryScope.network) ...[
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const Key('library_batch_cache_button'),
                        onPressed: hasSelection ? _batchCacheSelected : null,
                        icon: const Icon(
                          Icons.cloud_download_outlined,
                          size: 17,
                        ),
                        label: const Text(
                          '缓存选中',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.error,
                        foregroundColor: scheme.onError,
                      ),
                      onPressed: hasSelection ? _batchDeleteSelected : null,
                      icon: Icon(
                        _filter == _LibraryFilter.trashed
                            ? Icons.delete_forever_rounded
                            : Icons.delete_outline_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _batchBusy
                            ? '...'
                            : '${l10n.deleteSelected}${selectedCount > 0 ? ' ($selectedCount)' : ''}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final tokens = AppThemeTokens.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final hasTagsBar = _availableTags.isNotEmpty || _selectedTags.isNotEmpty;
    final bottomHeight = 44.0 +
        (_sources.isNotEmpty ? 38.0 : 0.0) +
        (hasTagsBar ? 38.0 : 0.0);

    final isFolderMode = _browseMode == _BrowseMode.folder;
    final slice = isFolderMode
        ? buildDirectorySlice(_items, _currentFolderPath)
        : null;

    return PopScope(
      canPop: !isFolderMode || _currentFolderPath.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _navigateUpFolder();
        }
      },
      child: Scaffold(
      bottomNavigationBar:
          _selectionMode ? _buildBatchActionBar(context, l10n, tokens) : null,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final cols = _columnsForWidth(constraints.maxWidth);
          return CustomScrollView(
            slivers: [
              SliverAppBar(
                floating: true,
                snap: true,
                pinned: false,
                automaticallyImplyLeading: false,
                titleSpacing: 16,
                title: _searchExpanded
                    ? TextField(
                        controller: _searchCtrl,
                        autofocus: true,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: l10n.searchLibraryHint,
                          border: InputBorder.none,
                          suffixIcon: IconButton(
                            icon: const Icon(Icons.close, size: 20),
                            onPressed: () {
                              _searchCtrl.clear();
                              _searchQuery = '';
                              _searchExpanded = false;
                              _loadData();
                            },
                          ),
                        ),
                        onChanged: (v) {
                          _searchQuery = v;
                          _loadData();
                        },
                      )
                    : null,
                actions: [
                  if (!_searchExpanded)
                    IconButton(
                      tooltip: '搜索',
                      onPressed: () => setState(() => _searchExpanded = true),
                      icon: const Icon(Icons.search),
                    ),
                  IconButton(
                    key: const Key('library_browse_mode_toggle'),
                    tooltip: isFolderMode ? '切换为瀑布流视图' : '切换为文件夹视图',
                    onPressed: () {
                      setState(() {
                        _browseMode = isFolderMode
                            ? _BrowseMode.waterfall
                            : _BrowseMode.folder;
                      });
                    },
                    icon: Icon(
                      isFolderMode
                          ? Icons.grid_view_rounded
                          : Icons.folder_copy_outlined,
                    ),
                  ),
                  IconButton(
                    tooltip:
                        _selectionMode ? l10n.exitBatchSelect : l10n.batchSelect,
                    onPressed: _toggleSelectionMode,
                    icon: Icon(
                      _selectionMode
                          ? Icons.close_rounded
                          : Icons.checklist_rounded,
                    ),
                  ),
                  if (widget.scope == LibraryScope.network)
                    ValueListenableBuilder<List<NetworkCacheTaskInfo>>(
                      valueListenable:
                          ref.read(networkVideoCacheProvider).tasksNotifier,
                      builder: (ctx, tasks, _) {
                        final activeCount =
                            tasks.where((t) => t.isActive).length;
                        return IconButton(
                          key: const Key('library_cache_tasks_button'),
                          tooltip: '缓存任务与进度',
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const CacheTasksPage(),
                            ),
                          ),
                          icon: Badge(
                            isLabelVisible: activeCount > 0,
                            label: Text('$activeCount'),
                            child: Icon(
                              activeCount > 0
                                  ? Icons.downloading_rounded
                                  : Icons.cloud_download_outlined,
                            ),
                          ),
                        );
                      },
                    ),
                  if (widget.scope == LibraryScope.local)
                    IconButton(
                      tooltip: '扫描本机全部视频',
                      onPressed: () async {
                        final count = await ref
                            .read(feedControllerProvider.notifier)
                            .scanDefaultLocalMedia(force: true);
                        await ref
                            .read(feedControllerProvider.notifier)
                            .reloadFromRepository();
                        await _loadData();
                        _showSnack('本机媒体库扫描完成：发现 $count 个视频');
                      },
                      icon: const Icon(Icons.perm_media_outlined),
                    ),
                  IconButton(
                    tooltip: '硬盘瘦身助手',
                    onPressed: _openColdCleanupAssistant,
                    icon: const Icon(Icons.cleaning_services_outlined),
                  ),
                  IconButton(
                    tooltip: widget.scope == LibraryScope.network
                        ? '添加网络资源'
                        : '添加本地目录',
                    onPressed: _addSource,
                    icon: Icon(
                      widget.scope == LibraryScope.network
                          ? Icons.add_to_queue_outlined
                          : Icons.create_new_folder_outlined,
                    ),
                  ),
                ],
                bottom: PreferredSize(
                  preferredSize: Size.fromHeight(bottomHeight),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_sources.isNotEmpty)
                        SizedBox(
                          height: 38,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: ChoiceChip(
                                  visualDensity: VisualDensity.compact,
                                  side: BorderSide.none,
                                  shape: const StadiumBorder(),
                                  backgroundColor: tokens.secondaryFill,
                                  selectedColor: accent.withValues(alpha: 0.2),
                                  showCheckmark: false,
                                  label: Text(l10n.allSources),
                                  selected: _selectedSourceId == null,
                                  onSelected: (_) {
                                    _selectedSourceId = null;
                                    _setFolderPath('');
                                    _loadData();
                                  },
                                ),
                              ),
                              for (final s in _sources)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: GestureDetector(
                                    onLongPress: () => _showSourceActions(s),
                                    child: InputChip(
                                      visualDensity: VisualDensity.compact,
                                      side: BorderSide.none,
                                      shape: const StadiumBorder(),
                                      backgroundColor: tokens.secondaryFill,
                                      selectedColor:
                                          accent.withValues(alpha: 0.2),
                                      showCheckmark: false,
                                      avatar: Icon(
                                        s.type == MediaSourceType.smb
                                            ? Icons.dns_outlined
                                            : Icons.folder_outlined,
                                        size: 15,
                                      ),
                                      label: Text(s.name),
                                      selected: _selectedSourceId == s.id,
                                      onSelected: (_) {
                                        _selectedSourceId = s.id;
                                        _setFolderPath('');
                                        _loadData();
                                      },
                                      onDeleted: () => _showSourceActions(s),
                                      deleteIcon: const Icon(
                                        Icons.more_horiz_rounded,
                                        size: 15,
                                      ),
                                      deleteButtonTooltipMessage: '管理数据源',
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      SizedBox(
                        key: const Key('library_status_filter_row'),
                        height: 44,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(12, 4, 8, 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    children: [
                                      _FilterPill(
                                        label: l10n.filterAll,
                                        selected: _filter == _LibraryFilter.all,
                                        onTap: () {
                                          _filter = _LibraryFilter.all;
                                          _loadData();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      _FilterPill(
                                        label: l10n.filterFavorites,
                                        selected:
                                            _filter == _LibraryFilter.favorites,
                                        onTap: () {
                                          _filter = _LibraryFilter.favorites;
                                          _loadData();
                                        },
                                      ),
                                      if (widget.scope ==
                                          LibraryScope.network) ...[
                                        const SizedBox(width: 6),
                                        _FilterPill(
                                          label: '已缓存',
                                          selected:
                                              _filter == _LibraryFilter.cached,
                                          onTap: () {
                                            _filter = _LibraryFilter.cached;
                                            _loadData();
                                          },
                                        ),
                                      ],
                                      const SizedBox(width: 6),
                                      _FilterPill(
                                        label: l10n.filterDisliked,
                                        selected:
                                            _filter == _LibraryFilter.disliked,
                                        onTap: () {
                                          _filter = _LibraryFilter.disliked;
                                          _loadData();
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      _FilterPill(
                                        label: l10n.filterTrash,
                                        selected:
                                            _filter == _LibraryFilter.trashed,
                                        onTap: () {
                                          _filter = _LibraryFilter.trashed;
                                          _loadData();
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              PopupMenuButton<LibrarySort>(
                                tooltip: '排序方式',
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                color: tokens.cardBackground,
                                initialValue: _sort,
                                onSelected: (val) {
                                  _sort = val;
                                  _loadData();
                                },
                                itemBuilder: (_) => const [
                                  PopupMenuItem(
                                    value: LibrarySort.coldLargeFirst,
                                    child: Text('冷门大文件优先'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.sizeDesc,
                                    child: Text('体积从大到小'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.playCountAsc,
                                    child: Text('播放次数从少到多'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.playCountDesc,
                                    child: Text('最常看优先'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.newestAdded,
                                    child: Text('最近更新'),
                                  ),
                                  PopupMenuItem(
                                    value: LibrarySort.nameAsc,
                                    child: Text('按名称 A-Z'),
                                  ),
                                ],
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.sort, size: 17),
                                      const SizedBox(width: 4),
                                      Text(
                                        _sortLabel(_sort),
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelMedium,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (hasTagsBar) _buildTagFilterRow(context, l10n, tokens),
                    ],
                  ),
                ),
              ),
              if (_loading)
                const SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_items.isEmpty)
                SliverFillRemaining(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            widget.scope == LibraryScope.network
                                ? Icons.cloud_off_outlined
                                : Icons.video_library_outlined,
                            size: 52,
                            color: tokens.mutedText,
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _emptyMessage(),
                            textAlign: TextAlign.center,
                          ),
                          if (widget.scope == LibraryScope.network &&
                              _sources.isEmpty) ...[
                            const SizedBox(height: 16),
                            FilledButton.icon(
                              onPressed: _addSource,
                              icon: const Icon(Icons.add_rounded),
                              label: const Text('添加 SMB / NAS 网络源'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                )
              else if (isFolderMode && slice != null) ...[
                if (_currentFolderPath.isNotEmpty)
                  SliverToBoxAdapter(
                    child: FolderBreadcrumbBar(
                      rootLabel: widget.scope == LibraryScope.local
                          ? l10n.localLibraryTitle
                          : l10n.networkLibraryTitle,
                      currentPath: _currentFolderPath,
                      onNavigate: _setFolderPath,
                    ),
                  ),
                if (slice.folders.isEmpty && slice.directFiles.isEmpty)
                  SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const IosFolderIcon(size: 54),
                          const SizedBox(height: 12),
                          const Text('当前文件夹暂无视频'),
                          if (_currentFolderPath.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () => _setFolderPath(''),
                              icon: const Icon(Icons.home_outlined, size: 18),
                              label: const Text('返回根目录'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  )
                else ...[
                  if (slice.folders.isNotEmpty)
                    SliverList.separated(
                      itemCount: slice.folders.length,
                      separatorBuilder: (_, _) => Divider(
                        height: 1,
                        indent: 72,
                        color: tokens.hairlineSeparator.withValues(alpha: 0.45),
                      ),
                      itemBuilder: (context, index) {
                        final folder = slice.folders[index];
                        return FolderListTile(
                          key: ValueKey('folder_${folder.path}'),
                          folder: folder,
                          sizeText: _formatSize(folder.totalBytes),
                          onOpen: () => _setFolderPath(folder.path),
                          onPlayAll: () =>
                              _openQueueInFeed(folder.recursiveItems, 0),
                          onBatchSelect: () {
                            setState(() {
                              _selectionMode = true;
                              _selectedItemIds
                                ..clear()
                                ..addAll(
                                  folder.recursiveItems.map((e) => e.id),
                                );
                            });
                          },
                        );
                      },
                    ),
                  if (slice.directFiles.isNotEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
                      sliver: SliverGrid(
                        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: cols,
                          crossAxisSpacing: 10,
                          mainAxisSpacing: 10,
                          childAspectRatio: 0.72,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final item = slice.directFiles[index];
                            final isSelected =
                                _selectedItemIds.contains(item.id);
                            return _MediaCard(
                              key: ValueKey(item.id),
                              item: item,
                              formattedSize: _formatSize(item.sizeBytes),
                              resolveUri: () => _resolveThumbUri(item),
                              selectionMode: _selectionMode,
                              selected: isSelected,
                              onTap: _selectionMode
                                  ? () => _toggleItemSelection(item)
                                  : () => _openQueueInFeed(
                                        slice.directFiles,
                                        index,
                                      ),
                              onLongPress: () => _selectionMode
                                  ? _toggleItemSelection(item)
                                  : _enterSelectionWith(item),
                              onRestore: item.isTrashed && !_selectionMode
                                  ? () => _restoreTrashedItem(item)
                                  : null,
                            );
                          },
                          childCount: slice.directFiles.length,
                        ),
                      ),
                    ),
                ],
              ] else
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
                  sliver: SliverGrid(
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                      childAspectRatio: 0.72,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final item = _items[index];
                        final isSelected = _selectedItemIds.contains(item.id);
                        return _MediaCard(
                          key: ValueKey(item.id),
                          item: item,
                          formattedSize: _formatSize(item.sizeBytes),
                          resolveUri: () => _resolveThumbUri(item),
                          selectionMode: _selectionMode,
                          selected: isSelected,
                          onTap: _selectionMode
                              ? () => _toggleItemSelection(item)
                              : () => _openInFeed(index),
                          onLongPress: () => _selectionMode
                              ? _toggleItemSelection(item)
                              : _enterSelectionWith(item),
                          onRestore: item.isTrashed && !_selectionMode
                              ? () => _restoreTrashedItem(item)
                              : null,
                        );
                      },
                      childCount: _items.length,
                    ),
                  ),
                ),
            ],
          );
        },
      ),
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tokens = AppThemeTokens.of(context);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary.withValues(alpha: 0.18)
              : tokens.secondaryFill.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
            color: selected ? scheme.primary : tokens.mutedText,
          ),
        ),
      ),
    );
  }
}

class _MediaCard extends ConsumerStatefulWidget {
  const _MediaCard({
    super.key,
    required this.item,
    required this.formattedSize,
    required this.resolveUri,
    required this.onTap,
    this.onLongPress,
    this.selectionMode = false,
    this.selected = false,
    this.onRestore,
  });

  final MediaItem item;
  final String formattedSize;
  final Future<Uri?> Function() resolveUri;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onRestore;

  @override
  ConsumerState<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends ConsumerState<_MediaCard> {
  late final ThumbnailService _thumbnailService;
  String? _thumbPath;

  @override
  void initState() {
    super.initState();
    _thumbnailService = ref.read(thumbnailServiceProvider);
    _loadThumbnail();
  }

  @override
  void didUpdateWidget(covariant _MediaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id) {
      _thumbPath = null;
      _loadThumbnail();
    }
  }

  @override
  void dispose() {
    _thumbnailService.cancelPending(widget.item.id);
    super.dispose();
  }

  Future<void> _loadThumbnail() async {
    final cached = await _thumbnailService.getCachedPath(widget.item.id);
    if (cached != null) {
      if (mounted) setState(() => _thumbPath = cached);
      return;
    }
    final generated = await _thumbnailService.requestThumbnail(
      widget.item,
      (_) => widget.resolveUri(),
    );
    if (generated != null && mounted) {
      setState(() => _thumbPath = generated);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isCold = widget.item.playCount == 0;
    final visibleTags = widget.item.tags.take(2).toList(growable: false);

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: widget.selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
              side: BorderSide(color: scheme.primary, width: 2),
            )
          : null,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (_thumbPath != null)
                    buildLocalThumbnailImage(_thumbPath!, fit: BoxFit.cover)
                  else
                    PosterPlaceholderCover(item: widget.item),
                  if (widget.selected)
                    ColoredBox(
                      color: scheme.primary.withValues(alpha: 0.18),
                    ),
                    Positioned(
                      top: 6,
                      left: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isCold
                              ? Colors.orange.withValues(alpha: 0.85)
                              : Colors.black54,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '👁 ${widget.item.playCount} 次',
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    if (widget.item.isFavorite)
                      Positioned(
                        top: 6,
                        right: widget.selectionMode ? 34 : 6,
                        child: const Icon(
                          Icons.favorite,
                          size: 18,
                          color: Colors.pinkAccent,
                        ),
                      ),
                    if (widget.selectionMode)
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          decoration: BoxDecoration(
                            color: widget.selected
                                ? Colors.white
                                : Colors.black45,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            widget.selected
                                ? Icons.check_circle_rounded
                                : Icons.radio_button_unchecked_rounded,
                            size: 22,
                            color: widget.selected
                                ? scheme.primary
                                : Colors.white,
                          ),
                        ),
                      ),
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          widget.formattedSize,
                          style: const TextStyle(
                            fontSize: 10,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (visibleTags.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        for (var i = 0; i < visibleTags.length; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.primary.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '#${visibleTags[i]}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                  if (widget.onRestore != null) ...[
                    const SizedBox(height: 4),
                    TextButton.icon(
                      onPressed: widget.onRestore,
                      icon: const Icon(Icons.restore, size: 16),
                      label: const Text('恢复'),
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

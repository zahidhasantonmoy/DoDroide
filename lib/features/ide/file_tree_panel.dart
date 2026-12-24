import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/cadence_theme.dart';
import '../../core/theme/cadence_typography.dart';
import '../storage/storage_models.dart';
import 'ide_controller.dart';

class FileTreePanel extends ConsumerStatefulWidget {
  const FileTreePanel({super.key, this.onFileOpened});

  final VoidCallback? onFileOpened;

  @override
  ConsumerState<FileTreePanel> createState() => _FileTreePanelState();
}

class _FileTreePanelState extends ConsumerState<FileTreePanel> {
  bool _showSearch = false;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.cadence;
    final stateAsync = ref.watch(ideControllerProvider);

    return stateAsync.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (err, _) => Center(child: Text(err.toString())),
      data: (state) {
        final flatRows = <_TreeRow>[];
        _flatten(state, '', 0, flatRows);

        return Container(
          color: c.surfaceContainerLow,
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: c.outlineVariant)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _showSearch ? 'Search Files' : 'Project Files',
                        style: CadenceTypography.titleSm.copyWith(
                          color: c.onSurface,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Search project',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      onPressed: () =>
                          setState(() => _showSearch = !_showSearch),
                      icon: Icon(
                        _showSearch ? Icons.folder_outlined : Icons.search,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    IconButton(
                      tooltip: 'New file',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      onPressed: () => _promptNew(context, isFolder: false),
                      icon: Icon(
                        Icons.note_add_outlined,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    IconButton(
                      tooltip: 'New folder',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      onPressed: () => _promptNew(context, isFolder: true),
                      icon: Icon(
                        Icons.create_new_folder_outlined,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                    IconButton(
                      tooltip: 'Refresh',
                      constraints: const BoxConstraints(
                        minWidth: 36,
                        minHeight: 36,
                      ),
                      onPressed: () => ref
                          .read(ideControllerProvider.notifier)
                          .refreshTree(),
                      icon: Icon(
                        Icons.refresh,
                        size: 18,
                        color: c.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              if (_showSearch) ...[
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: TextField(
                    controller: _searchCtrl,
                    onSubmitted: (q) => ref
                        .read(ideControllerProvider.notifier)
                        .searchProject(q),
                    decoration: const InputDecoration(
                      hintText: 'Search in files…',
                      isDense: true,
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: state.searchResults.length,
                    itemBuilder: (context, idx) {
                      final m = state.searchResults[idx];
                      return ListTile(
                        dense: true,
                        title: Text(
                          '${m.relativePath}:${m.lineNumber}',
                          style: CadenceTypography.monoSm.copyWith(
                            color: c.primary,
                          ),
                        ),
                        subtitle: Text(
                          m.preview,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: CadenceTypography.monoSm.copyWith(
                            color: c.onSurfaceVariant,
                          ),
                        ),
                        onTap: () {
                          ref
                              .read(ideControllerProvider.notifier)
                              .openFile(m.relativePath);
                          widget.onFileOpened?.call();
                        },
                      );
                    },
                  ),
                ),
              ] else
                Expanded(
                  child: flatRows.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Text(
                              state.projectRoot.isEmpty
                                  ? 'Select a project first.'
                                  : 'Empty folder.',
                              style: CadenceTypography.bodySm.copyWith(
                                color: c.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView.builder(
                          itemCount: flatRows.length,
                          itemBuilder: (context, idx) {
                            final row = flatRows[idx];
                            final isActive =
                                !row.entry.isDirectory &&
                                row.relativePath == state.activeTabPath;
                            return InkWell(
                              onTap: () {
                                if (row.entry.isDirectory) {
                                  ref
                                      .read(ideControllerProvider.notifier)
                                      .toggleDirectory(row.relativePath);
                                } else {
                                  ref
                                      .read(ideControllerProvider.notifier)
                                      .openFile(
                                        row.relativePath,
                                        sizeBytes: row.entry.sizeBytes,
                                      );
                                  widget.onFileOpened?.call();
                                }
                              },
                              child: Container(
                                height: 38,
                                padding: EdgeInsets.only(
                                  left: 10.0 + (row.depth * 14.0),
                                  right: 8,
                                ),
                                color: isActive
                                    ? c.primaryContainer
                                    : Colors.transparent,
                                child: Row(
                                  children: [
                                    Icon(
                                      row.entry.isDirectory
                                          ? (row.expanded
                                                ? Icons.folder_open
                                                : Icons.folder_outlined)
                                          : Icons.insert_drive_file_outlined,
                                      size: 16,
                                      color: row.entry.isDirectory
                                          ? c.primary
                                          : c.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        row.entry.name,
                                        style: CadenceTypography.monoSm
                                            .copyWith(
                                              color: isActive
                                                  ? c.onPrimaryContainer
                                                  : c.onSurface,
                                            ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _flatten(IdeState state, String relDir, int depth, List<_TreeRow> out) {
    final entries = state.dirCache[relDir] ?? const [];
    for (final e in entries) {
      final rel = relDir.isEmpty ? e.name : '$relDir/${e.name}';
      final expanded = state.expandedDirs.contains(rel);
      out.add(
        _TreeRow(entry: e, relativePath: rel, depth: depth, expanded: expanded),
      );
      if (e.isDirectory && expanded) {
        _flatten(state, rel, depth + 1, out);
      }
    }
  }

  void _promptNew(BuildContext context, {required bool isFolder}) {
    final ctrl = TextEditingController();
    final ideNotifier = ref.read(ideControllerProvider.notifier);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isFolder ? 'New folder' : 'New file'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: isFolder ? 'src/utils' : 'src/main.dart',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              final name = ctrl.text.trim();
              Navigator.of(ctx).pop();
              if (name.isEmpty) return;
              if (isFolder) {
                ideNotifier.createFolder(name);
              } else {
                ideNotifier.createFile(name);
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    ).whenComplete(ctrl.dispose);
  }
}

class _TreeRow {
  const _TreeRow({
    required this.entry,
    required this.relativePath,
    required this.depth,
    required this.expanded,
  });

  final StorageEntry entry;
  final String relativePath;
  final int depth;
  final bool expanded;
}

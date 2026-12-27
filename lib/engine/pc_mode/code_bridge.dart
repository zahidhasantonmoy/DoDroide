import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../../core/security/secret_guard.dart';
import '../../features/ide/diff_engine.dart';

/// Exposes the active project's file tree, safe file reads, unified diff preview
/// before Save, writes through the phone, and file uploads (§3 Code).
class CodeBridge {
  CodeBridge({
    required this.resolveProjectRoot,
    SecretGuard? secretGuard,
    this.onAskAgentAboutFile,
  }) : _secretGuard =
           secretGuard ??
           SecretGuard(
             blockedPaths: const [
               '.env',
               '**/.env*',
               '**/secrets/**',
               '**/*.pem',
               '**/id_rsa',
             ],
           );

  final String? Function() resolveProjectRoot;
  final SecretGuard _secretGuard;
  final Future<void> Function(String relPath, String snippet)?
  onAskAgentAboutFile;

  String _safeResolve(String relativePath) {
    final root = resolveProjectRoot();
    if (root == null || root.isEmpty) {
      throw StateError('No active project open on the phone.');
    }
    final normalizedRoot = p.normalize(p.absolute(root));
    final cleanRel = relativePath.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final full = p.normalize(p.join(normalizedRoot, cleanRel));
    if (full != normalizedRoot && !p.isWithin(normalizedRoot, full)) {
      throw StateError('Path traversal rejected: $relativePath');
    }
    return full;
  }

  bool _isBlockedSecretPath(String relativePath) {
    final clean = relativePath.replaceAll('\\', '/');
    return _secretGuard.isPathBlocked(clean);
  }

  /// Lists files/directories inside the active project (excluding blocked secrets).
  Future<List<Map<String, dynamic>>> listTree({String dir = ''}) async {
    final fullDir = _safeResolve(dir);
    final directory = Directory(fullDir);
    if (!await directory.exists()) return const [];
    final root = p.normalize(p.absolute(resolveProjectRoot()!));
    final items = <Map<String, dynamic>>[];
    await for (final entity in directory.list(followLinks: false)) {
      final rel = p.relative(entity.path, from: root).replaceAll('\\', '/');
      final base = p.basename(entity.path);
      if (base == '.git' || base == 'node_modules' || base == 'build') continue;
      if (_isBlockedSecretPath(rel)) continue;
      final isDir = entity is Directory;
      items.add({
        'name': base,
        'path': rel,
        'isDir': isDir,
        if (!isDir) 'size': (await entity.stat()).size,
      });
    }
    items.sort((a, b) {
      final da = a['isDir'] == true ? 0 : 1;
      final db = b['isDir'] == true ? 0 : 1;
      if (da != db) return da.compareTo(db);
      return (a['name'] as String).compareTo(b['name'] as String);
    });
    return items;
  }

  /// Reads a file from the active project unless blocked by [SecretGuard].
  Future<Map<String, dynamic>> readFile(String relativePath) async {
    if (_isBlockedSecretPath(relativePath)) {
      throw StateError('Blocked secret path: $relativePath');
    }
    final full = _safeResolve(relativePath);
    final file = File(full);
    if (!await file.exists()) {
      throw StateError('File not found: $relativePath');
    }
    final content = await file.readAsString();
    return {
      'path': relativePath,
      'name': p.basename(relativePath),
      'content': content,
      'size': content.length,
    };
  }

  /// Builds a unified diff preview before saving browser edits to the phone.
  Future<Map<String, dynamic>> previewDiff(
    String relativePath,
    String newContent,
  ) async {
    if (_isBlockedSecretPath(relativePath)) {
      throw StateError('Blocked secret path: $relativePath');
    }
    final full = _safeResolve(relativePath);
    final file = File(full);
    final oldContent = await file.exists() ? await file.readAsString() : '';
    final diff = DiffEngine.compute(
      relativePath: relativePath,
      originalContent: oldContent,
      modifiedContent: newContent,
    );
    final lines = <String>[];
    for (final hunk in diff.hunks) {
      lines.add(hunk.header);
      for (final l in hunk.lines) {
        final prefix = switch (l.kind) {
          DiffLineKind.added => '+',
          DiffLineKind.removed => '-',
          DiffLineKind.context => ' ',
        };
        lines.add('$prefix${l.text}');
      }
    }
    return {
      'path': relativePath,
      'hasChanges': oldContent != newContent,
      'addedLines': diff.addedCount,
      'removedLines': diff.removedCount,
      'unified': lines.join('\n'),
    };
  }

  /// Saves edits through the phone storage path (blocked secret paths rejected).
  Future<Map<String, dynamic>> saveFile(
    String relativePath,
    String content,
  ) async {
    if (_isBlockedSecretPath(relativePath)) {
      throw StateError('Blocked secret path: $relativePath');
    }
    final full = _safeResolve(relativePath);
    final file = File(full);
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
    return {'ok': true, 'path': relativePath, 'size': content.length};
  }

  /// Uploads a file (base64 encoded) into the active project via drag-and-drop.
  Future<Map<String, dynamic>> uploadFile({
    required String relativePath,
    required String base64Bytes,
  }) async {
    if (_isBlockedSecretPath(relativePath)) {
      throw StateError('Blocked secret path: $relativePath');
    }
    final full = _safeResolve(relativePath);
    final bytes = base64Decode(base64Bytes);
    final file = File(full);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
    return {'ok': true, 'path': relativePath, 'bytes': bytes.length};
  }

  Future<void> askAgentAboutFile(String relativePath) async {
    final data = await readFile(relativePath);
    final content = data['content'] as String;
    final snippet = content.length > 2000
        ? '${content.substring(0, 2000)}\n…(truncated)'
        : content;
    await onAskAgentAboutFile?.call(relativePath, snippet);
  }
}

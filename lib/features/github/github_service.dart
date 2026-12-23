import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import '../../engine/llm_router.dart';
import '../storage/storage_backend.dart';
import 'github_models.dart';

/// Pure-Dart GitHub REST API v3 sync engine (Git Data API).
/// Works identically for Fast Mode and Android SAF external projects without needing libgit.so.
class GitHubService {
  GitHubService({http.Client? client}) : _http = client ?? http.Client();

  final http.Client _http;
  static const String _apiBase = 'https://api.github.com';
  static const String stateFileName = '.codingagent/git_state.json';
  static const Set<String> _ignoredNames = {
    '.git',
    '.codingagent',
    '.dart_tool',
    'build',
    'node_modules',
    '.gradle',
  };

  Map<String, String> _headers(String token) => {
    'Authorization': 'Bearer $token',
    'Accept': 'application/vnd.github+json',
    'X-GitHub-Api-Version': '2022-11-28',
    'Content-Type': 'application/json',
  };

  Future<String> verifyToken(String token) async {
    final resp = await _http
        .get(Uri.parse('$_apiBase/user'), headers: _headers(token))
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw StateError('GitHub auth failed (HTTP ${resp.statusCode}).');
    }
    final map = jsonDecode(resp.body) as Map<String, dynamic>;
    return (map['login'] as String?) ?? '';
  }

  Future<List<GitHubRepo>> listRepos(String token) async {
    final resp = await _http
        .get(
          Uri.parse('$_apiBase/user/repos?sort=updated&per_page=50'),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw StateError(
        'Failed to list repositories (HTTP ${resp.statusCode}).',
      );
    }
    final list = jsonDecode(resp.body) as List<dynamic>;
    return list
        .whereType<Map>()
        .map((e) => GitHubRepo.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<List<String>> listBranches(
    String token,
    String owner,
    String repo,
  ) async {
    final resp = await _http
        .get(
          Uri.parse('$_apiBase/repos/$owner/$repo/branches?per_page=50'),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode != 200) {
      throw StateError('Failed to list branches (HTTP ${resp.statusCode}).');
    }
    final list = jsonDecode(resp.body) as List<dynamic>;
    return list
        .whereType<Map>()
        .map((e) => (e['name'] as String?) ?? '')
        .where((s) => s.isNotEmpty)
        .toList();
  }

  Future<List<GitHubCommit>> listCommits(
    String token,
    String owner,
    String repo,
    String branch,
  ) async {
    final resp = await _http
        .get(
          Uri.parse(
            '$_apiBase/repos/$owner/$repo/commits?sha=$branch&per_page=20',
          ),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode == 409) return const []; // Empty repository
    if (resp.statusCode != 200) {
      throw StateError('Failed to fetch commits (HTTP ${resp.statusCode}).');
    }
    final list = jsonDecode(resp.body) as List<dynamic>;
    return list
        .whereType<Map>()
        .map((e) => GitHubCommit.fromJson(Map<String, dynamic>.from(e)))
        .toList();
  }

  Future<String?> getBranchHeadSha(
    String token,
    String owner,
    String repo,
    String branch,
  ) async {
    final resp = await _http
        .get(
          Uri.parse('$_apiBase/repos/$owner/$repo/git/ref/heads/$branch'),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 15));
    if (resp.statusCode == 404 || resp.statusCode == 409) return null;
    if (resp.statusCode != 200) {
      throw StateError('Failed to read branch head (HTTP ${resp.statusCode}).');
    }
    final map = jsonDecode(resp.body) as Map<String, dynamic>;
    return ((map['object'] as Map?)?['sha']) as String?;
  }

  Future<GitHubLinkConfig?> loadLinkConfig(
    StorageBackend backend,
    String projectRoot,
  ) async {
    final path = _scoped(projectRoot, stateFileName);
    if (!await backend.exists(path)) return null;
    try {
      final raw = await backend.readText(path);
      return GitHubLinkConfig.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLinkConfig(
    StorageBackend backend,
    String projectRoot,
    GitHubLinkConfig config,
  ) async {
    final path = _scoped(projectRoot, stateFileName);
    await backend.writeText(
      path,
      const JsonEncoder.withIndent('  ').convert(config.toJson()),
    );
  }

  String _hashBytes(List<int> bytes) => sha256.convert(bytes).toString();

  String _scoped(String root, String rel) {
    if (root.isEmpty) return rel;
    return rel.isEmpty ? root : '$root/$rel';
  }

  Future<Map<String, List<int>>> _collectLocalFiles(
    StorageBackend backend,
    String projectRoot,
  ) async {
    final out = <String, List<int>>{};
    Future<void> walk(String relDir) async {
      final entries = await backend.listEntries(_scoped(projectRoot, relDir));
      for (final e in entries) {
        if (_ignoredNames.contains(e.name)) continue;
        final childRel = relDir.isEmpty ? e.name : '$relDir/${e.name}';
        if (e.isDirectory) {
          await walk(childRel);
        } else if (e.sizeBytes <= 2 * 1024 * 1024) {
          try {
            out[childRel] = await backend.readBytes(
              _scoped(projectRoot, childRel),
            );
          } catch (_) {}
        }
      }
    }

    await walk('');
    return out;
  }

  Future<({GitSyncStatus status, List<GitFileChange> changes, String diff})>
  computeStatus({
    required String token,
    required StorageBackend backend,
    required String projectRoot,
    required GitHubLinkConfig link,
  }) async {
    final remoteHead = await getBranchHeadSha(
      token,
      link.owner,
      link.repo,
      link.branch,
    );
    final isBehind =
        remoteHead != null &&
        link.lastSyncedCommitSha != null &&
        remoteHead != link.lastSyncedCommitSha;

    final localFiles = await _collectLocalFiles(backend, projectRoot);
    final localHashes = {
      for (final e in localFiles.entries) e.key: _hashBytes(e.value),
    };

    final changes = <GitFileChange>[];
    final diffBuf = StringBuffer();

    for (final entry in localHashes.entries) {
      final prev = link.fileHashes[entry.key];
      if (prev == null) {
        changes.add(GitFileChange(relativePath: entry.key, kind: 'added'));
        diffBuf.writeln('+++ a/${entry.key} (added)');
      } else if (prev != entry.value) {
        changes.add(GitFileChange(relativePath: entry.key, kind: 'modified'));
        diffBuf.writeln('*** M ${entry.key} (modified)');
      }
    }
    for (final oldPath in link.fileHashes.keys) {
      if (!localHashes.containsKey(oldPath)) {
        changes.add(GitFileChange(relativePath: oldPath, kind: 'deleted'));
        diffBuf.writeln('--- d/$oldPath (deleted)');
      }
    }

    final hasLocal = changes.isNotEmpty;
    final status = (hasLocal && isBehind)
        ? GitSyncStatus.conflict
        : isBehind
        ? GitSyncStatus.behind
        : hasLocal
        ? GitSyncStatus.localChanges
        : GitSyncStatus.upToDate;

    return (status: status, changes: changes, diff: diffBuf.toString().trim());
  }

  Future<GitHubLinkConfig> pull({
    required String token,
    required StorageBackend backend,
    required String projectRoot,
    required GitHubLinkConfig link,
  }) async {
    final headSha = await getBranchHeadSha(
      token,
      link.owner,
      link.repo,
      link.branch,
    );
    if (headSha == null) return link;

    final treeResp = await _http
        .get(
          Uri.parse(
            '$_apiBase/repos/${link.owner}/${link.repo}/git/trees/$headSha?recursive=1',
          ),
          headers: _headers(token),
        )
        .timeout(const Duration(seconds: 20));
    if (treeResp.statusCode != 200) {
      throw StateError(
        'Failed to fetch remote tree (HTTP ${treeResp.statusCode}).',
      );
    }
    final treeMap = jsonDecode(treeResp.body) as Map<String, dynamic>;
    final treeItems = (treeMap['tree'] as List<dynamic>?) ?? const [];

    final newHashes = <String, String>{};
    for (final item in treeItems) {
      if (item is! Map || item['type'] != 'blob') continue;
      final path = (item['path'] as String?) ?? '';
      final sha = (item['sha'] as String?) ?? '';
      if (path.isEmpty || sha.isEmpty) continue;
      if (path.startsWith('.codingagent/') || path.startsWith('.git/')) {
        continue;
      }

      final blobResp = await _http
          .get(
            Uri.parse(
              '$_apiBase/repos/${link.owner}/${link.repo}/git/blobs/$sha',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 15));
      if (blobResp.statusCode != 200) continue;
      final blobMap = jsonDecode(blobResp.body) as Map<String, dynamic>;
      final contentB64 = ((blobMap['content'] as String?) ?? '').replaceAll(
        '\n',
        '',
      );
      final bytes = base64Decode(contentB64);
      await backend.writeBytes(_scoped(projectRoot, path), bytes);
      newHashes[path] = _hashBytes(bytes);
    }

    final updated = link.copyWith(
      lastSyncedCommitSha: headSha,
      fileHashes: newHashes,
    );
    await saveLinkConfig(backend, projectRoot, updated);
    return updated;
  }

  Future<({GitHubLinkConfig link, String commitSha})> commitAndPush({
    required String token,
    required StorageBackend backend,
    required String projectRoot,
    required GitHubLinkConfig link,
    required String message,
  }) async {
    final parentSha = await getBranchHeadSha(
      token,
      link.owner,
      link.repo,
      link.branch,
    );
    String? baseTreeSha;
    if (parentSha != null) {
      final commitResp = await _http
          .get(
            Uri.parse(
              '$_apiBase/repos/${link.owner}/${link.repo}/git/commits/$parentSha',
            ),
            headers: _headers(token),
          )
          .timeout(const Duration(seconds: 15));
      if (commitResp.statusCode == 200) {
        final cm = jsonDecode(commitResp.body) as Map<String, dynamic>;
        baseTreeSha = ((cm['tree'] as Map?)?['sha']) as String?;
      }
    }

    final localFiles = await _collectLocalFiles(backend, projectRoot);
    final newHashes = <String, String>{};
    final treeEntries = <Map<String, dynamic>>[];

    for (final entry in localFiles.entries) {
      final h = _hashBytes(entry.value);
      newHashes[entry.key] = h;
      if (link.fileHashes[entry.key] == h && parentSha != null) continue;

      final blobResp = await _http
          .post(
            Uri.parse('$_apiBase/repos/${link.owner}/${link.repo}/git/blobs'),
            headers: _headers(token),
            body: jsonEncode({
              'content': base64Encode(entry.value),
              'encoding': 'base64',
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (blobResp.statusCode < 200 || blobResp.statusCode >= 300) {
        throw StateError(
          'Blob upload failed for ${entry.key} (${blobResp.statusCode}).',
        );
      }
      final blobSha = (jsonDecode(blobResp.body) as Map)['sha'] as String;
      treeEntries.add({
        'path': entry.key,
        'mode': '100644',
        'type': 'blob',
        'sha': blobSha,
      });
    }

    for (final oldPath in link.fileHashes.keys) {
      if (!localFiles.containsKey(oldPath)) {
        treeEntries.add({
          'path': oldPath,
          'mode': '100644',
          'type': 'blob',
          'sha': null,
        });
      }
    }

    if (treeEntries.isEmpty) {
      throw StateError('No local changes to commit.');
    }

    final treeResp = await _http
        .post(
          Uri.parse('$_apiBase/repos/${link.owner}/${link.repo}/git/trees'),
          headers: _headers(token),
          body: jsonEncode({
            if (baseTreeSha != null) 'base_tree': baseTreeSha,
            'tree': treeEntries,
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (treeResp.statusCode < 200 || treeResp.statusCode >= 300) {
      throw StateError('Create tree failed (HTTP ${treeResp.statusCode}).');
    }
    final newTreeSha = (jsonDecode(treeResp.body) as Map)['sha'] as String;

    final newCommitResp = await _http
        .post(
          Uri.parse('$_apiBase/repos/${link.owner}/${link.repo}/git/commits'),
          headers: _headers(token),
          body: jsonEncode({
            'message': message,
            'tree': newTreeSha,
            'parents': parentSha != null ? [parentSha] : <String>[],
          }),
        )
        .timeout(const Duration(seconds: 20));
    if (newCommitResp.statusCode < 200 || newCommitResp.statusCode >= 300) {
      throw StateError(
        'Create commit failed (HTTP ${newCommitResp.statusCode}).',
      );
    }
    final newCommitSha =
        (jsonDecode(newCommitResp.body) as Map)['sha'] as String;

    final refResp = await _http
        .patch(
          Uri.parse(
            '$_apiBase/repos/${link.owner}/${link.repo}/git/refs/heads/${link.branch}',
          ),
          headers: _headers(token),
          body: jsonEncode({'sha': newCommitSha}),
        )
        .timeout(const Duration(seconds: 15));
    if (refResp.statusCode < 200 || refResp.statusCode >= 300) {
      throw StateError(
        'Update branch ref failed (HTTP ${refResp.statusCode}).',
      );
    }

    final updated = link.copyWith(
      lastSyncedCommitSha: newCommitSha,
      fileHashes: newHashes,
    );
    await saveLinkConfig(backend, projectRoot, updated);
    return (link: updated, commitSha: newCommitSha);
  }

  Future<String> generateCommitMessage({
    required LlmRouter router,
    required List<ProviderEndpoint> providers,
    required String diffSummary,
    List<GitFileChange> changes = const [],
  }) async {
    final contextText = diffSummary.isNotEmpty
        ? diffSummary
        : changes.map((c) => '${c.kind}: ${c.relativePath}').join('\n');
    if (contextText.trim().isEmpty) {
      return 'chore: update project files';
    }
    if (providers.isEmpty) {
      final first = changes.isNotEmpty ? changes.first.relativePath : 'files';
      return 'chore: update $first\n\nChanges:\n$contextText';
    }
    final resp = await router.chatCompletion(
      providers: providers,
      enableStreaming: false,
      messages: [
        const {
          'role': 'system',
          'content':
              'Write a concise conventional commit message (one-line summary under 72 chars, blank line, brief bullet body). Return ONLY the commit message.',
        },
        {
          'role': 'user',
          'content':
              'Generate a commit message for these changes:\n$contextText',
        },
      ],
    );
    final trimmed = resp.content.trim();
    return trimmed.isEmpty ? 'chore: update project files' : trimmed;
  }

  void dispose() => _http.close();
}

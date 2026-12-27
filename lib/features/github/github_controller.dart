import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_alert_center.dart';
import '../../core/security/secure_key_store.dart';
import '../../engine/key_pool_store.dart';
import '../../engine/llm_router.dart';
import '../config/config_repository.dart';
import '../ide/ide_controller.dart';
import '../projects/projects_controller.dart';
import '../storage/project_storage_resolver.dart';
import '../storage/storage_backend.dart';
import '../storage/storage_repository.dart';
import 'github_models.dart';
import 'github_service.dart';

final githubServiceProvider = Provider<GitHubService>((ref) {
  final svc = GitHubService();
  ref.onDispose(svc.dispose);
  return svc;
});

class GitHubController extends Notifier<GitHubState> {
  static const String _tokenKeyId = 'github_token';
  bool _disposed = false;

  @override
  GitHubState build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    Future.microtask(() {
      if (!_disposed) _hydrate();
    });
    return const GitHubState();
  }

  Future<({StorageBackend backend, String root})> _resolveProject() async {
    final storage = await ref.read(storageControllerProvider.future);
    final projects = await ref.read(projectsControllerProvider.future);
    final resolved = ProjectStorageResolver.resolve(
      repository: ref.read(storageRepositoryProvider),
      storage: storage,
      activeProject: projects.activeProject,
    );
    return (backend: resolved.backend, root: resolved.relativeRoot);
  }

  Future<String?> _readToken() =>
      ref.read(secureKeyStoreProvider).readSecret(_tokenKeyId);

  Future<void> _hydrate() async {
    try {
      final token = await _readToken();
      if (_disposed) return;
      final proj = await _resolveProject();
      final link = await ref
          .read(githubServiceProvider)
          .loadLinkConfig(proj.backend, proj.root);
      if (_disposed) return;
      if (link != null) {
        state = state.copyWith(link: link);
      }
      if (token != null && token.trim().isNotEmpty) {
        await connectWithToken(token.trim(), save: false);
      }
      // sync.autoPullOnOpen: hydration is the "project opened" moment for
      // GitHub state. Off by default — pulling rewrites working files, so it
      // waits to be asked. `pull()` no-ops without a token and a linked repo.
      if (!_disposed &&
          link != null &&
          ref.read(syncPrefsProvider).autoPullOnOpen) {
        await pull();
      }
    } catch (_) {}
  }

  Future<bool> connectWithToken(String token, {bool save = true}) async {
    final trimmed = token.trim();
    if (trimmed.isEmpty) return false;
    state = state.copyWith(isBusy: true, clearMessage: true);
    try {
      final svc = ref.read(githubServiceProvider);
      final user = await svc.verifyToken(trimmed);
      if (_disposed) return false;
      if (save) {
        await ref
            .read(secureKeyStoreProvider)
            .writeSecret(_tokenKeyId, trimmed);
      }
      final repos = await svc.listRepos(trimmed);
      if (_disposed) return false;
      state = state.copyWith(
        connectedUser: user,
        repos: repos,
        isBusy: false,
        lastMessage: 'Connected as @$user',
      );
      if (state.link != null) {
        await refreshStatus();
      }
      return true;
    } catch (e) {
      if (_disposed) return false;
      state = state.copyWith(isBusy: false, lastMessage: e.toString());
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.git,
            severity: ErrorSeverity.error,
            title: 'GitHub connection failed',
            message: e.toString(),
            actions: [
              ErrorRecoveryAction(
                label: 'Retry',
                onTap: () => connectWithToken(trimmed, save: save),
              ),
            ],
          );
      return false;
    }
  }

  Future<void> disconnect() async {
    await ref.read(secureKeyStoreProvider).deleteSecret(_tokenKeyId);
    state = const GitHubState();
  }

  Future<void> selectRepo(GitHubRepo repo) async {
    final token = await _readToken();
    if (token == null || _disposed) return;
    state = state.copyWith(isBusy: true);
    try {
      final svc = ref.read(githubServiceProvider);
      final branches = await svc.listBranches(token, repo.owner, repo.name);
      final branch = branches.contains(repo.defaultBranch)
          ? repo.defaultBranch
          : (branches.isNotEmpty ? branches.first : 'main');
      final proj = await _resolveProject();
      final link = GitHubLinkConfig(
        owner: repo.owner,
        repo: repo.name,
        branch: branch,
        autoSync: state.link?.autoSync ?? false,
      );
      await svc.saveLinkConfig(proj.backend, proj.root, link);
      if (_disposed) return;
      state = state.copyWith(
        branches: branches,
        link: link,
        isBusy: false,
        lastMessage: 'Linked ${repo.fullName} ($branch)',
      );
      await refreshStatus();
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(isBusy: false, lastMessage: e.toString());
    }
  }

  Future<void> selectBranch(String branch) async {
    final link = state.link;
    if (link == null) return;
    final proj = await _resolveProject();
    final updated = link.copyWith(branch: branch);
    await ref
        .read(githubServiceProvider)
        .saveLinkConfig(proj.backend, proj.root, updated);
    state = state.copyWith(link: updated);
    await refreshStatus();
  }

  Future<void> setAutoSync(bool enabled) async {
    final link = state.link;
    if (link == null) return;
    final proj = await _resolveProject();
    final updated = link.copyWith(autoSync: enabled);
    await ref
        .read(githubServiceProvider)
        .saveLinkConfig(proj.backend, proj.root, updated);
    state = state.copyWith(link: updated);
  }

  void setCommitMessage(String msg) {
    state = state.copyWith(commitMessage: msg);
  }

  Future<void> refreshStatus() async {
    final token = await _readToken();
    final link = state.link;
    if (token == null || link == null || _disposed) return;
    state = state.copyWith(isBusy: true);
    try {
      final svc = ref.read(githubServiceProvider);
      final proj = await _resolveProject();
      final statusRes = await svc.computeStatus(
        token: token,
        backend: proj.backend,
        projectRoot: proj.root,
        link: link,
      );
      final commits = await svc.listCommits(
        token,
        link.owner,
        link.repo,
        link.branch,
      );
      if (_disposed) return;
      state = state.copyWith(
        status: statusRes.status,
        changes: statusRes.changes,
        diffSummary: statusRes.diff,
        commits: commits,
        isBusy: false,
      );
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(isBusy: false, lastMessage: e.toString());
    }
  }

  Future<bool> pull() async {
    final token = await _readToken();
    final link = state.link;
    if (token == null || link == null || _disposed) return false;
    state = state.copyWith(isBusy: true, lastMessage: 'Pulling from GitHub…');
    try {
      final svc = ref.read(githubServiceProvider);
      final proj = await _resolveProject();
      final updated = await svc.pull(
        token: token,
        backend: proj.backend,
        projectRoot: proj.root,
        link: link,
      );
      if (_disposed) return false;
      state = state.copyWith(
        link: updated,
        isBusy: false,
        lastMessage: 'Pulled latest from ${updated.branch}.',
      );
      await ref.read(ideControllerProvider.notifier).refreshTree();
      await refreshStatus();
      return true;
    } catch (e) {
      if (_disposed) return false;
      state = state.copyWith(isBusy: false, lastMessage: e.toString());
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.git,
            severity: ErrorSeverity.error,
            title: 'Pull failed',
            message: e.toString(),
            actions: [ErrorRecoveryAction(label: 'Retry', onTap: pull)],
          );
      return false;
    }
  }

  Future<String> generateCommitMessage() async {
    final svc = ref.read(githubServiceProvider);
    final router = LlmRouter();
    try {
      final providers = await ref
          .read(keyPoolControllerProvider.notifier)
          .buildActiveLlmEndpoints();
      final msg = await svc.generateCommitMessage(
        router: router,
        providers: providers,
        diffSummary: state.diffSummary,
        changes: state.changes,
      );
      if (!_disposed) {
        state = state.copyWith(commitMessage: msg);
      }
      return msg;
    } finally {
      router.dispose();
    }
  }

  Future<String?> commitAndPush({String? overrideMessage}) async {
    final token = await _readToken();
    final link = state.link;
    if (token == null || link == null || _disposed) return null;
    final msg = (overrideMessage ?? state.commitMessage).trim();
    if (msg.isEmpty) {
      state = state.copyWith(
        lastMessage: 'Enter or generate a commit message.',
      );
      return null;
    }
    state = state.copyWith(isBusy: true, lastMessage: 'Pushing to GitHub…');
    try {
      final svc = ref.read(githubServiceProvider);
      final proj = await _resolveProject();
      final res = await svc.commitAndPush(
        token: token,
        backend: proj.backend,
        projectRoot: proj.root,
        link: link,
        message: msg,
      );
      if (_disposed) return null;
      state = state.copyWith(
        link: res.link,
        commitMessage: '',
        isBusy: false,
        lastMessage:
            'Pushed ${res.commitSha.substring(0, 7)} to ${link.branch}.',
      );
      await refreshStatus();
      return res.commitSha;
    } catch (e) {
      if (_disposed) return null;
      state = state.copyWith(isBusy: false, lastMessage: e.toString());
      ref
          .read(errorAlertCenterProvider.notifier)
          .report(
            category: ErrorCategory.git,
            severity: ErrorSeverity.error,
            title: 'Commit & Push failed',
            message: e.toString(),
            actions: [
              ErrorRecoveryAction(
                label: 'Retry',
                onTap: () => commitAndPush(overrideMessage: msg),
              ),
            ],
          );
      return null;
    }
  }
}

final githubControllerProvider =
    NotifierProvider<GitHubController, GitHubState>(GitHubController.new);

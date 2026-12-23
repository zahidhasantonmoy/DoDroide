import 'package:flutter/foundation.dart';

enum GitSyncStatus { unlinked, upToDate, localChanges, behind, conflict }

@immutable
class GitHubRepo {
  const GitHubRepo({
    required this.owner,
    required this.name,
    required this.fullName,
    required this.defaultBranch,
    this.isPrivate = false,
  });

  final String owner;
  final String name;
  final String fullName;
  final String defaultBranch;
  final bool isPrivate;

  factory GitHubRepo.fromJson(Map<String, dynamic> map) {
    final ownerMap = (map['owner'] as Map?) ?? const {};
    final owner = (ownerMap['login'] as String?) ?? '';
    final name = (map['name'] as String?) ?? '';
    return GitHubRepo(
      owner: owner,
      name: name,
      fullName: (map['full_name'] as String?) ?? '$owner/$name',
      defaultBranch: (map['default_branch'] as String?) ?? 'main',
      isPrivate: (map['private'] as bool?) ?? false,
    );
  }
}

@immutable
class GitHubCommit {
  const GitHubCommit({
    required this.sha,
    required this.message,
    required this.author,
    required this.date,
  });

  final String sha;
  final String message;
  final String author;
  final DateTime date;

  String get shortSha => sha.length >= 7 ? sha.substring(0, 7) : sha;
  String get summary => message.split('\n').first.trim();

  factory GitHubCommit.fromJson(Map<String, dynamic> map) {
    final commit = (map['commit'] as Map?) ?? const {};
    final author = (commit['author'] as Map?) ?? const {};
    final dateStr = (author['date'] as String?) ?? '';
    return GitHubCommit(
      sha: (map['sha'] as String?) ?? '',
      message: (commit['message'] as String?) ?? '',
      author: (author['name'] as String?) ?? 'Unknown',
      date: DateTime.tryParse(dateStr) ?? DateTime.now(),
    );
  }
}

@immutable
class GitHubLinkConfig {
  const GitHubLinkConfig({
    required this.owner,
    required this.repo,
    required this.branch,
    this.lastSyncedCommitSha,
    this.autoSync = false,
    this.fileHashes = const {},
  });

  final String owner;
  final String repo;
  final String branch;
  final String? lastSyncedCommitSha;
  final bool autoSync;
  final Map<String, String> fileHashes;

  String get fullName => '$owner/$repo';

  GitHubLinkConfig copyWith({
    String? owner,
    String? repo,
    String? branch,
    String? lastSyncedCommitSha,
    bool? autoSync,
    Map<String, String>? fileHashes,
  }) {
    return GitHubLinkConfig(
      owner: owner ?? this.owner,
      repo: repo ?? this.repo,
      branch: branch ?? this.branch,
      lastSyncedCommitSha: lastSyncedCommitSha ?? this.lastSyncedCommitSha,
      autoSync: autoSync ?? this.autoSync,
      fileHashes: fileHashes ?? this.fileHashes,
    );
  }

  Map<String, dynamic> toJson() => {
    'owner': owner,
    'repo': repo,
    'branch': branch,
    'lastSyncedCommitSha': lastSyncedCommitSha,
    'autoSync': autoSync,
    'fileHashes': fileHashes,
  };

  factory GitHubLinkConfig.fromJson(Map<String, dynamic> map) {
    final rawHashes = (map['fileHashes'] as Map?) ?? const {};
    return GitHubLinkConfig(
      owner: (map['owner'] as String?) ?? '',
      repo: (map['repo'] as String?) ?? '',
      branch: (map['branch'] as String?) ?? 'main',
      lastSyncedCommitSha: map['lastSyncedCommitSha'] as String?,
      autoSync: (map['autoSync'] as bool?) ?? false,
      fileHashes: rawHashes.map((k, v) => MapEntry(k.toString(), v.toString())),
    );
  }
}

@immutable
class GitFileChange {
  const GitFileChange({
    required this.relativePath,
    required this.kind, // added | modified | deleted
    this.diffText = '',
  });

  final String relativePath;
  final String kind;
  final String diffText;
}

@immutable
class GitHubState {
  const GitHubState({
    this.connectedUser,
    this.isBusy = false,
    this.repos = const [],
    this.branches = const [],
    this.commits = const [],
    this.link,
    this.status = GitSyncStatus.unlinked,
    this.changes = const [],
    this.diffSummary = '',
    this.commitMessage = '',
    this.lastMessage,
  });

  final String? connectedUser;
  final bool isBusy;
  final List<GitHubRepo> repos;
  final List<String> branches;
  final List<GitHubCommit> commits;
  final GitHubLinkConfig? link;
  final GitSyncStatus status;
  final List<GitFileChange> changes;
  final String diffSummary;
  final String commitMessage;
  final String? lastMessage;

  bool get isConnected => connectedUser != null && connectedUser!.isNotEmpty;

  GitHubState copyWith({
    String? connectedUser,
    bool clearUser = false,
    bool? isBusy,
    List<GitHubRepo>? repos,
    List<String>? branches,
    List<GitHubCommit>? commits,
    GitHubLinkConfig? link,
    bool clearLink = false,
    GitSyncStatus? status,
    List<GitFileChange>? changes,
    String? diffSummary,
    String? commitMessage,
    String? lastMessage,
    bool clearMessage = false,
  }) {
    return GitHubState(
      connectedUser: clearUser ? null : (connectedUser ?? this.connectedUser),
      isBusy: isBusy ?? this.isBusy,
      repos: repos ?? this.repos,
      branches: branches ?? this.branches,
      commits: commits ?? this.commits,
      link: clearLink ? null : (link ?? this.link),
      status: status ?? this.status,
      changes: changes ?? this.changes,
      diffSummary: diffSummary ?? this.diffSummary,
      commitMessage: commitMessage ?? this.commitMessage,
      lastMessage: clearMessage ? null : (lastMessage ?? this.lastMessage),
    );
  }
}

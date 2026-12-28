import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:dodroide/engine/storage/repo_storage_guard.dart';

void main() {
  test('Pre-clone check flags >1GB or >50% free space and recommends partial clone', () {
    final big = RepoStorageGuard.evaluatePreClone(
      repoSizeBytes: 1400 * 1024 * 1024,
      freeSpaceBytes: 2200 * 1024 * 1024,
    );
    expect(big.needsWarning, isTrue);
    expect(big.recommendedMode, GitCloneMode.partial);

    final small = RepoStorageGuard.evaluatePreClone(
      repoSizeBytes: 50 * 1024 * 1024,
      freeSpaceBytes: 2000 * 1024 * 1024,
    );
    expect(small.needsWarning, isFalse);
    expect(small.recommendedMode, GitCloneMode.full);
  });

  test('Low-storage guard triggers below 200 MB free', () {
    expect(RepoStorageGuard.shouldPauseForStorage(150 * 1024 * 1024), isTrue);
    expect(RepoStorageGuard.shouldPauseForStorage(500 * 1024 * 1024), isFalse);
  });

  test('RepoStorageGuard scans directory sizes accurately', () async {
    final tmp = await Directory.systemTemp.createTemp('dd_p4_repo_');
    try {
      final f1 = File('${tmp.path}/app/big.bin');
      await f1.parent.create(recursive: true);
      await f1.writeAsBytes(List.filled(1024 * 10, 1));
      final report = await RepoStorageGuard.scanRepo(
        tmp.path,
        freeBytes: 100 * 1024 * 1024,
        isOnSafSdCard: true,
      );
      expect(report.repoBytes, 10240);
      expect(report.isLowStorage, isTrue);
      expect(report.isOnSafSdCard, isTrue);
      expect(report.topDirectories.first.name, 'app');
    } finally {
      await tmp.delete(recursive: true);
    }
  });
}

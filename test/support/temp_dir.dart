import 'dart:io';

/// Deletes a temporary directory, tolerating Windows file-handle races.
///
/// On Windows a handle the test just closed can still be open for a moment,
/// and `delete` throws `PathAccessException` (errno 32). That made several
/// suites fail intermittently in teardown while their assertions had all
/// passed. Retries briefly, then gives up: a leftover temp directory is the
/// OS's to clean, and must not fail an otherwise green test.
Future<void> deleteTempDir(Directory dir, {int attempts = 5}) async {
  for (var i = 0; i < attempts; i++) {
    try {
      if (!await dir.exists()) return;
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (i == attempts - 1) return;
      await Future<void>.delayed(Duration(milliseconds: 50 * (i + 1)));
    }
  }
}

import '../projects/project_models.dart';
import 'storage_backend.dart';
import 'storage_models.dart';
import 'storage_repository.dart';

/// Single source of truth for resolving the active project's storage backend
/// and relative root path. Ensures external SAF projects use their own
/// `SafStorageBackend` instead of falling back to app-private storage.
class ProjectStorageResolver {
  const ProjectStorageResolver._();

  static ({StorageBackend backend, String relativeRoot}) resolve({
    required StorageRepository repository,
    required StorageSettingsState storage,
    required ProjectRecord? activeProject,
  }) {
    if (activeProject != null &&
        activeProject.isExternal &&
        activeProject.safUri != null &&
        activeProject.safUri!.isNotEmpty) {
      return (
        backend: SafStorageBackend(
          treeUri: activeProject.safUri!,
          safChannel: repository.safChannel,
        ),
        relativeRoot: '',
      );
    }

    return (
      backend: repository.activeBackendFor(storage),
      relativeRoot: (activeProject != null && !activeProject.isExternal)
          ? activeProject.path
          : '',
    );
  }
}

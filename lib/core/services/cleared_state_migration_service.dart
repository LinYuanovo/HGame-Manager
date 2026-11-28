import 'dart:convert';

import '../repositories/game_repository.dart';
import '../utils/app_settings.dart';
import '../utils/game_path_utils.dart';

class ClearedStateMigrationService {
  static const migrationVersionKey = 'cleared_state_migration_version';
  static const migrationRootsKey = 'cleared_state_migration_roots';
  static const migrationVersion = 1;

  final GameRepository _repository;
  final AppSettings _settings;

  const ClearedStateMigrationService({
    required GameRepository repository,
    required AppSettings settings,
  })  : _repository = repository,
        _settings = settings;

  Future<bool> migrateIfNeeded() async {
    final roots = _configuredRoots();
    final signature = jsonEncode(
      roots.map(GamePathUtils.comparisonKey).toList()..sort(),
    );
    if ((_settings.getInt(migrationVersionKey) ?? 0) >= migrationVersion &&
        _settings.getString(migrationRootsKey) == signature) {
      return false;
    }

    await _repository.migrateLegacyClearedStates(roots);
    await _settings.commitValues({
      migrationVersionKey: migrationVersion,
      migrationRootsKey: signature,
    });
    return true;
  }

  List<String> _configuredRoots() {
    final raw = _settings.getString('cleared_paths') ?? '';
    if (!raw.startsWith('{')) return const [];
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.values
          .map((value) => value?.toString() ?? '')
          .where((value) => value.isNotEmpty)
          .toSet()
          .toList()
        ..sort((left, right) => GamePathUtils.comparisonKey(left)
            .compareTo(GamePathUtils.comparisonKey(right)));
    } catch (_) {
      return const [];
    }
  }
}

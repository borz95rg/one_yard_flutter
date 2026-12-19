import 'game_save.dart';

/// Minimal file operations required by [GameSaveRepository].
/// Keeping I/O behind this interface makes recovery behavior testable.
abstract interface class SaveFileStore {
  Future<bool> exists(String name);
  Future<String> read(String name);
  Future<void> write(String name, String contents);
  Future<void> rename(String from, String to);
  Future<void> delete(String name);
}

/// Saves the game in app-private storage using temp-write + rename.
/// A previous valid save is retained as `.bak` until the next successful save.
class GameSaveRepository {
  GameSaveRepository(this.store, {this.slot});

  final SaveFileStore store;
  final int? slot;

  static const String primaryName = 'one_yard_save.json';
  static const String temporaryName = 'one_yard_save.json.tmp';
  static const String backupName = 'one_yard_save.json.bak';

  String get _primary =>
      slot == null ? primaryName : 'one_yard_slot_$slot.json';
  String get _temporary => '$_primary.tmp';
  String get _backup => '$_primary.bak';

  Future<void> save(GameSave save) async {
    final encoded = save.encode();

    // Write and flush the complete new save before touching the current one.
    await store.write(_temporary, encoded);

    final hadPrimary = await store.exists(_primary);
    if (hadPrimary) {
      if (await store.exists(_backup)) {
        await store.delete(_backup);
      }
      await store.rename(_primary, _backup);
    }

    try {
      await store.rename(_temporary, _primary);
    } catch (_) {
      // Restore the previous save if promotion of the temp file fails.
      if (hadPrimary &&
          !await store.exists(_primary) &&
          await store.exists(_backup)) {
        await store.rename(_backup, _primary);
      }
      rethrow;
    }
  }

  /// Reads primary first, then backup. A corrupt primary is never deleted
  /// automatically, so it remains available for manual diagnostics.
  Future<GameSave?> load() async {
    if (await store.exists(_primary)) {
      try {
        return GameSave.decode(await store.read(_primary));
      } on FormatException {
        // Fall through to the last known-good backup.
      } on UnsupportedError {
        // A newer/unsupported primary may still have an older valid backup.
      }
    }

    if (await store.exists(_backup)) {
      try {
        return GameSave.decode(await store.read(_backup));
      } on FormatException {
        return null;
      } on UnsupportedError {
        return null;
      }
    }
    return null;
  }
}

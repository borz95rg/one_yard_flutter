import 'package:shared_preferences/shared_preferences.dart';

import 'save_storage.dart';

/// Stores game slots in the browser's persistent preferences.
class WebSaveFileStore implements SaveFileStore {
  WebSaveFileStore() : _preferences = SharedPreferencesAsync();

  final SharedPreferencesAsync _preferences;

  @override
  Future<bool> exists(String name) async =>
      await _preferences.getString(name) != null;

  @override
  Future<String> read(String name) async {
    final value = await _preferences.getString(name);
    if (value == null) throw StateError('Save does not exist: $name');
    return value;
  }

  @override
  Future<void> write(String name, String contents) =>
      _preferences.setString(name, contents);

  @override
  Future<void> rename(String from, String to) async {
    await write(to, await read(from));
    await delete(from);
  }

  @override
  Future<void> delete(String name) => _preferences.remove(name);
}

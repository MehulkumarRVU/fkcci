import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SavedKey {
  final String provider, model, key;

  /// Ollama only: the computer's address on the local network, e.g. 192.168.1.20.
  final String? address;
  const SavedKey(this.provider, this.model, this.key, [this.address]);

  /// For display: never show the whole key.
  String get masked => key.length <= 4 ? '••••' : '••••${key.substring(key.length - 4)}';
}

/// The user's AI-coach key, in the Keychain (iOS) / Keystore-backed storage (Android).
class KeyStore {
  final FlutterSecureStorage storage;
  const KeyStore(this.storage);

  static const _p = 'ai_provider', _m = 'ai_model', _k = 'ai_key', _a = 'ai_address';

  /// The saved setting, or null when incomplete: cloud providers need a key, Ollama an address,
  /// the on-phone model nothing.
  Future<SavedKey?> read() async {
    final v = await Future.wait([for (final k in [_p, _m, _k, _a]) storage.read(key: k)]);
    final provider = v[0], model = v[1], key = v[2] ?? '', address = v[3] ?? '';
    if (provider == null || provider.isEmpty || model == null || model.isEmpty) return null;
    if (provider == 'ollama' && address.isEmpty) return null;
    if (provider != 'ollama' && provider != 'onDevice' && key.isEmpty) return null;
    return SavedKey(provider, model, key, address.isEmpty ? null : address);
  }

  Future<void> write({required String provider, required String model, required String key, String? address}) async {
    await storage.write(key: _p, value: provider);
    await storage.write(key: _m, value: model);
    await storage.write(key: _k, value: key.trim());
    await storage.write(key: _a, value: (address ?? '').trim());
  }

  Future<void> clear() async {
    for (final k in [_p, _m, _k, _a]) {
      await storage.delete(key: k);
    }
  }
}

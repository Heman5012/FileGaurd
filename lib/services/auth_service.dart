import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

enum PinRole {
  owner('owner');

  const PinRole(this.prefix);
  final String prefix;
}

/// Owner-only salted-hash PIN authentication with 5-failure 5-minute lockout.
/// Fingerprint and device-credential unlocking are intentionally removed.
class AuthService {
  static const _storage = FlutterSecureStorage();
  static const _maxTries = 5;
  static const _lock = Duration(minutes: 5);

  Future<bool> isSetUp() async {
    final ownerHash = await _storage.read(key: 'owner_hash');
    return ownerHash != null;
  }

  Future<String> ownerName() async =>
      await _storage.read(key: 'owner') ?? 'Owner';

  Future<void> setUp({
    required String owner,
    required String ownerPin,
  }) async {
    await _storage.write(key: 'owner', value: owner);
    await setPin(PinRole.owner, ownerPin);
    await removeLegacyColleagueData();
  }

  /// Removes legacy colleague credentials from earlier versions.
  Future<void> removeLegacyColleagueData() async {
    const legacyKeys = [
      'colleague',
      'colleague_hash',
      'colleague_salt',
      'colleague_tries',
      'colleague_until',
      'colleague_face_embedding',
      'colleague_face_angles',
      'colleague_face_tries',
      'colleague_face_until',
    ];
    for (final key in legacyKeys) {
      await _storage.delete(key: key);
    }
  }

  Future<String> _hash(String pin, List<int> salt) async {
    final algorithm = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: 100000,
      bits: 256,
    );
    final key = await algorithm.deriveKeyFromPassword(
      password: pin,
      nonce: salt,
    );
    return base64Encode(await key.extractBytes());
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> setPin(PinRole role, String pin) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final hash = await _hash(pin, salt);
    final p = role.prefix;
    await _storage.write(key: '${p}_salt', value: base64Encode(salt));
    await _storage.write(key: '${p}_hash', value: hash);
    await _storage.write(key: '${p}_tries', value: '0');
    await _storage.write(key: '${p}_until', value: '0');
  }

  /// Returns null when the PIN is correct, otherwise an error message.
  Future<String?> checkPin(PinRole role, String pin) async {
    final p = role.prefix;
    final now = DateTime.now().millisecondsSinceEpoch;
    final until = int.parse(await _storage.read(key: '${p}_until') ?? '0');
    if (now < until) {
      return 'Locked. Try again in ${((until - now) / 60000).ceil()} min.';
    }
    // Count before checking, so closing the app gives no free guess.
    final tries = int.parse(await _storage.read(key: '${p}_tries') ?? '0') + 1;
    await _storage.write(key: '${p}_tries', value: '$tries');

    final saltStr = await _storage.read(key: '${p}_salt');
    final storedHash = await _storage.read(key: '${p}_hash');
    if (saltStr == null || storedHash == null) {
      return 'PIN is not configured.';
    }

    final salt = base64Decode(saltStr);
    if (_constantTimeEquals(await _hash(pin, salt), storedHash)) {
      await _storage.write(key: '${p}_tries', value: '0');
      return null;
    }
    if (tries >= _maxTries) {
      await _storage.write(key: '${p}_tries', value: '0');
      await _storage.write(
          key: '${p}_until', value: '${now + _lock.inMilliseconds}');
      return 'Too many wrong tries. Locked for 5 minutes.';
    }
    return 'Wrong PIN. ${_maxTries - tries} tries left.';
  }
}

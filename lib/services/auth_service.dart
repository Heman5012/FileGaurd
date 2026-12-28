import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

enum PinRole {
  colleague('colleague'),
  owner('owner');

  const PinRole(this.prefix);
  final String prefix;
}

/// Fingerprint unlock and separate salted-hash PINs for colleague and owner.
/// A fingerprint only opens the app or satisfies the middle step of deletion;
/// it never gives delete permission on its own.
class AuthService {
  static const _storage = FlutterSecureStorage();
  static final _local = LocalAuthentication();
  static const _credentialChannel =
      MethodChannel('com.example.fileguard/device_credential');
  static const _maxTries = 5;
  static const _lock = Duration(minutes: 5);

  /// App unlock: tries biometrics (with device credential option) and
  /// automatically falls back to the phone's lock screen password/PIN/pattern
  /// if fingerprint fails, locks out, or is unavailable.
  /// Never use this for deletion.
  Future<bool> unlockApp() async {
    try {
      return await _local.authenticate(
        localizedReason: 'Unlock FileGuard',
        biometricOnly: false,
      );
    } on LocalAuthException catch (e) {
      if (e.code == LocalAuthExceptionCode.userCanceled ||
          e.code == LocalAuthExceptionCode.authInProgress ||
          e.code == LocalAuthExceptionCode.systemCanceled) {
        return false;
      }
      return await unlockWithDeviceCredential();
    } catch (_) {
      return await unlockWithDeviceCredential();
    }
  }

  /// App unlock using only the phone's lock screen password/PIN/pattern.
  /// Never use this for deletion.
  Future<bool> unlockWithDeviceCredential({
    String reason = 'Enter your phone lock screen password to unlock FileGuard',
  }) async {
    if (!Platform.isAndroid) {
      try {
        return await _local.authenticate(
          localizedReason: reason,
          biometricOnly: false,
        );
      } catch (_) {
        return false;
      }
    }
    try {
      final ok = await _credentialChannel.invokeMethod<bool>(
        'authenticateDeviceCredential',
        {'reason': reason},
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  /// Biometric-only check for deletion; phone screen lock is never accepted.
  Future<bool> fingerprint({String reason = 'Confirm fingerprint'}) async {
    try {
      return await _local.authenticate(
        localizedReason: reason,
        biometricOnly: true,
      );
    } catch (_) {
      return false;
    }
  }

  Future<bool> isSetUp() async {
    final colleagueHash = await _storage.read(key: 'colleague_hash');
    final ownerHash = await _storage.read(key: 'owner_hash');
    return colleagueHash != null && ownerHash != null;
  }

  Future<String> ownerName() async =>
      await _storage.read(key: 'owner') ?? 'Owner';

  Future<String> colleagueName() async =>
      await _storage.read(key: 'colleague') ?? 'Colleague';

  Future<void> setUp({
    required String owner,
    required String colleague,
    required String ownerPin,
    required String colleaguePin,
  }) async {
    await _storage.write(key: 'owner', value: owner);
    await _storage.write(key: 'colleague', value: colleague);
    await setPin(PinRole.owner, ownerPin);
    await setPin(PinRole.colleague, colleaguePin);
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

  /// Returns null when the PIN is correct, otherwise a message.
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

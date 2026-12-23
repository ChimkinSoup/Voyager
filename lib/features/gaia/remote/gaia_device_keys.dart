import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:voyager/core/platform/app_data_directory.dart';
import 'package:voyager/domain/models/gaia_models.dart';
import 'package:voyager/features/gaia/remote/gaia_remote.dart';

final _ed25519 = Ed25519();

/// This device's signing key (§12.2), made once and kept in the app's own
/// data folder, never synced: a command it signs is one only this device
/// could have sent.
class GaiaDeviceKey {
  GaiaDeviceKey._(this._pair, this.publicKey);

  final SimpleKeyPair _pair;

  /// Base64, as `gaia_devices` holds it.
  final String publicKey;

  static Future<File> _defaultFile() async =>
      File(p.join((await appDataDirectory()).path, 'gaia_device_key.json'));

  /// Throws the key away: a device revoked pairs again with a new one,
  /// which no desktop has refused.
  static Future<void> reset({File? file}) async {
    file ??= await _defaultFile();
    if (await file.exists()) await file.delete();
  }

  /// The key in [file], made and saved there first when there's none, or only
  /// a damaged one: its key is lost, and this device pairs again.
  static Future<GaiaDeviceKey> load({File? file}) async {
    file ??= await _defaultFile();
    if (await file.exists()) {
      try {
        final json = (jsonDecode(await file.readAsString()) as Map)
            .cast<String, Object?>();
        final seed = base64Decode(json['seed']! as String);
        final pair = await _ed25519.newKeyPairFromSeed(seed);
        return GaiaDeviceKey._(pair, await _publicOf(pair));
      } on FormatException {
        // Cut short: a new one below.
      }
    }
    final key = await generate();
    final seed = await key._pair.extractPrivateKeyBytes();
    await file.parent.create(recursive: true);
    // Through a temporary file: a crash here leaves no half a key.
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      jsonEncode({'seed': base64Encode(seed)}),
      flush: true,
    );
    await temporary.rename(file.path);
    return key;
  }

  /// A new key, kept nowhere.
  static Future<GaiaDeviceKey> generate() async {
    final pair = await _ed25519.newKeyPair();
    return GaiaDeviceKey._(pair, await _publicOf(pair));
  }

  static Future<String> _publicOf(SimpleKeyPair pair) async =>
      base64Encode((await pair.extractPublicKey()).bytes);

  Future<GaiaRemoteCommand> sign(GaiaRemoteCommand command) async {
    final signature = await _ed25519.sign(command.signedBytes, keyPair: _pair);
    return command.signed(base64Encode(signature.bytes));
  }

  /// [item] signed as [deviceId], this device, for drain mode (§13).
  Future<GaiaQueueItem> signQueued(GaiaQueueItem item, String deviceId) async {
    final signature = await _ed25519.sign(
      gaiaQueuedBytes(item),
      keyPair: _pair,
    );
    return item.signed(deviceId, base64Encode(signature.bytes));
  }
}

/// Whether [command]'s signature is [publicKey]'s.
Future<bool> gaiaVerifyCommand(GaiaRemoteCommand command, String publicKey) =>
    _verify(command.signedBytes, command.signature, publicKey);

/// Whether queued prompt [item]'s signature is [publicKey]'s.
Future<bool> gaiaVerifyQueued(GaiaQueueItem item, String publicKey) =>
    _verify(gaiaQueuedBytes(item), item.signature ?? '', publicKey);

Future<bool> _verify(
  Uint8List bytes,
  String signature,
  String publicKey,
) async {
  try {
    return await _ed25519.verify(
      bytes,
      signature: Signature(
        base64Decode(signature),
        publicKey: SimplePublicKey(
          base64Decode(publicKey),
          type: KeyPairType.ed25519,
        ),
      ),
    );
  } on FormatException {
    return false;
  } on StateError {
    // A signature of the wrong length.
    return false;
  }
}

/// The keys a desktop trusts commands from (§12.2), pinned when the user
/// confirmed a device's pairing code on it, in a file of its own, never
/// synced. Firestore's `gaia_devices` is where a device asks; what's
/// trusted is only ever what's here, so someone who can write to the
/// user's Firestore can't add a key, or swap one.
///
/// A key revoked anywhere is dropped here for good: [revoked] keeps it, so
/// a device document written back without its `revokedAt` doesn't restore
/// it.
class GaiaTrustStore {
  GaiaTrustStore(this._file);

  static Future<GaiaTrustStore> load({File? file}) async {
    final store = GaiaTrustStore(
      file ??
          File(
            p.join(
              (await appDataDirectory()).path,
              'gaia_trusted_devices.json',
            ),
          ),
    );
    await store._read();
    return store;
  }

  final File _file;

  /// Public key by device id.
  final trusted = <String, String>{};
  final revoked = <String>{};

  Future<void> _read() async {
    if (!await _file.exists()) return;
    try {
      final json = (jsonDecode(await _file.readAsString()) as Map)
          .cast<String, Object?>();
      trusted.addAll(
        ((json['trusted'] as Map?) ?? const {}).cast<String, String>(),
      );
      revoked.addAll(((json['revoked'] as List?) ?? const []).cast<String>());
    } on FormatException {
      // A file cut short: trusting nothing is the safe way to be wrong.
    }
  }

  Future<void> _write() async {
    await _file.parent.create(recursive: true);
    await _file.writeAsString(
      jsonEncode({'trusted': trusted, 'revoked': revoked.toList()}),
    );
  }

  /// The key [deviceId] signs with, if it's trusted here.
  String? keyOf(String deviceId) {
    final key = trusted[deviceId];
    return key == null || revoked.contains(key) ? null : key;
  }

  Future<void> trust(String deviceId, String publicKey) async {
    if (revoked.contains(publicKey)) return;
    trusted[deviceId] = publicKey;
    await _write();
  }

  /// [publicKey] never trusted again here, whichever device shows it.
  Future<void> revoke(String publicKey) async {
    final had = revoked.length;
    revoked.add(publicKey);
    trusted.removeWhere((_, key) => key == publicKey);
    if (revoked.length != had) await _write();
  }
}

/// The commands a desktop has run (§12.2), on disk so a restart doesn't
/// forget them: a command put back under its own id, signature intact, would
/// otherwise run again for as long as it's fresh. Each line is `createdAt id`,
/// appended, so a crash costs at most the line it was writing. Entries too
/// old to run anyway are dropped when the file is loaded.
class GaiaCommandLog {
  GaiaCommandLog._(this._file, this._ran);

  static Future<GaiaCommandLog> load({
    File? file,
    DateTime Function()? clock,
  }) async {
    file ??= File(
      p.join((await appDataDirectory()).path, 'gaia_commands_run.log'),
    );
    final now = (clock ?? DateTime.now)().millisecondsSinceEpoch;
    final kept = <String, int>{};
    if (await file.exists()) {
      // Latin-1 reads any bytes, so a damaged line is only skipped.
      for (final line in await file.readAsLines(encoding: latin1)) {
        final space = line.indexOf(' ');
        final createdAt = int.tryParse(line.substring(0, max(space, 0)));
        if (createdAt == null) continue;
        if (now - createdAt <= kGaiaCommandMaxAge.inMilliseconds) {
          kept[line.substring(space + 1)] = createdAt;
        }
      }
    } else {
      await file.parent.create(recursive: true);
    }
    // Through a temporary file: a crash here leaves the old log whole.
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(
      [
        for (final MapEntry(:key, :value) in kept.entries) '$value $key\n',
      ].join(),
      flush: true,
    );
    await temporary.rename(file.path);
    return GaiaCommandLog._(file, kept.keys.toSet());
  }

  final File _file;
  final Set<String> _ran;

  bool hasRun(String id) => _ran.contains(id);

  /// Throws if it can't be saved: the caller must not run the command then.
  Future<void> add(GaiaRemoteCommand command) async {
    await _file.writeAsString(
      '${command.createdAt} ${command.id}\n',
      mode: FileMode.append,
      flush: true,
    );
    _ran.add(command.id);
  }
}

/// Signed prompts this desktop has seen edited or deleted (§13), as they were
/// before, never synced: their signatures are still good, so one written back
/// to the account would otherwise go in drain mode. By [gaiaQueuedHash], one
/// to a line, appended.
class GaiaReplacedLog {
  GaiaReplacedLog._(this._file, this._hashes);

  static Future<GaiaReplacedLog> load({File? file}) async {
    file ??= File(
      p.join((await appDataDirectory()).path, 'gaia_replaced_prompts.log'),
    );
    return GaiaReplacedLog._(file, {
      // Latin-1 reads any bytes, so a damaged line is only skipped.
      if (await file.exists()) ...await file.readAsLines(encoding: latin1),
    });
  }

  final File _file;
  final Set<String> _hashes;

  bool has(GaiaQueueItem item) => _hashes.contains(gaiaQueuedHash(item));

  Future<void> add(GaiaQueueItem item) async {
    final hash = gaiaQueuedHash(item);
    if (!_hashes.add(hash)) return;
    await _file.parent.create(recursive: true);
    // On a line of its own, even after one a crash cut short.
    await _file.writeAsString('\n$hash\n', mode: FileMode.append, flush: true);
  }
}

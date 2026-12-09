import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:archive/archive_io.dart';
import 'package:voyager/core/constants/build_info.dart';
import 'package:voyager/core/secure_vault/vault_media_service.dart';
import 'package:voyager/core/sync/firestore_collections.dart';
import 'package:voyager/core/sync/firestore_document_mapper.dart';
import 'package:voyager/data/database/app_database.dart';
import 'package:voyager/data/services/media_file_store.dart';
import 'package:voyager/domain/models/media_models.dart';
import 'package:voyager/domain/repositories/repositories.dart';
import 'package:voyager/features/settings/services/backup_collections.dart';

/// Name of the archive member describing the backup itself.
const backupManifestFileName = 'manifest.json';

/// Prefix for archive members that hold image bytes rather than JSON.
///
/// The prefix is what tells the zip writer and reader which members to leave
/// alone: everything else in the archive is a JSON document, and running
/// `jsonEncode` over a JPEG would produce a file nothing could restore.
/// Members are named `media/<contentHash>.<ext>`, the same name the on-disk
/// cache uses, so a restore is a straight copy.
const backupMediaDirectory = 'media/';

/// Prefix for the Photos vault's files: `vault_media/<blob id>` and
/// `vault_media/<blob id>.thumb`, sealed exactly as they are on disk and in
/// Storage (PHOTO_SERIES_HLD.md §14). Bytes, as under [backupMediaDirectory].
const backupVaultMediaDirectory = 'vault_media/';

/// The archive member holding [blobId]'s file, or its thumbnail's.
String backupVaultMediaName(String blobId, {required bool thumb}) =>
    '$backupVaultMediaDirectory$blobId${thumb ? '.thumb' : ''}';

/// Archive layout version. Bumped when the shape of the files inside the zip
/// changes; [DataImportService] refuses anything it does not recognise rather
/// than half-restoring an archive it cannot read.
const backupFormatVersion = 2;

class DataExportService {
  DataExportService({
    required AppDatabase db,
    required List<BackupCollection> collections,
    required SettingsRepository settingsRepository,
    MediaRepository? mediaRepository,
    MediaFileStore? mediaFileStore,
    VaultMediaService? vaultMedia,
  }) : _db = db,
       _collections = collections,
       _settingsRepository = settingsRepository,
       _mediaRepository = mediaRepository,
       _mediaFileStore = mediaFileStore,
       _vaultMedia = vaultMedia;

  final AppDatabase _db;
  final List<BackupCollection> _collections;
  final SettingsRepository _settingsRepository;

  /// Both null in tests that only care about the JSON half of a backup. When
  /// either is missing the archive simply carries no image bytes — the asset
  /// rows and references still round-trip, so a restore rebuilds the
  /// structure and the blobs come back from Storage if they are there.
  final MediaRepository? _mediaRepository;
  final MediaFileStore? _mediaFileStore;

  /// Null in tests that don't care about photos; the archive then carries
  /// the Photos rows without their files.
  final VaultMediaService? _vaultMedia;

  /// Writes the whole backup archive to [destination], which the caller has
  /// already picked. Written straight to its final home rather than staged in
  /// the documents directory and copied: the copy left a stray archive behind
  /// whenever the copy or the delete failed.
  Future<File> exportDataToZip(File destination) async {
    final files = await buildArchiveContents();

    // Serializing and zipping is CPU-bound, so it runs off the UI isolate.
    await compute(writeBackupZipIsolate, (files, destination.path));
    return destination;
  }

  /// Every file the archive will hold, keyed by name, as JSON-encodable
  /// structures. Split out from [exportDataToZip] so tests can read a backup's
  /// contents without touching the filesystem.
  Future<Map<String, Object>> buildArchiveContents() async {
    final files = <String, Object>{};
    final counts = <String, int>{};

    // One transaction, so the archive is a single point in time: a sync pull
    // landing between two collection reads would otherwise leave, say, an
    // entry without its journal. Writes wait for the few hundred ms it takes.
    await _db.transaction(() async {
      // One collection at a time rather than all at once: a full history of
      // set logs or review entries is large, and holding every collection's
      // models and payloads live simultaneously is what spikes memory.
      for (final collection in _collections) {
        final records = await collection.read();
        files['${collection.name}.json'] = [
          for (final record in records) record.toJson(),
        ];
        counts[collection.name] = records.length;
      }

      files['${FirestoreCollections.settings}.json'] = settingsToFirestore(
        await _settingsRepository.getSettings(),
      );
    });

    // Outside the transaction: blobs are content-addressed and never
    // rewritten, so reading them later cannot disagree with the rows above.
    final blobs = await _readMediaBlobs();
    files.addAll(blobs);
    final vaultFiles = await _readVaultFiles();
    files.addAll(vaultFiles);

    files[backupManifestFileName] = {
      'formatVersion': backupFormatVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'build': buildLabel,
      'collections': counts,
      'mediaFiles': blobs.length,
      'vaultMediaFiles': vaultFiles.length,
    };
    return files;
  }

  /// The path of every image blob the cache still holds, keyed by archive
  /// member name.
  ///
  /// Paths, not bytes: a media library is the largest thing in a backup by
  /// far, and holding every image in memory at once is what would make
  /// exporting fail on the devices most likely to have a lot of them.
  /// [writeBackupZipIsolate] reads one at a time.
  ///
  /// An asset whose bytes are not on this device is skipped rather than
  /// treated as an error — it is an image another device holds, and the
  /// backup still carries its row.
  Future<Map<String, Object>> _readMediaBlobs() async {
    final repository = _mediaRepository;
    final store = _mediaFileStore;
    if (repository == null || store == null) return const {};

    final blobs = <String, Object>{};
    for (final asset in await repository.getAllAssets()) {
      final format = MediaImageFormat.fromMimeType(asset.mimeType);
      if (format == null) continue;
      final file = await store.fileForAsset(asset);
      if (file == null) continue;
      blobs['$backupMediaDirectory${asset.contentHash}.${format.extension}'] =
          file.path;
    }
    return blobs;
  }

  /// Every live vault photo's two files, keyed by archive member name, so a
  /// backup restores its photos on an account whose Storage never held them
  /// (BUG-295). As with images, only what is on this device: a file not
  /// here is left out, and its photo restores without it.
  ///
  /// Paths, not bytes: [writeBackupZipIsolate] reads each one itself, so
  /// a large library isn't held here and again in the isolate's copy.
  Future<Map<String, Object>> _readVaultFiles() async {
    final media = _vaultMedia;
    if (media == null) return const {};
    final files = <String, Object>{};
    for (final blob in await media.repository.listBlobs()) {
      for (final thumb in [false, true]) {
        final path = await media.sealedPath(blob, thumb: thumb);
        if (path == null) continue;
        files[backupVaultMediaName(blob.id, thumb: thumb)] = path;
      }
    }
    return files;
  }
}

/// Background isolate entry point — must be top-level.
///
/// Writes the archive to [job]'s path one member at a time: a photo library
/// held whole, then again as the archive and as its bytes, ran a phone out of
/// memory. Members under `media/` and `vault_media/` are paths to read them
/// from (bytes, in tests); everything else is a structure to serialise — see
/// [backupMediaDirectory]. A failed write leaves no file behind.
///
/// The manifest, when present, is written last with a `checksums` map of
/// every other member's SHA-256, so a restore can tell a damaged archive from
/// a good one before writing anything. Additive: readers that predate it
/// ignore the field, which is why [backupFormatVersion] did not change.
void writeBackupZipIsolate((Map<String, Object>, String) job) {
  final (files, path) = job;
  final encoder = ZipFileEncoder()..create(path);
  try {
    final checksums = <String, String>{};
    for (final entry in files.entries) {
      if (entry.key == backupManifestFileName) continue;
      final value = entry.value;
      final List<int> bytes;
      if (value is String &&
          (entry.key.startsWith(backupVaultMediaDirectory) ||
              entry.key.startsWith(backupMediaDirectory))) {
        final file = File(value);
        // Purged since it was listed: left out, as a file never here is.
        if (!file.existsSync()) continue;
        bytes = file.readAsBytesSync();
      } else {
        bytes = entry.key.startsWith(backupMediaDirectory)
            ? value as List<int>
            : utf8.encode(jsonEncode(value));
      }
      checksums[entry.key] = sha256.convert(bytes).toString();
      encoder.addArchiveFile(ArchiveFile(entry.key, bytes.length, bytes));
    }
    final manifest = files[backupManifestFileName];
    if (manifest != null) {
      final bytes = utf8.encode(
        jsonEncode({...manifest as Map, 'checksums': checksums}),
      );
      encoder.addArchiveFile(
        ArchiveFile(backupManifestFileName, bytes.length, bytes),
      );
    }
    encoder.closeSync();
  } catch (_) {
    encoder.closeSync();
    File(path).deleteSync();
    rethrow;
  }
}

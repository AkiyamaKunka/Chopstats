/// Import › Choose File… (1.7.0): the system's file picker, several JSON
/// files at once. iOS: UIDocumentPickerViewController through the iCloud
/// Backup channel (ios/Runner/CloudBackupPlugin.swift pickFiles); Android:
/// the Storage Access Framework (MainActivity.kt, `dev.calorietracker/
/// files`). Both hand back COPIES in the app's own temporary folders, and
/// the caller deletes them after the import.
library;

import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import 'cloud_backup_channel.dart';

const String filesChannelName = 'dev.calorietracker/files';

/// What a pick gave: the copies' paths, how many were refused for size,
/// how many could not be copied at all, or that it was cancelled / is
/// unavailable / waits for an earlier pick.
class PickedFiles {
  const PickedFiles(this.paths,
      {this.cancelled = false,
      this.tooBig = 0,
      this.failed = 0,
      this.unavailable = false,
      this.busy = false});
  final List<String> paths;
  final bool cancelled;
  final int tooBig;

  /// Android: picked files that could not be read or copied (a cloud file
  /// that cannot be fetched now, a grant the provider refuses, a full
  /// disk), whatever their size.
  final int failed;
  final bool unavailable;

  /// An earlier pick still holds the system's file window (iOS: its picker
  /// is on screen; Android: its picker is, or its files are still being
  /// copied). Nothing was picked, and files can be opened here: it used to
  /// read as [unavailable], "Files could not be opened here" (r2native-2).
  final bool busy;
}

/// The iPhone's answer to a pick (ios/Runner/CloudBackupPlugin.swift
/// pickFiles: ok | cancelled | busy | unavailable) as a [PickedFiles].
PickedFiles pickedFilesFromCloud(CloudResult r) => switch (r.kind) {
      CloudResultKind.ok => PickedFiles(r.paths),
      CloudResultKind.cancelled => const PickedFiles([], cancelled: true),
      CloudResultKind.busy => const PickedFiles([], busy: true),
      _ => const PickedFiles([], unavailable: true),
    };

/// What was chosen in a picker whose call is gone: Android closed the app
/// while the picker was up, to free memory, and started it again for the
/// answer. It has to be chosen again: a photo for Leftovers (one for the
/// log is logged: system_photo_picker.dart), or a file for Import.
enum LatePick { photo, file }

/// The method that tells the restarted app of a [LatePick], by its name,
/// once; null when there is nothing to tell (MainActivity.kt).
const String takeLatePickMethod = 'takeLatePick';

/// The [LatePick] to tell the user of, once; null when there is none, and
/// on a build or phone that cannot say. Never throws.
Future<LatePick?> takeLatePick(
    {MethodChannel channel = const MethodChannel(filesChannelName)}) async {
  try {
    final name = await channel.invokeMethod<Object?>(takeLatePickMethod);
    return LatePick.values.where((p) => p.name == name).firstOrNull;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

abstract class FilePicker {
  Future<PickedFiles> pickJsonFiles();
}

class PlatformFilePicker implements FilePicker {
  const PlatformFilePicker(
      {this.ios = const ICloudTransport(),
      this.android = const MethodChannel(filesChannelName)});
  final BackupTransport ios;
  final MethodChannel android;

  @override
  Future<PickedFiles> pickJsonFiles() async {
    if (Platform.isIOS) return pickedFilesFromCloud(await ios.pickFiles());
    try {
      final r = await android.invokeMethod<Object?>('pickFiles');
      if (r is! Map) return const PickedFiles([], unavailable: true);
      return switch (r['status']) {
        'ok' => PickedFiles(
            [for (final p in (r['paths'] as List?) ?? const []) if (p is String) p],
            tooBig: (r['tooBig'] as num?)?.toInt() ?? 0,
            failed: (r['failed'] as num?)?.toInt() ?? 0),
        'cancelled' => const PickedFiles([], cancelled: true),
        'busy' => const PickedFiles([], busy: true),
        _ => const PickedFiles([], unavailable: true),
      };
    } on MissingPluginException {
      return const PickedFiles([], unavailable: true);
    } on PlatformException {
      return const PickedFiles([], unavailable: true);
    }
  }
}

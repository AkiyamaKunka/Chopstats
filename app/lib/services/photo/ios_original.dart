/// The original bytes of an iPhone photo whose name cannot be a file name.
///
/// photo_manager writes an original to a file before it hands it over, and
/// names that file after the photo (PMManager.m, makeAssetOutputPath): 64
/// characters for the photo's id and date, then the name it was saved
/// under. The phone's file system takes 255 characters and no "/", so a
/// photo with a longer name, or with a "/" in it, cannot be written, and
/// each read of it fails. A camera gives no such name, but an app that saves
/// a photo may choose any (PHAssetResourceCreationOptions.originalFilename).
library;

import 'package:flutter/services.dart'
    show MethodChannel, PlatformException, Uint8List;
import 'package:photo_manager/photo_manager.dart' show AssetEntity;

import 'photo_changes.dart' show photoChangesChannelName;

/// What photo_manager's 64 characters leave of a file name's 255. The file
/// system counts them as a Dart String does: an emoji is two or more.
const int _longestName = 191;

/// [photo]'s original bytes: photo_manager's, or, when it fails on a photo
/// whose name cannot be a file name, what PhotoKit answers to the same
/// request (ios/Runner/PhotoChangesPlugin.swift, originalBytes). Any other
/// failure is thrown as it came: a second request would fail as well, and
/// for an original still in iCloud it could take as long as the first.
Future<Uint8List?> iosOriginBytes(AssetEntity photo) async {
  try {
    return await photo.originBytes;
  } on PlatformException {
    final name = await photo.titleAsync;
    if (!name.contains('/') && name.length <= _longestName) rethrow;
    return await const MethodChannel(photoChangesChannelName)
        .invokeMethod<Uint8List>('originalBytes', {'id': photo.id});
  }
}

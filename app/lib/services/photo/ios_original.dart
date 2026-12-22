/// The original bytes of an iPhone photo whose name cannot be a file name.
///
/// photo_manager writes an original to a file before it hands it over, and
/// names that file after the photo (PMManager.m, makeAssetOutputPath): 64
/// characters for the photo's id and date, then the name it was saved
/// under. On the phone a file name has at most 255 characters, no "/" and
/// no character newer than its iOS, so a photo with any other name cannot
/// be written, and each read of it fails. A camera gives no such name, but
/// an app that saves a photo may choose any
/// (PHAssetResourceCreationOptions.originalFilename).
library;

import 'package:flutter/services.dart'
    show MethodChannel, PlatformException, Uint8List;
import 'package:photo_manager/photo_manager.dart' show AssetEntity;

import 'photo_changes.dart' show photoChangesChannelName;

/// Names a file can certainly have: plain ASCII and Chinese characters
/// without "/", at most the 191 that photo_manager's 64 leave of 255.
///
/// With any other character, only the file system can tell. iOS takes some
/// apart before they are counted: "é" is two, a Korean syllable two or
/// three. Others, such as a new emoji, are newer than the phone's iOS and
/// cannot be in a file name at all.
final RegExp _certainFileName = RegExp(r'^[ -.0-~一-龥]{0,191}$');

/// [photo]'s original bytes: photo_manager's, or, when it fails on a photo
/// whose name may be the reason, what PhotoKit answers to the same request
/// (ios/Runner/PhotoChangesPlugin.swift, originalBytes). Any other failure
/// is thrown as it came: a second request would fail as well, and for an
/// original still in iCloud it could take as long as the first.
Future<Uint8List?> iosOriginBytes(AssetEntity photo) async {
  try {
    return await photo.originBytes;
  } on PlatformException {
    if (_certainFileName.hasMatch(await photo.titleAsync)) rethrow;
    return await const MethodChannel(photoChangesChannelName)
        .invokeMethod<Uint8List>('originalBytes', {'id': photo.id});
  }
}

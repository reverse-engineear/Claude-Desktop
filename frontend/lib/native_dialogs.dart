import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

/// Bridge to the native Windows File Explorer style dialogs implemented in the
/// runner (IFileOpenDialog). On other platforms callers fall back to the
/// in-app picker.
class NativeDialogs {
  static const MethodChannel _channel = MethodChannel('claude_desktop_clone/native_dialogs');

  /// True when the native Windows file/folder dialogs are available.
  static bool get isSupported => !kIsWeb && Platform.isWindows;

  /// Opens the native Windows "Open" dialog.
  ///
  /// [filters] entries use the format `"Label|*.ext;*.ext2"`.
  /// Returns the selected absolute path, or `null` when the user cancels.
  static Future<String?> pickFile({
    String? title,
    String? initialPath,
    List<String>? filters,
  }) async {
    return _channel.invokeMethod<String>('pickFile', {
      'title': ?title,
      'initialPath': ?(initialPath != null && initialPath.isNotEmpty ? initialPath : null),
      'filters': ?filters,
    });
  }

  /// Opens the native Windows folder picker (File Explorer style).
  ///
  /// Returns the selected folder path, or `null` when the user cancels.
  static Future<String?> pickFolder({
    String? title,
    String? initialPath,
  }) async {
    return _channel.invokeMethod<String>('pickFolder', {
      'title': ?title,
      'initialPath': ?(initialPath != null && initialPath.isNotEmpty ? initialPath : null),
    });
  }
}

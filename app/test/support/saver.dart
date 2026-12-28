import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

class Saver extends FilePickerPlatform {
  Saver(this.where);

  final Uri? where;
  String? name;
  Uint8List? bytes;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    name = fileName;
    this.bytes = bytes;
    return where;
  }
}

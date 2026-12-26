import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

final class _CsvFile extends PlatformFile {
  _CsvFile(this.name, this.text);

  @override
  final String name;
  final String text;

  @override
  Uri get uri => Uri.parse('memory:$name');

  @override
  Future<Uint8List> readAsBytes() async => utf8.encode(text);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class NoPicker extends FilePickerPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw Exception('no portal on this computer');
}

class CsvPicker extends FilePickerPlatform {
  CsvPicker(this.name, this.rows);

  final String name;
  final List<String> rows;

  static void offer(String name, List<String> rows) =>
      FilePickerPlatform.instance = CsvPicker(name, rows);

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _CsvFile(name, rows.join('\n'));
}

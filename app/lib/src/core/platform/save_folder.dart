import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<String?> saveFolder() async {
  if (!Platform.isWindows) return null;
  try {
    return (await getApplicationDocumentsDirectory()).path;
  } catch (_) {
    return null;
  }
}

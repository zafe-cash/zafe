import 'dart:ffi';
import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:file_picker_linux/file_picker_linux.dart';
import 'package:file_picker_platform_interface/file_picker_platform_interface.dart';
import 'package:flutter/foundation.dart';

void useLinuxFileDialogs() {
  if (kIsWeb || !Platform.isLinux) return;
  FilePickerPlatform.instance = FilePickerLinux(client: PortalClient());
}

class PortalClient extends DBusClient {
  PortalClient({DBusAddress? address, void Function(bool)? setInspectable})
    : _setInspectable = setInspectable ?? _setProcessInspectable,
      super(address ?? _sessionBus());

  final void Function(bool) _setInspectable;
  int _calls = 0;

  @override
  Future<DBusMethodSuccessResponse> callMethod({
    String? destination,
    required DBusObjectPath path,
    String? interface,
    required String name,
    Iterable<DBusValue> values = const [],
    DBusSignature? replySignature,
    bool noReplyExpected = false,
    bool noAutoStart = false,
    bool allowInteractiveAuthorization = false,
  }) async {
    if (_calls++ == 0) _setInspectable(true);
    try {
      return await super.callMethod(
        destination: destination,
        path: path,
        interface: interface,
        name: name,
        values: values,
        replySignature: replySignature,
        noReplyExpected: noReplyExpected,
        noAutoStart: noAutoStart,
        allowInteractiveAuthorization: allowInteractiveAuthorization,
      );
    } finally {
      if (--_calls == 0) _setInspectable(false);
    }
  }
}

DBusAddress _sessionBus() {
  final environment = Platform.environment;
  return DBusAddress(
    environment['DBUS_SESSION_BUS_ADDRESS'] ??
        'unix:path=${environment['XDG_RUNTIME_DIR']}/bus',
  );
}

const _prSetDumpable = 4;

void _setProcessInspectable(bool inspectable) {
  DynamicLibrary.process().lookupFunction<
    Int32 Function(
      Int32,
      VarArgs<(UnsignedLong, UnsignedLong, UnsignedLong, UnsignedLong)>,
    ),
    int Function(int, int, int, int, int)
  >('prctl')(_prSetDumpable, inspectable ? 1 : 0, 0, 0, 0);
}

import 'dart:io';

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zafe/src/core/platform/linux_file_dialogs.dart';

void main() {
  test(
    'Zafe opens to the portal for the call and closes when it ends',
    () async {
      final seen = <bool>[];
      final client = PortalClient(
        address: DBusAddress(
          'unix:path=${Directory.systemTemp.path}/no-bus-here',
        ),
        setInspectable: seen.add,
      );
      await expectLater(
        client.callMethod(
          path: DBusObjectPath('/org/freedesktop/portal/desktop'),
          name: 'SaveFile',
        ),
        throwsA(anything),
      );
      expect(seen, [true, false]);
    },
  );
}

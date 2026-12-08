class RemoteMessage {
  const RemoteMessage();
}

class NotificationSettings {
  const NotificationSettings();
}

class FirebaseMessaging {
  FirebaseMessaging._();

  static final instance = FirebaseMessaging._();

  static void onBackgroundMessage(
    Future<void> Function(RemoteMessage message) handler,
  ) {}

  static Stream<RemoteMessage> get onMessage => const Stream.empty();

  Stream<String> get onRegistered => const Stream.empty();

  Future<void> register() async {}

  Future<NotificationSettings> requestPermission() async =>
      const NotificationSettings();
}

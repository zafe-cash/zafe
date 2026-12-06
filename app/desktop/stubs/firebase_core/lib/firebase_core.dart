class FirebaseApp {
  const FirebaseApp._();
}

class FirebaseOptions {
  const FirebaseOptions();
}

class Firebase {
  Firebase._();

  static List<FirebaseApp> get apps => const [];

  static Future<FirebaseApp> initializeApp({
    String? name,
    FirebaseOptions? options,
    String? demoProjectId,
  }) => Future.error(UnsupportedError('no Firebase on desktop'));
}

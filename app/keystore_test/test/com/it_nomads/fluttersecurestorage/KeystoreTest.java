package com.it_nomads.fluttersecurestorage;

import android.content.Context;
import java.security.KeyPair;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.Objects;
import java.util.Set;

public final class KeystoreTest {
    private static final String DATA = "FlutterSecureStorage";
    private static final String KEYS = "FlutterSecureKeyStorage";
    private static final String MARKERS = "FlutterSecureStorageConfiguration:FlutterSecureStorage";

    private interface Case {
        void run() throws Exception;
    }

    private static Context phone;
    private static FlutterSecureStorage app;

    public static void main(String[] args) {
        FakeKeystore.install();
        Map<String, Case> cases = new LinkedHashMap<>();
        cases.put("a fresh install stores and reads", KeystoreTest::freshInstall);
        cases.put("getKey says no once", () -> falseAnswer(true, false, 1));
        cases.put("getCertificate says no once", KeystoreTest::falseCertificate);
        cases.put("both say no once", () -> falseAnswer(true, true, 1));
        cases.put("getKey says no once, later in the launch", () -> falseAnswer(true, false, 2));
        cases.put("getKey says no all through a launch", KeystoreTest::falseLaunch);
        for (int i = 1; i <= 8; i++) {
            int lookup = i;
            cases.put("lookup " + i + " for the key is false", () -> oneFalseLookup(FakeKeystore.falseKeyAnswers, lookup));
            cases.put("lookup " + i + " for the certificate is false", () -> oneFalseLookup(FakeKeystore.falseCertificateAnswers, lookup));
        }
        for (int i = 1; i <= 4; i++) {
            int times = i;
            cases.put("the key can't be used " + i + " times", () -> busyKey(times));
        }
        cases.put("the key can't be used all through a launch", KeystoreTest::busyLaunch);
        cases.put("no certificate at all keeps reading and writing", KeystoreTest::noCertificate);
        cases.put("a key that is gone creates and deletes nothing", KeystoreTest::keyGone);
        cases.put("a wrapped key alone still blocks a new pair", KeystoreTest::wrappedKeyAlone);
        cases.put("values without their wrapped key get no new one", KeystoreTest::wrappedKeyGone);
        cases.put("a first launch cut short starts again", KeystoreTest::firstLaunchCutShort);
        cases.put("an unused pair without a certificate is replaced", KeystoreTest::unusedPair);
        cases.put("values from before the markers still open", KeystoreTest::noMarkers);
        int failed = 0;
        for (Map.Entry<String, Case> entry : cases.entrySet()) {
            FakeKeystore.reset();
            phone = new Context();
            try {
                entry.getValue().run();
                same(0, FakeKeystore.deleted, "keys deleted");
                System.out.println("ok      " + entry.getKey());
            } catch (Throwable e) {
                failed++;
                System.out.println("FAILED  " + entry.getKey() + ": " + e.getMessage());
            }
        }
        System.out.println((cases.size() - failed) + " passed, " + failed + " failed");
        System.exit(failed == 0 ? 0 : 1);
    }

    private static void freshInstall() throws Exception {
        launch();
        same(null, read("vault"), "an empty store");
        write("vault", "share");
        launch();
        same("share", read("vault"), "after a restart");
        same(1, FakeKeystore.created, "pairs made");
    }

    private static void falseAnswer(boolean key, boolean certificate, int lookup) throws Exception {
        storedShare();
        if (key) FakeKeystore.falseKeyAnswers.add(lookup);
        if (certificate) FakeKeystore.falseCertificateAnswers.add(lookup);
        fails(() -> read("vault"));
        same(1, FakeKeystore.created, "pairs made");
        same("share", read("vault"), "the next read");
        write("vault", "share 2");
        launch();
        same("share 2", read("vault"), "after a restart");
    }

    private static void falseCertificate() throws Exception {
        storedShare();
        FakeKeystore.falseCertificateAnswers.add(1);
        same("share", read("vault"), "the read itself");
        same(1, FakeKeystore.created, "pairs made");
        launch();
        same("share", read("vault"), "after a restart");
    }

    private static void falseLaunch() throws Exception {
        storedShare();
        for (int i = 1; i <= 50; i++) FakeKeystore.falseKeyAnswers.add(i);
        for (int i = 0; i < 3; i++) fails(() -> read("vault"));
        fails(() -> write("vault", "other"));
        same(1, FakeKeystore.created, "pairs made");
        FakeKeystore.answerTruthfully();
        launch();
        same("share", read("vault"), "the next launch");
    }

    private static void oneFalseLookup(Set<Integer> answers, int lookup) throws Exception {
        storedShare();
        Map<String, Object> keys = new HashMap<>(phone.files.get(KEYS).values);
        answers.add(lookup);
        String written = "share";
        for (int i = 0; i < 4; i++) {
            try {
                same(written, read("vault"), "a read");
                write("vault", "share " + i);
                written = "share " + i;
            } catch (Exception e) {
                same(1, FakeKeystore.created, "pairs made after an error");
            }
            launch();
        }
        same(written, read("vault"), "the last read");
        same(keys, phone.files.get(KEYS).values, "wrapped keys");
        same(1, FakeKeystore.created, "pairs made");
    }

    private static void busyKey(int times) throws Exception {
        storedShare();
        Map<String, Object> before = new HashMap<>(phone.files.get(KEYS).values);
        FakeKeystore.failingUnwraps = times;
        int errors = 0;
        while (FakeKeystore.failingUnwraps > 0) {
            try {
                same("share", read("vault"), "a read");
            } catch (Exception e) {
                errors++;
            }
            same(before, phone.files.get(KEYS).values, "wrapped keys");
            if (errors > times) throw new AssertionError("never recovers");
        }
        same("share", read("vault"), "the next read");
        write("vault", "share 2");
        launch();
        same("share 2", read("vault"), "after a restart");
        same(1, FakeKeystore.created, "pairs made");
    }

    private static void busyLaunch() throws Exception {
        storedShare();
        Map<String, Object> before = stored();
        FakeKeystore.failingUnwraps = 1000;
        for (int i = 0; i < 3; i++) fails(() -> read("vault"));
        fails(() -> write("vault", "other"));
        same(before, stored(), "what is stored");
        FakeKeystore.answerTruthfully();
        launch();
        same("share", read("vault"), "the next launch");
        same(1, FakeKeystore.created, "pairs made");
    }

    private static void noCertificate() throws Exception {
        storedShare();
        FakeKeystore.hasNoCertificates = true;
        same("share", read("vault"), "the read");
        write("vault", "share 2");
        launch();
        same("share 2", read("vault"), "after a restart");
        same(1, FakeKeystore.created, "pairs made");
    }

    private static void keyGone() throws Exception {
        storedShare();
        Map<String, KeyPair> pairs = new HashMap<>(FakeKeystore.pairs);
        FakeKeystore.pairs.clear();
        Map<String, Object> before = stored();
        for (int i = 0; i < 2; i++) {
            fails(() -> read("vault"));
            launch();
        }
        same(before, stored(), "what is stored");
        same(1, FakeKeystore.created, "pairs made");
        FakeKeystore.pairs.putAll(pairs);
        same("share", read("vault"), "once the key is back");
    }

    private static void wrappedKeyAlone() throws Exception {
        storedShare();
        phone.files.get(DATA).values.clear();
        FakeKeystore.falseKeyAnswers.add(1);
        fails(() -> read("vault"));
        same(1, FakeKeystore.created, "pairs made");
        write("vault", "new share");
        launch();
        same("new share", read("vault"), "after a restart");
    }

    private static void wrappedKeyGone() throws Exception {
        storedShare();
        Map<String, Object> keys = phone.files.get(KEYS).values;
        Map<String, Object> wrapped = new HashMap<>(keys);
        keys.clear();
        fails(() -> read("vault"));
        fails(() -> write("vault", "other"));
        same(Map.of(), keys, "wrapped keys");
        keys.putAll(wrapped);
        launch();
        same("share", read("vault"), "once the wrapped key is back");
    }

    private static void firstLaunchCutShort() throws Exception {
        storedShare();
        phone.files.get(DATA).values.clear();
        phone.files.get(KEYS).values.clear();
        FakeKeystore.pairs.clear();
        same(false, phone.files.get(MARKERS).values.isEmpty(), "no markers");
        write("vault", "share");
        launch();
        same("share", read("vault"), "after a restart");
    }

    private static void unusedPair() throws Exception {
        storedShare();
        phone.files.clear();
        FakeKeystore.hasNoCertificates = true;
        launch();
        write("vault", "share");
        launch();
        same("share", read("vault"), "after a restart");
        same(2, FakeKeystore.created, "pairs made");
    }

    private static void noMarkers() throws Exception {
        storedShare();
        phone.files.get(MARKERS).values.clear();
        same("share", read("vault"), "the read");
        same(1, FakeKeystore.created, "pairs made");
    }

    private static void storedShare() throws Exception {
        launch();
        write("vault", "share");
        launch();
        FakeKeystore.answerTruthfully();
    }

    private static Map<String, Object> stored() {
        Map<String, Object> all = new HashMap<>();
        phone.files.forEach((name, file) -> {
            if (!file.values.isEmpty()) all.put(name, new HashMap<>(file.values));
        });
        return all;
    }

    private static void launch() {
        app = new FlutterSecureStorage(phone);
    }

    private static FlutterSecureStorageConfig config() {
        return new FlutterSecureStorageConfig(Map.of(
                "resetOnError", "false",
                "migrateOnAlgorithmChange", "true",
                "keyCipherAlgorithm", "RSA_ECB_OAEPwithSHA_256andMGF1Padding",
                "storageCipherAlgorithm", "AES_GCM_NoPadding"));
    }

    private static String read(String key) throws Exception {
        Answer<Void> opened = new Answer<>();
        app.initialize(config(), opened);
        opened.get();
        Answer<String> value = new Answer<>();
        app.read(app.addPrefixToKey(key), value);
        return value.get();
    }

    private static void write(String key, String value) throws Exception {
        Answer<Void> opened = new Answer<>();
        app.initialize(config(), opened);
        opened.get();
        Answer<Void> written = new Answer<>();
        app.write(app.addPrefixToKey(key), value, written);
        written.get();
    }

    private static void fails(Case act) {
        try {
            act.run();
        } catch (Exception e) {
            return;
        }
        throw new AssertionError("expected an error, got an answer");
    }

    private static void same(Object expected, Object actual, String what) {
        if (!Objects.equals(expected, actual)) {
            throw new AssertionError(what + ": expected " + expected + ", got " + actual);
        }
    }

    private static final class Answer<T> implements SecurePreferencesCallback<T> {
        private T value;
        private Exception error;

        @Override
        public void onSuccess(T value) {
            this.value = value;
        }

        @Override
        public void onError(Exception error) {
            this.error = error;
        }

        T get() throws Exception {
            if (error != null) throw error;
            return value;
        }
    }
}

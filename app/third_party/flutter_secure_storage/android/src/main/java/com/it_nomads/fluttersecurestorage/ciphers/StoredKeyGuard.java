package com.it_nomads.fluttersecurestorage.ciphers;

import android.content.Context;
import android.content.SharedPreferences;

import com.it_nomads.fluttersecurestorage.FlutterSecureStorageConfig;

import java.security.KeyStoreException;
import java.util.Map;

/**
 * Zafe patch (flutter_secure_storage#1298). Android's Keystore can answer "no such key" when it
 * merely failed to look, so a missing key is only taken at its word while nothing depends on it.
 */
final class StoredKeyGuard {

    private StoredKeyGuard() {}

    static void requireNothingStored(Context context, FlutterSecureStorageConfig config) throws KeyStoreException {
        if (isAnythingStored(context, config)) {
            throw new KeyStoreException("Keystore has no key for the stored data. Nothing was changed; try again.");
        }
    }

    static void requireNoValues(Context context, FlutterSecureStorageConfig config) throws KeyStoreException {
        if (hasValues(context, config)) {
            throw new KeyStoreException("The key for the stored data is missing. Nothing was changed; try again.");
        }
    }

    static boolean isAnythingStored(Context context, FlutterSecureStorageConfig config) {
        SharedPreferences wrappedKeys = context.getSharedPreferences(
                config.getEffectiveKeyStoragePrefsName(), Context.MODE_PRIVATE);
        return !wrappedKeys.getAll().isEmpty() || hasValues(context, config);
    }

    private static boolean hasValues(Context context, FlutterSecureStorageConfig config) {
        SharedPreferences values = context.getSharedPreferences(
                config.getEffectiveDataPrefsName(), Context.MODE_PRIVATE);
        for (Map.Entry<String, ?> entry : values.getAll().entrySet()) {
            if (entry.getValue() instanceof String
                    && entry.getKey().contains(config.getSharedPreferencesKeyPrefix())) {
                return true;
            }
        }
        return false;
    }
}

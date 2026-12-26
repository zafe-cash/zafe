package android.content;

import java.util.HashMap;
import java.util.Map;
import java.util.Set;

public class MemoryPreferences implements SharedPreferences, SharedPreferences.Editor {
    public final Map<String, Object> values = new HashMap<>();

    @Override
    public Map<String, ?> getAll() {
        return new HashMap<>(values);
    }

    @Override
    public String getString(String key, String fallback) {
        return (String) values.getOrDefault(key, fallback);
    }

    @Override
    @SuppressWarnings("unchecked")
    public Set<String> getStringSet(String key, Set<String> fallback) {
        return (Set<String>) values.getOrDefault(key, fallback);
    }

    @Override
    public int getInt(String key, int fallback) {
        return (Integer) values.getOrDefault(key, fallback);
    }

    @Override
    public long getLong(String key, long fallback) {
        return (Long) values.getOrDefault(key, fallback);
    }

    @Override
    public float getFloat(String key, float fallback) {
        return (Float) values.getOrDefault(key, fallback);
    }

    @Override
    public boolean getBoolean(String key, boolean fallback) {
        return (Boolean) values.getOrDefault(key, fallback);
    }

    @Override
    public boolean contains(String key) {
        return values.containsKey(key);
    }

    @Override
    public Editor edit() {
        return this;
    }

    @Override
    public void registerOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener listener) {}

    @Override
    public void unregisterOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener listener) {}

    private Editor put(String key, Object value) {
        values.put(key, value);
        return this;
    }

    @Override
    public Editor putString(String key, String value) {
        return put(key, value);
    }

    @Override
    public Editor putStringSet(String key, Set<String> value) {
        return put(key, value);
    }

    @Override
    public Editor putInt(String key, int value) {
        return put(key, value);
    }

    @Override
    public Editor putLong(String key, long value) {
        return put(key, value);
    }

    @Override
    public Editor putFloat(String key, float value) {
        return put(key, value);
    }

    @Override
    public Editor putBoolean(String key, boolean value) {
        return put(key, value);
    }

    @Override
    public Editor remove(String key) {
        values.remove(key);
        return this;
    }

    @Override
    public Editor clear() {
        values.clear();
        return this;
    }

    @Override
    public boolean commit() {
        return true;
    }

    @Override
    public void apply() {}
}

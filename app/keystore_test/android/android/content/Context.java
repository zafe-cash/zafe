package android.content;

import android.content.res.Configuration;
import android.content.res.Resources;
import java.util.HashMap;
import java.util.Map;

public class Context {
    public static final int MODE_PRIVATE = 0;
    public final Map<String, MemoryPreferences> files = new HashMap<>();

    public Context getApplicationContext() {
        return this;
    }

    public String getPackageName() {
        return "cash.zafe.test";
    }

    public Resources getResources() {
        return new Resources();
    }

    public Context createConfigurationContext(Configuration configuration) {
        return this;
    }

    public Object getSystemService(String name) {
        return null;
    }

    public SharedPreferences getSharedPreferences(String name, int mode) {
        return files.computeIfAbsent(name, n -> new MemoryPreferences());
    }
}

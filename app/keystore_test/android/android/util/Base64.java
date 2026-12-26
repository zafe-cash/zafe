package android.util;

public class Base64 {
    public static String encodeToString(byte[] input, int flags) {
        return java.util.Base64.getMimeEncoder().encodeToString(input);
    }

    public static byte[] decode(String text, int flags) {
        return java.util.Base64.getMimeDecoder().decode(text);
    }
}

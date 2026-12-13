package io.beamlisp.android;

import java.nio.charset.StandardCharsets;

public class BlBridge {
    public static native void nativeRegister();
    public static native boolean nativeEmit(String tag, byte[] json);

    public static byte[] callBytes(byte[] req) {
        return "{\"ok\":true}".getBytes(StandardCharsets.UTF_8);
    }

    public static boolean emit(String tag, String json) {
        try {
            return nativeEmit(tag, json.getBytes(StandardCharsets.UTF_8));
        } catch (Throwable t) {
            return false;
        }
    }
}

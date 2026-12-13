package io.beamlisp.android;

import android.content.Context;
import android.util.Log;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.concurrent.atomic.AtomicInteger;

public class EnchantHost {
    private static final String TAG = "LoomuxEnchant";
    private static final AtomicBoolean BOOTED = new AtomicBoolean(false);
    private static final AtomicBoolean READY = new AtomicBoolean(false);
    private static final AtomicInteger REQ_SEQ = new AtomicInteger(1);
    private static volatile String FILES_DIR = "";
    private static volatile String LAST_STATUS_SNAP = "{}";

    private static final ConcurrentHashMap<String, ReplWaiter> WAITERS = new ConcurrentHashMap<>();

    private static class ReplWaiter {
        final CountDownLatch latch = new CountDownLatch(1);
        volatile String result = "";
    }

    static {
        try {
            System.loadLibrary("enchant_android");
        } catch (Throwable t) {
            Log.e(TAG, "Failed to load libenchant_android.so: " + t.getMessage());
        }
    }

    public static native void nativeRegisterUi();
    public static native boolean nativeStartImage(String filesDir, byte[] ecimg, String appNs);

    public static void bootIfNeeded(Context ctx) {
        if (ctx != null && ctx.getFilesDir() != null) {
            FILES_DIR = ctx.getFilesDir().getAbsolutePath();
        }
        if (!BOOTED.compareAndSet(false, true)) return;
        try {
            BlBridge.nativeRegister();
            nativeRegisterUi();
            byte[] img = readAsset(ctx, "loomux.ecimg");
            if (img != null && img.length > 0) {
                boolean ok = nativeStartImage(FILES_DIR, img, "loomux.mobile");
                Log.i(TAG, "nativeStartImage ok=" + ok + " bytes=" + img.length);
            }
        } catch (Throwable t) {
            Log.e(TAG, "bootIfNeeded failed: " + t.getMessage());
        }
    }

    public static boolean isReady() {
        return READY.get();
    }

    public static String getLastStatusSnap() {
        return LAST_STATUS_SNAP;
    }

    private static String rpcSync(String tag, JSONObject payload, long timeoutMs) {
        if (!READY.get()) {
            return "error: enchant-android runtime still booting";
        }
        String id = String.valueOf(REQ_SEQ.getAndIncrement());
        ReplWaiter w = new ReplWaiter();
        WAITERS.put(id, w);
        try {
            payload.put("id", id);
            if (!BlBridge.emit(tag, payload.toString())) {
                WAITERS.remove(id);
                return "error: event queue not ready";
            }
            if (w.latch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
                return w.result;
            }
            WAITERS.remove(id);
            return "error: local eval timed out";
        } catch (Exception e) {
            WAITERS.remove(id);
            return "error: " + e.getMessage();
        }
    }

    public static String evalLocalSync(String code) {
        try {
            JSONObject req = new JSONObject();
            req.put("code", code == null ? "" : code);
            return rpcSync("repl", req, 2500);
        } catch (Exception e) {
            return "error: " + e.getMessage();
        }
    }

    public static String evalCellSync(String code) {
        try {
            JSONObject req = new JSONObject();
            req.put("code", code == null ? "" : code);
            return rpcSync("eval_cell", req, 4000);
        } catch (Exception e) {
            return "{\"ok\":false,\"error\":\"" + e.getMessage() + "\"}";
        }
    }

    public static String classifyLocalSync(String text) {
        try {
            JSONObject req = new JSONObject();
            req.put("text", text == null ? "" : text);
            return rpcSync("classify", req, 1500);
        } catch (Exception e) {
            return "{\"requires_biometric\":false,\"route\":\"copilot\"}";
        }
    }

    public static void syncInitEc(String src) {
        if (!READY.get() || src == null || src.isEmpty()) return;
        BlBridge.emit("sync_init", src);
    }

    public static String drainPendingDatomsSync() {
        if (!READY.get()) return "[]";
        String id = String.valueOf(REQ_SEQ.getAndIncrement());
        ReplWaiter w = new ReplWaiter();
        WAITERS.put(id, w);
        try {
            if (!BlBridge.emit("drain_datoms", id)) {
                WAITERS.remove(id);
                return "[]";
            }
            if (w.latch.await(1500, TimeUnit.MILLISECONDS)) {
                return w.result;
            }
            WAITERS.remove(id);
            return "[]";
        } catch (Exception e) {
            WAITERS.remove(id);
            return "[]";
        }
    }

    // Called from libenchant_android.so via JNI
    public static void setRootJsonBytes(byte[] keyBytes, byte[] jsonBytes) {
        String key = new String(keyBytes, StandardCharsets.UTF_8);
        String json = new String(jsonBytes, StandardCharsets.UTF_8);
        if ("boot".equals(key)) {
            READY.set(true);
            if (FILES_DIR != null && !FILES_DIR.isEmpty()) {
                BlBridge.emit("init_dir", FILES_DIR);
            }
            Log.i(TAG, "Enchant on-device runtime ready: " + json);
        } else if ("status_snap".equals(key)) {
            LAST_STATUS_SNAP = json;
        } else if ("repl_result".equals(key)) {
            try {
                JSONObject o = new JSONObject(json);
                String id = o.optString("id", "");
                String res = o.optString("result", "");
                ReplWaiter w = WAITERS.remove(id);
                if (w != null) {
                    w.result = res;
                    w.latch.countDown();
                }
            } catch (Exception e) {
                Log.e(TAG, "repl_result parse error: " + e.getMessage());
            }
        }
    }

    public static void setThemeBytes(byte[] themeBytes) {
        // Optional native theme hook
    }

    public static byte[] uiCallBytes(byte[] req) {
        return "{\"ok\":true}".getBytes(StandardCharsets.UTF_8);
    }

    private static byte[] readAsset(Context ctx, String name) {
        try (InputStream in = ctx.getAssets().open(name)) {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) bos.write(buf, 0, n);
            return bos.toByteArray();
        } catch (Exception e) {
            Log.e(TAG, "readAsset(" + name + ") failed: " + e.getMessage());
            return null;
        }
    }
}

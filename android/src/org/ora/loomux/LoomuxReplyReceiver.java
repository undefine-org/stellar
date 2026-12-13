package org.ora.loomux;

import android.app.Notification;
import android.app.NotificationManager;
import android.app.RemoteInput;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.Bundle;

import io.beamlisp.android.BlBridge;
import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.nio.charset.StandardCharsets;

public class LoomuxReplyReceiver extends BroadcastReceiver {
    public static final String ACTION_INLINE_REPLY = "org.ora.loomux.INLINE_REPLY";
    public static final String ACTION_QUICK_KEY = "org.ora.loomux.QUICK_KEY";
    public static final String KEY_TEXT_REPLY = "key_text_reply";
    public static final String EXTRA_KIND = "kind";       // "session" | "inbox"
    public static final String EXTRA_TARGET = "target";   // pane_id or message_id
    public static final String EXTRA_KEY = "key";         // e.g. "y\r" or "\u001b"
    public static final String EXTRA_NOTIFY_ID = "notify_id";
    public static final String EXTRA_LABEL = "label";

    @Override
    public void onReceive(Context ctx, Intent intent) {
        if (intent == null) return;
        String action = intent.getAction();
        String kind = intent.getStringExtra(EXTRA_KIND);
        String target = intent.getStringExtra(EXTRA_TARGET);
        String label = intent.getStringExtra(EXTRA_LABEL);
        int notifyId = intent.getIntExtra(EXTRA_NOTIFY_ID, 0);

        String replyText = null;
        if (ACTION_INLINE_REPLY.equals(action)) {
            Bundle remoteInput = RemoteInput.getResultsFromIntent(intent);
            if (remoteInput != null) {
                CharSequence cs = remoteInput.getCharSequence(KEY_TEXT_REPLY);
                if (cs != null) replyText = cs.toString();
            }
        } else if (ACTION_QUICK_KEY.equals(action)) {
            replyText = intent.getStringExtra(EXTRA_KEY);
        }

        if (replyText == null || target == null) return;

        final PendingResult pr = goAsync();
        final String finalText = replyText;
        final boolean isQuick = ACTION_QUICK_KEY.equals(action);
        new Thread(() -> {
            try {
                SharedPreferences prefs = ctx.getSharedPreferences(MainActivity.PREFS, Context.MODE_PRIVATE);
                String baseUrl = prefs.getString(MainActivity.KEY_URL, "").trim();
                if (baseUrl.isEmpty()) return;
                while (baseUrl.endsWith("/")) baseUrl = baseUrl.substring(0, baseUrl.length() - 1);

                JSONObject payload = new JSONObject();
                if ("inbox".equals(kind)) {
                    payload.put("op", "inbox-reply");
                    payload.put("reply_to", target);
                    payload.put("body", finalText);
                } else {
                    payload.put("op", "send-keys");
                    payload.put("target", target);
                    payload.put("host", "local");
                    payload.put("text", finalText);
                    payload.put("enter", !isQuick);
                }

                boolean sent = false;
                boolean offline = false;
                try {
                    sent = deliver(baseUrl, payload);
                } catch (java.net.ConnectException | java.net.UnknownHostException | java.net.NoRouteToHostException e) {
                    offline = true;
                } catch (Exception ignored) {
                    // A timeout after writing may mean the action already ran.
                }

                NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
                if (sent) {
                    if (nm != null && notifyId > 0) {
                        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                                ? new Notification.Builder(ctx, LoomuxNotifyService.CH_STATUS)
                                : new Notification.Builder(ctx);
                        Notification done = b.setSmallIcon(R.drawable.ic_stat_loomux)
                                .setContentTitle("✓ Sent" + (label != null ? " to " + label : ""))
                                .setContentText(isQuick ? "Action delivered" : finalText)
                                .setTimeoutAfter(2500)
                                .setAutoCancel(true)
                                .build();
                        nm.notify(notifyId, done);
                    }
                } else if (isQuick || !offline) {
                    if (nm != null && notifyId > 0) {
                        nm.notify(notifyId, new Notification.Builder(ctx, LoomuxNotifyService.CH_STATUS)
                                .setSmallIcon(R.drawable.ic_stat_loomux)
                                .setContentTitle("Delivery not confirmed")
                                .setContentText("Check Loomux before trying again.")
                                .setAutoCancel(true).build());
                    }
                } else {
                    // Offline-first: queue inside Enchant runtime + durable prefs for auto-flush on reconnect
                    try { BlBridge.emit("enqueue", payload.toString()); } catch (Throwable ignored2) {}
                    try {
                        String rawQ = prefs.getString("offline_queue", "[]");
                        JSONArray arr = new JSONArray(rawQ);
                        arr.put(payload.toString());
                        prefs.edit().putString("offline_queue", arr.toString()).apply();
                    } catch (Exception ignored3) {}
                    if (nm != null && notifyId > 0) {
                        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                                ? new Notification.Builder(ctx, LoomuxNotifyService.CH_STATUS)
                                : new Notification.Builder(ctx);
                        Notification queued = b.setSmallIcon(R.drawable.ic_stat_loomux)
                                .setContentTitle("⏳ Queued offline" + (label != null ? " · " + label : ""))
                                .setContentText("Will deliver automatically when Tailnet reconnects")
                                .setTimeoutAfter(4000)
                                .setAutoCancel(true)
                                .build();
                        nm.notify(notifyId, queued);
                    }
                }
            } catch (Exception ignored) {
            } finally {
                pr.finish();
            }
        }).start();
    }

    // Keep the persisted queue compatible with the old inbox-reply payload.
    static boolean deliver(String baseUrl, JSONObject payload) throws Exception {
        String path = "/api/action";
        if ("inbox-reply".equals(payload.optString("op"))) {
            String id = payload.getString("reply_to");
            payload = new JSONObject().put("op", "thread/reply").put("msg-id", id)
                    .put("thread-id", id).put("text", payload.getString("body"));
            path = "/api/tailnet/action?format=json";
        }
        HttpURLConnection conn = (HttpURLConnection) new URL(baseUrl + path).openConnection();
        try {
            conn.setConnectTimeout(4000);
            conn.setReadTimeout(4000);
            conn.setRequestMethod("POST");
            conn.setRequestProperty("Content-Type", "application/json");
            conn.setDoOutput(true);
            byte[] bytes = payload.toString().getBytes(StandardCharsets.UTF_8);
            conn.setFixedLengthStreamingMode(bytes.length);
            try (OutputStream os = conn.getOutputStream()) { os.write(bytes); }
            if (conn.getResponseCode() != 200) return false;
            StringBuilder body = new StringBuilder();
            try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                    conn.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = reader.readLine()) != null) body.append(line);
            }
            return new JSONObject(body.toString()).optBoolean("ok", false);
        } finally {
            conn.disconnect();
        }
    }
}

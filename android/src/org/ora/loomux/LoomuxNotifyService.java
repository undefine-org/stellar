package org.ora.loomux;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.RemoteInput;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.graphics.Color;
import android.graphics.drawable.Icon;
import android.os.Build;
import android.os.BatteryManager;
import android.os.IBinder;
import android.os.VibrationEffect;
import android.os.Vibrator;

import io.beamlisp.android.BlBridge;
import io.beamlisp.android.EnchantHost;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.HashSet;
import java.util.Set;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

public class LoomuxNotifyService extends Service {
    public static final String CH_STATUS = "loomux_status";
    public static final String CH_INPUT = "loomux_input";
    public static final String CH_INBOX = "loomux_inbox";
    private static final int FG_NOTIFY_ID = 1001;

    private ScheduledExecutorService scheduler;
    private final Set<String> alertedInputIds = new HashSet<>();
    private final Set<String> seenInboxIds = new HashSet<>();
    private boolean inboxSeeded = false;
    private long lastInitSyncMs = 0;

    public static void ensureChannels(Context ctx) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationManager nm = (NotificationManager) ctx.getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        NotificationChannel status = new NotificationChannel(
                CH_STATUS, "Loomux Connection", NotificationManager.IMPORTANCE_MIN);
        status.setDescription("Silent background status while connected to your workstation");
        status.setShowBadge(false);
        nm.createNotificationChannel(status);

        NotificationChannel input = new NotificationChannel(
                CH_INPUT, "Agent Needs Input", NotificationManager.IMPORTANCE_HIGH);
        input.setDescription("Alerts when Claude, Codex, Gemini, or Agy is waiting for your input");
        input.enableLights(true);
        input.setLightColor(Color.parseColor("#FF5500"));
        input.enableVibration(true);
        nm.createNotificationChannel(input);

        NotificationChannel inbox = new NotificationChannel(
                CH_INBOX, "Station Inbox", NotificationManager.IMPORTANCE_DEFAULT);
        inbox.setDescription("New Station messages and handoffs");
        inbox.enableVibration(true);
        nm.createNotificationChannel(inbox);
    }

    @Override
    public void onCreate() {
        super.onCreate();
        ensureChannels(this);
        EnchantHost.bootIfNeeded(this);
        startForegroundSafe(buildStatusNotification("Connecting to workstation..."));
        scheduler = Executors.newSingleThreadScheduledExecutor();
        scheduler.scheduleWithFixedDelay(this::pollOnce, 1, 5, TimeUnit.SECONDS);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && "TEST_NOTIFY".equals(intent.getAction())) {
            postAlert(CH_INPUT, 9999, "Loomux Notifications Ready",
                    "Reply from notifications or tap to review the live session.",
                    "inbox", null, null, null);
        } else if (intent != null && "SYNC_NOW".equals(intent.getAction())) {
            lastInitSyncMs = 0;
            if (scheduler != null) scheduler.execute(this::pollOnce);
        }
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (scheduler != null) {
            scheduler.shutdownNow();
            scheduler = null;
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    private void startForegroundSafe(Notification n) {
        if (Build.VERSION.SDK_INT >= 29) {
            startForeground(FG_NOTIFY_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
        } else {
            startForeground(FG_NOTIFY_ID, n);
        }
    }

    private Notification buildStatusNotification(String subtitle) {
        Intent i = new Intent(this, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        PendingIntent pi = PendingIntent.getActivity(
                this, 0, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CH_STATUS)
                : new Notification.Builder(this);
        return b.setSmallIcon(R.drawable.ic_stat_loomux)
                .setContentTitle("Loomux")
                .setContentText(subtitle)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setContentIntent(pi)
                .build();
    }

    private void pollOnce() {
        SharedPreferences prefs = getSharedPreferences(MainActivity.PREFS, MODE_PRIVATE);
        String baseUrl = prefs.getString(MainActivity.KEY_URL, "").trim();
        if (baseUrl.isEmpty()) return;
        while (baseUrl.endsWith("/")) baseUrl = baseUrl.substring(0, baseUrl.length() - 1);

        HttpURLConnection conn = null;
        try {
            URL url = new URL(baseUrl + "/api/status");
            conn = (HttpURLConnection) url.openConnection();
            conn.setConnectTimeout(3500);
            conn.setReadTimeout(3500);
            conn.setRequestMethod("GET");
            if (conn.getResponseCode() != 200) return;

            StringBuilder sb = new StringBuilder();
            try (BufferedReader br = new BufferedReader(new InputStreamReader(conn.getInputStream(), "UTF-8"))) {
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
            }
            JSONObject root = new JSONObject(sb.toString());
            // Mirror live snapshot into on-device libenchant_android.so REPL state
            try {
                root.put("url", baseUrl);
                BlBridge.emit("sync", root.toString());
            } catch (Throwable ignored) {}
            flushOfflineQueue(baseUrl);
            flushPendingDatoms(baseUrl);
            syncInitEcIfNeeded(baseUrl);
            pollPhonePeer(baseUrl);
            processStatus(root);
        } catch (Exception ignored) {
            LoomuxWidgetProvider.updateAll(this, 0, 0, 0, "Offline — Enchant local ready", false);
        } finally {
            if (conn != null) conn.disconnect();
        }
    }


    private void flushOfflineQueue(String baseUrl) {
        try {
            SharedPreferences prefs = getSharedPreferences(MainActivity.PREFS, Context.MODE_PRIVATE);
            String rawQ = prefs.getString("offline_queue", "[]");
            JSONArray arr = new JSONArray(rawQ);
            if (arr.length() == 0) return;
            JSONArray remaining = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                String payloadStr = arr.optString(i, "");
                if (payloadStr.isEmpty()) continue;
                try {
                    JSONObject payload = new JSONObject(payloadStr);
                    // Older versions queued raw approval keys. Never replay them
                    // into a prompt that could have changed while disconnected.
                    if ("send-keys".equals(payload.optString("op")) && !payload.optBoolean("enter", true)) continue;
                    if (!LoomuxReplyReceiver.deliver(baseUrl, payload)) remaining.put(payloadStr);
                } catch (Exception e) {
                    remaining.put(payloadStr);
                }
            }
            prefs.edit().putString("offline_queue", remaining.toString()).apply();
            if (remaining.length() == 0) {
                try { BlBridge.emit("drain_queue", ""); } catch (Throwable ignored) {}
            }
        } catch (Exception ignored) {}
    }

    private void processStatus(JSONObject root) {
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        JSONArray sessions = root.optJSONArray("sessions");
        Set<String> currentNeedsInput = new HashSet<>();
        int totalSessions = sessions != null ? sessions.length() : 0;

        if (sessions != null) {
            for (int i = 0; i < sessions.length(); i++) {
                JSONObject s = sessions.optJSONObject(i);
                if (s == null) continue;
                String id = String.valueOf(s.opt("id"));
                boolean needsInput = s.optBoolean("needs_input", false);
                if (needsInput) {
                    currentNeedsInput.add(id);
                    if (!alertedInputIds.contains(id)) {
                        alertedInputIds.add(id);
                        String title = s.optString("title", "Agent");
                        String harness = s.optString("harness", "");
                        String project = s.optString("project", "");
                        String summary = s.optString("summary", "");
                        String watchdog = s.optString("watchdog_reason", "");
                        String preview = s.optString("preview", "Waiting for your reply");
                        String body = !summary.isEmpty() ? ("✦ " + summary) : preview;
                        if (body.isEmpty()) body = "Tap to open terminal or reply directly";
                        String prefix = "stuck".equals(watchdog) ? "⚠ Stuck: " : "⚡ Needs input: ";
                        String label = harness.isEmpty() ? title : (title + " · " + harness);
                        if (!project.isEmpty() && !label.contains(project)) label = label + " (" + project + ")";
                        JSONArray chips = s.optJSONArray("chips");
                        postAlert(CH_INPUT, 2000 + Math.abs(id.hashCode() % 1000),
                                prefix + label, body,
                                "session:" + id, "session", id, title, chips);
                    }
                }
            }
        }
        Set<String> resolved = new HashSet<>();
        for (String oldId : alertedInputIds) {
            if (!currentNeedsInput.contains(oldId)) {
                resolved.add(oldId);
                nm.cancel(2000 + Math.abs(oldId.hashCode() % 1000));
            }
        }
        alertedInputIds.removeAll(resolved);

        JSONArray inbox = root.optJSONArray("inbox");
        int unreadCount = 0;
        if (inbox != null) {
            for (int i = 0; i < inbox.length(); i++) {
                JSONObject m = inbox.optJSONObject(i);
                if (m == null) continue;
                String mid = m.optString("id", "");
                boolean unread = m.optBoolean("unread", false);
                if (unread) unreadCount++;
                if (mid.isEmpty()) continue;
                if (!inboxSeeded) {
                    seenInboxIds.add(mid);
                } else if (unread && !seenInboxIds.contains(mid)) {
                    seenInboxIds.add(mid);
                    String from = m.optString("from", "Station");
                    String title = m.optString("title", "New message");
                    postAlert(CH_INBOX, 3000 + Math.abs(mid.hashCode() % 1000),
                            "Station · " + from, title,
                            "inbox", "inbox", mid, from);
                }
            }
            inboxSeeded = true;
        }

        String host = root.optString("host", "workstation");
        String summary = totalSessions + " active"
                + (currentNeedsInput.isEmpty() ? "" : " · " + currentNeedsInput.size() + " waiting")
                + (unreadCount > 0 ? " · " + unreadCount + " inbox" : "");
        nm.notify(FG_NOTIFY_ID, buildStatusNotification(host + " — " + summary));
        String topHeadline = "";
        if (sessions != null) {
            for (int i = 0; i < sessions.length(); i++) {
                JSONObject s = sessions.optJSONObject(i);
                if (s != null && s.optBoolean("needs_input", false)) {
                    String sm = s.optString("summary", "");
                    topHeadline = s.optString("title", "Agent") + (sm.isEmpty() ? "" : (": " + sm));
                    break;
                }
            }
        }
        LoomuxWidgetProvider.updateAll(this, currentNeedsInput.size(), totalSessions, unreadCount, topHeadline, true);
        if (LoomuxOverlayService.running) {
            Intent ov = new Intent(this, LoomuxOverlayService.class);
            ov.setAction(LoomuxOverlayService.ACTION_UPDATE);
            ov.putExtra(LoomuxOverlayService.EXTRA_BLOCKED, currentNeedsInput.size());
            ov.putExtra(LoomuxOverlayService.EXTRA_INBOX, unreadCount);
            startService(ov);
        }
    }

    private void postAlert(String channelId, int notifyId, String title, String body,
                           String openTarget, String replyKind, String replyTarget, String label) {
        postAlert(channelId, notifyId, title, body, openTarget, replyKind, replyTarget, label, null);
    }

    private void postAlert(String channelId, int notifyId, String title, String body,
                           String openTarget, String replyKind, String replyTarget, String label,
                           JSONArray chips) {
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;

        Intent i = new Intent(this, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        i.putExtra(MainActivity.EXTRA_OPEN, openTarget);
        PendingIntent pi = PendingIntent.getActivity(
                this, notifyId, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, channelId)
                : new Notification.Builder(this);
        b.setSmallIcon(R.drawable.ic_stat_loomux)
                .setColor(Color.parseColor("#FF5500"))
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(pi);

        // Lock-screen inline reply + quick actions
        if (replyKind != null && replyTarget != null) {
            RemoteInput ri = new RemoteInput.Builder(LoomuxReplyReceiver.KEY_TEXT_REPLY)
                    .setLabel("Reply to " + (label != null ? label : "Loomux"))
                    .build();
            Intent replyIntent = new Intent(this, LoomuxReplyReceiver.class);
            replyIntent.setAction(LoomuxReplyReceiver.ACTION_INLINE_REPLY);
            replyIntent.putExtra(LoomuxReplyReceiver.EXTRA_KIND, replyKind);
            replyIntent.putExtra(LoomuxReplyReceiver.EXTRA_TARGET, replyTarget);
            replyIntent.putExtra(LoomuxReplyReceiver.EXTRA_LABEL, label);
            replyIntent.putExtra(LoomuxReplyReceiver.EXTRA_NOTIFY_ID, notifyId);
            int mutFlag = Build.VERSION.SDK_INT >= 31 ? PendingIntent.FLAG_MUTABLE : 0;
            PendingIntent replyPi = PendingIntent.getBroadcast(
                    this, notifyId * 10 + 1, replyIntent,
                    PendingIntent.FLAG_UPDATE_CURRENT | mutFlag);
            Notification.Action replyAct = new Notification.Action.Builder(
                    Icon.createWithResource(this, R.drawable.ic_stat_loomux),
                    "Reply", replyPi)
                    .addRemoteInput(ri)
                    .build();
            b.addAction(replyAct);

            if ("session".equals(replyKind)) {
                int added = 0;
                if (chips != null) {
                    for (int ci = 0; ci < chips.length() && added < 2; ci++) {
                        String chip = chips.optString(ci, "").trim();
                        if (!chip.isEmpty()) {
                            b.addAction(makeQuickAction(notifyId * 10 + 2 + added, chip, replyTarget, label, notifyId, chip + "\r"));
                            added++;
                        }
                    }
                }
            }
        }

        nm.notify(notifyId, b.build());
    }

    private Notification.Action makeQuickAction(int reqCode, String title, String target,
                                                String label, int notifyId, String key) {
        Intent actIntent = new Intent(this, LoomuxReplyReceiver.class);
        actIntent.setAction(LoomuxReplyReceiver.ACTION_QUICK_KEY);
        actIntent.putExtra(LoomuxReplyReceiver.EXTRA_KIND, "session");
        actIntent.putExtra(LoomuxReplyReceiver.EXTRA_TARGET, target);
        actIntent.putExtra(LoomuxReplyReceiver.EXTRA_LABEL, label);
        actIntent.putExtra(LoomuxReplyReceiver.EXTRA_NOTIFY_ID, notifyId);
        actIntent.putExtra(LoomuxReplyReceiver.EXTRA_KEY, key);
        PendingIntent pi = PendingIntent.getBroadcast(
                this, reqCode, actIntent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Action.Builder(
                Icon.createWithResource(this, R.drawable.ic_stat_loomux), title, pi).build();
    }

    private void syncInitEcIfNeeded(String baseUrl) {
        long now = System.currentTimeMillis();
        if (now - lastInitSyncMs < 60000L) return;
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(baseUrl + "/api/init-ec").openConnection();
            c.setConnectTimeout(3000);
            c.setReadTimeout(3000);
            if (c.getResponseCode() == 200) {
                StringBuilder sb = new StringBuilder();
                try (BufferedReader br = new BufferedReader(new InputStreamReader(c.getInputStream(), StandardCharsets.UTF_8))) {
                    String line;
                    while ((line = br.readLine()) != null) sb.append(line).append("\n");
                }
                EnchantHost.syncInitEc(sb.toString());
                lastInitSyncMs = now;
            }
        } catch (Exception ignored) {
        } finally {
            if (c != null) c.disconnect();
        }
    }

    private void flushPendingDatoms(String baseUrl) {
        try {
            String raw = EnchantHost.drainPendingDatomsSync();
            if (raw == null || raw.equals("[]") || raw.length() < 3) return;
            JSONObject body = new JSONObject();
            body.put("txs", new JSONArray(raw));
            postJson(baseUrl + "/api/datom/push", body.toString());
        } catch (Exception ignored) {}
    }

    private void pollPhonePeer(String baseUrl) {
        try {
            int bat = -1;
            try {
                BatteryManager bm = (BatteryManager) getSystemService(BATTERY_SERVICE);
                if (bm != null) bat = bm.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY);
            } catch (Throwable ignored) {}
            int datomCount = 0;
            boolean initLoaded = false;
            try {
                JSONObject snap = new JSONObject(EnchantHost.getLastStatusSnap());
                datomCount = snap.optInt("datom_count", 0);
                initLoaded = snap.optBoolean("init_loaded", false);
            } catch (Throwable ignored) {}

            JSONObject hb = new JSONObject();
            hb.put("device", Build.MANUFACTURER + " " + Build.MODEL);
            hb.put("version", getPackageManager().getPackageInfo(getPackageName(), 0).versionName);
            hb.put("battery", bat);
            hb.put("datom_count", datomCount);
            hb.put("init_loaded", initLoaded);

            String resp = postJson(baseUrl + "/api/phone/poll", hb.toString());
            if (resp == null || resp.isEmpty()) return;
            JSONObject obj = new JSONObject(resp);
            JSONArray reqs = obj.optJSONArray("requests");
            if (reqs == null) return;
            for (int i = 0; i < reqs.length(); i++) {
                JSONObject req = reqs.optJSONObject(i);
                if (req == null) continue;
                handlePhoneToolRequest(baseUrl, req);
            }
        } catch (Exception ignored) {}
    }

    private void handlePhoneToolRequest(String baseUrl, JSONObject req) {
        String id = req.optString("id", "");
        String op = req.optString("op", "");
        JSONObject payload = req.optJSONObject("payload");
        if (payload == null) payload = new JSONObject();
        try {
            if ("notify".equals(op)) {
                String title = payload.optString("title", "Loomux");
                String body = payload.optString("body", "");
                String haptic = payload.optString("haptic", "urgent");
                triggerHaptic(haptic);
                postAlert(CH_INPUT, 5000 + Math.abs(id.hashCode() % 1000), title, body, "now", null, null, null);
            } else if ("eval".equals(op)) {
                String code = payload.optString("code", "");
                String out = EnchantHost.evalLocalSync(code);
                JSONObject res = new JSONObject();
                res.put("id", id);
                res.put("ok", !out.startsWith("error:"));
                res.put("result", out);
                postJson(baseUrl + "/api/phone/result", res.toString());
            } else if ("ask".equals(op)) {
                String title = payload.optString("title", "Agent Approval");
                String prompt = payload.optString("prompt", "Confirm action?");
                boolean bio = payload.optBoolean("biometric", true);
                triggerHaptic("urgent");
                postPhoneActionAlert(5100 + Math.abs(id.hashCode() % 900), "🔐 " + title, prompt, "ask", id, title, prompt, bio);
            } else if ("capture".equals(op)) {
                String reason = payload.optString("reason", "Capture photo for workstation agent");
                triggerHaptic("blocked");
                postPhoneActionAlert(5200 + Math.abs(id.hashCode() % 900), "📷 Photo Requested", reason, "capture", id, "Photo Capture", reason, false);
            }
        } catch (Exception ignored) {}
    }

    private void postPhoneActionAlert(int notifyId, String title, String body, String kind,
                                      String reqId, String reqTitle, String reqPrompt, boolean bio) {
        NotificationManager nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        if (nm == null) return;
        Intent i = new Intent(this, MainActivity.class);
        i.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        i.putExtra(MainActivity.EXTRA_PHONE_REQ_KIND, kind);
        i.putExtra(MainActivity.EXTRA_PHONE_REQ_ID, reqId);
        i.putExtra(MainActivity.EXTRA_PHONE_REQ_TITLE, reqTitle);
        i.putExtra(MainActivity.EXTRA_PHONE_REQ_PROMPT, reqPrompt);
        i.putExtra(MainActivity.EXTRA_PHONE_REQ_BIO, bio);
        PendingIntent pi = PendingIntent.getActivity(
                this, notifyId, i, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CH_INPUT)
                : new Notification.Builder(this);
        b.setSmallIcon(R.drawable.ic_stat_loomux)
                .setColor(Color.parseColor("#FF5500"))
                .setContentTitle(title)
                .setContentText(body)
                .setStyle(new Notification.BigTextStyle().bigText(body))
                .setAutoCancel(true)
                .setContentIntent(pi);
        nm.notify(notifyId, b.build());
    }

    private void triggerHaptic(String kind) {
        try {
            Vibrator v = (Vibrator) getSystemService(Context.VIBRATOR_SERVICE);
            if (v == null) return;
            long[] pat;
            if ("urgent".equals(kind) || "alarm".equals(kind)) pat = new long[]{0, 80, 70, 80, 70, 120};
            else if ("blocked".equals(kind)) pat = new long[]{0, 35, 70, 55};
            else if ("done".equals(kind)) pat = new long[]{0, 18};
            else pat = new long[]{0, 15, 40, 25};
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                v.vibrate(VibrationEffect.createWaveform(pat, -1));
            } else {
                v.vibrate(pat, -1);
            }
        } catch (Throwable ignored) {}
    }

    private String postJson(String urlStr, String jsonBody) {
        HttpURLConnection c = null;
        try {
            c = (HttpURLConnection) new URL(urlStr).openConnection();
            c.setConnectTimeout(3500);
            c.setReadTimeout(4500);
            c.setRequestMethod("POST");
            c.setRequestProperty("Content-Type", "application/json");
            c.setDoOutput(true);
            try (OutputStream os = c.getOutputStream()) {
                os.write(jsonBody.getBytes(StandardCharsets.UTF_8));
            }
            if (c.getResponseCode() != 200) return "";
            StringBuilder sb = new StringBuilder();
            try (BufferedReader br = new BufferedReader(new InputStreamReader(c.getInputStream(), StandardCharsets.UTF_8))) {
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
            }
            return sb.toString();
        } catch (Exception e) {
            return "";
        } finally {
            if (c != null) c.disconnect();
        }
    }

}

package org.ora.loomux;

import android.Manifest;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.hardware.biometrics.BiometricPrompt;
import android.os.CancellationSignal;
import android.provider.MediaStore;
import android.speech.RecognizerIntent;
import android.util.Base64;
import android.widget.ScrollView;
import java.io.ByteArrayOutputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import io.beamlisp.android.EnchantHost;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.os.Handler;
import android.os.Looper;
import android.provider.Settings;
import android.widget.Toast;
import org.json.JSONObject;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.InputStreamReader;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.VibrationEffect;
import android.os.Vibrator;
import android.text.InputType;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.webkit.JavascriptInterface;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.net.HttpURLConnection;
import java.net.URL;

public class MainActivity extends Activity {
    public static final String PREFS = "loomux_prefs";
    public static final String KEY_URL = "server_url";
    public static final String EXTRA_OPEN = "extra_open";
    public static final String EXTRA_PHONE_REQ_KIND = "extra_phone_req_kind";
    public static final String EXTRA_PHONE_REQ_ID = "extra_phone_req_id";
    public static final String EXTRA_PHONE_REQ_TITLE = "extra_phone_req_title";
    public static final String EXTRA_PHONE_REQ_PROMPT = "extra_phone_req_prompt";
    public static final String EXTRA_PHONE_REQ_BIO = "extra_phone_req_bio";
    private static final int REQ_NOTIF = 401;
    private static final int REQ_VOICE = 402;
    private static final int REQ_CAPTURE = 403;
    private static final int REQ_OVERLAY = 404;
    private static final int REQ_IMAGE = 405;
    private ValueCallback<Uri[]> imagePicker;
    private String voiceTarget = "copilot";
    private String pendingShareJson = null;
    private String pendingCaptureReqId = null;

    private FrameLayout root;
    private WebView webView;
    private android.widget.ScrollView setupView;
    private LinearLayout offlineOverlay;
    private TextView probeStatus;
    private Button quickConnectBtn;
    private EditText urlInput;
    private String discoveredUrl = null;
    private String pendingOpen = null;
    private final Handler uiHandler = new Handler(Looper.getMainLooper());
    private boolean pendingApkInstallAfterPerm = false;
    private boolean updateDownloading = false;
    private final Runnable reconnectTick = new Runnable() {
        @Override
        public void run() {
            if (offlineOverlay != null && offlineOverlay.getVisibility() == View.VISIBLE) {
                String saved = getSavedUrl();
                if (!saved.isEmpty()) {
                    new Thread(() -> {
                        if (isReachable(saved + "/api/status")) {
                            runOnUiThread(() -> {
                                offlineOverlay.setVisibility(View.GONE);
                                webView.reload();
                            });
                        } else {
                            uiHandler.postDelayed(reconnectTick, 2500);
                        }
                    }).start();
                }
            }
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        LoomuxNotifyService.ensureChannels(this);
        EnchantHost.bootIfNeeded(this);

        root = new FrameLayout(this);
        root.setBackgroundColor(Color.parseColor("#111110"));
        setContentView(root);

        buildWebView();
        buildSetupView();
        buildOfflineOverlay();

        handleIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIntent(intent);
    }

    private void handleIntent(Intent intent) {
        if (intent != null) {
            Uri data = intent.getData();
            if (data != null && "loomux".equals(data.getScheme()) && "pair".equals(data.getHost())) {
                String u = data.getQueryParameter("url");
                if (u != null && !u.trim().isEmpty()) {
                    showSetup();
                    urlInput.setText(normalizeUrl(u));
                    urlInput.setSelection(urlInput.getText().length());
                    return;
                }
            }
            String open = intent.getStringExtra(EXTRA_OPEN);
            if (open != null && !open.isEmpty()) {
                pendingOpen = open;
            }
            if (Intent.ACTION_SEND.equals(intent.getAction())) {
                handleShareIntent(intent);
            }
            String reqKind = intent.getStringExtra(EXTRA_PHONE_REQ_KIND);
            if (reqKind != null && !reqKind.isEmpty()) {
                String reqId = intent.getStringExtra(EXTRA_PHONE_REQ_ID);
                String reqTitle = intent.getStringExtra(EXTRA_PHONE_REQ_TITLE);
                String reqPrompt = intent.getStringExtra(EXTRA_PHONE_REQ_PROMPT);
                boolean reqBio = intent.getBooleanExtra(EXTRA_PHONE_REQ_BIO, true);
                intent.removeExtra(EXTRA_PHONE_REQ_KIND);
                if ("ask".equals(reqKind)) {
                    uiHandler.postDelayed(() -> handleRemotePhoneAsk(reqId, reqTitle, reqPrompt, reqBio), 250);
                } else if ("capture".equals(reqKind)) {
                    uiHandler.postDelayed(() -> handleRemotePhoneCapture(reqId), 250);
                }
            }
        }

        String saved = getSavedUrl();
        if (saved.isEmpty()) {
            showSetup();
        } else {
            connectTo(saved);
        }
    }

    private String normalizeUrl(String raw) {
        String u = raw.trim();
        if (!u.startsWith("http://") && !u.startsWith("https://")) {
            u = "http://" + u;
        }
        while (u.endsWith("/")) u = u.substring(0, u.length() - 1);
        return u;
    }

    private String getSavedUrl() {
        return getSharedPreferences(PREFS, MODE_PRIVATE).getString(KEY_URL, "").trim();
    }

    private void saveUrl(String url) {
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().putString(KEY_URL, url).apply();
    }

    @SuppressLint("SetJavaScriptEnabled")
    private void buildWebView() {
        webView = new WebView(this);
        webView.setBackgroundColor(Color.parseColor("#111110"));
        WebSettings s = webView.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(true);
        s.setCacheMode(WebSettings.LOAD_DEFAULT);

        webView.addJavascriptInterface(new LoomuxBridge(), "LoomuxNative");
        webView.setWebChromeClient(new WebChromeClient() {
            @Override
            public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback,
                                             FileChooserParams params) {
                if (imagePicker != null) return false;
                Intent pick = new Intent(Intent.ACTION_GET_CONTENT)
                        .addCategory(Intent.CATEGORY_OPENABLE).setType("image/*");
                imagePicker = callback;
                try {
                    startActivityForResult(pick, REQ_IMAGE);
                } catch (android.content.ActivityNotFoundException e) {
                    finishImagePicker(null);
                    Toast.makeText(MainActivity.this, "No image picker available", Toast.LENGTH_SHORT).show();
                }
                return true;
            }
        });
        webView.setWebViewClient(new LoomuxWebViewClient());
        root.addView(webView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
    }

    private void buildSetupView() {
        setupView = new android.widget.ScrollView(this);
        setupView.setFillViewport(true);
        LinearLayout form = new LinearLayout(this);
        setupView.addView(form);
        form.setOrientation(LinearLayout.VERTICAL);
        form.setGravity(Gravity.CENTER_VERTICAL);
        form.setBackgroundColor(Color.parseColor("#141413"));
        int pad = dp(24);
        form.setPadding(pad, pad, pad, pad);

        TextView badge = new TextView(this);
        badge.setText("✦  STELLAR");
        badge.setTextColor(Color.parseColor("#FFCA92"));
        badge.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        badge.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        form.addView(badge);

        TextView title = new TextView(this);
        title.setText("Bring your work with you");
        title.setTextColor(Color.parseColor("#F0EEE9"));
        title.setTextSize(TypedValue.COMPLEX_UNIT_SP, 26);
        title.setTypeface(Typeface.DEFAULT_BOLD);
        title.setPadding(0, dp(8), 0, dp(6));
        form.addView(title);

        TextView sub = new TextView(this);
        sub.setText("Open Today for decisions and checks. Jump back into a live session from your phone.");
        sub.setTextColor(Color.parseColor("#9A9890"));
        sub.setTextSize(TypedValue.COMPLEX_UNIT_SP, 14);
        sub.setPadding(0, 0, 0, dp(22));
        form.addView(sub);

        probeStatus = new TextView(this);
        probeStatus.setText("Looking for Stellar on your private network…");
        probeStatus.setTextColor(Color.parseColor("#A5A29A"));
        probeStatus.setTypeface(Typeface.MONOSPACE);
        probeStatus.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        probeStatus.setPadding(0, 0, 0, dp(10));
        form.addView(probeStatus);

        quickConnectBtn = makeButton("Connect to Workstation", "#FFCA92", "#111110");
        quickConnectBtn.setVisibility(View.GONE);
        quickConnectBtn.setOnClickListener(v -> {
            if (discoveredUrl != null) {
                saveUrl(discoveredUrl);
                connectTo(discoveredUrl);
            }
        });
        LinearLayout.LayoutParams qLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(52));
        qLp.bottomMargin = dp(18);
        form.addView(quickConnectBtn, qLp);

        TextView lbl = new TextView(this);
        lbl.setText("WORKSTATION URL");
        lbl.setTextColor(Color.parseColor("#8A8880"));
        lbl.setTypeface(Typeface.MONOSPACE, Typeface.BOLD);
        lbl.setTextSize(TypedValue.COMPLEX_UNIT_SP, 11);
        lbl.setPadding(0, 0, 0, dp(6));
        form.addView(lbl);

        urlInput = new EditText(this);
        urlInput.setHint("http://work:7744");
        urlInput.setHintTextColor(Color.parseColor("#66655F"));
        urlInput.setTextColor(Color.parseColor("#F0EEE9"));
        urlInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI);
        urlInput.setSingleLine(true);
        urlInput.setContentDescription("Workstation address");
        urlInput.setImeOptions(android.view.inputmethod.EditorInfo.IME_ACTION_GO);
        urlInput.setPadding(dp(14), dp(12), dp(14), dp(12));
        GradientDrawable inputBg = new GradientDrawable();
        inputBg.setColor(Color.parseColor("#1E1E1C"));
        inputBg.setCornerRadius(dp(6));
        inputBg.setStroke(dp(1), Color.parseColor("#353531"));
        urlInput.setBackground(inputBg);
        LinearLayout.LayoutParams iLp = new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT);
        iLp.bottomMargin = dp(12);
        form.addView(urlInput, iLp);

        Button manualBtn = makeButton("Connect to workstation", "#FFCA92", "#24180E");
        manualBtn.setOnClickListener(v -> {
            String raw = urlInput.getText().toString().trim();
            if (raw.isEmpty()) {
                urlInput.setError("Enter your workstation address");
                return;
            }
            String u = normalizeUrl(raw);
            try {
                java.net.URI endpoint = new java.net.URI(u);
                if (endpoint.getHost() == null || endpoint.getUserInfo() != null ||
                    !endpoint.getPath().isEmpty() || endpoint.getQuery() != null ||
                    endpoint.getFragment() != null || endpoint.getPort() > 65535 ||
                    endpoint.getPort() == 0) throw new IllegalArgumentException();
            } catch (Exception invalid) {
                urlInput.setError("Use a host and optional port, e.g. http://work:7744");
                return;
            }
            saveUrl(u);
            connectTo(u);
        });
        urlInput.setOnEditorActionListener((v, action, event) -> {
            if (action != android.view.inputmethod.EditorInfo.IME_ACTION_GO) return false;
            manualBtn.performClick();
            return true;
        });
        form.addView(manualBtn, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(48)));

        TextView tip = new TextView(this);
        tip.setText("Press Alt+m in Stellar on your computer. Scan its QR code, check the address, then connect.");
        tip.setTextColor(Color.parseColor("#77756E"));
        tip.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        tip.setPadding(0, dp(18), 0, 0);
        form.addView(tip);

        setupView.setVisibility(View.GONE);
        root.addView(setupView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
    }

    private void buildOfflineOverlay() {
        offlineOverlay = new LinearLayout(this);
        offlineOverlay.setOrientation(LinearLayout.VERTICAL);
        offlineOverlay.setGravity(Gravity.CENTER);
        offlineOverlay.setBackgroundColor(Color.parseColor("#EE141413"));
        int pad = dp(28);
        offlineOverlay.setPadding(pad, pad, pad, pad);

        TextView t = new TextView(this);
        t.setText("Reconnecting to Stellar");
        t.setTextColor(Color.parseColor("#F0EEE9"));
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 20);
        t.setTypeface(Typeface.DEFAULT_BOLD);
        offlineOverlay.addView(t);

        TextView sub = new TextView(this);
        sub.setText("Your sessions can keep running. Check Tailscale and your workstation connection.");
        sub.setTextColor(Color.parseColor("#9A9890"));
        sub.setGravity(Gravity.CENTER);
        sub.setPadding(0, dp(8), 0, dp(20));
        offlineOverlay.addView(sub);

        Button retry = makeButton("Retry Connection", "#FFCA92", "#111110");
        retry.setOnClickListener(v -> {
            offlineOverlay.setVisibility(View.GONE);
            connectTo(getSavedUrl());
        });
        LinearLayout.LayoutParams lp1 = new LinearLayout.LayoutParams(dp(220), dp(46));
        lp1.bottomMargin = dp(10);
        offlineOverlay.addView(retry, lp1);

        Button offlineBtn = makeButton("Work Offline (Enchant Local)", "#2DD4BF", "#111110");
        offlineBtn.setOnClickListener(v -> openOfflineEnchantDialog());
        LinearLayout.LayoutParams lpOff = new LinearLayout.LayoutParams(dp(220), dp(46));
        lpOff.bottomMargin = dp(10);
        offlineOverlay.addView(offlineBtn, lpOff);

        Button change = makeButton("Change Server", "#2A2A27", "#F0EEE9");
        change.setOnClickListener(v -> {
            offlineOverlay.setVisibility(View.GONE);
            showSetup();
        });
        offlineOverlay.addView(change, new LinearLayout.LayoutParams(dp(220), dp(44)));

        offlineOverlay.setVisibility(View.GONE);
        root.addView(offlineOverlay, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
    }

    private void showSetup() {
        webView.setVisibility(View.GONE);
        setupView.setVisibility(View.VISIBLE);
        String existing = getSavedUrl();
        if (!existing.isEmpty()) urlInput.setText(existing);
        probeTailnet();
    }

    private void probeTailnet() {
        probeStatus.setText("Looking for Stellar on your private network…");
        quickConnectBtn.setVisibility(View.GONE);
        new Thread(() -> {
            String[] candidates = new String[] {
                    "http://work:7744"
            };
            for (String c : candidates) {
                if (isReachable(c + "/api/status")) {
                    discoveredUrl = c;
                    runOnUiThread(() -> {
                        probeStatus.setText("● Found Stellar at " + c);
                        probeStatus.setTextColor(Color.parseColor("#3ED07B"));
                        quickConnectBtn.setText("Connect to " + c.replace("http://", ""));
                        quickConnectBtn.setVisibility(View.VISIBLE);
                    });
                    return;
                }
            }
            runOnUiThread(() -> {
                probeStatus.setText("Enter your private workstation address below.");
                probeStatus.setTextColor(Color.parseColor("#9A9890"));
            });
        }).start();
    }

    private boolean isReachable(String urlStr) {
        HttpURLConnection conn = null;
        try {
            conn = (HttpURLConnection) new URL(urlStr).openConnection();
            conn.setConnectTimeout(1800);
            conn.setReadTimeout(1800);
            return conn.getResponseCode() == 200;
        } catch (Exception e) {
            return false;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    private void connectTo(String baseUrl) {
        setupView.setVisibility(View.GONE);
        offlineOverlay.setVisibility(View.GONE);
        webView.setVisibility(View.VISIBLE);

        String loadUrl = baseUrl + "/";
        if (pendingOpen != null) {
            loadUrl = baseUrl + "/?open=" + Uri.encode(pendingOpen);
        }
        webView.loadUrl(loadUrl);
        ensureNotifyPermissionAndStart();
        checkForAppUpdateAsync(baseUrl, false);
    }

    @Override
    protected void onResume() {
        super.onResume();
        if (pendingApkInstallAfterPerm) {
            pendingApkInstallAfterPerm = false;
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || getPackageManager().canRequestPackageInstalls()) {
                launchApkInstaller();
            }
        }
        String saved = getSavedUrl();
        if (!saved.isEmpty() && setupView.getVisibility() != View.VISIBLE) {
            checkForAppUpdateAsync(saved, false);
        }
    }

    private void finishImagePicker(Uri uri) {
        ValueCallback<Uri[]> callback = imagePicker;
        imagePicker = null;
        if (callback != null) callback.onReceiveValue(uri == null ? null : new Uri[]{uri});
    }

    @Override
    protected void onDestroy() {
        finishImagePicker(null);
        uiHandler.removeCallbacks(reconnectTick);
        super.onDestroy();
    }

    private long getLocalVersionCode() {
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                return pi.getLongVersionCode();
            }
            return pi.versionCode;
        } catch (Exception e) {
            return 1L;
        }
    }

    private String getLocalVersionName() {
        try {
            PackageInfo pi = getPackageManager().getPackageInfo(getPackageName(), 0);
            return pi.versionName != null ? pi.versionName : "1.0.0";
        } catch (Exception e) {
            return "1.0.0";
        }
    }

    private void checkForAppUpdateAsync(String baseUrl, boolean verbose) {
        if (baseUrl == null || baseUrl.isEmpty()) return;
        new Thread(() -> {
            HttpURLConnection conn = null;
            try {
                conn = (HttpURLConnection) new URL(baseUrl + "/api/app-version").openConnection();
                conn.setConnectTimeout(2500);
                conn.setReadTimeout(2500);
                if (conn.getResponseCode() != 200) return;
                BufferedReader br = new BufferedReader(new InputStreamReader(conn.getInputStream()));
                StringBuilder sb = new StringBuilder();
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
                br.close();
                JSONObject j = new JSONObject(sb.toString());
                if (!j.optBoolean("ok", false)) return;
                long remoteCode = j.optLong("versionCode", 0);
                String remoteName = j.optString("versionName", String.valueOf(remoteCode));
                String apkUrl = j.optString("apkUrl", "/loomux.apk");
                long localCode = getLocalVersionCode();
                if (remoteCode > localCode) {
                    runOnUiThread(() -> promptUpdateDialog(remoteName, apkUrl));
                } else if (verbose) {
                    runOnUiThread(() -> Toast.makeText(MainActivity.this,
                            "Stellar v" + getLocalVersionName() + " is up to date", Toast.LENGTH_SHORT).show());
                }
            } catch (Exception ignored) {
            } finally {
                if (conn != null) conn.disconnect();
            }
        }).start();
    }

    private void promptUpdateDialog(String remoteName, String apkUrl) {
        if (isFinishing() || updateDownloading) return;
        if (webView != null && webView.getVisibility() == View.VISIBLE) {
            // Also notify web UI banner if loaded
            webView.evaluateJavascript("window.checkAppUpdate && window.checkAppUpdate();", null);
        }
    }

    private void downloadAndInstallUpdate(String rawApkUrl) {
        if (updateDownloading) return;
        String base = getSavedUrl();
        if (base.isEmpty()) return;
        final String fullUrl = (rawApkUrl != null && (rawApkUrl.startsWith("http://") || rawApkUrl.startsWith("https://")))
                ? rawApkUrl
                : base + (rawApkUrl != null && rawApkUrl.startsWith("/") ? rawApkUrl : "/loomux.apk");
        updateDownloading = true;
        notifyJsUpdateProgress(0, "Downloading Loomux.apk…");
        new Thread(() -> {
            HttpURLConnection conn = null;
            try {
                conn = (HttpURLConnection) new URL(fullUrl).openConnection();
                conn.setConnectTimeout(5000);
                conn.setReadTimeout(30000);
                if (conn.getResponseCode() != 200) {
                    throw new RuntimeException("HTTP " + conn.getResponseCode());
                }
                int total = conn.getContentLength();
                File outFile = ApkFileProvider.updateApkFile(MainActivity.this);
                File tmpFile = new File(outFile.getParentFile(), "Loomux.apk.part");
                InputStream in = conn.getInputStream();
                FileOutputStream out = new FileOutputStream(tmpFile);
                byte[] buf = new byte[16384];
                int n;
                long done = 0;
                int lastPct = -1;
                while ((n = in.read(buf)) != -1) {
                    out.write(buf, 0, n);
                    done += n;
                    if (total > 0) {
                        int pct = (int) Math.min(100, (done * 100L) / total);
                        if (pct != lastPct && (pct % 10 == 0 || pct == 100)) {
                            lastPct = pct;
                            notifyJsUpdateProgress(pct, "Downloading " + pct + "%…");
                        }
                    }
                }
                out.flush();
                out.close();
                in.close();
                if (outFile.exists()) outFile.delete();
                if (!tmpFile.renameTo(outFile)) {
                    throw new RuntimeException("Failed to stage APK");
                }
                notifyJsUpdateProgress(100, "Opening installer…");
                runOnUiThread(() -> {
                    updateDownloading = false;
                    requestInstallOrLaunch();
                });
            } catch (Exception e) {
                runOnUiThread(() -> {
                    updateDownloading = false;
                    notifyJsUpdateProgress(-1, "Update failed: " + e.getMessage());
                    Toast.makeText(MainActivity.this, "Update failed: " + e.getMessage(), Toast.LENGTH_LONG).show();
                });
            } finally {
                if (conn != null) conn.disconnect();
            }
        }).start();
    }

    private void notifyJsUpdateProgress(int pct, String msg) {
        runOnUiThread(() -> {
            if (webView != null) {
                webView.evaluateJavascript(
                        "window.__loomuxUpdateProgress && window.__loomuxUpdateProgress(" + pct + "," + quoteJs(msg) + ");",
                        null);
            }
        });
    }

    private void requestInstallOrLaunch() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                && !getPackageManager().canRequestPackageInstalls()) {
            pendingApkInstallAfterPerm = true;
            Toast.makeText(this, "Enable 'Allow from this source' to install Loomux updates", Toast.LENGTH_LONG).show();
            Intent perm = new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:" + getPackageName()));
            startActivity(perm);
            return;
        }
        launchApkInstaller();
    }

    private void launchApkInstaller() {
        Uri apkUri = ApkFileProvider.uriForUpdateApk();
        Intent intent = new Intent(Intent.ACTION_VIEW);
        intent.setDataAndType(apkUri, ApkFileProvider.MIME_APK);
        intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
        startActivity(intent);
    }

    private void ensureNotifyPermissionAndStart() {
        if (Build.VERSION.SDK_INT >= 33) {
            if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
                requestPermissions(new String[]{Manifest.permission.POST_NOTIFICATIONS}, REQ_NOTIF);
                return;
            }
        }
        startNotifyService();
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_NOTIF) {
            startNotifyService();
        }
    }

    private void startNotifyService() {
        Intent svc = new Intent(this, LoomuxNotifyService.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(svc);
        } else {
            startService(svc);
        }
    }

    @Override
    public void onBackPressed() {
        if (setupView.getVisibility() == View.VISIBLE) {
            super.onBackPressed();
            return;
        }
        webView.evaluateJavascript("window.__loomuxBack ? window.__loomuxBack() : false;", val -> {
            if ("true".equals(val)) return;
            if (webView.canGoBack()) {
                webView.goBack();
            } else {
                moveTaskToBack(true);
            }
        });
    }

    private Button makeButton(String text, String bgHex, String fgHex) {
        Button b = new Button(this);
        b.setText(text);
        b.setAllCaps(false);
        b.setTextColor(Color.parseColor(fgHex));
        b.setTypeface(Typeface.DEFAULT_BOLD);
        b.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(Color.parseColor(bgHex));
        bg.setCornerRadius(dp(6));
        b.setBackground(bg);
        return b;
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    private static String quoteJs(String s) {
        return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"") + "\"";
    }



    private void handleShareIntent(Intent intent) {
        try {
            JSONObject obj = new JSONObject();
            String subj = intent.getStringExtra(Intent.EXTRA_SUBJECT);
            String txt = intent.getStringExtra(Intent.EXTRA_TEXT);
            obj.put("title", subj != null ? subj : "Shared from Android");
            obj.put("text", txt != null ? txt : "");
            String type = intent.getType();
            if (type != null && type.startsWith("image/")) {
                Uri imgUri = intent.getParcelableExtra(Intent.EXTRA_STREAM);
                if (imgUri != null) {
                    String b64 = readUriAsScaledJpegB64(imgUri);
                    if (b64 != null) obj.put("image_b64", b64);
                }
            }
            pendingShareJson = obj.toString();
            if (webView != null && webView.getUrl() != null && webView.getUrl().startsWith("http")) {
                String sj = pendingShareJson;
                pendingShareJson = null;
                uiHandler.postDelayed(() -> webView.evaluateJavascript(
                        "window.__loomuxShare && window.__loomuxShare(" + quoteJs(sj) + ");", null), 200);
            }
        } catch (Exception ignored) {}
    }

    private String readUriAsScaledJpegB64(Uri uri) {
        try (InputStream in = getContentResolver().openInputStream(uri)) {
            if (in == null) return null;
            Bitmap bmp = BitmapFactory.decodeStream(in);
            if (bmp == null) return null;
            int maxDim = 1280;
            int w = bmp.getWidth(), h = bmp.getHeight();
            if (w > maxDim || h > maxDim) {
                float scale = Math.min((float) maxDim / w, (float) maxDim / h);
                bmp = Bitmap.createScaledBitmap(bmp, Math.round(w * scale), Math.round(h * scale), true);
            }
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            bmp.compress(Bitmap.CompressFormat.JPEG, 82, bos);
            return Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP);
        } catch (Exception e) {
            return null;
        }
    }

    private void launchVoiceRecognizer(String target) {
        this.voiceTarget = (target != null && !target.isEmpty()) ? target : "copilot";
        try {
            Intent i = new Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH);
            i.putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM);
            i.putExtra(RecognizerIntent.EXTRA_PROMPT, "Speak to Stellar (" + this.voiceTarget + ")...");
            startActivityForResult(i, REQ_VOICE);
        } catch (Exception e) {
            Toast.makeText(this, "Voice recognizer unavailable on this device", Toast.LENGTH_SHORT).show();
        }
    }

    private void showBiometricPrompt(String title, String subtitle, Runnable onOk, Runnable onFail) {
        if (Build.VERSION.SDK_INT >= 28) {
            try {
                BiometricPrompt.Builder b = new BiometricPrompt.Builder(this)
                        .setTitle(title != null ? title : "Confirm Action")
                        .setSubtitle(subtitle != null ? subtitle : "Verify identity");
                if (Build.VERSION.SDK_INT >= 29) {
                    b.setDeviceCredentialAllowed(true);
                } else {
                    b.setNegativeButton("Cancel", getMainExecutor(), (d, w) -> onFail.run());
                }
                BiometricPrompt bp = b.build();
                bp.authenticate(new CancellationSignal(), getMainExecutor(),
                        new BiometricPrompt.AuthenticationCallback() {
                            @Override
                            public void onAuthenticationSucceeded(BiometricPrompt.AuthenticationResult result) {
                                onOk.run();
                            }
                            @Override
                            public void onAuthenticationError(int errCode, CharSequence errString) {
                                onFail.run();
                            }
                            @Override
                            public void onAuthenticationFailed() {
                                // allow retry
                            }
                        });
                return;
            } catch (Throwable ignored) {}
        }
        new AlertDialog.Builder(this)
                .setTitle(title != null ? title : "Confirm Action")
                .setMessage(subtitle != null ? subtitle : "Approve this action?")
                .setPositiveButton("Approve", (d, w) -> onOk.run())
                .setNegativeButton("Deny", (d, w) -> onFail.run())
                .setOnCancelListener(d -> onFail.run())
                .show();
    }

    private void handleRemotePhoneAsk(String reqId, String title, String prompt, boolean bio) {
        Runnable approve = () -> postPhoneResultAsync(reqId, true, true, "approved", null);
        Runnable deny = () -> postPhoneResultAsync(reqId, true, false, "denied", null);
        if (bio) {
            showBiometricPrompt(title, prompt, approve, deny);
        } else {
            new AlertDialog.Builder(this)
                    .setTitle(title != null ? title : "Agent Request")
                    .setMessage(prompt != null ? prompt : "Approve?")
                    .setPositiveButton("Approve", (d, w) -> approve.run())
                    .setNegativeButton("Deny", (d, w) -> deny.run())
                    .show();
        }
    }

    private void handleRemotePhoneCapture(String reqId) {
        this.pendingCaptureReqId = reqId;
        try {
            Intent cap = new Intent(MediaStore.ACTION_IMAGE_CAPTURE);
            startActivityForResult(cap, REQ_CAPTURE);
        } catch (Exception e) {
            postPhoneResultAsync(reqId, false, false, "camera unavailable", null);
        }
    }

    private void postPhoneResultAsync(String reqId, boolean ok, boolean approved, String result, String imgB64) {
        String baseUrl = getSavedUrl();
        if (baseUrl.isEmpty() || reqId == null || reqId.isEmpty()) return;
        new Thread(() -> {
            HttpURLConnection c = null;
            try {
                JSONObject o = new JSONObject();
                o.put("id", reqId);
                o.put("ok", ok);
                o.put("approved", approved);
                o.put("result", result != null ? result : "");
                if (imgB64 != null && !imgB64.isEmpty()) o.put("image_b64", imgB64);
                c = (HttpURLConnection) new URL(baseUrl + "/api/phone/result").openConnection();
                c.setConnectTimeout(4000);
                c.setReadTimeout(6000);
                c.setRequestMethod("POST");
                c.setRequestProperty("Content-Type", "application/json");
                c.setDoOutput(true);
                try (OutputStream os = c.getOutputStream()) {
                    os.write(o.toString().getBytes(StandardCharsets.UTF_8));
                }
                c.getResponseCode();
            } catch (Exception ignored) {
            } finally {
                if (c != null) c.disconnect();
            }
        }).start();
    }

    private void openOfflineEnchantDialog() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        int pad = dp(16);
        box.setPadding(pad, pad, pad, pad);

        TextView out = new TextView(this);
        out.setTypeface(Typeface.MONOSPACE);
        out.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12);
        out.setText(EnchantHost.evalLocalSync(":status"));
        ScrollView sv = new ScrollView(this);
        sv.addView(out);
        box.addView(sv, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, dp(220)));

        EditText inp = new EditText(this);
        inp.setHint("(loomux.mobile/datom-q {:a \"session/state\"})");
        inp.setTypeface(Typeface.MONOSPACE);
        box.addView(inp);

        AlertDialog dlg = new AlertDialog.Builder(this)
                .setTitle("Offline Enchant REPL & Datoms")
                .setView(box)
                .setPositiveButton("Eval", null)
                .setNeutralButton("Datoms", null)
                .setNegativeButton("Close", null)
                .create();
        dlg.setOnShowListener(d -> {
            dlg.getButton(AlertDialog.BUTTON_POSITIVE).setOnClickListener(v -> {
                String code = inp.getText().toString().trim();
                if (!code.isEmpty()) {
                    String res = EnchantHost.evalLocalSync(code);
                    out.setText("λ> " + code + "\n⇒ " + res + "\n\n" + out.getText());
                    inp.setText("");
                }
            });
            dlg.getButton(AlertDialog.BUTTON_NEUTRAL).setOnClickListener(v -> {
                out.setText(EnchantHost.evalLocalSync(":datoms"));
            });
        });
        dlg.show();
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_IMAGE) {
            Uri uri = resultCode == RESULT_OK && data != null ? data.getData() : null;
            finishImagePicker(uri != null && "content".equals(uri.getScheme()) ? uri : null);
            return;
        }
        if (requestCode == REQ_VOICE && resultCode == RESULT_OK && data != null) {
            ArrayList<String> matches = data.getStringArrayListExtra(RecognizerIntent.EXTRA_RESULTS);
            if (matches != null && !matches.isEmpty()) {
                String spoken = matches.get(0);
                String tgt = this.voiceTarget;
                webView.evaluateJavascript(
                        "window.__loomuxVoiceResult && window.__loomuxVoiceResult(" + quoteJs(spoken) + "," + quoteJs(tgt) + ");", null);
            }
        } else if (requestCode == REQ_CAPTURE) {
            String rid = this.pendingCaptureReqId;
            this.pendingCaptureReqId = null;
            if (resultCode == RESULT_OK && data != null && data.getExtras() != null) {
                Object raw = data.getExtras().get("data");
                if (raw instanceof Bitmap) {
                    ByteArrayOutputStream bos = new ByteArrayOutputStream();
                    ((Bitmap) raw).compress(Bitmap.CompressFormat.JPEG, 85, bos);
                    String b64 = Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP);
                    postPhoneResultAsync(rid, true, true, "captured", b64);
                    Toast.makeText(this, "Photo sent to workstation agent", Toast.LENGTH_SHORT).show();
                    return;
                }
            }
            postPhoneResultAsync(rid, false, false, "capture cancelled", null);
        } else if (requestCode == REQ_OVERLAY) {
            if (Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(this)) {
                startService(new Intent(this, LoomuxOverlayService.class));
            }
        }
    }

    private class LoomuxWebViewClient extends WebViewClient {
        @Override
        public void onPageFinished(WebView view, String url) {
            offlineOverlay.setVisibility(View.GONE);
            if (pendingOpen != null) {
                String target = pendingOpen;
                pendingOpen = null;
                view.evaluateJavascript(
                        "window.__loomuxOpen && window.__loomuxOpen(" + quoteJs(target) + ");", null);
            }
            if (pendingShareJson != null) {
                String sj = pendingShareJson;
                pendingShareJson = null;
                view.evaluateJavascript(
                        "window.__loomuxShare && window.__loomuxShare(" + quoteJs(sj) + ");", null);
            }
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest req, WebResourceError err) {
            if (req != null && req.isForMainFrame()) {
                offlineOverlay.setVisibility(View.VISIBLE);
                uiHandler.removeCallbacks(reconnectTick);
                uiHandler.postDelayed(reconnectTick, 1500);
            }
        }
    }

    private class LoomuxBridge {
        @JavascriptInterface
        public boolean hasEnchantRuntime() {
            return EnchantHost.isReady();
        }

        @JavascriptInterface
        public String evalLocal(String code) {
            return EnchantHost.evalLocalSync(code);
        }

        @JavascriptInterface
        public boolean isNative() {
            return true;
        }

        @JavascriptInterface
        public String getServerUrl() {
            return getSavedUrl();
        }

        @JavascriptInterface
        public long getAppVersionCode() {
            return getLocalVersionCode();
        }

        @JavascriptInterface
        public String getAppVersionName() {
            return getLocalVersionName();
        }

        @JavascriptInterface
        public void checkForUpdate() {
            checkForAppUpdateAsync(getSavedUrl(), true);
        }

        @JavascriptInterface
        public void installUpdate(String apkUrl) {
            runOnUiThread(() -> downloadAndInstallUpdate(apkUrl));
        }

        @JavascriptInterface
        public void vibrate(int ms) {
            try {
                Vibrator v = (Vibrator) getSystemService(Context.VIBRATOR_SERVICE);
                if (v == null) return;
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    v.vibrate(VibrationEffect.createOneShot(Math.max(5, Math.min(ms, 80)),
                            VibrationEffect.DEFAULT_AMPLITUDE));
                } else {
                    v.vibrate(Math.max(5, Math.min(ms, 80)));
                }
            } catch (Exception ignored) {}
        }

        @JavascriptInterface
        public void changeServer() {
            runOnUiThread(() -> showSetup());
        }

        @JavascriptInterface
        public String evalCell(String code) {
            return EnchantHost.evalCellSync(code);
        }

        @JavascriptInterface
        public String classifyLocal(String text) {
            return EnchantHost.classifyLocalSync(text);
        }

        @JavascriptInterface
        public void startVoiceInput(String target) {
            runOnUiThread(() -> launchVoiceRecognizer(target));
        }

        @JavascriptInterface
        public void requestBiometric(String title, String subtitle, String reqId) {
            runOnUiThread(() -> showBiometricPrompt(title, subtitle,
                    () -> webView.evaluateJavascript("window.__loomuxBioResult && window.__loomuxBioResult(" + quoteJs(reqId) + ",true);", null),
                    () -> webView.evaluateJavascript("window.__loomuxBioResult && window.__loomuxBioResult(" + quoteJs(reqId) + ",false);", null)));
        }

        @JavascriptInterface
        public void haptic(String kind) {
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
            } catch (Exception ignored) {}
        }

        @JavascriptInterface
        public boolean toggleOverlay() {
            if (LoomuxOverlayService.running) {
                stopService(new Intent(MainActivity.this, LoomuxOverlayService.class));
                return false;
            }
            if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(MainActivity.this)) {
                runOnUiThread(() -> {
                    Intent i = new Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                            Uri.parse("package:" + getPackageName()));
                    startActivityForResult(i, REQ_OVERLAY);
                });
                return false;
            }
            startService(new Intent(MainActivity.this, LoomuxOverlayService.class));
            return true;
        }

        @JavascriptInterface
        public void syncNow() {
            Intent svc = new Intent(MainActivity.this, LoomuxNotifyService.class);
            svc.setAction("SYNC_NOW");
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(svc);
            } else {
                startService(svc);
            }
        }

        @JavascriptInterface
        public void testNotification() {
            Intent svc = new Intent(MainActivity.this, LoomuxNotifyService.class);
            svc.setAction("TEST_NOTIFY");
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                startForegroundService(svc);
            } else {
                startService(svc);
            }
        }
    }
}

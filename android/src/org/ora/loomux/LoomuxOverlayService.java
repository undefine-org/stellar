package org.ora.loomux;

import android.app.Service;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.PixelFormat;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Build;
import android.os.IBinder;
import android.provider.Settings;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.TextView;

public class LoomuxOverlayService extends Service {
    public static final String ACTION_UPDATE = "org.ora.loomux.OVERLAY_UPDATE";
    public static final String EXTRA_BLOCKED = "blocked";
    public static final String EXTRA_INBOX = "inbox";
    public static volatile boolean running = false;

    private WindowManager wm;
    private TextView bubble;
    private WindowManager.LayoutParams params;

    @Override
    public void onCreate() {
        super.onCreate();
        if (Build.VERSION.SDK_INT >= 23 && !Settings.canDrawOverlays(this)) {
            stopSelf();
            return;
        }
        wm = (WindowManager) getSystemService(WINDOW_SERVICE);
        bubble = new TextView(this);
        bubble.setText("OK");
        bubble.setTextColor(Color.WHITE);
        bubble.setTypeface(Typeface.DEFAULT_BOLD);
        bubble.setTextSize(TypedValue.COMPLEX_UNIT_SP, 13);
        bubble.setGravity(Gravity.CENTER);
        int padH = dp(14), padV = dp(8);
        bubble.setPadding(padH, padV, padH, padV);
        styleBubble(0);

        int type = Build.VERSION.SDK_INT >= 26
                ? WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
                : WindowManager.LayoutParams.TYPE_PHONE;
        params = new WindowManager.LayoutParams(
                WindowManager.LayoutParams.WRAP_CONTENT,
                WindowManager.LayoutParams.WRAP_CONTENT,
                type,
                WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE,
                PixelFormat.TRANSLUCENT);
        params.gravity = Gravity.TOP | Gravity.START;
        params.x = dp(16);
        params.y = dp(180);

        bubble.setOnTouchListener(new View.OnTouchListener() {
            private int initX, initY;
            private float touchX, touchY;
            private long downTs;

            @Override
            public boolean onTouch(View v, MotionEvent e) {
                switch (e.getAction()) {
                    case MotionEvent.ACTION_DOWN:
                        initX = params.x;
                        initY = params.y;
                        touchX = e.getRawX();
                        touchY = e.getRawY();
                        downTs = System.currentTimeMillis();
                        return true;
                    case MotionEvent.ACTION_MOVE:
                        params.x = initX + (int) (e.getRawX() - touchX);
                        params.y = initY + (int) (e.getRawY() - touchY);
                        try { wm.updateViewLayout(bubble, params); } catch (Throwable ignored) {}
                        return true;
                    case MotionEvent.ACTION_UP:
                        float dx = Math.abs(e.getRawX() - touchX);
                        float dy = Math.abs(e.getRawY() - touchY);
                        if (dx < dp(8) && dy < dp(8) && (System.currentTimeMillis() - downTs) < 400) {
                            Intent i = new Intent(LoomuxOverlayService.this, MainActivity.class);
                            i.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
                            i.putExtra(MainActivity.EXTRA_OPEN, "now");
                            startActivity(i);
                        }
                        return true;
                }
                return false;
            }
        });

        try {
            wm.addView(bubble, params);
            running = true;
        } catch (Throwable t) {
            stopSelf();
        }
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent != null && ACTION_UPDATE.equals(intent.getAction()) && bubble != null) {
            int blocked = intent.getIntExtra(EXTRA_BLOCKED, 0);
            int inbox = intent.getIntExtra(EXTRA_INBOX, 0);
            String label = blocked > 0 ? (blocked + " WAIT") : (inbox > 0 ? (inbox + " INBOX") : "OK");
            bubble.setText(label);
            styleBubble(blocked);
        }
        return START_STICKY;
    }

    private void styleBubble(int blocked) {
        if (bubble == null) return;
        GradientDrawable gd = new GradientDrawable();
        gd.setColor(blocked > 0 ? Color.parseColor("#EEFF5500") : Color.parseColor("#DD1B1B19"));
        gd.setStroke(dp(1), blocked > 0 ? Color.parseColor("#FFFFFFFF") : Color.parseColor("#66FF5500"));
        gd.setCornerRadius(dp(20));
        bubble.setBackground(gd);
    }

    private int dp(int v) {
        return Math.round(v * getResources().getDisplayMetrics().density);
    }

    @Override
    public void onDestroy() {
        running = false;
        if (wm != null && bubble != null) {
            try { wm.removeView(bubble); } catch (Throwable ignored) {}
        }
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}

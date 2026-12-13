package org.ora.loomux;

import android.app.PendingIntent;
import android.appwidget.AppWidgetManager;
import android.appwidget.AppWidgetProvider;
import android.content.ComponentName;
import android.content.Context;
import android.content.Intent;
import android.widget.RemoteViews;

public class LoomuxWidgetProvider extends AppWidgetProvider {
    @Override
    public void onUpdate(Context context, AppWidgetManager appWidgetManager, int[] appWidgetIds) {
        updateAll(context, 0, 0, 0, "Tap Now or Voice to connect", true);
    }

    public static void updateAll(Context ctx, int blocked, int active, int inbox, String headline, boolean online) {
        try {
            AppWidgetManager mgr = AppWidgetManager.getInstance(ctx);
            ComponentName cn = new ComponentName(ctx, LoomuxWidgetProvider.class);
            int[] ids = mgr.getAppWidgetIds(cn);
            if (ids == null || ids.length == 0) return;

            RemoteViews views = new RemoteViews(ctx.getPackageName(), R.layout.widget_loomux);
            views.setTextViewText(R.id.widget_badge, online ? (blocked > 0 ? "⚡ ACTION" : "● LIVE") : "○ OFFLINE");
            views.setTextViewText(R.id.widget_counts,
                    blocked + " blocked · " + active + " active · " + inbox + " inbox");
            views.setTextViewText(R.id.widget_headline,
                    (headline != null && !headline.isEmpty()) ? headline : "All agents running smoothly.");

            Intent nowIntent = new Intent(ctx, MainActivity.class);
            nowIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            nowIntent.putExtra(MainActivity.EXTRA_OPEN, "now");
            PendingIntent nowPi = PendingIntent.getActivity(
                    ctx, 201, nowIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            views.setOnClickPendingIntent(R.id.widget_root, nowPi);
            views.setOnClickPendingIntent(R.id.widget_btn_now, nowPi);

            Intent voiceIntent = new Intent(ctx, MainActivity.class);
            voiceIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            voiceIntent.putExtra(MainActivity.EXTRA_OPEN, "voice");
            PendingIntent voicePi = PendingIntent.getActivity(
                    ctx, 202, voiceIntent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
            views.setOnClickPendingIntent(R.id.widget_btn_voice, voicePi);

            for (int id : ids) {
                mgr.updateAppWidget(id, views);
            }
        } catch (Throwable ignored) {}
    }
}

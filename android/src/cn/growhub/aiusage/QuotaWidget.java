package cn.growhub.aiusage;

import android.app.*;
import android.appwidget.*;
import android.content.*;
import android.view.View;
import android.os.Bundle;
import android.text.SpannableString;
import android.text.style.RelativeSizeSpan;
import android.text.style.StyleSpan;
import android.graphics.Typeface;
import android.widget.RemoteViews;
import java.util.*;

public final class QuotaWidget extends AppWidgetProvider {
    private static final String REFRESH = "cn.growhub.aiusage.REFRESH";
    private static final String NEXT = "cn.growhub.aiusage.NEXT";

    static ComponentName component(Context c) { return new ComponentName(c, QuotaWidget.class); }

    static void paint(Context c) {
        AppWidgetManager manager = AppWidgetManager.getInstance(c);
        int[] ids = manager.getAppWidgetIds(component(c));
        if (ids.length == 0) return;
        Cloud cloud = new Cloud(c);
        List<Quota> quotas = Quota.all(cloud.board());
        for (int id : ids) show(c, manager, id, cloud, quotas, false, false);
    }

    private static PendingIntent action(Context c, int id, String name) {
        Intent intent = new Intent(c, QuotaWidget.class).setAction(name).putExtra("widget", id);
        return PendingIntent.getBroadcast(c, id, intent, PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT);
    }

    private static CharSequence reading(RemoteViews v, Quota q, int i, int meter, boolean compact) {
        String label = q.labels.get(i);
        String value = q.values.get(i);
        int pct = q.percents.get(i);
        if (!compact && pct >= 0) {
            v.setProgressBar(meter, 100, pct, false);
            v.setViewVisibility(meter, View.VISIBLE);
        }
        SpannableString text = new SpannableString(label + (compact ? "  " : "\n") + value);
        int start = text.length() - value.length();
        text.setSpan(new RelativeSizeSpan(0.88f), 0, label.length(), 0);
        text.setSpan(new RelativeSizeSpan(compact ? 1.05f : 1.8f), start, text.length(), 0);
        text.setSpan(new StyleSpan(Typeface.BOLD), start, text.length(), 0);
        return text;
    }

    @Override public void onAppWidgetOptionsChanged(Context c, AppWidgetManager manager, int id, Bundle options) {
        paint(c);
    }

    private static void show(Context c, AppWidgetManager manager, int id, Cloud cloud, List<Quota> quotas,
                             boolean next, boolean loading) {
        RemoteViews v = new RemoteViews(c.getPackageName(), R.layout.widget);
        v.setOnClickPendingIntent(R.id.panel, Alerts.open(c));
        v.setOnClickPendingIntent(R.id.refresh, action(c, id, REFRESH));
        v.setOnClickPendingIntent(R.id.next, action(c, id, NEXT));
        v.setTextViewText(R.id.refresh, loading ? "更新中" : "刷新");
        v.setViewVisibility(R.id.refresh, cloud.signedIn() ? View.VISIBLE : View.GONE);
        String key = "widget." + id;
        Bundle options = manager.getAppWidgetOptions(id);
        boolean landscape = c.getResources().getConfiguration().orientation == android.content.res.Configuration.ORIENTATION_LANDSCAPE;
        int height = options.getInt(landscape ? AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT :
            AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT);
        boolean compact = height < 160;
        String title = "AI Bell";
        CharSequence first = cloud.signedIn() ? "等待 Mac 同步" : "点按登录", second = "";
        String note = cloud.signedIn() ? "请在 Mac 上登录同一账号" : "登录后查看剩余额度";
        v.setViewVisibility(R.id.firstMeter, View.GONE);
        v.setViewVisibility(R.id.secondMeter, View.GONE);
        int pages = 0, selected = 0;
        for (Quota q : quotas) {
            for (int offset = 0; offset < Math.max(1, q.labels.size()); offset += 2) {
                if ((q.id + "." + offset).equals(cloud.get(key))) selected = pages;
                pages++;
            }
        }
        if (pages > 0) {
            if (next) selected = (selected + 1) % pages;
            int pos = 0;
            for (Quota q : quotas) {
                int count = Math.max(1, (q.labels.size() + 1) / 2);
                if (selected >= pos + count) { pos += count; continue; }
                int offset = (selected - pos) * 2;
                cloud.prefs.edit().putString(key, q.id + "." + offset).apply();
                title = q.name + " · 剩余";
                if (q.labels.isEmpty()) first = q.status.isEmpty() ? "等待同步" : q.status;
                else first = reading(v, q, offset, R.id.firstMeter, compact);
                if (offset + 1 < q.labels.size()) second = reading(v, q, offset + 1, R.id.secondMeter, compact);
                note = (q.status.isEmpty() ? "" : q.status + " · ") + q.time + " · " + q.device;
                break;
            }
        }
        if (cloud.signedIn() && !cloud.get("error").isEmpty()) note = "刷新失败 · " + note;
        v.setTextViewText(R.id.title, title);
        v.setTextViewText(R.id.first, first);
        v.setTextViewText(R.id.second, second);
        v.setTextViewText(R.id.time, note);
        v.setViewVisibility(R.id.secondBox, second.length() == 0 ? View.GONE : View.VISIBLE);
        v.setViewVisibility(R.id.next, pages > 1 ? View.VISIBLE : View.GONE);
        manager.updateAppWidget(id, v);
    }

    @Override public void onDeleted(Context c, int[] ids) {
        SharedPreferences.Editor edit = new Cloud(c).prefs.edit();
        for (int id : ids) edit.remove("widget." + id);
        edit.apply();
    }

    @Override public void onReceive(Context c, Intent intent) {
        String action = intent.getAction();
        if (NEXT.equals(action) || REFRESH.equals(action)) {
            Cloud cloud = new Cloud(c);
            show(c, AppWidgetManager.getInstance(c), intent.getIntExtra("widget", -1),
                cloud, Quota.all(cloud.board()), NEXT.equals(action), REFRESH.equals(action));
        } else super.onReceive(c, intent);
        if (REFRESH.equals(action) || AppWidgetManager.ACTION_APPWIDGET_UPDATE.equals(action)) {
            paintOrRefresh(c);
        }
    }

    private void paintOrRefresh(Context c) {
        Cloud cloud = new Cloud(c);
        if (!cloud.signedIn()) { paint(c); return; }
        PendingResult result = goAsync();
        Cloud.queue.execute(() -> {
            try { cloud.refresh(); } finally { result.finish(); }
        });
    }
}

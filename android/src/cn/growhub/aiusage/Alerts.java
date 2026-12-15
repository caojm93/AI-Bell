package cn.growhub.aiusage;

import android.app.*;
import android.content.*;
import org.json.*;

final class Alerts {
    static PendingIntent open(Context c) {
        return PendingIntent.getActivity(c, 0, new Intent(c, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
    }

    static String message(JSONObject a) {
        String event;
        switch (a.optString("type")) {
            case "offline": event = "Mac 已离线"; break;
            case "authentication": event = "需要重新登录"; break;
            case "critical": event = "周额度即将耗尽"; break;
            case "high": event = "本周用量偏高"; break;
            default: event = "本周用量偏低";
        }
        return Quota.provider(a.optString("provider")) + " " + event;
    }

    static void deliver(Cloud cloud, JSONArray alerts, SharedPreferences.Editor edit) throws JSONException {
        NotificationManager manager = cloud.app.getSystemService(NotificationManager.class);
        long last = cloud.prefs.getLong("lastAlert", 0), latest = last;
        for (int i = alerts.length() - 1; i >= 0; i--) {
            JSONObject a = alerts.getJSONObject(i);
            long id = a.getLong("id");
            latest = Math.max(latest, id);
            if (id <= last || a.getLong("createdAt") < cloud.prefs.getLong("since", 0) ||
                !manager.areNotificationsEnabled()) continue;
            manager.createNotificationChannel(new NotificationChannel("quota", "额度提醒", NotificationManager.IMPORTANCE_DEFAULT));
            manager.notify("quota", (int)id, new Notification.Builder(cloud.app, "quota")
                .setSmallIcon(R.drawable.notify).setContentTitle(message(a)).setContentText(a.optString("deviceName"))
                .setContentIntent(open(cloud.app)).setAutoCancel(true).build());
        }
        edit.putLong("lastAlert", latest);
    }
}

package cn.growhub.aiusage;

import android.app.*;
import android.content.*;
import android.os.*;

public final class LiveSync extends Service {
    private final Handler handler = new Handler(Looper.getMainLooper());
    private Cloud cloud;
    static boolean running;

    private final Runnable update = new Runnable() {
        @Override public void run() {
            if (!cloud.signedIn()) { stopSelf(); return; }
            if (getSystemService(PowerManager.class).isInteractive()) Cloud.queue.execute(cloud::refresh);
            handler.postDelayed(this, 60_000);
        }
    };

    @Override public int onStartCommand(Intent intent, int flags, int startId) {
        if (intent == null || "stop".equals(intent.getAction())) { stopSelf(); return START_NOT_STICKY; }
        cloud = new Cloud(this);
        getSystemService(NotificationManager.class).createNotificationChannel(
            new NotificationChannel("live", "实时刷新", NotificationManager.IMPORTANCE_LOW));
        PendingIntent stop = PendingIntent.getService(this, 0, new Intent(this, LiveSync.class).setAction("stop"),
            PendingIntent.FLAG_IMMUTABLE);
        startForeground(42, new Notification.Builder(this, "live").setSmallIcon(R.drawable.notify)
            .setContentTitle("AI Bell · 实时刷新中").setContentText("亮屏时每分钟更新，2 小时后自动结束")
            .setContentIntent(Alerts.open(this)).setOngoing(true)
            .addAction(new Notification.Action.Builder(null, "结束刷新", stop).build()).build());
        running = true;
        handler.removeCallbacksAndMessages(null);
        handler.post(update);
        handler.postDelayed(this::stopSelf, 2 * 3600_000L);
        return START_NOT_STICKY;
    }

    @Override public void onTimeout(int startId, int fgsType) { stopSelf(); }
    @Override public void onDestroy() {
        running = false;
        handler.removeCallbacksAndMessages(null);
        super.onDestroy();
    }
    @Override public IBinder onBind(Intent intent) { return null; }
}

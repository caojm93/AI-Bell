package cn.growhub.aiusage;

import android.app.job.*;
import android.content.*;

public final class SyncJob extends JobService {
    static final int ID = 1001;

    static void schedule(Context c) {
        JobScheduler scheduler = c.getSystemService(JobScheduler.class);
        if (scheduler.getPendingJob(ID) == null)
            scheduler.schedule(new JobInfo.Builder(ID, new ComponentName(c, SyncJob.class))
                .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setPeriodic(15 * 60_000L).setPersisted(true).build());
    }

    @Override public boolean onStartJob(JobParameters params) {
        Cloud cloud = new Cloud(this);
        Cloud.queue.execute(() -> {
            try { cloud.refresh(); } finally { jobFinished(params, false); }
        });
        return true;
    }

    @Override public boolean onStopJob(JobParameters params) { return false; }
}

package cn.growhub.aiusage;

import android.app.*;
import android.appwidget.AppWidgetManager;
import android.content.*;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.provider.Settings;
import android.text.InputType;
import android.view.*;
import android.view.inputmethod.InputMethodManager;
import android.widget.*;
import org.json.JSONArray;
import java.util.List;

public final class MainActivity extends Activity {
    private static final int ACCENT = 0xff185acf, INK = 0xff10294d, GRAY = 0xff526480, RED = 0xffab481f;
    private Cloud cloud;
    private ScrollView scroll;
    private LinearLayout root;
    private boolean busy, active, register;
    private final Handler handler = new Handler(Looper.getMainLooper());
    private int pollMinutes = 1;
    private final Runnable poll = new Runnable() {
        @Override public void run() {
            if (!active || !cloud.signedIn() || busy) return;
            if (LiveSync.running) {
                // The live service owns the network request. Only repaint its cached result.
                dashboard();
                schedulePoll(false);
            } else refresh(true);
        }
    };

    private void schedulePoll(boolean unchanged) {
        handler.removeCallbacks(poll);
        pollMinutes = unchanged ? Math.min(5, pollMinutes * 2) : 1;
        if (active && cloud.signedIn()) handler.postDelayed(poll, pollMinutes * 60_000L);
    }

    @Override public void onCreate(Bundle saved) {
        super.onCreate(saved);
        cloud = new Cloud(this);
        scroll = new ScrollView(this);
        scroll.setClipToPadding(true);
        scroll.setOnApplyWindowInsetsListener((v, insets) -> {
            v.setPadding(insets.getSystemWindowInsetLeft(), insets.getSystemWindowInsetTop(),
                insets.getSystemWindowInsetRight(), insets.getSystemWindowInsetBottom());
            return insets;
        });
        root = column();
        root.setPadding(dp(20), dp(16), dp(20), dp(26));
        scroll.addView(root);
        setContentView(scroll);
        if (!cloud.signedIn()) form("", cloud.get("error"));
    }

    @Override public void onResume() {
        super.onResume();
        active = true;
        if (cloud.signedIn()) {
            SyncJob.schedule(this);
            dashboard();
            pollMinutes = 1;
            if (LiveSync.running) schedulePoll(false);
            else refresh(false);
        } else if (root.getTag() != null) form("", cloud.get("error"));
    }

    @Override public void onPause() {
        active = false;
        handler.removeCallbacks(poll);
        super.onPause();
    }

    private int dp(int size) { return Math.round(size * getResources().getDisplayMetrics().density); }
    private LinearLayout column() {
        LinearLayout box = new LinearLayout(this);
        box.setOrientation(LinearLayout.VERTICAL);
        return box;
    }
    private GradientDrawable shape(int color, int radius) {
        GradientDrawable shape = new GradientDrawable();
        shape.setCornerRadius(dp(radius));
        shape.setColor(color);
        return shape;
    }
    private LinearLayout card() {
        LinearLayout box = column();
        box.setPadding(dp(17), dp(12), dp(17), dp(14));
        box.setBackground(shape(0xffffffff, 20));
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = dp(14);
        root.addView(box, params);
        return box;
    }
    private TextView text(LinearLayout box, String value, int size, int color) {
        TextView t = new TextView(this);
        t.setText(value);
        t.setTextSize(size);
        t.setTextColor(color);
        t.setPadding(0, dp(4), 0, dp(4));
        if (size >= 17) t.setTypeface(Typeface.DEFAULT_BOLD);
        box.addView(t);
        return t;
    }
    private Button button(LinearLayout box, String label, boolean primary, View.OnClickListener action) {
        Button b = new Button(this);
        b.setText(label);
        b.setTextSize(15);
        b.setAllCaps(false);
        b.setTextColor(primary ? 0xffffffff : ACCENT);
        b.setBackground(shape(primary ? ACCENT : 0xffe8f0ff, 13));
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, dp(46));
        params.topMargin = dp(10);
        b.setOnClickListener(v -> { if (!busy) action.onClick(v); });
        box.addView(b, params);
        return b;
    }
    private EditText field(LinearLayout box, String label, boolean secret) {
        EditText edit = new EditText(this);
        edit.setSingleLine(true);
        edit.setTextSize(16);
        edit.setHint(label);
        edit.setInputType(InputType.TYPE_CLASS_TEXT | (secret ? InputType.TYPE_TEXT_VARIATION_PASSWORD :
            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS));
        if (secret) edit.setTypeface(Typeface.DEFAULT);
        box.addView(edit);
        return edit;
    }

    private void form(String username, String error) {
        root.removeAllViews();
        root.setTag(null);
        text(root, "AI Bell", 16, ACCENT);
        text(root, "在手机上查看剩余额度", 26, INK);
        text(root, "用 Mac 上的 AI Bell 账号登录，就能查看最新用量、接收提醒和添加桌面小组件。", 15, GRAY);
        LinearLayout box = card();
        text(box, register ? "创建账号" : "登录", 20, INK);
        EditText user = field(box, "账号", false);
        user.setText(username);
        user.setAutofillHints(View.AUTOFILL_HINT_USERNAME);
        EditText pass = field(box, register ? "密码（至少 12 个字符）" : "密码", true);
        pass.setAutofillHints(register ? "newPassword" : View.AUTOFILL_HINT_PASSWORD);
        EditText confirm = register ? field(box, "再次输入密码", true) : null;
        if (register) text(box, "请用 3–32 位英文字母或数字作为账号，也可以在首位之后使用 _ 或 -。", 13, GRAY);
        TextView warning = text(box, error, 14, RED);
        warning.setVisibility(error.isEmpty() ? View.GONE : View.VISIBLE);
        EditText server = new EditText(this);
        Button submit = button(box, register ? "注册并登录" : "登录", true, v -> {
            String account = user.getText().toString().trim(), password = pass.getText().toString();
            String origin = server.getText().toString().trim().replaceFirst("/$", "");
            warning.setVisibility(View.VISIBLE);
            if (account.isEmpty() || password.isEmpty()) { warning.setText("请填写账号和密码。"); return; }
            if (confirm != null && !confirm.getText().toString().equals(password)) {
                warning.setText("两次密码不一致。"); return;
            }
            getSystemService(InputMethodManager.class).hideSoftInputFromWindow(v.getWindowToken(), 0);
            busy = true;
            warning.setTextColor(GRAY);
            warning.setText("正在连接…");
            Cloud.queue.execute(() -> {
                try {
                    cloud.login(origin, account, password, register);
                    runOnUiThread(() -> {
                        busy = false;
                        if (isDestroyed()) return;
                        dashboard();
                        scroll.scrollTo(0, 0);
                        schedulePoll(false);
                    });
                } catch (Exception e) {
                    runOnUiThread(() -> {
                        busy = false;
                        warning.setTextColor(RED);
                        warning.setText(e instanceof Cloud.Problem ? e.getMessage() : "连接失败，请检查网络再试一次。");
                    });
                }
            });
        });
        (confirm == null ? pass : confirm).setOnEditorActionListener((v, id, e) -> { submit.performClick(); return true; });
        button(box, register ? "已有账号？去登录" : "第一次使用？注册账号", false, v -> {
            String chosen = server.getText().toString().trim();
            if (!chosen.isEmpty()) cloud.prefs.edit().putString("server", chosen).apply();
            register = !register;
            form(user.getText().toString(), "");
        });
        text(root, "首次使用", 17, INK).setPadding(0, dp(22), 0, dp(4));
        text(root, "在 Mac 菜单栏打开 AI Bell，点「登录 / 注册」，用同一账号开启同步。Mac 保持运行时，手机就能收到更新。", 14, GRAY);
        server.setText(cloud.server());
        server.setSingleLine();
        server.setTextSize(14);
        server.setHint("https://");
        server.setVisibility(Cloud.DEFAULT.equals(cloud.server()) ? View.GONE : View.VISIBLE);
        button(root, "使用自建服务", false, v -> server.setVisibility(server.getVisibility() == View.GONE ? View.VISIBLE : View.GONE));
        root.addView(server);
    }

    private void refresh(boolean automatic) {
        if (busy) return;
        handler.removeCallbacks(poll);
        busy = true;
        Cloud.queue.execute(() -> {
            boolean unchanged = cloud.refresh();
            runOnUiThread(() -> {
                busy = false;
                if (!active || isDestroyed()) return;
                dashboard();
                schedulePoll(automatic && unchanged && !LiveSync.running);
            });
        });
    }

    private void dashboard() {
        if (!cloud.signedIn()) { register = false; form("", cloud.get("error")); return; }
        root.removeAllViews();
        root.setTag("signedIn");
        text(root, "AI Bell    /    " + cloud.get("account"), 15, ACCENT);
        text(root, "剩余额度", 27, INK);
        if (!cloud.get("error").isEmpty()) text(root, cloud.get("error"), 14, RED);
        LinearLayout actions = column();
        actions.setOrientation(LinearLayout.HORIZONTAL);
        root.addView(actions);
        Button refresh = button(actions, "刷新额度", false, v -> { ((Button)v).setText("刷新中…"); refresh(false); });
        Button add = button(actions, "桌面小组件", true, v -> scroll.smoothScrollTo(0, root.findViewWithTag("widget").getTop() - dp(10)));
        for (Button b : new Button[]{refresh, add}) {
            LinearLayout.LayoutParams params = (LinearLayout.LayoutParams) b.getLayoutParams();
            params.width = 0;
            params.weight = 1;
            if (b == add) params.leftMargin = dp(10);
        }
        List<Quota> quotas = Quota.all(cloud.board());
        if (quotas.isEmpty()) {
            LinearLayout box = card();
            text(box, "等待 Mac 同步", 18, INK);
            text(box, "在 Mac 菜单栏打开 AI Bell，点「登录 / 注册」，用 " + cloud.get("account") + " 登录并开启同步。", 15, GRAY);
        }
        for (Quota q : quotas) {
            LinearLayout box = card();
            text(box, q.name, 20, INK);
            text(box, q.device + "  ·  " + q.time, 13, GRAY);
            if (!q.status.isEmpty()) text(box, q.status + "，以下为上次读数", 14, RED);
            for (int i = 0; i < q.labels.size(); i++) {
                int pct = q.percents.get(i);
                int color = pct >= 0 && pct < 15 ? RED : ACCENT;
                text(box, q.labels.get(i) + "    " + q.values.get(i), 17, color);
                if (pct >= 0) {
                    ProgressBar meter = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
                    meter.setProgressTintList(ColorStateList.valueOf(color));
                    meter.setProgress(pct);
                    box.addView(meter, -1, dp(9));
                }
                if (!q.resets.get(i).isEmpty()) text(box, q.resets.get(i), 12, GRAY);
            }
        }
        LinearLayout box = card();
        box.setTag("widget");
        text(box, "桌面小组件", 19, INK);
        text(box, "默认由系统定时更新，点「刷新」可立即获取云端读数。实时模式亮屏时每分钟刷新，2 小时后自动结束。", 14, GRAY);
        AppWidgetManager widgets = AppWidgetManager.getInstance(this);
        if (widgets.isRequestPinAppWidgetSupported())
            button(box, "添加到桌面", true, v -> widgets.requestPinAppWidget(QuotaWidget.component(this), null, null));
        else text(box, "长按手机桌面空白处，打开「小组件」，选择 AI Bell。", 14, ACCENT);
        button(box, LiveSync.running ? "结束实时刷新" : "开启实时刷新 · 2 小时", false, v -> {
            Intent intent = new Intent(this, LiveSync.class);
            if (LiveSync.running) stopService(intent);
            else {
                try { startForegroundService(intent); }
                catch (IllegalStateException e) { Toast.makeText(this, "系统暂时限制实时刷新，请稍后再试。", Toast.LENGTH_LONG).show(); }
            }
            schedulePoll(false);
            v.postDelayed(() -> { if (active) dashboard(); }, 400);
        });
        LinearLayout alerts = card();
        text(alerts, "额度提醒", 19, INK);
        JSONArray events = cloud.board().optJSONArray("alerts");
        if (events == null || events.length() == 0) text(alerts, "暂无提醒", 14, GRAY);
        else for (int i = 0; i < Math.min(events.length(), 5); i++) {
            text(alerts, Alerts.message(events.optJSONObject(i)), 15, INK);
            text(alerts, Quota.date(events.optJSONObject(i).optLong("createdAt")), 12, GRAY);
        }
        boolean enabled = getSystemService(NotificationManager.class).areNotificationsEnabled();
        button(alerts, enabled ? "管理通知" : "开启通知", false, v -> {
            if (!enabled && Build.VERSION.SDK_INT >= 33 && !cloud.prefs.getBoolean("asked", false)) {
                cloud.prefs.edit().putBoolean("asked", true).apply();
                requestPermissions(new String[]{android.Manifest.permission.POST_NOTIFICATIONS}, 1);
            } else startActivity(new Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, getPackageName()));
        });
        button(root, "退出登录", false, v -> {
            busy = true;
            ((Button)v).setText("正在退出…");
            handler.removeCallbacks(poll);
            Cloud.queue.execute(() -> {
                cloud.logout();
                runOnUiThread(() -> { busy = false; register = false; form("", ""); scroll.scrollTo(0, 0); });
            });
        });
    }
}

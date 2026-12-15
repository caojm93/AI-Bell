package cn.growhub.aiusage;

import org.json.*;
import java.text.*;
import java.util.*;

final class Quota {
    final String device, name, id, status, time;
    final List<String> labels = new ArrayList<>(), values = new ArrayList<>(), resets = new ArrayList<>();
    final List<Integer> percents = new ArrayList<>();
    private static final String[] KINDS = {"session","weekly","daily","sonnet","fable","sparkSession","sparkWeekly",
        "totalUsage","autoUsage","apiUsage","credits","chat","completions","claudePool","claudePoolWeekly",
        "argonWeekly","webSearches","freeTrial"};
    private static final String[] LABELS = {"会话","本周","今日","Sonnet 周","Fable 周","Spark 会话","Spark 周",
        "总额度","自动模式","API","点数","对话","补全","Claude","Claude 周","Argon 周","搜索","试用"};

    static String provider(String key) {
        switch (key) {
            case "claude": return "Claude Code";
            case "copilot": return "GitHub Copilot";
            case "commandCode": return "Command Code";
            case "tokenHarbor": return "Token Harbor";
            case "zai": return "Z.ai";
            default: return key.isEmpty() ? "" : Character.toUpperCase(key.charAt(0)) + key.substring(1);
        }
    }

    static String date(long ms) { return new SimpleDateFormat("MM/dd HH:mm", Locale.CHINA).format(new Date(ms)); }

    private Quota(JSONObject mac, JSONObject sample, long now) throws JSONException {
        device = mac.getString("name");
        id = mac.getString("id") + "." + sample.getString("provider");
        name = provider(sample.getString("provider"));
        long fetched = sample.optLong("fetchedAt");
        time = fetched > 0 ? date(fetched) : "等待同步";
        status = now - mac.optLong("lastSeenAt", mac.optLong("createdAt")) > 45 * 60000L ? "Mac 离线" :
            "authentication".equals(sample.optString("failure")) ? "请在 Mac 重新登录" :
            !sample.isNull("failure") || now - fetched > 90 * 60000L ? "数据过期" : "";
        JSONArray windows = sample.getJSONArray("windows");
        DecimalFormat number = new DecimalFormat("0.#", DecimalFormatSymbols.getInstance(Locale.ROOT));
        for (int i = 0; i < windows.length(); i++) {
            JSONObject w = windows.getJSONObject(i);
            String kind = w.getString("kind");
            int index = Arrays.asList(KINDS).indexOf(kind);
            labels.add(index < 0 ? kind : LABELS[index]);
            long reset = w.optLong("resetsAt");
            boolean expired = reset > 0 && reset <= now;
            double remaining = Math.max(0, Math.min(100, 100 - w.getDouble("usedPercent")));
            values.add(expired ? "待更新" : number.format(remaining) + "%");
            percents.add(expired ? -1 : (int)Math.round(remaining));
            resets.add(expired || reset == 0 ? "" : date(reset) + " 重置");
        }
        JSONObject bill = sample.optJSONObject("billing");
        if (bill != null && "credits".equals(bill.optString("kind"))) {
            labels.add("点数"); values.add(bill.getString("remainingCredits")); percents.add(-1); resets.add("");
        }
    }

    static List<Quota> all(JSONObject board) {
        List<Quota> results = new ArrayList<>();
        long now = System.currentTimeMillis();
        try {
            JSONArray devices = board.getJSONArray("devices");
            for (int i = 0; i < devices.length(); i++) {
                JSONObject d = devices.getJSONObject(i);
                if ("viewer".equals(d.getString("role")) || !d.isNull("signedOutAt")) continue;
                JSONArray providers = d.getJSONArray("providers");
                for (int j = 0; j < providers.length(); j++)
                    results.add(new Quota(d, providers.getJSONObject(j), now));
            }
        } catch (JSONException ignored) { /* The first sync has not completed. */ }
        String monitor = board.optString("monitorDeviceId") + ".";
        results.sort(Comparator.comparingInt(q -> (q.labels.isEmpty() ? 2 : 0) + (q.id.startsWith(monitor) ? 0 : 1)));
        return results;
    }
}

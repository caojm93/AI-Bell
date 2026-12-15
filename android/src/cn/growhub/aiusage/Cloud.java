package cn.growhub.aiusage;

import android.app.*;
import android.content.*;
import android.content.pm.ApplicationInfo;
import android.os.Build;
import android.security.keystore.*;
import android.util.Base64;
import org.json.*;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.*;
import java.util.*;
import java.util.concurrent.*;
import javax.crypto.*;
import javax.crypto.spec.*;

final class Cloud {
    static final String DEFAULT = "https://usage.growhub.cn";
    static final ExecutorService queue = Executors.newSingleThreadExecutor();
    final Context app;
    final SharedPreferences prefs;

    Cloud(Context context) {
        app = context.getApplicationContext();
        prefs = app.getSharedPreferences("cloud", Context.MODE_PRIVATE);
    }

    String get(String key) { return prefs.getString(key, ""); }
    boolean signedIn() { return prefs.contains("token"); }
    String server() { return prefs.getString("server", DEFAULT); }

    static class Problem extends Exception {
        final int status;
        Problem(int status, String text) { super(text); this.status = status; }
    }

    private JSONObject request(String server, String path, JSONObject data, String token) throws Exception {
        HttpURLConnection http = (HttpURLConnection) new URL(server + "/v1/" + path).openConnection();
        http.setInstanceFollowRedirects(false);
        http.setUseCaches(false);
        http.setConnectTimeout(4000);
        http.setReadTimeout(4500);
        if (token != null) http.setRequestProperty("Authorization", "Bearer " + token);
        if (path.equals("dashboard") && prefs.contains("etag") && prefs.contains("board"))
            http.setRequestProperty("If-None-Match", get("etag"));
        try {
            if (data != null) {
                http.setDoOutput(true);
                http.setRequestProperty("Content-Type", "application/json");
                try (OutputStream out = http.getOutputStream()) {
                    out.write(data.toString().getBytes(StandardCharsets.UTF_8));
                }
            }
            int code = http.getResponseCode();
            if (code == 304 && path.equals("dashboard")) return null;
            if (code < 200 || code >= 300) {
                throw new Problem(code, code == 401 ? "账号或密码不正确，请重新输入。" :
                    code == 409 ? "账号已存在，请直接登录。" :
                    code == 429 ? "操作频繁，请稍后再试。" : "同步失败，请检查服务地址或稍后重试。");
            }
            try (InputStream in = http.getInputStream(); ByteArrayOutputStream bytes = new ByteArrayOutputStream()) {
                byte[] buffer = new byte[8192];
                int n;
                while ((n = in.read(buffer)) != -1) {
                    if (bytes.size() + n > 4194304) throw new IOException();
                    bytes.write(buffer, 0, n);
                }
                JSONObject result = new JSONObject(bytes.toString("UTF-8"));
                if (path.equals("dashboard")) result.put("_etag", http.getHeaderField("ETag"));
                return result;
            }
        } finally { http.disconnect(); }
    }

    private static String hex(byte[] bytes) {
        StringBuilder out = new StringBuilder();
        for (byte b : bytes) out.append(String.format(Locale.ROOT, "%02x", b & 255));
        return out.toString();
    }

    private static SecretKey key() throws Exception {
        KeyStore keys = KeyStore.getInstance("AndroidKeyStore");
        keys.load(null);
        String alias = "usage.device";
        if (keys.containsAlias(alias)) return (SecretKey) keys.getKey(alias, null);
        KeyGenerator generator = KeyGenerator.getInstance("AES", "AndroidKeyStore");
        generator.init(new KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT | KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build());
        return generator.generateKey();
    }

    private String token() throws Exception {
        Cipher c = Cipher.getInstance("AES/GCM/NoPadding");
        c.init(Cipher.DECRYPT_MODE, key(), new GCMParameterSpec(128, Base64.decode(get("iv"), Base64.DEFAULT)));
        c.updateAAD(server().getBytes(StandardCharsets.UTF_8));
        return new String(c.doFinal(Base64.decode(get("token"), Base64.DEFAULT)), StandardCharsets.UTF_8);
    }

    void login(String origin, String user, String password, boolean register) throws Exception {
        String account = user.trim().toLowerCase(Locale.ROOT);
        boolean local = (app.getApplicationInfo().flags & ApplicationInfo.FLAG_DEBUGGABLE) != 0;
        if (!origin.matches("https://[a-zA-Z0-9.-]+(:[0-9]{1,5})?") &&
            !(local && origin.matches("http://127[.]0[.]0[.]1:[0-9]{1,5}")))
            throw new Problem(0, "请输入完整的 HTTPS 服务地址。");
        String installation = prefs.getString("installation", UUID.randomUUID().toString());
        JSONObject input = new JSONObject().put("account", account).put("name", "Android · " + Build.MODEL)
            .put("role", "viewer").put("installationId", installation);
        if (!register && account.contains("@")) input.put("key", password);
        else {
            if (!account.matches("[a-z0-9][a-z0-9_-]{2,31}"))
                throw new Problem(0, "账号限 3–32 位英文字母、数字、下划线或短横线，以字母或数字开头。");
            if ((register && password.codePointCount(0, password.length()) < 12) || password.getBytes(StandardCharsets.UTF_8).length > 256)
                throw new Problem(0, "密码至少 12 个字符，最多 256 字节。");
            byte[] salt = new byte[16];
            if (register) {
                new SecureRandom().nextBytes(salt);
                input.put("salt", hex(salt));
            } else {
                String value = request(origin, "account/salt", new JSONObject().put("account", account), null).getString("salt");
                if (!value.matches("[0-9a-f]{32}")) throw new IOException();
                for (int i = 0; i < 16; i++) salt[i] = (byte) Integer.parseInt(value.substring(i*2, i*2+2), 16);
            }
            PBEKeySpec spec = new PBEKeySpec(password.toCharArray(), salt, 600000, 256);
            input.put("verifier", hex(SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256").generateSecret(spec).getEncoded()));
            spec.clearPassword();
        }
        Cipher cipher = Cipher.getInstance("AES/GCM/NoPadding");
        cipher.init(Cipher.ENCRYPT_MODE, key());
        cipher.updateAAD(origin.getBytes(StandardCharsets.UTF_8));
        JSONObject auth = request(origin, register ? "device/register" : "device/login", input, null);
        String token = auth.getString("token");
        if (!token.matches("[0-9a-f]{64}") || !account.equals(auth.getString("account"))) throw new IOException();
        prefs.edit().clear().putString("server", origin).putString("installation", installation)
            .putString("account", account).putString("iv", Base64.encodeToString(cipher.getIV(), Base64.NO_WRAP))
            .putString("token", Base64.encodeToString(cipher.doFinal(token.getBytes(StandardCharsets.UTF_8)), Base64.NO_WRAP))
            .putLong("since", System.currentTimeMillis()).apply();
        SyncJob.schedule(app);
        refresh();
    }

    void logout() {
        try {
            request(server(), "device/sign-out", new JSONObject().put("installationId", get("installation")), token());
        } catch (Exception ignored) { /* Always remove this phone's access, including when offline. */ }
        clear("");
    }

    private void clear(String reason) {
        prefs.edit().clear().putString("installation", get("installation")).putString("server", server())
            .putString("error", reason).apply();
        app.stopService(new Intent(app, LiveSync.class));
        app.getSystemService(android.app.job.JobScheduler.class).cancel(SyncJob.ID);
        app.getSystemService(NotificationManager.class).cancelAll();
        QuotaWidget.paint(app);
    }

    JSONObject board() {
        try { return new JSONObject(get("board")); } catch (JSONException ignored) { return new JSONObject(); }
    }

    // True only for a successful conditional request with an unchanged dashboard.
    boolean refresh() {
        if (!signedIn()) return false;
        boolean unchanged = false;
        try {
            JSONObject board = request(server(), "dashboard", null, token());
            SharedPreferences.Editor edit = prefs.edit().remove("error");
            if (board != null) {
                if (!get("account").equals(board.getString("account"))) throw new IOException();
                edit.putString("etag", board.optString("_etag", null)).putString("board", board.toString());
                Alerts.deliver(this, board.getJSONArray("alerts"), edit);
            }
            edit.putLong("updated", System.currentTimeMillis()).apply();
            unchanged = board == null;
        } catch (Exception e) {
            if (e instanceof Problem && ((Problem)e).status == 401 || e instanceof GeneralSecurityException) {
                clear("登录已失效，请重新登录。");
                return false;
            }
            prefs.edit().putString("error", "刷新失败，请检查网络后重试。").apply();
        }
        QuotaWidget.paint(app);
        return unchanged;
    }
}

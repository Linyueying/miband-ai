package com.yueying.bandai_clean;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;

import com.yueying.bandai_clean.core.BuildInfo;
import com.yueying.bandai_clean.core.ChatLog;
import com.yueying.bandai_clean.core.ChatProxy;
import com.yueying.bandai_clean.core.ConfigSync;
import com.yueying.bandai_clean.core.ContextStore;
import com.yueying.bandai_clean.core.CrashLog;
import com.yueying.bandai_clean.core.RequestLog;
import com.yueying.bandai_clean.core.SecretStore;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;

import io.flutter.embedding.android.FlutterActivity;
import io.flutter.embedding.engine.FlutterEngine;
import io.flutter.plugin.common.MethodChannel;

/**
 * 独立版 BandAI：界面是 Flutter Material 3，后端是我们自己写的 v2 链路
 * （手环只发一句，手机端选供应商、拼上下文、发 HTTP、把结果回推）。
 *
 * 跟旧的注入版相比没有任何宿主代码：设备状态来自 XmsLink，配置/历史/日志来自 core 包。
 */
public class MainActivity extends FlutterActivity {

    private static final String CHANNEL = "bandai/ui";
    private static final String PREF = "bandai_cfg";

    private XmsLink link;
    private MethodChannel channel;
    private XmsLink.Sink sink;
    private final java.util.ArrayList<String> logs = new java.util.ArrayList<>();
    private static final int REQ_EXPORT = 0x9A01;
    private static final int REQ_IMPORT = 0x9A02;
    private static final int REQ_NOTIFY = 0x9A03;
    private boolean exportIncludeKeys = true;

    @Override
    public void configureFlutterEngine(FlutterEngine engine) {
        super.configureFlutterEngine(engine);

        CrashLog.install(this);
        ChatLog.setListener(new Runnable() {
            public void run() {
                pushState();
            }
        });

        link = XmsLink.get(this);
        sink = new XmsLink.Sink() {
            @Override
            public void onState(JSONObject state) {
                pushState();
            }

            @Override
            public void onLog(String line) {
                logs.add(line);
                while (logs.size() > 6) logs.remove(0);
            }
        };
        link.addSink(sink);
        LinkService.start(this);

        channel = new MethodChannel(engine.getDartExecutor().getBinaryMessenger(), CHANNEL);
        channel.setMethodCallHandler(new MethodChannel.MethodCallHandler() {
            public void onMethodCall(io.flutter.plugin.common.MethodCall call, MethodChannel.Result result) {
                // 连通性测试要等 HTTP 结果，单独走一条会把结果直接回给界面的路径。
                if ("testProvider".equals(call.method)) {
                    testProvider(call.arguments, result);
                    return;
                }
                try {
                    handle(call.method, call.arguments);
                    result.success(null);
                } catch (Throwable t) {
                    result.error("bridge", String.valueOf(t), null);
                }
            }
        });

        link.requestLaunch();
        link.refresh();
        pushState();
    }

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        migratePlaintextKeys();
        requestNotifyPermission();
    }

    /**
     * 老版本把 API Key 明文存在 providers 里：启动时逐个加密成 enc:v1: 密文。
     * 已是密文的跳过（幂等，每次启动跑都安全）；某个 Key 加密失败就保留原样
     * 等下次启动再试，不因为迁移失败把 Key 弄丢。
     */
    private void migratePlaintextKeys() {
        try {
            SharedPreferences sp = getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONArray arr = providers(sp);
            boolean changed = false;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject p = arr.optJSONObject(i);
                if (p == null) continue;
                String key = p.optString("key", "");
                if (key.length() == 0 || SecretStore.isEncrypted(key)) continue;
                try {
                    p.put("key", SecretStore.encrypt(key));
                    changed = true;
                } catch (Throwable t) {
                    logs.add("Key 迁移加密失败，下次启动重试: " + t.getMessage());
                }
            }
            if (changed) sp.edit().putString("providers", arr.toString()).apply();
        } catch (Throwable ignored) {
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        // 回到前台补一次体检：设备可能刚连回来，注册也可能是死的
        if (link != null) {
            try {
                link.requestLaunch();
                link.ensureStarted();
                link.tick();
            } catch (Throwable ignored) {
            }
        }
    }

    @Override
    protected void onDestroy() {
        if (link != null && sink != null) link.removeSink(sink);
        super.onDestroy();
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults);
        if (requestCode == REQ_NOTIFY && grantResults != null && grantResults.length > 0
                && grantResults[0] == android.content.pm.PackageManager.PERMISSION_GRANTED) {
            // 授权之前 post 的常驻通知会被系统直接丢掉，这里重贴一次
            LinkService.start(this);
        }
    }

    /** 通知权限：Android 13 起前台服务的通知要用户同意才显示，没同意也照常服务。 */
    private void requestNotifyPermission() {
        if (Build.VERSION.SDK_INT < 33) return;
        try {
            if (checkSelfPermission("android.permission.POST_NOTIFICATIONS")
                    != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                requestPermissions(new String[]{"android.permission.POST_NOTIFICATIONS"}, REQ_NOTIFY);
            }
        } catch (Throwable ignored) {
        }
    }

    // ---------- 界面操作 ----------

    private void handle(String method, Object args) {
        SharedPreferences sp = getSharedPreferences(PREF, Context.MODE_PRIVATE);
        JSONObject a = args instanceof java.util.Map
                ? new JSONObject((java.util.Map<?, ?>) args) : new JSONObject();

        if ("ready".equals(method)) {
            pushState();
            return;
        }
        if ("refresh".equals(method)) {
            link.refresh();
            return;
        }
        if ("setDefault".equals(method)) {
            sp.edit().putInt("default", a.optInt("index", 0)).apply();
        } else if ("saveProvider".equals(method)) {
            saveProvider(sp, a.optInt("index", -1), a.optJSONObject("provider"));
        } else if ("deleteProvider".equals(method)) {
            deleteProvider(sp, a.optInt("index", -1));
        } else if ("setPrompt".equals(method)) {
            sp.edit().putString("system_prompt", a.optString("text", "")).apply();
        } else if ("toggleContext".equals(method)) {
            ContextStore.setEnabled(this, a.optBoolean("enabled", true));
        } else if ("toggleChatLog".equals(method)) {
            ChatLog.setEnabled(this, a.optBoolean("enabled", true));
        } else if ("clearContext".equals(method)) {
            ContextStore.clearAll(this);
            toast("已清空上下文");
        } else if ("saveChip".equals(method)) {
            saveChip(sp, a.optInt("index", -1), a.optString("text", ""));
        } else if ("clearChat".equals(method)) {
            ChatLog.clear(this);
            toast("已清空最近对话");
        } else if ("pushHello".equals(method)) {
            if (providers(sp).length() == 0) {
                toast("先添加一个供应商");
            } else {
                ConfigSync.pushHello(this);
                toast("已推送配置");
            }
        } else if ("startListen".equals(method)) {
            link.setAutoListen(true);
            LinkService.start(this);
            link.ensureStarted();
        } else if ("stopListen".equals(method)) {
            link.setAutoListen(false);
            link.stopListen();
            LinkService.stop(this);
        } else if ("toggleAutoListen".equals(method)) {
            boolean on = a.optBoolean("enabled", true);
            link.setAutoListen(on);
            if (on) LinkService.start(this);
            else LinkService.stop(this);
        } else if ("requestPermission".equals(method)) {
            link.requestPermission();
        } else if ("clearCrash".equals(method)) {
            CrashLog.clear(this);
        } else if ("exportConfig".equals(method)) {
            exportIncludeKeys = a.optBoolean("includeKeys", true);
            startPicker(REQ_EXPORT);
        } else if ("importConfig".equals(method)) {
            startPicker(REQ_IMPORT);
        } else if ("finish".equals(method)) {
            runOnUiThread(new Runnable() {
                public void run() {
                    finish();
                }
            });
        }
        pushState();
    }

    private void saveProvider(SharedPreferences sp, int index, JSONObject src) {
        if (src == null) return;
        try {
            JSONArray arr = providers(sp);
            JSONObject p = new JSONObject();
            p.put("name", src.optString("name", ""));
            p.put("baseUrl", src.optString("baseUrl", ""));
            // Key 落盘前加密；加密失败走 catch 中止保存，绝不存明文
            p.put("key", SecretStore.encrypt(src.optString("key", "")));
            p.put("model", src.optString("model", ""));
            String think = src.optString("think", "");
            if (!think.isEmpty()) p.put("think", think);
            JSONArray out = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                if (i != index) out.put(arr.opt(i));
            }
            if (index >= 0 && index < arr.length()) out.put(index, p);
            else out.put(p);
            sp.edit().putString("providers", out.toString()).apply();
        } catch (Throwable t) {
            toast("保存失败：" + t.getMessage());
        }
    }

    private void deleteProvider(SharedPreferences sp, int index) {
        try {
            JSONArray arr = providers(sp);
            JSONArray out = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                if (i != index) out.put(arr.opt(i));
            }
            int def = sp.getInt("default", 0);
            if (def >= out.length()) def = 0;
            sp.edit().putString("providers", out.toString()).putInt("default", def).apply();
        } catch (Throwable ignored) {
        }
    }

    private void saveChip(SharedPreferences sp, int index, String text) {
        try {
            String t = text == null ? "" : text.trim();
            JSONArray arr = new JSONArray(sp.getString("chips", "[]"));
            JSONArray out = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                if (i != index) out.put(arr.opt(i));
            }
            if (!t.isEmpty()) {
                if (index >= 0 && index < arr.length()) out.put(index, t);
                else out.put(t);
            }
            sp.edit().putString("chips", out.toString()).apply();
        } catch (Throwable ignored) {
        }
    }

    /**
     * 连通性测试：真的发一次最小的 chat/completions，把「状态码 + 耗时 + 回包片段」
     * 直接回给界面。旧实现只丢一条 toast，而 toast 在界面上根本没被渲染，
     * 看起来就是「点了没反应」。
     */
    private void testProvider(Object args, final MethodChannel.Result result) {
        final SharedPreferences sp = getSharedPreferences(PREF, Context.MODE_PRIVATE);
        JSONObject a = args instanceof java.util.Map
                ? new JSONObject((java.util.Map<?, ?>) args) : new JSONObject();
        final JSONObject p = providers(sp).optJSONObject(a.optInt("index", 0));
        if (p == null) {
            replyTest(result, probeResult(false, "找不到这个供应商", 0, 0, "").toString());
            return;
        }
        final String name = p.optString("name", "供应商");
        final String baseUrl = p.optString("baseUrl", "");
        String storedKey = p.optString("key", "");
        final String key;
        try {
            key = SecretStore.decrypt(storedKey);
        } catch (Throwable t) {
            replyTest(result, probeResult(false, "API Key 解密失败", 0, 0, String.valueOf(t.getMessage())).toString());
            return;
        }
        final String model = p.optString("model", "");
        new Thread(new Runnable() {
            public void run() {
                JSONObject out;
                String b = baseUrl == null ? "" : baseUrl.trim();
                if (b.length() == 0) {
                    out = probeResult(false, "Base URL 是空的", 0, 0, "");
                } else if (!b.toLowerCase().startsWith("http")) {
                    out = probeResult(false, "Base URL 必须是 http(s) 开头", 0, 0, b);
                } else {
                    out = probe(b, key, model);
                }
                try {
                    out.put("name", name);
                } catch (Throwable ignored) {
                }
                replyTest(result, out.toString());
            }
        }).start();
    }

    private void replyTest(final MethodChannel.Result result, final String json) {
        runOnUiThread(new Runnable() {
            public void run() {
                try {
                    result.success(json);
                } catch (Throwable ignored) {
                }
            }
        });
    }

    private static JSONObject probeResult(boolean ok, String msg, int code, long ms, String detail) {
        JSONObject o = new JSONObject();
        try {
            o.put("ok", ok);
            o.put("msg", msg == null ? "" : msg);
            o.put("code", code);
            o.put("ms", ms);
            o.put("detail", detail == null ? "" : detail);
        } catch (Throwable ignored) {
        }
        return o;
    }

    /** 400 时去掉 thinking 重试一次：部分网关不认这个字段。 */
    private JSONObject probe(String baseUrl, String key, String model) {
        String url = ChatProxy.joinUrl(baseUrl);
        String m = model == null || model.trim().length() == 0 ? "gpt-4o-mini" : model.trim();
        JSONObject r = attempt(url, key, m, true);
        if (r.optInt("code", 0) == 400) {
            JSONObject r2 = attempt(url, key, m, false);
            if (r2.optInt("code", 0) != 400) {
                try {
                    r2.put("msg", r2.optString("msg", "") + " · 去掉思考参数后通过");
                } catch (Throwable ignored) {
                }
                return r2;
            }
        }
        return r;
    }

    private JSONObject attempt(String url, String key, String model, boolean withThinking) {
        long t0 = System.currentTimeMillis();
        int code = 0;
        int bytes = 0;
        String raw = "";
        String err = null;
        try {
            JSONObject body = new JSONObject();
            body.put("model", model);
            body.put("messages", new JSONArray().put(new JSONObject()
                    .put("role", "user").put("content", "ping")));
            body.put("stream", false);
            body.put("max_tokens", 16);
            if (withThinking) body.put("thinking", new JSONObject().put("type", "disabled"));

            HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
            c.setRequestMethod("POST");
            c.setConnectTimeout(10000);
            c.setReadTimeout(25000);
            c.setRequestProperty("Content-Type", "application/json");
            if (key != null && key.trim().length() > 0) {
                c.setRequestProperty("Authorization", "Bearer " + key.trim());
            }
            c.setDoOutput(true);
            OutputStream os = c.getOutputStream();
            os.write(body.toString().getBytes("UTF-8"));
            os.flush();
            os.close();
            code = c.getResponseCode();
            InputStream is = code >= 400 ? c.getErrorStream() : c.getInputStream();
            java.io.ByteArrayOutputStream bos = new java.io.ByteArrayOutputStream();
            if (is != null) {
                byte[] buf = new byte[4096];
                int n;
                while ((n = is.read(buf)) > 0) {
                    bos.write(buf, 0, n);
                    bytes += n;
                    if (bytes > 65536) break;
                }
                is.close();
            }
            raw = new String(bos.toByteArray(), "UTF-8");
        } catch (Throwable t) {
            err = t.getClass().getSimpleName()
                    + (t.getMessage() == null ? "" : ": " + t.getMessage());
        }
        long ms = System.currentTimeMillis() - t0;
        RequestLog.record(this, url, code, ms, bytes);

        boolean ok = code == 200;
        String reply = ok ? ChatProxy.extract(raw) : null;
        String think = ok ? ChatProxy.extractReasoning(raw) : "";
        String msg;
        if (ok) {
            msg = "可用 · " + ms + "ms";
            if (reply != null) msg += " · 回 " + reply.trim().length() + " 字";
            if (think != null && think.length() > 0) msg += " · 思考 " + think.length() + " 字";
        } else if (code == 401 || code == 403) {
            msg = "Key 无效或无权限 (" + code + ")";
        } else if (code == 404) {
            msg = "地址不对 (404)";
        } else if (code == 429) {
            msg = "被限流 (429)";
        } else if (code == 400) {
            msg = "参数或模型名不被接受 (400)";
        } else if (code > 0) {
            msg = "服务端返回 HTTP " + code;
        } else {
            msg = "连不上：" + err;
        }

        StringBuilder detail = new StringBuilder();
        if (ok) {
            if (reply != null && reply.trim().length() > 0) {
                detail.append("回复：").append(oneLine(reply, 160));
            } else {
                detail.append("状态 200，但回包里没有正文（可能模型名不对或网关改了格式）");
            }
        } else if (raw.length() > 0) {
            detail.append(oneLine(raw, 300));
        } else if (err != null) {
            detail.append(err);
        }
        return probeResult(ok, msg, code, ms, detail.toString());
    }

    private static String oneLine(String s, int n) {
        if (s == null) return "";
        String v = s.replace('\n', ' ').replace('\r', ' ').trim();
        return v.length() <= n ? v : v.substring(0, n) + "…";
    }

    // ---------- 导入导出（FlutterActivity 不是 ComponentActivity，用老式 for-result） ----------

    private void startPicker(int requestCode) {
        try {
            android.content.Intent i = new android.content.Intent(
                    requestCode == REQ_EXPORT
                            ? android.content.Intent.ACTION_CREATE_DOCUMENT
                            : android.content.Intent.ACTION_OPEN_DOCUMENT);
            i.addCategory(android.content.Intent.CATEGORY_OPENABLE);
            i.setType(requestCode == REQ_EXPORT ? "application/json" : "*/*");
            if (requestCode == REQ_EXPORT) {
                i.putExtra(android.content.Intent.EXTRA_TITLE, "bandai-config.json");
            }
            startActivityForResult(i, requestCode);
        } catch (Throwable t) {
            toast("系统不支持文件选择");
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, android.content.Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (resultCode != RESULT_OK || data == null || data.getData() == null) return;
        if (requestCode == REQ_EXPORT) writeExport(data.getData());
        else if (requestCode == REQ_IMPORT) readImport(data.getData());
    }

    private void writeExport(Uri uri) {
        if (uri == null) return;
        SharedPreferences sp = getSharedPreferences(PREF, Context.MODE_PRIVATE);
        try {
            JSONArray rawProviders = providers(sp);
            JSONArray exportProviders = new JSONArray();
            for (int i = 0; i < rawProviders.length(); i++) {
                JSONObject p = rawProviders.optJSONObject(i);
                if (p == null) continue;
                JSONObject copy = new JSONObject(p.toString());
                // 导出含 Key 时写明文（用户主动导出）；不含时清空。密文绝不进导出文件。
                copy.put("key", exportIncludeKeys ? SecretStore.decrypt(p.optString("key", "")) : "");
                exportProviders.put(copy);
            }
            JSONObject all = new JSONObject();
            all.put("providers", exportProviders);
            all.put("default", sp.getInt("default", 0));
            all.put("chips", new JSONArray(sp.getString("chips", "[]")));
            all.put("systemPrompt", sp.getString("system_prompt", ""));
            OutputStream os = getContentResolver().openOutputStream(uri);
            os.write(all.toString(2).getBytes("UTF-8"));
            os.close();
            toast(exportIncludeKeys ? "已导出（含 API Key）" : "已导出（已隐藏 API Key）");
        } catch (Throwable t) {
            toast("导出失败: " + t.getMessage());
        }
    }

    private void readImport(Uri uri) {
        if (uri == null) return;
        SharedPreferences sp = getSharedPreferences(PREF, Context.MODE_PRIVATE);
        try {
            InputStream is = getContentResolver().openInputStream(uri);
            BufferedReader br = new BufferedReader(new InputStreamReader(is, "UTF-8"));
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = br.readLine()) != null) sb.append(line);
            br.close();
            JSONObject all = new JSONObject(sb.toString());
            JSONArray provs = all.optJSONArray("providers");
            if (provs == null) {
                toast("文件里没有供应商数据");
                return;
            }
            // 导入文件里是明文 Key，落盘前逐个加密；任一失败就中止导入，不存明文
            for (int i = 0; i < provs.length(); i++) {
                JSONObject p = provs.optJSONObject(i);
                if (p != null) p.put("key", SecretStore.encrypt(p.optString("key", "")));
            }
            SharedPreferences.Editor e = sp.edit()
                    .putString("providers", provs.toString())
                    .putInt("default", all.optInt("default", 0));
            JSONArray chips = all.optJSONArray("chips");
            if (chips != null) e.putString("chips", chips.toString());
            if (all.has("systemPrompt")) e.putString("system_prompt", all.optString("systemPrompt", ""));
            e.apply();
            toast("已导入 " + provs.length() + " 个供应商");
            pushState();
        } catch (Throwable t) {
            toast("导入失败: " + t.getMessage());
        }
    }

    // ---------- 状态 ----------

    private static JSONArray providers(SharedPreferences sp) {
        try {
            return new JSONArray(sp.getString("providers", "[]"));
        } catch (Throwable t) {
            return new JSONArray();
        }
    }

    private void pushState() {
        final MethodChannel ch = channel;
        if (ch == null) return;
        final String json = buildState().toString();
        runOnUiThread(new Runnable() {
            public void run() {
                ch.invokeMethod("state", json);
            }
        });
    }

    private JSONObject buildState() {
        SharedPreferences sp = getSharedPreferences(PREF, Context.MODE_PRIVATE);
        JSONObject out = new JSONObject();
        try {
            out.put("build", BuildInfo.TAG);
            JSONArray arr = providers(sp);
            int def = sp.getInt("default", 0);
            if (def < 0 || def >= arr.length()) def = 0;
            JSONArray list = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject p = arr.optJSONObject(i);
                if (p == null) continue;
                JSONObject e = new JSONObject();
                e.put("name", p.optString("name", ""));
                e.put("baseUrl", p.optString("baseUrl", ""));
                // 编辑器里显示明文 Key；解密失败给空串，别把密文当 Key 显示/回存
                String plainKey;
                try {
                    plainKey = SecretStore.decrypt(p.optString("key", ""));
                } catch (Throwable t) {
                    plainKey = "";
                }
                e.put("key", plainKey);
                e.put("model", p.optString("model", ""));
                e.put("think", p.optString("think", ""));
                e.put("active", i == def);
                e.put("dead", p.optString("baseUrl", "").contains("/bandai/"));
                list.put(e);
            }
            out.put("providers", list);
            out.put("chips", new JSONArray(sp.getString("chips", "[]")));
            out.put("prompt", sp.getString("system_prompt", ""));

            out.put("ctxEnabled", ContextStore.enabled(this));
            out.put("ctxSessions", ContextStore.sessionCount(this));
            out.put("ctxTurns", ContextStore.turnCount(this));

            out.put("today", RequestLog.todayCount(this));
            out.put("todayOk", RequestLog.todayOk(this));
            out.put("total", RequestLog.totalCount(this));
            // ok 是明细口径（最近 100 条里的成功数），今日/累计用上面的独立计数器。
            out.put("ok", RequestLog.okCount(this));
            out.put("bytes", RequestLog.totalBytes(this));
            out.put("logs", RequestLog.logs(this));
            out.put("chats", ChatLog.all(this));
            out.put("chatLogEnabled", ChatLog.enabled(this));
            out.put("crash", CrashLog.last(this));

            JSONObject dev = link.state();
            out.put("connected", dev.optInt("nodeCount", 0) > 0);
            out.put("bound", dev.optBoolean("permission", false));
            out.put("listening", dev.optBoolean("listening", link.isListening()));
            out.put("device", dev.optString("nodeName", ""));
            out.put("autoListen", dev.optBoolean("autoListen", true));
            out.put("lastError", dev.optString("lastError", ""));
            out.put("miHealth", dev.optBoolean("miHealth", false));
            out.put("lastMessageAt", dev.optInt("lastMessageAt", 0));
            out.put("heals", dev.optInt("heals", 0));
            out.put("outbox", dev.optInt("outbox", 0));
            out.put("inboundCount", dev.optInt("inboundCount", 0));
            JSONArray lg = new JSONArray();
            synchronized (logs) {
                for (String s : logs) lg.put(s);
            }
            out.put("devLogs", lg);
            out.put("frag", true);
        } catch (Throwable ignored) {
        }
        return out;
    }

    private void toast(final String msg) {
        final MethodChannel ch = channel;
        if (ch == null) return;
        runOnUiThread(new Runnable() {
            public void run() {
                ch.invokeMethod("toast", msg);
            }
        });
    }
}

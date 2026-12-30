import android.content.Context;
import android.content.SharedPreferences;

import com.sun.net.httpserver.HttpExchange;
import com.sun.net.httpserver.HttpServer;
import com.yueying.bandai_clean.core.BuildInfo;
import com.yueying.bandai_clean.core.ChatLog;
import com.yueying.bandai_clean.core.ChatProxy;
import com.yueying.bandai_clean.core.ConfigSync;
import com.yueying.bandai_clean.core.ContextStore;
import com.yueying.bandai_clean.core.Jobs;
import com.yueying.bandai_clean.core.Outbox;
import com.yueying.bandai_clean.core.RequestLog;
import com.yueying.bandai_clean.core.SecretStore;
import com.yueying.bandai_clean.core.WatchRouter;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * 手机端链路稳定性实测（JVM 直跑，不需要模拟器/真机）。
 *
 * 用一个真的本地 HTTP 服务当作"模型供应商"，把 ChatProxy 的幂等 / 重放 /
 * 上下文 / 重试 / 发件箱全跑一遍：断链重发的语义在这一层就定死了。
 *
 * 跑法见 run.sh。
 */
public class ReliabilityTest {

    // ---------- 桩 Context / SharedPreferences ----------

    static final Map<String, Map<String, String>> PREFS = new java.util.concurrent.ConcurrentHashMap<>();

    static final class Sp implements SharedPreferences {
        final Map<String, String> m;

        Sp(Map<String, String> m) { this.m = m; }

        public Map<String, ?> getAll() { return m; }

        public String getString(String k, String d) { return m.containsKey(k) ? m.get(k) : d; }

        public Set<String> getStringSet(String k, Set<String> d) { return d; }

        public int getInt(String k, int d) {
            try { return m.containsKey(k) ? Integer.parseInt(m.get(k)) : d; } catch (Exception e) { return d; }
        }

        public long getLong(String k, long d) {
            try { return m.containsKey(k) ? Long.parseLong(m.get(k)) : d; } catch (Exception e) { return d; }
        }

        public float getFloat(String k, float d) {
            try { return m.containsKey(k) ? Float.parseFloat(m.get(k)) : d; } catch (Exception e) { return d; }
        }

        public boolean getBoolean(String k, boolean d) {
            return m.containsKey(k) ? "true".equals(m.get(k)) : d;
        }

        public boolean contains(String k) { return m.containsKey(k); }

        public Editor edit() { return new Ed(); }

        public void registerOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener l) { }

        public void unregisterOnSharedPreferenceChangeListener(OnSharedPreferenceChangeListener l) { }

        final class Ed implements Editor {
            final Map<String, String> buf = new HashMap<>();

            public Editor putString(String k, String v) { buf.put(k, v); return this; }
            public Editor putStringSet(String k, Set<String> v) { return this; }
            public Editor putInt(String k, int v) { buf.put(k, String.valueOf(v)); return this; }
            public Editor putLong(String k, long v) { buf.put(k, String.valueOf(v)); return this; }
            public Editor putFloat(String k, float v) { buf.put(k, String.valueOf(v)); return this; }
            public Editor putBoolean(String k, boolean v) { buf.put(k, String.valueOf(v)); return this; }
            public Editor remove(String k) { buf.put(k, null); return this; }
            public Editor clear() { buf.clear(); return this; }

            private void applyNow() {
                for (Map.Entry<String, String> e : buf.entrySet()) {
                    if (e.getValue() == null) m.remove(e.getKey());
                    else m.put(e.getKey(), e.getValue());
                }
                buf.clear();
            }

            public boolean commit() { applyNow(); return true; }
            public void apply() { applyNow(); }
        }
    }

    static final class Ctx extends Context {
        public SharedPreferences getSharedPreferences(String name, int mode) {
            return new Sp(PREFS.computeIfAbsent(name, key -> new java.util.concurrent.ConcurrentHashMap<>()));
        }

        public Context getApplicationContext() { return this; }

        public String getPackageName() { return "test.bandai"; }
    }

    // ---------- 假供应商 ----------

    static HttpServer server;
    static int port;
    static int hits = 0;
    static final List<String> bodies = Collections.synchronizedList(new ArrayList<String>());
    static volatile boolean fail503Once = false;
    /** 模拟「网关不认思考字段」：请求体里带 thinking / reasoning_effort 就回 400。 */
    static volatile boolean fail400OnThink = false;

    static void startServer() throws Exception {
        server = HttpServer.create(new InetSocketAddress("127.0.0.1", 0), 0);
        server.createContext("/v1/chat/completions", ReliabilityTest::handle);
        server.setExecutor(java.util.concurrent.Executors.newFixedThreadPool(4));
        server.start();
        port = server.getAddress().getPort();
    }

    static void handle(HttpExchange ex) throws java.io.IOException {
        String body = read(ex.getRequestBody());
        int n;
        synchronized (ReliabilityTest.class) {
            hits++;
            n = hits;
        }
        bodies.add(body);
        if (body.contains("慢") || body.contains("\\u6162")) sleep(1200);
        if (fail400OnThink && (body.contains("\"thinking\"") || body.contains("reasoning_effort"))) {
            reply(ex, 400, "{\"error\":{\"message\":\"unknown parameter: thinking\"}}");
            return;
        }
        if (fail503Once) {
            fail503Once = false;
            reply(ex, 503, "{\"error\":\"upstream unavailable\"}");
            return;
        }
        String content = "答案#" + n;
        String json = "{\"choices\":[{\"message\":{\"role\":\"assistant\",\"content\":\"" + content
                + "\",\"reasoning_content\":\"想了一下\"}}]}";
        reply(ex, 200, json);
    }

    static void reply(HttpExchange ex, int code, String body) throws java.io.IOException {
        byte[] b = body.getBytes(StandardCharsets.UTF_8);
        ex.getResponseHeaders().add("Content-Type", "application/json; charset=utf-8");
        ex.sendResponseHeaders(code, b.length);
        OutputStream os = ex.getResponseBody();
        os.write(b);
        os.close();
    }

    static String read(InputStream is) {
        try {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while ((n = is.read(buf)) > 0) bos.write(buf, 0, n);
            return new String(bos.toByteArray(), StandardCharsets.UTF_8);
        } catch (Exception e) {
            return "";
        }
    }

    static void sleep(long ms) {
        try { Thread.sleep(ms); } catch (Exception ignored) { }
    }

    // ---------- 断言 ----------

    static int pass = 0;
    static int fail = 0;

    static void ok(String name, boolean cond, String detail) {
        if (cond) {
            pass++;
            System.out.println("  ✓ " + name);
        } else {
            fail++;
            System.out.println("  ✗ " + name + "  → " + detail);
        }
    }

    static void eq(String name, Object want, Object got) {
        ok(name, String.valueOf(want).equals(String.valueOf(got)), "期望 " + want + "，实际 " + got);
    }

    static Ctx ctx;
    static String base;

    static void setupProvider(String path, String think) {
        // baseUrl 指向本地假供应商；joinUrl 会补 /chat/completions
        String providers = "[{\"name\":\"本地\",\"baseUrl\":\"http://127.0.0.1:" + port + "/" + path
                + "\",\"key\":\"sk-test\",\"model\":\"test-model\",\"think\":\"" + think + "\"}]";
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .putString("providers", providers)
                .putInt("default", 0)
                .putString("system_prompt", "你是测试助手")
                .apply();
    }

    static String req(String session, String rid, String text) {
        try {
            JSONObject o = new JSONObject();
            o.put("type", "chat_req");
            o.put("session", session);
            if (rid != null) o.put("rid", rid);
            o.put("text", text);
            return o.toString();
        } catch (Exception e) {
            throw new RuntimeException(e);
        }
    }

    static boolean waitDone(String rid, long ms) {
        long end = System.currentTimeMillis() + ms;
        while (System.currentTimeMillis() < end) {
            if (Jobs.DONE.equals(Jobs.state(ctx, rid))) return true;
            sleep(50);
        }
        return Jobs.DONE.equals(Jobs.state(ctx, rid));
    }

    static int hits() {
        synchronized (ReliabilityTest.class) {
            return hits;
        }
    }

    static void resetHits() {
        synchronized (ReliabilityTest.class) {
            hits = 0;
        }
        bodies.clear();
    }

    /** 最近一次发出去的请求体（解析失败给空对象，断言会失败并打印细节）。 */
    static JSONObject sentBody() {
        if (bodies.isEmpty()) return new JSONObject();
        try {
            return new JSONObject(bodies.get(bodies.size() - 1));
        } catch (Exception e) {
            return new JSONObject();
        }
    }

    /** 请求体里的 thinking.type；没发这个字段就返回「<不发>」。 */
    static String thinkingType(JSONObject b) {
        JSONObject t = b.optJSONObject("thinking");
        return t == null ? "<不发>" : t.optString("type", "<无 type>");
    }

    private static JSONObject pending(String rid) {
        String raw = ctx.getSharedPreferences("bandai_jobs", 0).getString("outbox", "[]");
        JSONArray entries = new JSONArray(raw);
        for (int i = 0; i < entries.length(); i++) {
            JSONObject entry = entries.getJSONObject(i);
            if (rid.equals(entry.getString("rid"))) return entry;
        }
        return null;
    }

    // 必须第一个运行，模拟手机进程刚重启，账本尚未加载。
    private static void restart() {
        long now = System.currentTimeMillis();
        JSONArray jobs = new JSONArray()
                .put(new JSONObject().put("ts", now).put("node", "A").put("state", "running")
                        .put("session", "s").put("rid", "interrupted"))
                .put(new JSONObject().put("ts", now).put("state", "done").put("res", "旧设备的答案")
                        .put("session", "s").put("rid", "old-device"))
                .put(new JSONObject().put("ts", now - 14400000).put("state", "done")
                        .put("session", "s").put("rid", "expired"));
        ctx.getSharedPreferences("bandai_jobs", 0).edit().putString("jobs", jobs.toString()).apply();
        for (String id : List.of("interrupted", "old-device")) {
            JSONObject request = new JSONObject(req("s", id, "进程重启")).put("delivery", 1);
            WatchRouter.dispatch(ctx, request, "A");
            JSONObject result = new JSONObject(pending(id).getString("json"));
            ok("重启后明确报告中断 " + id, !result.getBoolean("ok")
                    && result.getString("msg").contains("中断"), result.toString());
            Outbox.remove(ctx, id);
        }
        eq("后台没有为中断请求再次调用供应商", 0, hits());
        eq("旧任务不再永久处于 running", Jobs.LOST, Jobs.state(ctx, "interrupted"));
        eq("过期回答不再重放", "", Jobs.state(ctx, "expired"));
    }

    private static void concurrentDelivery() throws Exception {
        resetHits();
        String id = "s9-1-88";
        JSONObject request = new JSONObject(req("s9", id, "慢问题")).put("delivery", 1);
        var workers = java.util.concurrent.Executors.newFixedThreadPool(8);
        try {
            List<java.util.concurrent.Future<?>> runs = new ArrayList<>();
            for (int i = 0; i < 64; i++) {
                runs.add(workers.submit(() -> WatchRouter.dispatch(ctx, request, "A")));
            }
            for (var run : runs) run.get();
        } finally {
            workers.shutdownNow();
        }
        ok("并发重试任务完成", waitDone(id, 8000), id);
        // 再重放一遍，确保即使工作线程尚未完成入箱，回包也已进入发件箱。
        WatchRouter.dispatch(ctx, request, "A");
        eq("64 次并发重发只请求一次", 1, hits());
        eq("新手环启用逐片回执", true, pending(id).getBoolean("reliable"));
        eq("绑定发送请求的设备", "A", pending(id).getString("node"));
        long before = RequestLog.totalCount(ctx);
        JSONObject receipt = new JSONObject().put("type", "res_ack").put("rid", id);
        WatchRouter.dispatch(ctx, receipt.put("next", 1), "B");
        for (Object invalid : new Object[]{-1, 0, 2, "1", 1.5, JSONObject.NULL}) {
            WatchRouter.dispatch(ctx, receipt.put("next", invalid), "A");
        }
        ok("拒绝错设备和错误序号的 ACK", pending(id) != null, id);
        WatchRouter.dispatch(ctx, receipt.put("next", 1), "A");
        WatchRouter.dispatch(ctx, receipt, "A");
        eq("确认后出箱，重复确认无副作用", null, pending(id));
        eq("回执不写入模型用量", before, RequestLog.totalCount(ctx));
        WatchRouter.dispatch(ctx, request, "B");
        WatchRouter.dispatch(ctx, new JSONObject(request.toString()).put("session", "other"), "A");
        eq("禁止跨设备和跨会话重放", null, pending(id));
        WatchRouter.dispatch(ctx, request, "A");
        eq("同一设备重放原文", Jobs.result(ctx, id), pending(id).getString("json"));
        eq("重放不重新调用 HTTP", 1, hits());
    }

    public static void main(String[] args) throws Exception {
        startServer();
        try {
            runTests();
        } finally {
            server.stop(0);
            ((java.util.concurrent.ExecutorService) server.getExecutor()).shutdownNow();
        }
        if (fail > 0) throw new AssertionError("失败 " + fail + " 条");
    }

    private static void runTests() throws Exception {
        ctx = new Ctx();
        setupProvider("v1", "off");
        restart();

        System.out.println("① 同一条 rid 重发：只发一次 HTTP，第二次重放答案");
        resetHits();
        ChatProxy.handle(ctx, req("ctxA", "rid-A1", "第一问"));
        ok("第一次请求跑完", waitDone("rid-A1", 8000), "10 秒内没完成");
        eq("HTTP 只打了一次", 1, hits());
        String res1 = Jobs.result(ctx, "rid-A1");
        ok("答案落进账本", res1.contains("答案#1"), res1);
        ok("答案不带思考过程", !res1.contains("想了一下"), res1);

        ChatProxy.handle(ctx, req("ctxA", "rid-A1", "第一问"));
        sleep(400);
        eq("重发不再打 HTTP", 1, hits());
        ok("重发进发件箱（等链路补发）", Outbox.size(ctx) >= 1, "outbox=" + Outbox.size(ctx));
        eq("老手环仍用普通整包", false, pending("rid-A1").getBoolean("reliable"));

        System.out.println("② 请求还在飞的时候重发：只 ack，不发第二次");
        resetHits();
        ChatProxy.handle(ctx, req("ctxB", "rid-B1", "慢问题"));
        sleep(300);
        ChatProxy.handle(ctx, req("ctxB", "rid-B1", "慢问题"));
        ok("慢请求跑完", waitDone("rid-B1", 10000), "10 秒内没完成");
        eq("并发重发只算一次", 1, hits());

        System.out.println("③ 同文本不同 rid：两次都算真请求（用户真的问了两遍）");
        resetHits();
        ChatProxy.handle(ctx, req("ctxC", "rid-C1", "同一句话"));
        waitDone("rid-C1", 8000);
        ChatProxy.handle(ctx, req("ctxC", "rid-C2", "同一句话"));
        waitDone("rid-C2", 8000);
        eq("两条 rid 各发一次", 2, hits());

        System.out.println("④ 旧手环没有 rid：4 秒内同内容只处理一次");
        resetHits();
        // 对齐到 4 秒桶的桶首，保证两次调用落在同一个桶里
        long align = 4000 - (System.currentTimeMillis() % 4000);
        sleep(align + 50);
        long b1 = System.currentTimeMillis() / 4000;
        ChatProxy.handle(ctx, req("ctxD", null, "旧帧问题"));
        ChatProxy.handle(ctx, req("ctxD", null, "旧帧问题"));
        sleep(300);
        long b2 = System.currentTimeMillis() / 4000;
        if (b1 == b2) eq("同一 4 秒桶里只发一次", 1, hits());
        else System.out.println("  · 恰好跨了 4 秒桶，跳过这条断言");

        System.out.println("⑤ 上下文：同一会话的第二问带着第一轮的问答（断连重连不掉记忆）");
        resetHits();
        ChatProxy.handle(ctx, req("ctxA", "rid-A2", "第二问"));
        ok("第二问跑完", waitDone("rid-A2", 8000), "8 秒内没完成");
        String last = bodies.isEmpty() ? "" : bodies.get(bodies.size() - 1);
        ok("带了上一轮的用户问题", last.contains("第一问"), last);
        ok("带了上一轮的回答", last.contains("答案#1"), last);
        ok("带了 system 提示词", last.contains("你是测试助手"), last);
        ok("带了这一问", last.contains("第二问"), last);
        ok("思考档 off 时下发 thinking=disabled", last.contains("\"disabled\""), last);

        System.out.println("⑥ 供应商 503：自动重试一次，不把错误甩给手环");
        resetHits();
        fail503Once = true;
        ChatProxy.handle(ctx, req("ctxE", "rid-E1", "网关抽风"));
        ok("重试后成功", waitDone("rid-E1", 12000), "12 秒内没完成");
        String res5 = Jobs.result(ctx, "rid-E1");
        ok("拿到的是正文不是 503", res5.contains("\"ok\":true"), res5);
        eq("一共打了两次 HTTP", 2, hits());

        System.out.println("⑦ 手环丢帧后补发：答案留在发件箱，重放仍是同一条 rid");
        String replay = Jobs.result(ctx, "rid-E1");
        ok("补发内容就是原来的答案", replay.contains("\"rid\":\"rid-E1\""), replay);
        ok("发件箱没有无限膨胀", Outbox.size(ctx) <= 8, "outbox=" + Outbox.size(ctx));

        System.out.println("⑧ 「手机端补历史」开关：关了就真的不带历史");
        resetHits();
        ChatProxy.handle(ctx, req("ctxF", "rid-F1", "开关前的问"));
        waitDone("rid-F1", 8000);
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit().putBoolean("ctx_enabled", false).apply();
        ChatProxy.handle(ctx, req("ctxF", "rid-F2", "开关后的问"));
        waitDone("rid-F2", 8000);
        String b8 = bodies.isEmpty() ? "" : bodies.get(bodies.size() - 1);
        ok("关了之后请求体里没有上一轮", !b8.contains("开关前的问") && !b8.contains("答案#"), b8);
        ok("关了之后只剩 system + 这一问", b8.contains("开关后的问") && b8.contains("你是测试助手"), b8);
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit().putBoolean("ctx_enabled", true).apply();

        System.out.println("⑨ 设置页「N 个会话 / M 轮」是真实数字");
        ContextStore.clearAll(ctx);
        eq("清空后 0 个会话（不再把 ctx_enabled 数成 1 个）", 0, ContextStore.sessionCount(ctx));
        eq("清空后 0 轮", 0, ContextStore.turnCount(ctx));
        ChatProxy.handle(ctx, req("ctxG", "rid-G1", "统计用的问"));
        waitDone("rid-G1", 8000);
        eq("问一轮 = 1 个会话", 1, ContextStore.sessionCount(ctx));
        eq("问一轮 = 1 轮", 1, ContextStore.turnCount(ctx));
        for (int i = 0; i < 7; i++) {
            String rid = "rid-H" + i;
            ChatProxy.handle(ctx, req("ctxH" + i, rid, "会话" + i));
            waitDone(rid, 8000);
        }
        ok("会话数封顶 5（重进换会话也不会越滚越大）", ContextStore.sessionCount(ctx) <= 5,
                "sessions=" + ContextStore.sessionCount(ctx));

        System.out.println("⑩ 思考档位：off/low/high/max 与官方 reasoning_effort 一一对应");
        String[][] ladder = {
                {"off", "disabled", "none"},
                {"low", "enabled", "low"},
                {"high", "enabled", "high"},
                {"max", "enabled", "max"},
        };
        for (String[] row : ladder) {
            resetHits();
            setupProvider("v1", row[0]);
            String rid = "rid-T-" + row[0];
            ChatProxy.handle(ctx, req("ctxT-" + row[0], rid, "档位测试" + row[0]));
            ok("档位 " + row[0] + " 跑完", waitDone(rid, 8000), "8 秒内没完成");
            JSONObject sent = sentBody();
            eq("档位 " + row[0] + " → thinking.type", row[1], thinkingType(sent));
            eq("档位 " + row[0] + " → reasoning_effort", row[2], sent.optString("reasoning_effort", "<不发>"));
        }
        ok("档位 off 也正常回话", Jobs.result(ctx, "rid-T-off").contains("答案#"),
                Jobs.result(ctx, "rid-T-off"));

        System.out.println("⑪ 默认档（think=\"\"）：两个思考字段都不发 = 官方默认（思考开 + high）");
        resetHits();
        setupProvider("v1", "");
        ChatProxy.handle(ctx, req("ctxU", "rid-U1", "默认档"));
        ok("默认档跑完", waitDone("rid-U1", 8000), "8 秒内没完成");
        JSONObject d = sentBody();
        ok("默认档不发 thinking", !d.has("thinking"), d.toString());
        ok("默认档不发 reasoning_effort", !d.has("reasoning_effort"), d.toString());

        System.out.println("⑫ 网关不认思考字段（400）：去掉后重试一次，正常回话");
        resetHits();
        setupProvider("v1", "high");
        fail400OnThink = true;
        ChatProxy.handle(ctx, req("ctxI", "rid-I1", "网关不认思考"));
        ok("降级重试后跑完", waitDone("rid-I1", 12000), "12 秒内没完成");
        String resI = Jobs.result(ctx, "rid-I1");
        ok("最终拿到的是正文", resI.contains("\"ok\":true") && resI.contains("答案#"), resI);
        eq("一共打了两次 HTTP", 2, hits());
        ok("第一次带着思考字段", bodies.size() >= 1 && bodies.get(0).contains("reasoning_effort"),
                bodies.isEmpty() ? "<没记录>" : bodies.get(0));
        ok("第二次一个思考字段都没有",
                bodies.size() >= 2 && !bodies.get(1).contains("thinking")
                        && !bodies.get(1).contains("reasoning_effort"),
                bodies.size() < 2 ? "<只发了 " + bodies.size() + " 次>" : bodies.get(1));
        fail400OnThink = false;

        System.out.println("⑬ hello_ack 版本协商：cfg 一致就不带 chips（短语固化在手环本地）");
        // 直接调纯函数，不碰链路：这一层定死「什么时候带 chips、什么时候不带」
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .putString("chips", "[\"讲个笑话\",\"帮我写文案\"]").apply();

        JSONObject h1 = new JSONObject(ConfigSync.helloAckJson(ctx, ""));
        String cfg1 = h1.optString("cfg", "");
        ok("手环没带 cfg → 回包带 chips", h1.has("chips"), h1.toString());
        ok("手环没带 cfg → cfg 是 8 位小写十六进制", cfg1.matches("[0-9a-f]{8}"), "cfg=" + cfg1);
        ok("手环没带 cfg → 不带 same", !h1.has("same"), h1.toString());
        eq("手环没带 cfg → 短语原样下发", 2, h1.optJSONArray("chips").length());

        JSONObject h2 = new JSONObject(ConfigSync.helloAckJson(ctx, cfg1));
        ok("cfg 一致 → 回包不带 chips 字段", !h2.has("chips"), h2.toString());
        eq("cfg 一致 → same=true", true, h2.optBoolean("same", false));
        eq("cfg 一致 → cfg 不变", cfg1, h2.optString("cfg", ""));
        eq("cfg 一致 → build 照常下发", BuildInfo.TAG, h2.optString("build", ""));

        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .putString("chips", "[\"换个说法\"]").apply();
        JSONObject h3 = new JSONObject(ConfigSync.helloAckJson(ctx, cfg1));
        ok("改了短语 → cfg 变化", !cfg1.equals(h3.optString("cfg", "")),
                cfg1 + " → " + h3.optString("cfg", ""));
        ok("改了短语 → 回包带新短语", h3.has("chips")
                && "换个说法".equals(h3.optJSONArray("chips").optString(0, "")), h3.toString());

        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .putString("chips", "[]").apply();
        JSONObject h4 = new JSONObject(ConfigSync.helloAckJson(ctx, cfg1));
        ok("短语清空且 cfg 不一致 → chips 这个 key 还在", h4.has("chips"), h4.toString());
        eq("短语清空 → chips 是空数组", 0, h4.optJSONArray("chips").length());

        JSONObject h5 = new JSONObject(ConfigSync.helloAckJson(ctx, null));
        ok("手环 cfg 为 null → 当没带处理，仍然带 chips", h5.has("chips"), h5.toString());

        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .putString("chips", "[\"讲个笑话\",\"帮我写文案\"]").apply();
        eq("同一配置算两次 → cfg 相同（确定性）",
                new JSONObject(ConfigSync.helloAckJson(ctx, "")).optString("cfg", ""),
                new JSONObject(ConfigSync.helloAckJson(ctx, "")).optString("cfg", ""));

        System.out.println("⑭ 用量统计不再卡在 100：今日/累计走独立计数器，明细仍是最近 100 条");
        // 前 13 节真的发过请求，这里先把统计 key 清零，口径才可复现
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .remove("logs")
                .remove("stat_total_count")
                .remove("stat_total_bytes")
                .remove("stat_day")
                .remove("stat_day_count")
                .remove("stat_day_ok")
                .apply();
        for (int i = 0; i < 120; i++) RequestLog.record(ctx, "v2:200", 200);
        eq("连着 120 次请求 → 今日请求 120（不再卡在 100）", 120, RequestLog.todayCount(ctx));
        eq("连着 120 次请求 → 累计请求 120", 120L, RequestLog.totalCount(ctx));
        eq("明细仍然只有最近 100 条", 100, RequestLog.logs(ctx).length());

        System.out.println("⑮ 跨天重置：stat_day 不是今天就重新从 1 数");
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .putString("stat_day", "20200101")
                .putLong("stat_day_count", 50L)
                .putLong("stat_day_ok", 40L)
                .apply();
        eq("昨天留下的计数不算进今天（请求数）", 0, RequestLog.todayCount(ctx));
        eq("昨天留下的计数不算进今天（成功数）", 0, RequestLog.todayOk(ctx));
        RequestLog.record(ctx, "v2:200", 200);
        eq("跨天后第一问 → 今日请求 1", 1, RequestLog.todayCount(ctx));
        eq("跨天后第一问 → 今日成功 1", 1, RequestLog.todayOk(ctx));

        System.out.println("⑯ 失败请求只进「今日请求」，不进「今日成功」");
        int todayBefore = RequestLog.todayCount(ctx);
        int okBefore = RequestLog.todayOk(ctx);
        RequestLog.record(ctx, "v2:500", 500);
        eq("code=500 时今日成功不变", okBefore, RequestLog.todayOk(ctx));
        eq("code=500 时今日请求 +1", todayBefore + 1, RequestLog.todayCount(ctx));

        System.out.println("⑰ 「记录最近对话」开关：关掉不写新记录，打开接着记");
        ChatLog.clear(ctx);
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .remove("chat_log_enabled").remove("chat_pending").apply();
        eq("缺省视为开着", true, ChatLog.enabled(ctx));
        ChatLog.addQuestion(ctx, "开关前的问", "m1");
        eq("开着时提问会写一条", 1, ChatLog.all(ctx).length());
        ChatLog.setEnabled(ctx, false);
        eq("关掉以后 enabled=false", false, ChatLog.enabled(ctx));
        ChatLog.addQuestion(ctx, "关掉后的问", "m1");
        eq("关掉后不再写新记录（旧记录还在）", 1, ChatLog.all(ctx).length());
        ChatLog.setEnabled(ctx, true);
        ChatLog.addQuestion(ctx, "重新打开后的问", "m1");
        eq("重新打开后长度 +1", 2, ChatLog.all(ctx).length());

        System.out.println("⑱ 关掉时 answerLatest 不写 chat_pending，也不动已有记录");
        ChatLog.setEnabled(ctx, false);
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .remove("chat_pending").apply();
        int chatsBefore = ChatLog.all(ctx).length();
        ChatLog.answerLatest(ctx, "关掉后的问", "不会出现的答案", "m1", "思考");
        // 口径：chat_pending 这个 key 不存在（getString 拿默认值 ""），不是「写了个空对象」
        eq("chat_pending 没有被写（不存在/空串）", "",
                ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE)
                        .getString("chat_pending", ""));
        eq("answerLatest 也不追加记录", chatsBefore, ChatLog.all(ctx).length());
        ChatLog.setEnabled(ctx, true);

        System.out.println("⑲ 真实请求耗时与流量入账：ms/bytes 不再是 0");
        ctx.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE).edit()
                .remove("logs")
                .remove("stat_total_bytes")
                .apply();
        setupProvider("v1", "high");
        ChatProxy.handle(ctx, req("ctxStat", "rid-STAT1", "统计耗时与流量"));
        ok("统计请求跑完", waitDone("rid-STAT1", 8000), "8 秒内没完成");
        JSONArray statLogs = RequestLog.logs(ctx);
        JSONObject lastLog = statLogs.length() > 0 ? statLogs.optJSONObject(0) : null;
        ok("明细记了真实 URL", lastLog != null && lastLog.optString("url", "").contains("127.0.0.1"),
                String.valueOf(lastLog));
        ok("明细记了非零流量 bytes", lastLog != null && lastLog.optInt("bytes", 0) > 0,
                String.valueOf(lastLog));
        ok("累计流量 > 0", RequestLog.totalBytes(ctx) > 0, "bytes=" + RequestLog.totalBytes(ctx));

        System.out.println("⑳ ChatLog 落盘当时的思考档位 k：不随供应商改动漂移");
        JSONArray chats20 = ChatLog.all(ctx);
        JSONObject latestChat = chats20.length() > 0 ? chats20.optJSONObject(0) : null;
        eq("最新对话记录了当时的思考档位 high", "high", latestChat == null ? "" : latestChat.optString("k", ""));

        System.out.println("㉑ 超长 session ID：ChatProxy 与 ContextStore.clearSession 命中同一个 key");
        ContextStore.clearAll(ctx);
        String longSid = "s1234567890123456789012345678901234567890-tail-extra";
        ChatProxy.handle(ctx, req(longSid, "rid-LONG1", "超长会话测试"));
        ok("超长会话跑完", waitDone("rid-LONG1", 8000), "8 秒内没完成");
        eq("写入后会话数为 1", 1, ContextStore.sessionCount(ctx));
        ContextStore.clearSession(ctx, longSid);
        eq("clearSession 后会话数归 0", 0, ContextStore.sessionCount(ctx));

        System.out.println("㉒ SecretStore 纯逻辑：明文直通 / 前缀判断（JVM 不碰 Keystore）");
        eq("无前缀明文 decrypt 原样返回（老数据/测试种子直通）", "sk-test", SecretStore.decrypt("sk-test"));
        eq("空 Key decrypt 返回空串", "", SecretStore.decrypt(""));
        eq("null Key decrypt 返回空串", "", SecretStore.decrypt(null));
        eq("空 Key encrypt 返回空串（不加密）", "", SecretStore.encrypt(""));
        eq("已是密文 encrypt 原样返回（幂等，不双重加密）", "enc:v1:AAAA", SecretStore.encrypt("enc:v1:AAAA"));
        ok("isEncrypted 认 enc:v1: 前缀", SecretStore.isEncrypted("enc:v1:AAAA"), "");
        ok("isEncrypted 不认明文", !SecretStore.isEncrypted("sk-test"), "");
        ok("isEncrypted 不认 null", !SecretStore.isEncrypted(null), "");

        System.out.println("㉓ 多线程重发和收件回执");
        concurrentDelivery();

        System.out.println();
        System.out.println("结果：通过 " + pass + " 条，失败 " + fail + " 条");
    }
}

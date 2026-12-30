package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.ConnectException;
import java.net.HttpURLConnection;
import java.net.NoRouteToHostException;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.UnknownHostException;
import java.nio.charset.Charset;
import java.util.function.Function;

/**
 * v2 架构：手环只发「这一句」，手机端负责全部业务。
 *
 * 手环 → 手机  {"type":"chat_req","session":"s…","rid":"…","text":"你好"}
 * 手机 → 手环  {"type":"chat_ack","rid":"…"}                                   收到，正在跑
 *              {"type":"chat_res","rid":"…","ok":true,"text":"正文"}           结果
 *              {"type":"chat_res","rid":"…","ok":false,"code":401,"msg":"…"}  失败
 *
 * 稳定性（rid 幂等）：
 *   · 同一条 rid 已经在跑 → 只补一条 chat_ack，不开第二次 HTTP；
 *   · 同一条 rid 已经有答案 → 直接重放上次的 chat_res（进程被杀也在，见 Jobs）；
 *   · 手机端弱网 → 连接阶段的失败自动重试（不会重复计费的那种）；
 *   · 手环那一侧掉线 → 答案进发件箱，链路回来后补发（见 Outbox）。
 */
public final class ChatProxy {

    private static final String PREF = "bandai_cfg";
    private static final String K_PREFIX = "ctx_";
    /** 会话索引（key → 最后写入时间）。故意不用 ctx_ 前缀，否则会被统计成会话。 */
    private static final String K_INDEX = "hist_index";
    /** 保留最近几个会话：手环每次重进都开新会话，不封顶 prefs 会一直长。 */
    private static final int MAX_SESSIONS = 5;
    private static final int MAX_MESSAGES = 20;   // 手机端留 10 轮
    private static final int MAX_ATTEMPTS = 3;    // HTTP 最多试 3 次
    private static final Charset UTF8 = Charset.forName("UTF-8");

    public static void handle(Context ctx, String json) {
        if (ctx == null || json == null) return;
        try {
            handle(ctx, new JSONObject(json), "");
        } catch (org.json.JSONException ignored) {
        }
    }

    static void handle(Context ctx, JSONObject request, String node) {
        handle(ctx, request, node, ReplyDeadline::start);
    }

    static void handle(Context ctx, JSONObject request, String node,
                       Function<Runnable, ReplyDeadline> deadlineFactory) {
        final Context app = ctx.getApplicationContext() != null ? ctx.getApplicationContext() : ctx;
        final String session = request.optString("session", "s0");
        final String text = request.optString("text", "").trim();
        String id = request.optString("rid", "");
        // 一条请求协商一次。老手环、无 rid 请求仍接收原来的整包。
        final boolean reliable = Integer.valueOf(1).equals(request.opt("delivery"))
                && id.matches("[a-zA-Z0-9._-]{1,96}");
        final String rid = id.isEmpty() ? legacyRid(session, text) : id;
        Jobs.Claim claim = Jobs.claim(app, rid, session, node);
        switch (claim.action) {
            case IGNORE:
                return;
            case BUSY:
                // 未接单不发 ack，让手环稍后携带原 rid 再试。
                note(app, "手机端任务已满，等待手环重试");
                return;
            case REPLAY:
                deliver(app, rid, claim.result, reliable, node);
                return;
            case INTERRUPTED:
                deliver(app, rid, err(rid, 0, "手机端任务中断，请确认后重新提问"), reliable, node);
                return;
            case ACK:
                ack(app, rid, node);
                return;
            case START:
                break;
        }
        ack(app, rid, node);
        ReplyDeadline deadline = deadlineFactory.apply(() -> finishReply(app, rid,
                err(rid, 0, "手机端请求超时，请确认后重新提问"), reliable, node));
        new Thread(() -> {
            String res;
            try {
                if (text.isEmpty()) res = err(rid, 0, "空消息");
                else if (!Jobs.awaitWrites(app)) res = err(rid, 0, "手机端无法保存任务");
                else if (!deadline.open()) return;
                else res = perform(app, rid, session, text, deadline);
            } catch (Throwable t) {
                res = err(rid, 0, "手机端异常: " + t);
            }
            if (res != null && deadline.finishByWorker()) finishReply(app, rid, res, reliable, node);
        }, "BandAI-chat").start();
    }

    private static void finishReply(Context app, String rid, String res, boolean reliable, String node) {
        if (reliable && res.length() > ReplyFrames.MAX_CHARS) {
            res = err(rid, 0, "回答过长，请缩小问题范围后重试");
        }
        Jobs.finish(app, rid, res);
        deliver(app, rid, res, reliable, node);
    }

    private static void deliver(Context app, String rid, String res, boolean reliable, String node) {
        Outbox.put(app, rid, res, reliable, node);
        Outbox.flush(app);
    }

    // ---------- 主流程 ----------

    private static String perform(Context ctx, String rid, String session, String text, ReplyDeadline deadline) {
        JSONObject p = defaultProvider(ctx);
        if (p == null) {
            failLog(ctx, text, "", 0, "手机端还没配供应商");
            return err(rid, 0, "手机端还没配供应商");
        }
        String baseUrl = p.optString("baseUrl", "");
        String url = joinUrl(baseUrl);
        String key;
        try {
            key = SecretStore.decrypt(p.optString("key", ""));
        } catch (Throwable t) {
            failLog(ctx, text, p.optString("name", ""), 0, "API Key 解密失败");
            return err(rid, 0, "手机端 API Key 解密失败，请在手机端重新填写 Key");
        }
        String model = p.optString("model", "");
        if (model.length() == 0) model = "gpt-4o-mini";
        String provider = p.optString("name", model);

        if (url.length() == 0) {
            failLog(ctx, text, provider, 0, "供应商 Base URL 为空");
            return err(rid, 0, "供应商 Base URL 为空");
        }

        // 请求体：system + 历史 + 这一句
        JSONArray messages = new JSONArray();
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            String prompt = sp.getString("system_prompt", "");
            if (prompt != null && prompt.trim().length() > 0) {
                messages.put(message("system", prompt.trim()));
            }
            // 设置页那个「手机端补历史」开关必须真的生效，否则界面说关了、请求里还带着历史
            JSONArray hist = ContextStore.enabled(ctx) ? loadHistory(ctx, session) : new JSONArray();
            for (int i = 0; i < hist.length(); i++) messages.put(hist.opt(i));
            messages.put(message("user", text));
        } catch (Throwable ignored) {
        }

        String think = p.optString("think", "");
        // 思考档位口径（对齐 DeepSeek 官方 reasoning_effort：none / low / high / max，
        // thinking 对象优先于 reasoning_effort，两者都不传时官方默认「思考开 + high」）：
        //   off            → thinking=disabled + reasoning_effort=none   （两者语义一致，互为兜底）
        //   low|high|max   → thinking=enabled  + reasoning_effort=<同名档位>（官方原生档位）
        //   ''（默认）      → 两个字段都不发 = DeepSeek 官方默认：思考开 + high
        boolean hasThinkField = "off".equals(think) || "low".equals(think)
                || "high".equals(think) || "max".equals(think);

        String body;
        try {
            body = buildBody(model, messages, think);
        } catch (Throwable t) {
            failLog(ctx, text, provider, 0, "组装请求失败: " + t);
            return err(rid, 0, "组装请求失败: " + t);
        }

        long reqStart = System.currentTimeMillis();
        Hit hit = fetch(ctx, url, key, body, deadline);
        int totalBytes = hit.bytes;

        // 400 降级：请求里带了思考字段、网关却不认这个字段（400 = 请求被拒、没有推理也就没有计费），
        // 去掉 thinking / reasoning_effort 重新组包，重试一次。成功就正常回话。
        // 只认 400、只试一次；5xx/429 的重试仍然只在 fetch() 里，这里不扩大。
        // 第二次还是 400 就走下面统一那段照原样报错（不吞错误）。
        if (hit.code == 400 && hasThinkField && deadline.open()) {
            try {
                JSONObject plain = new JSONObject(body);
                plain.remove("thinking");
                plain.remove("reasoning_effort");
                note(ctx, "网关不认思考参数，已去掉后重试");
                hit = fetch(ctx, url, key, plain.toString(), deadline);
                totalBytes += hit.bytes;
            } catch (Throwable ignored) {
                // 组包失败就保留第一次的 400，按原样报错
            }
        }
        // 最后一次 HTTP 已返回才能占住最终完成权，超时后的晚到内容不得再写历史或回包。
        if (!deadline.finishByWorker()) return null;
        long elapsedMs = Math.max(0L, System.currentTimeMillis() - reqStart);

        if (hit.code >= 400 || hit.raw == null) {
            String msg = hit.err != null ? hit.err : shortOf(hit.raw, 160);
            RequestLog.record(ctx, url, hit.code, elapsedMs, totalBytes);
            failLog(ctx, text, provider, hit.code, msg);
            return err(rid, hit.code, msg);
        }

        String content = extract(hit.raw);
        String reasoning = extractReasoning(hit.raw);
        RequestLog.record(ctx, url, hit.code, elapsedMs, totalBytes);
        if (content == null || content.trim().length() == 0) {
            failLog(ctx, text, provider, hit.code, "回包没有正文");
            return err(rid, hit.code, "回包没有正文");
        }
        content = content.trim();

        saveHistory(ctx, session, text, content);
        ChatLog.addQuestion(ctx, text, provider);
        ChatLog.answerLatest(ctx, text, content, provider, reasoning, think);

        try {
            JSONObject out = new JSONObject();
            out.put("type", "chat_res");
            out.put("ok", true);
            out.put("code", hit.code);
            out.put("rid", rid);
            out.put("provider", provider);
            out.put("text", content);
            return out.toString();
        } catch (Throwable t) {
            return err(rid, hit.code, "组装回包失败");
        }
    }

    /** 组包：模型 + 历史/这一句 + 思考档位（'' 默认 = 两个思考字段都不发）。 */
    private static String buildBody(String model, JSONArray messages, String think) throws Exception {
        JSONObject b = new JSONObject();
        b.put("model", model);
        b.put("messages", messages);
        b.put("stream", false);
        if ("off".equals(think)) {
            b.put("thinking", new JSONObject().put("type", "disabled"));
            b.put("reasoning_effort", "none");
        } else if ("low".equals(think) || "high".equals(think) || "max".equals(think)) {
            b.put("thinking", new JSONObject().put("type", "enabled"));
            b.put("reasoning_effort", think);
        }
        return b.toString();
    }

    // ---------- HTTP（带弱网重试） ----------

    private static final class Hit {
        int code;
        String raw;
        String err;
        int bytes;
        /** 失败发生在哪一段：connect（请求还没发出去，重试安全）/ read（可能已经计费，不重试）。 */
        String phase = "connect";
    }

    /**
     * 只重试「肯定没被处理」的失败，避免重发已经计费的请求：
     * 连接/写请求阶段就挂（连不上 / DNS / 路由 / 握手 / 连接被重置）和网关级 429/502/503/504。
     * 请求体已经发完之后的失败（读超时、读一半断开）不重试 —— 服务端很可能已经跑完并计费了。
     */
    private static Hit fetch(Context ctx, String url, String key, String body, ReplyDeadline deadline) {
        Hit last = null;
        int totalBytes = 0;
        for (int attempt = 0; attempt < MAX_ATTEMPTS && deadline.open(); attempt++) {
            if (attempt > 0) {
                sleep(attempt == 1 ? 1500 : 3500);
                note(ctx, "↻ 网络不好，重试第 " + attempt + " 次");
            }
            if (!deadline.open()) break;
            Hit h = once(url, key, body, deadline);
            totalBytes += h.bytes;
            h.bytes = totalBytes;
            if (h.raw != null && h.code > 0 && h.code < 400) return h;
            boolean retry = (h.code == 0 && "connect".equals(h.phase)) || h.code == 429 || h.code == 502
                    || h.code == 503 || h.code == 504;
            last = h;
            if (!retry) return h;
        }
        return last != null ? last : new Hit();
    }

    private static Hit once(String url, String key, String body, ReplyDeadline deadline) {
        Hit h = new Hit();
        HttpURLConnection conn = null;
        Runnable abort = null;
        try {
            conn = (HttpURLConnection) new URL(url).openConnection();
            HttpURLConnection active = conn;
            abort = active::disconnect;
            if (!deadline.attach(abort)) return h;
            conn.setRequestMethod("POST");
            conn.setDoOutput(true);
            conn.setConnectTimeout(12000);
            conn.setReadTimeout(110000);
            conn.setRequestProperty("Content-Type", "application/json");
            if (key.length() > 0) conn.setRequestProperty("Authorization", "Bearer " + key);
            conn.setRequestProperty("Connection", "close");
            if (!deadline.open()) return h;
            conn.connect();
            byte[] reqBytes = body.getBytes(UTF8);
            if (!deadline.open()) return h;
            OutputStream os = conn.getOutputStream();
            os.write(reqBytes);
            os.flush();
            os.close();
            h.bytes += reqBytes.length;
            h.phase = "read";
            h.code = conn.getResponseCode();
            InputStream is = h.code >= 400 ? conn.getErrorStream() : conn.getInputStream();
            h.raw = read(is, deadline);
            if (h.raw != null && h.raw.length() > 0) h.bytes += h.raw.getBytes(UTF8).length;
            if (h.code >= 400 && (h.raw == null || h.raw.length() == 0)) h.err = "HTTP " + h.code;
        } catch (UnknownHostException e) {
            h.err = "网络不可用（域名解析失败）";
        } catch (NoRouteToHostException e) {
            h.err = "网络不可用（没有路由）";
        } catch (ConnectException e) {
            h.err = "连不上服务器（" + (e.getMessage() == null ? "connection refused" : e.getMessage()) + "）";
        } catch (SocketTimeoutException e) {
            h.err = "网络超时（" + (e.getMessage() == null ? "timeout" : e.getMessage()) + "）";
        } catch (Throwable t) {
            h.err = "请求失败: " + t;
        } finally {
            try {
                if (conn != null) conn.disconnect();
            } catch (Throwable ignored) {
            } finally {
                if (abort != null) deadline.detach(abort);
            }
        }
        return h;
    }

    private static void sleep(long ms) {
        try {
            Thread.sleep(ms);
        } catch (Throwable ignored) {
        }
    }

    // ---------- 历史（按 session 存在手机端） ----------

    private static JSONArray loadHistory(Context ctx, String session) {
        try {
            return new JSONArray(ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
                    .getString(K_PREFIX + safeKey(session), "[]"));
        } catch (Throwable t) {
            return new JSONArray();
        }
    }

    private static void saveHistory(Context ctx, String session, String user, String reply) {
        try {
            JSONArray hist = loadHistory(ctx, session);
            JSONArray all = new JSONArray();
            for (int i = 0; i < hist.length(); i++) all.put(hist.opt(i));
            all.put(message("user", user));
            all.put(message("assistant", reply));
            int drop = all.length() - MAX_MESSAGES;
            if (drop < 0) drop = 0;
            JSONArray out = new JSONArray();
            for (int i = drop; i < all.length(); i++) out.put(all.opt(i));
            String key = K_PREFIX + safeKey(session);
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                    .putString(key, out.toString())
                    .apply();
            touchSession(ctx, key);
        } catch (Throwable ignored) {
        }
    }

    /**
     * 会话索引：记录每个 ctx_* 键最后一次写入时间，超出 MAX_SESSIONS 就删最旧的。
     *
     * 手环每次退出重进都是新会话（这是唯一开新对话的方式），不设上限的话
     * prefs 会一直长、设置页那句「N 个会话」也会越滚越大 —— 用户看到的"数据异常"就是这个。
     * 索引键故意不叫 ctx_ 开头，否则会被当成会话统计进去。
     */
    private static void touchSession(Context ctx, String key) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONObject idx = new JSONObject(sp.getString(K_INDEX, "{}"));
            idx.put(key, System.currentTimeMillis());
            SharedPreferences.Editor ed = sp.edit();
            while (idx.length() > MAX_SESSIONS) {
                String oldest = null;
                long oldestTs = Long.MAX_VALUE;
                java.util.Iterator<String> it = idx.keys();
                while (it.hasNext()) {
                    String k = it.next();
                    long ts = idx.optLong(k, 0L);
                    if (ts < oldestTs) {
                        oldestTs = ts;
                        oldest = k;
                    }
                }
                if (oldest == null) break;
                idx.remove(oldest);
                ed.remove(oldest);
            }
            ed.putString(K_INDEX, idx.toString()).apply();
        } catch (Throwable ignored) {
        }
    }

    public static void clearSession(Context ctx, String session) {
        if (ctx == null) return;
        String key = K_PREFIX + safeKey(session);
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONObject idx = new JSONObject(sp.getString(K_INDEX, "{}"));
            if (idx.has(key)) idx.remove(key);
            sp.edit()
                    .remove(key)
                    .putString(K_INDEX, idx.toString())
                    .apply();
        } catch (Throwable ignored) {
        }
    }

    // ---------- 工具 ----------

    public static String joinUrl(String base) {
        String b = String.valueOf(base == null ? "" : base).trim();
        while (b.endsWith("/")) b = b.substring(0, b.length() - 1);
        if (b.length() == 0) return "";
        if (b.contains("/chat/completions")) return b;
        return b + "/chat/completions";
    }

    private static JSONObject defaultProvider(Context ctx) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONArray arr = new JSONArray(sp.getString("providers", "[]"));
            if (arr.length() == 0) return null;
            int def = sp.getInt("default", 0);
            if (def < 0 || def >= arr.length()) def = 0;
            JSONObject p = arr.optJSONObject(def);
            return p != null ? p : arr.optJSONObject(0);
        } catch (Throwable t) {
            return null;
        }
    }

    private static JSONObject message(String role, String content) throws Exception {
        JSONObject m = new JSONObject();
        m.put("role", role);
        m.put("content", content);
        return m;
    }

    /** 只取正文：content；思考过程 reasoning_content 一律不要。 */
    public static String extract(String raw) {
        try {
            JSONObject o = new JSONObject(String.valueOf(raw).trim());
            JSONArray ch = o.optJSONArray("choices");
            if (ch == null || ch.length() == 0) return null;
            JSONObject c0 = ch.optJSONObject(0);
            if (c0 == null) return null;
            JSONObject m = c0.optJSONObject("message");
            if (m != null) {
                String s = m.optString("content", "");
                if (s != null && s.length() > 0) return s;
                return null;   // 只有 reasoning_content 时按空处理，绝不把思考当正文
            }
            String t = c0.optString("text", "");
            return t.length() > 0 ? t : null;
        } catch (Throwable t) {
            return null;
        }
    }

    /**
     * 思考过程（DeepSeek 的 reasoning_content，兼容部分网关的 reasoning）。
     * 只给手机端「最近对话」用，绝不回传给手环，也不进历史。
     */
    public static String extractReasoning(String raw) {
        try {
            JSONObject o = new JSONObject(String.valueOf(raw).trim());
            JSONArray ch = o.optJSONArray("choices");
            if (ch == null || ch.length() == 0) return "";
            JSONObject c0 = ch.optJSONObject(0);
            JSONObject m = c0 == null ? null : c0.optJSONObject("message");
            if (m == null) return "";
            String r = m.optString("reasoning_content", "");
            if (r == null || r.length() == 0) r = m.optString("reasoning", "");
            return r == null ? "" : r;
        } catch (Throwable t) {
            return "";
        }
    }

    private static String read(InputStream is, ReplyDeadline deadline) {
        if (is == null) return "";
        try {
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int n;
            while (deadline.open() && (n = is.read(buf)) > 0) bos.write(buf, 0, n);
            is.close();
            return new String(bos.toByteArray(), UTF8);
        } catch (Throwable t) {
            return "";
        }
    }

    /** 诊断日志：SDK 那一层出什么事都不能影响业务逻辑本身。 */
    private static void note(Context ctx, String line) {
        try {
            com.yueying.bandai_clean.XmsLink.note(ctx, line);
        } catch (Throwable ignored) {
        }
    }

    /** 收到的确认：让手环不用继续重发同一条 rid。 */
    private static void ack(Context ctx, String rid, String node) {
        try {
            JSONObject o = new JSONObject();
            o.put("type", "chat_ack");
            o.put("rid", rid);
            com.yueying.bandai_clean.XmsLink.sendTo(ctx, node, o.toString(), null);
        } catch (Throwable ignored) {
        }
    }

    private static String err(String rid, int code, String msg) {
        try {
            JSONObject o = new JSONObject();
            o.put("type", "chat_res");
            o.put("ok", false);
            o.put("code", code);
            o.put("rid", rid == null ? "" : rid);
            o.put("msg", msg == null ? "" : msg);
            return o.toString();
        } catch (Throwable t) {
            return "{\"type\":\"chat_res\",\"ok\":false,\"msg\":\"err\"}";
        }
    }

    private static String shortOf(String s, int n) {
        if (s == null) return "";
        s = s.replace('\n', ' ').trim();
        return s.length() <= n ? s : s.substring(0, n) + "…";
    }

    /** 失败也写进「最近对话」：手环只看到一句错误，手机端要能回看当时发了什么。 */
    private static void failLog(Context ctx, String text, String provider, int code, String msg) {
        if (text == null || text.trim().length() == 0) return;
        try {
            ChatLog.add(ctx, text, "⚠️ " + (msg == null ? "请求失败" : msg), provider);
        } catch (Throwable ignored) {
        }
    }

    private static String safeKey(String sid) {
        return ContextStore.safeKey(sid);
    }

    /** 旧手环（没有 rid）的兼容去重：4 秒一个桶，同内容同会话只算一次。 */
    private static String legacyRid(String session, String text) {
        long bucket = System.currentTimeMillis() / 4000L;
        return "lg" + bucket + "-" + safeKey(session) + "-" + Math.abs((session + "|" + text).hashCode());
    }

    private ChatProxy() {
    }
}

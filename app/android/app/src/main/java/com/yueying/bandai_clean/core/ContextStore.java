package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.List;

/**
 * 手机端上下文：代理层替所有供应商补多轮历史，不依赖服务端。
 *
 * 手环每次只发当前一句，这里在发请求前把该会话的历史拼回去，回包后再把
 * 「用户问题 + 模型回答」存起来。会话 ID 取请求体里的 session 字段，
 * 手环「清空对话」会换新 session，历史自然重置。
 */
public final class ContextStore {

    private static final String PREF = "bandai_cfg";
    private static final String K_ON = "ctx_enabled";
    private static final String K_PREFIX = "ctx_";
    private static final int MAX_MESSAGES = 20; // 最近 10 轮

    private static String pendingSid;
    private static String pendingUser;
    private static String pendingTag;
    private static boolean pendingCtx;

    public static boolean enabled(Context ctx) {
        try {
            return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getBoolean(K_ON, true);
        } catch (Throwable t) {
            return false;
        }
    }

    public static void setEnabled(Context ctx, boolean on) {
        try {
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putBoolean(K_ON, on).apply();
        } catch (Throwable ignored) {
        }
    }

    public static int sessionCount(Context ctx) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            int n = 0;
            for (String k : sp.getAll().keySet()) {
                if (isSessionKey(sp, k)) n++;
            }
            return n;
        } catch (Throwable t) {
            return 0;
        }
    }

    public static int turnCount(Context ctx) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            int turns = 0;
            for (String k : sp.getAll().keySet()) {
                if (!isSessionKey(sp, k)) continue;
                try {
                    turns += new JSONArray(sp.getString(k, "[]")).length() / 2;
                } catch (Throwable ignored) {
                }
            }
            return turns;
        } catch (Throwable t) {
            return 0;
        }
    }

    /**
     * 是不是一条真的会话历史。
     *
     * 光看 ctx_ 前缀会数错：`ctx_enabled` 是开关、`hist_index` 是索引，
     * 以前都因为前缀像就被算成「1 个会话」，用户看到的就是那个对不上的数字。
     * 现在要求 value 能解析成 JSONArray 才算。
     */
    private static boolean isSessionKey(SharedPreferences sp, String k) {
        if (k == null || !k.startsWith(K_PREFIX) || k.equals(K_ON)) return false;
        try {
            String v = sp.getString(k, null);
            if (v == null || v.length() < 2 || v.charAt(0) != '[') return false;
            new JSONArray(v);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

    /** 只清一个会话（手环点「清空对话」时用），别把别的会话历史一起抹掉。 */
    public static void clearSession(Context ctx, String sid) {
        pendingSid = null;
        pendingUser = null;
        if (ctx == null) return;
        try {
            String key = K_PREFIX + safeKey(sid == null ? "" : sid);
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().remove(key).apply();
            // 索引里也删掉，否则「N 个会话」会留一个幽灵
            ChatProxy.clearSession(ctx, sid);
        } catch (Throwable ignored) {
        }
    }

    public static void clearAll(Context ctx) {
        pendingSid = null;
        pendingUser = null;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            SharedPreferences.Editor ed = sp.edit();
            List<String> keys = new ArrayList<String>();
            for (String k : sp.getAll().keySet()) {
                // 只清历史，别顺手把「补历史」这个开关本身也删了（删了它下次会按默认 true 显示，
                // 用户会以为开关自己跳回去了）
                if (k.startsWith(K_PREFIX) && !k.equals(K_ON)) keys.add(k);
            }
            for (String k : keys) ed.remove(k);
            ed.remove("hist_index");   // 会话索引一起清，否则计数器对不上
            ed.apply();
        } catch (Throwable ignored) {
        }
    }

    /** 发请求前调用：先注入系统提示词，再按 session 拼历史。 */
    public static String prepare(Context ctx, String url, String body) {
        if (ctx == null || body == null) return body;
        String b = PromptInjector.apply(ctx, body);
        if (url == null) return b;
        boolean backend = url.contains("/bandai/"); // 自带会话的后端，不重复拼
        try {
            JSONObject o = new JSONObject(b.trim());
            JSONArray msgs = o.optJSONArray("messages");
            if (msgs == null || msgs.length() == 0) return b;
            JSONObject last = msgs.optJSONObject(msgs.length() - 1);
            if (last == null || !"user".equals(last.optString("role"))) return b;

            String sid = o.optString("session", "");
            if (sid.length() == 0) sid = url + "|" + o.optString("model", "");
            pendingSid = sid;
            pendingUser = last.optString("content", "");
            pendingTag = o.optString("model", "");
            pendingCtx = enabled(ctx) && !backend;

            // 手环自己带了历史（msgs>1）就原样发；只带一句时由这里补齐历史。
            ChatLog.addQuestion(ctx, pendingUser, pendingTag);

            if (!pendingCtx) return b;
            if (msgs.length() > 1) return b; // 客户端自己带历史，不动
            JSONArray hist = load(ctx, sid);
            String res = hist.length() == 0 ? b : buildBody(b, hist);
            return stripSession(res);
        } catch (Throwable t) {
            return b;
        }
    }

    /** 直连第三方供应商时去掉我们自己的 session 字段，避免严格校验的兼容层报错。 */
    public static String stripSession(String body) {
        try {
            JSONObject o = new JSONObject(body.trim());
            if (!o.has("session")) return body;
            o.remove("session");
            return o.toString();
        } catch (Throwable t) {
            return body;
        }
    }

    /** 纯函数：把历史拼进只有一句 user 的请求体。 */
    public static String buildBody(String b, JSONArray hist) {
        try {
            JSONObject o = new JSONObject(b.trim());
            JSONArray msgs = o.optJSONArray("messages");
            if (msgs == null || msgs.length() == 0 || hist == null || hist.length() == 0) return b;

            JSONArray out = new JSONArray();
            int start = 0;
            for (int i = 0; i < msgs.length(); i++) {
                JSONObject m = msgs.optJSONObject(i);
                if (m != null && "system".equals(m.optString("role"))) {
                    out.put(m);
                    start = i + 1;
                }
            }
            for (int i = 0; i < hist.length(); i++) out.put(hist.opt(i));
            for (int i = start; i < msgs.length(); i++) out.put(msgs.opt(i));
            o.put("messages", out);
            return o.toString();
        } catch (Throwable t) {
            return b;
        }
    }

    /** 回包后调用：写对话记录，并把这一轮的问答存进历史。 */
    public static void complete(Context ctx, Object data) {
        if (ctx == null || pendingSid == null || pendingUser == null) return;
        String sid = pendingSid;
        String user = pendingUser;
        String tag = pendingTag;
        boolean withCtx = pendingCtx;
        pendingSid = null;
        pendingUser = null;
        pendingTag = null;
        pendingCtx = false;
        String reply = extract(data);
        ChatLog.answerLatest(ctx, user, reply, tag);
        if (reply == null || reply.trim().length() == 0) return;

        if (!withCtx) return;
        try {
            JSONArray hist = load(ctx, sid);
            JSONArray all = new JSONArray();
            for (int i = 0; i < hist.length(); i++) all.put(hist.opt(i));
            all.put(message("user", user));
            all.put(message("assistant", reply.trim()));
            int drop = all.length() - MAX_MESSAGES;
            if (drop < 0) drop = 0;
            JSONArray out = new JSONArray();
            for (int i = drop; i < all.length(); i++) out.put(all.opt(i));
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                    .putString(K_PREFIX + safeKey(sid), out.toString())
                    .apply();
        } catch (Throwable ignored) {
        }
    }

    public static String extract(Object data) {
        if (data == null) return null;
        JSONObject o = null;
        try {
            if (data instanceof JSONObject) o = (JSONObject) data;
            else {
                String s = String.valueOf(data).trim();
                if (s.length() > 0 && s.charAt(0) == '{') o = new JSONObject(s);
            }
        } catch (Throwable ignored) {
            return null;
        }
        if (o == null) return null;
        try {
            JSONArray choices = o.optJSONArray("choices");
            if (choices == null || choices.length() == 0) return null;
            JSONObject c0 = choices.optJSONObject(0);
            if (c0 == null) return null;
            JSONObject m = c0.optJSONObject("message");
            if (m == null) return null;
            String content = m.optString("content", "");
            if (content == null || content.length() == 0) {
                // 少数兼容层把内容放 text
                content = c0.optString("text", "");
            }
            return content;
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

    private static JSONArray load(Context ctx, String sid) {
        try {
            String s = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
                    .getString(K_PREFIX + safeKey(sid), "[]");
            return new JSONArray(s);
        } catch (Throwable t) {
            return new JSONArray();
        }
    }

    static String safeKey(String sid) {
        if (sid == null) return "s0";
        StringBuilder sb = new StringBuilder();
        for (int i = 0; i < sid.length() && sb.length() < 40; i++) {
            char c = sid.charAt(i);
            sb.append(Character.isLetterOrDigit(c) || c == '-' || c == '_' ? c : '_');
        }
        return sb.length() == 0 ? "s0" : sb.toString();
    }

    private ContextStore() {
    }
}

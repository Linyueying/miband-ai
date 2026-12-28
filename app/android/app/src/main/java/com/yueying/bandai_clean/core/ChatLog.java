package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 手环对话记录：代理层收到的每一句提问立刻存一条（先占位），回包后再补答案。
 * 这样手机首页「最近对话」里第一时间就能看到用户自己发了什么。
 */
public final class ChatLog {

    private static final String PREF = "bandai_cfg";
    private static final String K_LOG = "chat_log";
    private static final String K_PENDING = "chat_pending";
    /** 记录开关：缺省开着（老用户升级后行为不变）。关掉后不再写新记录，旧记录保留。 */
    private static final String K_ENABLED = "chat_log_enabled";
    private static final int MAX = 30;
    /** 思考过程只用来在手机端回看，截断避免把 prefs 撑爆。 */
    private static final int MAX_REASON = 6000;

    private static Runnable listener;

    public static void setListener(Runnable r) {
        listener = r;
    }

    /** 「记录最近对话」开关：没有这个 key 就当开着。 */
    public static boolean enabled(Context ctx) {
        if (ctx == null) return true;
        try {
            return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getBoolean(K_ENABLED, true);
        } catch (Throwable t) {
            return true;
        }
    }

    public static void setEnabled(Context ctx, boolean on) {
        if (ctx == null) return;
        try {
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                    .putBoolean(K_ENABLED, on).apply();
        } catch (Throwable ignored) {
        }
    }

    /** 收到 fetch_request 时先落一条「只有提问、没有答案」的记录。 */
    public static synchronized void addQuestion(Context ctx, String user, String tag) {
        if (ctx == null || user == null || user.trim().length() == 0) return;
        if (!enabled(ctx)) return;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONArray arr = all(ctx);
            long now = System.currentTimeMillis();
            JSONObject e = new JSONObject();
            e.put("t", now);
            e.put("u", user.trim());
            e.put("a", "");
            e.put("m", tag == null ? "" : tag);

            JSONArray out = new JSONArray();
            out.put(e);
            for (int i = 0; i < arr.length() && i < MAX - 1; i++) out.put(arr.opt(i));

            JSONObject p = new JSONObject();
            p.put("t", now);
            p.put("u", user.trim());
            p.put("m", tag == null ? "" : tag);

            sp.edit()
                    .putString(K_LOG, out.toString())
                    .putString(K_PENDING, p.toString())
                    .apply();
        } catch (Throwable ignored) {
            return;
        }
        notifyChanged();
    }

    /** 回包后把答案补到刚才那条占位记录上。 */
    public static synchronized void answerLatest(Context ctx, String user, String reply, String tag) {
        if (!enabled(ctx)) return;
        answerLatest(ctx, user, reply, tag, "");
    }

    /**
     * 回包后补答案，同时把模型的思考过程（reasoning_content）存进 "r" 字段。
     * 手环拿不到这段内容，只有手机端「最近对话」展开时看得到。
     */
    public static synchronized void answerLatest(Context ctx, String user, String reply, String tag,
                                                String reasoning) {
        answerLatest(ctx, user, reply, tag, reasoning, "");
    }

    /**
     * 回包后补答案，同时把思考过程（"r"）与当时的思考档位（"k"）一起落盘，
     * 避免日后改供应商配置导致旧对话卡片上的思考标签漂移。
     */
    public static synchronized void answerLatest(Context ctx, String user, String reply, String tag,
                                                String reasoning, String think) {
        if (ctx == null) return;
        if (!enabled(ctx)) return;
        String a = reply == null ? "" : reply.trim();
        if (a.length() == 0) a = "（模型没有返回内容）";
        String r = reasoning == null ? "" : reasoning.trim();
        if (r.length() > MAX_REASON) r = r.substring(0, MAX_REASON) + "…";
        String k = think == null ? "" : think.trim();
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            long pt = 0L;
            String pu = "";
            try {
                JSONObject p = new JSONObject(sp.getString(K_PENDING, "{}"));
                pt = p.optLong("t", 0L);
                pu = p.optString("u", "");
            } catch (Throwable ignored) {
            }
            if (user != null && user.trim().length() > 0) pu = user.trim();

            JSONArray arr = all(ctx);
            JSONArray out = new JSONArray();
            boolean filled = false;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject e = arr.optJSONObject(i);
                if (e == null) continue;
                if (!filled && e.optLong("t", 0L) == pt) {
                    e.put("a", a);
                    e.put("r", r);
                    if (k.length() > 0) e.put("k", k);
                    if (pu.length() > 0) e.put("u", pu);
                    if (tag != null && tag.length() > 0) e.put("m", tag);
                    filled = true;
                }
                out.put(e);
            }
            if (!filled) {
                JSONObject e = new JSONObject();
                e.put("t", System.currentTimeMillis());
                e.put("u", pu);
                e.put("a", a);
                e.put("r", r);
                if (k.length() > 0) e.put("k", k);
                e.put("m", tag == null ? "" : tag);
                JSONArray o2 = new JSONArray();
                o2.put(e);
                for (int i = 0; i < out.length() && i < MAX - 1; i++) o2.put(out.opt(i));
                out = o2;
            }
            sp.edit()
                    .putString(K_LOG, out.toString())
                    .remove(K_PENDING)
                    .apply();
        } catch (Throwable ignored) {
            return;
        }
        notifyChanged();
    }

    /** 旧接口：一问一答一次写入（保留给其它调用点）。 */
    public static synchronized void add(Context ctx, String user, String reply, String tag) {
        if (ctx == null || reply == null || reply.trim().length() == 0) return;
        addQuestion(ctx, user, tag);
        answerLatest(ctx, user, reply, tag);
    }

    /** 旧记录：开关关掉之后这里仍然照读，界面上还能看/清空。 */
    public static JSONArray all(Context ctx) {
        try {
            return new JSONArray(ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE)
                    .getString(K_LOG, "[]"));
        } catch (Throwable t) {
            return new JSONArray();
        }
    }

    public static void clear(Context ctx) {
        try {
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                    .remove(K_LOG).remove(K_PENDING).apply();
        } catch (Throwable ignored) {
        }
    }

    private static void notifyChanged() {
        final Runnable r = listener;
        if (r == null) return;
        new Handler(Looper.getMainLooper()).post(new Runnable() {
            public void run() {
                r.run();
            }
        });
    }

    private ChatLog() {
    }
}

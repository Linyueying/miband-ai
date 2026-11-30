package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 手环提问的任务账本：rid → 状态 / 结果，落盘保存。
 *
 * 断链重发是常态（BLE 掉一帧、手环重连后补投、手环弱网重试），同一条 rid 到达
 * 多次不能变成多次 HTTP、多次扣费、多条回答。账本提供三态：
 *   running —— 手机端正在请求，重发只补一条 ack，不再发 HTTP
 *   done    —— 已经有答案，重发直接把答案重放回去（进程被杀也还在）
 *   lost    —— 上一轮跑挂了/过期，可以重新开始
 *
 * 只保留最近 MAX 条、TTL 内的记录；进程重启后第一次访问时加载。
 */
public final class Jobs {

    public static final String RUNNING = "running";
    public static final String DONE = "done";
    public static final String LOST = "lost";

    private static final String PREF = "bandai_jobs";
    private static final String K_JOBS = "jobs";
    private static final int MAX = 24;
    private static final long TTL = 3 * 60 * 60 * 1000L;          // 3 小时后不再重放
    private static final long STALE_RUNNING = 10 * 60 * 1000L;     // 跑飞的任务自动置 lost

    private static final Object LOCK = new Object();
    private static JSONArray cache;

    private Jobs() {
    }

    // ---------- 查询 ----------

    /** 当前状态；没有记录返回 ""。 */
    public static String state(Context ctx, String rid) {
        if (ctx == null || rid == null || rid.length() == 0) return "";
        synchronized (LOCK) {
            JSONObject e = find(load(ctx), rid);
            return e == null ? "" : e.optString("state", "");
        }
    }

    /** 已完成的回答（chat_res 原文），没有就返回 ""。 */
    public static String result(Context ctx, String rid) {
        if (ctx == null || rid == null || rid.length() == 0) return "";
        synchronized (LOCK) {
            JSONObject e = find(load(ctx), rid);
            if (e == null || !DONE.equals(e.optString("state", ""))) return "";
            return e.optString("res", "");
        }
    }

    // ---------- 写入 ----------

    /**
     * 登记一条任务。只有「没有记录 / 已 lost / 已过期」才会返回 true（= 该发 HTTP），
     * 已经 running / done 的返回 false（调用方据此重放或补 ack）。
     */
    public static boolean begin(Context ctx, String rid, String session, String text) {
        if (ctx == null || rid == null || rid.length() == 0) return false;
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            long now = System.currentTimeMillis();
            JSONObject e = find(arr, rid);
            if (e != null) {
                long ts = e.optLong("ts", 0L);
                boolean stale = now - ts > TTL;
                String st = e.optString("state", "");
                if (!stale && (RUNNING.equals(st) || DONE.equals(st))) return false;
                remove(arr, rid);
                e = null;
            }
            if (e == null) {
                try {
                    e = new JSONObject();
                    e.put("rid", rid);
                    e.put("session", session == null ? "" : session);
                    e.put("text", shortText(text));
                    e.put("ts", now);
                    e.put("state", RUNNING);
                    arr.put(e);
                } catch (Throwable t) {
                    return true;   // 账本写不进去也要保证这次请求能发出去
                }
                save(ctx, arr);
            }
            return true;
        }
    }

    /** 任务结束：落结果（ok=false 也存，手环重发时能拿到同样的失败原因）。 */
    public static void finish(Context ctx, String rid, String res) {
        if (ctx == null || rid == null || rid.length() == 0) return;
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            JSONObject e = find(arr, rid);
            try {
                if (e == null) {
                    e = new JSONObject();
                    e.put("rid", rid);
                    arr.put(e);
                }
                e.put("state", DONE);
                e.put("res", res == null ? "" : res);
                e.put("ts", System.currentTimeMillis());
            } catch (Throwable ignored) {
                return;
            }
            save(ctx, arr);
        }
    }

    /** 定期清理：过期、跑飞的 running、超量。 */
    public static void prune(Context ctx) {
        if (ctx == null) return;
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            long now = System.currentTimeMillis();
            JSONArray out = new JSONArray();
            JSONObject latestRunning = null;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject e = arr.optJSONObject(i);
                if (e == null) continue;
                long ts = e.optLong("ts", 0L);
                String st = e.optString("state", "");
                if (now - ts > TTL) continue;
                if (RUNNING.equals(st) && now - ts > STALE_RUNNING) {
                    try {
                        e.put("state", LOST);
                    } catch (Throwable ignored) {
                    }
                }
                out.put(e);
                if (RUNNING.equals(e.optString("state", ""))) latestRunning = e;
            }
            // 超量时从最旧的开始丢，但正在跑的那条留着
            while (out.length() > MAX) {
                JSONObject first = out.optJSONObject(0);
                if (first != null && first == latestRunning) break;
                out.remove(0);
            }
            save(ctx, out);
        }
    }

    // ---------- 内部 ----------

    private static JSONArray load(Context ctx) {
        if (cache != null) return cache;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            cache = new JSONArray(sp.getString(K_JOBS, "[]"));
        } catch (Throwable t) {
            cache = new JSONArray();
        }
        return cache;
    }

    private static void save(Context ctx, JSONArray arr) {
        cache = arr;
        try {
            // 顺手压一下体积：只留 state/ts/res，别的字段没用
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            sp.edit().putString(K_JOBS, arr.toString()).apply();
        } catch (Throwable ignored) {
        }
    }

    private static JSONObject find(JSONArray arr, String rid) {
        for (int i = 0; i < arr.length(); i++) {
            JSONObject e = arr.optJSONObject(i);
            if (e != null && rid.equals(e.optString("rid", ""))) return e;
        }
        return null;
    }

    private static void remove(JSONArray arr, String rid) {
        for (int i = arr.length() - 1; i >= 0; i--) {
            JSONObject e = arr.optJSONObject(i);
            if (e != null && rid.equals(e.optString("rid", ""))) arr.remove(i);
        }
    }

    private static String shortText(String s) {
        if (s == null) return "";
        String t = s.replace('\n', ' ').trim();
        return t.length() <= 60 ? t : t.substring(0, 60) + "…";
    }
}

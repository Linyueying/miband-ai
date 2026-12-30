package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

/** 请求账本。登记、判断重放和校验来源在同一个锁内完成，网络请求在锁外执行。 */
public final class Jobs {
    public static final String RUNNING = "running";
    public static final String DONE = "done";
    public static final String LOST = "lost";

    private static final String PREF = "bandai_jobs";
    private static final String K_JOBS = "jobs";
    private static final int MAX = 24;
    private static final int MAX_RUNNING = 4;
    private static final long TTL = 3 * 60 * 60 * 1000L;
    private static JSONArray cache;

    private Jobs() {}

    enum Action { START, ACK, REPLAY, INTERRUPTED, BUSY, IGNORE }

    static final class Claim {
        final Action action;
        final String result;

        Claim(Action action, String result) {
            this.action = action;
            this.result = result;
        }
    }

    /** 一个 rid 只能属于一台设备和一个会话。换设备后不能向新设备重放旧答案。 */
    static synchronized Claim claim(Context ctx, String rid, String session, String node) {
        JSONArray arr = load(ctx);
        long now = System.currentTimeMillis();
        trim(arr, now, MAX);
        JSONObject previous = find(arr, rid);
        if (previous != null) {
            // 升级前的记录没有来源设备。只报告中断，不能把之前的正文交给当前设备。
            if (!previous.has("node") && !node.isEmpty()) return new Claim(Action.INTERRUPTED, "");
            if (!node.equals(previous.optString("node", ""))
                    || !session.equals(previous.optString("session", ""))) {
                return new Claim(Action.IGNORE, "");
            }
            String state = previous.optString("state", "");
            if (RUNNING.equals(state)) return new Claim(Action.ACK, "");
            String result = previous.optString("res", "");
            if (DONE.equals(state) && !result.isEmpty()) return new Claim(Action.REPLAY, result);
            // 进程重启时不能证明供应商是否已经处理过，不能自动重新计费。
            return new Claim(Action.INTERRUPTED, "");
        }

        int active = 0;
        for (int i = 0; i < arr.length(); i++) {
            if (RUNNING.equals(arr.optJSONObject(i).optString("state"))) active++;
        }
        if (active >= MAX_RUNNING) return new Claim(Action.BUSY, "");
        try {
            JSONObject e = new JSONObject().put("rid", rid).put("session", session)
                    .put("node", node).put("ts", now).put("state", RUNNING);
            trim(arr, now, MAX - 1);
            arr.put(e);
            save(ctx, arr);
            return new Claim(Action.START, "");
        } catch (JSONException e) {
            return new Claim(Action.BUSY, "");
        }
    }

    public static synchronized String state(Context ctx, String rid) {
        JSONObject e = find(load(ctx), rid);
        return e == null ? "" : e.optString("state", "");
    }

    public static synchronized String result(Context ctx, String rid) {
        JSONObject e = find(load(ctx), rid);
        return e == null ? "" : e.optString("res", "");
    }

    public static synchronized void finish(Context ctx, String rid, String res) {
        JSONArray arr = load(ctx);
        JSONObject e = find(arr, rid);
        if (e == null || !RUNNING.equals(e.optString("state"))) return;
        try {
            e.put("state", DONE).put("res", res).put("ts", System.currentTimeMillis());
            save(ctx, arr);
        } catch (JSONException ignored) {
        }
    }

    /** 在 HTTP 工作线程等待前序 apply 落盘。调用时不持有账本锁，也不阻塞 SDK 回调线程。 */
    static boolean awaitWrites(Context ctx) {
        return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().commit();
    }

    private static JSONArray load(Context ctx) {
        if (cache != null) return cache;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            cache = new JSONArray(sp.getString(K_JOBS, "[]"));
            // 只有第一次从磁盘加载才会走这里。本进程没有对应的工作线程，不能无限补 ack。
            for (int i = 0; i < cache.length(); i++) {
                JSONObject e = cache.optJSONObject(i);
                if (e != null && RUNNING.equals(e.optString("state"))) e.put("state", LOST);
            }
            trim(cache, System.currentTimeMillis(), MAX);
        } catch (JSONException e) {
            cache = new JSONArray();
        }
        return cache;
    }

    private static void save(Context ctx, JSONArray arr) {
        ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                .putString(K_JOBS, arr.toString()).apply();
    }

    private static JSONObject find(JSONArray arr, String rid) {
        for (int i = 0; i < arr.length(); i++) {
            JSONObject e = arr.optJSONObject(i);
            if (e != null && rid.equals(e.optString("rid", ""))) return e;
        }
        return null;
    }

    // 先淘汰过期记录，再按完成时间淘汰最旧的一条。活跃任务始终受保护。
    private static void trim(JSONArray arr, long now, int limit) {
        for (int i = arr.length() - 1; i >= 0; i--) {
            JSONObject e = arr.optJSONObject(i);
            if (e == null || (!RUNNING.equals(e.optString("state"))
                    && now - e.optLong("ts", 0L) >= TTL)) arr.remove(i);
        }
        while (arr.length() > limit) {
            int oldest = -1;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject e = arr.optJSONObject(i);
                if (RUNNING.equals(e.optString("state"))) continue;
                if (oldest < 0 || e.optLong("ts") < arr.optJSONObject(oldest).optLong("ts")) oldest = i;
            }
            if (oldest < 0) break;
            arr.remove(oldest);
        }
    }
}

package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import com.yueying.bandai_clean.XmsLink;

/**
 * 下行发件箱：手环那一侧掉线时，答案不能跟着一起丢。
 *
 * 手环发完 chat_req 可能已经断链（地铁、蓝牙抖动、手环息屏被挂起），这时候
 * sendMessage 直接失败。以前这条回答就蒸发了，手环只能干等到 125 秒超时。
 * 现在答案先进发件箱落盘，链路一恢复（任何一帧上行到达 / 定时 tick）就补发。
 *
 * 补发是幂等的：同一条 rid 手环只认第一次（见 index.ux 的 seen 表），
 * 手机端也不会因为补发再发一次 HTTP（见 Jobs）。
 */
public final class Outbox {

    private static final String PREF = "bandai_jobs";
    private static final String K_OUT = "outbox";
    private static final int MAX = 8;
    private static final int MAX_ATTEMPTS = 20;

    private static final Object LOCK = new Object();
    private static JSONArray cache;
    private static boolean flushing;

    private Outbox() {
    }

    /** 答案入箱（同 rid 覆盖）。 */
    public static void put(Context ctx, String rid, String json) {
        if (ctx == null || json == null || json.length() == 0) return;
        String key = rid == null ? "" : rid;
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            JSONArray out = new JSONArray();
            long now = System.currentTimeMillis();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject e = arr.optJSONObject(i);
                if (e == null) continue;
                if (key.length() > 0 && key.equals(e.optString("rid", ""))) continue;
                out.put(e);
            }
            try {
                JSONObject e = new JSONObject();
                e.put("rid", key);
                e.put("json", json);
                e.put("at", now);
                e.put("n", 0);
                out.put(e);
            } catch (Throwable ignored) {
            }
            while (out.length() > MAX) out.remove(0);
            save(ctx, out);
        }
    }

    /** 尽量把箱里的东西都发出去；失败就留在箱里等下一次。 */
    public static void flush(final Context ctx) {
        if (ctx == null) return;
        final Context app = ctx.getApplicationContext() != null ? ctx.getApplicationContext() : ctx;
        final JSONArray batch;
        synchronized (LOCK) {
            if (flushing) return;
            if (cache == null) load(app);
            if (cache == null || cache.length() == 0) return;
            flushing = true;
            batch = cache;
        }
        final int total = batch.length();
        for (int i = 0; i < total; i++) {
            final JSONObject e = batch.optJSONObject(i);
            if (e == null) continue;
            final String rid = e.optString("rid", "");
            final String json = e.optString("json", "");
            if (json.length() == 0) continue;
            try {
                XmsLink.send(app, json, new PushHelper.Callback() {
                    public void done(boolean ok, String msg) {
                        if (ok) {
                            remove(app, rid);
                            try {
                                XmsLink.note(app, "↑ 补发了一条回包（" + json.length() + " 字符）");
                            } catch (Throwable ignored) {
                            }
                        } else {
                            bump(app, rid, msg);
                        }
                    }
                });
            } catch (Throwable t) {
                bump(app, rid, String.valueOf(t));
            }
        }
        synchronized (LOCK) {
            flushing = false;
        }
    }

    public static void remove(Context ctx, String rid) {
        if (ctx == null) return;
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            JSONArray out = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject e = arr.optJSONObject(i);
                if (e == null) continue;
                if (rid != null && rid.length() > 0 && rid.equals(e.optString("rid", ""))) continue;
                out.put(e);
            }
            save(ctx, out);
        }
    }

    public static int size(Context ctx) {
        if (ctx == null) return 0;
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            return arr == null ? 0 : arr.length();
        }
    }

    // ---------- 内部 ----------

    private static void bump(Context ctx, String rid, String msg) {
        synchronized (LOCK) {
            JSONArray arr = load(ctx);
            JSONArray out = new JSONArray();
            for (int i = 0; i < arr.length(); i++) {
                JSONObject e = arr.optJSONObject(i);
                if (e == null) continue;
                if (rid != null && rid.length() > 0 && rid.equals(e.optString("rid", ""))) {
                    int n = e.optInt("n", 0) + 1;
                    if (n >= MAX_ATTEMPTS) {
                        XmsLink.note(ctx, "… 一条回包补发 " + n + " 次仍失败，放弃（" + msg + "）");
                        continue;
                    }
                    try {
                        e.put("n", n);
                    } catch (Throwable ignored) {
                    }
                }
                out.put(e);
            }
            save(ctx, out);
        }
    }

    private static JSONArray load(Context ctx) {
        if (cache != null) return cache;
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            cache = new JSONArray(sp.getString(K_OUT, "[]"));
        } catch (Throwable t) {
            cache = new JSONArray();
        }
        return cache;
    }

    private static void save(Context ctx, JSONArray arr) {
        cache = arr;
        try {
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                    .putString(K_OUT, arr == null ? "[]" : arr.toString()).apply();
        } catch (Throwable ignored) {
        }
    }
}

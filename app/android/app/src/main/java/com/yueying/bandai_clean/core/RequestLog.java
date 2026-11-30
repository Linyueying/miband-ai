package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/**
 * 请求日志 + 用量统计。由代理层（y1.e）调用 record() 写入。
 */
public final class RequestLog {

    private static final String PREF = "bandai_cfg";
    private static final String K_LOGS = "logs";
    private static final String K_TOTAL_COUNT = "stat_total_count";
    private static final String K_TOTAL_BYTES = "stat_total_bytes";
    /** 今日计数：跟明细分开存，明细只有最近 100 条，数它数不出真实请求量。 */
    private static final String K_STAT_DAY = "stat_day";
    private static final String K_STAT_DAY_COUNT = "stat_day_count";
    private static final String K_STAT_DAY_OK = "stat_day_ok";
    /** 明细上限：只影响 logs() 里能看到多少条，不影响今日/累计统计。 */
    private static final int MAX_LOGS = 100;

    private static String lastUrl = "";

    /** 代理层收到 fetch_request 时记下当前 URL，供回包记录使用。 */
    public static synchronized void noteRequest(String url) {
        if (url != null && url.length() > 0) lastUrl = url;
    }

    /** 代理层回包记录：url 非法时回落到最近的请求 URL，字节数按响应体长度估算。 */
    public static synchronized void recordResp(Context ctx, String url, int code, Object data) {
        String u = (url != null && url.startsWith("http")) ? url : lastUrl;
        if (u == null || u.length() == 0) u = "-";
        int bytes = 0;
        if (data != null) {
            try {
                bytes = String.valueOf(data).getBytes("UTF-8").length;
            } catch (Throwable ignored) {
            }
        }
        record(ctx, u, code, 0L, bytes);
    }

    public static synchronized void record(Context ctx, String url, int code) {
        record(ctx, url, code, 0L, 0);
    }

    public static synchronized void record(Context ctx, String url, int code, long ms, int bytes) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONArray arr = new JSONArray(sp.getString(K_LOGS, "[]"));
            JSONObject e = new JSONObject();
            e.put("t", System.currentTimeMillis());
            e.put("url", shortUrl(url));
            e.put("code", code);
            e.put("ms", ms);
            e.put("bytes", bytes);
            JSONArray out = new JSONArray();
            out.put(e);
            for (int i = 0; i < arr.length() && i < MAX_LOGS - 1; i++) {
                out.put(arr.opt(i));
            }
            // 日计数：写 stat_day / stat_day_count / stat_day_ok，跨天就归零重来；
            // 与明细、累计计数在同一次 edit() 里提交，不留半截状态。
            String day = today();
            long dayCount = 1L;
            long dayOk = code == 200 ? 1L : 0L;
            if (day.equals(sp.getString(K_STAT_DAY, ""))) {
                dayCount = sp.getLong(K_STAT_DAY_COUNT, 0L) + 1L;
                dayOk = sp.getLong(K_STAT_DAY_OK, 0L) + (code == 200 ? 1L : 0L);
            }
            sp.edit()
                    .putString(K_LOGS, out.toString())
                    .putLong(K_TOTAL_COUNT, sp.getLong(K_TOTAL_COUNT, 0) + 1)
                    .putLong(K_TOTAL_BYTES, sp.getLong(K_TOTAL_BYTES, 0) + Math.max(0, bytes))
                    .putString(K_STAT_DAY, day)
                    .putLong(K_STAT_DAY_COUNT, dayCount)
                    .putLong(K_STAT_DAY_OK, dayOk)
                    .apply();
        } catch (Throwable ignored) {
        }
    }

    /** 明细：只保留最近 MAX_LOGS(100) 条，用来给设置页「最近请求」列表看。 */
    public static JSONArray logs(Context ctx) {
        SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
        try {
            return new JSONArray(sp.getString(K_LOGS, "[]"));
        } catch (Exception e) {
            return new JSONArray();
        }
    }

    public static long totalCount(Context ctx) {
        return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getLong(K_TOTAL_COUNT, 0);
    }

    public static long totalBytes(Context ctx) {
        return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getLong(K_TOTAL_BYTES, 0);
    }

    /** 今日请求数：读独立计数器，不再去数最多 100 条的明细。 */
    public static int todayCount(Context ctx) {
        return (int) dayStat(ctx, K_STAT_DAY_COUNT);
    }

    /** 今日成功数（code == 200）：同样来自独立计数器。 */
    public static int todayOk(Context ctx) {
        return (int) dayStat(ctx, K_STAT_DAY_OK);
    }

    /** stat_day 是今天才认这份计数，跨天（或从没记过）一律当 0。 */
    private static long dayStat(Context ctx, String key) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            // 读 stat_day：跟今天对不上（跨天/第一次）就当今天还没有计数
            if (!today().equals(sp.getString(K_STAT_DAY, ""))) return 0L;
            return sp.getLong(key, 0L);
        } catch (Throwable t) {
            return 0L;
        }
    }

    private static String today() {
        return new SimpleDateFormat("yyyyMMdd", Locale.US).format(new Date());
    }

    /** 明细口径的成功数：只在这最近 100 条里数，跟今日/累计统计无关。 */
    public static int okCount(Context ctx) {
        JSONArray arr = logs(ctx);
        int n = 0;
        for (int i = 0; i < arr.length(); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o != null && o.optInt("code") == 200) n++;
        }
        return n;
    }

    private static String shortUrl(String url) {
        if (url == null) return "";
        try {
            java.net.URL u = new java.net.URL(url);
            String host = u.getHost();
            String path = u.getPath();
            if (path != null && path.length() > 18) path = path.substring(0, 18) + "…";
            return host + path;
        } catch (Exception e) {
            return url.length() > 40 ? url.substring(0, 40) + "…" : url;
        }
    }

    private RequestLog() {
    }
}

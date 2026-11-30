package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.Locale;

/**
 * 配置下发：手环连上就问一句 config_req，手机直接把当前配置推回去，
 * 不需要用户手动点「同步」。
 */
public final class ConfigSync {

    private static final String PREF = "bandai_cfg";

    public static String buildJson(Context ctx) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONObject payload = new JSONObject();
            payload.put("type", "config_push");
            payload.put("providers", new JSONArray(sp.getString("providers", "[]")));
            payload.put("default", sp.getInt("default", 0));
            payload.put("chips", new JSONArray(sp.getString("chips", "[]")));
            payload.put("systemPrompt", sp.getString("system_prompt", ""));
            return payload.toString();
        } catch (Throwable t) {
            return null;
        }
    }


    /**
     * v2：手环只问一句 hello，回它「够不够用」的最小信息 —— 供应商名、思考档、快捷短语、构建号。
     * 不再下发 baseUrl / key / systemPrompt：那些全部留在手机端。
     *
     * v3：手环把手里的配置版本号 cfg 一起带上来，一致就只回一帧「没变」（不带 chips），
     * 省掉每次握手都整包推短语的 BLE 带宽。老签名等价于 watchCfg=""，即强制带 chips。
     */
    public static void pushHello(final Context ctx) {
        pushHello(ctx, "");
    }

    public static void pushHello(final Context ctx, String watchCfg) {
        final String json = helloAckJson(ctx, watchCfg);
        if (json == null) return;
        PushHelper.pushRaw(ctx, json, new PushHelper.Callback() {
            public void done(boolean ok, String msg) {
                RequestLog.record(ctx, "hello:" + (ok ? "ok" : msg), ok ? 200 : 500);
            }
        });
    }

    /**
     * hello_ack 的完整内容（纯函数：只读 SharedPreferences，不碰链路，JVM 里可直接断言）。
     *
     * 手环带来的 cfg 与本地算出来的一致 → 不带 chips 字段、带 "same":true；
     * 不一致 / 没带 / 为空 → 带 chips 字段（可能为空数组，但 key 一定在）。
     */
    public static String helloAckJson(Context ctx, String watchCfg) {
        try {
            SharedPreferences sp = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE);
            JSONArray arr = new JSONArray(sp.getString("providers", "[]"));
            int def = sp.getInt("default", 0);
            if (def < 0 || def >= arr.length()) def = 0;
            JSONObject p = arr.length() > 0 ? arr.optJSONObject(def) : null;
            String provider = p != null ? p.optString("name", p.optString("model", "")) : "";
            String think = p != null ? p.optString("think", "") : "";
            String chipsRaw = sp.getString("chips", "[]");
            JSONArray chips;
            try {
                chips = new JSONArray(chipsRaw);
            } catch (Throwable bad) {
                // 存坏了就按空数组下发，别让一句 hello 没有回音
                chips = new JSONArray();
            }
            String cfg = cfgOf(chipsRaw, provider, think);

            JSONObject out = new JSONObject();
            out.put("type", "hello_ack");
            out.put("ready", p != null);
            out.put("provider", provider);
            out.put("think", think);
            out.put("build", BuildInfo.TAG);
            out.put("cfg", cfg);
            String mine = watchCfg == null ? "" : watchCfg.trim();
            if (mine.length() > 0 && mine.equals(cfg)) {
                out.put("same", true);
            } else {
                out.put("chips", chips);
            }
            return out.toString();
        } catch (Throwable t) {
            return null;
        }
    }

    /**
     * 配置版本号：FNV-1a 32 位（自己实现，不用 String.hashCode —— 那个负数/实现都不适合当协议值），
     * 输出 8 位小写十六进制。输入串 = chips 原文 + "|" + 默认供应商名 + "|" + think + "|" + BuildInfo.TAG。
     * 输入只来自 SharedPreferences 与常量，不掺时间/随机数，所以进程重启前后算出来一样。
     */
    static String cfgOf(String chipsRaw, String provider, String think) {
        String input = (chipsRaw == null ? "[]" : chipsRaw) + "|"
                + (provider == null ? "" : provider) + "|"
                + (think == null ? "" : think) + "|" + BuildInfo.TAG;
        // Locale.ROOT：某些区域设置会把数字换成别的字符，固定住才叫确定性
        return String.format(Locale.ROOT, "%08x", fnv1a32(input));
    }

    /** FNV-1a 32 位，按 UTF-8 字节求值（中文短语也能被别的语言照着复算）。 */
    static int fnv1a32(String s) {
        int h = 0x811c9dc5;
        if (s == null) return h;
        byte[] bytes;
        try {
            bytes = s.getBytes("UTF-8");
        } catch (Throwable t) {
            bytes = s.getBytes();
        }
        for (int i = 0; i < bytes.length; i++) {
            h ^= (bytes[i] & 0xff);
            h *= 0x01000193;
        }
        return h;
    }

    /** 手环探活（ping）的回音：链路通不通看这一条。 */
    public static void pushPong(Context ctx, String rid) {
        try {
            JSONObject o = new JSONObject();
            o.put("type", "pong");
            o.put("rid", rid == null ? "" : rid);
            o.put("t", System.currentTimeMillis());
            PushHelper.pushRaw(ctx, o.toString(), null);
        } catch (Throwable ignored) {
        }
    }

    /** 异步推给已连接的手环（内部自己开线程）。 */
    public static void push(final Context ctx) {
        final String json = buildJson(ctx);
        if (json == null) return;
        PushHelper.pushConfig(ctx, json, new PushHelper.Callback() {
            public void done(boolean ok, String msg) {
                // 留痕：成功/失败都能在「最近请求」里看到
                RequestLog.record(ctx, "cfg:" + (ok ? "ok" : msg), ok ? 200 : 500);
            }
        });
    }

    private ConfigSync() {
    }
}

package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import org.json.JSONArray;

import java.util.ArrayList;
import java.util.List;

/**
 * 手机端上下文的开关与统计：历史的读写在 ChatProxy（按 session 存最近 10 轮），
 * 这里只管「手机端补历史」开关、会话计数和清空。旧版代理层拼历史的路径已删除。
 */
public final class ContextStore {

    private static final String PREF = "bandai_cfg";
    private static final String K_ON = "ctx_enabled";
    private static final String K_PREFIX = "ctx_";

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

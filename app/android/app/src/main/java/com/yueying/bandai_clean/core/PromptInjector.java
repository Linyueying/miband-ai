package com.yueying.bandai_clean.core;

import android.content.Context;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 系统提示词注入：所有经过手机代理的对话请求，在 messages 前面补一条 system。
 * 手环自己带了 system 消息时不覆盖，避免双份提示词。
 */
public final class PromptInjector {

    private static final String PREF = "bandai_cfg";
    private static final String K_PROMPT = "system_prompt";

    public static String apply(Context ctx, String body) {
        if (ctx == null || body == null) return body;
        String prompt;
        try {
            prompt = ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString(K_PROMPT, "");
        } catch (Throwable t) {
            return body;
        }
        return applyPrompt(prompt, body);
    }

    /** 纯函数版本，便于单独测试。 */
    public static String applyPrompt(String prompt, String body) {
        if (prompt == null || body == null) return body;
        prompt = prompt.trim();
        if (prompt.length() == 0) return body;

        String trimmed = body.trim();
        if (trimmed.length() < 2 || trimmed.charAt(0) != '{') return body;
        try {
            JSONObject o = new JSONObject(trimmed);
            JSONArray msgs = o.optJSONArray("messages");
            if (msgs == null) return body;
            for (int i = 0; i < msgs.length(); i++) {
                JSONObject m = msgs.optJSONObject(i);
                if (m != null && "system".equals(m.optString("role"))) return body;
            }
            JSONArray out = new JSONArray();
            JSONObject sys = new JSONObject();
            sys.put("role", "system");
            sys.put("content", prompt);
            out.put(sys);
            for (int i = 0; i < msgs.length(); i++) out.put(msgs.opt(i));
            o.put("messages", out);
            return o.toString();
        } catch (Throwable t) {
            return body;
        }
    }

    private PromptInjector() {
    }
}

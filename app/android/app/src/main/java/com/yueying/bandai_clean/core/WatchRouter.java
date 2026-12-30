package com.yueying.bandai_clean.core;

import android.content.Context;

import org.json.JSONObject;

/**
 * 手环发来的消息统一入口。
 *
 * 独立版里手环只发「一句提问」，选供应商、拼上下文、发 HTTP、回推结果全部在手机端完成。
 * 这里只做分发，前后台（Activity / 前台服务）共用同一份逻辑。
 *
 * 弱网/断连下同一条提问会被重发多次，幂等靠 rid（见 Jobs / ChatProxy）：
 * 带 rid 的帧不在这一层丢，交给 ChatProxy 决定「重放答案 / 补 ack / 真发起」。
 * 只有旧版手环（不带 rid）才按 4 秒同内容去重。
 */
public final class WatchRouter {

    private static final java.util.HashMap<String, Long> RECENT = new java.util.HashMap<String, Long>();
    private static final long DEDUPE_MS = 4000L;

    private WatchRouter() {
    }

    /** true 表示这条刚刚处理过，应当丢掉（只用于没有 rid 的旧帧，以及 ctx_clear 之类控制帧）。 */
    private static boolean isDuplicate(String key) {
        long now = System.currentTimeMillis();
        synchronized (RECENT) {
            Long prev = RECENT.get(key);
            if (prev != null && now - prev < DEDUPE_MS) return true;
            RECENT.put(key, now);
            if (RECENT.size() > 64) {
                java.util.Iterator<java.util.Map.Entry<String, Long>> it = RECENT.entrySet().iterator();
                while (it.hasNext()) {
                    if (now - it.next().getValue() >= DEDUPE_MS) it.remove();
                }
                if (RECENT.size() > 64) RECENT.clear();
            }
            return false;
        }
    }

    public static void dispatch(Context ctx, String text) {
        if (ctx == null || text == null) return;
        try {
            dispatch(ctx, new JSONObject(text), "");
        } catch (org.json.JSONException ignored) {
        }
    }

    public static void dispatch(Context ctx, JSONObject frame, String node) {
        Context app = ctx.getApplicationContext();
        String type = frame.optString("type", "");
        String rid = frame.optString("rid", "");
        // 每片回执都走这里。不能把它计为一次模型用量，也不为每片重写最近请求日志。
        if ("res_ack".equals(type)) {
            Object next = frame.opt("next");
            if (next instanceof Integer && (int) next > 0 && (int) next <= ReplyFrames.MAX_PARTS
                    && frame.opt("rid") instanceof String && !rid.isEmpty()) {
                Outbox.ack(app, rid, (int) next, node);
            }
            return;
        }
        String session = frame.optString("session", "");
        try {
            if ("chat_req".equals(type)) {
                if (!(frame.opt("text") instanceof String)
                        || (frame.has("rid") && !(frame.opt("rid") instanceof String))) return;
                String user = frame.optString("text", "");
                // 带 rid：完全交给 ChatProxy 做幂等判断（重放 / 补 ack / 新请求）
                if (rid.length() == 0 && isDuplicate(type + "|" + node + "|" + session + "|" + user)) {
                    com.yueying.bandai_clean.XmsLink.note(app, "↺ 忽略重复提问（4 秒内同内容，无 rid）");
                    return;
                }
                ChatProxy.handle(app, frame, node);
            } else if ("hello".equals(type)) {
                // rpk 起来第一件事就是 hello，顺手带上它手里的配置版本号：
                // → {"type":"hello","cfg":"1a2b3c4d"}
                // ← 一致：{"type":"hello_ack","ready":true,…,"cfg":"1a2b3c4d","same":true}（不带 chips）
                // ← 不一致/没带：{"…","cfg":"…","chips":[…]}
                // key / baseUrl / systemPrompt 全部留在手机端，不下发。
                ConfigSync.pushHello(app, frame.optString("cfg", ""), node);
            } else if ("ctx_clear".equals(type)) {
                if (isDuplicate("clear|" + session)) return;
                ContextStore.clearSession(app, session);
                ChatProxy.clearSession(app, session);
                // 清完会话顺手回一次 hello_ack，手环那边据此刷新会话状态
                ConfigSync.pushHello(app, "", node);
            } else if ("ping".equals(type)) {
                // 手环主动探活：回一条 pong 就够，别打扰业务
                ConfigSync.pushPong(app, rid, node);
            }
        } finally {
            RequestLog.record(app, "watch:" + (type.isEmpty() ? "msg" : type), 200);
        }
    }
}

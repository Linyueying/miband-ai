package com.yueying.bandai_clean.core;

import org.json.JSONException;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;

/** 单帧直接传 chat_res。分片传输的是原始 JSON，接收端拼完后只需解析一次。 */
final class ReplyFrames {
    static final int MAX_BYTES = 1800;
    static final int MAX_CHARS = 65536;
    static final int MAX_PARTS = 128;

    private ReplyFrames() {}

    static List<String> encode(String rid, String json) throws JSONException {
        if (json.length() <= MAX_CHARS) {
            if (json.length() <= MAX_BYTES) {
                String single = new JSONObject(json).put("delivery", 1).toString();
                if (bytes(single) <= MAX_BYTES) return Collections.singletonList(single);
            }

            // 按最终 UTF-8 字节数留足信封（含最大 i / n 和转义后的 rid），不能按汉字数切。
            int budget = MAX_BYTES - bytes(part(rid, MAX_PARTS - 1, MAX_PARTS, ""));
            List<String> parts = new ArrayList<>();
            int start = 0;
            while (start < json.length() && parts.size() < MAX_PARTS) {
                int end = start;
                int remaining = budget;
                while (end < json.length()) {
                    int cp = json.codePointAt(end);
                    remaining -= escapedBytes(cp);
                    if (remaining < 0) break;
                    end += Character.charCount(cp);
                }
                if (end == start) break;
                parts.add(json.substring(start, end));
                start = end;
            }
            if (start == json.length()) {
                for (int i = 0; i < parts.size(); i++) {
                    String frame = part(rid, i, parts.size(), parts.get(i));
                    if (bytes(frame) > MAX_BYTES) return tooLarge(rid);
                    parts.set(i, frame);
                }
                return parts;
            }
        }
        return tooLarge(rid);
    }

    private static int bytes(String s) {
        return s.getBytes(StandardCharsets.UTF_8).length;
    }

    // Android 和 JVM 的 JSONObject 对斜杠、控制符和分隔符的转义略有不同，取较大值。
    private static int escapedBytes(int cp) {
        if (cp < 32 || (cp >= 0x80 && cp < 0xa0) || (cp >= 0x2000 && cp < 0x2100)) return 6;
        if (cp == '"' || cp == '\\' || cp == '/') return 2;
        if (cp < 0x80) return 1;
        if (cp < 0x800) return 2;
        return cp < 0x10000 ? 3 : 4;
    }

    private static String part(String rid, int i, int n, String data) throws JSONException {
        return new JSONObject().put("type", "res_part").put("rid", rid)
                .put("i", i).put("n", n).put("data", data).toString();
    }

    private static List<String> tooLarge(String rid) throws JSONException {
        String msg = new JSONObject().put("type", "chat_res").put("rid", rid)
                .put("ok", false).put("code", 0).put("delivery", 1)
                .put("msg", "回答过长，请缩小问题范围后重试").toString();
        return Collections.singletonList(msg);
    }
}

package com.yueying.bandai_clean;

import com.yueying.bandai_clean.core.PushHelper;

import org.json.JSONException;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayDeque;
import java.util.Locale;
import java.util.function.Consumer;

/** 仅由主线程操作。每次只给 XMS 提交一帧，超时或断链时把失败通知给上层发件箱。 */
final class XmsSender {
    private static final int MAX_PENDING = 16;
    private static final long DEADLINE_MS = 15000L;
    private static final long ATTEMPT_MS = 4000L;
    private static final long[] BACKOFF = {600L, 1500L};

    private static final class Frame {
        final String node;
        final byte[] bytes;
        final long deadline;
        final PushHelper.Callback callback;
        int retries;

        Frame(String node, String json, long deadline, PushHelper.Callback callback) {
            this.node = node;
            this.bytes = json.getBytes(StandardCharsets.UTF_8);
            this.deadline = deadline;
            this.callback = callback;
        }
    }

    private final XmsDriver driver;
    private final Consumer<String> heal;
    private final ArrayDeque<Frame> queue = new ArrayDeque<>();

    XmsSender(XmsDriver driver, Consumer<String> heal) {
        this.driver = driver;
        this.heal = heal;
    }

    static void complete(PushHelper.Callback callback, boolean ok, String msg) {
        if (callback == null) return;
        try {
            callback.done(ok, msg);
        } catch (RuntimeException ignored) {
            // 调用方报错不能堵住后续消息。
        }
    }

    void enqueue(String node, String json, PushHelper.Callback callback) {
        if (queue.size() >= MAX_PENDING) {
            complete(callback, false, "下行队列已满");
            return;
        }
        queue.addLast(new Frame(node, json, driver.now() + DEADLINE_MS, callback));
        if (queue.size() == 1) send(queue.getFirst());
    }

    /** 停听、切换设备或自愈时作废整批在途消息。旧回调只持有失效的 Frame。 */
    void reset() {
        Frame[] old = queue.toArray(new Frame[0]);
        queue.clear();
        for (Frame frame : old) complete(frame.callback, false, "链路已切换");
    }

    /** 手环已确认且 SDK 仍未回调时，及时释放队头，避免重传已到达的帧甚至触发自愈。 */
    void receipt(String node, JSONObject ack) {
        Frame frame = queue.peekFirst();
        if (frame == null || !frame.node.equals(node)) return;
        Object rid = ack.opt("rid");
        Object next = ack.opt("next");
        if (!(rid instanceof String) || ((String) rid).isEmpty() || !(next instanceof Integer)
                || (int) next < 1) return;
        try {
            JSONObject wire = new JSONObject(new String(frame.bytes, StandardCharsets.UTF_8));
            if (!rid.equals(wire.opt("rid"))) return;
            String type = wire.optString("type");
            boolean part = "res_part".equals(type) && wire.opt("i") instanceof Integer
                    && (int) next == wire.optInt("i") + 1;
            boolean single = "chat_res".equals(type) && wire.optInt("delivery") == 1 && (int) next == 1;
            if (part || single) finish(frame, null, false);
        } catch (JSONException ignored) {
            // 手动发送的诊断帧可能不是 JSON。
        }
    }

    private void send(Frame frame) {
        if (queue.peekFirst() != frame) return;
        long remaining = frame.deadline - driver.now();
        if (remaining <= 0) {
            finish(frame, "下行排队超时", false);
            return;
        }
        driver.call(Math.min(remaining, ATTEMPT_MS), () -> driver.send(frame.node, frame.bytes), (v, error) -> {
            if (queue.peekFirst() != frame) return;
            if (error != null && isTransport(error)) {
                if (frame.retries < BACKOFF.length && driver.now() + BACKOFF[frame.retries] < frame.deadline) {
                    driver.postDelayed(() -> send(frame), BACKOFF[frame.retries++]);
                    return;
                }
                // 剩余排队预算太少也会超时，只有确实用尽传输重试才拆链。
                finish(frame, error, frame.retries == BACKOFF.length);
                return;
            }
            finish(frame, error, false);
        });
    }

    private void finish(Frame frame, String error, boolean repair) {
        queue.removeFirst();
        Frame next = queue.peekFirst();
        complete(frame.callback, error == null, error == null ? "已发送" : "发送失败: " + error);
        if (repair) heal.accept("下行失败: " + error);
        if (next != null) send(next);
    }

    private static boolean isTransport(String msg) {
        String m = msg.toLowerCase(Locale.ROOT);
        return m.contains("1006") || m.contains("connect") || m.contains("not registered")
                || m.contains("timeout") || m.contains("broken pipe") || m.contains("dead object")
                || m.contains("deadobject") || m.contains("remote") || m.contains("bond")
                || m.contains("bluetooth") || m.contains("sdk 返回 null");
    }
}

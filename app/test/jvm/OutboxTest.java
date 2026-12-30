package com.yueying.bandai_clean.core;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.Random;
import java.util.TreeMap;

/** 不连接 SDK。精确控制回调、ACK、重启和时间，无需等待真实退避。 */
public final class OutboxTest {
    private static final String NODE = "band-a";
    private static final String RID = "s1-1";
    private static final String SMALL = reply("你好");
    private static final String LARGE = reply("正文😀\n".repeat(2300));

    private static String reply(String text) {
        return new JSONObject().put("type", "chat_res").put("rid", RID)
                .put("ok", true).put("text", text).toString();
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }

    static final class Fake implements Outbox.Driver {
        long now = 1_000;
        String saved = "[]";
        final List<JSONObject> frames = new ArrayList<>();
        final List<PushHelper.Callback> callbacks = new ArrayList<>();
        final TreeMap<Long, List<Runnable>> timers = new TreeMap<>();
        Outbox queue = new Outbox(this);

        public long now() { return now; }
        public String load() { return saved; }
        public void save(String data) { saved = data; }
        public void schedule(Runnable task, long delay) {
            check(delay > 0, "不能忙循环");
            timers.computeIfAbsent(now + delay, k -> new ArrayList<>()).add(task);
        }
        public void send(String node, String json, PushHelper.Callback callback) {
            check(!Thread.holdsLock(queue), "发送时仍持有队列锁");
            check(NODE.equals(node), "回复串设备");
            frames.add(new JSONObject(json));
            callbacks.add(callback);
        }

        void advance(long ms) {
            long until = now + ms;
            while (!timers.isEmpty() && timers.firstKey() <= until) {
                now = timers.firstKey();
                for (Runnable task : timers.pollFirstEntry().getValue()) task.run();
            }
            now = until;
        }

        void restart() {
            timers.clear();
            queue = new Outbox(this);
            queue.drain();
        }

        void push(String json, boolean reliable) {
            queue.enqueue(RID, json, reliable, NODE);
            queue.drain();
        }
    }

    private static void frames() throws Exception {
        Random rng = new Random(31);
        String[] alphabet = {"A", "茶", "🧑", "\n", "\t", "/", "\\", "\"", "％", "🌞", "\u2028"};
        String rid = "w".repeat(96);
        for (int t = 0; t < 80; t++) {
            StringBuilder body = new StringBuilder();
            int size = t < 5 ? t + 1700 : rng.nextInt(12000);
            for (int i = 0; i < size; i++) body.append(alphabet[rng.nextInt(alphabet.length)]);
            String json = new JSONObject(reply(body.toString())).put("rid", rid).toString();
            List<String> parts = ReplyFrames.encode(rid, json);
            check(parts.size() <= 128, "分片数量越界");
            StringBuilder received = new StringBuilder();
            for (int i = 0; i < parts.size(); i++) {
                byte[] bytes = parts.get(i).getBytes(StandardCharsets.UTF_8);
                check(bytes.length <= 1800, "分片超过 UTF-8 上限");
                JSONObject packet = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
                check(packet.getString("rid").equals(rid), "分片缺失 rid");
                if (parts.size() == 1) {
                    check(packet.getInt("delivery") == 1 && packet.getString("text").contentEquals(body),
                            "短消息未协商确认或内容丢失");
                } else {
                    check(packet.getString("type").equals("res_part") && packet.getInt("i") == i
                            && packet.getInt("n") == parts.size(), "分片编号错误");
                    received.append(packet.getString("data"));
                }
            }
            if (parts.size() > 1) check(received.toString().equals(json), "Unicode 分片往返错误");
        }
        for (String huge : new String[]{reply("x".repeat(65536)), "{\"text\":\"" + "\u2000".repeat(64000) + "\"}"}) {
            List<String> parts = ReplyFrames.encode(RID, huge);
            JSONObject msg = new JSONObject(parts.get(0));
            check(parts.size() == 1 && !msg.getBoolean("ok") && msg.getInt("delivery") == 1
                    && !msg.getString("msg").isEmpty(), "超限没有明确失败提示");
        }
    }

    private static void lostAck() {
        Fake f = new Fake();
        f.push(SMALL, true);
        for (int i = 0; i < 100; i++) f.push(SMALL, true);
        check(f.frames.size() == 1, "重复请求/flush 重入发送");
        f.callbacks.get(0).done(true, "");
        f.queue.receipt(RID, 1, "band-b");
        f.queue.receipt(RID, 2, NODE);
        f.advance(3499);
        check(f.frames.size() == 1 && f.queue.pending() == 1, "成功回调/越界 ACK 提前移除");
        f.advance(1);
        check(f.frames.size() == 2 && f.frames.get(1).similar(f.frames.get(0)), "ACK 丢失未自动补发同一帧");
        f.queue.receipt(RID, 1, NODE);
        f.callbacks.get(1).done(false, "");
        f.advance(120000);
        check(f.queue.pending() == 0 && f.frames.size() == 2, "ACK 早于失败回调导致复活");
        f.push(SMALL, false);
        check(!f.frames.get(2).has("delivery"), "旧手环收到新协议");
        f.push(reply("替代消息"), false);
        f.callbacks.get(2).done(true, "");
        check(f.queue.pending() == 1, "旧回调清除了新消息");
        f.callbacks.get(3).done(true, "");
        check(f.queue.pending() == 0, "旧手环未按 SDK 回调出箱");
    }

    private static void interruptedReply() {
        Fake f = new Fake();
        f.push(LARGE, true);
        int n = f.frames.get(0).getInt("n");
        check(n > 10, "测试数据不足");
        f.queue.receipt(RID, 1, NODE);
        f.callbacks.get(0).done(false, "");
        f.queue.receipt(RID, 1, NODE);
        f.queue.receipt(RID, 3, NODE);
        f.push(LARGE, true);
        check(f.frames.size() == 2 && f.frames.get(1).getInt("i") == 1, "乱序 ACK 或重放破坏进度");
        for (int i = 1; i < 10; i++) {
            f.callbacks.get(i).done(true, "");
            f.queue.receipt(RID, i + 1, NODE);
        }
        f.restart();
        check(f.frames.size() == 12 && f.frames.get(11).getInt("i") == 8, "重启未恢复分片检查点");
        for (int i = 8; i < n; i++) {
            check(f.frames.get(i + 3).getInt("i") == i, "未逐片发送");
            f.callbacks.get(i + 3).done(true, "");
            f.queue.receipt(RID, i + 1, NODE);
        }
        f.restart();
        check(f.queue.pending() == 0 && f.frames.size() == n + 3, "最终 ACK 未落盘");
    }

    private static void independentTimers() {
        Fake f = new Fake();
        f.push(SMALL, true);
        f.callbacks.get(0).done(true, "");
        f.advance(1000);
        f.queue.enqueue("other", SMALL.replace(RID, "other"), true, NODE);
        f.queue.drain();
        f.callbacks.get(1).done(true, "");
        f.advance(2500);
        check(f.frames.size() == 3 && RID.equals(f.frames.get(2).getString("rid")), "首个超时未独立补发");
        f.advance(1000);
        check(f.frames.size() == 4 && "other".equals(f.frames.get(3).getString("rid")), "一个在途请求阻塞另一个请求");
        f.queue.receipt("other", 1, NODE);
        f.callbacks.get(2).done(false, "");
        f.advance(7000);
        check(f.frames.size() == 5 && f.queue.pending() == 1, "其他请求的回执污染重试计时");
    }

    private static void boundedRetries() {
        Fake f = new Fake();
        f.saved = new JSONArray().put(new JSONObject().put("rid", RID).put("json", SMALL)
                .put("at", f.now)).toString();
        f.restart();
        check(f.frames.isEmpty(), "未绑定设备的旧消息不能投给任意手环");
        f.push(SMALL, true);
        for (int i = 0; i < 8; i++) {
            check(f.frames.size() == i + 1, "没有准时重试");
            f.callbacks.get(i).done(false, "");
            f.callbacks.get(i).done(true, "");
            f.advance(Math.min(3500L << i, 30000));
        }
        check(f.queue.pending() == 0 && f.frames.size() == 8, "异常链路未停止重试");
        f.push(SMALL, true);
        f.callbacks.get(8).done(false, "");
        f.advance(3500);
        f.callbacks.get(9).done(false, "");
        f.push(SMALL, true);
        f.advance(3500);
        check(f.frames.size() == 11, "重发提问没有加速恢复");
        f.now += 4 * 60 * 60 * 1000;
        f.restart();
        check(f.queue.pending() == 0 && f.frames.size() == 11, "过期回包重启后复活");
        for (int i = 0; i < 20; i++) f.queue.enqueue("other-" + i, SMALL, false, NODE);
        check(f.queue.pending() == 8 && new JSONArray(f.saved).length() == 8, "发件箱超量");
    }

    public static void main(String[] args) throws Exception {
        frames();
        lostAck();
        interruptedReply();
        independentTimers();
        boundedRetries();
        System.out.println("OK: Unicode 分片、停等确认、丢包补发、旧回调隔离、重启与重试上限");
    }
}

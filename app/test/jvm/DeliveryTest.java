package com.yueying.bandai_clean.core;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStreamReader;
import java.io.PrintWriter;
import java.util.Random;

import static java.nio.charset.StandardCharsets.UTF_8;

/** 用真实 Java 发件箱和 JS 接收器模拟丢帧。时钟为虚拟时间，SDK 每次都报告成功。 */
public final class DeliveryTest {
    private static final Random random = new Random(20260917);
    private static int lostData, lostAck, duplicate, recovered, frames;

    public static void main(String[] args) throws Exception {
        Process watch = new ProcessBuilder("node", args[0]).redirectError(ProcessBuilder.Redirect.INHERIT).start();
        try (PrintWriter send = new PrintWriter(watch.getOutputStream(), true, UTF_8);
             BufferedReader read = new BufferedReader(new InputStreamReader(watch.getInputStream(), UTF_8))) {
            for (int i = 0; i < 1000; i++) exchange(i, send, read);
        } finally {
            watch.destroy();
        }
        if (lostData == 0 || lostAck == 0 || duplicate == 0) throw new AssertionError("未注入故障");
        System.out.printf("跨端模拟 1000 条全部按原文交付一次，%d 条发生补发，%d 帧，丢下行 %d，丢回执 %d，重复 %d%n",
                recovered, frames, lostData, lostAck, duplicate);
    }

    private static void exchange(int i, PrintWriter send, BufferedReader read) throws Exception {
        OutboxTest.Fake f = new OutboxTest.Fake();
        send.println(f.now + "\tstart");
        JSONObject request = new JSONObject(read.readLine());
        if (request.getInt("delivery") != 1) throw new AssertionError("手环未声明收件确认能力");
        String rid = request.getString("rid");
        String text = "你好🎧 80% \"JSON\" / 换行\n".repeat(i % 2 == 0 ? 1 : 100 + i % 300) + i;
        String json = new JSONObject().put("type", "chat_res").put("rid", rid)
                .put("text", text).put("ok", true).toString();
        f.queue.enqueue(rid, json, true, "band-a");
        f.queue.drain();
        int displayed = 0;
        int index = 0;
        while (f.queue.pending() > 0) {
            if (f.now > 180000 || f.timers.isEmpty() && index == f.frames.size()) {
                throw new AssertionError("超时或停滞 " + rid);
            }
            if (index == f.frames.size()) {
                f.advance(f.timers.firstKey() - f.now);
                continue;
            }
            String frame = f.frames.get(index).toString();
            f.callbacks.get(index++).done(true, "");
            frames++;
            f.advance(100);
            if (random.nextInt(10) == 0) {
                lostData++;
                continue;
            }
            int copies = random.nextInt(20) == 0 ? 2 : 1;
            if (copies == 2) duplicate++;
            for (int c = 0; c < copies; c++) {
                send.println(f.now + "\t" + frame);
                JSONObject answer = new JSONObject(read.readLine());
                JSONObject receipt = answer.getJSONObject("receipt");
                if (!rid.equals(receipt.getString("rid"))) throw new AssertionError("回执不匹配 " + rid);
                if (answer.has("displayed")) {
                    if (!text.equals(answer.getString("displayed"))) throw new AssertionError("跨端还原错误 " + rid);
                    displayed++;
                }
                if (random.nextInt(10) == 0) lostAck++;
                else f.queue.receipt(rid, receipt.getInt("next"), "band-a");
            }
        }
        if (displayed != 1) throw new AssertionError("交付次数错误 " + rid + " " + displayed);
        if (index > f.frames.get(0).optInt("n", 1)) recovered++;
    }
}

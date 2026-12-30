package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;

import com.yueying.bandai_clean.XmsLink;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Collections;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.concurrent.Executors;
import java.util.concurrent.ScheduledExecutorService;
import java.util.concurrent.TimeUnit;

/**
 * 下行发件箱。旧手环以 SDK 返回成功为准，支持 delivery 的手环须逐帧确认。
 * 每个 rid 独立停等，不在持锁时调用 SDK。ACK 可先于 SDK 回调，旧回调不能影响新帧。
 */
public final class Outbox {
    private static final int MAX = 8;
    private static final int MAX_ATTEMPTS = 8;   // 每片独立计数
    private static final long TTL = 3 * 60 * 60 * 1000L;
    private static final long ACK_MS = 3500;
    private static final long MAX_DELAY = 30000;

    private static Outbox instance;

    private static synchronized Outbox get(Context ctx) {
        if (instance == null) {
            Context app = ctx.getApplicationContext();
            instance = new Outbox(new AndroidDriver(app != null ? app : ctx));
        }
        return instance;
    }

    public static void put(Context ctx, String rid, String json) {
        put(ctx, rid, json, false, "");
    }

    public static void put(Context ctx, String rid, String json, boolean reliable, String node) {
        if (ctx != null) get(ctx).enqueue(rid, json, reliable, node);
    }

    public static void flush(Context ctx) {
        if (ctx != null) get(ctx).drain();
    }

    public static void ack(Context ctx, String rid, int next, String node) {
        if (ctx != null) get(ctx).receipt(rid, next, node);
    }

    public static void remove(Context ctx, String rid) {
        if (ctx != null) get(ctx).drop(rid);
    }

    public static int size(Context ctx) {
        return ctx == null ? 0 : get(ctx).pending();
    }

    interface Driver {
        long now();
        String load();
        void save(String json);
        void send(String node, String json, PushHelper.Callback callback);
        void schedule(Runnable task, long delayMs);
    }

    private static final class AndroidDriver implements Driver {
        private final Context app;
        private final ScheduledExecutorService timer = Executors.newSingleThreadScheduledExecutor(r -> {
            Thread thread = new Thread(r, "BandAI-Outbox");
            thread.setDaemon(true);
            return thread;
        });

        AndroidDriver(Context app) { this.app = app; }

        private SharedPreferences prefs() {
            return app.getSharedPreferences("bandai_jobs", Context.MODE_PRIVATE);
        }

        public long now() { return System.currentTimeMillis(); }
        public String load() { return prefs().getString("outbox", "[]"); }
        public void save(String json) { prefs().edit().putString("outbox", json).apply(); }
        public void send(String node, String json, PushHelper.Callback cb) {
            XmsLink.sendTo(app, node, json, cb);
        }
        public void schedule(Runnable task, long delayMs) {
            timer.schedule(task, delayMs, TimeUnit.MILLISECONDS);
        }
    }

    private static final class Entry {
        final String rid, json, node;
        final boolean reliable;
        final long at;
        final List<String> frames;
        int index, attempts;
        long due;
        PushHelper.Callback flight;

        Entry(String rid, String json, boolean reliable, String node, long at) throws JSONException {
            this.rid = rid;
            this.node = node;
            this.reliable = reliable;
            this.at = at;
            frames = reliable ? ReplyFrames.encode(rid, json) : Collections.singletonList(json);
            // 超长消息已降级为明确的失败提示，不把原文塞入发件箱。
            this.json = reliable && json.length() > ReplyFrames.MAX_CHARS ? frames.get(0) : json;
        }

        JSONObject record() throws JSONException {
            return new JSONObject().put("rid", rid).put("json", json).put("node", node)
                    .put("reliable", reliable).put("at", at).put("index", index)
                    .put("n", attempts).put("due", due);
        }
    }

    private final Driver driver;
    private final LinkedHashMap<String, Entry> entries = new LinkedHashMap<>();
    private long wakeAt = Long.MAX_VALUE;

    Outbox(Driver driver) {
        this.driver = driver;
        JSONArray arr;
        try {
            arr = new JSONArray(driver.load());
        } catch (Exception badStore) {
            return;
        }
        long now = driver.now();
        for (int i = Math.max(0, arr.length() - MAX); i < arr.length(); i++) {
            JSONObject o = arr.optJSONObject(i);
            if (o == null) continue;
            String rid = o.optString("rid", "");
            String json = o.optString("json", "");
            long at = o.optLong("at", 0);
            // 老版本积压包无法确认归属设备，不能向当前连接的任意手环推送。
            String node = o.optString("node", "");
            if (node.isEmpty() || rid.isEmpty() || json.isEmpty() || now - at > TTL) continue;
            try {
                Entry e = new Entry(rid, json, o.optBoolean("reliable", false), node, at);
                e.index = o.optInt("index", 0);
                if (e.index < 0 || e.index >= e.frames.size()) continue;
                e.attempts = Math.max(0, o.optInt("n", 0));
                e.due = Math.min(now + MAX_DELAY, o.optLong("due", 0));
                entries.put(rid, e);
            } catch (JSONException malformed) {
                // 一条坏记录不能阻断其余消息恢复。
            }
        }
        if (entries.size() != arr.length()) save();
    }

    synchronized int pending() { return entries.size(); }

    private synchronized void drop(String rid) {
        if (entries.remove(rid) != null) save();
    }

    synchronized void enqueue(String rid, String json, boolean reliable, String node) {
        if (rid == null || rid.isEmpty() || json == null || json.isEmpty()) return;
        if (node == null) node = "";
        long now = driver.now();
        Entry old = entries.get(rid);
        if (old != null && now - old.at <= TTL && old.node.equals(node) && old.reliable == reliable
                && (old.json.equals(json) || (reliable && json.length() > ReplyFrames.MAX_CHARS))) {
            // 重发请求意味着手环刚恢复。可以提前结束长退避，但保留 ACK 等待窗口。
            old.due = Math.min(old.due, now + ACK_MS);
            return;
        }
        try {
            Entry e = new Entry(rid, json, reliable, node, now);
            entries.remove(rid);
            entries.put(rid, e);
            if (entries.size() > MAX) entries.remove(entries.keySet().iterator().next());
            save();
        } catch (JSONException malformed) {
            // chat_res 由手机生成。无效 JSON 不进入重试循环。
        }
    }

    void receipt(String rid, int next, String node) {
        synchronized (this) {
            Entry e = entries.get(rid);
            if (e == null || !e.reliable || !e.node.equals(node) || e.attempts == 0
                    || next != e.index + 1) return;
            if (next == e.frames.size()) {
                drop(rid);
                return;
            }
            e.flight = null;
            e.index = next;
            e.attempts = 0;
            e.due = 0;
            // 避免每次 ACK 都序列化整箱。重启后从上个检查点补发，重复片由手环补回执。
            if (next % 8 == 0) save();
        }
        drain();
    }

    void drain() {
        List<Runnable> sends = new ArrayList<>();
        synchronized (this) {
            long now = driver.now();
            boolean changed = false;
            Iterator<Entry> it = entries.values().iterator();
            while (it.hasNext()) {
                Entry e = it.next();
                if (now - e.at > TTL) {
                    it.remove();
                    changed = true;
                    continue;
                }
                if (e.flight != null) continue;
                if (e.due > now && e.due <= now + MAX_DELAY) {
                    arm(e.due, now);
                    continue;
                }
                // 最后一次也给足 ACK 等待时间。
                if (e.attempts >= MAX_ATTEMPTS) {
                    it.remove();
                    changed = true;
                    continue;
                }
                String frame = e.frames.get(e.index);
                PushHelper.Callback cb = new PushHelper.Callback() {
                    public void done(boolean ok, String ignored) { complete(e, this, ok); }
                };
                e.flight = cb;
                e.attempts++;
                sends.add(() -> {
                    try {
                        driver.send(e.node, frame, cb);
                    } catch (RuntimeException | LinkageError failure) {
                        cb.done(false, "");
                    }
                });
            }
            if (changed) save();
        }
        for (Runnable send : sends) send.run();
    }

    private synchronized void complete(Entry e, PushHelper.Callback cb, boolean ok) {
        if (entries.get(e.rid) != e || e.flight != cb) return;
        e.flight = null;
        if (ok && !e.reliable) {
            drop(e.rid);
            return;
        }
        long now = driver.now();
        long delay = Math.min(MAX_DELAY, ACK_MS << (e.attempts - 1));
        e.due = now + delay;
        // 第一次成功发送不重复写盘，失败或多次丢失回执时持久化重试进度。
        if (!ok || e.attempts > 1) save();
        arm(e.due, now);
    }

    /** 同一时刻的多个重试共享一个唤醒。旧定时器只检查时间，不携带回包或发送权限。 */
    private void arm(long due, long now) {
        if (wakeAt <= due) return;
        wakeAt = due;
        driver.schedule(() -> {
            synchronized (Outbox.this) {
                if (wakeAt != due) return;
                wakeAt = Long.MAX_VALUE;
            }
            drain();
        }, due - now);
    }

    private void save() {
        JSONArray arr = new JSONArray();
        try {
            for (Entry e : entries.values()) arr.put(e.record());
            driver.save(arr.toString());
        } catch (Exception failure) {
            // 存储不可用时仍保留进程内重试能力。
        }
    }
}

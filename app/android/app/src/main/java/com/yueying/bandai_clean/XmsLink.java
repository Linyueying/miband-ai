package com.yueying.bandai_clean;

import android.content.Context;

import com.xiaomi.xms.wearable.node.Node;
import com.yueying.bandai_clean.core.Outbox;
import com.yueying.bandai_clean.core.PushHelper;
import com.yueying.bandai_clean.core.WatchRouter;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.Map;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

/**
 * 直连小米穿戴 SDK（XMS）的薄封装。
 *
 * 进程级单例：界面（Activity）和前台服务共用同一条 SDK 链路，
 * 否则重复 addListener 会抛 IllegalStateException（探针里踩过）。
 *
 * 启动顺序是固定的三步：getConnectedNodes → requestPermission → addListener，
 * 任何一步拿到设备后都会自动往下走，不需要用户点按钮。
 */
public final class XmsLink {

    public interface Sink {
        /** 状态变化（设备、监听、错误都会触发）。 */
        void onState(JSONObject state);

        /** 一行诊断日志，界面上只保留最近几条。 */
        void onLog(String line);
    }

    private static final String PREF = "bandai_cfg";
    private static final String K_AUTO_LISTEN = "auto_listen";

    private static XmsLink instance;

    public static synchronized XmsLink get(Context ctx) {
        if (instance == null) {
            Context app = ctx.getApplicationContext();
            instance = new XmsLink(app, new XmsDriver(app));
        }
        return instance;
    }

    private final Context app;
    private final XmsDriver driver;
    private final XmsSender sender;
    private final List<Node> nodes = Collections.synchronizedList(new ArrayList<Node>());
    private final List<Sink> sinks = new CopyOnWriteArrayList<>();

    private String nodeId;
    private String nodeName;
    private String lastError = "";
    private String lastMessage = "";
    private int lastMessageAt;
    private boolean listening;
    private boolean refreshing;
    private boolean permissionGranted;
    private boolean requestingPermission;
    private boolean permissionDenied;
    private int permissionRound;
    /** HTTP 工作线程提交下行时也读取此代号，切换链路后不再接收旧队列任务。 */
    private volatile long channel;

    /** 从开始注册到取消完成始终只有一个所有者。旧监听的 binder 回调不能穿透新注册。 */
    private static final class Registration {
        final String id;
        boolean starting = true;
        boolean closed;
        boolean refreshAfterStop;
        boolean retryOnTick;
        long registeredAt;
        boolean removing;
        boolean removalTimedOut;
        long retryRemoveAt;
        Registration(String id) { this.id = id; }
    }
    private Registration registration;
    // SDK 注销按 nodeId 生效。未知状态的旧注销仍可能生效，禁止同设备重复注册。
    private final Map<String, Registration> pendingRemovals = new HashMap<>();

    /** 传输层去重：同一份字节在 1.2s 内重复到达，只处理第一次。 */
    private String lastFrame = "";
    private long lastFrameAt = 0L;

    // ---------- 链路健康（弱网 / 断连自愈） ----------

    /** 最近一次收到手环消息的时间：Outbox 补发、探活都以它为准。 */
    private long lastInboundAt = 0L;
    private long lastProbeAt = 0L;
    private long lastRefreshAt = 0L;
    private long lastHealAt = 0L;
    private boolean waitingPong;
    private int probeMiss;
    private int healCount;
    private int inboundCount;
    private boolean launchPending;

    XmsLink(Context app, XmsDriver driver) {
        this.app = app;
        this.driver = driver;
        this.sender = new XmsSender(driver, this::selfHeal);
    }

    // ---------- 观察者 ----------

    public void addSink(Sink s) {
        if (s == null) return;
        sinks.add(s);
        // 新界面挂上来时先给它一份当前状态
        try {
            s.onState(state());
        } catch (Throwable ignored) {
        }
        publish();
    }

    public void removeSink(Sink s) {
        sinks.remove(s);
    }

    public boolean hasSink() {
        return !sinks.isEmpty();
    }

    public boolean isListening() {
        return listening;
    }

    private void log(String line) {
        if (sinks.isEmpty()) return;
        driver.post(new Runnable() {
            public void run() {
                for (Sink s : sinks) {
                    try {
                        s.onLog(line);
                    } catch (Throwable ignored) {
                    }
                }
            }
        });
    }

    private void publish() {
        if (sinks.isEmpty()) return;
        final JSONObject st = state();
        driver.post(new Runnable() {
            public void run() {
                for (Sink s : sinks) {
                    try {
                        s.onState(st);
                    } catch (Throwable ignored) {
                    }
                }
            }
        });
    }

    public JSONObject state() {
        JSONObject o = new JSONObject();
        try {
            o.put("package", app.getPackageName());
            o.put("nodeId", nodeId == null ? "" : nodeId);
            o.put("nodeName", nodeName == null ? "" : nodeName);
            o.put("nodeCount", nodes.size());
            JSONArray arr = new JSONArray();
            synchronized (nodes) {
                for (Node n : nodes) {
                    JSONObject e = new JSONObject();
                    e.put("id", n.id);
                    e.put("name", n.name);
                    arr.put(e);
                }
            }
            o.put("nodes", arr);
            o.put("listening", listening);
            o.put("permission", permissionGranted);
            o.put("miHealth", installed("com.mi.health"));
            o.put("wearableSdk", installed("com.xiaomi.wearable"));
            o.put("lastError", lastError);
            o.put("lastMessage", lastMessage);
            o.put("lastMessageAt", lastMessageAt);
            o.put("autoListen", autoListen());
            long now = driver.now();
            o.put("inboundCount", inboundCount);
            o.put("heals", healCount);
            o.put("probeMiss", probeMiss);
            o.put("lastInboundAgo", lastInboundAt == 0 ? -1 : (int) ((now - lastInboundAt) / 1000L));
            o.put("outbox", Outbox.size(app));
        } catch (Throwable ignored) {
        }
        return o;
    }

    // ---------- 偏好 ----------

    public boolean autoListen() {
        return app.getSharedPreferences(PREF, Context.MODE_PRIVATE)
                .getBoolean(K_AUTO_LISTEN, true);
    }

    public void setAutoListen(boolean on) {
        app.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit()
                .putBoolean(K_AUTO_LISTEN, on).apply();
        if (on) {
            permissionDenied = false;
            requestLaunch();
            ensureStarted();
        } else {
            stopListen();
        }
        publish();
    }

    // ---------- SDK 入口（界面和服务均在主线程调用） ----------

    public void ensureStarted() {
        if (!autoListen() || registration != null) return;
        if (nodeId == null) {
            refresh();
        } else if (waitForRemoval()) {
            return;
        } else if (!permissionGranted) {
            if (!permissionDenied) requestPermission();
        } else {
            startListen(launchPending);
        }
    }

    /** 已经在监听时不要留下拉起标记，以免下一次后台自愈意外打开手环应用。 */
    public void requestLaunch() {
        if (!listening && autoListen()) launchPending = true;
    }

    public void refresh() {
        if (refreshing) return;
        refreshing = true;
        lastRefreshAt = driver.now();
        log("→ getConnectedNodes()");
        driver.call(5000, driver::nodes, (list, error) -> {
            refreshing = false;
            if (error != null) {
                fail("getConnectedNodes 失败: " + error);
                return;
            }
            Node selected = null;
            synchronized (nodes) {
                nodes.clear();
                if (list != null) {
                    for (Node node : list) {
                        if (node == null || node.id == null || node.id.isEmpty()) continue;
                        nodes.add(node);
                        // SDK 返回顺序不稳定，原设备仍在线时不要切到另一台设备。
                        if (selected == null || node.id.equals(nodeId)) selected = node;
                    }
                }
            }
            String next = selected == null ? null : selected.id;
            if (!java.util.Objects.equals(next, nodeId)) {
                closeRegistration(false);
                nodeId = next;
                permissionGranted = false;
                permissionDenied = false;
                lastInboundAt = lastProbeAt = lastHealAt = 0;
            }
            nodeName = selected == null ? null : selected.name;
            lastError = pendingRemovals.containsKey(nodeId) ? "等待旧监听注销确认" : "";
            log(selected == null ? "✗ 没有已连接设备（先在小米运动健康里连上手环）"
                    : "✓ 设备 " + nodes.size() + " 台，nodeId=" + nodeId + " name=" + nodeName);
            publish();
            if (nodeId != null) ensureStarted();
        });
    }

    public void requestPermission() {
        if (nodeId == null) {
            fail("先拿到设备再申请权限");
            return;
        }
        if (permissionGranted || requestingPermission) return;
        requestingPermission = true;
        final int round = ++permissionRound;
        final String id = nodeId;
        driver.call(45000, () -> driver.requestPermission(id), (granted, error) -> {
            if (round != permissionRound) return;
            requestingPermission = false;
            if (error != null) {
                fail("requestPermission 失败: " + error);
                return;
            }
            permissionGranted = granted != null && granted.length > 0;
            permissionDenied = !permissionGranted;
            if (!permissionGranted) {
                fail("手环权限未授予，请在设备上确认后重试");
                return;
            }
            lastError = "";
            log("✓ 权限结果: " + granted.length + " 项");
            publish();
            ensureStarted();
        });
    }

    public void launchWatchApp() {
        if (nodeId == null) {
            fail("还没有设备");
            return;
        }
        long generation = channel;
        String id = nodeId;
        driver.call(8000, () -> driver.launch(id), (v, error) -> {
            if (channel != generation) return;
            if (error != null) {
                fail("launchWearApp 失败: " + error);
                return;
            }
            lastError = "";
            log("✓ 手表端已启动");
            publish();
        });
    }

    public void startListen() {
        startListen(true);
    }

    public void startListen(boolean launch) {
        if (!autoListen() || registration != null) return;
        if (nodeId == null) {
            fail("还没有设备");
            return;
        }
        if (waitForRemoval()) return;
        launchPending = launch;
        Registration owner = new Registration(nodeId);
        registration = owner;
        log("→ addListener(" + owner.id + ")");
        driver.call(8000, () -> driver.listen(owner.id, (from, data) -> {
            String text = data == null ? "" : new String(data, StandardCharsets.UTF_8);
            int bytes = data == null ? 0 : data.length;
            // SDK 的第一个参数未承诺是 nodeId，设备归属以注册时绑定的节点和注册实例为准。
            driver.post(() -> inbound(owner, text, bytes));
        }), (v, error) -> {
            if (registration != owner) return;
            owner.starting = false;
            owner.registeredAt = driver.now();
            if (owner.closed) {
                remove(owner);
                return;
            }
            if (error != null) {
                // SDK 的重复注册错误不能证明旧回调还有效，先清理再注册。
                if (error.contains("you have registered") || error.contains("timeout")) {
                    selfHeal("注册状态不确定: " + error);
                    if (!owner.closed) {
                        // 自愈冷却期内仍要清掉坏注册，但不要每隔 300ms 再次拆装。
                        owner.retryOnTick = true;
                        closeRegistration(false);
                    }
                } else {
                    registration = null;
                    closeRegistration(false);
                }
                fail("addListener 失败: " + error);
                return;
            }
            listening = true;
            lastError = "";
            log("✓ 已注册消息监听");
            publish();
            if (launchPending) {
                launchPending = false;
                launchWatchApp();
            }
            Outbox.flush(app);
        });
    }

    private void inbound(Registration owner, String text, int bytes) {
        if (owner != registration || owner.closed || text.isEmpty()) return;
        JSONObject frame;
        try {
            frame = new JSONObject(text);
        } catch (Exception invalid) {
            log("忽略格式无效的手环消息");
            return;
        }
        String type = frame.optString("type", "");
        if (type.isEmpty()) return;
        long now = driver.now();
        lastInboundAt = now;
        inboundCount++;
        // 任何有效业务流量都证明上行仍然活跃，避免 pong 单帧丢失触发拆链。
        waitingPong = false;
        probeMiss = 0;
        if ("pong".equals(type)) return;
        boolean receipt = "res_ack".equals(type);
        if (!receipt) {
            if (text.equals(lastFrame) && now - lastFrameAt < 1200) return;
            lastFrame = text;
            lastFrameAt = now;
            lastMessage = text;
            lastMessageAt = (int) (System.currentTimeMillis() / 1000L);
            log("← 收到 " + bytes + " 字节");
        }
        try {
            WatchRouter.dispatch(app, frame, owner.id);
        } catch (Throwable t) {
            log("处理消息失败: " + t);
        }
        if (receipt) {
            sender.receipt(owner.id, frame);
            return;
        }
        Outbox.flush(app);
        publish();
    }

    public void stopListen() {
        launchPending = false;
        closeRegistration(false);
        publish();
    }

    private void closeRegistration(boolean refreshAfterStop) {
        channel++;
        permissionRound++;
        requestingPermission = false;
        listening = false;
        waitingPong = false;
        probeMiss = 0;
        lastFrame = "";
        sender.reset();
        Registration owner = registration;
        if (owner == null || owner.closed) return;
        owner.closed = true;
        owner.refreshAfterStop = refreshAfterStop;
        // 在途注册先等它结算再移除，防止 remove 在 add 前完成。
        if (!owner.starting) remove(owner);
    }

    private boolean waitForRemoval() {
        Registration old = pendingRemovals.get(nodeId);
        if (old == null) return false;
        if (!old.removing && driver.now() >= old.retryRemoveAt) remove(old);
        return true;
    }

    private void resumeAfterRemoval(Registration owner, boolean refreshFirst) {
        if (!autoListen() || registration != null || (owner.retryOnTick && !launchPending)) return;
        if (refreshFirst) refresh();
        else ensureStarted();
    }

    private void remove(Registration owner) {
        if (owner.removing) return;
        pendingRemovals.put(owner.id, owner);
        owner.removing = true;
        owner.removalTimedOut = false;
        // XMS 在成功回调之后才写入注册标记，保留原有的 300ms 保护窗口。
        long delay = Math.max(0L, 300L - (driver.now() - owner.registeredAt));
        driver.postDelayed(() -> driver.callUntilSettled(3000, () -> driver.remove(owner.id), () -> {
            owner.removalTimedOut = true;
            // 其他设备可以继续接管，原设备仍等待真正注销的回调。
            if (registration == owner) registration = null;
            if (owner.id.equals(nodeId)) fail("旧监听注销尚未确认，等待 SDK 恢复");
            resumeAfterRemoval(owner, owner.refreshAfterStop);
        }, (v, error) -> {
            if (pendingRemovals.get(owner.id) != owner) return;
            owner.removing = false;
            if (registration == owner) registration = null;
            boolean confirmed = error == null || error.contains("you have not registered");
            if (confirmed) {
                pendingRemovals.remove(owner.id);
                if (owner.id.equals(nodeId)) lastError = "";
                log("已取消监听");
                publish();
            } else {
                // 明确失败才能重试；不把失败当成已注销，不对在途操作重复发起注销。
                owner.retryRemoveAt = driver.now() + 5000;
                if (owner.id.equals(nodeId)) fail("旧监听注销未确认: " + error);
            }
            resumeAfterRemoval(owner, owner.refreshAfterStop && !owner.removalTimedOut);
        }), delay);
    }

    // ---------- 下行：手机 → 手环 ----------

    public static void note(Context ctx, String line) {
        if (ctx != null && line != null) get(ctx).log(line);
    }

    /** 手动配置推送可以独立于监听使用。 */
    public static void send(Context ctx, String json, PushHelper.Callback cb) {
        submit(ctx, null, json, cb, false);
    }

    /** 自动回包只发送到收到提问的手环。旧版无节点记录时仍允许当前监听设备。 */
    public static void sendTo(Context ctx, String node, String json, PushHelper.Callback cb) {
        submit(ctx, node, json, cb, true);
    }

    private static void submit(Context ctx, String node, String json, PushHelper.Callback cb, boolean automatic) {
        if (ctx == null || json == null || json.isEmpty()) {
            XmsSender.complete(cb, false, "发送参数无效");
            return;
        }
        XmsLink link = get(ctx);
        link.enqueue(node, json, cb, automatic);
    }

    void enqueue(String node, String json, PushHelper.Callback cb, boolean automatic) {
        long generation = channel;
        driver.post(() -> {
            if (generation != channel || (automatic && (!autoListen() || registration == null || registration.closed))) {
                XmsSender.complete(cb, false, "监听已停止或正在重连");
            } else if (nodeId == null) {
                XmsSender.complete(cb, false, "还没有连上手环");
                if (autoListen()) refresh();
            } else if (node != null && !node.isEmpty() && !node.equals(nodeId)) {
                XmsSender.complete(cb, false, "目标手环未连接");
            } else {
                sender.enqueue(nodeId, json, cb);
            }
        });
    }

    /** 前台和后台共用体检，空闲超过十分钟不再主动探活。 */
    public void tick() {
        if (!autoListen()) return;
        long now = driver.now();
        if (nodeId == null) {
            if (now - lastRefreshAt > 15000) refresh();
            return;
        }
        // 长时间无业务时，不依赖手环主动上行才能发现设备切换。
        // 只向手机 SDK 查询已连接设备，不唤醒手环应用。
        if ((listening || registration == null) && now - lastRefreshAt >= 120000
                && (lastInboundAt == 0 || now - lastInboundAt >= 120000)) {
            refresh();
            if (!listening) return;
        }
        if (!listening) {
            ensureStarted();
            return;
        }
        Outbox.flush(app);
        if (lastInboundAt == 0 || now - lastInboundAt >= 600000) return;
        if (waitingPong) {
            if (now - lastProbeAt > 12000) {
                waitingPong = false;
                probeMiss++;
                if (probeMiss >= 2) selfHeal("手环对 ping 没有回应");
            }
            return;
        }
        if (now - lastInboundAt > 180000 && now - lastProbeAt > 45000) {
            lastProbeAt = now;
            waitingPong = true;
            enqueue(nodeId, "{\"type\":\"phone_ping\",\"t\":" + System.currentTimeMillis() + "}", null, true);
        }
    }

    /** 先完整注销，再重新获取设备；避免旧 remove 抹掉刚建立的新注册。 */
    private void selfHeal(String reason) {
        if (!autoListen()) return;
        long now = driver.now();
        if (lastHealAt != 0 && now - lastHealAt < 20000) return;
        lastHealAt = now;
        healCount++;
        launchPending = false;
        log("↻ 链路自愈 #" + healCount + "（" + reason + "）");
        closeRegistration(true);
        publish();
        if (registration == null) refresh();
    }

    public void sendTest() {
        enqueue(nodeId, "{\"type\":\"hello\",\"from\":\"clean\",\"t\":" + System.currentTimeMillis() + "}",
                (ok, msg) -> {
                    if (ok) log("✓ " + msg);
                    else fail(msg);
                }, false);
    }

    private void fail(String msg) {
        lastError = msg;
        log("✗ " + msg);
        publish();
    }

    private boolean installed(String pkg) {
        try {
            app.getPackageManager().getPackageInfo(pkg, 0);
            return true;
        } catch (Throwable t) {
            return false;
        }
    }

}

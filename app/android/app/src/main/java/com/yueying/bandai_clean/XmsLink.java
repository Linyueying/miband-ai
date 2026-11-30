package com.yueying.bandai_clean;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;

import com.xiaomi.xms.wearable.Wearable;
import com.xiaomi.xms.wearable.auth.AuthApi;
import com.xiaomi.xms.wearable.auth.Permission;
import com.xiaomi.xms.wearable.message.MessageApi;
import com.xiaomi.xms.wearable.message.OnMessageReceivedListener;
import com.xiaomi.xms.wearable.node.Node;
import com.xiaomi.xms.wearable.node.NodeApi;
import com.xiaomi.xms.wearable.tasks.OnFailureListener;
import com.xiaomi.xms.wearable.tasks.OnSuccessListener;
import com.xiaomi.xms.wearable.tasks.Task;
import com.yueying.bandai_clean.core.Outbox;
import com.yueying.bandai_clean.core.PushHelper;
import com.yueying.bandai_clean.core.WatchRouter;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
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

    private static final String PATH = "/pages/index";
    private static final String PREF = "bandai_cfg";
    private static final String K_AUTO_LISTEN = "auto_listen";

    private static XmsLink instance;

    public static synchronized XmsLink get(Context ctx) {
        if (instance == null) instance = new XmsLink(ctx.getApplicationContext());
        return instance;
    }

    private final Context app;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final List<Node> nodes = Collections.synchronizedList(new ArrayList<Node>());
    private final List<Sink> sinks = new CopyOnWriteArrayList<>();

    private NodeApi nodeApi;
    private MessageApi messageApi;
    private AuthApi authApi;

    private String nodeId;
    private String nodeName;
    private String lastError = "";
    private String lastMessage = "";
    private int lastMessageAt;
    private boolean listening;
    private long listeningAt;
    private int refreshTicks;
    private boolean permissionGranted;
    private boolean permissionAsked;

    /**
     * addListener 正在飞。SDK 的「已注册」标记 d.j 是在成功回调里才赋值的，
     * 所以两次 addListener 挤在一起时两边都能过 null 检查 → 服务端真的注册两份
     * → 同一帧消息回调两次 → 手环收到两条一样的回答。必须自己挡住重入。
     */
    private boolean starting;
    private boolean stopping;
    private int listenGen;

    /** 传输层去重：同一份字节在 1.2s 内重复到达，只处理第一次。 */
    private String lastFrame = "";
    private long lastFrameAt = 0L;

    // ---------- 链路健康（弱网 / 断连自愈） ----------

    /** 最近一次收到手环消息的时间：Outbox 补发、探活都以它为准。 */
    private long lastInboundAt = 0L;
    private long lastSendAt = 0L;
    private long lastPongAt = 0L;
    private long lastProbeAt = 0L;
    private long lastRefreshAt = 0L;
    private long lastHealAt = 0L;
    private boolean waitingPong;
    private int probeMiss;
    private int healCount;
    private int inboundCount;
    /** 注册成功时要不要顺手把手表端拉起来（自愈时不拉，免得用户关掉又被弹出来）。 */
    private boolean launchOnListen = true;
    /** 下一次注册要不要拉起手表端：只有用户主动开界面/开始监听才置 true，拉一次就清掉。 */
    private boolean launchPending = false;

    private XmsLink(Context app) {
        this.app = app;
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
        main.post(new Runnable() {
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
        main.post(new Runnable() {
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
            long now = System.currentTimeMillis();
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
            launchPending = true;
            ensureStarted();
        } else {
            stopListen();
        }
        publish();
    }

    // ---------- SDK 入口 ----------

    private NodeApi nodeApi() {
        if (nodeApi == null) nodeApi = Wearable.getNodeApi(app);
        return nodeApi;
    }

    private MessageApi messageApi() {
        if (messageApi == null) messageApi = Wearable.getMessageApi(app);
        return messageApi;
    }

    private AuthApi authApi() {
        if (authApi == null) authApi = Wearable.getAuthApi(app);
        return authApi;
    }

    /**
     * 一键把链路拉起来：拿设备 → 要权限 → 注册监听。
     * 每一步都能被重复调用，已经在跑的步骤会自己跳过。
     */
    public void ensureStarted() {
        if (listening) {
            publish();
            return;
        }
        if (nodeId == null) {
            refresh();
            return;
        }
        if (!permissionGranted) {
            requestPermission();
            return;
        }
        startListen(launchPending);
    }

    /** 用户主动要用手环了：下次注册成功后把手表端页面拉起来一次。 */
    public void requestLaunch() {
        launchPending = true;
    }

    /** 拉一次已连接设备列表，顺便把 nodeId 落到第一个设备。 */
    public void refresh() {
        lastRefreshAt = System.currentTimeMillis();
        log("→ getConnectedNodes()");
        publish();
        // XMS 没装/没起来时 Task 既不成功也不失败，5 秒后给一句人话。
        // 注意：不能用「设备台数」判断有没有回调——同一台手环刷新前后都是 1 台，
        // 会误报「5 秒没有回调」（真机报告里就是这么出现的）。
        final int before = refreshTicks;
        main.postDelayed(new Runnable() {
            public void run() {
                if (refreshTicks == before && lastError.isEmpty() && !listening) {
                    log("… 这次刷新 5 秒内没有回调（小米运动健康可能被后台冻结，打开它连一次手环）");
                }
            }
        }, 5000);
        try {
            Task<List<Node>> t = nodeApi().getConnectedNodes();
            if (t == null) {
                fail("getConnectedNodes 返回 null（SDK 未接上服务）");
                return;
            }
            t.addOnSuccessListener(new OnSuccessListener<List<Node>>() {
                public void onSuccess(List<Node> list) {
                    refreshTicks++;
                    synchronized (nodes) {
                        nodes.clear();
                        if (list != null) nodes.addAll(list);
                    }
                    if (list != null && !list.isEmpty()) {
                        String first = list.get(0).id;
                        if (nodeId == null || !nodeId.equals(first)) {
                            // 换了设备：权限要重新要一次
                            permissionGranted = false;
                            permissionAsked = false;
                        }
                        nodeId = first;
                        nodeName = list.get(0).name;
                        lastError = "";
                        log("✓ 设备 " + list.size() + " 台，nodeId=" + nodeId + " name=" + nodeName);
                    } else {
                        // 设备没了：挂在旧设备上的注册也跟着失效，别再假装在听，
                        // 等设备回来 refresh 成功后会重新走 ensureStarted 注册一次。
                        if (listening) {
                            listening = false;
                            listenGen++;
                            starting = false;
                            waitingPong = false;
                            probeMiss = 0;
                        }
                        nodeId = null;
                        nodeName = null;
                        lastError = "";
                        log("✗ 没有已连接设备（先在小米运动健康里连上手环）");
                    }
                    publish();
                    if (nodeId != null && autoListen()) ensureStarted();
                }
            });
            t.addOnFailureListener(new OnFailureListener() {
                public void onFailure(Exception e) {
                    fail("getConnectedNodes 失败: " + describe(e));
                }
            });
        } catch (Throwable e) {
            fail("SDK 调用异常: " + describe(e));
        }
    }

    /** 申请设备管理权限：XMS 会在手机/手表上弹授权。 */
    public void requestPermission() {
        if (nodeId == null) {
            fail("先拿到设备再申请权限");
            return;
        }
        if (permissionGranted || permissionAsked) return;
        permissionAsked = true;
        try {
            Task<Permission[]> t = authApi().requestPermission(nodeId, Permission.DEVICE_MANAGER, Permission.NOTIFY);
            if (t == null) {
                permissionAsked = false;
                fail("requestPermission 返回 null");
                return;
            }
            t.addOnSuccessListener(new OnSuccessListener<Permission[]>() {
                public void onSuccess(Permission[] granted) {
                    permissionGranted = granted != null && granted.length > 0;
                    lastError = "";
                    log("✓ 权限结果: " + (granted == null ? "null" : granted.length + " 项"));
                    publish();
                    if (permissionGranted && autoListen()) ensureStarted();
                }
            });
            t.addOnFailureListener(new OnFailureListener() {
                public void onFailure(Exception e) {
                    permissionAsked = false;
                    fail("requestPermission 失败: " + describe(e));
                }
            });
        } catch (Throwable e) {
            permissionAsked = false;
            fail("申请权限异常: " + describe(e));
        }
    }

    /** 在手表上拉起我们的 rpk 页面（这一步就是签名校验点）。 */
    public void launchWatchApp() {
        if (nodeId == null) {
            fail("还没有设备");
            return;
        }
        log("→ launchWearApp(" + nodeId + ", " + PATH + ")");
        try {
            Task<Void> t = nodeApi().launchWearApp(nodeId, PATH);
            if (t == null) {
                fail("launchWearApp 返回 null");
                return;
            }
            t.addOnSuccessListener(new OnSuccessListener<Void>() {
                public void onSuccess(Void v) {
                    lastError = "";
                    log("✓ 手表端已启动");
                    publish();
                }
            });
            t.addOnFailureListener(new OnFailureListener() {
                public void onFailure(Exception e) {
                    fail("launchWearApp 失败: " + describe(e));
                }
            });
        } catch (Throwable e) {
            fail("拉起手表端异常: " + describe(e));
        }
    }

    public void startListen() {
        startListen(true);
    }

    /**
     * @param launch 注册成功后要不要顺手在手表上拉起页面。用户主动开始时为 true；
     *               链路自愈时为 false —— 否则用户已经把表盘关了，还会被我们弹回来。
     */
    public void startListen(boolean launch) {
        if (nodeId == null) {
            fail("还没有设备");
            return;
        }
        // listening=true 说明已经注册；starting=true 说明注册还在飞，两者都不能再发一次
        if (listening || starting) return;
        starting = true;
        launchOnListen = launch;
        final String wantNode = nodeId;
        final int gen = ++listenGen;
        log("→ addListener(" + wantNode + ")");

        // 看门狗：SDK 卡住不回（没有成功也没有失败）时不能把 starting 卡死
        main.postDelayed(new Runnable() {
            public void run() {
                if (gen == listenGen && starting && !listening) {
                    starting = false;
                    log("… addListener 8 秒没有回调，允许重试");
                }
            }
        }, 8000);

        try {
            Task<Void> t = messageApi().addListener(wantNode, new OnMessageReceivedListener() {
                public void onMessageReceived(String from, byte[] data) {
                    String text = data == null ? "" : new String(data, StandardCharsets.UTF_8);
                    long now = System.currentTimeMillis();
                    // 传输层去重：注册被重复、或服务端重放，都会把同一帧再送一遍
                    if (text.length() > 0 && text.equals(lastFrame) && now - lastFrameAt < 1200) {
                        log("↺ 丢掉一帧重复消息（" + (data == null ? 0 : data.length) + " 字节）");
                        return;
                    }
                    lastFrame = text;
                    lastFrameAt = now;
                    lastInboundAt = now;
                    inboundCount++;
                    // 手环回了 pong：探活成功，链路是通的
                    if (text.indexOf("\"pong\"") > 0) {
                        waitingPong = false;
                        probeMiss = 0;
                        lastPongAt = now;
                        return;
                    }
                    lastMessage = text;
                    lastMessageAt = (int) (now / 1000L);
                    log("← 收到 " + (data == null ? 0 : data.length) + " 字节");
                    try {
                        WatchRouter.dispatch(app, text);
                    } catch (Throwable t) {
                        log("处理消息失败: " + describe(t));
                    }
                    // 有东西上来 = 链路此刻是通的，顺手把发件箱里积压的回答补发掉
                    try {
                        Outbox.flush(app);
                    } catch (Throwable ignored) {
                    }
                    publish();
                }
            });
            if (t == null) {
                starting = false;
                fail("addListener 返回 null");
                return;
            }
            t.addOnSuccessListener(new OnSuccessListener<Void>() {
                public void onSuccess(Void v) {
                    starting = false;
                    if (gen != listenGen) {
                        // 旧的一轮（比如刚点过停止）晚到的成功回调，不能把状态翻回来
                        log("旧注册回调已忽略");
                        return;
                    }
                    listening = true;
                    listeningAt = System.currentTimeMillis();
                    lastError = "";
                    log("✓ 已注册消息监听");
                    publish();
                    if (launchOnListen) {
                        launchPending = false;
                        launchWatchApp();
                    }
                }
            });
            t.addOnFailureListener(new OnFailureListener() {
                public void onFailure(Exception e) {
                    starting = false;
                    String msg = describe(e);
                    // SDK 用静态字段记「当前监听」，重复注册会报 you have registered；
                    // 这等价于「已经在听」，不算错误。
                    if (msg.contains("you have registered")) {
                        listening = true;
                        listeningAt = System.currentTimeMillis();
                        lastError = "";
                        log("✓ 已在监听（重复注册被 SDK 拒绝）");
                        publish();
                        return;
                    }
                    fail("addListener 失败: " + msg);
                }
            });
        } catch (Throwable e) {
            starting = false;
            fail("注册监听异常: " + describe(e));
        }
    }

    public void stopListen() {
        if (nodeId == null) return;
        if (!listening || stopping) {
            publish();
            return;
        }
        // SDK 的注册标记（d.j）是在 addListener 的**成功回调之后**才赋值的：
        //   i$b.onMessageSent() → c.b(null) 先 resolve Task → 再 iput d.j
        // 所以「刚显示已监听就马上取消」会撞进这个窗口，抛
        // IllegalStateException: you have not registered。等 300ms 再取消。
        long age = System.currentTimeMillis() - listeningAt;
        if (age < 300) {
            main.postDelayed(new Runnable() {
                public void run() {
                    doStopListen();
                }
            }, 300 - age);
            return;
        }
        doStopListen();
    }

    private void doStopListen() {
        if (nodeId == null || !listening) return;
        final String id = nodeId;
        starting = false;
        stopping = true;
        listenGen++;              // 让在飞的注册回调失效
        // 看门狗：removeListener 不回也不能把 stopping 卡死（卡住就再也停不了/起不来）
        main.postDelayed(new Runnable() {
            public void run() {
                if (stopping) {
                    log("… removeListener 3 秒没有回调，按已取消处理");
                    afterRemoved(id);
                }
            }
        }, 3000);
        try {
            Task<Void> t = messageApi().removeListener(id);
            if (t != null) {
                t.addOnSuccessListener(new OnSuccessListener<Void>() {
                    public void onSuccess(Void v) {
                        afterRemoved(id);
                    }
                });
                t.addOnFailureListener(new OnFailureListener() {
                    public void onFailure(Exception e) {
                        String msg = describe(e);
                        if (msg.contains("you have not registered")) {
                            log("已取消监听（SDK 本来就没登记）");
                        } else {
                            fail("removeListener 失败: " + msg);
                        }
                        afterRemoved(id);
                    }
                });
            } else {
                afterRemoved(id);
            }
        } catch (Throwable e) {
            fail("取消监听异常: " + describe(e));
            afterRemoved(id);
        }
    }

    /** 取消完成：状态落地；如果用户其实又想听（停止/开始挤在一起），这里补一次注册。 */
    private void afterRemoved(String id) {
        if (!stopping) return;   // 回调和看门狗都可能走到这里，只处理一次
        stopping = false;
        listening = false;
        log("已取消监听");
        publish();
        if (nodeId != null && nodeId.equals(id) && autoListen() && !starting) {
            ensureStarted();
        }
    }

    // ---------- 下行：手机 → 手环 ----------

    /** 别的类要往界面诊断区写一行时用这个（重复消息拦截等）。 */
    public static void note(Context ctx, String line) {
        if (ctx == null || line == null) return;
        get(ctx).log(line);
    }

    /**
     * 任意 JSON 发给手环；ChatProxy / ConfigSync 都从这里出去。
     *
     * 单帧丢失/瞬时失败在这里重试 2 次（600ms、1500ms），仍然失败才回报。
     * 真正保证「一定送到」的是发件箱（Outbox）：回包丢了会留在箱里，等链路恢复补发。
     */
    public static void send(Context ctx, final String json, final PushHelper.Callback cb) {
        if (ctx == null) return;
        get(ctx).sendWithRetry(json, cb, 0);
    }

    private void sendWithRetry(final String json, final PushHelper.Callback cb, final int attempt) {
        if (nodeId == null) {
            refresh();
            if (cb != null) cb.done(false, "还没有连上手环");
            return;
        }
        final String id = nodeId;
        final long now = System.currentTimeMillis();
        try {
            Task<Void> t = messageApi().sendMessage(id, json.getBytes(StandardCharsets.UTF_8));
            if (t == null) {
                if (cb != null) cb.done(false, "sendMessage 返回 null");
                return;
            }
            t.addOnSuccessListener(new OnSuccessListener<Void>() {
                public void onSuccess(Void v) {
                    lastSendAt = now;
                    if (cb != null) cb.done(true, "已发送");
                }
            });
            t.addOnFailureListener(new OnFailureListener() {
                public void onFailure(Exception e) {
                    String msg = describe(e);
                    if (attempt < 2 && isTransport(msg)) {
                        main.postDelayed(new Runnable() {
                            public void run() {
                                sendWithRetry(json, cb, attempt + 1);
                            }
                        }, attempt == 0 ? 600L : 1500L);
                        return;
                    }
                    if (isTransport(msg)) selfHeal("下行失败: " + msg);
                    if (cb != null) cb.done(false, "发送失败: " + msg);
                }
            });
        } catch (Throwable e) {
            String msg = describe(e);
            if (attempt < 2 && isTransport(msg)) {
                main.postDelayed(new Runnable() {
                    public void run() {
                        sendWithRetry(json, cb, attempt + 1);
                    }
                }, attempt == 0 ? 600L : 1500L);
                return;
            }
            selfHeal("下行异常: " + msg);
            if (cb != null) cb.done(false, "发送异常: " + msg);
        }
    }

    // ---------- 链路自愈 ----------

    /**
     * 定时体检，由 LinkService 每 20 秒调一次（界面在前台时 Activity 也调）。
     *
     *  1. 没设备 → 重新拉设备列表（15 秒最多一次）
     *  2. 有设备但没在听 → 重新走 ensureStarted 注册
     *  3. 在听但手环刚活跃过、却 3 分钟没有一帧上行 → 发 ping 探活；
     *     连续 2 次没有 pong → 判定注册已经死了（小米穿戴重启、服务被冻结），拆了重注册
     *  4. 任何一次失败的下行都会直接触发 selfHeal（见 sendWithRetry）
     *
     * 自愈不拉手表界面（launchOnListen=false），不会把用户关掉的应用弹回来。
     */
    public void tick() {
        if (!autoListen()) return;
        long now = System.currentTimeMillis();
        if (nodeId == null) {
            if (now - lastRefreshAt > 15000) refresh();
            return;
        }
        if (!listening) {
            if (!starting && !stopping) ensureStarted();
            return;
        }
        try {
            Outbox.flush(app);
        } catch (Throwable ignored) {
        }
        // 手环可能只是息屏/退出了，10 分钟内没有任何上行就不做探活，免得空转
        boolean recentlyActive = lastInboundAt > 0 && now - lastInboundAt < 10 * 60 * 1000L;
        if (!recentlyActive) return;
        if (waitingPong) {
            if (now - lastProbeAt > 12000) {
                waitingPong = false;
                probeMiss++;
                log("… ping 没有回音（第 " + probeMiss + " 次）");
                if (probeMiss >= 2) selfHeal("手环对 ping 没有回应");
            }
            return;
        }
        if (now - lastInboundAt > 180000 && now - lastProbeAt > 45000) {
            probe();
        }
    }

    private void probe() {
        lastProbeAt = System.currentTimeMillis();
        waitingPong = true;
        String payload = "{\"type\":\"phone_ping\",\"t\":" + lastProbeAt + "}";
        log("→ ping 探活");
        try {
            messageApi().sendMessage(nodeId, payload.getBytes(StandardCharsets.UTF_8));
        } catch (Throwable e) {
            waitingPong = false;
            selfHeal("ping 发不出去: " + describe(e));
        }
    }

    /**
     * 拆掉可能已经死掉的注册，重新拿设备 → 重新注册。
     * 20 秒内最多一次，避免弱网抖动时来回拆装。
     */
    private void selfHeal(String reason) {
        long now = System.currentTimeMillis();
        if (now - lastHealAt < 20000) return;
        lastHealAt = now;
        healCount++;
        probeMiss = 0;
        waitingPong = false;
        log("↻ 链路自愈 #" + healCount + "（" + reason + "）");
        final String id = nodeId;
        listening = false;
        starting = false;
        listenGen++;
        if (id != null) {
            try {
                messageApi().removeListener(id);
            } catch (Throwable ignored) {
            }
        }
        main.postDelayed(new Runnable() {
            public void run() {
                refresh();
            }
        }, 400);
    }

    private static boolean isTransport(String msg) {
        if (msg == null) return false;
        String m = msg.toLowerCase();
        return m.contains("1006") || m.contains("connect") || m.contains("not registered")
                || m.contains("not_connected") || m.contains("not connected") || m.contains("timeout")
                || m.contains("broken pipe") || m.contains("dead object") || m.contains("remote")
                || m.contains("bond") || m.contains("bluetooth") || m.contains("sendmessage 返回 null");
    }

    /** 给手表发一条原始消息，用来验证下行链路。 */
    public void sendTest() {
        if (nodeId == null) {
            fail("还没有设备");
            return;
        }
        String payload = "{\"type\":\"hello\",\"from\":\"clean\",\"t\":" + System.currentTimeMillis() + "}";
        try {
            Task<Void> t = messageApi().sendMessage(nodeId, payload.getBytes(StandardCharsets.UTF_8));
            if (t == null) {
                fail("sendMessage 返回 null");
                return;
            }
            t.addOnSuccessListener(new OnSuccessListener<Void>() {
                public void onSuccess(Void v) {
                    log("✓ 已发送 " + payload.length() + " 字符");
                }
            });
            t.addOnFailureListener(new OnFailureListener() {
                public void onFailure(Exception e) {
                    fail("sendMessage 失败: " + describe(e));
                }
            });
        } catch (Throwable e) {
            fail("发送异常: " + describe(e));
        }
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

    private static String describe(Throwable t) {
        if (t == null) return "unknown";
        String m = t.getMessage();
        return t.getClass().getSimpleName() + (m == null ? "" : ": " + m);
    }
}

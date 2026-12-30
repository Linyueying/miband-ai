package com.yueying.bandai_clean;

import android.content.Context;
import android.content.SharedPreferences;

import com.xiaomi.xms.wearable.auth.Permission;
import com.xiaomi.xms.wearable.message.OnMessageReceivedListener;
import com.xiaomi.xms.wearable.node.Node;
import com.xiaomi.xms.wearable.tasks.OnFailureListener;
import com.xiaomi.xms.wearable.tasks.OnSuccessListener;
import com.xiaomi.xms.wearable.tasks.Task;

import org.json.JSONObject;

import java.lang.reflect.Proxy;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.List;
import java.util.PriorityQueue;
import java.util.concurrent.Executor;

/** 用虚拟时钟驱动实际的 XmsLink / XmsSender，模拟 SDK 丢回调、乱序和反复回调。 */
public final class XmsLinkTest {
    private static int checks;

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
        checks++;
    }

    static final class FakeTask<T> extends Task<T> {
        OnSuccessListener<? super T> good;
        OnFailureListener bad;
        void succeed(T value) { good.onSuccess(value); }
        void fail(String message) { bad.onFailure(new Exception(message)); }
        public Task<T> addOnSuccessListener(OnSuccessListener<? super T> cb) { good = cb; return this; }
        public Task<T> addOnFailureListener(OnFailureListener cb) { bad = cb; return this; }
        public Task<T> addOnSuccessListener(Executor e, OnSuccessListener<? super T> cb) { throw new AssertionError(); }
        public Task<T> addOnFailureListener(Executor e, OnFailureListener cb) { throw new AssertionError(); }
        public boolean isComplete() { throw new AssertionError(); }
        public boolean isSuccessful() { throw new AssertionError(); }
        public boolean isCanceled() { throw new AssertionError(); }
        public T getResult() { throw new AssertionError(); }
        public <X extends Throwable> T getResult(Class<X> type) { throw new AssertionError(); }
        public Exception getException() { throw new AssertionError(); }
    }

    static final class Fake extends XmsDriver {
        private record Event(long at, int sequence, Runnable task) {}
        private final PriorityQueue<Event> events = new PriorityQueue<>(
                Comparator.comparingLong(Event::at).thenComparingInt(Event::sequence));
        private long time = 100000;
        private int sequence;
        final List<FakeTask<List<Node>>> queries = new ArrayList<>();
        final List<FakeTask<Permission[]>> grants = new ArrayList<>();
        final List<FakeTask<Void>> adds = new ArrayList<>(), removes = new ArrayList<>(), writes = new ArrayList<>();
        final List<OnMessageReceivedListener> listeners = new ArrayList<>();
        final List<String> frames = new ArrayList<>();
        boolean returnNull;
        int launches;

        Fake() { super(null, null); }
        long now() { return time; }
        void postDelayed(Runnable action, long ms) { events.add(new Event(time + ms, sequence++, action)); }
        void cancel(Runnable action) { events.removeIf(e -> e.task == action); }
        void run() { advance(0); }
        void advance(long ms) {
            long end = time + ms;
            while (!events.isEmpty() && events.peek().at <= end) {
                Event event = events.remove();
                time = event.at;
                event.task.run();
            }
            time = end;
        }
        <T> Task<T> issue(List<FakeTask<T>> list) {
            FakeTask<T> task = new FakeTask<>();
            list.add(task);
            return task;
        }
        Task<List<Node>> nodes() { return issue(queries); }
        Task<Permission[]> requestPermission(String id) { return issue(grants); }
        Task<Void> listen(String id, OnMessageReceivedListener listener) {
            listeners.add(listener);
            return issue(adds);
        }
        Task<Void> remove(String id) { return issue(removes); }
        Task<Void> launch(String id) { launches++; return new FakeTask<>(); }
        Task<Void> send(String id, byte[] frame) {
            frames.add(id + ":" + new String(frame, StandardCharsets.UTF_8));
            if (returnNull) return null;
            return issue(writes);
        }
        void nodes(Node... connected) { queries.get(queries.size() - 1).succeed(List.of(connected)); run(); }
        void grant() { grants.get(grants.size() - 1).succeed(new Permission[]{Permission.DEVICE_MANAGER}); run(); }
        void receive(int owner, String id, String json) {
            listeners.get(owner).onMessageReceived(id, json.getBytes(StandardCharsets.UTF_8));
            run();
        }
    }

    static final class Ctx extends Context {
        boolean auto = true;
        final SharedPreferences.Editor editor = (SharedPreferences.Editor) Proxy.newProxyInstance(
                getClass().getClassLoader(), new Class<?>[]{SharedPreferences.Editor.class}, (proxy, method, args) -> {
                    if ("putBoolean".equals(method.getName())) auto = (boolean) args[1];
                    return proxy;
                });
        final SharedPreferences prefs = (SharedPreferences) Proxy.newProxyInstance(
                getClass().getClassLoader(), new Class<?>[]{SharedPreferences.class}, (proxy, method, args) -> {
                    if ("edit".equals(method.getName())) return editor;
                    if ("getBoolean".equals(method.getName())) return auto;
                    return args[1];
                });
        public SharedPreferences getSharedPreferences(String name, int mode) { return prefs; }
        public Context getApplicationContext() { return this; }
        public String getPackageName() { return "test.bandai"; }
    }

    private static void sender() {
        Fake d = new Fake();
        List<String> completed = new ArrayList<>(), heals = new ArrayList<>();
        XmsSender s = new XmsSender(d, heals::add);
        s.enqueue("A", "第一条", (ok, msg) -> completed.add("1:" + ok));
        s.enqueue("A", "第二条", (ok, msg) -> completed.add("2:" + ok));
        check(d.frames.equals(List.of("A:第一条")), "同一时刻只能提交一帧");
        d.advance(4000);
        d.writes.get(0).succeed(null);
        d.advance(599);
        check(completed.isEmpty() && d.writes.size() == 1, "超时后迟到成功无效，遵守退避窗口");
        d.advance(1);
        d.writes.get(1).succeed(null);
        d.writes.get(1).fail("connect");
        d.run();
        check(d.frames.equals(List.of("A:第一条", "A:第一条", "A:第二条")), "重复回调不影响下一帧");
        d.writes.get(2).fail("permission denied");
        d.advance(30000);
        check(completed.equals(List.of("1:true", "2:false")) && heals.isEmpty(), "业务拒绝不重试不拆链");
        s.enqueue("A", "3", (ok, msg) -> completed.add("3:" + ok));
        d.advance(14100);
        check(d.writes.size() == 6 && completed.get(2).equals("3:false") && heals.size() == 1, "无回调只尝试三次并触发一次自愈");
        d.returnNull = true;
        s.enqueue("A", "4", (ok, msg) -> completed.add("4:" + ok));
        d.advance(2100);
        check(completed.get(3).equals("4:false") && heals.size() == 2, "SDK 返回 null 可恢复");
        d.returnNull = false;
        for (int i = 0; i < 1000; i++) s.enqueue("A", "积压", (ok, msg) -> completed.add("5:" + ok));
        check(completed.size() == 4 + 984, "积压帧数受限");
        d.advance(15000);
        check(completed.size() == 1004 && d.writes.size() == 10, "队列整体截止时间内逐条回调");
        check(heals.size() == 3, "积压帧的排队超时不重复触发自愈");
        s.enqueue("A", "旧1", (ok, msg) -> completed.add("6:" + ok));
        s.enqueue("A", "旧2", (ok, msg) -> completed.add("7:" + ok));
        s.reset();
        d.writes.get(10).succeed(null);
        d.advance(30000);
        check(completed.subList(1004, completed.size()).equals(List.of("6:false", "7:false")), "切换链路清空在途和积压帧，不重复回调");
        check(d.events.isEmpty(), "无残留定时任务");
    }

    private static void earlyReceipt() {
        Fake d = new Fake();
        List<Boolean> completed = new ArrayList<>();
        XmsSender s = new XmsSender(d, error -> { throw new AssertionError(error); });
        String one = new JSONObject().put("type", "res_part").put("rid", "r").put("i", 0).toString();
        String two = new JSONObject(one).put("i", 1).toString();
        String single = new JSONObject().put("type", "chat_res").put("rid", "s").put("delivery", 1).toString();
        for (String frame : List.of(one, two, single)) {
            s.enqueue("A", frame, (ok, msg) -> completed.add(ok));
        }
        JSONObject ack = new JSONObject().put("type", "res_ack").put("rid", "r").put("next", 1);
        s.receipt("B", ack);
        s.receipt("A", new JSONObject(ack.toString()).put("next", 2));
        s.receipt("A", new JSONObject(ack.toString()).put("rid", "another"));
        s.receipt("A", new JSONObject(ack.toString()).put("next", "1"));
        check(completed.isEmpty() && d.frames.size() == 1, "错误节点、序号、rid 和非整数回执不推进发送");
        s.receipt("A", ack);
        s.receipt("A", ack);
        check(d.writes.size() == 2 && completed.equals(List.of(true)), "回执早于 SDK 回调立即发下一片，旧回执不推进");
        d.writes.get(0).fail("connect timeout");
        d.writes.get(1).fail("connect timeout");
        d.run();
        s.receipt("A", ack.put("next", 2));
        s.receipt("A", ack.put("rid", "s").put("next", 1));
        d.advance(30000);
        check(d.writes.size() == 3 && completed.equals(List.of(true, true, true)), "回执先到或退避期间到达不引发重传和误自愈");
    }

    private static final Node A = new Node("A", "手环 A"), B = new Node("B", "手环 B");

    private static void lifecycle() {
        Fake d = new Fake();
        XmsLink link = new XmsLink(new Ctx(), d);
        link.ensureStarted();
        link.refresh();
        check(d.queries.size() == 1, "并发刷新合并");
        d.advance(5000);
        link.refresh();
        d.nodes(A);
        d.queries.get(0).succeed(List.of(B));
        d.run();
        check(link.state().optString("nodeId").equals("A") && d.grants.size() == 1, "刷新超时后的旧回调不覆盖新设备");
        link.refresh();
        d.nodes(B);
        d.grants.get(0).succeed(new Permission[]{Permission.DEVICE_MANAGER});
        d.run();
        check(d.adds.isEmpty(), "忽略旧设备授权");
        d.grant();
        link.ensureStarted();
        check(d.adds.size() == 1, "注册在途时不重入");
        link.setAutoListen(false);
        d.adds.get(0).succeed(null);
        d.advance(300);
        check(!link.isListening() && d.removes.size() == 1, "注册期间停止，成功回调不能恢复监听");
        link.setAutoListen(true);
        check(d.adds.size() == 1, "取消未完成前不重新注册");
        d.removes.get(0).succeed(null);
        d.run();
        d.adds.get(1).succeed(null);
        d.run();
        check(link.isListening() && d.launches == 1, "快速启停最终符合用户选择");
        link.refresh();
        d.nodes(A, B);
        check(link.state().optString("nodeId").equals("B") && d.removes.size() == 1, "列表重排不切换设备");
        String text = "{\"type\":\"sample\",\"text\":\"pong\"}";
        d.receive(0, "B", text);
        check(link.state().optInt("inboundCount") == 0, "旧监听的消息不可穿透到新监听");
        d.receive(1, "com.yueying.mibandai", text);
        d.receive(1, "B", "{\"type\":\"pong\"}");
        d.receive(1, "B", "{\"type\":\"res_ack\",\"rid\":\"r\",\"next\":1}");
        check(text.equals(link.state().optString("lastMessage")), "pong 只按类型匹配，分片回执不覆盖业务消息");
        List<Boolean> sent = new ArrayList<>();
        link.enqueue("A", "wrong", (ok, msg) -> sent.add(ok), true);
        link.enqueue("B", "right", (ok, msg) -> sent.add(ok), true);
        d.run();
        check(d.frames.equals(List.of("B:right")) && sent.equals(List.of(false)), "自动回复限制目标设备");
        link.refresh();
        d.nodes(A);
        d.writes.get(0).succeed(null);
        d.advance(300);
        check(!link.isListening() && sent.equals(List.of(false, false)), "切换设备时取消旧载荷，拒绝旧成功回调");
        d.advance(3000);
        d.grant();
        d.adds.get(2).succeed(null);
        d.removes.get(1).succeed(null);
        d.run();
        check(link.isListening() && d.adds.size() == 3, "注销超时后可恢复，晚到注销回调无效");
        link.setAutoListen(false);
        link.ensureStarted();
        link.enqueue("A", "disabled", (ok, msg) -> sent.add(ok), true);
        d.advance(60000);
        check(!link.isListening() && d.frames.size() == 1 && sent.size() == 3 && d.adds.size() == 3,
                "关闭监听后不发送自动回复，不重新启动");
    }

    private static void uncertainRemoval() {
        Fake d = new Fake();
        XmsLink link = new XmsLink(new Ctx(), d);
        link.ensureStarted();
        d.nodes(A);
        d.grant();
        d.adds.get(0).succeed(null);
        d.run();
        link.setAutoListen(false);
        link.setAutoListen(true);
        d.advance(3300);
        // 只有回调超时，旧 SDK 注销本身还在等待实际执行。
        check(!link.isListening() && d.adds.size() == 1,
                "未知注销期间不能重新注册同一设备");
        link.tick();
        check(d.adds.size() == 1 && d.removes.size() == 1, "仍在途的注销不能被重叠操作");
        // 现在旧注销完成；只有这之后才允许建立新监听。
        d.removes.get(0).succeed(null);
        d.run();
        check(d.adds.size() == 2, "迟到的确定注销结果应恢复同一设备");
        d.adds.get(1).succeed(null);
        d.run();
        check(link.isListening(), "确定注销后才重新标记监听就绪");
        link.setAutoListen(false);
        link.setAutoListen(true);
        d.advance(300);
        d.removes.get(1).fail("temporary failure");
        d.run();
        check(!link.isListening() && d.adds.size() == 2, "注销失败不能当作已注销");
        d.advance(5000);
        link.tick();
        d.run();
        check(d.removes.size() == 3 && d.adds.size() == 2, "确定失败后可有界重试注销");
        d.removes.get(2).succeed(null);
        d.run();
        d.adds.get(2).succeed(null);
        d.run();
        check(link.isListening(), "重试注销成功之后恢复监听");
    }

    private static void cooldown() {
        Fake d = new Fake();
        XmsLink link = new XmsLink(new Ctx(), d);
        link.ensureStarted();
        d.nodes(A);
        d.advance(45000);
        link.ensureStarted();
        check(d.grants.size() == 2, "授权无回调后解除锁定");
        d.grant();
        d.adds.get(0).fail("you have registered");
        d.advance(300);
        check(!link.isListening() && d.removes.size() == 1, "不能把 SDK 重复注册误判为监听成功");
        d.removes.get(0).succeed(null);
        d.run();
        d.nodes(A);
        d.adds.get(1).fail("you have registered");
        d.advance(300);
        d.removes.get(1).succeed(null);
        d.advance(20000);
        check(d.adds.size() == 2, "重复注册错误不触发无限拆装");
        link.tick();
        d.adds.get(2).succeed(null);
        d.run();
        check(link.isListening() && d.launches == 0, "下一次体检能恢复监听，自愈不拉起手环应用");
        d.receive(2, "A", "{\"type\":\"pong\"}");
        d.advance(180001);
        link.tick();
        d.run();
        check(d.writes.size() == 1, "链路空闲发探活帧");
        d.writes.get(0).succeed(null);
        d.receive(2, "A", "{\"type\":\"res_ack\",\"rid\":\"r\",\"next\":1}");
        d.advance(20000);
        link.tick();
        check(link.state().optInt("probeMiss") == 0, "业务流量也能证明链路存活");
        d.advance(610000);
        int polls = d.queries.size();
        link.tick();
        link.tick();
        check(d.queries.size() == polls + 1 && d.writes.size() == 1, "长期静默只低频刷新设备列表，不再发 ping");
        d.nodes(new Node[0]);
        check(!link.isListening() && link.state().optString("nodeId").isEmpty(), "静默掉线后退出假监听状态");
    }

    public static void main(String[] args) {
        sender();
        earlyReceipt();
        lifecycle();
        uncertainRemoval();
        cooldown();
        System.out.println("XMS 虚拟链路测试通过 " + checks + " 项");
    }
}

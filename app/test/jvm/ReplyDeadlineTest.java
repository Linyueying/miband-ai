package com.yueying.bandai_clean.core;

import android.content.Context;
import android.content.SharedPreferences;
import org.json.JSONObject;

import java.lang.reflect.Proxy;
import java.util.concurrent.ConcurrentHashMap;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.TimeUnit;
import java.util.Map;
import java.util.ArrayList;
import java.util.List;

/** 无网络、无实际睡眠，仅虚拟时钟验证普通超时与完成竞态。 */
public final class ReplyDeadlineTest {
    private static final class Clock implements ReplyDeadline.Scheduler {
        long now;
        long due;
        Runnable task;
        public Runnable schedule(Runnable task, long delay) {
            this.task = task;
            this.due = now + delay;
            return () -> this.task = null;
        }
        void advance(long ms) {
            now += ms;
            if (task != null && now >= due) {
                Runnable ready = task;
                task = null;
                ready.run();
            }
        }
    }
    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }
    private static final class Ctx extends Context {
        final Map<String, String> data = new ConcurrentHashMap<>();
        final CountDownLatch entering = new CountDownLatch(4);
        final CountDownLatch unblock = new CountDownLatch(1);
        final List<Thread> workers = new CopyOnWriteArrayList<>();
        public Context getApplicationContext() { return this; }
        public String getPackageName() { return "test.bandai"; }
        public SharedPreferences getSharedPreferences(String name, int mode) {
            return (SharedPreferences) Proxy.newProxyInstance(getClass().getClassLoader(),
                    new Class<?>[]{SharedPreferences.class}, (proxy, method, args) -> {
                        if ("getString".equals(method.getName())) {
                            return data.getOrDefault(name + ":" + args[0], (String) args[1]);
                        }
                        if ("edit".equals(method.getName())) {
                            return Proxy.newProxyInstance(getClass().getClassLoader(),
                                    new Class<?>[]{SharedPreferences.Editor.class}, (editor, call, values) -> {
                                        if ("putString".equals(call.getName())) {
                                            data.put(name + ":" + values[0], (String) values[1]);
                                            return editor;
                                        }
                                        if ("commit".equals(call.getName())) {
                                            // 模拟手机工作线程暂时停在准备阶段；无需真实供应商。
                                            workers.add(Thread.currentThread());
                                            entering.countDown();
                                            unblock.await();
                                            return true;
                                        }
                                        return null;
                                    });
                        }
                        if (args != null && args.length > 1) return args[1];
                        return null;
                    });
        }
    }

    static void taskSlots() throws Exception {
        Ctx ctx = new Ctx();
        List<Clock> clocks = new ArrayList<>();
        try {
            for (int i = 0; i < 4; i++) {
                Clock clock = new Clock();
                clocks.add(clock);
                JSONObject req = new JSONObject().put("type", "chat_req").put("rid", "r" + i)
                        .put("session", "s").put("text", "问题");
                ChatProxy.handle(ctx, req, "A", timeout -> new ReplyDeadline(clock, Runnable::run, timeout));
            }
            check(ctx.entering.await(3, TimeUnit.SECONDS), "工作线程已进入模拟准备阶段");
            check(Jobs.claim(ctx, "new", "s", "A").action == Jobs.Action.BUSY, "四个槽仍占用");
            clocks.get(0).advance(ReplyDeadline.TOTAL_MS);
            check(Jobs.DONE.equals(Jobs.state(ctx, "r0")), "超时后账本释放槽");
            String result = Jobs.result(ctx, "r0");
            check(result.contains("超时") && Jobs.claim(ctx, "r0", "s", "A").action == Jobs.Action.REPLAY,
                    "同一请求只重放中断回执");
            check(Jobs.claim(ctx, "new", "s", "A").action == Jobs.Action.START, "允许新的正常提问");
            ctx.unblock.countDown();
            for (Thread worker : ctx.workers) worker.join(3000);
            check(ctx.workers.stream().noneMatch(Thread::isAlive), "模拟工作线程均结束");
            check(result.equals(Jobs.result(ctx, "r0")), "迟到的普通工作线程不能覆盖中断回执");
        } finally {
            ctx.unblock.countDown();
        }
    }

    public static void main(String[] args) throws Exception {
        Clock clock = new Clock();
        List<String> events = new ArrayList<>();
        ReplyDeadline budget = new ReplyDeadline(clock, Runnable::run, () -> events.add("终态"));
        Runnable abort = () -> events.add("取消");
        check(budget.attach(abort), "普通请求可登记取消动作");
        clock.advance(ReplyDeadline.TOTAL_MS - 1);
        check(budget.open() && events.isEmpty(), "未到期限不能中断");
        clock.advance(1);
        check(events.equals(List.of("终态", "取消")), "截止后先释放请求，再取消底层调用");
        check(!budget.open() && !budget.finishByWorker() && !budget.attach(() -> {}),
                "晚到结果不能写第二次终态、启动下次重试");
        clock.advance(ReplyDeadline.TOTAL_MS);
        check(events.size() == 2, "重复截止不能再次回执");
        Clock normal = new Clock();
        ReplyDeadline done = new ReplyDeadline(normal, Runnable::run, () -> events.add("意外超时"));
        check(done.attach(abort), "正常 HTTP 启动");
        done.detach(abort);
        check(done.finishByWorker(), "正常完成得到唯一终态");
        normal.advance(ReplyDeadline.TOTAL_MS * 2);
        check(events.size() == 2, "正常完成取消看门狗，不影响底层连接");
        taskSlots();
        System.out.println("OK: 总截止、底层取消、单终态、真实账本释放与晚到结果隔离");
    }
}

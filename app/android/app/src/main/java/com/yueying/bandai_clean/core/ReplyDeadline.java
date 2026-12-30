package com.yueying.bandai_clean.core;

import java.util.concurrent.ScheduledThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.function.Consumer;

/** 一条手机端提问只允许一个终态。超时先发布中断回执，再尝试取消底层 HTTP。 */
final class ReplyDeadline {
    static final long TOTAL_MS = 150000L;
    interface Scheduler { Runnable schedule(Runnable task, long delay); }

    private static final ScheduledThreadPoolExecutor TIMER = new ScheduledThreadPoolExecutor(1, task -> {
        Thread thread = new Thread(task, "BandAI-deadline");
        thread.setDaemon(true);
        return thread;
    });
    static { TIMER.setRemoveOnCancelPolicy(true); }

    static ReplyDeadline start(Runnable timeout) {
        return new ReplyDeadline((task, delay) -> {
            var future = TIMER.schedule(task, delay, TimeUnit.MILLISECONDS);
            return () -> future.cancel(false);
        }, task -> {
            // 不让底层 disconnect 的等待阻塞其他请求的截止计时器。
            Thread thread = new Thread(task, "BandAI-cancel");
            thread.setDaemon(true);
            thread.start();
        }, timeout);
    }

    private enum State { OPEN, WORKER, EXPIRED }
    private State state = State.OPEN;
    private final Runnable onTimeout;
    private final Consumer<Runnable> cancelExecutor;
    private final Runnable stopTimer;
    private Runnable abort;

    ReplyDeadline(Scheduler timer, Consumer<Runnable> cancelExecutor, Runnable onTimeout) {
        this.cancelExecutor = cancelExecutor;
        this.onTimeout = onTimeout;
        this.stopTimer = timer.schedule(this::expire, TOTAL_MS);
    }

    synchronized boolean open() { return state == State.OPEN; }

    synchronized boolean attach(Runnable cancellation) {
        if (state != State.OPEN) return false;
        abort = cancellation;
        return true;
    }

    synchronized void detach(Runnable cancellation) {
        if (abort == cancellation) abort = null;
    }

    /** 工作线程完成最后一个 HTTP 请求后取得终态权；晚到结果不能覆盖超时回执。 */
    synchronized boolean finishByWorker() {
        if (state == State.EXPIRED) return false;
        if (state == State.OPEN) {
            state = State.WORKER;
            stopTimer.run();
            abort = null;
        }
        return true;
    }

    private void expire() {
        Runnable cancellation;
        synchronized (this) {
            if (state != State.OPEN) return;
            state = State.EXPIRED;
            cancellation = abort;
            abort = null;
        }
        try {
            onTimeout.run();
        } finally {
            if (cancellation != null) cancelExecutor.accept(cancellation);
        }
    }
}

package com.yueying.bandai_clean;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;

import com.xiaomi.xms.wearable.Wearable;
import com.xiaomi.xms.wearable.auth.Permission;
import com.xiaomi.xms.wearable.auth.AuthApi;
import com.xiaomi.xms.wearable.message.MessageApi;
import com.xiaomi.xms.wearable.node.NodeApi;
import com.xiaomi.xms.wearable.message.OnMessageReceivedListener;
import com.xiaomi.xms.wearable.node.Node;
import com.xiaomi.xms.wearable.tasks.Task;

import java.util.List;
import java.util.function.Supplier;

/** SDK 边界。所有回调（包括同步异常和超时）一律在主线程上串行结算。 */
class XmsDriver {
    private final Context app;
    private final Handler main;
    private NodeApi nodeApi;
    private AuthApi authApi;
    private MessageApi messageApi;

    XmsDriver(Context app) {
        this(app, new Handler(Looper.getMainLooper()));
    }

    XmsDriver(Context app, Handler main) {
        this.app = app;
        this.main = main;
    }

    long now() { return SystemClock.elapsedRealtime(); }
    void post(Runnable action) { postDelayed(action, 0); }
    void postDelayed(Runnable action, long ms) { main.postDelayed(action, ms); }
    void cancel(Runnable action) { main.removeCallbacks(action); }

    private NodeApi nodeApi() {
        if (nodeApi == null) nodeApi = Wearable.getNodeApi(app);
        return nodeApi;
    }

    private MessageApi messageApi() {
        if (messageApi == null) messageApi = Wearable.getMessageApi(app);
        return messageApi;
    }

    Task<List<Node>> nodes() {
        return nodeApi().getConnectedNodes();
    }

    Task<Permission[]> requestPermission(String id) {
        if (authApi == null) authApi = Wearable.getAuthApi(app);
        return authApi.requestPermission(id, Permission.DEVICE_MANAGER, Permission.NOTIFY);
    }

    Task<Void> launch(String id) {
        return nodeApi().launchWearApp(id, "/pages/index");
    }

    Task<Void> listen(String id, OnMessageReceivedListener listener) {
        return messageApi().addListener(id, listener);
    }

    Task<Void> remove(String id) {
        return messageApi().removeListener(id);
    }

    Task<Void> send(String id, byte[] frame) {
        return messageApi().sendMessage(id, frame);
    }

    interface Result<T> {
        void done(T value, String error);
    }

    /** 普通调用超时后忽略迟到回调；注册生命周期操作则必须等待 SDK 实际结算。 */
    final <T> void call(long timeout, Supplier<Task<T>> start, Result<T> callback) {
        callInternal(timeout, start, null, callback);
    }

    final <T> void callUntilSettled(long timeout, Supplier<Task<T>> start,
                                    Runnable onTimeout, Result<T> callback) {
        callInternal(timeout, start, onTimeout, callback);
    }

    private <T> void callInternal(long timeout, Supplier<Task<T>> start,
                                  Runnable onTimeout, Result<T> callback) {
        class Attempt implements Runnable {
            boolean finished;
            void complete(T value, String error) {
                if (finished) return;
                finished = true;
                cancel(this);
                callback.done(value, error);
            }
            public void run() {
                if (finished) return;
                if (onTimeout == null) complete(null, "SDK timeout");
                else onTimeout.run(); // 未获回调不代表 SDK 已取消操作，继续等待唯一结算。
            }
        }
        Attempt attempt = new Attempt();
        postDelayed(attempt, timeout);
        try {
            Task<T> task = start.get();
            if (task == null) {
                post(() -> attempt.complete(null, "SDK 返回 null"));
                return;
            }
            task.addOnSuccessListener(value -> post(() -> attempt.complete(value, null)));
            task.addOnFailureListener(e -> post(() -> attempt.complete(null, String.valueOf(e))));
        } catch (Throwable error) {
            post(() -> attempt.complete(null, String.valueOf(error)));
        }
    }
}

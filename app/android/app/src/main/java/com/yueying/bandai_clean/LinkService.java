package com.yueying.bandai_clean;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;

import com.yueying.bandai_clean.core.Outbox;

import org.json.JSONArray;
import org.json.JSONObject;

/**
 * 常驻后台的前台服务。
 *
 * 手环发来的 chat_req 是 XMS 的 binder 回调，App 被切到后台后如果没有前台服务，
 * 进程会被系统回收，手环那边就一直没有回复（原版 BandAI 也是这么做的：
 * 一条常驻通知 + 停止按钮）。
 *
 * 这里只负责「别被杀死」，SDK 链路本身在 XmsLink 单例里，界面起来时读同一份状态。
 */
public final class LinkService extends Service {

    public static final String ACTION_START = "com.yueying.bandai_clean.START";
    public static final String ACTION_STOP = "com.yueying.bandai_clean.STOP";

    private static final String CHANNEL = "bandai_link";
    private static final int NOTIFY_ID = 0x8A31;

    private XmsLink link;
    private XmsLink.Sink sink;
    private NotificationManager nm;
    private Handler ticker;
    private Runnable tickRun;

    /** 链路体检间隔：20 秒。只在后台服务里跑，界面不在也不会断链。 */
    private static final long TICK_MS = 20000L;

    @Override
    public void onCreate() {
        super.onCreate();
        nm = (NotificationManager) getSystemService(Context.NOTIFICATION_SERVICE);
        createChannel();
        link = XmsLink.get(this);
        sink = new XmsLink.Sink() {
            public void onState(JSONObject state) {
                // 状态变化顺手刷新通知，用户下拉就能看到今天过了几次
                updateNotification(state);
            }

            public void onLog(String line) {
            }
        };
        link.addSink(sink);

        // 常驻体检：没设备就重拉、注册掉了就重注册、手环不回话就 ping，
        // 积压的回答顺手补发（XmsLink.tick 内部按状态决定做哪些）
        ticker = new Handler(Looper.getMainLooper());
        tickRun = new Runnable() {
            public void run() {
                try {
                    link.tick();
                } catch (Throwable ignored) {
                }
                if (ticker != null) ticker.postDelayed(this, TICK_MS);
            }
        };
        ticker.postDelayed(tickRun, 3000L);
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        String action = intent == null ? ACTION_START : intent.getAction();
        if (ACTION_STOP.equals(action)) {
            link.setAutoListen(false);
            link.stopListen();
            stopForegroundCompat();
            stopSelf();
            return START_NOT_STICKY;
        }
        startForegroundCompat(buildNotification(null));
        link.ensureStarted();
        // 上次没送出去的回答，服务一起来就补
        Outbox.flush(this);
        return START_STICKY;
    }

    @Override
    public void onDestroy() {
        if (ticker != null) {
            ticker.removeCallbacksAndMessages(null);
            ticker = null;
        }
        if (link != null && sink != null) link.removeSink(sink);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    // ---------- 通知 ----------

    private void createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || nm == null) return;
        NotificationChannel ch = new NotificationChannel(
                CHANNEL, "手环代理", NotificationManager.IMPORTANCE_LOW);
        ch.setDescription("保持手环的提问能被自动回答");
        ch.setShowBadge(false);
        nm.createNotificationChannel(ch);
    }

    private Notification buildNotification(JSONObject state) {
        String provider = providerName();
        String device = state == null ? "" : state.optString("nodeName", "");
        String title = "BandAI 在后台待命";
        StringBuilder text = new StringBuilder();
        if (!device.isEmpty()) text.append(device);
        if (!provider.isEmpty()) {
            if (text.length() > 0) text.append(" · ");
            text.append(provider);
        }
        if (state != null) {
            boolean listening = state.optBoolean("listening", false);
            int heals = state.optInt("heals", 0);
            String ls = listening ? "链路正常" : "链路重连中";
            if (heals > 0) ls += " · 自愈" + heals + " 次";
            if (text.length() > 0) text.append(" · ");
            text.append(ls);
        }
        if (text.length() == 0) text.append("手环发来的问题会自动回答");
        else text.append(" · 提问自动回答");

        PendingIntent open = PendingIntent.getActivity(
                this, 0, new Intent(this, MainActivity.class),
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Intent stop = new Intent(this, LinkService.class).setAction(ACTION_STOP);
        PendingIntent stopPi = PendingIntent.getService(
                this, 1, stop, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);

        Notification.Builder b = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                ? new Notification.Builder(this, CHANNEL)
                : new Notification.Builder(this);
        b.setSmallIcon(android.R.drawable.stat_notify_sync)
                .setContentTitle(title)
                .setContentText(text.toString())
                .setContentIntent(open)
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .addAction(new Notification.Action.Builder(
                        android.R.drawable.ic_menu_close_clear_cancel, "停止", stopPi).build());
        return b.build();
    }

    private void updateNotification(JSONObject state) {
        if (nm == null) return;
        try {
            nm.notify(NOTIFY_ID, buildNotification(state));
        } catch (Throwable ignored) {
        }
    }

    private void startForegroundCompat(Notification n) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFY_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC);
            } else {
                startForeground(NOTIFY_ID, n);
            }
        } catch (Throwable t) {
            try {
                startForeground(NOTIFY_ID, n);
            } catch (Throwable ignored) {
            }
        }
    }

    private void stopForegroundCompat() {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                stopForeground(STOP_FOREGROUND_REMOVE);
            } else {
                stopForeground(true);
            }
        } catch (Throwable ignored) {
        }
    }

    private String providerName() {
        try {
            SharedPreferences sp = getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE);
            JSONArray arr = new JSONArray(sp.getString("providers", "[]"));
            int def = sp.getInt("default", 0);
            if (def < 0 || def >= arr.length()) def = 0;
            JSONObject p = arr.optJSONObject(def);
            if (p == null) return "";
            String name = p.optString("name", "");
            return name.isEmpty() ? p.optString("model", "") : name;
        } catch (Throwable t) {
            return "";
        }
    }

    // ---------- 静态启停 ----------

    public static void start(Context ctx) {
        try {
            Intent i = new Intent(ctx, LinkService.class).setAction(ACTION_START);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.startForegroundService(i);
            } else {
                ctx.startService(i);
            }
        } catch (Throwable ignored) {
        }
    }

    public static void stop(Context ctx) {
        try {
            ctx.stopService(new Intent(ctx, LinkService.class));
        } catch (Throwable ignored) {
        }
    }
}

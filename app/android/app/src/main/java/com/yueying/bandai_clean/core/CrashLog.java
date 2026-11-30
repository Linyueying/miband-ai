package com.yueying.bandai_clean.core;

import android.content.Context;

import java.io.PrintWriter;
import java.io.StringWriter;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

/** 捕获未处理异常并落盘，下次打开设置页能看到崩溃栈（没有 adb 时的唯一手段）。 */
public final class CrashLog {

    private static final String PREF = "bandai_cfg";
    private static final String K = "crash_log";
    private static boolean installed;

    public static void install(final Context ctx) {
        if (installed || ctx == null) return;
        installed = true;
        final Thread.UncaughtExceptionHandler prev = Thread.getDefaultUncaughtExceptionHandler();
        Thread.setDefaultUncaughtExceptionHandler(new Thread.UncaughtExceptionHandler() {
            public void uncaughtException(Thread t, Throwable e) {
                try {
                    StringWriter sw = new StringWriter();
                    e.printStackTrace(new PrintWriter(sw));
                    String s = "[" + new SimpleDateFormat("MM-dd HH:mm:ss", Locale.US).format(new Date()) + "] "
                            + t.getName() + "\n" + sw.toString();
                    if (s.length() > 3500) s = s.substring(0, 3500);
                    ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().putString(K, s).commit();
                } catch (Throwable ignored) {
                }
                if (prev != null) prev.uncaughtException(t, e);
            }
        });
    }

    public static String last(Context ctx) {
        try {
            return ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).getString(K, "");
        } catch (Throwable t) {
            return "";
        }
    }

    public static void clear(Context ctx) {
        try {
            ctx.getSharedPreferences(PREF, Context.MODE_PRIVATE).edit().remove(K).apply();
        } catch (Throwable ignored) {
        }
    }

    private CrashLog() {
    }
}

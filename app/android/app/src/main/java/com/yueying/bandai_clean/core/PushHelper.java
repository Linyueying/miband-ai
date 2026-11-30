package com.yueying.bandai_clean.core;

import android.content.Context;

import com.yueying.bandai_clean.XmsLink;

/**
 * 把一帧 JSON 推给手表端（chat_res / config / hello_ack 都走这里）。
 *
 * 以前是纯反射（当年类名只能从宿主 dex 里捞），现在编译期就有 SDK 的类，
 * 直接交给 XmsLink 统一发送：一条链路、一个 nodeId，不会出现两份 SDK 实例。
 */
public final class PushHelper {

    public interface Callback {
        void done(boolean ok, String msg);
    }

    public static void pushConfig(final Context ctx, final String json, final Callback cb) {
        pushRaw(ctx, json, cb);
    }

    /** 通用推送：任意 JSON 发给手表。 */
    public static void pushRaw(final Context ctx, final String json, final Callback cb) {
        XmsLink.send(ctx, json, cb);
    }

    private PushHelper() {
    }
}

package com.yueying.bandai_clean;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

/**
 * 开机 / 覆盖升级后把常驻服务拉起来。
 * 用户关掉「后台常驻」就不再自动起，尊重这个开关。
 */
public final class BootReceiver extends BroadcastReceiver {

    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null) return;
        SharedPreferences sp = context.getSharedPreferences("bandai_cfg", Context.MODE_PRIVATE);
        if (!sp.getBoolean("auto_listen", true)) return;
        LinkService.start(context.getApplicationContext());
    }
}

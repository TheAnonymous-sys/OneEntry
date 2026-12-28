package com.dexterous.flutterlocalnotifications;

import android.app.Activity;
import android.app.ActivityManager;
import android.app.Application;
import android.app.KeyguardManager;
import android.app.NotificationManager;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Bundle;
import android.os.PowerManager;
import android.service.notification.StatusBarNotification;
import java.text.SimpleDateFormat;
import java.util.Date;
import java.util.Locale;

// Included only in the diagnostic APK. Never store notification content or intents.
final class OneEntryTrace implements Application.ActivityLifecycleCallbacks {
  private static final String FILE = "oneentry_alarm_trace";
  private static final long WINDOW = 48L * 60 * 60 * 1000;
  private static final int LIMIT = 64;
  private static boolean installed;
  private static boolean foreground;
  private final Class<?> owner;

  private OneEntryTrace(Activity activity) {
    owner = activity.getClass();
  }

  static synchronized void attach(Activity activity) {
    if (installed) return;
    activity.getApplication().registerActivityLifecycleCallbacks(new OneEntryTrace(activity));
    installed = true;
    write(activity, "应用界面启动");
    processState(activity);
  }

  public void onActivityResumed(Activity a) {
    if (a.getClass() != owner) return;
    foreground = true;
    write(a, "进入前台");
  }

  public void onActivityPaused(Activity a) {
    if (a.getClass() != owner) return;
    foreground = false;
    write(a, "界面暂停");
  }

  public void onActivityCreated(Activity a, Bundle state) {}
  public void onActivityStarted(Activity a) {}
  public void onActivityStopped(Activity a) {}
  public void onActivitySaveInstanceState(Activity a, Bundle state) {}
  public void onActivityDestroyed(Activity a) {}

  private static String time(long ms) {
    return new SimpleDateFormat("MM-dd HH:mm:ss.SSS", Locale.ROOT).format(new Date(ms));
  }

  private static SharedPreferences prefs(Context c) {
    return c.getSharedPreferences(FILE, Context.MODE_PRIVATE);
  }

  private static String kind(int id) {
    switch (id) {
      case 4100: return "每日";
      case 3198: return "两分钟";
      case 3199: return "即时";
      default: return null;
    }
  }

  static synchronized boolean enabled(Context c) {
    try {
      SharedPreferences store = prefs(c);
      long until = store.getLong("until", 0L);
      long remaining = until - System.currentTimeMillis();
      if (remaining > 0 && remaining <= WINDOW) return true;
      if (store.contains("until") || store.contains("lines")) store.edit().clear().apply();
    } catch (RuntimeException ignored) {}
    return false;
  }

  static synchronized void start(Context c) {
    if (enabled(c)) return;
    prefs(c).edit().clear().putLong("until", System.currentTimeMillis() + WINDOW).apply();
    write(c, "已开启 48 小时记录");
    boot(c);
  }

  // Compare across process deaths without disclosing a device's boot count.
  private static void boot(Context c) {
    if (android.os.Build.VERSION.SDK_INT < 24 || !enabled(c)) return;
    try {
      int current = android.provider.Settings.Global.getInt(
          c.getContentResolver(), android.provider.Settings.Global.BOOT_COUNT, -1);
      if (current < 0) return;
      int prior = prefs(c).getInt("boot", -1);
      if (prior >= 0) write(c, prior == current ? "系统启动次数未变" : "期间设备有重启");
      prefs(c).edit().putInt("boot", current).apply();
    } catch (RuntimeException ignored) {}
  }

  private static void processState(Context c) {
    if (!enabled(c)) return;
    boot(c);
    try {
      ActivityManager manager = c.getSystemService(ActivityManager.class);
      if (android.os.Build.VERSION.SDK_INT >= 28) {
        write(c, "系统后台限制标记 · " + (manager.isBackgroundRestricted() ? "是" : "否"));
      }
      if (android.os.Build.VERSION.SDK_INT >= 35) {
        for (android.app.ApplicationStartInfo info : manager.getHistoricalProcessStartReasons(6)) {
          if (info.getPid() == android.os.Process.myPid()) {
            write(c, "停止后首次进程启动 · " + (info.wasForceStopped() ? "是" : "否"));
            return;
          }
        }
      }
      write(c, "停止后首次进程启动 · 未知");
    } catch (RuntimeException ignored) {
      write(c, "停止后首次进程启动 · 未知");
    }
  }

  static void restored(Context c, String action) {
    if (!enabled(c)) return;
    String cause = android.content.Intent.ACTION_BOOT_COMPLETED.equals(action)
        ? "BOOT_COMPLETED" : android.content.Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)
        ? "应用更新" : "快速启动";
    write(c, "恢复广播 · " + cause);
    processState(c);
  }

  private static synchronized void write(Context c, String message) {
    try {
      if (!enabled(c)) return;
      SharedPreferences store = prefs(c);
      String line = time(System.currentTimeMillis()) + "  " + message;
      String old = store.getString("lines", "");
      StringBuilder log = new StringBuilder(line);
      int count = 1;
      for (String row : old.split("\n")) {
        if (count >= LIMIT || row.isEmpty()) break;
        log.append('\n').append(row);
        count++;
      }
      store.edit().putString("lines", log.toString()).apply();
    } catch (RuntimeException ignored) {
      // Diagnostics must not prevent alarm dispatch.
    }
  }

  static void note(Context c, Integer id, String event) {
    if (id == null || kind(id) == null) return;
    write(c, kind(id) + " · " + event);
  }

  static void scheduled(Context c, Integer id, long due, Object mode, boolean restoring) {
    if (id == null || kind(id) == null) return;
    String label = String.valueOf(mode);
    switch (label) {
      case "inexactAllowWhileIdle": label = "普通"; break;
      case "exactAllowWhileIdle": label = "精确"; break;
      case "alarmClock": label = "系统"; break;
    }
    String source = restoring ? "恢复重排 · " : "";
    if (restoring && due < System.currentTimeMillis()) source += "计划已过期 · ";
    note(c, id, source + label + "闹钟已安排 → " + time(due));
  }

  // Last daily submission is status metadata, independent of opt-in trace lines.
  static void submitted(Context c, int id, long started) {
    if (id == 4100) {
      try {
        c.getSharedPreferences("oneentry_delivery", Context.MODE_PRIVATE)
            .edit().putLong("submitted", started).apply();
      } catch (RuntimeException ignored) {}
    }
    note(c, id, "通知提交已返回");
  }

  static void receive(Context c, int id, long due) {
    if (kind(id) == null) return;
    String state = foreground ? "前台" : "未在前台";
    try {
      PowerManager power = (PowerManager) c.getSystemService(Context.POWER_SERVICE);
      KeyguardManager keyguard = (KeyguardManager) c.getSystemService(Context.KEYGUARD_SERVICE);
      state += power.isInteractive() ? " · 亮屏" : " · 息屏";
      if (keyguard.isKeyguardLocked()) state += " · 锁屏";
      if (android.os.Build.VERSION.SDK_INT >= 23 && power.isDeviceIdleMode()) state += " · 休眠";
    } catch (RuntimeException ignored) {}
    long late = System.currentTimeMillis() - due;
    if (due > 0) state += " · 计划 " + time(due) + " · 相差 " + late + "ms";
    note(c, id, "收到闹钟 · " + state);
  }

  static synchronized String read(Context c) {
    if (!enabled(c)) return "";
    StringBuilder status = new StringBuilder();
    try {
      if (android.os.Build.VERSION.SDK_INT >= 23) {
        NotificationManager manager =
            (NotificationManager) c.getSystemService(Context.NOTIFICATION_SERVICE);
        for (StatusBarNotification n : manager.getActiveNotifications()) {
          String label = kind(n.getId());
          if (label != null) {
            status.append(label).append(" · 通知栏发布时间 ").append(time(n.getPostTime())).append('\n');
          }
        }
      }
    } catch (RuntimeException ignored) {}
    return status.append(prefs(c).getString("lines", "")).toString().trim();
  }

  static synchronized void clear(Context c) {
    prefs(c).edit().clear().apply();
  }
}

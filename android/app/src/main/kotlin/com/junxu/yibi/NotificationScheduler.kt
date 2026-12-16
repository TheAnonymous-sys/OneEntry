package com.junxu.yibi

import android.app.AlarmManager
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import java.util.Calendar
import java.util.TimeZone

object NotificationScheduler {
    const val ACTION_DAILY = "com.junxu.yibi.DAILY_REMINDER"
    const val ACTION_DAILY_FALLBACK = "com.junxu.yibi.DAILY_REMINDER_FALLBACK"
    const val ACTION_RECURRING = "com.junxu.yibi.RECURRING_REMINDER"
    const val CHANNEL_ID = "ledger_reminders"
    private const val PREFS = "oneentry_reminders"

    private const val DAILY_BASE = 2110
    private const val FIRST_DAILY = "first_daily_at"

    fun createChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java)
        val channel = NotificationChannel(CHANNEL_ID, "记账提醒", NotificationManager.IMPORTANCE_DEFAULT).apply {
            description = "每日记账与周期账目提醒"
            enableVibration(true)
        }
        manager.createNotificationChannel(channel)
    }

    fun notificationsEnabled(context: Context): Boolean {
        val manager = context.getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N && !manager.areNotificationsEnabled()) {
            return false
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = manager.getNotificationChannel(CHANNEL_ID)
            if (channel != null && channel.importance == NotificationManager.IMPORTANCE_NONE) {
                return false
            }
        }
        return true
    }

    fun canScheduleExactAlarms(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms()
    }

    fun scheduleRecurringCheck(context: Context) {
        val alarm = context.getSystemService(AlarmManager::class.java)
        val pending = pendingIntent(context, ACTION_RECURRING, 2102)
        alarm.cancel(pending)
        setOneShot(alarm, nextTime(8, 0), pending)
    }

    fun scheduleDaily(context: Context, enabled: Boolean, hour: Int, minute: Int) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val h = hour.coerceIn(0, 23)
        val m = minute.coerceIn(0, 59)
        val unchanged = prefs.getBoolean("daily_enabled", false) &&
            prefs.getInt("daily_hour", -1) == h && prefs.getInt("daily_minute", -1) == m
        val editor = prefs.edit()
            .putBoolean("daily_enabled", enabled)
            .putInt("daily_hour", h)
            .putInt("daily_minute", m)
        val alarm = context.getSystemService(AlarmManager::class.java)
        // Retire the pre-upgrade single alarm. The backup keeps its original identity.
        alarm.cancel(pendingIntent(context, ACTION_DAILY, 2101))
        val fallback = pendingIntent(context, ACTION_DAILY_FALLBACK, 2103)
        if (!enabled) {
            editor.remove(FIRST_DAILY).remove("next_daily_at").apply()
            alarm.cancel(fallback)
            repeat(DailyReminderPlan.DAYS) { index ->
                alarm.cancel(pendingIntent(context, ACTION_DAILY, DAILY_BASE + index))
            }
            return
        }

        val plan = DailyReminderPlan(System.currentTimeMillis(), h, m, TimeZone.getDefault())
        val firstAt = if (unchanged) {
            prefs.getLong(FIRST_DAILY, prefs.getLong("next_daily_at", plan.nextAt))
                .coerceIn(1L, plan.nextAt)
        } else {
            plan.nextAt
        }
        val backupAt = plan.backupAt(
            firstAt,
            prefs.getLong("last_daily_shown_at", 0L),
            prefs.getLong("last_daily_triggered_at", 0L),
        )
        editor.putLong(FIRST_DAILY, firstAt)
            .putLong("next_daily_at", minOf(plan.nextAt, backupAt))
            .apply()

        // A repeating, non-exact backup survives a missed primary and loss of exact
        // alarm access. Re-anchor it to local time whenever we replenish the week.
        alarm.setInexactRepeating(
            AlarmManager.RTC_WAKEUP,
            backupAt,
            AlarmManager.INTERVAL_DAY,
            fallback,
        )
        // Stable weekday identities replace matching alarms without clearing the
        // remaining week first. No single broadcast has to keep the chain alive.
        repeat(DailyReminderPlan.DAYS) { index ->
            setOneShot(
                alarm,
                plan.primaryAt(index),
                pendingIntent(context, ACTION_DAILY, DAILY_BASE + index),
            )
        }
    }

    fun handleDaily(context: Context, postNotification: () -> Boolean) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        if (!prefs.getBoolean("daily_enabled", false)) return
        val hour = prefs.getInt("daily_hour", 20)
        val minute = prefs.getInt("daily_minute", 0)
        val now = System.currentTimeMillis()
        val plan = DailyReminderPlan(now, hour, minute, TimeZone.getDefault())
        val firstAt = prefs.getLong(FIRST_DAILY, prefs.getLong("next_daily_at", 0L))
        try {
            if (!plan.shouldDeliver(firstAt, prefs.getLong("last_daily_shown_at", 0L))) return
            val shown = postNotification()
            // A duplicate is not a failed delivery. Only real attempts change status.
            prefs.edit()
                .putLong("last_daily_triggered_at", now)
                .apply {
                    if (shown) putLong("last_daily_shown_at", now)
                }
                .apply()
        } finally {
            scheduleDaily(context, true, hour, minute)
        }
    }

    fun dailyStatus(context: Context): Map<String, Long> {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return mapOf(
            "nextAt" to prefs.getLong("next_daily_at", 0L),
            "lastTriggeredAt" to prefs.getLong("last_daily_triggered_at", 0L),
            "lastShownAt" to prefs.getLong("last_daily_shown_at", 0L),
        )
    }

    fun reschedule(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        scheduleDaily(
            context,
            prefs.getBoolean("daily_enabled", false),
            prefs.getInt("daily_hour", 20),
            prefs.getInt("daily_minute", 0),
        )
        scheduleRecurringCheck(context)
    }

    private fun pendingIntent(context: Context, action: String, requestCode: Int): PendingIntent {
        val intent = Intent(context, ReminderReceiver::class.java).setAction(action)
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    private fun setOneShot(alarm: AlarmManager, triggerAtMillis: Long, pending: PendingIntent) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarm.canScheduleExactAlarms()) {
            try {
                alarm.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pending)
                return
            } catch (_: SecurityException) {
                // Keep scheduling even if the device refuses exact delivery.
            }
        }
        alarm.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAtMillis, pending)
    }

    private fun nextTime(hour: Int, minute: Int): Long {
        val now = Calendar.getInstance()
        val next = Calendar.getInstance().apply {
            set(Calendar.HOUR_OF_DAY, hour.coerceIn(0, 23))
            set(Calendar.MINUTE, minute.coerceIn(0, 59))
            set(Calendar.SECOND, 0)
            set(Calendar.MILLISECOND, 0)
            if (!after(now)) add(Calendar.DAY_OF_YEAR, 1)
        }
        return next.timeInMillis
    }
}

package com.junxu.yibi;

import java.util.Calendar;
import java.util.Locale;
import java.util.TimeZone;

/** Local wall-clock slots shared by the alarm receiver and startup/boot recovery. */
public final class DailyReminderPlan {
    public static boolean recurringDue(Calendar anchor, Calendar today, String frequency) {
        int year = today.get(Calendar.YEAR);
        if (year < anchor.get(Calendar.YEAR) ||
                (year == anchor.get(Calendar.YEAR) &&
                 today.get(Calendar.DAY_OF_YEAR) < anchor.get(Calendar.DAY_OF_YEAR))) return false;
        int day = Math.min(anchor.get(Calendar.DAY_OF_MONTH), today.getActualMaximum(Calendar.DAY_OF_MONTH));
        switch (frequency) {
            case "day": return true;
            case "week": return anchor.get(Calendar.DAY_OF_WEEK) == today.get(Calendar.DAY_OF_WEEK);
            case "month": return today.get(Calendar.DAY_OF_MONTH) == day;
            case "year": return anchor.get(Calendar.MONTH) == today.get(Calendar.MONTH)
                    && today.get(Calendar.DAY_OF_MONTH) == day;
            default: return false;
        }
    }

    public static final int DAYS = 7;
    private static final long BACKUP_DELAY = 10 * 60_000L;
    private static final long RECOVERY_WINDOW = 60 * 60_000L;

    public final long dueAt;
    public final long nextAt;
    private final long now;
    private final long[] byWeekday = new long[DAYS];

    public DailyReminderPlan(long now, int hour, int minute, TimeZone zone) {
        this.now = now;
        Calendar day = Calendar.getInstance(zone, Locale.US);
        day.setTimeInMillis(now);
        day.set(Calendar.HOUR_OF_DAY, 12);
        day.set(Calendar.MINUTE, 0);
        day.set(Calendar.SECOND, 0);
        day.set(Calendar.MILLISECOND, 0);

        // Start from noon each day so a DST gap does not move all subsequent alarms.
        long today = at(day, hour, minute);
        if (today > now) day.add(Calendar.DATE, -1);
        dueAt = at(day, hour, minute);
        long first = 0;
        for (int i = 0; i < DAYS; i++) {
            day.add(Calendar.DATE, 1);
            long time = at(day, hour, minute);
            if (i == 0) first = time;
            byWeekday[day.get(Calendar.DAY_OF_WEEK) - Calendar.SUNDAY] = time;
        }
        nextAt = first;
    }

    private static long at(Calendar day, int hour, int minute) {
        Calendar slot = (Calendar) day.clone();
        slot.set(Calendar.HOUR_OF_DAY, hour);
        slot.set(Calendar.MINUTE, minute);
        return slot.getTimeInMillis();
    }

    public long primaryAt(int weekdayIndex) {
        return byWeekday[weekdayIndex];
    }

    // At 00:05 a 23:55 reminder still belongs to yesterday's scheduled slot.
    public boolean shouldDeliver(long firstAt, long lastShownAt) {
        return firstAt > 0 && dueAt >= firstAt && (lastShownAt < dueAt || lastShownAt > now);
    }

    public long backupAt(long firstAt, long lastShownAt, long lastTriggeredAt) {
        if (shouldDeliver(firstAt, lastShownAt)) {
            if (now < dueAt + BACKUP_DELAY) return dueAt + BACKUP_DELAY;
            // Reopening after a delayed/missed alarm must not erase the outstanding
            // retry. Bound recovery, and never spin on a blocked notification.
            if (now < dueAt + RECOVERY_WINDOW && lastTriggeredAt < dueAt) return now;
        }
        return nextAt + BACKUP_DELAY;
    }
}

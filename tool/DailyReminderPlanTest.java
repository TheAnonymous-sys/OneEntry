package com.junxu.yibi;

import java.time.LocalDateTime;
import java.time.ZoneId;
import java.util.Arrays;
import java.util.Calendar;
import java.util.TimeZone;

// Run from the repo root with a JDK, no Android device or Flutter SDK needed:
// javac -d /tmp/oneentry-tests android/app/src/main/java/com/junxu/yibi/DailyReminderPlan.java tool/DailyReminderPlanTest.java
// java -cp /tmp/oneentry-tests com.junxu.yibi.DailyReminderPlanTest
public final class DailyReminderPlanTest {
    private static final TimeZone ZONE = TimeZone.getTimeZone("Asia/Shanghai");
    private static final long MIN = 60_000L;
    private static final long DAY = 1440 * MIN;

    private static long time(String local) {
        return LocalDateTime.parse(local).atZone(ZONE.toZoneId()).toInstant().toEpochMilli();
    }

    private static void check(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }

    private static DailyReminderPlan plan(long now) {
        return new DailyReminderPlan(now, 23, 55, ZONE);
    }

    private static void weekWithoutCallbacks(long first) {
        DailyReminderPlan initial = plan(first - MIN);
        long[] times = new long[7];
        for (int i = 0; i < 7; i++) times[i] = initial.primaryAt(i);
        Arrays.sort(times);
        for (int i = 0; i < 7; i++) {
            check(times[i] == first + i * DAY, "missing prebooked day " + i);
        }
        // The second primary works even if neither broadcast ran on day one.
        check(plan(times[1]).shouldDeliver(first, 0), "missed broadcast broke next day");
        check(plan(first + 9 * DAY + 10 * MIN).shouldDeliver(first, first),
                "independent backup cannot restart the schedule");
    }

    private static void consecutiveDays(long first) {
        long lastShown = 0;
        for (int day = 0; day < 60; day++) {
            long due = first + day * DAY;
            DailyReminderPlan primary = plan(due);
            DailyReminderPlan backup = plan(due + 10 * MIN);
            check(primary.nextAt == due + DAY, "next day drift");
            check(primary.dueAt == due && backup.dueAt == due, "midnight changed slot");
            check(primary.shouldDeliver(first, lastShown), "evening blocked on day " + day);
            if (day % 2 == 0) {
                lastShown = due;
                check(!backup.shouldDeliver(first, lastShown), "duplicate after midnight");
                check(primary.backupAt(first, lastShown, due) == due + DAY + 10 * MIN,
                        "successful primary retained redundant backup");
            } else {
                check(backup.shouldDeliver(first, lastShown), "missing primary not recovered");
                lastShown = due + 10 * MIN;
                check(!plan(lastShown + MIN).shouldDeliver(first, lastShown), "late duplicate");
            }
        }
    }

    private static void recoveryAndChanges(long first) {
        check(!plan(first - MIN).shouldDeliver(first, 0), "delivered early");
        check(!plan(first).shouldDeliver(0, 0), "delivered while disabled");
        check(!plan(first).shouldDeliver(first + DAY, 0), "old alarm after reconfiguration");
        DailyReminderPlan pending = plan(first + 5 * MIN);
        check(pending.backupAt(first, 0, first) == first + 10 * MIN, "lost failed retry");
        check(pending.backupAt(first, 0, 0) == first + 10 * MIN, "startup lost backup");
        DailyReminderPlan delayed = plan(first + 20 * MIN);
        check(delayed.backupAt(first, 0, 0) == first + 20 * MIN, "missed startup recovery");
        check(delayed.backupAt(first, 0, first + 20 * MIN) == first + DAY + 10 * MIN,
                "blocked notification retry loop");
        check(plan(first + 120 * MIN).backupAt(first, 0, 0) == first + DAY + 10 * MIN,
                "stale startup recovery");
        DailyReminderPlan changed = new DailyReminderPlan(first + MIN, 23, 58, ZONE);
        check(changed.nextAt == first + 3 * MIN, "changed time skipped");
        check(!changed.shouldDeliver(changed.nextAt, first), "stale broadcast after time change");
        check(new DailyReminderPlan(changed.nextAt, 23, 58, ZONE)
                .shouldDeliver(changed.nextAt, first), "new time blocked by previous success");
    }

    private static void daylightSaving() {
        ZoneId zone = ZoneId.of("America/New_York");
        for (String local : new String[]{"2026-03-06T12:00", "2026-10-30T12:00"}) {
            LocalDateTime start = LocalDateTime.parse(local);
            long now = start.atZone(zone).toInstant().toEpochMilli();
            DailyReminderPlan p = new DailyReminderPlan(now, 2, 30, TimeZone.getTimeZone(zone));
            long[] times = new long[7];
            for (int i = 0; i < 7; i++) times[i] = p.primaryAt(i);
            Arrays.sort(times);
            for (int i = 0; i < 7; i++) {
                long expected = start.plusDays(i + 1).withHour(2).withMinute(30)
                        .atZone(zone).toInstant().toEpochMilli();
                check(times[i] == expected, "DST drift on day " + i);
            }
        }
    }

    public static void main(String[] args) {
        Calendar anchor = Calendar.getInstance(ZONE);
        Calendar today = Calendar.getInstance(ZONE);
        anchor.set(2024, 1, 29);
        today.set(2024, 1, 22);
        for (String period : Arrays.asList("day", "week", "month", "year")) {
            check(!DailyReminderPlan.recurringDue(anchor, today, period), "before start");
        }
        today.set(2025, 1, 28);
        check(DailyReminderPlan.recurringDue(anchor, today, "year"), "short February");
        today.set(2028, 1, 28);
        check(!DailyReminderPlan.recurringDue(anchor, today, "year"), "early leap day");
        today.set(2028, 1, 29);
        check(DailyReminderPlan.recurringDue(anchor, today, "year"), "leap day");
        long first = time("2026-12-16T23:55");
        weekWithoutCallbacks(first);
        consecutiveDays(first);
        recoveryAndChanges(first);
        daylightSaving();
        System.out.println("DailyReminderPlan tests passed");
    }
}

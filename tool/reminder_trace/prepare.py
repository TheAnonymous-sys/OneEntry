"""Instrument a disposable copy of the pinned plugin in the trial CI checkout only."""
import json
from pathlib import Path
import shutil
from urllib.parse import urljoin, urlparse, unquote

config = Path(".dart_tool/package_config.json").resolve()
item, = (p for p in json.loads(config.read_text())["packages"]
         if p["name"] == "flutter_local_notifications")
source = Path(unquote(urlparse(urljoin(config.as_uri(), item["rootUri"])).path))
if source.name != "flutter_local_notifications-19.5.0":
    raise SystemExit("Review notification trace hooks before changing plugin version")
dest = Path(".trial_plugins/flutter_local_notifications")
override = Path("pubspec_overrides.yaml")
if override.exists() or dest.exists():
    raise SystemExit("Run in a clean disposable checkout")
shutil.copytree(source, dest, ignore=shutil.ignore_patterns("example", "build", ".dart_tool"))
java = dest / "android/src/main/java/com/dexterous/flutterlocalnotifications"
shutil.copyfile(Path(__file__).with_name("OneEntryTrace.java"), java / "OneEntryTrace.java")
plugin = java / "FlutterLocalNotificationsPlugin.java"
receiver = java / "ScheduledNotificationReceiver.java"


def patch(file, old, new):
    text = file.read_text()
    if text.count(old) != 1:
        raise SystemExit(f"Missing or ambiguous trace hook in {file.name}: {old[:52]}")
    file.write_text(text.replace(old, new))


def after(file, marker, extra):
    patch(file, marker, marker + "\n" + extra)


boot = java / "ScheduledNotificationBootReceiver.java"
patch(boot, "        FlutterLocalNotificationsPlugin.rescheduleNotifications(context);",
      """        OneEntryTrace.restored(context, action);
        FlutterLocalNotificationsPlugin.rescheduleNotifications(context);""")
after(plugin, "    switch (call.method) {", """      case "oneEntryStartTrace":
        OneEntryTrace.start(applicationContext);
        result.success(null);
        return;
      case "oneEntryTraceEnabled":
        result.success(OneEntryTrace.enabled(applicationContext));
        return;
      case "oneEntryReadTrace":
        result.success(OneEntryTrace.read(applicationContext));
        return;
      case "oneEntryClearTrace":
        OneEntryTrace.clear(applicationContext);
        result.success(null);
        return;""")
after(plugin, "  public void onAttachedToActivity(ActivityPluginBinding binding) {",
      "    OneEntryTrace.attach(binding.getActivity());")
after(plugin, "    cancelNotification(id, tag);",
      '    if (id != null && id == 4100) OneEntryTrace.note(applicationContext, id, "已取消");')
setup = "    setupAlarm(notificationDetails, alarmManager, epochMilli, pendingIntent);"
patch(plugin, setup, """    try {
      setupAlarm(notificationDetails, alarmManager, epochMilli, pendingIntent);
    } catch (RuntimeException failure) {
      OneEntryTrace.note(context, notificationDetails.id, "安排失败 · " + failure.getClass().getSimpleName());
      throw failure;
    }
    OneEntryTrace.scheduled(context, notificationDetails.id, epochMilli, notificationDetails.scheduleMode, !updateScheduledNotificationsCache);""")

# Carry only the numeric id so a decode failure is visible even before Gson runs.
start = "  private static void zonedScheduleNotification("
end = "  private static void scheduleNextRepeatingNotification("
text = plugin.read_text()
section = text[text.index(start):text.index(end, text.index(start))]
marker = "    Intent notificationIntent = new Intent(context, ScheduledNotificationReceiver.class);"
assert section.count(marker) == 1
patch(plugin, section, section.replace(marker, marker + """
    notificationIntent.putExtra("oneEntryTraceId", (int) notificationDetails.id);
    notificationIntent.putExtra("oneEntryPlanned", ZonedDateTime.of(
        LocalDateTime.parse(notificationDetails.scheduledDateTime),
        ZoneId.of(notificationDetails.timeZoneName)).toInstant().toEpochMilli());"""))
after(receiver, "  public void onReceive(final Context context, Intent intent) {",
      """    int traceId = intent.getIntExtra("oneEntryTraceId", -1);
    long planned = intent.getLongExtra("oneEntryPlanned", 0L);
    OneEntryTrace.receive(context, traceId, planned);""")
patch(receiver, "      NotificationDetails notificationDetails = gson.fromJson(notificationDetailsJson, type);",
      """      NotificationDetails notificationDetails;
      try {
        notificationDetails = gson.fromJson(notificationDetailsJson, type);
      } catch (RuntimeException failure) {
        OneEntryTrace.note(context, traceId, "解析失败 · " + failure.getClass().getSimpleName());
        throw failure;
      }""")
patch(receiver, "      FlutterLocalNotificationsPlugin.showNotification(context, notificationDetails);",
      """      String originalTitle = notificationDetails.title;
      try {
        if (traceId == 4100 && planned > 0 && System.currentTimeMillis() - planned >= 60000L) {
          notificationDetails.title = "记账提醒（延迟补发）";
        }
        FlutterLocalNotificationsPlugin.showNotification(context, notificationDetails);
      } catch (RuntimeException failure) {
        OneEntryTrace.note(context, traceId, "通知失败 · " + failure.getClass().getSimpleName());
        throw failure;
      } finally {
        notificationDetails.title = originalTitle;
      }""")
patch(plugin, "      notificationManagerCompat.notify(notificationDetails.id, notification);",
      """      long oneEntrySubmission = System.currentTimeMillis();
      notificationManagerCompat.notify(notificationDetails.id, notification);
      OneEntryTrace.submitted(context, notificationDetails.id, oneEntrySubmission);""")
override.write_text(f"dependency_overrides:\n  flutter_local_notifications:\n    path: {dest.as_posix()}\n")

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:timezone/timezone.dart';

class FakeNotificationDisplay() extends Fake implements FlutterLocalNotificationsPlugin {
  final Map<int, ActiveNotification> _activeNotifications = {};

  @override
  Future<void> show({
    required int id,
    String? title,
    String? body,
    NotificationDetails? notificationDetails,
    String? payload,
  }) {
    _activeNotifications[id] = ActiveNotification(
      id: id,
      title: title,
      body: body,
      payload: payload,
    );
    return Future.value();
  }

  /// The scheduled notifications, and when they're due.
  final Map<int, (PendingNotificationRequest, DateTime)> scheduled = {};

  @override
  Future<void> zonedSchedule({
    required int id,
    required TZDateTime scheduledDate,
    required NotificationDetails notificationDetails,
    required AndroidScheduleMode androidScheduleMode,
    String? title,
    String? body,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) {
    scheduled[id] = (
      PendingNotificationRequest(id, title, body, payload),
      DateTime.fromMillisecondsSinceEpoch(scheduledDate.millisecondsSinceEpoch),
    );
    return Future.value();
  }

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() =>
      Future.value([for (final (request, _) in scheduled.values) request]);

  @override
  Future<void> cancel({required int id, String? tag}) {
    _activeNotifications.remove(id);
    scheduled.remove(id);
    return Future.value();
  }

  @override
  Future<List<ActiveNotification>> getActiveNotifications() {
    return Future.value(_activeNotifications.values.toList());
  }
}

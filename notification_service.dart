import 'dart:math';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Local-only inactivity reminders. No server, Firebase, or paid service.
class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static Future<void>? _initialization;
  static const int inactivityNotificationId = 202;
  static const Duration defaultReminderDelay = Duration(hours: 2);

  static const List<Map<String, String>> _messages = [
    {
      'title': '🧩 Your next puzzle is waiting!',
      'body': 'Come back to SUPER BLOCK BLAST and beat your best score! 🚀',
    },
    {
      'title': '🔥 Ready for another round?',
      'body': 'Your blocks miss you! Jump back in and keep the streak alive. 💪',
    },
    {
      'title': '🏆 A new high score is calling!',
      'body': 'Take a quick break from the break — your next win awaits. ✨',
    },
    {
      'title': '🎮 Game time, champ!',
      'body': 'Open SUPER BLOCK BLAST and see how many lines you can clear! 🧩',
    },
    {
      'title': '🌟 The board is waiting for you',
      'body': 'A fresh challenge is just one tap away. Come play! 😎',
    },
    {
      'title': '💥 Can you beat your record?',
      'body': 'Come back for another satisfying block-blasting session! 🚀',
    },
    {
      'title': '👑 Champions make their next move',
      'body': 'Your next SUPER BLOCK BLAST challenge is ready. Let’s go! 🏆',
    },
    {
      'title': '⚡ Just one more round?',
      'body': 'Clear lines, relax, and chase that new high score! 🎯',
    },
  ];

  static Future<void> initialize() {
    return _initialization ??= _initializeOnce();
  }

  static Future<void> _initializeOnce() async {
    tz_data.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Kolkata'));

    const initializationSettings = InitializationSettings(
      android: AndroidInitializationSettings('@mipmap/ic_launcher'),
    );

    await _plugin.initialize(initializationSettings);

    final androidPlugin = _plugin.resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin>();
    await androidPlugin?.requestNotificationsPermission();
  }

  /// Cancel ID 202 when the player opens or resumes the game.
  static Future<void> cancelInactivityReminder() async {
    await initialize();
    await _plugin.cancel(inactivityNotificationId);
  }

  /// Schedule/reset ID 202 after the app goes to the background.
  /// Pass Duration(seconds: 20) temporarily to test, then use the default.
  static Future<void> scheduleInactivityReminder({
    Duration delay = defaultReminderDelay,
  }) async {
    await initialize();

    final message = _messages[Random().nextInt(_messages.length)];
    final scheduledAt = tz.TZDateTime.now(tz.local).add(delay);

    const notificationDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        'game_inactivity_reminders',
        'Game reminders',
        channelDescription:
            'Friendly reminders when you have not played SUPER BLOCK BLAST.',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      ),
    );

    await _plugin.zonedSchedule(
      inactivityNotificationId,
      message['title']!,
      message['body']!,
      scheduledAt,
      notificationDetails,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }
}

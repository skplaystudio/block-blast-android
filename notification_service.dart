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
  static const Duration defaultReminderDelay = Duration(minutes: 10);

  static List<Map<String, String>> _getMessagesForCurrentHour(int hour) {
    if (hour >= 6 && hour < 12) {
      return [
        {
          'title': 'Good Morning! ☀️ Ready to blast?',
          'body': 'Subah ka pehla puzzle solve karo aur apna high score set karo! 🧩',
        },
        {
          'title': 'Fresh Morning, Fresh Blocks! 🎮',
          'body': '😊 New levels await! Din ki shuruat ek quick match se karo.',
        },
        {
          'title': 'Wake up your brain! 🧠⚡',
          'body': '2 minute ka block challenge aapka wait kar raha hai!',
        },
      ];
    } else if (hour >= 12 && hour < 17) {
      return [
        {
          'title': 'Break time? ⚡',
          'body': 'Thoda relax karo aur Super Block Blast mein blocks clear karo!',
        },
        {
          'title': 'Bored ho rahe ho? 🎯',
          'body': 'Aao ek quick round khelein aur apna record todein! 🏆',
        },
        {
          'title': 'Afternoon Puzzle Challenge! 🧩',
          'body': 'Dekhte hain aaj aap kitne combos bana sakte ho! 🔥',
        },
      ];
    } else if (hour >= 17 && hour < 21) {
      return [
        {
          'title': 'Come back and play 🎮',
          'body': '😊 New levels await! Shaam ka best timepass ready hai.',
        },
        {
          'title': 'Beat your high score! 🏆',
          'body': 'Aaj ka top score abhi tak nahi bana—ek aur try maaro! 💥',
        },
        {
          'title': 'Evening Block Blast! 🌟',
          'body': 'Din bhar ki thakan bhulao aur ek fun round khelo!',
        },
      ];
    } else {
      return [
        {
          'title': 'Sone se pehle ek last round? 🌙🎮',
          'body': 'Apna aaj ka high score beat karke hi sona! 🏆',
        },
        {
          'title': 'Night Chill Mode 🧩✨',
          'body': 'Relaxing block puzzle aapka wait kar raha hai!',
        },
        {
          'title': 'Almost at a new record! 🔥',
          'body': 'Bas ek achha combo aur naya high score aapka!',
        },
      ];
    }
  }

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

  /// Cancel ID 202 whenever the player opens or resumes the game.
  static Future<void> cancelInactivityReminder() async {
    await initialize();
    await _plugin.cancel(inactivityNotificationId);
  }

  /// Schedule/reset ID 202 ten minutes after the app goes to the background.
  static Future<void> scheduleInactivityReminder({
    Duration delay = defaultReminderDelay,
  }) async {
    await initialize();

    final scheduledAt = tz.TZDateTime.now(tz.local).add(delay);
    // Choose the message for the time slot when the notification will appear.
    final messages = _getMessagesForCurrentHour(scheduledAt.hour);
    final message = messages[Random().nextInt(messages.length)];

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

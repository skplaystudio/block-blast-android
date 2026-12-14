import 'dart:math';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/data/latest_all.dart' as tz_data;
import 'package:timezone/timezone.dart' as tz;

/// Local-only daily reminders. No server, Firebase, or paid service.
class NotificationService {
  NotificationService._();

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  static Future<void>? _initialization;
  static Future<void> _operationQueue = Future<void>.value();
  static const int _firstDailyNotificationId = 300;

  // 12 reminders spread from 6:00 AM through 10:00 PM (Asia/Kolkata).
  static const List<List<int>> _dailyTimes = [
    [6, 0],
    [7, 27],
    [8, 55],
    [10, 22],
    [11, 49],
    [13, 16],
    [14, 44],
    [16, 11],
    [17, 38],
    [19, 5],
    [20, 33],
    [22, 0],
  ];

  static List<Map<String, String>> _getMessagesForHour(int hour) {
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

  /// Serialize schedule/cancel operations so a quick app resume cannot
  /// race a background scheduling request.
  static Future<void> _enqueue(Future<void> Function() action) {
    final next = _operationQueue.then((_) => action());
    _operationQueue = next.catchError((Object error) {
      // Keep the queue usable after a platform notification error.
    });
    return next;
  }

  /// Remove only this game's daily reminder alarms while the player is active.
  static Future<void> cancelDailyReminders() async {
    await initialize();
    await _enqueue(() async {
      for (var i = 0; i < _dailyTimes.length; i++) {
        await _plugin.cancel(_firstDailyNotificationId + i);
      }
    });
  }

  /// Schedule 12 repeating daily reminders while the app is in background.
  /// Android retains these alarms after the process is swiped away.
  static Future<void> scheduleDailyReminders() async {
    await initialize();
    await _enqueue(() async {

    final now = tz.TZDateTime.now(tz.local);
    const notificationDetails = NotificationDetails(
      android: AndroidNotificationDetails(
        'game_daily_reminders',
        'Daily game reminders',
        channelDescription:
            'Daily reminders to come back and play SUPER BLOCK BLAST.',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      ),
    );

    // Replace only this feature's IDs; do not cancel unrelated notifications.
    for (var i = 0; i < _dailyTimes.length; i++) {
      await _plugin.cancel(_firstDailyNotificationId + i);
    }

    for (var i = 0; i < _dailyTimes.length; i++) {
      final time = _dailyTimes[i];
      var scheduledAt = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        time[0],
        time[1],
      );

      // If today's time has passed, the next occurrence is tomorrow.
      if (!scheduledAt.isAfter(now)) {
        scheduledAt = scheduledAt.add(const Duration(days: 1));
      }

      final messages = _getMessagesForHour(time[0]);
      final message = messages[Random().nextInt(messages.length)];

      await _plugin.zonedSchedule(
        _firstDailyNotificationId + i,
        message['title']!,
        message['body']!,
        scheduledAt,
        notificationDetails,
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        uiLocalNotificationDateInterpretation:
            UILocalNotificationDateInterpretation.absoluteTime,
        matchDateTimeComponents: DateTimeComponents.time,
      );
    }
    });
  }
}

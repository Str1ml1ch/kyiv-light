import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/services.dart';

import 'schedule.dart';

class ScheduleNotifications {
  ScheduleNotifications._();

  static const _native = MethodChannel('com.kyivregion.kyiv_light/notifications');
  static bool _ready = false;

  static Future<void> initialize() async {
    if (!Platform.isAndroid) return;
    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onMessage.listen((message) async {
        final title = message.notification?.title;
        final body = message.notification?.body;
        if (title != null && body != null) {
          await _native.invokeMethod<void>('show', {'title': title, 'body': body});
        }
      });
      _ready = true;
    } on FirebaseException {
      // google-services.json is supplied locally for the Firebase project.
    } on PlatformException {
      // Keep the schedule app usable while Firebase is not configured.
    }
  }

  static Future<void> syncFavorite(String? group) async {
    if (!_ready) return;
    final messaging = FirebaseMessaging.instance;
    try {
      if (group == null) {
        for (final value in groups) {
          await messaging.unsubscribeFromTopic(_topic(value));
        }
        return;
      }
      final settings = await messaging.requestPermission(alert: true, sound: true, badge: false);
      if (settings.authorizationStatus == AuthorizationStatus.denied) return;
      for (final value in groups) {
        if (value != group) await messaging.unsubscribeFromTopic(_topic(value));
      }
      await messaging.subscribeToTopic(_topic(group));
    } on FirebaseException {
      // Firebase configuration or device messaging may not be available yet.
    } on PlatformException {
      // The app remains usable when the notification permission is unavailable.
    }
  }

  static String _topic(String group) => 'schedule_${group.replaceAll('.', '_')}';
}

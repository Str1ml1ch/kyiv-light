import 'dart:io' show Platform;

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'schedule.dart';

class ScheduleNotifications {
  ScheduleNotifications._();

  static const _native = MethodChannel('com.kyivregion.kyiv_light/notifications');
  static const _permissionPromptedKey = 'notification_permission_prompted';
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
    } on FirebaseException catch (error) {
      debugPrint('Firebase initialization failed: $error');
    } on PlatformException catch (error) {
      debugPrint('Firebase initialization failed: $error');
    }
  }

  static Future<void> requestPermissionOnFirstLaunch() async {
    if (!_ready) return;
    try {
      final preferences = await SharedPreferences.getInstance();
      if (preferences.getBool(_permissionPromptedKey) ?? false) return;

      await FirebaseMessaging.instance.requestPermission(
        alert: true,
        sound: true,
        badge: false,
      );
      if (!await preferences.setBool(_permissionPromptedKey, true)) {
        debugPrint('Could not save notification permission prompt state.');
      }
    } on FirebaseException catch (error) {
      debugPrint('Could not request notification permission: $error');
    } on PlatformException catch (error) {
      debugPrint('Could not request notification permission: $error');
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
      final settings = await messaging.getNotificationSettings();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
      for (final value in groups) {
        if (value != group) await messaging.unsubscribeFromTopic(_topic(value));
      }
      await messaging.subscribeToTopic(_topic(group));
    } on FirebaseException catch (error) {
      debugPrint('Could not sync notification topic: $error');
    } on PlatformException catch (error) {
      debugPrint('Could not sync notification topic: $error');
    }
  }

  static String _topic(String group) => 'schedule_${group.replaceAll('.', '_')}';
}

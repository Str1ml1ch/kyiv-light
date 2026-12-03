import 'dart:async';
import 'dart:convert';

import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const notificationApi = 'https://light-schedule-bzexa5bzb0ceath6.polandcentral-01.azurewebsites.net';
const fcmTokenKey = 'kyiv-light-fcm-token';
const notificationInstallKey = 'kyiv-light-install-id';

class NotificationService {
  NotificationService(this._messaging);

  final FirebaseMessaging _messaging;
  final http.Client _client = http.Client();
  Stream<String> get onRegistered => _messaging.onRegistered;

  Future<String?> requestPermissionAndToken() async {
    final settings = await _messaging.requestPermission(alert: true, badge: true, sound: true);
    if (settings.authorizationStatus == AuthorizationStatus.denied) return null;
    final tokenFuture = _messaging.onRegistered.first.timeout(const Duration(seconds: 30));
    await _messaging.register();
    try {
      return await tokenFuture;
    } on TimeoutException {
      return null;
    }
  }

  Future<void> sync(String token, List<String> groups) async {
    final prefs = await SharedPreferences.getInstance();
    var installId = prefs.getString(notificationInstallKey);
    if (installId == null) {
      installId = '${DateTime.now().millisecondsSinceEpoch}-${DateTime.now().microsecond}';
      await prefs.setString(notificationInstallKey, installId);
    }
    final response = await _client.post(
      Uri.parse('$notificationApi/api/subscriptions'),
      headers: const {'Content-Type': 'application/json'},
      body: jsonEncode({
        'token': token,
        'provider': 'fcm',
        'installId': installId,
        'groups': groups,
      }),
    );
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('HTTP ${response.statusCode}');
    }
  }

  void dispose() => _client.close();
}

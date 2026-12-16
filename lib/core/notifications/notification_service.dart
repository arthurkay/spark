import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/models/permission.dart';
import '../../core/models/form.dart';

const String _channelId = 'opencode_permission';
const String _channelName = 'Permission requests';
const String _sessionChannelId = 'opencode_session';
const String _sessionChannelName = 'Session updates';
const int _permissionNotificationId = 1;
const int _questionNotificationId = 2;
const int _sessionNotificationId = 3;
const int _sessionErrorNotificationId = 4;

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();

  void Function(String id, String sessionID)? _onTap;
  void Function(String route)? _onRouteTap;

  Future<void> init({
    required void Function(String id, String sessionID) onTap,
    void Function(String route)? onRouteTap,
  }) async {
    _onTap = onTap;
    _onRouteTap = onRouteTap;
    // flutter_local_notifications has no Windows/Linux implementation.
    if (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux) {
      _available = false;
      return;
    }
    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_notification',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: true,
      requestSoundPermission: true,
      requestBadgePermission: true,
    );
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
      macOS: darwinSettings,
    );
    try {
      await _plugin.initialize(
        settings,
        onDidReceiveNotificationResponse: _handleResponse,
      );
    } on Object catch (_) {
      _available = false;
    }
  }

  Future<void> requestPermission() async {
    if (!_available) return;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != AppLifecycleState.resumed) return;
    try {
      final android = _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >();
      await android?.requestNotificationsPermission();
    } on Object catch (_) {
      _available = false;
    }
  }

  bool _available = true;

  bool get available => _available;

  void _handleResponse(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null) return;
    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;
      final route = data['route'] as String?;
      if (route != null && route.isNotEmpty) {
        _onRouteTap?.call(route);
        return;
      }
      final id = (data['permissionID'] ?? data['formID'] ?? data['id'] ?? '')
          .toString();
      final sessionID = (data['sessionID'] ?? '').toString();
      if (id.isNotEmpty && sessionID.isNotEmpty) {
        _onTap?.call(id, sessionID);
      }
    } catch (_) {}
  }

  Future<void> showPermission(PermissionRequest permission) async {
    if (!_available) return;
    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: 'Confirmation requests from the SparkCode server',
      importance: Importance.high,
      priority: Priority.high,
      ticker: 'Confirmation required',
      icon: '@mipmap/ic_notification',
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    final title =
        permission.title ?? permission.type ?? 'Confirmation required';
    final body = permission.metadata.isNotEmpty
        ? permission.metadata.entries
              .map((e) => '${e.key}: ${e.value}')
              .join('\n')
        : 'Tap to review and respond.';
    await _plugin.show(
      _permissionNotificationId,
      title,
      body,
      details,
      payload: jsonEncode({
        'permissionID': permission.id,
        'sessionID': permission.sessionID,
      }),
    );
  }

  Future<void> cancelPermission() async {
    if (!_available) return;
    await _plugin.cancel(_permissionNotificationId);
  }

  Future<void> showForm(FormRequest form) async {
    if (!_available) return;
    final androidDetails = AndroidNotificationDetails(
      _channelId,
      _channelName,
      channelDescription: 'Questions from the SparkCode server',
      importance: Importance.high,
      priority: Priority.high,
      ticker: 'Question from assistant',
      icon: '@mipmap/ic_notification',
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    final firstField = form.fields.isNotEmpty ? form.fields.first : null;
    final title = form.isQuestion
        ? (firstField?.title ?? 'Question from assistant')
        : (form.title.isNotEmpty ? form.title : 'Input needed');
    final body =
        (form.isQuestion ? firstField?.description : null) ??
        firstField?.title ??
        'Tap to respond.';
    await _plugin.show(
      _questionNotificationId,
      title,
      body,
      details,
      payload: jsonEncode({'formID': form.id, 'sessionID': form.sessionID}),
    );
  }

  Future<void> cancelForm() async {
    if (!_available) return;
    await _plugin.cancel(_questionNotificationId);
  }

  Future<void> showSessionComplete(
    String sessionId,
    String title,
    String body,
  ) async {
    if (!_available) return;
    final androidDetails = AndroidNotificationDetails(
      _sessionChannelId,
      _sessionChannelName,
      channelDescription: 'Session activity updates',
      importance: Importance.high,
      priority: Priority.high,
      ticker: title,
      icon: '@mipmap/ic_notification',
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    await _plugin.show(
      _sessionNotificationId,
      title,
      body,
      details,
      payload: jsonEncode({
        'route': '/session/$sessionId',
        'sessionID': sessionId,
      }),
    );
  }

  Future<void> cancelSession() async {
    if (!_available) return;
    await _plugin.cancel(_sessionNotificationId);
  }

  Future<void> showSessionError(
    String sessionId,
    String title,
    String body,
  ) async {
    if (!_available) return;
    final androidDetails = AndroidNotificationDetails(
      _sessionChannelId,
      _sessionChannelName,
      channelDescription: 'Session activity updates',
      importance: Importance.high,
      priority: Priority.high,
      ticker: title,
      icon: '@mipmap/ic_notification',
    );
    const iosDetails = DarwinNotificationDetails(
      presentAlert: true,
      presentSound: true,
    );
    final details = NotificationDetails(
      android: androidDetails,
      iOS: iosDetails,
    );
    await _plugin.show(
      _sessionErrorNotificationId,
      title,
      body,
      details,
      payload: jsonEncode({
        'route': '/session/$sessionId',
        'sessionID': sessionId,
      }),
    );
  }

  Future<void> cancelSessionError() async {
    if (!_available) return;
    await _plugin.cancel(_sessionErrorNotificationId);
  }
}

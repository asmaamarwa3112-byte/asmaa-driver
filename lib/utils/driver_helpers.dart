import 'dart:async';
import 'dart:convert';
import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

class DriverHelpers {
  static const String defaultSupportWhatsapp = '01275232580';
  static const String defaultVodafoneCash = '01108575627';

  static final AudioPlayer _player = AudioPlayer();
  static final FlutterLocalNotificationsPlugin _notifs =
      FlutterLocalNotificationsPlugin();
  static Timer? _silentMinuteTimer;

  static Future<void> initNotifications() async {
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    const settings = InitializationSettings(android: androidInit);
    await _notifs.initialize(settings);

    const channel = AndroidNotificationChannel(
      'asmaa_driver_alerts_v1',
      'تنبيهات كابتن أسماء المصطفى',
      description: 'إشعارات الطلبات الجديدة والرسائل الفورية',
      importance: Importance.max,
      playSound: true,
      enableVibration: true,
    );
    await _notifs
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }

  static Future<void> showInstantNotification(String title, String body) async {
    try {
      await playAlert();
      const androidDetails = AndroidNotificationDetails(
        'asmaa_driver_alerts_v1',
        'تنبيهات كابتن أسماء المصطفى',
        importance: Importance.max,
        priority: Priority.high,
        playSound: true,
        enableVibration: true,
      );
      await _notifs.show(
        DateTime.now().millisecondsSinceEpoch ~/ 1000,
        title,
        body,
        const NotificationDetails(android: androidDetails),
      );
    } catch (_) {}
  }

  static Future<bool> hasMandatoryAlwaysLocation() async {
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) return false;
      final alwaysStatus = await Permission.locationAlways.status;
      return alwaysStatus.isGranted;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> requestMandatoryDriverPermissions() async {
    await [
      Permission.location,
      Permission.camera,
      Permission.microphone,
      Permission.notification,
      Permission.phone,
      Permission.ignoreBatteryOptimizations,
    ].request();

    final alwaysRes = await Permission.locationAlways.request();
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      await Geolocator.openLocationSettings();
      return false;
    }
    return alwaysRes.isGranted;
  }

  static Future<void> playClick() async {
    try {
      await SystemSound.play(SystemSoundType.click);
    } catch (_) {}
  }

  static Future<void> playAlert() async {
    try {
      await HapticFeedback.heavyImpact();
      await _player.play(AssetSource('alert.mp3'));
    } catch (_) {
      try {
        await SystemSound.play(SystemSoundType.alert);
      } catch (_) {}
    }
  }

  static Future<Position?> getCurrentPositionSafe() async {
    try {
      bool enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return null;
      return await Geolocator.getCurrentPosition(
        desiredAccuracy: LocationAccuracy.high,
      ).timeout(const Duration(seconds: 10));
    } catch (_) {
      return null;
    }
  }

  /// تتبع صامت كل دقيقة (60 ثانية) بدون أي إشعار علوي للكابتن
  static void startSilentMinuteTracker(String driverId) {
    if (driverId.isEmpty) return;
    _silentMinuteTimer?.cancel();

    Future<void> pushLoc() async {
      try {
        final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high,
        ).timeout(const Duration(seconds: 12));
        await FirebaseFirestore.instance.collection('drivers').doc(driverId).set({
          'lat': pos.latitude,
          'lng': pos.longitude,
          'lastSeen': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
      } catch (_) {}
    }

    pushLoc();
    _silentMinuteTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      pushLoc();
    });
  }

  /// تسجيل جدول أعمال الكابتن اليومي + إرسال ملخص فوري للمدير
  static Future<void> logDriverActivity({
    required String action,
    String? details,
    bool notifyAdmin = true,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final driverId = prefs.getString('driver_id') ?? '';
      final driverName = prefs.getString('driver_name') ?? 'كابتن';
      final driverPhone = prefs.getString('driver_phone') ?? driverId;
      if (driverId.isEmpty) return;

      final now = DateTime.now();
      final dateKey = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final timeStr = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

      final db = FirebaseFirestore.instance;
      await db
          .collection('drivers')
          .doc(driverId)
          .collection('daily_logs')
          .add({
        'driverId': driverId,
        'driverName': driverName,
        'action': action,
        'details': details ?? '',
        'dateKey': dateKey,
        'timeStr': timeStr,
        'createdAt': FieldValue.serverTimestamp(),
      });

      if (notifyAdmin) {
        await db.collection('admin_live_alerts').add({
          'type': 'driver_activity',
          'title': 'نشاط كابتن: $driverName ($timeStr)',
          'body': '$action${details != null && details.isNotEmpty ? ' - $details' : ''} ($driverPhone)',
          'userId': driverId,
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    } catch (_) {}
  }
    static double calculateDistanceKm(LatLng a, LatLng b) {
    const d = Distance();
    final meters = d.as(LengthUnit.Meter, a, b);
    return double.parse((meters / 1000.0).toStringAsFixed(2));
  }

  static Future<String> getAddressFromLatLng(double lat, double lng) async {
    try {
      final uri = Uri.https('nominatim.openstreetmap.org', '/reverse', {
        'format': 'json',
        'lat': lat.toString(),
        'lon': lng.toString(),
        'accept-language': 'ar',
      });
      final res = await http.get(
        uri,
        headers: {'User-Agent': 'AsmaaDriverApp/1.0'},
      ).timeout(const Duration(seconds: 7));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        final addr = data['address'] as Map<String, dynamic>?;
        if (addr != null) {
          final road = addr['road'] ?? addr['pedestrian'] ?? '';
          final sub = addr['suburb'] ?? addr['neighbourhood'] ?? '';
          final city = addr['city'] ?? addr['town'] ?? addr['state'] ?? '';
          final parts = [road, sub, city]
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
          if (parts.isNotEmpty) return parts.join('، ');
        }
      }
    } catch (_) {}
    return '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
  }

  static Future<void> openGoogleMapsNavigation(double lat, double lng) async {
    final navUri = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
    try {
      final ok = await launchUrl(navUri, mode: LaunchMode.externalApplication);
      if (ok) return;
    } catch (_) {}
    final geoUri = Uri.parse('geo:$lat,$lng?q=$lat,$lng');
    try {
      await launchUrl(geoUri, mode: LaunchMode.externalApplication);
    } catch (_) {}
  }

  static Future<void> openWhatsApp(String phone, String text) async {
    final target = phone.trim().isEmpty ? defaultSupportWhatsapp : phone.trim();
    String clean = target.replaceAll(RegExp(r'[^0-9]'), '');
    if (clean.startsWith('01')) clean = '2$clean';
    final encoded = Uri.encodeComponent(text);
    final schemeUrl = phone.trim() == 'SHARE_ONLY'
        ? 'whatsapp://send?text=$encoded'
        : 'whatsapp://send?phone=$clean&text=$encoded';
    try {
      await launchUrl(
        Uri.parse(schemeUrl),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}
  }

  static Future<void> callPhone(String phone) async {
    final clean = phone.replaceAll(RegExp(r'[^0-9+]'), '');
    final uri = Uri.parse('tel:$clean');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

    static Stream<Position> getLiveBackgroundPositionStream() {
    return Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 15,
        intervalDuration: const Duration(seconds: 45),
        foregroundNotificationConfig: const ForegroundNotificationConfig(
          notificationTitle: 'كابتن أسماء المصطفى',
          notificationText: 'جاهز لاستقبال الطلبات الآن',
          enableWakeLock: true,
          enableWifiLock: true,
        ),
      ),
    );
  }
}

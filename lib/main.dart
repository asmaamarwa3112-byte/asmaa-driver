import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'screens/driver_auth_screen.dart';
import 'screens/driver_home_screen.dart';
import 'utils/driver_helpers.dart';

const String kCurrentDriverVersion = '1.0.0';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: const FirebaseOptions(
      apiKey: 'AIzaSyA4355QEY_krkJFE410LNC6MAv46dUXDo',
      appId: '1:234683605477:android:13af30ba90e86397d5cf0c',
      messagingSenderId: '234683605477',
      projectId: 'asmaaelmostafa-83880',
      storageBucket: 'asmaaelmostafa-83880.firebasestorage.app',
    ),
  );
  try {
    await DriverHelpers.initNotifications();
  } catch (_) {}
  runApp(const AsmaaDriverApp());
}

class AsmaaDriverApp extends StatelessWidget {
  const AsmaaDriverApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'كابتن أسماء المصطفى',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primaryColor: const Color(0xFF880E4F),
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF880E4F),
          primary: const Color(0xFF880E4F),
          secondary: const Color(0xFFD81B60),
        ),
        useMaterial3: true,
      ),
      home: const DriverSplashGate(),
    );
  }
}

class DriverSplashGate extends StatefulWidget {
  const DriverSplashGate({super.key});

  @override
  State<DriverSplashGate> createState() => _DriverSplashGateState();
}

class _DriverSplashGateState extends State<DriverSplashGate>
    with WidgetsBindingObserver {
  static const Color kPrimary = Color(0xFF880E4F);
  bool _checking = true;
  bool _locationAlwaysGranted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkGate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkGate();
    }
  }

  Future<bool> _checkForceUpdate() async {
    try {
      final doc = await FirebaseFirestore.instance
          .collection('settings')
          .doc('app_versions')
          .get();
      if (!doc.exists) return false;
      final data = doc.data() ?? {};
      final latestVersion =
          (data['driverVersion'] ?? data['latestDriverVersion'] ?? '')
              .toString()
              .trim();
      final updateUrl =
          (data['driverUpdateUrl'] ?? data['driverApkUrl'] ?? '')
              .toString()
              .trim();
      final notes = (data['driverUpdateNotes'] ??
              'يتوفر إصدار جديد من تطبيق الكابتن لتحسين الأداء والأسعار.')
          .toString();

      if (latestVersion.isNotEmpty &&
          latestVersion != kCurrentDriverVersion &&
          updateUrl.isNotEmpty) {
        if (!mounted) return true;
        await showDialog(
          context: context,
          barrierDismissible: false,
          builder: (ctx) => PopScope(
            canPop: false,
            child: Directionality(
              textDirection: TextDirection.rtl,
              child: AlertDialog(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(18)),
                title: const Row(
                  children: [
                    Icon(Icons.system_update, color: kPrimary),
                    SizedBox(width: 8),
                    Text('تحديث جديد متاح'),
                  ],
                ),
                content: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('الإصدار الجديد: $latestVersion',
                        style: const TextStyle(fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text(notes),
                  ],
                ),
                actions: [
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: kPrimary,
                        foregroundColor: Colors.white,
                      ),
                      icon: const Icon(Icons.download),
                      label: const Text('تحديث التطبيق الآن'),
                      onPressed: () async {
                        final uri = Uri.tryParse(updateUrl);
                        if (uri != null) {
                          await launchUrl(uri,
                              mode: LaunchMode.externalApplication);
                        }
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<void> _checkGate() async {
    final ok = await DriverHelpers.hasMandatoryAlwaysLocation();
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _locationAlwaysGranted = false;
        _checking = false;
      });
      return;
    }

    setState(() {
      _locationAlwaysGranted = true;
      _checking = true;
    });

    final needsUpdate = await _checkForceUpdate();
    if (needsUpdate || !mounted) return;

    final prefs = await SharedPreferences.getInstance();
    final driverId = prefs.getString('driver_id') ?? '';
    if (driverId.isEmpty) {
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
        );
      }
      return;
    }

    try {
      final doc = await FirebaseFirestore.instance
          .collection('drivers')
          .doc(driverId)
          .get();
      if (!mounted) return;
      if (!doc.exists) {
        await prefs.clear();
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
        );
        return;
      }
      final data = doc.data()!;
      if (data['isBlocked'] == true) {
        await prefs.clear();
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
        );
        return;
      }
      if (data['isApproved'] == true) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DriverHomeScreen()),
        );
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => DriverDocumentsScreen(driverId: driverId),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFFFF8FA),
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: _checking
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(24),
                          child: Image.asset(
                            'assets/logo.png',
                            width: 130,
                            height: 130,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const CircleAvatar(
                              radius: 55,
                              backgroundColor: kPrimary,
                              child: Icon(
                                Icons.delivery_dining,
                                size: 60,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        const Text(
                          'كابتن أسماء المصطفى',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: kPrimary,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const CircularProgressIndicator(color: kPrimary),
                      ],
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.location_on,
                          size: 80,
                          color: kPrimary,
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'تفعيل الموقع طوال الوقت إلزامي',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                            color: kPrimary,
                          ),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          'يجب منح التطبيق إذن الوصول إلى الموقع (السماح طوال الوقت) وتشغيل الـ GPS لاستقبال الطلبات وتحديد موقعك بدقة.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13.5, color: Colors.black87),
                        ),
                        const SizedBox(height: 22),
                        SizedBox(
                          width: double.infinity,
                          height: 50,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: kPrimary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.my_location),
                            label: const Text(
                              'تفعيل إذن الموقع دائماً للمتابعة',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            onPressed: () async {
                              await DriverHelpers
                                  .requestMandatoryDriverPermissions();
                              await _checkGate();
                            },
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:url_launcher/url_launcher.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:latlong2/latlong.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/driver_helpers.dart';
import 'driver_auth_screen.dart';
import 'driver_chat_screen.dart';

class DriverHomeScreen extends StatefulWidget {
  const DriverHomeScreen({super.key});

  @override
  State<DriverHomeScreen> createState() => _DriverHomeScreenState();
}

class _DriverHomeScreenState extends State<DriverHomeScreen> {
  static const Color kPrimary = Color(0xFF880E4F);
  static const Color kAccent = Color(0xFFD81B60);
  static const Color kCardPink = Color(0xFFFCE4EC);

  int _tabIndex = 0;
  String _driverId = '';
  Map<String, dynamic> _driverData = {};
  Map<String, dynamic> _masterCfg = {};

  LatLng? _currentLatLng;
  Timer? _locationAndShiftTimer;
  int _todayWorkSeconds = 0;
  String _todayDateKey = '';

  StreamSubscription<DocumentSnapshot>? _driverSub;
  StreamSubscription<DocumentSnapshot>? _cfgSub;
  StreamSubscription<QuerySnapshot>? _newOrdersSub;
  StreamSubscription? _livePosSub;
  String? _activeOrderId;
  StreamSubscription<QuerySnapshot>? _supportChatSub;
  StreamSubscription<QuerySnapshot>? _orderChatSub;
  String? _lastDriverSupportMsgId;
  String? _lastDriverOrderMsgId;
  String? _listeningDriverOrderId;
  
  final Set<String> _seenOrderIds = {};
  bool _initialOrdersLoaded = false;

  final _pinInputCtrl = TextEditingController();
  bool _scannerOpen = false;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _todayDateKey = '${now.year}_${now.month}_${now.day}';
    _initDriverSession();
  }
  void _initDriverChatNotifications() {
    if (_driverId.isEmpty) return;
    _supportChatSub?.cancel();
    _supportChatSub = FirebaseFirestore.instance
        .collection('driver_support/$_driverId/messages')
        .orderBy('createdAt', descending: true)
        .limit(1)
        .snapshots()
        .listen((snap) {
      if (snap.docs.isEmpty) return;
      final doc = snap.docs.first;
      if (_lastDriverSupportMsgId == null) {
        _lastDriverSupportMsgId = doc.id;
        return;
      }
      if (doc.id == _lastDriverSupportMsgId) return;
      _lastDriverSupportMsgId = doc.id;

      final data = doc.data();
      final sender = (data['sender'] ?? data['senderRole'] ?? '').toString();
      if (sender != 'driver') {
        final txt = (data['text'] ?? '').toString();
        DriverHelpers.showInstantNotification(
          '📩 رسالة جديدة من الإدارة',
          txt.isEmpty ? 'أرسلت الإدارة صورة أو رسالة صوتية' : txt,
        );
      }
    });
  }

  void _watchDriverOrderChat(String orderId) {
    if (_listeningDriverOrderId == orderId) return;
    _listeningDriverOrderId = orderId;
    _lastDriverOrderMsgId = null;
    _orderChatSub?.cancel();
    _orderChatSub = FirebaseFirestore.instance
        .collection('orders/$orderId/messages')
        .orderBy('createdAt', descending: true)
        .limit(1)
        .snapshots()
        .listen((snap) {
      if (snap.docs.isEmpty) return;
      final doc = snap.docs.first;
      if (_lastDriverOrderMsgId == null) {
        _lastDriverOrderMsgId = doc.id;
        return;
      }
      if (doc.id == _lastDriverOrderMsgId) return;
      _lastDriverOrderMsgId = doc.id;

      final data = doc.data();
      final sender = (data['sender'] ?? data['senderRole'] ?? '').toString();
      if (sender != 'driver') {
        final txt = (data['text'] ?? '').toString();
        DriverHelpers.showInstantNotification(
          '💬 رسالة جديدة من العميل',
          txt.isEmpty ? 'أرسل العميل صورة أو رسالة صوتية' : txt,
        );
      }
    });
  }
  
  Future<void> _initDriverSession() async {
    final prefs = await SharedPreferences.getInstance();
    _driverId = prefs.getString('driver_id') ?? '';
    _todayWorkSeconds = prefs.getInt('work_sec_$_todayDateKey') ?? 0;

    if (_driverId.isEmpty) {
      if (mounted) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
        );
      }
      return;
    }

    // استماع لحظي لإعدادات المدير (البونص، العمولة، المحفظة، التحديث، الواتساب، الإرشادات)
    _cfgSub = FirebaseFirestore.instance
        .collection('app_config')
        .doc('master')
        .snapshots()
        .listen((doc) async {
      if (!doc.exists || !mounted) return;
      final cfg = doc.data()!;
      setState(() => _masterCfg = cfg);

      final info = await PackageInfo.fromPlatform();
      final int currentBuild = int.tryParse(info.buildNumber) ?? 1;
      final int minBuild = ((cfg['minDriverVersion'] ?? cfg['driverMinBuild'] ?? 1) as num).toInt();
      final String updateUrl = (cfg['driverUpdateUrl'] ?? '').toString();
      if (currentBuild < minBuild && updateUrl.isNotEmpty && mounted) {
        showDialog(
          context: context,
          barrierDismissible: false,
          builder: (_) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('تحديث إجباري متاح'),
              content: const Text(
                'يتوفر إصدار جديد من تطبيق كابتن أسماء المصطفى، يرجى التحديث الآن للمتابعة.',
              ),
              actions: [
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => launchUrl(Uri.parse(updateUrl), mode: LaunchMode.externalApplication),
                  child: const Text('تحديث الآن'),
                ),
              ],
            ),
          ),
        );
      }
    });
    _initDriverChatNotifications();
    // استماع لحظي لبيانات الكابتن من المدير (التخصص، الزون، الحظر، المديونية)
    _driverSub = FirebaseFirestore.instance
        .collection('drivers')
        .doc(_driverId)
        .snapshots()
        .listen((doc) {
      if (!mounted) return;
      if (!doc.exists) {
        SharedPreferences.getInstance().then((p) => p.clear());
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
          (_) => false,
        );
        return;
      }

      final d = doc.data()!;
      if (d['isBlocked'] == true) {
        SharedPreferences.getInstance().then((p) => p.clear());
        Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
          (_) => false,
        );
        return;
      }
      setState(() => _driverData = d);
    });
    
    FirebaseFirestore.instance
        .collection('orders')
        .where('driverId', isEqualTo: _driverId)
        .where('status', isEqualTo: 'cancelled')
        .snapshots()
        .listen((snap) {
      for (final change in snap.docChanges) {
        if (change.type == DocumentChangeType.added ||
            change.type == DocumentChangeType.modified) {
          final data = change.doc.data() ?? {};
          if (data['cancelledBy'] == 'client') {
            DriverHelpers.showInstantNotification(
              'تم إلغاء الطلب من العميل',
              'قام العميل (${data['clientName'] ?? ''}) بإلغاء الطلب رقم #${change.doc.id.substring(0, 5)}',
            );
          }
        }
      }
    });

    // تنبيه صوتي فوري عند نزول طلب جديد في تخصص الكابتن
    _newOrdersSub = FirebaseFirestore.instance
        .collection('orders')
        .where('status', isEqualTo: 'pending')
        .snapshots()
        .listen((snap) {
      if (!_initialOrdersLoaded) {
        for (final doc in snap.docs) {
          _seenOrderIds.add(doc.id);
        }
        _initialOrdersLoaded = true;
        return;
      }
      final bool isOnline = _driverData['isOnline'] == true;
      final bool isOnBreak = _driverData['isOnBreak'] == true;
      if (!isOnline || isOnBreak) return;

      for (final doc in snap.docs) {
        if (!_seenOrderIds.contains(doc.id)) {
          _seenOrderIds.add(doc.id);
          final o = doc.data();
          if (_isOrderMatchingDriver(o)) {
            DriverHelpers.showInstantNotification(
              'طلب جديد متاح الآن!',
              '${o['categoryName'] ?? 'طلب'} - السعر: ${o['totalPrice'] ?? o['deliveryFee'] ?? 0} ج',
            );
          }
        }
      }
    });

    await _updateGpsPosition();
    _startLiveBackgroundTracking();
    DriverHelpers.startSilentMinuteTracker(_driverId);
    await DriverHelpers.logDriverActivity(action: 'فتح تطبيق الكابتن');
    
    // مؤقت حساب ساعات العمل بالثانية //
    _locationAndShiftTimer =
        Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!mounted) return;
      final bool isOnline = _driverData['isOnline'] == true;
      final bool isOnBreak = _driverData['isOnBreak'] == true;
      if (isOnline && !isOnBreak) {
        _todayWorkSeconds += 5;
        final p = await SharedPreferences.getInstance();
        await p.setInt('work_sec_$_todayDateKey', _todayWorkSeconds);
        if (mounted) setState(() {});
      }
    });
  }

  void _startLiveBackgroundTracking() {
    _livePosSub?.cancel();
    _livePosSub = DriverHelpers.getLiveBackgroundPositionStream().listen((pos) async {
      final ll = LatLng(pos.latitude, pos.longitude);
      if (mounted) {
        setState(() => _currentLatLng = ll);
      }
      if (_driverId.isNotEmpty) {
        final updateMap = {
          'lat': pos.latitude,
          'lng': pos.longitude,
          'lastSeen': FieldValue.serverTimestamp(),
        };
        await FirebaseFirestore.instance
            .collection('drivers')
            .doc(_driverId)
            .update(updateMap);

        // تحديث موقع الكابتن داخل الطلب النشط ليراه العميل بث مباشر
        if (_activeOrderId != null && _activeOrderId!.isNotEmpty) {
          await FirebaseFirestore.instance
              .collection('orders')
              .doc(_activeOrderId)
              .update({
            'driverLat': pos.latitude,
            'driverLng': pos.longitude,
            'driverUpdatedAt': FieldValue.serverTimestamp(),
            'lastLocationUpdate': FieldValue.serverTimestamp(),          
          });
        }
      }
    });
  }

  Future<void> _updateGpsPosition() async {
    final pos = await DriverHelpers.getCurrentPositionSafe();
    if (pos == null || !mounted) return;
    final ll = LatLng(pos.latitude, pos.longitude);
    setState(() => _currentLatLng = ll);
    if (_driverId.isNotEmpty) {
      await FirebaseFirestore.instance
          .collection('drivers')
          .doc(_driverId)
          .update({
        'lat': pos.latitude,
        'lng': pos.longitude,
        'lastSeen': FieldValue.serverTimestamp(),
      });
    }
  }

  bool _isOrderMatchingDriver(Map<String, dynamic> o) {
    final mySpec = (_driverData['specialty'] ?? 'normal').toString();
    final myGender = (_driverData['gender'] ?? 'male').toString();
    final myVeh = (_driverData['vehicleType'] ?? 'bike').toString();
    final bool isB2BOnly = _driverData['isB2BOnly'] == true;

    final orderStoreId = (o['storeId'] ?? '').toString().trim();
    final storeStatus = (o['storeStatus'] ?? 'ready').toString();
    final String sType = (o['serviceType'] ?? 'normal').toString();
    final String reqGender = (o['requiredGender'] ?? 'any').toString();
    final String reqVeh = (o['vehicleType'] ?? 'bike').toString();
    final List<dynamic> b2bDrivers = (o['assignedDrivers'] as List?) ?? [];

    if (reqGender == 'female' && myGender != 'female') return false;

    // مناديب B2B يستلمون أوردرات متاجرهم فقط ولا يستلمون أوردرات عامة
    if (isB2BOnly) {
      return b2bDrivers.contains(_driverId);
    }
    if (b2bDrivers.isNotEmpty && !b2bDrivers.contains(_driverId)) {
      final createdTs = o['createdAt'] as Timestamp?;
      if (createdTs == null) return false;
      final waitedSeconds = DateTime.now().difference(createdTs.toDate()).inSeconds;
      if (waitedSeconds < 120) return false;
    }

    if (sType != mySpec) return false;

    if (mySpec == 'ride' || mySpec == 'banota' || mySpec == 'shipping') {
      if (reqVeh != myVeh) return false;
      return true;
    }

    if (orderStoreId.isNotEmpty && storeStatus == 'preparing') return false;

    // التوجيه لأقرب مندوب مع فتح الطلب للجميع لو مر 90 ثانية بدون قبول
    final String targetDriverId = (o['targetDriverId'] ?? '').toString().trim();
    if (targetDriverId.isNotEmpty && targetDriverId != _driverId) {
      final createdTs = o['createdAt'] as Timestamp?;
      if (createdTs == null) return false;
      final waitedSeconds = DateTime.now().difference(createdTs.toDate()).inSeconds;
      if (waitedSeconds < 90) return false;
    }

    return true;
  }
  String _formatDuration(int totalSeconds) {
    final h = (totalSeconds ~/ 3600).toString().padLeft(2, '0');
    final m = ((totalSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  String _specialtyLabel(String code) {
    switch (code) {
      case 'ride':
        return 'وصلني مشوار';
      case 'banota':
        return 'مشوار بنوتة';
      case 'shipping':
        return 'اشحن أي حاجة';
      default:
        return 'توصيل طلبات';
    }
  }

  String _vehicleLabel(String code) {
    switch (code) {
      case 'car':
        return 'سيارة مكيفة';
      case 'tricycle':
        return 'تروسيكل نقل';
      case 'truck':
        return 'عربية نقل / ربع نقل';
      default:
        return 'دراجة بخارية / موتوسيكل';
    }
  }

  void _snack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: isError ? Colors.red.shade700 : Colors.green.shade700,
      ),
    );
  }

  
  Future<void> _acceptOrder(DocumentSnapshot orderDoc) async {
    final double debt = ((_driverData['debtBalance'] ?? 0) as num).toDouble();
    final double maxDebt = ((_driverData['customMaxDebt'] ??
                _driverData['debtLimit'] ??
                _driverData['maxDebt'] ??
                _driverData['customDebtLimit'] ??
                _masterCfg['maxDriverDebt'] ??
                100) as num)
            .toDouble();
    if (debt >= maxDebt) {
      _snack(
        'وصلت للحد الأقصى للمديونية ($maxDebt ج). يرجى سداد المديونية من تبويب حسابي أولاً.',
        isError: true,
      );
      return;
    }

    await DriverHelpers.playClick();
    try {
      await FirebaseFirestore.instance.runTransaction((tx) async {
        final fresh = await tx.get(orderDoc.reference);
        if (!fresh.exists || fresh['status'] != 'pending') {
          throw Exception('taken');
        }
        tx.update(orderDoc.reference, {
          'status': 'accepted',
          'driverId': _driverId,
          'driverName': _driverData['name'] ?? '',
          'driverPhone': _driverData['phone'] ?? '',
          'driverPlate': _driverData['plateNumber'] ?? '',
          'driverPhotoBase64': _driverData['driverPhotoBase64'] ?? '',
          'driverLat': _currentLatLng?.latitude,
          'driverLng': _currentLatLng?.longitude,
          'acceptedAt': FieldValue.serverTimestamp(),
          'lastLocationUpdate': FieldValue.serverTimestamp(),
        });
      });
      _activeOrderId = orderDoc.id;
      await DriverHelpers.playAlert();
      await DriverHelpers.logDriverActivity(
        action: 'قبل أوردر جديد',
        details: 'العميل: ${orderDoc['clientName'] ?? ''}',
      );
      
      _snack('تم قبول الطلب بنجاح! توجه لنقطة الاستلام الآن');
    } catch (_) {
      _snack('عذراً، سبقك كابتن آخر لقبول هذا الطلب', isError: true);
    }
  }

    Future<void> _handlePickupWithReceiptDialog(DocumentSnapshot orderDoc) async {
    final o = orderDoc.data() as Map<String, dynamic>? ?? {};
    final String sType = (o['serviceType'] ?? 'normal').toString();
    final bool isB2B = (o['clientId'] ?? '').toString().startsWith('B2B_');
    final double existingItems = ((o['itemsTotal'] ?? 0) as num).toDouble();

    // لو مش طلب شراء عادي بدون منيو، يكمل الاستلام العادي مباشرة
    if (sType != 'normal' || isB2B || existingItems > 0) {
      await _updateOrderStatus(orderDoc, 'in_progress');
      return;
    }

    final amountCtrl = TextEditingController();
    String? receiptB64;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text(
              'تسجيل فاتورة ومبلغ الشراء',
              style: TextStyle(color: kPrimary, fontWeight: FontWeight.bold, fontSize: 16),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'أدخل المبلغ الذي دفعته من جيبك في المحل وصوّر الفاتورة ليراها العميل ويُضاف المبلغ لأجرة التوصيل:',
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: amountCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'مبلغ المشتريات المدفوع (جنيه)',
                      hintText: 'مثال: 120 (اتركه 0 لو لم تدفع شيئاً)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.camera_alt, color: kPrimary),
                    label: Text(
                      receiptB64 == null ? 'تصوير الفاتورة بالكاميرا' : 'تم تصوير الفاتورة ✓',
                      style: const TextStyle(color: kPrimary, fontWeight: FontWeight.bold),
                    ),
                    onPressed: () async {
                      final img = await ImagePicker().pickImage(
                        source: ImageSource.camera,
                        imageQuality: 45,
                        maxWidth: 700,
                      );
                      if (img != null) {
                        final bytes = await File(img.path).readAsBytes();
                        setSt(() => receiptB64 = base64Encode(bytes));
                      }
                    },
                  ),
                  if (receiptB64 != null) ...[
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.memory(
                        base64Decode(receiptB64!),
                        height: 110,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(backgroundColor: kPrimary, foregroundColor: Colors.white),
                onPressed: () async {
                  final double paid = double.tryParse(amountCtrl.text.trim()) ?? 0.0;
                  if (paid > 0 && receiptB64 == null) {
                    _snack('يرجى تصوير الفاتورة بالكاميرا لإثبات مبلغ الشراء للعميل', isError: true);
                    return;
                  }
                  final double delFee = ((o['deliveryFee'] ?? 0) as num).toDouble();
                  final double tip = ((o['tip'] ?? o['tipAmount'] ?? 0) as num).toDouble();
                  await orderDoc.reference.update({
                    'status': 'in_progress',
                    'purchaseAmount': paid,
                    'totalPrice': delFee + paid + tip,
                    if (receiptB64 != null) 'purchaseReceiptBase64': receiptB64,
                    'driverLat': _currentLatLng?.latitude,
                    'driverLng': _currentLatLng?.longitude,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _snack('تم تسجيل الفاتورة وتحديث الإجمالي للعميل (${(delFee + paid + tip).toInt()} ج)');
                },
                child: const Text('تأكيد ومتابعة التوصيل'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _updateOrderStatus(
    DocumentSnapshot orderDoc,
    String nextStatus,
  ) async {
    await DriverHelpers.playClick();
    final o = orderDoc.data() as Map<String, dynamic>? ?? {};

    // قفل الاستلام بالموقع الجغرافي الفعلي (نطاق 150 متر من نقطة الاستلام)
    if (nextStatus == 'picked_up' && _currentLatLng != null) {
      final pLat = double.tryParse((o['pickupLat'] ?? o['lat'] ?? '').toString());
      final pLng = double.tryParse((o['pickupLng'] ?? o['lng'] ?? '').toString());
      if (pLat != null && pLng != null && (pLat != 0 || pLng != 0)) {
        final distKm = DriverHelpers.calculateDistanceKm(_currentLatLng!, LatLng(pLat, pLng));
        if (distKm > 0.15) {
          _snack('يجب التواجد في موقع الاستلام الفعلي لتأكيد الاستلام (${(distKm * 1000).toInt()} متر بعيد)', isError: true);
          return;
        }
      }
    }

    final updates = <String, dynamic>{
      'status': nextStatus,
      'driverLat': _currentLatLng?.latitude,
      'driverLng': _currentLatLng?.longitude,
    };

      if (nextStatus == 'arrived_client') {
      updates['arrivedClientAt'] = FieldValue.serverTimestamp();
      if (_currentLatLng != null &&
          (o['clientId'] ?? '').toString().startsWith('B2B_')) {
        final pLat = double.tryParse((o['pickupLat'] ?? '').toString());
        final pLng = double.tryParse((o['pickupLng'] ?? '').toString());
        final storeId = (o['storeId'] ?? '').toString();
        if (pLat != null && pLng != null && storeId.isNotEmpty) {
          final realKm = double.parse(
            (DriverHelpers.calculateDistanceKm(
                      LatLng(pLat, pLng),
                      _currentLatLng!,
                    ) *
                    1.35)
                .toStringAsFixed(1),
          );
          updates['dropoffLat'] = _currentLatLng!.latitude;
          updates['dropoffLng'] = _currentLatLng!.longitude;
          updates['distanceKm'] = realKm;

          final stSnap = await FirebaseFirestore.instance
              .collection('stores')
              .doc(storeId)
              .get();
          final st = stSnap.data() ?? {};
          final double t1Max = ((st['b2bTier1MaxKm'] ?? 3) as num).toDouble();
          final double t2Max = ((st['b2bTier2MaxKm'] ?? 6) as num).toDouble();

          double newTotal = 0;
          double newDriver = 0;
          double newAdmin = 0;
          if (realKm <= t1Max) {
            newTotal = ((st['b2bTier1Total'] ?? 0) as num).toDouble();
            newDriver = ((st['b2bTier1Driver'] ?? 0) as num).toDouble();
            newAdmin = ((st['b2bTier1Admin'] ?? 0) as num).toDouble();
          } else if (realKm <= t2Max) {
            newTotal = ((st['b2bTier2Total'] ?? 0) as num).toDouble();
            newDriver = ((st['b2bTier2Driver'] ?? 0) as num).toDouble();
            newAdmin = ((st['b2bTier2Admin'] ?? 0) as num).toDouble();
          } else {
            newTotal = ((st['b2bTier3Total'] ?? 0) as num).toDouble();
            newDriver = ((st['b2bTier3Driver'] ?? 0) as num).toDouble();
            newAdmin = ((st['b2bTier3Admin'] ?? 0) as num).toDouble();
          }

          if (newTotal > 0) {
            updates['deliveryFee'] = newTotal;
            updates['totalPrice'] = newTotal;
            updates['b2bDriverFixed'] = newDriver;
            updates['b2bAdminFixed'] = newAdmin;
          }
        }
      }
    }

    await orderDoc.reference.update(updates);
    _snack('تم تحديث حالة الطلب بنجاح');
  }

  Future<void> _completeOrderWithVerification(
    DocumentSnapshot orderDoc, {
    String? scannedRaw,
    String? manualPin,
  }) async {
    final o = orderDoc.data() as Map<String, dynamic>;

    // قفل التسليم بالموقع الجغرافي الفعلي (نطاق 150 متر من موقع العميل)
    if (_currentLatLng != null) {
      final dLat = double.tryParse((o['dropoffLat'] ?? o['destLat'] ?? '').toString());
      final dLng = double.tryParse((o['dropoffLng'] ?? o['destLng'] ?? '').toString());
      if (dLat != null && dLng != null && (dLat != 0 || dLng != 0)) {
        final distKm = DriverHelpers.calculateDistanceKm(_currentLatLng!, LatLng(dLat, dLng));
        if (distKm > 0.15) {
          _snack('يجب التواجد في موقع التسليم الفعلي لإتمام الطلب (${(distKm * 1000).toInt()} متر بعيد)', isError: true);
          return;
        }
      }
    }

    final expectedPin = (o['deliveryPin'] ?? '').toString().trim();

    if (expectedPin.isNotEmpty) {
      bool valid = false;
      if (scannedRaw != null && scannedRaw.contains(expectedPin)) {
        valid = true;
      }
      if (manualPin != null && manualPin.trim() == expectedPin) {
        valid = true;
      }
      if (!valid) {
        _snack('كود التسليم أو QR Code غير مطابق!', isError: true);
        return;
      }
    }

    final String sType = (o['serviceType'] ?? 'normal').toString();
    final String veh = (o['vehicleType'] ?? 'bike').toString();
    final String prefix = (sType == 'ride' || sType == 'banota') ? sType : (sType == 'shipping' ? 'ship' : 'normal');

    // حساب رسوم الانتظار تلقائياً (100% للمندوب بدون عمولة)
    double waitingFee = 0.0;
    int billedWaitMins = 0;
    final arrivedTs = o['arrivedClientAt'];
    if (arrivedTs is Timestamp) {
      final totalWaitMins = DateTime.now().difference(arrivedTs.toDate()).inMinutes;
      final int freeMins = ((_masterCfg['${prefix}FreeWait'] ?? _masterCfg['freeWaitMinutes'] ?? 5) as num).toInt();
      final double ratePerMin = (prefix == 'ride' || prefix == 'banota')
          ? ((_masterCfg['${prefix}${veh == 'car' ? 'Car' : 'Moto'}WaitRate'] ?? _masterCfg['waitMinuteFee'] ?? 2) as num).toDouble()
          : ((_masterCfg['${prefix}WaitRate'] ?? _masterCfg['waitMinuteFee'] ?? 2) as num).toDouble();
      if (totalWaitMins > freeMins) {
        billedWaitMins = totalWaitMins - freeMins;
        waitingFee = double.parse((billedWaitMins * ratePerMin).toStringAsFixed(2));
      }
    }

    final double baseTotal =
        ((o['totalPrice'] ?? o['price'] ?? o['deliveryFee'] ?? 0) as num).toDouble();
    final double purchaseCost = ((o['purchaseAmount'] ?? 0) as num).toDouble();
    final double deliveryOnly =
        ((o['deliveryFee'] ?? o['baseDeliveryFee'] ?? (baseTotal - purchaseCost)) as num).toDouble();
    final double tipAmount = ((o['tipAmount'] ?? o['tip'] ?? 0) as num).toDouble();

    final double commPercent = (prefix == 'ride' || prefix == 'banota')
        ? ((_masterCfg['${prefix}${veh == 'car' ? 'Car' : 'Moto'}CommPct'] ?? _masterCfg['adminCommissionPercent'] ?? 15) as num).toDouble()
        : (prefix == 'ship'
            ? ((_masterCfg['shipCommPct'] ?? _masterCfg['adminCommissionPercent'] ?? 15) as num).toDouble()
            : ((_masterCfg['adminCommissionPercent'] ?? 15) as num).toDouble());

    final double fixedAdm = ((o['b2bAdminFixed'] ?? 0) as num).toDouble();
    final double fixedDrv = ((o['b2bDriverFixed'] ?? 0) as num).toDouble();
    final double adminShare = fixedAdm > 0
        ? fixedAdm
        : double.parse((deliveryOnly * (commPercent / 100)).toStringAsFixed(2));
    final double finalTotal = baseTotal + waitingFee;
    final double driverNet = (fixedDrv > 0 ? fixedDrv : (deliveryOnly - adminShare)) +
        tipAmount +
        waitingFee;
    
    await orderDoc.reference.update({
      'status': 'completed',
      'waitingMinutes': billedWaitMins,
      'waitingFee': waitingFee,
      'totalPrice': finalTotal,
      'adminCommission': adminShare,
      'driverNetEarning': driverNet,
      'completedAt': FieldValue.serverTimestamp(),
    });
    _activeOrderId = null;

    // إضافة نسبة الإدارة للمديونية + زيادة عداد رحلات اليوم للوصول للبونص
    final int targetOrders =
        ((_masterCfg['dailyBonusTarget'] ?? 15) as num).toInt();
    final double bonusAmount =
        ((_masterCfg['dailyBonusAmount'] ?? 50) as num).toDouble();
    final bool isSameBonusDay = (_driverData['todayCompletedDate'] ?? '') == _todayDateKey;
    final int currentTodayCount = isSameBonusDay
        ? ((_driverData['todayCompletedCount'] ?? 0) as num).toInt()
        : 0;

    double debtChange = adminShare;
    bool wonBonus = false;
    if (targetOrders > 0 && currentTodayCount + 1 == targetOrders) {
      debtChange -= bonusAmount;
      wonBonus = true;
    }

    await FirebaseFirestore.instance
        .collection('drivers')
        .doc(_driverId)
        .update({
      'debtBalance': FieldValue.increment(debtChange),
      'completedOrders': FieldValue.increment(1),
      'todayCompletedCount': isSameBonusDay ? FieldValue.increment(1) : 1,
      'todayCompletedDate': _todayDateKey,
    });

    // إضافة نقاط مكافآت للعميل
    final clientId = (o['clientId'] ?? '').toString();
    final int ptsPerOrder =
        ((_masterCfg['pointsPerOrder'] ?? 10) as num).toInt();
    if (clientId.isNotEmpty && ptsPerOrder > 0) {
      await FirebaseFirestore.instance
          .collection('clients')
          .doc(clientId)
          .set({'points': FieldValue.increment(ptsPerOrder)},
              SetOptions(merge: true));
    }
    await DriverHelpers.logDriverActivity(
      action: 'أتم تسليم أوردر بنجاح',
      details: 'العميل: ${o['clientName'] ?? ''} | المبلغ: ${finalTotal.toInt()} ج',
    );
    _pinInputCtrl.clear();
    setState(() => _scannerOpen = false);
    await DriverHelpers.playAlert();
    _snack(
      wonBonus
          ? 'مبروك! أكملت التارجت اليومي وحصلت على بونص ${bonusAmount.toInt()} ج!'
          : 'تم تسليم وإنهاء الطلب بنجاح!',
    );

    if (mounted) {
      _showDualRatingDialog(orderDoc.id, o);
    }
  }

  /// تقييم الكابتن المزدوج (للعميل + للمطعم/المتجر)
  Future<void> _showDualRatingDialog(
    String orderId,
    Map<String, dynamic> order,
  ) async {
    int clientStars = 5;
    int storeStars = 5;
    final noteCtrl = TextEditingController();
    final bool hasStore = (order['serviceType'] ?? 'normal') == 'normal';

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text(
              'تقييم العميل والمتجر',
              style: TextStyle(color: kPrimary, fontWeight: FontWeight.bold),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('تقييم العميل (${order['clientName'] ?? 'العميل'})'),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(5, (i) {
                      return IconButton(
                        icon: Icon(
                          i < clientStars ? Icons.star : Icons.star_border,
                          color: Colors.amber,
                          size: 30,
                        ),
                        onPressed: () => setSt(() => clientStars = i + 1),
                      );
                    }),
                  ),
                  if (hasStore) ...[
                    const Divider(),
                    Text(
                      'تقييم المطعم / المتجر (${order['storeName'] ?? order['categoryName'] ?? ''})',
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(5, (i) {
                        return IconButton(
                          icon: Icon(
                            i < storeStars ? Icons.star : Icons.star_border,
                            color: Colors.amber,
                            size: 30,
                          ),
                          onPressed: () => setSt(() => storeStars = i + 1),
                        );
                      }),
                    ),
                  ],
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(
                      hintText: 'ملاحظاتك للإدارة (اختياري)',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: kPrimary,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  await FirebaseFirestore.instance
                      .collection('orders')
                      .doc(orderId)
                      .update({
                    'clientRatingByDriver': clientStars,
                    if (hasStore) 'storeRatingByDriver': storeStars,
                    'driverRatingNote': noteCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: const Text('إرسال التقييم'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _requestSpecialtyChangeDialog() async {
    String requested = (_driverData['specialty'] ?? 'normal').toString();
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSt) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text(
              'طلب تغيير التخصص (بإذن المدير)',
              style: TextStyle(color: kPrimary, fontWeight: FontWeight.bold),
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'اختر التخصص الجديد وسيتم إرسال طلبك للمدير للموافقة وتفعيله فوراً:',
                  style: TextStyle(fontSize: 12.5),
                ),
                RadioListTile<String>(
                  activeColor: kPrimary,
                  value: 'normal',
                  groupValue: requested,
                  title: const Text('توصيل طلبات'),
                  onChanged: (v) => setSt(() => requested = v!),
                ),
                RadioListTile<String>(
                  activeColor: kPrimary,
                  value: 'ride',
                  groupValue: requested,
                  title: const Text('وصلني مشوار'),
                  onChanged: (v) => setSt(() => requested = v!),
                ),
                if (_driverData['gender'] == 'female')
                  RadioListTile<String>(
                    activeColor: kAccent,
                    value: 'banota',
                    groupValue: requested,
                    title: const Text('مشوار بنوتة'),
                    onChanged: (v) => setSt(() => requested = v!),
                  ),
                RadioListTile<String>(
                  activeColor: kPrimary,
                  value: 'shipping',
                  groupValue: requested,
                  title: const Text('اشحن أي حاجة'),
                  onChanged: (v) => setSt(() => requested = v!),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('إلغاء'),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: kPrimary,
                  foregroundColor: Colors.white,
                ),
                onPressed: () async {
                  await FirebaseFirestore.instance
                      .collection('specialty_requests')
                      .add({
                    'driverId': _driverId,
                    'driverName': _driverData['name'] ?? '',
                    'currentSpecialty': _driverData['specialty'] ?? 'normal',
                    'requestedSpecialty': requested,
                    'status': 'pending',
                    'createdAt': FieldValue.serverTimestamp(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _snack('تم إرسال طلب تغيير التخصص للمدير بنجاح');
                },
                child: const Text('إرسال الطلب للمدير'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _uploadDebtReceipt() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      imageQuality: 45,
      maxWidth: 700,
    );
    if (picked == null) return;
    final bytes = await File(picked.path).readAsBytes();
    await FirebaseFirestore.instance.collection('debt_payments').add({
      'driverId': _driverId,
      'driverName': _driverData['name'] ?? '',
      'debtAmount': _driverData['debtBalance'] ?? 0,
      'receiptBase64': base64Encode(bytes),
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
      await FirebaseFirestore.instance.collection('admin_live_alerts').add({
      'type': 'debt_payment',
      'title': 'إيصال سداد مديونية جديد',
      'body': 'الكابتن ${_driverData['name'] ?? ''} رفع إيصال سداد بقيمة ${_driverData['debtBalance'] ?? 0} ج',
      'driverId': _driverId,
      'isRead': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
        await FirebaseFirestore.instance.collection('admin_notifications').add({
      'type': 'debt_payment',
      'title': 'إيصال سداد مديونية جديد 💸',
      'body': 'الكابتن ${_driverData['name'] ?? ''} رفع إيصال سداد بقيمة ${_driverData['debtBalance'] ?? 0} ج.م',
      'driverId': _driverId,
      'isRead': false,
      'createdAt': FieldValue.serverTimestamp(),
    });
    await FirebaseFirestore.instance.collection('payment_receipts').add({
      'driverId': _driverId,
      'driverName': _driverData['name'] ?? '',
      'amount': _driverData['debtBalance'] ?? 0,
      'status': 'pending',
      'createdAt': FieldValue.serverTimestamp(),
    });
    _snack('تم رفع إيصال السداد للإدارة بنجاح، سيتم تصفير المديونية فور المراجعة');
  }

  Future<void> _updateCashInHandDialog() async {
    final ctrl = TextEditingController(
      text: ((_driverData['cashInHand'] ?? 500) as num).toInt().toString(),
    );
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تحديث العهدة النقدية (الكاش معك)'),
          content: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'المبلغ الكاش المتاح معك حالياً (جنيه)',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kPrimary,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final val = double.tryParse(ctrl.text.trim()) ?? 0;
                await FirebaseFirestore.instance
                    .collection('drivers')
                    .doc(_driverId)
                    .update({'cashInHand': val});
                if (ctx.mounted) Navigator.pop(ctx);
                _snack('تم تحديث العهدة النقدية بنجاح');
              },
              child: const Text('حفظ'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changePhoneDialog() async {
    final ctrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('طلب تغيير رقم الهاتف'),
          content: TextField(
            controller: ctrl,
            keyboardType: TextInputType.phone,
            maxLength: 11,
            decoration: const InputDecoration(labelText: 'رقم الهاتف الجديد'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kPrimary,
                foregroundColor: Colors.white,
              ),
              onPressed: () async {
                final newPhone = ctrl.text.trim();
                if (newPhone.length < 11) return;
                await FirebaseFirestore.instance
                    .collection('drivers')
                    .doc(_driverId)
                    .update({'phone': newPhone});
                if (ctx.mounted) Navigator.pop(ctx);
                _snack('تم تحديث رقم الهاتف بنجاح');
              },
              child: const Text('تحديث'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  void dispose() {
    DriverHelpers.logDriverActivity(action: 'أغلق تطبيق الكابتن');
    _driverSub?.cancel();
    _cfgSub?.cancel();
    _newOrdersSub?.cancel();
    _locationAndShiftTimer?.cancel();
    _livePosSub?.cancel();
    _supportChatSub?.cancel();
    _orderChatSub?.cancel();
    _pinInputCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // شاشة إيقاف الحساب اللحظية لو المدير عمل حظر للكابتن
      if (_masterCfg['maintenanceMode'] == true) {
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFFFFF8FA),
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: const [
                    Icon(Icons.engineering_rounded, size: 80, color: kPrimary),
                    SizedBox(height: 16),
                    Text(
                      'جاري تحديث النظام لتحسين الخدمة',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: kPrimary),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'نعمل حالياً على إضافة تحسينات جديدة، سنعود للعمل خلال دقائق قليلة.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 14, color: Colors.black54),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      }
    if (_driverData['isBlocked'] == true) {
      final reason =
          (_driverData['blockReason'] ?? 'تم إيقاف الحساب مؤقتاً من الإدارة')
              .toString();
      return Directionality(
        textDirection: TextDirection.rtl,
        child: Scaffold(
          backgroundColor: const Color(0xFFFDF8FA),
          body: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.block, size: 80, color: Colors.red),
                    const SizedBox(height: 14),
                    const Text(
                      'الحساب موقوف من الإدارة',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.red,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      reason,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.green,
                        foregroundColor: Colors.white,
                      ),
             icon: const Icon(Icons.chat),
                      label: const Text('مراسلة الإدارة على واتساب'),
                      onPressed: () => DriverHelpers.openWhatsApp(
                        DriverHelpers.defaultSupportWhatsapp,
                        'مرحباً إدارة أسماء المصطفى، حسابي ($_driverId) موقوف وأرجو المراجعة.',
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

    final pages = [
      _buildWorkAndRadarTab(),
      _buildQrAndPinTab(),
      _buildEarningsAndHistoryTab(),
      _buildAccountAndSupportTab(),
    ];

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFFDF8FA),
           body: AsmaaDriverWatermark(
          child: SafeArea(child: pages[_tabIndex]),
        ),
        bottomNavigationBar: SafeArea(
          child: BottomNavigationBar(
            currentIndex: _tabIndex,
            onTap: (i) {
              DriverHelpers.playClick();
              setState(() => _tabIndex = i);
            },
            type: BottomNavigationBarType.fixed,
            selectedItemColor: kPrimary,
            unselectedItemColor: Colors.grey.shade600,
            selectedFontSize: 12,
            unselectedFontSize: 11,
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.two_wheeler),
                label: 'الطلبات والعمل',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.qr_code_scanner),
                label: 'مسح QR / كود',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.account_balance_wallet),
                label: 'أرباحي وسجلي',
              ),
              BottomNavigationBarItem(
                icon: Icon(Icons.person),
                label: 'حسابي والدعم',
              ),
            ],
          ),
        ),
      ),
    );
  }
  // ==================== التبويب 1: الطلبات والعمل + ساعات العمل والبريك ====================
  Future<void> _manualRefreshTab() async {
    await DriverHelpers.playClick();
    await _updateGpsPosition();
    try {
      final prefs = await SharedPreferences.getInstance();
      final id = prefs.getString('driver_id') ?? _driverId;
      if (id.isNotEmpty) {
        final snap = await FirebaseFirestore.instance
            .collection('drivers')
            .doc(id)
            .get();
        if (snap.exists && mounted) {
          setState(() => _driverData = snap.data() ?? _driverData);
        }
      }
    } catch (_) {}
  }

  Widget _buildWorkAndRadarTab() {
    final bool isOnline = _driverData['isOnline'] == true;
    final bool isOnBreak = _driverData['isOnBreak'] == true;
    final String spec = (_driverData['specialty'] ?? 'normal').toString();
    final int targetOrders =
        ((_masterCfg['dailyBonusTarget'] ?? 15) as num).toInt();
    final double bonusAmount =
        ((_masterCfg['dailyBonusAmount'] ?? 50) as num).toDouble();
    final bool isSameBonusDay = (_driverData['todayCompletedDate'] ?? '') == _todayDateKey;
    final int todayCount = isSameBonusDay
        ? ((_driverData['todayCompletedCount'] ?? 0) as num).toInt()
        : 0;
    final int remainForBonus =
        (targetOrders - todayCount).clamp(0, targetOrders);

    return RefreshIndicator(
      color: kPrimary,
      onRefresh: () async => await _updateGpsPosition(),
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
        children: [
        StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('driver_notifications')
          .where('driverId', isEqualTo: _driverId)
          .where('isRead', isEqualTo: false)
          .snapshots(),
      builder: (context, nSnap) {
        final notes = nSnap.data?.docs ?? [];
        if (notes.isEmpty) return const SizedBox.shrink();
        final nd = notes.first;
        final ndata = nd.data() as Map<String, dynamic>;
        return Container(
          margin: const EdgeInsets.all(10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.green.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.green.shade600),
          ),
          child: Row(
            children: [
              const Icon(Icons.verified, color: Colors.green, size: 28),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(ndata['title']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                    Text(ndata['body']?.toString() ?? '', style: const TextStyle(fontSize: 12)),
                  ],
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => nd.reference.update({'isRead': true}),
              ),
            ],
          ),
        );
      },
    ),
          // بطاقة الحالة + عداد ساعات العمل + زرار البريك
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: isOnline
                    ? (isOnBreak
                        ? [Colors.orange.shade800, Colors.orange.shade600]
                        : [kPrimary, kAccent])
                    : [Colors.grey.shade800, Colors.grey.shade600],
              ),
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'أهلاً كابتن ${_driverData['name'] ?? ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          Text(
                            'التخصص: ${_specialtyLabel(spec)} | الزون: ${_driverData['zone'] ?? 'عام'}',
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: isOnline,
                      activeColor: Colors.greenAccent,
                      onChanged: (val) async {
                        await DriverHelpers.playClick();
                        await FirebaseFirestore.instance
                            .collection('drivers')
                            .doc(_driverId)
                            .update({
                          'isOnline': val,
                          if (!val) 'isOnBreak': false,
                        });
                        await DriverHelpers.logDriverActivity(
                          action: val ? 'بدأ العمل (متصل الآن)' : 'أنهى العمل (أوفلاين)',
                        );
                        if (val) await _updateGpsPosition();
                      },
                    ),
                  ],
                ),
                const Divider(color: Colors.white24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'ساعات العمل اليومية',
                          style: TextStyle(color: Colors.white70, fontSize: 11),
                        ),
                        Text(
                          _formatDuration(_todayWorkSeconds),
                          style: const TextStyle(
                            color: Colors.amber,
                            fontSize: 20,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    if (isOnline)
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              isOnBreak ? Colors.green : Colors.amber.shade700,
                          foregroundColor: Colors.white,
                        ),
                        icon: Icon(
                          isOnBreak ? Icons.play_arrow : Icons.coffee,
                          size: 18,
                        ),
                        label: Text(
                          isOnBreak ? 'إنهاء البريك' : 'بريك / راحة',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                         onPressed: () async {
                          await DriverHelpers.playClick();
                          final nextBreak = !isOnBreak;
                          await FirebaseFirestore.instance
                              .collection('drivers')
                              .doc(_driverId)
                              .update({'isOnBreak': nextBreak});
                          await DriverHelpers.logDriverActivity(
                            action: nextBreak ? 'بدأ استراحة (بريك)' : 'أنهى البريك وعاد للعمل',
                          );
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 10),

          // شريط التارجت اليومي والبونص (يتغير لحظياً من المدير)
          if (targetOrders > 0 && bonusAmount > 0)
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.blue.shade50,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.blue.shade200),
              ),
              child: Column(
                children: [
                  Text(
                    'التارجت اليومي: $todayCount / $targetOrders رحلة (البونص: ${bonusAmount.toInt()} ج)',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: Colors.blue.shade900,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    remainForBonus == 0
                        ? 'مبروك! حققت التارجت وحصلت على البونص اليوم!'
                        : 'متبقي لك $remainForBonus رحلة اليوم للحصول على بونص ${bonusAmount.toInt()} ج',
                    style: const TextStyle(fontSize: 11.5, color: Colors.black87),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 12),

          // الطلب النشط حالياً مع الكابتن
          StreamBuilder<QuerySnapshot>(
            stream: FirebaseFirestore.instance
                .collection('orders')
                .where('driverId', isEqualTo: _driverId)
                .where('status', whereIn: [
              'accepted',
              'arrived_store',
              'in_progress',
              'arrived_client'
            ]).snapshots(),
            builder: (context, activeSnap) {
                     final activeDocs = activeSnap.data?.docs ?? [];
                      if (activeDocs.isEmpty) {
                        _activeOrderId = null;
                        return const SizedBox.shrink();
                      }
                      _activeOrderId = activeDocs.first.id;

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'الطلب النشط قيد التنفيذ الآن:',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: kPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...activeDocs.map((doc) => _buildActiveOrderCard(doc)),
                  const Divider(height: 24),
                ],
              );
            },
          ),

          // رادار الطلبات المتاحة القريبة
          if (!isOnline)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(
                child: Text(
                  'أنت الآن في وضع غير متاح (أوفلاين).\nفعّل زر الاتصال بالأعلى لاستقبال الطلبات.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Colors.black54),
                ),
              ),
            )
          else if (isOnBreak)
            const Padding(
              padding: EdgeInsets.all(30),
              child: Center(
                child: Text(
                  'أنت الآن في وقت البريك / الراحة.\nاضغط (إنهاء البريك) للعودة لاستقبال الطلبات.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 14, color: Colors.orange),
                ),
              ),
            )
         else if (_activeOrderId != null &&
            (spec == 'ride' || spec == 'banota'))
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(
              child: Text(
                'لديك مشوار نشط حالياً، أنهِ المشوار أولاً لاستقبال مشاوير جديدة',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 14, color: Colors.orange),
              ),
            ),
          )
        else
          StreamBuilder<QuerySnapshot>(
              stream: FirebaseFirestore.instance
                  .collection('orders')
                  .where('status', isEqualTo: 'pending')
                  .snapshots(),
              builder: (context, snap) {
                if (!snap.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(color: kPrimary),
                  );
                }
                final matching = snap.data!.docs
                    .where((d) =>
                        _isOrderMatchingDriver(d.data() as Map<String, dynamic>))
                    .toList();

                if (matching.isEmpty) {
                  return const Padding(
                    padding: EdgeInsets.all(28),
                    child: Center(
                      child: Text(
                        'جاري البحث عن طلبات جديدة في تخصصك...',
                        style: TextStyle(fontSize: 14, color: Colors.black54),
                      ),
                    ),
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'طلبات متاحة الآن (${matching.length}):',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: kPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    ...matching.map((doc) {
                      final o = doc.data() as Map<String, dynamic>;
                      final num price = (o['totalPrice'] ??
                          o['price'] ??
                          o['deliveryFee'] ??
                          0) as num;
                      double distToPickup = 0;
                      if (_currentLatLng != null && o['pickupLat'] != null) {
                        distToPickup = DriverHelpers.calculateDistanceKm(
                          _currentLatLng!,
                          LatLng(
                            (o['pickupLat'] as num).toDouble(),
                            (o['pickupLng'] as num).toDouble(),
                          ),
                        );
                      }

                      return Card(
                        color: kCardPink,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.notifications_active,
                                      color: kPrimary),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      '${o['categoryName'] ?? 'طلب'} - $price ج',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 16,
                                        color: kPrimary,
                                      ),
                                    ),
                                  ),
                                  if (distToPickup > 0)
                                    Chip(
                                      label: Text('يبعد $distToPickup كم'),
                                      backgroundColor: Colors.white,
                                    ),
                                ],
                              ),
                              if (o['isSurgeOrder'] == true)
                                const Text(
                                  '⚡ مشمول بحافز وقت الذروة / المطر',
                                  style: TextStyle(
                                    color: Colors.deepOrange,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                  ),
                                ),
                              const Divider(),
                              Text('الاستلام: ${o['pickupAddress'] ?? ''}'),
                              Text('التسليم: ${o['dropoffAddress'] ?? ''}'),
                              if ((o['itemsBudgetRange'] ?? '')
                                  .toString()
                                  .isNotEmpty)
                                Text(
                                  'سعر المشتريات المتوقع: ${o['itemsBudgetRange']}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.blue,
                                  ),
                                ),
                              Text(
                                'الدفع: ${o['paymentMethod'] == 'transfer' ? 'تحويل للمندوب (إنستاباي/محفظة)' : 'كاش عند الاستلام'}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Colors.green,
                                ),
                              ),
                              if ((o['details'] ?? '').toString().isNotEmpty)
                                Text('التفاصيل: ${o['details']}'),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                height: 46,
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Colors.green.shade700,
                                    foregroundColor: Colors.white,
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                  ),
                                  icon: const Icon(Icons.check_circle),
                                  label: const Text(
                                    'قبول الطلب والبدء فوراً',
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  onPressed: () => _acceptOrder(doc),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildActiveOrderCard(DocumentSnapshot doc) {
    final o = doc.data() as Map<String, dynamic>;
    final String st = (o['status'] ?? 'accepted').toString();
    final num price =
        (o['totalPrice'] ?? o['price'] ?? o['deliveryFee'] ?? 0) as num;
    final bool hasPin = (o['deliveryPin'] ?? '').toString().isNotEmpty;

    return Card(
      color: Colors.white,
      elevation: 4,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: kPrimary, width: 1.5),
      ),
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.delivery_dining, color: kPrimary, size: 28),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'العميل: ${o['clientName'] ?? ''} ($price ج)',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 15,
                      color: kPrimary,
                    ),
                  ),
                ),
              ],
            ),
            const Divider(),
            Text('من: ${o['pickupAddress'] ?? ''}'),
            if ((o['stopAddress'] ?? '').toString().isNotEmpty)
              Text(
                'توقف عند: ${o['stopAddress']}',
                style: const TextStyle(color: Colors.orange),
              ),
            Text('إلى: ${o['dropoffAddress'] ?? ''}'),
            if ((o['details'] ?? '').toString().isNotEmpty)
              Text('التفاصيل: ${o['details']}'),
            if ((o['orderPhotoBase64'] ?? '').toString().isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text(
                'صورة الفاتورة / عنوان العميل (اضغط للتكبير):',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: kPrimary),
              ),
              const SizedBox(height: 4),
              GestureDetector(
                onTap: () {
                  showDialog(
                    context: context,
                    builder: (_) => Dialog(
                      child: InteractiveViewer(
                        child: Image.memory(base64Decode(o['orderPhotoBase64'].toString())),
                      ),
                    ),
                  );
                },
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Image.memory(
                    base64Decode(o['orderPhotoBase64'].toString()),
                    height: 140,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 10),
            Builder(builder: (_) { _watchDriverOrderChat(doc.id); return const SizedBox.shrink(); }),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (o['pickupLat'] != null)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.navigation, color: Colors.green),
                    label: const Text('ملاحة لنقطة الاستلام'),
                    onPressed: () => DriverHelpers.openGoogleMapsNavigation(
                      (o['pickupLat'] as num).toDouble(),
                      (o['pickupLng'] as num).toDouble(),
                    ),
                  ),
                if (o['dropoffLat'] != null &&
                    !(o['clientId'] ?? '').toString().startsWith('B2B_'))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.navigation, color: Colors.red),
                    label: const Text('ملاحة لنقطة التسليم'),
                    onPressed: () => DriverHelpers.openGoogleMapsNavigation(
                      (o['dropoffLat'] as num).toDouble(),
                      (o['dropoffLng'] as num).toDouble(),
                    ),
                  ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                  ),
                  icon: const Icon(Icons.chat, size: 18),
                  label: Text((o['clientId'] ?? '').toString().startsWith('B2B_')
                      ? 'شات المتجر'
                      : 'شات العميل'),
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => DriverChatScreen(
                          chatDocPath: 'orders/${doc.id}/messages',
                          title: 'محادثة ${o['clientName'] ?? ''}',
                        ),
                      ),
                    );
                  },
                ),
                if ((o['clientPhone'] ?? '').toString().isNotEmpty)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.call, color: Colors.green),
                    label: Text((o['clientId'] ?? '').toString().startsWith('B2B_')
                        ? 'اتصال بالمتجر'
                        : 'اتصال'),
                    onPressed: () => DriverHelpers.callPhone(o['clientPhone']),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            if (st == 'accepted')
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blue.shade800,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => _updateOrderStatus(doc, 'arrived_store'),
                  child: const Text('وصلت نقطة الاستلام / الانطلاق'),
                ),
              )
           else if (st == 'arrived_store')
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.orange.shade800,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => _handlePickupWithReceiptDialog(doc),
                  child: const Text('تم الاستلام / الشراء وبدأت التحرك للعميل'),
                ),
              )

            else if (st == 'in_progress')
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.teal.shade700,
                    foregroundColor: Colors.white,
                  ),
                  onPressed: () => _updateOrderStatus(doc, 'arrived_client'),
                  child: const Text('وصلت عند العميل الآن'),
                ),
              )
             else if (st == 'arrived_client') ...[
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.green.shade700,
                      foregroundColor: Colors.white,
                    ),
                    icon: Icon(hasPin ? Icons.qr_code_scanner : Icons.check),
                    label: Text(
                      hasPin
                          ? 'مسح QR أو إدخال الكود لتسليم الطلب'
                          : 'إنهاء الرحلة وتحصيل $price ج',
                    ),
                    onPressed: () {
                      if (hasPin) {
                        setState(() => _tabIndex = 1);
                      } else {
                        _completeOrderWithVerification(doc);
                      }
                    },
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.red.shade700,
                      side: BorderSide(color: Colors.red.shade700),
                    ),
                    icon: const Icon(Icons.cancel_outlined, size: 20),
                    label: const Text('إلغاء العميل بعد الوصول (تعويض للمندوب)'),
                    onPressed: () async {
                      final compFee = ((_masterCfg['clientCancelCompensationFee'] ?? 15) as num).toDouble();
                      final ok = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => Directionality(
                          textDirection: TextDirection.rtl,
                          child: AlertDialog(
                            title: const Text('تأكيد إلغاء العميل بعد الوصول'),
                            content: Text(
                              'سيتم إلغاء الطلب وإضافة تعويض ($compFee ج) بالكامل إلى رصيد أرباحك الشخصية (100% للمندوب بدون عمولة). هل أنت متأكد؟',
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('تراجع'),
                              ),
                              ElevatedButton(
                                style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('تأكيد التعويض والإلغاء'),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (ok == true) {
                        await doc.reference.update({
                          'status': 'cancelled',
                          'cancelledBy': 'client_after_arrival',
                          'compensationFee': compFee,
                          'adminCommission': 0.0,
                          'driverNetEarning': compFee,
                          'cancelledAt': FieldValue.serverTimestamp(),
                        });
                        _activeOrderId = null;
                        _snack('تم تسجيل إلغاء العميل وإضافة $compFee ج تعويض 100% لك');
                      }
                    },
                  ),
                ),
              ],
           ], 
        ),
      ),
    );
  }

  // ==================== التبويب 2: المسح السريع QR Code أو PIN ====================
  Widget _buildQrAndPinTab() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('orders')
          .where('driverId', isEqualTo: _driverId)
          .where('status', whereIn: [
        'accepted',
        'arrived_store',
        'in_progress',
        'arrived_client'
      ]).snapshots(),
      builder: (context, snap) {
        final docs = snap.data?.docs ?? [];
         if (docs.isEmpty) {
          return RefreshIndicator(
            color: kPrimary,
            onRefresh: _manualRefreshTab,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              children: const [
                SizedBox(height: 140),
                Padding(
                  padding: EdgeInsets.all(24),
                  child: Text(
                    'لا يوجد طلب نشط حالياً لمسح QR Code أو إدخال كود التسليم.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 15, color: Colors.black54),
                  ),
                ),
              ],
            ),
          );
        }

        final activeDoc = docs.first;
        final o = activeDoc.data() as Map<String, dynamic>;

        return RefreshIndicator(
          color: kPrimary,
          onRefresh: _manualRefreshTab,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
            const Text(
              'تأكيد تسليم الطلب للعميل',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: kPrimary,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'العميل: ${o['clientName'] ?? ''} | المطلوب تحصيله: ${o['totalPrice'] ?? o['deliveryFee'] ?? 0} ج',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13.5, color: Colors.black87),
            ),
            const SizedBox(height: 16),
            if (_scannerOpen)
              SizedBox(
                height: 260,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: MobileScanner(
                    onDetect: (capture) {
                      final barcodes = capture.barcodes;
                      if (barcodes.isNotEmpty &&
                          barcodes.first.rawValue != null) {
                        _completeOrderWithVerification(
                          activeDoc,
                          scannedRaw: barcodes.first.rawValue,
                        );
                      }
                    },
                  ),
                ),
              )
            else
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: kPrimary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                  ),
                ),
                icon: const Icon(Icons.qr_code_scanner, size: 26),
                label: const Text(
                  'فتح الكاميرا لمسح QR Code العميل',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                ),
                onPressed: () => setState(() => _scannerOpen = true),
              ),
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Center(
                child: Text(
                  'أو أدخل كود التسليم المكون من 4 أرقام يدوياً:',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            TextField(
              controller: _pinInputCtrl,
              keyboardType: TextInputType.number,
              maxLength: 4,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.bold,
                letterSpacing: 8,
              ),
              decoration: InputDecoration(
                hintText: '0000',
                filled: true,
                fillColor: Colors.white,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            const SizedBox(height: 10),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green.shade700,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                ),
              ),
              onPressed: () => _completeOrderWithVerification(
                activeDoc,
                manualPin: _pinInputCtrl.text,
              ),
              child: const Text(
                'تأكيد الكود وإنهاء الطلب',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ],
          ),
        );
      },
    );
  }
  // ==================== التبويب 3: أرباحي وسجلي ====================
  Widget _buildEarningsAndHistoryTab() {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('orders')
          .where('driverId', isEqualTo: _driverId)
          .where('status', whereIn: ['completed', 'cancelled'])
          .snapshots(),
      builder: (context, snap) {
        if (!snap.hasData) {
          return const Center(child: CircularProgressIndicator(color: kPrimary));
        }
        final docs = snap.data!.docs.where((d) {
          final m = d.data() as Map<String, dynamic>;
          return m['status'] == 'completed' || m['cancelledBy'] == 'client_after_arrival';
        }).toList();
        double totalCash = 0;
        double totalNet = 0;
        double totalAdmin = 0;

        for (final d in docs) {
          final m = d.data() as Map<String, dynamic>;
          final double t =
              ((m['totalPrice'] ?? m['price'] ?? m['deliveryFee'] ?? 0) as num)
                  .toDouble();
          final double adm = ((m['adminCommission'] ?? 0) as num).toDouble();
          final double net = ((m['driverNetEarning'] ?? (t - adm)) as num).toDouble();
          if (m['status'] == 'completed') totalCash += t;
          totalAdmin += adm;
          totalNet += net;
        }

          return RefreshIndicator(
          color: kPrimary,
          onRefresh: _manualRefreshTab,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(14),
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: kCardPink,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'ملخص أرباحي (${docs.length} رحلة):',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                      color: kPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'إجمالي الكاش المحصل: ${totalCash.toStringAsFixed(1)} ج',
                    style: const TextStyle(fontSize: 14),
                  ),
                  Text(
                    'صافي ربحي الشخصي: ${totalNet.toStringAsFixed(1)} ج',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      color: Colors.green.shade800,
                    ),
                  ),
                  Text(
                    'نسبة الإدارة: ${totalAdmin.toStringAsFixed(1)} ج',
                    style: const TextStyle(fontSize: 13, color: Colors.black54),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            if (docs.isEmpty)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('لا توجد رحلات مكتملة بعد'),
                ),
              ),
            ...docs.map((d) {
              final m = d.data() as Map<String, dynamic>;
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  leading: const CircleAvatar(
                    backgroundColor: kPrimary,
                    child: Icon(Icons.check, color: Colors.white),
                  ),
                  title: Text(
                    '${m['categoryName'] ?? 'طلب'} - ${m['totalPrice'] ?? m['deliveryFee'] ?? 0} ج',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text(
                    'العميل: ${m['clientName'] ?? ''}\nإلى: ${m['dropoffAddress'] ?? ''}',
                  ),
                  isThreeLine: true,
                ),
              );
            }),
          ],
          ),
        );
      },
    );
  }

  // ==================== التبويب 4: حسابي والدعم ====================
  Widget _buildAccountAndSupportTab() {
    final double debt = ((_driverData['debtBalance'] ?? 0) as num).toDouble();
    final double maxDebt = ((_driverData['customMaxDebt'] ??
                _driverData['debtLimit'] ??
                _driverData['maxDebt'] ??
                _driverData['customDebtLimit'] ??
                _masterCfg['maxDriverDebt'] ??
                100) as num)
            .toDouble();
    final String spec = (_driverData['specialty'] ?? 'normal').toString();
    final String veh = (_driverData['vehicleType'] ?? 'bike').toString();
    final String vCash = (_masterCfg['vodafoneCashNumber'] ??
            DriverHelpers.defaultVodafoneCash)
        .toString();
    final String instaPay = (_masterCfg['instaPayAccount'] ?? '').toString();
    final String waNumber = (_masterCfg['supportWhatsapp'] ??
            DriverHelpers.defaultSupportWhatsapp)
        .toString();
    final String aboutText = (_masterCfg['aboutText'] ??
            'منظومة أسماء المصطفى للتوصيل السريع والمشاوير والشحن في جميع محافظات مصر.')
        .toString();
    final String instructionsText = (_masterCfg['driverInstructionsText'] ??
            '1. حافظ على تفعيل GPS والموقع طوال فترة العمل.\n2. تأكد من مسح QR Code أو استلام كود PIN قبل تسليم الطلب.\n3. سدد المديونية قبل الوصول للحد الأقصى لضمان استمرار استقبال الطلبات.')
        .toString();

        return RefreshIndicator(
      color: kPrimary,
      onRefresh: _manualRefreshTab,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(14),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: kCardPink,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'الكابتن: ${_driverData['name'] ?? ''}',
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: kPrimary,
                ),
              ),
              Text('الهاتف: ${_driverData['phone'] ?? ''}'),
              Text('التخصص الحالي: ${_specialtyLabel(spec)}'),
              Text(
                'المركبة: ${_vehicleLabel(veh)} | الزون: ${_driverData['zone'] ?? 'عام'}',
              ),
              Text(
                'كود الدعوة الخاص بك: ${(_driverData['referralCode'] ?? '').toString().startsWith('Asmaa_') ? _driverData['referralCode'] : 'Asmaa_Elmostafa_3112${_driverId.length >= 4 ? _driverId.substring(_driverId.length - 4) : _driverId}'}',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: kPrimary,
                ),
              ),
              Text(
                'العهدة النقدية المتاحة معك: ${((_driverData['cashInHand'] ?? 500) as num).toInt()} ج',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.green,
                ),
              ),
              const Divider(height: 20),
              Center(
                child: Text(
                  'المديونية الحالية: ${debt.toStringAsFixed(1)} ج (الحد: ${maxDebt.toInt()} ج)',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 42),
                ),
                icon: const Icon(Icons.phone_android),
                label: const Text('تغيير رقم الهاتف'),
                onPressed: _changePhoneDialog,
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 42),
                ),
                icon: const Icon(Icons.swap_horiz),
                label: const Text('طلب تغيير التخصص (بإذن المدير)'),
                onPressed: _requestSpecialtyChangeDialog,
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 42),
                ),
                icon: const Icon(Icons.payments),
                label: const Text('تحديث العهدة النقدية (الكاش معك)'),
                onPressed: _updateCashInHandDialog,
              ),
              const SizedBox(height: 6),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 42),
                ),
                icon: const Icon(Icons.badge),
                label: const Text('تحديث المركبة والرخص'),
                     onPressed: () async {
                        await FirebaseFirestore.instance
                            .collection('drivers')
                            .doc(_driverId)
                            .update({'isApproved': false});
                        if (!mounted) return;
                        Navigator.pushReplacement(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                DriverDocumentsScreen(driverId: _driverId),
                          ),
                        );
                      },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: kCardPink,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'سداد المديونية للإدارة:',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: kPrimary,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'رقم فودافون كاش / المحفظة: $vCash',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              if (instaPay.isNotEmpty)
                Text(
                  'حساب إنستاباي: $instaPay',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: kPrimary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(22),
                    ),
                  ),
                  icon: const Icon(Icons.receipt_long),
                  label: const Text(
                    'رفع صورة إيصال السداد',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  onPressed: _uploadDebtReceipt,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: kCardPink,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
                      children: [
                        const Text(
                          'شارك تطبيقات أسماء المصطفى (QR)',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: kPrimary,
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  color: Colors.white,
                                  child: QrImageView(
                                    data: (_masterCfg['clientUpdateUrl'] ??
                                            'https://google.com')
                                        .toString(),
                                    version: QrVersions.auto,
                                    size: 110,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'تطبيق العميل',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12),
                                ),
                              ],
                            ),
                            Column(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(6),
                                  color: Colors.white,
                                  child: QrImageView(
                                    data: (_masterCfg['driverUpdateUrl'] ??
                                            'https://drive.google.com/file/d/1YpJL00Csc-6UMeM9RfQ3xDXGI1ssZaPO/view?usp=drivesdk')
                                        .toString(),
                                    version: QrVersions.auto,
                                    size: 110,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'تطبيق الكابتن',
                                  style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
          ),
        ),
        const SizedBox(height: 12),
        Container(
          decoration: BoxDecoration(
            color: kCardPink,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.support_agent, color: kPrimary),
                title: const Text(
                  'محادثة الدعم الفني المباشرة',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => DriverChatScreen(
                        chatDocPath: 'driver_support/$_driverId/messages',
                        title: 'الدعم الفني المباشر للكباتن',
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.chat, color: Colors.green),
                title: const Text(
                  'مراسلة الإدارة على واتساب أعمال',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                onTap: () {
                  DriverHelpers.openWhatsApp(
                    waNumber,
                    'مرحباً إدارة أسماء المصطفى، معكم الكابتن ${_driverData['name'] ?? ''} ($_driverId)',
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.menu_book, color: Colors.blue),
                title: const Text(
                  'إرشادات العمل للكباتن',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                onTap: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => Directionality(
                      textDirection: TextDirection.rtl,
                      child: AlertDialog(
                        title: const Text(
                          'إرشادات العمل للكباتن',
                          style: TextStyle(color: kPrimary),
                        ),
                        content: SingleChildScrollView(
                          child: Text(instructionsText),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('حسناً'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(Icons.info_outline, color: kPrimary),
                title: const Text(
                  'حول أسماء المصطفى للتوصيل',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text(
                  aboutText,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                onTap: () {
                  showDialog(
                    context: context,
                    builder: (ctx) => Directionality(
                      textDirection: TextDirection.rtl,
                      child: AlertDialog(
                        title: const Text(
                          'حول أسماء المصطفى للتوصيل',
                          style: TextStyle(color: kPrimary),
                        ),
                        content: SingleChildScrollView(child: Text(aboutText)),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('إغلاق'),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.red,
            side: const BorderSide(color: Colors.red),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(22),
            ),
          ),
          icon: const Icon(Icons.logout),
          label: const Text(
            'تسجيل الخروج',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          onPressed: () async {
            final prefs = await SharedPreferences.getInstance();
            await prefs.clear();
            if (mounted) {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
                (_) => false,
              );
            }
          },
        ),
       const SizedBox(height: 10),
        TextButton.icon(
          icon: const Icon(Icons.delete_forever, color: Colors.grey),
          label: const Text('حذف حساب الكابتن نهائياً', style: TextStyle(color: Colors.grey, fontSize: 12)),
          onPressed: () async {
            final ok = await showDialog<bool>(
              context: context,
              builder: (ctx) => Directionality(
                textDirection: TextDirection.rtl,
                child: AlertDialog(
                  title: const Text('تأكيد حذف الحساب'),
                  content: const Text('هل أنت متأكد من حذف حسابك نهائياً؟ سيتم مسح بياناتك ولا يمكن التراجع.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('حذف نهائي'),
                    ),
                  ],
                ),
              ),
            );
            if (ok == true) {
              await FirebaseFirestore.instance.collection('drivers').doc(_driverId).delete();
              final prefs = await SharedPreferences.getInstance();
              await prefs.clear();
              if (mounted) {
                Navigator.pushAndRemoveUntil(
                  context,
                  MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
                  (_) => false,
                );
              }
            }
          },
        ),
      ],
      ),
    );
  }
}

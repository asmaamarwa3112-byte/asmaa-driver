import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/driver_helpers.dart';
import 'driver_chat_screen.dart';
import 'driver_home_screen.dart';

class DriverAuthScreen extends StatefulWidget {
  const DriverAuthScreen({super.key});

  @override
  State<DriverAuthScreen> createState() => _DriverAuthScreenState();
}

class _DriverAuthScreenState extends State<DriverAuthScreen> {
  static const Color kPrimary = Color(0xFF880E4F);
  static const Color kAccent = Color(0xFFD81B60);

  bool _isLogin = false;
  bool _loading = false;
  bool _obscure = true;

  final _nameCtrl = TextEditingController();
  final _nidCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _plateCtrl = TextEditingController();
  final _refCtrl = TextEditingController();

  String _gender = 'male';
  String _vehicleType = 'bike';
  String _specialty = 'normal';

  String _hashPass(String raw) {
    return sha256.convert(utf8.encode('ASMAA_DRV_SALT_$raw')).toString();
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

  Future<void> _submitAuth() async {
    final phone = _phoneCtrl.text.trim();
    final pass = _passCtrl.text.trim();

    if (phone.length < 11) {
      _snack('يرجى إدخال رقم هاتف صحيح مكون من 11 رقم', isError: true);
      return;
    }
    if (pass.length < 6) {
      _snack('كلمة المرور يجب أن تكون 6 أحرف أو أرقام على الأقل', isError: true);
      return;
    }

    setState(() => _loading = true);
    await DriverHelpers.playClick();

    try {
      final col = FirebaseFirestore.instance.collection('drivers');
      if (_isLogin) {
        final doc = await col.doc(phone).get();
        if (!doc.exists) {
          _snack('هذا الرقم غير مسجل، يرجى إنشاء حساب جديد', isError: true);
          return;
        }
        final d = doc.data()!;
        if (d['isBlocked'] == true) {
       _snack('هذا الحساب محظور من الإدارة ولا يمكنه الدخول', isError: true);
       return;
             }
        
        if (d['passwordHash'] != _hashPass(pass)) {
          _snack('كلمة المرور غير صحيحة', isError: true);
          return;
        }
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('driver_id', phone);
        await prefs.setString('driver_name', (d['name'] ?? '').toString());
        await prefs.setString('driver_phone', phone);

        if (!mounted) return;
        if (d['isApproved'] == true) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => const DriverHomeScreen()),
          );
        } else {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(
              builder: (_) => DriverDocumentsScreen(driverId: phone),
            ),
          );
        }
      } else {
        final name = _nameCtrl.text.trim();
        final nid = _nidCtrl.text.trim();
        if (name.split(' ').length < 3) {
          _snack('يرجى كتابة الاسم الرباعي بالكامل', isError: true);
          return;
        }
        if (nid.length != 14) {
          _snack('يرجى إدخال الرقم القومي الصحيح (14 رقم)', isError: true);
          return;
        }

        final existing = await col.doc(phone).get();
        if (existing.exists) {
          _snack('رقم الهاتف مسجل بالفعل، اختر تسجيل الدخول', isError: true);
          return;
        }

        final nidCheck =
            await col.where('nationalId', isEqualTo: nid).limit(1).get();
        if (nidCheck.docs.isNotEmpty) {
          _snack('الرقم القومي مسجل بحساب آخر مسبقاً', isError: true);
          return;
        }

        final myCode =
       'Asmaa_Elmostafa_3112${phone.substring(phone.length - 4)}';
        await col.doc(phone).set({
          'driverId': phone,
          'name': name,
          'nationalId': nid,
          'phone': phone,
          'passwordHash': _hashPass(pass),
          'gender': _gender,
          'vehicleType': _vehicleType,
          'plateNumber': _plateCtrl.text.trim(),
          'specialty': _specialty == 'b2b_only' ? 'normal' : _specialty,
          'isB2BOnly': _specialty == 'b2b_only',
          'zone': 'يتم التحديد من الإدارة',
          'referralCode': myCode,
          'invitedByCode': _refCtrl.text.trim(),
          'isApproved': false,
          'isOnline': false,
          'isOnBreak': false,
          'isBlocked': false,
          'debtBalance': 0.0,
          'cashInHand': 500.0,
          'rating': 5.0,
          'completedOrders': 0,
          'createdAt': FieldValue.serverTimestamp(),
        });
       await FirebaseFirestore.instance.collection('admin_live_alerts').add({
          'type': 'new_driver',
          'title': 'تسجيل كابتن جديد: $name',
          'body': 'الهاتف: $phone | التخصص: $_specialty',
          'userId': phone,
          'createdAt': FieldValue.serverTimestamp(),
        });
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('driver_id', phone);
        await prefs.setString('driver_name', name);
        await prefs.setString('driver_phone', phone);

        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => DriverDocumentsScreen(driverId: phone),
          ),
        );
      }
    } catch (e) {
      _snack('خطأ: $e', isError: true);
    } finally {

      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _nidCtrl.dispose();
    _phoneCtrl.dispose();
    _passCtrl.dispose();
    _plateCtrl.dispose();
    _refCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        backgroundColor: const Color(0xFFFDF8FA),
        appBar: AppBar(
          backgroundColor: kPrimary,
          foregroundColor: Colors.white,
          centerTitle: true,
          title: const Text(
            'كابتن أسماء المصطفى',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
        ),
        body: AsmaaDriverWatermark(
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/logo.png',
                      width: 85,
                      height: 85,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const CircleAvatar(
                        radius: 40,
                        backgroundColor: kPrimary,
                        child: Icon(
                          Icons.delivery_dining,
                          color: Colors.white,
                          size: 42,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  _isLogin ? 'تسجيل دخول الكابتن' : 'تسجيل حساب كابتن جديد',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: kPrimary,
                  ),
                ),
                const SizedBox(height: 16),
                if (!_isLogin) ...[
                  TextField(
                    controller: _nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'الاسم الرباعي بالكامل',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _nidCtrl,
                    keyboardType: TextInputType.number,
                    maxLength: 14,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: 'الرقم القومي (14 رقم)',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    value: _gender,
                    decoration: InputDecoration(
                      labelText: 'النوع',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'male',
                        child: Text('ذكر (كابتن)'),
                      ),
                      DropdownMenuItem(
                        value: 'female',
                        child: Text('أنثى (كابتن بنوتة)'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _gender = v;
                          if (_gender == 'male' && _specialty == 'banota') {
                            _specialty = 'normal';
                          }
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    value: _vehicleType,
                    decoration: InputDecoration(
                      labelText: 'نوع المركبة',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'bike',
                        child: Text('موتوسيكل / دراجة بخارية'),
                      ),
                      DropdownMenuItem(
                        value: 'car',
                        child: Text('سيارة مكيفة'),
                      ),
                      DropdownMenuItem(
                        value: 'tricycle',
                        child: Text('تروسيكل نقل'),
                      ),
                      DropdownMenuItem(
                        value: 'truck',
                        child: Text('عربية نقل / ربع نقل'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _vehicleType = v);
                    },
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _plateCtrl,
                    decoration: InputDecoration(
                      labelText: 'رقم لوحة المركبة (اختياري)',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                                   StreamBuilder<DocumentSnapshot>(
                    stream: FirebaseFirestore.instance
                        .collection('app_config')
                        .doc('master')
                        .snapshots(),
                    builder: (context, cfgSnap) {
                      final disabled = Map<String, dynamic>.from(
                          (cfgSnap.data?.data() as Map<String, dynamic>?)?['disabledServices'] ?? {});
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'اختر تخصص عملك (تخصص واحد فقط إجباري):',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: kPrimary,
                              fontSize: 14,
                            ),
                          ),
                          if (disabled['normal'] != true)
                            RadioListTile<String>(
                              activeColor: kPrimary,
                              value: 'normal',
                              groupValue: _specialty,
                              title: const Text('توصيل طلبات (مطاعم / صيدليات / سوبرماركت)'),
                              onChanged: (v) => setState(() => _specialty = v!),
                            ),
                          if (disabled['ride'] != true)
                            RadioListTile<String>(
                              activeColor: kPrimary,
                              value: 'ride',
                              groupValue: _specialty,
                              title: const Text('وصلني مشوار (توصيل أفراد)'),
                              onChanged: (v) => setState(() => _specialty = v!),
                            ),
                          if (_gender == 'female' && disabled['banota'] != true)
                            RadioListTile<String>(
                              activeColor: kAccent,
                              value: 'banota',
                              groupValue: _specialty,
                              title: const Text('مشوار بنوتة (للسيدات فقط)'),
                              onChanged: (v) => setState(() => _specialty = v!),
                            ),
                          if (disabled['shipping'] != true)
                            RadioListTile<String>(
                              activeColor: kPrimary,
                              value: 'shipping',
                              groupValue: _specialty,
                              title: const Text('اشحن أي حاجة (نقل بضائع وأغراض)'),
                              onChanged: (v) => setState(() => _specialty = v!),
                            ),
                          RadioListTile<String>(
                            activeColor: Colors.indigo,
                            value: 'b2b_only',
                            groupValue: _specialty,
                            title: const Text('مندوب متاجر وصيدليات B2B فقط'),
                            onChanged: (v) => setState(() => _specialty = v!),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _refCtrl,
                    decoration: InputDecoration(
                      labelText: 'كود دعوة كابتن زميلك (اختياري)',
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                ],
                TextField(
                  controller: _phoneCtrl,
                  keyboardType: TextInputType.phone,
                  maxLength: 11,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: 'رقم الهاتف',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _passCtrl,
                  obscureText: _obscure,
                  decoration: InputDecoration(
                    labelText: 'كلمة المرور',
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(
                        _obscure ? Icons.visibility_off : Icons.visibility,
                      ),
                      onPressed: () => setState(() => _obscure = !_obscure),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  height: 52,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: kPrimary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(25),
                      ),
                    ),
                    onPressed: _loading ? null : _submitAuth,
                    child: _loading
                        ? const CircularProgressIndicator(color: Colors.white)
                        : Text(
                            _isLogin
                                ? 'تسجيل الدخول'
                                : 'إنشاء حساب ورفع المستندات',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                TextButton(
                  onPressed: () => setState(() => _isLogin = !_isLogin),
                  child: Text(
                    _isLogin
                        ? 'ليس لديك حساب؟ تسجيل كابتن جديد'
                        : 'لديك حساب بالفعل؟ تسجيل الدخول',
                    style: const TextStyle(
                      color: kPrimary,
                      fontWeight: FontWeight.bold,
                    ),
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

class DriverDocumentsScreen extends StatefulWidget {
  final String driverId;
  const DriverDocumentsScreen({super.key, required this.driverId});

  @override
  State<DriverDocumentsScreen> createState() => _DriverDocumentsScreenState();
}

class _DriverDocumentsScreenState extends State<DriverDocumentsScreen> {
  static const Color kPrimary = Color(0xFF880E4F);
  bool _uploading = false;

  Future<void> _uploadDoc(String fieldName) async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 45,
      maxWidth: 700,
    );
    if (picked == null) return;
    setState(() => _uploading = true);
    try {
      final bytes = await File(picked.path).readAsBytes();
      await FirebaseFirestore.instance
          .collection('drivers')
          .doc(widget.driverId)
          .update({fieldName: base64Encode(bytes)});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('تم رفع الصورة بنجاح'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: StreamBuilder<DocumentSnapshot>(
        stream: FirebaseFirestore.instance
            .collection('drivers')
            .doc(widget.driverId)
            .snapshots(),
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Scaffold(
              body: Center(child: CircularProgressIndicator(color: kPrimary)),
            );
          }
     final docExists = snap.data?.exists ?? false;
     final d = (snap.data?.data() as Map<String, dynamic>?) ?? {};
     if (!docExists || d['isBlocked'] == true) {
       WidgetsBinding.instance.addPostFrameCallback((_) async {
         final prefs = await SharedPreferences.getInstance();
         await prefs.clear();
         if (mounted) {
           Navigator.pushReplacement(
             context,
             MaterialPageRoute(builder: (_) => const DriverAuthScreen()),
           );
         }
       });
       return const Scaffold(body: Center(child: CircularProgressIndicator()));
     }
     if (d['isApproved'] == true) {
       WidgetsBinding.instance.addPostFrameCallback((_) {
         if (mounted) {
           Navigator.pushReplacement(
             context,
             MaterialPageRoute(builder: (_) => const DriverHomeScreen()),
           );
         }
       });
     }

     const bool needsDrivingLicense = true;

          return Scaffold(
            backgroundColor: const Color(0xFFFDF8FA),
            appBar: AppBar(
              backgroundColor: kPrimary,
              foregroundColor: Colors.white,
              title: const Text('استكمال المستندات والاعتماد'),
              actions: [
                IconButton(
                  icon: const Icon(Icons.logout),
                  onPressed: () async {
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.clear();
                    if (mounted) {
                      Navigator.pushReplacement(
                        context,
                        MaterialPageRoute(
                            builder: (_) => const DriverAuthScreen()),
                      );
                    }
                  },
                ),
              ],
            ),
        body: AsmaaDriverWatermark(
        child: SafeArea(
          child: ListView(
            padding: const EdgeInsets.all(14),
            children: [
                  if (_uploading) const LinearProgressIndicator(color: kPrimary),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade100,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.amber.shade400),
                    ),
                    child: const Text(
                      'حسابك قيد المراجعة من الإدارة. يرجى تصوير المستندات المطلوبة بالكاميرا، وسيتم تفعيل حسابك فور اعتماد المدير.',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: kPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _docTile(
                    '1. صورة البطاقة الشخصية (وش)',
                    (d['idFrontBase64'] ?? '').toString().isNotEmpty,
                    () => _uploadDoc('idFrontBase64'),
                  ),
                  _docTile(
                    '2. صورة البطاقة الشخصية (ضهر)',
                    (d['idBackBase64'] ?? '').toString().isNotEmpty,
                    () => _uploadDoc('idBackBase64'),
                  ),
                  _docTile(
                    '3. صورة رخصة المركبة',
                    (d['vehicleLicenseBase64'] ?? '').toString().isNotEmpty,
                    () => _uploadDoc('vehicleLicenseBase64'),
                  ),
                  if (needsDrivingLicense)
                    _docTile(
                      '4. صورة رخصة القيادة (إجباري لتخصصك)',
                      (d['drivingLicenseBase64'] ?? '').toString().isNotEmpty,
                      () => _uploadDoc('drivingLicenseBase64'),
                    ),
                  _docTile(
                    needsDrivingLicense
                        ? '5. صورة سيلفي حي للكابتن'
                        : '4. صورة سيلفي حي للكابتن',
                    (d['driverPhotoBase64'] ?? '').toString().isNotEmpty,
                    () => _uploadDoc('driverPhotoBase64'),
                  ),
                  const SizedBox(height: 14),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      side: const BorderSide(color: Colors.green),
                    ),
                    icon: const Icon(Icons.chat, color: Colors.green),
                    label: const Text(
                      'تواصل مع الإدارة لتسريع الاعتماد (واتساب)',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      DriverHelpers.openWhatsApp(
                        DriverHelpers.defaultSupportWhatsapp,
                        'مرحباً إدارة أسماء المصطفى، أنا الكابتن ${d['name'] ?? ''} (${widget.driverId}) رفعت مستنداتي وأرجو مراجعة وتفعيل حسابي.',
                      );
                    },
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      side: const BorderSide(color: kPrimary),
                    ),
                    icon: const Icon(Icons.support_agent, color: kPrimary),
                    label: const Text(
                      'محادثة الدعم المباشر داخل التطبيق',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    onPressed: () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => DriverChatScreen(
                            chatDocPath:
                                'driver_support/${widget.driverId}/messages',
                            title: 'دعم الكباتن - إدارة أسماء المصطفى',
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
          );
        },
      ),
    );
  }

  Widget _docTile(String title, bool done, VoidCallback onPick) {
    return Card(
      color: const Color(0xFFFCE4EC),
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      child: ListTile(
        leading: Icon(
          done ? Icons.check_circle : Icons.camera_alt,
          color: done ? Colors.green : kPrimary,
          size: 28,
        ),
        title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text(
          done ? 'تم الرفع بنجاح ✓' : 'مطلوب التصوير بالكاميرا',
          style: TextStyle(
            color: done ? Colors.green.shade800 : Colors.black54,
            fontSize: 12,
          ),
        ),
        trailing: ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: kPrimary,
            foregroundColor: Colors.white,
          ),
          onPressed: onPick,
          child: Text(done ? 'تغيير' : 'تصوير'),
        ),
      ),
    );
  }
}
class AsmaaDriverWatermark extends StatefulWidget {
  final Widget child;
  const AsmaaDriverWatermark({super.key, required this.child});

  @override
  State<AsmaaDriverWatermark> createState() => _AsmaaDriverWatermarkState();
}

class _AsmaaDriverWatermarkState extends State<AsmaaDriverWatermark>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scaleAnim;
  late final Animation<Offset> _slideAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();

    _scaleAnim = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.16)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.16, end: 1.02)
            .chain(CurveTween(curve: Curves.easeIn)),
        weight: 10,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.02, end: 1.12)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 12,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.12, end: 1.0)
            .chain(CurveTween(curve: Curves.easeInOut)),
        weight: 16,
      ),
      TweenSequenceItem(
        tween: ConstantTween<double>(1.0),
        weight: 50,
      ),
    ]).animate(_ctrl);

    _slideAnim = Tween<Offset>(
      begin: const Offset(-0.015, -0.01),
      end: const Offset(0.015, 0.01),
    ).animate(
      CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: ClipRect(
              child: SlideTransition(
                position: _slideAnim,
                child: ScaleTransition(
                  scale: _scaleAnim,
                  child: OverflowBox(
                    maxWidth: 900,
                    maxHeight: 1400,
                    child: Transform.rotate(
                      angle: -0.45,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(
                          7,
                          (_) => Padding(
                            padding: const EdgeInsets.symmetric(vertical: 28),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: List.generate(
                                3,
                                (_) => Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'أسماء💞مصطفى',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: const Color(0xFF881337)
                                            .withOpacity(0.35),
                                      ),
                                    ),
                                    Text(
                                      'ASMAA💞MOSTAFA',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold,
                                        letterSpacing: 2,
                                        color: const Color(0xFF881337)
                                            .withOpacity(0.35),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        widget.child,
      ],
    );
  }
}

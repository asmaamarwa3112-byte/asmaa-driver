import 'dart:convert';
import 'dart:io';
import 'package:audioplayers/audioplayers.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';
import '../utils/driver_helpers.dart';
import 'driver_auth_screen.dart';

class DriverChatScreen extends StatefulWidget {
  final String chatDocPath;
  final String title;

  const DriverChatScreen({
    super.key,
    required this.chatDocPath,
    required this.title,
  });

  @override
  State<DriverChatScreen> createState() => _DriverChatScreenState();
}

class _DriverChatScreenState extends State<DriverChatScreen> {
  static const Color kPrimary = Color(0xFF880E4F);
  final _msgCtrl = TextEditingController();
  final _recorder = AudioRecorder();
  final _audioPlayer = AudioPlayer();
  bool _isRecording = false;
  bool _isSending = false;

  Future<void> _sendText() async {
    final txt = _msgCtrl.text.trim();
    if (txt.isEmpty) return;
    _msgCtrl.clear();
    await DriverHelpers.playClick();
    await FirebaseFirestore.instance.collection(widget.chatDocPath).add({
      'sender': 'driver',
      'type': 'text',
      'text': txt,
      'createdAt': FieldValue.serverTimestamp(),
    });
  }

  Future<void> _sendCameraPhoto() async {
    final picked = await ImagePicker().pickImage(
      source: ImageSource.camera,
      imageQuality: 45,
      maxWidth: 700,
    );
    if (picked == null) return;
    setState(() => _isSending = true);
    try {
      final bytes = await File(picked.path).readAsBytes();
      await FirebaseFirestore.instance.collection(widget.chatDocPath).add({
        'sender': 'driver',
        'type': 'image',
        'imageBase64': base64Encode(bytes),
        'createdAt': FieldValue.serverTimestamp(),
      });
    } finally {
      if (mounted) setState(() => _isSending = false);
    }
  }

  Future<void> _toggleRecordVoice() async {
    if (_isRecording) {
      final path = await _recorder.stop();
      setState(() => _isRecording = false);
      if (path != null) {
        final bytes = await File(path).readAsBytes();
        if (bytes.length > 500000) return;
        await FirebaseFirestore.instance.collection(widget.chatDocPath).add({
          'sender': 'driver',
          'type': 'audio',
          'audioBase64': base64Encode(bytes),
          'createdAt': FieldValue.serverTimestamp(),
        });
      }
    } else {
      if (await _recorder.hasPermission()) {
        final dir = await getTemporaryDirectory();
        final filePath =
            '${dir.path}/drv_voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
        await _recorder.start(
          const RecordConfig(encoder: AudioEncoder.aacLc, bitRate: 32000),
          path: filePath,
        );
        setState(() => _isRecording = true);
      }
    }
  }

  Future<void> _playVoice(String b64) async {
    final bytes = base64Decode(b64);
    final dir = await getTemporaryDirectory();
    final f = File(
        '${dir.path}/play_drv_${DateTime.now().millisecondsSinceEpoch}.m4a');
    await f.writeAsBytes(bytes);
    await _audioPlayer.play(DeviceFileSource(f.path));
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    _recorder.dispose();
    _audioPlayer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: kPrimary,
          foregroundColor: Colors.white,
          title: Text(widget.title, style: const TextStyle(fontSize: 16)),
        ),
        body: AsmaaDriverWatermark(
        child: SafeArea(
          child: Column(
            children: [
              if (_isSending)
                const LinearProgressIndicator(color: kPrimary),
              Expanded(
                child: StreamBuilder<QuerySnapshot>(
                  stream: FirebaseFirestore.instance
                      .collection(widget.chatDocPath)
                      .orderBy('createdAt', descending: true)
                      .snapshots(),
                  builder: (context, snap) {
                    if (!snap.hasData) {
                      return const Center(
                        child: CircularProgressIndicator(color: kPrimary),
                      );
                    }
                    final docs = snap.data!.docs;
                    if (docs.isEmpty) {
                      return const Center(
                        child: Text('ابدأ المحادثة الآن بالنص أو الصوت أو الكاميرا'),
                      );
                    }
                    return ListView.builder(
                      reverse: true,
                      padding: const EdgeInsets.all(12),
                      itemCount: docs.length,
                      itemBuilder: (context, i) {
                        final m = docs[i].data() as Map<String, dynamic>;
                        final isMe = m['sender'] == 'driver';
                        final type = m['type'] ?? 'text';
                        return Align(
                          alignment: isMe
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Container(
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            padding: const EdgeInsets.all(10),
                            constraints: BoxConstraints(
                              maxWidth:
                                  MediaQuery.of(context).size.width * 0.75,
                            ),
                            decoration: BoxDecoration(
                              color: isMe ? kPrimary : Colors.grey.shade200,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: type == 'image'
                                ? ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.memory(
                                      base64Decode(m['imageBase64'] ?? ''),
                                    ),
                                  )
                                : type == 'audio'
                                    ? InkWell(
                                        onTap: () =>
                                            _playVoice(m['audioBase64'] ?? ''),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.play_circle_fill,
                                              color: isMe
                                                  ? Colors.white
                                                  : kPrimary,
                                              size: 30,
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              'رسالة صوتية (اضغط للاستماع)',
                                              style: TextStyle(
                                                color: isMe
                                                    ? Colors.white
                                                    : Colors.black87,
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    : Text(
                                        m['text'] ?? '',
                                        style: TextStyle(
                                          color: isMe
                                              ? Colors.white
                                              : Colors.black87,
                                          fontSize: 15,
                                        ),
                                      ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.06),
                      blurRadius: 4,
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.camera_alt, color: kPrimary),
                      onPressed: _sendCameraPhoto,
                    ),
                    IconButton(
                      icon: Icon(
                        _isRecording ? Icons.stop_circle : Icons.mic,
                        color: _isRecording ? Colors.red : kPrimary,
                        size: 28,
                      ),
                      onPressed: _toggleRecordVoice,
                    ),
                    Expanded(
                      child: TextField(
                        controller: _msgCtrl,
                        decoration: const InputDecoration(
                          hintText: 'اكتب رسالتك هنا...',
                          border: InputBorder.none,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.send, color: kPrimary),
                      onPressed: _sendText,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

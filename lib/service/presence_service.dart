import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../screens/call_screen.dart';

class PresenceService with WidgetsBindingObserver {
  PresenceService._();
  static final PresenceService instance = PresenceService._();

  Timer? _timer;
  bool _started = false;
  bool _inForeground = true;

  // Called once after login (Home screen does this)
  void start() {
    if (_started) return;
    _started = true;
    _inForeground = true;
    WidgetsBinding.instance.addObserver(this);
    refreshEmailLookup();
    _write(true);
    _timer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (_inForeground) _write(true);
    });
  }

  // Call BEFORE signing out
  Future<void> goOffline() async {
    _timer?.cancel();
    _timer = null;
    if (_started) {
      WidgetsBinding.instance.removeObserver(this);
      _started = false;
    }
    await _write(false);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _inForeground = true;
      _write(true);
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      _inForeground = false;
      _write(false);
    }
  }

  Future<void> _write(bool online) async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;
    try {
      await FirebaseFirestore.instance.collection('users').doc(uid).update({
        'isOnline': online,
        'lastSeen': FieldValue.serverTimestamp(),
      });
    } catch (_) {
      // Presence is best effort, ignore errors
    }
  }

  // ---------- Email lookup (only VERIFIED emails can be found) ----------

  // Returns true if the email is verified and now findable by others
  Future<bool> refreshEmailLookup() async {
    try {
      await FirebaseAuth.instance.currentUser?.reload();
      final user = FirebaseAuth.instance.currentUser;
      final email = user?.email?.toLowerCase();
      if (user == null || email == null || email.isEmpty) return false;
      if (!user.emailVerified) return false;

      // Refresh the login token so it carries email_verified = true
      await user.getIdToken(true);

      final ref =
          FirebaseFirestore.instance.collection('emailLookup').doc(email);
      final snap = await ref.get();
      if (!snap.exists || snap.data()?['uid'] != user.uid) {
        await ref.set({'uid': user.uid});
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  // ---------- Phone numbers ----------

  // Turns "98765 43210" or "+91 98765 43210" into "919876543210".
  // A plain 10-digit number is treated as an Indian number.
  static String? normalizePhone(String input) {
    var digits = input.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.length == 11 && digits.startsWith('0')) {
      digits = digits.substring(1);
    }
    if (digits.length == 10) digits = '91$digits';
    if (digits.length < 11 || digits.length > 15) return null;
    return digits;
  }

  // Saves my phone number. Returns: ok, taken, invalid or error
  static Future<String> claimPhone(String input) async {
    final user = FirebaseAuth.instance.currentUser;
    final phone = normalizePhone(input);
    if (user == null) return 'error';
    if (phone == null) return 'invalid';

    final db = FirebaseFirestore.instance;
    try {
      final lookupRef = db.collection('phoneLookup').doc(phone);
      final snap = await lookupRef.get();

      if (snap.exists && snap.data()?['uid'] != user.uid) return 'taken';

      final privateRef = db
          .collection('users')
          .doc(user.uid)
          .collection('private')
          .doc('contact');

      final old = await privateRef.get();
      final oldPhone = old.data()?['phone']?.toString();

      if (!snap.exists) {
        await lookupRef.set({'uid': user.uid});
      }
      await privateRef.set({'phone': phone});

      // Release my previous number, if I changed it
      if (oldPhone != null && oldPhone.isNotEmpty && oldPhone != phone) {
        try {
          await db.collection('phoneLookup').doc(oldPhone).delete();
        } catch (_) {}
      }
      return 'ok';
    } on FirebaseException {
      return 'error';
    }
  }

  // My own saved phone number (private)
  static Future<String?> myPhone() async {
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return null;
    try {
      final doc = await FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .collection('private')
          .doc('contact')
          .get();
      return doc.data()?['phone']?.toString();
    } catch (_) {
      return null;
    }
  }

  // ---------- Helpers used by the screens ----------

  static bool isOnline(Map<String, dynamic>? data) {
    if (data == null || data['isOnline'] != true) return false;
    final ts = data['lastSeen'];
    if (ts is! Timestamp) return true;
    return DateTime.now().difference(ts.toDate()).inSeconds < 120;
  }

  static String statusText(Map<String, dynamic>? data) {
    if (isOnline(data)) return 'Online';
    final ts = data?['lastSeen'];
    if (ts is! Timestamp) return 'Offline';

    final d = ts.toDate();
    final now = DateTime.now();
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(d.year, d.month, d.day))
        .inDays;

    final hour12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final minute = d.minute.toString().padLeft(2, '0');
    final time = '$hour12:$minute ${d.hour >= 12 ? 'PM' : 'AM'}';

    if (days == 0) return 'Last seen today at $time';
    if (days == 1) return 'Last seen yesterday at $time';
    return 'Last seen ${d.day}/${d.month}/${d.year}';
  }
}

// ======================================================
// INCOMING CALLS: shows the Accept / Decline popup
// ======================================================

class IncomingCallService {
  IncomingCallService._();
  static final IncomingCallService instance = IncomingCallService._();

  StreamSubscription? _sub;
  BuildContext? _ctx;
  BuildContext? _dialogCtx;
  String? _ringingId;
  final Set<String> _handled = {};

  void start(BuildContext context) {
    stop();
    final uid = FirebaseAuth.instance.currentUser?.uid;
    if (uid == null) return;

    _ctx = context;
    _sub = FirebaseFirestore.instance
        .collection('calls')
        .where('calleeId', isEqualTo: uid)
        .where('status', isEqualTo: 'ringing')
        .snapshots()
        .listen(_onSnapshot, onError: (_) {});
  }

  void stop() {
    _sub?.cancel();
    _sub = null;
    _closeDialog();
    _ctx = null;
    _ringingId = null;
  }

  bool _isFresh(Map<String, dynamic> data) {
    final ts = data['createdAt'];
    if (ts is! Timestamp) return true;
    return DateTime.now().difference(ts.toDate()).inSeconds < 60;
  }

  void _onSnapshot(QuerySnapshot<Map<String, dynamic>> snap) {
    final docs = snap.docs
        .where((d) => !_handled.contains(d.id) && _isFresh(d.data()))
        .toList();

    // The caller hung up before I answered
    if (_ringingId != null && !docs.any((d) => d.id == _ringingId)) {
      _closeDialog();
      _ringingId = null;
    }

    if (_ringingId == null && docs.isNotEmpty) {
      _ringingId = docs.first.id;
      _show(docs.first);
    }
  }

  void _closeDialog() {
    final dctx = _dialogCtx;
    _dialogCtx = null;
    if (dctx != null && dctx.mounted) {
      Navigator.of(dctx).pop();
    }
  }

  void _show(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final ctx = _ctx;
    if (ctx == null || !ctx.mounted) return;

    final data = doc.data();
    final String callerName = (data['callerName'] ?? 'Someone').toString();
    final String callerId = (data['callerId'] ?? '').toString();
    final bool video = data['video'] == true;

    showDialog(
      context: ctx,
      barrierDismissible: false,
      builder: (dialogContext) {
        _dialogCtx = dialogContext;
        return AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 40,
                backgroundColor: Colors.green.shade100,
                child: Text(
                  callerName.isEmpty ? '?' : callerName[0].toUpperCase(),
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: Colors.green,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                callerName,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                video ? 'Incoming video call...' : 'Incoming voice call...',
                style: const TextStyle(color: Colors.grey, fontSize: 16),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  Column(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: Colors.red,
                        child: IconButton(
                          onPressed: () => _decline(doc.id),
                          icon: const Icon(Icons.call_end,
                              color: Colors.white),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text('Decline'),
                    ],
                  ),
                  Column(
                    children: [
                      CircleAvatar(
                        radius: 30,
                        backgroundColor: Colors.green,
                        child: IconButton(
                          onPressed: () => _accept(
                            doc.id,
                            callerId,
                            callerName,
                            video,
                          ),
                          icon: Icon(
                            video ? Icons.videocam : Icons.call,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text('Accept'),
                    ],
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ).then((_) {
      _dialogCtx = null;
    });
  }

  Future<void> _decline(String callId) async {
    _handled.add(callId);
    _ringingId = null;
    _closeDialog();
    try {
      await FirebaseFirestore.instance
          .collection('calls')
          .doc(callId)
          .update({'status': 'declined'});
    } catch (_) {}
  }

  void _accept(String callId, String callerId, String callerName, bool video) {
    _handled.add(callId);
    _ringingId = null;
    _closeDialog();

    final ctx = _ctx;
    if (ctx == null || !ctx.mounted) return;

    Navigator.of(ctx).push(
      MaterialPageRoute(
        builder: (_) => CallScreen(
          isCaller: false,
          callId: callId,
          otherUid: callerId,
          otherName: callerName,
          video: video,
        ),
      ),
    );
  }
}
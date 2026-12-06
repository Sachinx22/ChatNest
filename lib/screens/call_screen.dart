import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class CallScreen extends StatefulWidget {
  final bool isCaller;
  final String? callId; // only for the person receiving the call
  final String otherUid;
  final String otherName;
  final bool video;

  const CallScreen({
    super.key,
    required this.isCaller,
    this.callId,
    required this.otherUid,
    required this.otherName,
    required this.video,
  });

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> {
  static const Map<String, dynamic> _config = {
    'iceServers': [
      {
        'urls': [
          'stun:stun.l.google.com:19302',
          'stun:stun1.l.google.com:19302',
        ],
      },
    ],
  };

  final User me = FirebaseAuth.instance.currentUser!;

  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();

  RTCPeerConnection? pc;
  MediaStream? localStream;
  DocumentReference<Map<String, dynamic>>? callRef;

  StreamSubscription? callSub;
  StreamSubscription? candSub;
  Timer? missedTimer;
  Timer? durationTimer;

  final List<RTCIceCandidate> pending = [];
  bool remoteSet = false;
  bool gotAnswer = false;
  bool closing = false;
  bool connected = false;

  bool muted = false;
  bool cameraOff = false;
  bool speakerOn = false;
  int seconds = 0;

  String statusText = 'Starting...';

  @override
  void initState() {
    super.initState();
    start();
  }

  // ---------------- SETUP ----------------

  Future<void> start() async {
    try {
      await localRenderer.initialize();
      await remoteRenderer.initialize();

      localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': widget.video ? {'facingMode': 'user'} : false,
      });
      localRenderer.srcObject = localStream;

      pc = await createPeerConnection(_config);

      for (final track in localStream!.getTracks()) {
        await pc!.addTrack(track, localStream!);
      }

      pc!.onTrack = (RTCTrackEvent event) {
        if (event.streams.isNotEmpty) {
          remoteRenderer.srcObject = event.streams[0];
          if (mounted) setState(() {});
        }
      };

      pc!.onIceConnectionState = (RTCIceConnectionState state) {
        if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
            state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
          onConnected();
        } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
          hangUp(message: 'Connection failed');
        }
      };

      if (widget.isCaller) {
        await startAsCaller();
      } else {
        await startAsCallee();
      }
    } catch (e) {
      finish('Could not start the call. Allow microphone and camera, then try again.');
    }
  }

  Future<void> startAsCaller() async {
    final ref = FirebaseFirestore.instance.collection('calls').doc();
    callRef = ref;

    pc!.onIceCandidate = sendCandidate;

    final offer = await pc!.createOffer();

    await ref.set({
      'callerId': me.uid,
      'calleeId': widget.otherUid,
      'callerName': (me.displayName ?? '').isNotEmpty
          ? me.displayName
          : (me.email ?? 'User'),
      'calleeName': widget.otherName,
      'video': widget.video,
      'status': 'ringing',
      'offer': {'sdp': offer.sdp, 'type': offer.type},
      'createdAt': FieldValue.serverTimestamp(),
    });

    await pc!.setLocalDescription(offer);

    listenCandidates();
    callSub = ref.snapshots().listen(onCallChanged, onError: (_) {});

    missedTimer = Timer(const Duration(seconds: 45), () async {
      if (!gotAnswer && !closing) {
        try {
          await ref.update({'status': 'missed'});
        } catch (_) {}
      }
    });

    if (mounted) setState(() => statusText = 'Calling...');
  }

  Future<void> startAsCallee() async {
    final ref =
        FirebaseFirestore.instance.collection('calls').doc(widget.callId);
    callRef = ref;

    final snap = await ref.get();
    final data = snap.data();

    if (data == null || data['status'] != 'ringing') {
      finish('Call ended');
      return;
    }

    final offer = data['offer'] as Map;

    pc!.onIceCandidate = sendCandidate;

    await pc!.setRemoteDescription(
      RTCSessionDescription(offer['sdp'], offer['type']),
    );
    remoteSet = true;

    final answer = await pc!.createAnswer();
    await pc!.setLocalDescription(answer);

    await ref.update({
      'answer': {'sdp': answer.sdp, 'type': answer.type},
      'status': 'accepted',
    });

    listenCandidates();
    callSub = ref.snapshots().listen(onCallChanged, onError: (_) {});

    if (mounted) setState(() => statusText = 'Connecting...');
  }

  // ---------------- SIGNALING ----------------

  Future<void> sendCandidate(RTCIceCandidate c) async {
    if (c.candidate == null || callRef == null) return;
    try {
      await callRef!.collection('candidates').add({
        'from': me.uid,
        'candidate': c.candidate,
        'sdpMid': c.sdpMid,
        'sdpMLineIndex': c.sdpMLineIndex,
      });
    } catch (_) {}
  }

  void listenCandidates() {
    candSub = callRef!.collection('candidates').snapshots().listen((snap) {
      for (final change in snap.docChanges) {
        if (change.type != DocumentChangeType.added) continue;
        final d = change.doc.data();
        if (d == null || d['from'] == me.uid) continue;

        final candidate = RTCIceCandidate(
          d['candidate'],
          d['sdpMid'],
          d['sdpMLineIndex'],
        );

        if (remoteSet) {
          pc?.addCandidate(candidate);
        } else {
          pending.add(candidate);
        }
      }
    }, onError: (_) {});
  }

  Future<void> onCallChanged(DocumentSnapshot<Map<String, dynamic>> snap) async {
    final data = snap.data();
    if (data == null || closing) return;

    // Caller: the other person accepted
    if (widget.isCaller && !gotAnswer && data['answer'] != null) {
      gotAnswer = true;
      missedTimer?.cancel();

      final answer = data['answer'] as Map;
      await pc?.setRemoteDescription(
        RTCSessionDescription(answer['sdp'], answer['type']),
      );
      remoteSet = true;

      for (final c in pending) {
        await pc?.addCandidate(c);
      }
      pending.clear();

      if (mounted && !connected) {
        setState(() => statusText = 'Connecting...');
      }
    }

    final status = data['status'];
    if (status == 'declined') {
      finish('Call declined');
    } else if (status == 'ended') {
      finish('Call ended');
    } else if (status == 'missed') {
      finish(widget.isCaller ? 'No answer' : 'Missed call');
    }
  }

  void onConnected() {
    if (connected || closing) return;
    connected = true;
    durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => seconds++);
    });
    if (mounted) setState(() => statusText = 'Connected');
  }

  // ---------------- CONTROLS ----------------

  void toggleMute() {
    muted = !muted;
    for (final t in localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !muted;
    }
    setState(() {});
  }

  void toggleCamera() {
    cameraOff = !cameraOff;
    for (final t in localStream?.getVideoTracks() ?? <MediaStreamTrack>[]) {
      t.enabled = !cameraOff;
    }
    setState(() {});
  }

  Future<void> switchCamera() async {
    final tracks = localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
    } catch (_) {}
  }

  Future<void> toggleSpeaker() async {
    speakerOn = !speakerOn;
    try {
      await Helper.setSpeakerphoneOn(speakerOn);
    } catch (_) {}
    if (mounted) setState(() {});
  }

  Future<void> hangUp({String message = 'Call ended'}) async {
    if (closing) return;
    try {
      await callRef?.update({'status': 'ended'});
    } catch (_) {}
    finish(message);
  }

  void finish(String message) {
    if (closing) return;
    closing = true;
    if (mounted) setState(() => statusText = message);
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (mounted) Navigator.of(context).pop();
    });
  }

  // ---------------- CLEANUP ----------------

  @override
  void dispose() {
    missedTimer?.cancel();
    durationTimer?.cancel();
    callSub?.cancel();
    candSub?.cancel();

    for (final t in localStream?.getTracks() ?? <MediaStreamTrack>[]) {
      t.stop();
    }
    localStream?.dispose();
    pc?.close();

    localRenderer.dispose();
    remoteRenderer.dispose();
    super.dispose();
  }

  // ---------------- UI ----------------

  String get timeText {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Widget roundButton({
    required IconData icon,
    required VoidCallback onTap,
    Color color = Colors.white24,
    Color iconColor = Colors.white,
  }) {
    return InkResponse(
      onTap: onTap,
      child: CircleAvatar(
        radius: 30,
        backgroundColor: color,
        child: Icon(icon, color: iconColor, size: 28),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool showRemoteVideo =
        widget.video && remoteRenderer.srcObject != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) hangUp();
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF14231A),
        body: Stack(
          children: [
            if (showRemoteVideo)
              Positioned.fill(
                child: RTCVideoView(
                  remoteRenderer,
                  objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                ),
              )
            else
              // Tiny view so the browser can play the other person's audio
              Positioned(
                left: 0,
                top: 0,
                width: 1,
                height: 1,
                child: RTCVideoView(remoteRenderer),
              ),

            SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 40),
                  if (!showRemoteVideo)
                    CircleAvatar(
                      radius: 55,
                      backgroundColor: Colors.green.shade700,
                      child: Text(
                        widget.otherName.isEmpty
                            ? '?'
                            : widget.otherName[0].toUpperCase(),
                        style: const TextStyle(
                          fontSize: 44,
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  const SizedBox(height: 16),
                  Text(
                    widget.otherName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    connected ? timeText : statusText,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 16,
                      shadows: [Shadow(blurRadius: 6, color: Colors.black54)],
                    ),
                  ),
                  const Spacer(),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 36),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 20,
                      runSpacing: 16,
                      children: [
                        roundButton(
                          icon: muted ? Icons.mic_off : Icons.mic,
                          onTap: toggleMute,
                          color: muted ? Colors.white : Colors.white24,
                          iconColor: muted ? Colors.black : Colors.white,
                        ),
                        if (widget.video)
                          roundButton(
                            icon: cameraOff
                                ? Icons.videocam_off
                                : Icons.videocam,
                            onTap: toggleCamera,
                            color: cameraOff ? Colors.white : Colors.white24,
                            iconColor: cameraOff ? Colors.black : Colors.white,
                          ),
                        if (widget.video && !kIsWeb)
                          roundButton(
                            icon: Icons.cameraswitch,
                            onTap: switchCamera,
                          ),
                        if (!kIsWeb)
                          roundButton(
                            icon: speakerOn
                                ? Icons.volume_up
                                : Icons.volume_down,
                            onTap: toggleSpeaker,
                            color: speakerOn ? Colors.white : Colors.white24,
                            iconColor: speakerOn ? Colors.black : Colors.white,
                          ),
                        roundButton(
                          icon: Icons.call_end,
                          onTap: hangUp,
                          color: Colors.red,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // My own camera preview
            if (widget.video && !cameraOff)
              Positioned(
                top: 16,
                right: 16,
                width: 100,
                height: 140,
                child: SafeArea(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: RTCVideoView(
                      localRenderer,
                      mirror: true,
                      objectFit:
                          RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
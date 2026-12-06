import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../service/presence_service.dart';


class ChatScreen extends StatefulWidget {
  final String userName;
  final String? otherUid;

  const ChatScreen({
    super.key,
    required this.userName,
    this.otherUid,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController messageController = TextEditingController();
  final ScrollController scrollController = ScrollController();

  final User? me = FirebaseAuth.instance.currentUser;

  String? replyingTo;
  String? replyingToId;
  DocumentSnapshot<Map<String, dynamic>>? editingDoc;

  int lastCount = 0;
  final Set<String> markedRead = {};

  late final String chatId;
  late final DocumentReference<Map<String, dynamic>> chatRef;

  bool get isReal => widget.otherUid != null && me != null;

  @override
  void initState() {
    super.initState();
    if (isReal) {
      final ids = [me!.uid, widget.otherUid!]..sort();
      chatId = ids.join('_');
      chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
      clearUnread();
    }
  }

  // Reset my unread counter when I open the chat
  Future<void> clearUnread() async {
    try {
      await chatRef.update({'unread.${me!.uid}': 0});
    } catch (_) {
      // Chat does not exist yet, nothing to clear
    }
  }

  String formatTime(Timestamp? ts) {
    final d = (ts ?? Timestamp.now()).toDate();
    final hour12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final minute = d.minute.toString().padLeft(2, '0');
    final period = d.hour >= 12 ? 'PM' : 'AM';
    return '$hour12:$minute $period';
  }

  void showMessage(String text) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // ---------------- SEND / EDIT ----------------

  Future<void> sendMessage() async {
    final String text = messageController.text.trim();
    if (text.isEmpty || !isReal) return;

    try {
      // Editing an existing message
      if (editingDoc != null) {
        final doc = editingDoc!;
        setState(() => editingDoc = null);
        messageController.clear();
        await doc.reference.update({'text': text, 'edited': true});
        return;
      }

      final String? replyText = replyingTo;
      final String? replyId = replyingToId;

      setState(() {
        replyingTo = null;
        replyingToId = null;
      });
      messageController.clear();

      final myName = (me!.displayName ?? '').isNotEmpty
          ? me!.displayName!
          : (me!.email ?? 'User');

      final msgRef = chatRef.collection('messages').doc();
      final batch = FirebaseFirestore.instance.batch();

      batch.set(
        chatRef,
        {
          'chatId': chatId,
          'participants': [me!.uid, widget.otherUid],
          'names': {me!.uid: myName, widget.otherUid!: widget.userName},
          'lastMessage': text,
          'lastMessageTime': FieldValue.serverTimestamp(),
          'lastSenderId': me!.uid,
          'unread': {widget.otherUid!: FieldValue.increment(1)},
        },
        SetOptions(merge: true),
      );

      batch.set(msgRef, {
        'messageId': msgRef.id,
        'senderId': me!.uid,
        'receiverId': widget.otherUid,
        'text': text,
        'timestamp': FieldValue.serverTimestamp(),
        'messageType': 'text',
        'isRead': false,
        'replyToMessageId': replyId,
        'replyToText': replyText,
        'edited': false,
        'deleted': false,
      });

      await batch.commit();
    } on FirebaseException catch (e) {
      if (!mounted) return;
      showMessage('Could not send: ${e.message ?? e.code}');
    }
  }

  // Mark the other person's messages as read
  void markMessagesRead(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final unread = docs.where((d) {
      final data = d.data();
      return data['senderId'] != me!.uid &&
          data['isRead'] != true &&
          !markedRead.contains(d.id);
    }).toList();

    if (unread.isEmpty) return;

    final batch = FirebaseFirestore.instance.batch();
    for (final d in unread) {
      markedRead.add(d.id);
      batch.update(d.reference, {'isRead': true});
    }
    batch.commit().then((_) => clearUnread()).catchError((_) {});
  }

  void scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!scrollController.hasClients) return;
      scrollController.animateTo(
        scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  // ---------------- CALLS (UI only) ----------------

  void startVoiceCall() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircleAvatar(radius: 45, child: Icon(Icons.person, size: 50)),
              const SizedBox(height: 20),
              Text(widget.userName,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('Calling...',
                  style: TextStyle(color: Colors.grey, fontSize: 16)),
              const SizedBox(height: 25),
              CircleAvatar(
                radius: 30,
                backgroundColor: Colors.red,
                child: IconButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  icon: const Icon(Icons.call_end, color: Colors.white),
                ),
              ),
              const SizedBox(height: 8),
              const Text('End Call'),
            ],
          ),
        );
      },
    );
  }

  void startVideoCall() {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 180,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: const Center(
                  child: Icon(Icons.videocam, color: Colors.white, size: 70),
                ),
              ),
              const SizedBox(height: 20),
              Text(widget.userName,
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              const Text('Starting video call...',
                  style: TextStyle(color: Colors.grey, fontSize: 16)),
              const SizedBox(height: 25),
              CircleAvatar(
                radius: 30,
                backgroundColor: Colors.red,
                child: IconButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  icon: const Icon(Icons.call_end, color: Colors.white),
                ),
              ),
              const SizedBox(height: 8),
              const Text('End Call'),
            ],
          ),
        );
      },
    );
  }

  // ---------------- MESSAGE OPTIONS ----------------

  void showMessageOptions(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final bool isMine = data['senderId'] == me!.uid;
    final bool deleted = data['deleted'] == true;
    final String text = (data['text'] ?? '').toString();

    if (deleted) return;

    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.reply),
                title: const Text('Reply'),
                onTap: () {
                  setState(() {
                    replyingTo = text;
                    replyingToId = doc.id;
                    editingDoc = null;
                  });
                  Navigator.pop(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('Copy'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: text));
                  Navigator.pop(context);
                  showMessage('Message copied');
                },
              ),
              if (isMine)
                ListTile(
                  leading: const Icon(Icons.edit),
                  title: const Text('Edit'),
                  onTap: () {
                    Navigator.pop(context);
                    setState(() {
                      editingDoc = doc;
                      replyingTo = null;
                      replyingToId = null;
                      messageController.text = text;
                    });
                    messageController.selection = TextSelection.fromPosition(
                      TextPosition(offset: messageController.text.length),
                    );
                  },
                ),
              if (isMine)
                ListTile(
                  leading: const Icon(Icons.delete, color: Colors.red),
                  title: const Text('Delete'),
                  onTap: () {
                    Navigator.pop(context);
                    confirmDelete(doc);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  void confirmDelete(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Delete message?'),
          content: const Text('Are you sure you want to delete this message?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: () async {
                Navigator.pop(context);
                try {
                  await doc.reference.update({
                    'text': 'This message was deleted',
                    'deleted': true,
                  });
                } on FirebaseException catch (e) {
                  if (mounted) showMessage('Could not delete: ${e.code}');
                }
              },
              child: const Text('Delete', style: TextStyle(color: Colors.red)),
            ),
          ],
        );
      },
    );
  }

  // ---------------- ATTACHMENTS / EMOJI ----------------

  void showAttachmentMenu() {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Send Attachment',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: [
                    attachmentOption(icon: Icons.camera_alt, label: 'Camera'),
                    attachmentOption(icon: Icons.photo, label: 'Gallery'),
                    attachmentOption(
                        icon: Icons.insert_drive_file, label: 'Document'),
                  ],
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget attachmentOption({required IconData icon, required String label}) {
    return GestureDetector(
      onTap: () {
        Navigator.pop(context);
        showMessage('$label sharing will be added later');
      },
      child: Column(
        children: [
          CircleAvatar(radius: 28, child: Icon(icon)),
          const SizedBox(height: 8),
          Text(label),
        ],
      ),
    );
  }

  void showEmojiMessage() {
    messageController.text += '😊';
    messageController.selection = TextSelection.fromPosition(
      TextPosition(offset: messageController.text.length),
    );
  }

  void cancelCurrentAction() {
    setState(() {
      replyingTo = null;
      replyingToId = null;
      editingDoc = null;
      messageController.clear();
    });
  }

  @override
  void dispose() {
    messageController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  // ---------------- BUILD ----------------

  Widget buildStatus(bool isRead) {
    return Icon(
      isRead ? Icons.done_all : Icons.done,
      size: 15,
      color: isRead ? Colors.lightBlueAccent : Colors.white70,
    );
  }

  Widget buildBubble(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data();
    final bool isMe = data['senderId'] == me!.uid;
    final String text = (data['text'] ?? '').toString();
    final String? replyText = data['replyToText'] as String?;
    final bool deleted = data['deleted'] == true;
    final bool edited = data['edited'] == true;
    final bool isRead = data['isRead'] == true;
    final scheme = Theme.of(context).colorScheme;

    return Align(
      alignment: isMe ? Alignment.centerRight : Alignment.centerLeft,
      child: GestureDetector(
        onLongPress: () => showMessageOptions(doc),
        child: Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          constraints: const BoxConstraints(maxWidth: 300),
          decoration: BoxDecoration(
            color: isMe ? scheme.primary : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(18),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (replyText != null && replyText.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isMe
                        ? Colors.white.withOpacity(0.15)
                        : Colors.grey.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 3,
                        height: 35,
                        decoration: BoxDecoration(
                          color: isMe ? Colors.white : scheme.primary,
                          borderRadius: BorderRadius.circular(5),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          replyText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isMe ? Colors.white70 : Colors.grey,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  text,
                  style: TextStyle(
                    color: isMe ? Colors.white : null,
                    fontSize: 15,
                    fontStyle: deleted ? FontStyle.italic : FontStyle.normal,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (edited && !deleted)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: Text(
                        'edited',
                        style: TextStyle(
                          color: isMe ? Colors.white70 : Colors.grey,
                          fontSize: 10,
                        ),
                      ),
                    ),
                  Text(
                    formatTime(data['timestamp'] as Timestamp?),
                    style: TextStyle(
                      color: isMe ? Colors.white70 : Colors.grey,
                      fontSize: 10,
                    ),
                  ),
                  if (isMe) ...[
                    const SizedBox(width: 4),
                    buildStatus(isRead),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget buildMessages() {
    if (!isReal) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'This is a sample contact. Open a real user from the People tab to chat.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.grey),
          ),
        ),
      );
    }

    return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
      stream: chatRef
          .collection('messages')
          .orderBy('timestamp')
          .snapshots(),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(child: Text('Could not load messages'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }

        final docs = snapshot.data!.docs;

        if (docs.isEmpty) {
          return const Center(
            child: Text(
              'No messages yet. Say hi! 👋',
              style: TextStyle(color: Colors.grey),
            ),
          );
        }

        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) markMessagesRead(docs);
        });

        if (docs.length != lastCount) {
          lastCount = docs.length;
          scrollToBottom();
        }

        return ListView.builder(
          controller: scrollController,
          padding: const EdgeInsets.all(16),
          itemCount: docs.length,
          itemBuilder: (context, index) => buildBubble(docs[index]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool editing = editingDoc != null;

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            CircleAvatar(
              child: Text(
                widget.userName.isEmpty
                    ? '?'
                    : widget.userName[0].toUpperCase(),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.userName,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (isReal)
                    StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
                      stream: FirebaseFirestore.instance
                          .collection('users')
                          .doc(widget.otherUid)
                          .snapshots(),
                      builder: (context, snap) {
                        return Text(
                          PresenceService.statusText(snap.data?.data()),
                          style: const TextStyle(fontSize: 12),
                        );
                      },
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Voice Call',
              onPressed: startVoiceCall,
              icon: const Icon(Icons.call),
            ),
            IconButton(
              tooltip: 'Video Call',
              onPressed: startVideoCall,
              icon: const Icon(Icons.videocam),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(child: buildMessages()),

          // Reply / edit preview
          if (replyingTo != null || editing)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                border: Border(top: BorderSide(color: Colors.grey.shade300)),
              ),
              child: Row(
                children: [
                  Icon(editing ? Icons.edit : Icons.reply, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          editing ? 'Editing message' : 'Replying to',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                          ),
                        ),
                        Text(
                          editing
                              ? (editingDoc!.data()?['text'] ?? '').toString()
                              : (replyingTo ?? ''),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: cancelCurrentAction,
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
            ),

          // Input area
          Container(
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                IconButton(
                  onPressed: showAttachmentMenu,
                  icon: const Icon(Icons.attach_file),
                ),
                Expanded(
                  child: TextField(
                    controller: messageController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => sendMessage(),
                    decoration: InputDecoration(
                      hintText: editing ? 'Edit message...' : 'Type a message...',
                      prefixIcon: IconButton(
                        onPressed: showEmojiMessage,
                        icon: const Icon(Icons.emoji_emotions_outlined),
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(25),
                      ),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 15),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FloatingActionButton(
                  mini: true,
                  onPressed: sendMessage,
                  child: Icon(editing ? Icons.check : Icons.send),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
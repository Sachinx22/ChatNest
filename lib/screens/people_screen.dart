import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../service/presence_service.dart';
import 'chat_screen.dart';

class PeopleScreen extends StatefulWidget {
  const PeopleScreen({super.key});

  @override
  State<PeopleScreen> createState() => _PeopleScreenState();
}

class _PeopleScreenState extends State<PeopleScreen> {
  final TextEditingController searchController = TextEditingController();

  String searchQuery = '';

  final String? myUid = FirebaseAuth.instance.currentUser?.uid;

  // Only MY contacts, not every registered user
  late final Stream<QuerySnapshot<Map<String, dynamic>>>? contactsStream;

  @override
  void initState() {
    super.initState();
    contactsStream = myUid == null
        ? null
        : FirebaseFirestore.instance
            .collection('users')
            .doc(myUid)
            .collection('contacts')
            .snapshots();
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  void showMessage(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  void searchUsers(String query) {
    setState(() {
      searchQuery = query.trim().toLowerCase();
    });
  }

  String initialOf(String name) {
    final trimmed = name.trim();
    return trimmed.isEmpty ? '?' : trimmed[0].toUpperCase();
  }

  // ---------------- MY CONTACT INFO ----------------

  Future<void> showMyInfo() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final phoneController = TextEditingController(
      text: await PresenceService.myPhone() ?? '',
    );
    if (!mounted) return;

    bool verified = user.emailVerified;
    String note = '';

    await showDialog(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('My contact info'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(user.email ?? ''),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        Icon(
                          verified ? Icons.verified : Icons.error_outline,
                          size: 18,
                          color: verified ? Colors.green : Colors.orange,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            verified
                                ? 'Email verified. Friends can find you by email.'
                                : 'Email not verified. Friends cannot find you by email yet.',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    if (!verified) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          OutlinedButton(
                            onPressed: () async {
                              try {
                                await user.sendEmailVerification();
                                setDialogState(() => note =
                                    'Verification email sent. Check your inbox and spam.');
                              } on FirebaseAuthException catch (e) {
                                setDialogState(() => note =
                                    e.code == 'too-many-requests'
                                        ? 'Too many requests. Try again later.'
                                        : 'Could not send: ${e.code}');
                              }
                            },
                            child: const Text('Resend email'),
                          ),
                          OutlinedButton(
                            onPressed: () async {
                              final ok = await PresenceService.instance
                                  .refreshEmailLookup();
                              setDialogState(() {
                                verified = ok;
                                note = ok
                                    ? 'Email verified.'
                                    : 'Still not verified. Open the link in the email first.';
                              });
                            },
                            child: const Text('I verified it'),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 16),
                    TextField(
                      controller: phoneController,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'My phone number',
                        prefixIcon: Icon(Icons.phone_outlined),
                        helperText: 'Only used so friends can find you',
                      ),
                    ),
                    if (note.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        note,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Close'),
                ),
                TextButton(
                  onPressed: () async {
                    final result =
                        await PresenceService.claimPhone(phoneController.text);
                    setDialogState(() {
                      if (result == 'ok') {
                        note = 'Phone number saved.';
                      } else if (result == 'taken') {
                        note =
                            'This number already belongs to another account.';
                      } else if (result == 'invalid') {
                        note = 'Enter a valid phone number.';
                      } else {
                        note = 'Could not save. Try again.';
                      }
                    });
                  },
                  child: const Text('Save phone'),
                ),
              ],
            );
          },
        );
      },
    );

    phoneController.dispose();
  }

  // ---------------- ADD / REMOVE CONTACT ----------------

  Future<void> addContact() async {
    final controller = TextEditingController();
    bool byPhone = false;

    final Map<String, String>? input = await showDialog<Map<String, String>>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Add contact'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SegmentedButton<bool>(
                    segments: const [
                      ButtonSegment(
                        value: false,
                        label: Text('Email'),
                        icon: Icon(Icons.email_outlined),
                      ),
                      ButtonSegment(
                        value: true,
                        label: Text('Phone'),
                        icon: Icon(Icons.phone_outlined),
                      ),
                    ],
                    selected: {byPhone},
                    onSelectionChanged: (selection) {
                      setDialogState(() {
                        byPhone = selection.first;
                        controller.clear();
                      });
                    },
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: controller,
                    autofocus: true,
                    keyboardType: byPhone
                        ? TextInputType.phone
                        : TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: byPhone ? 'Phone number' : 'Email',
                      prefixIcon: Icon(
                        byPhone ? Icons.phone_outlined : Icons.email_outlined,
                      ),
                    ),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancel'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, {
                    'type': byPhone ? 'phone' : 'email',
                    'value': controller.text.trim(),
                  }),
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );

    controller.dispose();

    if (input == null || (input['value'] ?? '').isEmpty) return;

    final me = FirebaseAuth.instance.currentUser;
    if (me == null) return;

    final bool isPhone = input['type'] == 'phone';
    final String value = input['value']!;

    try {
      final db = FirebaseFirestore.instance;
      String uid = '';

      // 1. Find the person by exact email or phone number
      if (isPhone) {
        final phone = PresenceService.normalizePhone(value);
        if (phone == null) {
          showMessage('Enter a valid phone number');
          return;
        }
        final lookup = await db.collection('phoneLookup').doc(phone).get();
        uid = (lookup.data()?['uid'] ?? '').toString();
        if (uid.isEmpty) {
          showMessage('No ChatNest user found with this phone number');
          return;
        }
      } else {
        final email = value.toLowerCase();
        if (!email.contains('@') || !email.contains('.')) {
          showMessage('Enter a valid email');
          return;
        }
        final lookup = await db.collection('emailLookup').doc(email).get();
        uid = (lookup.data()?['uid'] ?? '').toString();
        if (uid.isEmpty) {
          showMessage(
            'No ChatNest user found with this email. They may not have verified it yet.',
          );
          return;
        }
      }

      if (uid == me.uid) {
        showMessage('That is you');
        return;
      }

      // 2. Read their profile
      final profile = await db.collection('users').doc(uid).get();
      final data = profile.data();
      if (data == null) {
        showMessage('No ChatNest user found');
        return;
      }

      // 3. Save to MY private contact list
      final contactRef =
          db.collection('users').doc(me.uid).collection('contacts').doc(uid);

      final existing = await contactRef.get();
      if (existing.exists) {
        showMessage('This person is already in your contacts');
        return;
      }

      final String name = (data['name'] ?? 'Unknown').toString();

      await contactRef.set({
        'uid': uid,
        'name': name,
        'email': (data['email'] ?? '').toString(),
        'addedAt': FieldValue.serverTimestamp(),
      });

      showMessage('$name added to contacts');
    } on FirebaseException catch (e) {
      showMessage('Could not add contact: ${e.message ?? e.code}');
    }
  }

  Future<void> removeContact(String uid, String name) async {
    if (myUid == null) return;
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(myUid)
          .collection('contacts')
          .doc(uid)
          .delete();
      showMessage('$name removed from contacts');
    } on FirebaseException catch (e) {
      showMessage('Could not remove: ${e.code}');
    }
  }

  // ---------------- CHAT / CALLS ----------------

  void openChat(String userName, String uid) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatScreen(
          userName: userName,
          otherUid: uid,
        ),
      ),
    );
  }

  void startVoiceCall(String userName) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircleAvatar(
                radius: 45,
                child: Icon(Icons.person, size: 50),
              ),
              const SizedBox(height: 20),
              Text(
                userName,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Calling...',
                style: TextStyle(color: Colors.grey, fontSize: 16),
              ),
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

  void startVideoCall(String userName) {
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
              Text(
                userName,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Starting video call...',
                style: TextStyle(color: Colors.grey, fontSize: 16),
              ),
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

  void showUserDetails(Map<String, dynamic> user) {
    showModalBottomSheet(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 40,
                  child: Text(
                    initialOf(user['name']),
                    style: const TextStyle(
                      fontSize: 30,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 15),
                Text(
                  user['name'],
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  user['status'],
                  style: const TextStyle(color: Colors.grey),
                ),
                if (user['email'].toString().isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    user['email'],
                    style: const TextStyle(color: Colors.grey),
                  ),
                ],
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton.icon(
                    onPressed: () {
                      Navigator.pop(sheetContext);
                      openChat(user['name'], user['uid']);
                    },
                    icon: const Icon(Icons.chat),
                    label: const Text('Start Chat'),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          startVoiceCall(user['name']);
                        },
                        icon: const Icon(Icons.call),
                        label: const Text('Call'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () {
                          Navigator.pop(sheetContext);
                          startVideoCall(user['name']);
                        },
                        icon: const Icon(Icons.videocam),
                        label: const Text('Video'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                TextButton.icon(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    removeContact(user['uid'], user['name']);
                  },
                  icon: const Icon(Icons.person_remove, color: Colors.red),
                  label: const Text(
                    'Remove contact',
                    style: TextStyle(color: Colors.red),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget emptyState(String title, String subtitle) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.person_search, size: 60, color: Colors.grey),
            const SizedBox(height: 10),
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.grey),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'People',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            tooltip: 'My contact info',
            onPressed: showMyInfo,
            icon: const Icon(Icons.badge_outlined),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: addContact,
        icon: const Icon(Icons.person_add),
        label: const Text('Add contact'),
      ),
      body: Column(
        children: [
          // Search bar
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: searchController,
              onChanged: searchUsers,
              decoration: InputDecoration(
                hintText: 'Search contacts...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: searchController.text.isNotEmpty
                    ? IconButton(
                        onPressed: () {
                          searchController.clear();
                          searchUsers('');
                        },
                        icon: const Icon(Icons.clear),
                      )
                    : null,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(18),
                ),
              ),
            ),
          ),

          // Contact list (live from Firestore, only my contacts)
          Expanded(
            child: contactsStream == null
                ? emptyState('Not logged in', 'Please log in again')
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: contactsStream,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return emptyState(
                          'Could not load contacts',
                          'Check your internet and try again',
                        );
                      }

                      if (snapshot.connectionState ==
                          ConnectionState.waiting) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }

                      final contacts = snapshot.data!.docs
                          .map((doc) => doc.data())
                          .where((c) {
                        if (searchQuery.isEmpty) return true;
                        return c['name']
                                .toString()
                                .toLowerCase()
                                .contains(searchQuery) ||
                            c['email']
                                .toString()
                                .toLowerCase()
                                .contains(searchQuery);
                      }).toList();

                      contacts.sort(
                        (a, b) => a['name']
                            .toString()
                            .toLowerCase()
                            .compareTo(b['name'].toString().toLowerCase()),
                      );

                      if (contacts.isEmpty) {
                        return searchQuery.isEmpty
                            ? emptyState(
                                'No contacts yet',
                                'Tap "Add contact" and enter a friend\'s email or phone number.',
                              )
                            : emptyState(
                                'No contacts found',
                                'Try searching another name',
                              );
                      }

                      return ListView.builder(
                        padding: const EdgeInsets.only(bottom: 90),
                        itemCount: contacts.length,
                        itemBuilder: (context, index) {
                          final contact = contacts[index];
                          return _ContactTile(
                            key: ValueKey(contact['uid']),
                            contact: contact,
                            initialOf: initialOf,
                            onTap: showUserDetails,
                            onCall: startVoiceCall,
                            onVideo: startVideoCall,
                            onChat: openChat,
                          );
                        },
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// One row. It listens to that contact's profile for live name and Online status.
class _ContactTile extends StatefulWidget {
  final Map<String, dynamic> contact;
  final String Function(String) initialOf;
  final void Function(Map<String, dynamic>) onTap;
  final void Function(String) onCall;
  final void Function(String) onVideo;
  final void Function(String, String) onChat;

  const _ContactTile({
    super.key,
    required this.contact,
    required this.initialOf,
    required this.onTap,
    required this.onCall,
    required this.onVideo,
    required this.onChat,
  });

  @override
  State<_ContactTile> createState() => _ContactTileState();
}

class _ContactTileState extends State<_ContactTile> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> profileStream;

  @override
  void initState() {
    super.initState();
    profileStream = FirebaseFirestore.instance
        .collection('users')
        .doc(widget.contact['uid'].toString())
        .snapshots();
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: profileStream,
      builder: (context, snap) {
        final profile = snap.data?.data();

        final String uid = widget.contact['uid'].toString();
        final String name =
            (profile?['name'] ?? widget.contact['name'] ?? 'Unknown')
                .toString();
        final String email =
            (profile?['email'] ?? widget.contact['email'] ?? '').toString();
        final bool online = PresenceService.isOnline(profile);
        final String status =
            profile == null ? '' : PresenceService.statusText(profile);

        final user = {
          'uid': uid,
          'name': name,
          'email': email,
          'online': online,
          'status': status,
        };

        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),
          leading: Stack(
            children: [
              CircleAvatar(
                radius: 27,
                child: Text(
                  widget.initialOf(name),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              if (online)
                Positioned(
                  right: 0,
                  bottom: 0,
                  child: Container(
                    width: 14,
                    height: 14,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.green,
                      border: Border.all(
                        color: Theme.of(context).scaffoldBackgroundColor,
                        width: 2,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          title: Text(
            name,
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            status,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Call',
                icon: const Icon(Icons.call),
                onPressed: () => widget.onCall(name),
              ),
              IconButton(
                tooltip: 'Video Call',
                icon: const Icon(Icons.videocam),
                onPressed: () => widget.onVideo(name),
              ),
              IconButton(
                tooltip: 'Chat',
                icon: const Icon(Icons.chat_bubble_outline),
                onPressed: () => widget.onChat(name, uid),
              ),
            ],
          ),
          onTap: () => widget.onTap(user),
        );
      },
    );
  }
}
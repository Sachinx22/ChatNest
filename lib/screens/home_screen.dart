import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';


import '../service/presence_service.dart';
import 'chat_screen.dart';
import 'nearby_screen.dart';
import 'people_screen.dart';
import 'profile_screen.dart';

class _ChatNestColors {
  static const Color green = Color(0xFF2E7D32);
  static const Color lightGreen = Color(0xFFE8F5E9);
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int selectedIndex = 0;

  bool isSearching = false;

  final TextEditingController searchController = TextEditingController();

  final String? myUid = FirebaseAuth.instance.currentUser?.uid;

  // Real conversations, updated live from Firestore
  List<Map<String, dynamic>> chats = [];
  bool isLoading = true;
  bool hasError = false;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? chatsSub;

  @override
  void initState() {
    super.initState();
    PresenceService.instance.start();
    IncomingCallService.instance.start(context);
    listenToChats();
  }

  void listenToChats() {
    if (myUid == null) {
      isLoading = false;
      return;
    }

    chatsSub = FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: myUid)
        .snapshots()
        .listen(
      (snapshot) {
        final List<Map<String, dynamic>> list = [];

        for (final doc in snapshot.docs) {
          final data = doc.data();
          final List participants = (data['participants'] ?? []) as List;

          String otherUid = '';
          for (final p in participants) {
            if (p != myUid) {
              otherUid = p.toString();
              break;
            }
          }
          if (otherUid.isEmpty) continue;

          final Map names = (data['names'] ?? {}) as Map;
          final Map unreadMap = (data['unread'] ?? {}) as Map;
          final Timestamp? ts = data['lastMessageTime'] as Timestamp?;

          list.add({
            'chatId': doc.id,
            'uid': otherUid,
            'name': (names[otherUid] ?? 'User').toString(),
            'message': (data['lastMessage'] ?? '').toString(),
            'timestamp': ts,
            'time': formatChatTime(ts),
            'online': false,
            'unread': ((unreadMap[myUid] ?? 0) as num).toInt(),
          });
        }

        // Newest conversation first
        list.sort((a, b) {
          final DateTime da =
              (a['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();
          final DateTime db =
              (b['timestamp'] as Timestamp?)?.toDate() ?? DateTime.now();
          return db.compareTo(da);
        });

        if (!mounted) return;
        setState(() {
          chats = list;
          isLoading = false;
          hasError = false;
        });
      },
      onError: (_) {
        if (!mounted) return;
        setState(() {
          isLoading = false;
          hasError = true;
        });
      },
    );
  }

  String formatChatTime(Timestamp? ts) {
    if (ts == null) return 'Now';

    final d = ts.toDate();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(d.year, d.month, d.day);
    final diff = today.difference(day).inDays;

    if (diff == 0) {
      final hour12 = d.hour % 12 == 0 ? 12 : d.hour % 12;
      final minute = d.minute.toString().padLeft(2, '0');
      final period = d.hour >= 12 ? 'PM' : 'AM';
      return '$hour12:$minute $period';
    }
    if (diff == 1) return 'Yesterday';
    if (diff < 7) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[d.weekday - 1];
    }
    return '${d.day}/${d.month}/${d.year}';
  }

  // Search chats
  List<Map<String, dynamic>> get filteredChats {
    final query = searchController.text.trim().toLowerCase();

    if (query.isEmpty) {
      return chats;
    }

    return chats.where((chat) {
      final name = chat['name'].toString().toLowerCase();
      final message = chat['message'].toString().toLowerCase();

      return name.contains(query) || message.contains(query);
    }).toList();
  }

  // Total unread messages
  int get totalUnreadMessages {
    int total = 0;

    for (final chat in chats) {
      total += chat['unread'] as int;
    }

    return total;
  }

  // Open a real conversation
  void openChat(Map<String, dynamic> chat) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => ChatScreen(
          userName: chat['name'],
          otherUid: chat['uid'],
        ),
      ),
    );
  }

  // New chat / add contact: real contacts are the registered users
  void goToPeople() {
    setState(() {
      if (isSearching) {
        searchController.clear();
        isSearching = false;
      }
      selectedIndex = 1;
    });
  }

  // Start search
  void startSearch() {
    setState(() {
      isSearching = true;
    });
  }

  // Stop search
  void stopSearch() {
    searchController.clear();

    setState(() {
      isSearching = false;
    });
  }

  Future<void> markAllAsRead() async {
    final batch = FirebaseFirestore.instance.batch();
    bool any = false;

    for (final chat in chats) {
      if ((chat['unread'] as int) > 0) {
        any = true;
        batch.update(
          FirebaseFirestore.instance.collection('chats').doc(chat['chatId']),
          {'unread.$myUid': 0},
        );
      }
    }

    if (!any) return;

    try {
      await batch.commit();
    } on FirebaseException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update: ${e.code}')),
      );
    }
  }

  // More menu
  void showMoreMenu() {
    showModalBottomSheet(
      context: context,
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.mark_chat_read),
                title: const Text('Mark all as read'),
                onTap: () {
                  Navigator.pop(context);
                  markAllAsRead();

                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('All chats marked as read'),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('Refresh chats'),
                onTap: () {
                  Navigator.pop(context);

                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Chats update automatically'),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.info_outline),
                title: const Text('About ChatNest'),
                onTap: () {
                  Navigator.pop(context);

                  showAboutDialog(
                    context: context,
                    applicationName: 'ChatNest',
                    applicationVersion: '1.0.0',
                    applicationIcon: const Icon(Icons.chat_bubble),
                    children: const [
                      Text(
                        'ChatNest is a simple and friendly chat application.',
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  Widget buildMessageState({
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(30),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 60, color: Colors.grey.shade400),
            const SizedBox(height: 15),
            Text(
              title,
              style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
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

  // Chat list
  Widget buildChatList() {
    if (isLoading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (hasError) {
      return buildMessageState(
        icon: Icons.error_outline,
        title: 'Could not load chats',
        subtitle: 'Check your internet connection and try again.',
      );
    }

    if (chats.isEmpty) {
      return buildMessageState(
        icon: Icons.chat_bubble_outline,
        title: 'No chats yet',
        subtitle: 'Open the People tab and start a conversation.',
      );
    }

    final visibleChats = filteredChats;

    if (visibleChats.isEmpty) {
      return buildMessageState(
        icon: Icons.search_off,
        title: 'No chats found',
        subtitle: 'Try searching with another name or message.',
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(top: 8, bottom: 90),
      itemCount: visibleChats.length,
      itemBuilder: (context, index) {
        final chat = visibleChats[index];

        final String name = chat['name'];
        final String message = chat['message'];
        final String time = chat['time'];
        final bool online = chat['online'];
        final int unread = chat['unread'];

        return ListTile(
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 6,
          ),

          // Profile picture
          leading: Stack(
            children: [
              CircleAvatar(
                radius: 27,
                backgroundColor: _ChatNestColors.lightGreen,
                child: Text(
                  name.isEmpty ? '?' : name[0].toUpperCase(),
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: _ChatNestColors.green,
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

          // Name + time
          title: Row(
            children: [
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                    color: unread > 0 ? _ChatNestColors.green : null,
                  ),
                ),
              ),
              Text(
                time,
                style: TextStyle(
                  fontSize: 11,
                  color: unread > 0 ? _ChatNestColors.green : Colors.grey,
                  fontWeight:
                      unread > 0 ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),

          // Message + unread count
          subtitle: Row(
            children: [
              Expanded(
                child: Text(
                  message,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: unread > 0 ? null : Colors.grey,
                    fontWeight:
                        unread > 0 ? FontWeight.w500 : FontWeight.normal,
                  ),
                ),
              ),
              if (unread > 0) ...[
                const SizedBox(width: 8),
                Container(
                  constraints: const BoxConstraints(minWidth: 22),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: _ChatNestColors.green,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    unread > 99 ? '99+' : '$unread',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ],
          ),

          onTap: () {
            openChat(chat);
          },
        );
      },
    );
  }

  @override
  void dispose() {
    IncomingCallService.instance.stop();
    chatsSub?.cancel();
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    String pageTitle;

    if (selectedIndex == 0) {
      pageTitle = 'Chats';
    } else if (selectedIndex == 1) {
      pageTitle = 'People';
    } else if (selectedIndex == 2) {
      pageTitle = 'Nearby';
    } else {
      pageTitle = 'Profile';
    }

    return Theme(
      data: Theme.of(context).copyWith(
        colorScheme: Theme.of(context).colorScheme.copyWith(
              primary: _ChatNestColors.green,
            ),
      ),
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: _ChatNestColors.green,
          foregroundColor: Colors.white,
          titleSpacing: 16,

          // Title / search
          title: isSearching && selectedIndex == 0
              ? TextField(
                  controller: searchController,
                  autofocus: true,
                  style: const TextStyle(color: Colors.white),
                  cursorColor: Colors.white,
                  onChanged: (_) {
                    setState(() {});
                  },
                  decoration: const InputDecoration(
                    hintText: 'Search chats...',
                    hintStyle: TextStyle(color: Colors.white70),
                    border: InputBorder.none,
                  ),
                )
              : Row(
                  children: [
                    Text(
                      pageTitle,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    if (selectedIndex == 0 && totalUnreadMessages > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          '$totalUnreadMessages',
                          style: const TextStyle(
                            color: _ChatNestColors.green,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),

          // Actions
          actions: [
            if (selectedIndex == 0 && !isSearching)
              IconButton(
                onPressed: goToPeople,
                icon: const Icon(Icons.person_add),
                tooltip: 'Find people',
              ),
            if (selectedIndex == 0)
              IconButton(
                onPressed: isSearching ? stopSearch : startSearch,
                icon: Icon(isSearching ? Icons.close : Icons.search),
                tooltip: isSearching ? 'Close search' : 'Search',
              ),
            if (selectedIndex == 0 && !isSearching)
              IconButton(
                onPressed: showMoreMenu,
                icon: const Icon(Icons.more_vert),
                tooltip: 'More options',
              ),
          ],
        ),

        // Body
        body: selectedIndex == 0
            ? buildChatList()
            : selectedIndex == 1
                ? const PeopleScreen()
                : selectedIndex == 2
                    ? const NearbyScreen()
                    : const ProfileScreen(),

        // New chat button
        floatingActionButton: selectedIndex == 0
            ? FloatingActionButton(
                backgroundColor: _ChatNestColors.green,
                foregroundColor: Colors.white,
                onPressed: goToPeople,
                tooltip: 'New chat',
                child: const Icon(Icons.chat),
              )
            : null,

        // Bottom navigation
        bottomNavigationBar: NavigationBar(
          selectedIndex: selectedIndex,
          indicatorColor: _ChatNestColors.lightGreen,
          onDestinationSelected: (index) {
            setState(() {
              selectedIndex = index;

              if (index != 0 && isSearching) {
                searchController.clear();
                isSearching = false;
              }
            });
          },
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.chat_bubble_outline),
              selectedIcon: Icon(
                Icons.chat_bubble,
                color: _ChatNestColors.green,
              ),
              label: 'Chats',
            ),
            NavigationDestination(
              icon: Icon(Icons.people_outline),
              selectedIcon: Icon(
                Icons.people,
                color: _ChatNestColors.green,
              ),
              label: 'People',
            ),
            NavigationDestination(
              icon: Icon(Icons.location_on_outlined),
              selectedIcon: Icon(
                Icons.location_on,
                color: _ChatNestColors.green,
              ),
              label: 'Nearby',
            ),
            NavigationDestination(
              icon: Icon(Icons.person_outline),
              selectedIcon: Icon(
                Icons.person,
                color: _ChatNestColors.green,
              ),
              label: 'Profile',
            ),
          ],
        ),
      ),
    );
  }
}
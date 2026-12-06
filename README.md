# ChatNest

A Flutter chat app with a Firebase backend, built as a personal learning project.

## Completed features

- Email/Password signup, login, logout and persistent login (Firebase Authentication)
- Password reset by email
- User profiles stored in Cloud Firestore
- People screen with real registered users and search
- Real-time one-to-one messaging with message history
- Chats list with last message, time and unread badge
- Read receipts, reply, edit and delete (delete hides the text)
- Online status and last seen
- Editable profile (name and bio)
- Firestore Security Rules: only chat participants can read or write their messages

## Planned features

- Push notifications (Firebase Cloud Messaging)
- Profile photos and image sharing (Firebase Storage)
- Group chats
- Voice and video calls (currently UI only)
- Nearby Places with real location data (currently a UI prototype)

## Tech stack

Flutter, Dart, Material 3, Firebase Authentication, Cloud Firestore.

## How to run

1. Install Flutter and clone this repository.
2. Create your own Firebase project and run `flutterfire configure`.
3. Enable Email/Password sign-in and create a Firestore database.
4. Publish the rules from `firestore.rules` in the Firebase Console (Firestore, Rules tab).
5. Run `flutter pub get`, then `flutter run`.

## Status

Core messaging is working and tested on Chrome. Android device testing is in progress.
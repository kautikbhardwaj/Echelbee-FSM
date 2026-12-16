import 'package:cloud_firestore/cloud_firestore.dart';

String firestoreActionError(FirebaseException error, String action) {
  switch (error.code) {
    case 'permission-denied':
      return '$action was blocked by Firebase permissions. Confirm your account is active, then contact the Super Admin if it continues.';
    case 'unauthenticated':
      return 'Your sign-in session has expired. Sign in again and retry $action.';
    case 'unavailable':
    case 'network-request-failed':
    case 'deadline-exceeded':
      return 'Could not connect to Firebase. Check your internet connection and retry $action.';
    case 'already-exists':
      return 'This record already exists. Refresh the page and try again.';
    case 'failed-precondition':
      return '$action needs the latest account or attendance state. Refresh and retry.';
    case 'aborted':
      return '$action conflicted with another update. Refresh and try again.';
    case 'resource-exhausted':
      return 'The service is temporarily busy. Wait a moment and retry $action.';
    default:
      return '$action failed (Firebase ${error.code}). Retry; if it repeats, share this code with Admin.';
  }
}

import 'package:flutter/material.dart';

/// Browser view for call records written by the Android application.
/// Transcription itself runs only on the Android phone.
class AdminCallTranscriptionPanel extends StatelessWidget {
  const AdminCallTranscriptionPanel({
    super.key,
    required this.administratorUid,
    required this.excludedNumbers,
  });

  final String administratorUid;
  final Set<String> excludedNumbers;

  @override
  Widget build(BuildContext context) => const Card(
    child: ListTile(
      leading: Icon(Icons.phone_android_outlined),
      title: Text('Free call transcription runs on the Android phone'),
      subtitle: Text(
        'Connect the phone recorder folder and download the offline model in the Android app. Transcripts will appear here after syncing.',
      ),
    ),
  );
}

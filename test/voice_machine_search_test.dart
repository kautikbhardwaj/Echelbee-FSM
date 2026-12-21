import 'package:flutter_test/flutter_test.dart';
import 'package:fsm/voice_machine_search.dart';

void main() {
  group('machine voice search', () {
    test(
      'matches organization names despite small speech transcription errors',
      () {
        expect(
          machineVoiceTextMatches('Deepak Roofing Jaipur', 'dipaak roofng'),
          isTrue,
        );
        expect(
          machineVoiceTextMatches('Deepak Roofing Jaipur', 'Deepak Roofing'),
          isTrue,
        );
      },
    );

    test('normalizes Ricoh pronunciation and serial number spacing', () {
      expect(
        machineVoiceTextMatches('Ricoh M 2701 · 3289M320152', 'R I C O H'),
        isTrue,
      );
      expect(machineVoiceTextMatches('3289M320152', '3289 M 320152'), isTrue);
    });

    test('removes trailing request context from machine filters', () {
      expect(cleanVoiceFilterValue('Ricoh in our database'), 'ricoh');
      expect(cleanVoiceFilterValue('Sharp from the records please'), 'sharp');
    });

    test('does not treat unrelated organization names as a match', () {
      expect(
        machineVoiceTextMatches('Deepak Roofing Jaipur', 'Delhi Paper'),
        isFalse,
      );
    });
  });
}

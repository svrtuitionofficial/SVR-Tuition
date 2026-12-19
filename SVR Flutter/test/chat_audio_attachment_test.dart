import 'package:flutter_test/flutter_test.dart';
import 'package:svr_tuition/components/chat/chat_message.dart';
import 'package:svr_tuition/lib/file_validation.dart';

void main() {
  test('isAudioAttachment detects voice note extensions and ignores query strings', () {
    expect(isAudioAttachment('voice-note-1.m4a', null), isTrue);
    expect(isAudioAttachment('clip.WEBM', null), isTrue);
    expect(isAudioAttachment(null, 'https://x/y.ogg?token=abc'), isTrue);
    expect(isAudioAttachment('notes.pdf', 'https://x/y.m4a'), isFalse);
    expect(isAudioAttachment(null, null), isFalse);
  });

  test('chatAttachment validation allows m4a voice notes under 5MB', () {
    const note = PickedFile(uri: '/tmp/v.m4a', name: 'voice-note.m4a', size: 240000, mimeType: 'audio/mp4');
    expect(validateFile(note, FileEntityType.chatAttachment).valid, isTrue);
  });
}

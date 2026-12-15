// The spreadsheet editor's web view: what goes in its address, and where it
// may go from there.
import 'package:flutter_test/flutter_test.dart';
import 'package:safenest/screens/sheet_editor_screen.dart';

void main() {
  group('sheetEditorUrl', () {
    test('carries the one-time code, the sheet and embed — nothing else', () {
      final u = sheetEditorUrl('https://app.safenesthub.in', 'abc123', 42);
      expect(u.origin, 'https://app.safenesthub.in');
      expect(u.path, '/');
      expect(u.queryParameters,
          {'handoff': 'abc123', 'open': 'sheet:42', 'embed': '1'});
    });

    test('a document opens the Docs editor, with the same code and embed', () {
      final u = sheetEditorUrl('https://app.safenesthub.in', 'abc123', 7, kind: 'doc');
      expect(u.queryParameters, {'handoff': 'abc123', 'open': 'doc:7', 'embed': '1'});
    });

    test('a trailing slash on the saved address does not double up', () {
      expect(sheetEditorUrl('http://192.168.1.5:8080///', 'c', 1).toString(),
          'http://192.168.1.5:8080/?handoff=c&open=sheet%3A1&embed=1');
    });

    test('a code with URL-special characters survives the round trip', () {
      // token_urlsafe uses - and _, but encode anyway: a code that arrives
      // mangled is a sign-in screen inside the editor.
      final u = sheetEditorUrl('https://x.in', 'a+b/c=d&e', 1);
      expect(Uri.parse(u.toString()).queryParameters['handoff'], 'a+b/c=d&e');
    });
  });

  group('sheetEditorMayNavigate', () {
    const home = 'https://app.safenesthub.in';

    test('stays on the owner\'s server', () {
      expect(sheetEditorMayNavigate(home, 'https://app.safenesthub.in/'), isTrue);
      expect(sheetEditorMayNavigate(home,
          'https://app.safenesthub.in/assets/SheetEditor.js'), isTrue);
    });

    test('a link typed in a cell does not turn it into a browser', () {
      expect(sheetEditorMayNavigate(home, 'https://evil.example/'), isFalse);
      expect(sheetEditorMayNavigate(home, 'https://safenesthub.in/'), isFalse);
      // A look-alike that merely CONTAINS the host.
      expect(sheetEditorMayNavigate(
          home, 'https://app.safenesthub.in.evil.example/'), isFalse);
    });

    test('a scheme or port change is a different server', () {
      expect(sheetEditorMayNavigate(home, 'http://app.safenesthub.in/'), isFalse);
      expect(sheetEditorMayNavigate(
          'http://192.168.1.5:8080', 'http://192.168.1.5:9090/'), isFalse);
      expect(sheetEditorMayNavigate(
          'http://192.168.1.5:8080', 'http://192.168.1.5:8080/x'), isTrue);
    });

    test('garbage is refused', () {
      expect(sheetEditorMayNavigate(home, 'javascript:alert(1)'), isFalse);
      expect(sheetEditorMayNavigate(home, ''), isFalse);
    });
  });
}

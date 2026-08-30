import 'dart:convert';

import 'package:diffstate_capture/session_transcript.dart';
import 'package:test/test.dart';

String _line(Map<String, dynamic> entry) => jsonEncode(entry);

void main() {
  group('parseSessionTranscript', () {
    test('extracts a plain-text user prompt', () {
      final jsonl = _line({
        'type': 'user',
        'timestamp': '2026-01-01T00:00:00.000Z',
        'message': {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': 'Add a button'},
          ],
        },
      });

      final session = parseSessionTranscript(jsonl);

      expect(session.prompts, hasLength(1));
      expect(session.prompts.single.text, 'Add a button');
    });

    test('ignores a user entry that is only a tool result, not a real prompt', () {
      final jsonl = _line({
        'type': 'user',
        'timestamp': '2026-01-01T00:00:00.000Z',
        'message': {
          'role': 'user',
          'content': [
            {'type': 'tool_result', 'tool_use_id': 'abc', 'content': 'ok'},
          ],
        },
      });

      final session = parseSessionTranscript(jsonl);

      expect(session.prompts, isEmpty);
    });

    test('records an Edit tool call as an edit, tagged with the active prompt', () {
      final jsonl = [
        _line({
          'type': 'user',
          'timestamp': '2026-01-01T00:00:00.000Z',
          'message': {
            'content': [
              {'type': 'text', 'text': 'Rename foo to bar'},
            ],
          },
        }),
        _line({
          'type': 'assistant',
          'timestamp': '2026-01-01T00:00:05.000Z',
          'message': {
            'content': [
              {
                'type': 'tool_use',
                'name': 'Edit',
                'input': {
                  'file_path': '/repo/lib/foo.dart',
                  'old_string': 'foo',
                  'new_string': 'bar',
                },
              },
            ],
          },
        }),
      ].join('\n');

      final session = parseSessionTranscript(jsonl);

      expect(session.edits, hasLength(1));
      final edit = session.edits.single;
      expect(edit.filePath, '/repo/lib/foo.dart');
      expect(edit.resultingText, 'bar');
      expect(edit.prompt.text, 'Rename foo to bar');
    });

    test('attaches the most recent assistant reasoning text to a later edit', () {
      final jsonl = [
        _line({
          'type': 'user',
          'timestamp': '2026-01-01T00:00:00.000Z',
          'message': {
            'content': [
              {'type': 'text', 'text': 'Fix the bug'},
            ],
          },
        }),
        _line({
          'type': 'assistant',
          'timestamp': '2026-01-01T00:00:01.000Z',
          'message': {
            'content': [
              {'type': 'text', 'text': 'The bug is a null check missing here.'},
            ],
          },
        }),
        _line({
          'type': 'assistant',
          'timestamp': '2026-01-01T00:00:02.000Z',
          'message': {
            'content': [
              {
                'type': 'tool_use',
                'name': 'Write',
                'input': {'file_path': '/repo/lib/foo.dart', 'content': 'fixed content'},
              },
            ],
          },
        }),
      ].join('\n');

      final session = parseSessionTranscript(jsonl);

      expect(session.edits.single.reasoning, 'The bug is a null check missing here.');
    });

    test('an edit with no prompt yet is not recorded', () {
      final jsonl = _line({
        'type': 'assistant',
        'timestamp': '2026-01-01T00:00:00.000Z',
        'message': {
          'content': [
            {
              'type': 'tool_use',
              'name': 'Edit',
              'input': {'file_path': '/repo/lib/foo.dart', 'old_string': 'a', 'new_string': 'b'},
            },
          ],
        },
      });

      final session = parseSessionTranscript(jsonl);

      expect(session.edits, isEmpty);
    });

    test('a malformed line is skipped without crashing the rest of the parse', () {
      final jsonl = [
        'not valid json at all',
        _line({
          'type': 'user',
          'timestamp': '2026-01-01T00:00:00.000Z',
          'message': {
            'content': [
              {'type': 'text', 'text': 'Still works'},
            ],
          },
        }),
      ].join('\n');

      final session = parseSessionTranscript(jsonl);

      expect(session.prompts, hasLength(1));
    });
  });
}

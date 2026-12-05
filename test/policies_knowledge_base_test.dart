import 'dart:io';

import 'package:bagsak_ani/screens/profile/policies_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Keeps BagsakAni AI's knowledge base in sync with the official in-app policies.
///
/// Regenerate after changing policies_screen.dart:
///   flutter test test/policies_knowledge_base_test.dart --dart-define=WRITE_POLICY_DOCS=true
/// then re-index on the server: python manage.py ingest_knowledge_base
const _write = bool.fromEnvironment('WRITE_POLICY_DOCS');
const _dir = 'bagsakani_backend/knowledge_base/documents/public/policies';

void main() {
  final docs = policiesAsMarkdown();

  test('every policy section is exported with its exact text', () {
    expect(docs.keys, containsAll(<String>['seller', 'buyer', 'subscription', 'payment', 'terms', 'privacy']));
    expect(docs['terms'], contains('BagsakAni is a marketplace that connects buyers with local farmers'));
    expect(docs['seller'], contains('Sellers apply through "Become a Seller".'));
    for (final doc in docs.values) {
      expect(doc, isNot(contains('[INSERT')), reason: 'placeholders must not reach the AI');
      expect(doc, startsWith('---\ntitle: '));
    }
  });

  test('knowledge-base policy files match the app', () {
    final dir = Directory(_dir);
    if (_write) {
      if (dir.existsSync()) {
        for (final old in dir.listSync().whereType<File>().where((f) => f.path.endsWith('.md'))) {
          old.deleteSync();
        }
      }
      dir.createSync(recursive: true);
      docs.forEach((id, text) => File('$_dir/$id.md').writeAsStringSync(text));
    }
    final onDisk = {
      for (final file in dir.existsSync() ? dir.listSync().whereType<File>() : <File>[])
        if (file.path.endsWith('.md'))
          file.uri.pathSegments.last.replaceAll('.md', ''): file.readAsStringSync().replaceAll('\r\n', '\n')
    };
    expect(onDisk.keys.toSet(), docs.keys.toSet(),
        reason: 'Run with --dart-define=WRITE_POLICY_DOCS=true to regenerate $_dir');
    docs.forEach((id, text) {
      expect(onDisk[id], text, reason: '$id.md is out of date: regenerate with --dart-define=WRITE_POLICY_DOCS=true');
    });
  });
}

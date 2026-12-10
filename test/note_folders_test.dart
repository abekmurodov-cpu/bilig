import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:knowledge/src/data/settings_repository.dart';
import 'package:knowledge/src/l10n/app_strings.dart';
import 'package:knowledge/src/materials/material_providers.dart';
import 'package:knowledge/src/materials/material_store.dart';
import 'package:knowledge/src/providers/knowledge_providers.dart';
import 'package:knowledge/src/providers/settings_providers.dart';
import 'package:knowledge/src/ui/notes_screen.dart';

import 'key_ideas_test.dart' show note;
import 'widget_test.dart' show FakeRepository;

void main() {
  testWidgets('Notes opens on folders: courses, then topics, then notes', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final repo = FakeRepository();
    await repo.save(note('1', 'What is GDP?', category: 'Econ').copyWith(topic: 'Macro'));
    await repo.save(note('2', 'What is inflation?', category: 'Econ').copyWith(topic: 'Macro'));
    await repo.save(note('3', 'What is demand?', category: 'Econ'));
    await repo.save(note('4', 'What is a kernel?', category: 'OS'));
    final container = ProviderContainer(overrides: [
      knowledgeRepositoryProvider.overrideWithValue(repo),
      settingsRepositoryProvider.overrideWithValue(SettingsRepository.memory()),
      materialStoreProvider.overrideWith((_) async => MemoryMaterialStore()),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(
        localizationsDelegates: [AppStrings.delegate],
        home: NotesScreen(),
      ),
    ));
    await tester.pumpAndSettle();

    // Courses, not questions.
    expect(find.text('Econ'), findsOneWidget);
    expect(find.text('OS'), findsOneWidget);
    expect(find.text('What is GDP?'), findsNothing);

    // A course: its topic folders, then the notes without a topic.
    await tester.tap(find.text('Econ'));
    await tester.pumpAndSettle();
    expect(find.text('Macro'), findsOneWidget);
    expect(find.text('What is demand?'), findsOneWidget);
    expect(find.text('What is GDP?'), findsNothing);
    expect(find.text('OS'), findsNothing);

    // A topic: its notes.
    await tester.tap(find.text('Macro'));
    await tester.pumpAndSettle();
    expect(find.text('What is GDP?'), findsOneWidget);
    expect(find.text('What is inflation?'), findsOneWidget);
    expect(find.text('What is demand?'), findsNothing);

    // Back up to the course, then to all courses.
    await tester.tap(find.text('Econ'));
    await tester.pumpAndSettle();
    expect(find.text('Macro'), findsOneWidget);
    await tester.tap(find.byIcon(CupertinoIcons.chevron_back));
    await tester.pumpAndSettle();
    expect(find.text('OS'), findsOneWidget);
  });
}

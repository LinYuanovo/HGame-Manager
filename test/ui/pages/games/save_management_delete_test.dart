import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hgame_manager/core/models/backup_entry.dart';
import 'package:hgame_manager/core/models/models.dart';
import 'package:hgame_manager/core/providers/providers.dart';
import 'package:hgame_manager/core/services/backup_service.dart';
import 'package:hgame_manager/ui/pages/games/save_management_dialog.dart';
import 'package:hgame_manager/ui/theme/app_theme.dart';

const _firstPath = r'C:\virtual-saves\first.zip';
const _secondPath = r'C:\virtual-saves\second.zip';
const _first = BackupEntry(
  name: '第一份虚构备份',
  fileName: 'first.zip',
  sizeBytes: 1,
  filePath: _firstPath,
);
const _second = BackupEntry(
  name: '第二份虚构备份',
  fileName: 'second.zip',
  sizeBytes: 1,
  filePath: _secondPath,
);

Future<void> _pumpDialog(
    WidgetTester tester, _FakeBackupService service) async {
  await tester.binding.setSurfaceSize(const Size(1200, 900));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [backupServiceProvider.overrideWithValue(service)],
    child: MaterialApp(
      theme: AppTheme.lightTheme(),
      home: Scaffold(
        body: SaveManagementDialog(
          game: Game(id: 1, path: 'virtual-game', title: '虚构游戏'),
        ),
      ),
    ),
  ));
  await tester.pumpAndSettle();
}

Future<void> _confirmDialog(WidgetTester tester) async {
  await tester.tap(find.widgetWithText(ElevatedButton, '删除').last);
  await tester.pumpAndSettle();
}

Future<void> _selectBackup(WidgetTester tester, String name) async {
  final row = find.ancestor(
    of: find.text(name),
    matching: find.byWidgetPredicate((widget) =>
        widget is Row && widget.children.any((child) => child is Checkbox)),
  );
  expect(row, findsOneWidget);
  final checkbox = find.descendant(of: row, matching: find.byType(Checkbox));
  expect(checkbox, findsOneWidget);
  await tester.tap(checkbox);
  await tester.pumpAndSettle();
  expect(tester.widget<Checkbox>(checkbox).value, isTrue);
}

void main() {
  testWidgets('单删取消不调用服务，失败保留条目并可仅重试该项', (tester) async {
    final service = _FakeBackupService()
      ..deletedPaths.add(_secondPath)
      ..failures[_firstPath] = false;
    await _pumpDialog(tester, service);

    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(service.deleteCalls, 0);

    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    await _confirmDialog(tester);
    expect(service.deleteCalls, 1);
    expect(find.text('第一份虚构备份'), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-delete-error-$_firstPath')),
        findsOneWidget);
    expect(find.text('已删除'), findsNothing);

    service.failures.clear();
    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    await _confirmDialog(tester);
    expect(service.deleteCalls, 2);
    expect(service.deletedPaths, {_firstPath, _secondPath});
    expect(find.text('第一份虚构备份'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('批删确认列出对象，部分失败保留失败项且重试不重复成功项', (tester) async {
    final service = _FakeBackupService()..failures[_secondPath] = false;
    await _pumpDialog(tester, service);
    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();
    await _selectBackup(tester, '第一份虚构备份');
    await _selectBackup(tester, '第二份虚构备份');
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除 2 项'));
    await tester.pumpAndSettle();
    expect(find.text('删除 2 个备份'), findsOneWidget);
    expect(find.text('第一份虚构备份'), findsWidgets);
    expect(find.text('第二份虚构备份'), findsWidgets);
    expect(find.textContaining('不可撤销'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(service.deleteCalls, 0);
    await tester.tap(find.text('删除 2 项'));
    await tester.pumpAndSettle();
    await _confirmDialog(tester);

    expect(service.deletedPaths, {_firstPath});
    expect(find.text('第一份虚构备份'), findsNothing);
    expect(find.text('第二份虚构备份'), findsOneWidget);
    expect(find.byKey(const ValueKey('backup-delete-error-$_secondPath')),
        findsOneWidget);
    expect(find.text('删除 1 项'), findsOneWidget);

    service.failures.clear();
    await tester.tap(find.text('删除 1 项'));
    await tester.pumpAndSettle();
    await _confirmDialog(tester);
    expect(service.deletedPaths, {_firstPath, _secondPath});
    expect(service.deleteCalls, 3);
    expect(find.text('第二份虚构备份'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('批删等待期间同一路径只提交一次，异常同样保留可重试状态', (tester) async {
    final service = _FakeBackupService()..pending = Completer<bool>();
    await _pumpDialog(tester, service);
    await tester.tap(find.text('批量删除'));
    await tester.pumpAndSettle();
    await _selectBackup(tester, '第一份虚构备份');
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除 1 项'));
    await tester.pumpAndSettle();
    await _confirmDialog(tester);
    await tester.tap(find.text('正在删除 1 项'));
    await tester.pump();
    expect(service.deleteCalls, 1);

    service.pending!.completeError(StateError('虚构删除异常'));
    await tester.pumpAndSettle();
    expect(find.text('第一份虚构备份'), findsOneWidget);
    expect(find.textContaining('删除失败，请重试'), findsOneWidget);
    expect(find.textContaining('虚构删除异常'), findsNothing);
    expect(find.text('删除 1 项'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('单删成功后即使刷新失败也不重新展示已删除条目', (tester) async {
    final service = _FakeBackupService();
    await _pumpDialog(tester, service);
    service.listFailure = StateError('虚构读取失败');
    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    await _confirmDialog(tester);
    expect(service.deletedPaths, {_firstPath});
    expect(find.text('第一份虚构备份'), findsNothing);
    expect(find.textContaining('存档加载失败'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
}

class _FakeBackupService extends Fake implements BackupService {
  final deletedPaths = <String>{};
  final deleteCallsByPath = <String, int>{};
  final failures = <String, Object?>{};
  Object? listFailure;
  Completer<bool>? pending;

  int get deleteCalls =>
      deleteCallsByPath.values.fold(0, (sum, count) => sum + count);

  @override
  Future<BackupEntry?> autoImportSaveFolder(String gamePath) async => null;

  @override
  Future<List<BackupEntry>> listBackups(String gamePath) async {
    if (listFailure != null) throw listFailure!;
    return [_first, _second]
        .where((entry) => !deletedPaths.contains(entry.filePath))
        .toList();
  }

  @override
  Future<bool> deleteBackup(String backupFilePath) async {
    deleteCallsByPath.update(backupFilePath, (count) => count + 1,
        ifAbsent: () => 1);
    if (pending != null) return pending!.future;
    if (failures.containsKey(backupFilePath)) {
      final error = failures[backupFilePath];
      if (error is Exception) throw error;
      return false;
    }
    deletedPaths.add(backupFilePath);
    return true;
  }
}

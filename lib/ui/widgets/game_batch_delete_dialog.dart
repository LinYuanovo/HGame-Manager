import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../../core/services/game_batch_delete_service.dart';
import '../theme/app_theme.dart';

const gameDeleteConfirmKey = ValueKey('game-delete-confirm');
const gameDeleteCancelKey = ValueKey('game-delete-cancel');
const gameDeleteResultsKey = ValueKey('game-delete-results');
const gameDeleteCloseKey = ValueKey('game-delete-close');

Future<bool> showGameDeleteConfirmation(
  BuildContext context, {
  required List<Game> targets,
  required int hiddenCount,
  required bool folders,
}) =>
    showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(folders ? '删除本地文件夹' : '删除记录',
                style: AppTypography.dialogTitle(context)),
            const SizedBox(height: GlassConstants.spacingCompact),
            Text(
                folders
                    ? '将删除下列实际目录。普通游戏同时删除记录；通关游戏保留记录，仅在有独立备份时保留备份。此操作不可恢复。'
                    : '将删除以下 ${targets.length} 条记录，成功项的路径加入黑名单；不会删除实际文件。',
                style: TextStyle(color: AppTheme.getTextSecondary(context))),
            if (hiddenCount > 0)
              Text('其中 $hiddenCount 项不在当前筛选结果中，请复核目标。',
                  style: const TextStyle(color: AppTheme.warningColor)),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 240),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: targets.length,
                itemBuilder: (_, index) {
                  final game = targets[index];
                  final hasBackup = game.clearedBackupPath != null &&
                      game.clearedBackupPath!.isNotEmpty &&
                      game.clearedBackupPath != game.path;
                  return ListTile(
                    dense: true,
                    title: Text(game.title ?? game.path),
                    subtitle: Text(folders
                        ? !game.isCleared
                            ? '普通本体：${game.path}\n删除目录及记录'
                            : hasBackup
                                ? '通关本体：${game.path}\n删除目录并保留记录；已登记的备份位置：${game.clearedBackupPath}'
                                : '通关目录：${game.path}\n删除所列目录，保留记录；没有另行保留的通关备份'
                        : game.path),
                  );
                },
              ),
            ),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(
                  key: gameDeleteCancelKey,
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('取消并调整选择')),
              ElevatedButton(
                key: gameDeleteConfirmKey,
                onPressed: () => Navigator.pop(context, true),
                style: AppButtonStyles.solid(
                    color:
                        folders ? AppTheme.errorColor : AppTheme.warningOrange),
                child: Text(folders ? '删除文件夹' : '确认删除记录'),
              ),
            ]),
          ]),
        ),
      ),
    ).then((value) => value ?? false);

Future<void> showGameDeleteResults(
  BuildContext context, {
  required List<GameDeleteResult> results,
  required bool folders,
}) async {
  final succeeded = results.where((result) => result.succeeded).length;
  final failed = results.where((result) => !result.succeeded).toList();
  await showGlassDialog<void>(
    context: context,
    child: SizedBox(
      key: gameDeleteResultsKey,
      width: GlassConstants.dialogWidth,
      child: Padding(
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(
              failed.isEmpty
                  ? '删除完成：$succeeded 项'
                  : '删除结果：成功 $succeeded 项，未完整完成 ${failed.length} 项',
              style: AppTypography.dialogTitle(context)),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320),
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final result in results)
                  ListTile(
                    title: Text(result.game.title ?? result.game.path),
                    subtitle: Text(_resultDescription(result, folders)),
                  ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: ElevatedButton(
              key: gameDeleteCloseKey,
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭并复核'),
            ),
          ),
        ]),
      ),
    ),
  );
}

String _resultDescription(GameDeleteResult result, bool folders) {
  if (result.succeeded) {
    if (!folders) return '记录已删除，路径已加入黑名单；文件保留。';
    if (result.game.isCleared) {
      return result.retainedBackupPath == null
          ? '本体已删除，记录保留；没有另行保留的通关备份。'
          : '本体已删除，记录及通关备份保留：${result.retainedBackupPath}';
    }
    return '目录及记录已删除。';
  }
  if (result.failedStage == GameDeleteStage.targetChanged) {
    return '记录路径已变化，未删除任何目录或记录；请重新定位后再操作。';
  }
  if (result.failedStage == GameDeleteStage.unverifiedBackup) {
    return '未删除目录或记录：无法确认通关备份归属，请先核对备份目录。';
  }
  if (result.failedStage == GameDeleteStage.missingFolder) {
    return '未找到可删除的目录，记录已保留。请重新定位，或单独选择删除记录。';
  }
  if (result.failedStage == GameDeleteStage.nestedBackup) {
    return '备份位于待删目录内，已停止删除。请先将备份移到独立位置。';
  }
  if (result.needsRecovery) {
    return result.game.isCleared
        ? '目录已删除，但记录或通关备份信息未更新。请核对通关备份并手工恢复，不要重试删除。'
        : '目录已删除，但记录未删除。请手工恢复并重新入库，不要重试删除。';
  }
  if (result.folderMayBePartiallyDeleted) {
    return '目录删除中断，可能仅部分清理；请人工核对，不要直接重试。';
  }
  if (result.recordMayBeDeleted) {
    return '记录删除结果无法确认，尚未写入黑名单；请核对数据库。';
  }
  if (!folders && result.recordDeleted) {
    return '记录已删除，但黑名单写入失败；文件保留，请检查设置后重试。';
  }
  return result.failedStage == GameDeleteStage.record
      ? '目录未删除，记录删除失败；可在确认状态后重试。'
      : '目录未删除，文件操作失败；可在确认状态后重试。';
}

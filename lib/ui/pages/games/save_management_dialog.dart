import '../../../core/services/app_logger.dart';
// lib/ui/pages/games/save_management_dialog.dart
import 'dart:io';
import 'package:path/path.dart' as path;
import '../../widgets/result_location.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import '../../../core/models/models.dart';
import '../../../core/models/backup_entry.dart';
import '../../../core/providers/providers.dart';
import '../../../core/services/fan2d_service.dart';
import '../../../core/services/webdav_service.dart';
import '../../theme/app_theme.dart';
import 'cloud_backup_dialog.dart';

/// 存档管理对话框
class SaveManagementDialog extends ConsumerStatefulWidget {
  final Game game;

  const SaveManagementDialog({super.key, required this.game});

  @override
  ConsumerState<SaveManagementDialog> createState() =>
      _SaveManagementDialogState();
}

class _SaveManagementDialogState extends ConsumerState<SaveManagementDialog> {
  final _backupScroll = ScrollController();
  String? _locatedBackup;
  int _loadRevision = 0;
  String? _operationTarget;
  String? _operationError;
  bool _operating = false;

  Future<void> _runOperation(
      String target, Future<void> Function() action) async {
    if (_operating || _isDownloading) return;
    setState(() {
      _operating = true;
      _operationTarget = target;
      _operationError = null;
    });
    try {
      await action();
    } catch (error) {
      AppLogger.instance.error('SaveUI', '存档操作失败', error);
      if (mounted) setState(() => _operationError = '操作未完成，请重试');
    } finally {
      if (mounted) setState(() => _operating = false);
    }
  }

  late String? _savePath;
  List<BackupEntry> _backups = [];
  bool _isLoading = false;
  String? _loadError;
  bool _isBatchDeleteMode = false;
  final Set<String> _selectedForDelete = {};
  final Map<String, String> _deleteErrors = {};
  bool _isBatchDeleting = false;
  bool _isEditingPath = false;
  bool _isDownloading = false;
  late TextEditingController _pathEditController;

  @override
  void initState() {
    super.initState();
    _savePath = widget.game.savePath;
    _pathEditController = TextEditingController(text: _savePath ?? '');
    _loadBackups();
    _autoImportSaveFolder();
  }

  @override
  void dispose() {
    _pathEditController.dispose();
    _backupScroll.dispose();
    super.dispose();
  }

  /// 自动导入游戏目录下的"存档"文件夹
  Future<void> _autoImportSaveFolder() async {
    final service = ref.read(backupServiceProvider);
    final result = await service.autoImportSaveFolder(widget.game.path);
    if (result != null && mounted) {
      _loadBackups();
    }
  }

  /// 加载本地备份列表
  Future<void> _loadBackups({String? locate}) async {
    if (!mounted) return;
    final revision = ++_loadRevision;
    setState(() {
      _isLoading = true;
    });
    final service = ref.read(backupServiceProvider);
    try {
      final backups = await service.listBackups(widget.game.path);
      if (!mounted || revision != _loadRevision) return;
      final previous = _backups.map((entry) => entry.filePath).toSet();
      locate ??= previous.isEmpty
          ? null
          : backups
              .where((entry) => !previous.contains(entry.filePath))
              .firstOrNull
              ?.filePath;
      setState(() {
        _backups = backups;
        _loadError = null;
        _locatedBackup = locate;
        _deleteErrors.removeWhere((filePath, _) =>
            !backups.any((entry) => entry.filePath == filePath));
      });
      final index = backups.indexWhere((entry) => entry.filePath == locate);
      if (index >= 0)
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && revision == _loadRevision)
            seekListIndex(_backupScroll, index,
                isCurrent: () => mounted && revision == _loadRevision);
        });
    } catch (error, stackTrace) {
      AppLogger.instance.error('SaveUI', '加载存档失败', error, stackTrace);
      if (mounted && revision == _loadRevision)
        setState(() => _loadError = '存档加载失败，请重试');
    } finally {
      if (mounted && revision == _loadRevision)
        setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingPage,
          vertical: GlassConstants.spacingLarge),
      child: Shortcuts(
        shortcuts: {
          LogicalKeySet(LogicalKeyboardKey.escape):
              const _DismissDialogIntent(),
        },
        child: Actions(
          actions: {
            _DismissDialogIntent: CallbackAction<_DismissDialogIntent>(
              onInvoke: (_) {
                Navigator.of(context).pop();
                return null;
              },
            ),
          },
          child: Focus(
            autofocus: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 950, maxHeight: 700),
              child: Container(
                decoration: BoxDecoration(
                  color: AppTheme.getSurfaceColor(context),
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusXLarge),
                  border: Border.all(color: AppTheme.getBorderColor(context)),
                  boxShadow: [
                    BoxShadow(
                      color: AppTheme.getShadowColor(context).withValues(
                          alpha: Theme.of(context).brightness == Brightness.dark
                              ? 1.5
                              : 3.0),
                      blurRadius: 30,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: Column(
                  children: [
                    _buildHeader(),
                    _buildSavePathSection(),
                    _buildActionButtons(),
                    if (_operating || _operationError != null)
                      Semantics(
                          liveRegion: true,
                          child: Text(
                              _operationError ?? '正在处理：$_operationTarget',
                              style: TextStyle(
                                  color: _operationError == null
                                      ? AppTheme.getTextSecondary(context)
                                      : AppTheme.errorColor))),
                    Divider(height: 1, color: AppTheme.getBorderColor(context)),
                    Expanded(child: _buildBackupList()),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 构建顶部标题栏
  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          GlassConstants.spacingLarge,
          GlassConstants.spacingComfortable,
          GlassConstants.spacingMedium,
          GlassConstants.spacingCompact),
      child: Row(
        children: [
          Icon(Icons.folder_special,
              color: AppTheme.getPrimaryColor(context),
              size: GlassConstants.iconMedium),
          const SizedBox(width: GlassConstants.spacingInline),
          Expanded(
            child: Text(
              '存档管理 - ${widget.game.title ?? "未知游戏"}',
              style: AppTypography.dialogTitle(context),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh, size: GlassConstants.iconControl),
            color: AppTheme.getTextSecondary(context),
            onPressed: _loadBackups,
            tooltip: '刷新',
          ),
          IconButton(
            icon: const Icon(Icons.close, size: GlassConstants.iconControl),
            color: AppTheme.getTextSecondary(context),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  /// 构建存档路径显示区域
  Widget _buildSavePathSection() {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingLarge,
          vertical: GlassConstants.spacingSmall),
      child: Row(
        children: [
          Icon(Icons.folder_open,
              size: GlassConstants.iconSmall,
              color: AppTheme.getTextSecondary(context)),
          const SizedBox(width: GlassConstants.spacingSmall),
          if (_isEditingPath) ...[
            Expanded(
              child: TextField(
                controller: _pathEditController,
                style: const TextStyle(fontSize: GlassConstants.fontBody),
                decoration: const InputDecoration(
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                      horizontal: GlassConstants.spacingSmall,
                      vertical: GlassConstants.spacingSmall),
                  border: OutlineInputBorder(),
                ),
                autofocus: true,
                onSubmitted: (_) => _savePathEdit(),
              ),
            ),
            const SizedBox(width: GlassConstants.spacingSmall),
            OutlinedButton.icon(
              onPressed: _selectSaveFolder,
              icon: const Icon(Icons.folder_open,
                  size: GlassConstants.iconCompact),
              label: const Text('选择'),
              style: AppButtonStyles.outline(
                  color: AppTheme.successColor, compact: true),
            ),
            const SizedBox(width: GlassConstants.spacingTiny),
            ElevatedButton(
              onPressed: _savePathEdit,
              style: AppButtonStyles.compact,
              child: const Text('保存'),
            ),
            const SizedBox(width: GlassConstants.spacingTiny),
            TextButton(
              onPressed: () => setState(() => _isEditingPath = false),
              child: const Text('取消'),
            ),
          ] else ...[
            Expanded(
              child: Text(
                _savePath ?? '未设置存档路径',
                style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: _savePath != null
                      ? AppTheme.getTextSecondary(context)
                      : AppTheme.warningColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: GlassConstants.spacingSmall),
            OutlinedButton.icon(
              onPressed: _selectSaveFolder,
              icon: const Icon(Icons.folder_open,
                  size: GlassConstants.iconCompact),
              label: const Text('选择路径'),
              style: AppButtonStyles.outline(
                  color: AppTheme.successColor, compact: true),
            ),
            const SizedBox(width: GlassConstants.spacingTiny),
            OutlinedButton.icon(
              onPressed: () {
                _pathEditController.text = _savePath ?? '';
                setState(() => _isEditingPath = true);
              },
              icon: const Icon(Icons.edit, size: GlassConstants.iconCompact),
              label: const Text('编辑'),
              style: AppButtonStyles.outline(compact: true),
            ),
          ],
        ],
      ),
    );
  }

  /// 构建操作按钮
  Widget _buildActionButtons() {
    return Padding(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingLarge,
          vertical: GlassConstants.spacingCompact),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: GlassConstants.spacingInline,
        runSpacing: GlassConstants.spacingSmall,
        children: [
          if (!_isBatchDeleteMode) ...[
            _buildActionButton(Icons.folder_open, '打开存档',
                AppTheme.getPrimaryColor(context), _openSaveFolder),
            _buildActionButton(Icons.backup, '打开备份',
                AppTheme.getSecondaryColor(context), _openBackupFolder),
            _buildActionButton(
                Icons.add_circle_outline,
                '导入存档',
                AppTheme.warningColor,
                () => _runOperation('导入存档', _addCustomBackup)),
            _buildActionButton(
                Icons.cloud_download_outlined,
                _isDownloading ? '正在获取存档…' : '下载存档',
                AppTheme.getPrimaryColor(context),
                _downloadFrom2dfan,
                loading: _isDownloading),
            _buildActionButton(Icons.save_alt, '备份存档', AppTheme.successColor,
                () => _runOperation('备份存档', _backupCurrentSave)),
            _buildActionButton(Icons.cloud_outlined, '云端备份',
                AppTheme.getPrimaryColor(context), _showCloudBackups),
            _buildActionButton(
                Icons.delete_sweep_outlined,
                '批量删除',
                AppTheme.errorColor,
                _loadError == null ? _toggleBatchDeleteMode : null),
          ],
          if (_isBatchDeleteMode) ...[
            _buildActionButton(Icons.cancel_outlined, '取消',
                AppTheme.getTextSecondary(context), _toggleBatchDeleteMode),
            _buildActionButton(
                Icons.delete_forever,
                _isBatchDeleting
                    ? '正在删除 ${_selectedForDelete.length} 项'
                    : '删除 ${_selectedForDelete.length} 项',
                AppTheme.errorColor,
                _loadError == null ? _confirmBatchDelete : null),
          ],
        ],
      ),
    );
  }

  /// 构建单个操作按钮
  Widget _buildActionButton(
      IconData icon, String label, Color color, VoidCallback? onPressed,
      {bool loading = false}) {
    return ElevatedButton.icon(
      onPressed: loading || _operating || _isBatchDeleting ? null : onPressed,
      style: AppButtonStyles.tinted(context, color: color, compact: true),
      icon: loading
          ? const SizedBox.square(
              dimension: GlassConstants.iconSmall,
              child: AppProgressIndicator(strokeWidth: 2))
          : Icon(icon, size: GlassConstants.iconSmall),
      label: Text(label),
    );
  }

  /// 构建备份列表
  Widget _buildBackupList() {
    if (_isLoading && _backups.isEmpty) {
      return const AppSkeleton(label: '正在加载存档');
    }

    if (_backups.isEmpty) {
      if (_loadError != null) {
        return AppLoadError(message: _loadError!, onRetry: _loadBackups);
      }
      return Center(
        child: Text('暂无备份',
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontControl)),
      );
    }

    return ListView.builder(
      padding: EdgeInsets.zero,
      controller: _backupScroll,
      itemCount: _backups.length + (_loadError == null ? 0 : 1),
      itemBuilder: (context, index) {
        if (_loadError != null && index == 0) {
          return Padding(
            padding: const EdgeInsets.all(GlassConstants.spacingMedium),
            child: Row(children: [
              Expanded(
                  child: Semantics(
                      liveRegion: true,
                      child: Text(_loadError!,
                          style: AppTypography.supporting(context)))),
              TextButton(
                  style: AppButtonStyles.muted(context),
                  onPressed: _isLoading ? null : _loadBackups,
                  child: const Text('重试')),
            ]),
          );
        }
        if (_loadError != null) index--;
        final backup = _backups[index];
        final row = _buildBackupItem(backup);
        final deleteError = _deleteErrors[backup.filePath];
        final rowWithStatus = deleteError == null
            ? row
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  row,
                  Padding(
                    padding: const EdgeInsets.only(
                        left: GlassConstants.spacingMedium,
                        bottom: GlassConstants.spacingSmall),
                    child: Text(deleteError,
                        key: ValueKey('backup-delete-error-${backup.filePath}'),
                        style: const TextStyle(color: AppTheme.errorColor)),
                  ),
                ],
              );
        return _locatedBackup == backup.filePath
            ? ResultLocation(
                key: ValueKey((_loadRevision, backup.filePath)),
                child: rowWithStatus)
            : rowWithStatus;
      },
    );
  }

  /// 构建单个备份条目
  Widget _buildBackupItem(BackupEntry backup) {
    if (_isBatchDeleteMode) {
      final isSelected = _selectedForDelete.contains(backup.filePath);
      return Container(
        margin: const EdgeInsets.only(bottom: GlassConstants.spacingSmall),
        padding: const EdgeInsets.symmetric(
            horizontal: GlassConstants.spacingMedium,
            vertical: GlassConstants.spacingTiny),
        decoration: BoxDecoration(
          color: AppTheme.getBackgroundColor(context).withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          border: Border.all(
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.5)),
        ),
        child: Row(
          children: [
            Checkbox(
              value: isSelected,
              onChanged: _isBatchDeleting || _loadError != null
                  ? null
                  : (v) {
                      setState(() {
                        if (v == true) {
                          _selectedForDelete.add(backup.filePath);
                        } else {
                          _selectedForDelete.remove(backup.filePath);
                        }
                      });
                    },
            ),
            const SizedBox(width: GlassConstants.spacingSmall),
            Expanded(
              child: Text(backup.name,
                  style: TextStyle(
                      fontSize: GlassConstants.fontControl,
                      color: AppTheme.getDetailTextPrimary(context)),
                  overflow: TextOverflow.ellipsis),
            ),
            Text(backup.sizeFormatted,
                style: TextStyle(
                    fontSize: GlassConstants.fontBody,
                    color: AppTheme.getTextSecondary(context))),
          ],
        ),
      );
    }

    final isImported = backup.source == BackupSource.imported;
    final isPreRestore = backup.source == BackupSource.preRestore;

    // 背景色：还原前备份=黄色，导入备份=蓝色，手动备份=默认
    final bgColor = isPreRestore
        ? AppTheme.warningColor.withValues(alpha: 0.08)
        : isImported
            ? AppTheme.getPrimaryColor(context).withValues(alpha: 0.08)
            : AppTheme.getBackgroundColor(context).withValues(alpha: 0.5);
    final borderColor = isPreRestore
        ? AppTheme.warningColor.withValues(alpha: 0.3)
        : isImported
            ? AppTheme.getPrimaryColor(context).withValues(alpha: 0.3)
            : AppTheme.getBorderColor(context).withValues(alpha: 0.5);
    final accentColor = isPreRestore
        ? AppTheme.warningColor
        : isImported
            ? AppTheme.getPrimaryColor(context)
            : null;

    return Container(
      margin: const EdgeInsets.only(bottom: GlassConstants.spacingSmall),
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingMedium,
          vertical: GlassConstants.spacingCompact),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(
            isImported
                ? Icons.input
                : (isPreRestore ? Icons.history : Icons.save),
            size: GlassConstants.iconAction,
            color: accentColor ?? AppTheme.getTextSecondary(context),
          ),
          const SizedBox(width: GlassConstants.spacingCompact),
          Expanded(
            child: Text(
              _operating && _operationTarget == backup.filePath
                  ? '${backup.name}（处理中）'
                  : backup.name,
              style: TextStyle(
                fontSize: GlassConstants.fontControl,
                color: accentColor ?? AppTheme.getDetailTextPrimary(context),
                fontWeight: (isImported || isPreRestore)
                    ? AppTypography.medium
                    : AppTypography.regular,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          Text(
            backup.sizeFormatted,
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color: AppTheme.getTextSecondary(context)),
          ),
          const SizedBox(width: GlassConstants.spacingMedium),
          AppMiniIconButton(
              icon: Icons.edit,
              tooltip: '编辑名称',
              color: AppTheme.getPrimaryColor(context),
              onTap: _operating || _loadError != null
                  ? null
                  : () => _runOperation(
                      backup.filePath, () => _renameBackup(backup))),
          const SizedBox(width: GlassConstants.spacingTiny),
          AppMiniIconButton(
              icon: Icons.cloud_upload_outlined,
              tooltip: '备份至云端',
              color: AppTheme.getSecondaryColor(context),
              onTap: _operating || _loadError != null
                  ? null
                  : () => _runOperation(
                      backup.filePath, () => _uploadToCloud(backup))),
          const SizedBox(width: GlassConstants.spacingTiny),
          AppMiniIconButton(
              icon: Icons.restore,
              tooltip: '还原到此备份',
              color: AppTheme.successColor,
              onTap: _operating || _loadError != null
                  ? null
                  : () => _runOperation(
                      backup.filePath, () => _restoreBackup(backup))),
          const SizedBox(width: GlassConstants.spacingTiny),
          AppMiniIconButton(
              icon: Icons.delete_outline,
              tooltip: '删除',
              color: AppTheme.errorColor,
              onTap: _operating || _loadError != null
                  ? null
                  : () => _runOperation(
                      backup.filePath, () => _deleteBackup(backup))),
        ],
      ),
    );
  }

  // --- 操作方法 ---

  /// 打开存档文件夹
  Future<void> _openSaveFolder() async {
    if (_savePath == null || _savePath!.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请先设置存档路径',
          icon: Icons.warning_amber,
          iconColor: AppTheme.warningColor);
      return;
    }
    try {
      await Process.run('explorer.exe', [_savePath!]);
    } catch (e, stackTrace) {
      AppLogger.instance.error('SaveUI', '操作失败', e, stackTrace);
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '无法打开存档目录，请检查目录是否存在',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  /// 打开备份文件夹
  Future<void> _openBackupFolder() async {
    final backupDir =
        ref.read(backupServiceProvider).getBackupDir(widget.game.path);
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }
    try {
      await Process.run('explorer.exe', [backupDir.path]);
    } catch (e, stackTrace) {
      AppLogger.instance.error('SaveUI', '操作失败', e, stackTrace);
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '无法打开备份目录，请检查目录是否存在',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  /// 添加自定义备份（支持 zip 文件和文件夹）
  Future<void> _addCustomBackup() async {
    // 先让用户选择导入方式
    final importType = await showGlassDialog<String>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('添加自定义备份', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingMedium),
              Text('请选择要导入的类型：',
                  style: TextStyle(color: AppTheme.getTextSecondary(context))),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, 'cancel'),
                    child: const Text('取消'),
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'zip'),
                    icon: const Icon(Icons.archive,
                        size: GlassConstants.iconSmall),
                    label: const Text('选择 zip 文件'),
                  ),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton.icon(
                    onPressed: () => Navigator.pop(context, 'folder'),
                    icon: const Icon(Icons.folder_open,
                        size: GlassConstants.iconSmall),
                    label: const Text('选择文件夹'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (importType == null || importType == 'cancel') return;

    String? selectedPath;
    if (importType == 'zip') {
      final result = await FilePicker.pickFiles(
        dialogTitle: '选择存档导入',
        allowMultiple: false,
        type: FileType.custom,
        allowedExtensions: ['zip'],
      );
      if (result != null && result.files.single.path != null) {
        selectedPath = result.files.single.path!;
      }
    } else {
      selectedPath = await FilePicker.getDirectoryPath(dialogTitle: '选择存档文件夹');
    }

    if (selectedPath == null) return;

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在导入备份...',
          icon: Icons.hourglass_empty,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    final service = ref.read(backupServiceProvider);
    final entry = await service.importBackup(
      gamePath: widget.game.path,
      sourcePath: selectedPath,
    );

    if (mounted) {
      if (entry != null) {
        AppTheme.showGlassToast(context,
            message: '导入成功',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
        _loadBackups(locate: entry.filePath);
      } else {
        AppTheme.showGlassToast(context,
            message: '导入失败，请检查文件格式',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  /// 备份当前存档
  Future<void> _backupCurrentSave() async {
    if (_savePath == null || _savePath!.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请先设置存档路径',
          icon: Icons.warning_amber,
          iconColor: AppTheme.warningColor);
      return;
    }

    final saveDir = Directory(_savePath!);
    if (!await saveDir.exists()) {
      AppTheme.showGlassToast(context,
          message: '存档目录不存在',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在备份...',
          icon: Icons.hourglass_empty,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    final service = ref.read(backupServiceProvider);
    final entry = await service.createBackup(
      gamePath: widget.game.path,
      savePath: _savePath!,
    );

    if (mounted) {
      if (entry != null) {
        AppTheme.showGlassToast(context,
            message: '备份成功',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
        _loadBackups(locate: entry.filePath);
      } else {
        AppTheme.showGlassToast(context,
            message: '备份失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        _operationError = '备份失败，可重试';
      }
    }
  }

  /// 打开云端备份对话框
  Future<void> _showCloudBackups() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final url = prefs.getString('webdav_url') ?? '';
    final username = prefs.getString('webdav_username') ?? '';
    final password = prefs.getString('webdav_password') ?? '';

    if (url.isEmpty || username.isEmpty || password.isEmpty) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '请先在设置中配置 WebDAV',
            icon: Icons.warning_amber,
            iconColor: AppTheme.warningColor);
      }
      return;
    }

    if (mounted) {
      showAppDialog(
        context: context,
        builder: (ctx) => CloudBackupDialog(
          game: widget.game,
          webdavUrl: url,
          webdavUsername: username,
          webdavPassword: password,
          onBackupDownloaded: _loadBackups,
          onBackupLocated: (filePath) => _loadBackups(locate: filePath),
        ),
      );
    }
  }

  Future<void> _downloadFrom2dfan() async {
    if (_isDownloading) return;
    final gameTitle = widget.game.title ?? '';
    final launcher = widget.game.gameLauncher ?? '';
    if (gameTitle.isEmpty && launcher.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '游戏标题和启动器均为空，无法搜索',
          icon: Icons.warning_amber,
          iconColor: AppTheme.warningColor);
      return;
    }

    setState(() => _isDownloading = true);
    try {
      final fan2dService = ref.read(fan2dServiceProvider);
      AppTheme.showGlassToast(context,
          message: '正在尝试搜索存档',
          icon: Icons.search,
          iconColor: AppTheme.getPrimaryColor(context));
      final results = await fan2dService.searchWithFallback(
        gamePath: widget.game.path,
        gameLauncher: widget.game.gameLauncher,
        gameTitle: gameTitle,
      );

      if (results.isEmpty) {
        if (mounted)
          AppTheme.showGlassToast(context,
              message: '未找到相关存档',
              icon: Icons.search_off,
              iconColor: AppTheme.warningColor);
        return;
      }
      if (!mounted) return;

      final selected = await _showSearchResultsDialog(results);
      if (selected == null) return;
      if (!mounted) return;

      AppTheme.showGlassToast(context,
          message: '正在下载存档...',
          icon: Icons.downloading,
          iconColor: AppTheme.getPrimaryColor(context));
      final result = await fan2dService.downloadAndImport(
        downloadPageUrl: selected.downloadUrl,
        gamePath: widget.game.path,
      );

      // kind 页面：让用户选择具体存档
      if (result.hasSaveFiles) {
        if (!mounted) return;
        final picked = await _showSaveFilesDialog(result.saveFiles);
        if (picked == null) return;
        if (!mounted) return;

        AppTheme.showGlassToast(context,
            message: '正在下载存档...',
            icon: Icons.downloading,
            iconColor: AppTheme.getPrimaryColor(context));
        final entry = await fan2dService.downloadSaveFile(
          saveFileUrl: picked.downloadUrl,
          gamePath: widget.game.path,
        );
        if (mounted) {
          if (entry != null) {
            AppTheme.showGlassToast(context,
                message: '下载成功',
                icon: Icons.check_circle,
                iconColor: AppTheme.successColor);
            _loadBackups();
          } else {
            AppTheme.showGlassToast(context,
                message: '下载失败',
                icon: Icons.error_outline,
                iconColor: AppTheme.errorColor);
          }
        }
        return;
      }

      if (mounted) {
        if (result.hasEntry) {
          AppTheme.showGlassToast(context,
              message: '下载成功',
              icon: Icons.check_circle,
              iconColor: AppTheme.successColor);
          _loadBackups();
        } else {
          AppTheme.showGlassToast(context,
              message: '下载失败，请检查网络或域名设置',
              icon: Icons.error_outline,
              iconColor: AppTheme.errorColor);
        }
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('SaveUI', '操作失败', e, stackTrace);
      if (mounted)
        AppTheme.showGlassToast(context,
            message: '下载未完成，请检查网络后重试',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
    } finally {
      if (mounted) setState(() => _isDownloading = false);
    }
  }

  Future<Fan2dSearchResult?> _showSearchResultsDialog(
      List<Fan2dSearchResult> results) async {
    return showGlassDialog<Fan2dSearchResult>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        height: 500,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.cloud_download_outlined,
                      color: AppTheme.getPrimaryColor(context),
                      size: GlassConstants.iconSection),
                  const SizedBox(width: GlassConstants.spacingInline),
                  Text('选择要下载的存档', style: AppTypography.dialogTitle(context)),
                ],
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text('找到 ${results.length} 个结果，请选择：',
                  style: TextStyle(
                      color: AppTheme.getTextSecondary(context),
                      fontSize: GlassConstants.fontBody)),
              const SizedBox(height: GlassConstants.spacingMedium),
              Expanded(
                child: ListView.builder(
                  itemCount: results.length,
                  itemBuilder: (context, index) {
                    final result = results[index];
                    return Container(
                      margin: const EdgeInsets.only(
                          bottom: GlassConstants.spacingSmall),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius:
                            BorderRadius.circular(GlassConstants.radiusMedium),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                              GlassConstants.radiusMedium),
                          onTap: () => Navigator.pop(context, result),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingMedium,
                                vertical: GlassConstants.spacingCompact),
                            decoration: BoxDecoration(
                              color: AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusMedium),
                              border: Border.all(
                                  color: AppTheme.getBorderColor(context)
                                      .withValues(alpha: 0.5)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.archive_outlined,
                                    size: GlassConstants.iconAction,
                                    color: AppTheme.getPrimaryColor(context)),
                                const SizedBox(
                                    width: GlassConstants.spacingCompact),
                                Expanded(
                                    child: Text(result.title,
                                        style: TextStyle(
                                            fontSize:
                                                GlassConstants.fontControl,
                                            color:
                                                AppTheme.getDetailTextPrimary(
                                                    context)),
                                        overflow: TextOverflow.ellipsis)),
                                Icon(Icons.arrow_forward_ios,
                                    size: GlassConstants.iconCompact,
                                    color: AppTheme.getTextSecondary(context)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: GlassConstants.spacingMedium),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'))
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 显示 kind 页面的具体存档列表，让用户选择
  Future<Fan2dSaveFile?> _showSaveFilesDialog(
      List<Fan2dSaveFile> saveFiles) async {
    return showGlassDialog<Fan2dSaveFile>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        height: 500,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.folder_open,
                      color: AppTheme.getPrimaryColor(context),
                      size: GlassConstants.iconSection),
                  const SizedBox(width: GlassConstants.spacingInline),
                  Text('选择存档', style: AppTypography.dialogTitle(context)),
                ],
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text('找到 ${saveFiles.length} 个存档，请选择：',
                  style: TextStyle(
                      color: AppTheme.getTextSecondary(context),
                      fontSize: GlassConstants.fontBody)),
              const SizedBox(height: GlassConstants.spacingMedium),
              Expanded(
                child: ListView.builder(
                  itemCount: saveFiles.length,
                  itemBuilder: (context, index) {
                    final sf = saveFiles[index];
                    return Container(
                      margin: const EdgeInsets.only(
                          bottom: GlassConstants.spacingSmall),
                      child: Material(
                        color: Colors.transparent,
                        borderRadius:
                            BorderRadius.circular(GlassConstants.radiusMedium),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(
                              GlassConstants.radiusMedium),
                          onTap: () => Navigator.pop(context, sf),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: GlassConstants.spacingMedium,
                                vertical: GlassConstants.spacingCompact),
                            decoration: BoxDecoration(
                              color: AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.5),
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusMedium),
                              border: Border.all(
                                  color: AppTheme.getBorderColor(context)
                                      .withValues(alpha: 0.5)),
                            ),
                            child: Row(
                              children: [
                                Icon(Icons.save_alt,
                                    size: GlassConstants.iconAction,
                                    color: AppTheme.successColor),
                                const SizedBox(
                                    width: GlassConstants.spacingCompact),
                                Expanded(
                                    child: Text(sf.title,
                                        style: TextStyle(
                                            fontSize:
                                                GlassConstants.fontControl,
                                            color:
                                                AppTheme.getDetailTextPrimary(
                                                    context)),
                                        overflow: TextOverflow.ellipsis)),
                                Icon(Icons.arrow_forward_ios,
                                    size: GlassConstants.iconCompact,
                                    color: AppTheme.getTextSecondary(context)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: GlassConstants.spacingMedium),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消'))
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 进入/退出批量删除模式
  void _toggleBatchDeleteMode() {
    if (_isBatchDeleting) return;
    setState(() {
      if (_isBatchDeleteMode) {
        _isBatchDeleteMode = false;
        _selectedForDelete.clear();
        _deleteErrors.clear();
      } else {
        _isBatchDeleteMode = true;
      }
    });
  }

  /// 确认批量删除
  Future<void> _confirmBatchDelete() async {
    if (_operating || _isDownloading || _isBatchDeleting || _loadError != null)
      return;
    setState(() => _isBatchDeleting = true);
    final targets = _selectedForDelete.toSet();
    if (targets.isEmpty) {
      setState(() => _isBatchDeleting = false);
      return;
    }
    final names = _backups
        .where((backup) => targets.contains(backup.filePath))
        .map((backup) => backup.name)
        .toList();

    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('删除 ${names.length} 个备份',
                  style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text('将永久删除以下备份，此操作不可撤销：',
                  style: TextStyle(color: AppTheme.getTextSecondary(context))),
              const SizedBox(height: GlassConstants.spacingSmall),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 240),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      for (final name in names)
                        Padding(
                          padding: const EdgeInsets.only(
                              bottom: GlassConstants.spacingTiny),
                          child: Text('• $name'),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: AppButtonStyles.solid(
                        color: AppTheme.errorColor, compact: true),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (confirmed != true || !mounted || _loadError != null) {
      if (mounted) setState(() => _isBatchDeleting = false);
      return;
    }

    final service = ref.read(backupServiceProvider);
    setState(() {
      for (final path in targets) {
        _deleteErrors.remove(path);
      }
    });
    int successCount = 0;
    int failureCount = 0;
    for (final path in targets) {
      try {
        if (await service.deleteBackup(path)) {
          successCount++;
        } else {
          failureCount++;
          _deleteErrors[path] = '删除失败，请重试；备份文件可能仍存在。';
        }
      } catch (error, stackTrace) {
        failureCount++;
        AppLogger.instance.error('SaveUI', '批量删除备份失败', error, stackTrace);
        _deleteErrors[path] = '删除失败，请重试。';
      }
    }
    if (mounted) {
      setState(() {
        _backups.removeWhere((entry) =>
            targets.contains(entry.filePath) &&
            !_deleteErrors.containsKey(entry.filePath));
        _selectedForDelete
          ..removeWhere((path) => !_deleteErrors.containsKey(path))
          ..retainAll(targets);
        if (_selectedForDelete.isEmpty) _isBatchDeleteMode = false;
        _isBatchDeleting = false;
      });
      AppTheme.showGlassToast(context,
          message: '备份删除完成：成功 $successCount 项，失败 $failureCount 项',
          icon: failureCount == 0 ? Icons.check_circle : Icons.error_outline,
          iconColor:
              failureCount == 0 ? AppTheme.successColor : AppTheme.errorColor);
      _loadBackups();
    }
  }

  /// 保存内联编辑的路径
  Future<void> _savePathEdit() async {
    final newPath = _pathEditController.text.trim();
    final repo = ref.read(gameRepositoryProvider);
    await repo.updateSavePath(
        widget.game.id!, newPath.isEmpty ? null : newPath);
    if (mounted) {
      setState(() {
        _savePath = newPath.isEmpty ? null : newPath;
        _isEditingPath = false;
      });
      AppTheme.showGlassToast(context, message: '存档路径已更新');
    }
  }

  /// 通过文件夹选择器选择存档路径
  Future<void> _selectSaveFolder() async {
    final dirPath = await FilePicker.getDirectoryPath(dialogTitle: '选择存档文件夹');
    if (dirPath == null) return;

    final repo = ref.read(gameRepositoryProvider);
    await repo.updateSavePath(widget.game.id!, dirPath);
    if (mounted) {
      setState(() {
        _savePath = dirPath;
        _isEditingPath = false;
        _pathEditController.text = dirPath;
      });
      AppTheme.showGlassToast(context, message: '存档路径已更新');
    }
  }

  /// 重命名备份
  Future<void> _renameBackup(BackupEntry backup) async {
    final controller = TextEditingController(text: backup.name);

    final newName = await showGlassDialog<String>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('编辑备份名称', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingMedium),
              TextField(
                controller: controller,
                decoration: const InputDecoration(hintText: '输入新名称'),
                autofocus: true,
              ),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消')),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () =>
                        Navigator.pop(context, controller.text.trim()),
                    child: const Text('保存'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    controller.dispose();

    if (newName != null && newName.isNotEmpty && newName != backup.name) {
      final service = ref.read(backupServiceProvider);
      final success = await service.renameBackup(backup.filePath, newName);
      if (mounted) {
        if (success) {
          AppTheme.showGlassToast(context,
              message: '重命名成功',
              icon: Icons.check_circle,
              iconColor: AppTheme.successColor);
          _loadBackups(
              locate: path.join(path.dirname(backup.filePath), '$newName.zip'));
        } else {
          AppTheme.showGlassToast(context,
              message: '重命名失败，可能名称已存在',
              icon: Icons.error_outline,
              iconColor: AppTheme.errorColor);
          _operationError = '重命名失败，可能名称已存在';
        }
      }
    }
  }

  /// 上传备份到云端
  Future<void> _uploadToCloud(BackupEntry backup) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final url = prefs.getString('webdav_url') ?? '';
    final username = prefs.getString('webdav_username') ?? '';
    final password = prefs.getString('webdav_password') ?? '';

    if (url.isEmpty || username.isEmpty || password.isEmpty) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '请先在设置中配置 WebDAV',
            icon: Icons.warning_amber,
            iconColor: AppTheme.warningColor);
      }
      return;
    }

    final gameTitle = widget.game.title ?? 'unknown';
    final service = ref.read(webdavServiceProvider);

    // 检查是否已上传（根据文件名判断，避免重复上传）
    final List<WebDavFile> existingFiles;
    try {
      existingFiles = await service.listGameBackups(
        serverUrl: url,
        username: username,
        password: password,
        gameFolder: gameTitle,
      );
    } catch (_) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '无法确认云端备份，未上传',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        _operationError = '无法确认云端备份是否已有同名文件，未上传';
      }
      return;
    }
    final alreadyUploaded = existingFiles.any((f) => f.name == backup.fileName);

    if (alreadyUploaded) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '该备份已存在于云端',
            icon: Icons.info_outline,
            iconColor: AppTheme.getPrimaryColor(context));
      }
      return;
    }

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在上传...',
          icon: Icons.cloud_upload,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    final success = await service.uploadGameBackup(
      serverUrl: url,
      username: username,
      password: password,
      gameFolder: gameTitle,
      localFilePath: backup.filePath,
    );

    if (mounted) {
      if (success) {
        AppTheme.showGlassToast(context,
            message: '上传成功',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
      } else {
        AppTheme.showGlassToast(context,
            message: '上传失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        _operationError = '上传失败，可重试';
      }
    }
  }

  /// 还原到指定备份
  Future<void> _restoreBackup(BackupEntry backup) async {
    if (_savePath == null || _savePath!.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请先设置存档路径',
          icon: Icons.warning_amber,
          iconColor: AppTheme.warningColor);
      return;
    }

    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('确认还原', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text(
                '将还原备份 "${backup.name}" 到存档目录。\n\n当前存档会先自动备份为"还原前备份"。\n\n目标路径: $_savePath',
                style: TextStyle(color: AppTheme.getTextSecondary(context)),
              ),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: AppButtonStyles.solid(
                        color: AppTheme.warningColor, compact: true),
                    child: const Text('确认还原'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true) return;

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在还原...',
          icon: Icons.hourglass_empty,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    final service = ref.read(backupServiceProvider);
    bool success;

    // 根据备份来源选择不同的还原策略
    if (backup.source == BackupSource.imported) {
      success = await service.restoreCustomBackup(
        gamePath: widget.game.path,
        backupFilePath: backup.filePath,
        savePath: _savePath!,
      );
    } else {
      success = await service.restoreBackup(
        gamePath: widget.game.path,
        backupFilePath: backup.filePath,
        savePath: _savePath!,
      );
    }

    if (mounted) {
      if (success) {
        AppTheme.showGlassToast(context,
            message: '还原成功',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
        _loadBackups(locate: backup.filePath);
      } else {
        AppTheme.showGlassToast(context,
            message: '还原失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        _operationError = '还原未完成，请先核对存档目录和还原前备份';
      }
    }
  }

  /// 删除单个备份
  Future<void> _deleteBackup(BackupEntry backup) async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: SizedBox(
        width: GlassConstants.dialogWidth,
        child: Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('删除备份', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text('确定要删除备份 "${backup.name}" 吗？\n此操作不可撤销。',
                  style: TextStyle(color: AppTheme.getTextSecondary(context))),
              const SizedBox(height: GlassConstants.spacingComfortable),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      child: const Text('取消')),
                  const SizedBox(width: GlassConstants.spacingSmall),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: AppButtonStyles.solid(
                        color: AppTheme.errorColor, compact: true),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed == true && mounted) {
      final service = ref.read(backupServiceProvider);
      final next = _backups
          .where((entry) => entry.filePath != backup.filePath)
          .firstOrNull
          ?.filePath;
      try {
        final success = await service.deleteBackup(backup.filePath);
        if (!mounted) return;
        setState(() {
          if (success) {
            _backups.removeWhere((entry) => entry.filePath == backup.filePath);
            _locatedBackup = next;
            _deleteErrors.remove(backup.filePath);
          } else {
            _deleteErrors[backup.filePath] = '删除失败，请重试；备份文件可能仍存在。';
          }
        });
        AppTheme.showGlassToast(context,
            message: success ? '已删除' : '删除失败，可重试',
            icon: success ? Icons.check_circle : Icons.error_outline,
            iconColor: success ? AppTheme.successColor : AppTheme.errorColor);
        if (success) _loadBackups(locate: next);
      } catch (error, stackTrace) {
        if (!mounted) return;
        AppLogger.instance.error('SaveUI', '删除备份失败', error, stackTrace);
        setState(() => _deleteErrors[backup.filePath] = '删除失败，请重试。');
      }
    }
  }
}

class _DismissDialogIntent extends Intent {
  const _DismissDialogIntent();
}

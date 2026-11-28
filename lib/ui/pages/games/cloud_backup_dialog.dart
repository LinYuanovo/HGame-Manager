// lib/ui/pages/games/cloud_backup_dialog.dart
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../../core/models/models.dart';
import '../../../core/providers/providers.dart';
import '../../../core/services/app_logger.dart';
import '../../../core/services/webdav_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/restore_confirmation_dialog.dart';

/// 云端备份列表对话框
class CloudBackupDialog extends ConsumerStatefulWidget {
  final Game game;
  final String webdavUrl;
  final String webdavUsername;
  final String webdavPassword;
  final VoidCallback onBackupDownloaded;
  final ValueChanged<String>? onBackupLocated;

  const CloudBackupDialog({
    super.key,
    required this.game,
    required this.webdavUrl,
    required this.webdavUsername,
    required this.webdavPassword,
    required this.onBackupDownloaded,
    this.onBackupLocated,
  });

  @override
  ConsumerState<CloudBackupDialog> createState() => _CloudBackupDialogState();
}

class _CloudBackupDialogState extends ConsumerState<CloudBackupDialog> {
  List<WebDavFile> _files = [];
  bool _isLoading = true;
  bool _isOperating = false;
  final _fileStatus = <String, String>{};
  String? _loadError;
  String? _matchedFolder;
  late String _listIdentity;
  String? _successfulIdentity;
  int _loadRevision = 0;

  Future<void> _runOperation(
      WebDavFile file, Future<void> Function() operation) async {
    if (_isOperating || _isLoading) return;
    setState(() {
      _isOperating = true;
      _fileStatus[file.name] = '处理中';
    });
    try {
      await operation();
    } catch (error, stackTrace) {
      AppLogger.instance.error('CloudBackup', '云端备份操作失败', error, stackTrace);
      if (mounted) {
        setState(() => _fileStatus[file.name] = '操作未完成，可重试');
        AppTheme.showGlassToast(context,
            message: '云端备份操作未完成，请重试',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      if (mounted)
        setState(() {
          _isOperating = false;
          if (_fileStatus[file.name] == '处理中') _fileStatus.remove(file.name);
        });
    }
  }

  @override
  void initState() {
    super.initState();
    _listIdentity = _identity;
    _loadCloudBackups();
  }

  String get _identity =>
      '${widget.webdavUrl}\n${widget.webdavUsername}\n${widget.webdavPassword}\n${widget.game.id}\n${widget.game.path}';

  @override
  void didUpdateWidget(covariant CloudBackupDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_identity == _listIdentity) return;
    _listIdentity = _identity;
    _loadRevision++;
    _files = [];
    _matchedFolder = null;
    _loadError = null;
    _loadCloudBackups();
  }

  /// 加载云端备份列表（含模糊匹配）
  Future<void> _loadCloudBackups() async {
    final revision = ++_loadRevision;
    final identity = _identity;
    final serverUrl = widget.webdavUrl;
    final username = widget.webdavUsername;
    final password = widget.webdavPassword;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final service = ref.read(webdavServiceProvider);
      final gameTitle = widget.game.title ?? '';

      // 列出所有游戏文件夹并进行模糊匹配
      final folders = await service.listGameFolders(
        serverUrl: serverUrl,
        username: username,
        password: password,
      );
      if (!mounted || revision != _loadRevision || identity != _identity) {
        return;
      }

      // 双向近似匹配：先尝试模糊匹配，回退到精确清理后的名称
      final matchedFolder =
          WebdavService.fuzzyMatchGameFolder(gameTitle, folders) ??
              WebdavService.sanitizeGameTitle(gameTitle);
      final files = await service.listGameBackups(
        serverUrl: serverUrl,
        username: username,
        password: password,
        gameFolder: matchedFolder,
      );

      if (mounted && revision == _loadRevision && identity == _identity) {
        setState(() {
          _files = files;
          _matchedFolder = matchedFolder;
          _isLoading = false;
          _successfulIdentity = identity;
        });
      }
    } catch (error) {
      if (mounted && revision == _loadRevision && identity == _identity)
        setState(() {
          _isLoading = false;
          if (_successfulIdentity != identity) {
            _files = [];
            _matchedFolder = null;
          }
          _loadError =
              error is WebDavListException ? error.message : '读取云端备份失败，请重试';
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: {
        LogicalKeySet(LogicalKeyboardKey.escape): const _DismissDialogIntent(),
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
          child: Dialog(
            backgroundColor: Colors.transparent,
            elevation: 0,
            child: GlassContainer(
              borderRadius: GlassConstants.radiusLarge,
              blur: GlassConstants.blurLarge,
              color: AppTheme.getSurfaceColor(context),
              border: Border.all(color: AppTheme.getBorderColor(context)),
              padding: const EdgeInsets.all(GlassConstants.spacingLarge),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      if (_isOperating)
                        SizedBox(
                          width: GlassConstants.iconSection,
                          height: GlassConstants.iconSection,
                          child: AppProgressIndicator(
                              strokeWidth: 2,
                              color: AppTheme.getPrimaryColor(context)),
                        )
                      else
                        Icon(Icons.cloud_queue,
                            color: AppTheme.getPrimaryColor(context),
                            size: GlassConstants.iconSection),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      Expanded(
                        child: Text(
                          _isOperating
                              ? '正在处理云端备份…'
                              : '云端备份 - ${widget.game.title ?? "未知游戏"}',
                          style: AppTypography.dialogTitle(context),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.refresh,
                            size: GlassConstants.iconControl),
                        color: AppTheme.getTextSecondary(context),
                        onPressed: _isLoading || _isOperating
                            ? null
                            : _loadCloudBackups,
                        tooltip: '刷新',
                      ),
                      IconButton(
                        icon: const Icon(Icons.close,
                            size: GlassConstants.iconControl),
                        color: AppTheme.getTextSecondary(context),
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  const SizedBox(height: GlassConstants.spacingMedium),
                  SizedBox(
                    width: 700,
                    height: 360,
                    child: _isLoading && _files.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(
                                vertical: GlassConstants.spacingXLarge),
                            child: AppSkeleton(label: '正在加载云端备份', height: 220),
                          )
                        : _loadError != null && _files.isEmpty
                            ? AppLoadError(
                                message: _loadError!,
                                onRetry: _loadCloudBackups)
                            : _files.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: GlassConstants.spacingXLarge),
                                    child: Center(
                                      child: Text(
                                        _matchedFolder == null
                                            ? '未找到匹配的云端备份文件夹'
                                            : '暂无云端备份',
                                        style: TextStyle(
                                            color: AppTheme.getTextSecondary(
                                                context)),
                                      ),
                                    ),
                                  )
                                : Column(children: [
                                    if (_loadError != null)
                                      Row(children: [
                                        Expanded(
                                            child: Text(
                                                '$_loadError，以下为上次成功列表，请重试后再操作。',
                                                key: const ValueKey(
                                                    'cloud-backup-stale'))),
                                        TextButton(
                                            onPressed: _isLoading
                                                ? null
                                                : _loadCloudBackups,
                                            child: const Text('重试'))
                                      ]),
                                    Expanded(
                                        child: SingleChildScrollView(
                                            child: DataTable(
                                      columnSpacing: 32,
                                      horizontalMargin: 12,
                                      headingTextStyle: TextStyle(
                                        color: AppTheme.getDetailTextPrimary(
                                            context),
                                        fontWeight: AppTypography.semibold,
                                        fontSize: GlassConstants.fontBody,
                                      ),
                                      dataTextStyle: TextStyle(
                                          color: AppTheme.getDetailTextPrimary(
                                              context),
                                          fontSize: GlassConstants.fontBody),
                                      columns: const [
                                        DataColumn(label: Text('名称')),
                                        DataColumn(
                                            label: Text('大小'), numeric: true),
                                        DataColumn(
                                            label: Text('操作'), numeric: true),
                                      ],
                                      rows: _files
                                          .where((f) => f.sizeBytes > 0)
                                          .map((f) {
                                        return DataRow(
                                            key: ValueKey(f.name),
                                            cells: [
                                              DataCell(
                                                ConstrainedBox(
                                                  constraints:
                                                      const BoxConstraints(
                                                          maxWidth: 350),
                                                  child: Text(
                                                    _fileStatus[f.name] == null
                                                        ? f.name
                                                        : '${f.name} · ${_fileStatus[f.name]}',
                                                    softWrap: true,
                                                    maxLines: 2,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ),
                                              DataCell(Text(f.sizeFormatted)),
                                              DataCell(
                                                Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    AppMiniIconButton(
                                                      icon: Icons.download,
                                                      tooltip: '下载此备份',
                                                      color: AppTheme
                                                          .getPrimaryColor(
                                                              context),
                                                      onTap: _isOperating ||
                                                              _loadError != null
                                                          ? null
                                                          : () => _runOperation(
                                                              f,
                                                              () =>
                                                                  _downloadBackup(
                                                                      f)),
                                                    ),
                                                    const SizedBox(
                                                        width: GlassConstants
                                                            .spacingTiny),
                                                    AppMiniIconButton(
                                                      icon: Icons.restore,
                                                      tooltip: '恢复到此备份',
                                                      color:
                                                          AppTheme.successColor,
                                                      onTap: _isOperating ||
                                                              _loadError != null
                                                          ? null
                                                          : () => _runOperation(
                                                              f,
                                                              () =>
                                                                  _restoreFromCloud(
                                                                      f)),
                                                    ),
                                                    const SizedBox(
                                                        width: GlassConstants
                                                            .spacingTiny),
                                                    AppMiniIconButton(
                                                      icon:
                                                          Icons.delete_outline,
                                                      tooltip: '删除',
                                                      color:
                                                          AppTheme.errorColor,
                                                      onTap: _isOperating ||
                                                              _loadError != null
                                                          ? null
                                                          : () => _runOperation(
                                                              f,
                                                              () =>
                                                                  _deleteCloudBackup(
                                                                      f)),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ]);
                                      }).toList(),
                                    ))),
                                  ]),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 下载云端备份到本地
  Future<void> _downloadBackup(WebDavFile file) async {
    final backupService = ref.read(backupServiceProvider);
    final service = ref.read(webdavServiceProvider);
    final backupDir = backupService.getBackupDir(widget.game.path);
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final localPath = p.join(backupDir.path, file.name);

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在下载...',
          icon: Icons.cloud_download,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    final success = await service.downloadGameBackup(
      serverUrl: widget.webdavUrl,
      username: widget.webdavUsername,
      password: widget.webdavPassword,
      gameFolder: _matchedFolder!,
      remoteFileName: file.name,
      localPath: localPath,
    );

    if (mounted) {
      if (success) {
        AppTheme.showGlassToast(context,
            message: '下载成功',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
        setState(() => _fileStatus[file.name] = '下载完成');
        if (widget.onBackupLocated != null) {
          widget.onBackupLocated!(localPath);
        } else {
          widget.onBackupDownloaded();
        }
      } else {
        AppTheme.showGlassToast(context,
            message: '下载失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        setState(() => _fileStatus[file.name] = '下载失败，可重试');
      }
    }
  }

  /// 从云端下载并恢复备份
  Future<void> _restoreFromCloud(WebDavFile file) async {
    final savePath = widget.game.savePath;
    if (savePath == null || savePath.isEmpty) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '请先设置存档路径',
            icon: Icons.warning_amber,
            iconColor: AppTheme.warningColor);
      }
      return;
    }

    final confirmed = await showRestoreConfirmationDialog(
      context: context,
      message: '将使用「${file.name}」还原「${widget.game.title ?? "当前游戏"}」的存档。',
      savePath: savePath,
    );
    if (confirmed != true || !mounted) return;

    // 先下载到本地，再还原
    final backupService = ref.read(backupServiceProvider);
    final service = ref.read(webdavServiceProvider);
    final backupDir = backupService.getBackupDir(widget.game.path);
    if (!await backupDir.exists()) {
      await backupDir.create(recursive: true);
    }

    final localPath = p.join(backupDir.path, file.name);

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '正在下载并恢复...',
          icon: Icons.hourglass_empty,
          iconColor: AppTheme.getPrimaryColor(context));
    }

    final success = await service.downloadGameBackup(
      serverUrl: widget.webdavUrl,
      username: widget.webdavUsername,
      password: widget.webdavPassword,
      gameFolder: _matchedFolder!,
      remoteFileName: file.name,
      localPath: localPath,
    );

    if (!success) {
      if (mounted) {
        setState(() => _fileStatus[file.name] = '下载失败，可重试');
        AppTheme.showGlassToast(context,
            message: '下载失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
      return;
    }

    if (!mounted) return;
    try {
      final restored = await backupService.restoreBackup(
        gamePath: widget.game.path,
        backupFilePath: localPath,
        savePath: savePath,
      );

      if (!mounted) return;
      if (restored) {
        setState(() => _fileStatus[file.name] = '还原完成');
        AppTheme.showGlassToast(context,
            message: '恢复成功',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
      } else {
        AppTheme.showGlassToast(context,
            message: '恢复失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        setState(() => _fileStatus[file.name] = '还原未完成，请先核对存档目录和还原前备份');
      }
    } finally {
      if (mounted) {
        final onBackupLocated = widget.onBackupLocated;
        if (onBackupLocated != null) {
          onBackupLocated(localPath);
        } else {
          widget.onBackupDownloaded();
        }
      }
    }
  }

  /// 删除云端备份（含确认弹窗，删除后刷新列表）
  Future<void> _deleteCloudBackup(WebDavFile file) async {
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
              Text('删除云端备份', style: AppTypography.dialogTitle(context)),
              const SizedBox(height: GlassConstants.spacingCompact),
              Text('确定要删除云端备份 "${file.name}" 吗？',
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
                    style: AppButtonStyles.solid(color: AppTheme.errorColor),
                    child: const Text('删除'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );

    if (confirmed != true || !mounted) return;

    final service = ref.read(webdavServiceProvider);
    final success = await service.deleteGameBackup(
      serverUrl: widget.webdavUrl,
      username: widget.webdavUsername,
      password: widget.webdavPassword,
      gameFolder: _matchedFolder!,
      remoteFileName: file.name,
    );

    if (mounted) {
      if (success) {
        AppTheme.showGlassToast(context,
            message: '已删除',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
        await _loadCloudBackups(); // 删除后刷新列表
      } else {
        AppTheme.showGlassToast(context,
            message: '删除失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
        setState(() => _fileStatus[file.name] = '删除失败，可重试');
      }
    }
  }
}

class _DismissDialogIntent extends Intent {
  const _DismissDialogIntent();
}

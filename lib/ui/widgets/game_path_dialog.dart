import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

import '../theme/app_theme.dart';

Future<String?> showGamePathDialog(BuildContext context,
        {required String currentPath, required bool relocate}) =>
    showGlassDialog<String>(
        context: context,
        child: _GamePathDialog(currentPath: currentPath, relocate: relocate));

class _GamePathDialog extends StatefulWidget {
  final String currentPath;
  final bool relocate;
  const _GamePathDialog({required this.currentPath, required this.relocate});

  @override
  State<_GamePathDialog> createState() => _GamePathDialogState();
}

class _GamePathDialogState extends State<_GamePathDialog> {
  final _destination = TextEditingController();
  String? _error;
  bool _picking = false;

  @override
  void dispose() {
    _destination.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() => _picking = true);
    try {
      final selected = await FilePicker.getDirectoryPath(
          dialogTitle: widget.relocate ? '选择游戏现在所在的文件夹' : '选择接收游戏的父文件夹');
      if (selected == null || !mounted) return;
      _destination.text = widget.relocate
          ? selected
          : path.join(selected, path.basename(widget.currentPath));
      setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = '选择文件夹失败：$error');
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  void _confirm() {
    final destination = _destination.text.trim();
    if (destination.isEmpty || !path.isAbsolute(destination)) {
      setState(() => _error = '请填写或选择完整的游戏文件夹路径');
      return;
    }
    if (path.windows.equals(destination, widget.currentPath)) {
      setState(() => _error = '请选择新的游戏路径');
      return;
    }
    Navigator.of(context).pop(path.normalize(destination));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_picking,
        child: SizedBox(
          width: GlassConstants.dialogWidth,
          child: Padding(
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: SingleChildScrollView(
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(widget.relocate ? '重新定位游戏文件夹' : '移动游戏文件夹',
                    style: AppTypography.dialogTitle(context)),
                const SizedBox(height: GlassConstants.spacingMedium),
                Text('当前记录：${widget.currentPath}',
                    style: AppTypography.supporting(context)),
                const SizedBox(height: GlassConstants.spacingMedium),
                TextField(
                  key: const ValueKey('game-path-destination'),
                  controller: _destination,
                  enabled: !_picking,
                  style: AppTypography.control(context),
                  contextMenuBuilder: buildAppEditableTextContextMenu,
                  decoration: InputDecoration(
                      labelText: '新的游戏文件夹路径',
                      labelStyle: AppTypography.control(context)
                          .copyWith(color: AppTheme.getTextSecondary(context)),
                      errorStyle: AppTypography.supporting(context)
                          .copyWith(color: AppTheme.errorColor),
                      errorText: _error,
                      suffixIcon: IconButton(
                          tooltip: '选择文件夹',
                          onPressed: _picking ? null : _pick,
                          icon: const Icon(Icons.folder_open_outlined,
                              size: GlassConstants.iconControl))),
                  onChanged: (_) {
                    if (_error != null) setState(() => _error = null);
                  },
                ),
                const SizedBox(height: GlassConstants.spacingMedium),
                Text(
                    widget.relocate
                        ? '关联已改名或移动的现有目录，保留这条游戏记录的收藏、评分和游玩数据。'
                        : '将当前游戏文件夹移动到新路径，并同步图片、启动器等引用。',
                    style: AppTypography.supporting(context)),
                const SizedBox(height: GlassConstants.spacingLarge),
                Wrap(
                    alignment: WrapAlignment.end,
                    spacing: GlassConstants.spacingSmall,
                    children: [
                      OutlinedButton(
                          style: AppButtonStyles.outline(
                              color: AppTheme.getTextSecondary(context)),
                          onPressed: _picking
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: const Text('取消')),
                      ElevatedButton(
                          onPressed: _picking ? null : _confirm,
                          child: Text(widget.relocate ? '确认关联' : '确认移动')),
                    ]),
              ],
            )),
          ),
        ),
      );
}

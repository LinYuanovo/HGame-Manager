import '../../../core/services/app_logger.dart';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:file_picker/file_picker.dart';
import '../../../core/models/tool.dart';
import '../../../core/providers/providers.dart';
import '../../theme/app_theme.dart';
import '../../widgets/result_location.dart';

class ToolsPage extends ConsumerStatefulWidget {
  const ToolsPage({super.key});

  @override
  ConsumerState<ToolsPage> createState() => _ToolsPageState();
}

class _ToolsPageState extends ConsumerState<ToolsPage> {
  final _scroll = ScrollController();
  int? _located;
  String? _launchError;
  int _revision = 0;
  final _launching = <Object>{};

  void _locate(int? id, {String? error}) {
    if (!mounted || id == null) return;
    setState(() {
      _located = id;
      _launchError = error;
      _revision++;
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final toolsAsync = ref.watch(allToolsProvider);

    return Padding(
      padding: const EdgeInsets.all(GlassConstants.spacingLarge),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildHeader(),
          const SizedBox(height: GlassConstants.spacingLarge),
          Expanded(
            child: toolsAsync.when(
              data: (tools) {
                if (tools.isEmpty) {
                  return _buildEmptyState();
                }
                return _buildToolGrid(tools);
              },
              loading: () => const AppSkeleton(
                  layout: SkeletonLayout.tools, label: '正在加载工具'),
              error: (error, _) => AppLoadError(
                  message: '工具列表加载失败，请重试。',
                  onRetry: () => ref.invalidate(allToolsProvider)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      children: [
        Icon(Icons.build,
            color: AppTheme.getPrimaryColor(context),
            size: GlassConstants.iconHeading),
        const SizedBox(width: GlassConstants.spacingCompact),
        Text(
          '工具',
          style: TextStyle(
            fontSize: GlassConstants.fontDisplay,
            fontWeight: AppTypography.bold,
            color: AppTheme.getTextPrimary(context),
          ),
        ),
        const Spacer(),
        ElevatedButton.icon(
          onPressed: _importTool,
          icon: const Icon(Icons.add, size: GlassConstants.iconAction),
          label: const Text('导入工具'),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.build_circle_outlined,
              size: GlassConstants.iconEmptyState,
              color: AppTheme.getTextPrimary(context).withValues(alpha: 0.2)),
          const SizedBox(height: GlassConstants.spacingMedium),
          Text(
            '还没有工具',
            style: TextStyle(
                fontSize: GlassConstants.fontTitle,
                color: AppTheme.getTextPrimary(context).withValues(alpha: 0.5)),
          ),
          const SizedBox(height: GlassConstants.spacingSmall),
          Text(
            '点击右上角"导入工具"添加文件',
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.5)),
          ),
        ],
      ),
    );
  }

  Widget _buildToolGrid(List<Tool> tools) {
    final target = tools.indexWhere((tool) => tool.id == _located);
    if (target >= 0 && _seekRevision != _revision) {
      _seekRevision = _revision;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) seekListIndex(_scroll, target);
      });
    }
    return GridView.builder(
      controller: _scroll,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 160,
        mainAxisSpacing: 16,
        crossAxisSpacing: 16,
        childAspectRatio: 0.85,
      ),
      itemCount: tools.length,
      itemBuilder: (context, index) {
        final tool = tools[index];
        final card = _buildToolCard(tool);
        return StaggeredItem(
            key: ValueKey(tool.id ?? tool.path),
            index: index,
            child: index == target
                ? ResultLocation(
                    key: ValueKey(_revision),
                    child: _launchError == null
                        ? card
                        : Column(children: [
                            Expanded(child: card),
                            Text(_launchError!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style:
                                    const TextStyle(color: AppTheme.errorColor))
                          ]))
                : card);
      },
    );
  }

  int _seekRevision = -1;

  Widget _buildToolCard(Tool tool) {
    final fileName = tool.path.split(RegExp(r'[/\\]')).last;
    final ext = fileName.contains('.')
        ? '.${fileName.split('.').last.toLowerCase()}'
        : '';
    final iconData = _getFileIcon(ext);
    final iconColor = _getFileIconColor(ext);

    return GestureDetector(
      onDoubleTap: () => _launchTool(tool),
      onSecondaryTapUp: (details) =>
          _showContextMenu(details.globalPosition, tool),
      child: Container(
        decoration: BoxDecoration(
          color: AppTheme.getSurfaceColor(context),
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          border: Border.all(
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.3)),
          boxShadow: [
            BoxShadow(
              color: AppTheme.getShadowColor(context),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          child: AppActionSurface(
            borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
            onDoubleTap: () => _launchTool(tool),
            onSecondaryTapUp: (details) =>
                _showContextMenu(details.globalPosition, tool),
            child: Padding(
              padding: const EdgeInsets.all(GlassConstants.spacingCompact),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Expanded(
                    child: Center(
                      child: Icon(iconData,
                          size: GlassConstants.iconBrand, color: iconColor),
                    ),
                  ),
                  const SizedBox(height: GlassConstants.spacingSmall),
                  Text(
                    tool.name,
                    style: TextStyle(
                      fontSize: GlassConstants.fontSmall,
                      color: AppTheme.getTextPrimary(context),
                      fontWeight: AppTypography.medium,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _importTool() async {
    final result = await FilePicker.pickFiles(
      dialogTitle: '选择工具文件',
      type: FileType.any,
    );
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    if (file.path == null) return;

    final existingTool =
        await ref.read(toolRepositoryProvider).getToolByPath(file.path!);
    if (existingTool != null) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '该工具已存在',
            icon: Icons.warning_amber,
            iconColor: AppTheme.warningColor);
      }
      return;
    }

    final tool = Tool(name: file.name, path: file.path!);
    final id = await ref.read(toolRepositoryProvider).insertTool(tool);
    if (!mounted) return;
    _locate(id);
    ref.invalidate(allToolsProvider);
  }

  Future<void> _launchTool(Tool tool) async {
    final identity = tool.id ?? tool.path;
    if (!_launching.add(identity)) return;
    try {
      await Process.run(tool.path, [],
          workingDirectory: Directory(tool.path).parent.path);
    } catch (e, stackTrace) {
      AppLogger.instance.error('Tools', '操作失败', e, stackTrace);
      if (mounted) {
        _locate(tool.id, error: '启动失败：$e');
      }
    } finally {
      _launching.remove(identity);
    }
  }

  void _showContextMenu(Offset position, Tool tool) {
    showMenu(
      context: context,
      popUpAnimationStyle: AppMotion.overlayStyle(context),
      position: RelativeRect.fromLTRB(
          position.dx, position.dy, position.dx + 1, position.dy + 1),
      items: [
        PopupMenuItem(
          child: const Row(
            children: [
              Icon(Icons.play_arrow, size: GlassConstants.iconAction),
              SizedBox(width: GlassConstants.spacingSmall),
              Text('启动该工具'),
            ],
          ),
          onTap: () => _launchTool(tool),
        ),
        PopupMenuItem(
          child: const Row(
            children: [
              Icon(Icons.edit, size: GlassConstants.iconAction),
              SizedBox(width: GlassConstants.spacingSmall),
              Text('编辑工具名'),
            ],
          ),
          onTap: () => _editToolName(tool),
        ),
        PopupMenuItem(
          child: const Row(
            children: [
              Icon(Icons.folder_open, size: GlassConstants.iconAction),
              SizedBox(width: GlassConstants.spacingSmall),
              Text('修改工具路径'),
            ],
          ),
          onTap: () => _changeToolPath(tool),
        ),
        PopupMenuItem(
          child: const Row(
            children: [
              Icon(Icons.delete_outline,
                  size: GlassConstants.iconAction, color: AppTheme.errorColor),
              SizedBox(width: GlassConstants.spacingSmall),
              Text('删除', style: TextStyle(color: AppTheme.errorColor)),
            ],
          ),
          onTap: () => _deleteTool(tool),
        ),
      ],
    );
  }

  Future<void> _editToolName(Tool tool) async {
    final newName = await showGlassDialog<String>(
      context: context,
      child: StatefulBuilder(
        builder: (context, setDialogState) {
          final controller = TextEditingController(text: tool.name);
          return SizedBox(
            width: GlassConstants.dialogWidth,
            child: Padding(
              padding: const EdgeInsets.all(GlassConstants.spacingLarge),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('编辑工具名', style: AppTypography.dialogTitle(context)),
                  const SizedBox(height: GlassConstants.spacingMedium),
                  TextField(
                    controller: controller,
                    decoration: const InputDecoration(hintText: '输入工具名称'),
                    autofocus: true,
                  ),
                  const SizedBox(height: GlassConstants.spacingComfortable),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () {
                          controller.dispose();
                          Navigator.pop(context);
                        },
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      ElevatedButton(
                        onPressed: () {
                          final result = controller.text.trim();
                          controller.dispose();
                          Navigator.pop(context, result);
                        },
                        child: const Text('保存'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );

    if (newName != null && newName.isNotEmpty && newName != tool.name) {
      await ref
          .read(toolRepositoryProvider)
          .updateTool(tool.copyWith(name: newName));
      if (!mounted) return;
      _locate(tool.id);
      ref.invalidate(allToolsProvider);
    }
  }

  Future<void> _changeToolPath(Tool tool) async {
    final result = await FilePicker.pickFiles(
      dialogTitle: '选择新的工具文件',
      type: FileType.any,
    );
    if (result == null ||
        result.files.isEmpty ||
        result.files.first.path == null) return;

    final newPath = result.files.first.path!;
    final newName = result.files.first.name;
    await ref
        .read(toolRepositoryProvider)
        .updateTool(tool.copyWith(path: newPath, name: newName));
    if (!mounted) return;
    _locate(tool.id);
    ref.invalidate(allToolsProvider);
  }

  Future<void> _deleteTool(Tool tool) async {
    await ref.read(toolRepositoryProvider).deleteTool(tool.id!);
    ref.invalidate(allToolsProvider);
    if (mounted) {
      AppTheme.showGlassToast(context, message: '已删除工具: ${tool.name}');
    }
  }

  IconData _getFileIcon(String ext) {
    switch (ext) {
      case '.exe':
        return Icons.apps;
      case '.bat':
      case '.cmd':
      case '.ps1':
        return Icons.terminal;
      case '.lnk':
        return Icons.link;
      case '.txt':
      case '.log':
        return Icons.description;
      case '.pdf':
        return Icons.picture_as_pdf;
      case '.doc':
      case '.docx':
        return Icons.article;
      case '.xls':
      case '.xlsx':
        return Icons.table_chart;
      case '.zip':
      case '.rar':
      case '.7z':
      case '.tar':
      case '.gz':
        return Icons.archive;
      case '.jpg':
      case '.jpeg':
      case '.png':
      case '.gif':
      case '.bmp':
      case '.webp':
        return Icons.image;
      case '.mp3':
      case '.wav':
      case '.flac':
      case '.aac':
        return Icons.music_note;
      case '.mp4':
      case '.avi':
      case '.mkv':
      case '.mov':
        return Icons.movie;
      case '.html':
      case '.htm':
        return Icons.language;
      case '.json':
      case '.xml':
      case '.yaml':
      case '.yml':
        return Icons.data_object;
      case '.dll':
      case '.sys':
        return Icons.settings;
      default:
        return Icons.insert_drive_file;
    }
  }

  Color _getFileIconColor(String ext) {
    switch (ext) {
      case '.exe':
        return AppTheme.toolGreen;
      case '.bat':
      case '.cmd':
      case '.ps1':
        return AppTheme.toolBlue;
      case '.lnk':
        return AppTheme.toolPurple;
      case '.txt':
      case '.log':
        return AppTheme.toolGrey;
      case '.pdf':
        return AppTheme.toolRed;
      case '.doc':
      case '.docx':
        return AppTheme.toolDarkBlue;
      case '.xls':
      case '.xlsx':
        return AppTheme.toolDarkGreen;
      case '.zip':
      case '.rar':
      case '.7z':
      case '.tar':
      case '.gz':
        return AppTheme.toolOrange;
      case '.jpg':
      case '.jpeg':
      case '.png':
      case '.gif':
      case '.bmp':
      case '.webp':
        return AppTheme.toolCyan;
      case '.mp3':
      case '.wav':
      case '.flac':
      case '.aac':
        return AppTheme.toolPink;
      case '.mp4':
      case '.avi':
      case '.mkv':
      case '.mov':
        return AppTheme.toolPurple;
      default:
        return AppTheme.getTextSecondary(context).withValues(alpha: 0.6);
    }
  }
}

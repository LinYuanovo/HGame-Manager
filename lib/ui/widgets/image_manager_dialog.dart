import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as path;
import '../../core/models/models.dart';
import '../../core/providers/providers.dart';
import '../../core/services/image_service.dart';
import '../../core/services/gallery_draft_service.dart';
import '../../core/utils/game_data_paths.dart';
import '../../core/utils/game_path_utils.dart';
import '../../core/utils/proxy_client.dart';
import '../theme/app_theme.dart';
import 'draggable_image_grid.dart';
import 'draft_exit_guard.dart';

class ImageManagerDialog extends ConsumerStatefulWidget {
  final Game game;

  const ImageManagerDialog({super.key, required this.game});

  @override
  ConsumerState<ImageManagerDialog> createState() => _ImageManagerDialogState();
}

class _ImageManagerDialogState extends ConsumerState<ImageManagerDialog> {
  late List<GameImage> _images;
  late int _coverIndex;
  List<GameImage>? _savedImages;
  int? _savedCoverIndex;
  List<GameImage> get _baselineImages => _savedImages ?? widget.game.images;
  final ImageService _imageService = ImageService();
  bool _isLoading = false;
  bool _isCommitting = false;
  GalleryDraftStore? _draft;
  Future<GalleryDraftStore>? _creatingDraft;
  bool _draftClosed = false;
  final _exitGuardKey = GlobalKey<DraftExitGuardState>();

  @override
  void initState() {
    super.initState();
    _images = List.from(widget.game.images);
    _coverIndex = widget.game.coverIndex;
  }

  Future<GalleryDraftStore> _session() async {
    if (_draftClosed) throw StateError('图库草稿已关闭');
    final creating = _creatingDraft ??= GalleryDraftStore.create(widget.game);
    final draft = _draft = await creating;
    if (_draftClosed) {
      await draft.discard();
      throw StateError('图库草稿已关闭');
    }
    return draft;
  }

  bool get _isDirty {
    if (_images.length != _baselineImages.length) return true;
    for (var index = 0; index < _images.length; index++) {
      if (_images[index].imagePath != _baselineImages[index].imagePath) {
        return true;
      }
    }
    return _coverIndex != (_savedCoverIndex ?? widget.game.coverIndex);
  }

  Future<void> _discardDraft() async {
    _draftClosed = true;
    final creating = _creatingDraft;
    if (creating != null) _draft = await creating;
    await _draft?.discard();
    _draft = null;
  }

  @override
  void dispose() {
    _draftClosed = true;
    _creatingDraft?.then((draft) => draft.discard()).catchError((_) {});
    super.dispose();
  }

  Future<void> _addLocalImage() async {
    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final draft = await _session();
      final imagePaths = <String>[];
      for (final source in await _imageService.pickImages()) {
        if (_draftClosed) return;
        imagePaths.add(await draft.stageBytes(
            fileName: path.basename(source),
            bytes: await File(source).readAsBytes()));
      }
      if (!mounted || _draftClosed) return;
      if (imagePaths.isNotEmpty) {
        setState(() {
          for (final path in imagePaths) {
            _images.add(GameImage(
              gameId: widget.game.id!,
              imagePath: path,
              sortOrder: _images.length,
            ));
          }
        });
      }
    } catch (_) {
      if (mounted && !_draftClosed) {
        AppTheme.showGlassToast(context,
            message: '无法读取所选图片，请检查文件后重试。',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _addImageFromUrl() async {
    var input = '';
    final url = await showGlassDialog<String>(
      context: context,
      child: Builder(builder: (dialogContext) {
        void submit() => Navigator.of(dialogContext).pop(input.trim());
        return SizedBox(
          width: LayoutConstants.compactFormDialogWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('从URL添加图片',
                      style: AppTypography.dialogTitle(dialogContext)),
                  const SizedBox(height: GlassConstants.spacingMedium),
                  TextField(
                    autofocus: true,
                    style: AppTypography.control(dialogContext),
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                        labelText: '图片地址', hintText: '输入图片URL'),
                    onChanged: (value) => input = value,
                    onSubmitted: (_) => submit(),
                  ),
                  const SizedBox(height: GlassConstants.spacingLarge),
                  Wrap(
                      alignment: WrapAlignment.end,
                      spacing: GlassConstants.spacingSmall,
                      runSpacing: GlassConstants.spacingSmall,
                      children: [
                        OutlinedButton(
                            style: AppButtonStyles.outline(
                                color:
                                    AppTheme.getTextSecondary(dialogContext)),
                            onPressed: () => Navigator.of(dialogContext).pop(),
                            child: const Text('取消')),
                        ElevatedButton(
                            style: AppButtonStyles.solid(
                                color: AppTheme.getPrimaryColor(dialogContext)),
                            onPressed: submit,
                            child: const Text('添加')),
                      ]),
                ]),
          ),
        );
      }),
    );

    if (url == null || url.isEmpty) return;

    if (!mounted) return;
    setState(() => _isLoading = true);
    try {
      final sourceUrl = widget.game.sourceUrl ?? '';
      final headers = sourceUrl.isNotEmpty
          ? scopeScrapeImageHeaders(
              url, await buildScrapeImageHeaders(sourceUrl))
          : <String, String>{};
      final draft = await _session();
      final imagePath = await _imageService
          .downloadImageToGalleryDraft(url, draft, headers: headers);
      if (!mounted || _draftClosed) return;
      if (imagePath != null) {
        final newImage = GameImage(
          gameId: widget.game.id!,
          imagePath: imagePath,
          sortOrder: _images.length,
        );
        setState(() => _images.add(newImage));
      } else {
        _showDownloadError();
      }
    } catch (_) {
      if (mounted && !_draftClosed) _showDownloadError();
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  void _showDownloadError() => AppTheme.showGlassToast(context,
      message: '下载图片失败，请检查地址后重试。',
      icon: Icons.error_outline,
      iconColor: AppTheme.errorColor);

  Future<void> _deleteImage(int index) async {
    final cover = _images.isEmpty
        ? null
        : _images[_coverIndex.clamp(0, _images.length - 1)].imagePath;
    setState(() {
      _images = List<GameImage>.from(_images)..removeAt(index);
      _coverIndex = _images.indexWhere((image) => image.imagePath == cover);
      if (_coverIndex < 0) _coverIndex = 0;
    });
  }

  void _reorderImages(List<GameImage> newOrder) {
    final cover = _images.isEmpty
        ? null
        : _images[_coverIndex.clamp(0, _images.length - 1)].imagePath;
    setState(() {
      _images = newOrder;
      _coverIndex = newOrder
          .indexWhere((image) => image.imagePath == cover)
          .clamp(0, newOrder.length - 1);
    });
  }

  Future<bool> _saveChanges({bool popOnSuccess = true}) async {
    if (_isLoading || _draftClosed) return false;
    setState(() {
      _isLoading = true;
      _isCommitting = true;
    });
    try {
      final repo = ref.read(gameRepositoryProvider);
      final gameId = widget.game.id!;

      final draft = _draft;
      final published = draft == null
          ? _images.map((image) => image.imagePath).toList()
          : await draft.publish(_images);
      final images = [
        for (var index = 0; index < published.length; index++)
          GameImage(
              gameId: gameId, imagePath: published[index], sortOrder: index)
      ];
      try {
        await repo.setGameImages(gameId, images, coverIndex: _coverIndex);
      } catch (_) {
        try {
          await draft?.rollbackPublication();
        } catch (_) {}
        rethrow;
      }
      draft?.commitPublication();
      var cleanupIncomplete = false;
      final removedManagedImages = _baselineImages.where((image) =>
          !_images.any((retained) => retained.imagePath == image.imagePath) &&
          GameDataPaths.isManagedImagePath(widget.game.path, image.imagePath));
      if (removedManagedImages.isNotEmpty) {
        try {
          final referencedPaths = await repo.getReferencedGalleryPaths(
              removedManagedImages.map((image) => image.imagePath));
          final metadata =
              await GameDataPaths.existingMetadataFile(widget.game.path);
          final metadataText = await metadata.exists()
              ? (await metadata.readAsString()).toLowerCase()
              : '';
          for (final image in removedManagedImages) {
            final key = GamePathUtils.comparisonKey(image.imagePath);
            if (referencedPaths.contains(key) ||
                metadataText.contains(path.basename(key))) {
              continue;
            }
            if (!await _imageService.deleteImageFile(image.imagePath) &&
                await File(image.imagePath).exists()) {
              cleanupIncomplete = true;
            }
          }
        } catch (_) {
          cleanupIncomplete = true;
        }
      }
      try {
        for (final imagePath in published) {
          await ImageService.invalidateFileCache(imagePath);
        }
      } catch (_) {
        cleanupIncomplete = true;
      }
      try {
        await draft?.discard();
      } catch (_) {
        cleanupIncomplete = true;
      }
      _draft = null;
      _creatingDraft = null;
      _savedImages = images;
      _savedCoverIndex = _coverIndex;
      _images = List.of(images);

      // 刷新数据
      if (!mounted) return true;
      ref.invalidate(allGamesProvider);
      ref.invalidate(playedGamesProvider);
      ref.invalidate(favoriteGamesProvider);
      ref.invalidate(clearedGamesProvider);

      if (mounted) {
        _isCommitting = false;
        if (popOnSuccess) Navigator.pop(context, true);
        AppTheme.showGlassToast(context,
            message: cleanupIncomplete ? '图片已保存，部分清理未完成' : '图片保存成功');
      }
      return true;
    } catch (_) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '图片保存失败，请检查目录与写入权限后重试。',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isCommitting = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraftExitGuard(
        key: _exitGuardKey,
        subject: '图库',
        isDirty: () => _isDirty,
        isBusy: () => _isCommitting,
        onSave: _isCommitting
            ? null
            : () async => await _saveChanges(popOnSuccess: false),
        onDiscard: _isCommitting ? null : _discardDraft,
        onClose: () =>
            Navigator.pop(context, _savedImages == null ? null : true),
        child: Dialog(
          backgroundColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
          ),
          child: Container(
            width: MediaQuery.sizeOf(context).width *
                LayoutConstants.galleryDialogWidthFraction,
            height: MediaQuery.sizeOf(context).height *
                LayoutConstants.galleryDialogHeightFraction,
            decoration: BoxDecoration(
              color: AppTheme.getSurfaceColor(context),
              borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
              border: Border.all(color: AppTheme.getBorderColor(context)),
            ),
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.photo_library,
                        color: AppTheme.getPrimaryColor(context),
                        size: GlassConstants.iconMedium),
                    const SizedBox(width: GlassConstants.spacingCompact),
                    Expanded(
                      child: Text(
                        '图片管理 - ${widget.game.title ?? "未命名游戏"}',
                        style: AppTypography.dialogTitle(context),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      tooltip: '关闭图库',
                      color: AppTheme.getTextSecondary(context),
                      onPressed: () =>
                          _exitGuardKey.currentState?.requestClose(),
                    ),
                  ],
                ),
                const SizedBox(height: GlassConstants.spacingMedium),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isLoading ? null : _addLocalImage,
                        icon: const Icon(Icons.folder_open,
                            size: GlassConstants.iconAction),
                        label: const Text('本地图片'),
                      ),
                    ),
                    const SizedBox(width: GlassConstants.spacingCompact),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _isLoading ? null : _addImageFromUrl,
                        icon: const Icon(Icons.link,
                            size: GlassConstants.iconAction),
                        label: const Text('URL图片'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: GlassConstants.spacingSmall),
                ConstrainedBox(
                  constraints: const BoxConstraints(
                      minHeight: GlassConstants.iconControl),
                  child: Row(children: [
                    if (_isLoading) ...[
                      const SizedBox.square(
                          dimension: GlassConstants.iconSmall,
                          child: AppProgressIndicator(
                              strokeWidth: GlassConstants.spacingMicro)),
                      const SizedBox(width: GlassConstants.spacingSmall),
                    ],
                    Flexible(
                        child: Text(
                      _isLoading
                          ? '正在处理图片…'
                          : '拖动图片调整顺序，点击图片设为封面；聚焦图片后按 Ctrl+方向键排序',
                      style: AppTypography.supporting(context)
                          .copyWith(fontSize: GlassConstants.fontSmall),
                    )),
                  ]),
                ),
                const SizedBox(height: GlassConstants.spacingMedium),
                Expanded(
                  child: _isLoading && _images.isEmpty
                      ? const AppSkeleton(
                          layout: SkeletonLayout.posters,
                          columns: LayoutConstants.galleryGridColumns,
                          label: '正在处理图片')
                      : ExcludeFocus(
                          excluding: _isLoading,
                          child: AbsorbPointer(
                            absorbing: _isLoading,
                            child: DraggableImageGrid(
                              images: _images,
                              coverIndex: _coverIndex,
                              onReorder: _reorderImages,
                              onDelete: _deleteImage,
                              onTap: (index) {
                                setState(() => _coverIndex = index);
                              },
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: GlassConstants.spacingMedium),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () =>
                          _exitGuardKey.currentState?.requestClose(),
                      child: Text('取消',
                          style: TextStyle(
                              color: AppTheme.getTextSecondary(context))),
                    ),
                    const SizedBox(width: GlassConstants.spacingCompact),
                    ElevatedButton.icon(
                      onPressed: _isLoading ? null : _saveChanges,
                      icon: const Icon(Icons.save,
                          size: GlassConstants.iconAction),
                      label: const Text('保存'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ));
  }
}

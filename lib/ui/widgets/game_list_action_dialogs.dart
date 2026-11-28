import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/models/models.dart';
import '../theme/app_theme.dart';
import 'rating_input.dart';

class GameListCoverPickerDialog extends StatelessWidget {
  final Game game;
  const GameListCoverPickerDialog({super.key, required this.game});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.transparent,
      child: GlassContainer(
        width: MediaQuery.of(context).size.width * 0.5,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('选择封面图片', style: AppTypography.dialogTitle(context)),
            const SizedBox(height: GlassConstants.spacingMedium),
            Text('当前封面: 第 ${game.coverIndex + 1} 张 / 共 ${game.images.length} 张',
                style: TextStyle(
                    fontSize: GlassConstants.fontBody,
                    color: AppTheme.getTextSecondary(context))),
            const SizedBox(height: GlassConstants.spacingMedium),
            ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(context).size.height * 0.5,
              ),
              child: SingleChildScrollView(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    const spacing = GlassConstants.spacingSmall;
                    final itemWidth = (constraints.maxWidth - spacing * 3) / 4;
                    return Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: [
                        for (int i = 0; i < game.images.length; i++)
                          GestureDetector(
                            onTap: () => Navigator.of(context).pop(i),
                            child: Container(
                              width: itemWidth,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusCompact),
                                border: Border.all(
                                  color: i == game.coverIndex
                                      ? AppTheme.getPrimaryColor(context)
                                      : AppTheme.getBorderColor(context)
                                          .withValues(alpha: 0.3),
                                  width: i == game.coverIndex ? 3 : 1,
                                ),
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(
                                    GlassConstants.radiusInset),
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Image.file(
                                      File(game.images[i].imagePath),
                                      frameBuilder: appImageFrameBuilder,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) => Container(
                                        color:
                                            AppTheme.getBackgroundColor(context)
                                                .withValues(alpha: 0.3),
                                        child: Icon(Icons.broken_image,
                                            size: GlassConstants.iconMedium,
                                            color: AppTheme.getTextSecondary(
                                                context)),
                                      ),
                                    ),
                                    Positioned(
                                      bottom: 4,
                                      right: 4,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal:
                                                GlassConstants.spacingTight,
                                            vertical:
                                                GlassConstants.spacingMicro),
                                        decoration: BoxDecoration(
                                            color: AppTheme.getOverlayColor(
                                                context),
                                            borderRadius: BorderRadius.circular(
                                                GlassConstants.radiusCompact)),
                                        child: Text(
                                          '${i + 1}',
                                          style: TextStyle(
                                            fontSize: GlassConstants.fontBadge,
                                            color:
                                                AppTheme.getTextColorOnPrimary(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    if (i == game.coverIndex)
                                      Positioned(
                                        top: 4,
                                        right: 4,
                                        child: Container(
                                          padding: const EdgeInsets.all(
                                              GlassConstants.spacingMicro),
                                          decoration: BoxDecoration(
                                              color: AppTheme.getPrimaryColor(
                                                  context),
                                              shape: BoxShape.circle),
                                          child: Icon(
                                            Icons.check,
                                            size: GlassConstants.iconCompact,
                                            color:
                                                AppTheme.getTextColorOnPrimary(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class GameListReviewDialog extends StatefulWidget {
  final Game game;
  final void Function(double rating, String review) onSave;

  const GameListReviewDialog(
      {super.key, required this.game, required this.onSave});

  @override
  State<GameListReviewDialog> createState() => _ReviewDialogState();
}

class _ReviewDialogState extends State<GameListReviewDialog> {
  late double _rating;
  late TextEditingController _reviewController;

  @override
  void initState() {
    super.initState();
    _rating = widget.game.rating;
    _reviewController = TextEditingController(text: widget.game.review ?? '');
  }

  @override
  void dispose() {
    _reviewController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.getSurfaceColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
      ),
      child: Container(
        width: 400,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.game.title ?? '未命名游戏',
              style: AppTypography.dialogTitle(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: GlassConstants.spacingComfortable),
            Text(
              '评分',
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  fontWeight: AppTypography.semibold,
                  color: AppTheme.getTextPrimary(context)),
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            RatingInput(
                value: _rating,
                onChanged: (value) => setState(() => _rating = value)),
            if (_rating > 0)
              Padding(
                padding: const EdgeInsets.only(top: GlassConstants.spacingTiny),
                child: Text(
                  _rating == _rating.roundToDouble()
                      ? '${_rating.toInt()} / 5'
                      : '$_rating / 5',
                  style: TextStyle(
                      fontSize: GlassConstants.fontSmall,
                      color: AppTheme.getTextSecondary(context)),
                ),
              ),
            const SizedBox(height: GlassConstants.spacingComfortable),
            Text(
              '评论',
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  fontWeight: AppTypography.semibold,
                  color: AppTheme.getTextPrimary(context)),
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            TextField(
              controller: _reviewController,
              autofocus: true,
              maxLines: 5,
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  color: AppTheme.getTextPrimary(context)),
              decoration: InputDecoration(
                hintText: '写下你的评论...',
                hintStyle: TextStyle(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5)),
                filled: true,
                fillColor: AppTheme.getInputFillColor(context),
                border: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  borderSide:
                      BorderSide(color: AppTheme.getBorderColor(context)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  borderSide:
                      BorderSide(color: AppTheme.getBorderColor(context)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusSmall),
                  borderSide:
                      BorderSide(color: AppTheme.getPrimaryColor(context)),
                ),
                contentPadding:
                    const EdgeInsets.all(GlassConstants.spacingCompact),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingLarge),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text('取消',
                      style:
                          TextStyle(color: AppTheme.getTextSecondary(context))),
                ),
                const SizedBox(width: GlassConstants.spacingCompact),
                ElevatedButton(
                  onPressed: () {
                    widget.onSave(_rating, _reviewController.text);
                    Navigator.of(context).pop();
                  },
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class GameListMoveToSeriesDialog extends StatefulWidget {
  final List<Tag> customTags;
  final Set<int> selectedTagIds;
  final String gameTitle;

  const GameListMoveToSeriesDialog({
    super.key,
    required this.customTags,
    required this.selectedTagIds,
    required this.gameTitle,
  });

  @override
  State<GameListMoveToSeriesDialog> createState() => _MoveToSeriesDialogState();
}

class _MoveToSeriesDialogState extends State<GameListMoveToSeriesDialog> {
  late Set<int> _selectedIds;

  @override
  void initState() {
    super.initState();
    _selectedIds = Set.from(widget.selectedTagIds);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppTheme.getSurfaceColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GlassConstants.radiusLarge),
      ),
      child: Container(
        width: 400,
        padding: const EdgeInsets.all(GlassConstants.spacingLarge),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '移入自定义系列',
              style: AppTypography.dialogTitle(context),
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              widget.gameTitle,
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context)),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Flexible(
              child: SingleChildScrollView(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: widget.customTags.map((tag) {
                    final isSelected = _selectedIds.contains(tag.id);
                    return GestureDetector(
                      onTap: () {
                        setState(() {
                          if (isSelected) {
                            _selectedIds.remove(tag.id);
                          } else {
                            _selectedIds.add(tag.id!);
                          }
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingCompact,
                            vertical: GlassConstants.spacingSmall),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? AppTheme.getPrimaryColor(context)
                                  .withValues(alpha: 0.15)
                              : AppTheme.getBackgroundColor(context)
                                  .withValues(alpha: 0.3),
                          borderRadius:
                              BorderRadius.circular(GlassConstants.radiusSmall),
                          border: Border.all(
                            color: isSelected
                                ? AppTheme.getPrimaryColor(context)
                                : AppTheme.getBorderColor(context)
                                    .withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (isSelected) ...[
                              Icon(Icons.check,
                                  size: GlassConstants.iconSmall,
                                  color: AppTheme.getPrimaryColor(context)),
                              const SizedBox(width: GlassConstants.spacingTiny),
                            ],
                            Text(
                              tag.displayName ?? tag.name,
                              style: TextStyle(
                                fontSize: GlassConstants.fontBody,
                                color: isSelected
                                    ? AppTheme.getPrimaryColor(context)
                                    : AppTheme.getTextPrimary(context),
                                fontWeight: isSelected
                                    ? AppTypography.medium
                                    : AppTypography.regular,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingComfortable),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('取消'),
                ),
                const SizedBox(width: GlassConstants.spacingSmall),
                ElevatedButton(
                  onPressed: () =>
                      Navigator.pop(context, _selectedIds.toList()),
                  child: const Text('确定'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

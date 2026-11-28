import 'package:flutter/material.dart';

import '../../../core/models/models.dart';
import '../../../core/services/app_logger.dart';
import '../../theme/app_theme.dart';
import '../../widgets/rating_input.dart';

class DetailReviewDialog extends StatefulWidget {
  final Game game;
  final Future<void> Function(double? rating, String review) onSubmit;

  const DetailReviewDialog({
    super.key,
    required this.game,
    required this.onSubmit,
  });

  @override
  State<DetailReviewDialog> createState() => _DetailReviewDialogState();
}

class _DetailReviewDialogState extends State<DetailReviewDialog> {
  late double _rating;
  late TextEditingController _reviewController;
  bool _busy = false;
  String? _error;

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

  Future<void> _submit({bool delete = false}) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.onSubmit(delete ? null : _rating, _reviewController.text);
      if (mounted) Navigator.of(context).pop();
    } catch (error, stackTrace) {
      AppLogger.instance
          .error('GameDetail', '写入评论失败', error.runtimeType, stackTrace);
      if (mounted) {
        setState(() {
          _busy = false;
          _error = delete ? '评论未删除，请稍后重试' : '评论未保存，请稍后重试';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
        canPop: !_busy,
        child: SizedBox(
          width: LayoutConstants.compactFormDialogWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.comment_outlined,
                        color: AppTheme.getPrimaryColor(context),
                        size: GlassConstants.iconControl),
                    const SizedBox(width: GlassConstants.spacingSmall),
                    Expanded(
                      child: Text(
                        widget.game.title ?? '未命名游戏',
                        style: AppTypography.dialogTitle(context),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close,
                          size: GlassConstants.iconControl),
                      tooltip: '关闭评论',
                      onPressed:
                          _busy ? null : () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: GlassConstants.spacingComfortable),
                Text('评分',
                    style: TextStyle(
                        fontSize: GlassConstants.fontControl,
                        fontWeight: AppTypography.semibold,
                        color: AppTheme.getDetailTextPrimary(context))),
                const SizedBox(height: GlassConstants.spacingSmall),
                RatingInput(
                    value: _rating,
                    onChanged: (value) {
                      if (!_busy) setState(() => _rating = value);
                    }),
                if (_rating > 0)
                  Padding(
                    padding:
                        const EdgeInsets.only(top: GlassConstants.spacingTiny),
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
                Text('评论',
                    style: TextStyle(
                        fontSize: GlassConstants.fontControl,
                        fontWeight: AppTypography.semibold,
                        color: AppTheme.getDetailTextPrimary(context))),
                const SizedBox(height: GlassConstants.spacingSmall),
                TextField(
                  contextMenuBuilder: buildAppEditableTextContextMenu,
                  controller: _reviewController,
                  autofocus: true,
                  readOnly: _busy,
                  maxLines: 5,
                  style: AppTypography.control(context),
                  decoration:
                      InputDecoration(hintText: '写下你的评论...', errorText: _error),
                ),
                const SizedBox(height: GlassConstants.spacingLarge),
                Align(
                    alignment: Alignment.centerRight,
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: GlassConstants.spacingSmall,
                      runSpacing: GlassConstants.spacingSmall,
                      children: [
                        TextButton.icon(
                          style: AppButtonStyles.muted(context),
                          onPressed: _busy ? null : () => _submit(delete: true),
                          icon: const Icon(Icons.delete_outline,
                              size: GlassConstants.iconSmall,
                              color: AppTheme.errorColor),
                          label: const Text('删除',
                              style: TextStyle(color: AppTheme.errorColor)),
                        ),
                        OutlinedButton(
                          style: AppButtonStyles.outline(
                              color: AppTheme.getTextSecondary(context)),
                          onPressed:
                              _busy ? null : () => Navigator.of(context).pop(),
                          child: const Text('取消'),
                        ),
                        ElevatedButton(
                          style: AppButtonStyles.solid(
                              color: AppTheme.getPrimaryColor(context)),
                          onPressed: _busy ? null : _submit,
                          child: Text(_busy ? '处理中…' : '保存'),
                        ),
                      ],
                    )),
              ],
            ),
          ),
        ));
  }
}

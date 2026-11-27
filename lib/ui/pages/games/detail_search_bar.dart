import 'package:flutter/material.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_control_row.dart';
import 'content_search_engine.dart';

class DetailSearchBar extends StatefulWidget {
  final TextEditingController controller;
  final List<ContentSearchMatch> matches;
  final int currentMatchIndex;
  final bool hasSearched;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final ValueChanged<String> onSearch;
  final VoidCallback onClose;

  const DetailSearchBar({
    super.key,
    required this.controller,
    required this.matches,
    required this.currentMatchIndex,
    required this.hasSearched,
    required this.onNext,
    required this.onPrevious,
    required this.onSearch,
    required this.onClose,
  });

  @override
  State<DetailSearchBar> createState() => _DetailSearchBarState();
}

class _DetailSearchBarState extends State<DetailSearchBar> {
  final FocusNode _focusNode = FocusNode();
  late TextEditingValue _lastValue;

  void _onEditingChanged() {
    final value = widget.controller.value;
    final previous = _lastValue;
    _lastValue = value;
    if (value.composing.isValid && !value.composing.isCollapsed) return;
    if (value.text != previous.text ||
        (previous.composing.isValid && !previous.composing.isCollapsed)) {
      widget.onSearch(value.text);
    }
  }

  @override
  void initState() {
    super.initState();
    _lastValue = widget.controller.value;
    widget.controller.addListener(_onEditingChanged);
    _focusNode.requestFocus();
  }

  @override
  void didUpdateWidget(DetailSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onEditingChanged);
      _lastValue = widget.controller.value;
      widget.controller.addListener(_onEditingChanged);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onEditingChanged);
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingMedium,
          vertical: GlassConstants.spacingSmall),
      decoration: BoxDecoration(
        color: AppTheme.getSurfaceColor(context),
        border: Border(
          bottom: BorderSide(color: AppTheme.getBorderColor(context)),
        ),
      ),
      child: AppControlRow(
        compact: true,
        children: [
          Icon(Icons.search,
              size: GlassConstants.iconControl,
              color: AppTheme.getTextSecondary(context)),
          const SizedBox(width: GlassConstants.spacingSmall),
          Expanded(
            child: TextField(
              contextMenuBuilder: buildAppEditableTextContextMenu,
              controller: widget.controller,
              textAlignVertical: TextAlignVertical.center,
              focusNode: _focusNode,
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  color: AppTheme.getTextPrimary(context)),
              decoration: InputDecoration(
                hintText: '搜索内容... (Ctrl+F)',
                hintStyle: TextStyle(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5)),
                border: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(
                    horizontal: GlassConstants.spacingSmall,
                    vertical: GlassConstants.spacingSmall),
              ),
            ),
          ),
          if (widget.matches.isNotEmpty)
            Center(
                child: Text(
              '${widget.currentMatchIndex + 1}/${widget.matches.length}',
              style: TextStyle(
                  fontSize: GlassConstants.fontSmall,
                  color: AppTheme.getTextSecondary(context)),
            ))
          else if (widget.hasSearched)
            const Center(
                child: Text(
              '无匹配',
              style: TextStyle(
                  fontSize: GlassConstants.fontSmall,
                  color: AppTheme.warningColor),
            )),
          const SizedBox(width: GlassConstants.spacingSmall),
          _buildActionButton(
            icon: Icons.keyboard_arrow_up,
            onPressed: widget.matches.isEmpty ? null : widget.onPrevious,
            tooltip: '上一个',
          ),
          _buildActionButton(
            icon: Icons.keyboard_arrow_down,
            onPressed: widget.matches.isEmpty ? null : widget.onNext,
            tooltip: '下一个',
          ),
          const SizedBox(width: GlassConstants.spacingSmall),
          IconButton(
            icon: const Icon(Icons.close, size: GlassConstants.iconAction),
            onPressed: widget.onClose,
            color: AppTheme.getTextSecondary(context),
            tooltip: '关闭搜索 (Ctrl+F)',
          ),
        ],
      ),
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required VoidCallback? onPressed,
    required String tooltip,
  }) {
    return Builder(
      builder: (context) => Tooltip(
        message: tooltip,
        child: IconButton(
          icon: Icon(icon, size: GlassConstants.iconAction),
          onPressed: onPressed,
          color: AppTheme.getPrimaryColor(context),
          disabledColor:
              AppTheme.getTextSecondary(context).withValues(alpha: 0.3),
        ),
      ),
    );
  }
}

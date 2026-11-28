import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:file_picker/file_picker.dart';
import 'package:archive/archive.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:url_launcher/url_launcher.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/services/app_update_service.dart';
import '../../../core/services/app_logger.dart';
import '../../../core/utils/changelog_parser.dart';
import '../../../core/utils/app_version.dart';
import '../../../core/providers/providers.dart';
import '../../../core/utils/app_paths.dart';
import '../../../core/utils/cloudflare_challenge.dart';
import '../../../core/utils/dynamic_page_detector.dart';
import '../../../core/utils/proxy_client.dart';
import '../../../core/services/webdav_service.dart';
import '../../../core/services/backup_image_service.dart';
import '../../../core/services/backup_image_record_service.dart';
import '../../../core/services/database_backup_service.dart';
import '../../../core/services/image_service.dart';
import '../../../core/services/guide_window_service.dart';
import '../../controllers/window_controller.dart';
import '../../../scraper/html_parser.dart';
import '../../../scraper/parse_utils.dart';
import '../../theme/app_theme.dart';
import '../../../core/utils/app_settings.dart';
import '../../../core/models/models.dart';
import '../../../core/models/metadata_translation_config.dart';
import 'context_menu_manager_dialog.dart';
import 'sidebar_manager_dialog.dart';
import 'scrape_mode_config_dialog.dart';
import 'rename_manager_dialog.dart';
import 'guide_hotkey_dialog.dart';
import '../../../core/providers/theme_provider.dart';
import '../../../core/models/theme_mode.dart';
import '../../widgets/cloudflare_browser_dialog.dart';
import '../../widgets/app_update_dialog.dart';
import '../../widgets/app_dropdown.dart';
import '../../widgets/app_control_row.dart';
import '../../widgets/draft_exit_guard.dart';
import '../../widgets/app_form_checkbox.dart';
import 'metadata_translation_settings.dart';
import '../../widgets/result_location.dart';
import '../../widgets/selection_surface.dart';
import '../../../core/providers/scrape_review_provider.dart';

final _settingsSectionProvider = StateProvider<int>((ref) => 0);
final _settingsStorageProvider =
    Provider<PageStorageBucket>((ref) => PageStorageBucket());

Future<void> showSettingsDialog(BuildContext context, WidgetRef ref,
    {String? targetItem}) async {
  AppLogger.instance.info('Navigation', '打开设置');
  await showGlassDialog(
    context: context,
    child: SettingsDialogContent(targetItem: targetItem),
  );
}

class SettingsDialogContent extends ConsumerStatefulWidget {
  const SettingsDialogContent({super.key, this.targetItem});
  final String? targetItem;

  @override
  ConsumerState<SettingsDialogContent> createState() =>
      _SettingsDialogContentState();
}

class _SettingsDialogContentState extends ConsumerState<SettingsDialogContent> {
  List<String> _libraryPaths = [];
  Map<String, String> _sortedPaths = {};
  Map<String, String> _clearedPaths = {};
  late TextEditingController _proxyUrlController;
  late TextEditingController _proxyTestUrlController;
  late TextEditingController _cookieAcgyingController;
  late TextEditingController _cookieFeixueController;
  late TextEditingController _cookieVikacgController;
  late TextEditingController _cookiePilipiliController;
  late TextEditingController _cookie2dfanController;
  late TextEditingController _cookieDlsiteController;
  late TextEditingController _domainAcgyingController;
  late TextEditingController _domainFeixueController;
  late TextEditingController _domainVikacgController;
  late TextEditingController _domain2dfanController;
  bool _isDetecting2dfanDomain = false;
  late TextEditingController _webdavUrlController;
  late TextEditingController _webdavUsernameController;
  late TextEditingController _webdavPasswordController;
  String _proxyMode = 'none';
  bool _isTestingProxy = false;
  late MetadataTranslationConfig _translationConfig;
  String? _proxyTestResult;
  String _selectedFont = '';
  double _fontSize = GlassConstants.fontControl;
  double _detailFontSize = GlassConstants.fontControl;
  bool _webdavPasswordVisible = false;
  bool _isBackingUp = false;
  bool _isLoadingBackups = false;
  bool _isImportingBackup = false;
  bool _backupImages = false;
  List<WebDavFile>? _backupFiles;
  String? _backupListIdentity;
  String? _backupListError;
  int _backupListRevision = 0;
  List<Map<String, String>> _xpathConfigs = [];
  bool _noImageMode = false;
  bool _scrapeReviewEnabled = true;
  bool _keepPlayedInGames = false;
  bool _favoriteFirst = false;
  int _selectedSidebarIndex = 0;
  String? _markedItem;
  int _markRevision = 0;
  final _exitGuardKey = GlobalKey<DraftExitGuardState>();
  final _translationBaseUrlFocus = FocusNode();
  final _translationModelFocus = FocusNode();
  Map<String, dynamic> _savedDraft = {};
  String? _translationBaseUrlError;
  String? _translationModelError;
  bool _isSavingSettings = false;
  bool _isScanningLibrary = false;
  String? _saveError;
  void _markItem(String item) {
    if (mounted)
      setState(() {
        _markedItem = item;
        _markRevision++;
      });
  }

  List<ChangelogEntry> _changelogEntries = [];
  bool _isChangelogExpanded = false;
  bool _isCheckingAppUpdate = false;
  bool _guideHotkeysEnabled = true;
  bool _autoUpdateEnabled = false;
  AppUpdateFrequency _autoUpdateFrequency = AppUpdateFrequency.startup;
  DateTime? _lastSuccessfulUpdateCheck;
  double _customPosterPreviewWidth = 180;
  double _customPosterPreviewHeight = 101.25;

  static const double _posterPreviewMinWidth = 80;
  static const double _posterPreviewMaxWidth = 240;
  static const double _posterPreviewMinHeight = 70;
  static const double _posterPreviewMaxHeight = 200;

  static const List<_SidebarCategory> _categories = [
    _SidebarCategory(
      label: '通用',
      saveHint: '外观和日常偏好立即生效。目录需保存，扫描前也会保存设置；字体选择需保存并重启。',
      icon: Icons.tune,
      items: [
        '外观设置',
        '游戏库设置',
        '忽略文件夹',
        '双击启动游戏',
        '已玩游戏保留库中',
        '收藏游戏优先排序',
        '无图模式',
        '减弱动效',
        '封面画质',
        '注册全局攻略浮窗快捷键',
        '字体设置'
      ],
    ),
    _SidebarCategory(
      label: '管理',
      saveHint: '封面比例立即生效，其余规则在各自的管理窗口中设置。',
      icon: Icons.admin_panel_settings_outlined,
      items: [
        '黑名单管理',
        '右键菜单管理',
        '侧边栏页面管理',
        '封面比例管理',
        '刮削行为管理',
        '重命名规则管理',
        '攻略浮窗快捷键'
      ],
    ),
    _SidebarCategory(
      label: '刮削',
      saveHint: '确认方式、翻译、手填域名和 Cookie 需保存。自动检测的域名和自定义解析器单独保存。',
      icon: Icons.description_outlined,
      items: ['刮削后确认结果', '元信息自动翻译', '论坛自定义域名', 'Cookie设置', '自定义解析器'],
    ),
    _SidebarCategory(
      label: '网络',
      saveHint: '测试连接使用当前输入；点击「保存」才会更改应用的代理设置。',
      icon: Icons.language,
      items: ['网络代理设置'],
    ),
    _SidebarCategory(
      label: '备份',
      saveHint: '包含图片的选项立即生效。云端操作使用当前输入的账号，点击「保存」后下次才能沿用。',
      icon: Icons.backup_outlined,
      items: ['本地备份', 'WebDav云备份'],
    ),
    _SidebarCategory(
      label: '关于',
      saveHint: '自动检查更新的开关和频率立即生效。手动检查与导出诊断包可直接执行。',
      icon: Icons.info_outline,
      items: ['关于', '诊断日志', '自动更新', '更新日志'],
    ),
  ];

  @override
  void initState() {
    super.initState();
    _selectedSidebarIndex =
        ref.read(_settingsSectionProvider).clamp(0, _categories.length - 1);
    _markedItem = widget.targetItem;
    final targetSection = _categories
        .indexWhere((section) => section.items.contains(_markedItem));
    if (targetSection >= 0) _selectedSidebarIndex = targetSection;
    _loadSettings();
    _savedDraft = _currentDraft();
    _loadChangelog();
  }

  Map<String, dynamic> _currentDraft() => {
        MetadataTranslationConfig.settingsKey:
            jsonEncode(_translationConfig.toMap()),
        'library_path': jsonEncode(_libraryPaths),
        'sorted_paths': jsonEncode(_sortedPaths),
        'cleared_paths': jsonEncode(_clearedPaths),
        'proxy_mode': _proxyMode,
        'proxy_url': _proxyUrlController.text.trim(),
        'proxy_test_url': _proxyTestUrlController.text.trim(),
        'cookie_acgying': _cookieAcgyingController.text.trim(),
        'cookie_feixue': _cookieFeixueController.text.trim(),
        'cookie_vikacg': _cookieVikacgController.text.trim(),
        'cookie_pilipili': _cookiePilipiliController.text.trim(),
        'cookie_2dfan': _cookie2dfanController.text.trim(),
        'cookie_dlsite': _cookieDlsiteController.text.trim(),
        'domain_acgying': _domainAcgyingController.text.trim(),
        'domain_feixue': _domainFeixueController.text.trim(),
        'domain_vikacg': _domainVikacgController.text.trim(),
        'domain_2dfan': _domain2dfanController.text.trim(),
        'webdav_url': _webdavUrlController.text.trim(),
        'webdav_username': _webdavUsernameController.text.trim(),
        'webdav_password': _webdavPasswordController.text,
        'font_family': _selectedFont,
        'font_size': _fontSize,
        'detail_font_size': _detailFontSize,
        AppSettings.scrapeReviewEnabledKey: _scrapeReviewEnabled,
      };

  bool get _isDraftDirty {
    final current = _currentDraft();
    return current.entries
        .any((entry) => _savedDraft[entry.key] != entry.value);
  }

  Future<void> _loadChangelog() async {
    try {
      final markdown = await rootBundle.loadString('CHANGELOG.md');
      final entries = parseChangelogEntries(markdown);
      if (!mounted) return;
      setState(() => _changelogEntries = entries);
    } catch (_) {
      if (!mounted) return;
      setState(() => _changelogEntries = []);
    }
  }

  void _loadSettings() {
    _scrapeReviewEnabled = ref.read(scrapeReviewEnabledProvider);
    final prefs = ref.read(sharedPreferencesProvider);
    _translationConfig = MetadataTranslationConfig.fromSettings(prefs);
    final proxyMode = prefs.getString('proxy_mode') ?? 'none';
    final proxyUrl = prefs.getString('proxy_url') ?? '';
    final font = prefs.getString('font_family') ?? '';
    final fontSize = prefs.getDouble('font_size') ?? GlassConstants.fontControl;
    final detailFontSize =
        prefs.getDouble('detail_font_size') ?? GlassConstants.fontControl;
    _guideHotkeysEnabled = ref.read(guideWindowServiceProvider).hotkeysEnabled;

    final cookieAcgying = prefs.getString('cookie_acgying') ?? '';
    final cookieFeixue = prefs.getString('cookie_feixue') ?? '';
    final cookieVikacg = prefs.getString('cookie_vikacg') ?? '';
    final cookiePilipili = prefs.getString('cookie_pilipili') ?? '';
    final cookie2dfan = prefs.getString('cookie_2dfan') ?? '';
    final cookieDlsite = prefs.getString('cookie_dlsite') ?? '';

    // Library path migration
    final rawLib = prefs.getString('library_path') ?? '';
    if (rawLib.startsWith('[')) {
      try {
        final List<dynamic> list = jsonDecode(rawLib);
        _libraryPaths =
            list.whereType<String>().where((s) => s.isNotEmpty).toList();
      } catch (_) {
        _libraryPaths = rawLib.isNotEmpty ? [rawLib] : [];
      }
    } else {
      _libraryPaths = rawLib.isNotEmpty ? [rawLib] : [];
    }

    // Sorted paths migration
    final rawSorted = prefs.getString('sorted_paths') ?? '';
    if (rawSorted.startsWith('{')) {
      try {
        final decoded = jsonDecode(rawSorted) as Map<String, dynamic>;
        _sortedPaths = decoded.map((k, v) => MapEntry(k, v?.toString() ?? ''));
      } catch (_) {
        _sortedPaths = {};
      }
    } else {
      final oldSorted = prefs.getString('sorted_path') ?? '';
      if (oldSorted.isNotEmpty && _libraryPaths.isNotEmpty) {
        _sortedPaths = {_libraryPaths.first: oldSorted};
      }
    }

    // Cleared paths
    final rawCleared = prefs.getString('cleared_paths') ?? '';
    if (rawCleared.startsWith('{')) {
      try {
        final decodedCleared = jsonDecode(rawCleared) as Map<String, dynamic>;
        _clearedPaths =
            decodedCleared.map((k, v) => MapEntry(k, v?.toString() ?? ''));
      } catch (_) {
        _clearedPaths = {};
      }
    }

    _proxyUrlController = TextEditingController(text: proxyUrl);
    _proxyTestUrlController =
        TextEditingController(text: prefs.getString('proxy_test_url') ?? '');
    _cookieAcgyingController = TextEditingController(text: cookieAcgying);
    _cookieFeixueController = TextEditingController(text: cookieFeixue);
    _cookieVikacgController = TextEditingController(text: cookieVikacg);
    _cookiePilipiliController = TextEditingController(text: cookiePilipili);
    _cookie2dfanController = TextEditingController(text: cookie2dfan);
    _cookieDlsiteController = TextEditingController(text: cookieDlsite);
    _domainAcgyingController =
        TextEditingController(text: prefs.getString('domain_acgying') ?? '');
    _domainFeixueController =
        TextEditingController(text: prefs.getString('domain_feixue') ?? '');
    _domainVikacgController =
        TextEditingController(text: prefs.getString('domain_vikacg') ?? '');
    _domain2dfanController =
        TextEditingController(text: prefs.getString('domain_2dfan') ?? '');
    _webdavUrlController =
        TextEditingController(text: prefs.getString('webdav_url') ?? '');
    _webdavUsernameController =
        TextEditingController(text: prefs.getString('webdav_username') ?? '');
    _webdavPasswordController =
        TextEditingController(text: prefs.getString('webdav_password') ?? '');
    var listenedIdentity =
        '${_webdavUrlController.text.trim()}\n${_webdavUsernameController.text.trim()}\n${_webdavPasswordController.text}';
    void invalidatePendingBackupList() {
      final identity =
          '${_webdavUrlController.text.trim()}\n${_webdavUsernameController.text.trim()}\n${_webdavPasswordController.text}';
      if (identity == listenedIdentity) return;
      listenedIdentity = identity;
      if (!_isLoadingBackups) return;
      _backupListRevision++;
      setState(() => _isLoadingBackups = false);
    }

    _webdavUrlController.addListener(invalidatePendingBackupList);
    _webdavUsernameController.addListener(invalidatePendingBackupList);
    _webdavPasswordController.addListener(invalidatePendingBackupList);
    _proxyMode = proxyMode;
    _selectedFont = font;
    _fontSize = fontSize;
    _detailFontSize = detailFontSize;

    _noImageMode = prefs.getBool(AppSettings.noImageModeKey) ?? false;
    _keepPlayedInGames =
        prefs.getBool(AppSettings.keepPlayedInGamesKey) ?? false;
    _favoriteFirst = prefs.getBool(AppSettings.favoriteFirstKey) ?? false;
    _backupImages = prefs.getBool(AppSettings.backupImagesKey) ?? false;
    _autoUpdateEnabled =
        prefs.getBool(AppSettings.autoUpdateEnabledKey) ?? false;
    _autoUpdateFrequency = AppUpdateFrequency.fromName(
      prefs.getString(AppSettings.autoUpdateFrequencyKey),
    );
    final lastCheck = prefs.getString(
      AppSettings.lastSuccessfulUpdateCheckKey,
    );
    _lastSuccessfulUpdateCheck =
        lastCheck == null ? null : DateTime.tryParse(lastCheck);
    _setPosterPreviewFromRatio(
      AppSettings.normalizePosterCoverAspectRatio(
        prefs.getDouble(AppSettings.posterCoverAspectRatioKey),
      ),
    );

    _loadXpathConfigs();
  }

  void _loadXpathConfigs() {
    final prefs = ref.read(sharedPreferencesProvider);
    final jsonStr = prefs.getString('xpath_parsers');
    if (jsonStr != null && jsonStr.isNotEmpty) {
      try {
        final List<dynamic> list = jsonDecode(jsonStr);
        _xpathConfigs = list
            .whereType<Map<String, dynamic>>()
            .map((m) => m.map((k, v) => MapEntry(k, v?.toString() ?? '')))
            .toList();
      } catch (_) {
        _xpathConfigs = [];
      }
    }
  }

  Future<void> _saveXpathConfigs() async {
    final prefs = ref.read(sharedPreferencesProvider);
    final jsonStr = jsonEncode(_xpathConfigs);
    await prefs.setString('xpath_parsers', jsonStr);
    await HtmlScraper.reloadXpathParsers();
  }

  @override
  void dispose() {
    _proxyUrlController.dispose();
    _proxyTestUrlController.dispose();
    _cookieAcgyingController.dispose();
    _cookieFeixueController.dispose();
    _cookieVikacgController.dispose();
    _cookiePilipiliController.dispose();
    _cookie2dfanController.dispose();
    _cookieDlsiteController.dispose();
    _domainAcgyingController.dispose();
    _domainFeixueController.dispose();
    _domainVikacgController.dispose();
    _domain2dfanController.dispose();
    _webdavUrlController.dispose();
    _webdavUsernameController.dispose();
    _webdavPasswordController.dispose();
    _translationBaseUrlFocus.dispose();
    _translationModelFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    final dialogWidth = screenSize.width * 0.6;
    final dialogHeight = screenSize.height * 0.8;

    return DraftExitGuard(
      key: _exitGuardKey,
      subject: '设置',
      isDirty: () => _isDraftDirty,
      isBusy: () =>
          _isSavingSettings || _isImportingBackup || _isScanningLibrary,
      onSave: () async => await _saveSettings() && mounted && !_isDraftDirty,
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            _buildHeader(),
            Expanded(
              child: Row(
                children: [
                  _buildSidebar(),
                  Expanded(
                      child: SizedBox.expand(
                          child: AppContentSwitcher(child: _buildContent()))),
                ],
              ),
            ),
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingComfortable,
          vertical: GlassConstants.spacingControl),
      decoration: BoxDecoration(
        border: Border(
          bottom: BorderSide(
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.2)),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.settings,
              color: AppTheme.getPrimaryColor(context),
              size: GlassConstants.iconSection),
          const SizedBox(width: GlassConstants.spacingInline),
          ShaderMask(
            shaderCallback: (bounds) =>
                AppTheme.getPrimaryGradient(context).createShader(bounds),
            child: Text(
              '设置',
              style: TextStyle(
                color: AppTheme.lightForegroundColor,
                fontSize: GlassConstants.fontSection,
                fontWeight: AppTypography.bold,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebar() {
    return Container(
      width: 160,
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.2)),
        ),
      ),
      child: SingleChildScrollView(
        padding:
            const EdgeInsets.symmetric(vertical: GlassConstants.spacingSmall),
        child: SelectionSurface(
          index: _selectedSidebarIndex,
          insets: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingTight,
              vertical: GlassConstants.spacingMicro),
          decoration: BoxDecoration(
              color: AppTheme.getPrimaryColor(context).withValues(alpha: .15),
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium)),
          child: Column(
              children: List.generate(_categories.length, (index) {
            final cat = _categories[index];
            final isSelected = _selectedSidebarIndex == index;
            return Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: GlassConstants.spacingTight,
                  vertical: GlassConstants.spacingMicro),
              child: Material(
                color: Colors.transparent,
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusMedium),
                child: InkWell(
                  borderRadius:
                      BorderRadius.circular(GlassConstants.radiusMedium),
                  onTap: () {
                    ref.read(_settingsSectionProvider.notifier).state = index;
                    setState(() {
                      _selectedSidebarIndex = index;
                      _markedItem = null;
                    });
                  },
                  child: AnimatedContainer(
                    duration: AppMotion.duration(context, AppMotion.fast),
                    curve: AppMotion.curve,
                    padding: const EdgeInsets.symmetric(
                        horizontal: GlassConstants.spacingCompact,
                        vertical: GlassConstants.spacingInline),
                    child: Row(
                      children: [
                        Icon(
                          cat.icon,
                          color: isSelected
                              ? AppTheme.getPrimaryColor(context)
                              : AppTheme.getTextSecondary(context),
                          size: GlassConstants.iconAction,
                        ),
                        const SizedBox(width: GlassConstants.spacingInline),
                        Text(
                          cat.label,
                          style: TextStyle(
                            color: isSelected
                                ? AppTheme.getPrimaryColor(context)
                                : AppTheme.getTextPrimary(context),
                            fontSize: GlassConstants.fontBody,
                            fontWeight: isSelected
                                ? AppTypography.semibold
                                : AppTypography.regular,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          })),
        ),
      ),
    );
  }

  Widget _buildContent() {
    final cat = _categories[_selectedSidebarIndex];
    final widgets = <Widget>[
      Text(cat.saveHint, style: AppTypography.supporting(context)),
      const SizedBox(height: GlassConstants.spacingMedium),
    ];
    for (final item in cat.items) {
      final section = _buildSectionForItem(item);
      widgets.add(item == _markedItem
          ? ResultLocation(key: ValueKey((item, _markRevision)), child: section)
          : section);
      widgets.add(const SizedBox(height: GlassConstants.spacingMedium));
    }
    return PageStorage(
        key: ValueKey(cat.label),
        bucket: ref.read(_settingsStorageProvider),
        child: SingleChildScrollView(
          key: PageStorageKey(cat.label),
          primary: false,
          padding: const EdgeInsets.all(GlassConstants.spacingComfortable),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: widgets,
          ),
        ));
  }

  Widget _buildSectionForItem(String item) {
    switch (item) {
      case '外观设置':
        return _buildAppearanceSection();
      case '游戏库设置':
        return _buildLibrarySection();
      case '忽略文件夹':
        return _buildIgnoreFoldersSection();
      case '双击启动游戏':
        return _buildDoubleClickSection();
      case '已玩游戏保留库中':
        return _buildKeepPlayedSection();
      case '收藏游戏优先排序':
        return _buildFavoriteFirstSection();
      case '无图模式':
        return _buildNoImageModeSection();
      case '减弱动效':
        return _buildReduceMotionSection();
      case '字体设置':
        return _buildFontSection();
      case '注册全局攻略浮窗快捷键':
        return _buildGuideHotkeyEnabledSection();
      case '右键菜单管理':
        return _buildContextMenuSection();
      case '侧边栏页面管理':
        return _buildSidebarManagerSection();
      case '封面比例管理':
        return _buildPosterCoverAspectRatioSection();
      case '封面画质':
        return _buildCoverQualitySection();
      case '黑名单管理':
        return _buildBlacklistSection();
      case '刮削行为管理':
        return _buildScrapeModeConfigSection();
      case '刮削后确认结果':
        return _buildSection(
          title: '刮削后确认结果',
          icon: Icons.fact_check_outlined,
          children: [
            AppFormCheckbox(
              key: const ValueKey('scrape-review-enabled'),
              label: '保存前核对刮削结果',
              description: '开启后可核对资料并修改游戏名称；关闭后自动保存成功结果。保存设置后对下一次刮削生效。',
              value: _scrapeReviewEnabled,
              onChanged: (value) =>
                  setState(() => _scrapeReviewEnabled = value),
            ),
          ],
        );
      case '重命名规则管理':
        return _buildRenameManagerSection();
      case '攻略浮窗快捷键':
        return _buildGuideHotkeySection();
      case '论坛自定义域名':
        return _buildForumDomainSection();
      case '元信息自动翻译':
        return _buildSection(
          title: '元信息自动翻译',
          icon: Icons.translate,
          children: [
            MetadataTranslationSettings(
              config: _translationConfig,
              baseUrlError: _translationBaseUrlError,
              modelError: _translationModelError,
              baseUrlFocusNode: _translationBaseUrlFocus,
              modelFocusNode: _translationModelFocus,
              onBaseUrlErrorCleared: () =>
                  setState(() => _translationBaseUrlError = null),
              onModelErrorCleared: () =>
                  setState(() => _translationModelError = null),
              onChanged: (config) =>
                  setState(() => _translationConfig = config),
            ),
          ],
        );
      case 'Cookie设置':
        return _buildCookieSection();
      case '自定义解析器':
        return _buildXpathSection();
      case '网络代理设置':
        return _buildProxySection();
      case '本地备份':
        return _buildLocalBackupPage();
      case 'WebDav云备份':
        return _buildWebdavSection();
      case '关于':
        return _buildAboutSection();
      case '自动更新':
        return _buildAutoUpdateSection();
      case '更新日志':
        return _buildChangelogSettingsSection();
      case '诊断日志':
        return _buildDiagnosticsSection();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildFooter() {
    final busy = _isSavingSettings || _isImportingBackup || _isScanningLibrary;
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: GlassConstants.spacingComfortable,
          vertical: GlassConstants.spacingCompact),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
              color: AppTheme.getBorderColor(context).withValues(alpha: 0.2)),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          if (_saveError != null)
            Expanded(
                child: Semantics(
                    liveRegion: true,
                    child: Text(_saveError!,
                        style: const TextStyle(color: AppTheme.errorColor)))),
          OutlinedButton(
            onPressed:
                busy ? null : () => _exitGuardKey.currentState?.requestClose(),
            style: AppButtonStyles.outline(
                color: AppTheme.getTextSecondary(context)),
            child: const Text('取消'),
          ),
          const SizedBox(width: GlassConstants.spacingCompact),
          ElevatedButton(
            key: const ValueKey('settings-save'),
            onPressed: busy
                ? null
                : () async {
                    final saved = await _saveSettings();
                    if (saved && mounted && !_isDraftDirty)
                      Navigator.of(context).pop();
                  },
            child: Text(_isSavingSettings ? '保存中…' : '保存'),
          ),
        ],
      ),
    );
  }

  Widget _buildSection({
    required String title,
    required IconData icon,
    required List<Widget> children,
    Widget? trailing,
  }) {
    return GlassContainer(
      padding: const EdgeInsets.all(GlassConstants.spacingComfortable),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon,
                  color: AppTheme.getPrimaryColor(context),
                  size: GlassConstants.iconControl),
              const SizedBox(width: GlassConstants.spacingInline),
              Expanded(
                  child: Text(
                title,
                style: TextStyle(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontBodyLarge,
                  fontWeight: AppTypography.semibold,
                ),
              )),
              if (trailing != null) ...[
                const SizedBox(width: GlassConstants.spacingSmall),
                trailing,
              ],
            ],
          ),
          const SizedBox(height: GlassConstants.spacingMedium),
          ...children,
        ],
      ),
    );
  }

  Widget _buildPromptActionRow({
    required Widget prompt,
    required Widget action,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(flex: 3, child: prompt),
        const SizedBox(width: GlassConstants.spacingLarge),
        Flexible(
          flex: 2,
          fit: FlexFit.loose,
          child: Align(alignment: Alignment.centerRight, child: action),
        ),
      ],
    );
  }

  Widget _buildLibrarySection() {
    return _buildSection(
      title: '游戏库设置',
      icon: Icons.folder_outlined,
      children: [
        Text(
          '游戏库目录',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context),
              fontSize: GlassConstants.fontBody),
        ),
        const SizedBox(height: GlassConstants.spacingSmall),
        if (_libraryPaths.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(
                vertical: GlassConstants.spacingMedium),
            decoration: BoxDecoration(
              color: AppTheme.getTagBackgroundColor(context),
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              border: Border.all(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            child: Text(
              '未配置游戏库目录',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color:
                      AppTheme.getTextSecondary(context).withValues(alpha: 0.5),
                  fontSize: GlassConstants.fontBody),
            ),
          ),
        ..._libraryPaths.asMap().entries.map((entry) {
          final idx = entry.key;
          final libPath = entry.value;
          final sortedPath = _sortedPaths[libPath] ?? '';
          final clearedPath = _clearedPaths[libPath] ?? '';
          return Padding(
            padding:
                const EdgeInsets.only(bottom: GlassConstants.spacingCompact),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: GlassConstants.spacingMedium,
                            vertical: GlassConstants.spacingCompact),
                        decoration: BoxDecoration(
                          color: AppTheme.getInputFillColor(context),
                          borderRadius: BorderRadius.circular(
                              GlassConstants.radiusMedium),
                          border: Border.all(
                              color: AppTheme.getTextSecondary(context)
                                  .withValues(alpha: 0.2)),
                        ),
                        child: Text(
                          libPath,
                          style: TextStyle(
                              color: AppTheme.getTextPrimary(context),
                              fontSize: GlassConstants.fontControl),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: GlassConstants.spacingSmall),
                    IconButton(
                      icon: const Icon(Icons.delete_outline,
                          size: GlassConstants.iconAction,
                          color: AppTheme.errorColor),
                      onPressed: () => _removeLibraryPath(idx),
                      tooltip: '移除',
                    ),
                  ],
                ),
                const SizedBox(height: GlassConstants.spacingTight),
                Padding(
                  padding:
                      const EdgeInsets.only(left: GlassConstants.spacingMedium),
                  child: Row(
                    children: [
                      Icon(Icons.subdirectory_arrow_right,
                          size: GlassConstants.iconSmall,
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.5)),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      Expanded(
                        child: sortedPath.isNotEmpty
                            ? Row(
                                children: [
                                  Icon(Icons.check_circle,
                                      size: GlassConstants.iconCompact,
                                      color: AppTheme.successColor),
                                  const SizedBox(
                                      width: GlassConstants.spacingTight),
                                  Expanded(
                                    child: Text(
                                      sortedPath,
                                      style: TextStyle(
                                          color: AppTheme.successColor
                                              .withValues(alpha: 0.8),
                                          fontSize: GlassConstants.fontSmall),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              )
                            : Text(
                                '未设置整理目录（刮削后不移动）',
                                style: TextStyle(
                                    color: AppTheme.getTextSecondary(context)
                                        .withValues(alpha: 0.4),
                                    fontSize: GlassConstants.fontSmall),
                              ),
                      ),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      SizedBox(
                        height:
                            AppControlMetrics.height(context, compact: true),
                        child: OutlinedButton(
                          onPressed: () => _selectSortedPath(idx),
                          style: AppButtonStyles.outline(),
                          child: const Text('选择',
                              style: TextStyle(
                                  fontSize: GlassConstants.fontCaption)),
                        ),
                      ),
                      if (sortedPath.isNotEmpty) ...[
                        const SizedBox(width: GlassConstants.spacingTiny),
                        SizedBox(
                          height:
                              AppControlMetrics.height(context, compact: true),
                          child: OutlinedButton(
                            onPressed: () {
                              setState(() => _sortedPaths.remove(libPath));
                            },
                            style: AppButtonStyles.outline(
                                color: AppTheme.errorColor),
                            child: const Text('清除',
                                style: TextStyle(
                                    fontSize: GlassConstants.fontCaption)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // 通关目录行
                const SizedBox(height: GlassConstants.spacingTiny),
                Padding(
                  padding:
                      const EdgeInsets.only(left: GlassConstants.spacingMedium),
                  child: Row(
                    children: [
                      Icon(Icons.subdirectory_arrow_right,
                          size: GlassConstants.iconSmall,
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.5)),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      Expanded(
                        child: clearedPath.isNotEmpty
                            ? Row(
                                children: [
                                  Icon(Icons.check_circle,
                                      size: GlassConstants.iconCompact,
                                      color: AppTheme.successColor),
                                  const SizedBox(
                                      width: GlassConstants.spacingTight),
                                  Expanded(
                                    child: Text(
                                      clearedPath,
                                      style: TextStyle(
                                          color: AppTheme.successColor
                                              .withValues(alpha: 0.8),
                                          fontSize: GlassConstants.fontSmall),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              )
                            : Text(
                                '未设置通关目录（标记通关后不移动）',
                                style: TextStyle(
                                    color: AppTheme.getTextSecondary(context)
                                        .withValues(alpha: 0.4),
                                    fontSize: GlassConstants.fontSmall),
                              ),
                      ),
                      const SizedBox(width: GlassConstants.spacingSmall),
                      SizedBox(
                        height:
                            AppControlMetrics.height(context, compact: true),
                        child: OutlinedButton(
                          onPressed: () => _selectClearedPath(idx),
                          style: AppButtonStyles.outline(),
                          child: const Text('选择',
                              style: TextStyle(
                                  fontSize: GlassConstants.fontCaption)),
                        ),
                      ),
                      if (clearedPath.isNotEmpty) ...[
                        const SizedBox(width: GlassConstants.spacingTiny),
                        SizedBox(
                          height:
                              AppControlMetrics.height(context, compact: true),
                          child: OutlinedButton(
                            onPressed: () {
                              setState(() => _clearedPaths.remove(libPath));
                            },
                            style: AppButtonStyles.outline(
                                color: AppTheme.errorColor),
                            child: const Text('清除',
                                style: TextStyle(
                                    fontSize: GlassConstants.fontCaption)),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        }),
        const SizedBox(height: GlassConstants.spacingSmall),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: _addLibraryPath,
            icon: const Icon(Icons.add, size: GlassConstants.iconSmall),
            label: const Text('添加目录'),
            style: AppButtonStyles.outline(),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        // 文字提示
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(GlassConstants.spacingCompact),
          decoration: BoxDecoration(
            color: AppTheme.getPrimaryColor(context).withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(GlassConstants.radiusSmall),
            border: Border.all(
                color:
                    AppTheme.getPrimaryColor(context).withValues(alpha: 0.15)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.info_outline,
                      size: GlassConstants.iconCompact,
                      color: AppTheme.getPrimaryColor(context)),
                  const SizedBox(width: GlassConstants.spacingTight),
                  Text('目录说明',
                      style: TextStyle(
                        fontSize: GlassConstants.fontControl,
                        fontWeight: AppTypography.semibold,
                        color: AppTheme.getTextPrimary(context),
                      )),
                ],
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              _buildHintRow(Icons.folder_outlined, '游戏库目录', '游戏下载和扫描的源目录'),
              const SizedBox(height: GlassConstants.spacingTiny),
              _buildHintRow(Icons.sort, '整理目录', '刮削完成后游戏移动到此目录（按分类归档）'),
              const SizedBox(height: GlassConstants.spacingTiny),
              _buildHintRow(Icons.emoji_events_outlined, '通关目录',
                  '标记通关后游戏移动到此目录，并自动备份简介图片等信息'),
            ],
          ),
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed:
                _isScanningLibrary || _isSavingSettings ? null : _scanNow,
            icon: const Icon(Icons.refresh, size: GlassConstants.iconAction),
            label: const Text('扫描游戏库'),
            style: AppButtonStyles.solid(color: AppTheme.successColor),
          ),
        ),
      ],
    );
  }

  Future<void> _addLibraryPath() async {
    final result = await FilePicker.getDirectoryPath(dialogTitle: '选择游戏库目录');
    if (result != null && !_libraryPaths.contains(result) && mounted) {
      setState(() => _libraryPaths.add(result));
    }
  }

  void _removeLibraryPath(int idx) {
    final removed = _libraryPaths.removeAt(idx);
    _sortedPaths.remove(removed);
    _clearedPaths.remove(removed);
    setState(() {});
  }

  Future<void> _selectSortedPath(int libIdx) async {
    final result = await FilePicker.getDirectoryPath(dialogTitle: '选择整理目录');
    if (result != null && mounted) {
      setState(() => _sortedPaths[_libraryPaths[libIdx]] = result);
    }
  }

  Future<void> _selectClearedPath(int libIdx) async {
    final result = await FilePicker.getDirectoryPath(dialogTitle: '选择通关目录');
    if (result != null && mounted) {
      setState(() => _clearedPaths[_libraryPaths[libIdx]] = result);
    }
  }

  Widget _buildHintRow(IconData icon, String label, String description) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon,
            size: GlassConstants.iconBadge,
            color: AppTheme.getTextSecondary(context).withValues(alpha: 0.6)),
        const SizedBox(width: GlassConstants.spacingTight),
        Expanded(
          child: Text.rich(
            TextSpan(
              style: TextStyle(
                fontSize: GlassConstants.fontCaption,
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.7),
              ),
              children: [
                TextSpan(
                    text: '$label: ',
                    style: const TextStyle(fontWeight: AppTypography.semibold)),
                TextSpan(text: description),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildIgnoreFoldersSection() {
    return _buildSection(
      title: '忽略文件夹',
      icon: Icons.folder_off_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('扫描忽略',
                  style: TextStyle(
                      fontSize: GlassConstants.fontBody,
                      fontWeight: AppTypography.semibold,
                      color: AppTheme.getTextPrimary(context))),
              const SizedBox(height: GlassConstants.spacingTiny),
              Text('扫描游戏库时将跳过这些文件夹',
                  style: TextStyle(
                      fontSize: GlassConstants.fontCaption,
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.6))),
            ],
          ),
          action: OutlinedButton.icon(
            onPressed: () => _addIgnoreFolderFromPicker('scan_ignore_folders'),
            icon: Icon(Icons.folder_open, size: GlassConstants.iconSmall),
            label: const Text('选择文件夹'),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingSmall),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _getIgnoreFolders('scan_ignore_folders')
              .map((folder) => Chip(
                    label: Text(folder,
                        style: TextStyle(
                            fontSize: GlassConstants.fontCaption,
                            color: AppTheme.getTextPrimary(context))),
                    backgroundColor: AppTheme.getBackgroundColor(context)
                        .withValues(alpha: 0.3),
                    side: BorderSide(
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.3)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: GlassConstants.spacingTiny),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onDeleted: () =>
                        _removeIgnoreFolder('scan_ignore_folders', folder),
                    deleteIcon:
                        Icon(Icons.close, size: GlassConstants.iconCompact),
                    deleteIconColor: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5),
                  ))
              .toList(),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildPromptActionRow(
          prompt: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('刮削忽略',
                  style: TextStyle(
                      fontSize: GlassConstants.fontBody,
                      fontWeight: AppTypography.semibold,
                      color: AppTheme.getTextPrimary(context))),
              const SizedBox(height: GlassConstants.spacingTiny),
              Text('刮削时将跳过这些文件夹',
                  style: TextStyle(
                      fontSize: GlassConstants.fontCaption,
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.6))),
            ],
          ),
          action: OutlinedButton.icon(
            onPressed: () =>
                _addIgnoreFolderFromPicker('scrape_ignore_folders'),
            icon: Icon(Icons.folder_open, size: GlassConstants.iconSmall),
            label: const Text('选择文件夹'),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingSmall),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: _getIgnoreFolders('scrape_ignore_folders')
              .map((folder) => Chip(
                    label: Text(folder,
                        style: TextStyle(
                            fontSize: GlassConstants.fontCaption,
                            color: AppTheme.getTextPrimary(context))),
                    backgroundColor: AppTheme.getBackgroundColor(context)
                        .withValues(alpha: 0.3),
                    side: BorderSide(
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.3)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: GlassConstants.spacingTiny),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onDeleted: () =>
                        _removeIgnoreFolder('scrape_ignore_folders', folder),
                    deleteIcon:
                        Icon(Icons.close, size: GlassConstants.iconCompact),
                    deleteIconColor: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.5),
                  ))
              .toList(),
        ),
      ],
    );
  }

  List<String> _getIgnoreFolders(String key) {
    final prefs = ref.read(sharedPreferencesProvider);
    final str = prefs.getString(key) ?? '';
    return str.split(',').where((s) => s.trim().isNotEmpty).toList();
  }

  Future<void> _addIgnoreFolderFromPicker(String key) async {
    final result = await FilePicker.getDirectoryPath(
      dialogTitle: key == 'scan_ignore_folders' ? '选择扫描忽略的文件夹' : '选择刮削忽略的文件夹',
    );
    if (result != null && mounted) {
      final folderName = result.split(RegExp(r'[/\\]')).last;
      final folders = _getIgnoreFolders(key);
      if (!folders.contains(folderName)) {
        folders.add(folderName);
        final prefs = ref.read(sharedPreferencesProvider);
        prefs.setString(key, folders.join(','));
      }
      setState(() {});
    }
  }

  void _removeIgnoreFolder(String key, String folder) {
    final folders = _getIgnoreFolders(key);
    folders.remove(folder);
    final prefs = ref.read(sharedPreferencesProvider);
    prefs.setString(key, folders.join(','));
    setState(() {});
  }

  Widget _buildDoubleClickSection() {
    return _buildSection(
      title: '双击启动游戏',
      icon: Icons.touch_app_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('双击游戏卡片直接启动游戏',
                      style: TextStyle(
                          fontSize: GlassConstants.fontBody,
                          color: AppTheme.getTextPrimary(context))),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '开启后双击游戏列表中的游戏将直接启动',
                    style: TextStyle(
                        fontSize: GlassConstants.fontCaption,
                        color: AppTheme.getTextSecondary(context)
                            .withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            Switch(
              value: ref.watch(doubleClickLaunchProvider),
              onChanged: (value) async {
                ref.read(doubleClickLaunchProvider.notifier).state = value;
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool('double_click_launch', value);
              },
              activeColor: AppTheme.getPrimaryColor(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildGuideHotkeyEnabledSection() {
    return _buildSection(
      title: '注册全局攻略浮窗快捷键',
      icon: Icons.keyboard_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('全局启用攻略浮窗快捷键',
                      style: TextStyle(
                          fontSize: GlassConstants.fontBody,
                          color: AppTheme.getTextPrimary(context))),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '开启后，浮窗快捷键（默认 CTRL+1 开关、CTRL+2 置顶、CTRL+↑/↓ 滚动）在游戏或其他软件中同样生效；若与其他软件快捷键冲突可关闭。修改按键组合在 管理 → 攻略浮窗快捷键',
                    style: TextStyle(
                        fontSize: GlassConstants.fontCaption,
                        color: AppTheme.getTextSecondary(context)
                            .withValues(alpha: 0.6)),
                  ),
                ],
              ),
            ),
            Switch(
              value: _guideHotkeysEnabled,
              onChanged: (value) async {
                setState(() => _guideHotkeysEnabled = value);
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool(
                    GuideWindowService.hotkeysEnabledKey, value);
                await ref.read(guideWindowServiceProvider).registerHotkeys();
              },
              activeColor: AppTheme.getPrimaryColor(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildKeepPlayedSection() {
    return _buildSection(
      title: '已玩游戏保留库中',
      icon: Icons.library_books_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('已玩游戏保留在游戏库中',
                      style: TextStyle(
                          fontSize: GlassConstants.fontControl,
                          fontWeight: AppTypography.medium,
                          color: AppTheme.getTextPrimary(context))),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '开启后，玩过的游戏同时在"游戏"页面和"已玩"页面显示，并在游戏左上角标记"玩过"',
                    style: TextStyle(
                        fontSize: GlassConstants.fontSmall,
                        color: AppTheme.getTextSecondary(context)
                            .withValues(alpha: 0.7)),
                  ),
                ],
              ),
            ),
            Switch(
              value: _keepPlayedInGames,
              onChanged: (value) async {
                setState(() => _keepPlayedInGames = value);
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool(AppSettings.keepPlayedInGamesKey, value);
                ref.invalidate(allGamesProvider);

                // 如果关闭"已玩保留库中"，检查游戏页面的排序模式
                if (!value) {
                  final gameSortMode =
                      prefs.getString('game_list_sort_mode_games');
                  if (gameSortMode != null) {
                    final sortMode = SortMode.values.firstWhere(
                      (m) => m.name == gameSortMode,
                      orElse: () => SortMode.addedTimeDesc,
                    );
                    // 如果当前排序是游玩时间或游玩时长，重置为添加时间
                    if (sortMode == SortMode.lastPlayedTimeDesc ||
                        sortMode == SortMode.lastPlayedTimeAsc ||
                        sortMode == SortMode.playDurationDesc ||
                        sortMode == SortMode.playDurationAsc) {
                      await prefs.setString('game_list_sort_mode_games',
                          SortMode.addedTimeDesc.name);
                    }
                  }
                }
              },
              activeColor: AppTheme.getPrimaryColor(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFavoriteFirstSection() {
    return _buildSection(
      title: '收藏游戏优先排序',
      icon: Icons.favorite_border,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('收藏游戏优先显示',
                      style: TextStyle(
                          fontSize: GlassConstants.fontControl,
                          fontWeight: AppTypography.medium,
                          color: AppTheme.getTextPrimary(context))),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '开启后，收藏的游戏会优先排在列表顶部',
                    style: TextStyle(
                        fontSize: GlassConstants.fontSmall,
                        color: AppTheme.getTextSecondary(context)
                            .withValues(alpha: 0.7)),
                  ),
                ],
              ),
            ),
            Switch(
              value: _favoriteFirst,
              onChanged: (value) async {
                setState(() => _favoriteFirst = value);
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool(AppSettings.favoriteFirstKey, value);
              },
              activeColor: AppTheme.getPrimaryColor(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildScrapeModeConfigSection() {
    return _buildSection(
      title: '刮削移动与重命名管理',
      icon: Icons.description_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Text('为每种刮削模式独立设置重命名和移动行为',
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context))),
          action: ElevatedButton.icon(
            onPressed: () => showAppDialog(
              context: context,
              builder: (_) => const ScrapeModeConfigDialog(),
            ).then((_) => _markItem('刮削行为管理')),
            icon: const Icon(Icons.settings, size: GlassConstants.iconAction),
            label: const Text('打开刮削行为管理'),
            style: AppButtonStyles.tinted(context),
          ),
        ),
      ],
    );
  }

  Widget _buildRenameManagerSection() {
    return _buildSection(
      title: '重命名规则管理',
      icon: Icons.drive_file_rename_outline,
      children: [
        _buildPromptActionRow(
          prompt: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '配置游戏文件夹重命名规则，控制标记通关时备份文件夹的命名格式。',
                style: TextStyle(
                    fontSize: GlassConstants.fontBody,
                    color: AppTheme.getTextSecondary(context)),
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text(
                '当前规则：启用的项将按顺序组合，包裹符号会添加到内容两侧。',
                style: TextStyle(
                    fontSize: GlassConstants.fontBody,
                    color: AppTheme.getTextSecondary(context)),
              ),
            ],
          ),
          action: ElevatedButton.icon(
            onPressed: _showRenameManager,
            icon: const Icon(Icons.settings, size: GlassConstants.iconAction),
            label: const Text('打开重命名规则管理'),
            style: AppButtonStyles.tinted(context),
          ),
        ),
      ],
    );
  }

  void _showRenameManager() {
    showAppDialog<bool>(
      context: context,
      builder: (context) => const RenameManagerDialog(),
    ).then((_) => _markItem('重命名规则管理'));
  }

  Widget _buildGuideHotkeySection() {
    return _buildSection(
      title: '攻略浮窗快捷键',
      icon: Icons.keyboard_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Text(
            '自定义攻略浮窗的全局快捷键，游戏中也可使用。默认：CTRL+1 开启/关闭，CTRL+2 置顶，CTRL+↑/↓ 滚动。',
            style: TextStyle(
                fontSize: GlassConstants.fontBody,
                color: AppTheme.getTextSecondary(context)),
          ),
          action: ElevatedButton.icon(
            onPressed: _showGuideHotkeyManager,
            icon: const Icon(Icons.settings, size: GlassConstants.iconAction),
            label: const Text('打开快捷键设置'),
            style: AppButtonStyles.tinted(context),
          ),
        ),
      ],
    );
  }

  void _showGuideHotkeyManager() {
    showAppDialog<bool>(
      context: context,
      builder: (context) => const GuideHotkeyDialog(),
    ).then((_) => _markItem('攻略浮窗快捷键'));
  }

  Widget _buildProxySection() {
    final modes = Wrap(
      spacing: GlassConstants.spacingSmall,
      runSpacing: GlassConstants.spacingSmall,
      children: [
        for (final mode in const {
          'none': '不使用代理',
          'system': '使用系统代理',
          'custom': '自定义代理'
        }.entries)
          SizedBox(
              height: AppControlMetrics.height(context),
              child: GlassChip(
                  label: mode.value,
                  isSelected: _proxyMode == mode.key,
                  onTap: () => setState(() {
                        if (_proxyMode != mode.key) _proxyTestResult = null;
                        _proxyMode = mode.key;
                      }))),
      ],
    );
    final testControls = AppControlRow(
      children: [
        Expanded(
            child: TextField(
          key: const ValueKey('proxy-test-address'),
          controller: _proxyTestUrlController,
          onChanged: _clearProxyResult,
          textAlignVertical: TextAlignVertical.center,
          style: AppTypography.control(context),
          decoration:
              const InputDecoration(hintText: '默认: Google（www.google.com）'),
        )),
        const SizedBox(width: GlassConstants.spacingSmall),
        ElevatedButton.icon(
          key: const ValueKey('proxy-test-button'),
          onPressed: _isTestingProxy ? null : _testProxy,
          icon: _isTestingProxy
              ? SizedBox.square(
                  dimension: GlassConstants.iconAction,
                  child: AppProgressIndicator(
                      strokeWidth: GlassConstants.spacingMicro,
                      color: AppTheme.getTextColorOnPrimary(context)))
              : const Icon(Icons.network_check,
                  size: GlassConstants.iconAction),
          label: const Text('测试连接'),
        ),
      ],
    );
    return _buildSection(
      title: '网络代理设置',
      icon: Icons.language,
      children: [
        LayoutBuilder(builder: (context, constraints) {
          final scale = MediaQuery.textScalerOf(context)
                  .scale(GlassConstants.fontControl) /
              GlassConstants.fontControl;
          if (constraints.maxWidth <
              LayoutConstants.gameListToolbarCompactWidth * scale) {
            return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  modes,
                  const SizedBox(height: GlassConstants.spacingSmall),
                  testControls,
                ]);
          }
          return Row(children: [
            modes,
            const SizedBox(width: GlassConstants.spacingCompact),
            Expanded(child: testControls),
          ]);
        }),
        if (_proxyTestResult != null)
          Padding(
            padding: const EdgeInsets.only(top: GlassConstants.spacingSmall),
            child: Text(
              _proxyTestResult!,
              style: TextStyle(
                color: _proxyTestResult!.contains('成功')
                    ? AppTheme.successColor
                    : AppTheme.errorColor,
                fontSize: GlassConstants.fontBody,
              ),
            ),
          ),
        if (_proxyMode == 'custom') ...[
          const SizedBox(height: GlassConstants.spacingMedium),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('代理地址',
                  style: TextStyle(
                      color: AppTheme.getTextSecondary(context),
                      fontSize: GlassConstants.fontBody)),
              const SizedBox(height: GlassConstants.spacingSmall),
              TextField(
                key: const ValueKey('proxy-address'),
                controller: _proxyUrlController,
                onChanged: _clearProxyResult,
                style: TextStyle(
                    color: AppTheme.getTextPrimary(context),
                    fontSize: GlassConstants.fontControl),
                decoration: InputDecoration(
                  hintText: '例如: 127.0.0.1:7890',
                  hintStyle: TextStyle(
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.5)),
                  filled: true,
                  fillColor: AppTheme.getInputFillColor(context),
                  border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.2))),
                  enabledBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.2))),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: GlassConstants.spacingMedium,
                      vertical: GlassConstants.spacingCompact),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildForumDomainSection() {
    return _buildSection(
      title: '论坛自定义域名',
      icon: Icons.language,
      children: [
        Text(
          '自定义论坛域名，修改后搜索和刮削将使用新域名访问对应论坛',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context),
              fontSize: GlassConstants.fontBody),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildDomainInput(
          label: 'ACG嘤嘤怪',
          controller: _domainAcgyingController,
          hint: '默认: acgyyg.ru',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildDomainInput(
          label: '飞雪ACG',
          controller: _domainFeixueController,
          hint: '默认: feixueacg.org',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildDomainInput(
          label: '维咔ACG',
          controller: _domainVikacgController,
          hint: '默认: vikacg.com',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _build2dfanDomainInput(),
      ],
    );
  }

  Widget _build2dfanDomainInput() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('2DFan',
            style: TextStyle(
                color: AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontBody,
                fontWeight: AppTypography.medium)),
        const SizedBox(height: GlassConstants.spacingTight),
        AppControlRow(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('domain-2dfan-input'),
                controller: _domain2dfanController,
                textAlignVertical: TextAlignVertical.center,
                style: AppTypography.control(context),
                decoration: InputDecoration(
                  hintText: '默认: 留空自动检测',
                  hintStyle: TextStyle(
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.4),
                      fontSize: GlassConstants.fontCaption),
                  filled: true,
                  fillColor: AppTheme.getInputFillColor(context),
                  border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.2))),
                  enabledBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.2))),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: GlassConstants.spacingMedium,
                      vertical: GlassConstants.spacingSmall),
                ),
              ),
            ),
            const SizedBox(width: GlassConstants.spacingSmall),
            SizedBox(
              height: AppControlMetrics.height(context),
              child: ElevatedButton.icon(
                key: const ValueKey('domain-2dfan-detect'),
                onPressed: _isDetecting2dfanDomain ? null : _detect2dfanDomain,
                icon: _isDetecting2dfanDomain
                    ? SizedBox(
                        width: GlassConstants.iconSmall,
                        height: GlassConstants.iconSmall,
                        child: AppProgressIndicator(
                            strokeWidth: 2,
                            color: AppTheme.getPrimaryColor(context)))
                    : const Icon(Icons.search, size: GlassConstants.iconSmall),
                label: Text(_isDetecting2dfanDomain ? '检测中...' : '检测可用域名',
                    style: const TextStyle(fontSize: GlassConstants.fontSmall)),
                style: AppButtonStyles.tinted(context),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _detect2dfanDomain() async {
    final input = _domain2dfanController.text;
    setState(() => _isDetecting2dfanDomain = true);
    try {
      final service = ref.read(fan2dServiceProvider);
      final domain = await service.detectAndSaveDomain();
      if (mounted) {
        _savedDraft['domain_2dfan'] = domain;
        if (_domain2dfanController.text == input) {
          _domain2dfanController.text = domain;
        }
        AppTheme.showGlassToast(context,
            message: '检测成功: $domain',
            icon: Icons.check_circle,
            iconColor: AppTheme.successColor);
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('SettingsUI', '操作失败', e, stackTrace);
      if (mounted)
        AppTheme.showGlassToast(context,
            message: '检测失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
    } finally {
      if (mounted) setState(() => _isDetecting2dfanDomain = false);
    }
  }

  Widget _buildDomainInput({
    required String label,
    required TextEditingController controller,
    required String hint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                color: AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontBody,
                fontWeight: AppTypography.medium)),
        const SizedBox(height: GlassConstants.spacingTight),
        TextField(
          controller: controller,
          style: TextStyle(
              fontSize: GlassConstants.fontSmall,
              color: AppTheme.getTextPrimary(context)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.4),
                fontSize: GlassConstants.fontCaption),
            filled: true,
            fillColor: AppTheme.getInputFillColor(context),
            border: OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusMedium),
                borderSide: BorderSide(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.2))),
            enabledBorder: OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusMedium),
                borderSide: BorderSide(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.2))),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingMedium,
                vertical: GlassConstants.spacingInline),
          ),
        ),
      ],
    );
  }

  Widget _buildCookieSection() {
    return _buildSection(
      title: 'Cookie 设置',
      icon: Icons.cookie_outlined,
      children: [
        Text(
          '部分网站需要登录才能查看内容，请从浏览器中复制 Cookie 粘贴到对应网站的输入框中',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context),
              fontSize: GlassConstants.fontBody),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildCookieInput(
          label: 'ACG嘤嘤怪',
          controller: _cookieAcgyingController,
          hint: '登录 acgyyg.ru 后复制 Cookie',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildCookieInput(
          label: '飞雪ACG',
          controller: _cookieFeixueController,
          hint: '登录 feixueacg.org 后复制 Cookie',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildCookieInput(
          label: '维咔ACG - Authorization',
          controller: _cookieVikacgController,
          hint: '输入 Authorization Token（如 Bearer xxx）',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildCookieInput(
          label: 'pilipili',
          controller: _cookiePilipiliController,
          hint: '去隐私模式或者换一个浏览器在B站登录账号 复制 Cookie（确保包含了buvid3，后续不要去打开这个网页避免刷新失效）',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildCookieInput(
          label: '2DFan (fan2d.top / 2dfan.com)',
          controller: _cookie2dfanController,
          hint: '登录 2DFan 后复制 Cookie',
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildCookieInput(
          label: 'DLsite',
          controller: _cookieDlsiteController,
          hint: '登录 www.dlsite.com 后复制作品页请求的 Cookie',
        ),
        const SizedBox(height: GlassConstants.spacingTight),
        Text(
          '保存后，DLsite 搜索、刮削和图片下载会携带登录态，用于获取用户限定作品的完整内容。Cookie 过期后请重新复制。',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context),
              fontSize: GlassConstants.fontCaption),
        ),
        const SizedBox(height: GlassConstants.spacingSmall),
        Text(
          '通用Cookie 获取方法：浏览器按F12 → Network → 刷新页面 → 点击域名下的请求 → 复制Request Headers中的Cookie值',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context).withValues(alpha: 0.5),
              fontSize: GlassConstants.fontCaption),
        ),
        const SizedBox(height: GlassConstants.spacingTiny),
        Text(
          '维咔ACG Authorization 获取方法：浏览器按F12 → Network → 点击任意请求 → 复制Request Headers中的Authorization值',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context).withValues(alpha: 0.5),
              fontSize: GlassConstants.fontCaption),
        ),
      ],
    );
  }

  Widget _buildCookieInput({
    required String label,
    required TextEditingController controller,
    required String hint,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                color: AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontBody,
                fontWeight: AppTypography.medium)),
        const SizedBox(height: GlassConstants.spacingTight),
        TextField(
          controller: controller,
          maxLines: 2,
          style: TextStyle(
              fontSize: GlassConstants.fontSmall,
              color: AppTheme.getTextPrimary(context)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.4),
                fontSize: GlassConstants.fontCaption),
            filled: true,
            fillColor: AppTheme.getInputFillColor(context),
            border: OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusMedium),
                borderSide: BorderSide(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.2))),
            enabledBorder: OutlineInputBorder(
                borderRadius:
                    BorderRadius.circular(GlassConstants.radiusMedium),
                borderSide: BorderSide(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.2))),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingMedium,
                vertical: GlassConstants.spacingInline),
          ),
        ),
      ],
    );
  }

  Widget _buildXpathSection() {
    return _buildSection(
      title: '自定义解析器 (XPath)',
      icon: Icons.code_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '当内置解析器无法覆盖新站点时，可通过配置 XPath 来实现自定义解析',
                style: TextStyle(
                    color: AppTheme.getTextSecondary(context),
                    fontSize: GlassConstants.fontBody),
              ),
              const SizedBox(height: GlassConstants.spacingTiny),
              Text(
                '在浏览器中按 F12 打开开发者工具，右键元素 → Copy → Copy XPath 即可获取',
                style: TextStyle(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.6),
                    fontSize: GlassConstants.fontCaption),
              ),
              const SizedBox(height: GlassConstants.spacingTiny),
              Text(
                '一般站点只需要填写域名、标题Xpath、内容Xpath即可，刮削不到图片时再补充cookie',
                style: TextStyle(
                    color: AppTheme.getTextSecondary(context)
                        .withValues(alpha: 0.6),
                    fontSize: GlassConstants.fontCaption),
              ),
            ],
          ),
          action: OutlinedButton.icon(
            onPressed: _addXpathConfig,
            icon: const Icon(Icons.add, size: GlassConstants.iconSmall),
            label: const Text('添加站点'),
            style: AppButtonStyles.outline(),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        if (_xpathConfigs.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(
                vertical: GlassConstants.spacingLarge),
            alignment: Alignment.center,
            child: Text(
              '暂无自定义解析器配置',
              style: TextStyle(
                  color:
                      AppTheme.getTextSecondary(context).withValues(alpha: 0.4),
                  fontSize: GlassConstants.fontBody),
            ),
          ),
        ..._xpathConfigs.asMap().entries.map((entry) {
          final idx = entry.key;
          final cfg = entry.value;
          return _buildXpathConfigCard(idx, cfg);
        }),
      ],
    );
  }

  Widget _buildXpathConfigCard(int index, Map<String, String> cfg) {
    final domain = cfg['domain'] ?? '';
    final name = cfg['name'] ?? '';
    final fields = [
      MapEntry('title', '标题'),
      MapEntry('cookie', 'Cookie'),
      MapEntry('description', '内容/介绍'),
      MapEntry('images', '图片'),
      MapEntry('downloadLinks', '下载链接'),
      MapEntry('tags', '标签'),
      MapEntry('signUnzipCode', '签名/解压码'),
      MapEntry('version', '版本'),
      MapEntry('changelog', '更新日志'),
      MapEntry('features', '游戏特点'),
    ];

    return GlassContainer(
      margin: const EdgeInsets.only(bottom: GlassConstants.spacingCompact),
      color: AppTheme.getCardDefaultColor(context),
      enableBlur: false,
      border: Border.all(
          color: AppTheme.getBorderColor(context).withValues(alpha: 0.3)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                GlassConstants.spacingMedium,
                GlassConstants.spacingCompact,
                GlassConstants.spacingSmall,
                GlassConstants.spacingSmall),
            child: Row(
              children: [
                Icon(Icons.language,
                    size: GlassConstants.iconSmall,
                    color: AppTheme.getPrimaryColor(context)),
                const SizedBox(width: GlassConstants.spacingSmall),
                Expanded(
                  child: Text(
                    name.isNotEmpty ? '$name ($domain)' : domain,
                    style: TextStyle(
                        fontSize: GlassConstants.fontControl,
                        fontWeight: AppTypography.semibold,
                        color: AppTheme.getTextPrimary(context)),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.edit_outlined,
                      size: GlassConstants.iconSmall),
                  color: AppTheme.getPrimaryColor(context),
                  tooltip: '编辑',
                  onPressed: () => _editXpathConfig(index),
                ),
                IconButton(
                  icon: const Icon(Icons.delete_outline,
                      size: GlassConstants.iconSmall),
                  color: AppTheme.errorColor,
                  tooltip: '删除',
                  onPressed: () => _removeXpathConfig(index),
                ),
              ],
            ),
          ),
          ...fields.map((f) {
            final value = cfg[f.key];
            if (value == null || value.isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.fromLTRB(
                  GlassConstants.spacingMedium,
                  GlassConstants.spacingMicro,
                  GlassConstants.spacingMedium,
                  GlassConstants.spacingMicro),
              child: Row(
                children: [
                  SizedBox(
                    width: 80,
                    child: Text(
                      f.value,
                      style: TextStyle(
                          fontSize: GlassConstants.fontCaption,
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.7)),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      style: TextStyle(
                        fontSize: GlassConstants.fontCaption,
                        color: AppTheme.getTextPrimary(context),
                      ),
                      overflow: TextOverflow.ellipsis,
                      maxLines: 1,
                    ),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: GlassConstants.spacingSmall),
        ],
      ),
    );
  }

  void _addXpathConfig() {
    showGlassDialog(
      context: context,
      child: _XpathConfigDialog(
        onSave: (config) {
          setState(() {
            _xpathConfigs.add(config);
          });
          _saveXpathConfigs();
        },
      ),
    );
  }

  void _editXpathConfig(int index) {
    showGlassDialog(
      context: context,
      child: _XpathConfigDialog(
        initialConfig: _xpathConfigs[index],
        onSave: (config) {
          setState(() {
            _xpathConfigs[index] = config;
          });
          _saveXpathConfigs();
        },
      ),
    );
  }

  void _removeXpathConfig(int index) {
    setState(() {
      _xpathConfigs.removeAt(index);
    });
    _saveXpathConfigs();
  }

  Widget _buildNoImageModeSection() {
    return _buildSection(
      title: '无图模式',
      icon: Icons.image_not_supported_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('开启无图模式',
                      style: TextStyle(
                          fontSize: GlassConstants.fontControl,
                          fontWeight: AppTypography.medium,
                          color: AppTheme.getTextPrimary(context))),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '开启后，游戏列表中的海报图片将不再显示，但详情页仍可正常查看图片',
                    style: TextStyle(
                        fontSize: GlassConstants.fontSmall,
                        color: AppTheme.getTextSecondary(context)
                            .withValues(alpha: 0.7)),
                  ),
                ],
              ),
            ),
            Switch(
              value: _noImageMode,
              onChanged: (value) async {
                setState(() => _noImageMode = value);
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool(AppSettings.noImageModeKey, value);
                ref.read(noImageModeProvider.notifier).state = value;
              },
              activeColor: AppTheme.getPrimaryColor(context),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCoverQualitySection() {
    return _buildSection(
      title: '封面画质',
      icon: Icons.photo_size_select_large_outlined,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('节省封面内存',
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  color: AppTheme.getTextPrimary(context))),
          subtitle: Text(
            '默认关闭，使用原图清晰度。开启后降低列表和海报封面的分辨率，减少内存占用。切换立即生效，原图片文件保持不变。',
            style: TextStyle(
                fontSize: GlassConstants.fontSmall,
                color: AppTheme.getTextSecondary(context)),
          ),
          activeThumbColor: AppTheme.getPrimaryColor(context),
          value: ref.watch(coverMemorySavingProvider),
          onChanged: (value) async {
            final prefs = ref.read(sharedPreferencesProvider);
            ref.read(coverMemorySavingProvider.notifier).state = value;
            await prefs.setBool(AppSettings.coverMemorySavingKey, value);
            await prefs.flush();
          },
        ),
      ],
    );
  }

  Widget _buildReduceMotionSection() {
    return _buildSection(
      title: '减弱动效',
      icon: Icons.motion_photos_off_outlined,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('减弱界面动效',
              style: TextStyle(
                  fontSize: GlassConstants.fontControl,
                  color: AppTheme.getTextPrimary(context))),
          subtitle: Text(
            '关闭弹窗、页面和图片的过渡动画。',
            style: TextStyle(
                fontSize: GlassConstants.fontSmall,
                color: AppTheme.getTextSecondary(context)),
          ),
          activeThumbColor: AppTheme.getPrimaryColor(context),
          value: ref.watch(reduceMotionProvider),
          onChanged: (value) async {
            ref.read(reduceMotionProvider.notifier).state = value;
            final prefs = ref.read(sharedPreferencesProvider);
            await prefs.setBool(AppSettings.reduceMotionKey, value);
            await prefs.flush();
            await ref.read(guideWindowServiceProvider).setReduceMotion(value);
          },
        ),
      ],
    );
  }

  Widget _buildFontSection() {
    return _buildSection(
      title: '字体设置',
      icon: Icons.font_download_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Text(
            '字体',
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontBody),
          ),
          action: AppDropdown<String>(
            value: _selectedFont,
            isExpanded: true,
            textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontControl,
                  fontFamily: _selectedFont.isEmpty
                      ? AppTypography.family
                      : _selectedFont,
                ),
            items: [
              const DropdownMenuItem(
                value: '',
                child: Text('默认 (${AppTypography.family})'),
              ),
              const DropdownMenuItem(
                value: AppTypography.bundledFamily,
                child: Text(
                  AppTypography.bundledFamily,
                  style: AppTypography.bundledPreview,
                ),
              ),
              ..._getCustomFontItems(),
            ],
            onChanged: (v) => setState(() => _selectedFont = v ?? ''),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildPromptActionRow(
          prompt: Text(
            '导入自定义 TTF 字体文件',
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontBody),
          ),
          action: OutlinedButton.icon(
            onPressed: _importFont,
            icon: const Icon(Icons.upload_file, size: GlassConstants.iconSmall),
            label: const Text('导入 TTF 字体'),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildFontSizeControl(
            '字号', _fontSize, (value) => setState(() => _fontSize = value)),
        const SizedBox(height: GlassConstants.spacingSmall),
        Container(
          padding: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingCompact,
              vertical: GlassConstants.spacingSmall),
          decoration: BoxDecoration(
            color: AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(GlassConstants.radiusCompact),
          ),
          child: Text(
            '预览 AaBbCc 中文 123',
            style: AppTypography.preview(
              _selectedFont,
              _fontSize,
              AppTheme.getTextPrimary(context),
            ),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildFontSizeControl('详情页文章字号', _detailFontSize,
            (value) => setState(() => _detailFontSize = value)),
        const SizedBox(height: GlassConstants.spacingSmall),
        Container(
          padding: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingCompact,
              vertical: GlassConstants.spacingSmall),
          decoration: BoxDecoration(
            color: AppTheme.getBackgroundColor(context).withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(GlassConstants.radiusCompact),
          ),
          child: Text(
            '预览 AaBbCc 中文 123',
            style: AppTypography.preview(
              _selectedFont,
              _detailFontSize,
              AppTheme.getTextPrimary(context),
            ),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingSmall),
        Text(
          '选择后需点击"保存"并重启应用生效',
          style: TextStyle(
              color: AppTheme.getTextSecondary(context).withValues(alpha: 0.6),
              fontSize: GlassConstants.fontCaption),
        ),
      ],
    );
  }

  Widget _buildFontSizeControl(
      String title, double value, ValueChanged<double> change) {
    final primary = AppTheme.getPrimaryColor(context);
    final secondary = AppTheme.getTextSecondary(context);
    final label = '${value.toStringAsFixed(1)} px';
    final caption = Wrap(
      spacing: GlassConstants.spacingMedium,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(title,
            style:
                TextStyle(color: secondary, fontSize: GlassConstants.fontBody)),
        Container(
          padding: const EdgeInsets.symmetric(
              horizontal: GlassConstants.spacingCompact,
              vertical: GlassConstants.spacingTight),
          decoration: BoxDecoration(
              color: primary.withValues(alpha: 0.15),
              borderRadius:
                  BorderRadius.circular(GlassConstants.radiusCompact)),
          child: Text(label,
              style: AppTypography.control(context).copyWith(
                  color: primary, fontWeight: AppTypography.semibold)),
        ),
      ],
    );
    final controls = Row(children: [
      IconButton(
          tooltip: '减小字号',
          color: secondary,
          icon: const Icon(Icons.remove, size: GlassConstants.iconAction),
          onPressed:
              value > 10 ? () => change((value - 0.5).clamp(10, 24)) : null),
      Expanded(
          child: Slider(
              value: value,
              min: 10,
              max: 24,
              divisions: 28,
              label: label,
              onChanged: change,
              activeColor: primary,
              inactiveColor: secondary.withValues(alpha: 0.2))),
      IconButton(
          tooltip: '增大字号',
          color: secondary,
          icon: const Icon(Icons.add, size: GlassConstants.iconAction),
          onPressed:
              value < 24 ? () => change((value + 0.5).clamp(10, 24)) : null),
    ]);
    return LayoutBuilder(builder: (context, constraints) {
      final scale =
          MediaQuery.textScalerOf(context).scale(GlassConstants.fontControl) /
              GlassConstants.fontControl;
      if (constraints.maxWidth < LayoutConstants.formCompactWidth * scale) {
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          caption,
          controls,
        ]);
      }
      return Row(children: [
        caption,
        const SizedBox(width: GlassConstants.spacingMedium),
        Expanded(child: controls)
      ]);
    });
  }

  List<DropdownMenuItem<String>> _getCustomFontItems() {
    final prefs = ref.read(sharedPreferencesProvider);
    final existingFonts = prefs.getString('custom_fonts') ?? '';
    final names = existingFonts
        .split(',')
        .where((value) => value.isNotEmpty)
        .map((fontPath) => fontPath
            .split(RegExp(r'[/\\]'))
            .last
            .replaceAll(RegExp(r'\.ttf$', caseSensitive: false), ''))
        .toSet();
    if (_selectedFont.isNotEmpty) names.add(_selectedFont);
    names.remove(AppTypography.bundledFamily);
    return names.map((fontName) {
      return DropdownMenuItem(
        value: fontName,
        child: Text(fontName,
            style: const TextStyle(fontSize: GlassConstants.fontControl)),
      );
    }).toList();
  }

  Future<void> _importFont() async {
    final result = await FilePicker.pickFiles(
      dialogTitle: '选择 TTF 字体文件',
      type: FileType.custom,
      allowedExtensions: ['ttf'],
    );

    if (result == null || result.files.isEmpty) return;

    final file = File(result.files.first.path!);
    final fileName = result.files.first.name;

    final fontsDir =
        Directory('${await AppPaths.rootDir}${Platform.pathSeparator}fonts');
    if (!await fontsDir.exists()) {
      await fontsDir.create(recursive: true);
    }

    final targetPath = '${fontsDir.path}${Platform.pathSeparator}$fileName';
    await file.copy(targetPath);

    final fontName =
        fileName.replaceAll(RegExp(r'\.ttf$', caseSensitive: false), '');

    final prefs = ref.read(sharedPreferencesProvider);
    final existingFonts = prefs.getString('custom_fonts') ?? '';
    final fonts = existingFonts.isEmpty ? <String>[] : existingFonts.split(',');
    if (!fonts.contains(targetPath)) {
      fonts.add(targetPath);
      await prefs.setString('custom_fonts', fonts.join(','));
    }

    if (!mounted) return;
    setState(() {
      _selectedFont = fontName;
    });

    if (mounted) {
      AppTheme.showGlassToast(context,
          message: '字体 "$fontName" 已导入，保存设置后重启应用生效');
    }
  }

  Widget _buildContextMenuSection() {
    return _buildSection(
      title: '右键菜单管理',
      icon: Icons.menu,
      children: [
        _buildPromptActionRow(
          prompt: Text('管理游戏列表右键菜单中显示的选项',
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context))),
          action: ElevatedButton.icon(
            onPressed: _showContextMenuManager,
            icon: const Icon(Icons.settings, size: GlassConstants.iconAction),
            label: const Text('打开菜单管理'),
            style: AppButtonStyles.tinted(context),
          ),
        ),
      ],
    );
  }

  void _setPosterPreviewFromRatio(double ratio) {
    final normalized = AppSettings.normalizePosterCoverAspectRatio(ratio);
    var width = 180.0;
    var height = width / normalized;
    if (height > 160) {
      height = 160;
      width = height * normalized;
    }
    _customPosterPreviewWidth =
        width.clamp(_posterPreviewMinWidth, _posterPreviewMaxWidth);
    _customPosterPreviewHeight =
        height.clamp(_posterPreviewMinHeight, _posterPreviewMaxHeight);
  }

  Future<void> _applyPosterCoverAspectRatio(double ratio) async {
    final normalized = AppSettings.normalizePosterCoverAspectRatio(ratio);
    setState(() => _setPosterPreviewFromRatio(normalized));
    ref.read(posterCoverAspectRatioProvider.notifier).state = normalized;
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setDouble(AppSettings.posterCoverAspectRatioKey, normalized);
    await prefs.flush();
  }

  void _resizePosterPreview({
    required Offset delta,
    required bool adjustWidth,
    required bool adjustHeight,
  }) {
    var width = _customPosterPreviewWidth;
    var height = _customPosterPreviewHeight;

    if (adjustWidth) {
      width = (width + delta.dx)
          .clamp(_posterPreviewMinWidth, _posterPreviewMaxWidth);
    }
    if (adjustHeight) {
      height = (height + delta.dy)
          .clamp(_posterPreviewMinHeight, _posterPreviewMaxHeight);
    }

    final rawRatio = width / height;
    if (rawRatio < AppSettings.minPosterCoverAspectRatio) {
      width = height * AppSettings.minPosterCoverAspectRatio;
    } else if (rawRatio > AppSettings.maxPosterCoverAspectRatio) {
      height = width / AppSettings.maxPosterCoverAspectRatio;
    }

    final ratio = AppSettings.normalizePosterCoverAspectRatio(width / height);
    setState(() {
      _customPosterPreviewWidth = width;
      _customPosterPreviewHeight = height;
    });
    ref.read(posterCoverAspectRatioProvider.notifier).state = ratio;
  }

  Future<void> _persistCustomPosterCoverAspectRatio() async {
    final ratio = AppSettings.normalizePosterCoverAspectRatio(
      _customPosterPreviewWidth / _customPosterPreviewHeight,
    );
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setDouble(AppSettings.posterCoverAspectRatioKey, ratio);
    await prefs.flush();
  }

  Widget _buildPosterCoverAspectRatioSection() {
    const presets = <String, double>{
      '4:3': 4 / 3,
      '16:9': 16 / 9,
      '9:16': 9 / 16,
      '3:4': 3 / 4,
    };
    final ratio = ref.watch(posterCoverAspectRatioProvider);
    final primaryColor = AppTheme.getPrimaryColor(context);
    final borderColor = AppTheme.getBorderColor(context);
    final surfaceColor = AppTheme.getSurfaceColor(context);

    Widget dragHandle({
      required MouseCursor cursor,
      required GestureDragUpdateCallback onPanUpdate,
      required GestureDragEndCallback onPanEnd,
      double? width,
      double? height,
    }) {
      return MouseRegion(
        cursor: cursor,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanUpdate: onPanUpdate,
          onPanEnd: onPanEnd,
          child: SizedBox(width: width, height: height),
        ),
      );
    }

    return _buildSection(
      title: '封面比例管理',
      icon: Icons.aspect_ratio,
      children: [
        _buildPromptActionRow(
          prompt: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '仅调整海报网格的封面宽高比；卡片宽度仍由列数控制，标题区域高度保持不变。',
                style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context),
                ),
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text(
                '可调范围：0.5–2.0。默认 16:9 与当前海报布局一致。',
                style: TextStyle(
                  color: AppTheme.getTextSecondary(context),
                  fontSize: GlassConstants.fontSmall,
                ),
              ),
            ],
          ),
          action: Wrap(
            alignment: WrapAlignment.end,
            spacing: GlassConstants.spacingSmall,
            runSpacing: GlassConstants.spacingSmall,
            children: presets.entries.map((entry) {
              final selected = (ratio - entry.value).abs() < 0.001;
              return ChoiceChip(
                label: Text(entry.key),
                selected: selected,
                onSelected: (_) => _applyPosterCoverAspectRatio(entry.value),
                backgroundColor: surfaceColor.withValues(alpha: 0.35),
                selectedColor: primaryColor.withValues(alpha: 0.18),
                side: BorderSide(
                  color: selected
                      ? primaryColor.withValues(alpha: 0.55)
                      : borderColor.withValues(alpha: 0.35),
                ),
                labelStyle: TextStyle(
                  color: selected
                      ? primaryColor
                      : AppTheme.getTextPrimary(context),
                  fontWeight:
                      selected ? AppTypography.semibold : AppTypography.regular,
                ),
                showCheckmark: false,
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: GlassConstants.spacingComfortable),
        _buildPromptActionRow(
          prompt: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '自定义拖动',
                style: TextStyle(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontControl,
                  fontWeight: AppTypography.semibold,
                ),
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text(
                '拖动右边缘调整宽度，拖动下边缘调整高度，拖动右下角可同时调整。',
                style: TextStyle(
                  color: AppTheme.getTextSecondary(context),
                  fontSize: GlassConstants.fontSmall,
                ),
              ),
              const SizedBox(height: GlassConstants.spacingSmall),
              Text(
                '${ratio.toStringAsFixed(3)} : 1',
                style: TextStyle(
                  color: primaryColor,
                  fontSize: GlassConstants.fontBody,
                  fontWeight: AppTypography.semibold,
                ),
              ),
            ],
          ),
          action: Container(
            width: double.infinity,
            constraints: const BoxConstraints(minHeight: 240),
            padding: const EdgeInsets.all(GlassConstants.spacingSection),
            decoration: BoxDecoration(
              color: surfaceColor.withValues(alpha: 0.25),
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              border: Border.all(color: borderColor.withValues(alpha: 0.3)),
            ),
            child: Center(
              child: SizedBox(
                width: _customPosterPreviewWidth,
                height: _customPosterPreviewHeight,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned.fill(
                      child: Container(
                        decoration: BoxDecoration(
                          color: primaryColor.withValues(alpha: 0.12),
                          borderRadius:
                              BorderRadius.circular(GlassConstants.radiusSmall),
                          border: Border.all(
                            color: primaryColor.withValues(alpha: 0.55),
                            width: 1.5,
                          ),
                        ),
                        child: Center(
                          child: Icon(
                            Icons.image_outlined,
                            size: GlassConstants.iconAbout,
                            color: primaryColor.withValues(alpha: 0.75),
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      right: -6,
                      top: 14,
                      bottom: 14,
                      child: dragHandle(
                        cursor: SystemMouseCursors.resizeLeftRight,
                        width: 12,
                        onPanUpdate: (details) => _resizePosterPreview(
                          delta: details.delta,
                          adjustWidth: true,
                          adjustHeight: false,
                        ),
                        onPanEnd: (_) => _persistCustomPosterCoverAspectRatio(),
                      ),
                    ),
                    Positioned(
                      left: 14,
                      right: 14,
                      bottom: -6,
                      child: dragHandle(
                        cursor: SystemMouseCursors.resizeUpDown,
                        height: 12,
                        onPanUpdate: (details) => _resizePosterPreview(
                          delta: details.delta,
                          adjustWidth: false,
                          adjustHeight: true,
                        ),
                        onPanEnd: (_) => _persistCustomPosterCoverAspectRatio(),
                      ),
                    ),
                    Positioned(
                      right: -8,
                      bottom: -8,
                      child: MouseRegion(
                        cursor: SystemMouseCursors.resizeUpLeftDownRight,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanUpdate: (details) => _resizePosterPreview(
                            delta: details.delta,
                            adjustWidth: true,
                            adjustHeight: true,
                          ),
                          onPanEnd: (_) =>
                              _persistCustomPosterCoverAspectRatio(),
                          child: Container(
                            width: 16,
                            height: 16,
                            decoration: BoxDecoration(
                              color: primaryColor,
                              borderRadius: BorderRadius.circular(
                                  GlassConstants.radiusTiny),
                              border: Border.all(color: surfaceColor, width: 2),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBlacklistSection() {
    return _buildSection(
      title: '黑名单管理',
      icon: Icons.block,
      children: [
        _buildPromptActionRow(
          prompt: Text('管理扫描时忽略的游戏路径',
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context))),
          action: ElevatedButton.icon(
            onPressed: _showBlacklistDialog,
            icon: const Icon(Icons.edit, size: GlassConstants.iconAction),
            label: const Text('编辑黑名单'),
            style:
                AppButtonStyles.tinted(context, color: AppTheme.warningOrange),
          ),
        ),
      ],
    );
  }

  Widget _buildAppearanceSection() {
    final currentMode = ref.watch(themeModeProvider);

    return _buildSection(
      title: '外观设置',
      icon: Icons.palette_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('主题模式',
                      style: TextStyle(
                          fontSize: GlassConstants.fontControl,
                          fontWeight: AppTypography.medium,
                          color: AppTheme.getTextPrimary(context))),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '选择应用的外观主题',
                    style: TextStyle(
                        fontSize: GlassConstants.fontSmall,
                        color: AppTheme.getTextSecondary(context)
                            .withValues(alpha: 0.7)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: GlassConstants.spacingMedium),
            AppDropdown<AppThemeMode>(
              value: currentMode,
              textStyle: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: AppTheme.getTextPrimary(context),
                    fontSize: GlassConstants.fontControl,
                    fontFamily: _selectedFont.isEmpty ? null : _selectedFont,
                  ),
              items: AppThemeMode.values
                  .map((mode) => DropdownMenuItem(
                        value: mode,
                        child: Text(mode.label),
                      ))
                  .toList(),
              onChanged: (mode) {
                if (mode != null) {
                  ref.read(themeModeProvider.notifier).setMode(mode);
                }
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAboutSection() {
    return _buildSection(
      title: '关于',
      icon: Icons.info_outline,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('应用名称',
                      style: TextStyle(
                          color: AppTheme.getTextSecondary(context),
                          fontSize: GlassConstants.fontBody)),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  GestureDetector(
                    onTap: () async {
                      final uri = Uri.parse(
                          'https://github.com/LinYuanovo/HGame-Manager');
                      if (await canLaunchUrl(uri)) {
                        await launchUrl(uri,
                            mode: LaunchMode.externalApplication);
                      }
                    },
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      child: Text(
                        'HGame Manager',
                        style: TextStyle(
                          color: AppTheme.getPrimaryColor(context),
                          fontSize: GlassConstants.fontTitle,
                          fontWeight: AppTypography.semibold,
                          decoration: TextDecoration.underline,
                          decorationColor: AppTheme.getPrimaryColor(context)
                              .withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: GlassConstants.spacingXLarge),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('当前版本',
                    style: TextStyle(
                        color: AppTheme.getTextSecondary(context),
                        fontSize: GlassConstants.fontBody)),
                const SizedBox(height: GlassConstants.spacingTiny),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('v$appVersion',
                        style: TextStyle(
                            color: AppTheme.getTextPrimary(context),
                            fontSize: GlassConstants.fontTitle,
                            fontWeight: AppTypography.semibold)),
                  ],
                ),
              ],
            ),
            const SizedBox(width: GlassConstants.spacingXLarge),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('描述',
                    style: TextStyle(
                        color: AppTheme.getTextSecondary(context),
                        fontSize: GlassConstants.fontBody)),
                const SizedBox(height: GlassConstants.spacingTiny),
                Text('本地游戏管理工具',
                    style: TextStyle(
                        color: AppTheme.getTextPrimary(context),
                        fontSize: GlassConstants.fontControl)),
              ],
            ),
            const SizedBox(width: GlassConstants.spacingXLarge),
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('作者',
                    style: TextStyle(
                        color: AppTheme.getTextSecondary(context),
                        fontSize: GlassConstants.fontBody)),
                const SizedBox(height: GlassConstants.spacingTiny),
                GestureDetector(
                  onTap: () async {
                    final uri =
                        Uri.parse('https://space.bilibili.com/345721873');
                    if (await canLaunchUrl(uri)) {
                      await launchUrl(uri,
                          mode: LaunchMode.externalApplication);
                    }
                  },
                  child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: Text(
                      '临渊',
                      style: TextStyle(
                        color: AppTheme.getPrimaryColor(context),
                        fontSize: GlassConstants.fontControl,
                        decoration: TextDecoration.underline,
                        decorationColor: AppTheme.getPrimaryColor(context)
                            .withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildAutoUpdateSection() {
    final textTheme = Theme.of(context).textTheme;
    final labelStyle = textTheme.bodyMedium?.copyWith(
      color: AppTheme.getTextPrimary(context),
      fontWeight: AppTypography.medium,
    );
    final secondaryStyle = textTheme.bodySmall?.copyWith(
      color: AppTheme.getTextSecondary(context),
    );

    return _buildSection(
      title: '自动更新',
      icon: Icons.update,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '自动检查更新',
                    style: labelStyle,
                  ),
                  const SizedBox(height: GlassConstants.spacingTiny),
                  Text(
                    '启动软件时按设定频率检查新版本',
                    style: secondaryStyle,
                  ),
                ],
              ),
            ),
            Switch(
              value: _autoUpdateEnabled,
              onChanged: (value) async {
                setState(() => _autoUpdateEnabled = value);
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool(AppSettings.autoUpdateEnabledKey, value);
              },
            ),
          ],
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        Row(
          children: [
            Expanded(
              child: Text(
                '检查更新频率',
                style: labelStyle?.copyWith(
                  color: _autoUpdateEnabled
                      ? AppTheme.getTextPrimary(context)
                      : AppTheme.getTextSecondary(context),
                ),
              ),
            ),
            AppDropdown<AppUpdateFrequency>(
              value: _autoUpdateFrequency,
              onChanged: _autoUpdateEnabled
                  ? (value) async {
                      if (value == null) return;
                      setState(() => _autoUpdateFrequency = value);
                      final prefs = ref.read(sharedPreferencesProvider);
                      await prefs.setString(
                        AppSettings.autoUpdateFrequencyKey,
                        value.name,
                      );
                    }
                  : null,
              items: AppUpdateFrequency.values
                  .map(
                    (frequency) => DropdownMenuItem<AppUpdateFrequency>(
                      value: frequency,
                      child: Text(frequency.label),
                    ),
                  )
                  .toList(),
            ),
          ],
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        Row(
          children: [
            Expanded(
              child: Text(
                '上次检查时间',
                style: labelStyle,
              ),
            ),
            Text(
              _lastSuccessfulUpdateCheck == null
                  ? '从未检查'
                  : _formatUpdateCheckTime(_lastSuccessfulUpdateCheck!),
              style: secondaryStyle,
            ),
            const SizedBox(width: GlassConstants.spacingCompact),
            ValueListenableBuilder<AppUpdateTaskState?>(
              valueListenable: appUpdateProgressController,
              builder: (context, state, _) => OutlinedButton.icon(
                onPressed: _isCheckingAppUpdate ||
                        appUpdateProgressController.isRunning
                    ? null
                    : _checkForAppUpdate,
                icon: _isCheckingAppUpdate
                    ? const SizedBox.square(
                        dimension: GlassConstants.iconSmall,
                        child: AppProgressIndicator(
                          strokeWidth: GlassConstants.spacingMicro,
                        ),
                      )
                    : const Icon(Icons.refresh, size: GlassConstants.iconSmall),
                label: Text(
                  _isCheckingAppUpdate ? '正在检查' : '立即检查',
                  style: textTheme.labelLarge,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDiagnosticsSection() {
    return _buildSection(
      title: '诊断日志',
      icon: Icons.bug_report_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Text(
            '遇到问题后导出诊断包，发送给开发者排查。包含最近日志与版本信息，已过滤凭据和网址查询参数；本地游戏路径可能仍包含个人信息，请在分享前检查。',
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontBody),
          ),
          action: ElevatedButton.icon(
            onPressed: _exportDiagnostics,
            icon: const Icon(Icons.file_download_outlined),
            label: const Text('导出诊断包'),
          ),
        ),
      ],
    );
  }

  Future<void> _exportDiagnostics() async {
    final destination = await FilePicker.saveFile(
      dialogTitle: '导出诊断包',
      fileName: 'HGame-Manager-诊断-${DateTime.now().millisecondsSinceEpoch}.zip',
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    if (destination == null) return;
    try {
      await AppLogger.instance.exportDiagnostics(destination);
      if (!mounted) return;
      AppTheme.showGlassToast(context,
          message: '诊断包已导出',
          icon: Icons.check_circle_outline,
          iconColor: AppTheme.successColor);
    } catch (error, stackTrace) {
      AppLogger.instance.error('Diagnostics', '诊断包导出失败', error, stackTrace);
      if (!mounted) return;
      AppTheme.showGlassToast(context,
          message: '导出失败：$error',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
    }
  }

  String _formatUpdateCheckTime(DateTime value) {
    String pad(int number) => number.toString().padLeft(2, '0');

    return '${value.year}-${pad(value.month)}-${pad(value.day)} '
        '${pad(value.hour)}:${pad(value.minute)}';
  }

  Widget _buildChangelogSettingsSection() {
    return _buildSection(
      title: '更新日志',
      icon: Icons.history_outlined,
      trailing: _changelogEntries.length > 1
          ? TextButton.icon(
              onPressed: () => setState(
                () => _isChangelogExpanded = !_isChangelogExpanded,
              ),
              icon: Icon(
                _isChangelogExpanded ? Icons.expand_less : Icons.expand_more,
                size: GlassConstants.iconAction,
              ),
              label: Text(_isChangelogExpanded ? '收起历史更新' : '查看历史更新'),
            )
          : null,
      children: [
        _buildChangelogSection(appVersion, showHeader: false),
      ],
    );
  }

  Future<void> _checkForAppUpdate() async {
    setState(() => _isCheckingAppUpdate = true);
    try {
      final result = await AppUpdateService().checkForUpdate(
        currentVersion: appVersion,
      );
      if (!mounted) return;

      switch (result.status) {
        case AppUpdateStatus.upToDate:
          await _saveSuccessfulUpdateCheck();
          if (!mounted) return;
          AppTheme.showGlassToast(
            context,
            message: '当前已是最新版本',
            icon: Icons.check_circle_outline,
            iconColor: AppTheme.successColor,
          );
        case AppUpdateStatus.unavailable:
          final openPan = await showAppUpdateFallbackDialog(
            context: context,
            title: '无法连接 GitHub',
            message: '无法连通 GitHub，是否跳转到网盘查看最新版本？',
          );
          if (openPan == true) {
            await openAppUpdateQuarkPan(context);
          }
        case AppUpdateStatus.updateAvailable:
          await _saveSuccessfulUpdateCheck();
          if (!mounted) return;
          final latestEntry = result.latestEntry;
          if (latestEntry == null) return;
          final action = await showAppUpdatePrompt(context, result);
          if (!mounted) return;
          switch (action) {
            case AppUpdatePromptAction.manualDownload:
              await openAppUpdateQuarkPan(context);
            case AppUpdatePromptAction.install:
              unawaited(
                installAppUpdate(context, version: latestEntry.version),
              );
            case AppUpdatePromptAction.later:
            case null:
              break;
          }
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('SettingsUI', '操作失败', e, stackTrace);
      if (mounted) {
        final openPan = await showAppUpdateFallbackDialog(
          context: context,
          title: '自动升级失败',
          message: '自动升级失败，是否跳转到网盘手动升级？\n$e',
        );
        if (openPan == true) {
          await openAppUpdateQuarkPan(context);
        }
      }
    } finally {
      if (mounted) {
        setState(() => _isCheckingAppUpdate = false);
      }
    }
  }

  Future<void> _saveSuccessfulUpdateCheck() async {
    final now = DateTime.now();
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(
      AppSettings.lastSuccessfulUpdateCheckKey,
      now.toIso8601String(),
    );
    if (mounted) {
      setState(() => _lastSuccessfulUpdateCheck = now);
    }
  }

  Widget _buildChangelogSection(
    String currentVersion, {
    bool showHeader = true,
  }) {
    ChangelogEntry? currentEntry;
    for (final entry in _changelogEntries) {
      if (entry.version == currentVersion) {
        currentEntry = entry;
        break;
      }
    }
    final visibleEntries = _isChangelogExpanded
        ? _changelogEntries
        : [
            if (currentEntry != null) currentEntry,
          ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(GlassConstants.spacingControl),
      decoration: BoxDecoration(
        color: AppTheme.getInputFillColor(context),
        borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
        border: Border.all(
          color: AppTheme.getBorderColor(context).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showHeader)
            InkWell(
              borderRadius: BorderRadius.circular(GlassConstants.radiusSmall),
              onTap: _changelogEntries.length <= 1
                  ? null
                  : () => setState(
                        () => _isChangelogExpanded = !_isChangelogExpanded,
                      ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                    vertical: GlassConstants.spacingMicro),
                child: Row(
                  children: [
                    Icon(Icons.history_outlined,
                        size: GlassConstants.iconAction,
                        color: AppTheme.getPrimaryColor(context)),
                    const SizedBox(width: GlassConstants.spacingSmall),
                    Expanded(
                      child: Text(
                        '更新日志',
                        style: TextStyle(
                          color: AppTheme.getTextPrimary(context),
                          fontSize: GlassConstants.fontControl,
                          fontWeight: AppTypography.semibold,
                        ),
                      ),
                    ),
                    if (_changelogEntries.length > 1)
                      Icon(
                        _isChangelogExpanded
                            ? Icons.expand_less
                            : Icons.expand_more,
                        color: AppTheme.getTextSecondary(context),
                        size: GlassConstants.iconControl,
                      ),
                  ],
                ),
              ),
            ),
          if (showHeader) const SizedBox(height: GlassConstants.spacingInline),
          if (_changelogEntries.isEmpty)
            Text(
              '更新日志加载失败',
              style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontBody,
              ),
            )
          else
            AnimatedSize(
              duration: AppMotion.duration(context, AppMotion.medium),
              curve: AppMotion.curve,
              alignment: Alignment.topCenter,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: visibleEntries.map(_buildChangelogEntry).toList(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildChangelogEntry(ChangelogEntry entry) {
    return Padding(
      padding: const EdgeInsets.only(bottom: GlassConstants.spacingControl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.date == null
                ? 'v${entry.version}'
                : 'v${entry.version} (${entry.date})',
            style: TextStyle(
              color: AppTheme.getTextPrimary(context),
              fontSize: GlassConstants.fontBody,
              fontWeight: AppTypography.semibold,
            ),
          ),
          const SizedBox(height: GlassConstants.spacingSmall),
          _buildChangelogBody(entry.body),
        ],
      ),
    );
  }

  Widget _buildChangelogBody(String body) {
    final primaryColor = AppTheme.getTextPrimary(context);
    final secondaryColor = AppTheme.getTextSecondary(context);
    final textTheme = Theme.of(context).textTheme;
    return MarkdownBody(
      data: body,
      selectable: true,
      styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context)).copyWith(
        p: textTheme.bodySmall?.copyWith(
          color: secondaryColor,
          height: AppTypography.bodyHeight,
        ),
        h3: textTheme.titleSmall?.copyWith(
          color: primaryColor,
          fontWeight: AppTypography.semibold,
        ),
        strong: textTheme.bodySmall?.copyWith(
          color: primaryColor,
          fontWeight: AppTypography.bold,
        ),
        listBullet: textTheme.bodySmall?.copyWith(
          color: secondaryColor,
        ),
        code: textTheme.bodySmall?.copyWith(
          color: primaryColor,
          backgroundColor: AppTheme.getSurfaceColor(context),
        ),
        blockSpacing: 6,
        listIndent: 20,
      ),
    );
  }

  void _clearProxyResult(String _) {
    if (_proxyTestResult != null) setState(() => _proxyTestResult = null);
  }

  Future<void> _testProxy() async {
    if (_isTestingProxy) return;
    final customUrl = _proxyTestUrlController.text.trim();
    final mode = _proxyMode;
    final address = _proxyUrlController.text.trim();
    final testUrl = customUrl.isEmpty
        ? 'https://www.google.com/'
        : customUrl.startsWith('http://') || customUrl.startsWith('https://')
            ? customUrl
            : 'https://$customUrl';

    setState(() {
      _isTestingProxy = true;
      _proxyTestResult = null;
    });

    try {
      final ok = await testProxyConnection(testUrl,
          proxyMode: mode, proxyUrl: address);
      if (mounted &&
          mode == _proxyMode &&
          address == _proxyUrlController.text.trim() &&
          customUrl == _proxyTestUrlController.text.trim()) {
        setState(() => _proxyTestResult = ok ? '连接成功' : '连接失败，请检查代理设置');
      }
    } finally {
      if (mounted) setState(() => _isTestingProxy = false);
    }
  }

  Future<bool> _saveSettings() async {
    if (_isSavingSettings) return false;
    setState(() => _saveError = null);
    if (_translationConfig.enabled && _translationConfig.provider == 'llm') {
      final baseUrlError =
          MetadataTranslationConfig.parseBaseUrl(_translationConfig.baseUrl) ==
                  null
              ? '请输入有效的接口地址'
              : null;
      final modelError =
          _translationConfig.model.trim().isEmpty ? '请输入模型名称' : null;
      setState(() {
        _translationBaseUrlError = baseUrlError;
        _translationModelError = modelError;
      });
      if (baseUrlError != null || modelError != null) {
        setState(() {
          _selectedSidebarIndex =
              _categories.indexWhere((category) => category.label == '刮削');
          _markedItem = '元信息自动翻译';
        });
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          (_translationBaseUrlError != null
                  ? _translationBaseUrlFocus
                  : _translationModelFocus)
              .requestFocus();
        });
        return false;
      }
    }
    setState(() => _isSavingSettings = true);
    final prefs = ref.read(sharedPreferencesProvider);
    try {
      final draft = _currentDraft();
      final changes = {
        for (final entry in draft.entries)
          if (_savedDraft[entry.key] != entry.value) entry.key: entry.value,
      };
      await prefs.commitValues(changes);
      if (!mounted) return true;
      _savedDraft.addAll(changes);
      ref.invalidate(scrapeReviewEnabledProvider);
      ref.invalidate(fontSizeProvider);
      ref.invalidate(detailFontSizeProvider);
      ref.invalidate(pageSizeProvider);
      try {
        if (changes.keys.any((key) => key.startsWith('domain_'))) {
          await HtmlScraper.reloadCustomDomains();
        }
      } catch (error, stackTrace) {
        AppLogger.instance
            .error('SettingsUI', '设置已保存，刷新域名配置失败', error, stackTrace);
        if (mounted) {
          AppTheme.showGlassToast(context,
              message: '设置已保存；域名配置刷新失败，请重试。',
              icon: Icons.warning_amber,
              iconColor: AppTheme.warningColor);
          return true;
        }
      }
      if (mounted) AppTheme.showGlassToast(context, message: '设置已保存');
      return true;
    } catch (error, stackTrace) {
      AppLogger.instance.error('SettingsUI', '保存设置失败', error, stackTrace);
      if (mounted) {
        setState(() => _saveError = '设置保存失败，请重试。');
      }
      return false;
    } finally {
      if (mounted) setState(() => _isSavingSettings = false);
    }
  }

  void _showBlacklistDialog() {
    showGlassDialog(
      context: context,
      child: _BlacklistDialog(),
    );
  }

  void _showContextMenuManager() {
    showAppDialog<bool>(
      context: context,
      builder: (context) => const ContextMenuManagerDialog(),
    ).then((saved) {
      if (!mounted) return;
      _markItem('右键菜单管理');
      if (saved == true) {
        ref.invalidate(contextMenuGamesProvider);
        ref.invalidate(contextMenuPlayedProvider);
      }
    });
  }

  Widget _buildSidebarManagerSection() {
    return _buildSection(
      title: '侧边栏页面管理',
      icon: Icons.view_sidebar_outlined,
      children: [
        _buildPromptActionRow(
          prompt: Text('管理侧边栏中显示的页面及顺序，"游戏"页面不可隐藏',
              style: TextStyle(
                  fontSize: GlassConstants.fontBody,
                  color: AppTheme.getTextSecondary(context))),
          action: ElevatedButton.icon(
            onPressed: _showSidebarManager,
            icon: const Icon(Icons.settings, size: GlassConstants.iconAction),
            label: const Text('打开侧边栏管理'),
            style: AppButtonStyles.tinted(context),
          ),
        ),
      ],
    );
  }

  void _showSidebarManager() {
    showAppDialog<bool>(
      context: context,
      builder: (context) => const SidebarManagerDialog(),
    ).then((saved) {
      if (!mounted) return;
      _markItem('侧边栏页面管理');
      if (saved == true) {
        ref.read(sidebarRefreshProvider.notifier).state++;
      }
    });
  }

  Future<void> _scanNow() async {
    if (_isScanningLibrary || _isSavingSettings) return;
    if (_libraryPaths.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请先配置游戏库目录',
          icon: Icons.warning_amber,
          iconColor: AppTheme.warningColor);
      return;
    }

    if (!await _saveSettings() || !mounted || _isDraftDirty) return;

    setState(() => _isScanningLibrary = true);
    try {
      final scanner = ref.read(gameScannerServiceProvider);
      final ignoreFolders = _getIgnoreFolders('scan_ignore_folders');
      final blacklistStr =
          ref.read(sharedPreferencesProvider).getString('game_blacklist') ?? '';
      final blacklistPaths =
          blacklistStr.split('\n').where((s) => s.trim().isNotEmpty).toList();
      await scanner.scanMultipleLibraries(_libraryPaths,
          ignoreFolders: ignoreFolders, blacklistPaths: blacklistPaths);

      ref.invalidate(allGamesProvider);

      if (mounted) {
        AppTheme.showGlassToast(context, message: '扫描完成');
      }
    } catch (e, stackTrace) {
      AppLogger.instance.error('SettingsUI', '操作失败', e, stackTrace);
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '扫描失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      if (mounted) setState(() => _isScanningLibrary = false);
    }
  }

  Widget _buildLocalBackupPage() {
    return Column(
      children: [
        _buildBackupImageSection(),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildLocalBackupSection(),
      ],
    );
  }

  Widget _buildBackupImageSection() {
    return _buildSection(
      title: '备份图片',
      icon: Icons.image_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '开启后会将游戏图片加入本地和 WebDAV 备份，可能导致备份包很大。云端仅上传新增或变化的图片。',
                style: TextStyle(
                  color: AppTheme.getTextSecondary(context),
                  fontSize: GlassConstants.fontSmall,
                ),
              ),
            ),
            Switch(
              value: _backupImages,
              activeThumbColor: AppTheme.getPrimaryColor(context),
              onChanged: (value) async {
                setState(() => _backupImages = value);
                final prefs = ref.read(sharedPreferencesProvider);
                await prefs.setBool(AppSettings.backupImagesKey, value);
                await prefs.flush();
              },
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLocalBackupSection() {
    return _buildSection(
      title: '本地备份',
      icon: Icons.folder_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isImportingBackup ? null : _exportLocalBackup,
                icon: const Icon(Icons.file_upload_outlined,
                    size: GlassConstants.iconAction),
                label: const Text('导出备份'),
                style: AppButtonStyles.tinted(context),
              ),
            ),
            const SizedBox(width: GlassConstants.spacingCompact),
            Expanded(
              child: ElevatedButton.icon(
                onPressed: _isImportingBackup ? null : _importLocalBackup,
                icon: const Icon(Icons.file_download_outlined,
                    size: GlassConstants.iconAction),
                label: const Text('导入备份'),
                style: AppButtonStyles.tinted(context,
                    color: AppTheme.warningColor),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildWebdavSection() {
    return _buildSection(
      title: 'WebDAV 云备份',
      icon: Icons.cloud_outlined,
      children: [
        Row(
          children: [
            Expanded(
              child: ElevatedButton.icon(
                key: const ValueKey('webdav-list-backups'),
                onPressed: _isLoadingBackups ? null : _showBackupList,
                icon: _isLoadingBackups
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: AppProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.cloud_queue,
                        size: GlassConstants.iconAction),
                label: const Text('查看备份'),
                style: AppButtonStyles.tinted(context),
              ),
            ),
            const SizedBox(width: GlassConstants.spacingCompact),
            Expanded(
              child: ElevatedButton.icon(
                onPressed:
                    _isBackingUp || _isImportingBackup ? null : _backupToWebdav,
                icon: _isBackingUp
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: AppProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.backup, size: GlassConstants.iconAction),
                label: const Text('备份数据'),
                style: AppButtonStyles.tinted(context,
                    color: AppTheme.warningColor),
              ),
            ),
          ],
        ),
        const SizedBox(height: GlassConstants.spacingMedium),
        _buildWebdavTextField(
          controller: _webdavUrlController,
          fieldKey: 'url',
          label: '服务地址',
          hint: 'https://your-webdav-server.com/remote.php/dav/files/username/',
          icon: Icons.link,
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildWebdavTextField(
          controller: _webdavUsernameController,
          fieldKey: 'username',
          label: '用户名',
          hint: 'WebDAV 账号',
          icon: Icons.person_outline,
        ),
        const SizedBox(height: GlassConstants.spacingCompact),
        _buildWebdavPasswordField(),
      ],
    );
  }

  Widget _buildWebdavTextField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required IconData icon,
    String? fieldKey,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontBody)),
        const SizedBox(height: GlassConstants.spacingSmall),
        TextField(
          key: fieldKey == null ? null : ValueKey('webdav-$fieldKey-input'),
          controller: controller,
          style: TextStyle(
              color: AppTheme.getTextPrimary(context),
              fontSize: GlassConstants.fontControl),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.5)),
            prefixIcon: Icon(icon,
                size: GlassConstants.iconAction,
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6)),
            filled: true,
            fillColor: AppTheme.getInputFillColor(context),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingMedium,
                vertical: GlassConstants.spacingCompact),
          ),
        ),
      ],
    );
  }

  Widget _buildWebdavPasswordField() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('密码',
            style: TextStyle(
                color: AppTheme.getTextSecondary(context),
                fontSize: GlassConstants.fontBody)),
        const SizedBox(height: GlassConstants.spacingSmall),
        TextField(
          controller: _webdavPasswordController,
          obscureText: !_webdavPasswordVisible,
          style: TextStyle(
              color: AppTheme.getTextPrimary(context),
              fontSize: GlassConstants.fontControl),
          decoration: InputDecoration(
            hintText: 'WebDAV 密码',
            hintStyle: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.5)),
            prefixIcon: Icon(Icons.lock_outline,
                size: GlassConstants.iconAction,
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6)),
            suffixIcon: IconButton(
              icon: Icon(
                _webdavPasswordVisible
                    ? Icons.visibility_off
                    : Icons.visibility,
                size: GlassConstants.iconControl,
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6),
              ),
              onPressed: () => setState(
                  () => _webdavPasswordVisible = !_webdavPasswordVisible),
            ),
            filled: true,
            fillColor: AppTheme.getInputFillColor(context),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingMedium,
                vertical: GlassConstants.spacingCompact),
          ),
        ),
      ],
    );
  }

  Future<void> _exportLocalBackup() async {
    final dbPath = await DatabaseHelper.getDatabasePath();
    final dbFile = File(dbPath);
    if (!await dbFile.exists()) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '数据库文件不存在',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
      return;
    }

    final now = DateTime.now();
    final timestamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';

    final result = await FilePicker.saveFile(
      dialogTitle: '导出备份',
      fileName: 'hgame_manager_$timestamp.zip',
    );

    if (result == null) return;

    try {
      final settingsPath = await AppPaths.settingsFile;
      final settingsFile = File(settingsPath);

      final archive = Archive();
      await ref.read(sharedPreferencesProvider).flush();
      final dbBytes =
          await DatabaseBackupService.snapshot(await DatabaseHelper.database);
      archive.addFile(ArchiveFile('database.db', dbBytes.length, dbBytes));
      if (await settingsFile.exists()) {
        final settingsBytes = await settingsFile.readAsBytes();
        archive.addFile(
            ArchiveFile('settings.json', settingsBytes.length, settingsBytes));
      }
      if (_backupImages) {
        await _addReferencedImagesToArchive(archive);
      }

      final zipBytes = ZipEncoder().encode(archive);
      await File(result).writeAsBytes(zipBytes);

      if (mounted) {
        AppTheme.showGlassToast(context, message: '导出成功: $result');
      }
    } catch (e) {
      debugPrint('Export backup error: $e');
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '导出失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  Future<void> _importLocalBackup() async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: Builder(
        builder: (ctx) => SizedBox(
          width: LayoutConstants.compactFormDialogWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('确认导入备份', style: AppTypography.dialogTitle(ctx)),
                const SizedBox(height: GlassConstants.spacingMedium),
                Text(
                  '导入备份将替换当前数据库和设置。导入后需要重启应用才能生效。',
                  style: TextStyle(
                    fontSize: GlassConstants.fontControl,
                    height: AppTypography.bodyHeight,
                    color: AppTheme.getTextPrimary(ctx),
                  ),
                ),
                const SizedBox(height: GlassConstants.spacingLarge),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: GlassConstants.spacingSmall,
                  overflowSpacing: GlassConstants.spacingSmall,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('取消'),
                    ),
                    ElevatedButton(
                      style:
                          AppButtonStyles.solid(color: AppTheme.warningColor),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('确定导入'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed != true) return;

    final result = await FilePicker.pickFiles(
      dialogTitle: '选择备份文件',
      allowMultiple: false,
      allowedExtensions: ['zip', 'db'],
    );

    if (result == null || result.files.isEmpty) return;

    final sourcePath = result.files.single.path;
    if (sourcePath == null) return;

    _beginBackupImport();
    var preservedImages = <PreservedGameImages>[];
    try {
      final recordService = BackupImageRecordService();
      preservedImages = await recordService.capture(
        await DatabaseHelper.database,
      );

      await _restoreDatabaseBackup(
        await File(sourcePath).readAsBytes(),
        isZip: sourcePath.toLowerCase().endsWith('.zip'),
        preservedImages: preservedImages,
      );

      if (mounted) {
        AppTheme.showGlassToast(context, message: '导入成功！请重启应用使数据生效。');
      }
    } catch (e) {
      debugPrint('Import local backup error: $e');
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '导入失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      _endBackupImport();
    }
  }

  void _showBackupList() async {
    final url = _webdavUrlController.text.trim();
    final username = _webdavUsernameController.text.trim();
    final password = _webdavPasswordController.text;

    if (url.isEmpty || username.isEmpty || password.isEmpty) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '请先填写完整的 WebDAV 配置',
            icon: Icons.warning_amber,
            iconColor: AppTheme.warningColor);
      }
      return;
    }

    setState(() => _isLoadingBackups = true);

    final service = ref.read(webdavServiceProvider);
    final identity = '$url\n$username\n$password';
    final revision = ++_backupListRevision;
    bool isCurrent() =>
        mounted &&
        revision == _backupListRevision &&
        identity ==
            '${_webdavUrlController.text.trim()}\n${_webdavUsernameController.text.trim()}\n${_webdavPasswordController.text}';
    try {
      final files = await service.listBackups(
        serverUrl: url,
        username: username,
        password: password,
      );
      if (!isCurrent()) return;
      setState(() {
        _isLoadingBackups = false;
        _backupFiles = files;
        _backupListIdentity = identity;
        _backupListError = null;
      });
      _showBackupDialog();
    } catch (error) {
      if (!isCurrent()) return;
      setState(() {
        _isLoadingBackups = false;
        if (_backupListIdentity != identity) _backupFiles = null;
        _backupListError =
            error is WebDavListException ? error.message : '读取云端备份失败，请重试';
      });
      _showBackupDialog();
    }
  }

  void _showBackupDialog() {
    final files = _backupFiles ?? [];
    final listError = _backupListError;

    showGlassDialog(
      context: context,
      child: Builder(
        builder: (ctx) => Padding(
          padding: const EdgeInsets.all(GlassConstants.spacingLarge),
          child: SizedBox(
            width: 780,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(Icons.cloud_queue,
                        color: AppTheme.getPrimaryColor(ctx),
                        size: GlassConstants.iconSection),
                    const SizedBox(width: GlassConstants.spacingSmall),
                    Text('云端备份列表', style: AppTypography.dialogTitle(ctx)),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.refresh,
                          size: GlassConstants.iconControl),
                      color: AppTheme.getTextSecondary(ctx),
                      onPressed: () {
                        Navigator.of(ctx).pop();
                        _showBackupList();
                      },
                      tooltip: '刷新',
                    ),
                    IconButton(
                      icon: const Icon(Icons.close,
                          size: GlassConstants.iconControl),
                      color: AppTheme.getTextSecondary(ctx),
                      tooltip: '关闭',
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: GlassConstants.spacingMedium),
                if (listError != null && files.isEmpty)
                  AppLoadError(
                    message: listError,
                    onRetry: () {
                      Navigator.of(ctx).pop();
                      _showBackupList();
                    },
                  )
                else if (files.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: GlassConstants.spacingXLarge),
                    child: Center(
                      child: Text('暂无备份文件',
                          style:
                              TextStyle(color: AppTheme.getTextSecondary(ctx))),
                    ),
                  )
                else
                  Flexible(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (listError != null)
                          Row(children: [
                            Expanded(
                                child: Text('$listError，以下为上次成功列表，请重试后再操作。',
                                    key: const ValueKey('backup-list-stale'))),
                            TextButton(
                                onPressed: () {
                                  Navigator.of(ctx).pop();
                                  _showBackupList();
                                },
                                child: const Text('重试'))
                          ]),
                        Flexible(
                          child: SingleChildScrollView(
                            child: DataTable(
                              columnSpacing: 16,
                              headingTextStyle: TextStyle(
                                color: AppTheme.getTextPrimary(ctx),
                                fontWeight: AppTypography.semibold,
                                fontSize: GlassConstants.fontBody,
                              ),
                              dataTextStyle: TextStyle(
                                  color: AppTheme.getTextPrimary(ctx),
                                  fontSize: GlassConstants.fontBody),
                              columns: const [
                                DataColumn(label: Text('文件名')),
                                DataColumn(label: Text('大小')),
                                DataColumn(label: Text('备份日期')),
                                DataColumn(label: Text('操作'), numeric: false),
                              ],
                              rows:
                                  files.where((f) => f.sizeBytes > 0).map((f) {
                                return DataRow(cells: [
                                  DataCell(
                                    ConstrainedBox(
                                      constraints:
                                          const BoxConstraints(maxWidth: 280),
                                      child: Text(
                                        f.name,
                                        softWrap: true,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text(f.sizeFormatted)),
                                  DataCell(Text(f.modifiedDate != null
                                      ? '${f.modifiedDate!.year}-${f.modifiedDate!.month.toString().padLeft(2, '0')}-${f.modifiedDate!.day.toString().padLeft(2, '0')} ${f.modifiedDate!.hour.toString().padLeft(2, '0')}:${f.modifiedDate!.minute.toString().padLeft(2, '0')}'
                                      : '-')),
                                  DataCell(
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        AppMiniIconButton(
                                          icon: Icons.download,
                                          tooltip: '下载',
                                          color: AppTheme.getPrimaryColor(ctx),
                                          onTap: listError != null
                                              ? null
                                              : () =>
                                                  _downloadBackupFile(f.name),
                                        ),
                                        const SizedBox(
                                            width: GlassConstants.spacingTiny),
                                        AppMiniIconButton(
                                          icon: Icons.file_download_outlined,
                                          tooltip: '导入',
                                          color: AppTheme.successColor,
                                          onTap: listError != null
                                              ? null
                                              : () => _importBackupFile(f.name),
                                        ),
                                        const SizedBox(
                                            width: GlassConstants.spacingTiny),
                                        AppMiniIconButton(
                                          icon: Icons.delete_outline,
                                          tooltip: '删除',
                                          color: AppTheme.errorColor,
                                          onTap: listError != null
                                              ? null
                                              : () => _deleteBackupWithConfirm(
                                                  f.name),
                                        ),
                                      ],
                                    ),
                                  ),
                                ]);
                              }).toList(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _backupToWebdav() async {
    final url = _webdavUrlController.text.trim();
    final username = _webdavUsernameController.text.trim();
    final password = _webdavPasswordController.text;

    if (url.isEmpty || username.isEmpty || password.isEmpty) {
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '请先填写完整的 WebDAV 配置',
            icon: Icons.warning_amber,
            iconColor: AppTheme.warningColor);
      }
      return;
    }

    setState(() => _isBackingUp = true);

    try {
      final dbPath = await DatabaseHelper.getDatabasePath();
      final dbFile = File(dbPath);
      if (!await dbFile.exists()) {
        if (mounted) {
          setState(() => _isBackingUp = false);
          AppTheme.showGlassToast(context,
              message: '数据库文件不存在',
              icon: Icons.error_outline,
              iconColor: AppTheme.errorColor);
        }
        return;
      }

      final settingsPath = await AppPaths.settingsFile;
      final settingsFile = File(settingsPath);

      final archive = Archive();
      await ref.read(sharedPreferencesProvider).flush();
      final dbBytes =
          await DatabaseBackupService.snapshot(await DatabaseHelper.database);
      archive.addFile(ArchiveFile('database.db', dbBytes.length, dbBytes));
      if (await settingsFile.exists()) {
        final settingsBytes = await settingsFile.readAsBytes();
        archive.addFile(
            ArchiveFile('settings.json', settingsBytes.length, settingsBytes));
      }
      List<BackupImageAsset> imageAssets = [];
      if (_backupImages) {
        imageAssets = await _addIncrementalImageManifestToArchive(archive);
      }
      final zipBytes = ZipEncoder().encode(archive);

      final tempDir = Directory.systemTemp;
      final now = DateTime.now();
      final timestamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}${now.second.toString().padLeft(2, '0')}';
      final tempZipPath =
          '${tempDir.path}${Platform.pathSeparator}hgame_manager_$timestamp.zip';
      await File(tempZipPath).writeAsBytes(zipBytes);

      final service = ref.read(webdavServiceProvider);
      final imagesOk = await service.uploadMissingBackupImages(
        serverUrl: url,
        username: username,
        password: password,
        assets: imageAssets,
      );
      final ok = imagesOk &&
          await service.uploadBackup(
            serverUrl: url,
            username: username,
            password: password,
            localFilePath: tempZipPath,
          );

      final tempFile = File(tempZipPath);
      if (await tempFile.exists()) await tempFile.delete();

      if (mounted) {
        setState(() => _isBackingUp = false);
        if (ok) {
          AppTheme.showGlassToast(context, message: '备份成功');
        } else {
          AppTheme.showGlassToast(context,
              message: '备份失败，请检查配置和服务器状态',
              icon: Icons.error_outline,
              iconColor: AppTheme.errorColor);
        }
      }
    } catch (e) {
      debugPrint('WebDAV backup error: $e');
      if (mounted) {
        setState(() => _isBackingUp = false);
        AppTheme.showGlassToast(context,
            message: '备份失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  Future<void> _downloadBackupFile(String fileName) async {
    final url = _webdavUrlController.text.trim();
    final username = _webdavUsernameController.text.trim();
    final password = _webdavPasswordController.text;

    final result = await FilePicker.getDirectoryPath(dialogTitle: '选择保存位置');
    if (result == null) return;

    final localPath = '$result${Platform.pathSeparator}$fileName';
    final service = ref.read(webdavServiceProvider);
    final ok = await service.downloadBackup(
      serverUrl: url,
      username: username,
      password: password,
      remoteFileName: fileName,
      localPath: localPath,
    );

    if (mounted) {
      if (ok) {
        AppTheme.showGlassToast(context, message: '下载成功: $localPath');
      } else {
        AppTheme.showGlassToast(context,
            message: '下载失败',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    }
  }

  Future<void> _importBackupFile(String fileName) async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: Builder(
        builder: (ctx) => SizedBox(
          width: LayoutConstants.compactFormDialogWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('确认导入备份', style: AppTypography.dialogTitle(ctx)),
                const SizedBox(height: GlassConstants.spacingMedium),
                Text(
                  '导入备份将替换当前数据库和设置。导入后需要重启应用才能生效。\n\n确定要导入 "$fileName" 吗？',
                  style: TextStyle(
                    fontSize: GlassConstants.fontControl,
                    height: AppTypography.bodyHeight,
                    color: AppTheme.getTextPrimary(ctx),
                  ),
                ),
                const SizedBox(height: GlassConstants.spacingLarge),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: GlassConstants.spacingSmall,
                  overflowSpacing: GlassConstants.spacingSmall,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('取消'),
                    ),
                    ElevatedButton(
                      style:
                          AppButtonStyles.solid(color: AppTheme.warningColor),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('确定导入'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed != true) return;

    _beginBackupImport();
    var preservedImages = <PreservedGameImages>[];
    try {
      final url = _webdavUrlController.text.trim();
      final username = _webdavUsernameController.text.trim();
      final password = _webdavPasswordController.text;
      final dbPath = await DatabaseHelper.getDatabasePath();
      final service = ref.read(webdavServiceProvider);
      final recordService = BackupImageRecordService();
      preservedImages = await recordService.capture(
        await DatabaseHelper.database,
      );
      final tempPath = await service.importBackup(
        serverUrl: url,
        username: username,
        password: password,
        remoteFileName: fileName,
        localDbPath: dbPath,
      );

      var ok = false;
      if (tempPath != null) {
        final tempFile = File(tempPath);
        if (!await tempFile.exists()) {
          if (mounted) {
            AppTheme.showGlassToast(context,
                message: '导入失败：临时文件不存在',
                icon: Icons.error_outline,
                iconColor: AppTheme.errorColor);
          }
        } else {
          await _restoreDatabaseBackup(
            await tempFile.readAsBytes(),
            isZip: fileName.toLowerCase().endsWith('.zip'),
            preservedImages: preservedImages,
            service: service,
            serverUrl: url,
            username: username,
            password: password,
          );

          if (await tempFile.exists()) await tempFile.delete();
          ok = true;
        }
      }

      if (mounted) {
        if (ok) {
          AppTheme.showGlassToast(context, message: '导入成功！请重启应用使数据生效。');
        } else {
          AppTheme.showGlassToast(context,
              message: '导入失败',
              icon: Icons.error_outline,
              iconColor: AppTheme.errorColor);
        }
      }
    } catch (e) {
      debugPrint('Failed to import backup: $e');
      if (mounted) {
        AppTheme.showGlassToast(context,
            message: '导入失败: $e',
            icon: Icons.error_outline,
            iconColor: AppTheme.errorColor);
      }
    } finally {
      _endBackupImport();
    }
  }

  Future<void> _addReferencedImagesToArchive(Archive archive) async {
    final imagePaths = await _getReferencedImagePaths();
    await BackupImageService().addToArchive(archive, imagePaths);
  }

  Future<void> _restoreDatabaseBackup(
    List<int> bytes, {
    required bool isZip,
    required List<PreservedGameImages> preservedImages,
    WebdavService? service,
    String serverUrl = '',
    String username = '',
    String password = '',
  }) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final archive = isZip ? ZipDecoder().decodeBytes(bytes) : null;
    final databases =
        archive?.files.where((file) => file.name == 'database.db').toList();
    final settings =
        archive?.files.where((file) => file.name == 'settings.json').toList();
    if (archive != null && (databases!.length != 1 || settings!.length > 1)) {
      throw const FormatException('备份必须包含且仅包含一份 database.db');
    }
    await prefs.flush();
    try {
      await DatabaseHelper.runMaintenance(() async =>
          DatabaseBackupService.restore(
            databasePath: await DatabaseHelper.getDatabasePath(),
            databaseBytes: archive == null ? bytes : databases!.single.content,
            settingsPath: await AppPaths.settingsFile,
            settingsBytes: settings != null && settings.isNotEmpty
                ? settings.single.content
                : null,
            closeDatabase: DatabaseHelper.close,
            afterRestore: () async {
              await prefs.reload();
              final importedDatabase = await DatabaseHelper.database;
              await importedDatabase.query('games',
                  columns: [
                    ...Game(path: '').toMap().keys,
                    'id',
                    'guide',
                    'save_path',
                    'review',
                    'maker',
                    'maker_url',
                    'cleared_backup_path'
                  ],
                  limit: 1);
              if (archive != null &&
                  BackupImageService().readManifest(archive).isNotEmpty) {
                if (service == null) {
                  await _restoreLocalImagesFromArchive(archive);
                } else {
                  await _restoreWebdavImagesFromArchive(archive,
                      service: service,
                      serverUrl: serverUrl,
                      username: username,
                      password: password);
                }
              } else {
                await _mergePreservedImages(preservedImages);
              }
            },
          ));
    } finally {
      await prefs.reload();
    }
  }

  Future<List<BackupImageAsset>> _addIncrementalImageManifestToArchive(
    Archive archive,
  ) async {
    final imagePaths = await _getReferencedImagePaths();
    return BackupImageService().addIncrementalManifestToArchive(
      archive,
      imagePaths,
    );
  }

  Future<List<String>> _getReferencedImagePaths() async {
    final db = await DatabaseHelper.database;
    final rows = await db.query('game_images', columns: ['image_path']);
    return rows
        .map((row) => row['image_path'] as String?)
        .whereType<String>()
        .where((imagePath) => imagePath.isNotEmpty)
        .toList();
  }

  Future<void> _restoreLocalImagesFromArchive(Archive archive) async {
    final imageService = BackupImageService();
    final manifest = imageService.readManifest(archive);
    if (manifest.isEmpty) return;

    final storageDir = await ImageService().getImageStorageDir();
    final restoredPaths = await imageService.restoreFromArchive(
      archive,
      storageDir,
    );
    if (restoredPaths.length != manifest.length) {
      throw const FormatException('该备份依赖 WebDAV 增量图片，请从 WebDAV 备份列表导入');
    }
    await _applyRestoredImagePaths(restoredPaths);
  }

  Future<void> _restoreWebdavImagesFromArchive(
    Archive archive, {
    required WebdavService service,
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final imageService = BackupImageService();
    final manifest = imageService.readManifest(archive);
    if (manifest.isEmpty) return;

    final storageDir = await ImageService().getImageStorageDir();
    var restoredPaths = await imageService.restoreFromArchive(
      archive,
      storageDir,
    );
    if (restoredPaths.length != manifest.length) {
      final downloadedPaths = await service.downloadBackupImages(
        serverUrl: serverUrl,
        username: username,
        password: password,
        manifest: manifest,
        destinationDir: storageDir,
      );
      if (downloadedPaths == null ||
          downloadedPaths.length != manifest.length) {
        throw const FileSystemException('增量图片下载失败');
      }
      restoredPaths = downloadedPaths;
    }
    await _applyRestoredImagePaths(restoredPaths);
  }

  Future<void> _applyRestoredImagePaths(
    Map<String, String> restoredPaths,
  ) async {
    if (restoredPaths.isEmpty) return;

    final db = await DatabaseHelper.database;
    await db.transaction((txn) async {
      for (final entry in restoredPaths.entries) {
        await txn.update(
          'game_images',
          {'image_path': entry.value},
          where: 'image_path = ?',
          whereArgs: [entry.key],
        );
        for (final column in ['intro', 'features', 'changelog', 'guide']) {
          await txn.rawUpdate(
            'UPDATE games SET $column = REPLACE($column, ?, ?) '
            'WHERE instr($column, ?) > 0',
            [entry.key, entry.value, entry.key],
          );
        }
      }
    });
    await DatabaseHelper.close();
  }

  Future<void> _mergePreservedImages(
    List<PreservedGameImages> preservedImages,
  ) async {
    if (preservedImages.isEmpty) return;
    final db = await DatabaseHelper.database;
    await BackupImageRecordService().merge(db, preservedImages);
    await DatabaseHelper.close();
  }

  void _beginBackupImport() {
    WindowController.setCloseBlocked(true);
    if (!mounted) return;
    setState(() => _isImportingBackup = true);
    AppTheme.showGlassToast(
      context,
      message: '正在导入备份，请勿关闭软件',
      icon: Icons.hourglass_top,
      iconColor: AppTheme.warningColor,
      duration: const Duration(seconds: 5),
    );
  }

  void _endBackupImport() {
    WindowController.setCloseBlocked(false);
    if (mounted) {
      setState(() => _isImportingBackup = false);
    }
  }

  Future<void> _deleteBackupWithConfirm(String fileName) async {
    final confirmed = await showGlassDialog<bool>(
      context: context,
      child: Builder(
        builder: (ctx) => SizedBox(
          width: LayoutConstants.compactFormDialogWidth,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(GlassConstants.spacingLarge),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('确认删除', style: AppTypography.dialogTitle(ctx)),
                const SizedBox(height: GlassConstants.spacingMedium),
                Text(
                  '确定要删除云端备份 "$fileName" 吗？此操作不可撤销。',
                  style: TextStyle(
                    fontSize: GlassConstants.fontControl,
                    height: AppTypography.bodyHeight,
                    color: AppTheme.getTextPrimary(ctx),
                  ),
                ),
                const SizedBox(height: GlassConstants.spacingLarge),
                OverflowBar(
                  alignment: MainAxisAlignment.end,
                  spacing: GlassConstants.spacingSmall,
                  overflowSpacing: GlassConstants.spacingSmall,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(ctx).pop(false),
                      child: const Text('取消'),
                    ),
                    ElevatedButton(
                      style: AppButtonStyles.solid(color: AppTheme.errorColor),
                      onPressed: () => Navigator.of(ctx).pop(true),
                      child: const Text('删除'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );

    if (confirmed != true) return;

    final url = _webdavUrlController.text.trim();
    final username = _webdavUsernameController.text.trim();
    final password = _webdavPasswordController.text;

    final service = ref.read(webdavServiceProvider);
    final ok = await service.deleteBackup(
      serverUrl: url,
      username: username,
      password: password,
      remoteFileName: fileName,
    );

    if (mounted && ok) {
      if (Navigator.of(context).canPop()) {
        Navigator.of(context).pop();
      }
      _showBackupList();
    }
  }
}

class _SidebarCategory {
  final String label;
  final String saveHint;
  final IconData icon;
  final List<String> items;

  const _SidebarCategory({
    required this.label,
    required this.saveHint,
    required this.icon,
    required this.items,
  });
}

class _BlacklistDialog extends ConsumerStatefulWidget {
  const _BlacklistDialog();

  @override
  ConsumerState<_BlacklistDialog> createState() => _BlacklistDialogState();
}

class _BlacklistDialogState extends ConsumerState<_BlacklistDialog> {
  List<String> _paths = [];

  @override
  void initState() {
    super.initState();
    _loadBlacklist();
  }

  void _loadBlacklist() {
    final prefs = ref.read(sharedPreferencesProvider);
    final str = prefs.getString('game_blacklist') ?? '';
    _paths = str.split('\n').where((s) => s.trim().isNotEmpty).toList();
  }

  Future<void> _removePath(int index) async {
    setState(() {
      _paths.removeAt(index);
    });
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString('game_blacklist', _paths.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(GlassConstants.spacingDialog),
      child: SizedBox(
        width: 600,
        height: 400,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.block,
                    color: AppTheme.warningOrange,
                    size: GlassConstants.iconSection),
                const SizedBox(width: GlassConstants.spacingCompact),
                Text(
                  '黑名单管理',
                  style: TextStyle(
                    fontSize: GlassConstants.fontHeading,
                    fontWeight: AppTypography.bold,
                    color: AppTheme.getTextPrimary(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              '黑名单中的路径在扫描游戏库时将被跳过，不会自动入库',
              style: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Expanded(
              child: _paths.isEmpty
                  ? Center(
                      child: Text(
                        '黑名单为空',
                        style: TextStyle(
                          color: AppTheme.getTextSecondary(context)
                              .withValues(alpha: 0.5),
                          fontSize: GlassConstants.fontControl,
                        ),
                      ),
                    )
                  : ListView.separated(
                      itemCount: _paths.length,
                      separatorBuilder: (_, __) => Divider(
                        height: 1,
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.2),
                      ),
                      itemBuilder: (_, index) {
                        final path = _paths[index];
                        return ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: GlassConstants.spacingTiny),
                          leading: Icon(Icons.folder_outlined,
                              size: GlassConstants.iconAction,
                              color: AppTheme.getTextSecondary(context)),
                          title: Text(
                            path,
                            style: TextStyle(
                                fontSize: GlassConstants.fontBody,
                                color: AppTheme.getTextPrimary(context)),
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: IconButton(
                            icon: const Icon(Icons.close,
                                size: GlassConstants.iconSmall,
                                color: AppTheme.errorColor),
                            tooltip: '移除',
                            onPressed: () => _removePath(index),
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
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('关闭'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _XpathConfigDialog extends StatefulWidget {
  final Map<String, String>? initialConfig;
  final void Function(Map<String, String>) onSave;

  const _XpathConfigDialog({this.initialConfig, required this.onSave});

  @override
  State<_XpathConfigDialog> createState() => _XpathConfigDialogState();
}

class _XpathConfigDialogState extends State<_XpathConfigDialog> {
  late final TextEditingController _domainController;
  late final TextEditingController _nameController;
  late final TextEditingController _cookieController;
  late final TextEditingController _userAgentController;
  late final TextEditingController _previewUrlController;
  late final Map<String, TextEditingController> _fieldControllers;
  bool _isTestingParser = false;
  _XpathPreviewResult? _previewResult;

  static const _fieldDefs = [
    MapEntry('title', '标题 XPath *'),
    MapEntry('description', '内容/介绍 XPath'),
    MapEntry('images', '图片 XPath (/@src)'),
    MapEntry('downloadLinks', '下载链接区域 XPath'),
    MapEntry('tags', '标签 XPath'),
    MapEntry('signUnzipCode', '签名/解压码区域 XPath'),
    MapEntry('version', '版本 XPath'),
    MapEntry('changelog', '更新日志 XPath'),
    MapEntry('features', '游戏特点 XPath'),
  ];

  @override
  void initState() {
    super.initState();
    final cfg = widget.initialConfig ?? {};
    _domainController = TextEditingController(text: cfg['domain'] ?? '');
    _nameController = TextEditingController(text: cfg['name'] ?? '');
    _cookieController = TextEditingController(text: cfg['cookie'] ?? '');
    _userAgentController = TextEditingController(text: cfg['userAgent'] ?? '');
    _previewUrlController = TextEditingController();
    _fieldControllers = {
      for (final def in _fieldDefs)
        def.key: TextEditingController(text: cfg[def.key] ?? ''),
    };
  }

  @override
  void dispose() {
    _domainController.dispose();
    _nameController.dispose();
    _cookieController.dispose();
    _userAgentController.dispose();
    _previewUrlController.dispose();
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _save() {
    final domain = _domainController.text.trim();
    if (domain.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写域名',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }
    final titleXpath = _fieldControllers['title']!.text.trim();
    if (titleXpath.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写标题 XPath',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }

    final config = _buildCurrentConfig(domain);
    if (config == null) return;

    widget.onSave(config);
    Navigator.of(context).pop();
  }

  Map<String, String>? _buildCurrentConfig([String? domainOverride]) {
    final domain = domainOverride ?? _domainController.text.trim();
    if (domain.isEmpty) return null;
    final config = <String, String>{
      'domain': domain,
      'name': _nameController.text.trim(),
    };
    for (final def in _fieldDefs) {
      final val = _fieldControllers[def.key]!.text.trim();
      if (val.isNotEmpty) {
        config[def.key] = val;
      }
    }

    final cookieVal = _cookieController.text.trim();
    if (cookieVal.isNotEmpty) {
      config['cookie'] = cookieVal;
    }

    final userAgentVal = _userAgentController.text.trim();
    if (userAgentVal.isNotEmpty) {
      config['userAgent'] = userAgentVal;
    }
    return config;
  }

  Future<void> _testParser() async {
    var testUrl = _previewUrlController.text.trim();
    if (testUrl.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写测试 URL',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }
    if (!testUrl.startsWith('http://') && !testUrl.startsWith('https://')) {
      testUrl = 'https://$testUrl';
    }
    final uri = Uri.tryParse(testUrl);
    if (uri == null || uri.host.isEmpty) {
      AppTheme.showGlassToast(context,
          message: '测试 URL 格式不正确',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }
    if (_fieldControllers['title']!.text.trim().isEmpty) {
      AppTheme.showGlassToast(context,
          message: '请填写标题 XPath',
          icon: Icons.error_outline,
          iconColor: AppTheme.errorColor);
      return;
    }

    setState(() {
      _isTestingParser = true;
      _previewResult = null;
    });

    final stopwatch = Stopwatch()..start();
    final client = await createProxyClientFromPrefs(domain: uri.host);
    try {
      final headers = await buildScrapeHeaders(
        testUrl,
        userAgentOverride: _userAgentController.text.trim(),
        cookieOverride: _cookieController.text.trim(),
      );
      final response = await httpGetWithRetry(
        uri,
        headers: headers,
        maxRetries: 0,
        client: client,
      );

      if (response.statusCode != 200) {
        if (isCloudflareChallengeResponse(response.statusCode, response.body)) {
          if (!mounted) return;
          final browserResult = await resolveCloudflareBrowserPage(
            context: context,
            url: testUrl,
            headers: headers,
            isHtmlReady: (html) =>
                _parsePreviewInfo(testUrl: testUrl, html: html)
                    ?.title
                    ?.trim()
                    .isNotEmpty ==
                true,
          );
          stopwatch.stop();
          if (browserResult == null) {
            if (!mounted) return;
            setState(() {
              _previewResult = _XpathPreviewResult(
                statusCode: response.statusCode,
                elapsedMs: stopwatch.elapsedMilliseconds,
                error: 'Cloudflare 验证未完成：已取消内置浏览器验证',
              );
            });
            return;
          }
          _parsePreviewHtml(
            testUrl: browserResult.finalUrl,
            html: browserResult.html,
            statusCode: response.statusCode,
            elapsedMs: stopwatch.elapsedMilliseconds,
            usedBrowserMode: true,
            usedSilentBrowserMode: browserResult.usedSilentMode,
          );
          return;
        }
        stopwatch.stop();
        if (!mounted) return;
        setState(() {
          _previewResult = _XpathPreviewResult(
            statusCode: response.statusCode,
            elapsedMs: stopwatch.elapsedMilliseconds,
            error: _buildRequestError(response.statusCode, response.body),
          );
        });
        return;
      }

      final initialInfo =
          _parsePreviewInfo(testUrl: testUrl, html: response.body);
      final titleAvailable = initialInfo?.title?.trim().isNotEmpty == true;
      if (!titleAvailable || looksLikeClientRenderedPage(response.body)) {
        if (!mounted) return;
        final browserResult = await resolveCloudflareBrowserPage(
          context: context,
          url: testUrl,
          headers: headers,
          isHtmlReady: (html) =>
              _parsePreviewInfo(testUrl: testUrl, html: html)
                  ?.title
                  ?.trim()
                  .isNotEmpty ==
              true,
        );
        stopwatch.stop();
        if (browserResult == null) {
          _parsePreviewHtml(
            testUrl: testUrl,
            html: response.body,
            statusCode: response.statusCode,
            elapsedMs: stopwatch.elapsedMilliseconds,
          );
          return;
        }
        _parsePreviewHtml(
          testUrl: browserResult.finalUrl,
          html: browserResult.html,
          statusCode: response.statusCode,
          elapsedMs: stopwatch.elapsedMilliseconds,
          usedBrowserMode: true,
          usedSilentBrowserMode: browserResult.usedSilentMode,
        );
        return;
      }

      stopwatch.stop();
      _parsePreviewHtml(
        testUrl: testUrl,
        html: response.body,
        statusCode: response.statusCode,
        elapsedMs: stopwatch.elapsedMilliseconds,
      );
    } catch (e) {
      stopwatch.stop();
      if (!mounted) return;
      setState(() {
        _previewResult = _XpathPreviewResult(
          elapsedMs: stopwatch.elapsedMilliseconds,
          error: '测试失败：$e',
        );
      });
    } finally {
      client.close();
      if (mounted) {
        setState(() => _isTestingParser = false);
      }
    }
  }

  GameInfo? _parsePreviewInfo({
    required String testUrl,
    required String html,
  }) {
    final uri = Uri.tryParse(testUrl);
    final config = _buildCurrentConfig(_domainController.text.trim().isEmpty
        ? uri?.host
        : _domainController.text.trim());
    if (config == null) return null;
    final xpathMap = {
      for (final def in _fieldDefs)
        if ((config[def.key] ?? '').isNotEmpty) def.key: config[def.key]!,
    };
    final parser =
        XpathParser(config['domain']!, xpathMap, cookie: config['cookie']);
    return parser.parseGameInfo(html_parser.parse(html), testUrl);
  }

  void _parsePreviewHtml({
    required String testUrl,
    required String html,
    required int statusCode,
    required int elapsedMs,
    bool usedBrowserMode = false,
    bool usedSilentBrowserMode = false,
  }) {
    final info = _parsePreviewInfo(testUrl: testUrl, html: html);

    if (!mounted) return;
    setState(() {
      _previewResult = _XpathPreviewResult(
        statusCode: statusCode,
        elapsedMs: elapsedMs,
        usedBrowserMode: usedBrowserMode,
        usedSilentBrowserMode: usedSilentBrowserMode,
        title: info?.title,
        version: info?.version,
        summary: _buildDescriptionSummary(info?.description),
        descriptionLength: info?.description?.length ?? 0,
        descriptionHtmlLength: info?.descriptionHtml?.length ?? 0,
        imageCount: info?.screenshots.length ?? 0,
        downloadCount: info?.downloads.length ?? 0,
        tagCount: info?.tags.length ?? 0,
        error: info == null ? '解析失败：未提取到标题或页面结构不匹配' : null,
      );
    });
  }

  String _buildDescriptionSummary(String? description) {
    final text = (description ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.length <= 200) return text;
    return text.substring(0, 200);
  }

  String _buildRequestError(int statusCode, String body) {
    if (isCloudflareChallengeResponse(statusCode, body)) {
      return '请求失败：HTTP 403。站点返回 Cloudflare 浏览器验证页面，可使用内置浏览器完成验证后再解析。';
    }
    return '请求失败：HTTP $statusCode';
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.initialConfig != null;
    return Padding(
      padding: const EdgeInsets.all(GlassConstants.spacingDialog),
      child: SizedBox(
        width: 720,
        height: 680,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.code_outlined,
                    color: AppTheme.getPrimaryColor(context),
                    size: GlassConstants.iconSection),
                const SizedBox(width: GlassConstants.spacingCompact),
                Text(
                  isEdit ? '编辑解析器配置' : '添加解析器配置',
                  style: TextStyle(
                    fontSize: GlassConstants.fontHeading,
                    fontWeight: AppTypography.bold,
                    color: AppTheme.getTextPrimary(context),
                  ),
                ),
              ],
            ),
            const SizedBox(height: GlassConstants.spacingSmall),
            Text(
              '填写站点域名和各字段的 XPath 表达式。带 * 的为必填项。',
              style: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.6),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            _buildPreviewSection(),
            const SizedBox(height: GlassConstants.spacingMedium),
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildTextField(
                        '域名 *', _domainController, '例如: newgameforum.com'),
                    const SizedBox(height: GlassConstants.spacingCompact),
                    _buildTextField('站点名称', _nameController, '例如: 新游戏论坛 (可选)'),
                    const SizedBox(height: GlassConstants.spacingCompact),
                    _buildTextField(
                        'Cookie (可选)', _cookieController, '粘贴浏览器 Cookie，刮削时携带'),
                    const SizedBox(height: GlassConstants.spacingCompact),
                    _buildTextField('User-Agent (可选)', _userAgentController,
                        '为空时使用默认浏览器 User-Agent'),
                    const SizedBox(height: GlassConstants.spacingMedium),
                    ..._fieldDefs.map((def) => Padding(
                          padding: const EdgeInsets.only(
                              bottom: GlassConstants.spacingCompact),
                          child: _buildTextField(def.value,
                              _fieldControllers[def.key]!, 'XPath 表达式'),
                        )),
                  ],
                ),
              ),
            ),
            const SizedBox(height: GlassConstants.spacingMedium),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
                const SizedBox(width: GlassConstants.spacingCompact),
                ElevatedButton(
                  onPressed: _save,
                  style: AppButtonStyles.tinted(context),
                  child: Text(isEdit ? '保存' : '添加'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTextField(
      String label, TextEditingController controller, String hint) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: TextStyle(
                color: AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontBody,
                fontWeight: AppTypography.medium)),
        const SizedBox(height: GlassConstants.spacingTight),
        TextField(
          controller: controller,
          style: TextStyle(
              fontSize: GlassConstants.fontSmall,
              color: AppTheme.getTextPrimary(context)),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.4),
                fontSize: GlassConstants.fontCaption),
            filled: true,
            fillColor: AppTheme.getInputFillColor(context),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
              borderSide: BorderSide(
                  color: AppTheme.getTextSecondary(context)
                      .withValues(alpha: 0.2)),
            ),
            contentPadding: const EdgeInsets.symmetric(
                horizontal: GlassConstants.spacingMedium,
                vertical: GlassConstants.spacingInline),
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewSection() {
    return Container(
      padding: const EdgeInsets.all(GlassConstants.spacingControl),
      decoration: BoxDecoration(
        color: AppTheme.getInputFillColor(context),
        borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
        border: Border.all(
          color: AppTheme.getBorderColor(context).withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.preview_outlined,
                  size: GlassConstants.iconSmall,
                  color: AppTheme.getPrimaryColor(context)),
              const SizedBox(width: GlassConstants.spacingSmall),
              Text(
                '实时预览',
                style: TextStyle(
                  color: AppTheme.getTextPrimary(context),
                  fontSize: GlassConstants.fontBody,
                  fontWeight: AppTypography.semibold,
                ),
              ),
            ],
          ),
          const SizedBox(height: GlassConstants.spacingInline),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _previewUrlController,
                  enabled: !_isTestingParser,
                  style: TextStyle(
                      fontSize: GlassConstants.fontSmall,
                      color: AppTheme.getTextPrimary(context)),
                  decoration: InputDecoration(
                    hintText: '输入测试页面 URL',
                    hintStyle: TextStyle(
                      color: AppTheme.getTextSecondary(context)
                          .withValues(alpha: 0.4),
                      fontSize: GlassConstants.fontCaption,
                    ),
                    filled: true,
                    fillColor: AppTheme.getSurfaceColor(context)
                        .withValues(alpha: 0.35),
                    border: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius:
                          BorderRadius.circular(GlassConstants.radiusMedium),
                      borderSide: BorderSide(
                        color: AppTheme.getBorderColor(context)
                            .withValues(alpha: 0.3),
                      ),
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                        horizontal: GlassConstants.spacingControl,
                        vertical: GlassConstants.spacingInline),
                  ),
                ),
              ),
              const SizedBox(width: GlassConstants.spacingInline),
              ElevatedButton.icon(
                onPressed: _isTestingParser ? null : _testParser,
                icon: _isTestingParser
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: AppProgressIndicator(
                          strokeWidth: 2,
                          color: AppTheme.getPrimaryColor(context),
                        ),
                      )
                    : const Icon(Icons.play_arrow_outlined,
                        size: GlassConstants.iconSmall),
                label: Text(_isTestingParser ? '测试中' : '测试解析'),
                style: AppButtonStyles.tinted(context),
              ),
            ],
          ),
          if (_previewResult != null) ...[
            const SizedBox(height: GlassConstants.spacingCompact),
            _buildPreviewResult(_previewResult!),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewResult(_XpathPreviewResult result) {
    final hasError = result.error != null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(GlassConstants.spacingCompact),
      decoration: BoxDecoration(
        color: AppTheme.getSurfaceColor(context).withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(GlassConstants.radiusSmall),
        border: Border.all(
          color: (hasError ? AppTheme.errorColor : AppTheme.successColor)
              .withValues(alpha: 0.35),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPreviewLine(
              '状态',
              [
                if (result.statusCode != null) 'HTTP ${result.statusCode}',
                if (result.usedBrowserMode)
                  result.usedSilentBrowserMode ? '内置浏览器静默' : '内置浏览器',
                '${result.elapsedMs}ms',
              ].join(' / '),
              valueColor:
                  hasError ? AppTheme.errorColor : AppTheme.successColor),
          if (result.error != null)
            _buildPreviewLine('错误', result.error!,
                valueColor: AppTheme.errorColor),
          if (result.error == null) ...[
            _buildPreviewLine('标题', result.title ?? '未提取'),
            _buildPreviewLine('版本', result.version ?? '未提取'),
            _buildPreviewLine('简介摘要(200字)',
                result.summary.isNotEmpty ? result.summary : '未提取'),
            _buildPreviewLine('简介长度', '${result.descriptionLength} 字'),
            _buildPreviewLine('HTML简介长度', '${result.descriptionHtmlLength} 字'),
            _buildPreviewLine('图片数', '${result.imageCount}'),
            _buildPreviewLine('下载链接数', '${result.downloadCount}'),
            _buildPreviewLine('标签数', '${result.tagCount}'),
          ],
        ],
      ),
    );
  }

  Widget _buildPreviewLine(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: GlassConstants.spacingTrim),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 96,
            child: Text(
              label,
              style: TextStyle(
                color:
                    AppTheme.getTextSecondary(context).withValues(alpha: 0.8),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(
                color: valueColor ?? AppTheme.getTextPrimary(context),
                fontSize: GlassConstants.fontSmall,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _XpathPreviewResult {
  final int? statusCode;
  final int elapsedMs;
  final String? title;
  final String? version;
  final String summary;
  final int descriptionLength;
  final int descriptionHtmlLength;
  final int imageCount;
  final int downloadCount;
  final int tagCount;
  final String? error;
  final bool usedBrowserMode;
  final bool usedSilentBrowserMode;

  const _XpathPreviewResult({
    this.statusCode,
    required this.elapsedMs,
    this.title,
    this.version,
    this.summary = '',
    this.descriptionLength = 0,
    this.descriptionHtmlLength = 0,
    this.imageCount = 0,
    this.downloadCount = 0,
    this.tagCount = 0,
    this.error,
    this.usedBrowserMode = false,
    this.usedSilentBrowserMode = false,
  });
}

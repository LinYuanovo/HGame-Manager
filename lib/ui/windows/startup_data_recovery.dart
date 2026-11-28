import 'dart:async';

import 'package:flutter/material.dart';
import 'package:window_manager/window_manager.dart';

import '../../core/utils/app_paths.dart';
import '../theme/app_theme.dart';

/// 在读取用户设置前显示；失败时不创建应用的 Provider 或数据库连接。
Future<bool> recoverStartupData(Object error) async {
  final result = Completer<bool>();
  await windowManager.ensureInitialized();
  runApp(MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: AppTheme.lightTheme(),
    darkTheme: AppTheme.darkTheme(),
    home: StartupDataRecoveryPage(
      key: UniqueKey(),
      error: error,
      selectRoot: AppPaths.selectRootAfterConflict,
      onRetry: () => result.complete(true),
      onExit: () => result.complete(false),
    ),
  ));
  await windowManager.show();
  final retry = await result.future;
  if (!retry) await windowManager.close();
  return retry;
}

class StartupDataRecoveryPage extends StatefulWidget {
  const StartupDataRecoveryPage(
      {super.key,
      required this.error,
      required this.selectRoot,
      required this.onRetry,
      required this.onExit});

  final Object error;
  final Future<void> Function(String) selectRoot;
  final VoidCallback onRetry;
  final VoidCallback onExit;

  @override
  State<StartupDataRecoveryPage> createState() =>
      _StartupDataRecoveryPageState();
}

class _StartupDataRecoveryPageState extends State<StartupDataRecoveryPage> {
  bool _busy = false;
  String? _failure;

  Future<void> _finish({String? root, bool exit = false}) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      if (root != null) await widget.selectRoot(root);
      if (mounted) (exit ? widget.onExit : widget.onRetry)();
    } catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _failure = '$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.error;
    final conflict = error is AppDataRootConflictException ? error : null;
    Widget button(String label, VoidCallback action) => TextButton(
        style: AppButtonStyles.tinted(context),
        onPressed: _busy ? null : action,
        child: Text(label));
    return Scaffold(
        body: Center(
            child: SingleChildScrollView(
      padding: const EdgeInsets.all(GlassConstants.spacingLarge),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: GlassConstants.dialogWidth),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(conflict == null ? '暂时无法打开游戏库' : '选择要打开的游戏库',
              style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: GlassConstants.spacingMedium),
          if (conflict != null) ...[
            Text(
                '${conflict.reason}。请选择本次安装要使用的目录；若另一份安装正在使用该库，请先关闭它。未选中的目录会保留。'),
            const SizedBox(height: GlassConstants.spacingSmall),
            SelectableText(
                '便携目录${conflict.portableHasData ? '（有数据）' : '（尚无库数据）'}：${conflict.portableRoot}\n用户目录${conflict.userHasData ? '（有数据）' : '（尚无库数据）'}：${conflict.userRoot}'),
          ] else ...[
            const Text('请检查数据目录的访问权限、可用空间和其他正在运行的实例，然后重试。'),
            SelectableText('$error'),
          ],
          if (_failure != null) SelectableText(_failure!),
          const SizedBox(height: GlassConstants.spacingMedium),
          Wrap(spacing: GlassConstants.spacingSmall, children: [
            if (conflict != null) ...[
              button('使用便携目录', () => _finish(root: conflict.portableRoot)),
              button('使用用户目录', () => _finish(root: conflict.userRoot)),
            ] else
              button('重试', () => _finish()),
            button('退出', () => _finish(exit: true)),
          ]),
        ]),
      ),
    )));
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../theme/app_theme.dart';

class DetailVideos {
  final _clips = <String, _Clip>{};

  Widget view(String path) {
    final clip = _clips.putIfAbsent(path, () => _Clip(path));
    return FutureBuilder<void>(
      key: ValueKey(path),
      future: clip.ready,
      builder: (context, state) {
        if (state.connectionState != ConnectionState.done || state.hasError) {
          return Container(
            height: LayoutConstants.detailVideoLoadingHeight,
            decoration: BoxDecoration(
              color: AppTheme.getInputFillColor(context),
              borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
            ),
            child: Center(
                child: state.hasError
                    ? const Text('视频无法播放')
                    : const AppProgressIndicator()),
          );
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(GlassConstants.radiusMedium),
          child: ConstrainedBox(
            constraints: const BoxConstraints(
                maxWidth: LayoutConstants.detailVideoWidth,
                maxHeight: LayoutConstants.detailVideoHeight),
            child: AspectRatio(
                aspectRatio: LayoutConstants.galleryTileAspect,
                child: Video(controller: clip.controller)),
          ),
        );
      },
    );
  }

  void dispose() {
    for (final clip in _clips.values) {
      clip.dispose();
    }
    _clips.clear();
  }
}

class _Clip {
  final player = Player();
  late final VideoController controller;
  late final Future<void> ready;
  bool _disposed = false;

  _Clip(String path) {
    controller = VideoController(player);
    ready = _open(path);
  }

  Future<void> _open(String path) async {
    await player.open(Media(path), play: false);
    if (_disposed) return;
    await player.setPlaylistMode(PlaylistMode.loop);
    if (!_disposed) await player.play();
  }

  void dispose() {
    _disposed = true;
    unawaited(player.dispose());
  }
}

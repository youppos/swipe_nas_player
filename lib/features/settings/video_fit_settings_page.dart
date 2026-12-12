import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers/app_providers.dart';
import '../../core/theme/app_themes.dart';

/// Sub-page under Settings -> 高级功能 -> 画面比例, allowing independent
/// scaling / fill mode selection for portrait feed and fullscreen modes.
class VideoFitSettingsPage extends ConsumerWidget {
  const VideoFitSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final prefs = ref.watch(appPreferencesProvider);
    final notifier = ref.read(appPreferencesProvider.notifier);
    final tokens = AppThemeTokens.of(context);
    final accent = Theme.of(context).colorScheme.primary;

    return Scaffold(
      appBar: AppBar(title: const Text('画面比例与铺满')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 36),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              '全屏横屏模式（默认推荐：铺满全屏）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.mutedText,
              ),
            ),
          ),
          _FitCard(
            tokens: tokens,
            accent: accent,
            selected: prefs.landscapeVideoFit,
            onSelect: notifier.setLandscapeVideoFit,
          ),
          const SizedBox(height: 20),
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
            child: Text(
              '竖屏刷片模式（默认推荐：适应画面）',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: tokens.mutedText,
              ),
            ),
          ),
          _FitCard(
            tokens: tokens,
            accent: accent,
            selected: prefs.portraitVideoFit,
            onSelect: notifier.setPortraitVideoFit,
          ),
        ],
      ),
    );
  }
}

class _FitCard extends StatelessWidget {
  const _FitCard({
    required this.tokens,
    required this.accent,
    required this.selected,
    required this.onSelect,
  });

  final AppThemeTokens tokens;
  final Color accent;
  final VideoFitMode selected;
  final ValueChanged<VideoFitMode> onSelect;

  static const _options = [
    (
      mode: VideoFitMode.contain,
      title: '适应画面（原始比例）',
      subtitle: '完整保留画面内容，比例不匹配时可能留黑边',
    ),
    (
      mode: VideoFitMode.cover,
      title: '铺满全屏（等比裁剪）',
      subtitle: '等比放大填满屏幕消除黑边，边缘会轻微裁剪',
    ),
    (
      mode: VideoFitMode.fill,
      title: '拉伸铺满（强制填满）',
      subtitle: '画面无裁剪铺满屏幕，比例不同时可能轻微变形',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: tokens.cardBackground,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: tokens.hairlineSeparator, width: 0.7),
      ),
      child: Column(
        children: [
          for (var i = 0; i < _options.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 16, color: tokens.hairlineSeparator),
            InkWell(
              onTap: () => onSelect(_options[i].mode),
              borderRadius: BorderRadius.circular(14),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 13,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _options[i].title,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            _options[i].subtitle,
                            style: TextStyle(
                              fontSize: 12,
                              color: tokens.mutedText,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (selected == _options[i].mode)
                      Icon(Icons.check_rounded, size: 20, color: accent)
                    else
                      const SizedBox(width: 20),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

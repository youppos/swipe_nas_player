import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ai/local_llm_client.dart';
import '../cache/network_cache_policy.dart';
import '../cache/network_video_cache.dart';
import '../database/database_factory.dart';
import '../player/media_kit_video_engine.dart';
import '../player/video_engine.dart';
import '../privacy/credential_vault.dart';
import '../privacy/privacy_guard.dart';
import '../sources/source_factory.dart';
import '../storage/media_stats_repository.dart';
import '../theme/app_themes.dart';
import '../thumbnails/thumbnail_service.dart';

/// User deletion behavior when pressing Delete inside the player or library.
enum DeleteBehavior {
  moveToSwipeTrash,
  permanentWithConfirm,
}

/// Gesture interaction preset for feed / fullscreen playback.
enum GesturePreset {
  /// Single-tap play/pause, double-tap favorite, long-press options sheet.
  classicSwipe,

  /// Single-tap toggle controls, double-tap play/pause, long-press speed-up.
  douyinSelected,
}

/// Auto clear-screen delay for portrait classic playback mode while playing.
enum PortraitAutoClearDelay {
  sec1,
  sec3,
  sec5,
  sec10,
  never,
}

extension PortraitAutoClearDelayX on PortraitAutoClearDelay {
  Duration? get duration => switch (this) {
        PortraitAutoClearDelay.sec1 => const Duration(seconds: 1),
        PortraitAutoClearDelay.sec3 => const Duration(seconds: 3),
        PortraitAutoClearDelay.sec5 => const Duration(seconds: 5),
        PortraitAutoClearDelay.sec10 => const Duration(seconds: 10),
        PortraitAutoClearDelay.never => null,
      };

  String get label => switch (this) {
        PortraitAutoClearDelay.sec1 => '1 秒',
        PortraitAutoClearDelay.sec3 => '3 秒（默认）',
        PortraitAutoClearDelay.sec5 => '5 秒',
        PortraitAutoClearDelay.sec10 => '10 秒',
        PortraitAutoClearDelay.never => '永不隐藏',
      };
}

/// Built-in & custom favorite button icon styles in the feed player.
enum FavoriteIconStyle {
  star,
  heart,
  bookmark,
  diamond,
  sparkle,
  custom,
}

extension FavoriteIconStyleX on FavoriteIconStyle {
  String get label => switch (this) {
        FavoriteIconStyle.star => '圆润星标',
        FavoriteIconStyle.heart => '柔和爱心',
        FavoriteIconStyle.bookmark => '书签丝带',
        FavoriteIconStyle.diamond => '璀璨菱钻',
        FavoriteIconStyle.sparkle => '星芒闪烁',
        FavoriteIconStyle.custom => '自定义图标',
      };
}

/// Video scaling / aspect-ratio fill mode.
enum VideoFitMode {
  /// Preserve full frame within bounds (may show letterbox/pillarbox bars).
  contain,

  /// Scale uniformly to fill the entire screen, cropping excess edges.
  cover,

  /// Stretch to fill the entire screen without cropping.
  fill,
}

extension VideoFitModeX on VideoFitMode {
  BoxFit get boxFit => switch (this) {
        VideoFitMode.contain => BoxFit.contain,
        VideoFitMode.cover => BoxFit.cover,
        VideoFitMode.fill => BoxFit.fill,
      };

  String get label => switch (this) {
        VideoFitMode.contain => '适应画面',
        VideoFitMode.cover => '铺满全屏',
        VideoFitMode.fill => '拉伸铺满',
      };
}

/// Application preferences state managed by [AppPreferencesNotifier].
class AppPreferences {
  const AppPreferences({
    this.deleteBehavior = DeleteBehavior.moveToSwipeTrash,
    this.privacyCurtainEnabled = true,
    this.secureScreenEnabled = true,
    this.appLockEnabled = false,
    this.biometricEnabled = false,
    this.themePreset = AppThemePreset.iosDark,
    this.localeCode = 'system',
    this.autoPlayNext = false,
    this.portraitGesturePreset = GesturePreset.classicSwipe,
    this.landscapeGesturePreset = GesturePreset.douyinSelected,
    this.portraitAutoClearDelay = PortraitAutoClearDelay.sec3,
    this.longPressSpeed = 2.0,
    this.portraitVideoFit = VideoFitMode.contain,
    this.landscapeVideoFit = VideoFitMode.cover,
    this.networkCacheStrategy = NetworkCacheStrategy.deepWatch,
    this.networkCacheRetention = NetworkCacheRetention.sevenDays,
    this.networkCacheMaxSize = NetworkCacheMaxSize.gb2,
    this.favoriteIconStyle = FavoriteIconStyle.star,
    this.customFavoriteIconPath,
    this.llmConfig = const LocalLlmConfig(),
  });

  final DeleteBehavior deleteBehavior;
  final bool privacyCurtainEnabled;
  final bool secureScreenEnabled;
  final bool appLockEnabled;
  final bool biometricEnabled;
  final AppThemePreset themePreset;
  final String localeCode;

  /// When `true`, the feed advances to the next video after one finishes.
  final bool autoPlayNext;
  final GesturePreset portraitGesturePreset;
  final GesturePreset landscapeGesturePreset;
  final PortraitAutoClearDelay portraitAutoClearDelay;
  final double longPressSpeed;
  final VideoFitMode portraitVideoFit;
  final VideoFitMode landscapeVideoFit;
  final NetworkCacheStrategy networkCacheStrategy;
  final NetworkCacheRetention networkCacheRetention;
  final NetworkCacheMaxSize networkCacheMaxSize;
  final FavoriteIconStyle favoriteIconStyle;
  final String? customFavoriteIconPath;
  final LocalLlmConfig llmConfig;

  AppPreferences copyWith({
    DeleteBehavior? deleteBehavior,
    bool? privacyCurtainEnabled,
    bool? secureScreenEnabled,
    bool? appLockEnabled,
    bool? biometricEnabled,
    AppThemePreset? themePreset,
    String? localeCode,
    bool? autoPlayNext,
    GesturePreset? portraitGesturePreset,
    GesturePreset? landscapeGesturePreset,
    PortraitAutoClearDelay? portraitAutoClearDelay,
    double? longPressSpeed,
    VideoFitMode? portraitVideoFit,
    VideoFitMode? landscapeVideoFit,
    NetworkCacheStrategy? networkCacheStrategy,
    NetworkCacheRetention? networkCacheRetention,
    NetworkCacheMaxSize? networkCacheMaxSize,
    FavoriteIconStyle? favoriteIconStyle,
    String? customFavoriteIconPath,
    bool clearCustomFavoriteIcon = false,
    LocalLlmConfig? llmConfig,
  }) {
    return AppPreferences(
      deleteBehavior: deleteBehavior ?? this.deleteBehavior,
      privacyCurtainEnabled:
          privacyCurtainEnabled ?? this.privacyCurtainEnabled,
      secureScreenEnabled: secureScreenEnabled ?? this.secureScreenEnabled,
      appLockEnabled: appLockEnabled ?? this.appLockEnabled,
      biometricEnabled: biometricEnabled ?? this.biometricEnabled,
      themePreset: themePreset ?? this.themePreset,
      localeCode: localeCode ?? this.localeCode,
      autoPlayNext: autoPlayNext ?? this.autoPlayNext,
      portraitGesturePreset:
          portraitGesturePreset ?? this.portraitGesturePreset,
      landscapeGesturePreset:
          landscapeGesturePreset ?? this.landscapeGesturePreset,
      portraitAutoClearDelay:
          portraitAutoClearDelay ?? this.portraitAutoClearDelay,
      longPressSpeed: longPressSpeed ?? this.longPressSpeed,
      portraitVideoFit: portraitVideoFit ?? this.portraitVideoFit,
      landscapeVideoFit: landscapeVideoFit ?? this.landscapeVideoFit,
      networkCacheStrategy:
          networkCacheStrategy ?? this.networkCacheStrategy,
      networkCacheRetention:
          networkCacheRetention ?? this.networkCacheRetention,
      networkCacheMaxSize: networkCacheMaxSize ?? this.networkCacheMaxSize,
      favoriteIconStyle: favoriteIconStyle ?? this.favoriteIconStyle,
      customFavoriteIconPath: clearCustomFavoriteIcon
          ? null
          : (customFavoriteIconPath ?? this.customFavoriteIconPath),
      llmConfig: llmConfig ?? this.llmConfig,
    );
  }
}

final initialAppPreferencesProvider = Provider<AppPreferences?>((ref) => null);

/// Reads persisted preferences from [CredentialVault] before `runApp` so
/// theme, locale, and app lock state are active on the very first frame.
Future<AppPreferences> loadPersistedAppPreferences(
  CredentialVault vault,
) async {
  var prefs = const AppPreferences();
  try {
    final savedTheme = await vault.readAppPref('theme_preset');
    final savedLocale = await vault.readAppPref('locale_code');
    final savedAutoPlay = await vault.readAppPref('auto_play_next');
    final savedCurtain = await vault.readAppPref('privacy_curtain_enabled');
    final savedSecure = await vault.readAppPref('secure_screen_enabled');
    final savedAppLock = await vault.readAppPref('app_lock_enabled');
    final savedBiometric = await vault.readAppPref('biometric_enabled');
    final savedPortraitGesture = await vault.readAppPref('portrait_gesture');
    final savedLandscapeGesture = await vault.readAppPref('landscape_gesture');
    final savedAutoClearDelay =
        await vault.readAppPref('portrait_auto_clear_delay');
    final savedLongPressSpeed = await vault.readAppPref('long_press_speed');
    final savedPortraitFit = await vault.readAppPref('portrait_video_fit');
    final savedLandscapeFit = await vault.readAppPref('landscape_video_fit');
    final savedCacheStrategy =
        await vault.readAppPref('network_cache_strategy');
    final savedCacheRetention =
        await vault.readAppPref('network_cache_retention');
    final savedCacheMaxSize = await vault.readAppPref('network_cache_max_size');
    final savedFavStyle = await vault.readAppPref('favorite_icon_style');
    final savedCustomFavPath =
        await vault.readAppPref('custom_favorite_icon_path');
    final hasPin = await vault.hasPin();

    AppThemePreset? parsedTheme;
    if (savedTheme != null) {
      parsedTheme = AppThemePreset.values
          .where((t) => t.name == savedTheme)
          .firstOrNull;
    }

    GesturePreset? parseGesture(String? raw) {
      if (raw == null) return null;
      return GesturePreset.values.where((g) => g.name == raw).firstOrNull;
    }

    VideoFitMode? parseFit(String? raw) {
      if (raw == null) return null;
      return VideoFitMode.values.where((f) => f.name == raw).firstOrNull;
    }

    final parsedLongPressSpeed = double.tryParse(savedLongPressSpeed ?? '');

    final appLockEnabled =
        hasPin && (savedAppLock == null || savedAppLock == 'true');

    prefs = prefs.copyWith(
      themePreset: parsedTheme ?? prefs.themePreset,
      localeCode: (savedLocale != null && savedLocale.isNotEmpty)
          ? savedLocale
          : prefs.localeCode,
      autoPlayNext: savedAutoPlay != null
          ? savedAutoPlay == 'true'
          : prefs.autoPlayNext,
      privacyCurtainEnabled: savedCurtain != null
          ? savedCurtain == 'true'
          : prefs.privacyCurtainEnabled,
      secureScreenEnabled: savedSecure != null
          ? savedSecure == 'true'
          : prefs.secureScreenEnabled,
      appLockEnabled: appLockEnabled,
      biometricEnabled: savedBiometric != null
          ? savedBiometric == 'true'
          : prefs.biometricEnabled,
      portraitGesturePreset:
          parseGesture(savedPortraitGesture) ?? prefs.portraitGesturePreset,
      landscapeGesturePreset:
          parseGesture(savedLandscapeGesture) ?? prefs.landscapeGesturePreset,
      portraitAutoClearDelay: PortraitAutoClearDelay.values
              .where((d) => d.name == savedAutoClearDelay)
              .firstOrNull ??
          prefs.portraitAutoClearDelay,
      longPressSpeed:
          (parsedLongPressSpeed != null && parsedLongPressSpeed >= 1.25)
              ? parsedLongPressSpeed
              : prefs.longPressSpeed,
      portraitVideoFit: parseFit(savedPortraitFit) ?? prefs.portraitVideoFit,
      landscapeVideoFit:
          parseFit(savedLandscapeFit) ?? prefs.landscapeVideoFit,
      networkCacheStrategy: NetworkCacheStrategy.values
              .where((e) => e.name == savedCacheStrategy)
              .firstOrNull ??
          prefs.networkCacheStrategy,
      networkCacheRetention: NetworkCacheRetention.values
              .where((e) => e.name == savedCacheRetention)
              .firstOrNull ??
          prefs.networkCacheRetention,
      networkCacheMaxSize: NetworkCacheMaxSize.values
              .where((e) => e.name == savedCacheMaxSize)
              .firstOrNull ??
          prefs.networkCacheMaxSize,
      favoriteIconStyle: FavoriteIconStyle.values
              .where((e) => e.name == savedFavStyle)
              .firstOrNull ??
          prefs.favoriteIconStyle,
      customFavoriteIconPath:
          (savedCustomFavPath != null && savedCustomFavPath.isNotEmpty)
              ? savedCustomFavPath
              : null,
    );
  } catch (_) {
    // Safe no-op in headless widget tests without keystore channels.
  }
  return prefs;
}

class AppPreferencesNotifier extends Notifier<AppPreferences> {
  bool _hydrated = false;

  @override
  AppPreferences build() {
    final initial = ref.read(initialAppPreferencesProvider);
    if (initial != null) {
      _hydrated = true;
      return initial;
    }
    if (!_hydrated) {
      _hydrated = true;
      unawaited(_hydratePersisted());
    }
    return const AppPreferences();
  }

  Future<void> _hydratePersisted() async {
    final loaded = await loadPersistedAppPreferences(
      ref.read(credentialVaultProvider),
    );
    state = loaded;
  }

  Future<void> _savePref(String key, String value) async {
    try {
      await ref.read(credentialVaultProvider).saveAppPref(key, value);
    } catch (_) {}
  }

  void setDeleteBehavior(DeleteBehavior behavior) {
    state = state.copyWith(deleteBehavior: behavior);
  }

  void setPrivacyCurtainEnabled(bool enabled) {
    state = state.copyWith(privacyCurtainEnabled: enabled);
    unawaited(_savePref('privacy_curtain_enabled', enabled.toString()));
  }

  void setSecureScreenEnabled(bool enabled) {
    state = state.copyWith(secureScreenEnabled: enabled);
    ref.read(privacyGuardProvider).setSecureScreen(enabled);
    unawaited(_savePref('secure_screen_enabled', enabled.toString()));
  }

  void setAppLockEnabled(bool enabled) {
    state = state.copyWith(appLockEnabled: enabled);
    unawaited(_savePref('app_lock_enabled', enabled.toString()));
  }

  void setBiometricEnabled(bool enabled) {
    state = state.copyWith(biometricEnabled: enabled);
    unawaited(_savePref('biometric_enabled', enabled.toString()));
  }

  void setThemePreset(AppThemePreset preset) {
    state = state.copyWith(themePreset: preset);
    unawaited(_savePref('theme_preset', preset.name));
  }

  void setAutoPlayNext(bool enabled) {
    state = state.copyWith(autoPlayNext: enabled);
    unawaited(_savePref('auto_play_next', enabled.toString()));
  }

  void setLocaleCode(String localeCode) {
    state = state.copyWith(localeCode: localeCode);
    unawaited(_savePref('locale_code', localeCode));
  }

  void setPortraitGesturePreset(GesturePreset preset) {
    state = state.copyWith(portraitGesturePreset: preset);
    unawaited(_savePref('portrait_gesture', preset.name));
  }

  void setLandscapeGesturePreset(GesturePreset preset) {
    state = state.copyWith(landscapeGesturePreset: preset);
    unawaited(_savePref('landscape_gesture', preset.name));
  }

  void setPortraitAutoClearDelay(PortraitAutoClearDelay delay) {
    state = state.copyWith(portraitAutoClearDelay: delay);
    unawaited(_savePref('portrait_auto_clear_delay', delay.name));
  }

  void setLongPressSpeed(double speed) {
    state = state.copyWith(longPressSpeed: speed);
    unawaited(_savePref('long_press_speed', speed.toString()));
  }

  void setPortraitVideoFit(VideoFitMode mode) {
    state = state.copyWith(portraitVideoFit: mode);
    unawaited(_savePref('portrait_video_fit', mode.name));
  }

  void setLandscapeVideoFit(VideoFitMode mode) {
    state = state.copyWith(landscapeVideoFit: mode);
    unawaited(_savePref('landscape_video_fit', mode.name));
  }

  void setNetworkCacheStrategy(NetworkCacheStrategy strategy) {
    state = state.copyWith(networkCacheStrategy: strategy);
    unawaited(_savePref('network_cache_strategy', strategy.name));
  }

  void setNetworkCacheRetention(NetworkCacheRetention retention) {
    state = state.copyWith(networkCacheRetention: retention);
    unawaited(_savePref('network_cache_retention', retention.name));
  }

  void setNetworkCacheMaxSize(NetworkCacheMaxSize maxSize) {
    state = state.copyWith(networkCacheMaxSize: maxSize);
    unawaited(_savePref('network_cache_max_size', maxSize.name));
  }

  void setFavoriteIconStyle(FavoriteIconStyle style) {
    state = state.copyWith(favoriteIconStyle: style);
    unawaited(_savePref('favorite_icon_style', style.name));
  }

  void setCustomFavoriteIconPath(String? path) {
    if (path == null || path.isEmpty) {
      state = state.copyWith(clearCustomFavoriteIcon: true);
      unawaited(_savePref('custom_favorite_icon_path', ''));
    } else {
      state = state.copyWith(
        favoriteIconStyle: FavoriteIconStyle.custom,
        customFavoriteIconPath: path,
      );
      unawaited(_savePref('favorite_icon_style', FavoriteIconStyle.custom.name));
      unawaited(_savePref('custom_favorite_icon_path', path));
    }
  }

  void updateLlmConfig(LocalLlmConfig config) {
    state = state.copyWith(llmConfig: config);
  }
}

/// Tracks which library tab (`1` = Local, `2` = Network) opened the feed so
/// pressing system Back in [FeedPage] returns there instead of exiting the app.
class FeedReturnTabNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void setReturnTab(int? tabIndex) => state = tabIndex;
}

final feedReturnTabProvider = NotifierProvider<FeedReturnTabNotifier, int?>(
  FeedReturnTabNotifier.new,
);

/// Preserves current folder path per library scope (`local` / `network`)
/// across tab switches between Library and Feed.
class LibraryFolderPathsNotifier extends Notifier<Map<String, String>> {
  @override
  Map<String, String> build() => const {};

  void setPath(String scopeKey, String path) {
    if (state[scopeKey] == path) return;
    state = {...state, scopeKey: path};
  }
}

final libraryFolderPathsProvider =
    NotifierProvider<LibraryFolderPathsNotifier, Map<String, String>>(
  LibraryFolderPathsNotifier.new,
);

/// Active navigation tab index (0 = Feed, 1 = Local, 2 = Network, 3 = Settings).
/// Defaults to Local Library (1) so launching the app never auto-plays audio/video.
class NavigationTabNotifier extends Notifier<int> {
  @override
  int build() => 1;

  void selectTab(int index) {
    state = index;
    if (index != 0) {
      ref.read(immersiveFeedProvider.notifier).setImmersive(false);
      ref.read(feedReturnTabProvider.notifier).setReturnTab(null);
    }
  }

  /// Switches to Feed (tab 0) while remembering [originTab] for Back return.
  void openFeedFromTab(int originTab) {
    ref.read(feedReturnTabProvider.notifier).setReturnTab(originTab);
    state = 0;
  }

  /// Returns to the originating tab when Back is pressed inside Feed.
  /// Returns `true` if a return tab was active and handled.
  bool returnFromFeed() {
    final target = ref.read(feedReturnTabProvider);
    if (target == null) return false;
    ref.read(feedReturnTabProvider.notifier).setReturnTab(null);
    ref.read(immersiveFeedProvider.notifier).setImmersive(false);
    state = target;
    return true;
  }
}

final mediaStatsRepositoryProvider = Provider<MediaStatsRepository>((ref) {
  return createDefaultMediaStatsRepository();
});

final credentialVaultProvider = Provider<CredentialVault>((ref) {
  return CredentialVault();
});

final privacyGuardProvider = Provider<PrivacyGuard>((ref) {
  return PrivacyGuard();
});

final videoEngineProvider = Provider<VideoEngine>((ref) {
  return const MediaKitVideoEngine();
});

final localLlmClientProvider = Provider<LocalLlmClient>((ref) {
  return LocalLlmClient();
});

final thumbnailServiceProvider = Provider<ThumbnailService>((ref) {
  final engine = ref.watch(videoEngineProvider);
  final service = ThumbnailService(engine: engine);
  ref.onDispose(service.dispose);
  return service;
});

final networkVideoCacheProvider = Provider<NetworkVideoCache>((ref) {
  return NetworkVideoCache();
});

final mediaSourceRegistryProvider = Provider<MediaSourceRegistry>((ref) {
  final vault = ref.watch(credentialVaultProvider);
  final registry = MediaSourceRegistry(vault: vault);
  ref.onDispose(registry.dispose);
  return registry;
});

/// Optional callback invoked by [PrivacyCurtainWrapper] when the app enters
/// background so active playback pauses immediately.
class ActivePauseHookNotifier extends Notifier<Future<void> Function()?> {
  @override
  Future<void> Function()? build() => null;

  void register(Future<void> Function()? hook) => state = hook;
}

final activePauseHookProvider =
    NotifierProvider<ActivePauseHookNotifier, Future<void> Function()?>(
  ActivePauseHookNotifier.new,
);

/// Controls whether the feed is currently in immersive fullscreen (clear-screen
/// or landscape playback), hiding the app's bottom NavigationBar / rail.
class ImmersiveFeedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setImmersive(bool value) => state = value;
}

final immersiveFeedProvider = NotifierProvider<ImmersiveFeedNotifier, bool>(
  ImmersiveFeedNotifier.new,
);

/// Controls whether "听视频" (audio-only power-saving & background listening)
/// is active. When enabled, backgrounding the app keeps audio playing.
class AudioOnlyModeNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  void setAudioOnly(bool value) => state = value;
}

final audioOnlyModeProvider = NotifierProvider<AudioOnlyModeNotifier, bool>(
  AudioOnlyModeNotifier.new,
);

final appPreferencesProvider =
    NotifierProvider<AppPreferencesNotifier, AppPreferences>(
  AppPreferencesNotifier.new,
);

final navigationTabProvider = NotifierProvider<NavigationTabNotifier, int>(
  NavigationTabNotifier.new,
);

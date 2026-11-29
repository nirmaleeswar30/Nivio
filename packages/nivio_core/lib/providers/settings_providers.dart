import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/episode_check_service.dart';
import '../core/app_platform.dart';
import '../core/desktop_dolby_output.dart';
import '../core/theme.dart';

// SharedPreferences loaded once before runApp, so settings that are read
// synchronously (e.g. the torrent toggles consulted when the player builds its
// provider list) start from the saved value instead of a hard-coded default
// that is only corrected after an async load.
SharedPreferences? _startupPrefs;

Future<void> preloadSettingsPrefs() async {
  _startupPrefs = await SharedPreferences.getInstance();
  final customFontPath = _startupPrefs?.getString('custom_subtitle_font_path');
  if (customFontPath != null && customFontPath.isNotEmpty) {
    unawaited(loadCustomSubtitleFontFile(customFontPath));
  }
}

class AppAccentOption {
  const AppAccentOption({
    required this.key,
    required this.label,
    required this.color,
  });

  final String key;
  final String label;
  final Color color;
}

const List<AppAccentOption> appAccentOptions = [
  AppAccentOption(key: 'red', label: 'Red', color: NivioTheme.netflixRed),
  AppAccentOption(key: 'blue', label: 'Blue', color: Color(0xFF3B82F6)),
  AppAccentOption(key: 'green', label: 'Green', color: Color(0xFF22C55E)),
  AppAccentOption(key: 'orange', label: 'Orange', color: Color(0xFFF97316)),
  AppAccentOption(key: 'pink', label: 'Pink', color: Color(0xFFEC4899)),
  AppAccentOption(key: 'purple', label: 'Purple', color: Color(0xFFA855F7)),
  AppAccentOption(key: 'teal', label: 'Teal', color: Color(0xFF14B8A6)),
  AppAccentOption(key: 'yellow', label: 'Yellow', color: Color(0xFFEAB308)),
  AppAccentOption(key: 'cyan', label: 'Cyan', color: Color(0xFF06B6D4)),
];

String appAccentLabelFromKey(String key) {
  for (final option in appAccentOptions) {
    if (option.key == key) {
      return option.label;
    }
  }
  if (key.startsWith('#')) {
    return 'Custom ($key)';
  }
  return appAccentOptions.first.label;
}

Color appAccentColorFromKey(String key) {
  for (final option in appAccentOptions) {
    if (option.key == key) {
      return option.color;
    }
  }
  if (key.startsWith('#')) {
    try {
      final hexString = key.substring(1);
      if (hexString.length == 6) {
        return Color(int.parse(hexString, radix: 16) | 0xFF000000);
      }
    } catch (_) {}
  }
  return appAccentOptions.first.color;
}

// App Theme Provider (Classic, Blackout, Monokai, Catppuccin, Dracula, Amber, Lavender)
final dynamicArtworkColorsProvider =
    StateNotifierProvider<DynamicArtworkColorsNotifier, bool>((ref) {
      return DynamicArtworkColorsNotifier();
    });

class DynamicArtworkColorsNotifier extends StateNotifier<bool> {
  static const _key = 'dynamic_artwork_colors_enabled';

  DynamicArtworkColorsNotifier()
    : super(_startupPrefs?.getBool(_key) ?? true) {
    if (_startupPrefs == null) _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) state = prefs.getBool(_key) ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
  }
}

final appThemeProvider =
    StateNotifierProvider<AppThemeNotifier, String>((ref) {
  return AppThemeNotifier();
});

class AppThemeNotifier extends StateNotifier<String> {
  AppThemeNotifier() : super(NivioTheme.classicTheme.key) {
    _loadTheme();
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final savedTheme = prefs.getString('app_theme');
    if (savedTheme != null) {
      state = NivioTheme.getTheme(savedTheme).key;
      return;
    }
    // Migrate legacy accent color if present
    final oldAccent = prefs.getString('app_accent_color');
    if (oldAccent != null) {
      state = _mapOldAccentToTheme(oldAccent);
      await prefs.setString('app_theme', state);
      return;
    }
    state = NivioTheme.classicTheme.key;
  }

  Future<void> setTheme(String key) async {
    final normalized = NivioTheme.getTheme(key).key;
    state = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_theme', normalized);
  }

  String _mapOldAccentToTheme(String oldAccent) {
    switch (oldAccent.toLowerCase()) {
      case 'purple':
        return 'dracula';
      case 'green':
        return 'monokai';
      case 'yellow':
      case 'orange':
        return 'amber';
      case 'pink':
      case 'teal':
      case 'blue':
        return 'catppuccin';
      default:
        return NivioTheme.classicTheme.key;
    }
  }
}

// UI Scale Provider (Zoom level slider)
final uiScaleProvider =
    StateNotifierProvider<UiScaleNotifier, double>((ref) {
  return UiScaleNotifier();
});

class UiScaleNotifier extends StateNotifier<double> {
  static const double defaultScale = 1.0;
  static const double minScale = 0.75;
  static const double maxScale = 1.35;

  UiScaleNotifier() : super(defaultScale) {
    _loadScale();
  }

  Future<void> _loadScale() async {
    final prefs = await SharedPreferences.getInstance();
    final savedScale = prefs.getDouble('ui_scale') ?? defaultScale;
    state = savedScale.clamp(minScale, maxScale);
  }

  void setPreviewScale(double scale) {
    final clamped = scale.clamp(minScale, maxScale);
    final rounded = (clamped * 100).round() / 100;
    state = rounded;
  }

  Future<void> setScale(double scale) async {
    final clamped = scale.clamp(minScale, maxScale);
    final rounded = (clamped * 100).round() / 100;
    state = rounded;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('ui_scale', rounded);
  }

  Future<void> resetToDefault() async {
    state = defaultScale;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('ui_scale', defaultScale);
  }
}

// Screen padding (TV overscan): empty space around the whole app, as a
// percentage of the screen on each side, for TVs that crop the picture's
// edges. Off (0) by default.
const screenPaddingOptions = ['0', '2', '3', '5', '7'];

final screenPaddingProvider =
    StateNotifierProvider<ScreenPaddingNotifier, int>((ref) {
  return ScreenPaddingNotifier();
});

class ScreenPaddingNotifier extends StateNotifier<int> {
  static const _key = 'screen_padding_percent';

  ScreenPaddingNotifier() : super(0) {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    state = (prefs.getInt(_key) ?? 0).clamp(0, 10);
  }

  Future<void> setPercent(int percent) async {
    state = percent.clamp(0, 10);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_key, state);
  }
}

// UI Scale Confirmation State & Provider
class UiScaleConfirmationData {
  final bool isVisible;
  final int secondsRemaining;
  final double previousScale;
  final double proposedScale;

  const UiScaleConfirmationData({
    this.isVisible = false,
    this.secondsRemaining = 5,
    this.previousScale = 1.0,
    this.proposedScale = 1.0,
  });

  UiScaleConfirmationData copyWith({
    bool? isVisible,
    int? secondsRemaining,
    double? previousScale,
    double? proposedScale,
  }) {
    return UiScaleConfirmationData(
      isVisible: isVisible ?? this.isVisible,
      secondsRemaining: secondsRemaining ?? this.secondsRemaining,
      previousScale: previousScale ?? this.previousScale,
      proposedScale: proposedScale ?? this.proposedScale,
    );
  }
}

final uiScaleConfirmationProvider =
    StateNotifierProvider<UiScaleConfirmationNotifier, UiScaleConfirmationData>((ref) {
  return UiScaleConfirmationNotifier(ref);
});

class UiScaleConfirmationNotifier extends StateNotifier<UiScaleConfirmationData> {
  final Ref _ref;
  Timer? _timer;

  UiScaleConfirmationNotifier(this._ref) : super(const UiScaleConfirmationData());

  void requestScaleChange(double proposedScale) {
    final currentScale = _ref.read(uiScaleProvider);
    final clampedProposed = proposedScale.clamp(
      UiScaleNotifier.minScale,
      UiScaleNotifier.maxScale,
    );
    final roundedProposed = (clampedProposed * 100).round() / 100;

    // If already at proposed scale and not currently confirming, no-op
    if (!state.isVisible && (currentScale - roundedProposed).abs() < 0.001) {
      return;
    }

    final prev = state.isVisible ? state.previousScale : currentScale;

    // If proposed is same as the original previous scale, just revert directly
    if ((prev - roundedProposed).abs() < 0.001) {
      revert();
      return;
    }

    // Apply preview scale immediately so app visually zooms
    _ref.read(uiScaleProvider.notifier).setPreviewScale(roundedProposed);

    // Cancel any running timer
    _timer?.cancel();

    // Start 5-second countdown
    state = UiScaleConfirmationData(
      isVisible: true,
      secondsRemaining: 5,
      previousScale: prev,
      proposedScale: roundedProposed,
    );

    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (state.secondsRemaining > 1) {
        state = state.copyWith(secondsRemaining: state.secondsRemaining - 1);
      } else {
        // 5 seconds elapsed! Automatically revert!
        _timer?.cancel();
        revert();
      }
    });
  }

  void confirm() {
    _timer?.cancel();
    if (state.isVisible) {
      _ref.read(uiScaleProvider.notifier).setScale(state.proposedScale);
    }
    state = const UiScaleConfirmationData(isVisible: false);
  }

  void revert() {
    _timer?.cancel();
    if (state.isVisible) {
      _ref.read(uiScaleProvider.notifier).setScale(state.previousScale);
    }
    state = const UiScaleConfirmationData(isVisible: false);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

// App Accent Color Provider (legacy compatibility)
final appAccentColorProvider =
    StateNotifierProvider<AppAccentColorNotifier, String>((ref) {
      return AppAccentColorNotifier();
    });

class AppAccentColorNotifier extends StateNotifier<String> {
  AppAccentColorNotifier() : super(appAccentOptions.first.key) {
    _loadAccentColor();
  }

  Future<void> _loadAccentColor() async {
    final prefs = await SharedPreferences.getInstance();
    final savedKey =
        prefs.getString('app_accent_color') ?? appAccentOptions.first.key;
    state = _normalize(savedKey);
  }

  Future<void> setAccentColor(String key) async {
    final normalized = _normalize(key);
    state = normalized;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('app_accent_color', normalized);
  }

  String _normalize(String key) {
    for (final option in appAccentOptions) {
      if (option.key == key) {
        return key;
      }
    }
    if (key.startsWith('#')) return key;
    return appAccentOptions.first.key;
  }
}

// Playback Speed Provider
final playbackSpeedProvider =
    StateNotifierProvider<PlaybackSpeedNotifier, double>((ref) {
      return PlaybackSpeedNotifier();
    });

class PlaybackSpeedNotifier extends StateNotifier<double> {
  PlaybackSpeedNotifier() : super(1.0) {
    _loadSpeed();
  }

  Future<void> _loadSpeed() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getDouble('playback_speed') ?? 1.0;
  }

  Future<void> setSpeed(double speed) async {
    state = speed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('playback_speed', speed);
  }
}

// Video Quality Provider
final videoQualityProvider =
    StateNotifierProvider<VideoQualityNotifier, String>((ref) {
      return VideoQualityNotifier();
    });

class VideoQualityNotifier extends StateNotifier<String> {
  VideoQualityNotifier() : super('auto') {
    _loadQuality();
  }

  Future<void> _loadQuality() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('video_quality') ?? 'auto';
  }

  Future<void> setQuality(String quality) async {
    state = quality;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_quality', quality);
  }

  String get displayName {
    switch (state) {
      case 'auto':
        return 'Auto (Best Available)';
      case '2160p':
        return '4K (2160p)';
      case '1080p':
        return 'Full HD (1080p)';
      case '720p':
        return 'HD (720p)';
      case '480p':
        return 'SD (480p)';
      default:
        return 'Auto';
    }
  }
}

// Preferred Subtitle Language Provider
final preferredSubtitleLanguageProvider =
    StateNotifierProvider<PreferredSubtitleLanguageNotifier, String>((ref) {
      return PreferredSubtitleLanguageNotifier();
    });

class PreferredSubtitleLanguageNotifier extends StateNotifier<String> {
  PreferredSubtitleLanguageNotifier()
    : super(_startupPrefs?.getString('preferred_subtitle_language') ?? 'Auto') {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('preferred_subtitle_language') ?? 'Auto';
  }

  Future<void> setLanguage(String language) async {
    state = language;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('preferred_subtitle_language', language);
  }
}

// Subtitle Font Size Provider
const Map<String, double> subtitleFontSizeOptions = {
  'Small': 14.0,
  'Medium': 18.0,
  'Large': 24.0,
  'Extra Large': 30.0,
};

const double kDefaultSubtitleFontSize = 18.0;

String subtitleFontSizeLabel(double size) {
  for (final entry in subtitleFontSizeOptions.entries) {
    if (entry.value == size) return entry.key;
  }
  return 'Custom';
}

final subtitleFontSizeProvider =
    StateNotifierProvider<SubtitleFontSizeNotifier, double>((ref) {
      return SubtitleFontSizeNotifier();
    });

class SubtitleFontSizeNotifier extends StateNotifier<double> {
  SubtitleFontSizeNotifier() : super(kDefaultSubtitleFontSize) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getDouble('subtitle_font_size') ?? kDefaultSubtitleFontSize;
  }

  Future<void> setSize(double size) async {
    state = size;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('subtitle_font_size', size);
  }
}

// Preferred Audio Language Provider
final preferredAudioLanguageProvider =
    StateNotifierProvider<PreferredAudioLanguageNotifier, String>((ref) {
      return PreferredAudioLanguageNotifier();
    });

class PreferredAudioLanguageNotifier extends StateNotifier<String> {
  PreferredAudioLanguageNotifier()
    : super(_startupPrefs?.getString('preferred_audio_language') ?? 'Original') {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('preferred_audio_language') ?? 'Original';
  }

  Future<void> setLanguage(String language) async {
    state = language;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('preferred_audio_language', language);
  }
}

// Animations Enabled Provider
final animationsEnabledProvider =
    StateNotifierProvider<AnimationsEnabledNotifier, bool>((ref) {
      return AnimationsEnabledNotifier();
    });

class AnimationsEnabledNotifier extends StateNotifier<bool> {
  AnimationsEnabledNotifier() : super(true) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('animations_enabled') ?? true;
  }

  Future<void> toggle() async {
    state = !state;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('animations_enabled', state);
  }
}

// Anime Sub/Dub Preference Provider
final animeSubDubProvider = StateNotifierProvider<AnimeSubDubNotifier, String>((
  ref,
) {
  return AnimeSubDubNotifier();
});

class AnimeSubDubNotifier extends StateNotifier<String> {
  AnimeSubDubNotifier() : super('sub') {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('anime_subdub') ?? 'sub';
  }

  Future<void> setPreference(String preference) async {
    if (preference != 'sub' && preference != 'dub') return;
    state = preference;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('anime_subdub', preference);
  }

  String get displayName {
    return state == 'sub' ? 'Subtitled (Sub)' : 'Dubbed (Dub)';
  }
}


// Enable Torrents Provider
final enableTorrentsProvider =
    StateNotifierProvider<EnableTorrentsNotifier, bool>((ref) {
  return EnableTorrentsNotifier();
});

class EnableTorrentsNotifier extends StateNotifier<bool> {
  EnableTorrentsNotifier() : super(_startupPrefs?.getBool('enable_torrents') ?? true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('enable_torrents') ?? true;
  }

  Future<void> toggle() async {
    state = !state;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('enable_torrents', state);
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('enable_torrents', enabled);
  }
}
// Episode Check Enabled Provider
final episodeCheckEnabledProvider =
    StateNotifierProvider<EpisodeCheckEnabledNotifier, bool>((ref) {
      return EpisodeCheckEnabledNotifier();
    });

class EpisodeCheckEnabledNotifier extends StateNotifier<bool> {
  EpisodeCheckEnabledNotifier() : super(true) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    state = await EpisodeCheckService.isEnabled();
  }

  Future<void> toggle() async {
    state = !state;
    await EpisodeCheckService.setEnabled(state);
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await EpisodeCheckService.setEnabled(enabled);
  }
}


// Download Concurrency Provider
final downloadConcurrencyProvider =
    StateNotifierProvider<DownloadConcurrencyNotifier, int>((ref) {
  return DownloadConcurrencyNotifier();
});

class DownloadConcurrencyNotifier extends StateNotifier<int> {
  DownloadConcurrencyNotifier() : super(6) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getInt('download_concurrency') ?? 6;
  }

  Future<void> setPreference(int value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('download_concurrency', value);
  }
}

// Video Debanding Provider
final videoDebandingProvider =
    StateNotifierProvider<VideoDebandingNotifier, bool>((ref) {
      return VideoDebandingNotifier();
    });

class VideoDebandingNotifier extends StateNotifier<bool> {
  VideoDebandingNotifier() : super(false) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('video_debanding') ?? false;
  }

  Future<void> toggle() async {
    state = !state;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('video_debanding', state);
  }

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('video_debanding', enabled);
  }
}

// Subtitle Background Provider
final subtitleBackgroundProvider =
    StateNotifierProvider<SubtitleBackgroundNotifier, String>((ref) {
      return SubtitleBackgroundNotifier();
    });

class SubtitleBackgroundNotifier extends StateNotifier<String> {
  SubtitleBackgroundNotifier() : super('Transparent') {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('subtitle_background') ?? 'Transparent';
  }

  Future<void> setBackground(String bg) async {
    state = bg;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('subtitle_background', bg);
  }
}

// Subtitle Outline Provider
final subtitleOutlineProvider =
    StateNotifierProvider<SubtitleOutlineNotifier, String>((ref) {
      return SubtitleOutlineNotifier();
    });

class SubtitleOutlineNotifier extends StateNotifier<String> {
  SubtitleOutlineNotifier() : super('Outline') {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('subtitle_outline') ?? 'Outline';
  }

  Future<void> setOutline(String outline) async {
    state = outline;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('subtitle_outline', outline);
  }
}

// Subtitle Font Family Provider
const List<String> subtitleFontFamilyOptions = [
  'Satoshi',
  'Trebuchet MS',
  'Inter',
  'Roboto',
  'Open Sans',
  'Poppins',
  'Montserrat',
  'Cinzel',
  'Roboto Mono',
  'Comic Neue',
  'Custom',
];

const String kDefaultSubtitleFontFamily = 'Satoshi';

final subtitleFontFamilyProvider =
    StateNotifierProvider<SubtitleFontFamilyNotifier, String>((ref) {
  return SubtitleFontFamilyNotifier();
});

class SubtitleFontFamilyNotifier extends StateNotifier<String> {
  SubtitleFontFamilyNotifier() : super(kDefaultSubtitleFontFamily) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('subtitle_font_family') ?? kDefaultSubtitleFontFamily;
  }

  Future<void> setFamily(String family) async {
    state = family;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('subtitle_font_family', family);
  }
}

// Custom Subtitle Font Path & Name Providers
final customSubtitleFontPathProvider =
    StateNotifierProvider<CustomSubtitleFontPathNotifier, String?>((ref) {
  return CustomSubtitleFontPathNotifier();
});

class CustomSubtitleFontPathNotifier extends StateNotifier<String?> {
  CustomSubtitleFontPathNotifier() : super(null) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    final path = prefs.getString('custom_subtitle_font_path');
    state = path;
    if (path != null && path.isNotEmpty) {
      await loadCustomSubtitleFontFile(path);
    }
  }

  Future<void> setPath(String? path) async {
    state = path;
    final prefs = await SharedPreferences.getInstance();
    if (path != null) {
      await prefs.setString('custom_subtitle_font_path', path);
      await loadCustomSubtitleFontFile(path);
    } else {
      await prefs.remove('custom_subtitle_font_path');
    }
  }
}

final customSubtitleFontNameProvider =
    StateNotifierProvider<CustomSubtitleFontNameNotifier, String?>((ref) {
  return CustomSubtitleFontNameNotifier();
});

class CustomSubtitleFontNameNotifier extends StateNotifier<String?> {
  CustomSubtitleFontNameNotifier() : super(null) {
    _loadSetting();
  }

  Future<void> _loadSetting() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('custom_subtitle_font_name');
  }

  Future<void> setName(String? name) async {
    state = name;
    final prefs = await SharedPreferences.getInstance();
    if (name != null) {
      await prefs.setString('custom_subtitle_font_name', name);
    } else {
      await prefs.remove('custom_subtitle_font_name');
    }
  }
}

/// Dynamically registers a custom font file (.ttf / .otf) with the Flutter engine.
Future<bool> loadCustomSubtitleFontFile(String path) async {
  try {
    final file = File(path);
    if (!await file.exists()) return false;
    final bytes = await file.readAsBytes();
    final fontLoader = FontLoader('CustomSubtitleFont');
    fontLoader.addFont(Future.value(ByteData.sublistView(bytes)));
    await fontLoader.load();
    return true;
  } catch (e) {
    debugPrint('Failed to load custom subtitle font: $e');
    return false;
  }
}

/// Imports and persists a custom font file (.ttf / .otf) into app storage.
Future<bool> importCustomSubtitleFont(String sourcePath, String fileName, WidgetRef ref) async {
  try {
    final sourceFile = File(sourcePath);
    if (!await sourceFile.exists()) return false;
    final appDir = await getApplicationDocumentsDirectory();
    final ext = sourcePath.contains('.') ? '.${sourcePath.split('.').last}' : '.ttf';
    final targetPath = '${appDir.path}/custom_subtitle_font$ext';
    await sourceFile.copy(targetPath);
    final loaded = await loadCustomSubtitleFontFile(targetPath);
    if (loaded) {
      await ref.read(customSubtitleFontPathProvider.notifier).setPath(targetPath);
      await ref.read(customSubtitleFontNameProvider.notifier).setName(fileName);
      await ref.read(subtitleFontFamilyProvider.notifier).setFamily('Custom');
      return true;
    }
    return false;
  } catch (e) {
    debugPrint('Error importing custom subtitle font: $e');
    return false;
  }
}

/// Prompts the user to pick a local font file (.ttf / .otf) and applies it.
Future<bool> pickAndImportCustomFont(BuildContext context, WidgetRef ref) async {
  try {
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: ['ttf', 'otf'],
    );
    if (file != null && file.path != null) {
      final success = await importCustomSubtitleFont(file.path!, file.name, ref);
      if (context.mounted) {
        if (success) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Custom font "${file.name}" applied!')),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Failed to load selected font file.')),
          );
        }
      }
      return success;
    }
  } catch (e) {
    debugPrint('Error picking custom font: $e');
  }
  return false;
}

/// Resolves the styled [TextStyle] for subtitles based on the selected font family.
TextStyle getSubtitleTextStyle({
  required String fontFamily,
  required double fontSize,
  required Color color,
  Color? backgroundColor,
  List<Shadow>? shadows,
  FontWeight fontWeight = FontWeight.w600,
}) {
  final base = TextStyle(
    fontSize: fontSize,
    color: color,
    backgroundColor: backgroundColor,
    shadows: shadows,
    fontWeight: fontWeight,
  );

  switch (fontFamily) {
    case 'Custom':
      return base.copyWith(fontFamily: 'CustomSubtitleFont');
    case 'Satoshi':
      return base.copyWith(fontFamily: 'Satoshi');
    case 'Trebuchet MS':
      return base.copyWith(fontFamily: 'Trebuchet MS', fontFamilyFallback: const ['sans-serif']);
    case 'Inter':
      return GoogleFonts.inter(textStyle: base);
    case 'Roboto':
      return GoogleFonts.roboto(textStyle: base);
    case 'Open Sans':
      return GoogleFonts.openSans(textStyle: base);
    case 'Poppins':
      return GoogleFonts.poppins(textStyle: base);
    case 'Montserrat':
      return GoogleFonts.montserrat(textStyle: base);
    case 'Cinzel':
      return GoogleFonts.cinzel(textStyle: base);
    case 'Roboto Mono':
      return GoogleFonts.robotoMono(textStyle: base);
    case 'Comic Neue':
      return GoogleFonts.comicNeue(textStyle: base);
    default:
      return base.copyWith(fontFamily: fontFamily);
  }
}

// Torrent Quality Provider
final torrentQualityProvider =
    StateNotifierProvider<TorrentQualityNotifier, String>((ref) {
  return TorrentQualityNotifier();
});

class TorrentQualityNotifier extends StateNotifier<String> {
  TorrentQualityNotifier() : super('1080') {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('nivio_torrent_resolution') ?? '1080';
  }

  Future<void> setPreference(String value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('nivio_torrent_resolution', value);
  }
}

/// Plays the best-ranked torrent from the loading screen instead of opening
/// the torrent picker. Separate from the direct-stream playback mode, and off
/// by default.
final torrentAutoplayProvider =
    StateNotifierProvider<TorrentAutoplayNotifier, bool>((ref) {
  return TorrentAutoplayNotifier();
});

class TorrentAutoplayNotifier extends StateNotifier<bool> {
  TorrentAutoplayNotifier() : super(false) {
    _loadPreference();
  }

  static const _key = 'torrent_autoplay';

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getBool(_key);
    if (saved != null && mounted) state = saved;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
  }
}

// Torrent Persist Files Provider
final torrentPersistFilesProvider =
    StateNotifierProvider<TorrentPersistFilesNotifier, bool>((ref) {
  return TorrentPersistFilesNotifier();
});

class TorrentPersistFilesNotifier extends StateNotifier<bool> {
  TorrentPersistFilesNotifier() : super(false) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('torrent_persist_files') ?? false;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('torrent_persist_files', value);
  }
}

typedef TorrentCacheSettings = ({bool alwaysRolling, int limitMiB});

final torrentCacheSettingsProvider =
    StateNotifierProvider<TorrentCacheSettingsNotifier, TorrentCacheSettings>(
  (ref) => TorrentCacheSettingsNotifier(),
);

class TorrentCacheSettingsNotifier extends StateNotifier<TorrentCacheSettings> {
  TorrentCacheSettingsNotifier() : super(read(_startupPrefs)) {
    if (_startupPrefs == null) _load();
  }

  static const minMiB = 128;
  static const maxMiB = 16384;
  static const _defaultMiB = 512;
  static const _modeKey = 'torrent_cache_always_rolling';
  static const _limitKey = 'torrent_cache_limit_mib';

  static bool validLimit(int? value) =>
      value != null && value >= minMiB && value <= maxMiB;

  static TorrentCacheSettings read(SharedPreferences? prefs) {
    final limit = prefs?.getInt(_limitKey);
    return (
      alwaysRolling: prefs?.getBool(_modeKey) ?? false,
      limitMiB: validLimit(limit) ? limit! : _defaultMiB,
    );
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) state = read(prefs);
  }

  Future<void> setAlwaysRolling(bool enabled) async {
    state = (alwaysRolling: enabled, limitMiB: state.limitMiB);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_modeKey, enabled);
  }

  Future<void> setLimitMiB(int limit) async {
    if (!validLimit(limit)) return;
    state = (alwaysRolling: state.alwaysRolling, limitMiB: limit);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_limitKey, limit);
  }
}

// Torrent Source Toggles (Nyaa for anime; Torrentio for movies/shows)
final torrentNyaaEnabledProvider =
    StateNotifierProvider<TorrentNyaaEnabledNotifier, bool>((ref) {
  return TorrentNyaaEnabledNotifier();
});

class TorrentNyaaEnabledNotifier extends StateNotifier<bool> {
  TorrentNyaaEnabledNotifier() : super(_startupPrefs?.getBool('torrent_source_nyaa') ?? true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('torrent_source_nyaa') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('torrent_source_nyaa', value);
  }
}

final torrentTorrentioEnabledProvider =
    StateNotifierProvider<TorrentTorrentioEnabledNotifier, bool>((ref) {
  return TorrentTorrentioEnabledNotifier();
});

class TorrentTorrentioEnabledNotifier extends StateNotifier<bool> {
  TorrentTorrentioEnabledNotifier() : super(_startupPrefs?.getBool('torrent_source_torrentio') ?? true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('torrent_source_torrentio') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('torrent_source_torrentio', value);
  }
}

final torrentPirateBayEnabledProvider =
    StateNotifierProvider<TorrentPirateBayEnabledNotifier, bool>((ref) {
  return TorrentPirateBayEnabledNotifier();
});

class TorrentPirateBayEnabledNotifier extends StateNotifier<bool> {
  TorrentPirateBayEnabledNotifier() : super(_startupPrefs?.getBool('torrent_source_piratebay') ?? true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('torrent_source_piratebay') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('torrent_source_piratebay', value);
  }
}

// Auto Play Next Episode Provider
final autoPlayNextEpisodeProvider =
    StateNotifierProvider<AutoPlayNextEpisodeNotifier, bool>((ref) {
  return AutoPlayNextEpisodeNotifier();
});

class AutoPlayNextEpisodeNotifier extends StateNotifier<bool> {
  AutoPlayNextEpisodeNotifier() : super(true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('auto_play_next_episode') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_play_next_episode', value);
  }
}

/// Watch party: participants play the source the host picked (on by
/// default); when off, they choose their own stream in the picker.
final watchPartyFollowHostSourceProvider =
    StateNotifierProvider<WatchPartyFollowHostSourceNotifier, bool>((ref) {
      return WatchPartyFollowHostSourceNotifier();
    });

class WatchPartyFollowHostSourceNotifier extends StateNotifier<bool> {
  static const _key = 'watch_party_follow_host_source';

  WatchPartyFollowHostSourceNotifier()
    : super(_startupPrefs?.getBool(_key) ?? true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_key) ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
  }
}

final parentalGuideEnabledProvider =
    StateNotifierProvider<ParentalGuideEnabledNotifier, bool>((ref) {
      return ParentalGuideEnabledNotifier();
    });

class ParentalGuideEnabledNotifier extends StateNotifier<bool> {
  ParentalGuideEnabledNotifier()
    : super(_startupPrefs?.getBool(_key) ?? true);

  static const _key = 'show_parental_guide';

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, enabled);
  }
}

// PiP on Lost Visibility Provider (defaults to true)
final pipOnLostVisibilityProvider =
    StateNotifierProvider<PipOnLostVisibilityNotifier, bool>((ref) {
  return PipOnLostVisibilityNotifier(ref);
});

class PipOnLostVisibilityNotifier extends StateNotifier<bool> {
  final Ref _ref;
  PipOnLostVisibilityNotifier(this._ref) : super(true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('pip_on_lost_visibility') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('pip_on_lost_visibility', value);
    if (value) {
      _ref.read(pauseOnLostVisibilityProvider.notifier).setEnabled(false);
    }
  }
}

// Pause on Lost Visibility Provider (defaults to false)
final pauseOnLostVisibilityProvider =
    StateNotifierProvider<PauseOnLostVisibilityNotifier, bool>((ref) {
  return PauseOnLostVisibilityNotifier(ref);
});

class PauseOnLostVisibilityNotifier extends StateNotifier<bool> {
  final Ref _ref;
  PauseOnLostVisibilityNotifier(this._ref) : super(false) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('pause_on_lost_visibility') ?? false;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('pause_on_lost_visibility', value);
    if (value) {
      _ref.read(pipOnLostVisibilityProvider.notifier).setEnabled(false);
    }
  }
}

// Ambient Mode Provider (Android phones only; defaults to on). Fills the
// letterbox/pillarbox bars in the player with a soft glow from the video.
final ambientModeProvider =
    StateNotifierProvider<AmbientModeNotifier, bool>((ref) {
  return AmbientModeNotifier();
});

class AmbientModeNotifier extends StateNotifier<bool> {
  AmbientModeNotifier() : super(true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('ambient_mode_enabled') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('ambient_mode_enabled', value);
  }
}

// Ambient Style Provider: 'glow' (default) keeps the glow in the bars only,
// with sharp video edges; 'fade' also fades the video's edges into the glow.
const ambientStyles = ['glow', 'fade'];
const ambientStyleLabels = {'glow': 'Glow only', 'fade': 'Glow + edge fade'};

final ambientStyleProvider = StateNotifierProvider<AmbientStyleNotifier, String>((ref) {
  return AmbientStyleNotifier();
});

class AmbientStyleNotifier extends StateNotifier<String> {
  AmbientStyleNotifier() : super(_valid(_startupPrefs?.getString('ambient_style'))) {
    _loadPreference();
  }

  static String _valid(String? style) => ambientStyles.contains(style) ? style! : 'glow';

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = _valid(prefs.getString('ambient_style'));
  }

  Future<void> setStyle(String style) async {
    state = _valid(style);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('ambient_style', state);
  }
}

// Ambient Blur Provider: how soft the glow is, as a strength from
// ambientBlurMin (no blur) to ambientBlurMax (the original look, and the
// default), set with a slider. See VideoAmbientBackground.blurStrength.
const ambientBlurMin = 0;
const ambientBlurMax = 10;

final ambientBlurProvider = StateNotifierProvider<AmbientBlurNotifier, int>((ref) {
  return AmbientBlurNotifier();
});

class AmbientBlurNotifier extends StateNotifier<int> {
  AmbientBlurNotifier() : super(_valid(_startupPrefs?.getInt('ambient_blur_strength'))) {
    _loadPreference();
  }

  static int _valid(int? level) => (level ?? ambientBlurMax).clamp(ambientBlurMin, ambientBlurMax);

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = _valid(prefs.getInt('ambient_blur_strength'));
  }

  Future<void> setLevel(int level) async {
    state = _valid(level);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('ambient_blur_strength', state);
  }
}

// HDR Output Provider (Android): HDR video on an HDR screen plays as true HDR
// (SurfaceView + mpv's Vulkan renderer). Off, or on SDR screens, HDR video is
// tone-mapped to SDR instead (see toneMappingProvider). Defaults to on.
final hdrOutputProvider = StateNotifierProvider<HdrOutputNotifier, bool>((ref) {
  return HdrOutputNotifier();
});

class HdrOutputNotifier extends StateNotifier<bool> {
  HdrOutputNotifier() : super(_startupPrefs?.getBool('hdr_output_enabled') ?? true) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('hdr_output_enabled') ?? true;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('hdr_output_enabled', value);
  }
}

final dolbyAudioRouteProvider = StreamProvider.autoDispose<DolbyAudioRoute?>(
  (ref) => AppPlatform.watchDolbyAudioRoute(),
);

final dolbyPassthroughProvider =
    StateNotifierProvider<DolbyPassthroughNotifier, bool>((ref) {
      return DolbyPassthroughNotifier();
    });

class DolbyPassthroughNotifier extends StateNotifier<bool> {
  static const _key = 'dolby_passthrough_enabled';

  DolbyPassthroughNotifier() : super(_startupPrefs?.getBool(_key) ?? false);

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
  }
}

// Liquid Glass Nav Provider (phones): the floating bottom nav as shader
// liquid glass with a lens selection pill (lib/core/liquid_glass, from Inzx)
// instead of the frosted bar. Enabled by default on iOS.
final liquidGlassNavProvider = StateNotifierProvider<LiquidGlassNavNotifier, bool>((ref) {
  return LiquidGlassNavNotifier();
});

class LiquidGlassNavNotifier extends StateNotifier<bool> {
  static const _key = 'liquid_glass_nav_enabled';

  LiquidGlassNavNotifier() : super(_startupPrefs?.getBool(_key) ?? Platform.isIOS) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool(_key) ?? Platform.isIOS;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key, value);
  }
}

// Tone Mapping Provider: how HDR (and wide-gamut BT.2020) video is converted
// to SDR when it isn't shown as true HDR.
//  'standard' — mpv/libplacebo's own tone mapping with per-scene peak detection.
//  'hdrToys'  — the hdr-toys shader pipelines (Astra tone mapping, Bottosson
//               gamut mapping), picked from the video: PQ, HLG or BT.2020.
//               Android only (needs mpv's gpu-next renderer).
const toneMappingModes = ['standard', 'hdrToys'];

final toneMappingProvider = StateNotifierProvider<ToneMappingNotifier, String>((ref) {
  return ToneMappingNotifier();
});

class ToneMappingNotifier extends StateNotifier<String> {
  ToneMappingNotifier() : super(_valid(_startupPrefs?.getString('tone_mapping_mode'))) {
    _loadPreference();
  }

  static String _valid(String? mode) => toneMappingModes.contains(mode) ? mode! : 'standard';

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = _valid(prefs.getString('tone_mapping_mode'));
  }

  Future<void> setMode(String mode) async {
    state = _valid(mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('tone_mapping_mode', state);
  }
}

// HDR Surface Output Backend (Android):
//  'vulkan'          — mpv's gpu-next renderer on Vulkan swapchain (standard).
//  'mediacodecEmbed' — mpv's zero-copy mediacodec_embed directly to SurfaceView.
const hdrSurfaceBackends = ['vulkan', 'mediacodecEmbed'];

final hdrSurfaceBackendProvider = StateNotifierProvider<HdrSurfaceBackendNotifier, String>((ref) {
  return HdrSurfaceBackendNotifier();
});

class HdrSurfaceBackendNotifier extends StateNotifier<String> {
  HdrSurfaceBackendNotifier() : super(_valid(_startupPrefs?.getString('hdr_surface_backend'))) {
    _loadPreference();
  }

  static String _valid(String? mode) => hdrSurfaceBackends.contains(mode) ? mode! : 'mediacodecEmbed';

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = _valid(prefs.getString('hdr_surface_backend'));
  }

  Future<void> setBackend(String mode) async {
    state = _valid(mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('hdr_surface_backend', state);
  }
}

// Video Decoder Provider: 'auto', 'hwplus' (direct hardware), 'hw' (hardware
// with copy-back) or 'sw' (CPU). Mapped to mpv's hwdec per platform by the player.
const videoDecoderModes = ['auto', 'hwplus', 'hw', 'sw'];

final videoDecoderProvider =
    StateNotifierProvider<VideoDecoderNotifier, String>((ref) {
  return VideoDecoderNotifier();
});

class VideoDecoderNotifier extends StateNotifier<String> {
  VideoDecoderNotifier() : super(_validMode(_startupPrefs?.getString('video_decoder_mode'))) {
    _loadPreference();
  }

  static String _validMode(String? mode) =>
      videoDecoderModes.contains(mode) ? mode! : 'auto';

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = _validMode(prefs.getString('video_decoder_mode'));
  }

  Future<void> setMode(String mode) async {
    state = _validMode(mode);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_decoder_mode', state);
  }
}

// Seek Duration Provider (defaults to 10 seconds)
final seekDurationProvider =
    StateNotifierProvider<SeekDurationNotifier, int>((ref) {
  return SeekDurationNotifier();
});

class SeekDurationNotifier extends StateNotifier<int> {
  SeekDurationNotifier() : super(10) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getInt('player_seek_duration') ?? 10;
  }

  Future<void> setDuration(int value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('player_seek_duration', value);
  }
}

// Auto Skip Intro / Outro Provider (defaults to false)
final autoSkipIntroOutroProvider =
    StateNotifierProvider<AutoSkipIntroOutroNotifier, bool>((ref) {
  return AutoSkipIntroOutroNotifier();
});

class AutoSkipIntroOutroNotifier extends StateNotifier<bool> {
  AutoSkipIntroOutroNotifier() : super(false) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('auto_skip_intro_outro') ?? false;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_skip_intro_outro', value);
  }
}

// Auto Skip Filler Provider (defaults to false)
final autoSkipFillerProvider =
    StateNotifierProvider<AutoSkipFillerNotifier, bool>((ref) {
  return AutoSkipFillerNotifier();
});

class AutoSkipFillerNotifier extends StateNotifier<bool> {
  AutoSkipFillerNotifier() : super(false) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('auto_skip_filler') ?? false;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('auto_skip_filler', value);
  }
}

// Use DNS over HTTPS Provider (defaults to false)
final useDnsOverHttpsProvider =
    StateNotifierProvider<UseDnsOverHttpsNotifier, bool>((ref) {
  return UseDnsOverHttpsNotifier();
});

class UseDnsOverHttpsNotifier extends StateNotifier<bool> {
  UseDnsOverHttpsNotifier() : super(false) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('use_dns_over_https') ?? false;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('use_dns_over_https', value);
  }
}

// DNS over HTTPS URL Provider (defaults to https://cloudflare-dns.com/dns-query)
final dnsOverHttpsUrlProvider =
    StateNotifierProvider<DnsOverHttpsUrlNotifier, String>((ref) {
  return DnsOverHttpsUrlNotifier();
});

class DnsOverHttpsUrlNotifier extends StateNotifier<String> {
  static const String defaultDohUrl = 'https://cloudflare-dns.com/dns-query';

  DnsOverHttpsUrlNotifier() : super(defaultDohUrl) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getString('dns_over_https_url') ?? defaultDohUrl;
  }

  Future<void> setUrl(String url) async {
    final trimmed = url.trim();
    final finalUrl = trimmed.isEmpty ? defaultDohUrl : trimmed;
    state = finalUrl;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dns_over_https_url', finalUrl);
  }

  Future<void> resetToDefault() async {
    state = defaultDohUrl;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dns_over_https_url', defaultDohUrl);
  }
}

// Discord Rich Presence Provider (desktop only, defaults to false)
final discordRpcEnabledProvider =
    StateNotifierProvider<DiscordRpcEnabledNotifier, bool>((ref) {
  return DiscordRpcEnabledNotifier();
});

class DiscordRpcEnabledNotifier extends StateNotifier<bool> {
  DiscordRpcEnabledNotifier() : super(false) {
    _loadPreference();
  }

  Future<void> _loadPreference() async {
    final prefs = await SharedPreferences.getInstance();
    state = prefs.getBool('discord_rpc_enabled') ?? false;
  }

  Future<void> setEnabled(bool value) async {
    state = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('discord_rpc_enabled', value);
  }
}



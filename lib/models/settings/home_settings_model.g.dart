// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'home_settings_model.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_HomeSettingsModel _$HomeSettingsModelFromJson(
  Map<String, dynamic> json,
) => _HomeSettingsModel(
  homeBanner:
      $enumDecodeNullable(_$HomeBannerEnumMap, json['homeBanner']) ??
      HomeBanner.detailedBanner,
  carouselSettings:
      $enumDecodeNullable(
        _$HomeCarouselSettingsEnumMap,
        json['carouselSettings'],
      ) ??
      HomeCarouselSettings.combined,
  nextUp:
      $enumDecodeNullable(_$HomeNextUpEnumMap, json['nextUp']) ??
      HomeNextUp.combined,
  continueEpisodes:
      $enumDecodeNullable(
        _$ContinueEpisodesEnumMap,
        json['continueEpisodes'],
      ) ??
      ContinueEpisodes.last,
  continueArt:
      $enumDecodeNullable(_$HomeContinueArtEnumMap, json['continueArt']) ??
      HomeContinueArt.screenshots,
  cardPreviews: json['cardPreviews'] as bool? ?? true,
  homeRows:
      (json['homeRows'] as List<dynamic>?)?.map((e) => e as String).toList() ??
      const [],
  televisionApart: json['televisionApart'] as bool? ?? false,
  televisionRows:
      (json['televisionRows'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  phoneBar:
      (json['phoneBar'] as List<dynamic>?)?.map((e) => e as String).toList() ??
      const [],
  desktopBar:
      (json['desktopBar'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  televisionBar:
      (json['televisionBar'] as List<dynamic>?)
          ?.map((e) => e as String)
          .toList() ??
      const [],
  libraryRows:
      (json['libraryRows'] as Map<String, dynamic>?)?.map(
        (k, e) =>
            MapEntry(k, (e as List<dynamic>).map((e) => e as String).toList()),
      ) ??
      const {},
);

Map<String, dynamic> _$HomeSettingsModelToJson(
  _HomeSettingsModel instance,
) => <String, dynamic>{
  'homeBanner': _$HomeBannerEnumMap[instance.homeBanner]!,
  'carouselSettings': _$HomeCarouselSettingsEnumMap[instance.carouselSettings]!,
  'nextUp': _$HomeNextUpEnumMap[instance.nextUp]!,
  'continueEpisodes': _$ContinueEpisodesEnumMap[instance.continueEpisodes]!,
  'continueArt': _$HomeContinueArtEnumMap[instance.continueArt]!,
  'cardPreviews': instance.cardPreviews,
  'homeRows': instance.homeRows,
  'televisionApart': instance.televisionApart,
  'televisionRows': instance.televisionRows,
  'phoneBar': instance.phoneBar,
  'desktopBar': instance.desktopBar,
  'televisionBar': instance.televisionBar,
  'libraryRows': instance.libraryRows,
};

const _$HomeBannerEnumMap = {
  HomeBanner.hide: 'hide',
  HomeBanner.carousel: 'carousel',
  HomeBanner.banner: 'banner',
  HomeBanner.detailedBanner: 'detailedBanner',
  HomeBanner.tvSliderBanner: 'tvSliderBanner',
};

const _$HomeCarouselSettingsEnumMap = {
  HomeCarouselSettings.nextUp: 'nextUp',
  HomeCarouselSettings.cont: 'cont',
  HomeCarouselSettings.combined: 'combined',
  HomeCarouselSettings.recentlyAdded: 'recentlyAdded',
  HomeCarouselSettings.random: 'random',
  HomeCarouselSettings.favourites: 'favourites',
};

const _$HomeNextUpEnumMap = {
  HomeNextUp.off: 'off',
  HomeNextUp.nextUp: 'nextUp',
  HomeNextUp.cont: 'cont',
  HomeNextUp.combined: 'combined',
  HomeNextUp.separate: 'separate',
};

const _$ContinueEpisodesEnumMap = {
  ContinueEpisodes.first: 'first',
  ContinueEpisodes.last: 'last',
  ContinueEpisodes.all: 'all',
};

const _$HomeContinueArtEnumMap = {
  HomeContinueArt.posters: 'posters',
  HomeContinueArt.screenshots: 'screenshots',
};

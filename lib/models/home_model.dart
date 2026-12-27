// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:chudder/models/item_base_model.dart';
import 'package:chudder/models/recommended_model.dart';
import 'package:chudder/models/settings/home_settings_model.dart';
import 'package:chudder/providers/home_snapshot_provider.dart';

class HomeModel {
  final bool loading;
  final List<ItemBaseModel> resumeVideo;
  final List<ItemBaseModel> resumeAudio;
  final List<ItemBaseModel> resumeBooks;
  final List<ItemBaseModel> activePrograms;
  final List<ItemBaseModel> nextUp;

  /// The one row of things to carry on with: what is half-watched and what
  /// comes next, in the order they were last played. Built where the lists are
  /// fetched, so the screen only draws it.
  final List<ItemBaseModel> continueWatching;

  /// A row per genre, the way the libraries page shows them: something to
  /// browse once there is nothing left to carry on with. The dashboard was
  /// three rows long on a well-watched account.
  final List<RecommendedModel> genres;

  /// What the server suggests off the back of what has been played - similar to
  /// recently played, the same director, the same actor. Films only; that is
  /// all the endpoint answers for.
  final List<RecommendedModel> suggestions;

  /// What the banner shows when it is set to something the rows above do not
  /// already carry - a random pick, the favourites - and which of those it is.
  final List<ItemBaseModel> bannerItems;
  final HomeCarouselSettings? bannerSource;

  /// Whether the rows to carry on with - and the banner drawn from them - have
  /// been asked for once, whatever came back. The rows under them wait for
  /// this, so the page fills in from the top rather than from the bottom up.
  final bool continueLoaded;

  /// Whether the suggestions and genres have been asked for once, whatever came
  /// back: a server without suggestions holds up nothing under them.
  final bool browseLoaded;

  /// Whether the rows are the ones kept from the last session (see
  /// [HomeSnapshotStore]) and the server has not answered for them yet. They
  /// are shown at once on a launch, and replaced when it does.
  final bool fromSnapshot;

  HomeModel({
    this.loading = false,
    this.resumeVideo = const [],
    this.resumeAudio = const [],
    this.resumeBooks = const [],
    this.activePrograms = const [],
    this.nextUp = const [],
    this.continueWatching = const [],
    this.genres = const [],
    this.suggestions = const [],
    this.bannerItems = const [],
    this.bannerSource,
    this.continueLoaded = false,
    this.browseLoaded = false,
    this.fromSnapshot = false,
  });

  /// Whether anything to carry on with has been loaded - what the dashboard
  /// checks before loading itself.
  bool get hasContinueRows => continueWatching.isNotEmpty || nextUp.isNotEmpty || resumeVideo.isNotEmpty;

  HomeModel copyWith({
    bool? loading,
    List<ItemBaseModel>? resumeVideo,
    List<ItemBaseModel>? resumeAudio,
    List<ItemBaseModel>? resumeBooks,
    List<ItemBaseModel>? activePrograms,
    List<ItemBaseModel>? nextUp,
    List<ItemBaseModel>? nextUpBooks,
    List<ItemBaseModel>? continueWatching,
    List<RecommendedModel>? genres,
    List<RecommendedModel>? suggestions,
    List<ItemBaseModel>? bannerItems,
    HomeCarouselSettings? bannerSource,
    bool? continueLoaded,
    bool? browseLoaded,
    bool? fromSnapshot,
  }) {
    return HomeModel(
      loading: loading ?? this.loading,
      resumeVideo: resumeVideo ?? this.resumeVideo,
      resumeAudio: resumeAudio ?? this.resumeAudio,
      resumeBooks: resumeBooks ?? this.resumeBooks,
      activePrograms: activePrograms ?? this.activePrograms,
      nextUp: nextUp ?? this.nextUp,
      continueWatching: continueWatching ?? this.continueWatching,
      genres: genres ?? this.genres,
      suggestions: suggestions ?? this.suggestions,
      bannerItems: bannerItems ?? this.bannerItems,
      bannerSource: bannerSource ?? this.bannerSource,
      continueLoaded: continueLoaded ?? this.continueLoaded,
      browseLoaded: browseLoaded ?? this.browseLoaded,
      fromSnapshot: fromSnapshot ?? this.fromSnapshot,
    );
  }
}

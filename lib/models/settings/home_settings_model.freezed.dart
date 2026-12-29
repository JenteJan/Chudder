// GENERATED CODE - DO NOT MODIFY BY HAND
// coverage:ignore-file
// ignore_for_file: type=lint, type=warning, deprecated_member_use, deprecated_member_use_from_same_package
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'home_settings_model.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// dart format off
T _$identity<T>(T value) => value;

/// @nodoc
mixin _$HomeSettingsModel {

 HomeBanner get homeBanner; HomeCarouselSettings get carouselSettings; HomeNextUp get nextUp; ContinueEpisodes get continueEpisodes; HomeContinueArt get continueArt; bool get cardPreviews;/// Home's rows and the bar's entries where they were given another place
/// than usual - see `arrange`. Empty for the usual one.
 List<String> get homeRows;/// Whether televisions have a Home of their own, and its rows. Kept when
/// they go back to the others', for the next time.
 bool get televisionApart; List<String> get televisionRows; List<String> get phoneBar; List<String> get desktopBar; List<String> get televisionBar;/// The rows of a library's page on the Library tab, by the library's id,
/// where they were given another place than usual.
 Map<String, List<String>> get libraryRows;
/// Create a copy of HomeSettingsModel
/// with the given fields replaced by the non-null parameter values.
@JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
$HomeSettingsModelCopyWith<HomeSettingsModel> get copyWith => _$HomeSettingsModelCopyWithImpl<HomeSettingsModel>(this as HomeSettingsModel, _$identity);

  /// Serializes this HomeSettingsModel to a JSON map.
  Map<String, dynamic> toJson();




@override
String toString() {
  final _this = this as HomeSettingsModel;
  return 'HomeSettingsModel(homeBanner: ${_this.homeBanner}, carouselSettings: ${_this.carouselSettings}, nextUp: ${_this.nextUp}, continueEpisodes: ${_this.continueEpisodes}, continueArt: ${_this.continueArt}, cardPreviews: ${_this.cardPreviews}, homeRows: ${_this.homeRows}, televisionApart: ${_this.televisionApart}, televisionRows: ${_this.televisionRows}, phoneBar: ${_this.phoneBar}, desktopBar: ${_this.desktopBar}, televisionBar: ${_this.televisionBar}, libraryRows: ${_this.libraryRows})';
}


}

/// @nodoc
abstract mixin class $HomeSettingsModelCopyWith<$Res>  {
  factory $HomeSettingsModelCopyWith(HomeSettingsModel value, $Res Function(HomeSettingsModel) _then) = _$HomeSettingsModelCopyWithImpl;
@useResult
$Res call({
 HomeBanner homeBanner, HomeCarouselSettings carouselSettings, HomeNextUp nextUp, ContinueEpisodes continueEpisodes, HomeContinueArt continueArt, bool cardPreviews, List<String> homeRows, bool televisionApart, List<String> televisionRows, List<String> phoneBar, List<String> desktopBar, List<String> televisionBar, Map<String, List<String>> libraryRows
});




}
/// @nodoc
class _$HomeSettingsModelCopyWithImpl<$Res>
    implements $HomeSettingsModelCopyWith<$Res> {
  _$HomeSettingsModelCopyWithImpl(this._self, this._then);

  final HomeSettingsModel _self;
  final $Res Function(HomeSettingsModel) _then;

/// Create a copy of HomeSettingsModel
/// with the given fields replaced by the non-null parameter values.
@pragma('vm:prefer-inline') @override $Res call({Object? homeBanner = null,Object? carouselSettings = null,Object? nextUp = null,Object? continueEpisodes = null,Object? continueArt = null,Object? cardPreviews = null,Object? homeRows = null,Object? televisionApart = null,Object? televisionRows = null,Object? phoneBar = null,Object? desktopBar = null,Object? televisionBar = null,Object? libraryRows = null,}) {
  return _then(HomeSettingsModel(
homeBanner: null == homeBanner ? _self.homeBanner : homeBanner // ignore: cast_nullable_to_non_nullable
as HomeBanner,carouselSettings: null == carouselSettings ? _self.carouselSettings : carouselSettings // ignore: cast_nullable_to_non_nullable
as HomeCarouselSettings,nextUp: null == nextUp ? _self.nextUp : nextUp // ignore: cast_nullable_to_non_nullable
as HomeNextUp,continueEpisodes: null == continueEpisodes ? _self.continueEpisodes : continueEpisodes // ignore: cast_nullable_to_non_nullable
as ContinueEpisodes,continueArt: null == continueArt ? _self.continueArt : continueArt // ignore: cast_nullable_to_non_nullable
as HomeContinueArt,cardPreviews: null == cardPreviews ? _self.cardPreviews : cardPreviews // ignore: cast_nullable_to_non_nullable
as bool,homeRows: null == homeRows ? _self.homeRows : homeRows // ignore: cast_nullable_to_non_nullable
as List<String>,televisionApart: null == televisionApart ? _self.televisionApart : televisionApart // ignore: cast_nullable_to_non_nullable
as bool,televisionRows: null == televisionRows ? _self.televisionRows : televisionRows // ignore: cast_nullable_to_non_nullable
as List<String>,phoneBar: null == phoneBar ? _self.phoneBar : phoneBar // ignore: cast_nullable_to_non_nullable
as List<String>,desktopBar: null == desktopBar ? _self.desktopBar : desktopBar // ignore: cast_nullable_to_non_nullable
as List<String>,televisionBar: null == televisionBar ? _self.televisionBar : televisionBar // ignore: cast_nullable_to_non_nullable
as List<String>,libraryRows: null == libraryRows ? _self.libraryRows : libraryRows // ignore: cast_nullable_to_non_nullable
as Map<String, List<String>>,
  ));
}

}


/// Adds pattern-matching-related methods to [HomeSettingsModel].
extension HomeSettingsModelPatterns on HomeSettingsModel {
/// A variant of `map` that fallback to returning `orElse`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeMap<TResult extends Object?>(TResult Function( _HomeSettingsModel value)?  $default,{required TResult orElse(),}){
final _that = this;
switch (_that) {
case _HomeSettingsModel() when $default != null:
return $default(_that);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// Callbacks receives the raw object, upcasted.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case final Subclass2 value:
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult map<TResult extends Object?>(TResult Function( _HomeSettingsModel value)  $default,){
final _that = this;
switch (_that) {
case _HomeSettingsModel():
return $default(_that);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `map` that fallback to returning `null`.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case final Subclass value:
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? mapOrNull<TResult extends Object?>(TResult? Function( _HomeSettingsModel value)?  $default,){
final _that = this;
switch (_that) {
case _HomeSettingsModel() when $default != null:
return $default(_that);case _:
  return null;

}
}
/// A variant of `when` that fallback to an `orElse` callback.
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return orElse();
/// }
/// ```

@optionalTypeArgs TResult maybeWhen<TResult extends Object?>(TResult Function( HomeBanner homeBanner,  HomeCarouselSettings carouselSettings,  HomeNextUp nextUp,  ContinueEpisodes continueEpisodes,  HomeContinueArt continueArt,  bool cardPreviews,  List<String> homeRows,  bool televisionApart,  List<String> televisionRows,  List<String> phoneBar,  List<String> desktopBar,  List<String> televisionBar,  Map<String, List<String>> libraryRows)?  $default,{required TResult orElse(),}) {final _that = this;
switch (_that) {
case _HomeSettingsModel() when $default != null:
return $default(_that.homeBanner,_that.carouselSettings,_that.nextUp,_that.continueEpisodes,_that.continueArt,_that.cardPreviews,_that.homeRows,_that.televisionApart,_that.televisionRows,_that.phoneBar,_that.desktopBar,_that.televisionBar,_that.libraryRows);case _:
  return orElse();

}
}
/// A `switch`-like method, using callbacks.
///
/// As opposed to `map`, this offers destructuring.
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case Subclass2(:final field2):
///     return ...;
/// }
/// ```

@optionalTypeArgs TResult when<TResult extends Object?>(TResult Function( HomeBanner homeBanner,  HomeCarouselSettings carouselSettings,  HomeNextUp nextUp,  ContinueEpisodes continueEpisodes,  HomeContinueArt continueArt,  bool cardPreviews,  List<String> homeRows,  bool televisionApart,  List<String> televisionRows,  List<String> phoneBar,  List<String> desktopBar,  List<String> televisionBar,  Map<String, List<String>> libraryRows)  $default,) {final _that = this;
switch (_that) {
case _HomeSettingsModel():
return $default(_that.homeBanner,_that.carouselSettings,_that.nextUp,_that.continueEpisodes,_that.continueArt,_that.cardPreviews,_that.homeRows,_that.televisionApart,_that.televisionRows,_that.phoneBar,_that.desktopBar,_that.televisionBar,_that.libraryRows);case _:
  throw StateError('Unexpected subclass');

}
}
/// A variant of `when` that fallback to returning `null`
///
/// It is equivalent to doing:
/// ```dart
/// switch (sealedClass) {
///   case Subclass(:final field):
///     return ...;
///   case _:
///     return null;
/// }
/// ```

@optionalTypeArgs TResult? whenOrNull<TResult extends Object?>(TResult? Function( HomeBanner homeBanner,  HomeCarouselSettings carouselSettings,  HomeNextUp nextUp,  ContinueEpisodes continueEpisodes,  HomeContinueArt continueArt,  bool cardPreviews,  List<String> homeRows,  bool televisionApart,  List<String> televisionRows,  List<String> phoneBar,  List<String> desktopBar,  List<String> televisionBar,  Map<String, List<String>> libraryRows)?  $default,) {final _that = this;
switch (_that) {
case _HomeSettingsModel() when $default != null:
return $default(_that.homeBanner,_that.carouselSettings,_that.nextUp,_that.continueEpisodes,_that.continueArt,_that.cardPreviews,_that.homeRows,_that.televisionApart,_that.televisionRows,_that.phoneBar,_that.desktopBar,_that.televisionBar,_that.libraryRows);case _:
  return null;

}
}

}

/// @nodoc
@JsonSerializable()

class _HomeSettingsModel extends HomeSettingsModel {
   _HomeSettingsModel({this.homeBanner = HomeBanner.detailedBanner, this.carouselSettings = HomeCarouselSettings.combined, this.nextUp = HomeNextUp.combined, this.continueEpisodes = ContinueEpisodes.last, this.continueArt = HomeContinueArt.screenshots, this.cardPreviews = true,  List<String> homeRows = const [], this.televisionApart = false,  List<String> televisionRows = const [],  List<String> phoneBar = const [],  List<String> desktopBar = const [],  List<String> televisionBar = const [],  Map<String, List<String>> libraryRows = const {}}): _homeRows = homeRows,_televisionRows = televisionRows,_phoneBar = phoneBar,_desktopBar = desktopBar,_televisionBar = televisionBar,_libraryRows = libraryRows,super._();
  factory _HomeSettingsModel.fromJson(Map<String, dynamic> json) => _$HomeSettingsModelFromJson(json);

@override@JsonKey() final  HomeBanner homeBanner;
@override@JsonKey() final  HomeCarouselSettings carouselSettings;
@override@JsonKey() final  HomeNextUp nextUp;
@override@JsonKey() final  ContinueEpisodes continueEpisodes;
@override@JsonKey() final  HomeContinueArt continueArt;
@override@JsonKey() final  bool cardPreviews;
/// Home's rows and the bar's entries where they were given another place
/// than usual - see `arrange`. Empty for the usual one.
 final  List<String> _homeRows;
/// Home's rows and the bar's entries where they were given another place
/// than usual - see `arrange`. Empty for the usual one.
@override@JsonKey() List<String> get homeRows {
  if (_homeRows is EqualUnmodifiableListView) return _homeRows;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_homeRows);
}

/// Whether televisions have a Home of their own, and its rows. Kept when
/// they go back to the others', for the next time.
@override@JsonKey() final  bool televisionApart;
 final  List<String> _televisionRows;
@override@JsonKey() List<String> get televisionRows {
  if (_televisionRows is EqualUnmodifiableListView) return _televisionRows;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_televisionRows);
}

 final  List<String> _phoneBar;
@override@JsonKey() List<String> get phoneBar {
  if (_phoneBar is EqualUnmodifiableListView) return _phoneBar;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_phoneBar);
}

 final  List<String> _desktopBar;
@override@JsonKey() List<String> get desktopBar {
  if (_desktopBar is EqualUnmodifiableListView) return _desktopBar;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_desktopBar);
}

 final  List<String> _televisionBar;
@override@JsonKey() List<String> get televisionBar {
  if (_televisionBar is EqualUnmodifiableListView) return _televisionBar;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableListView(_televisionBar);
}

/// The rows of a library's page on the Library tab, by the library's id,
/// where they were given another place than usual.
 final  Map<String, List<String>> _libraryRows;
/// The rows of a library's page on the Library tab, by the library's id,
/// where they were given another place than usual.
@override@JsonKey() Map<String, List<String>> get libraryRows {
  if (_libraryRows is EqualUnmodifiableMapView) return _libraryRows;
  // ignore: implicit_dynamic_type
  return EqualUnmodifiableMapView(_libraryRows);
}


/// Create a copy of HomeSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override @JsonKey(includeFromJson: false, includeToJson: false)
@pragma('vm:prefer-inline')
_$HomeSettingsModelCopyWith<_HomeSettingsModel> get copyWith => __$HomeSettingsModelCopyWithImpl<_HomeSettingsModel>(this, _$identity);

@override
Map<String, dynamic> toJson() {
  return _$HomeSettingsModelToJson(this, );
}



@override
String toString() {
    return 'HomeSettingsModel(homeBanner: $homeBanner, carouselSettings: $carouselSettings, nextUp: $nextUp, continueEpisodes: $continueEpisodes, continueArt: $continueArt, cardPreviews: $cardPreviews, homeRows: $homeRows, televisionApart: $televisionApart, televisionRows: $televisionRows, phoneBar: $phoneBar, desktopBar: $desktopBar, televisionBar: $televisionBar, libraryRows: $libraryRows)';
}


}

/// @nodoc
abstract mixin class _$HomeSettingsModelCopyWith<$Res> implements $HomeSettingsModelCopyWith<$Res> {
  factory _$HomeSettingsModelCopyWith(_HomeSettingsModel value, $Res Function(_HomeSettingsModel) _then) = __$HomeSettingsModelCopyWithImpl;
@override @useResult
$Res call({
 HomeBanner homeBanner, HomeCarouselSettings carouselSettings, HomeNextUp nextUp, ContinueEpisodes continueEpisodes, HomeContinueArt continueArt, bool cardPreviews, List<String> homeRows, bool televisionApart, List<String> televisionRows, List<String> phoneBar, List<String> desktopBar, List<String> televisionBar, Map<String, List<String>> libraryRows
});




}
/// @nodoc
class __$HomeSettingsModelCopyWithImpl<$Res>
    implements _$HomeSettingsModelCopyWith<$Res> {
  __$HomeSettingsModelCopyWithImpl(this._self, this._then);

  final _HomeSettingsModel _self;
  final $Res Function(_HomeSettingsModel) _then;

/// Create a copy of HomeSettingsModel
/// with the given fields replaced by the non-null parameter values.
@override @pragma('vm:prefer-inline') $Res call({Object? homeBanner = null,Object? carouselSettings = null,Object? nextUp = null,Object? continueEpisodes = null,Object? continueArt = null,Object? cardPreviews = null,Object? homeRows = null,Object? televisionApart = null,Object? televisionRows = null,Object? phoneBar = null,Object? desktopBar = null,Object? televisionBar = null,Object? libraryRows = null,}) {
  return _then(_HomeSettingsModel(
homeBanner: null == homeBanner ? _self.homeBanner : homeBanner // ignore: cast_nullable_to_non_nullable
as HomeBanner,carouselSettings: null == carouselSettings ? _self.carouselSettings : carouselSettings // ignore: cast_nullable_to_non_nullable
as HomeCarouselSettings,nextUp: null == nextUp ? _self.nextUp : nextUp // ignore: cast_nullable_to_non_nullable
as HomeNextUp,continueEpisodes: null == continueEpisodes ? _self.continueEpisodes : continueEpisodes // ignore: cast_nullable_to_non_nullable
as ContinueEpisodes,continueArt: null == continueArt ? _self.continueArt : continueArt // ignore: cast_nullable_to_non_nullable
as HomeContinueArt,cardPreviews: null == cardPreviews ? _self.cardPreviews : cardPreviews // ignore: cast_nullable_to_non_nullable
as bool,homeRows: null == homeRows ? _self._homeRows : homeRows // ignore: cast_nullable_to_non_nullable
as List<String>,televisionApart: null == televisionApart ? _self.televisionApart : televisionApart // ignore: cast_nullable_to_non_nullable
as bool,televisionRows: null == televisionRows ? _self._televisionRows : televisionRows // ignore: cast_nullable_to_non_nullable
as List<String>,phoneBar: null == phoneBar ? _self._phoneBar : phoneBar // ignore: cast_nullable_to_non_nullable
as List<String>,desktopBar: null == desktopBar ? _self._desktopBar : desktopBar // ignore: cast_nullable_to_non_nullable
as List<String>,televisionBar: null == televisionBar ? _self._televisionBar : televisionBar // ignore: cast_nullable_to_non_nullable
as List<String>,libraryRows: null == libraryRows ? _self._libraryRows : libraryRows // ignore: cast_nullable_to_non_nullable
as Map<String, List<String>>,
  ));
}


}

// dart format on

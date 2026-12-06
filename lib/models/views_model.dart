// ignore_for_file: public_member_api_docs, sort_constructors_first
import 'package:chudder/models/home_model.dart';
import 'package:chudder/models/view_model.dart';

class ViewsModel {
  final bool loading;
  final List<ViewModel> views;
  final List<ViewModel> dashboardViews;

  /// Whether the libraries and their Latest rows have been asked for once,
  /// whatever came back. What the dashboard draws under those rows waits for
  /// it, so they are not pushed down by rows arriving above them.
  final bool loaded;

  /// Whether the libraries and their rows are the ones kept from the last
  /// session, see [HomeModel.fromSnapshot].
  final bool fromSnapshot;

  ViewsModel({
    this.loading = false,
    this.loaded = false,
    this.fromSnapshot = false,
    this.views = const [],
    this.dashboardViews = const [],
  });

  ViewsModel copyWith({
    bool? loading,
    bool? loaded,
    bool? fromSnapshot,
    List<ViewModel>? views,
    List<ViewModel>? dashboardViews,
  }) {
    return ViewsModel(
        loading: loading ?? this.loading,
        loaded: loaded ?? this.loaded,
        fromSnapshot: fromSnapshot ?? this.fromSnapshot,
        views: views ?? this.views,
        dashboardViews: dashboardViews ?? this.dashboardViews);
  }
}

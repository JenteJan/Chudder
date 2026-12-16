import 'package:chudder/jellyfin/jellyfin_open_api.enums.swagger.dart';

/// What every list of items asks the server for when its cards, rows and
/// play queues are built from it - where each sits, its versions with their
/// streams, its picture's shape and its overview - and then [extra].
///
/// Never MediaStreams: every model builds its streams from MediaSources,
/// which carry the same streams again. Only the media info screen reads the
/// top-level list, and it fetches its own item. Asking for both sent every
/// stream twice - a third of a Latest row's bytes.
List<ItemFields> rowItemFields([Iterable<ItemFields> extra = const []]) => {..._rowItemFields, ...extra}.toList();

const _rowItemFields = [
  ItemFields.parentid,
  ItemFields.mediasources,
  ItemFields.primaryimageaspectratio,
  ItemFields.overview,
];

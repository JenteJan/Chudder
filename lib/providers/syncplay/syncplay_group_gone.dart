import 'package:chudder/l10n/generated/app_localizations.dart';

/// Which of the server's two "you are not in that group" frames came in.
enum SyncPlayGoneFrame {
  /// `NotInGroup`: a request that needs a group came from a session the server
  /// has in none. It answers pings, Ready, Buffering and leaves - never a join.
  notInGroup,

  /// `GroupDoesNotExist`: a join named a group the server does not have.
  groupDoesNotExist,
}

/// Why this member is no longer in its group, as far as can be told.
enum SyncPlayGroupGone {
  /// The server took this session out while the connection held.
  removed,

  /// The group itself is gone: everybody else left it.
  ended,

  /// The connection dropped - a blip or the server restarting - and the group
  /// did not survive it. The socket closing takes a session out of its group
  /// at once, so a member that was alone, or a server that restarted, comes
  /// back to no group at all.
  connectionLost,
}

/// The one place that decides what a "not in that group" frame means.
///
/// [wasInGroup] is whether this member believed it was in a group when the
/// frame came. [rejoining] is whether a rejoin after a dropped connection is
/// under way: while it is, the session is known to have been taken out by the
/// drop, so a `NotInGroup` (a ping or a Ready that crossed the rejoin) says
/// nothing new, and a `GroupDoesNotExist` is the rejoin's answer that the
/// group did not survive. Null: nothing to tell the person.
SyncPlayGroupGone? decideGroupGone(
  SyncPlayGoneFrame frame, {
  required bool wasInGroup,
  required bool rejoining,
}) {
  if (rejoining) {
    return frame == SyncPlayGoneFrame.groupDoesNotExist ? SyncPlayGroupGone.connectionLost : null;
  }
  if (!wasInGroup) return null;
  return switch (frame) {
    SyncPlayGoneFrame.notInGroup => SyncPlayGroupGone.removed,
    SyncPlayGoneFrame.groupDoesNotExist => SyncPlayGroupGone.ended,
  };
}

/// What the person is told for [reason]: one sentence, the same wherever the
/// group is lost.
String syncPlayGroupGoneMessage(AppLocalizations l, SyncPlayGroupGone reason) => switch (reason) {
      SyncPlayGroupGone.removed => l.syncPlayKickedFromGroup,
      SyncPlayGroupGone.ended => l.syncPlayGroupNoLongerExists,
      SyncPlayGroupGone.connectionLost => l.syncPlayGroupEndedByConnection,
    };

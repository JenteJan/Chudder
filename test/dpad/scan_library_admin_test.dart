// "Scan library" is offered to the server's administrators only: for anyone
// else the server refused it. The library row's menu and the side bar's
// library entries both ask.

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:chudder/providers/arrangement_provider.dart';
import 'package:chudder/jellyfin/jellyfin_open_api.swagger.dart';
import 'package:chudder/models/account_model.dart';
import 'package:chudder/models/credentials_model.dart';
import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/screens/library/library_screen.dart';

import 'dpad_fakes.dart';
import 'dpad_walk.dart';

class _Viewer extends User {
  @override
  AccountModel? build() => AccountModel(
    name: 'viewer',
    id: 'user',
    avatar: '',
    lastUsed: DateTime(2026),
    credentials: CredentialsModel(),
    policy: const UserPolicy(authenticationProviderId: '', passwordResetProviderId: ''),
  );
}

final _films = ViewModel(
  name: 'Films',
  id: 'films',
  serverId: 's',
  dateCreated: DateTime(2020),
  canDelete: false,
  canDownload: false,
  parentId: '',
  collectionType: CollectionType.movies,
  playAccess: PlayAccess.full,
  recentlyAdded: const [],
  imageData: null,
  childCount: 0,
  path: null,
);

Future<void> _openMenu(WidgetTester tester) async {
  await tester.tapAt(tester.getCenter(find.text('Films').first), buttons: kSecondaryButton);
  await tester.pumpAndSettle();
}

/// Nothing in the bar: what it holds is not what this is about.
final _bar = barArrangementProvider.overrideWith((ref, kind) => const []);

Widget _row() => Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    LibraryRow(views: [_films], padding: EdgeInsets.zero, enableImageCache: false),
  ],
);

void main() {
  testWidgets('an administrator can scan a library from its menu', (tester) async {
    await pumpDpad(tester, overrides: [userProvider.overrideWith(AdminUser.new), _bar], child: _row());
    await _openMenu(tester);
    expect(find.text('Scan library'), findsOneWidget);
  });

  testWidgets('anyone else is not offered it', (tester) async {
    await pumpDpad(tester, overrides: [userProvider.overrideWith(_Viewer.new), _bar], child: _row());
    await _openMenu(tester);
    expect(find.text('Scan library'), findsNothing);
    expect(find.text('Search'), findsOneWidget, reason: 'the rest of the menu is still there');
  });
}

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:chudder/models/view_model.dart';
import 'package:chudder/providers/user_provider.dart';
import 'package:chudder/providers/views_provider.dart';
import 'package:chudder/screens/shared/default_alert_dialog.dart';
import 'package:chudder/screens/shared/outlined_text_field.dart';
import 'package:chudder/util/list_padding.dart';
import 'package:chudder/util/localization_helper.dart';
import 'package:chudder/widgets/shared/look_panel.dart';
import 'package:chudder/widgets/shared/look_tile.dart';

Future<void> openUserCreateDialog(BuildContext context) {
  return showAdaptiveDialog(
    context: context,
    barrierDismissible: true,
    builder: (context) => const ControlUserCreate(),
  );
}

class ControlUserCreate extends ConsumerStatefulWidget {
  const ControlUserCreate({super.key});

  @override
  ConsumerState<ControlUserCreate> createState() => _ControlUserCreateState();
}

class _ControlUserCreateState extends ConsumerState<ControlUserCreate> {
  TextEditingController nameController = TextEditingController();
  TextEditingController password = TextEditingController();

  List<ViewModel> selectedLibraries = [];

  bool enableAllLibraries = false;

  @override
  void dispose() {
    nameController.dispose();
    password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final viewModels = ref.watch(viewsProvider.select((value) => value.views));
    return LookDialog(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: AnimatedSize(
          duration: const Duration(milliseconds: 200),
          alignment: Alignment.topCenter,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(context.localized.createNewUser, style: LookPanel.titleStyle(context)),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    AutofillGroup(
                      child: Column(
                        spacing: 8,
                        children: [
                          OutlinedTextField(
                            controller: nameController,
                            autoFillHints: const [AutofillHints.username],
                            textInputAction: TextInputAction.next,
                            autocorrect: false,
                            label: context.localized.userName,
                          ),
                          OutlinedTextField(
                            controller: password,
                            autoFillHints: const [AutofillHints.password],
                            keyboardType: TextInputType.visiblePassword,
                            autocorrect: false,
                            textInputAction: TextInputAction.send,
                            label: context.localized.password,
                          ),
                        ],
                      ),
                    ),
                    const Divider(),
                    //Enable access to all libraries toggle
                    LookTile.toggle(
                      value: enableAllLibraries,
                      title: Text(context.localized.enableAccessAllLibraries),
                      onTap: () {
                        final value = !enableAllLibraries;
                        setState(() {
                          enableAllLibraries = value;
                        });
                      },
                    ),

                    if (enableAllLibraries == false) ...[
                      const Divider(),
                      Padding(
                        padding: const EdgeInsets.all(8.0),
                        child: Text(context.localized.assignLibraries, style: Theme.of(context).textTheme.titleMedium),
                      ),
                      ...viewModels.map(
                        (library) => LookTile.toggle(
                          value: selectedLibraries.any((element) => element.id == library.id),
                          title: Text(library.name),
                          onTap: () {
                            final value = !(selectedLibraries.any((element) => element.id == library.id));
                            setState(() {
                              if (value == true) {
                                selectedLibraries.add(library);
                              } else {
                                selectedLibraries.removeWhere((element) => element.id == library.id);
                              }
                            });
                          },
                        ),
                      ),
                    ],
                  ].addInBetween(const SizedBox(height: 12)),
                ),
              ),
              LookDialogAction(
                label: context.localized.createUser,
                onTap: () async {
                  await ref.read(userProvider.notifier).createNewUser(
                        nameController.text,
                        password.text,
                        enableAllFolders: enableAllLibraries,
                        enabledFolders: enableAllLibraries ? [] : selectedLibraries.map((e) => e.id).toList(),
                      );
                  if (context.mounted) Navigator.of(context).pop();
                  },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
